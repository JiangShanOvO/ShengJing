package com.chenglu.recorder

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.MediaRecorder
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.log2
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * 实时扒谱引擎（离线纯 DSP）：从麦克风或屏幕内录（MediaProjection 播放捕获）读取 PCM，
 * 每约 64 ms 用 YIN 自相关估计基频，并将稳定音高切成音符（startSec/endSec/midi/cents/levelDb）。
 * 不保存音频文件，不联网。
 */
object LiveTranscribe {
    private const val SR = 48000
    private const val WIN = 4096
    private const val HOP = 1024
    private const val MAX_LAG = 1500 // 48000 / 1500 = 32 Hz
    private const val HOP_SEC = HOP.toDouble() / SR
    private const val FRAME_SEC = HOP_SEC * 3
    private const val SILENCE_DB = -50.0
    private const val MIN_CONF = 0.45
    // 同音高重新起音（如「mi mi」两个同音）：
    // ① 总电平先跌后升（气口较明显的断开）；② 高频带（一阶差分能量）先跌后升且跌幅明显大于总电平
    //    （/m/、/l/、/n/ 等鼻边音会压掉高频而低频基音仍在，唱得连贯时总电平几乎不掉也能切开）
    private const val DIP_DB = 7.0
    private const val RISE_DB = 4.0
    private const val HI_DIP_DB = 6.0
    private const val HI_RISE_DB = 4.0
    private const val HI_CONTRAST_DB = 3.0
    private const val MAX_REART_GAP = 0.35
    // 能量突升线索（钢琴/拨弦等「衰减后突然重新击键」可能没有明显谷底，只有电平突然上跳）
    private const val JUMP_DB = 3.5
    private const val JUMP_WINDOW = 0.25

    @Volatile private var running = false
    @Volatile private var record: AudioRecord? = null
    private var worker: Thread? = null

    private val lock = Any()
    private val notes = ArrayList<Map<String, Any?>>()
    private val contour = ArrayList<Map<String, Any?>>()

    @Volatile private var elapsedSec = 0.0
    @Volatile private var pitchHz = 0.0
    @Volatile private var midiNow = 0.0
    @Volatile private var confNow = 0.0
    @Volatile private var levelNow = -90.0
    @Volatile private var sourceName = "mic"

    @Volatile private var activeStart = -1.0
    @Volatile private var activeMidi = 0
    @Volatile private var activeLast = -1.0
    @Volatile private var activeLevel = -30.0
    @Volatile private var activeCents = 0.0

    private var pendingMidi = -1
    private var pendingCount = 0

    // 21 ms 步进的包络（时间 / 总电平 dB / 高频带 dB），用于同音重新起音切分
    private val envT = ArrayList<Double>()
    private val envL = ArrayList<Double>()
    private val envH = ArrayList<Double>()

    @SuppressLint("MissingPermission")
    @Synchronized
    fun start(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        stopInternal()
        val source = args["source"]?.toString() ?: "mic"
        return try {
            val rec: AudioRecord = if (source == "screen") {
                ScreenAudioCapture.createRecord()
            } else {
                val deviceId = (args["deviceId"] as? Number)?.toInt() ?: 0
                val minBuf = AudioRecord.getMinBufferSize(SR, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
                if (minBuf <= 0) throw IllegalStateException("设备不支持 48 kHz 单声道录音")
                val bufBytes = max(minBuf * 2, HOP * 2 * 8)
                val r = AudioRecord(
                    MediaRecorder.AudioSource.VOICE_RECOGNITION,
                    SR,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    bufBytes
                )
                if (r.state != AudioRecord.STATE_INITIALIZED) {
                    try { r.release() } catch (_: Throwable) { }
                    throw IllegalStateException("无法初始化麦克风（请检查录音权限或是否被其他应用占用）")
                }
                if (deviceId > 0) {
                    try {
                        val am = ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        val dev = am.getDevices(AudioManager.GET_DEVICES_INPUTS).firstOrNull { it.id == deviceId }
                        if (dev != null) r.setPreferredDevice(dev)
                    } catch (_: Throwable) { }
                }
                r
            }
            synchronized(lock) {
                notes.clear()
                contour.clear()
            }
            elapsedSec = 0.0
            pitchHz = 0.0
            midiNow = 0.0
            confNow = 0.0
            levelNow = -90.0
            sourceName = source
            activeStart = -1.0
            activeMidi = 0
            activeLast = -1.0
            activeLevel = -30.0
            activeCents = 0.0
            pendingMidi = -1
            pendingCount = 0
            envT.clear()
            envL.clear()
            envH.clear()
            rec.startRecording()
            record = rec
            running = true
            val stereo = source == "screen"
            worker = Thread({ loop(rec, stereo) }, "voicemirror-live-transcribe").also { it.isDaemon = true; it.start() }
            mapOf("ok" to true, "sampleRate" to SR, "source" to source)
        } catch (t: Throwable) {
            stopInternal()
            mapOf("ok" to false, "error" to (t.message ?: "无法启动实时扒谱"))
        }
    }

    fun read(args: Map<String, Any?>): Map<String, Any?> {
        val from = ((args["contourFrom"] as? Number)?.toInt() ?: 0).coerceAtLeast(0)
        val ns: List<Map<String, Any?>>
        val cs: List<Map<String, Any?>>
        val total: Int
        synchronized(lock) {
            ns = ArrayList(notes)
            total = contour.size
            val f = from.coerceIn(0, total)
            cs = ArrayList(contour.subList(f, total))
        }
        val act: Map<String, Any?>? = if (activeStart >= 0) {
            mapOf(
                "startSec" to round3(activeStart),
                "midi" to activeMidi,
                "levelDb" to round1(activeLevel)
            )
        } else null
        return mapOf(
            "ok" to true,
            "running" to running,
            "source" to sourceName,
            "elapsedSec" to round3(elapsedSec),
            "pitchHz" to round1(pitchHz),
            "midi" to round2(midiNow),
            "confidence" to round2(confNow),
            "levelDb" to round1(levelNow),
            "notes" to ns,
            "contour" to cs,
            "contourTotal" to total,
            "active" to act
        )
    }

    @Synchronized
    fun stop(): Map<String, Any?> {
        stopInternal()
        val ns: List<Map<String, Any?>>
        synchronized(lock) { ns = ArrayList(notes) }
        return mapOf(
            "ok" to true,
            "running" to false,
            "elapsedSec" to round3(elapsedSec),
            "notes" to ns
        )
    }

    private fun stopInternal() {
        running = false
        val r = record
        record = null
        try { r?.stop() } catch (_: Throwable) { }
        try { r?.release() } catch (_: Throwable) { }
        try { worker?.join(800) } catch (_: Throwable) { }
        worker = null
        pitchHz = 0.0
        confNow = 0.0
        midiNow = 0.0
    }

    @SuppressLint("MissingPermission")
    private fun loop(rec: AudioRecord, stereo: Boolean) {
        val win = DoubleArray(WIN)
        val perHopShorts = if (stereo) HOP * 2 else HOP
        val buf = ShortArray(perHopShorts)
        var filled = 0
        var totalHops = 0L
        var lastAnalysisHop = 0L
        var prevV = 0.0
        try {
            while (running) {
                var got = 0
                while (got < perHopShorts && running) {
                    val n = rec.read(buf, got, perHopShorts - got)
                    if (n <= 0) break
                    got += n
                }
                if (got < perHopShorts) {
                    if (!running) break
                    continue
                }
                totalHops++
                System.arraycopy(win, HOP, win, 0, WIN - HOP)
                var sumSq = 0.0
                var hiSq = 0.0
                for (i in 0 until HOP) {
                    val v = if (stereo) {
                        (buf[2 * i].toInt() + buf[2 * i + 1].toInt()) / 65536.0
                    } else {
                        buf[i] / 32768.0
                    }
                    win[WIN - HOP + i] = v
                    sumSq += v * v
                    val d = v - prevV
                    hiSq += d * d
                    prevV = v
                }
                elapsedSec = totalHops * HOP_SEC
                val rms = sqrt(sumSq / HOP)
                levelNow = if (rms > 1e-6) 20.0 * log10(rms) else -90.0
                val hiRms = sqrt(hiSq / HOP)
                val hiDb = if (hiRms > 1e-6) 20.0 * log10(hiRms) else -90.0
                envT.add(elapsedSec)
                envL.add(levelNow)
                envH.add(hiDb)
                if (envT.size > 600) {
                    repeat(100) {
                        if (envT.isNotEmpty()) {
                            envT.removeAt(0)
                            envL.removeAt(0)
                            envH.removeAt(0)
                        }
                    }
                }
                filled = min(WIN, filled + HOP)
                if (totalHops - lastAnalysisHop >= 3 && filled >= WIN) {
                    lastAnalysisHop = totalHops
                    analyzeFrame(win, elapsedSec)
                }
            }
        } catch (_: Throwable) {
        } finally {
            val end = if (activeLast >= 0) activeLast + FRAME_SEC / 2 else elapsedSec
            finishActive(end)
        }
    }

    private fun analyzeFrame(win: DoubleArray, tEnd: Double) {
        val lvl = levelNow
        var hz = 0.0
        var conf = 0.0
        if (lvl > SILENCE_DB) {
            val y = yinPitch(win)
            hz = y.first
            conf = y.second
        }
        if (hz <= 0.0 || conf < MIN_CONF) {
            pitchHz = 0.0
            confNow = conf
            midiNow = 0.0
            if (activeStart >= 0 && (tEnd - activeLast) > 0.12) {
                finishActive(activeLast + FRAME_SEC / 2)
            }
            return
        }
        val midiF = 69.0 + 12.0 * log2(hz / 440.0)
        val m = midiF.roundToInt()
        val cents = ((midiF - m) * 100.0).coerceIn(-50.0, 50.0)
        pitchHz = hz
        confNow = conf
        midiNow = midiF
        synchronized(lock) {
            if (contour.size < 60000) {
                contour.add(mapOf("t" to round3(tEnd), "midi" to round2(midiF)))
            }
        }
        if (activeStart < 0) {
            startNote(tEnd - FRAME_SEC / 2, m, cents, lvl, tEnd)
            return
        }
        if (m == activeMidi) {
            val splitT = findRearticulation()
            if (splitT != null) {
                // 同一音高但检测到重新起音（能量谷底后回升）：在谷底切开成两个音
                finishActive(splitT)
                startNote(splitT + 0.01, m, cents, lvl, tEnd)
                pendingMidi = -1
                pendingCount = 0
                return
            }
            activeLast = tEnd
            activeLevel = activeLevel * 0.8 + lvl * 0.2
            activeCents = activeCents * 0.8 + cents * 0.2
            pendingMidi = -1
            pendingCount = 0
            return
        }
        // 音高变化：需要连续两帧一致才切分，避免颤音/滑音把音符切碎
        if (pendingMidi == m) {
            pendingCount++
        } else {
            pendingMidi = m
            pendingCount = 1
        }
        if (tEnd - activeLast > 0.16) {
            finishActive(activeLast + FRAME_SEC / 2)
            startNote(tEnd - FRAME_SEC / 2, m, cents, lvl, tEnd)
            pendingMidi = -1
            pendingCount = 0
            return
        }
        if (pendingCount >= 2) {
            val gap = tEnd - FRAME_SEC / 2
            finishActive(if (gap > activeLast + FRAME_SEC / 2) gap else activeLast + FRAME_SEC / 2)
            startNote(tEnd - FRAME_SEC / 2, m, cents, lvl, tEnd)
            pendingMidi = -1
            pendingCount = 0
        }
    }

    /**
     * 在 21 ms 步进的包络里扫描「先跌后升」的谷底，满足阈值与时长约束的写入 out：
     * [谷底下标, 落差 dB, 回升 dB]。谷底须距当前音起点 ≥0.06 s，谷底到回升 ≤ MAX_REART_GAP。
     */
    private fun scanEnvValleys(
        env: ArrayList<Double>,
        start: Int,
        end: Int,
        dipTh: Double,
        riseTh: Double,
        out: ArrayList<DoubleArray>
    ) {
        var peak = -1e9
        var valley = 1e9
        var vi = -1
        var inValley = false
        var i = start
        while (i <= end) {
            val l = env[i]
            if (envT[i] - activeStart < 0.06) {
                if (l > peak) peak = l
                i++
                continue
            }
            if (peak < SILENCE_DB) {
                if (l > peak) peak = l
                i++
                continue
            }
            if (!inValley) {
                if (l > peak) peak = l
                if (l < peak - dipTh) {
                    inValley = true
                    valley = l
                    vi = i
                }
            } else {
                if (l < valley) {
                    valley = l
                    vi = i
                }
                val dip = peak - valley
                val rise = l - valley
                if (dip >= dipTh && rise >= riseTh) {
                    if (envT[i] - envT[vi] <= MAX_REART_GAP) {
                        out.add(doubleArrayOf(vi.toDouble(), dip, rise))
                    }
                    inValley = false
                    peak = l
                } else if (envT[i] - envT[vi] > 0.6) {
                    inValley = false
                    peak = l
                }
            }
            i++
        }
    }

    /**
     * 同音高持续时的重新起音检测：同时看总电平与高频带包络，任一出现「明显谷底＋回升」即返回切分时刻。
     * 优先采用高频带谷底（连贯的「mi mi」总电平几乎不掉，但 /m/ 会让高频带深跌）；纯振幅颤音 / 音高颤音
     * 两者的跌幅接近，不满足高频「显著大于总电平」的条件，不会被误切。
     */
    private fun findRearticulation(): Double? {
        val n = envT.size
        if (n == 0 || activeStart < 0) return null
        var s = 0
        while (s < n && envT[s] < activeStart - 0.01) s++
        if (s >= n) return null
        val e = n - 1
        val hiHits = ArrayList<DoubleArray>()
        scanEnvValleys(envH, s, e, HI_DIP_DB, HI_RISE_DB, hiHits)
        for (h in hiHits) {
            val vi = h[0].toInt()
            var pk = -1e9
            var q = max(s, vi - 20)
            while (q <= vi) {
                if (envL[q] > pk) pk = envL[q]
                q++
            }
            val tdip = pk - envL[vi]
            if (h[1] - tdip >= HI_CONTRAST_DB) {
                val vt = envT[vi]
                if (vt - activeStart >= 0.06) return vt
            }
        }
        val totalHits = ArrayList<DoubleArray>()
        scanEnvValleys(envL, s, e, DIP_DB, RISE_DB, totalHits)
        if (totalHits.isNotEmpty()) {
            val vt = envT[totalHits[0][0].toInt()]
            if (vt - activeStart >= 0.06) return vt
        }
        // 能量突升：最近 0.25 s 内的最低电平 → 当前电平上跳 ≥3.5 dB，且明显高于当前音符均值
        val cur = envL[e]
        if (cur > SILENCE_DB + 3.0) {
            var minLv = 1e9
            var minI = -1
            var q = e - 1
            while (q >= s) {
                if (envT[e] - envT[q] > JUMP_WINDOW) break
                if (envL[q] < minLv) { minLv = envL[q]; minI = q }
                q--
            }
            if (minI >= 0 && cur - minLv >= JUMP_DB && cur - activeLevel >= 1.0) {
                val vt = envT[minI]
                if (vt - activeStart >= 0.06) return vt
            }
        }
        return null
    }

    private fun startNote(startSec: Double, midi: Int, cents: Double, level: Double, tEnd: Double) {
        activeStart = max(0.0, startSec)
        activeMidi = midi
        activeLast = tEnd
        activeLevel = level
        activeCents = cents
    }

    private fun finishActive(endSec: Double) {
        val s = activeStart
        val e = endSec
        if (s >= 0 && e - s >= 0.06) {
            synchronized(lock) {
                notes.add(
                    mapOf(
                        "startSec" to round3(s),
                        "endSec" to round3(e),
                        "midi" to activeMidi,
                        "cents" to round1(activeCents),
                        "levelDb" to round1(activeLevel)
                    )
                )
            }
        }
        activeStart = -1.0
        activeMidi = 0
        activeLast = -1.0
    }

    private fun round1(v: Double): Double = (v * 10.0).roundToInt() / 10.0
    private fun round2(v: Double): Double = (v * 100.0).roundToInt() / 100.0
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
                if (cmnd[i] < minV) {
                    minV = cmnd[i]
                    minI = i
                }
            }
            if (minI > 0 && minV < 0.36) bestTau = minI
        }
        if (bestTau <= 0) return 0.0 to 0.0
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
}