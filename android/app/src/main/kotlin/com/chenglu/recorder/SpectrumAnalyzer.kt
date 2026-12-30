package com.chenglu.recorder

import android.media.AudioFormat
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.log
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

/**
 * Lightweight display-only spectrum analyser. It is purely visual (the saved audio is never
 * touched): a Hann-windowed FFT is folded into 28 logarithmic bands between 40 Hz and 12 kHz
 * (or Nyquist), converted to dBFS and smoothed for the live UI.
 */
object SpectrumAnalyzer {
    const val BINS = 28

    fun analyze(
        data: ByteArray,
        length: Int,
        encoding: Int,
        sampleRate: Int,
        channels: Int,
        out: FloatArray,
        lock: Any,
    ) {
        if (sampleRate <= 0 || length <= 0) return
        val bytesPerSample = AudioMath.bytesPerSample(encoding)
        val frameSize = bytesPerSample * max(1, channels)
        val frames = length / frameSize
        if (frames < 64) return
        var n = 128
        val maxN = min(frames, 2048)
        while (n * 2 <= maxN) n *= 2

        val startFrame = frames - n
        val real = DoubleArray(n)
        val imag = DoubleArray(n)
        for (i in 0 until n) {
            var sum = 0.0
            val base = (startFrame + i) * frameSize
            for (c in 0 until max(1, channels)) {
                sum += readSample(data, base + c * bytesPerSample, encoding)
            }
            val mono = sum / max(1, channels)
            val win = 0.5 - 0.5 * cos(2.0 * PI * i / (n - 1))
            real[i] = mono * win
        }

        fft(real, imag)

        val fMin = 40.0
        val fMax = min(12000.0, sampleRate * 0.48).coerceAtLeast(fMin * 4)
        val logRatio = kotlin.math.ln(fMax / fMin)
        val mag = DoubleArray(n / 2 + 1) { k ->
            val re = real[k]; val im = imag[k]
            kotlin.math.sqrt(re * re + im * im) * 4.0 / n
        }
        val hzPerBin = sampleRate.toDouble() / n
        val fresh = FloatArray(BINS)
        for (b in 0 until BINS) {
            val f0 = fMin * kotlin.math.exp(logRatio * b / BINS)
            val f1 = fMin * kotlin.math.exp(logRatio * (b + 1) / BINS)
            var k0 = (f0 / hzPerBin).toInt().coerceIn(1, n / 2)
            var k1 = (f1 / hzPerBin).toInt().coerceIn(k0, n / 2)
            if (k1 < k0) k1 = k0
            if (k1 == k0 && k1 < n / 2) k1 = k1 + 1
            var peak = 0.0
            for (k in k0..k1) if (mag[k] > peak) peak = mag[k]
            val db = 20.0 * log10(peak + 1e-7)
            val normalized = ((db + 72.0) / 72.0).coerceIn(0.0, 1.0)
            fresh[b] = normalized.toFloat()
        }
        synchronized(lock) {
            for (b in 0 until BINS) {
                val old = out[b]
                val v = fresh[b]
                out[b] = if (v >= old) old * 0.40f + v * 0.60f else old * 0.72f + v * 0.28f
            }
        }
    }

    private fun readSample(data: ByteArray, off: Int, encoding: Int): Double {
        return when (encoding) {
            AudioFormat.ENCODING_PCM_16BIT -> {
                if (off + 1 >= data.size) return 0.0
                val v = (data[off].toInt() and 0xFF) or (data[off + 1].toInt() shl 8)
                v.toShort().toDouble() / 32768.0
            }
            AudioFormat.ENCODING_PCM_24BIT_PACKED -> {
                if (off + 2 >= data.size) return 0.0
                var v = (data[off].toInt() and 0xFF) or
                    ((data[off + 1].toInt() and 0xFF) shl 8) or
                    (data[off + 2].toInt() shl 16)
                if (v and 0x800000 != 0) v = v or -0x1000000
                v.toDouble() / 8388608.0
            }
            AudioFormat.ENCODING_PCM_FLOAT -> {
                if (off + 3 >= data.size) return 0.0
                val bits = (data[off].toInt() and 0xFF) or
                    ((data[off + 1].toInt() and 0xFF) shl 8) or
                    ((data[off + 2].toInt() and 0xFF) shl 16) or
                    (data[off + 3].toInt() shl 24)
                Float.fromBits(bits).toDouble().coerceIn(-1.0, 1.0)
            }
            AudioFormat.ENCODING_PCM_32BIT -> {
                if (off + 3 >= data.size) return 0.0
                val bits = (data[off].toInt() and 0xFF) or
                    ((data[off + 1].toInt() and 0xFF) shl 8) or
                    ((data[off + 2].toInt() and 0xFF) shl 16) or
                    (data[off + 3].toInt() shl 24)
                bits.toDouble() / 2147483648.0
            }
            else -> 0.0
        }
    }

    private fun fft(real: DoubleArray, imag: DoubleArray) {
        val n = real.size
        var j = 0
        for (i in 1 until n) {
            var bit = n shr 1
            while (j and bit != 0) {
                j = j xor bit
                bit = bit shr 1
            }
            j = j xor bit
            if (i < j) {
                val tr = real[i]; real[i] = real[j]; real[j] = tr
                val ti = imag[i]; imag[i] = imag[j]; imag[j] = ti
            }
        }
        var len = 2
        while (len <= n) {
            val ang = -2.0 * PI / len
            val wLenR = cos(ang)
            val wLenI = sin(ang)
            var i = 0
            while (i < n) {
                var wR = 1.0
                var wI = 0.0
                val half = len / 2
                for (k in 0 until half) {
                    val uR = real[i + k]
                    val uI = imag[i + k]
                    val vR = real[i + k + half] * wR - imag[i + k + half] * wI
                    val vI = real[i + k + half] * wI + imag[i + k + half] * wR
                    real[i + k] = uR + vR
                    imag[i + k] = uI + vI
                    real[i + k + half] = uR - vR
                    imag[i + k + half] = uI - vI
                    val nextR = wR * wLenR - wI * wLenI
                    wI = wR * wLenI + wI * wLenR
                    wR = nextR
                }
                i += len
            }
            len = len shl 1
        }
    }
}