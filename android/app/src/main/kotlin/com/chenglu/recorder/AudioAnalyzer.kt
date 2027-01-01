package com.chenglu.recorder

import android.content.Context
import java.io.File
import java.util.Arrays
import java.util.Locale
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.ln
import kotlin.math.log10
import kotlin.math.log2
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * 本机离线声学分析引擎。
 * 设计口径：统一按 10 ms 帧移、加 Hann 窗做短时分析；重采样为单声道分析流（默认原采样率，不改变原始文件）。
 * 所有指标属于信号处理近似估计，非临床诊断；有损格式会引入编码器影响。
 */
object AudioAnalyzer {

    fun analyze(ctx: Context, inputs: List<LabInput>): List<Map<String, Any?>> {
        if (inputs.isEmpty()) throw IllegalStateException("请先导入至少 1 个音频文件")
        val tmpDir = File(ctx.cacheDir, "lab_analyze").apply { mkdirs() }
        val out = ArrayList<Map<String, Any?>>()
        for ((idx, input) in inputs.withIndex()) {
            val run = AnalysisRun(ctx, input, tmpDir)
            val result = run.execute()
            out.add(result)
        }
        return out
    }
}

internal class AnalysisRun(
    private val ctx: Context,
    private val input: LabInput,
    private val tmpDir: File,
) {
    private val opened = AudioLab.openSource(ctx, input, tmpDir)
    private val srcRate: Int = opened.source.sampleRate
    private val srcChannels: Int = opened.source.channels
    private val rate: Int = srcRate
    private val win: Int = when {
        rate >= 32000 -> 2048
        rate >= 16000 -> 1024
        else -> 512
    }
    private val hop: Int = max(1, rate / 100)
    private val nfft: Int = win * 2
    private val nyqBin: Int = win / 2
    private val binHz: Double = rate.toDouble() / win

    private val hann = DoubleArray(win) { 0.5 - 0.5 * cos(2.0 * PI * it / (win - 1)) }
    private val acc = FloatArray(win + 8192)
    private var accLen = 0
    private var blockCount = 0
    private val fftRe = DoubleArray(win)
    private val fftIm = DoubleArray(win)
    private val powSpec = DoubleArray(nyqBin + 1)
    private val magSpec = DoubleArray(nyqBin + 1)
    private val prevNormMag = DoubleArray(nyqBin + 1)
    private var hasPrevSpec = false
    private val normMagTmp = DoubleArray(nyqBin + 1)

    private val pRe = DoubleArray(nfft)
    private val pIm = DoubleArray(nfft)
    private val pPrefix = DoubleArray(win + 1)
    private val pitchR = DoubleArray(win + 1)
    private val pitchOut = DoubleArray(2)
    private val cepRe = DoubleArray(win)
    private val cepIm = DoubleArray(win)

    private val lpcBuf = DoubleArray(1024)
    private val lpcEnv = DoubleArray(256)
    private val formantOut = FloatArray(8)

    private val kHp = AudioLab.Biquad.highpass(rate, 38.0, 0.5)
    private val kShelf = AudioLab.Biquad.highShelf(rate, 1500.0, 4.0, 0.7)
    private var kwAccum = 0.0
    private var kwCount = 0
    private val kwPower = AudioLab.DoubleList(2048)

    private var totalSamples = 0L
    private var sumRaw = 0.0
    private var sumSqRaw = 0.0
    private var peakAbs = 0.0
    private var interPeak = 0.0
    private var prevRaw = 0f
    private var hasPrevRaw = false
    private var clippedSamples = 0L
    private var clippedFrames = 0L
    private var frameCount = 0L

    private val rmsList = AudioLab.FloatList(2048)
    private val peakLinList = AudioLab.FloatList(2048)
    private val f0All = AudioLab.FloatList(2048)
    private val f0Voiced = AudioLab.FloatList(1024)
    private val h1h2List = AudioLab.FloatList(512)
    // 与 frameCount 对齐的逐帧序列：0 表示该帧未检出
    private val f1Series = AudioLab.FloatList(2048)
    private val f2Series = AudioLab.FloatList(2048)
    private val f3Series = AudioLab.FloatList(2048)
    private val f4Series = AudioLab.FloatList(2048)
    private val h1h2Series = AudioLab.FloatList(2048)
    private val h1a1Series = AudioLab.FloatList(2048)
    private val h1a3Series = AudioLab.FloatList(2048)
    private var h1a1Sum = 0.0
    private var h1a1Count = 0
    private var h1a3Sum = 0.0
    private var h1a3Count = 0

    // 频谱累加
    private var activeFrames = 0
    private var centroidSum = 0.0
    private var centroidSqSum = 0.0
    private var spreadSum = 0.0
    private var skewSum = 0.0
    private var kurtSum = 0.0
    private var roll85Sum = 0.0
    private var roll90Sum = 0.0
    private var roll95Sum = 0.0
    private var roll99Sum = 0.0
    private var flatSum = 0.0
    private var fluxSum = 0.0
    private var entropySum = 0.0
    private var tiltSum = 0.0
    private var hammSum = 0.0
    private var singerSum = 0.0
    private var alphaDbSum = 0.0
    private var nasalDbSum = 0.0
    private var balanceDbSum = 0.0
    private var humLowSum = 0.0
    private var humMidSum = 0.0
    private var alphaLowSum = 0.0
    private var alphaHighSum = 0.0
    private val bandEdges = doubleArrayOf(20.0, 100.0, 300.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0, 24000.0)
    private val bandEnergy = DoubleArray(8)
    private var h1h2Sum = 0.0
    private var h1h2Count = 0
    private var breathyCount = 0
    private var hnrSum = 0.0
    private var cppSum = 0.0
    private var voiceDetailFrames = 0

    private var jitterNum = 0.0
    private var jitterDen = 0.0
    private var shimmerNum = 0.0
    private var shimmerDen = 0.0
    private var prevVoicedIdx = -10L
    private var prevPeriod = 0.0
    private var prevAmp = 0.0

    private val f1List = AudioLab.FloatList(256)
    private val f2List = AudioLab.FloatList(256)
    private val f3List = AudioLab.FloatList(256)
    private val f4List = AudioLab.FloatList(256)
    private val bw1List = AudioLab.FloatList(256)
    private val bw3List = AudioLab.FloatList(256)

    // LTAS / 频谱图 64 个对数频段
    private val ltasBands = 96
    private val ltasHz = DoubleArray(ltasBands)
    private val ltasLo = IntArray(ltasBands)
    private val ltasHi = IntArray(ltasBands)
    private val ltasEnergy = DoubleArray(ltasBands)
    private val colAccum = DoubleArray(ltasBands)
    private var colFrames = 0
    private val specCols = ArrayList<FloatArray>()

    private val warnings = ArrayList<String>()
    private var finishDone = false

    // 0.2.3：问题定位与立体声扩展统计
    private val humFrameDb = AudioLab.FloatList(2048)
    private val lfFrameRatio = AudioLab.FloatList(2048)
    private val hfFrameRatio = AudioLab.FloatList(2048)
    private var clipEventStartMs = -1L
    private var clipEventLastMs = -1L
    private val clipEvents = ArrayList<Map<String, Any?>>()
    private var stereoInfo: Map<String, Any?>? = null

    init {
        val fLow = 40.0
        val fHigh = min(16000.0, rate / 2.0 * 0.98)
        val ratio = (fHigh / fLow).pow(1.0 / (ltasBands - 1))
        for (b in 0 until ltasBands) {
            val c = fLow * ratio.pow(b.toDouble())
            ltasHz[b] = c
            val lo = max(1, ceil(c / ratio.pow(0.5) / binHz).toInt())
            val hi = min(nyqBin, floor(c * ratio.pow(0.5) / binHz).toInt())
            ltasLo[b] = lo
            ltasHi[b] = max(lo - 1, hi)
        }
    }

    // -----------------------------------------------------------------------
    // 入口：流式读取 PCM 并逐帧分析
    // -----------------------------------------------------------------------
    fun execute(): Map<String, Any?> {
        try {
            if (srcRate < 4000) throw IllegalStateException("采样率过低，无法进行有效分析")
            val adapter = PcmAdapter(opened, rate, 1)
            try {
                while (true) {
                    val block = adapter.read(2048) ?: break
                    if (block.isEmpty()) break
                    feed(block)
                }
            } finally {
                try { adapter.close() } catch (_: Throwable) { }
            }
        } finally {
            try { opened.close() } catch (_: Throwable) { }
        }
        if (srcChannels > 1) {
            try { stereoInfo = analyzeStereoPass() } catch (_: Throwable) { stereoInfo = null }
        }
        return finish()
    }

    /** 0.2.3：原文件立体声/相位统计；单声道文件返回 null（UI 标注不适用）。 */
    private fun analyzeStereoPass(): Map<String, Any?>? {
        val op = AudioLab.openSource(ctx, input, tmpDir)
        try {
            val adapter = PcmAdapter(op, rate, 2)
            var sumLL = 0.0
            var sumRR = 0.0
            var sumLR = 0.0
            var sumMid = 0.0
            var sumSide = 0.0
            var frames = 0L
            try {
                while (true) {
                    val b = adapter.read(4096) ?: break
                    if (b.isEmpty()) break
                    var i = 0
                    while (i + 1 < b.size) {
                        val l = b[i].toDouble()
                        val r = b[i + 1].toDouble()
                        sumLL += l * l
                        sumRR += r * r
                        sumLR += l * r
                        val m = (l + r) * 0.5
                        val s = (l - r) * 0.5
                        sumMid += m * m
                        sumSide += s * s
                        frames++
                        i += 2
                    }
                }
            } finally {
                try { adapter.close() } catch (_: Throwable) { }
            }
            if (frames < 100) return null
            val corr = if (sumLL > 1e-12 && sumRR > 1e-12) (sumLR / sqrt(sumLL * sumRR)).coerceIn(-1.0, 1.0) else null
            val widthDb = if (sumMid > 1e-12) 10.0 * log10((sumSide + 1e-20) / (sumMid + 1e-20)) else null
            val lDb = if (sumLL > 1e-12) 10.0 * log10(sumLL / frames + 1e-20) else -120.0
            val rDb = if (sumRR > 1e-12) 10.0 * log10(sumRR / frames + 1e-20) else -120.0
            return mapOf(
                "correlation" to corr,
                "widthDb" to widthDb,
                "balanceDb" to (lDb - rDb),
                "leftDb" to lDb,
                "rightDb" to rDb,
                "phaseWarning" to (corr != null && corr < -0.1),
                "nearMono" to (corr != null && corr > 0.985 && (widthDb ?: -99.0) < -25.0),
            )
        } finally {
            try { op.close() } catch (_: Throwable) { }
        }
    }

    private fun feed(block: FloatArray) {
        var i = 0
        while (i < block.size) {
            val x = block[i++]
            val xd = x.toDouble()
            totalSamples++
            sumRaw += xd
            sumSqRaw += xd * xd
            val ax = abs(xd)
            if (ax > peakAbs) peakAbs = ax
            if (ax >= 0.999) clippedSamples++
            if (hasPrevRaw) {
                val p = prevRaw.toDouble()
                for (k in 1..3) {
                    val t = k / 4.0
                    val v = abs(p + (xd - p) * t)
                    if (v > interPeak) interPeak = v
                }
            }
            prevRaw = x
            hasPrevRaw = true
            val kw = kShelf.process(kHp.process(xd))
            kwAccum += kw * kw
            kwCount++
            if (kwCount >= hop) {
                kwPower.add(kwAccum / kwCount)
                kwAccum = 0.0
                kwCount = 0
            }
            acc[accLen++] = x
            while (accLen >= win) {
                processWindow(acc)
                System.arraycopy(acc, hop, acc, 0, accLen - hop)
                accLen -= hop
            }
        }
    }

    private fun addSpectrogramColumn() {
        colFrames++
        if (colFrames >= 10) {
            val col = FloatArray(ltasBands)
            for (b in 0 until ltasBands) col[b] = (colAccum[b] / colFrames).toFloat()
            specCols.add(col)
            Arrays.fill(colAccum, 0.0)
            colFrames = 0
        }
    }

    private fun processWindow(a: FloatArray) {
        val frameNo = frameCount++
        var sum = 0.0
        var sumSq = 0.0
        var peakLin = 0.0
        var clipped = false
        for (i in 0 until win) {
            val v = a[i].toDouble()
            sum += v
            sumSq += v * v
            val av = abs(v)
            if (av > peakLin) peakLin = av
            if (av >= 0.999) clipped = true
        }
        if (clipped) clippedFrames++
        val frameMs = frameNo * 10L
        if (clipped) {
            if (clipEventStartMs < 0) clipEventStartMs = frameMs
            clipEventLastMs = frameMs
        } else if (clipEventStartMs >= 0 && frameMs - clipEventLastMs > 150) {
            if (clipEvents.size < 12) {
                clipEvents.add(linkedMapOf(
                    "type" to "clip", "label" to "硬削波", "startMs" to clipEventStartMs,
                    "endMs" to clipEventLastMs, "severity" to "high",
                    "detail" to "采样值触及满刻度，可能产生刺耳失真",
                ))
            }
            clipEventStartMs = -1L
        }
        val mean = sum / win
        val rms = sqrt(sumSq / win + 1e-20)
        val rmsDb = if (rms < 1e-6) -120.0 else 20.0 * log10(rms)
        rmsList.add(rmsDb.toFloat())
        peakLinList.add(peakLin.toFloat())
        f0All.add(0f)
        f1Series.add(Float.NaN); f2Series.add(Float.NaN); f3Series.add(Float.NaN); f4Series.add(Float.NaN)
        h1h2Series.add(Float.NaN); h1a1Series.add(Float.NaN); h1a3Series.add(Float.NaN)

        if (rmsDb <= -60.0) {
            humFrameDb.add(-120f); lfFrameRatio.add(0f); hfFrameRatio.add(0f)
            addSpectrogramColumn()
            return
        }
        activeFrames++

        // --- Hann 窗 FFT ---
        for (i in 0 until win) {
            val v = (a[i].toDouble() - mean) * hann[i]
            fftRe[i] = v
            fftIm[i] = 0.0
        }
        AudioLab.LabFft.fft(fftRe, fftIm, false)
        for (k in 0 until nyqBin + 1) {
            val re = fftRe[k]
            val im = fftIm[k]
            val p = re * re + im * im
            powSpec[k] = p
            magSpec[k] = sqrt(p)
        }

        // 0.2.3：逐帧低频/高频占比与嗡声比，用于问题定位
        run {
            var total = 0.0
            var lf = 0.0
            var hf = 0.0
            var hLo = 0.0
            var hMid = 0.0
            for (k in 1..nyqBin) {
                val f = k * binHz
                val e = powSpec[k]
                total += e
                if (f < 150.0) lf += e
                if (f >= 4000.0 && f <= 9000.0) hf += e
                if (f >= 40.0 && f <= 65.0) hLo += e
                if (f >= 200.0 && f <= 2000.0) hMid += e
            }
            if (total > 1e-20) {
                lfFrameRatio.add((lf / total).toFloat())
                hfFrameRatio.add((hf / total).toFloat())
            } else {
                lfFrameRatio.add(0f); hfFrameRatio.add(0f)
            }
            humFrameDb.add(
                if (hMid > 1e-20) (10.0 * log10((hLo / 25.0 + 1e-20) / (hMid / 1800.0 + 1e-20))).toFloat()
                else -120f
            )
        }

        // --- 频谱形状 ---
        val kMin = max(1, ceil(40.0 / binHz).toInt())
        val kMax = nyqBin
        var totP = 0.0
        var sumF = 0.0
        for (k in kMin..kMax) {
            val p = powSpec[k]
            totP += p
            sumF += (k * binHz) * p
        }
        if (totP <= 1e-20) {
            addSpectrogramColumn()
            return
        }
        val centroid = sumF / totP
        var m2 = 0.0
        var m3 = 0.0
        var m4 = 0.0
        for (k in kMin..kMax) {
            val p = powSpec[k]
            val f = k * binHz
            val d = f - centroid
            val d2 = d * d
            m2 += d2 * p
            m3 += d2 * d * p
            m4 += d2 * d2 * p
        }
        val variance = m2 / totP
        val spread = sqrt(max(0.0, variance))
        val skew = if (variance > 1e-9) (m3 / totP) / (spread * spread * spread) else 0.0
        val kurt = if (variance > 1e-9) (m4 / totP) / (variance * variance) else 0.0
        centroidSum += centroid
        centroidSqSum += centroid * centroid
        spreadSum += spread
        skewSum += skew
        kurtSum += kurt

        // 滚降点
        var cum = 0.0
        var r85 = centroid
        var r90 = centroid
        var r95 = centroid
        var r99 = centroid
        for (k in kMin..kMax) {
            cum += powSpec[k]
            val ratio = cum / totP
            val f = k * binHz
            if (r85 == centroid && ratio >= 0.85) r85 = f
            if (r90 == centroid && ratio >= 0.90) r90 = f
            if (r95 == centroid && ratio >= 0.95) r95 = f
            if (ratio >= 0.99) { r99 = f; break }
        }
        roll85Sum += r85
        roll90Sum += r90
        roll95Sum += r95
        roll99Sum += r99

        // 平坦度 / 熵 / 谱斜率
        val fFlatHi = min(12000.0, rate / 2.0)
        val flatLo = max(kMin, ceil(100.0 / binHz).toInt())
        val flatHi = min(nyqBin, floor(fFlatHi / binHz).toInt())
        var logSum = 0.0
        var arith = 0.0
        var cnt = 0
        if (flatHi >= flatLo) {
            for (k in flatLo..flatHi) {
                val p = powSpec[k] + 1e-22
                logSum += ln(p)
                arith += p
                cnt++
            }
        }
        val flat = if (cnt > 0 && arith > 0) exp(logSum / cnt) / (arith / cnt) else 0.0
        flatSum += flat
        var entropy = 0.0
        for (k in kMin..kMax) {
            val p = powSpec[k] / totP
            if (p > 1e-12) entropy -= p * ln(p)
        }
        entropy = if (kMax > kMin) entropy / ln((kMax - kMin + 1).toDouble()) else 0.0
        entropySum += entropy

        val tiltHi = min(4000.0, rate / 2.0)
        val tLo = max(1, ceil(100.0 / binHz).toInt())
        val tHi = min(nyqBin, floor(tiltHi / binHz).toInt())
        if (tHi > tLo + 4) {
            var sx = 0.0
            var sy = 0.0
            var sxx = 0.0
            var sxy = 0.0
            var n = 0
            for (k in tLo..tHi) {
                val x = log2(k * binHz)
                val y = 10.0 * log10(powSpec[k] + 1e-20)
                sx += x
                sy += y
                sxx += x * x
                sxy += x * y
                n++
            }
            val den = n * sxx - sx * sx
            if (abs(den) > 1e-9) tiltSum += (n * sxy - sx * sy) / den
        }

        // 频谱通量
        var normSum = 0.0
        for (k in kMin..kMax) normSum += magSpec[k]
        if (normSum > 1e-12) {
            if (hasPrevSpec) {
                var diff = 0.0
                for (k in kMin..kMax) diff += abs(magSpec[k] / normSum - prevNormMag[k])
                fluxSum += diff
            }
            for (k in kMin..kMax) prevNormMag[k] = magSpec[k] / normSum
            hasPrevSpec = true
        }

        // 频段能量
        for (b in 0 until 8) {
            val lo = max(1, ceil(bandEdges[b] / binHz).toInt())
            val hi = min(nyqBin, floor(bandEdges[b + 1] / binHz).toInt())
            if (hi >= lo) {
                var s = 0.0
                for (k in lo..hi) s += powSpec[k]
                bandEnergy[b] += s
            }
        }

        // Hammarberg / 歌手共振峰 / Alpha / 鼻音 / 前后腔平衡 / 嗡声
        var maxLow2000 = 0.0
        var maxPres = 0.0
        for (k in 1..nyqBin) {
            val f = k * binHz
            if (f <= 2000.0 && powSpec[k] > maxLow2000) maxLow2000 = powSpec[k]
            if (f > 2000.0 && f <= 5000.0 && powSpec[k] > maxPres) maxPres = powSpec[k]
        }
        if (maxLow2000 > 0 && maxPres > 0) hammSum += 10.0 * log10(maxLow2000 / maxPres)

        fun rangePower(f0: Double, f1: Double): Double {
            val lo = max(1, ceil(f0 / binHz).toInt())
            val hi = min(nyqBin, floor(min(f1, rate / 2.0) / binHz).toInt())
            if (hi < lo) return 0.0
            var s = 0.0
            for (k in lo..hi) s += powSpec[k]
            return s
        }
        val pSinger = rangePower(2500.0, 3500.0)
        val pMid = rangePower(100.0, min(8000.0, rate / 2.0))
        if (pMid > 1e-20) singerSum += pSinger / pMid

        val palphaL = rangePower(50.0, 1000.0)
        val palphaH = rangePower(1000.0, 5000.0)
        alphaLowSum += palphaL
        alphaHighSum += palphaH
        val wL = (min(1000.0, rate / 2.0) - 50.0).coerceAtLeast(1.0)
        val wH = (min(5000.0, rate / 2.0) - 1000.0).coerceAtLeast(1.0)
        if (palphaL > 0 && palphaH > 0) alphaDbSum += 10.0 * log10((palphaL / wL) / (palphaH / wH))

        val pNasalA = rangePower(250.0, 400.0)
        val pNasalB = rangePower(700.0, 1100.0)
        if (pNasalA > 0 && pNasalB > 0) {
            nasalDbSum += 10.0 * log10((pNasalA / 150.0) / (pNasalB / 400.0))
        }
        val pAnt = rangePower(100.0, 300.0)
        val pPost = rangePower(300.0, 1000.0)
        if (pAnt > 0 && pPost > 0) {
            balanceDbSum += 10.0 * log10((pAnt / 200.0) / (pPost / 700.0))
        }
        val pHum = rangePower(40.0, 65.0)
        val pRef = rangePower(200.0, 2000.0)
        humLowSum += pHum
        humMidSum += pRef

        // LTAS 与频谱图列
        for (b in 0 until ltasBands) {
            val lo = ltasLo[b]
            val hi = ltasHi[b]
            if (hi >= lo) {
                var s = 0.0
                for (k in lo..hi) s += powSpec[k]
                ltasEnergy[b] += s
                colAccum[b] += s
            }
        }
        addSpectrogramColumn()

        // --- 音高、声门、共鸣（仅在有一定能量时） ---
        if (rmsDb > -55.0) {
            detectPitch(a, mean, sumSq)
            val f0 = pitchOut[0]
            val periodicity = pitchOut[1]
            if (f0 >= 50.0 && f0 <= 900.0 && periodicity >= 0.40) {
                f0Voiced.add(f0.toFloat())
                f0All[f0All.size - 1] = f0.toFloat()
                val hnr = if (periodicity >= 0.999) 40.0 else 10.0 * log10(max(1e-3, periodicity) / (1.0 - min(0.999, periodicity)))
                hnrSum += hnr
                voiceDetailFrames++

                // H1-H2
                val h = h1h2(f0)
                if (!h.isNaN()) {
                    h1h2Sum += h
                    h1h2Count++
                    h1h2List.add(h.toFloat())
                    h1h2Series[h1h2Series.size - 1] = h.toFloat()
                    if (h > 10.0) breathyCount++
                }
                // CPP
                val cpp = cepstralPeakProminence()
                if (!cpp.isNaN()) cppSum += cpp
                // 共振峰
                if (extractFormants(a, mean, formantOut)) {
                    val f1 = formantOut[0]
                    val f2 = formantOut[1]
                    val f3 = formantOut[2]
                    val f4 = formantOut[3]
                    if (f1 in 150f..1200f && f2 in 500f..3200f && f3 in 1500f..4800f && f4 in 2400f..6000f) {
                        f1List.add(f1); f2List.add(f2); f3List.add(f3); f4List.add(f4)
                        bw1List.add(formantOut[4]); bw3List.add(formantOut[6])
                        f1Series[f1Series.size - 1] = f1
                        f2Series[f2Series.size - 1] = f2
                        f3Series[f3Series.size - 1] = f3
                        f4Series[f4Series.size - 1] = f4
                        // H1-A1 / H1-A3：H1 与最接近 F1 / F3 的谐波峰值之差（dB）
                        val h1Amp = harmonicAmp(f0)
                        if (h1Amp > 1e-10) {
                            val n1 = max(1, (f1 / f0).roundToInt())
                            val n3 = max(1, (f3 / f0).roundToInt())
                            val fA1 = n1 * f0
                            val fA3 = n3 * f0
                            if (fA1 < rate / 2.0 * 0.95) {
                                val a1Amp = harmonicAmp(fA1)
                                if (a1Amp > 1e-10) {
                                    val d = 20.0 * log10(h1Amp / a1Amp)
                                    h1a1Sum += d
                                    h1a1Count++
                                    h1a1Series[h1a1Series.size - 1] = d.toFloat()
                                }
                            }
                            if (fA3 < rate / 2.0 * 0.95) {
                                val a3Amp = harmonicAmp(fA3)
                                if (a3Amp > 1e-10) {
                                    val d = 20.0 * log10(h1Amp / a3Amp)
                                    h1a3Sum += d
                                    h1a3Count++
                                    h1a3Series[h1a3Series.size - 1] = d.toFloat()
                                }
                            }
                        }
                    }
                }
                // Jitter / Shimmer（逐帧近似）
                val period = rate / f0
                val amp = sqrt(sumSq / win)
                if (frameNo - prevVoicedIdx <= 2) {
                    jitterNum += abs(period - prevPeriod)
                    jitterDen += (period + prevPeriod) / 2.0
                    shimmerNum += abs(amp - prevAmp)
                    shimmerDen += (amp + prevAmp) / 2.0
                }
                prevVoicedIdx = frameNo
                prevPeriod = period
                prevAmp = amp
            }
        }
    }

    // -----------------------------------------------------------------------
    // Pitch via FFT autocorrelation
    // -----------------------------------------------------------------------
    private fun detectPitch(a: FloatArray, mean: Double, energy: Double) {
        pitchOut[0] = 0.0
        pitchOut[1] = 0.0
        if (energy < 1e-7) return
        Arrays.fill(pRe, 0.0)
        Arrays.fill(pIm, 0.0)
        pPrefix[0] = 0.0
        for (i in 0 until win) {
            val v = a[i].toDouble() - mean
            pRe[i] = v
            pPrefix[i + 1] = pPrefix[i] + v * v
        }
        AudioLab.LabFft.fft(pRe, pIm, false)
        for (i in 0 until nfft) {
            val p = pRe[i] * pRe[i] + pIm[i] * pIm[i]
            pRe[i] = p
            pIm[i] = 0.0
        }
        AudioLab.LabFft.fft(pRe, pIm, true)
        val minLag = max(1, floor(rate / 800.0).toInt())
        val maxLag = min(win - 2, floor(rate / 60.0).toInt())
        if (maxLag <= minLag + 2) return
        var globalMax = 0.0
        Arrays.fill(pitchR, 0, maxLag + 2, 0.0)
        for (lag in 1..maxLag) {
            val e0 = pPrefix[win - lag]
            val e1 = pPrefix[win] - pPrefix[lag]
            val den = sqrt(e0 * e1)
            val r = if (den > 1e-12) pRe[lag] / den else 0.0
            pitchR[lag] = r
            if (lag >= minLag && r > globalMax) globalMax = r
        }
        if (globalMax < 0.40) return
        val threshold = max(0.40, globalMax * 0.80)
        var bestLag = -1
        for (lag in (minLag + 1) until maxLag) {
            val r = pitchR[lag]
            if (r >= threshold && r >= pitchR[lag - 1] && r >= pitchR[lag + 1]) {
                bestLag = lag
                break
            }
        }
        if (bestLag < 0) {
            var bestR = -1.0
            for (lag in minLag..maxLag) {
                if (pitchR[lag] > bestR) { bestR = pitchR[lag]; bestLag = lag }
            }
        }
        if (bestLag < minLag) return
        val y0 = pitchR[bestLag - 1]
        val y1 = pitchR[bestLag]
        val y2 = pitchR[bestLag + 1]
        val denom = y0 - 2 * y1 + y2
        val delta = if (abs(denom) > 1e-12) (0.5 * (y0 - y2) / denom).coerceIn(-0.5, 0.5) else 0.0
        val refined = bestLag + delta
        if (refined <= 0.5) return
        val f0 = rate / refined
        if (f0 in 50.0..900.0) {
            pitchOut[0] = f0
            pitchOut[1] = pitchR[bestLag]
        }
    }

    private fun harmonicAmp(target: Double): Double {
        if (target <= 0 || target >= nyqBin * binHz * 0.97) return 0.0
        val bw = max(1.0, target * 0.10)
        val lo = max(1, floor((target - bw) / binHz).toInt())
        val hi = min(nyqBin, ceil((target + bw) / binHz).toInt())
        var mx = 0.0
        for (k in lo..hi) if (magSpec[k] > mx) mx = magSpec[k]
        return mx
    }

    private fun h1h2(f0: Double): Double {
        if (2.0 * f0 >= rate / 2.0 * 0.97) return Double.NaN
        val h1 = harmonicAmp(f0)
        val h2 = harmonicAmp(2.0 * f0)
        if (h1 <= 1e-10 || h2 <= 1e-10) return Double.NaN
        return 20.0 * log10(h1 / h2)
    }

    private fun cepstralPeakProminence(): Double {
        cepRe[0] = 20.0 * log10(magSpec[0] + 1e-9)
        cepIm[0] = 0.0
        for (k in 1 until win / 2) {
            val db = 20.0 * log10(magSpec[k] + 1e-9)
            cepRe[k] = db
            cepRe[win - k] = db
            cepIm[k] = 0.0
            cepIm[win - k] = 0.0
        }
        cepRe[win / 2] = 20.0 * log10(magSpec[win / 2] + 1e-9)
        cepIm[win / 2] = 0.0
        AudioLab.LabFft.fft(cepRe, cepIm, true)
        val qMin = max(2, (rate / 500.0).toInt())
        val qMax = min(win / 2 - 2, (rate / 60.0).toInt())
        if (qMax <= qMin + 2) return Double.NaN
        var peak = -1e18
        var sum = 0.0
        var cnt = 0
        for (q in qMin..qMax) {
            val v = cepRe[q]
            if (v > peak) peak = v
            sum += v
            cnt++
        }
        return peak - sum / cnt
    }

    private fun extractFormants(a: FloatArray, mean: Double, out: FloatArray): Boolean {
        val m = ((win - 1) * 16000.0 / rate).toInt() + 1
        if (m < 64 || m > lpcBuf.size) return false
        for (i in 0 until m) {
            val pos = i * rate / 16000.0
            val i0 = min(win - 1, pos.toInt())
            val i1 = min(win - 1, i0 + 1)
            val f = pos - i0
            lpcBuf[i] = (a[i0] * (1 - f) + a[i1] * f - mean).toDouble()
        }
        var prev = lpcBuf[0]
        for (i in 0 until m) {
            val cur = lpcBuf[i]
            val emph = if (i == 0) cur - 0.97 * cur else cur - 0.97 * prev
            prev = cur
            lpcBuf[i] = emph * (0.54 - 0.46 * cos(2.0 * PI * i / (m - 1)))
        }
        val order = 14
        val r = DoubleArray(order + 1)
        for (lag in 0..order) {
            var s = 0.0
            for (i in lag until m) s += lpcBuf[i] * lpcBuf[i - lag]
            r[lag] = s
        }
        if (r[0] < 1e-9) return false
        r[0] = r[0] * 1.0001 + 1e-10
        val lpc = DoubleArray(order + 1)
        lpc[0] = 1.0
        var err = r[0]
        for (i in 1..order) {
            var accv = r[i]
            for (j in 1 until i) accv += lpc[j] * r[i - j]
            val k = -accv / err
            val tmp = lpc.copyOf()
            for (j in 1 until i) lpc[j] = tmp[j] + k * tmp[i - j]
            lpc[i] = k
            err *= (1.0 - k * k)
            if (err < 1e-12) break
        }
        val grid = 256
        val fMax = 5500.0
        val df = fMax / (grid - 1)
        for (g in 0 until grid) {
            val f = g * df
            var re = 1.0
            var im = 0.0
            for (k in 1..order) {
                val ang = 2.0 * PI * f * k / 16000.0
                re += lpc[k] * cos(ang)
                im -= lpc[k] * sin(ang)
            }
            lpcEnv[g] = -10.0 * log10(re * re + im * im + 1e-12)
        }
        var globalMax = -1e9
        for (g in 0 until grid) if (lpcEnv[g] > globalMax) globalMax = lpcEnv[g]
        val peaks = ArrayList<Double>()
        var g = 1
        while (g < grid - 1) {
            if (lpcEnv[g] > lpcEnv[g - 1] && lpcEnv[g] >= lpcEnv[g + 1] && lpcEnv[g] > globalMax - 26.0) {
                var lmin = lpcEnv[g]
                for (k in max(0, g - 25) until g) if (lpcEnv[k] < lmin) lmin = lpcEnv[k]
                var rmin = lpcEnv[g]
                for (k in (g + 1)..min(grid - 1, g + 25)) if (lpcEnv[k] < rmin) rmin = lpcEnv[k]
                val prom = lpcEnv[g] - max(lmin, rmin)
                val freq = g * df
                if (prom > 2.0 && freq >= 180.0) {
                    val target = lpcEnv[g] - 3.0
                    var li = g
                    while (li > 0 && lpcEnv[li] > target) li--
                    var ri = g
                    while (ri < grid - 1 && lpcEnv[ri] > target) ri++
                    val bw = (ri - li) * df
                    if (bw > 0 && bw < 800.0) {
                        val y0 = lpcEnv[g - 1]
                        val y1 = lpcEnv[g]
                        val y2 = lpcEnv[g + 1]
                        val den = y0 - 2 * y1 + y2
                        val delta = if (abs(den) > 1e-9) (0.5 * (y0 - y2) / den).coerceIn(-0.5, 0.5) else 0.0
                        peaks.add((g + delta) * df)
                        peaks.add(bw)
                    }
                }
            }
            g++
        }
        if (peaks.size < 8) return false
        for (p in 0 until 4) {
            out[p] = peaks[p * 2].toFloat()
            out[4 + p] = peaks[p * 2 + 1].toFloat()
        }
        return true
    }

    // -----------------------------------------------------------------------
    // 汇总、评分、指标表
    // -----------------------------------------------------------------------
    private fun finish(): Map<String, Any?> {
        if (finishDone) throw IllegalStateException("analysis already finished")
        finishDone = true
        if (totalSamples < rate / 20 || frameCount < 1) throw IllegalStateException("音频过短（不足一帧分析窗口），无法分析")
        if (kwCount > 0) {
            kwPower.add(kwAccum / kwCount)
            kwAccum = 0.0; kwCount = 0
        }
        val durationSec = totalSamples.toDouble() / rate

        // 尾段频谱列
        if (colFrames > 0) {
            val col = FloatArray(ltasBands)
            for (b in 0 until ltasBands) col[b] = (colAccum[b] / colFrames).toFloat()
            specCols.add(col)
            colFrames = 0
        }

        val rmsArr = rmsList.toArray()
        val sortedRms = rmsArr.copyOf().also { it.sort() }
        val totalFrames = max(1, frameCount.toInt())
        val activeF = max(1, activeFrames)

        // 基础电平
        val rmsDbfs = 10.0 * log10(sumSqRaw / max(1L, totalSamples) + 1e-20)
        val peakDbfs = if (peakAbs <= 1e-9) -120.0 else 20.0 * log10(peakAbs)
        val truePeak = max(peakAbs, interPeak)
        val truePeakDbtp = if (truePeak <= 1e-9) -120.0 else 20.0 * log10(truePeak)
        val noiseDbfs = AudioLab.percentileOf(sortedRms, 5.0)
        val speechVals = rmsArr.filter { it > -50f }.toFloatArray()
        val speechSorted = speechVals.copyOf().also { it.sort() }
        val speechDbfs = if (speechSorted.isNotEmpty()) AudioLab.medianOf(speechSorted) else AudioLab.medianOf(sortedRms)
        val activeVals = rmsArr.filter { it > -60f }.toFloatArray()
        val activeSorted = activeVals.copyOf().also { it.sort() }
        val p10 = if (activeSorted.isNotEmpty()) AudioLab.percentileOf(activeSorted, 10.0) else noiseDbfs
        val p90 = if (activeSorted.isNotEmpty()) AudioLab.percentileOf(activeSorted, 90.0) else speechDbfs
        val dynamicDb = p90 - p10
        val snrDb = speechDbfs - noiseDbfs
        val clipPct = clippedFrames.toDouble() / totalFrames * 100.0
        val dcOffset = abs(sumRaw / max(1L, totalSamples))
        val dcPct = dcOffset * 100.0
        val silencePct = rmsArr.count { it < -60f }.toDouble() / totalFrames * 100.0
        val envStd = if (activeVals.isNotEmpty()) {
            val meanV = activeVals.average()
            sqrt(activeVals.sumOf { (it - meanV) * (it - meanV) } / activeVals.size)
        } else 0.0

        // LUFS
        val kw = kwPower.toArray()
        val lu = computeLufs(kw)
        val integrated = lu.first
        val momentaryMax = lu.second
        val shortTermMax = lu.third
        val plr = if (integrated != null) truePeakDbtp - integrated else null

        // 停顿/活动
        var activity45 = 0
        var pauseFrames = 0
        var pauseCount = 0
        var run = 0
        for (v in rmsArr) {
            if (v > -45f) {
                activity45++
                if (run >= 20) {
                    pauseCount++
                    pauseFrames += run
                }
                run = 0
            } else {
                run++
            }
        }
        if (run >= 20) { pauseCount++; pauseFrames += run }
        val activityPct = activity45.toDouble() / totalFrames * 100.0
        val pausePct = pauseFrames.toDouble() / totalFrames * 100.0
        val avgPauseSec = if (pauseCount > 0) pauseFrames.toDouble() / pauseCount / 100.0 else null

        // 0.2.3：语流统计（最长停顿、最长连续发声、停顿次数、发声段数）
        var longestPauseSec = 0.0
        var longestSpeechSec = 0.0
        var speechSegments = 0
        run {
            var curSilent = 0
            var curSpeech = 0
            var inSpeech = false
            for (v in rmsArr) {
                if (v > -45f) {
                    if (!inSpeech) { speechSegments++; inSpeech = true; curSpeech = 0 }
                    curSpeech++
                    if (curSpeech > longestSpeechSec * 100) longestSpeechSec = curSpeech / 100.0
                    if (curSilent >= 20 && curSilent > longestPauseSec * 100) longestPauseSec = curSilent / 100.0
                    curSilent = 0
                } else {
                    inSpeech = false
                    curSilent++
                    if (curSilent > longestPauseSec * 100) longestPauseSec = curSilent / 100.0
                    curSpeech = 0
                }
            }
        }
        val pauseCountVal = pauseCount
        val speechSegPerMin = if (durationSec > 1.0) speechSegments / (durationSec / 60.0) else null
        val avgSpeechSegSec = if (speechSegments > 0) (activity45.toDouble() / 100.0) / speechSegments else null

        // 0.2.3：短时响度范围 LRA（3s 窗、1s 步进，近似 BS.1770 门限思路）
        val lraLu = run {
            val winFrames = 300
            val stepFrames = 100
            if (rmsArr.size < winFrames + stepFrames) return@run null
            val vals = ArrayList<Double>()
            var st = 0
            while (st + winFrames <= rmsArr.size) {
                var energy = 0.0
                for (j in st until st + winFrames) {
                    val db = rmsArr[j].toDouble()
                    energy += 10.0.pow(db / 10.0)
                }
                val l = 10.0 * log10(energy / winFrames + 1e-20)
                if (l > -70.0) vals.add(l)
                st += stepFrames
            }
            if (vals.size < 2) return@run null
            vals.sort()
            val meanPowerFirst = vals.sumOf { 10.0.pow(it / 10.0) } / vals.size
            val relGate = 10.0 * log10(meanPowerFirst + 1e-20) - 20.0
            val gated = vals.filter { it >= relGate }
            if (gated.size < 2) return@run null
            val p10 = gated[(gated.size * 0.10).toInt().coerceIn(0, gated.size - 1)]
            val p95 = gated[(gated.size * 0.95).toInt().coerceIn(0, gated.size - 1)]
            (p95 - p10).coerceAtLeast(0.0)
        }

        // 0.2.3：带时间点的问题事件（削波 / 喷麦 / 齿音 / 嗡声 / 突发噪声）
        val allEvents = ArrayList<Map<String, Any?>>()
        allEvents.addAll(clipEvents)
        if (clipEventStartMs >= 0 && clipEvents.size < 12) {
            allEvents.add(linkedMapOf(
                "type" to "clip", "label" to "硬削波", "startMs" to clipEventStartMs,
                "endMs" to clipEventLastMs, "severity" to "high",
                "detail" to "采样值触及满刻度，可能产生刺耳失真",
            ))
        }
        val lfArr = lfFrameRatio.toArray()
        val hfArr = hfFrameRatio.toArray()
        val humArr = humFrameDb.toArray()
        fun collectRuns(pred: (Int) -> Boolean, minFrames: Int, maxGap: Int, cap: Int): List<IntArray> {
            val res = ArrayList<IntArray>()
            var start = -1
            var last = -1
            val n = rmsArr.size
            for (i in 0 until n) {
                if (pred(i)) {
                    if (start < 0) start = i
                    last = i
                } else if (start >= 0 && i - last > maxGap) {
                    if (last - start + 1 >= minFrames) res.add(intArrayOf(start, last))
                    start = -1
                }
            }
            if (start >= 0 && last - start + 1 >= minFrames) res.add(intArrayOf(start, last))
            return res.take(cap)
        }
        val plosiveRuns = collectRuns({ i -> rmsArr[i] > -26f && lfArr.getOrElse(i) { 0f } > 0.40f }, 1, 4, 6)
        for (r in plosiveRuns) allEvents.add(linkedMapOf(
            "type" to "plosive", "label" to "疑似喷麦/低频冲击",
            "startMs" to r[0] * 10L, "endMs" to r[1] * 10L, "severity" to "medium",
            "detail" to "短时 150 Hz 以下能量占比偏高，可能由近距离爆破音或气流冲击造成",
        ))
        val sibRuns = collectRuns({ i -> rmsArr[i] > -42f && hfArr.getOrElse(i) { 0f } > 0.38f }, 2, 4, 6)
        for (r in sibRuns) allEvents.add(linkedMapOf(
            "type" to "sibilance", "label" to "疑似齿音偏重",
            "startMs" to r[0] * 10L, "endMs" to r[1] * 10L, "severity" to "low",
            "detail" to "4–9 kHz 能量占比连续偏高，可考虑在后期轻度去齿音或降低高频增益",
        ))
        val humRuns = collectRuns({ i -> humArr.getOrElse(i) { -120f } > -12f }, 40, 12, 4)
        for (r in humRuns) allEvents.add(linkedMapOf(
            "type" to "hum", "label" to "低频嗡声段",
            "startMs" to r[0] * 10L, "endMs" to r[1] * 10L, "severity" to "medium",
            "detail" to "40–65 Hz 相对 200–2000 Hz 能量偏高，留意电源/空调/设备嗡声",
        ))
        val burstRuns = run {
            val res = ArrayList<IntArray>()
            var i = 5
            while (i < rmsArr.size) {
                val cur = rmsArr[i]
                if (cur > -28f) {
                    val prev = FloatArray(5) { rmsArr[i - 5 + it] }
                    prev.sort()
                    if (cur - prev[2] > 16f) {
                        var e = i
                        while (e + 1 < rmsArr.size && e - i < 8 && rmsArr[e + 1] > prev[2] + 8f) e++
                        res.add(intArrayOf(i, e))
                        i = e + 1
                        continue
                    }
                }
                i++
            }
            res.take(6)
        }
        for (r in burstRuns) allEvents.add(linkedMapOf(
            "type" to "burst", "label" to "电平突增/突发噪声",
            "startMs" to r[0] * 10L, "endMs" to r[1] * 10L, "severity" to "medium",
            "detail" to "电平在 50 ms 内突然抬升超过约 16 dB，可能是碰麦、桌面敲击或环境突发声",
        ))
        allEvents.sortBy { (it["startMs"] as? Long) ?: 0L }
        val eventSummary = if (allEvents.isEmpty()) "未发现明显削波/喷麦/齿音/嗡声/突发噪声" else
            allEvents.take(8).joinToString("；") { e ->
                val s = ((e["startMs"] as? Long) ?: 0L) / 1000.0
                val en = ((e["endMs"] as? Long) ?: 0L) / 1000.0
                "${e["label"]} ${String.format(Locale.US, "%.2f", s)}–${String.format(Locale.US, "%.2f", en)} s"
            } + if (allEvents.size > 8) " 等共 ${allEvents.size} 处" else ""

        // F0
        val f0Arr = f0Voiced.toArray()
        val f0Sorted = f0Arr.copyOf().also { it.sort() }
        val f0Median = if (f0Sorted.isNotEmpty()) AudioLab.medianOf(f0Sorted) else Double.NaN
        val f0Mean = if (f0Sorted.isNotEmpty()) f0Sorted.average() else Double.NaN
        val f0P5 = if (f0Sorted.isNotEmpty()) AudioLab.percentileOf(f0Sorted, 5.0) else Double.NaN
        val f0P95 = if (f0Sorted.isNotEmpty()) AudioLab.percentileOf(f0Sorted, 95.0) else Double.NaN
        val f0Min = if (f0Sorted.isNotEmpty()) f0Sorted.first().toDouble() else Double.NaN
        val f0Max = if (f0Sorted.isNotEmpty()) f0Sorted.last().toDouble() else Double.NaN
        val pitchRangeSt = if (f0P5 > 0 && f0P95 > 0) 12.0 * log2(f0P95 / f0P5) else Double.NaN
        val voicedPct = f0Voiced.size.toDouble() / totalFrames * 100.0
        // F0 斜率 & 半音标准差
        var f0SdSt = Double.NaN
        var f0Slope = Double.NaN
        if (f0Sorted.isNotEmpty() && f0Median > 0) {
            var sumSq = 0.0
            var sx = 0.0; var sy = 0.0; var sxx = 0.0; var sxy = 0.0
            var n = 0
            for (i in 0 until f0All.size) {
                val f = f0All[i]
                if (f > 0f) {
                    val st = 12.0 * log2(f / f0Median)
                    sumSq += st * st
                    val t = i * hop.toDouble() / rate
                    sx += t; sy += st; sxx += t * t; sxy += t * st
                    n++
                }
            }
            if (n > 2) {
                f0SdSt = sqrt(sumSq / n)
                val den = n * sxx - sx * sx
                if (abs(den) > 1e-9) f0Slope = (n * sxy - sx * sy) / den
            }
        }

        // 声门/稳定性
        val hnrDb = if (voiceDetailFrames > 0) hnrSum / voiceDetailFrames else Double.NaN
        val h1h2Db = if (h1h2Count > 0) h1h2Sum / h1h2Count else Double.NaN
        val h1a1Db = if (h1a1Count > 0) h1a1Sum / h1a1Count else Double.NaN
        val h1a3Db = if (h1a3Count > 0) h1a3Sum / h1a3Count else Double.NaN
        val cppDb = if (voiceDetailFrames > 0) cppSum / voiceDetailFrames else Double.NaN
        val jitterPct = if (jitterDen > 0) jitterNum / jitterDen * 100.0 else Double.NaN
        val shimmerPct = if (shimmerDen > 0) shimmerNum / shimmerDen * 100.0 else Double.NaN
        val breathyPct = if (h1h2Count > 0) breathyCount.toDouble() / h1h2Count * 100.0 else Double.NaN

        // 频谱平均
        val centroidHz = centroidSum / activeF
        val centroidVar = max(0.0, centroidSqSum / activeF - centroidHz * centroidHz)
        val centroidSd = sqrt(centroidVar)
        val spreadHz = spreadSum / activeF
        val skewness = skewSum / activeF
        val kurtosis = kurtSum / activeF
        val roll85 = roll85Sum / activeF
        val roll95 = roll95Sum / activeF
        val roll99 = roll99Sum / activeF
        val flatness = flatSum / activeF
        val flux = fluxSum / activeF
        val entropy = entropySum / activeF
        val tiltDbOct = tiltSum / activeF
        val hammarbergDb = hammSum / activeF
        val singerPct = singerSum / activeF * 100.0
        val alphaRatioDb = alphaDbSum / activeF
        val nasalityDb = if (h1h2Count > 0 || activeF > 0) nasalDbSum / activeF else Double.NaN
        val balanceDb = balanceDbSum / activeF

        // 频段占比
        val totalBand = bandEnergy.sum().coerceAtLeast(1e-20)
        val bandPct = DoubleArray(8) { bandEnergy[it] / totalBand * 100.0 }
        val midHighTotal = (bandEnergy[1] + bandEnergy[2] + bandEnergy[3] + bandEnergy[4] + bandEnergy[5] + bandEnergy[6]).coerceAtLeast(1e-20)
        val airPct = bandEnergy[6] / midHighTotal * 100.0
        val lowMidBalance = 10.0 * log10(max(1e-20, bandPct[1]) / max(1e-20, bandPct[2]))

        // LTAS
        val ltasDbRaw = DoubleArray(ltasBands)
        for (b in 0 until ltasBands) {
            ltasDbRaw[b] = 10.0 * log10(ltasEnergy[b] / activeF + 1e-20)
        }
        var ltasMax = -1e9
        for (b in 0 until ltasBands) if (ltasDbRaw[b] > ltasMax) ltasMax = ltasDbRaw[b]
        val ltasDb = DoubleArray(ltasBands) { (ltasDbRaw[it] - ltasMax).coerceIn(-80.0, 0.0) }
        var ltasPeakHz = 0.0
        for (b in 0 until ltasBands) if (ltasDb[b] == 0.0) { ltasPeakHz = ltasHz[b]; break }
        val ltasHzOut = List(ltasBands) { ltasHz[it] }
        val ltasDbOut = List(ltasBands) { ltasDb[it] }

        val humDb = 10.0 * log10((humLowSum / 25.0 + 1e-20) / (humMidSum / 1800.0 + 1e-20))

        // 共振峰
        val f1 = formantMedian(f1List)
        val f2 = formantMedian(f2List)
        val f3 = formantMedian(f3List)
        val f4 = formantMedian(f4List)
        val f1Bw = formantMedian(bw1List)
        val f3Bw = formantMedian(bw3List)
        val f2f1 = if (f1 != null && f1 > 0 && f2 != null) f2 / f1 else null
        val formantDisp = if (f1 != null && f3 != null) (f3 - f1) / 2.0 else null
        var vtl: Double? = null
        if (f3 != null && f4 != null && f3 > 500 && f4 > 500) {
            val c = 34300.0
            val v3 = 5.0 * c / (4.0 * f3)
            val v4 = 7.0 * c / (4.0 * f4)
            val v = (v3 + v4) / 2.0
            if (v in 5.0..30.0) vtl = v
        }

        // ---------------- 评分（启发式，仅用于同一批素材横向比较） ----------------
        val recScore = run {
            var s = 100.0
            if (peakDbfs > -0.5) s -= 25 else if (peakDbfs > -1.5) s -= 10
            if (snrDb < 20) s -= 30 else if (snrDb < 30) s -= 15 else if (snrDb < 40) s -= 5
            if (integrated != null) {
                if (integrated < -26) s -= 14 else if (integrated < -20) s -= 6 else if (integrated > -10) s -= 8
            }
            if (clipPct > 0.05) s -= 20 else if (clipPct > 0) s -= 8
            if (dcPct > 0.5) s -= 8
            s.coerceIn(0.0, 100.0)
        }
        val stabilityScore = run {
            var s = 50.0
            if (hnrDb.isNaN()) return@run Double.NaN
            if (hnrDb >= 20) s += 25 else if (hnrDb >= 12) s += 12 else s -= 5
            if (!cppDb.isNaN()) { if (cppDb >= 1.5) s += 15 else if (cppDb >= 0.5) s += 7 }
            if (!jitterPct.isNaN()) { if (jitterPct < 1.0) s += 10 else if (jitterPct > 2.0) s -= 10 }
            if (!shimmerPct.isNaN()) { if (shimmerPct < 3.0) s += 10 else if (shimmerPct > 6.0) s -= 10 }
            s.coerceIn(0.0, 100.0)
        }
        val closureScore = run {
            if (hnrDb.isNaN()) return@run Double.NaN
            var s = 50.0
            if (hnrDb >= 20) s += 22 else if (hnrDb >= 14) s += 12 else if (hnrDb >= 8) s += 2 else s -= 12
            if (!cppDb.isNaN()) { if (cppDb >= 1.5) s += 16 else if (cppDb >= 0.5) s += 8 else s -= 4 }
            if (!breathyPct.isNaN()) s -= breathyPct * 0.35
            s.coerceIn(0.0, 100.0)
        }
        val brightnessScore = run {
            val centScore = (100.0 - abs(log2(max(1.0, centroidHz) / 2000.0)) * 35.0).coerceIn(0.0, 100.0)
            val presScore = (100.0 - abs(log10((bandPct[4] + 0.5) / 14.0)) * 40.0).coerceIn(0.0, 100.0)
            val tiltScore = (100.0 - abs(tiltDbOct + 8.0) * 12.0).coerceIn(0.0, 100.0)
            (centScore * 0.4 + presScore * 0.35 + tiltScore * 0.25).coerceIn(0.0, 100.0)
        }
        val resonanceScore = run {
            var s = 62.0 + min(22.0, singerPct * 2.5)
            if (f3 != null) s += 10
            if (flatness < 0.35) s += 6
            s.coerceIn(0.0, 100.0)
        }
        // ---------------- 警告 ----------------
        if (rate < 32000) warnings.add("采样率低于 48 kHz（${rate / 1000.0} kHz），8–16 kHz 空气感频段不完整")
        if (input.name.lowercase(Locale.US).substringAfterLast('.', "") in listOf("mp3", "m4a", "aac", "ogg", "opus")) {
            warnings.add("源文件为有损压缩格式，高频与噪声类指标含编码器影响")
        }
        if (srcChannels > 1) warnings.add("多声道源已下混为单声道后分析，声道差异未单独统计")
        if (!f0Median.isNaN() && f0Median > 230.0) warnings.add("F0 中位数高于约 230 Hz，F2 / F3 与声道长度估计可靠性下降，仅供参考")
        if (durationSec < 1.5) warnings.add("音频短于 1.5 秒，噪声、停顿与动态类统计稳定性较差")
        if (voicedPct < 10.0) warnings.add("浊音帧较少，音高与声门类指标置信度较低")
        warnings.add("所有参数为本机信号处理估计，非临床诊断；F0>230Hz 时共振峰/声道长度请结合听感判断")

        // ---------------- 指标表 ----------------
        val b = AudioLab.MetricBuilder()
        val G1 = "电平与录音质量"
        b.add("sampleRateKHz", G1, "源采样率", "kHz", rate / 1000.0, 1, "44.1 / 48 kHz 常见", "文件采样率决定可分析最高频率（Nyquist = 采样率/2）；8–16 kHz 频段需 ≥32 kHz 采样率")
        b.addText("sourceFormat", G1, "源格式 / 分析声道", "${AudioLab.formatLabel(input.name, input.path)} · ${srcChannels} 声道 → 单声道分析", "无损优先；有损格式会带入编码影响", "分析在内存/临时缓存中解码，不改动原始录音文件；多声道下混为单声道")
        b.add("durationSec", G1, "时长", "s", durationSec, 2, "—", "用于判断统计样本是否充足；短于 1.5 秒时部分指标波动较大")
        b.add("peakDbfs", G1, "采样峰值电平", "dBFS", peakDbfs, 2, "-12 ~ -3 dBFS 较合适；≥ -0.1 接近削波", "最高采样点电平，反映录音增益与峰值余量；过高易削波，过低会损失动态")
        b.add("truePeakDb", G1, "真峰值（4×线性插值估计）", "dBTP", truePeakDbtp, 2, "建议 ≤ -1 dBTP", "估算采样点之间的峰值，评估编码/回放链路余量；本应用为插值近似，非认证真峰值表")
        b.add("rmsDbfs", G1, "整体平均电平", "dBFS", rmsDbfs, 2, "人声录音约 -26 ~ -14 dBFS", "整段信号均方根电平，反映整体录音响度与增益设置")
        b.add("lufsIntegrated", G1, "综合响度（K 计权近似）", "LUFS", integrated, 2, "播客人声约 -18 ~ -14 LUFS", "按 ITU-R BS.1770 思路做 K 计权 + 门限的综合响度估计，用于多文件响度对齐；非认证表")
        b.add("lufsShortMax", G1, "短时最大响度（3 秒窗）", "LUFS", shortTermMax, 2, "与综合响度相差 3~6 LU 属常见", "3 秒窗口最大响度，观察段落高潮/突然变响；时长不足 3 秒时退化为瞬态最大值")
        b.add("lufsMomentaryMax", G1, "瞬态最大响度（0.4 秒窗）", "LUFS", momentaryMax, 2, "不应高出综合响度 10 LU 以上", "0.4 秒窗口最大响度，用于发现爆音或突发尖峰")
        b.add("speechDbfs", G1, "语音有效电平", "dBFS", speechDbfs, 2, "-22 ~ -12 dBFS 较合适", "排除停顿后的语音帧中位电平，比整体 RMS 更贴近“说话时有多响”")
        b.add("noiseDbfs", G1, "本底噪声（5 百分位）", "dBFS", noiseDbfs, 2, "安静室内通常 ≤ -55 dBFS", "所有帧中最低 5% 的电平，近似环境/设备底噪")
        b.add("snrDb", G1, "信噪比", "dB", snrDb, 1, "≥35 干净；25–35 可用；<20 偏吵", "语音有效电平 − 本底噪声；越大越干净，低值说明环境或底噪明显")
        b.add("dynamicRangeDb", G1, "动态范围（p90 − p10）", "dB", dynamicDb, 1, "人声约 8–20 dB", "有效帧电平的 90 与 10 百分位差；过大说明忽大忽小，过小说明压缩/发平")
        b.add("clipPct", G1, "削波帧比例", "%", clipPct, 3, "应为 0%；>0.01% 建议降增益", "含满刻度采样的帧占比，硬削波会产生刺耳失真")
        b.add("dcOffsetPct", G1, "直流偏移", "%FS", dcPct, 4, "<0.1% FS 正常", "整段信号平均值偏离零点程度；过大影响动态余量并可能带来低频砰声")
        b.add("silencePct", G1, "数字静音占比", "%", silencePct, 1, "视素材而定", "低于 -60 dBFS 的帧占比，用于判断是否漏录/空白或过度降噪")
        b.add("plrDb", G1, "峰值响度比（PLR）", "dB", plr, 1, "6–14 dB 动态较自然", "真峰值 − 综合响度，衡量峰值相对平均响度的余量")
        b.add("lraLu", G1, "响度范围（LRA 近似）", "LU", lraLu, 1, "语音 4–12 LU 较自然；越大起伏越大", "按 3 秒短时响度窗、1 秒步进并做绝对/相对门限的近似 LRA，用于评估整体动态跨度；短音频不足 4 秒时显示 —")
        b.add("humDb", G1, "低频嗡声比（40–65 Hz vs 200–2000 Hz）", "dB", humDb, 1, "越低越干净；明显高于 -25 dB 需留意电源/空调嗡声", "比较电源/设备低频嗡声频段与中频的能量密度；低频分辨率受窗长限制")

        val G2 = "音高与韵律"
        b.add("f0Median", G2, "F0 中位数", "Hz", f0Median.takeIf { !it.isNaN() }, 1, "成年男声约 85–180；女声约 165–255（个体与表演差异大）", "基频中心，反映说话整体音高/声线高低；由自相关峰值估计")
        b.add("f0Mean", G2, "F0 均值", "Hz", f0Mean.takeIf { !it.isNaN() }, 1, "与中位数接近说明音高稳定", "浊音帧基频算术平均，容易被极高/极低离群帧拉动")
        b.add("f0P5", G2, "F0 第 5 百分位", "Hz", f0P5.takeIf { !it.isNaN() }, 1, "—", "低音端参考，反映说话中较低的音高位置")
        b.add("f0P95", G2, "F0 第 95 百分位", "Hz", f0P95.takeIf { !it.isNaN() }, 1, "—", "高音端参考，反映说话中较高的音高位置")
        b.add("f0Min", G2, "F0 最低值", "Hz", f0Min.takeIf { !it.isNaN() }, 1, "—", "最低浊音帧基频，可能是句尾下坠或偶然检测值")
        b.add("f0Max", G2, "F0 最高值", "Hz", f0Max.takeIf { !it.isNaN() }, 1, "—", "最高浊音帧基频，可能是重音或偶然检测值")
        b.add("pitchRangeSt", G2, "音高范围（P5–P95）", "半音", pitchRangeSt.takeIf { !it.isNaN() }, 1, "会话说 4–12 半音常见", "非极端音域宽度，描述说话时音高起伏范围")
        b.add("voicedPct", G2, "浊音帧占比", "%", voicedPct, 1, "连续朗读常见 40–70%", "检测到稳定基频的帧占比，反映声带周期性振动参与程度")
        b.add("f0Slope", G2, "F0 斜率（漂移）", "半音/秒", f0Slope.takeIf { !it.isNaN() }, 3, "接近 0 表示音高稳定", "浊音段音高随时间的线性趋势；正=渐高，负=渐低")
        b.add("f0SdSt", G2, "F0 半音标准差", "半音", f0SdSt.takeIf { !it.isNaN() }, 2, ">3 半音说明起伏明显", "以半音为单位衡量音高波动，越大抑扬顿挫/不稳定越明显")
        b.add("activityPct", G2, "活动段占比（> -45 dBFS）", "%", activityPct, 1, "视内容而定", "高于 -45 dBFS 的帧占比，近似说话/发声时间比例")
        b.add("avgPauseSec", G2, "平均停顿时长（≥0.2 秒）", "s", avgPauseSec, 2, "0.2–0.8 秒较自然", "连续低能量 ≥0.2 秒的停顿时长均值，含换气/句间停顿")
        b.add("pausePct", G2, "停顿占比", "%", pausePct, 1, "—", "停顿帧占整段比例，过高说明空白多，过低说明语流过密")
        b.add("pauseCount", G2, "停顿次数（≥0.2 秒）", "次", pauseCountVal.toDouble(), 0, "—", "连续低能量 ≥0.2 秒的停顿次数，用于估算语流节奏")
        b.add("longestPauseSec", G2, "最长停顿", "s", longestPauseSec, 2, "—", "整段中最长的一段低能量停顿，过长可能包含空白段或冷场")
        b.add("longestSpeechSec", G2, "最长连续发声", "s", longestSpeechSec, 2, "—", "连续高于 -45 dBFS 的最长时长，反映一口气能连续说/读多久")
        b.add("speechSegments", G2, "发声段数", "段", speechSegments.toDouble(), 0, "按句分段较自然", "被停顿切开的连续发声段数量")
        b.add("speechSegPerMin", G2, "每分钟发声段数", "段/分", speechSegPerMin, 1, "—", "语流密度指标：每分钟出现多少段连续发声；过高偏急促，过低偏稀疏")
        b.add("avgSpeechSegSec", G2, "平均发声段时长", "s", avgSpeechSegSec, 2, "—", "活动段总时长 / 发声段数，近似平均每句长度")

        val G3 = "声门闭合、气声与稳定性"
        b.add("hnrDb", G3, "谐噪比（HNR）", "dB", hnrDb.takeIf { !it.isNaN() }, 1, "≥20 干净；10–20 轻度噪；<10 明显虚/哑", "自相关周期性与非周期性成分比，越高声门闭合与发声越干净；受环境噪声影响")
        b.add("h1h2Db", G3, "H1–H2 谐波差", "dB", h1h2Db.takeIf { !it.isNaN() }, 1, "说话常见 3–10；>10 更偏气声，<3 更偏紧亮", "第一与第二谐波电平差；越大声门开相损耗越多、气声感越强")
        b.add("h1a1Db", G3, "H1–A1 谐波-共振峰差", "dB", h1a1Db.takeIf { !it.isNaN() }, 1, "说话常见约 0–20 dB；越大谱倾斜越陡、常偏气声/弱闭合", "H1 与最接近 F1 的谐波峰值之差；受第一共振峰与元音影响，适合同一元音或同批素材横向比较")
        b.add("h1a3Db", G3, "H1–A3 谐波-共振峰差", "dB", h1a3Db.takeIf { !it.isNaN() }, 1, "说话常见约 5–30 dB；越大高频衰减越快、气声/柔暗感越强", "H1 与最接近 F3 的谐波峰值之差；对声门闭合与高频能量敏感，受 F3 估计影响")
        b.add("cppDb", G3, "倒谱峰显著度（CPP）", "dB", cppDb.takeIf { !it.isNaN() }, 2, "相对值；越高越清晰稳定（不同素材横向比较更可靠）", "倒谱中基频周期峰的突出程度，反应发声规律性与声门闭合；帧级估计，非临床 Cepstral Peak Prominence 标准表")
        b.add("jitterPct", G3, "基频微扰（逐帧近似）", "%", jitterPct.takeIf { !it.isNaN() }, 2, "<1% 稳定；>2% 波动大", "相邻浊音帧周期的相对变化；本实现为帧级近似（10 ms 帧移），不能替代临床逐周期 Jitter")
        b.add("shimmerPct", G3, "振幅微扰（逐帧近似）", "%", shimmerPct.takeIf { !it.isNaN() }, 2, "<3% 稳定；>6% 波动大", "相邻浊音帧振幅的相对变化；帧级近似，受动态/气声影响")
        b.add("breathyPct", G3, "气声帧占比（H1–H2 > 10 dB）", "%", breathyPct.takeIf { !it.isNaN() }, 1, "越高气声感越强", "浊音帧中 H1–H2 超过 10 dB 的比例，粗略衡量漏气/虚声比例")

        val G4 = "频谱形状与亮度"
        b.add("centroidHz", G4, "频谱重心", "Hz", centroidHz, 0, "语音常见 1000–3000 Hz（随内容/音量变化）", "功率谱的频率重心，越高越明亮/靠前；受齿音、噪声与录音距离影响")
        b.add("centroidSdHz", G4, "频谱重心标准差", "Hz", centroidSd, 0, "—", "逐帧频谱重心的波动幅度，反映音色明暗变化大小")
        b.add("spreadHz", G4, "频谱展宽", "Hz", spreadHz, 0, "—", "能量围绕重心的分散宽度，越大频带越宽")
        b.add("skewness", G4, "频谱偏度", "", skewness, 2, "0 为左右对称", "谱形偏向高频（正）或低频（负）")
        b.add("kurtosis", G4, "频谱峰度", "", kurtosis, 2, "越大能量越集中", "谱形尖峰程度，高值表示能量集中在少数频段")
        b.add("rolloff85", G4, "85% 滚降频率", "Hz", roll85, 0, "—", "累积能量达到 85% 的频率，描述主体频带宽度")
        b.add("rolloff95", G4, "95% 滚降频率", "Hz", roll95, 0, "—", "累积能量达到 95% 的频率，对明亮度/高频含量敏感")
        b.add("rolloff99", G4, "99% 滚降频率", "Hz", roll99, 0, "—", "累积能量达到 99% 的频率，对微弱高频与空气感敏感")
        b.add("flatness", G4, "频谱平坦度", "", flatness, 3, "纯音接近 0，白噪声接近 1", "几何均/算术均比，低值偏乐音/共振明显，高值偏噪声/气声/沙沙声")
        b.add("flux", G4, "频谱通量", "", flux, 2, "—", "相邻帧归一化频谱的 L1 变化量，越大咬字/音色变化越快")
        b.add("entropy", G4, "谱熵", "", entropy, 3, "0–1，越大越分散", "功率谱分布的熵，反映能量集中程度")
        b.add("ltasPeakHz", G4, "长期平均谱（LTAS）峰值频率", "Hz", ltasPeakHz, 0, "—", "整段平均频谱能量最高的对数频段中心频率")
        b.add("band100_300", G4, "频段占比 100–300 Hz", "%", bandPct[1], 1, "—", "低频基音/胸腔共鸣区域占比")
        b.add("band300_1k", G4, "频段占比 300–1000 Hz", "%", bandPct[2], 1, "—", "低中频/元音主体区域占比")
        b.add("band1_2k", G4, "频段占比 1–2 kHz", "%", bandPct[3], 1, "—", "中频明亮度与靠前感区域占比")
        b.add("band2_4k", G4, "频段占比 2–4 kHz", "%", bandPct[4], 1, "—", "临场感/清晰度区域；过高可能刺耳、齿音重")
        b.add("band4_8k", G4, "频段占比 4–8 kHz", "%", bandPct[5], 1, "—", "明亮度/齿音区；随麦克风高频响应变化")
        b.add("band8_16k", G4, "频段占比 8–16 kHz", "%", bandPct[6], 2, "需 ≥32 kHz 采样率才完整", "高频空气感/嘶声区；采样率不足时只统计到 Nyquist")
        b.add("alphaRatioDb", G4, "Alpha 比（50–1000 vs 1000–5000 Hz）", "dB", alphaRatioDb, 1, "说话约 0–15 dB，越小越亮/靠前", "低频与中高频能量密度比，常用于评估明亮度与麦克风/声道倾斜")
        b.add("hammarbergDb", G4, "Hammarberg 指数", "dB", hammarbergDb, 1, "健康说话常见约 10–25 dB；越小越亮", "0–2000 Hz 最大谱幅与 2000–5000 Hz 最大谱幅差，用于横向比较明亮度")
        b.add("tiltDbOct", G4, "谱斜率（100–4000 Hz）", "dB/oct", tiltDbOct, 2, "语音常见 -6 ~ -12 dB/oct，越负越暗", "对数频率上的线性拟合斜率，反映整体高频衰减速度")
        b.add("singerPct", G4, "歌手共振峰能量（2.5–3.5 kHz）", "%", singerPct, 2, "—", "2500–3500 Hz 相对 100–8000 Hz 能量占比，越高穿透力/前靠感越强")
        b.add("airPct", G4, "空气感比例（8–16 kHz / 100–16000 Hz）", "%", airPct, 2, "需 ≥32 kHz 采样率", "8–16 kHz 相对 100–16000 Hz 能量占比，越高高频空气感越多")

        val G5 = "共鸣与声道"
        b.add("f1", G5, "F1 中位数", "Hz", f1, 0, "约 250–1000 Hz", "第一共振峰，与元音开口度/舌位高低相关；LPC 包络峰值估计")
        b.add("f2", G5, "F2 中位数", "Hz", f2, 0, "约 700–2500 Hz", "第二共振峰，与舌位前后/前腔共鸣相关；高 F0 时可靠性下降")
        b.add("f3", G5, "F3 中位数", "Hz", f3, 0, "约 2000–3500 Hz", "第三共振峰，与声道长度和上声道共鸣相关；高 F0 时仅供参考")
        b.add("f4", G5, "F4 中位数", "Hz", f4, 0, "约 3000–4500 Hz", "第四共振峰，辅助验证声道长度；高 F0 时仅供参考")
        b.add("f1Bw", G5, "F1 带宽", "Hz", f1Bw, 0, "带宽越窄共鸣越集中", "第一共振峰 -3 dB 带宽，过宽可能与气声/鼻化/阻尼有关")
        b.add("f3Bw", G5, "F3 带宽", "Hz", f3Bw, 0, "带宽越窄共鸣越集中", "第三共振峰带宽，辅助判断高频共鸣集中度")
        b.add("vtlCm", G5, "声道长度估计（VTL）", "cm", vtl, 1, "约 13–18 cm（个体/性别差异大）", "由 F3/F4 按四分之一波长模型估算；F0>230Hz 或共振峰误检时仅供参考")
        b.add("f2f1", G5, "F2/F1 比", "", f2f1, 2, "越高前腔/前靠感越强", "前腔与后腔共鸣相对关系，高值常对应更靠前/更亮的音色")
        b.add("formantDispersion", G5, "共振峰离散度 (F3−F1)/2", "Hz", formantDisp, 0, "—", "共振峰整体分布宽度，辅助描述声道共鸣空间")
        b.add("nasalityDb", G5, "鼻音化指标（250–400 vs 700–1100 Hz）", "dB", nasalityDb, 1, "相对值；越高越偏鼻/闷", "两段能量密度差，粗略参考鼻腔耦合；需结合听感与元音内容")
        b.add("balanceDb", G5, "前后腔平衡（100–300 vs 300–1000 Hz）", "dB", balanceDb, 1, "越接近 0 越平衡；越低越薄/靠前", "低频胸声与中频口腔能量密度比，评估厚薄与前后平衡")
        b.add("lowMidBalanceDb", G5, "低频/中频占比差（100–300 vs 300–1000 Hz）", "dB", lowMidBalance, 1, "—", "全段能量占比差，比逐帧平均更稳定")

        val G6 = "动态、表情与评分"
        b.add("envStdDb", G6, "响度包络起伏（标准差）", "dB", envStd, 1, "语音常见 4–10 dB；越大抑扬顿挫越明显", "有效帧 RMS 电平的标准差，衡量动态起伏与表现力")
        b.add("recordingScore", G6, "电平/录音质量评分", "分", recScore, 0, "0–100（启发式，越大越好）", "综合峰值余量、信噪比、综合响度、削波与直流偏移的启发式评分，仅用于同一批录音比较")
        b.add("stabilityScore", G6, "稳定性评分", "分", stabilityScore.takeIf { !it.isNaN() }, 0, "0–100（启发式）", "由 HNR、CPP、Jitter、Shimmer 综合的启发式评分；无浊音时为 —")
        b.add("closureScore", G6, "闭合度评分", "分", closureScore.takeIf { !it.isNaN() }, 0, "0–100（启发式）", "由 HNR、CPP 与气声帧占比估计的声门闭合/靠拢程度评分")
        b.add("brightnessScore", G6, "亮度评分", "分", brightnessScore, 0, "0–100（启发式）", "以频谱重心 2 kHz、2–4 kHz 占比与谱斜率 -8 dB/oct 为居中参考的启发式亮度评分，不是“越好越高”的审美评分")
        b.add("resonanceScore", G6, "共鸣评分", "分", resonanceScore, 0, "0–100（启发式）", "综合歌手共振峰占比、是否稳定检出 F3、频谱平坦度的启发式评分")

        val G7 = "立体声与相位"
        val st = stereoInfo
        if (st == null) {
            b.addText("stereoCorrelation", G7, "左右声道相关性", "不适用（单声道源）", "仅立体声源统计", "源文件为单声道（或分析解码为单声道），不计算声道相关性与相位")
        } else {
            val corr = st["correlation"] as? Double
            val width = st["widthDb"] as? Double
            val bal = st["balanceDb"] as? Double
            val phaseWarn = st["phaseWarning"] == true
            val nearMono = st["nearMono"] == true
            b.add("stereoCorrelation", G7, "左右声道相关性", "", corr, 3,
                "接近 +1 偏单声道；0 附近自然立体声；< -0.1 疑似反相",
                if (phaseWarn) "相关度为负，左右声道存在反相风险，单声道回放可能抵消变薄；请检查线材/声像设置"
                else if (nearMono) "相关度很高且侧信号弱，几乎等同双单声道录音，立体声宽度很窄"
                else "两声道波形相似度；正值越高越集中在中置，接近 0 则宽度更开")
            b.add("stereoWidthDb", G7, "立体声宽度（Side/Mid）", "dB", width, 1, "越负越窄；约 -12 ~ -3 dB 较有空间感", "侧信号（L−R）/2 与中信号（L+R）/2 的能量比，粗略衡量立体声展开程度")
            b.add("stereoBalanceDb", G7, "左右平衡（L − R）", "dB", bal, 2, "接近 0 dB 平衡；±3 dB 以内常见", "左声道与右声道 RMS 能量差，正值偏左、负值偏右")
            val phaseFlagText = if (phaseWarn) "疑似反相/抵消风险" else if (nearMono) "接近双单声道" else "未发现明显异常"
            b.addText("stereoPhaseFlag", G7, "相位风险", phaseFlagText, "—", "基于全段左右声道相关系数的启发式判断，不替代专业相位表")
        }

        val G8 = "问题定位（带时间点）"
        b.add("issueEventCount", G8, "定位事件数", "处", allEvents.size.toDouble(), 0, "越少越干净（齿音/喷麦少量出现属正常）", "综合削波、疑似喷麦、齿音偏重、低频嗡声段与电平突增的启发式定位结果，时间点为近似位置")
        b.addText("issueEvents", G8, "事件摘要", eventSummary, "建议结合听感复核", "事件按时间顺序列出起止位置；阈值属于启发式近似，可能受素材内容影响出现误报/漏报")
        b.add("clipEventCount", G8, "硬削波事件", "处", allEvents.count { it["type"] == "clip" }.toDouble(), 0, "应为 0", "按 >150 ms 间隔合并后的连续满刻度段数量")
        b.add("plosiveEventCount", G8, "疑似喷麦/低频冲击", "处", allEvents.count { it["type"] == "plosive" }.toDouble(), 0, "—", "高电平帧中 150 Hz 以下能量占比 >40% 的片段")
        b.add("sibilanceEventCount", G8, "疑似齿音偏重", "处", allEvents.count { it["type"] == "sibilance" }.toDouble(), 0, "—", "4–9 kHz 能量占比连续两帧以上 >38% 的片段")
        b.add("humEventCount", G8, "低频嗡声段", "处", allEvents.count { it["type"] == "hum" }.toDouble(), 0, "—", "40–65 Hz 相对中频能量比高于 -12 dB 且持续 ≥0.4 秒的片段")
        b.add("burstEventCount", G8, "电平突增", "处", allEvents.count { it["type"] == "burst" }.toDouble(), 0, "—", "50 ms 内电平抬升超过约 16 dB 的短事件")

        val metrics = b.items.map { it.toMap() }

        // 图表数据
        val waveform = downsamplePeaks(peakLinList, 480)
        val f0Curve = downsampleF0(f0All, 500)
        val f1Curve = downsampleSeries(f1Series, 600)
        val f2Curve = downsampleSeries(f2Series, 600)
        val f3Curve = downsampleSeries(f3Series, 600)
        val f4Curve = downsampleSeries(f4Series, 600)
        val h1h2Curve = downsampleSeries(h1h2Series, 600)
        val h1a1Curve = downsampleSeries(h1a1Series, 600)
        val h1a3Curve = downsampleSeries(h1a3Series, 600)
        val specOut = buildSpectrogram()
        val profile = buildVoiceProfile(
            f0Median = f0Median, f0P5 = f0P5, f0P95 = f0P95, voicedPct = voicedPct,
            f1 = f1, f2 = f2, f3 = f3, f4 = f4, vtl = vtl, f2f1 = f2f1,
            hnrDb = hnrDb, cppDb = cppDb, jitterPct = jitterPct, shimmerPct = shimmerPct,
            h1h2Db = h1h2Db, h1a1Db = h1a1Db, h1a3Db = h1a3Db, breathyPct = breathyPct,
            centroidHz = centroidHz, tiltDbOct = tiltDbOct, bandPct = bandPct,
            singerPct = singerPct, airPct = airPct, alphaRatioDb = alphaRatioDb,
            hammarbergDb = hammarbergDb, nasalityDb = nasalityDb, balanceDb = balanceDb,
            brightnessScore = brightnessScore, resonanceScore = resonanceScore,
            stabilityScore = stabilityScore, closureScore = closureScore,
            recScore = recScore,
            genderHint = input.gender,
        )

        val scores = mapOf(
            "recording" to recScore,
            "stability" to stabilityScore.takeIf { !it.isNaN() },
            "closure" to closureScore.takeIf { !it.isNaN() },
            "brightness" to brightnessScore,
            "resonance" to resonanceScore,
        )

        return mapOf(
            "ok" to true,
            "name" to input.name,
            "format" to AudioLab.formatLabel(input.name, input.path),
            "sampleRate" to rate,
            "sourceChannels" to srcChannels,
            "durationSec" to durationSec,
            "metrics" to metrics,
            "scores" to scores,
            "ltasHz" to ltasHzOut,
            "ltasDb" to ltasDbOut,
            "f0T" to f0Curve.first,
            "f0Hz" to f0Curve.second,
            "f1T" to f1Curve.first,
            "f1Hz" to f1Curve.second,
            "f2T" to f2Curve.first,
            "f2Hz" to f2Curve.second,
            "f3T" to f3Curve.first,
            "f3Hz" to f3Curve.second,
            "f4T" to f4Curve.first,
            "f4Hz" to f4Curve.second,
            "h1h2T" to h1h2Curve.first,
            "h1h2DbSeries" to h1h2Curve.second,
            "h1a1T" to h1a1Curve.first,
            "h1a1DbSeries" to h1a1Curve.second,
            "h1a3T" to h1a3Curve.first,
            "h1a3DbSeries" to h1a3Curve.second,
            "waveform" to waveform,
            "spectrogram" to mapOf("rows" to ltasBands, "cols" to specOut),
            "profile" to profile,
            "bands" to mapOf(
                "100_300" to bandPct[1], "300_1k" to bandPct[2], "1_2k" to bandPct[3],
                "2_4k" to bandPct[4], "4_8k" to bandPct[5], "8_16k" to bandPct[6],
            ),
            "warnings" to warnings,
            "events" to allEvents,
            "stereo" to st,
            "lraLu" to lraLu,
            "analysisVersion" to "1.1",
        )
    }

    private fun downsampleSeries(list: AudioLab.FloatList, maxPoints: Int): Pair<List<Double>, List<Double>> {
        val n = list.size
        if (n == 0) return Pair(emptyList(), emptyList())
        val target = min(n, maxPoints)
        val step = n.toDouble() / target
        val times = ArrayList<Double>(target)
        val vals = ArrayList<Double>(target)
        for (b in 0 until target) {
            val a = (b * step).toInt().coerceIn(0, n - 1)
            val e = (((b + 1) * step).toInt()).coerceIn(a + 1, n)
            var sum = 0.0
            var cnt = 0
            for (i in a until e) {
                val v = list[i]
                if (!v.isNaN()) { sum += v; cnt++ }
            }
            times.add(a * hop.toDouble() / rate)
            vals.add(if (cnt > 0) sum / cnt else Double.NaN)
        }
        return Pair(times, vals)
    }

    private fun buildVoiceProfile(
        f0Median: Double, f0P5: Double, f0P95: Double, voicedPct: Double,
        f1: Double?, f2: Double?, f3: Double?, f4: Double?, vtl: Double?, f2f1: Double?,
        hnrDb: Double, cppDb: Double, jitterPct: Double, shimmerPct: Double,
        h1h2Db: Double, h1a1Db: Double, h1a3Db: Double, breathyPct: Double,
        centroidHz: Double, tiltDbOct: Double, bandPct: DoubleArray,
        singerPct: Double, airPct: Double, alphaRatioDb: Double,
        hammarbergDb: Double, nasalityDb: Double, balanceDb: Double,
        brightnessScore: Double, resonanceScore: Double,
        stabilityScore: Double, closureScore: Double, recScore: Double,
        genderHint: String?,
    ): Map<String, Any?> {
        fun ok(v: Double?): Boolean = v != null && !v.isNaN() && !v.isInfinite()
        fun c100(v: Double): Double = (if (v.isNaN() || v.isInfinite()) 0.0 else v).coerceIn(0.0, 100.0)
        fun r1(v: Double): Double = (v * 10.0).roundToInt() / 10.0
        fun f1d(v: Double): String = String.format(Locale.US, "%.1f", v)
        val f0 = if (ok(f0Median)) f0Median else null
        val cent = if (ok(centroidHz)) centroidHz else 0.0
        val tilt = if (ok(tiltDbOct)) tiltDbOct else -9.0
        val lowMidBalance = 10.0 * log10(max(1e-6, bandPct[1]) / max(1e-6, bandPct[2]))
        val vtlV = if (ok(vtl)) vtl!! else 15.5
        val hnr = if (ok(hnrDb)) hnrDb else null
        val cpp = if (ok(cppDb)) cppDb else null
        val h1h2 = if (ok(h1h2Db)) h1h2Db else null
        val h1a1 = if (ok(h1a1Db)) h1a1Db else null
        val h1a3 = if (ok(h1a3Db)) h1a3Db else null
        val breathy = if (ok(breathyPct)) breathyPct else null

        // ---------- 性别（用户人工选填，不做自动性别推断） ----------
        val genderChoice = when (genderHint?.trim()?.lowercase()) {
            "male", "男" -> "male"
            "female", "女" -> "female"
            else -> null
        }
        val isMale = genderChoice == "male"
        val isFemale = genderChoice == "female"
        val genderLabel = when (genderChoice) { "male" -> "男"; "female" -> "女"; else -> "未选择" }
        val genderShort = when (genderChoice) { "male" -> "男（人工选填）"; "female" -> "女（人工选填）"; else -> "未选择" }
        val gBasis = ArrayList<String>()
        if (genderChoice == null) {
            gBasis.add("性别由用户人工选填；未选择时不估算年龄感与音色标签")
        } else {
            gBasis.add("人工选填：$genderLabel（作为年龄感/音色估算的基线）")
            if (f0 != null) gBasis.add("参考 F0 中位 ${f0.roundToInt()} Hz")
            if (ok(vtl)) gBasis.add("参考声道长度约 ${f1d(vtl!!)} cm")
        }
        val genderConf: Int? = null

        // ---------- 声线类型 / 年龄感（仅在人工选择性别后估算） ----------
        // 口径：年龄与声线类型主要按「声道长度（VTL，由 F1–F4 共振峰间距估计）+ F0」判定。
        // Jitter / Shimmer / HNR / 气声等「显老线索」只用于极强时才考虑老年音，不再把它们直接累加成成熟/老年。
        // 声线类型是配音/声乐语境下的风格分类，不等同于真实生理年龄。
        val brightWord = when {
            cent >= 2400 || brightnessScore >= 68 -> "清亮"
            cent > 0 && cent <= 1400 || brightnessScore <= 40 -> "柔暗"
            else -> "中性"
        }
        val vtlTypical = if (isFemale) 14.5 else 16.5
        val vtlKnown = ok(vtl)
        val vtlValue = if (vtlKnown) vtl!! else Double.NaN
        val ageLabel: String
        val ageRange: String
        val ageConf: Int?
        val ageBasisStr: String
        val timbreLabel: String
        val timbreDesc: String
        if (genderChoice == null) {
            ageLabel = "未选择性别 · 不估算"
            ageRange = "—"
            ageConf = null
            ageBasisStr = "年龄感以人工选择的男/女发声基线为参照；请先选择性别后再估算"
            timbreLabel = "未选择性别 · 不估算"
            timbreDesc = "声线类型（音色）以人工选择的男/女发声基线为参照，未选择性别时不生成（仅娱乐参考）；下方暗亮、气声等客观声学项仍可查看。"
        } else {
            // 1) 衰老/粗糙线索仅做辅助，且设置较高门槛
            var agingCues = 0.0
            val agingBasis = ArrayList<String>()
            if (ok(jitterPct)) {
                if (jitterPct > 3.5) agingCues += 2.0 else if (jitterPct > 2.4) agingCues += 1.0
                if (jitterPct > 2.4) agingBasis.add("Jitter ${f1d(jitterPct)}%")
            }
            if (ok(shimmerPct)) {
                if (shimmerPct > 9.0) agingCues += 2.0 else if (shimmerPct > 6.0) agingCues += 1.0
                if (shimmerPct > 6.0) agingBasis.add("Shimmer ${f1d(shimmerPct)}%")
            }
            if (hnr != null) {
                if (hnr < 9.0) agingCues += 2.0 else if (hnr < 14.0) agingCues += 1.0
                if (hnr < 14.0) agingBasis.add("HNR ${f1d(hnr)} dB")
            }
            if (breathy != null) {
                if (breathy > 60.0) agingCues += 1.5 else if (breathy > 42.0) agingCues += 0.8
            }
            if (ok(stabilityScore) && stabilityScore < 40.0) agingCues += 1.0
            if (ok(centroidHz) && centroidHz > 0 && centroidHz < 1100) agingCues += 0.5
            if (ok(tiltDbOct) && tiltDbOct < -14.0) agingCues += 0.5

            // 2) 按 F0（半音距离）与 VTL 对每个声线锚点做加权拟合：0.45×F0 + 0.55×VTL
            fun fitType(anchorF0: Double, anchorVtl: Double, spreadF: Double, spreadV: Double): Double {
                val fPart = if (f0 != null && f0 > 0 && anchorF0 > 0) {
                    val semis = 12.0 * ln(f0 / anchorF0) / ln(2.0)
                    (semis / spreadF).pow(2)
                } else 0.55
                val vPart = if (vtlKnown && anchorVtl > 0) {
                    ((vtlValue - anchorVtl) / spreadV).pow(2)
                } else 0.55
                return 0.45 * fPart + 0.55 * vPart
            }
            val typeBasis = ArrayList<String>()
            var chosen: String
            if (isMale) {
                val fits = linkedMapOf(
                    "正太音" to fitType(265.0, 12.8, 3.2, 1.0),
                    "少年音" to fitType(205.0, 14.8, 3.0, 1.0),
                    "青年音" to fitType(140.0, 16.2, 3.0, 1.1),
                    "青叔音" to fitType(108.0, 17.3, 2.8, 1.0),
                    "大叔音" to fitType(88.0, 18.0, 2.8, 1.0),
                )
                chosen = fits.minByOrNull { it.value }?.key ?: "青年音"
                // 硬约束：正太音必须同时满足高音与短声道；避免把成年男声高音/假声误判成正太
                if (f0 != null && vtlKnown && f0 >= 245.0 && vtlValue <= 13.6) chosen = "正太音"
                else if (chosen == "正太音" && (!vtlKnown || vtlValue > 14.4 || f0 == null || f0 < 215.0)) {
                    chosen = if (f0 != null && f0 >= 185.0) "少年音" else "青年音"
                }
                if ((chosen == "正太音" || chosen == "少年音") && vtlKnown && vtlValue >= 16.2 && (f0 == null || f0 < 195.0)) {
                    chosen = "青年音"
                }
                // 老年音必须同时有强衰老线索与偏长声道；年轻但沙哑/气声不判老
                if (agingCues >= 5.0 && vtlKnown && vtlValue >= 16.6) chosen = "老年音"
                typeBasis.add("男声锚点：正太≈265Hz/12.8cm · 少年≈205Hz/14.8cm · 青年≈140Hz/16.2cm · 青叔≈108Hz/17.3cm · 大叔≈88Hz/18.0cm")
            } else {
                val fits = linkedMapOf(
                    "萝莉音" to fitType(300.0, 12.3, 3.4, 1.0),
                    "少女音" to fitType(245.0, 13.6, 3.0, 1.0),
                    "少御音" to fitType(205.0, 14.6, 2.3, 0.9),
                    "御姐音" to fitType(175.0, 15.2, 2.2, 0.9),
                    "女王音" to fitType(152.0, 15.6, 2.4, 0.9),
                )
                chosen = fits.minByOrNull { it.value }?.key ?: "少御音"
                if (f0 != null && vtlKnown && f0 >= 290.0 && vtlValue <= 12.8) chosen = "萝莉音"
                else if (chosen == "萝莉音" && (!vtlKnown || vtlValue > 13.7 || f0 == null || f0 < 255.0)) {
                    chosen = if (f0 != null && f0 >= 220.0) "少女音" else "少御音"
                }
                if (chosen == "少女音" && vtlKnown && vtlValue >= 15.0 && (f0 == null || f0 < 235.0)) chosen = "少御音"
                if (agingCues >= 5.0 && vtlKnown && vtlValue >= 14.8) chosen = "老年音"
                typeBasis.add("女声锚点：萝莉≈300Hz/12.3cm · 少女≈245Hz/13.6cm · 少御≈205Hz/14.6cm · 御姐≈175Hz/15.2cm · 女王≈152Hz/15.6cm")
            }

            val ageMap: Map<String, Pair<String, String>> = if (isMale) mapOf(
                "正太音" to Pair("儿童 / 正太声感", "约 8–14 岁"),
                "少年音" to Pair("少年声感", "约 13–19 岁"),
                "青年音" to Pair("青年声感", "约 18–30 岁"),
                "青叔音" to Pair("青叔 / 轻熟男声感", "约 30–45 岁"),
                "大叔音" to Pair("大叔 / 成熟男声感", "约 40–55 岁"),
                "老年音" to Pair("老年声感", "约 55–75 岁"),
            ) else mapOf(
                "萝莉音" to Pair("儿童 / 萝莉声感", "约 8–14 岁"),
                "少女音" to Pair("少女声感", "约 13–20 岁"),
                "少御音" to Pair("少御 / 轻熟声感", "约 20–28 岁"),
                "御姐音" to Pair("御姐 / 成熟声感", "约 25–35 岁"),
                "女王音" to Pair("女王 / 强气场声感", "约 30–42 岁"),
                "老年音" to Pair("老年声感", "约 55–75 岁"),
            )
            val mapped = ageMap[chosen] ?: (if (isMale) Pair("青年声感", "约 18–30 岁") else Pair("少御 / 轻熟声感", "约 20–28 岁"))
            ageLabel = mapped.first
            ageRange = mapped.second
            ageConf = (30 + (if (voicedPct >= 30) 6 else 0) + (if (f0 != null && vtlKnown) 4 else 0)).coerceIn(30, 40)

            val basis = ArrayList<String>()
            basis.add("声线类型=$chosen（以 F0 + 声道长度为主，权重 45% / 55%）")
            if (f0 != null) basis.add("F0 中位 ${f0.roundToInt()} Hz")
            if (vtlKnown) basis.add("声道长度约 ${f1d(vtlValue)} cm（由 F1–F4 共振峰估计）")
            if (agingBasis.isNotEmpty()) basis.add("粗糙/气声线索 ${agingBasis.joinToString("、")}${if (chosen == "老年音") "（达老年音阈值）" else "（仅作质感参考，未据此判老）"}")
            if (!vtlKnown) basis.add("共振峰不足，声道长度缺失，结论参考度下降")
            if (f0 != null && f0 > 230.0) basis.add("高 F0 可能影响共振峰提取可靠性")
            ageBasisStr = basis.joinToString(" · ") +
                "；年龄范围由声线类型映射，仅作声感宽段粗估（仅娱乐参考，不代表真实生理年龄）"

            timbreLabel = chosen
            timbreDesc = "声线类型按人工选填${genderLabel}声基线，由 F0（${f0?.roundToInt() ?: "—"} Hz）与声道长度（${if (vtlKnown) f1d(vtlValue) + " cm" else "—"}）为主判定；${typeBasis.lastOrNull() ?: ""}。亮度：$brightWord；厚度：由声道尺度与低中频平衡综合判断；气流：${when {
                (breathy != null && breathy >= 35) || (h1h2 != null && h1h2 >= 10) -> "偏气声"
                (hnr != null && hnr < 12) || (cpp != null && cpp < 0.6) -> "略带沙哑"
                else -> "干净"
            }}。声线类型属于配音/声乐的风格分类（仅娱乐参考），不等同真实年龄；扰动/气声仅作弱辅助，不会单独把年轻声线判成老年。"
        }

        val f1Heavy = if (isFemale) 850.0 else 700.0
        val bodyWord = when {
            lowMidBalance > 2.0 || vtlV > vtlTypical + 0.6 || tilt < -11.0 -> "浑厚"
            lowMidBalance < -2.0 || vtlV < vtlTypical - 1.0 || (f1 != null && f1 > f1Heavy) -> "轻盈"
            else -> "均衡"
        }
        val breathWord = when {
            (breathy != null && breathy >= 35) || (h1h2 != null && h1h2 >= 10) -> "偏气声"
            (hnr != null && hnr < 12) || (cpp != null && cpp < 0.6) -> "略带沙哑"
            else -> "干净"
        }

        // ---------- 腔体 / 位置 ----------
        val cavityLabel: String
        val cavityDesc: String
        when {
            ok(nasalityDb) && nasalityDb > 3.0 -> {
                cavityLabel = "鼻腔共鸣偏多"
                cavityDesc = "250–400 Hz 相对 700–1100 Hz 能量偏高（鼻音化指标 ${f1d(nasalityDb)} dB），声音或带鼻化/闷感；需结合元音内容确认"
            }
            cent >= 2400 || (f2f1 != null && f2f1 > 2.4) -> {
                cavityLabel = "口腔前腔 / 头腔倾向"
                cavityDesc = "高频能量与前腔共鸣较突出（F2/F1 ${f2f1?.let { f1d(it) } ?: "—"}，频谱重心 ${cent.roundToInt()} Hz），常见于前靠、明亮的发声"
            }
            (ok(balanceDb) && balanceDb > 1.0) || (ok(vtl) && vtl!! > 16.5 && (f2f1 == null || f2f1 < 1.9)) -> {
                cavityLabel = "咽腔 / 胸腔厚度偏多"
                cavityDesc = "100–300 Hz 相对 300–1000 Hz 更充足（前后腔平衡 ${if (ok(balanceDb)) f1d(balanceDb) + " dB" else "—"}，声道长度估计 ${f1d(vtlV)} cm），低频厚度与胸腔共鸣更明显"
            }
            else -> {
                cavityLabel = "口腔为主 · 混合共鸣"
                cavityDesc = "低中频与中高频能量较均衡，未见单一腔体占比特别突出；以口腔共鸣为主、咽腔与头腔适度参与"
            }
        }
        var frontScore = 50.0
        if (f2f1 != null) frontScore += (f2f1 - 1.8) * 22.0
        if (cent > 0) frontScore += (cent - 1900.0) / 45.0
        frontScore += singerPct * 4.0
        if (ok(alphaRatioDb)) frontScore -= alphaRatioDb * 1.5
        if (ok(hammarbergDb)) frontScore += if (hammarbergDb < 15) 5.0 else if (hammarbergDb > 22) -5.0 else 0.0
        frontScore = frontScore.coerceIn(5.0, 95.0)
        val placementShort = when { frontScore >= 62 -> "靠前"; frontScore <= 38 -> "靠后"; else -> "居中" }
        val placementLabel = when {
            frontScore >= 62 -> "靠前 · 前腔/头面共鸣"
            frontScore <= 38 -> "靠后 · 咽胸腔共鸣"
            else -> "居中 · 口腔为主"
        }
        val placementDesc = "由频谱重心、F2/F1、歌手共振峰占比与 Alpha 比综合估计（前靠指数 ${frontScore.roundToInt()} / 100）"

        // ---------- 声带厚薄 / 粗细 ----------
        var foldScore = 50.0
        if (f0 != null) foldScore += (170.0 - f0) / 4.0
        foldScore += (tilt + 9.0) * -1.6
        if (h1h2 != null) foldScore += (7.0 - h1h2) * 1.8
        if (ok(vtl)) foldScore += (vtlV - 15.5) * 4.0
        foldScore = foldScore.coerceIn(5.0, 95.0)
        val foldLabel = when { foldScore >= 62 -> "偏厚"; foldScore <= 38 -> "偏薄"; else -> "适中" }
        val foldDesc = "声带厚薄无法直接观测；这里由 F0（${f0?.roundToInt() ?: "—"} Hz）、H1–H2（${h1h2?.let { f1d(it) } ?: "—"} dB）、谱斜率与声道尺度间接估计（厚薄指数 ${foldScore.roundToInt()} / 100）"

        var coarseScore = 50.0
        coarseScore += (vtlV - 15.5) * 9.0
        coarseScore += lowMidBalance * 4.0
        coarseScore -= ((f1 ?: 500.0) - 500.0) / 45.0
        if (f0 != null) coarseScore += if (f0 < 150) 8.0 else if (f0 > 210) -6.0 else 0.0
        coarseScore = coarseScore.coerceIn(5.0, 95.0)
        val coarseLabel = when { coarseScore >= 62 -> "偏粗"; coarseScore <= 38 -> "偏细"; else -> "适中" }
        val coarseDesc = "由声道长度、F1、低中频占比与 F0 综合估计的粗细/线条感（粗度指数 ${coarseScore.roundToInt()} / 100），不等同于声带厚薄"

        val brightScore = c100(brightnessScore)
        val brightLabel = when { brightScore >= 66 -> "偏亮"; brightScore <= 40 -> "偏暗"; else -> "中性" }
        val brightDesc = "频谱重心 ${cent.roundToInt()} Hz，谱斜率 ${f1d(tilt)} dB/oct，2–4 kHz 占 ${f1d(bandPct[4])}%，8–16 kHz 占 ${f1d(bandPct[6])}%（亮度分 ${brightScore.roundToInt()}）"

        var breathScore = 0.0
        if (breathy != null) breathScore += breathy * 0.7
        if (h1h2 != null) breathScore += (h1h2 - 3.0) * 4.0
        if (h1a1 != null) breathScore += (h1a1 - 5.0) * 1.2
        if (h1a3 != null) breathScore += (h1a3 - 12.0) * 0.6
        breathScore = breathScore.coerceIn(0.0, 100.0)
        val breathLabel = when { breathScore >= 55 -> "气声明显"; breathScore >= 30 -> "微气声"; else -> "干声 · 闭合较好" }
        val breathDesc = "H1–H2 ${h1h2?.let { f1d(it) } ?: "—"} dB · H1–A1 ${h1a1?.let { f1d(it) } ?: "—"} dB · H1–A3 ${h1a3?.let { f1d(it) } ?: "—"} dB · 气声帧 ${breathy?.let { f1d(it) + "%" } ?: "—"}"

        val stabilityVal = if (ok(stabilityScore)) c100(stabilityScore) else if (hnr != null) c100(40.0 + hnr * 2.0) else 50.0
        val radarValues = listOf(
            r1(brightScore), r1(foldScore), r1(coarseScore), r1(breathScore), r1(frontScore), r1(stabilityVal),
        )
        val summary = if (genderChoice == null) {
            "综合声学印象（仅娱乐参考）：共鸣以$cavityLabel，位置$placementShort；声带厚薄${foldLabel}、线条$coarseLabel、明暗$brightLabel、气声${breathLabel}。未选择性别，因此未估算年龄感与音色标签；选择男/女后会按对应发声基线补充。以上均为声学线索的启发式估计，受发声状态、内容、录音设备与有损编码影响，不是身份、医学或真实年龄判定。"
        } else {
            "综合声学印象（仅娱乐参考，按人工选填${genderLabel}声基线）：声线类型「${timbreLabel}」（仅娱乐参考），质感${brightWord}、${bodyWord}、${breathWord}；共鸣以$cavityLabel，位置$placementShort；声带厚薄${foldLabel}、线条$coarseLabel、明暗$brightLabel。声线类型与年龄均由 F0 与声道长度（F1–F4 共振峰）为主判定，扰动/气声只作弱辅助；「$ageLabel」仅为声感宽段粗估（仅娱乐参考，不代表真实年龄）。以上均为声学线索的启发式估计，受发声状态、内容、录音设备与有损编码影响，不是身份、医学或真实年龄判定。"
        }

        return mapOf(
            "gender" to mapOf("label" to genderLabel, "short" to genderShort, "confidence" to genderConf, "manual" to (genderChoice != null), "value" to (genderChoice ?: ""), "basis" to gBasis.joinToString(" · ")),
            "age" to mapOf("label" to ageLabel, "range" to ageRange, "confidence" to ageConf, "basis" to ageBasisStr),
            "timbre" to mapOf("label" to timbreLabel, "desc" to timbreDesc),
            "cavity" to mapOf("label" to cavityLabel, "desc" to cavityDesc),
            "placement" to mapOf("label" to placementLabel, "short" to placementShort, "desc" to placementDesc),
            "foldThickness" to mapOf("label" to foldLabel, "desc" to foldDesc),
            "coarseness" to mapOf("label" to coarseLabel, "desc" to coarseDesc),
            "brightness" to mapOf("label" to brightLabel, "desc" to brightDesc),
            "breathiness" to mapOf("label" to breathLabel, "desc" to breathDesc),
            "radar" to mapOf("labels" to listOf("明亮", "厚度", "粗度", "气声", "前靠", "稳定"), "values" to radarValues),
            "summary" to summary,
            "scoresUsed" to mapOf("recording" to recScore, "closure" to if (ok(closureScore)) closureScore else null, "resonance" to resonanceScore),
            "disclaimer" to "性别为人工选填项，未选择时不估算年龄感与音色标签；声线类型（男：正太/少年/青年/青叔/大叔/老年音；女：萝莉/少女/少御/御姐/女王/老年音）是风格与声感分类，不等同真实年龄；年龄范围由声线类型映射，仅作宽段声感粗估，不能据此确定真实年龄；声音画像、声线类型与年龄感均仅供娱乐参考，其余画像项为基于 81 项声学指标的启发式估计，不是医学诊断、身份鉴定或真实年龄判断；有损音频、短音频、高 F0 与噪声环境会降低估计可靠性。",
        )
    }

    private fun formantMedian(list: AudioLab.FloatList): Double? {
        if (list.size < 3) return null
        val m = AudioLab.medianOf(list.toArray())
        return if (m.isNaN() || m <= 0) null else m
    }

    private fun computeLufs(kw: DoubleArray): Triple<Double?, Double?, Double?> {
        val n = kw.size
        if (n == 0) return Triple(null, null, null)
        val pref = DoubleArray(n + 1)
        for (i in 0 until n) pref[i + 1] = pref[i] + kw[i]
        fun meanPower(a: Int, b: Int): Double = (pref[b] - pref[a]) / max(1, b - a)
        fun loud(mp: Double): Double = if (mp <= 1e-12) -120.0 else -0.691 + 10.0 * log10(mp)
        val integrated: Double? = if (n >= 40) {
            val blocks = ArrayList<Double>()
            val blockL = ArrayList<Double>()
            var s = 0
            while (s + 40 <= n) {
                val mp = meanPower(s, s + 40)
                val l = loud(mp)
                if (l > -70.0) { blocks.add(mp); blockL.add(l) }
                s += 40
            }
            if (blocks.isEmpty()) null else {
                val meanP = blocks.sum() / blocks.size
                val rel = loud(meanP) - 10.0
                var sumP = 0.0
                var cnt = 0
                for (i in blocks.indices) if (blockL[i] > rel) { sumP += blocks[i]; cnt++ }
                if (cnt == 0) loud(meanP) else loud(sumP / cnt)
            }
        } else loud(meanPower(0, n))
        var moment: Double? = null
        if (n >= 40) {
            var mx = -1e9
            var s = 0
            while (s + 40 <= n) {
                val l = loud(meanPower(s, s + 40))
                if (l > mx) mx = l
                s += 4
            }
            moment = mx
        } else moment = loud(meanPower(0, n))
        val shortT: Double? = if (n >= 300) {
            var mx = -1e9
            var s = 0
            while (s + 300 <= n) {
                val l = loud(meanPower(s, s + 300))
                if (l > mx) mx = l
                s += 10
            }
            mx
        } else moment
        return Triple(integrated, moment, shortT)
    }

    private fun downsamplePeaks(list: AudioLab.FloatList, buckets: Int): List<Double> {
        val n = list.size
        if (n == 0) return emptyList()
        val out = ArrayList<Double>(buckets)
        val step = n.toDouble() / buckets
        for (b in 0 until buckets) {
            val a = (b * step).toInt().coerceIn(0, n - 1)
            val e = (((b + 1) * step).toInt()).coerceIn(a + 1, n)
            var mx = 0f
            for (i in a until e) if (list[i] > mx) mx = list[i]
            out.add(mx.toDouble())
        }
        return out
    }

    private fun downsampleF0(list: AudioLab.FloatList, maxPoints: Int): Pair<List<Double>, List<Double>> {
        val n = list.size
        if (n == 0) return Pair(emptyList(), emptyList())
        val target = min(n, maxPoints)
        val tList = ArrayList<Double>(target)
        val fList = ArrayList<Double>(target)
        val step = n.toDouble() / target
        for (b in 0 until target) {
            val a = (b * step).toInt().coerceIn(0, n - 1)
            val e = ((b + 1) * step).toInt().coerceIn(a + 1, n)
            var sum = 0f
            var cnt = 0
            for (i in a until e) {
                val v = list[i]
                if (v > 0f) { sum += v; cnt++ }
            }
            tList.add(a * hop.toDouble() / rate)
            fList.add(if (cnt > 0) (sum / cnt).toDouble() else 0.0)
        }
        return Pair(tList, fList)
    }

    private fun buildSpectrogram(): List<List<Double>> {
        val cols = specCols
        if (cols.isEmpty()) return emptyList()
        var maxDb = -1e9
        val colDb = ArrayList<DoubleArray>(cols.size)
        for (col in cols) {
            val arr = DoubleArray(ltasBands)
            for (b in 0 until ltasBands) {
                val v = 10.0 * log10(col[b].toDouble() + 1e-12)
                arr[b] = v
                if (v > maxDb) maxDb = v
            }
            colDb.add(arr)
        }
        // AU 风格细粒度频谱：最多 360 列 × 96 对数频带（时间/频率双高分辨率）
        val outCols = min(360, colDb.size)
        val result = ArrayList<List<Double>>(outCols)
        val step = colDb.size.toDouble() / outCols
        for (c in 0 until outCols) {
            val a = (c * step).toInt().coerceIn(0, colDb.size - 1)
            val e = ((c + 1) * step).toInt().coerceIn(a + 1, colDb.size)
            val colOut = ArrayList<Double>(ltasBands)
            for (b in 0 until ltasBands) {
                var s = 0.0
                var cnt = 0
                for (i in a until e) { s += colDb[i][b]; cnt++ }
                val db = s / max(1, cnt)
                val norm = ((db - (maxDb - 72.0)) / 72.0).coerceIn(0.0, 1.0)
                colOut.add(norm)
            }
            result.add(colOut)
        }
        return result
    }
}
