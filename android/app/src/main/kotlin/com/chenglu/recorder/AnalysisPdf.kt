package com.chenglu.recorder

import android.content.ClipData
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * 将 Flutter 传入的分析结果 JSON 绘制成多页 A4 PDF（对比概览 + 图表 + 参数表 + 指标说明），
 * 保存到 Download/声镜/分析报告，并可通过系统分享面板发送。
 */
object AnalysisPdf {
    private const val PAGE_W = 595f
    private const val PAGE_H = 842f
    private const val MARGIN = 36f
    private const val CONTENT_W = PAGE_W - MARGIN * 2

    private val FILE_COLORS = intArrayOf(
        Color.rgb(22, 141, 255), Color.rgb(255, 122, 26), Color.rgb(18, 181, 165), Color.rgb(122, 111, 240),
        Color.rgb(232, 93, 141), Color.rgb(55, 163, 74), Color.rgb(79, 107, 237), Color.rgb(239, 165, 30),
    )

    fun export(ctx: Context, jsonText: String, share: Boolean): Map<String, Any?> {
        val root = JSONObject(jsonText)
        val files = root.optJSONArray("files") ?: throw IllegalStateException("报告缺少分析数据")
        if (files.length() == 0) throw IllegalStateException("没有可导出的分析结果")
        val title = root.optString("title", "音频对比分析报告")
        val createdAt = root.optString("createdAt", SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US).format(Date()))
        val pdf = PdfDocument()
        val w = Writer(pdf)
        w.build(title, createdAt, files)
        w.closePage()

        val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
        val tmp = File(ctx.cacheDir, "report_$stamp.pdf")
        FileOutputStream(tmp).use { pdf.writeTo(it) }
        try { pdf.close() } catch (_: Throwable) { }

        val folderName = uniqueFolder("分析报告", "分析报告_$stamp")
        val relDir = "声镜/分析报告/$folderName"
        val name = "声镜音频分析报告_${files.length()}个音频_$stamp.pdf"
        val saved = saveToDownloads(ctx, relDir, name, "application/pdf", tmp)
        val sizeBytes = tmp.length()
        try { tmp.delete() } catch (_: Throwable) { }
        val uri = saved.second
        var launched = false
        if (share && uri != null) {
            val latch = CountDownLatch(1)
            Handler(Looper.getMainLooper()).post {
                try {
                    val send = Intent(Intent.ACTION_SEND).apply {
                        type = "application/pdf"
                        putExtra(Intent.EXTRA_STREAM, uri)
                        putExtra(Intent.EXTRA_SUBJECT, title)
                        putExtra(Intent.EXTRA_TEXT, "声镜音频分析对比报告（${files.length()} 个音频）")
                        clipData = ClipData.newUri(ctx.contentResolver, "analysis_report", uri)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    ctx.startActivity(Intent.createChooser(send, "分享分析报告").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    launched = true
                } catch (_: Throwable) {
                    launched = false
                } finally {
                    latch.countDown()
                }
            }
            try { latch.await(1500, TimeUnit.MILLISECONDS) } catch (_: Throwable) { }
        }
        return mapOf("ok" to true, "path" to saved.first, "uri" to uri?.toString(), "bytes" to sizeBytes, "shared" to launched)
    }

    private fun uniqueFolder(rootName: String, base: String): String {
        @Suppress("DEPRECATION")
        val root = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "声镜/$rootName")
        var candidate = base
        var n = 2
        while (File(root, candidate).exists()) {
            candidate = "$base-$n"
            n++
        }
        return candidate
    }

    private fun saveToDownloads(ctx: Context, relativeDir: String, name: String, mime: String, src: File): Pair<String, Uri?> {
        val resolver = ctx.contentResolver
        if (Build.VERSION.SDK_INT >= 29) {
            val relPath = "${Environment.DIRECTORY_DOWNLOADS}/$relativeDir"
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.MIME_TYPE, mime)
                put(MediaStore.Downloads.RELATIVE_PATH, relPath)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("无法在手机「下载」目录创建 PDF")
            try {
                val out = resolver.openOutputStream(uri) ?: throw IllegalStateException("无法写入手机「下载」目录")
                out.use { os -> FileInputStream(src).use { it.copyTo(os) } }
                resolver.update(uri, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null)
                val actual = queryDisplayName(ctx, uri) ?: name
                return "Download/$relativeDir/$actual" to uri
            } catch (t: Throwable) {
                try { resolver.delete(uri, null, null) } catch (_: Throwable) { }
                throw t
            }
        } else {
            @Suppress("DEPRECATION")
            val base = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), relativeDir)
            base.mkdirs()
            val dst = File(base, name)
            FileInputStream(src).use { input -> FileOutputStream(dst).use { input.copyTo(it) } }
            return "Download/$relativeDir/$name" to null
        }
    }

    private fun queryDisplayName(ctx: Context, uri: Uri): String? {
        return try {
            ctx.contentResolver.query(uri, arrayOf(MediaStore.Downloads.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) c.getString(0) else null
            }
        } catch (_: Throwable) { null }
    }

    // =======================================================================
    // PDF drawing engine
    // =======================================================================
    private class Writer(private val pdf: PdfDocument) {
        private var page: PdfDocument.Page? = null
        private lateinit var canvas: Canvas
        private var pageNo = 0
        private var y = 0f

        private val ink = Color.rgb(14, 51, 90)
        private val inkSoft = Color.rgb(68, 108, 146)
        private val muted = Color.rgb(125, 151, 175)
        private val blue = Color.rgb(22, 141, 255)
        private val blue700 = Color.rgb(8, 117, 225)
        private val sky50 = Color.rgb(242, 250, 255)
        private val sky100 = Color.rgb(224, 244, 255)
        private val sky150 = Color.rgb(204, 235, 255)
        private val orange = Color.rgb(255, 122, 26)
        private val line = Color.rgb(214, 233, 247)

        fun build(title: String, createdAt: String, files: JSONArray) {
            startNewPage()
            // 封面标题区
            drawText("声镜 · 专业音频分析", MARGIN, y + 12f, 9f, blue700, bold = true)
            y += 22f
            drawText(title, MARGIN, y + 22f, 23f, ink, bold = true)
            y += 32f
            drawText("生成时间 $createdAt  ·  共 ${files.length()} 个音频  ·  本机离线分析，原始文件未被修改", MARGIN, y + 10f, 8f, muted)
            y += 22f
            drawDivider()
            y += 12f

            drawOverviewCards(files)
            y += 8f

            // 0. 声音画像与单文件时序
            sectionTitle("1. 声音画像（性别由人工选填）", "性别为人工选填项，不做自动性别推断；未选择时不估算年龄感与音色标签。年龄感仅为宽年龄段粗估（成年后 20–50 岁声学差异有限，不能据此确定真实年龄）。其余腔体/位置/声带厚薄/粗细/暗亮/气声由 F0、共振峰、频谱倾斜等声学指标启发式估算；非医学、身份或真实年龄判定。")
            drawVoiceProfiles(files)
            y += 8f
            sectionTitle("2. 波形与时序特征（单文件）", "每个文件依次展示归一化波形包络、F0–F4 轨迹（对数频率 50–5000 Hz）与 H1-H2 / H1-A1 / H1-A3 轨迹（dB，越接近 0 表示该谐波相对越强）。")
            drawFileSeries(files)
            y += 8f

            // 2. LTAS
            sectionTitle("3. 长期平均频谱 LTAS 对比", "横轴对数频率 40 Hz–16 kHz；纵轴相对声级（各文件峰值归一化 0 dB）。曲线越靠上代表该频段能量越强。")
            drawLtasChart(files)
            y += 8f

            // 4. 频段占比
            sectionTitle("4. 频段能量占比对比", "各频段能量占 20 Hz–24 kHz（受采样率上限约束）总能量的百分比；有损格式与麦克风频响会影响结果。")
            drawBandsChart(files)
            y += 8f

            // 5. 雷达评分
            sectionTitle("5. 五维启发式评分对比", "稳定性 / 闭合度 / 亮度 / 共鸣 / 录音质量 / 综合，均为 0–100 的启发式分数，仅用于同一批素材横向比较。")
            drawRadarChart(files)
            y += 8f

            // 6. 音高区间
            sectionTitle("6. 音高分布对比（F0）", "横轴基频（Hz，对数刻度）；横条为 P5–P95，细线为最低–最高，圆点为中位数。F0 中位数高于约 230 Hz 时，共振峰/VTL 解释需谨慎。")
            drawF0Chart(files)
            y += 10f

            // 对比表（每 4 个文件一组）
            val chunk = 4
            var start = 0
            var tableIdx = 1
            while (start < files.length()) {
                val end = min(files.length(), start + chunk)
                val group = ArrayList<JSONObject>()
                for (i in start until end) group.add(files.getJSONObject(i))
                val totalChunks = ceil(files.length() / chunk.toDouble()).toInt()
                val suffix = if (totalChunks > 1) "（$tableIdx/$totalChunks）" else ""
                ensure(56f)
                sectionTitle("7. 参数对比表$suffix", "按模块列出全部 ${countMetrics(group[0])} 项参数；单位与数值见单元格。指标用途与参考范围见第 8 节指标说明。")
                drawMetricTable(group)
                start = end
                tableIdx++
            }
            y += 10f

            // 指标说明与参考范围
            ensure(54f)
            sectionTitle("8. 指标说明与参考范围", "每个参数的用途、算法口径与常见参考范围；参考范围因内容、设备、语言与表演方式差异较大，仅作快速判读参照。")
            drawNotesTable(files.getJSONObject(0))
            y += 10f

            // 声明
            ensure(60f)
            drawNoticeBox(
                "使用说明与免责声明",
                listOf(
                    "本报告全部指标由声镜在本机离线计算，基于 10 ms 帧移短时分析、自相关基频、LPC 共振峰与 K 计权响度近似等信号处理方法，不是临床嗓音评估或认证声学计量。",
                    "有损格式（MP3 / AAC / OGG）的高频与噪声类指标包含编码器影响；多声道源会下混为单声道分析。",
                    "F0 中位数高于约 230 Hz 时，F2 / F3 / F4 与声道长度估计可靠性下降，仅供参考。",
                    "评分是启发式打分，用于同一批录音之间的横向比较；“亮度评分”不是越高越好，应结合内容与听感判断。",
                )
            )
        }

        // -------------------------------------------------------------------
        // 页面管理 & 基础绘制
        // -------------------------------------------------------------------
        private fun startNewPage() {
            pageNo++
            val p = pdf.startPage(PdfDocument.PageInfo.Builder(PAGE_W.toInt(), PAGE_H.toInt(), pageNo).create())
            page = p
            canvas = p.canvas
            canvas.drawColor(Color.WHITE)
            // 顶部品牌条
            val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            paint.color = blue
            canvas.drawRoundRect(RectF(MARGIN, 20f, MARGIN + 18f, 38f), 6f, 6f, paint)
            paint.color = Color.WHITE
            canvas.drawCircle(MARGIN + 9f, 29f, 3.2f, paint)
            paint.color = blue700
            drawText("声镜 · 音频分析对比报告", MARGIN + 25f, 32f, 8.5f, blue700, bold = true)
            drawText("第 $pageNo 页", PAGE_W - MARGIN - 28f, 32f, 7.5f, muted, align = Paint.Align.RIGHT)
            val lp = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = line; strokeWidth = 0.8f }
            canvas.drawLine(MARGIN, 45f, PAGE_W - MARGIN, 45f, lp)
            y = 58f
        }

        fun closePage() {
            page?.let { try { pdf.finishPage(it) } catch (_: Throwable) { } }
            page = null
        }

        private fun ensure(h: Float) {
            if (page == null || y + h > PAGE_H - 42f) {
                closePage()
                startNewPage()
            }
        }

        private fun paintFor(size: Float, color: Int, bold: Boolean, align: Paint.Align = Paint.Align.LEFT): Paint {
            return Paint(Paint.ANTI_ALIAS_FLAG).apply {
                textSize = size
                this.color = color
                typeface = if (bold) Typeface.create(Typeface.DEFAULT, Typeface.BOLD) else Typeface.DEFAULT
                textAlign = align
            }
        }

        private fun drawText(text: String, x: Float, baseline: Float, size: Float, color: Int, bold: Boolean = false, align: Paint.Align = Paint.Align.LEFT) {
            canvas.drawText(text, x, baseline, paintFor(size, color, bold, align))
        }

        private fun drawDivider() {
            val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = line; strokeWidth = 0.8f }
            canvas.drawLine(MARGIN, y, PAGE_W - MARGIN, y, p)
        }

        private fun sectionTitle(title: String, desc: String) {
            val paint = paintFor(8.2f, muted, false)
            val descLines = wrapLines(desc, paint, CONTENT_W - 4f)
            val h = 24f + descLines.size * 10.5f + 6f
            ensure(h + 30f)
            // 左侧蓝色竖条
            val bar = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = blue }
            canvas.drawRoundRect(RectF(MARGIN, y + 1f, MARGIN + 3.5f, y + 15f), 1.5f, 1.5f, bar)
            drawText(title, MARGIN + 10f, y + 12f, 12f, ink, bold = true)
            y += 19f
            for (ln in descLines) {
                drawText(ln, MARGIN + 10f, y + 8f, 8.2f, muted)
                y += 10.5f
            }
            y += 5f
        }

        private fun wrapLines(text: String, paint: Paint, maxWidth: Float): List<String> {
            val lines = ArrayList<String>()
            for (para in text.split('\n')) {
                if (para.isEmpty()) { lines.add(""); continue }
                var start = 0
                var guard = 0
                while (start < para.length && guard++ < 5000) {
                    var count = paint.breakText(para, start, para.length, true, maxWidth, null)
                    if (count <= 0) count = 1
                    lines.add(para.substring(start, start + count))
                    start += count
                }
            }
            return if (lines.isEmpty()) listOf("") else lines
        }

        private fun drawWrapped(text: String, x: Float, top: Float, width: Float, size: Float, color: Int, bold: Boolean = false, lineH: Float = size * 1.38f, maxLines: Int = 200, align: Paint.Align = Paint.Align.LEFT, draw: Boolean = true): Float {
            val paint = paintFor(size, color, bold, align)
            val lines = wrapLines(text, paint, width)
            val n = min(lines.size, maxLines)
            if (draw) {
                for (i in 0 until n) {
                    val lx = if (align == Paint.Align.CENTER) x + width / 2f else if (align == Paint.Align.RIGHT) x + width else x
                    canvas.drawText(lines[i], lx, top + size + i * lineH, paint)
                }
            }
            return n * lineH
        }

        private fun drawRounded(x: Float, top: Float, w: Float, h: Float, fill: Int, stroke: Int? = null, radius: Float = 10f) {
            val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = fill; style = Paint.Style.FILL }
            val r = RectF(x, top, x + w, top + h)
            canvas.drawRoundRect(r, radius, radius, p)
            if (stroke != null) {
                val s = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = stroke; style = Paint.Style.STROKE; strokeWidth = 0.7f }
                canvas.drawRoundRect(r, radius, radius, s)
            }
        }

        private fun drawNoticeBox(title: String, bullets: List<String>) {
            val titleH = 16f
            val paint = paintFor(7.8f, inkSoft, false)
            val wrapped = bullets.map { wrapLines("· $it", paint, CONTENT_W - 24f) }
            var total = titleH + 18f
            for (lines in wrapped) total += lines.size * 10.6f
            ensure(total + 8f)
            drawRounded(MARGIN, y, CONTENT_W, total, sky50, sky150, 10f)
            drawText(title, MARGIN + 12f, y + 17f, 9.5f, blue700, bold = true)
            var ty = y + 20f + titleH
            for (lines in wrapped) {
                for (ln in lines) {
                    drawText(ln, MARGIN + 12f, ty + 7f, 7.8f, inkSoft)
                    ty += 10.6f
                }
                ty += 1.5f
            }
            y += total
        }

        // -------------------------------------------------------------------
        // 概览卡片
        // -------------------------------------------------------------------
        private fun drawOverviewCards(files: JSONArray) {
            val gap = 10f
            val cardW = (CONTENT_W - gap) / 2f
            val cardH = 80f
            var i = 0
            while (i < files.length()) {
                ensure(cardH + gap)
                for (col in 0 until 2) {
                    val idx = i + col
                    if (idx >= files.length()) break
                    val f = files.getJSONObject(idx)
                    val cx = MARGIN + col * (cardW + gap)
                    val top = y
                    drawRounded(cx, top, cardW, cardH, sky50, sky150, 10f)
                    val score = f.optJSONObject("scores")?.optDouble("overall", Double.NaN) ?: Double.NaN
                    val barColor = FILE_COLORS[idx % FILE_COLORS.size]
                    val bar = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = barColor }
                    canvas.drawRoundRect(RectF(cx, top, cx + 4f, top + cardH), 2f, 2f, bar)
                    val name = f.optString("name", "音频 ${idx + 1}")
                    drawWrapped(name, cx + 11f, top + 9f, cardW - (if (score.isNaN()) 14f else 66f), 8.8f, ink, bold = true, lineH = 11f, maxLines = 2)
                    val fmt = f.optString("format", "")
                    val dur = f.optDouble("durationSec", 0.0)
                    val rate = f.optDouble("sampleRate", 0.0) / 1000.0
                    drawText("${fmt.ifBlank { "—" }} · ${fmtDuration(dur)} · ${if (rate > 0) "${String.format(Locale.US, "%.1f", rate)} kHz" else "—"}", cx + 11f, top + 39f, 7.0f, muted)
                    val metrics = f.optJSONArray("metrics")
                    val lufs = metricDisplay(f, "lufsIntegrated")
                    val peak = metricDisplay(f, "peakDbfs")
                    val snr = metricDisplay(f, "snrDb")
                    drawText("响度 $lufs   峰值 $peak   SNR $snr", cx + 11f, top + 52f, 7.0f, inkSoft)
                    drawText("时长 / 格式 / 采样率  ·  核心电平指标", cx + 11f, top + 65f, 6.4f, muted)
                    if (!score.isNaN()) {
                        drawText(formatScore(score), cx + cardW - 13f, top + 35f, 23f, scoreColor(score), bold = true, align = Paint.Align.RIGHT)
                        drawText("综合评分", cx + cardW - 13f, top + 48f, 6.6f, muted, align = Paint.Align.RIGHT)
                    }
                }
                y += cardH + gap
                i += 2
            }
        }

        private fun fmtDuration(sec: Double): String {
            if (sec.isNaN() || sec <= 0) return "—"
            val m = (sec / 60.0).toInt()
            val s = sec - m * 60.0
            return if (m > 0) "${m}m ${String.format(Locale.US, "%.1f", s)}s" else String.format(Locale.US, "%.2f s", s)
        }

        private fun metricObj(f: JSONObject, key: String): JSONObject? {
            val arr = f.optJSONArray("metrics") ?: return null
            for (i in 0 until arr.length()) {
                val o = arr.optJSONObject(i) ?: continue
                if (o.optString("key") == key) return o
            }
            return null
        }

        private fun metricDisplay(f: JSONObject, key: String): String = metricObj(f, key)?.optString("display", "—") ?: "—"

        private fun metricValue(f: JSONObject, key: String): Double? {
            val o = metricObj(f, key) ?: return null
            if (o.isNull("value")) return null
            val v = o.optDouble("value", Double.NaN)
            return if (v.isNaN() || v.isInfinite()) null else v
        }

        private fun countMetrics(f: JSONObject): Int = f.optJSONArray("metrics")?.length() ?: 0

        private fun scoreColor(score: Double): Int = when {
            score >= 80.0 -> Color.rgb(24, 160, 110)
            score >= 60.0 -> blue700
            score >= 40.0 -> orange
            else -> Color.rgb(217, 86, 74)
        }

        private fun formatScore(score: Double): String = String.format(Locale.US, "%.0f", score)

        // -------------------------------------------------------------------
        // 图例
        // -------------------------------------------------------------------
        private fun legendHeight(n: Int): Float = ceil(n / 2.0).toFloat() * 12f + 4f

        private fun drawLegend(files: JSONArray, top: Float): Float {
            val n = files.length()
            val colW = CONTENT_W / 2f
            val rows = ceil(n / 2.0).toInt()
            for (idx in 0 until n) {
                val col = idx % 2
                val row = idx / 2
                val x = MARGIN + col * colW
                val ty = top + row * 12f
                val color = FILE_COLORS[idx % FILE_COLORS.size]
                val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color; strokeWidth = 2f }
                canvas.drawLine(x, ty + 5f, x + 12f, ty + 5f, p)
                val name = files.getJSONObject(idx).optString("name", "音频 ${idx + 1}")
                val paint = paintFor(7.0f, inkSoft, false)
                val maxW = colW - 22f
                var text = name
                while (text.length > 3 && paint.measureText(text) > maxW) text = text.dropLast(2)
                canvas.drawText(text, x + 16f, ty + 8f, paint)
            }
            return rows * 12f + 2f
        }

        // -------------------------------------------------------------------
        // 图表 1：LTAS 折线
        // -------------------------------------------------------------------
        // -------------------------------------------------------------------
        // 图表 1A：声音画像（每文件卡片 + 六维雷达）
        // -------------------------------------------------------------------
        private fun optDoubles(o: JSONObject, key: String): DoubleArray {
            val a = o.optJSONArray(key) ?: return DoubleArray(0)
            val out = ArrayList<Double>(a.length())
            for (i in 0 until a.length()) {
                if (a.isNull(i)) continue
                val v = a.optDouble(i, Double.NaN)
                if (v.isFinite()) out.add(v)
            }
            return out.toDoubleArray()
        }

        private fun profileText(p: JSONObject, key: String, sub: String = "label"): String {
            val o = p.optJSONObject(key) ?: return "—"
            return o.optString(sub, "—").ifBlank { "—" }
        }

        private fun drawVoiceProfiles(files: JSONArray) {
            var any = false
            for (i in 0 until files.length()) {
                val f = files.getJSONObject(i)
                val p = f.optJSONObject("profile") ?: continue
                any = true
                val cardH = 142f
                ensure(cardH + 8f)
                drawRounded(MARGIN, y, CONTENT_W, cardH, sky50, sky150, 10f)
                val name = shorten(f.optString("name", "文件"), 30)
                drawText("${i + 1}. $name", MARGIN + 10f, y + 16f, 9.2f, blue700, bold = true)
                val g = p.optJSONObject("gender") ?: JSONObject()
                val a = p.optJSONObject("age") ?: JSONObject()
                val gender = g.optString("label", "未选择")
                val genderTxt = if (gender.isBlank() || gender == "未选择") "未选择（不估算年龄/音色）" else "人工选填：$gender"
                val ageRaw = a.optString("label", "—")
                val ageRangeTxt = a.optString("range", "")
                val age = if (ageRangeTxt.isNotBlank() && ageRangeTxt != "—") "$ageRangeTxt · $ageRaw" else ageRaw
                val lines = ArrayList<String>()
                lines.add("性别：$genderTxt  ·  年龄感：$age")
                lines.add("音色：${profileText(p, "timbre")}  ·  发声腔体：${profileText(p, "cavity")}")
                lines.add("发声位置：${profileText(p, "placement")}  ·  声带厚薄：${profileText(p, "foldThickness")}")
                lines.add("粗细：${profileText(p, "coarseness")}  ·  暗亮：${profileText(p, "brightness")}  ·  气声：${profileText(p, "breathiness")}")
                val summary = p.optString("summary", "")
                if (summary.isNotBlank()) lines.add("摘要：$summary")
                val leftW = CONTENT_W - 132f
                var ty = y + 28f
                for (ln in lines) {
                    val used = drawWrapped(ln, MARGIN + 10f, ty - 7.2f, leftW, 7.4f, inkSoft, lineH = 10.2f, maxLines = 3)
                    ty += used + 2f
                }
                // 六维雷达
                val radar = p.optJSONObject("radar")
                val valsA = radar?.optJSONArray("values")
                val labelsA = radar?.optJSONArray("labels")
                if (valsA != null && labelsA != null && valsA.length() >= 3) {
                    val n = min(valsA.length(), labelsA.length())
                    val cx = PAGE_W - MARGIN - 58f
                    val cy = y + cardH / 2f + 2f
                    val r = 38f
                    val grid = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = sky150; style = Paint.Style.STROKE; strokeWidth = 0.7f }
                    val axis = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = sky150; style = Paint.Style.STROKE; strokeWidth = 0.5f }
                    fun pt(idx: Int, ratio: Float): Pair<Float, Float> {
                        val ang = -Math.PI / 2.0 + idx * 2.0 * Math.PI / n
                        return Pair(cx + cos(ang).toFloat() * r * ratio, cy + sin(ang).toFloat() * r * ratio)
                    }
                    fun polygon(ratio: Float): Path {
                        val path = Path()
                        for (idx in 0 until n) {
                            val q = pt(idx, ratio)
                            if (idx == 0) path.moveTo(q.first, q.second) else path.lineTo(q.first, q.second)
                        }
                        path.close()
                        return path
                    }
                    canvas.drawPath(polygon(1f), grid)
                    canvas.drawPath(polygon(0.5f), grid)
                    for (idx in 0 until n) {
                        val q = pt(idx, 1f)
                        canvas.drawLine(cx, cy, q.first, q.second, axis)
                        val lp = pt(idx, 1.24f)
                        val lab = labelsA.optString(idx, "")
                        drawText(lab, lp.first, lp.second + 2.2f, 6.4f, muted, align = Paint.Align.CENTER)
                    }
                    val valPath = Path()
                    for (idx in 0 until n) {
                        val v = (valsA.optDouble(idx, 0.0) / 100.0).coerceIn(0.0, 1.0).toFloat()
                        val q = pt(idx, v)
                        if (idx == 0) valPath.moveTo(q.first, q.second) else valPath.lineTo(q.first, q.second)
                    }
                    valPath.close()
                    val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.argb(60, 22, 141, 255); style = Paint.Style.FILL }
                    val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = blue; style = Paint.Style.STROKE; strokeWidth = 1.4f }
                    canvas.drawPath(valPath, fill)
                    canvas.drawPath(valPath, stroke)
                }
                y += cardH + 6f
            }
            if (!any) {
                ensure(18f)
                drawText("本次分析未包含声音画像数据（旧数据或分析未完成时可能缺失）。", MARGIN + 4f, y + 10f, 8.2f, muted)
                y += 16f
            }
        }

        // -------------------------------------------------------------------
        // 图表 1B：波形包络 + F0–F4 + H1 系列时序图
        // -------------------------------------------------------------------
        private fun drawWaveform(wf: DoubleArray) {
            val chartH = 72f
            ensure(chartH + 22f)
            val left = MARGIN + 30f
            val right = PAGE_W - MARGIN - 8f
            val top = y + 2f
            val bottom = y + chartH
            drawChartFrame(left, top, right, bottom)
            val mid = (top + bottom) / 2f
            val half = (bottom - top) / 2f - 3f
            val n = min(wf.size, 320)
            val step = max(1, wf.size / n)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.argb(150, 22, 141, 255); strokeWidth = 1.1f }
            var count = 0
            var idx = 0
            while (idx < wf.size && count < n) {
                val v = wf[idx].coerceIn(0.0, 1.0).toFloat()
                val x = left + (count + 0.5f) / n * (right - left)
                canvas.drawLine(x, mid - v * half, x, mid + v * half, paint)
                idx += step
                count++
            }
            val axis = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = line; strokeWidth = 0.6f }
            canvas.drawLine(left, mid, right, mid, axis)
            drawText("归一化波形包络（顶点 = 峰值）", left, top + 8f, 6.4f, muted)
            y = bottom + 10f
        }

        private fun drawSeriesLineChart(
            title: String,
            names: List<String>,
            series: List<Pair<DoubleArray, DoubleArray>>,
            colors: List<Int>,
            yMin: Double,
            yMax: Double,
            logY: Boolean,
            xMax: Double,
            yUnit: String,
        ) {
            if (series.none { it.second.isNotEmpty() }) return
            val chartH = 108f
            ensure(chartH + 34f)
            drawText(title, MARGIN, y + 9f, 8.5f, ink, bold = true)
            var lx = MARGIN + 168f
            for (i in names.indices) {
                if (i >= series.size || series[i].second.isEmpty()) continue
                val lp = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = colors.getOrElse(i) { blue }; strokeWidth = 2f }
                canvas.drawLine(lx, y + 5.5f, lx + 10f, y + 5.5f, lp)
                drawText(names[i], lx + 13f, y + 8.2f, 6.6f, inkSoft)
                lx += 20f + names[i].length * 5.4f
            }
            y += 12f
            val left = MARGIN + 30f
            val right = PAGE_W - MARGIN - 8f
            val top = y + 2f
            val bottom = y + chartH
            drawChartFrame(left, top, right, bottom)
            val safeMin = if (logY) max(1.0, yMin) else yMin
            val safeMax = if (yMax > safeMin) yMax else safeMin + 1.0
            fun fy(vIn: Double): Float {
                val v = vIn.coerceIn(safeMin, safeMax)
                val ratio = if (logY) {
                    val lo = log10(safeMin); val hi = log10(safeMax)
                    (log10(v) - lo) / (hi - lo)
                } else (v - safeMin) / (safeMax - safeMin)
                return (bottom - ratio * (bottom - top)).toFloat()
            }
            val gridPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = line; strokeWidth = 0.5f }
            for (k in 0..2) {
                val ratio = k / 2.0
                val v = if (logY) safeMin * (safeMax / safeMin).pow(ratio) else safeMin + (safeMax - safeMin) * ratio
                val gy = bottom - (ratio * (bottom - top)).toFloat()
                canvas.drawLine(left, gy, right, gy, gridPaint)
                val lab = if (logY) "${v.roundToInt()}" else "${v.roundToInt()}$yUnit"
                drawText(lab, left - 4f, gy + 2.2f, 6.2f, muted, align = Paint.Align.RIGHT)
            }
            val safeX = if (xMax > 0.001) xMax else 1.0
            for (i in series.indices) {
                val (tArr, vArr) = series[i]
                val n = min(tArr.size, vArr.size)
                if (n <= 0) continue
                val path = Path()
                var started = false
                for (j in 0 until n) {
                    val v = vArr[j]
                    if (!v.isFinite()) continue
                    val t = tArr[j]
                    val x = (left + (t / safeX).coerceIn(0.0, 1.0) * (right - left)).toFloat()
                    val py = fy(v)
                    if (!started) { path.moveTo(x, py); started = true } else path.lineTo(x, py)
                }
                val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = colors.getOrElse(i) { blue }
                    style = Paint.Style.STROKE
                    strokeWidth = 1.25f
                    strokeJoin = Paint.Join.ROUND
                    strokeCap = Paint.Cap.ROUND
                }
                canvas.drawPath(path, paint)
            }
            drawText("0.0s", left, bottom + 8.5f, 6.2f, muted)
            drawText(String.format(Locale.US, "%.1fs", safeX), right, bottom + 8.5f, 6.2f, muted, align = Paint.Align.RIGHT)
            y = bottom + 14f
        }

        private fun drawFileSeries(files: JSONArray) {
            for (i in 0 until files.length()) {
                val f = files.getJSONObject(i)
                val name = shorten(f.optString("name", "文件"), 34)
                val wf = optDoubles(f, "waveform")
                val f0T = optDoubles(f, "f0T"); val f0 = optDoubles(f, "f0Hz")
                val f1T = optDoubles(f, "f1T"); val f1 = optDoubles(f, "f1Hz")
                val f2T = optDoubles(f, "f2T"); val f2 = optDoubles(f, "f2Hz")
                val f3T = optDoubles(f, "f3T"); val f3 = optDoubles(f, "f3Hz")
                val f4T = optDoubles(f, "f4T"); val f4 = optDoubles(f, "f4Hz")
                val h12T = optDoubles(f, "h1h2T"); val h12 = optDoubles(f, "h1h2DbSeries")
                val h1a1T = optDoubles(f, "h1a1T"); val h1a1 = optDoubles(f, "h1a1DbSeries")
                val h1a3T = optDoubles(f, "h1a3T"); val h1a3 = optDoubles(f, "h1a3DbSeries")
                if (wf.isEmpty() && f0.isEmpty() && f1.isEmpty() && h12.isEmpty()) continue
                ensure(26f)
                drawText("${i + 1}. $name", MARGIN, y + 9f, 9.0f, blue700, bold = true)
                y += 14f
                if (wf.isNotEmpty()) drawWaveform(wf)
                val allT = ArrayList<Double>()
                for (t in listOf(f0T, f1T, f2T, f3T, f4T, h12T, h1a1T, h1a3T)) if (t.isNotEmpty()) allT.add(t.last())
                val duration = dblOr(f.optDouble("durationSec", Double.NaN), 0.0)
                val xMax = max(duration, allT.maxOrNull() ?: 0.0)
                drawSeriesLineChart(
                    "F0–F4 随时间变化（对数频率）",
                    listOf("F0", "F1", "F2", "F3", "F4"),
                    listOf(
                        f0T to f0, f1T to f1, f2T to f2, f3T to f3, f4T to f4,
                    ),
                    listOf(blue, orange, Color.rgb(18, 181, 165), Color.rgb(122, 111, 240), Color.rgb(232, 93, 141)),
                    50.0, 5000.0, true, xMax, "",
                )
                val hVals = ArrayList<Double>()
                for (a in listOf(h12, h1a1, h1a3)) for (v in a) if (v.isFinite()) hVals.add(v)
                if (hVals.isNotEmpty()) {
                    val lo = (hVals.minOrNull() ?: -30.0)
                    val hi = (hVals.maxOrNull() ?: 30.0)
                    val pad = max(3.0, (hi - lo) * 0.08)
                    val yLo = Math.floor((lo - pad) / 5.0) * 5.0
                    val yHi = Math.ceil((hi + pad) / 5.0) * 5.0
                    drawSeriesLineChart(
                        "H1-H2 / H1-A1 / H1-A3 随时间变化",
                        listOf("H1-H2", "H1-A1", "H1-A3"),
                        listOf(h12T to h12, h1a1T to h1a1, h1a3T to h1a3),
                        listOf(blue, orange, Color.rgb(18, 181, 165)),
                        yLo, max(yHi, yLo + 5.0), false, xMax, "dB",
                    )
                }
                y += 2f
            }
        }

        private fun dblOr(v: Double, fallback: Double): Double = if (v.isFinite()) v else fallback

        private fun drawLtasChart(files: JSONArray) {
            val chartH = 172f
            val legendH = legendHeight(files.length())
            ensure(chartH + legendH + 14f)
            val boxLeft = MARGIN + 32f
            val boxRight = PAGE_W - MARGIN - 6f
            val boxTop = y + 4f
            val boxBottom = y + chartH
            drawChartFrame(boxLeft, boxTop, boxRight, boxBottom)

            // 频率轴（对数 40–16000 Hz）
            val fMin = 40.0
            val fMax = 16000.0
            val logMin = log10(fMin)
            val logRange = log10(fMax) - logMin
            fun fx(f: Double): Float = boxLeft + ((log10(f.coerceIn(fMin, fMax)) - logMin) / logRange * (boxRight - boxLeft)).toFloat()
            // y 轴 -60..0 dB
            fun fy(db: Double): Float = boxBottom - (((db.coerceIn(-60.0, 5.0) + 60.0) / 65.0) * (boxBottom - boxTop)).toFloat()
            val grid = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(230, 241, 249); strokeWidth = 0.6f }
            val axis = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(170, 198, 220); strokeWidth = 0.7f }
            for (db in listOf(0, -15, -30, -45, -60)) {
                val yy = fy(db.toDouble())
                canvas.drawLine(boxLeft, yy, boxRight, yy, grid)
                drawText("$db", boxLeft - 4f, yy + 2.5f, 6.5f, muted, align = Paint.Align.RIGHT)
            }
            for (f in listOf(50.0, 100.0, 200.0, 500.0, 1000.0, 2000.0, 5000.0, 10000.0, 16000.0)) {
                val xx = fx(f)
                canvas.drawLine(xx, boxTop, xx, boxBottom, grid)
                val label = if (f >= 1000) "${(f / 1000).toInt()}k" else f.toInt().toString()
                drawText(label, xx, boxBottom + 10f, 6.3f, muted, align = Paint.Align.CENTER)
            }
            canvas.drawLine(boxLeft, boxTop, boxLeft, boxBottom, axis)
            canvas.drawLine(boxLeft, boxBottom, boxRight, boxBottom, axis)
            drawText("dB", boxLeft - 28f, boxTop + 7f, 6.5f, muted)
            drawText("Hz", boxRight - 4f, boxBottom + 10f, 6.3f, muted, align = Paint.Align.RIGHT)

            for (idx in 0 until files.length()) {
                val f = files.getJSONObject(idx)
                val hzArr = f.optJSONArray("ltasHz") ?: continue
                val dbArr = f.optJSONArray("ltasDb") ?: continue
                val n = min(hzArr.length(), dbArr.length())
                if (n < 2) continue
                val path = Path()
                var started = false
                for (k in 0 until n) {
                    val hz = hzArr.optDouble(k, 0.0)
                    val db = dbArr.optDouble(k, -60.0)
                    if (hz <= 0.0 || db.isNaN()) continue
                    val px = fx(hz)
                    val py = fy(db)
                    if (!started) { path.moveTo(px, py); started = true } else path.lineTo(px, py)
                }
                val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = FILE_COLORS[idx % FILE_COLORS.size]
                    style = Paint.Style.STROKE
                    strokeWidth = 1.5f
                    strokeJoin = Paint.Join.ROUND
                    strokeCap = Paint.Cap.ROUND
                }
                canvas.drawPath(path, paint)
            }
            y = boxBottom + 15f
            y += drawLegend(files, y)
            y += 4f
        }

        private fun drawChartFrame(left: Float, top: Float, right: Float, bottom: Float) {
            drawRounded(left - 30f, top - 2f, right - left + 36f, bottom - top + 16f, Color.rgb(250, 253, 255), line, 6f)
        }

        // -------------------------------------------------------------------
        // 图表 2：频段占比分组柱状图
        // -------------------------------------------------------------------
        private fun drawBandsChart(files: JSONArray) {
            val chartH = 158f
            val legendH = legendHeight(files.length())
            ensure(chartH + legendH + 18f)
            val left = MARGIN + 28f
            val right = PAGE_W - MARGIN - 8f
            val top = y + 4f
            val bottom = y + chartH
            drawRounded(left - 22f, top - 2f, right - left + 28f, bottom - top + 18f, Color.rgb(250, 253, 255), line, 6f)
            val bands = listOf("100_300", "300_1k", "1_2k", "2_4k", "4_8k", "8_16k")
            val labels = listOf("100–300", "300–1k", "1–2k", "2–4k", "4–8k", "8–16k")
            val values = Array(files.length()) { i ->
                val b = files.getJSONObject(i).optJSONObject("bands")
                DoubleArray(bands.size) { j -> b?.optDouble(bands[j], 0.0) ?: 0.0 }
            }
            var maxVal = 5.0
            for (row in values) for (v in row) if (v > maxVal) maxVal = v
            maxVal = ceil(maxVal / 5.0) * 5.0
            val grid = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(230, 241, 249); strokeWidth = 0.6f }
            val steps = 4
            for (s in 0..steps) {
                val vv = maxVal * s / steps
                val yy = bottom - (vv / maxVal * (bottom - top)).toFloat()
                canvas.drawLine(left, yy, right, yy, grid)
                val label = if (vv == vv.toInt().toDouble()) vv.toInt().toString() else String.format(Locale.US, "%.1f", vv)
                drawText("$label%", left - 4f, yy + 2.5f, 6.2f, muted, align = Paint.Align.RIGHT)
            }
            val bandW = (right - left) / bands.size
            val nFiles = max(1, files.length())
            val groupInner = bandW * 0.72f
            val barW = min(14f, groupInner / nFiles)
            for (bi in bands.indices) {
                val centerX = left + bandW * (bi + 0.5f)
                val totalW = barW * nFiles
                for (fi in 0 until files.length()) {
                    val v = values[fi][bi]
                    val h = (v / maxVal * (bottom - top)).toFloat()
                    val bx = centerX - totalW / 2f + fi * barW + 0.6f
                    val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = FILE_COLORS[fi % FILE_COLORS.size] }
                    val rr = RectF(bx, bottom - h, bx + barW - 1.2f, bottom)
                    canvas.drawRoundRect(rr, 1.5f, 1.5f, p)
                    if (v >= maxVal * 0.045 || files.length() <= 3) {
                        drawText(String.format(Locale.US, "%.1f", v), bx + (barW - 1.2f) / 2f, bottom - h - 3f, 5.4f, inkSoft, align = Paint.Align.CENTER)
                    }
                }
                drawText(labels[bi], centerX, bottom + 10f, 6.5f, inkSoft, align = Paint.Align.CENTER)
            }
            y = bottom + 16f
            y += drawLegend(files, y)
            y += 4f
        }

        // -------------------------------------------------------------------
        // 图表 3：雷达图
        // -------------------------------------------------------------------
        private fun drawRadarChart(files: JSONArray) {
            val chartH = 186f
            val legendH = legendHeight(files.length())
            ensure(chartH + legendH + 12f)
            val cx = MARGIN + CONTENT_W * 0.34f
            val cy = y + chartH * 0.5f + 2f
            val radius = min(chartH * 0.5f - 22f, 68f)
            val keys = listOf("stability", "closure", "brightness", "resonance", "recording", "overall")
            val axisLabels = listOf("稳定性", "闭合度", "亮度", "共鸣", "录音质量", "综合")
            val nAx = keys.size
            val grid = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(214, 233, 247); strokeWidth = 0.6f }
            val axis = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(190, 216, 236); strokeWidth = 0.6f }
            fun point(ax: Int, ratio: Float): Pair<Float, Float> {
                val ang = -Math.PI / 2.0 + 2.0 * Math.PI * ax / nAx
                return Pair(cx + (radius * ratio * Math.cos(ang)).toFloat(), cy + (radius * ratio * Math.sin(ang)).toFloat())
            }
            for (ring in 1..5) {
                val ratio = ring / 5f
                val path = Path()
                for (i in 0 until nAx) {
                    val p = point(i, ratio)
                    if (i == 0) path.moveTo(p.first, p.second) else path.lineTo(p.first, p.second)
                }
                path.close()
                canvas.drawPath(path, grid)
            }
            for (i in 0 until nAx) {
                val p = point(i, 1f)
                canvas.drawLine(cx, cy, p.first, p.second, axis)
                val lp = point(i, 1.24f)
                val align = when {
                    lp.first > cx + 4f -> Paint.Align.LEFT
                    lp.first < cx - 4f -> Paint.Align.RIGHT
                    else -> Paint.Align.CENTER
                }
                val ly = lp.second + 2.5f
                drawText(axisLabels[i], lp.first, ly, 6.8f, inkSoft, align = align)
            }
            for (fi in 0 until files.length()) {
                val scores = files.getJSONObject(fi).optJSONObject("scores") ?: JSONObject()
                val color = FILE_COLORS[fi % FILE_COLORS.size]
                val path = Path()
                for (i in keys.indices) {
                    val v = if (scores.isNull(keys[i])) 0.0 else scores.optDouble(keys[i], 0.0)
                    val p = point(i, (v / 100.0).toFloat().coerceIn(0f, 1f))
                    if (i == 0) path.moveTo(p.first, p.second) else path.lineTo(p.first, p.second)
                }
                path.close()
                val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    this.color = color
                    style = Paint.Style.STROKE
                    strokeWidth = 1.4f
                    strokeJoin = Paint.Join.ROUND
                }
                canvas.drawPath(path, stroke)
                val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    this.color = color
                    style = Paint.Style.FILL
                    alpha = 26
                }
                canvas.drawPath(path, fill)
                for (i in keys.indices) {
                    val v = if (scores.isNull(keys[i])) 0.0 else scores.optDouble(keys[i], 0.0)
                    val p = point(i, (v / 100.0).toFloat().coerceIn(0f, 1f))
                    val dot = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color }
                    canvas.drawCircle(p.first, p.second, 2.0f, dot)
                }
            }
            // 左侧刻度文字
            drawText("100", cx + 3f, cy - radius - 3f, 5.8f, muted)
            drawText("50", cx + 3f, cy - radius / 2f - 1f, 5.8f, muted)
            // 右侧分项分数
            val scoreX = MARGIN + CONTENT_W * 0.64f
            var sy = y + 16f
            drawText("分项评分（0–100）", scoreX, sy, 8.0f, ink, bold = true)
            sy += 14f
            for (fi in 0 until min(files.length(), 6)) {
                val scores = files.getJSONObject(fi).optJSONObject("scores") ?: continue
                val name = files.getJSONObject(fi).optString("name", "音频 ${fi + 1}")
                val paintName = paintFor(6.8f, inkSoft, false)
                var shortName = name
                while (shortName.length > 4 && paintName.measureText(shortName) > CONTENT_W - (scoreX - MARGIN) - 6f) shortName = shortName.dropLast(2)
                drawText(shortName, scoreX, sy, 6.8f, inkSoft)
                sy += 10f
                val parts = ArrayList<String>()
                for (k in keys.indices) {
                    if (!scores.isNull(keys[k])) parts.add("${axisLabels[k]} ${formatScore(scores.optDouble(keys[k]))}")
                }
                val text = parts.joinToString(" · ")
                sy += drawWrapped(text, scoreX, sy - 3f, PAGE_W - MARGIN - scoreX, 6.3f, FILE_COLORS[fi % FILE_COLORS.size], lineH = 8.4f)
                sy += 3f
                if (sy > y + chartH - 8f) break
            }
            y += chartH + 4f
            y += drawLegend(files, y)
            y += 4f
        }

        // -------------------------------------------------------------------
        // 图表 4：F0 分布水平条
        // -------------------------------------------------------------------
        private fun drawF0Chart(files: JSONArray) {
            val rowH = 22f
            val headerH = 18f
            val h = headerH + files.length() * rowH + 14f
            ensure(h + 6f)
            val labelW = 136f
            val left = MARGIN + labelW
            val right = PAGE_W - MARGIN - 12f
            val top = y + 4f
            val bottom = top + h - 12f
            drawRounded(MARGIN, top, CONTENT_W, h, Color.rgb(250, 253, 255), line, 6f)
            val fMin = 50.0
            val fMax = 600.0
            val logMin = log10(fMin)
            val logRange = log10(fMax) - logMin
            fun fx(f: Double): Float = left + ((log10(f.coerceIn(fMin, fMax)) - logMin) / logRange * (right - left)).toFloat()
            val grid = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(230, 241, 249); strokeWidth = 0.6f }
            for (f in listOf(50.0, 75.0, 100.0, 150.0, 200.0, 300.0, 400.0, 500.0, 600.0)) {
                val xx = fx(f)
                canvas.drawLine(xx, top + 12f, xx, bottom, grid)
                drawText("${f.toInt()}", xx, top + 10f, 6.0f, muted, align = Paint.Align.CENTER)
            }
            drawText("Hz", right, top + 10f, 6.0f, muted, align = Paint.Align.RIGHT)
            for (i in 0 until files.length()) {
                val f = files.getJSONObject(i)
                val rowTop = top + headerH + i * rowH
                val rowMid = rowTop + rowH / 2f
                val name = f.optString("name", "音频 ${i + 1}")
                val np = paintFor(7.0f, inkSoft, false)
                var shortName = name
                while (shortName.length > 3 && np.measureText(shortName) > labelW - 14f) shortName = shortName.dropLast(2)
                drawText(shortName, MARGIN + 8f, rowMid + 2.5f, 7.0f, inkSoft)
                val vMin = metricValue(f, "f0Min")
                val vMax = metricValue(f, "f0Max")
                val vP5 = metricValue(f, "f0P5")
                val vP95 = metricValue(f, "f0P95")
                val vMed = metricValue(f, "f0Median")
                val color = FILE_COLORS[i % FILE_COLORS.size]
                if (vP5 == null || vP95 == null || vMed == null) {
                    drawText("未检测到足够浊音帧", left + 6f, rowMid + 2.5f, 6.8f, muted)
                    continue
                }
                val thin = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = Color.rgb(165, 190, 212); strokeWidth = 1f }
                if (vMin != null && vMax != null) canvas.drawLine(fx(vMin), rowMid, fx(vMax), rowMid, thin)
                val bar = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color; strokeWidth = 6f; strokeCap = Paint.Cap.ROUND }
                canvas.drawLine(fx(vP5), rowMid, fx(vP95), rowMid, bar)
                val dot = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = Color.WHITE }
                canvas.drawCircle(fx(vMed), rowMid, 2.6f, dot)
                val dotStroke = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color; style = Paint.Style.STROKE; strokeWidth = 1.2f }
                canvas.drawCircle(fx(vMed), rowMid, 2.6f, dotStroke)
                val medLabel = "${String.format(Locale.US, "%.0f", vMed)} Hz"
                val lx = fx(vMed) + 5f
                drawText(medLabel, if (lx > right - 34f) fx(vMed) - 5f else lx, rowMid - 6f, 6.2f, color, align = if (lx > right - 34f) Paint.Align.RIGHT else Paint.Align.LEFT)
            }
            y = top + h + 6f
        }

        // -------------------------------------------------------------------
        // 参数对比表
        // -------------------------------------------------------------------
        private data class Cell(val text: String, val bold: Boolean = false, val color: Int? = null, val align: Paint.Align = Paint.Align.LEFT)

        private fun measureRowHeight(cells: List<String>, widths: FloatArray, fontSize: Float, bold: Boolean, align: Paint.Align): Float {
            val padX = 3.5f
            val lineH = fontSize * 1.32f
            var maxLines = 1
            for (i in cells.indices) {
                if (i >= widths.size) break
                val paint = paintFor(fontSize, ink, bold, align)
                val lines = wrapLines(cells[i], paint, widths[i] - padX * 2f)
                if (lines.size > maxLines) maxLines = lines.size
            }
            return maxLines * lineH + 6.0f
        }

        private fun drawRow(cells: List<String>, widths: FloatArray, rowH: Float, fontSize: Float, bold: Boolean, bg: Int?, color: Int, align: Paint.Align, spanAll: Boolean = false) {
            val x0 = MARGIN
            val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = line; strokeWidth = 0.5f; style = Paint.Style.STROKE }
            if (bg != null) {
                val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = bg; style = Paint.Style.FILL }
                canvas.drawRect(RectF(x0, y, x0 + widths.sum(), y + rowH), fill)
            }
            if (spanAll) {
                val padX = 5f
                drawWrapped(cells[0], x0 + padX, y + 2.5f, widths.sum() - padX * 2f, fontSize, color, bold, fontSize * 1.32f)
                canvas.drawRect(RectF(x0, y, x0 + widths.sum(), y + rowH), stroke)
                y += rowH
                return
            }
            var cx = x0
            val padX = 3.5f
            val lineH = fontSize * 1.32f
            for (i in widths.indices) {
                val w = widths[i]
                val txt = if (i < cells.size) cells[i] else ""
                val paint = paintFor(fontSize, color, bold, align)
                val lines = wrapLines(txt, paint, w - padX * 2f)
                val tx = if (align == Paint.Align.RIGHT) cx + w - padX else if (align == Paint.Align.CENTER) cx + w / 2f else cx + padX
                val startTop = y + 3.0f + (rowH - 6.0f - lines.size * lineH) / 2f
                for (li in lines.indices) {
                    canvas.drawText(lines[li], tx, startTop + fontSize + li * lineH, paint)
                }
                canvas.drawRect(RectF(cx, y, cx + w, y + rowH), stroke)
                cx += w
            }
            y += rowH
        }

        private fun drawMetricTable(files: List<JSONObject>) {
            val n = files.size
            val paramW = if (n <= 2) 176f else 148f
            val dataW = (CONTENT_W - paramW) / n
            val widths = FloatArray(n + 1)
            widths[0] = paramW
            for (i in 1..n) widths[i] = dataW
            val headerFont = 7.4f
            val bodyFont = 7.0f
            val headers = ArrayList<String>()
            headers.add("参数（单位）")
            for (f in files) {
                val nm = f.optString("name", "音频")
                headers.add(shorten(nm, 14))
            }
            fun drawHeader() {
                ensure(24f)
                drawRow(headers, widths, 21f, headerFont, true, blue700, Color.WHITE, Paint.Align.CENTER)
            }
            drawHeader()

            var lastGroup = ""
            val metricCount = countMetrics(files[0])
            for (mi in 0 until metricCount) {
                val firstObj = files[0].optJSONArray("metrics")?.optJSONObject(mi) ?: continue
                val group = firstObj.optString("group", "")
                if (group != lastGroup) {
                    lastGroup = group
                    val gh = 19f
                    if (y + gh + 22f > PAGE_H - 42f) { closePage(); startNewPage(); drawHeader() }
                    drawRow(listOf(group), widths, gh, 7.6f, true, sky100, blue700, Paint.Align.LEFT, spanAll = true)
                }
                val key = firstObj.optString("key", "")
                val label = firstObj.optString("label", key)
                val unit = firstObj.optString("unit", "")
                val cells = ArrayList<String>()
                cells.add(if (unit.isBlank()) label else "$label ($unit)")
                for (f in files) {
                    var display = "—"
                    val arr = f.optJSONArray("metrics")
                    if (arr != null) {
                        for (k in 0 until arr.length()) {
                            val o = arr.optJSONObject(k)
                            if (o != null && o.optString("key") == key) { display = o.optString("display", "—"); break }
                        }
                    }
                    // 去掉重复单位让表格更清爽
                    if (unit.isNotBlank() && display.endsWith(" $unit")) display = display.removeSuffix(" $unit")
                    cells.add(display)
                }
                val rowH = measureRowHeight(cells, widths, bodyFont, false, Paint.Align.CENTER)
                if (y + rowH > PAGE_H - 42f) {
                    closePage()
                    startNewPage()
                    drawHeader()
                }
                val bg = if ((mi % 2) == 1) Color.rgb(249, 252, 255) else null
                drawRow(cells, widths, rowH, bodyFont, false, bg, ink, Paint.Align.CENTER)
            }
        }

        private fun shorten(s: String, maxChars: Int): String = if (s.length <= maxChars) s else s.take(maxChars - 1) + "…"

        // -------------------------------------------------------------------
        // 指标说明与参考范围
        // -------------------------------------------------------------------
        private fun drawNotesTable(file: JSONObject) {
            val widths = floatArrayOf(122f, 234f, 167f)
            val headers = listOf("指标（单位）", "用途 / 口径", "参考范围 / 标准")
            val headerFont = 7.4f
            val bodyFont = 6.7f
            ensure(26f)
            drawRow(headers, widths, 21f, headerFont, true, blue700, Color.WHITE, Paint.Align.LEFT)
            val arr = file.optJSONArray("metrics") ?: return
            var lastGroup = ""
            for (i in 0 until arr.length()) {
                val o = arr.optJSONObject(i) ?: continue
                val group = o.optString("group", "")
                if (group != lastGroup) {
                    lastGroup = group
                    if (y + 19f + 21f > PAGE_H - 42f) {
                        closePage(); startNewPage()
                        drawRow(headers, widths, 21f, headerFont, true, blue700, Color.WHITE, Paint.Align.LEFT)
                    }
                    drawRow(listOf(group), widths, 18f, 7.5f, true, sky100, blue700, Paint.Align.LEFT, spanAll = true)
                }
                val label = o.optString("label", "")
                val unit = o.optString("unit", "")
                val note = o.optString("note", "")
                val range = o.optString("range", "")
                val cells = listOf(if (unit.isBlank()) label else "$label ($unit)", note, range)
                val rowH = max(
                    measureRowHeight(listOf(cells[0]), floatArrayOf(widths[0]), bodyFont, true, Paint.Align.LEFT),
                    max(measureRowHeight(listOf(cells[1]), floatArrayOf(widths[1]), bodyFont, false, Paint.Align.LEFT),
                        measureRowHeight(listOf(cells[2]), floatArrayOf(widths[2]), bodyFont, false, Paint.Align.LEFT)),
                ) + 2f
                if (y + rowH > PAGE_H - 42f) {
                    closePage(); startNewPage()
                    drawRow(headers, widths, 21f, headerFont, true, blue700, Color.WHITE, Paint.Align.LEFT)
                }
                val bg = if ((i % 2) == 1) Color.rgb(249, 252, 255) else null
                // 第一列加粗、不同颜色：手动逐列排版
                drawRow(cells, widths, rowH, bodyFont, false, bg, ink, Paint.Align.LEFT)
            }
        }
    }
}