package com.chenglu.recorder

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.sin

/**
 * 节拍器音频引擎（纯本地 DSP，无第三方依赖）。
 *
 * 用 AudioTrack 流式写入：每个细分拍写入一次「敲击」，随后写入静音把这一拍补齐。
 * AudioTrack.write 阻塞到缓冲区有空位，所以采样数即时钟 —— 不受 Dart Timer / 界面掉帧影响，
 * 也能在退到后台、锁屏（前台服务 + WakeLock）时继续走拍。
 */
object MetronomeEngine {
    const val RATE = 48000

    @Volatile var bpm: Double = 100.0
    @Volatile var beatsPerBar: Int = 4
    @Volatile var subdivision: Int = 1 // 1 = 每拍, 2 = 八分, 3 = 三连音, 4 = 十六分
    @Volatile var accent: Boolean = true
    @Volatile var volume: Double = 0.8
    @Volatile var sound: String = "wood"
    @Volatile var running: Boolean = false
    @Volatile var beatIndex: Int = 0
    @Volatile var subIndex: Int = 0
    @Volatile var tickCount: Long = 0L

    private var thread: Thread? = null
    @Volatile private var stopFlag = false
    private val lock = Any()

    fun startLoop() {
        synchronized(lock) {
            if (running && thread?.isAlive == true) return
            stopFlag = false
            running = true
            tickCount = 0L
            beatIndex = 0
            subIndex = 0
            thread = Thread({ loop() }, "voicemirror-metronome").apply {
                priority = Thread.MAX_PRIORITY
                start()
            }
        }
    }

    fun stopLoop() {
        synchronized(lock) {
            stopFlag = true
            running = false
            val t = thread
            thread = null
            try { t?.join(400) } catch (_: Throwable) { }
        }
    }

    private fun loop() {
        val minBuf = try {
            AudioTrack.getMinBufferSize(RATE, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT)
        } catch (_: Throwable) { 4096 }
        val bufBytes = maxOf(minBuf, 4096) * 2
        val track = try {
            AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build()
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(RATE)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .build()
                )
                .setBufferSizeInBytes(bufBytes)
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
        } catch (_: Throwable) {
            running = false
            return
        }
        try {
            track.play()
            val zeros = ShortArray(960)
            var sub = 0
            val clickCache = HashMap<String, ShortArray>()
            while (!stopFlag) {
                val v = (volume.coerceIn(0.0, 1.0)); 
                val subdiv = subdivision.coerceIn(1, 4)
                val interval = (RATE * 60.0 / bpm.coerceIn(20.0, 300.0) / subdiv).toInt().coerceAtLeast(1200)
                val beat = (sub / subdiv) % beatsPerBar.coerceIn(1, 12)
                val inBeat = sub % subdiv
                val isAccent = accent && beat == 0 && inBeat == 0
                val kind = when {
                    isAccent -> "accent"
                    inBeat == 0 -> "beat"
                    else -> "sub"
                }
                val key = "$sound-$kind-${v.coerceAtLeast(0.05)}"
                val click = clickCache.getOrPut(key) { makeClick(sound, kind, v) }
                var off = 0
                while (off < click.size && !stopFlag) {
                    val n = track.write(click, off, minOf(click.size - off, 2048))
                    if (n <= 0) break
                    off += n
                }
                var remain = interval - click.size
                while (remain > 0 && !stopFlag) {
                    val n = minOf(remain, zeros.size)
                    val w = track.write(zeros, 0, n)
                    if (w <= 0) break
                    remain -= w
                }
                beatIndex = beat
                subIndex = inBeat
                tickCount++
                sub++
                if (sub > 1000000) sub = 0
            }
        } catch (_: Throwable) {
            // 被系统打断（例如音频焦点丢失）时安静退出
        } finally {
            try { track.stop() } catch (_: Throwable) { }
            try { track.release() } catch (_: Throwable) { }
            running = false
        }
    }

    /** 生成一次敲击：不同音色 / 重音 / 普通拍 / 细分拍用不同频率与包络。 */
    private fun makeClick(sound: String, kind: String, vol: Double): ShortArray {
        val accentMul = when (kind) { "accent" -> 1.0; "beat" -> 0.72; else -> 0.42 }
        val freq = when (sound) {
            "beep" -> when (kind) { "accent" -> 1760.0; "beat" -> 1320.0; else -> 880.0 }
            "click" -> when (kind) { "accent" -> 2500.0; "beat" -> 1900.0; else -> 1400.0 }
            "drum" -> when (kind) { "accent" -> 190.0; "beat" -> 150.0; else -> 110.0 }
            "ping" -> when (kind) { "accent" -> 2200.0; "beat" -> 1650.0; else -> 1100.0 }
            else -> when (kind) { "accent" -> 1450.0; "beat" -> 1050.0; else -> 780.0 } // wood 木鱼
        }
        val decay = when (sound) {
            "drum" -> 26.0
            "click" -> 150.0
            "ping" -> 18.0
            else -> if (kind == "sub") 110.0 else 70.0
        }
        val dur = when (sound) {
            "drum" -> 4200
            "ping" -> 5200
            else -> 2600
        }
        val out = ShortArray(dur)
        var rnd = 1234567
        for (i in 0 until dur) {
            val t = i.toDouble() / RATE
            rnd = (rnd * 1103515245 + 12345) and 0x7fffffff
            val nz = rnd / 0x3fffffff - 1.0
            val tone = sin(2.0 * PI * freq * t) * 0.8 + sin(2.0 * PI * freq * 2.02 * t) * 0.2
            val env = exp(-t * decay)
            val attack = if (i < 24) i / 24.0 else 1.0
            var s = tone * env * attack
            if (sound == "click" || sound == "wood") {
                s += nz * 0.25 * exp(-t * 400.0)
            }
            var v = s * accentMul * vol * 0.85
            if (v > 1.0) v = 1.0
            if (v < -1.0) v = -1.0
            out[i] = (v * 32767.0).toInt().toShort()
        }
        return out
    }
}