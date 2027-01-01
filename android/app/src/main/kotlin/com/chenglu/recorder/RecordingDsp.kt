package com.chenglu.recorder

import android.media.AudioFormat
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

/**
 * 0.2.3 录音台实时处理链：固定顺序 输入 → 增益 → 降噪（低延迟环境扩展/门限）→ EQ（高通 + 低/高架）→ 混响（低延迟 Schroeder）。
 * 原始音频另写一条 timeline，处理结果只在开启「保存处理结果」且存在启用模块时写入独立处理 timeline。
 */
data class ProcConfig(
    val totalEnabled: Boolean = true,
    val saveProcessed: Boolean = false,
    val gainEnabled: Boolean = false,
    val gainDb: Double = 0.0,
    val denoiseEnabled: Boolean = false,
    val denoiseLevel: Int = 1,
    val noiseFloorDb: Double? = null,
    val eqEnabled: Boolean = false,
    val eqHighpassHz: Double = 80.0,
    val eqLowShelfHz: Double = 200.0,
    val eqLowShelfDb: Double = 0.0,
    val eqHighShelfHz: Double = 6000.0,
    val eqHighShelfDb: Double = 0.0,
    val reverbEnabled: Boolean = false,
    val reverbMix: Double = 0.18,
    val reverbDecayMs: Double = 800.0,
    val reverbPredelayMs: Double = 15.0,
    val reverbSize: Double = 0.5,
    val inputIsBluetooth: Boolean = false,
) {
    val anyModuleEnabled: Boolean
        get() = gainEnabled || denoiseEnabled || eqEnabled || reverbEnabled

    /** 总开关关闭或所有模块旁通时，不处理、不保存处理版。 */
    val effective: Boolean
        get() = totalEnabled && anyModuleEnabled

    val shouldSaveProcessed: Boolean
        get() = effective && saveProcessed

    fun toMap(): Map<String, Any?> = linkedMapOf(
        "totalEnabled" to totalEnabled,
        "saveProcessed" to saveProcessed,
        "gain" to linkedMapOf("enabled" to gainEnabled, "db" to gainDb),
        "denoise" to linkedMapOf("enabled" to denoiseEnabled, "level" to denoiseLevel, "noiseFloorDb" to noiseFloorDb),
        "eq" to linkedMapOf(
            "enabled" to eqEnabled, "highpassHz" to eqHighpassHz,
            "lowShelfHz" to eqLowShelfHz, "lowShelfDb" to eqLowShelfDb,
            "highShelfHz" to eqHighShelfHz, "highShelfDb" to eqHighShelfDb,
        ),
        "reverb" to linkedMapOf(
            "enabled" to reverbEnabled, "mix" to reverbMix,
            "decayMs" to reverbDecayMs, "predelayMs" to reverbPredelayMs, "size" to reverbSize,
        ),
        "effective" to effective,
    )

    companion object {
        fun disabled(): ProcConfig = ProcConfig(totalEnabled = false, saveProcessed = false)

        private fun asMap(raw: Any?): Map<*, *>? = raw as? Map<*, *>

        fun parse(globalRaw: Any?, trackRaw: Any?, isBluetooth: Boolean): ProcConfig {
            val g = asMap(globalRaw)
            val t = asMap(trackRaw)
            fun pick(key: String): Any? = t?.get(key) ?: g?.get(key)
            fun sub(key: String): Map<*, *>? = asMap(pick(key))
            fun b(key: String, def: Boolean): Boolean = when (val v = pick(key)) {
                is Boolean -> v
                is Number -> v.toInt() != 0
                is String -> v == "true" || v == "1"
                else -> def
            }
            fun d(key: String, def: Double): Double = (pick(key) as? Number)?.toDouble() ?: def
            val gain = sub("gain")
            val dn = sub("denoise")
            val eq = sub("eq")
            val rv = sub("reverb")
            fun sb(m: Map<*, *>?, k: String, def: Boolean): Boolean = when (val v = m?.get(k)) {
                is Boolean -> v
                is Number -> v.toInt() != 0
                else -> def
            }
            fun sd(m: Map<*, *>?, k: String, def: Double): Double = (m?.get(k) as? Number)?.toDouble() ?: def
            val level = ((dn?.get("level") as? Number)?.toInt() ?: 1).coerceIn(1, 3)
            return ProcConfig(
                totalEnabled = b("totalEnabled", true),
                saveProcessed = b("saveProcessed", false),
                gainEnabled = sb(gain, "enabled", false),
                gainDb = sd(gain, "db", 0.0).coerceIn(-24.0, 36.0),
                denoiseEnabled = sb(dn, "enabled", false),
                denoiseLevel = level,
                noiseFloorDb = (dn?.get("noiseFloorDb") as? Number)?.toDouble()?.coerceIn(-90.0, -20.0),
                eqEnabled = sb(eq, "enabled", false),
                eqHighpassHz = sd(eq, "highpassHz", 80.0).coerceIn(20.0, 400.0),
                eqLowShelfHz = sd(eq, "lowShelfHz", 200.0).coerceIn(60.0, 600.0),
                eqLowShelfDb = sd(eq, "lowShelfDb", 0.0).coerceIn(-12.0, 12.0),
                eqHighShelfHz = sd(eq, "highShelfHz", 6000.0).coerceIn(2000.0, 12000.0),
                eqHighShelfDb = sd(eq, "highShelfDb", 0.0).coerceIn(-12.0, 12.0),
                reverbEnabled = sb(rv, "enabled", false),
                reverbMix = sd(rv, "mix", 0.18).coerceIn(0.0, 0.8),
                reverbDecayMs = sd(rv, "decayMs", 800.0).coerceIn(100.0, 3000.0),
                reverbPredelayMs = sd(rv, "predelayMs", 15.0).coerceIn(0.0, 80.0),
                reverbSize = sd(rv, "size", 0.5).coerceIn(0.1, 1.0),
                inputIsBluetooth = isBluetooth,
            )
        }
    }
}

/** 轻量线性相位无关的 RBJ biquad（每个声道独立状态）。 */
private class ProcBiquad(
    private val b0: Double, private val b1: Double, private val b2: Double,
    private val a1: Double, private val a2: Double,
) {
    private var x1 = 0.0
    private var x2 = 0.0
    private var y1 = 0.0
    private var y2 = 0.0

    fun process(x: Double): Double {
        val y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x
        y2 = y1; y1 = y
        return if (y.isFinite()) y else 0.0
    }

    companion object {
        fun highpass(sr: Int, freq: Double, q: Double = 0.7071): ProcBiquad {
            val f = freq.coerceIn(10.0, sr * 0.45)
            val w = 2.0 * PI * f / sr
            val cosW = cos(w)
            val alpha = sin(w) / (2.0 * q)
            val a0 = 1.0 + alpha
            return ProcBiquad(
                ((1.0 + cosW) / 2.0) / a0,
                -(1.0 + cosW) / a0,
                ((1.0 + cosW) / 2.0) / a0,
                (-2.0 * cosW) / a0,
                (1.0 - alpha) / a0,
            )
        }

        fun lowShelf(sr: Int, freq: Double, gainDb: Double, s: Double = 0.7): ProcBiquad {
            if (abs(gainDb) < 0.05) return ProcBiquad(1.0, 0.0, 0.0, 0.0, 0.0)
            val f = freq.coerceIn(30.0, sr * 0.4)
            val a = 10.0.pow(gainDb / 40.0)
            val w = 2.0 * PI * f / sr
            val cosW = cos(w)
            val alpha = sin(w) / 2.0 * kotlin.math.sqrt((a + 1.0 / a) * (1.0 / s - 1.0) + 2.0)
            val twoSqrtAAlpha = 2.0 * kotlin.math.sqrt(a) * alpha
            val a0 = (a + 1.0) + (a - 1.0) * cosW + twoSqrtAAlpha
            return ProcBiquad(
                (a * ((a + 1.0) - (a - 1.0) * cosW + twoSqrtAAlpha)) / a0,
                (2.0 * a * ((a - 1.0) - (a + 1.0) * cosW)) / a0,
                (a * ((a + 1.0) - (a - 1.0) * cosW - twoSqrtAAlpha)) / a0,
                (-2.0 * ((a - 1.0) + (a + 1.0) * cosW)) / a0,
                ((a + 1.0) + (a - 1.0) * cosW - twoSqrtAAlpha) / a0,
            )
        }

        fun highShelf(sr: Int, freq: Double, gainDb: Double, s: Double = 0.7): ProcBiquad {
            if (abs(gainDb) < 0.05) return ProcBiquad(1.0, 0.0, 0.0, 0.0, 0.0)
            val f = freq.coerceIn(500.0, sr * 0.42)
            val a = 10.0.pow(gainDb / 40.0)
            val w = 2.0 * PI * f / sr
            val cosW = cos(w)
            val alpha = sin(w) / 2.0 * kotlin.math.sqrt((a + 1.0 / a) * (1.0 / s - 1.0) + 2.0)
            val twoSqrtAAlpha = 2.0 * kotlin.math.sqrt(a) * alpha
            val a0 = (a + 1.0) - (a - 1.0) * cosW + twoSqrtAAlpha
            return ProcBiquad(
                (a * ((a + 1.0) + (a - 1.0) * cosW + twoSqrtAAlpha)) / a0,
                (-2.0 * a * ((a - 1.0) + (a + 1.0) * cosW)) / a0,
                (a * ((a + 1.0) + (a - 1.0) * cosW - twoSqrtAAlpha)) / a0,
                (2.0 * ((a - 1.0) - (a + 1.0) * cosW)) / a0,
                ((a + 1.0) - (a - 1.0) * cosW - twoSqrtAAlpha) / a0,
            )
        }
    }
}

/** 单声道低延迟混响：预延迟 + 4 梳状 + 2 全通（Schroeder）。 */
private class ProcReverb(sr: Int, decayMs: Double, predelayMs: Double, size: Double) {
    private val predelayMsActive = predelayMs > 0.5
    private val predelay = DoubleArray(max(1, (predelayMs * sr / 1000.0).toInt()))
    private var prePos = 0
    private val combDelay = doubleArrayOf(29.7, 37.1, 41.1, 43.7).map {
        max(8, (it * (0.65 + 0.7 * size) * sr / 1000.0).toInt())
    }
    private val combs = Array(4) { DoubleArray(combDelay[it]) }
    private val combPos = IntArray(4)
    private val combFb = DoubleArray(4) { i ->
        val delaySec = combDelay[i].toDouble() / sr
        (10.0.pow(-3.0 * delaySec / (decayMs / 1000.0))).coerceIn(0.05, 0.96)
    }
    private val combLp = DoubleArray(4)
    private val apDelay = doubleArrayOf(5.0, 1.7).map { max(4, (it * sr / 1000.0).toInt()) }
    private val aps = Array(2) { DoubleArray(apDelay[it]) }
    private val apPos = IntArray(2)

    fun process(x: Double): Double {
        var dryDelay = x
        if (predelay.isNotEmpty() && predelayMsActive) {
            val out = predelay[prePos]
            predelay[prePos] = x
            prePos = (prePos + 1) % predelay.size
            dryDelay = out
        }
        var sum = 0.0
        for (i in 0 until 4) {
            val idx = combPos[i]
            val y = combs[i][idx]
            combLp[i] = y * 0.7 + combLp[i] * 0.3
            combs[i][idx] = dryDelay + combLp[i] * combFb[i]
            combPos[i] = (idx + 1) % combs[i].size
            sum += y
        }
        sum *= 0.25
        for (i in 0 until 2) {
            val idx = apPos[i]
            val bufOut = aps[i][idx]
            val out = -sum + bufOut
            aps[i][idx] = sum + bufOut * 0.5
            apPos[i] = (idx + 1) % aps[i].size
            sum = out
        }
        return sum
    }
}

private class ProcChannel(sr: Int, cfg: ProcConfig) {
    private val gainLin = 10.0.pow((if (cfg.gainEnabled) cfg.gainDb else 0.0) / 20.0)
    private val dnActive = cfg.denoiseEnabled
    private val dnThresholdDb: Double = when (cfg.denoiseLevel) {
        1 -> -56.0
        2 -> -50.0
        else -> -44.0
    }.let { base -> (cfg.noiseFloorDb?.plus(6.0 + cfg.denoiseLevel * 2.0))?.coerceIn(-70.0, -32.0) ?: base }
    private val dnRatio = when (cfg.denoiseLevel) { 1 -> 1.6; 2 -> 2.2; else -> 3.0 }
    private val dnMaxCutDb = when (cfg.denoiseLevel) { 1 -> 8.0; 2 -> 14.0; else -> 20.0 }
    private val dnAttack = Math.exp(-1.0 / (0.005 * sr))
    private val dnRelease = Math.exp(-1.0 / (0.090 * sr))
    private var dnEnv = 0.0
    private var dnGrDb = 0.0
    private val eqActive = cfg.eqEnabled
    private val hp = if (eqActive) ProcBiquad.highpass(sr, cfg.eqHighpassHz) else null
    private val lowShelf = if (eqActive) ProcBiquad.lowShelf(sr, cfg.eqLowShelfHz, cfg.eqLowShelfDb) else null
    private val highShelf = if (eqActive) ProcBiquad.highShelf(sr, cfg.eqHighShelfHz, cfg.eqHighShelfDb) else null
    private val reverb = if (cfg.reverbEnabled) ProcReverb(sr, cfg.reverbDecayMs, cfg.reverbPredelayMs, cfg.reverbSize) else null
    private val reverbMix = cfg.reverbMix

    fun process(input: Double): Double {
        var x = input * gainLin
        if (dnActive) {
            val a = abs(x)
            dnEnv = if (a > dnEnv) a + (dnEnv - a) * dnAttack else a + (dnEnv - a) * dnRelease
            val envDb = 20.0 * log10(dnEnv + 1e-9)
            val targetGr = if (envDb < dnThresholdDb) {
                ((envDb - dnThresholdDb) * dnRatio).coerceIn(-dnMaxCutDb, 0.0)
            } else 0.0
            // 平滑增益变化，避免抽吸感过强
            dnGrDb += (targetGr - dnGrDb) * 0.004
            x *= 10.0.pow(dnGrDb / 20.0)
        }
        if (eqActive) {
            x = hp!!.process(x)
            x = lowShelf!!.process(x)
            x = highShelf!!.process(x)
        }
        if (reverb != null) {
            val wet = reverb.process(x)
            x = x * (1.0 - 0.25 * reverbMix) + wet * reverbMix * 1.25
        }
        return if (x.isFinite()) x.coerceIn(-1.2, 1.2) else 0.0
    }
}

class TrackProcessor(
    private val cfg: ProcConfig,
    private val sampleRate: Int,
    private val channels: Int,
    private val encoding: Int,
) {
    private val chans = Array(channels.coerceAtLeast(1)) { ProcChannel(sampleRate, cfg) }
    private val pcm = ProcPcm

    /** 处理一个采集块，返回与输入同长度、同编码的字节数组。 */
    fun processBlock(data: ByteArray, offset: Int, len: Int): ByteArray {
        val bps = ProcPcm.bytesPerSample(encoding)
        val frameBytes = bps * channels.coerceAtLeast(1)
        val frames = len / frameBytes
        val totalSamples = frames * channels.coerceAtLeast(1)
        if (totalSamples <= 0) return ByteArray(0)
        val input = ProcPcm.decode(data, offset, totalSamples, encoding)
        val out = FloatArray(totalSamples)
        var i = 0
        for (f in 0 until frames) {
            for (c in 0 until channels.coerceAtLeast(1)) {
                out[i] = chans[c].process(input[i].toDouble()).toFloat()
                i++
            }
        }
        return ProcPcm.encode(out, encoding)
    }
}

object ProcPcm {
    fun bytesPerSample(encoding: Int): Int = when (encoding) {
        AudioFormat.ENCODING_PCM_16BIT -> 2
        AudioFormat.ENCODING_PCM_24BIT_PACKED -> 3
        AudioFormat.ENCODING_PCM_32BIT, AudioFormat.ENCODING_PCM_FLOAT -> 4
        else -> 2
    }

    fun decode(data: ByteArray, offset: Int, sampleCount: Int, encoding: Int): FloatArray {
        val out = FloatArray(sampleCount)
        when (encoding) {
            AudioFormat.ENCODING_PCM_16BIT -> {
                var p = offset
                for (i in 0 until sampleCount) {
                    val lo = data[p].toInt() and 0xFF
                    val hi = data[p + 1].toInt()
                    out[i] = (((hi shl 8) or lo).toShort().toInt()) / 32768.0f
                    p += 2
                }
            }
            AudioFormat.ENCODING_PCM_24BIT_PACKED -> {
                var p = offset
                for (i in 0 until sampleCount) {
                    var v = (data[p].toInt() and 0xFF) or ((data[p + 1].toInt() and 0xFF) shl 8) or (data[p + 2].toInt() shl 16)
                    if (v and 0x800000 != 0) v = v or -0x1000000
                    out[i] = v / 8388608.0f
                    p += 3
                }
            }
            AudioFormat.ENCODING_PCM_FLOAT -> {
                val bb = ByteBuffer.wrap(data, offset, sampleCount * 4).order(ByteOrder.LITTLE_ENDIAN)
                for (i in 0 until sampleCount) out[i] = bb.float
            }
            AudioFormat.ENCODING_PCM_32BIT -> {
                val bb = ByteBuffer.wrap(data, offset, sampleCount * 4).order(ByteOrder.LITTLE_ENDIAN)
                for (i in 0 until sampleCount) out[i] = bb.int / 2147483648.0f
            }
            else -> {}
        }
        return out
    }

    fun encode(samples: FloatArray, encoding: Int): ByteArray {
        return when (encoding) {
            AudioFormat.ENCODING_PCM_16BIT -> {
                val out = ByteArray(samples.size * 2)
                var p = 0
                for (s0 in samples) {
                    val s = (s0.coerceIn(-1f, 1f) * 32767.0f).toInt().coerceIn(-32768, 32767)
                    out[p] = (s and 0xFF).toByte()
                    out[p + 1] = ((s shr 8) and 0xFF).toByte()
                    p += 2
                }
                out
            }
            AudioFormat.ENCODING_PCM_24BIT_PACKED -> {
                val out = ByteArray(samples.size * 3)
                var p = 0
                for (s0 in samples) {
                    val s = (s0.coerceIn(-1f, 1f) * 8388607.0f).toInt().coerceIn(-8388608, 8388607)
                    out[p] = (s and 0xFF).toByte()
                    out[p + 1] = ((s shr 8) and 0xFF).toByte()
                    out[p + 2] = ((s shr 16) and 0xFF).toByte()
                    p += 3
                }
                out
            }
            AudioFormat.ENCODING_PCM_FLOAT -> {
                val bb = ByteBuffer.allocate(samples.size * 4).order(ByteOrder.LITTLE_ENDIAN)
                for (s in samples) bb.putFloat(s.coerceIn(-1.0f, 1.0f))
                bb.array()
            }
            AudioFormat.ENCODING_PCM_32BIT -> {
                val bb = ByteBuffer.allocate(samples.size * 4).order(ByteOrder.LITTLE_ENDIAN)
                for (s in samples) bb.putInt((s.coerceIn(-1f, 1f) * 2147483647.0f).toInt())
                bb.array()
            }
            else -> ByteArray(0)
        }
    }
}
