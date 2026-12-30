package com.chenglu.recorder

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * 声屿音频处理 DSP（纯离线、无第三方依赖）。
 * 工作 PCM：Interleaved 16-bit ShortArray，声道 1 或 2。
 * 所有效果链参数来自工程 JSON，可被普通模式预设与专业模式自定义复用。
 */
object StudioDsp {

    const val TWO_PI = PI * 2.0

    // -----------------------------------------------------------------------
    // PCM 基础
    // -----------------------------------------------------------------------
    fun framesOf(pcm: ShortArray, channels: Int): Int = if (channels <= 0) 0 else pcm.size / channels

    fun toFloat(pcm: ShortArray): FloatArray = FloatArray(pcm.size) { pcm[it] / 32768f }

    fun toShort(src: FloatArray): ShortArray = ShortArray(src.size) {
        val v = src[it]
        val c = if (v.isNaN()) 0f else v.coerceIn(-1f, 1f)
        (c * 32767f).roundToInt().coerceIn(-32768, 32767).toShort()
    }

    fun slice(pcm: ShortArray, channels: Int, startFrame: Int, endFrame: Int): ShortArray {
        val total = framesOf(pcm, channels)
        val a = startFrame.coerceIn(0, total)
        val b = endFrame.coerceIn(a, total)
        return pcm.copyOfRange(a * channels, b * channels)
    }

    fun concat(a: ShortArray, b: ShortArray): ShortArray {
        val out = ShortArray(a.size + b.size)
        System.arraycopy(a, 0, out, 0, a.size)
        System.arraycopy(b, 0, out, a.size, b.size)
        return out
    }

    fun peakOf(pcm: ShortArray): Double {
        var p = 0
        for (v in pcm) {
            val a = abs(v.toInt())
            if (a > p) p = a
        }
        return p / 32768.0
    }

    fun rmsDb(pcm: ShortArray): Double {
        if (pcm.isEmpty()) return -120.0
        var s = 0.0
        for (v in pcm) { val x = v / 32768.0; s += x * x }
        return 20.0 * log10(sqrt(s / pcm.size) + 1e-12)
    }

    // -----------------------------------------------------------------------
    // 渐变 / 反相 / 声道
    // -----------------------------------------------------------------------
    fun fadePcm(pcm: ShortArray, channels: Int, fadeInFrames: Int, fadeOutFrames: Int): ShortArray {
        val frames = framesOf(pcm, channels)
        if (frames <= 0) return pcm
        val out = pcm.copyOf()
        val fi = fadeInFrames.coerceIn(0, frames)
        for (f in 0 until fi) {
            val g = f.toDouble() / max(1, fi)
            for (c in 0 until channels) {
                val idx = f * channels + c
                out[idx] = (out[idx] * g).roundToInt().coerceIn(-32768, 32767).toShort()
            }
        }
        val fo = fadeOutFrames.coerceIn(0, frames)
        for (f in 0 until fo) {
            val g = f.toDouble() / max(1, fo)
            val idxFrame = frames - 1 - f
            for (c in 0 until channels) {
                val idx = idxFrame * channels + c
                out[idx] = (out[idx] * g).roundToInt().coerceIn(-32768, 32767).toShort()
            }
        }
        return out
    }

    fun reversePcm(pcm: ShortArray, channels: Int): ShortArray {
        val frames = framesOf(pcm, channels)
        val out = ShortArray(pcm.size)
        for (f in 0 until frames) {
            for (c in 0 until channels) {
                out[f * channels + c] = pcm[(frames - 1 - f) * channels + c]
            }
        }
        return out
    }

    /** 立体声宽度：mid/side 中把 side 乘以 width（0=单声道，1=原样，2=加宽）。 */
    fun stereoWidth(pcm: ShortArray, channels: Int, width: Double): ShortArray {
        if (channels != 2) return pcm.copyOf()
        val w = width.coerceIn(0.0, 2.0)
        val out = ShortArray(pcm.size)
        val frames = framesOf(pcm, 2)
        for (f in 0 until frames) {
            val l = pcm[f * 2] / 32768.0
            val r = pcm[f * 2 + 1] / 32768.0
            val m = (l + r) * 0.5
            val s = (l - r) * 0.5 * w
            val nl = (m + s).coerceIn(-1.0, 1.0)
            val nr = (m - s).coerceIn(-1.0, 1.0)
            out[f * 2] = (nl * 32767.0).roundToInt().coerceIn(-32768, 32767).toShort()
            out[f * 2 + 1] = (nr * 32767.0).roundToInt().coerceIn(-32768, 32767).toShort()
        }
        return out
    }

    /** 中央声道提取 / 除背景：stereo 下 L' = center*M + side*S, R' = center*M - side*S。 */
    fun centerExtract(pcm: ShortArray, channels: Int, centerGain: Double, sideGain: Double): ShortArray {
        if (channels != 2) return pcm.copyOf()
        val out = ShortArray(pcm.size)
        val frames = framesOf(pcm, 2)
        for (f in 0 until frames) {
            val l = pcm[f * 2] / 32768.0
            val r = pcm[f * 2 + 1] / 32768.0
            val m = (l + r) * 0.5
            val s = (l - r) * 0.5
            val nl = (centerGain * m + sideGain * s).coerceIn(-1.0, 1.0)
            val nr = (centerGain * m - sideGain * s).coerceIn(-1.0, 1.0)
            out[f * 2] = (nl * 32767.0).roundToInt().coerceIn(-32768, 32767).toShort()
            out[f * 2 + 1] = (nr * 32767.0).roundToInt().coerceIn(-32768, 32767).toShort()
        }
        return out
    }

    /** 增益 + 峰值归一化 + 软限幅，统一在 float 上完成。 */
    fun gainNormalize(src: FloatArray, gainDb: Double, normalizeTargetDb: Double?): FloatArray {
        val out = FloatArray(src.size)
        var g = 10.0.pow(gainDb / 20.0)
        var peak = 0.0
        for (v in src) { val a = abs(v.toDouble()); if (a > peak) peak = a }
        if (normalizeTargetDb != null && peak > 1e-9) {
            val target = 10.0.pow(normalizeTargetDb.coerceIn(-24.0, 0.0) / 20.0)
            g = target / peak
        }
        val limit = 0.94
        for (i in src.indices) {
            var v = src[i] * g
            // 软限幅，避免硬削波
            if (v > limit) v = limit + (1.0 - limit) * kotlin.math.tanh((v - limit) / (1.0 - limit))
            if (v < -limit) v = -limit - (1.0 - limit) * kotlin.math.tanh((-v - limit) / (1.0 - limit))
            out[i] = v.toFloat().coerceIn(-1f, 1f)
        }
        return out
    }

    // -----------------------------------------------------------------------
    // Biquad（RBJ）
    // -----------------------------------------------------------------------
    internal class Bq(private val b0: Double, private val b1: Double, private val b2: Double, private val a1: Double, private val a2: Double) {
        private var z1 = 0.0
        private var z2 = 0.0
        fun process(x: Double): Double {
            val y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
        fun reset() { z1 = 0.0; z2 = 0.0 }

        companion object {
            fun peaking(fs: Int, f0: Double, q: Double, gainDb: Double): Bq {
                val a = 10.0.pow(gainDb / 40.0)
                val w0 = TWO_PI * f0 / fs
                val alpha = sin(w0) / (2.0 * q)
                val c = cos(w0)
                val a0 = 1 + alpha / a
                return Bq((1 + alpha * a) / a0, -2 * c / a0, (1 - alpha * a) / a0, -2 * c / a0, (1 - alpha / a) / a0)
            }
            fun lowShelf(fs: Int, f0: Double, gainDb: Double, s: Double = 0.8): Bq {
                val a = 10.0.pow(gainDb / 40.0)
                val w0 = TWO_PI * f0 / fs
                val c = cos(w0); val sw = sin(w0)
                val alpha = sw / 2.0 * sqrt((a + 1.0 / a) * (1.0 / s - 1.0) + 2.0)
                val beta = 2.0 * sqrt(a) * alpha
                val a0 = (a + 1) + (a - 1) * c + beta
                return Bq(
                    a * ((a + 1) - (a - 1) * c + beta) / a0,
                    2 * a * ((a - 1) - (a + 1) * c) / a0,
                    a * ((a + 1) - (a - 1) * c - beta) / a0,
                    -2 * ((a - 1) + (a + 1) * c) / a0,
                    ((a + 1) + (a - 1) * c - beta) / a0,
                )
            }
            fun highShelf(fs: Int, f0: Double, gainDb: Double, s: Double = 0.8): Bq {
                val a = 10.0.pow(gainDb / 40.0)
                val w0 = TWO_PI * f0 / fs
                val c = cos(w0); val sw = sin(w0)
                val alpha = sw / 2.0 * sqrt((a + 1.0 / a) * (1.0 / s - 1.0) + 2.0)
                val beta = 2.0 * sqrt(a) * alpha
                val a0 = (a + 1) - (a - 1) * c + beta
                return Bq(
                    a * ((a + 1) + (a - 1) * c + beta) / a0,
                    -2 * a * ((a - 1) + (a + 1) * c) / a0,
                    a * ((a + 1) + (a - 1) * c - beta) / a0,
                    2 * ((a - 1) - (a + 1) * c) / a0,
                    ((a + 1) - (a - 1) * c - beta) / a0,
                )
            }
            fun highpass(fs: Int, f0: Double, q: Double = 0.707): Bq {
                val w0 = TWO_PI * f0 / fs; val c = cos(w0); val alpha = sin(w0) / (2 * q)
                val a0 = 1 + alpha
                return Bq((1 + c) / 2 / a0, -(1 + c) / a0, (1 + c) / 2 / a0, -2 * c / a0, (1 - alpha) / a0)
            }
            fun lowpass(fs: Int, f0: Double, q: Double = 0.707): Bq {
                val w0 = TWO_PI * f0 / fs; val c = cos(w0); val alpha = sin(w0) / (2 * q)
                val a0 = 1 + alpha
                return Bq((1 - c) / 2 / a0, (1 - c) / a0, (1 - c) / 2 / a0, -2 * c / a0, (1 - alpha) / a0)
            }
            fun bandpass(fs: Int, f0: Double, q: Double = 1.0): Bq {
                val w0 = TWO_PI * f0 / fs; val c = cos(w0); val alpha = sin(w0) / (2.0 * q)
                val a0 = 1 + alpha
                return Bq(alpha / a0, 0.0, -alpha / a0, -2 * c / a0, (1 - alpha) / a0)
            }
            fun allpass(fs: Int, f0: Double, q: Double = 0.7): Bq {
                val w0 = TWO_PI * f0 / fs; val c = cos(w0); val alpha = sin(w0) / (2.0 * q)
                val a0 = 1 + alpha
                return Bq((1 - alpha) / a0, -2 * c / a0, (1 + alpha) / a0, -2 * c / a0, (1 - alpha) / a0)
            }
            fun lowShelfQ(fs: Int, f0: Double, gainDb: Double, q: Double = 0.7): Bq {
                val a = 10.0.pow(gainDb / 40.0)
                val w0 = TWO_PI * f0 / fs
                val c = cos(w0); val sw = sin(w0)
                val alpha = sw / (2.0 * q.coerceAtLeast(0.1))
                val beta = 2.0 * sqrt(a) * alpha
                val a0 = (a + 1) + (a - 1) * c + beta
                return Bq(
                    a * ((a + 1) - (a - 1) * c + beta) / a0,
                    2 * a * ((a - 1) - (a + 1) * c) / a0,
                    a * ((a + 1) - (a - 1) * c - beta) / a0,
                    -2 * ((a - 1) + (a + 1) * c) / a0,
                    ((a + 1) + (a - 1) * c - beta) / a0,
                )
            }
            fun highShelfQ(fs: Int, f0: Double, gainDb: Double, q: Double = 0.7): Bq {
                val a = 10.0.pow(gainDb / 40.0)
                val w0 = TWO_PI * f0 / fs
                val c = cos(w0); val sw = sin(w0)
                val alpha = sw / (2.0 * q.coerceAtLeast(0.1))
                val beta = 2.0 * sqrt(a) * alpha
                val a0 = (a + 1) - (a - 1) * c + beta
                return Bq(
                    a * ((a + 1) + (a - 1) * c + beta) / a0,
                    -2 * a * ((a - 1) + (a + 1) * c) / a0,
                    a * ((a + 1) + (a - 1) * c - beta) / a0,
                    2 * ((a - 1) - (a + 1) * c) / a0,
                    ((a + 1) - (a - 1) * c - beta) / a0,
                )
            }
            fun notch(fs: Int, f0: Double, q: Double = 30.0): Bq {
                val w0 = TWO_PI * f0 / fs; val c = cos(w0); val alpha = sin(w0) / (2 * q)
                val a0 = 1 + alpha
                return Bq(1 / a0, -2 * c / a0, 1 / a0, -2 * c / a0, (1 - alpha) / a0)
            }
        }
    }

    private fun applyFilters(ch: FloatArray, filters: List<Bq>) {
        if (filters.isEmpty()) return
        for (f in filters) {
            f.reset()
            for (i in ch.indices) ch[i] = f.process(ch[i].toDouble()).toFloat()
        }
    }

    // -----------------------------------------------------------------------
    // 效果链
    // -----------------------------------------------------------------------
    private fun num(map: Map<String, Any?>?, key: String, def: Double): Double = (map?.get(key) as? Number)?.toDouble() ?: def
    private fun bool(map: Map<String, Any?>?, key: String, def: Boolean): Boolean = (map?.get(key) as? Boolean) ?: def
    private fun str(map: Map<String, Any?>?, key: String, def: String): String = map?.get(key)?.toString() ?: def
    private fun sub(map: Map<String, Any?>?, key: String): Map<String, Any?>? =
        (map?.get(key) as? Map<*, *>)?.let { m -> m.entries.associate { it.key.toString() to it.value } }
    private fun subList(map: Map<String, Any?>?, key: String): List<Map<String, Any?>> =
        (map?.get(key) as? List<*>)?.mapNotNull { e -> (e as? Map<*, *>)?.entries?.associate { it.key.toString() to it.value } } ?: emptyList()

    private fun legacyBands(eq: Map<String, Any?>): List<Map<String, Any?>> {
        val list = ArrayList<Map<String, Any?>>()
        fun add(type: String, f: Double, g: Double, q: Double = 1.0) {
            if (abs(g) > 0.03) list.add(mapOf("enabled" to true, "type" to type, "freq" to f, "gainDb" to g, "q" to q, "slope" to 12.0, "channel" to "stereo"))
        }
        add("lowshelf", 120.0, num(eq, "lowShelfDb", 0.0), 0.7)
        add("bell", 300.0, num(eq, "lowMidDb", 0.0), 1.0)
        add("bell", 1000.0, num(eq, "midDb", 0.0), 1.0)
        add("bell", 3500.0, num(eq, "presenceDb", 0.0), 1.15)
        add("highshelf", 8000.0, num(eq, "airDb", 0.0), 0.7)
        return list
    }

    private fun biquadsFor(rate: Int, type: String, freq: Double, q: Double, gainDb: Double, slope: Double): List<Bq> {
        val f = freq.coerceIn(12.0, rate * 0.46)
        val qq = q.coerceIn(0.1, 36.0)
        val g = gainDb.coerceIn(-30.0, 30.0)
        return when (type.lowercase()) {
            "lowshelf" -> listOf(Bq.lowShelfQ(rate, f, g, qq))
            "highshelf" -> listOf(Bq.highShelfQ(rate, f, g, qq))
            "highpass", "lowpass" -> {
                val stages = when { slope >= 42.0 -> 4; slope >= 20.0 -> 2; else -> 1 }
                List(stages) { if (type.lowercase() == "highpass") Bq.highpass(rate, f, if (stages == 1) 0.707 else 0.707) else Bq.lowpass(rate, f, if (stages == 1) 0.707 else 0.707) }
            }
            "notch" -> listOf(Bq.notch(rate, f, qq))
            "bandpass" -> listOf(Bq.bandpass(rate, f, qq))
            "allpass" -> listOf(Bq.allpass(rate, f, qq))
            else -> if (abs(g) > 0.02) listOf(Bq.peaking(rate, f, qq, g)) else emptyList()
        }
    }

    private fun applyEqBand(chans: Array<FloatArray>, channels: Int, rate: Int, b: Map<String, Any?>) {
        if (!bool(b, "enabled", true)) return
        val type = str(b, "type", "bell")
        val freq = num(b, "freq", 1000.0)
        val q = num(b, "q", 1.0)
        val gain = num(b, "gainDb", 0.0)
        val slope = num(b, "slope", 12.0)
        val chan = str(b, "channel", "stereo")
        val frames = chans[0].size
        if (frames <= 0) return
        if (chan == "mid" || chan == "side") {
            if (channels != 2) return
            val target = FloatArray(frames)
            for (f in 0 until frames) {
                val l = chans[0][f].toDouble(); val r = chans[1][f].toDouble()
                target[f] = if (chan == "mid") ((l + r) * 0.5).toFloat() else ((l - r) * 0.5).toFloat()
            }
            val filters = biquadsFor(rate, type, freq, q, gain, slope)
            if (filters.isEmpty()) return
            applyFilters(target, filters)
            for (f in 0 until frames) {
                val l = chans[0][f].toDouble(); val r = chans[1][f].toDouble()
                val m = (l + r) * 0.5; val s = (l - r) * 0.5
                val nm: Double; val ns: Double
                if (chan == "mid") { nm = target[f].toDouble(); ns = s } else { nm = m; ns = target[f].toDouble() }
                chans[0][f] = (nm + ns).toFloat().coerceIn(-4f, 4f)
                chans[1][f] = (nm - ns).toFloat().coerceIn(-4f, 4f)
            }
            return
        }
        val targets = when (chan) {
            "left" -> if (channels == 2) listOf(0) else listOf(0)
            "right" -> if (channels == 2) listOf(1) else listOf(0)
            else -> (0 until channels).toList()
        }
        for (c in targets) {
            val filters = biquadsFor(rate, type, freq, q, gain, slope)
            applyFilters(chans[c], filters)
        }
    }

    /** chain 为空则原样返回；兼容旧版字段与新版完整机架参数。 */
    fun applyChain(pcm: ShortArray, channels: Int, rate: Int, chain: Map<String, Any?>?): ShortArray {
        if (chain.isNullOrEmpty()) return pcm.copyOf()
        val frames = framesOf(pcm, channels)
        if (frames <= 0) return pcm.copyOf()
        val chans = Array(channels) { c -> FloatArray(frames) { f -> pcm[f * channels + c] / 32768f } }

        // 0) DC / 极性
        if (bool(chain, "dcRemove", false)) {
            for (c in 0 until channels) {
                val a = exp(-TWO_PI * 5.0 / rate).toFloat()
                var x1 = 0f; var y1 = 0f
                for (i in 0 until frames) {
                    val x = chans[c][i]
                    val y = x - x1 + a * y1
                    chans[c][i] = y; x1 = x; y1 = y
                }
            }
        }
        if (bool(chain, "invertPolarity", false)) {
            for (c in 0 until channels) for (i in 0 until frames) chans[c][i] = -chans[c][i]
        }

        // 1) 去嗡声（新版 dehum：基频 + 可配置谐波数/Notch Q/混合；兼容旧 dehumHz）
        val dehumMap = sub(chain, "dehum")
        val oldDehum = num(chain, "dehumHz", 0.0)
        val dhBase = when {
            dehumMap != null && bool(dehumMap, "enabled", false) -> num(dehumMap, "baseHz", 50.0)
            oldDehum == 50.0 || oldDehum == 60.0 -> oldDehum
            else -> 0.0
        }
        if (dhBase >= 40.0) {
            val harmonics = (if (dehumMap != null) num(dehumMap, "harmonics", 4.0) else 2.0).toInt().coerceIn(1, 12)
            val q = if (dehumMap != null) num(dehumMap, "q", 30.0) else 28.0
            val mix = (if (dehumMap != null) num(dehumMap, "mix", 100.0) else 100.0) / 100.0
            val filters = ArrayList<Bq>()
            for (k in 1..harmonics) {
                val f = dhBase * k
                if (f < rate * 0.45) filters.add(Bq.notch(rate, f, q.coerceIn(5.0, 80.0)))
            }
            for (c in 0 until channels) {
                val dry = chans[c].copyOf()
                applyFilters(chans[c], filters)
                if (mix < 0.999) for (i in 0 until frames) chans[c][i] = (dry[i] * (1 - mix) + chans[c][i] * mix).toFloat()
            }
        }

        // 2) 低切 / 高切（旧版快捷字段）与参数 EQ
        val hp = num(chain, "highpassHz", 0.0)
        val lp = num(chain, "lowpassHz", 0.0)
        val eq = sub(chain, "eq")
        if (eq != null && bool(eq, "enabled", true)) {
            val bands = subList(eq, "bands").ifEmpty { legacyBands(eq) }
            for (b in bands) applyEqBand(chans, channels, rate, b)
            val outGain = num(eq, "outputGainDb", 0.0)
            if (abs(outGain) > 0.01) {
                val g = 10.0.pow(outGain / 20.0).toFloat()
                for (c in 0 until channels) for (i in 0 until frames) chans[c][i] = (chans[c][i] * g).coerceIn(-4f, 4f)
            }
        }
        if (hp > 10) {
            val filters = listOf(Bq.highpass(rate, hp.coerceIn(10.0, rate * 0.45), 0.707))
            for (c in 0 until channels) applyFilters(chans[c], filters)
        }
        if (lp > 100) {
            val filters = listOf(Bq.lowpass(rate, lp.coerceIn(100.0, rate * 0.45), 0.707))
            for (c in 0 until channels) applyFilters(chans[c], filters)
        }

        // 3) DeClick（瞬态爆音修复）
        val dc = sub(chain, "declick")
        if (dc != null && bool(dc, "enabled", false)) {
            val th = num(dc, "thresholdDb", -30.0).coerceIn(-80.0, -3.0)
            val width = (num(dc, "maxWidthMs", 1.5) * rate / 1000.0).toInt().coerceIn(1, 64)
            val strength = (num(dc, "strength", 80.0) / 100.0).coerceIn(0.0, 1.0)
            for (c in 0 until channels) chans[c] = declick(chans[c], th, width, strength)
        }

        // 4) DeNoise / DeReverb（频域）
        val dn = sub(chain, "denoise")
        if (dn != null && bool(dn, "enabled", false)) {
            val reductionDb = num(dn, "reductionDb", (num(dn, "strength", 40.0) * 0.45).coerceIn(3.0, 36.0)).coerceIn(0.0, 40.0)
            val floorDb = num(dn, "floorDb", -40.0).coerceIn(-70.0, -6.0)
            val smooth = (num(dn, "smooth", 50.0) / 100.0).coerceIn(0.0, 1.0)
            val mix = (num(dn, "mix", 100.0) / 100.0).coerceIn(0.0, 1.0)
            val sampleA = (num(dn, "noiseSampleStartSec", 0.0) * rate).toInt().coerceIn(0, max(0, frames - 1))
            val sampleB = (num(dn, "noiseSampleEndSec", 0.3) * rate).toInt().coerceIn(sampleA + 1, max(1, frames))
            val adaptive = str(dn, "mode", "print") == "adaptive"
            for (c in 0 until channels) {
                val dry = chans[c].copyOf()
                val wet = spectralGateEx(dry, rate, reductionDb, floorDb, smooth, 1.8, sampleA, sampleB, adaptive)
                for (i in 0 until frames) chans[c][i] = (dry[i] * (1 - mix) + wet[i] * mix).toFloat()
            }
        }
        val dr = sub(chain, "dereverb")
        if (dr != null && bool(dr, "enabled", false)) {
            val decay = (num(dr, "decay", 50.0) / 100.0).coerceIn(0.0, 1.0)
            val dryK = (num(dr, "dry", 60.0) / 100.0).coerceIn(0.0, 1.0)
            val reductionDb = 4.0 + decay * 14.0
            val floorDb = -18.0 - decay * 22.0
            for (c in 0 until channels) {
                val dry = chans[c].copyOf()
                // 对噪声底采用后段估计的谱门限；再与干声加权混合，作为可用的去混响近似
                val nA = (frames * 0.05).toInt().coerceAtLeast(0)
                val nB = (nA + (rate * 0.25).toInt()).coerceAtMost(frames)
                val wet = spectralGateEx(dry, rate, reductionDb, floorDb, 0.65, 1.6, nA, nB, true)
                for (i in 0 until frames) chans[c][i] = (dry[i] * dryK + wet[i] * (1.0 - dryK * 0.5)).toFloat().coerceIn(-2f, 2f)
            }
        }

        // 5) 中央提取 / 除背景（stereo only）
        val ce = sub(chain, "center")
        if (ce != null && bool(ce, "enabled", false) && channels == 2) {
            val cg = num(ce, "centerGain", 1.0).coerceIn(0.0, 2.0)
            val sg = num(ce, "sideGain", 0.0).coerceIn(0.0, 2.0)
            for (f in 0 until frames) {
                val l = chans[0][f].toDouble(); val r = chans[1][f].toDouble()
                val m = (l + r) * 0.5; val s = (l - r) * 0.5
                chans[0][f] = (cg * m + sg * s).coerceIn(-2.0, 2.0).toFloat()
                chans[1][f] = (cg * m - sg * s).coerceIn(-2.0, 2.0).toFloat()
            }
        }

        // 6) 立体声宽度
        if (channels == 2) {
            val width = num(chain, "stereoWidth", 1.0).coerceIn(0.0, 2.0)
            if (abs(width - 1.0) > 0.001) {
                for (f in 0 until frames) {
                    val l = chans[0][f].toDouble(); val r = chans[1][f].toDouble()
                    val m = (l + r) * 0.5; val s = (l - r) * 0.5 * width
                    chans[0][f] = (m + s).toFloat(); chans[1][f] = (m - s).toFloat()
                }
            }
        }

        // 7) De-esser（分频带/宽带齿音压制）
        val deEss = sub(chain, "deesser")
        if (deEss != null && bool(deEss, "enabled", false)) {
            val freq = num(deEss, "freqHz", 6500.0).coerceIn(3000.0, min(14000.0, rate * 0.42))
            val th = num(deEss, "thresholdDb", -28.0).coerceIn(-60.0, 0.0)
            val rangeDb = num(deEss, "rangeDb", 6.0).coerceIn(0.0, 18.0)
            val att = exp(-1.0 / (num(deEss, "attackMs", 2.0).coerceIn(0.2, 50.0) * 0.001 * rate))
            val rel = exp(-1.0 / (num(deEss, "releaseMs", 80.0).coerceIn(10.0, 500.0) * 0.001 * rate))
            val split = str(deEss, "mode", "split") != "wide"
            var env = 0.0
            val det = Array(channels) { c -> FloatArray(frames) }
            for (c in 0 until channels) {
                val copy = chans[c].copyOf()
                val bp = if (split) listOf(Bq.bandpass(rate, freq, 1.1)) else listOf(Bq.highpass(rate, freq * 0.75, 0.707))
                applyFilters(copy, bp)
                det[c] = copy
            }
            for (f in 0 until frames) {
                var peak = 0.0
                for (c in 0 until channels) { val v = abs(det[c][f].toDouble()); if (v > peak) peak = v }
                env = if (peak > env) att * env + (1 - att) * peak else rel * env + (1 - rel) * peak
                val db = 20.0 * log10(env + 1e-9)
                val over = (db - th).coerceAtLeast(0.0)
                val cutDb = -min(rangeDb, over)
                if (cutDb < -0.01) {
                    val g = 10.0.pow(cutDb / 20.0)
                    if (split) {
                        for (c in 0 until channels) chans[c][f] = (chans[c][f] - det[c][f] * (1.0 - g)).toFloat()
                    } else {
                        for (c in 0 until channels) chans[c][f] = (chans[c][f] * g).toFloat()
                    }
                }
            }
            if (bool(deEss, "listen", false)) for (c in 0 until channels) for (i in 0 until frames) chans[c][i] = det[c][i]
        }

        // 8) Chorus（合唱/镶边）
        val ch = sub(chain, "chorus")
        if (ch != null && bool(ch, "enabled", false)) {
            val mix = (num(ch, "mix", 25.0) / 100.0).coerceIn(0.0, 1.0)
            val depthMs = num(ch, "depthMs", 3.0).coerceIn(0.0, 20.0)
            val delayMs = num(ch, "delayMs", 12.0).coerceIn(1.0, 50.0)
            val rateHz = num(ch, "rateHz", 0.8).coerceIn(0.01, 10.0)
            for (c in 0 until channels) {
                val dry = chans[c].copyOf()
                val bufLen = ((delayMs + depthMs + 5.0) * rate / 1000.0).toInt().coerceAtLeast(64) + 4
                val buf = FloatArray(bufLen)
                var pos = 0
                val phaseOff = if (c == 1) PI else 0.0
                for (f in 0 until frames) {
                    buf[pos] = dry[f]
                    val lfo = (sin(TWO_PI * rateHz * f / rate + phaseOff) + 1.0) * 0.5
                    val dSamples = (delayMs + depthMs * lfo) * rate / 1000.0
                    var read = pos - dSamples
                    while (read < 0) read += bufLen
                    val i0 = floor(read).toInt() % bufLen
                    val i1 = (i0 + 1) % bufLen
                    val fr = (read - floor(read)).toFloat()
                    val wet = buf[i0] * (1 - fr) + buf[i1] * fr
                    chans[c][f] = (dry[f] * (1.0 - mix).toFloat() + wet * mix.toFloat()).coerceIn(-2f, 2f)
                    pos = (pos + 1) % bufLen
                }
            }
        }

        // 9) 压缩器（knee / RMS / HPF 侧链 / 并联混合）
        val comp = sub(chain, "compressor")
        if (comp != null && bool(comp, "enabled", false)) {
            val th = num(comp, "thresholdDb", -20.0).coerceIn(-60.0, 0.0)
            val ratio = num(comp, "ratio", 3.0).coerceIn(1.0, 20.0)
            val knee = num(comp, "kneeDb", 6.0).coerceIn(0.0, 24.0)
            val attackMs = num(comp, "attackMs", 10.0).coerceIn(0.1, 200.0)
            val releaseMs = num(comp, "releaseMs", 120.0).coerceIn(10.0, 2000.0)
            val makeup = num(comp, "makeupDb", 0.0).coerceIn(-12.0, 24.0)
            val mix = (num(comp, "mix", 100.0) / 100.0).coerceIn(0.0, 1.0)
            val hpf = num(comp, "hpfHz", 80.0)
            val rmsMode = str(comp, "detector", "rms") == "rms"
            val attCoef = exp(-1.0 / (attackMs * 0.001 * rate))
            val relCoef = exp(-1.0 / (releaseMs * 0.001 * rate))
            val sc = Array(channels) { c -> chans[c].copyOf() }
            if (hpf > 20) {
                val filters = listOf(Bq.highpass(rate, hpf.coerceIn(20.0, rate * 0.3), 0.707))
                for (c in 0 until channels) applyFilters(sc[c], filters)
            }
            var env = 0.0
            var rmsEnv = 0.0
            for (f in 0 until frames) {
                var a = 0.0
                for (c in 0 until channels) { val v = abs(sc[c][f].toDouble()); if (v > a) a = v }
                val detector = if (rmsMode) {
                    rmsEnv = attCoef * rmsEnv + (1 - attCoef) * (a * a)
                    sqrt(rmsEnv.coerceAtLeast(0.0))
                } else a
                env = if (detector > env) attCoef * env + (1 - attCoef) * detector else relCoef * env + (1 - relCoef) * detector
                val db = 20.0 * log10(env + 1e-9)
                val over = db - th
                val slope = 1.0 - 1.0 / ratio
                val gainDb = when {
                    over <= -knee / 2.0 -> 0.0
                    over >= knee / 2.0 -> -(over * slope)
                    knee > 1e-6 -> {
                        val x = over + knee / 2.0
                        -(slope * x * x / (2.0 * knee))
                    }
                    else -> 0.0
                }
                val g = 10.0.pow((gainDb + makeup) / 20.0).toFloat()
                for (c in 0 until channels) chans[c][f] = (chans[c][f] * (1 - mix) + chans[c][f] * g * mix).toFloat()
            }
        }

        // 10) 噪声门 / 扩展器
        val gate = sub(chain, "gate")
        if (gate != null && bool(gate, "enabled", false)) {
            val th = num(gate, "thresholdDb", -45.0).coerceIn(-80.0, 0.0)
            val rangeDb = num(gate, "rangeDb", -40.0).coerceIn(-80.0, 0.0)
            val ratio = num(gate, "ratio", 2.0).coerceIn(1.0, 10.0)
            val att = exp(-1.0 / (num(gate, "attackMs", 2.0).coerceIn(0.01, 50.0) * 0.001 * rate))
            val holdFrames = (num(gate, "holdMs", 50.0) * 0.001 * rate).toInt().coerceAtLeast(0)
            val rel = exp(-1.0 / (num(gate, "releaseMs", 120.0).coerceIn(10.0, 2000.0) * 0.001 * rate))
            val hyst = num(gate, "hysteresisDb", 3.0).coerceIn(0.0, 12.0)
            var env = 0.0
            var gain = 1.0
            var hold = 0
            var open = false
            val rangeGain = 10.0.pow(rangeDb / 20.0)
            for (f in 0 until frames) {
                var peak = 0.0
                for (c in 0 until channels) { val v = abs(chans[c][f].toDouble()); if (v > peak) peak = v }
                env = 0.95 * env + 0.05 * peak
                val db = 20.0 * log10(env + 1e-9)
                if (db > th) { open = true; hold = holdFrames } else if (db < th - hyst) {
                    if (hold > 0) hold-- else open = false
                }
                val target = if (open) 1.0 else if (db < th) {
                    val under = th - db
                    max(rangeGain, 10.0.pow((-under * (ratio - 1.0)).coerceIn(rangeDb, 0.0) / 20.0))
                } else 1.0
                gain = if (target < gain) att * gain + (1 - att) * target else rel * gain + (1 - rel) * target
                for (c in 0 until channels) chans[c][f] = (chans[c][f] * gain).toFloat()
            }
        }

        // 11) 混响（Schroeder + 预延迟/阻尼/房间大小/独立干湿增益）
        val rv = sub(chain, "reverb")
        if (rv != null && bool(rv, "enabled", false)) {
            val mix = (num(rv, "mix", 20.0) / 100.0).coerceIn(0.0, 1.0)
            val decaySec = num(rv, "decaySec", 1.6).coerceIn(0.1, 10.0)
            val preDelay = (num(rv, "preDelayMs", 0.0) * rate / 1000.0).toInt().coerceIn(0, rate)
            val damp = (num(rv, "damping", 40.0) / 100.0).coerceIn(0.0, 1.0)
            val size = num(rv, "size", 0.5).coerceIn(0.1, 1.0)
            val dryDb = num(rv, "dryDb", 0.0).coerceIn(-60.0, 6.0)
            val wetDb = num(rv, "wetDb", 0.0).coerceIn(-60.0, 6.0)
            val dryGain = 10.0.pow(dryDb / 20.0)
            val wetGain = 10.0.pow(wetDb / 20.0)
            // 干湿控制二选一：链里显式给了 Dry/Wet 独立增益就用它（专业干湿系统），
            // 否则回退到旧的 mix 百分比，兼容早前保存的预设。
            val hasDryWet = rv.containsKey("dryDb") || rv.containsKey("wetDb")
            for (c in 0 until channels) {
                var dry = chans[c]
                if (preDelay > 0) {
                    val shifted = FloatArray(frames)
                    for (i in preDelay until frames) shifted[i] = dry[i - preDelay]
                    dry = shifted
                }
                val wet = schroeder(dry, rate, decaySec, size, c)
                // 高频阻尼：一阶低通平滑
                if (damp > 0.01) {
                    val a = (1.0 - damp * 0.85).toFloat()
                    var z = 0f
                    for (i in 0 until frames) { z = a * z + (1 - a) * wet[i]; wet[i] = z }
                }
                val dG = if (hasDryWet) dryGain else (1.0 - mix)
                val wG = if (hasDryWet) wetGain else mix
                for (i in 0 until frames) chans[c][i] = (chans[c][i] * dG + wet[i] * wG).toFloat().coerceIn(-2f, 2f)
            }
        }

        // 失真 / 过载（soft=tanh 软削波 / hard=硬削波 / overdrive=温和过载；drive 驱动、tone 高频衰减、mix 干湿）
        val dist = sub(chain, "distortion")
        if (dist != null && bool(dist, "enabled", false)) {
            val drive = (num(dist, "drive", 30.0) / 100.0).coerceIn(0.0, 1.0)
            val tone = (num(dist, "tone", 50.0) / 100.0).coerceIn(0.0, 1.0)
            val mix = (num(dist, "mix", 100.0) / 100.0).coerceIn(0.0, 1.0)
            val mode = str(dist, "mode", "soft")
            val g = 1.0 + drive * 12.0
            for (c in 0 until channels) {
                val dry = chans[c].copyOf()
                if (tone < 0.999) {
                    val a = tone.coerceIn(0.04, 0.999).toFloat()
                    var z = 0f
                    for (i in 0 until frames) { z = a * z + (1 - a) * dry[i]; dry[i] = z }
                }
                for (i in 0 until frames) {
                    var v = (dry[i] * g).toDouble()
                    v = when (mode) {
                        "hard" -> v.coerceIn(-1.0, 1.0)
                        "overdrive" -> v / (1.0 + abs(v))
                        else -> kotlin.math.tanh(v)
                    }
                    chans[c][i] = (chans[c][i] * (1 - mix).toFloat() + v * mix).toFloat().coerceIn(-2f, 2f)
                }
            }
        }

        // 延迟 / 回声（timeMs 延迟、feedback 反馈、mix 干湿）
        val dly = sub(chain, "delay")
        if (dly != null && bool(dly, "enabled", false)) {
            val timeMs = num(dly, "timeMs", 300.0).coerceIn(20.0, 2000.0)
            val feedback = (num(dly, "feedback", 30.0) / 100.0).coerceIn(0.0, 0.95)
            val mix = (num(dly, "mix", 25.0) / 100.0).coerceIn(0.0, 1.0)
            val dSamples = (timeMs * rate / 1000.0).roundToInt().coerceAtLeast(1)
            for (c in 0 until channels) {
                val buf = FloatArray(dSamples + 1)
                var pos = 0
                for (f in 0 until frames) {
                    val inV = chans[c][f]
                    val delayed = buf[pos]
                    buf[pos] = (inV + delayed * feedback).toFloat().coerceIn(-2f, 2f)
                    chans[c][f] = (inV * (1 - mix).toFloat() + delayed * mix.toFloat()).coerceIn(-2f, 2f)
                    pos = (pos + 1) % buf.size
                }
            }
        }

        // 颤音（幅度 LFO 调制）
        val trem = sub(chain, "tremolo")
        if (trem != null && bool(trem, "enabled", false)) {
            val rateHz = num(trem, "rateHz", 5.0).coerceIn(0.1, 20.0)
            val depth = (num(trem, "depth", 60.0) / 100.0).coerceIn(0.0, 1.0)
            for (f in 0 until frames) {
                val lfo = (1.0 - depth * 0.5 * (1.0 - sin(TWO_PI * rateHz * f / rate))).toFloat()
                for (c in 0 until channels) chans[c][f] = (chans[c][f] * lfo).toFloat()
            }
        }

        // 相位（多级一阶全通 + LFO 扫频；stages 级数、feedback 反馈、mix 干湿）
        val ph = sub(chain, "phaser")
        if (ph != null && bool(ph, "enabled", false)) {
            val rateHz = num(ph, "rateHz", 0.5).coerceIn(0.05, 5.0)
            val depth = (num(ph, "depth", 70.0) / 100.0).coerceIn(0.0, 1.0)
            val feedback = (num(ph, "feedback", 40.0) / 100.0).coerceIn(0.0, 0.9)
            val mix = (num(ph, "mix", 40.0) / 100.0).coerceIn(0.0, 1.0)
            val stages = num(ph, "stages", 4.0).toInt().coerceIn(2, 12)
            val centerHz = 900.0
            val sweepHz = 700.0 * depth
            for (c in 0 until channels) {
                val dry = chans[c].copyOf()
                val zIn = DoubleArray(stages)
                val zOut = DoubleArray(stages)
                var fb = 0.0
                for (f in 0 until frames) {
                    val lfo = (sin(TWO_PI * rateHz * f / rate) + 1.0) * 0.5
                    val fc = (centerHz - sweepHz + 2.0 * sweepHz * lfo).coerceIn(80.0, rate * 0.45)
                    val w = 2.0 * PI * fc / rate
                    val t = kotlin.math.tan(w / 2.0)
                    val alpha = (1.0 - t) / (1.0 + t)
                    var x = dry[f] + fb * feedback
                    for (s in 0 until stages) {
                        val y = alpha * x + zIn[s] - alpha * zOut[s]
                        zIn[s] = x
                        zOut[s] = y
                        x = y
                    }
                    fb = x
                    chans[c][f] = (dry[f] * (1 - mix).toFloat() + x.toFloat() * mix.toFloat()).coerceIn(-2f, 2f)
                }
            }
        }

        // 12) 前置增益
        val gainDb = num(chain, "gainDb", 0.0).coerceIn(-48.0, 48.0)
        var g = 10.0.pow(gainDb / 20.0)
        for (c in 0 until channels) for (i in 0 until frames) chans[c][i] = (chans[c][i] * g).toFloat().coerceIn(-8f, 8f)

        // 13) 峰值归一化目标
        val normMap = sub(chain, "normalize")
        if (normMap != null && bool(normMap, "enabled", false)) {
            val target = 10.0.pow(num(normMap, "targetDb", -1.0).coerceIn(-60.0, 0.0) / 20.0)
            var peak = 0.0
            for (c in 0 until channels) for (v in chans[c]) { val a = abs(v.toDouble()); if (a > peak) peak = a }
            if (peak > 1e-9) {
                g = target / peak
                for (c in 0 until channels) for (i in 0 until frames) chans[c][i] = (chans[c][i] * g).toFloat()
            }
        }

        // 14) 限幅器 / 最终保护
        val lim = sub(chain, "limiter")
        val limiterOn = lim != null && bool(lim, "enabled", false)
        val ceil = if (limiterOn) 10.0.pow(num(lim, "ceilingDb", -1.0).coerceIn(-12.0, 0.0) / 20.0) else 0.98
        if (limiterOn) {
            val relMs = num(lim, "releaseMs", 100.0).coerceIn(1.0, 1000.0)
            val lookMs = num(lim, "lookaheadMs", 4.0).coerceIn(0.0, 10.0)
            val relCoef = exp(-1.0 / (relMs * 0.001 * rate))
            val look = (lookMs * 0.001 * rate).toInt().coerceIn(0, 2048)
            for (c in 0 until channels) {
                val src = chans[c]
                val outCh = FloatArray(frames)
                var gainEnv = 1.0
                // 前视：用未来 look 帧内峰值决定当前帧增益
                for (f in 0 until frames) {
                    var peak = 0.0
                    val end = min(frames - 1, f + look)
                    val tp = bool(lim, "truePeak", true)
                    for (j in f..end) {
                        val a = abs(src[j].toDouble()); if (a > peak) peak = a
                        if (tp && j < frames - 1) {
                            // 4 倍过采样近似真峰值（Catmull-Rom 插值），减少样点间峰值漏检
                            val p0 = src[if (j > 0) j - 1 else 0].toDouble()
                            val p1 = src[j].toDouble()
                            val p2 = src[j + 1].toDouble()
                            val p3 = src[if (j + 2 < frames) j + 2 else frames - 1].toDouble()
                            for (k in 1..3) {
                                val t = k / 4.0
                                val v = 0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t + (-p0 + 3 * p1 - 3 * p2 + p3) * t * t * t)
                                if (abs(v) > peak) peak = abs(v)
                            }
                        }
                    }
                    val need = if (peak > ceil) ceil / peak else 1.0
                    gainEnv = if (need < gainEnv) need else relCoef * gainEnv + (1 - relCoef) * need
                    var v = src[f] * gainEnv
                    if (v > ceil) v = ceil
                    if (v < -ceil) v = -ceil
                    outCh[f] = v.toFloat()
                }
                // 延迟补偿（使前视时间对齐；无前视时无延迟）
                if (look > 0) {
                    for (i in 0 until frames) chans[c][i] = if (i >= look) outCh[i - look] else 0f
                } else chans[c] = outCh
            }
        }

        val out = ShortArray(pcm.size)
        val ditherOn = bool(chain, "dither", false) || num(sub(chain, "normalize"), "dither", 0.0) >= 0.5
        var rng = 0x1234567
        for (f in 0 until frames) {
            for (c in 0 until channels) {
                var v: Double = chans[c][f].toDouble()
                if (!limiterOn) {
                    val limit = 0.94
                    if (v > limit) v = limit + (1.0 - limit) * kotlin.math.tanh((v - limit) / (1.0 - limit))
                    if (v < -limit) v = -limit - (1.0 - limit) * kotlin.math.tanh((-v - limit) / (1.0 - limit))
                } else {
                    if (v > ceil) v = ceil
                    if (v < -ceil) v = -ceil
                }
                if (ditherOn) {
                    // TPDF 抖动（±1 LSB 三角分布），降低 16bit 截断带来的量化失真
                    rng = rng * 1103515245 + 12345
                    val r1 = ((rng ushr 16) and 0x7fff) / 32768.0
                    rng = rng * 1103515245 + 12345
                    val r2 = ((rng ushr 16) and 0x7fff) / 32768.0
                    v += (r1 - r2) / 32768.0
                }
                out[f * channels + c] = (v.coerceIn(-1.0, 1.0) * 32767.0).roundToInt().coerceIn(-32768, 32767).toShort()
            }
        }
        return out
    }

    /** 扩展谱门限：支持降噪量 dB、谱底、平滑、噪声采样区间与自适应模式。 */
    private fun spectralGateEx(input: FloatArray, rate: Int, reductionDb: Double, floorDb: Double, smooth: Double, overSub: Double, nA: Int, nB: Int, adaptive: Boolean): FloatArray {
        val n = input.size
        if (n < 512 || reductionDb <= 0.01) return input.copyOf()
        val win = 2048
        val hop = 512
        val padded = FloatArray(n + win * 2)
        System.arraycopy(input, 0, padded, win, n)
        val window = FloatArray(win) { (0.5 - 0.5 * cos(TWO_PI * it / (win - 1))).toFloat() }
        val half = win / 2
        val re = DoubleArray(win); val im = DoubleArray(win)
        val noiseMag = DoubleArray(half + 1)
        // 噪声样本：样本区间最大 2 秒；不足则用开头/最安静片段近似
        val sA = nA.coerceIn(0, max(0, n - 1))
        val sB = nB.coerceIn(sA + 1, max(1, min(n, sA + rate * 2)))
        if (adaptive) {
            // 自适应：取最小能量的 8 帧平均
            val frames = max(1, (n - win) / hop)
            val energies = DoubleArray(frames) { fr ->
                val st = fr * hop
                var e = 0.0
                for (i in 0 until win) { val v = padded[st + i].toDouble(); e += v * v }
                e
            }
            val idx = energies.indices.sortedBy { energies[it] }.take(min(8, frames))
            val framesToUse = max(1, idx.size)
            for (fr in idx) {
                val start = fr * hop
                for (i in 0 until win) { re[i] = padded[start + i] * window[i].toDouble(); im[i] = 0.0 }
                AudioLab.LabFft.fft(re, im, false)
                for (k in 0..half) noiseMag[k] += hypot(re[k], im[k])
            }
            for (k in noiseMag.indices) noiseMag[k] /= framesToUse
        } else {
            val segFrames = ((sB - sA) / hop).coerceIn(1, max(1, 40))
            for (fr in 0 until segFrames) {
                val start = win + sA + fr * hop
                for (i in 0 until win) {
                    val idx = start + i
                    re[i] = if (idx in padded.indices) padded[idx].toDouble() * window[i] else 0.0
                    im[i] = 0.0
                }
                AudioLab.LabFft.fft(re, im, false)
                for (k in 0..half) noiseMag[k] += hypot(re[k], im[k])
            }
            for (k in noiseMag.indices) noiseMag[k] /= segFrames
        }
        val minGain = 10.0.pow(-reductionDb / 20.0)
        val floorLin = 10.0.pow(floorDb.coerceIn(-80.0, -3.0) / 20.0)
        val out = FloatArray(padded.size)
        val norm = FloatArray(padded.size)
        val prevGain = DoubleArray(half + 1) { 1.0 }
        val frames = (padded.size - win) / hop + 1
        val sm = smooth.coerceIn(0.0, 0.95)
        for (fr in 0 until frames) {
            val start = fr * hop
            for (i in 0 until win) { re[i] = padded[start + i] * window[i].toDouble(); im[i] = 0.0 }
            AudioLab.LabFft.fft(re, im, false)
            for (k in 0..half) {
                val mag = hypot(re[k], im[k])
                val noise = noiseMag[k] * overSub
                val snr = if (mag > 1e-9) (mag / (noise + 1e-9)).coerceAtLeast(1e-6) else 1e-6
                // Wiener 风格：先验 SNR 近似，再限制最大衰减
                val wiener = (1.0 - (noise * noise) / (mag * mag + 1e-12)).coerceIn(0.0, 1.0)
                var g = if (snr > 1.0) wiener.coerceAtLeast(minGain) else floorLin
                g = g.coerceIn(floorLin, 1.0)
                val smoothGain = prevGain[k] * sm + g * (1.0 - sm)
                prevGain[k] = smoothGain
                re[k] *= smoothGain; im[k] *= smoothGain
                if (k in 1 until half) { re[win - k] *= smoothGain; im[win - k] *= smoothGain }
            }
            AudioLab.LabFft.fft(re, im, true)
            for (i in 0 until win) {
                val idx = start + i
                if (idx < out.size) {
                    out[idx] += (re[i] * window[i]).toFloat()
                    norm[idx] += window[i] * window[i]
                }
            }
        }
        val res = FloatArray(n)
        for (i in 0 until n) {
            val idx = win + i
            res[i] = if (idx < out.size && norm[idx] > 1e-3f) (out[idx] / norm[idx]).coerceIn(-1f, 1f) else input[i]
        }
        return res
    }

    /** 检测爆音并用局部中值/线性插值替换。 */
    private fun declick(input: FloatArray, thresholdDb: Double, maxWidth: Int, strength: Double): FloatArray {
        val n = input.size
        if (n < 9) return input.copyOf()
        val out = input.copyOf()
        val th = 10.0.pow(thresholdDb / 20.0).toFloat()
        val w = maxWidth.coerceIn(1, 64)
        var i = 1
        while (i < n - 1) {
            val local = (input[i - 1] + input[i + 1]) * 0.5f
            val dev = abs(input[i] - local)
            if (dev > th * 0.35f && abs(input[i]) > th * 0.5f) {
                var j = i
                var cnt = 0
                while (j < n - 1 && cnt < w && abs(input[j]) > th * 0.35f) { j++; cnt++ }
                if (cnt in 1..w) {
                    val before = if (i > 0) input[i - 1] else 0f
                    val afterIdx = j.coerceAtMost(n - 1)
                    val after = input[afterIdx]
                    for (k in i until j) {
                        val t = (k - i + 1).toFloat() / (j - i + 1).toFloat()
                        val target = before * (1 - t) + after * t
                        out[k] = input[k] * (1 - strength).toFloat() + target * strength.toFloat()
                    }
                    i = j
                    continue
                }
            }
            i++
        }
        return out
    }

    private fun schroeder(dry: FloatArray, rate: Int, decaySec: Double, size: Double, channel: Int): FloatArray {
        val n = dry.size
        val combBase = intArrayOf(1116, 1188, 1277, 1356).map { (it * size * rate / 44100.0).toInt().coerceAtLeast(32) }
        val apBase = intArrayOf(225, 556).map { (it * size * rate / 44100.0).toInt().coerceAtLeast(16) }
        val combs = Array(4) { i ->
            val len = combBase[i] + channel * 23
            FloatArray(len) to DoubleArray(len)
        }
        val allpasses = Array(2) { i -> FloatArray(apBase[i] + channel * 11) to IntArray(1) }
        val out = FloatArray(n)
        val fb = DoubleArray(4) { i ->
            val delaySec = combBase[i].toDouble() / rate
            (10.0).pow((-3.0 * delaySec / decaySec)).coerceIn(0.0, 0.98)
        }
        var wetSum = 0.0
        for (i in 0 until n) {
            val x = dry[i].toDouble()
            var acc = 0.0
            for (k in 0 until 4) {
                val (buf, _) = combs[k]
                val idx = i % buf.size
                val y = buf[idx].toDouble()
                buf[idx] = (x + y * fb[k]).toFloat()
                acc += y
            }
            acc *= 0.25
            for (k in 0 until 2) {
                val (buf, _) = allpasses[k]
                val idx = i % buf.size
                val buffered = buf[idx].toDouble()
                val y = -0.5 * acc + buffered
                buf[idx] = (acc + 0.5 * y).toFloat()
                acc = y
            }
            wetSum += acc
            out[i] = acc.toFloat().coerceIn(-1f, 1f)
        }
        return out
    }

    /** 频域谱门限降噪。噪声样本 = 开头至多 0.3 秒；strength 0..1。 */
    private fun spectralGate(input: FloatArray, rate: Int, strength: Double, stereoLinking: Boolean): FloatArray {
        val n = input.size
        if (n < 2048 || strength <= 0.001) return input
        val win = 1024
        val hop = 256
        val padded = FloatArray(n + win * 2)
        System.arraycopy(input, 0, padded, win, n)
        val window = FloatArray(win) { (0.5 - 0.5 * cos(TWO_PI * it / (win - 1))).toFloat() }
        val re = DoubleArray(win)
        val im = DoubleArray(win)
        // 噪声样本：开头最多 12 帧平均幅度
        val noiseFrames = min(12, max(1, (n - 1) / hop))
        val noiseMag = DoubleArray(win / 2 + 1)
        for (fr in 0 until noiseFrames) {
            val start = win + fr * hop
            for (i in 0 until win) {
                val s = if (start + i in padded.indices) padded[start + i] * window[i] else 0f
                re[i] = s.toDouble(); im[i] = 0.0
            }
            AudioLab.LabFft.fft(re, im, false)
            for (k in 0..win / 2) {
                noiseMag[k] += hypot(re[k], im[k])
            }
        }
        for (k in noiseMag.indices) noiseMag[k] /= noiseFrames.coerceAtLeast(1)

        val out = FloatArray(padded.size)
        val norm = FloatArray(padded.size)
        val prevGain = DoubleArray(win / 2 + 1) { 1.0 }
        val floorG = (0.06 + (1.0 - strength) * 0.18).coerceIn(0.03, 0.25)
        val frames = (padded.size - win) / hop + 1
        for (fr in 0 until frames) {
            val start = fr * hop
            for (i in 0 until win) {
                re[i] = padded[start + i] * window[i].toDouble()
                im[i] = 0.0
            }
            AudioLab.LabFft.fft(re, im, false)
            for (k in 0..win / 2) {
                val mag = hypot(re[k], im[k])
                val noise = noiseMag[k] * 1.9
                var g = if (mag > 1e-9) 1.0 - strength * (noise / mag) else floorG
                g = g.coerceIn(floorG, 1.0)
                val sm = prevGain[k] * 0.55 + g * 0.45
                prevGain[k] = sm
                re[k] *= sm; im[k] *= sm
                if (k in 1 until win / 2) { re[win - k] *= sm; im[win - k] *= sm }
            }
            AudioLab.LabFft.fft(re, im, true)
            for (i in 0 until win) {
                val idx = start + i
                if (idx < out.size) {
                    out[idx] += (re[i] * window[i]).toFloat()
                    norm[idx] += window[i] * window[i]
                }
            }
        }
        val res = FloatArray(n)
        for (i in 0 until n) {
            val idx = win + i
            if (idx < out.size) {
                res[i] = if (norm[idx] > 1e-3f) (out[idx] / norm[idx]).coerceIn(-1f, 1f) else input[i]
            } else res[i] = input[i]
        }
        return res
    }

    // -----------------------------------------------------------------------
    // 相位声码器：时间伸缩（保持音高）与变调（保持时长）
    // -----------------------------------------------------------------------
    fun timeStretchPcm(pcm: ShortArray, channels: Int, rate: Int, factor: Double): ShortArray {
        val f = factor.coerceIn(0.5, 2.0)
        val frames = framesOf(pcm, channels)
        if (frames <= 0) return pcm.copyOf()
        val outFrames = (frames * f).roundToInt().coerceAtLeast(1)
        val out = ShortArray(outFrames * channels)
        for (c in 0 until channels) {
            val mono = FloatArray(frames) { pcm[it * channels + c] / 32768f }
            val st = phaseVocoderStretch(mono, f)
            for (i in 0 until outFrames) {
                val v = if (i < st.size) st[i] else 0f
                out[i * channels + c] = (v.coerceIn(-1f, 1f) * 32767f).roundToInt().coerceIn(-32768, 32767).toShort()
            }
        }
        return out
    }

    /**
     * 变调不变时长：先按比例 r 时间伸缩，再重采样回原长度。
     * 相位声码器对短片段/强瞬态可能产生近乎静音的结果，此时自动回退到 WSOLA 波形相似重叠相加，
     * 保证修音后音符区间不会“变没声/消失”。
     */
    fun pitchShiftPcm(pcm: ShortArray, channels: Int, rate: Int, semitones: Double): ShortArray {
        val r = 2.0.pow(semitones / 12.0)
        if (abs(r - 1.0) < 1e-4) return pcm.copyOf()
        val frames = framesOf(pcm, channels)
        if (frames <= 0) return pcm.copyOf()
        val out = ShortArray(frames * channels)
        val dryRms = rmsOf(pcm)
        for (c in 0 until channels) {
            val mono = FloatArray(frames) { pcm[it * channels + c] / 32768f }
            var stretched: FloatArray = if (frames < 1024) wsolaStretch(mono, r) else phaseVocoderStretch(mono, r)
            // 若相位声码器输出能量显著低于干声，改用 WSOLA 以保留音高周期性与能量
            var wetRms = rmsOf(stretched)
            if (dryRms > 1e-4 && wetRms < dryRms * 0.35) {
                stretched = wsolaStretch(mono, r)
                wetRms = rmsOf(stretched)
            }
            val srcFrames = stretched.size
            if (srcFrames <= 0 || wetRms < 1e-6) {
                for (i in 0 until frames) out[i * channels + c] = pcm[i * channels + c]
                continue
            }
            var peak = 1e-6f
            for (v in stretched) { val a = abs(v); if (a > peak) peak = a }
            val gain = if (peak > 0.999f) 0.999f / peak else 1.0f
            for (i in 0 until frames) {
                val pos = if (frames > 1) i.toDouble() * (srcFrames - 1) / (frames - 1) else 0.0
                val i0 = floor(pos).toInt().coerceIn(0, max(0, srcFrames - 1))
                val i1 = min(srcFrames - 1, i0 + 1)
                val fr = (pos - floor(pos)).toFloat()
                val v = (stretched[i0] * (1 - fr) + stretched[i1] * fr) * gain
                out[i * channels + c] = (v.coerceIn(-1f, 1f) * 32767f).roundToInt().coerceIn(-32768, 32767).toShort()
            }
        }
        return out
    }

    private fun rmsOf(a: FloatArray): Double {
        if (a.isEmpty()) return 0.0
        var s = 0.0
        for (v in a) s += v * v
        return kotlin.math.sqrt(s / a.size)
    }

    private fun rmsOf(a: ShortArray): Double {
        if (a.isEmpty()) return 0.0
        var s = 0.0
        for (v in a) { val x = v / 32768.0; s += x * x }
        return kotlin.math.sqrt(s / a.size)
    }

    /** WSOLA：波形相似重叠相加时间伸缩，较相位声码器更好地保留瞬态与基音周期。 */
    private fun wsolaStretch(input: FloatArray, factor: Double): FloatArray {
        val n = input.size
        if (n <= 0) return input.copyOf()
        val win = min(1024, max(256, (n / 2).coerceAtLeast(256)))
        val hopOut = win / 4
        val hopIn = hopOut / factor
        val search = max(64, min(256, win / 4))
        val outLen = max(1, (n * factor).roundToInt())
        val outPadded = FloatArray(outLen + win * 3)
        val norm = FloatArray(outLen + win * 3)
        val window = FloatArray(win) { (0.5 - 0.5 * cos(TWO_PI * it / (win - 1))).toFloat() }
        val pad = win
        val padded = FloatArray(n + win * 2)
        System.arraycopy(input, 0, padded, pad, n)
        fun sample(idx: Int): Float = if (idx in padded.indices) padded[idx] else 0f
        var prevStart = pad
        val frames = outLen / hopOut + 3
        for (k in 0 until frames) {
            val ideal = pad + (k * hopIn).roundToInt()
            var best = ideal
            if (k > 0) {
                // 与上一帧的自然延续段做互相关，寻找最佳分析起点
                val refStart = prevStart + hopOut
                var bestScore = -Double.MAX_VALUE
                val lo = max(0, ideal - search)
                val hi = min(padded.size - win - 1, ideal + search)
                val cmpLen = min(win - hopOut, win / 2)
                var cand = lo
                while (cand <= max(lo, hi)) {
                    var corr = 0.0
                    var e1 = 1e-9
                    var e2 = 1e-9
                    for (i in 0 until cmpLen) {
                        val a = sample(cand + i).toDouble()
                        val b = sample(refStart + i).toDouble()
                        corr += a * b; e1 += a * a; e2 += b * b
                    }
                    val score = corr / kotlin.math.sqrt(e1 * e2)
                    if (score > bestScore) { bestScore = score; best = cand }
                    cand += max(1, search / 16)
                }
            }
            prevStart = best
            val startOut = win + k * hopOut
            for (i in 0 until win) {
                val oi = startOut + i
                if (oi < outPadded.size) {
                    outPadded[oi] += sample(best + i) * window[i]
                    norm[oi] += window[i] * window[i]
                }
            }
        }
        val out = FloatArray(outLen)
        for (i in 0 until outLen) {
            val idx = win + i
            val nm = norm[idx]
            out[i] = if (nm > 1e-3f) (outPadded[idx] / nm).coerceIn(-1f, 1f) else 0f
        }
        return out
    }

    /** 单声道相位声码器时间伸缩；factor >1 更长。 */
    private fun phaseVocoderStretch(input: FloatArray, factor: Double): FloatArray {
        val n = input.size
        if (n < 512) return input.copyOf()
        val win = 1024
        val hopS = win / 4
        val hopA = hopS / factor
        val outFrames = max(1, (n * factor).roundToInt())
        val paddedIn = FloatArray(n + win * 2)
        System.arraycopy(input, 0, paddedIn, win, n)
        val window = FloatArray(win) { (0.5 - 0.5 * cos(TWO_PI * it / (win - 1))).toFloat() }
        val outPadded = FloatArray(outFrames + win * 2)
        val norm = FloatArray(outFrames + win * 2)
        val re = DoubleArray(win)
        val im = DoubleArray(win)
        val prevPhi = DoubleArray(win / 2 + 1)
        val sumPhi = DoubleArray(win / 2 + 1)
        val mag = DoubleArray(win / 2 + 1)
        val frames = outFrames / hopS + 4
        for (k in 0 until frames) {
            val startOut = win + k * hopS
            val startIn = win + (k * hopA).roundToInt() - win / 2
            for (i in 0 until win) {
                val idx = startIn + i
                re[i] = if (idx in paddedIn.indices) paddedIn[idx] * window[i].toDouble() else 0.0
                im[i] = 0.0
            }
            AudioLab.LabFft.fft(re, im, false)
            for (b in 0..win / 2) {
                val r = re[b]; val i = im[b]
                mag[b] = hypot(r, i)
                val phi = atan2(i, r)
                if (k == 0) {
                    sumPhi[b] = phi
                } else {
                    val expected = TWO_PI * b * hopA / win
                    var d = phi - prevPhi[b] - expected
                    while (d > PI) d -= TWO_PI
                    while (d < -PI) d += TWO_PI
                    sumPhi[b] += (expected + d) * (hopS / hopA)
                }
                prevPhi[b] = phi
                val nr = mag[b] * cos(sumPhi[b])
                val ni = mag[b] * sin(sumPhi[b])
                re[b] = nr; im[b] = ni
                if (b in 1 until win / 2) {
                    re[win - b] = nr; im[win - b] = -ni
                }
            }
            for (i in 0 until win) {
                val idx = startOut + i
                if (idx < outPadded.size) {
                    outPadded[idx] += (re[i] * window[i]).toFloat()
                    norm[idx] += window[i] * window[i]
                }
            }
        }
        val out = FloatArray(outFrames)
        for (i in 0 until outFrames) {
            val idx = win + i
            out[i] = if (idx < outPadded.size) {
                val nm = norm[idx]
                if (nm > 1e-3f) (outPadded[idx] / nm).coerceIn(-1f, 1f) else 0f
            } else 0f
        }
        return out
    }

    // -----------------------------------------------------------------------
    // 重采样 / 声道映射（导出用，线性插值）
    // -----------------------------------------------------------------------
    fun convertFormat(pcm: ShortArray, srcCh: Int, srcRate: Int, dstCh: Int, dstRate: Int): ShortArray {
        val srcFrames = framesOf(pcm, srcCh)
        if (srcFrames <= 0) return ShortArray(0)
        if (srcCh == dstCh && srcRate == dstRate) return pcm.copyOf()
        val dstFrames = max(1, (srcFrames.toDouble() * dstRate / srcRate).roundToInt())
        val out = ShortArray(dstFrames * dstCh)
        val step = if (dstFrames > 1) (srcFrames - 1).toDouble() / (dstFrames - 1) else 0.0
        for (i in 0 until dstFrames) {
            val pos = i * step
            val i0 = floor(pos).toInt().coerceIn(0, srcFrames - 1)
            val i1 = min(srcFrames - 1, i0 + 1)
            val fr = pos - floor(pos)
            fun sample(ch: Int): Double {
                val a: Double
                val b: Double
                if (srcCh == 1) {
                    a = pcm[i0].toDouble(); b = pcm[i1].toDouble()
                } else {
                    val c = ch.coerceIn(0, srcCh - 1)
                    a = pcm[i0 * srcCh + c].toDouble(); b = pcm[i1 * srcCh + c].toDouble()
                }
                return a * (1 - fr) + b * fr
            }
            if (dstCh == 1) {
                val v = if (srcCh == 1) sample(0) else (sample(0) + sample(1)) * 0.5
                out[i] = v.roundToInt().coerceIn(-32768, 32767).toShort()
            } else {
                for (c in 0 until dstCh) {
                    val v = if (srcCh == 1) sample(0) else sample(c)
                    out[i * dstCh + c] = v.roundToInt().coerceIn(-32768, 32767).toShort()
                }
            }
        }
        return out
    }

    fun resampleToLength(pcm: ShortArray, channels: Int, targetFrames: Int): ShortArray {
        val frames = framesOf(pcm, channels)
        if (frames <= 0 || targetFrames <= 0) return ShortArray(0)
        val out = ShortArray(targetFrames * channels)
        val step = (frames - 1).toDouble() / max(1, targetFrames - 1)
        for (i in 0 until targetFrames) {
            val pos = i * step
            val i0 = floor(pos).toInt().coerceIn(0, frames - 1)
            val i1 = min(frames - 1, i0 + 1)
            val fr = pos - floor(pos)
            for (c in 0 until channels) {
                val v = pcm[i0 * channels + c] * (1 - fr) + pcm[i1 * channels + c] * fr
                out[i * channels + c] = v.roundToInt().coerceIn(-32768, 32767).toShort()
            }
        }
        return out
    }

    // -----------------------------------------------------------------------
    // 专业响度计量：ITU-R BS.1770-4 K-weighting、门限积分 LUFS、Momentary / Short-term、True Peak、LRA
    // -----------------------------------------------------------------------
    private fun biquad(x: FloatArray, b0: Double, b1: Double, b2: Double, a1: Double, a2: Double): FloatArray {
        val out = FloatArray(x.size)
        var z1 = 0.0
        var z2 = 0.0
        for (i in x.indices) {
            val v = x[i].toDouble()
            val y = b0 * v + z1
            z1 = b1 * v - a1 * y + z2
            z2 = b2 * v - a2 * y
            out[i] = y.toFloat()
        }
        return out
    }

    /** K-weighting：高频搁架 + 38Hz 高通（系数按采样率由标准模拟原型重算）。 */
    private fun kWeightChannel(x: FloatArray, rate: Int): FloatArray {
        val sr = rate.coerceAtLeast(8000).toDouble()
        // Stage 1: high shelf (BS.1770)
        val f0 = 1681.974450955533
        val g = 3.999843853973347
        val q1 = 0.7071752369554196
        val k1 = kotlin.math.tan(PI * f0 / sr)
        val vh = 10.0.pow(g / 20.0)
        val vb = vh.pow(0.4996667741545416)
        val a01 = 1.0 + k1 / q1 + k1 * k1
        val sb0 = (vh + vb * k1 / q1 + k1 * k1) / a01
        val sb1 = 2.0 * (k1 * k1 - vh) / a01
        val sb2 = (vh - vb * k1 / q1 + k1 * k1) / a01
        val sa1 = 2.0 * (k1 * k1 - 1.0) / a01
        val sa2 = (1.0 - k1 / q1 + k1 * k1) / a01
        val y1 = biquad(x, sb0, sb1, sb2, sa1, sa2)
        // Stage 2: RLB high-pass
        val fh = 38.13547087602444
        val q2 = 0.5003270373238773
        val k2 = kotlin.math.tan(PI * fh / sr)
        val a02 = 1.0 + k2 / q2 + k2 * k2
        val hb0 = 1.0 / a02
        val hb1 = -2.0 / a02
        val hb2 = 1.0 / a02
        val ha1 = 2.0 * (k2 * k2 - 1.0) / a02
        val ha2 = (1.0 - k2 / q2 + k2 * k2) / a02
        return biquad(y1, hb0, hb1, hb2, ha1, ha2)
    }

    private fun truePeakDb(pcm: ShortArray, channels: Int): Double {
        val frames = framesOf(pcm, channels)
        if (frames <= 0) return -120.0
        var peak = 0.0
        for (c in 0 until channels) {
            for (i in 0 until frames - 1) {
                val a = pcm[i * channels + c] / 32768.0
                val b = pcm[(i + 1) * channels + c] / 32768.0
                val d = b - a
                for (k in 0..3) {
                    val v = a + d * (k / 4.0)
                    val av = abs(v)
                    if (av > peak) peak = av
                }
            }
            val last = abs(pcm[(frames - 1) * channels + c] / 32768.0)
            if (last > peak) peak = last
        }
        return 20.0 * log10(peak + 1e-12)
    }

    /**
     * 返回响度报告：
     * integratedLufs（门限积分）、momentary[]（400ms 窗 / 100ms hop 的 LUFS 序列）、
     * maxMomentary、maxShortTerm、lra、peakDb（采样峰值）、truePeakDb、rmsDb、crestDb。
     * momentary 序列供 UI 在播放时按播放头位置实时取瞬时响度，无需反复跑原生分析。
     */
    fun loudnessReport(pcm: ShortArray, channels: Int, rate: Int): Map<String, Any?> {
        val frames = framesOf(pcm, channels)
        val sr = rate.coerceAtLeast(8000)
        val empty = mapOf(
            "integratedLufs" to -70.0, "maxMomentary" to -70.0, "maxShortTerm" to -70.0, "lra" to 0.0,
            "peakDb" to -120.0, "truePeakDb" to -120.0, "rmsDb" to -120.0, "crestDb" to 0.0,
            "momentary" to listOf<Double>(), "blockSec" to 0.1,
        )
        if (frames <= 0) return empty
        val kw = ArrayList<FloatArray>(channels)
        for (c in 0 until channels) {
            val mono = FloatArray(frames) { pcm[it * channels + c] / 32768f }
            kw.add(kWeightChannel(mono, sr))
        }
        fun energyAt(startFrame: Int, winFrames: Int): Double {
            var sum = 0.0
            val a = startFrame.coerceAtLeast(0)
            val b = (startFrame + winFrames).coerceAtMost(frames)
            if (b <= a) return 0.0
            for (c in 0 until channels) {
                val arr = kw[c]
                var s = 0.0
                for (i in a until b) { val v = arr[i].toDouble(); s += v * v }
                sum += s / winFrames
            }
            return sum
        }
        fun lufsOf(e: Double): Double = if (e <= 1e-12) -70.0 else -0.691 + 10.0 * log10(e)
        val hop = max(1, (sr * 0.1).roundToInt())
        val winM = max(1, (sr * 0.4).roundToInt())
        val winS = max(1, (sr * 3.0).roundToInt())
        val nBlocks = max(1, (frames + hop - 1) / hop)
        val momentary = DoubleArray(nBlocks)
        val blockEnergy = DoubleArray(nBlocks)
        var maxM = -70.0
        for (b in 0 until nBlocks) {
            val e = energyAt(b * hop, winM)
            blockEnergy[b] = e
            val l = lufsOf(e)
            momentary[b] = if (l < -70.0) -70.0 else l
            if (momentary[b] > maxM) maxM = momentary[b]
        }
        // Integrated loudness with absolute -70 LUFS and relative -10 LU gating
        var absSum = 0.0; var absCnt = 0
        for (b in 0 until nBlocks) {
            if (momentary[b] > -70.0) { absSum += blockEnergy[b]; absCnt++ }
        }
        val ungated = if (absCnt > 0) absSum / absCnt else 0.0
        val relGate = if (ungated > 1e-12) lufsOf(ungated) - 10.0 else -70.0
        var gSum = 0.0; var gCnt = 0
        for (b in 0 until nBlocks) {
            if (momentary[b] > -70.0 && momentary[b] > relGate) { gSum += blockEnergy[b]; gCnt++ }
        }
        val integrated = if (gCnt > 0) lufsOf(gSum / gCnt) else -70.0
        // Short-term (3s) values for LRA & maxShortTerm
        val stVals = ArrayList<Double>()
        val stHop = max(1, (sr * 0.1).roundToInt())
        val nSt = max(1, (frames + stHop - 1) / stHop)
        var maxS = -70.0
        val stBlocks = DoubleArray(nSt)
        for (b in 0 until nSt) {
            val l = lufsOf(energyAt(b * stHop, winS))
            stBlocks[b] = l
            if (l > maxS) maxS = l
            if (l > -70.0) stVals.add(l)
        }
        val lra = if (stVals.size >= 2) {
            stVals.sort()
            val lo = stVals[(stVals.size * 0.10).toInt().coerceIn(0, stVals.size - 1)]
            val hi = stVals[(stVals.size * 0.95).toInt().coerceIn(0, stVals.size - 1)]
            (hi - lo).coerceAtLeast(0.0)
        } else 0.0
        val peak = peakOf(pcm)
        val rms = rmsDb(pcm)
        val peakDb = 20.0 * log10(peak + 1e-12)
        return mapOf(
            "integratedLufs" to integrated,
            "maxMomentary" to maxM,
            "maxShortTerm" to maxS,
            "lra" to lra,
            "peakDb" to peakDb,
            "truePeakDb" to truePeakDb(pcm, channels),
            "rmsDb" to rms,
            "crestDb" to (peakDb - rms),
            "momentary" to momentary.toList(),
            "blockSec" to 0.1,
        )
    }
}

