package com.chenglu.recorder

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * 0.2.3 录音库简版体检报告：单页 A4 PDF，沿用分析报告的浅蓝白视觉风格，
 * 保存到 Download/声镜/体检报告，由 AudioLab.saveToDownloads 自动登记到下载中心。
 */
object HealthPdf {
    private const val PAGE_W = 595
    private const val PAGE_H = 842
    private const val MARGIN = 36f
    private const val CONTENT_W = PAGE_W - MARGIN * 2

    private val ink = Color.rgb(24, 38, 66)
    private val soft = Color.rgb(92, 108, 136)
    private val blue = Color.rgb(22, 141, 255)
    private val blueBg = Color.rgb(238, 247, 255)
    private val line = Color.rgb(219, 232, 246)
    private val orangeBg = Color.rgb(255, 246, 235)
    private val orange = Color.rgb(190, 104, 20)

    fun export(ctx: Context, jsonText: String): Map<String, Any?> {
        val root = JSONObject(jsonText)
        val title = root.optString("title", "录音体检报告")
        val sourceName = root.optString("sourceName", "未命名录音")
        val verdict = root.optString("verdict", "—")
        val createdAt = root.optString("createdAt", SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US).format(Date()))
        val pdf = PdfDocument()
        val pageInfo = PdfDocument.PageInfo.Builder(PAGE_W, PAGE_H, 1).create()
        val page = pdf.startPage(pageInfo)
        val c = page.canvas
        val p = Paint(Paint.ANTI_ALIAS_FLAG)

        // 背景与顶部色带
        c.drawColor(Color.WHITE)
        p.color = blueBg
        c.drawRect(0f, 0f, PAGE_W.toFloat(), 166f, p)
        p.color = blue
        c.drawRect(0f, 0f, PAGE_W.toFloat(), 8f, p)

        var y = 44f
        p.color = ink
        p.typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        p.textSize = 22f
        c.drawText(title, MARGIN, y, p)
        y += 22f
        p.typeface = Typeface.DEFAULT
        p.textSize = 10.5f
        p.color = soft
        c.drawText("文件：$sourceName", MARGIN, y, p)
        y += 16f
        c.drawText("生成时间：$createdAt · 声镜 v0.2.4 本机离线估算", MARGIN, y, p)

        // 结论块
        y += 22f
        p.color = if (verdict.contains("明显")) Color.rgb(255, 238, 238) else if (verdict.contains("建议")) orangeBg else blueBg
        c.drawRoundRect(MARGIN, y, PAGE_W - MARGIN, y + 46f, 10f, 10f, p)
        p.color = if (verdict.contains("明显")) Color.rgb(176, 42, 42) else if (verdict.contains("建议")) orange else blue
        p.typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        p.textSize = 12f
        c.drawText("体检结论", MARGIN + 12f, y + 18f, p)
        p.textSize = 15f
        c.drawText(verdict, MARGIN + 12f, y + 38f, p)
        y += 64f

        // 关键读数（两列卡片）
        p.typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        p.textSize = 12.5f
        p.color = ink
        c.drawText("关键读数", MARGIN, y, p)
        y += 10f
        val metrics = root.optJSONArray("metrics") ?: org.json.JSONArray()
        val colW = (CONTENT_W - 10f) / 2f
        val rowH = 40f
        var i = 0
        while (i < metrics.length() && y + rowH < 650f) {
            val m = metrics.optJSONObject(i) ?: break
            val col = i % 2
            val x = MARGIN + col * (colW + 10f)
            val top = y + (i / 2) * (rowH + 6f)
            drawMetricCard(c, p, x, top, colW, rowH, m.optString("label"), m.optString("value"), m.optString("hint"))
            i++
        }
        val rows = (minOf(metrics.length(), i) + 1) / 2
        y += rows * (rowH + 6f) + 8f

        // 优先处理建议
        if (y < 690f) {
            p.typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            p.textSize = 12.5f
            p.color = ink
            c.drawText("优先处理建议", MARGIN, y, p)
            y += 8f
            val sugs = root.optJSONArray("suggestions") ?: org.json.JSONArray()
            p.typeface = Typeface.DEFAULT
            p.textSize = 10.2f
            if (sugs.length() == 0) {
                p.color = soft
                c.drawText("暂无明显需要处理的问题，可直接使用。", MARGIN, y + 14f, p)
                y += 24f
            } else {
                for (si in 0 until sugs.length()) {
                    val text = sugs.optString(si)
                    p.color = orange
                    c.drawCircle(MARGIN + 5f, y + 10f, 2.5f, p)
                    p.color = ink
                    val lines = wrapText(text, p, CONTENT_W - 16f)
                    for (ln in lines) {
                        if (y > 760f) break
                        y += 14f
                        c.drawText(ln, MARGIN + 14f, y, p)
                    }
                    y += 5f
                }
            }
        }

        // 免责声明与页脚
        p.color = line
        c.drawRect(MARGIN, 782f, PAGE_W - MARGIN, 782.8f, p)
        p.color = soft
        p.textSize = 8.8f
        val disclaimer = root.optString(
            "disclaimer",
            "本报告由本机信号处理估算，仅用于录音质量参考，不代表听感审美或临床诊断。",
        )
        var dy = 796f
        for (ln in wrapText(disclaimer, p, CONTENT_W - 50f)) {
            if (dy > 832f) break
            c.drawText(ln, MARGIN, dy, p)
            dy += 11f
        }
        p.color = blue
        p.typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        p.textSize = 9f
        c.drawText("声镜 · 录音体检", PAGE_W - MARGIN - 74f, 820f, p)

        pdf.finishPage(page)

        val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
        val tmp = File(ctx.cacheDir, "health_$stamp.pdf")
        FileOutputStream(tmp).use { pdf.writeTo(it) }
        try { pdf.close() } catch (_: Throwable) { }

        val cleanTitle = sourceName.replace(Regex("[\\\\/:*?\"<>|]"), "_").take(28)
        val name = "声镜录音体检_${cleanTitle}_$stamp.pdf"
        val saved = AudioLab.saveToDownloads(ctx, "声镜/体检报告", name, "application/pdf", tmp)
        val sizeBytes = tmp.length()
        try { tmp.delete() } catch (_: Throwable) { }
        return mapOf("ok" to true, "path" to saved.first, "uri" to saved.second?.toString(), "bytes" to sizeBytes, "name" to name)
    }

    private fun drawMetricCard(c: Canvas, p: Paint, x: Float, y: Float, w: Float, h: Float, label: String, value: String, hint: String) {
        p.color = Color.rgb(249, 252, 255)
        c.drawRoundRect(x, y, x + w, y + h, 8f, 8f, p)
        p.style = Paint.Style.STROKE
        p.strokeWidth = 0.8f
        p.color = line
        c.drawRoundRect(x, y, x + w, y + h, 8f, 8f, p)
        p.style = Paint.Style.FILL
        p.typeface = Typeface.DEFAULT
        p.textSize = 8.6f
        p.color = soft
        c.drawText(label, x + 9f, y + 14f, p)
        p.typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        p.textSize = 12.5f
        p.color = ink
        c.drawText(value, x + 9f, y + 31f, p)
        if (hint.isNotEmpty()) {
            p.typeface = Typeface.DEFAULT
            p.textSize = 7.2f
            p.color = soft
            c.drawText(hint.take(22), x + 9f, y + 39f - 2f, p)
        }
    }

    private fun wrapText(text: String, p: Paint, maxW: Float): List<String> {
        val out = ArrayList<String>()
        var cur = StringBuilder()
        for (ch in text) {
            cur.append(ch)
            if (p.measureText(cur.toString()) > maxW) {
                cur.deleteCharAt(cur.length - 1)
                out.add(cur.toString())
                cur = StringBuilder().append(ch)
            }
        }
        if (cur.isNotEmpty()) out.add(cur.toString())
        return out.ifEmpty { listOf(text) }
    }
}
