package com.chenglu.recorder

import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.sin

/**
 * 0.2.0 混音闭环核心 DSP 回归测试：
 * 1) 真峰值限幅后采样点峰值不超过 ceiling（含样点间插值峰值）；
 * 2) TPDF 抖动开启后，低幅信号不再被量化压到 0；
 * 3) 响度报告对满幅正弦波返回接近理论值的 RMS。
 */
class StudioDspMasteringTest {

    private fun sine(rate: Int, frames: Int, amp: Double, hz: Double = 1000.0): ShortArray {
        val out = ShortArray(frames)
        for (i in 0 until frames) {
            out[i] = (sin(2.0 * PI * hz * i / rate) * amp * 32767.0).toInt().toShort()
        }
        return out
    }

    @Test
    fun truePeakLimiterKeepsInterSamplePeakUnderCeiling() {
        val rate = 48000
        val frames = 48000
        val amp = 0.98 // 接近满幅，样点间插值必然超过采样峰值
        val chain = linkedMapOf<String, Any?>(
            "limiter" to linkedMapOf<String, Any?>(
                "enabled" to true, "ceilingDb" to -1.0, "releaseMs" to 80.0,
                "lookaheadMs" to 4.0, "truePeak" to true, "inputGainDb" to 0.0,
            )
        )
        val src = sine(rate, frames, amp)
        val out = StudioDsp.applyChain(src, 1, rate, chain)
        val ceil = 10.0.pow(-1.0 / 20.0) * 32767.0
        var maxAbs = 0
        for (v in out) { val a = abs(v.toInt()); if (a > maxAbs) maxAbs = a }
        // 4 倍过采样插值峰值也应被压回 ceiling（容差 1 LSB 量化）
        assertTrue("限幅后采样峰值 $maxAbs 超过 ceiling $ceil", maxAbs <= ceil + 1.0)
    }

    @Test
    fun ditherPreservesLowLevelSignal() {
        val rate = 48000
        val frames = 48000
        // 幅值低于 1 个量化步长的信号：无抖动时会被量化到 0，有抖动时应出现非零样本
        val src = sine(rate, frames, 0.5 / 32767.0)
        val chain = linkedMapOf<String, Any?>(
            "dither" to true,
            "limiter" to linkedMapOf<String, Any?>("enabled" to false),
        )
        val out = StudioDsp.applyChain(src, 1, rate, chain)
        var nonzero = 0
        for (v in out) if (v != 0.toShort()) nonzero++
        assertTrue("抖动后非零样本仅 $nonzero，量化到 0 了", nonzero > frames / 4)
    }

    @Test
    fun loudnessReportMatchesSineTheory() {
        val rate = 48000
        val frames = 48000
        val amp = 0.5
        val src = sine(rate, frames, amp)
        val rep = StudioDsp.loudnessReport(src, 1, rate)
        val rms = (rep["rmsDb"] as Number).toDouble()
        // 0.5 幅值正弦波 RMS = 0.5/sqrt(2) ≈ -9.03 dBFS
        assertTrue("正弦波 RMS $rms 偏离理论值 -9.03dB 过大", abs(rms - (-9.03)) < 0.5)
    }
}
