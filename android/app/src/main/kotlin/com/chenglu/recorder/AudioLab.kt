package com.chenglu.recorder

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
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

// ===========================================================================
// 声镜音频实验台：文件导入、音频分析、视频/音频转换、分析报告 PDF
// 所有分析均为本机离线计算，不上传任何音频。
// ===========================================================================

data class LabInput(
    val name: String,
    val path: String,
    val container: String = "",
    val sampleRate: Int = 0,
    val channels: Int = 0,
    val bitDepth: Int = 0,
    val gender: String = "",
)

object AudioLab {
    private val VIDEO_EXTS = setOf("mp4", "m4v", "mov", "mkv", "webm", "3gp", "3g2", "avi", "ts", "flv", "wmv")
    private val AUDIO_EXTS = setOf("wav", "flac", "mp3", "m4a", "aac", "ogg", "opus", "pcm", "raw", "wma", "amr")

    fun extOf(name: String): String = name.substringAfterLast('.', "").lowercase(Locale.US)

    fun resolveLocalFile(ctx: Context, raw: String): File {
        if (raw.isBlank()) return File("")
        val direct = File(raw)
        if (direct.exists()) return direct
        val noScheme = raw.removePrefix("file://")
        if (noScheme.startsWith("Download/")) {
            @Suppress("DEPRECATION")
            val base = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
            val f = File(base, noScheme.removePrefix("Download/"))
            if (f.exists()) return f
        }
        if (noScheme.startsWith("/storage/emulated/0/Download/")) {
            @Suppress("DEPRECATION")
            val base = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
            val f = File(base, noScheme.removePrefix("/storage/emulated/0/Download/"))
            if (f.exists()) return f
        }
        return if (noScheme != raw) File(noScheme) else direct
    }

    fun containerFromName(name: String, path: String = ""): String {
        var e = extOf(name)
        if (e.isEmpty()) e = extOf(path)
        return when (e) {
            "wav" -> "wav"
            "flac" -> "flac"
            "mp3" -> "mp3"
            "m4a" -> "m4a"
            "aac" -> "aac"
            "ogg", "opus", "oga" -> "ogg"
            "pcm", "raw" -> "pcm"
            else -> if (e in VIDEO_EXTS) "video" else "video"
        }
    }

    fun formatLabel(name: String, path: String = ""): String {
        var e = extOf(name)
        if (e.isEmpty()) e = extOf(path)
        return when (e) {
            "wav" -> "WAV"
            "flac" -> "FLAC"
            "mp3" -> "MP3"
            "m4a" -> "M4A (AAC)"
            "aac" -> "AAC (ADTS)"
            "ogg", "opus", "oga" -> "OGG (Opus)"
            "pcm", "raw" -> "RAW PCM"
            "mp4", "m4v" -> "MP4 视频（取音轨）"
            "mov" -> "MOV 视频（取音轨）"
            "mkv" -> "MKV 视频（取音轨）"
            "webm" -> "WebM 视频（取音轨）"
            "3gp" -> "3GP 视频（取音轨）"
            "avi" -> "AVI 视频（取音轨）"
            else -> if (e.isNotEmpty()) e.uppercase(Locale.US) else "音频文件"
        }
    }

    fun isVideoName(name: String, path: String = ""): Boolean {
        var e = extOf(name)
        if (e.isEmpty()) e = extOf(path)
        return e in VIDEO_EXTS || e in setOf("mp4", "m4v", "mov", "mkv", "webm", "3gp", "3g2", "avi", "ts", "flv", "wmv")
    }

    fun openSource(ctx: Context, input: LabInput, tmpDir: File): OpenedPcmSource {
        val rawPath = input.path
        val isUri = rawPath.startsWith("content://")
        val file: File? = if (isUri) null else resolveLocalFile(ctx, rawPath)
        if (!isUri && (file == null || !file.exists())) throw IllegalStateException("找不到音频文件：${input.name}")
        val container = input.container.ifBlank { containerFromName(input.name, rawPath) }.lowercase(Locale.US)
        tmpDir.mkdirs()
        val uriArg = if (isUri) rawPath else ""
        return when (container) {
            "pcm", "raw" -> {
                if (input.sampleRate <= 0) throw IllegalStateException("RAW PCM 需要提供原始采样率、位深与声道数")
                SourceOpener.open(
                    ctx, uriArg, file, "pcm",
                    input.sampleRate,
                    input.channels.coerceAtLeast(1),
                    if (input.bitDepth > 0) input.bitDepth else 16,
                    tmpDir,
                )
            }
            "wav" -> SourceOpener.open(ctx, uriArg, file, "wav", 0, 0, 0, tmpDir)
            else -> SourceOpener.open(ctx, uriArg, file, "video", 0, 0, 0, tmpDir)
        }
    }

    // -----------------------------------------------------------------------
    // Conversion
    // -----------------------------------------------------------------------

    internal fun targetExt(container: String): String = if (container == "pcm") "pcm" else container
    internal fun targetMime(container: String): String = when (container) {
        "wav" -> "audio/wav"
        "flac" -> "audio/flac"
        "m4a" -> "audio/mp4"
        "aac" -> "audio/aac"
        "mp3" -> "audio/mpeg"
        "ogg" -> "audio/ogg"
        else -> "application/octet-stream"
    }

    internal fun writerFor(file: File, container: String, rate: Int, channels: Int, bits: Int, bitrate: Int): BaseTrackFileWriter {
        return when (container) {
            "wav" -> WavFileWriter(file, rate, channels, AudioMath.encodingForBitDepth(bits))
            "pcm" -> RawPcmFileWriter(file, rate, channels, AudioMath.encodingForBitDepth(bits))
            "flac" -> FlacTrackFileWriter(file, rate, channels)
            "m4a" -> AacM4aFileWriter(file, rate, channels, bitrate)
            "aac" -> AacAdtsFileWriter(file, rate, channels, bitrate)
            "mp3" -> Mp3FileWriter(file, rate, channels, bitrate)
            "ogg" -> OpusOggFileWriter(file, 48000, channels, bitrate)
            else -> throw IllegalStateException("未知输出格式：$container")
        }
    }

    internal fun validateTarget(container: String, rate: Int, bits: Int, bitrate: Int) {
        if (container !in listOf("wav", "flac", "pcm", "m4a", "aac", "mp3", "ogg")) throw IllegalStateException("不支持的输出格式：$container")
        if (rate < 8000 || rate > 192000) throw IllegalStateException("采样率超出范围（8–192 kHz）")
        if (container == "ogg" && rate != 48000) throw IllegalStateException("Opus (.ogg) 固定以 48 kHz 采样")
        if (container == "wav" && bits !in listOf(16, 24)) throw IllegalStateException("WAV 仅支持 16 / 24-bit")
        if (container == "flac" && bits != 16) throw IllegalStateException("FLAC 仅支持 16-bit")
        if (container in listOf("m4a", "aac", "mp3", "ogg") && bits != 16) throw IllegalStateException("有损格式固定 16-bit 编码")
        if (container == "pcm" && bits !in listOf(16, 24, 32)) throw IllegalStateException("RAW 仅支持 16 / 24 / 32-bit")
        if (container == "mp3" && rate !in listOf(8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000)) throw IllegalStateException("MP3 采样率需为 8–48 kHz 的 MPEG 标准档")
        if (container == "aac" && rate !in listOf(8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000, 64000, 88200, 96000)) throw IllegalStateException("AAC 采样率不受支持")
        if (container in listOf("mp3", "m4a", "aac") && bitrate !in 8..320) throw IllegalStateException("码率范围 8–320 kbps")
        if (container == "ogg" && bitrate !in 24..256) throw IllegalStateException("Opus 码率范围 24–256 kbps")
    }

    internal fun saveToDownloads(ctx: Context, relativeDir: String, name: String, mime: String, src: File): Pair<String, Uri?> {
        val resolver = ctx.contentResolver
        if (Build.VERSION.SDK_INT >= 29) {
            val relPath = "${Environment.DIRECTORY_DOWNLOADS}/$relativeDir"
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.MIME_TYPE, mime)
                put(MediaStore.Downloads.RELATIVE_PATH, relPath)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri: Uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("无法在手机「下载」目录创建文件")
            var total = 0L
            try {
                val out = resolver.openOutputStream(uri) ?: throw IllegalStateException("无法写入手机「下载」目录")
                out.use { os -> FileInputStream(src).use { input -> total = input.copyTo(os) } }
                resolver.update(uri, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null)
                return "Download/$relativeDir/$name" to uri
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

    private fun saveTextToDownloads(ctx: Context, relativeDir: String, name: String, mime: String, text: String): Pair<String, Uri?> {
        val tmp = File(ctx.cacheDir, "lab_meta_${UUID.randomUUID()}.txt")
        tmp.writeText(text, Charsets.UTF_8)
        return try { saveToDownloads(ctx, relativeDir, name, mime, tmp) } finally { try { tmp.delete() } catch (_: Throwable) { } }
    }

    internal fun sanitize(input: String, fallback: String, maxLen: Int = 48): String {
        var s = input.trim().replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001F]"), "-")
        s = s.replace(Regex("\\s+"), " ").trim('.', ' ')
        if (s.isBlank()) s = fallback
        if (s.length > maxLen) s = s.take(maxLen).trim()
        return s.ifBlank { fallback }
    }

    internal fun uniqueFolder(rootName: String, base: String): String {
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

    private fun sourceBaseName(input: LabInput): String {
        val raw = input.name.ifBlank { File(input.path).name }
        return sanitize(raw.substringBeforeLast('.', raw), "音频", 36)
    }

    /**
     * 视频转音频 / 音频格式转换（批量）。输出到 Download/声镜/转换/<名称>-转换-时间戳/。
     * args: { items:[{name,path,container,sampleRate,channels,bitDepth}], container, sampleRate, bitDepth, bitrateKbps, channels }
     */
    fun convert(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val rawItems = (args["items"] as? List<*>)?.filterIsInstance<Map<*, *>>() ?: emptyList()
        if (rawItems.isEmpty()) throw IllegalStateException("请先导入要转换的文件")
        val container = (args["container"] as? String ?: "wav").lowercase(Locale.US)
        val reqRate = ((args["sampleRate"] as? Number)?.toInt()) ?: 48000
        val reqBits = ((args["bitDepth"] as? Number)?.toInt()) ?: 24
        val reqBitrate = ((args["bitrateKbps"] as? Number)?.toInt()) ?: 128
        val reqChannels = ((args["channels"] as? Number)?.toInt())?.coerceIn(1, 2) ?: 1
        validateTarget(container, reqRate, reqBits, reqBitrate)
        val targetRate = if (container == "ogg") 48000 else reqRate
        val targetBits = if (container in listOf("flac", "m4a", "aac", "mp3", "ogg")) 16 else reqBits

        val items = rawItems.map { m ->
            LabInput(
                name = m["name"]?.toString() ?: "音频",
                path = m["path"]?.toString() ?: "",
                container = m["container"]?.toString() ?: "",
                sampleRate = (m["sampleRate"] as? Number)?.toInt() ?: 0,
                channels = (m["channels"] as? Number)?.toInt() ?: 0,
                bitDepth = (m["bitDepth"] as? Number)?.toInt() ?: 0,
            )
        }
        val firstBase = sourceBaseName(items.first())
        val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
        val folder = uniqueFolder("转换", "$firstBase-转换-$stamp")
        val relDir = "声镜/转换/$folder"
        val tmpDir = File(ctx.cacheDir, "lab_convert").apply { mkdirs() }
        val outputs = ArrayList<Map<String, Any?>>()
        val errors = ArrayList<String>()

        items.forEachIndexed { index, input ->
            val tmpOut = File(tmpDir, "conv_${index}_${UUID.randomUUID()}.${targetExt(container)}")
            var adapter: PcmAdapter? = null
            var writer: BaseTrackFileWriter? = null
            try {
                val opened = openSource(ctx, input, tmpDir)
                adapter = PcmAdapter(opened, targetRate, reqChannels)
                writer = writerFor(tmpOut, container, targetRate, reqChannels, targetBits, reqBitrate)
                while (true) {
                    val block = adapter.read(2048) ?: break
                    val frames = block.size / reqChannels
                    if (frames <= 0) break
                    val bytes = PcmPacker.pack(block, frames, reqChannels, targetBits, targetBits == 32 && container == "pcm")
                    writer.writePcm(bytes, 0, bytes.size)
                }
                writer.finish()
                writer = null
                adapter.close()
                adapter = null
                val base = sourceBaseName(input)
                val kbpsPart = if (container in listOf("m4a", "aac", "mp3", "ogg")) "_${reqBitrate}kbps" else ""
                val outName = "${index + 1}.${base}_${container.uppercase(Locale.US)}_${targetRate / 1000.0}kHz_${targetBits}bit${kbpsPart}.${targetExt(container)}"
                // 去掉采样率里 .0 的冗余
                val cleanName = outName.replace(".0kHz", "kHz")
                val saved = saveToDownloads(ctx, relDir, cleanName, targetMime(container), tmpOut)
                outputs.add(mapOf(
                    "name" to cleanName,
                    "sourceName" to input.name,
                    "path" to saved.first,
                    "bytes" to tmpOut.length(),
                ))
            } catch (t: Throwable) {
                errors.add("${input.name}：${t.message ?: "转换失败"}")
            } finally {
                try { writer?.finish() } catch (_: Throwable) { }
                try { adapter?.close() } catch (_: Throwable) { }
                try { tmpOut.delete() } catch (_: Throwable) { }
            }
        }
        if (outputs.isEmpty()) {
            throw IllegalStateException(errors.firstOrNull() ?: "转换失败，未能生成输出文件")
        }
        val meta = StringBuilder()
        meta.append("{\n  \"app\": \"声镜\",\n  \"type\": \"convert\",\n  \"createdAt\": \"${SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(Date())}\",\n")
        meta.append("  \"container\": \"$container\",\n  \"sampleRate\": $targetRate,\n  \"bitDepth\": $targetBits,\n  \"bitrateKbps\": $reqBitrate,\n  \"channels\": $reqChannels,\n")
        meta.append("  \"files\": [\n")
        outputs.forEachIndexed { i, o ->
            meta.append("    {\"name\": \"${o["name"]}\", \"source\": \"${o["sourceName"]}\", \"path\": \"${o["path"]}\", \"bytes\": ${o["bytes"]}}")
            meta.append(if (i < outputs.size - 1) ",\n" else "\n")
        }
        meta.append("  ]\n}\n")
        saveTextToDownloads(ctx, relDir, "convert.json", "application/json", meta.toString())

        return mapOf(
            "ok" to true,
            "folder" to "Download/$relDir",
            "count" to outputs.size,
            "files" to outputs,
            "errors" to errors,
            "container" to container,
            "sampleRate" to targetRate,
            "bitDepth" to targetBits,
            "bitrateKbps" to reqBitrate,
            "channels" to reqChannels,
        )
    }

    // -----------------------------------------------------------------------
    // Analysis helper data structures
    // -----------------------------------------------------------------------

    internal class FloatList(cap: Int = 1024) {
        var arr = FloatArray(cap)
        var size = 0
        fun add(v: Float) {
            if (size == arr.size) arr = arr.copyOf(arr.size * 2)
            arr[size++] = v
        }
        operator fun get(i: Int): Float = arr[i]
        operator fun set(i: Int, v: Float) { arr[i] = v }
        fun toArray(): FloatArray = arr.copyOf(size)
        fun isEmpty(): Boolean = size == 0
    }

    internal class DoubleList(cap: Int = 1024) {
        var arr = DoubleArray(cap)
        var size = 0
        fun add(v: Double) {
            if (size == arr.size) arr = arr.copyOf(arr.size * 2)
            arr[size++] = v
        }
        operator fun get(i: Int): Double = arr[i]
        fun toArray(): DoubleArray = arr.copyOf(size)
    }

    internal object LabFft {
        fun fft(re: DoubleArray, im: DoubleArray, inverse: Boolean = false) {
            val n = re.size
            var j = 0
            for (i in 1 until n) {
                var bit = n shr 1
                while (j and bit != 0) {
                    j = j xor bit
                    bit = bit shr 1
                }
                j = j xor bit
                if (i < j) {
                    val tr = re[i]; re[i] = re[j]; re[j] = tr
                    val ti = im[i]; im[i] = im[j]; im[j] = ti
                }
            }
            var len = 2
            while (len <= n) {
                val ang = (if (inverse) 2.0 else -2.0) * PI / len
                val wLenR = cos(ang)
                val wLenI = sin(ang)
                var i = 0
                while (i < n) {
                    var wR = 1.0
                    var wI = 0.0
                    val half = len / 2
                    for (k in 0 until half) {
                        val uR = re[i + k]
                        val uI = im[i + k]
                        val vR = re[i + k + half] * wR - im[i + k + half] * wI
                        val vI = re[i + k + half] * wI + im[i + k + half] * wR
                        re[i + k] = uR + vR
                        im[i + k] = uI + vI
                        re[i + k + half] = uR - vR
                        im[i + k + half] = uI - vI
                        val nextR = wR * wLenR - wI * wLenI
                        wI = wR * wLenI + wI * wLenR
                        wR = nextR
                    }
                    i += len
                }
                len = len shl 1
            }
            if (inverse) {
                for (i in 0 until n) {
                    re[i] /= n
                    im[i] /= n
                }
            }
        }
    }

    internal class Biquad(private val b0: Double, private val b1: Double, private val b2: Double, private val a1: Double, private val a2: Double) {
        private var z1 = 0.0
        private var z2 = 0.0
        fun process(x: Double): Double {
            val y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
        companion object {
            fun highpass(fs: Int, f0: Double, q: Double): Biquad {
                val w0 = 2.0 * PI * f0 / fs
                val cw = cos(w0)
                val alpha = sin(w0) / (2.0 * q)
                val a0 = 1.0 + alpha
                return Biquad((1 + cw) / 2 / a0, -(1 + cw) / a0, (1 + cw) / 2 / a0, -2 * cw / a0, (1 - alpha) / a0)
            }
            fun highShelf(fs: Int, f0: Double, gainDb: Double, s: Double = 0.7): Biquad {
                val a = 10.0.pow(gainDb / 40.0)
                val w0 = 2.0 * PI * f0 / fs
                val cw = cos(w0)
                val sw = sin(w0)
                val alpha = sw / 2.0 * sqrt((a + 1.0 / a) * (1.0 / s - 1.0) + 2.0)
                val beta = 2.0 * sqrt(a) * alpha
                val a0 = (a + 1) - (a - 1) * cw + beta
                val b0 = a * ((a + 1) + (a - 1) * cw + beta)
                val b1 = -2 * a * ((a - 1) + (a + 1) * cw)
                val b2 = a * ((a + 1) + (a - 1) * cw - beta)
                val a1 = 2 * ((a - 1) - (a + 1) * cw)
                val a2 = (a + 1) - (a - 1) * cw - beta
                return Biquad(b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0)
            }
        }
    }

    internal fun medianOf(list: FloatArray): Double {
        if (list.isEmpty()) return Double.NaN
        val s = list.copyOf()
        s.sort()
        val n = s.size
        return if (n % 2 == 1) s[n / 2].toDouble() else (s[n / 2 - 1].toDouble() + s[n / 2].toDouble()) / 2.0
    }

    internal fun percentileOf(sorted: FloatArray, p: Double): Double {
        if (sorted.isEmpty()) return Double.NaN
        val idx = ((sorted.size - 1) * (p / 100.0)).coerceIn(0.0, (sorted.size - 1).toDouble())
        val lo = floor(idx).toInt()
        val hi = ceil(idx).toInt()
        val f = idx - lo
        return sorted[lo] * (1 - f) + sorted[hi] * f
    }

    private fun db20(x: Double): Double = if (x <= 1e-12) -240.0 else 20.0 * log10(x)
    private fun db10(x: Double): Double = if (x <= 1e-18) -180.0 else 10.0 * log10(x)

    internal data class Metric(
        val key: String,
        val group: String,
        val label: String,
        val unit: String,
        val display: String,
        val value: Double?,
        val range: String,
        val note: String,
    ) {
        fun toMap(): Map<String, Any?> = mapOf(
            "key" to key, "group" to group, "label" to label, "unit" to unit,
            "display" to display, "value" to value, "range" to range, "note" to note,
        )
    }

    private fun fmt(v: Double, digits: Int): String {
        if (v.isNaN() || v.isInfinite()) return "—"
        return String.format(Locale.US, "%.${digits.coerceAtLeast(0)}f", v)
    }

    internal class MetricBuilder {
        val items = ArrayList<Metric>()
        fun add(key: String, group: String, label: String, unit: String, value: Double?, digits: Int, range: String, note: String) {
            val display = if (value == null || value.isNaN() || value.isInfinite()) "—" else {
                val num = fmt(value, digits)
                if (unit.isBlank()) num else "$num $unit"
            }
            items.add(Metric(key, group, label, unit, display, value?.takeIf { !it.isNaN() && !it.isInfinite() }, range, note))
        }
        fun addText(key: String, group: String, label: String, display: String, range: String, note: String) {
            items.add(Metric(key, group, label, "", display, null, range, note))
        }
    }
}
