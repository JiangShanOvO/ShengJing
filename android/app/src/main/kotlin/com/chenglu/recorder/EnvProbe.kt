package com.chenglu.recorder

import java.util.Locale
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * 0.2.3 录音前环境检测（仅内存采样，不写任何文件、不产生录音库条目）。
 * 0–3 s 安静段、3–8 s 正常说话、8–11 s 拍手（可跳过/提前停止）。
 */
object EnvAnalyzer {

    private fun db(v: Double): Double = if (v <= 1e-9) -120.0 else 20.0 * log10(v)

    private fun rmsDb(x: FloatArray, from: Int, to: Int): Double {
        if (to <= from) return -120.0
        var s = 0.0
        for (i in from until to) {
            val v = x[i].toDouble()
            s += v * v
        }
        return db(sqrt(s / (to - from)))
    }

    private fun goertzelToneDb(x: FloatArray, from: Int, to: Int, freq: Double, sr: Int): Double {
        val n = to - from
        if (n < 100) return -120.0
        var re = 0.0
        var im = 0.0
        var sumSq = 0.0
        val w = 2.0 * PI * freq / sr
        for (i in 0 until n) {
            val v = x[from + i].toDouble()
            re += v * cos(w * i)
            im += v * sin(w * i)
            sumSq += v * v
        }
        val amp = 2.0 * sqrt(re * re + im * im) / n
        val tonePower = amp * amp / 2.0
        val meanSq = sumSq / n
        return 10.0 * log10((tonePower + 1e-20) / (meanSq + 1e-20))
    }

    private fun onePoleLowpassEnergy(x: FloatArray, from: Int, to: Int, cutoff: Double, sr: Int): Pair<Double, Double> {
        val a = 1.0 - kotlin.math.exp(-2.0 * PI * cutoff / sr)
        var y = 0.0
        var lpE = 0.0
        var totE = 0.0
        for (i in from until to) {
            val v = x[i].toDouble()
            y += a * (v - y)
            lpE += y * y
            totE += v * v
        }
        return Pair(lpE, totE)
    }

    private fun capDb(v: Double): Double = if (v.isFinite()) v.coerceIn(-120.0, 0.0) else -120.0

    private fun fmt(v: Double, digits: Int = 1): String = String.format(Locale.US, "%.${digits}f", v)

    fun analyze(
        samples: FloatArray,
        sr: Int,
        elapsedMs: Long,
        deviceLabel: String,
        isBluetooth: Boolean,
        clapTest: Boolean,
    ): Map<String, Any?> {
        val size = samples.size
        val durSec = size.toDouble() / max(1, sr)
        val qEnd = min(size, 3 * sr)
        val sStart = qEnd
        val sEnd = min(size, 8 * sr)
        val cStart = sEnd
        val cEnd = min(size, 11 * sr)
        val hasQuiet = qEnd >= sr / 2
        val hasSpeech = sEnd - sStart >= sr / 2
        val hasClapRegion = clapTest && cEnd - cStart >= sr / 2

        // 1) 安静段
        val quietRmsDb = if (hasQuiet) rmsDb(samples, 0, qEnd) else null
        var noiseStabilityDb: Double? = null
        if (hasQuiet) {
            val win = max(1, sr / 10)
            val vals = ArrayList<Double>()
            var i = 0
            while (i + win <= qEnd) {
                vals.add(rmsDb(samples, i, i + win))
                i += win
            }
            if (vals.size >= 3) {
                val mean = vals.average()
                noiseStabilityDb = sqrt(vals.sumOf { (it - mean) * (it - mean) } / vals.size)
            }
        }
        val hum50 = if (hasQuiet) goertzelToneDb(samples, 0, qEnd, 50.0, sr) else -120.0
        val hum60 = if (hasQuiet) goertzelToneDb(samples, 0, qEnd, 60.0, sr) else -120.0
        val hum100 = if (hasQuiet) goertzelToneDb(samples, 0, qEnd, 100.0, sr) else -120.0
        val hum120 = if (hasQuiet) goertzelToneDb(samples, 0, qEnd, 120.0, sr) else -120.0
        val humHz = if (hum50 >= hum60) 50 else 60
        val humFund = if (humHz == 50) hum50 else hum60
        val humHarm = (if (humHz == 50) hum100 else hum120) - 6.0
        val humDb: Double? = if (hasQuiet) max(humFund, humHarm) else null
        var lowRumblePct: Double? = null
        if (hasQuiet) {
            val (lpE, totE) = onePoleLowpassEnergy(samples, 0, qEnd, 100.0, sr)
            lowRumblePct = if (totE > 1e-12) (lpE / totE * 100.0).coerceIn(0.0, 100.0) else 0.0
        }
        val quietHissPct: Double? = if (hasQuiet) {
            val (lpE, totE) = onePoleLowpassEnergy(samples, 0, qEnd, 4000.0, sr)
            if (totE > 1e-12) ((totE - lpE).coerceAtLeast(0.0) / totE * 100.0) else 0.0
        } else null

        // 2) 说话段
        val speechRmsDb = if (hasSpeech) rmsDb(samples, sStart, sEnd) else null
        var peakLin = 0.0
        var clipCount = 0
        if (hasSpeech) {
            for (i in sStart until sEnd) {
                val a = abs(samples[i].toDouble())
                if (a > peakLin) peakLin = a
                if (a >= 0.999) clipCount++
            }
        }
        val peakDb = if (hasSpeech) capDb(db(peakLin).let { if (it <= -119.0) -120.0 else 20.0 * log10(max(1e-9, peakLin)) }) else null
        val clipPct = if (hasSpeech && sEnd > sStart) clipCount.toDouble() / (sEnd - sStart) * 100.0 else null
        val snrDb: Double? = if (hasSpeech && quietRmsDb != null) speechRmsDb!! - quietRmsDb else null
        val speechHfPct: Double? = if (hasSpeech) {
            val (lpE, totE) = onePoleLowpassEnergy(samples, sStart, sEnd, 4000.0, sr)
            if (totE > 1e-12) ((totE - lpE).coerceAtLeast(0.0) / totE * 100.0) else 0.0
        } else null

        // 3) 拍手段（估算房间混响尾音）
        var clapPeakDb: Double? = null
        var rt60Ms: Double? = null
        var clapDetected = false
        var clapNote = "未测试（已跳过拍手）"
        if (!hasClapRegion) {
            clapNote = if (!clapTest) "未测试（已跳过拍手）" else "未测试（拍手段时长不足）"
        } else {
            var pk = 0.0
            var pkIdx = -1
            for (i in cStart until cEnd) {
                val a = abs(samples[i].toDouble())
                if (a > pk) { pk = a; pkIdx = i }
            }
            clapPeakDb = if (pk <= 1e-9) -120.0 else capDb(db(pk))
            if (pkIdx < 0 || pk < 0.03) { // < -30 dBFS 认为没有明显拍手
                clapDetected = false
                clapNote = "未检测到清晰拍手（可重试并靠近麦克风拍手）"
            } else {
                val win = max(1, sr / 20) // 50 ms
                val startWin = (pkIdx / win) * win
                val peakWinDb = rmsDb(samples, startWin, min(cEnd, startWin + win))
                var decayMs: Double? = null
                var t = startWin + win
                while (t + win <= cEnd) {
                    val wdb = rmsDb(samples, t, t + win)
                    if (wdb <= peakWinDb - 20.0) {
                        decayMs = (t - pkIdx).toDouble() / sr * 1000.0
                        break
                    }
                    t += win
                }
                if (decayMs != null && decayMs.isFinite() && decayMs > 15.0) {
                    clapDetected = true
                    rt60Ms = (decayMs * 3.0).coerceIn(150.0, 3000.0)
                    clapNote = "根据拍手尾音衰减估算 RT60 ≈ ${fmt(rt60Ms / 1000.0, 2)} s（仅估算）"
                } else {
                    clapDetected = false
                    clapNote = "拍手尾音衰减不明显，无法可靠估计混响（仅估算，不给出强混响建议）"
                }
            }
        }

        // ---------------- 建议（测量值 + 建议值 + 说明） ----------------
        val suggestions = linkedMapOf<String, Any?>()

        // 降噪
        val dnLevel: Int
        val dnReason: String
        val noiseForDn = (quietRmsDb ?: -60.0)
        when {
            quietRmsDb == null -> { dnLevel = 1; dnReason = "安静段不足，按保守的轻档降噪建议（仅参考）" }
            snrDb != null && snrDb < 16.0 -> { dnLevel = 3; dnReason = "信噪比偏低（${fmt(snrDb)} dB），建议强档降噪并在可能时换更安静的位置" }
            snrDb != null && snrDb < 26.0 -> { dnLevel = 2; dnReason = "信噪比一般（${fmt(snrDb)} dB），建议中档降噪" }
            noiseForDn > -42.0 -> { dnLevel = 2; dnReason = "本底噪声偏高（${fmt(quietRmsDb)} dBFS），建议中档降噪" }
            else -> { dnLevel = 1; dnReason = "环境较安静，保守使用轻档降噪即可（仅参考）" }
        }
        val dnTitle = when (dnLevel) { 1 -> "轻档降噪"; 2 -> "中档降噪"; else -> "强档降噪" }
        suggestions["denoise"] = linkedMapOf(
            "available" to (quietRmsDb != null),
            "level" to dnLevel,
            "noiseFloorDb" to quietRmsDb,
            "title" to dnTitle,
            "measured" to if (quietRmsDb != null) "本底噪声 ${fmt(quietRmsDb)} dBFS · 信噪比 ${snrDb?.let { "${fmt(it)} dB" } ?: "—"}" else "安静段不足，未测完整",
            "reason" to dnReason,
        )

        // 增益
        val speechVal = speechRmsDb
        val peakVal = peakDb
        val clipVal = clipPct ?: 0.0
        var gainDb = 0.0
        var gainTitle = "保持 0 dB"
        var gainReason: String
        var adcClipped = false
        if (!hasSpeech || speechVal == null || peakVal == null) {
            gainReason = "说话段不足，未给出增益建议（保持原设置）"
            suggestions["gain"] = linkedMapOf(
                "available" to false, "gainDb" to 0.0, "adcClipped" to false,
                "title" to "未检测（说话段不足）", "measured" to "—", "reason" to gainReason,
            )
        } else {
            if (clipVal > 0.001 || peakVal >= -0.05) {
                adcClipped = true
                gainDb = 0.0
                gainTitle = "不增加增益（ADC 可能已削波）"
                gainReason = "输入峰值已达满刻度或出现削波：降增益不能恢复已削波的波形，请拉远麦克风距离或调低硬件输入增益后重录"
            } else {
                val target = -18.0
                var want = (target - speechVal).coerceIn(-9.0, 18.0)
                val maxByHeadroom = (-1.0 - peakVal).coerceAtMost(18.0)
                if (want > maxByHeadroom) want = maxByHeadroom
                gainDb = (want * 2.0).roundToInt() / 2.0
                gainTitle = if (gainDb >= 0) "增益 +${fmt(gainDb)} dB" else "增益 ${fmt(gainDb)} dB"
                gainReason = "目标语音有效电平约 -18 dBFS，同时保留 ≥1 dB 峰值余量；采用后仍可手动微调"
            }
            suggestions["gain"] = linkedMapOf(
                "available" to true,
                "gainDb" to gainDb,
                "adcClipped" to adcClipped,
                "title" to gainTitle,
                "measured" to "语音有效电平 ${fmt(speechVal)} dBFS · 峰值 ${fmt(peakVal)} dBFS · 削波 ${fmt(clipVal, 3)}%",
                "reason" to gainReason,
            )
        }

        // EQ
        var highpassHz = 80.0
        var highShelfDb = 0.0
        var eqReason: String
        if (!hasSpeech && quietRmsDb == null) {
            suggestions["eq"] = linkedMapOf(
                "available" to false, "enabled" to false, "highpassHz" to 80.0,
                "lowShelfDb" to 0.0, "highShelfHz" to 6000.0, "highShelfDb" to 0.0,
                "title" to "未检测（样本不足）", "measured" to "—", "reason" to "检测样本不足，保持原 EQ 设置",
            )
        } else {
            val reasons = ArrayList<String>()
            if (humDb != null && humDb > -18.0) {
                highpassHz = if (humDb > -8.0) 120.0 else 100.0
                reasons.add("检出 ${humHz} Hz 低频嗡声（相对中频 ${fmt(humDb)} dB），建议高通 ${highpassHz.toInt()} Hz")
            }
            if (lowRumblePct != null && lowRumblePct > 32.0) {
                if (highpassHz < 80.0) highpassHz = 80.0
                reasons.add("100 Hz 以下低频隆隆声占比 ${fmt(lowRumblePct)}%，建议高通 ${highpassHz.toInt()} Hz")
            }
            val brightSpeech = speechHfPct != null && speechHfPct > 38.0
            if (brightSpeech) {
                highShelfDb = -2.5
                reasons.add("说话段 4 kHz 以上能量偏高（${fmt(speechHfPct!!)}%），建议高频架 6 kHz 衰减 2.5 dB（仅温和调整，不重塑音色）")
            }
            if (reasons.isEmpty()) {
                eqReason = "未发现明显低频嗡声/隆隆声或高频嘶声，建议不额外调整 EQ（保持原设置）"
                suggestions["eq"] = linkedMapOf(
                    "available" to true, "enabled" to false, "highpassHz" to 80.0,
                    "lowShelfDb" to 0.0, "highShelfHz" to 6000.0, "highShelfDb" to 0.0,
                    "title" to "保持原 EQ（无需调整）",
                    "measured" to "嗡声比 ${humDb?.let { "${fmt(it)} dB" } ?: "—"} · 低频占比 ${lowRumblePct?.let { "${fmt(it)}%" } ?: "—"} · 说话高频占比 ${speechHfPct?.let { "${fmt(it)}%" } ?: "—"}",
                    "reason" to eqReason,
                )
            } else {
                val titleParts = ArrayList<String>()
                titleParts.add("高通 ${highpassHz.toInt()} Hz")
                if (highShelfDb < 0) titleParts.add("高频架 6 kHz ${fmt(highShelfDb)} dB")
                suggestions["eq"] = linkedMapOf(
                    "available" to true, "enabled" to true, "highpassHz" to highpassHz,
                    "lowShelfDb" to 0.0, "highShelfHz" to 6000.0, "highShelfDb" to highShelfDb,
                    "title" to titleParts.joinToString(" + "),
                    "measured" to "嗡声比 ${humDb?.let { "${fmt(it)} dB" } ?: "—"} · 低频占比 ${lowRumblePct?.let { "${fmt(it)}%" } ?: "—"} · 说话高频占比 ${speechHfPct?.let { "${fmt(it)}%" } ?: "—"}",
                    "reason" to reasons.joinToString("；"),
                )
            }
        }

        // 混响
        if (!hasClapRegion || !clapDetected || rt60Ms == null) {
            suggestions["reverb"] = linkedMapOf(
                "available" to false, "enabled" to false, "mix" to 0.0,
                "decayMs" to 800.0, "predelayMs" to 15.0, "size" to 0.5, "rt60Ms" to rt60Ms,
                "title" to "未检测（保持原混响设置）",
                "measured" to clapNote,
                "reason" to "未做拍手测试或未拍到清晰衰减尾音时不给出混响建议（仅参考）",
            )
        } else {
            val rt = rt60Ms
            when {
                rt > 800.0 -> suggestions["reverb"] = linkedMapOf(
                    "available" to true, "enabled" to true, "mix" to 0.08,
                    "decayMs" to (rt * 0.55).coerceIn(300.0, 1800.0), "predelayMs" to 20.0, "size" to 0.45,
                    "rt60Ms" to rt,
                    "title" to "轻微混响（干湿 8%）",
                    "measured" to clapNote,
                    "reason" to "房间混响偏长，建议只加少量短混响增加融合感，避免叠加后浑浊（仅估算）",
                )
                rt < 280.0 -> suggestions["reverb"] = linkedMapOf(
                    "available" to true, "enabled" to false, "mix" to 0.0,
                    "decayMs" to 500.0, "predelayMs" to 12.0, "size" to 0.35, "rt60Ms" to rt,
                    "title" to "建议保持干声",
                    "measured" to clapNote,
                    "reason" to "房间本身偏干，直接保持干声即可；如需空间感可手动加少量混响（仅估算）",
                )
                else -> suggestions["reverb"] = linkedMapOf(
                    "available" to true, "enabled" to true, "mix" to 0.06,
                    "decayMs" to (rt * 0.5).coerceIn(250.0, 1200.0), "predelayMs" to 15.0, "size" to 0.4,
                    "rt60Ms" to rt,
                    "title" to "少量混响（干湿 6%）",
                    "measured" to clapNote,
                    "reason" to "房间混响适中，可少量混响增加自然空间感，也可保持干声（仅估算）",
                )
            }
        }

        val warnings = ArrayList<String>()
        if (isBluetooth) warnings.add("当前为蓝牙输入：结果只代表蓝牙 SCO 通路实际输入，受带宽与编码影响，不等同硬件原始能力")
        if (!hasQuiet) warnings.add("安静段不足 0.5 秒，噪声与嗡声类指标未完成")
        if (!hasSpeech) warnings.add("说话段不足 0.5 秒，增益与高频类建议未完成")
        if (elapsedMs < 6000) warnings.add("检测提前结束，未覆盖完整 11 秒流程")

        return linkedMapOf(
            "ok" to true,
            "deviceLabel" to deviceLabel,
            "isBluetooth" to isBluetooth,
            "sampleRate" to sr,
            "capturedSec" to durSec,
            "quietSec" to min(3.0, durSec),
            "speechSec" to ((sEnd - sStart).coerceAtLeast(0).toDouble() / sr),
            "clapSec" to ((cEnd - cStart).coerceAtLeast(0).toDouble() / sr),
            "hasQuiet" to hasQuiet,
            "hasSpeech" to hasSpeech,
            "hasClapRegion" to hasClapRegion,
            "quietRmsDb" to quietRmsDb,
            "noiseStabilityDb" to noiseStabilityDb,
            "humHz" to humHz,
            "humDb" to humDb,
            "lowRumblePct" to lowRumblePct,
            "quietHissPct" to quietHissPct,
            "speechRmsDb" to speechRmsDb,
            "peakDb" to peakDb,
            "clipPct" to clipPct,
            "snrDb" to snrDb,
            "speechHfPct" to speechHfPct,
            "clapPeakDb" to clapPeakDb,
            "clapDetected" to clapDetected,
            "rt60Ms" to rt60Ms,
            "clapNote" to clapNote,
            "suggestions" to suggestions,
            "warnings" to warnings,
            "disclaimer" to "本结果由本机信号处理估算，仅用于辅助配置录音台处理链，仅参考，不代表听感审美或临床诊断。",
        )
    }
}
