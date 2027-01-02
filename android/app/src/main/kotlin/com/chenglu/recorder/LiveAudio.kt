package com.chenglu.recorder

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.MediaRecorder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * 实时麦克风分析引擎：为调音器与和声检测提供低延迟的基频（YIN）与 12 维音级色度（chroma）。
 * 所有计算均为本机离线，不保存音频文件。
 */
object LiveAudio {
    private const val SR = 48000
    private const val WIN = 4096
    private const val HOP = 1024
    private const val MAX_LAG = 1500 // 48000 / 1500 = 32 Hz 下限，覆盖低音吉他/贝斯/大提琴

    @Volatile private var record: AudioRecord? = null
    @Volatile private var running = false
    @Volatile private var snapshot: Map<String, Any?> = emptyMap()
    private var worker: Thread? = null

    @Suppress("MissingPermission")
    @Synchronized
    fun start(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        stopInternal()
        return try {
            val deviceId = (args["deviceId"] as? Number)?.toInt() ?: 0
            val minBuf = AudioRecord.getMinBufferSize(SR, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
            if (minBuf <= 0) throw IllegalStateException("设备不支持 48 kHz 单声道录音")
            val bufBytes = max(minBuf * 2, HOP * 2 * 8)
            val rec = AudioRecord(
                MediaRecorder.AudioSource.VOICE_RECOGNITION,
                SR,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                bufBytes
            )
            if (rec.state != AudioRecord.STATE_INITIALIZED) {
                try { rec.release() } catch (_: Throwable) { }
                throw IllegalStateException("无法初始化麦克风（请检查录音权限或是否被其他应用占用）")
            }
            if (deviceId > 0) {
                try {
                    val am = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    val dev = am.getDevices(AudioManager.GET_DEVICES_INPUTS).firstOrNull { it.id == deviceId }
                    if (dev != null) rec.setPreferredDevice(dev)
                } catch (_: Throwable) { }
            }
            rec.startRecording()
            record = rec
            running = true
            snapshot = mapOf(
                "ok" to true,
                "running" to true,
                "sampleRate" to SR,
                "pitchHz" to 0.0,
                "confidence" to 0.0,
                "levelDb" to -90.0,
                "chroma" to List(12) { 0.0 },
                "deviceId" to deviceId
            )
            worker = Thread({ loop(rec) }, "voicemirror-live").also { it.isDaemon = true; it.start() }
            mapOf("ok" to true, "sampleRate" to SR)
        } catch (t: Throwable) {
            stopInternal()
            mapOf("ok" to false, "error" to (t.message ?: "无法启动实时分析"))
        }
    }

    fun read(): Map<String, Any?> = snapshot + mapOf("running" to running)

    @Synchronized
    fun stop(): Map<String, Any?> {
        stopInternal()
        return mapOf("ok" to true)
    }

    private fun stopInternal() {
        running = false
        val r = record
        record = null
        try { r?.stop() } catch (_: Throwable) { }
        try { r?.release() } catch (_: Throwable) { }
        try { worker?.join(400) } catch (_: Throwable) { }
        worker = null
        if (snapshot.isNotEmpty()) {
            snapshot = snapshot + mapOf("running" to false, "pitchHz" to 0.0, "confidence" to 0.0)
        }
    }

    @SuppressLint("MissingPermission")
    private fun loop(rec: AudioRecord) {
        val hop = ShortArray(HOP)
        val win = DoubleArray(WIN)
        var filled = 0
        var skip = 0
        var lastLevel = -90.0
        try {
            while (running) {
                val n = rec.read(hop, 0, HOP)
                if (n <= 0) continue
                // 滑动窗口：左移 HOP，追加最新采样
                System.arraycopy(win, HOP, win, 0, WIN - HOP)
                var sumSq = 0.0
                val take = min(n, HOP)
                for (i in 0 until HOP) {
                    val v = if (i < take) hop[i] / 32768.0 else 0.0
                    win[WIN - HOP + i] = v
                }
                val startIdx = max(0, WIN - HOP)
                for (i in startIdx until WIN) sumSq += win[i] * win[i]
                val rms = sqrt(sumSq / max(1, WIN - startIdx))
                lastLevel = if (rms > 1e-6) 20.0 * log10(rms) else -90.0
                filled = min(WIN, filled + take)
                skip++
                if (skip >= 3 && filled >= WIN) { // 约 64 ms 一次分析
                    skip = 0
                    var pitch = 0.0
                    var conf = 0.0
                    if (lastLevel > -52.0) {
                        val yin = yinPitch(win)
                        pitch = yin.first
                        conf = yin.second
                    }
                    val chroma = chromaOf(win)
                    snapshot = mapOf(
                        "ok" to true,
                        "running" to true,
                        "sampleRate" to SR,
                        "pitchHz" to round3(pitch),
                        "confidence" to round3(conf),
                        "levelDb" to round3(lastLevel),
                        "chroma" to chroma.map { round3(it) }
                    )
                } else if (skip < 3 && filled >= WIN) {
                    snapshot = snapshot + mapOf("levelDb" to round3(lastLevel))
                }
            }
        } catch (_: Throwable) {
        }
    }

    private fun round3(v: Double): Double = (v * 1000.0).roundToInt() / 1000.0

    private fun yinPitch(x: DoubleArray): Pair<Double, Double> {
        val w = WIN - MAX_LAG
        val diff = DoubleArray(MAX_LAG + 1)
        for (tau in 1..MAX_LAG) {
            var s = 0.0
            var j = 0
            while (j < w) {
                val d = x[j] - x[j + tau]
                s += d * d
                j++
            }
            diff[tau] = s
        }
        val cmnd = DoubleArray(MAX_LAG + 1)
        var runningSum = 0.0
        cmnd[0] = 1.0
        for (tau in 1..MAX_LAG) {
            runningSum += diff[tau]
            cmnd[tau] = if (runningSum > 1e-12) diff[tau] * tau / runningSum else 1.0
        }
        var bestTau = -1
        var tau = 2
        while (tau < MAX_LAG - 1) {
            if (cmnd[tau] < 0.16) {
                while (tau + 1 < MAX_LAG && cmnd[tau + 1] < cmnd[tau]) tau++
                bestTau = tau
                break
            }
            tau++
        }
        if (bestTau < 0) {
            var minV = 1.0
            var minI = -1
            for (i in 2 until MAX_LAG) {
                if (cmnd[i] < minV) { minV = cmnd[i]; minI = i }
            }
            if (minI > 0 && minV < 0.36) bestTau = minI
        }
        if (bestTau <= 0) return 0.0 to 0.0
        // 抛物线插值提高精度
        val t0 = bestTau
        var better = t0.toDouble()
        if (t0 > 1 && t0 < MAX_LAG) {
            val a = cmnd[t0 - 1]
            val b = cmnd[t0]
            val c = cmnd[t0 + 1]
            val denom = a - 2 * b + c
            if (abs(denom) > 1e-12) better = t0 + 0.5 * (a - c) / denom
        }
        val hz = SR / better
        val conf = (1.0 - cmnd[bestTau]).coerceIn(0.0, 1.0)
        if (hz < 30.0 || hz > 2200.0) return 0.0 to 0.0
        return hz to conf
    }

    private fun chromaOf(x: DoubleArray): List<Double> {
        val n = 4096
        val re = DoubleArray(n)
        val im = DoubleArray(n)
        for (i in 0 until n) {
            val w = 0.5 - 0.5 * kotlin.math.cos(2.0 * PI * i / (n - 1))
            re[i] = x[i] * w
        }
        AudioLab.LabFft.fft(re, im)
        val chroma = DoubleArray(12)
        val minBin = max(1, (55.0 * n / SR).roundToInt())
        val maxBin = min(n / 2 - 1, (2200.0 * n / SR).roundToInt())
        for (k in minBin..maxBin) {
            val f = k.toDouble() * SR / n
            val mag = re[k] * re[k] + im[k] * im[k]
            if (mag <= 1e-12) continue
            val midi = 69.0 + 12.0 * kotlin.math.log2(f / 440.0)
            val nearest = midi.roundToInt()
            val dist = abs(midi - nearest)
            if (dist > 0.45) continue
            val pc = ((nearest % 12) + 12) % 12
            chroma[pc] += mag * (1.0 - dist / 0.45)
        }
        var mx = 1e-12
        for (v in chroma) if (v > mx) mx = v
        return chroma.map { (it / mx).coerceIn(0.0, 1.0) }
    }
}