package com.chenglu.recorder

import android.content.Context
import android.media.MediaPlayer
import android.net.Uri
import android.os.Environment
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.text.SimpleDateFormat
import java.util.ArrayDeque
import java.util.Date
import java.util.Locale
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import java.util.zip.ZipEntry
import java.util.zip.ZipException
import java.util.zip.ZipFile
import java.util.zip.ZipOutputStream
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.ln
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * 声屿专业音频处理引擎（单轨 + 多轨）。
 * - 工作 PCM 为 16-bit ShortArray；工程与工作 WAV 自动保存到应用专属外部目录（无需存储权限）。
 * - 所有编辑为离线处理，支持撤销/重做、自动保存、混音/分轨/多声道导出。
 * - 导出文件通过 AudioLab.saveToDownloads 写入手机「下载/声镜/导出」。
 */
object StudioEngine {

    private const val MAX_UNDO_DEPTH = 6
    private const val MAX_UNDO_BYTES = 160_000_000L
    private const val STAMP_FMT = "yyyyMMdd_HHmmss"

    /** 多轨 clip：引用源 PCM 的 [srcStart,srcEnd)，在时间线上从 timelineStartSec 开始播放。 */
    class StudioClip(
        var id: String,
        var srcStart: Int,
        var srcEnd: Int,
        var timelineStartSec: Double,
        var gainDb: Double = 0.0,
        var fadeInSec: Double = 0.0,
        var fadeOutSec: Double = 0.0,
    ) {
        fun srcFrames(): Int = max(0, srcEnd - srcStart)
        fun durationSec(rate: Int): Double = if (rate <= 0) 0.0 else srcFrames().toDouble() / rate
        fun copy(): StudioClip = StudioClip(id, srcStart, srcEnd, timelineStartSec, gainDb, fadeInSec, fadeOutSec)
    }

    class StudioTrack(
        var id: String,
        var name: String,
        var pcm: ShortArray,
        var channels: Int,
        var offsetSec: Double = 0.0,
        var gainDb: Double = 0.0,
        var pan: Double = 0.0,
        var mute: Boolean = false,
        var solo: Boolean = false,
        var sourceName: String = "",
        var clips: MutableList<StudioClip> = ArrayList(),
        /** 非破坏实时音轨效果链（与单轨机架同一套 StudioDsp.applyChain），参与试听、混音与导出。 */
        var chain: Map<String, Any?> = emptyMap(),
        /** 分组总线 id：空 = 直接进主输出；否则汇入 project.buses 中对应总线再并入主输出。 */
        var busId: String = "",
        /** 侧链压缩触发源音轨 id（空 = 关闭）。 */
        var scSourceId: String = "",
        /** 侧链压缩量（dB，越大压得越深）：> 0 且 scSourceId 有效时生效。 */
        var scAmountDb: Double = 0.0,
        /** 音量自动化断点：[timeSec, gainDb]，按时间升序，线性插值。 */
        var autoVol: MutableList<DoubleArray> = ArrayList(),
        /** 空间定位开关：开启后按「方位角 + 距离」把本轨当作一个点声源定位（等功率声像 + 距离衰减 + 空气吸收低通），替代 pan 平衡声像。 */
        var spaceOn: Boolean = false,
        /** 方位角（度）：-180 正后 · -90 正左 · 0 正前 · +90 正右 · +180 正后（正角度为右侧）。 */
        var azimuth: Double = 0.0,
        /** 距离（0 = 贴近听者，1 = 最远）：控制距离衰减与空气吸收。 */
        var distance: Double = 0.0,
    ) {
        fun frames(): Int = StudioDsp.framesOf(pcm, channels)
        fun durationSec(rate: Int): Double = if (rate <= 0) 0.0 else frames().toDouble() / rate
        fun ensureClips(rate: Int) {
            // 空音轨没有 PCM，也没有片段；不要为它伪造一个空 clip
            if (clips.isEmpty() && frames() > 0) {
                clips.add(StudioClip(UUID.randomUUID().toString(), 0, frames(), offsetSec))
            }
        }
        fun timelineEndSec(rate: Int): Double {
            ensureClips(rate)
            var mx = 0.0
            for (c in clips) {
                val e = c.timelineStartSec + c.durationSec(rate)
                if (e > mx) mx = e
            }
            return mx
        }
    }

    data class TrackSnapshot(
        val id: String, val name: String, val pcm: ShortArray, val channels: Int,
        val offsetSec: Double, val gainDb: Double, val pan: Double, val mute: Boolean, val solo: Boolean, val sourceName: String,
        val clips: List<StudioClip>, val chain: Map<String, Any?> = emptyMap(),
        val busId: String = "", val scSourceId: String = "", val scAmountDb: Double = 0.0,
        val autoVol: List<DoubleArray> = emptyList(),
        val spaceOn: Boolean = false, val azimuth: Double = 0.0, val distance: Double = 0.0,
    )

    data class UndoSnapshot(
        val tracks: List<TrackSnapshot>,
        val markers: List<Double>,
        val buses: List<StudioBus> = emptyList(),
    ) {
        fun bytes(): Long = tracks.sumOf { it.pcm.size.toLong() * 2L }
    }

    /** 分组总线（多轨混音的中间汇流条）：成员音轨先汇入总线，再按总线增益并入主输出。 */
    class StudioBus(
        var id: String,
        var name: String,
        var gainDb: Double = 0.0,
        var mute: Boolean = false,
    )

    class StudioProject(
        var id: String,
        var name: String,
        var kind: String, // single | multi
        var rate: Int,
        var channels: Int,
        var tracks: MutableList<StudioTrack>,
        var folder: String,
        var dir: File,
        var createdAt: String,
        var updatedAt: String,
        var markers: MutableList<Double> = ArrayList(),
        var originMultiId: String? = null,
        var originTrackId: String? = null,
        var originMultiFolder: String? = null,
        val undo: ArrayDeque<UndoSnapshot> = ArrayDeque(),
        val redo: ArrayDeque<UndoSnapshot> = ArrayDeque(),
        var revision: Int = 0,
        var buses: MutableList<StudioBus> = ArrayList(),
    )

    private val projects = HashMap<String, StudioProject>()
    private val lock = Any()

    private var previewPlayer: MediaPlayer? = null
    private var previewProjectId: String? = null
    private var previewStartSec: Double = 0.0
    private var previewEndSec: Double = 0.0
    private var previewCompleted: Boolean = false

    // -----------------------------------------------------------------------
    // 基础工具
    // -----------------------------------------------------------------------
    private fun nowStr(): String = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(Date())
    private fun stamp(): String = SimpleDateFormat(STAMP_FMT, Locale.US).format(Date())

    private fun studioRoot(ctx: Context): File {
        val base = ctx.getExternalFilesDir(null) ?: ctx.filesDir
        val r = File(base, "声屿工程")
        if (!r.exists()) r.mkdirs()
        return r
    }

    private fun kindDirName(kind: String): String = if (kind == "multi") "多轨" else "单轨"

    private fun uniqueDir(parent: File, base: String): File {
        var candidate = base
        var n = 2
        while (File(parent, candidate).exists()) {
            candidate = "$base-$n"
            n++
        }
        val d = File(parent, candidate)
        d.mkdirs()
        return d
    }

    private fun projectOf(id: String): StudioProject = projects[id] ?: throw IllegalStateException("工程未打开或已关闭，请从最近工程重新打开")

    private fun trackOf(p: StudioProject, trackId: String?): StudioTrack {
        if (trackId.isNullOrBlank()) {
            return p.tracks.firstOrNull() ?: throw IllegalStateException("工程中没有音轨")
        }
        return p.tracks.firstOrNull { it.id == trackId } ?: throw IllegalStateException("找不到指定音轨")
    }

    private fun sanitizeName(raw: String, fallback: String): String {
        val s = AudioLab.sanitize(raw, fallback, 32)
        return s.ifBlank { fallback }
    }

    // -----------------------------------------------------------------------
    // WAV 16-bit 读写（工作文件与预览用）
    // -----------------------------------------------------------------------
    private fun writeWav16(file: File, pcm: ShortArray, rate: Int, channels: Int) {
        val dataBytes = pcm.size.toLong() * 2L
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
        header.put("RIFF".toByteArray(Charsets.US_ASCII))
        header.putInt((36 + dataBytes).toInt())
        header.put("WAVE".toByteArray(Charsets.US_ASCII))
        header.put("fmt ".toByteArray(Charsets.US_ASCII))
        header.putInt(16)
        header.putShort(1.toShort())
        header.putShort(channels.toShort())
        header.putInt(rate)
        header.putInt(rate * channels * 2)
        header.putShort((channels * 2).toShort())
        header.putShort(16)
        header.put("data".toByteArray(Charsets.US_ASCII))
        header.putInt(dataBytes.toInt())
        BufferedOutputStream(FileOutputStream(file)).use { bos ->
            bos.write(header.array())
            val chunkFrames = 8192 / max(1, channels)
            val chunkBytes = ByteArray(chunkFrames * channels * 2)
            var pos = 0
            val total = pcm.size
            while (pos < total) {
                val cnt = min(total - pos, chunkFrames * channels)
                val bb = ByteBuffer.wrap(chunkBytes, 0, cnt * 2).order(ByteOrder.LITTLE_ENDIAN)
                for (i in 0 until cnt) bb.putShort(pcm[pos + i])
                bos.write(chunkBytes, 0, cnt * 2)
                pos += cnt
            }
        }
    }

    private fun readWav16(file: File): ShortArray {
        if (!file.exists()) throw IllegalStateException("工程工作文件丢失：${file.name}")
        val bytes = file.readBytes()
        if (bytes.size < 44) throw IllegalStateException("工程工作文件损坏：${file.name}")
        val bb = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        if (String(bytes, 0, 4, Charsets.US_ASCII) != "RIFF" || String(bytes, 8, 4, Charsets.US_ASCII) != "WAVE") {
            throw IllegalStateException("工程工作文件格式异常：${file.name}")
        }
        var pos = 12
        var dataOffset = -1
        var dataLen = 0
        var bits = 16
        while (pos + 8 <= bytes.size) {
            val id = String(bytes, pos, 4, Charsets.US_ASCII)
            val len = bb.getInt(pos + 4)
            if (id == "fmt ") {
                bits = bb.getShort(pos + 8 + 14).toInt() and 0xFFFF
            } else if (id == "data") {
                dataOffset = pos + 8
                dataLen = min(len, bytes.size - dataOffset)
                break
            }
            pos += 8 + len + (len and 1)
        }
        if (dataOffset < 0) throw IllegalStateException("工程工作文件缺少音频数据：${file.name}")
        if (bits != 16) throw IllegalStateException("工程工作文件位深异常（$bits bit）")
        val count = dataLen / 2
        val out = ShortArray(count)
        val db = ByteBuffer.wrap(bytes, dataOffset, dataLen).order(ByteOrder.LITTLE_ENDIAN)
        db.asShortBuffer().get(out)
        return out
    }

    // -----------------------------------------------------------------------
    // 解码导入文件为工作 PCM
    // -----------------------------------------------------------------------
    private class ShortBuf(cap: Int = 65536) {
        var arr = ShortArray(cap)
        var size = 0
        fun add(v: Short) {
            if (size == arr.size) arr = arr.copyOf(arr.size * 2)
            arr[size++] = v
        }
        fun toArray(): ShortArray = arr.copyOf(size)
    }

    private class Decoded(val pcm: ShortArray, val rate: Int, val channels: Int, val sourceRate: Int, val sourceChannels: Int)

    private fun parseInput(m: Map<*, *>): LabInput = LabInput(
        name = m["name"]?.toString() ?: "音频",
        path = m["path"]?.toString() ?: "",
        container = m["container"]?.toString() ?: "",
        sampleRate = (m["sampleRate"] as? Number)?.toInt() ?: 0,
        channels = (m["channels"] as? Number)?.toInt() ?: 0,
        bitDepth = (m["bitDepth"] as? Number)?.toInt() ?: 0,
    )

    private fun decodeInput(ctx: Context, input: LabInput, targetRate: Int, targetChannels: Int): Decoded {
        if (input.path.isBlank()) throw IllegalStateException("音频文件路径为空：${input.name}")
        val tmpDir = File(ctx.cacheDir, "studio_decode").apply { mkdirs() }
        val opened = AudioLab.openSource(ctx, input, tmpDir)
        try {
            val srcRate = opened.source.sampleRate
            val srcCh = opened.source.channels
            val rate = targetRate.coerceIn(8000, 192000)
            val ch = targetChannels.coerceIn(1, 2)
            val adapter = PcmAdapter(opened, rate, ch)
            val buf = ShortBuf()
            try {
                while (true) {
                    val block = adapter.read(4096) ?: break
                    if (block.isEmpty()) break
                    for (v in block) {
                        val c = if (v.isNaN()) 0f else v.coerceIn(-1f, 1f)
                        buf.add((c * 32767f).roundToInt().coerceIn(-32768, 32767).toShort())
                    }
                }
            } finally {
                try { adapter.close() } catch (_: Throwable) { }
            }
            val pcm = buf.toArray()
            val frames = pcm.size / ch
            if (frames <= 0) throw IllegalStateException("未能从「${input.name}」解码出音频数据")
            return Decoded(pcm, rate, ch, srcRate, srcCh)
        } finally {
            try { opened.close() } catch (_: Throwable) { }
        }
    }

    // -----------------------------------------------------------------------
    // 波形峰值 / 项目信息
    // -----------------------------------------------------------------------
    private fun peaksOf(pcm: ShortArray, channels: Int, buckets: Int): List<Double> {
        val frames = StudioDsp.framesOf(pcm, channels)
        if (frames <= 0 || buckets <= 0) return emptyList()
        val raw = DoubleArray(buckets)
        var globalPeak = 0.0
        val step = frames.toDouble() / buckets
        for (b in 0 until buckets) {
            val a = (b * step).toInt().coerceIn(0, frames - 1)
            val e = (((b + 1) * step).toInt()).coerceIn(a + 1, frames)
            var mx = 0
            for (f in a until e) {
                for (c in 0 until channels) {
                    val v = abs(pcm[f * channels + c].toInt())
                    if (v > mx) mx = v
                }
            }
            raw[b] = mx / 32768.0
            if (raw[b] > globalPeak) globalPeak = raw[b]
        }
        val norm = if (globalPeak > 1e-9) globalPeak else 1.0
        return List(buckets) { (raw[it] / norm).coerceIn(0.0, 1.0) }
    }

    private fun totalDurationSec(p: StudioProject): Double {
        if (p.kind != "multi") return p.tracks.firstOrNull()?.durationSec(p.rate) ?: 0.0
        var mx = 0.0
        for (t in p.tracks) {
            t.ensureClips(p.rate)
            val end = t.timelineEndSec(p.rate)
            if (end > mx) mx = end
        }
        return mx
    }

    private fun clipPeaks(pcm: ShortArray, channels: Int, srcStart: Int, srcEnd: Int, buckets: Int, den: Double = 1.0): List<Double> {
        val total = StudioDsp.framesOf(pcm, channels)
        val a = srcStart.coerceIn(0, total)
        val b = srcEnd.coerceIn(a, total)
        val frames = b - a
        if (frames <= 0 || buckets <= 0) return emptyList()
        val raw = DoubleArray(buckets)
        val step = frames.toDouble() / buckets
        for (i in 0 until buckets) {
            val s = a + (i * step).toInt().coerceIn(0, frames - 1)
            val e = a + ((i + 1) * step).toInt().coerceIn(s - a + 1, frames)
            var mx = 0
            for (f in s until e) for (c in 0 until channels) {
                val v = abs(pcm[f * channels + c].toInt()); if (v > mx) mx = v
            }
            raw[i] = mx / 32768.0
        }
        // 同一音轨的所有片段共享该轨峰值归一化，保证片段拆分/移动/跨轨后波形幅度一致
        val norm = if (den > 1e-9) den else 1.0
        return List(buckets) { (raw[it] / norm).coerceIn(0.0, 1.0) }
    }

    /** 每桶 [min,max] 交替存放，共享音轨峰值归一化；用于真实填充波形绘制。 */
    private fun clipWave(pcm: ShortArray, channels: Int, srcStart: Int, srcEnd: Int, buckets: Int, den: Double): List<Double> {
        val total = StudioDsp.framesOf(pcm, channels)
        val a = srcStart.coerceIn(0, total)
        val b = srcEnd.coerceIn(a, total)
        val frames = b - a
        if (frames <= 0 || buckets <= 0) return emptyList()
        val out = ArrayList<Double>(buckets * 2)
        val norm = if (den > 1e-9) den else 1.0
        val step = frames.toDouble() / buckets
        for (i in 0 until buckets) {
            val s = a + (i * step).toInt().coerceIn(0, frames - 1)
            val e = a + ((i + 1) * step).toInt().coerceIn(s - a + 1, frames)
            var mn = 0
            var mx = 0
            for (f in s until e) for (c in 0 until channels) {
                val v = pcm[f * channels + c].toInt()
                if (v < mn) mn = v
                if (v > mx) mx = v
            }
            out.add((mn / 32768.0 / norm).coerceIn(-1.0, 1.0))
            out.add((mx / 32768.0 / norm).coerceIn(-1.0, 1.0))
        }
        return out
    }

    /**
     * 时间线波形（按片段绝对时间对齐）：返回扁平 [min,max] 数组，桶宽固定为像素无关的 1/160 秒粒度，
     * 保证移动/拆分/缩放后波形仍与源 PCM 的对应时刻严格一致。
     */
    private fun timelineWave(t: StudioTrack, rate: Int, startSec: Double, endSec: Double, buckets: Int): List<Double> {
        val total = StudioDsp.framesOf(t.pcm, t.channels)
        val trackPeak = if (total <= 0) 1.0 else max(1e-9, StudioDsp.peakOf(t.pcm))
        val out = ArrayList<Double>(buckets * 2)
        val span = (endSec - startSec).coerceAtLeast(0.001)
        val stepFrames = span * rate / buckets
        for (b in 0 until buckets) {
            val t0 = startSec + b * span / buckets
            val t1 = startSec + (b + 1) * span / buckets
            var mn = 0.0
            var mx = 0.0
            for (c in t.clips) {
                val cs = c.timelineStartSec
                val ce = cs + c.durationSec(rate)
                if (ce <= t0 || cs >= t1) continue
                val os = max(t0, cs)
                val oe = min(t1, ce)
                val a = (c.srcStart + ((os - cs) * rate).roundToInt()).coerceIn(0, total)
                val bb = (c.srcStart + ((oe - cs) * rate).roundToInt()).coerceIn(a, total)
                val fi0 = max(a, (c.srcStart + ((t0 - cs) * rate).roundToInt()).coerceIn(c.srcStart, c.srcEnd))
                val fi1 = min(bb, (c.srcStart + ((t1 - cs) * rate).roundToInt()).coerceIn(c.srcStart, c.srcEnd))
                var s = fi0
                val e = max(fi0 + 1, fi1)
                while (s < e && s < total) {
                    for (ch in 0 until t.channels) {
                        val v = t.pcm[s * t.channels + ch] / 32768.0 / trackPeak
                        if (v < mn) mn = v
                        if (v > mx) mx = v
                    }
                    s += 1
                }
            }
            out.add(mn.coerceIn(-1.0, 1.0))
            out.add(mx.coerceIn(-1.0, 1.0))
        }
        return out
    }

    private fun trackInfo(t: StudioTrack, p: StudioProject, buckets: Int = 360): Map<String, Any?> {
        t.ensureClips(p.rate)
        val total = t.frames()
        val trackPeak = if (total <= 0) 0.0 else StudioDsp.peakOf(t.pcm)
        val clipBuckets = if (p.kind == "multi") 200 else 240
        return mapOf(
            "id" to t.id,
            "name" to t.name,
            "channels" to t.channels,
            "durationSec" to t.durationSec(p.rate),
            "timelineDurationSec" to t.timelineEndSec(p.rate),
            "offsetSec" to t.offsetSec,
            "gainDb" to t.gainDb,
            "pan" to t.pan,
            "spaceOn" to t.spaceOn,
            "azimuth" to t.azimuth,
            "distance" to t.distance,
            "mute" to t.mute,
            "solo" to t.solo,
            "sourceName" to t.sourceName,
            "fxActive" to t.chain.isNotEmpty(),
            "busId" to t.busId,
            "scSourceId" to t.scSourceId,
            "scAmountDb" to t.scAmountDb,
            "autoVol" to t.autoVol.map { mapOf("t" to it[0], "db" to it[1]) },
            "chain" to deepCopyMap(t.chain),
            "empty" to (total <= 0 && t.clips.isEmpty()),
            "peakDb" to (if (t.pcm.isEmpty()) -120.0 else 20.0 * log10(trackPeak + 1e-12)),
            "peakLinear" to trackPeak,
            "peaks" to peaksOf(t.pcm, t.channels, buckets),
            "wave" to clipWave(t.pcm, t.channels, 0, total, buckets, trackPeak),
            "clips" to t.clips.map { c ->
                mapOf(
                    "id" to c.id,
                    "timelineStartSec" to c.timelineStartSec,
                    "startSec" to c.timelineStartSec,
                    "endSec" to c.timelineStartSec + c.durationSec(p.rate),
                    "srcStartSec" to c.srcStart.toDouble() / p.rate,
                    "srcEndSec" to c.srcEnd.toDouble() / p.rate,
                    "durationSec" to c.durationSec(p.rate),
                    "gainDb" to c.gainDb,
                    "fadeInSec" to c.fadeInSec,
                    "fadeOutSec" to c.fadeOutSec,
                    // 同一音轨共享峰值归一化；wave 为 [min,max] 对，与源 PCM 时间严格对应
                    "peaks" to clipPeaks(t.pcm, t.channels, c.srcStart, c.srcEnd, clipBuckets, trackPeak),
                    "wave" to clipWave(t.pcm, t.channels, c.srcStart, c.srcEnd, clipBuckets, trackPeak),
                    "buckets" to clipBuckets,
                )
            },
        )
    }

    fun projectInfo(p: StudioProject, buckets: Int = 360): Map<String, Any?> = mapOf(
        "ok" to true,
        "id" to p.id,
        "name" to p.name,
        "kind" to p.kind,
        "sampleRate" to p.rate,
        "channels" to p.channels,
        "folder" to p.folder,
        "createdAt" to p.createdAt,
        "updatedAt" to p.updatedAt,
        "revision" to p.revision,
        "durationSec" to totalDurationSec(p),
        "markers" to p.markers.toList(),
        "originMultiId" to p.originMultiId,
        "originTrackId" to p.originTrackId,
        "undoCount" to p.undo.size,
        "redoCount" to p.redo.size,
        "buses" to p.buses.map { mapOf("id" to it.id, "name" to it.name, "gainDb" to it.gainDb, "mute" to it.mute) },
        "tracks" to p.tracks.map { trackInfo(it, p, if (p.kind == "single") 560 else buckets) },
    )

    private fun infoSubsetForList(p: StudioProject): Map<String, Any?> = mapOf(
        "id" to p.id,
        "name" to p.name,
        "kind" to p.kind,
        "folder" to p.folder,
        "sampleRate" to p.rate,
        "durationSec" to totalDurationSec(p),
        "trackCount" to p.tracks.size,
        "updatedAt" to p.updatedAt,
    )

    // -----------------------------------------------------------------------
    // 持久化：project.json + track_N.wav
    // -----------------------------------------------------------------------
    private fun projectJson(p: StudioProject): JSONObject {
        val root = JSONObject()
        root.put("app", "声镜")
        root.put("version", 1)
        root.put("id", p.id)
        root.put("name", p.name)
        root.put("kind", p.kind)
        root.put("sampleRate", p.rate)
        root.put("channels", p.channels)
        root.put("folder", p.folder)
        root.put("createdAt", p.createdAt)
        root.put("updatedAt", p.updatedAt)
        root.put("revision", p.revision)
        root.put("originMultiId", p.originMultiId ?: JSONObject.NULL)
        root.put("originTrackId", p.originTrackId ?: JSONObject.NULL)
        root.put("originMultiFolder", p.originMultiFolder ?: JSONObject.NULL)
        root.put("markers", JSONArray(p.markers))
        val arr = JSONArray()
        p.tracks.forEachIndexed { i, t ->
            val o = JSONObject()
            o.put("id", t.id)
            o.put("name", t.name)
            o.put("file", "track_${i + 1}.wav")
            o.put("channels", t.channels)
            o.put("offsetSec", t.offsetSec)
            o.put("gainDb", t.gainDb)
            o.put("pan", t.pan)
            o.put("spaceOn", t.spaceOn)
            o.put("azimuth", t.azimuth)
            o.put("distance", t.distance)
            o.put("mute", t.mute)
            o.put("solo", t.solo)
            o.put("sourceName", t.sourceName)
            o.put("durationSec", t.durationSec(p.rate))
            if (t.chain.isNotEmpty()) o.put("chain", toJsonValue(t.chain))
            if (t.busId.isNotEmpty()) o.put("busId", t.busId)
            if (t.scSourceId.isNotEmpty()) o.put("scSourceId", t.scSourceId)
            if (t.scAmountDb > 0.0) o.put("scAmountDb", t.scAmountDb)
            if (t.autoVol.isNotEmpty()) {
                val aa = JSONArray()
                for (pt in t.autoVol) {
                    val po = JSONObject()
                    po.put("t", pt[0])
                    po.put("db", pt[1])
                    aa.put(po)
                }
                o.put("autoVol", aa)
            }
            val ca = JSONArray()
            t.ensureClips(p.rate)
            for (c in t.clips) {
                val co = JSONObject()
                co.put("id", c.id)
                co.put("srcStart", c.srcStart)
                co.put("srcEnd", c.srcEnd)
                co.put("timelineStartSec", c.timelineStartSec)
                co.put("gainDb", c.gainDb)
                co.put("fadeInSec", c.fadeInSec)
                co.put("fadeOutSec", c.fadeOutSec)
                ca.put(co)
            }
            o.put("clips", ca)
            arr.put(o)
        }
        root.put("tracks", arr)
        if (p.buses.isNotEmpty()) {
            val ba = JSONArray()
            for (b in p.buses) {
                val bo = JSONObject()
                bo.put("id", b.id)
                bo.put("name", b.name)
                bo.put("gainDb", b.gainDb)
                bo.put("mute", b.mute)
                ba.put(bo)
            }
            root.put("buses", ba)
        }
        return root
    }

    private fun saveProject(p: StudioProject) {
        p.updatedAt = nowStr()
        if (!p.dir.exists()) p.dir.mkdirs()
        p.tracks.forEachIndexed { i, t ->
            writeWav16(File(p.dir, "track_${i + 1}.wav"), t.pcm, p.rate, t.channels)
        }
        val tmp = File(p.dir, "project.json.tmp")
        tmp.writeText(projectJson(p).toString(2), Charsets.UTF_8)
        val dst = File(p.dir, "project.json")
        if (!tmp.renameTo(dst)) {
            dst.writeText(tmp.readText(Charsets.UTF_8), Charsets.UTF_8)
            tmp.delete()
        }
    }

    private fun parseProjectJson(ctx: Context, dir: File, folder: String): StudioProject {
        val f = File(dir, "project.json")
        if (!f.exists()) throw IllegalStateException("工程文件不存在：$folder")
        val root = JSONObject(f.readText(Charsets.UTF_8))
        val id = root.optString("id", UUID.randomUUID().toString())
        val rate = root.optInt("sampleRate", 48000)
        val tracks = ArrayList<StudioTrack>()
        val arr = root.optJSONArray("tracks") ?: JSONArray()
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val file = File(dir, o.optString("file", "track_${i + 1}.wav"))
            val pcm = readWav16(file)
            val offsetSec = o.optDouble("offsetSec", 0.0).takeIf { !it.isNaN() } ?: 0.0
            val clips = ArrayList<StudioClip>()
            val ca = o.optJSONArray("clips")
            if (ca != null) {
                val frames = StudioDsp.framesOf(pcm, o.optInt("channels", 1).coerceIn(1, 2))
                for (k in 0 until ca.length()) {
                    val co = ca.optJSONObject(k) ?: continue
                    val a = co.optInt("srcStart", 0).coerceIn(0, frames)
                    val b = co.optInt("srcEnd", frames).coerceIn(a, frames)
                    if (b > a) {
                        clips.add(StudioClip(
                            id = co.optString("id", UUID.randomUUID().toString()),
                            srcStart = a, srcEnd = b,
                            timelineStartSec = co.optDouble("timelineStartSec", offsetSec).takeIf { !it.isNaN() } ?: offsetSec,
                            gainDb = co.optDouble("gainDb", 0.0).takeIf { !it.isNaN() } ?: 0.0,
                            fadeInSec = co.optDouble("fadeInSec", 0.0).takeIf { !it.isNaN() } ?: 0.0,
                            fadeOutSec = co.optDouble("fadeOutSec", 0.0).takeIf { !it.isNaN() } ?: 0.0,
                        ))
                    }
                }
            }
            tracks.add(
                StudioTrack(
                    id = o.optString("id", UUID.randomUUID().toString()),
                    name = o.optString("name", "音轨 ${i + 1}"),
                    pcm = pcm,
                    channels = o.optInt("channels", 1).coerceIn(1, 2),
                    offsetSec = offsetSec,
                    gainDb = o.optDouble("gainDb", 0.0).takeIf { !it.isNaN() } ?: 0.0,
                    pan = o.optDouble("pan", 0.0).takeIf { !it.isNaN() } ?: 0.0,
                    mute = o.optBoolean("mute", false),
                    solo = o.optBoolean("solo", false),
                    sourceName = o.optString("sourceName", ""),
                    clips = clips,
                    chain = jsonMapToKotlin(o.optJSONObject("chain")),
                    busId = o.optString("busId", ""),
                    scSourceId = o.optString("scSourceId", ""),
                    scAmountDb = o.optDouble("scAmountDb", 0.0).takeIf { !it.isNaN() } ?: 0.0,
                    autoVol = parseAutoVol(o.optJSONArray("autoVol")),
                    spaceOn = o.optBoolean("spaceOn", false),
                    azimuth = o.optDouble("azimuth", 0.0).takeIf { !it.isNaN() } ?: 0.0,
                    distance = o.optDouble("distance", 0.0).takeIf { !it.isNaN() } ?: 0.0,
                ).also { it.ensureClips(rate) }
            )
        }
        val buses = ArrayList<StudioBus>()
        val busArr = root.optJSONArray("buses")
        if (busArr != null) {
            for (i in 0 until busArr.length()) {
                val bo = busArr.optJSONObject(i) ?: continue
                val bid = bo.optString("id", "").ifBlank { continue }
                buses.add(StudioBus(bid, bo.optString("name", "总线 ${buses.size + 1}"), bo.optDouble("gainDb", 0.0).takeIf { !it.isNaN() } ?: 0.0, bo.optBoolean("mute", false)))
            }
        }
        val markers = ArrayList<Double>()
        val ma = root.optJSONArray("markers")
        if (ma != null) for (i in 0 until ma.length()) {
            val v = ma.optDouble(i, 0.0)
            if (!v.isNaN() && v > 0) markers.add(v)
        }
        fun nullable(key: String): String? = if (root.isNull(key)) null else root.optString(key, "").ifBlank { null }
        return StudioProject(
            id = id,
            name = root.optString("name", "未命名工程"),
            kind = root.optString("kind", "single"),
            rate = rate,
            channels = root.optInt("channels", 1).coerceIn(1, 2),
            tracks = tracks,
            folder = folder,
            dir = dir,
            createdAt = root.optString("createdAt", nowStr()),
            updatedAt = root.optString("updatedAt", nowStr()),
            markers = markers,
            originMultiId = nullable("originMultiId"),
            originTrackId = nullable("originTrackId"),
            originMultiFolder = nullable("originMultiFolder"),
            revision = root.optInt("revision", 0),
            buses = buses,
            // undo/redo 不持久化
        )
    }

    /** 解析音量自动化断点：接受 [{t:秒, db:分贝}, …] 或 [[秒, 分贝], …]，按时间升序、去重、限幅。 */
    private fun parseAutoVol(arr: JSONArray?): MutableList<DoubleArray> {
        val out = ArrayList<DoubleArray>()
        if (arr != null) {
            for (i in 0 until arr.length()) {
                val t: Double
                val db: Double
                val o = arr.optJSONObject(i)
                if (o != null) {
                    t = o.optDouble("t", Double.NaN)
                    db = o.optDouble("db", 0.0)
                } else {
                    val sub = arr.optJSONArray(i) ?: continue
                    t = sub.optDouble(0, Double.NaN)
                    db = sub.optDouble(1, 0.0)
                }
                if (t.isNaN() || db.isNaN()) continue
                out.add(doubleArrayOf(t.coerceIn(0.0, 24 * 3600.0), db.coerceIn(-48.0, 24.0)))
            }
        }
        out.sortBy { it[0] }
        // 同一时间点只保留最后一个
        val dedup = ArrayList<DoubleArray>()
        for (pt in out) {
            if (dedup.isNotEmpty() && kotlin.math.abs(dedup.last()[0] - pt[0]) < 1e-4) dedup[dedup.size - 1] = pt
            else dedup.add(pt)
        }
        return dedup
    }

    /** 从 Kotlin List（[{t,db}…] 或 [[t,db]…]）解析自动化断点，规则同 parseAutoVol。 */
    private fun parseAutoVolList(raw: Any?): MutableList<DoubleArray> {
        val out = ArrayList<DoubleArray>()
        val list = raw as? List<*> ?: return out
        for (item in list) {
            var t = Double.NaN
            var db = 0.0
            if (item is Map<*, *>) {
                t = (item["t"] as? Number)?.toDouble() ?: Double.NaN
                db = (item["db"] as? Number)?.toDouble() ?: 0.0
            } else if (item is List<*> && item.isNotEmpty()) {
                t = (item[0] as? Number)?.toDouble() ?: Double.NaN
                db = (item.getOrNull(1) as? Number)?.toDouble() ?: 0.0
            }
            if (t.isNaN() || db.isNaN()) continue
            out.add(doubleArrayOf(t.coerceIn(0.0, 24 * 3600.0), db.coerceIn(-48.0, 24.0)))
        }
        out.sortBy { it[0] }
        val dedup = ArrayList<DoubleArray>()
        for (pt in out) {
            if (dedup.isNotEmpty() && kotlin.math.abs(dedup.last()[0] - pt[0]) < 1e-4) dedup[dedup.size - 1] = pt
            else dedup.add(pt)
        }
        return dedup
    }

    /** 自动化增益（线性乘数）：空断点表返回 1.0；首断点前用首值，末断点后用末值，中间按 dB 线性插值。 */
    private fun autoGainAt(points: List<DoubleArray>, tSec: Double): Double {
        if (points.isEmpty()) return 1.0
        if (tSec <= points[0][0]) return 10.0.pow(points[0][1] / 20.0)
        val last = points[points.size - 1]
        if (tSec >= last[0]) return 10.0.pow(last[1] / 20.0)
        var lo = 0
        var hi = points.size - 1
        while (hi - lo > 1) {
            val mid = (lo + hi) / 2
            if (points[mid][0] <= tSec) lo = mid else hi = mid
        }
        val a = points[lo]
        val b = points[hi]
        val span = b[0] - a[0]
        val f = if (span <= 1e-9) 1.0 else ((tSec - a[0]) / span).coerceIn(0.0, 1.0)
        val db = a[1] + (b[1] - a[1]) * f
        return 10.0.pow(db / 20.0)
    }

    private fun resolveProjectDir(ctx: Context, folder: String): File {
        val root = studioRoot(ctx)
        val clean = folder.replace("\\", "/").trim('/')
        val d = File(root, clean)
        if (!d.exists()) throw IllegalStateException("找不到工程目录：$folder")
        return d
    }

    // -----------------------------------------------------------------------
    // 工程创建 / 打开 / 列表
    // -----------------------------------------------------------------------
    private fun newProject(
        ctx: Context, kind: String, name: String, rate: Int, channels: Int,
        tracks: MutableList<StudioTrack>, originMultiId: String? = null, originTrackId: String? = null,
        originMultiFolder: String? = null,
    ): StudioProject {
        val root = studioRoot(ctx)
        val parent = File(root, "工程/${kindDirName(kind)}").apply { mkdirs() }
        val dir = uniqueDir(parent, "${sanitizeName(name, "工程")}-${stamp()}")
        val folder = "工程/${kindDirName(kind)}/${dir.name}"
        val p = StudioProject(
            id = UUID.randomUUID().toString(),
            name = name,
            kind = kind,
            rate = rate,
            channels = channels,
            tracks = tracks,
            folder = folder,
            dir = dir,
            createdAt = nowStr(),
            updatedAt = nowStr(),
            originMultiId = originMultiId,
            originTrackId = originTrackId,
            originMultiFolder = originMultiFolder,
        )
        projects[p.id] = p
        saveProject(p)
        return p
    }

    private fun singleChannelsFor(ctx: Context, input: LabInput): Pair<Int, Int> {
        // 先用源采样率逻辑；实际解码在 decodeInput 中做，这里通过打开源查询更精确
        val tmpDir = File(ctx.cacheDir, "studio_probe").apply { mkdirs() }
        val opened = AudioLab.openSource(ctx, input, tmpDir)
        try {
            val sr = opened.source.sampleRate
            val sc = opened.source.channels
            val rate = if (sr > 48000) 48000 else sr.coerceAtLeast(8000)
            val ch = if (sc >= 2) 2 else 1
            return Pair(rate, ch)
        } finally {
            try { opened.close() } catch (_: Throwable) { }
        }
    }

    fun createSingle(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val raw = args["file"] as? Map<*, *> ?: throw IllegalStateException("缺少音频文件信息")
        val input = parseInput(raw)
        val baseName = sanitizeName(input.name.substringBeforeLast('.', input.name), "音频")
        val (rate, ch) = singleChannelsFor(ctx, input)
        val dec = decodeInput(ctx, input, rate, ch)
        val track = StudioTrack(
            id = UUID.randomUUID().toString(),
            name = baseName,
            pcm = dec.pcm,
            channels = dec.channels,
            sourceName = input.name,
        )
        val p = newProject(ctx, "single", baseName, dec.rate, dec.channels, mutableListOf(track))
        return projectInfo(p)
    }

    /** 判断双声道 PCM 是否为「真立体声」内容（左右声道存在明显差异）；左右完全相同（单声道复制）则返回 false。 */
    private fun isRealStereoPcm(pcm: ShortArray, ch: Int): Boolean {
        if (ch != 2 || pcm.size < 8) return false
        val frames = pcm.size / 2
        val step = max(1, frames / 200000)
        var i = 0
        var n = 0
        var diffSum = 0.0
        var maxDiff = 0
        while (i < frames) {
            val l = pcm[i * 2].toInt()
            val r = pcm[i * 2 + 1].toInt()
            val d = abs(l - r)
            diffSum += d
            if (d > maxDiff) maxDiff = d
            n++
            i += step
        }
        if (n == 0) return false
        return maxDiff > 160 && (diffSum / n) > 16.0
    }

    /** 立体声自动分轨：把双声道 PCM 拆成左、右两条单声道 PCM（不重采样、不改增益）。 */
    private fun splitStereoPcm(pcm: ShortArray): Pair<ShortArray, ShortArray> {
        val frames = pcm.size / 2
        val left = ShortArray(frames)
        val right = ShortArray(frames)
        for (i in 0 until frames) {
            left[i] = pcm[i * 2]
            right[i] = pcm[i * 2 + 1]
        }
        return left to right
    }

    /** 把一组输入文件解码成多轨音轨：真立体声文件自动拆分为 L / R 两条单声道轨，单声道或左右相同则保留单条轨道。 */
    private fun decodedTracksWithStereoSplit(ctx: Context, rawFiles: List<Map<*, *>>, rate: Int): List<StudioTrack> {
        val out = ArrayList<StudioTrack>()
        for (m in rawFiles) {
            val input = parseInput(m)
            val dec = decodeInput(ctx, input, rate, 2)
            val baseName = sanitizeName(input.name.substringBeforeLast('.', input.name), "音轨")
            if (isRealStereoPcm(dec.pcm, 2)) {
                val (l, r) = splitStereoPcm(dec.pcm)
                out.add(StudioTrack(UUID.randomUUID().toString(), "$baseName · L", l, 1, sourceName = "${input.name}（立体声左声道）"))
                out.add(StudioTrack(UUID.randomUUID().toString(), "$baseName · R", r, 1, sourceName = "${input.name}（立体声右声道）"))
            } else {
                out.add(StudioTrack(UUID.randomUUID().toString(), baseName, dec.pcm, 2, sourceName = input.name))
            }
        }
        return out
    }

    fun createMulti(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val rawFiles = (args["files"] as? List<*>)?.filterIsInstance<Map<*, *>>() ?: emptyList()
        if (rawFiles.isEmpty()) throw IllegalStateException("请先导入至少 1 个音频文件")
        val rate = 48000
        val tracks = ArrayList<StudioTrack>()
        tracks.addAll(decodedTracksWithStereoSplit(ctx, rawFiles, rate))
        val customName = args["name"]?.toString()?.trim().orEmpty()
        val name = if (customName.isNotEmpty()) sanitizeName(customName, "多轨工程") else "多轨 · ${tracks.first().name.substringBefore(" · ")}"
        val p = newProject(ctx, "multi", name, rate, 2, tracks)
        return projectInfo(p)
    }

    fun createSingleFromTrack(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val multi = projectOf(args["multiId"]?.toString() ?: "")
        val track = trackOf(multi, args["trackId"]?.toString())
        val copy = track.pcm.copyOf()
        val singleName = sanitizeName("${multi.name}-${track.name}", "单轨编辑")
        val t = StudioTrack(
            id = UUID.randomUUID().toString(),
            name = track.name,
            pcm = copy,
            channels = track.channels,
            sourceName = track.sourceName,
        )
        // 单轨编辑工作采样率与多轨一致
        val p = newProject(
            ctx, "single", singleName, multi.rate, track.channels, mutableListOf(t),
            originMultiId = multi.id, originTrackId = track.id, originMultiFolder = multi.folder,
        )
        return projectInfo(p)
    }

    fun addTracks(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val p = projectOf(args["id"]?.toString() ?: "")
        if (p.kind != "multi") throw IllegalStateException("只有多轨工程可以添加音轨")
        val rawFiles = (args["files"] as? List<*>)?.filterIsInstance<Map<*, *>>() ?: emptyList()
        if (rawFiles.isEmpty()) throw IllegalStateException("请先选择要添加的音频文件")
        val decoded = decodedTracksWithStereoSplit(ctx, rawFiles, p.rate)
        pushUndo(p)
        p.tracks.addAll(decoded)
        p.revision++
        saveProject(p)
        stopPreview()
        return projectInfo(p)
    }

    /** 读取工程但**不加入**已打开缓存：用于跨工程导入，避免把当前正在编辑的同类型工程挤出缓存。 */
    private fun loadSourceProject(ctx: Context, folder: String): StudioProject {
        if (folder.isBlank()) throw IllegalStateException("缺少来源工程目录")
        val dir = resolveProjectDir(ctx, folder)
        return parseProjectJson(ctx, dir, folder)
    }

    /** 把源 PCM 转成目标采样率的双声道（单声道复制到左右声道）。 */
    private fun toStereoAtRate(pcm: ShortArray, ch: Int, srcRate: Int, dstRate: Int): ShortArray {
        if (ch <= 0 || pcm.isEmpty()) return ShortArray(0)
        val frames = StudioDsp.framesOf(pcm, ch)
        if (frames <= 0) return ShortArray(0)
        val res = if (srcRate == dstRate) pcm else resampleFixedChannels(pcm, ch, srcRate, dstRate)
        val rf = StudioDsp.framesOf(res, ch)
        if (ch == 2) return res.copyOf()
        val out = ShortArray(rf * 2)
        for (i in 0 until rf) {
            val v = res[i]
            out[i * 2] = v
            out[i * 2 + 1] = v
        }
        return out
    }

    /** 查询来源工程里的音轨摘要（不打开工程，不抢占内存缓存）。 */
    fun projectTracks(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val src = loadSourceProject(ctx, args["folder"]?.toString() ?: "")
        val list = ArrayList<Map<String, Any?>>()
        for (t in src.tracks) {
            val frames = t.frames()
            if (frames > 0) t.ensureClips(src.rate)
            list.add(mapOf(
                "id" to t.id,
                "name" to t.name,
                "channels" to t.channels,
                "durationSec" to t.durationSec(src.rate),
                "timelineEndSec" to t.timelineEndSec(src.rate),
                "empty" to (frames <= 0),
            ))
        }
        return mapOf(
            "ok" to true,
            "kind" to src.kind,
            "name" to src.name,
            "folder" to src.folder,
            "sampleRate" to src.rate,
            "trackCount" to list.size,
            "tracks" to list,
        )
    }

    /** 从已有单轨/多轨工程创建新的单轨工程：指定 trackId 取该轨；多轨且 mixdown=true 时渲染整轨混音。 */
    fun createSingleFromProject(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val src = loadSourceProject(ctx, args["folder"]?.toString() ?: "")
        if (src.tracks.isEmpty()) throw IllegalStateException("来源工程中没有音轨")
        val customName = args["name"]?.toString()?.trim().orEmpty()
        val mixdown = args["mixdown"] == true && src.kind == "multi"
        if (mixdown) {
            val pcm = renderMixAtRate(src, 0.0, totalDurationSec(src), 2)
            val name = sanitizeName(customName.ifEmpty { "${src.name} · 混音" }, "单轨工程")
            val t = StudioTrack(
                id = UUID.randomUUID().toString(),
                name = "混音 · ${src.name}",
                pcm = pcm,
                channels = 2,
                sourceName = "${src.name}（混音）",
            )
            val p = newProject(ctx, "single", name, src.rate, 2, mutableListOf(t))
            return projectInfo(p)
        }
        val trackId = args["trackId"]?.toString().orEmpty()
        val track = if (trackId.isNotBlank()) {
            src.tracks.firstOrNull { it.id == trackId } ?: throw IllegalStateException("找不到指定的来源音轨")
        } else src.tracks.first()
        val copy = track.pcm.copyOf()
        val defaultName = if (src.kind == "multi") "${src.name}-${track.name}" else "${src.name} · 导入"
        val name = sanitizeName(customName.ifEmpty { defaultName }, "单轨工程")
        val t = StudioTrack(
            id = UUID.randomUUID().toString(),
            name = track.name,
            pcm = copy,
            channels = track.channels,
            sourceName = track.sourceName.ifBlank { track.name },
        )
        val p = if (src.kind == "multi") {
            newProject(
                ctx, "single", name, src.rate, track.channels, mutableListOf(t),
                originMultiId = src.id, originTrackId = track.id, originMultiFolder = src.folder,
            )
        } else {
            newProject(ctx, "single", name, src.rate, track.channels, mutableListOf(t))
        }
        return projectInfo(p)
    }

    /** 从已有单轨/多轨工程创建新的多轨工程（全部非空音轨转为 48 kHz 双声道独立音轨）。 */
    fun createMultiFromProject(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val src = loadSourceProject(ctx, args["folder"]?.toString() ?: "")
        val trackId = args["trackId"]?.toString().orEmpty()
        val picked = if (trackId.isNotBlank()) {
            listOf(src.tracks.firstOrNull { it.id == trackId } ?: throw IllegalStateException("找不到指定的来源音轨"))
        } else src.tracks
        val usable = picked.filter { it.frames() > 0 }
        if (usable.isEmpty()) throw IllegalStateException("来源工程中没有可导入的音轨")
        val rate = 48000
        val tracks = ArrayList<StudioTrack>()
        for (t in usable) {
            val pcm = toStereoAtRate(t.pcm, t.channels, src.rate, rate)
            tracks.add(StudioTrack(
                id = UUID.randomUUID().toString(),
                name = t.name,
                pcm = pcm,
                channels = 2,
                sourceName = t.sourceName.ifBlank { t.name },
            ))
        }
        val customName = args["name"]?.toString()?.trim().orEmpty()
        val name = sanitizeName(customName.ifEmpty { "${src.name} · 导入" }, "多轨工程")
        val p = newProject(ctx, "multi", name, rate, 2, tracks)
        return projectInfo(p)
    }

    /** 把已有单轨/多轨工程的音轨追加到当前多轨工程（不打开来源工程，不影响当前编辑缓存）。 */
    fun addProjectTracks(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val p = projectOf(args["id"]?.toString() ?: "")
        if (p.kind != "multi") throw IllegalStateException("只有多轨工程可以添加音轨")
        val src = loadSourceProject(ctx, args["folder"]?.toString() ?: "")
        val trackId = args["trackId"]?.toString().orEmpty()
        val selected = if (trackId.isNotBlank()) {
            listOf(src.tracks.firstOrNull { it.id == trackId } ?: throw IllegalStateException("找不到指定的来源音轨"))
        } else src.tracks
        val usable = selected.filter { it.frames() > 0 }
        if (usable.isEmpty()) throw IllegalStateException("来源工程中没有可导入的音轨")
        val added = usable.map { t ->
            StudioTrack(
                id = UUID.randomUUID().toString(),
                name = t.name,
                pcm = toStereoAtRate(t.pcm, t.channels, src.rate, p.rate),
                channels = 2,
                sourceName = t.sourceName.ifBlank { t.name },
            )
        }
        pushUndo(p)
        p.tracks.addAll(added)
        p.revision++
        saveProject(p)
        stopPreview()
        return projectInfo(p)
    }

    fun listProjects(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val kind = args["kind"]?.toString()
        val roots = if (kind == "single" || kind == "multi") listOf(kind) else listOf("single", "multi")
        val out = ArrayList<Map<String, Any?>>()
        for (k in roots) {
            val parent = File(studioRoot(ctx), "工程/${kindDirName(k)}")
            val dirs = parent.listFiles { f -> f.isDirectory } ?: emptyArray()
            for (d in dirs) {
                try {
                    val f = File(d, "project.json")
                    if (!f.exists()) continue
                    val root = JSONObject(f.readText(Charsets.UTF_8))
                    val folder = "工程/${kindDirName(k)}/${d.name}"
                    val cached = projects.values.firstOrNull { it.folder == folder }
                    if (cached != null) {
                        out.add(infoSubsetForList(cached))
                    } else {
                        var dur = 0.0
                        val tracks = root.optJSONArray("tracks") ?: JSONArray()
                        for (i in 0 until tracks.length()) {
                            val o = tracks.optJSONObject(i) ?: continue
                            var end = o.optDouble("offsetSec", 0.0) + o.optDouble("durationSec", 0.0)
                            val ca = o.optJSONArray("clips")
                            if (ca != null && ca.length() > 0) {
                                end = 0.0
                                for (j in 0 until ca.length()) {
                                    val co = ca.optJSONObject(j) ?: continue
                                    val srcEnd = co.optDouble("srcEnd", 0.0)
                                    val srcStart = co.optDouble("srcStart", 0.0)
                                    val sr = root.optInt("sampleRate", 48000).coerceAtLeast(1)
                                    val duration = ((srcEnd - srcStart) / sr)
                                    val e = co.optDouble("timelineStartSec", 0.0) + duration
                                    if (e > end) end = e
                                }
                            }
                            if (end > dur) dur = end
                        }
                        val k = root.optString("kind", k)
                        if (k != "multi") {
                            val o = tracks.optJSONObject(0)
                            dur = o?.optDouble("durationSec", 0.0) ?: 0.0
                        }
                        out.add(mapOf(
                            "id" to root.optString("id", ""),
                            "name" to root.optString("name", "未命名工程"),
                            "kind" to k,
                            "folder" to folder,
                            "sampleRate" to root.optInt("sampleRate", 48000),
                            "durationSec" to dur,
                            "trackCount" to tracks.length(),
                            "updatedAt" to root.optString("updatedAt", ""),
                        ))
                    }
                } catch (_: Throwable) { }
            }
        }
        val sorted = out.sortedByDescending { it["updatedAt"]?.toString() ?: "" }
        return mapOf("ok" to true, "projects" to sorted)
    }

    fun openProject(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val folder = args["folder"]?.toString() ?: throw IllegalStateException("缺少工程目录")
        val cached = projects.values.firstOrNull { it.folder == folder }
        if (cached != null) return projectInfo(cached)
        val dir = resolveProjectDir(ctx, folder)
        val p = parseProjectJson(ctx, dir, folder)
        // 同一 kind 只保留一个已打开工程，控制内存
        val stale = projects.values.filter { it.kind == p.kind && it.folder != folder }.map { it.id }
        for (id in stale) projects.remove(id)
        projects[p.id] = p
        return projectInfo(p)
    }

    fun getProject(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val p = projectOf(args["id"]?.toString() ?: "")
        return projectInfo(p)
    }

    fun closeProject(ctx: Context, args: Map<String, Any?>) {
        val id = args["id"]?.toString() ?: return
        stopPreview()
        if (previewProjectId == id) previewProjectId = null
        projects.remove(id)
    }

    /** 重命名工程（列表/编辑页同步更新；源音频文件不受影响）。 */
    fun renameProject(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val folder = args["folder"]?.toString() ?: throw IllegalStateException("缺少工程目录")
        val newName = sanitizeName(args["name"]?.toString()?.trim() ?: "", "未命名工程").take(40)
        if (newName.isBlank()) throw IllegalStateException("工程名称不能为空")
        val dir = resolveProjectDir(ctx, folder)
        val f = File(dir, "project.json")
        if (!f.exists()) throw IllegalStateException("工程文件不存在")
        val root = JSONObject(f.readText(Charsets.UTF_8))
        root.put("name", newName)
        root.put("updatedAt", nowStr())
        f.writeText(root.toString(2), Charsets.UTF_8)
        projects.values.firstOrNull { it.folder == folder }?.let { cached ->
            cached.name = newName
            cached.updatedAt = root.optString("updatedAt", cached.updatedAt)
        }
        return mapOf("ok" to true, "folder" to folder, "name" to newName, "projects" to listProjects(ctx, args)["projects"])
    }

    /** 删除工程目录与自动保存记录；不会删除录音库源文件。 */
    fun deleteProject(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val folder = args["folder"]?.toString() ?: throw IllegalStateException("缺少工程目录")
        val cached = projects.values.firstOrNull { it.folder == folder }
        if (cached != null) {
            if (previewProjectId == cached.id) stopPreview()
            projects.remove(cached.id)
        }
        val dir = resolveProjectDir(ctx, folder)
        if (!dir.exists() || !dir.isDirectory) throw IllegalStateException("工程目录不存在")
        // 仅允许删除 studioRoot 下的工程目录
        val canonicalRoot = studioRoot(ctx).canonicalFile
        if (!dir.canonicalFile.path.startsWith(canonicalRoot.path)) throw IllegalStateException("非法的工程目录")
        if (!dir.deleteRecursively()) throw IllegalStateException("删除工程失败，请检查文件占用后重试")
        return mapOf("ok" to true, "folder" to folder, "projects" to listProjects(ctx, args)["projects"])
    }

    /**
     * 导入导出的工程 ZIP（单轨 / 多轨 / 编曲自动识别）。
     * - 仅接受包含 project.json 的声镜工程包；拒绝路径穿越；校验音轨文件存在。
     * - 单轨 / 多轨恢复到 studioRoot/工程/<单轨|多轨>/<新目录>，编曲恢复到 filesDir/composer/projects/<新目录>。
     */
    fun importProject(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val uriStr = args["uri"]?.toString()?.trim().orEmpty()
        val pathStr = args["path"]?.toString()?.trim().orEmpty()
        if (uriStr.isEmpty() && pathStr.isEmpty()) throw IllegalStateException("缺少工程文件")
        val tmp = File(ctx.cacheDir, "sj_proj_import_${UUID.randomUUID()}.zip")
        try {
            if (uriStr.isNotEmpty()) {
                val input = ctx.contentResolver.openInputStream(Uri.parse(uriStr))
                    ?: throw IllegalStateException("无法读取所选文件")
                input.use { ins -> tmp.outputStream().use { outs -> ins.copyTo(outs) } }
            } else {
                val src = File(pathStr)
                if (!src.exists() || !src.isFile) throw IllegalStateException("工程文件不存在")
                src.copyTo(tmp, overwrite = true)
            }
            if (tmp.length() <= 0L) throw IllegalStateException("所选文件为空")
            try {
                ZipFile(tmp).use { zf ->
                    val infos = ArrayList<Pair<ZipEntry, String>>()
                    val en = zf.entries()
                    while (en.hasMoreElements()) {
                        val e = en.nextElement()
                        if (e.isDirectory) continue
                        val raw = e.name.replace('\\', '/').trimStart('/')
                        if (raw.isEmpty()) continue
                        val segs = raw.split('/')
                        if (segs.any { it == ".." || it == "." }) throw IllegalStateException("工程包包含非法路径：${e.name}")
                        if (raw.startsWith("__MACOSX/") || raw.endsWith(".DS_Store")) continue
                        infos.add(Pair(e, raw))
                    }
                    val manifests = infos.filter { it.second == "project.json" || it.second.endsWith("/project.json") }
                    if (manifests.isEmpty()) throw IllegalStateException("ZIP 中未找到 project.json，不是声镜工程文件")
                    val manifestPair = manifests.minByOrNull { p -> p.second.count { it == '/' } }!!
                    val manifestText = readZipText(zf, manifestPair.first, 2 * 1024 * 1024)
                    val root = try {
                        JSONObject(manifestText)
                    } catch (_: Throwable) {
                        throw IllegalStateException("project.json 格式无效")
                    }
                    val manifestNorm = manifestPair.second
                    val prefix = manifestNorm.removeSuffix("project.json")
                    val kind = detectImportKind(root)
                    if (kind == "composer") {
                        val rawName = root.optString("name", "未命名编曲").trim().ifBlank { "未命名编曲" }
                        val name = sanitizeName(rawName, "未命名编曲").take(40)
                        val projectsDir = File(ctx.filesDir, "composer/projects").apply { mkdirs() }
                        val id = "imported_${System.currentTimeMillis()}_${UUID.randomUUID().toString().take(4)}"
                        val dest = File(projectsDir, id)
                        dest.mkdirs()
                        try {
                            extractProjectEntries(zf, infos, prefix, manifestNorm, dest)
                            root.put("name", name)
                            writeTextAtomic(File(dest, "project.json"), root.toString(2))
                        } catch (t: Throwable) {
                            try { dest.deleteRecursively() } catch (_: Throwable) {}
                            throw t
                        }
                        return mapOf("ok" to true, "kind" to "composer", "name" to name, "dir" to dest.absolutePath, "id" to id)
                    }
                    val kindOk = if (kind == "multi") "multi" else "single"
                    val rawName = root.optString("name", "未命名工程").trim().ifBlank { "未命名工程" }
                    val name = sanitizeName(rawName, "未命名工程").take(40)
                    val parent = File(studioRoot(ctx), "工程/${kindDirName(kindOk)}").apply { mkdirs() }
                    val dest = uniqueDir(parent, "${sanitizeName(name, "工程")}-${stamp()}")
                    val folder = "工程/${kindDirName(kindOk)}/${dest.name}"
                    try {
                        extractProjectEntries(zf, infos, prefix, manifestNorm, dest)
                        val tracks = root.optJSONArray("tracks") ?: JSONArray()
                        if (tracks.length() == 0) throw IllegalStateException("工程包中没有音轨数据")
                        for (i in 0 until tracks.length()) {
                            val o = tracks.optJSONObject(i) ?: continue
                            val rel = o.optString("file", "track_${i + 1}.wav").replace('\\', '/').trimStart('/')
                            if (rel.isEmpty() || rel.split('/').any { it == ".." }) throw IllegalStateException("工程包包含非法音轨路径")
                            val tf = File(dest, rel)
                            if (!tf.exists() || tf.length() <= 0) throw IllegalStateException("工程包缺少音轨文件：$rel")
                        }
                        root.put("id", UUID.randomUUID().toString())
                        root.put("name", name)
                        root.put("folder", folder)
                        root.put("kind", kindOk)
                        root.put("updatedAt", nowStr())
                        writeTextAtomic(File(dest, "project.json"), root.toString(2))
                    } catch (t: Throwable) {
                        try { dest.deleteRecursively() } catch (_: Throwable) {}
                        throw t
                    }
                    return mapOf(
                        "ok" to true,
                        "kind" to kindOk,
                        "name" to name,
                        "folder" to folder,
                        "trackCount" to tracksCount(root),
                        "updatedAt" to root.optString("updatedAt", nowStr()),
                    )
                }
            } catch (e: ZipException) {
                throw IllegalStateException("所选文件不是有效的 ZIP 工程包")
            }
        } finally {
            try { tmp.delete() } catch (_: Throwable) {}
        }
    }

    private fun tracksCount(root: JSONObject): Int = root.optJSONArray("tracks")?.length() ?: 0

    private fun detectImportKind(root: JSONObject): String {
        val kv = root.optString("kind", "").trim().lowercase(Locale.US)
        if (kv == "single" || kv == "multi") return kv
        val tracks = root.optJSONArray("tracks")
        if (tracks != null) {
            for (i in 0 until tracks.length()) {
                val o = tracks.optJSONObject(i) ?: continue
                if (o.has("notes") || o.has("instrument") || o.has("midi")) return "composer"
                if (o.has("file") || o.has("clips")) return if (kv == "multi") "multi" else "single"
            }
        }
        if (root.has("bpm") || root.has("steps") || root.has("masterGain")) return "composer"
        throw IllegalStateException("无法识别工程类型（既不是声镜单轨/多轨工程，也不是编曲工程）")
    }

    private fun readZipText(zf: ZipFile, entry: ZipEntry, maxBytes: Int): String {
        if (entry.size > maxBytes) throw IllegalStateException("project.json 文件异常过大")
        val out = java.io.ByteArrayOutputStream()
        zf.getInputStream(entry).use { ins ->
            val buf = ByteArray(8192)
            var total = 0
            while (true) {
                val n = ins.read(buf)
                if (n < 0) break
                total += n
                if (total > maxBytes) throw IllegalStateException("project.json 文件异常过大")
                out.write(buf, 0, n)
            }
        }
        return out.toString("UTF-8")
    }

    private fun extractProjectEntries(
        zf: ZipFile,
        infos: List<Pair<ZipEntry, String>>,
        prefix: String,
        manifestNorm: String,
        dest: File,
    ) {
        val destCanonical = dest.canonicalFile
        var totalBytes = 0L
        val maxTotal = 1536L * 1024L * 1024L
        for ((entry, norm) in infos) {
            if (norm == manifestNorm) continue
            if (prefix.isNotEmpty() && !norm.startsWith(prefix)) continue
            val rel = if (prefix.isNotEmpty()) norm.removePrefix(prefix) else norm
            if (rel.isEmpty()) continue
            if (rel.startsWith("tmp/") || rel.endsWith(".tmp")) continue
            val segs = rel.split('/')
            if (segs.any { it.isEmpty() || it == ".." || it == "." }) throw IllegalStateException("工程包包含非法路径")
            val target = File(dest, rel)
            val canon = target.canonicalFile
            if (canon.path != destCanonical.path && !canon.path.startsWith(destCanonical.path + File.separator)) {
                throw IllegalStateException("工程包包含非法路径：$rel")
            }
            target.parentFile?.mkdirs()
            var written = 0L
            zf.getInputStream(entry).use { ins ->
                FileOutputStream(target).use { outs ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        val n = ins.read(buf)
                        if (n < 0) break
                        written += n
                        totalBytes += n
                        if (written > maxTotal || totalBytes > maxTotal) throw IllegalStateException("工程包解压后体积过大")
                        outs.write(buf, 0, n)
                    }
                }
            }
        }
    }

    private fun writeTextAtomic(file: File, text: String) {
        file.parentFile?.mkdirs()
        val tmp = File(file.parentFile, "${file.name}.tmp")
        tmp.writeText(text, Charsets.UTF_8)
        if (!tmp.renameTo(file)) {
            file.writeText(text, Charsets.UTF_8)
            try { tmp.delete() } catch (_: Throwable) {}
        }
    }

    /** 导出整个工程目录为 ZIP（project.json + 各轨道 WAV / 编曲 JSON），保存到下载/声镜/工程导出。 */
    fun exportProject(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val dirArg = args["dir"]?.toString()?.trim().orEmpty()
        val dir: File = if (dirArg.isNotEmpty()) {
            val d = File(dirArg).canonicalFile
            if (!d.exists() || !d.isDirectory) throw IllegalStateException("工程目录不存在")
            val allowed = listOf(
                ctx.filesDir.canonicalFile,
                studioRoot(ctx).canonicalFile,
                ctx.cacheDir.canonicalFile,
            )
            if (allowed.none { d.path == it.path || d.path.startsWith(it.path + File.separator) }) {
                throw IllegalStateException("非法的工程目录")
            }
            d
        } else {
            resolveProjectDir(ctx, args["folder"]?.toString() ?: throw IllegalStateException("缺少工程目录"))
        }
        val manifest = File(dir, "project.json")
        if (!manifest.exists()) throw IllegalStateException("工程文件不存在")
        var rawName = args["name"]?.toString()?.trim().orEmpty()
        if (rawName.isEmpty()) {
            try { rawName = JSONObject(manifest.readText(Charsets.UTF_8)).optString("name", "") } catch (_: Throwable) {}
        }
        if (rawName.isBlank()) rawName = "未命名工程"
        val safeName = sanitizeName(rawName, "工程").take(40)
        val fileName = "$safeName-${stamp()}.zip"
        val tmp = File(ctx.cacheDir, "sj_proj_export_${UUID.randomUUID()}.zip")
        try {
            ZipOutputStream(BufferedOutputStream(FileOutputStream(tmp))).use { zos ->
                dir.walkTopDown().forEach { f ->
                    if (!f.isFile) return@forEach
                    val rel = f.relativeTo(dir).path.replace('\\', '/')
                    if (rel.startsWith("tmp/") || rel.endsWith(".tmp")) return@forEach
                    zos.putNextEntry(ZipEntry("$safeName/$rel"))
                    FileInputStream(f).use { input -> input.copyTo(zos) }
                    zos.closeEntry()
                }
            }
            val saved = AudioLab.saveToDownloads(ctx, "声镜/工程导出", fileName, "application/zip", tmp)
            return mapOf("ok" to true, "path" to saved.first, "name" to fileName, "bytes" to tmp.length())
        } finally {
            try { tmp.delete() } catch (_: Throwable) {}
        }
    }

    private fun medianOf(values: List<Double>): Double {
        if (values.isEmpty()) return 0.0
        val s = values.sorted()
        val m = s.size / 2
        return if (s.size % 2 == 1) s[m] else (s[m - 1] + s[m]) * 0.5
    }

    private fun noteNameOf(midi: Int): String {
        val names = arrayOf("C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B")
        val oct = midi / 12 - 1
        return "${names[((midi % 12) + 12) % 12]}$oct"
    }

private class PitchEv {
        val frames = ArrayList<Int>()
        val p = ArrayList<Double>()
        val f0 = ArrayList<Double>()
        var ref = 0.0
    }

    private fun medianOfSorted(a: DoubleArray, n: Int = a.size): Double {
        if (n <= 0) return Double.NaN
        java.util.Arrays.sort(a, 0, n)
        return if (n % 2 == 1) a[n / 2] else (a[n / 2 - 1] + a[n / 2]) * 0.5
    }

    /**
     * 扫描 10 ms 帧包络里「先跌后升」的同音重新起音谷底，结果写入 out：[谷底下标, 落差 dB, 回升 dB]。
     * 谷底须距当前段起点 ≥6 帧（60 ms）、到回升 ≤35 帧（0.35 s）、超时 60 帧放弃；peak 须高于 floorDb。
     */
    private fun scanReartValleys(
        env: DoubleArray,
        floorDb: Double,
        dipTh: Double,
        riseTh: Double,
        out: ArrayList<DoubleArray>
    ) {
        val n = env.size
        var peak = -1e9
        var valley = 1e9
        var vi = -1
        var inValley = false
        for (idx in 0 until n) {
            val l = env[idx]
            if (idx < 6) {
                if (l > peak) peak = l
                continue
            }
            if (peak < floorDb) {
                if (l > peak) peak = l
                continue
            }
            if (!inValley) {
                if (l > peak) peak = l
                if (l < peak - dipTh) {
                    inValley = true
                    valley = l
                    vi = idx
                }
            } else {
                if (l < valley) {
                    valley = l
                    vi = idx
                }
                val dip = peak - valley
                val rise = l - valley
                if (dip >= dipTh && rise >= riseTh) {
                    if (idx - vi <= 35) out.add(doubleArrayOf(vi.toDouble(), dip, rise))
                    inValley = false
                    peak = l
                } else if (idx - vi > 60) {
                    inValley = false
                    peak = l
                }
            }
        }
    }

    /**
     * 谱通量（spectral flux）onset 检测：用 1024 点 Hann 窗按 10 ms 步进计算对数幅度正差值谱通量，
     * 以活跃帧中的中位数 + 4×MAD 为自适应阈值挑局部极大，再用「起音前 0.10 s 最小电平 → 起音后 0.12 s
     * 最大电平上升（总电平 ≥0.2 dB 或高频带 ≥1.0 dB）」校验，过滤衰减尾巴/噪声引起的假峰。
     * 返回 onset 的 flux 帧下标（对应时间 = (i*hop + 1024*0.5)/rate）。参考 pYIN/Tony 的 onset 后处理思路。
     */
    private fun spectralFluxOnsets(mono: DoubleArray, rate: Int, hop: Int, gate: Double, blkRms: DoubleArray, blkHi: DoubleArray): IntArray {
        val ow = 1024
        val total = mono.size
        val n = max(0, (total - ow) / hop + 1)
        if (n < 16) return IntArray(0)
        val hann = DoubleArray(ow) { 0.5 - 0.5 * cos(2.0 * PI * it / (ow - 1)) }
        val re = DoubleArray(ow)
        val im = DoubleArray(ow)
        val flux = DoubleArray(n)
        val active = ArrayList<Double>()
        var prev = DoubleArray(ow / 2 + 1)
        var havePrev = false
        val nBlocks = blkRms.size
        var i = 0
        while (i < n) {
            val st = i * hop
            var j = 0
            while (j < ow) { re[j] = mono[st + j] * hann[j]; im[j] = 0.0; j++ }
            AudioLab.LabFft.fft(re, im, false)
            val lm = DoubleArray(ow / 2 + 1)
            j = 0
            while (j < lm.size) {
                val mag = hypot(re[j], im[j])
                lm[j] = ln(1.0 + mag * 100.0)
                j++
            }
            if (havePrev) {
                var s = 0.0
                j = 0
                while (j < lm.size) {
                    val d = lm[j] - prev[j]
                    if (d > 0) s += d
                    j++
                }
                flux[i] = s
                // 只把有声帧纳入自适应阈值统计，避免长静音把 MAD 压到 0
                val cb = min(nBlocks - 1, (st + ow / 2) / hop)
                if (blkRms[cb] >= gate) active.add(s)
            }
            prev = lm
            havePrev = true
            i++
        }
        if (active.isEmpty()) return IntArray(0)
        val arr = DoubleArray(active.size) { active[it] }
        val med = medianOfSorted(arr)
        val dev = DoubleArray(arr.size) { abs(arr[it] - med) }
        val mad = medianOfSorted(dev)
        val th = med + 4.0 * max(mad, 1e-9)
        // 局部极大（±5 帧）且超阈值
        val peaks = ArrayList<DoubleArray>()
        i = 5
        while (i < n - 5) {
            val f = flux[i]
            if (f > th) {
                var isMax = true
                var q = i - 5
                while (q <= i + 5) {
                    if (flux[q] > f) { isMax = false; break }
                    q++
                }
                if (isMax) peaks.add(doubleArrayOf(i.toDouble(), f))
            }
            i++
        }
        // 按强度降序贪心选峰，最小间隔 9 帧（90 ms）
        peaks.sortByDescending { it[1] }
        val chosen = ArrayList<Int>()
        for (pk in peaks) {
            val idx = pk[0].toInt()
            var ok = true
            for (c in chosen) if (abs(c - idx) < 9) { ok = false; break }
            if (ok) chosen.add(idx)
        }
        chosen.sort()
        // 能量上升校验：onset 前 0.10 s 到 onset 后 0.12 s：
        // 总电平和/或一阶差分高频带至少一处上升（同音重复如 G-G / C-C 总电平几乎不升，但高频瞬态会回升），
        // 同时拒绝衰减尾音（如最后一个音松开时的假峰）与缓慢漂移假峰。
        val out = ArrayList<Int>()
        for (idx in chosen) {
            val t = (idx * hop + ow * 0.5) / rate
            var pre = 1e9
            var post = -1e9
            var preH = 1e9
            var postH = -1e9
            val b0 = max(0, floor((t - 0.10) * rate / hop).toInt())
            val b1 = min(nBlocks - 1, ceil((t + 0.12) * rate / hop).toInt())
            var b = b0
            while (b <= b1) {
                val bt = (b + 0.5) * hop / rate
                if (bt <= t) {
                    if (blkRms[b] < pre) pre = blkRms[b]
                    if (blkHi[b] < preH) preH = blkHi[b]
                }
                if (bt >= t) {
                    if (blkRms[b] > post) post = blkRms[b]
                    if (blkHi[b] > postH) postH = blkHi[b]
                }
                b++
            }
            if (pre < 1e8 && post > -1e8) {
                val riseRms = 20.0 * log10((post + 1e-9) / (pre + 1e-9))
                val riseHi = if (preH < 1e8 && postH > -1e8) 20.0 * log10((postH + 1e-9) / (preH + 1e-9)) else -99.0
                if (riseRms >= 0.2 || riseHi >= 1.0) out.add(idx)
            }
        }
        return IntArray(out.size) { out[it] }
    }

    /**
     * 扒谱：逐帧 FFT-YIN 基频估计 → 音高分段（含同音重新起音切分）→ 音符。
     * 纯本地 DSP：60–1100 Hz（约 B1–C#6），不联网、不依赖任何模型。
     */
    fun pitchNotes(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val tStart = System.currentTimeMillis()
        val p = projectOf(args["id"]?.toString() ?: "")
        val track = trackOf(p, args["trackId"]?.toString())
        val rate = p.rate
        val ch = track.channels
        val total = track.frames()
        val durSec = track.durationSec(rate)
        if (total <= 0) return mapOf("ok" to true, "notes" to emptyList<Any?>(), "contour" to emptyList<Any?>(), "durationSec" to 0.0)
        val mono = DoubleArray(total) { f ->
            if (ch == 1) track.pcm[f] / 32768.0 else (track.pcm[f * 2] / 32768.0 + track.pcm[f * 2 + 1] / 32768.0) * 0.5
        }
        val hop = max(1, rate / 100) // 10 ms
        val win = 2048
        val frames = max(0, (total - win) / hop + 1)
        if (frames <= 0) return mapOf("ok" to true, "notes" to emptyList<Any?>(), "contour" to emptyList<Any?>(), "durationSec" to durSec)
        // 10 ms 短时 RMS 块：用于能量门限、边界细化与同音重新起音检测
        val nBlocks = (total + hop - 1) / hop
        val blkRms = DoubleArray(nBlocks)
        val blkHi = DoubleArray(nBlocks)
        var maxHi = 1e-9
        for (b in 0 until nBlocks) {
            val st = b * hop
            val en = min(total, st + hop)
            var s = 0.0
            var hs = 0.0
            var j = st
            while (j < en) {
                val v = mono[j]
                s += v * v
                val d = if (j > 0) v - mono[j - 1] else 0.0
                hs += d * d
                j++
            }
            blkRms[b] = if (en > st) sqrt(s / (en - st)) else 0.0
            blkHi[b] = if (en > st) sqrt(hs / (en - st)) else 0.0
            if (blkHi[b] > maxHi) maxHi = blkHi[b]
        }
        var maxRms = 1e-9
        for (v in blkRms) if (v > maxRms) maxRms = v
        val gate = max(0.0015, maxRms * 0.02)
        // 谱通量 onset：补充「衰减后突然重新击键」的同音重复切分线索（与总电平/高频带谷底互补）
        val onsetFrames = spectralFluxOnsets(mono, rate, hop, gate, blkRms, blkHi)
        val onsetTimes = DoubleArray(onsetFrames.size) { (onsetFrames[it] * hop + 1024 * 0.5) / rate }

        val fmin = 60.0
        val fmax = 1100.0
        val minLag = max(2, (rate / fmax).toInt())
        val maxLag = min(win - 64, (rate / fmin).toInt())
        val w = win - maxLag
        var fftN = 1
        while (fftN < win + w) fftN = fftN shl 1
        val x = DoubleArray(win)
        val cum = DoubleArray(win + 1)
        val reA = DoubleArray(fftN)
        val imA = DoubleArray(fftN)
        val reB = DoubleArray(fftN)
        val imB = DoubleArray(fftN)
        val cmnd = DoubleArray(maxLag + 1)

        val f0s = DoubleArray(frames)
        val rawMidi = DoubleArray(frames) { Double.NaN }
        for (i in 0 until frames) {
            val st = i * hop
            val cblk = min(nBlocks - 1, (st + win / 2) / hop)
            if (blkRms[cblk] < gate) continue
            var mean = 0.0
            var j = 0
            while (j < win) { val v = mono[st + j]; x[j] = v; mean += v; j++ }
            mean /= win
            cum[0] = 0.0
            j = 0
            while (j < win) {
                val v = x[j] - mean
                x[j] = v
                cum[j + 1] = cum[j] + v * v
                j++
            }
            java.util.Arrays.fill(reA, 0.0); java.util.Arrays.fill(imA, 0.0)
            java.util.Arrays.fill(reB, 0.0); java.util.Arrays.fill(imB, 0.0)
            j = 0
            while (j < w) { reA[j] = x[j]; j++ }
            j = 0
            while (j < win) { reB[j] = x[j]; j++ }
            AudioLab.LabFft.fft(reA, imA, false)
            AudioLab.LabFft.fft(reB, imB, false)
            // conj(A) * B 的逆变换 → 互相关 r(τ) = Σ x[j]·x[j+τ]
            var k = 0
            while (k < fftN) {
                val ar = reA[k]; val ai = imA[k]; val br = reB[k]; val bi = imB[k]
                reA[k] = ar * br + ai * bi
                imA[k] = ar * bi - ai * br
                k++
            }
            AudioLab.LabFft.fft(reA, imA, true)
            // YIN 差分函数 d(τ) = e0 + e(τ) - 2r(τ)，累积均值归一化 CMND
            val e0 = cum[w]
            var run = 0.0
            cmnd[0] = 1.0
            var tau = 1
            while (tau <= maxLag) {
                val eTau = cum[tau + w] - cum[tau]
                var d = e0 + eTau - 2.0 * reA[tau]
                if (d < 0.0) d = 0.0
                run += d
                cmnd[tau] = if (run > 1e-12) d * tau / run else 1.0
                tau++
            }
            var best = -1
            tau = minLag
            while (tau < maxLag) {
                if (cmnd[tau] < 0.15) {
                    while (tau + 1 < maxLag && cmnd[tau + 1] < cmnd[tau]) tau++
                    best = tau
                    break
                }
                tau++
            }
            if (best < 0) {
                var mv = 1.0
                var mi = -1
                var q = minLag
                while (q < maxLag) {
                    if (cmnd[q] < mv) { mv = cmnd[q]; mi = q }
                    q++
                }
                if (mi > 0 && mv < 0.30) best = mi
            }
            if (best <= 0) continue
            val clarity = (1.0 - cmnd[best]).coerceIn(0.0, 1.0)
            if (clarity < 0.60) continue
            var better = best.toDouble()
            if (best > 1 && best < maxLag) {
                val c0 = cmnd[best - 1]; val c1 = cmnd[best]; val c2 = cmnd[best + 1]
                val den = c0 - 2.0 * c1 + c2
                if (abs(den) > 1e-12) better = best + (0.5 * (c0 - c2) / den).coerceIn(-1.0, 1.0)
            }
            val hz = rate / better
            if (hz < fmin || hz > fmax) continue
            f0s[i] = hz
            rawMidi[i] = 69.0 + 12.0 * ln(hz / 440.0) / ln(2.0)
        }
        // 9 帧中值平滑（中心帧必须有效，至少 5 个有效邻帧）
        val sm = DoubleArray(frames) { Double.NaN }
        for (i in 0 until frames) {
            if (rawMidi[i].isNaN()) continue
            var cnt = 0
            val tmp = DoubleArray(9)
            for (q in max(0, i - 4)..min(frames - 1, i + 4)) if (!rawMidi[q].isNaN()) tmp[cnt++] = rawMidi[q]
            if (cnt >= 5) sm[i] = medianOfSorted(tmp, cnt)
        }
        // 每个连续浊音段的整体中位音高：作为该段初始参考，避免颤音起始相位造成参考偏移
        val runMed = DoubleArray(frames) { Double.NaN }
        var ri = 0
        while (ri < frames) {
            if (sm[ri].isNaN()) { ri++; continue }
            var rj = ri
            while (rj < frames && !sm[rj].isNaN()) rj++
            val vals = DoubleArray(rj - ri) { sm[ri + it] }
            val m = medianOfSorted(vals)
            for (q in ri until rj) runMed[q] = m
            ri = rj
        }

        // ---- 第一遍：切出音高事件（稳定持续 80 ms 后确认换音；能量谷底切同音重复） ----
        val events = ArrayList<PitchEv>()
        var cur: PitchEv? = null
        val cand = ArrayList<Int>()
        val TH = 0.85
        val CONFIRM = 8
        val HARD_CONFIRM = 12
        var gap = 0
        fun closeCur() {
            val c = cur
            if (c != null && c.p.size >= 4) events.add(c)
            cur = null
            cand.clear()
        }
        fun newEv(idx: Int): PitchEv {
            val e = PitchEv()
            e.frames.add(idx); e.p.add(sm[idx]); e.f0.add(f0s[idx])
            e.ref = if (!runMed[idx].isNaN()) runMed[idx] else sm[idx]
            return e
        }
        for (i in 0 until frames) {
            val v = sm[i]
            if (v.isNaN()) {
                val c = cur
                if (c != null) {
                    gap++
                    val cblk = min(nBlocks - 1, (i * hop + win / 2) / hop)
                    var peak = 0.0
                    var q = max(0, c.frames.size - 15)
                    while (q < c.frames.size) {
                        val fb = c.frames[q]
                        val bb = min(nBlocks - 1, (fb * hop + win / 2) / hop)
                        if (blkRms[bb] > peak) peak = blkRms[bb]
                        q++
                    }
                    if (gap >= 4 || blkRms[cblk] < 0.5 * peak) { closeCur(); gap = 0 }
                }
                continue
            }
            val c0 = cur
            if (c0 == null) { cur = newEv(i); gap = 0; cand.clear(); continue }
            if (gap > 0) {
                gap = 0
                if (abs(v - c0.ref) <= TH) { c0.frames.add(i); c0.p.add(v); c0.f0.add(f0s[i]); cand.clear(); continue }
                closeCur(); cur = newEv(i); continue
            }
            if (cand.isNotEmpty()) {
                val cp = DoubleArray(cand.size) { sm[cand[it]] }
                val cmed = medianOfSorted(cp)
                val sameSide = (v - c0.ref) * (cmed - c0.ref) > 0
                if (sameSide && abs(v - cmed) <= 0.8) {
                    cand.add(i)
                } else if (abs(v - c0.ref) <= TH) {
                    for (kk in cand) { c0.frames.add(kk); c0.p.add(sm[kk]); c0.f0.add(f0s[kk]) }
                    cand.clear()
                    c0.frames.add(i); c0.p.add(v); c0.f0.add(f0s[i]); continue
                } else {
                    cand.clear(); cand.add(i)
                }
                if (cand.size >= CONFIRM || (i - cand[0] + 1) >= HARD_CONFIRM) {
                    val np = DoubleArray(cand.size) { sm[cand[it]] }
                    val ref = medianOfSorted(np)
                    val e = PitchEv()
                    for (kk in cand) { e.frames.add(kk); e.p.add(sm[kk]); e.f0.add(f0s[kk]) }
                    e.ref = ref
                    closeCur()
                    cur = e
                    cand.clear()
                }
                continue
            }
            if (abs(v - c0.ref) <= TH) {
                c0.frames.add(i); c0.p.add(v); c0.f0.add(f0s[i])
            } else {
                cand.clear(); cand.add(i)
            }
        }
        closeCur()

        // ---- 第二遍：同音重新起音切分（总电平 + 高频带双线索）+ 边界细化 + 输出音符 ----
        val notes = ArrayList<Map<String, Any?>>()
        val totalFloorDb = 20.0 * log10(gate + 1e-9)
        val hiFloorDb = 20.0 * log10(max(1e-9, maxHi * 0.02))
        for (ev in events) {
            val n = ev.frames.size
            if (n < 5) continue
            val lv = DoubleArray(n)
            val hv = DoubleArray(n)
            for (idx in 0 until n) {
                val fi = ev.frames[idx]
                val cblk = min(nBlocks - 1, (fi * hop + win / 2) / hop)
                lv[idx] = 20.0 * log10(blkRms[cblk] + 1e-9)
                hv[idx] = 20.0 * log10(blkHi[cblk] + 1e-9)
            }
            val cands = ArrayList<Int>()
            // 高频带谷底：跌幅明显大于总电平（/m/ 等鼻边音切分连贯同音）
            val hiHits = ArrayList<DoubleArray>()
            scanReartValleys(hv, hiFloorDb, 6.0, 4.0, hiHits)
            for (h in hiHits) {
                val vi = h[0].toInt()
                var pk = -1e9
                var q = max(0, vi - 40)
                while (q <= vi) {
                    if (lv[q] > pk) pk = lv[q]
                    q++
                }
                val tdip = pk - lv[vi]
                if (h[1] - tdip >= 3.0) cands.add(vi)
            }
            // 总电平谷底：明确的气口 / 断开
            val totalHits = ArrayList<DoubleArray>()
            scanReartValleys(lv, totalFloorDb, 7.0, 4.0, totalHits)
            for (t in totalHits) cands.add(t[0].toInt())
            // 谱通量 onset：钢琴/拨弦等连续同音（如 mi-mi）衰减后突然重新击键时，往往没有明显谷底，
            // 按谱通量检测到的起音点在事件内切开。
            if (onsetTimes.isNotEmpty()) {
                val tA = (ev.frames[0] * hop + win * 0.5) / rate
                val tB = (ev.frames[n - 1] * hop + win * 0.5) / rate
                for (ot in onsetTimes) {
                    if (ot < tA + 0.05 || ot > tB - 0.05) continue
                    var loI = 0
                    var hiI = n - 1
                    var ans = -1
                    while (loI <= hiI) {
                        val mid = (loI + hiI) ushr 1
                        val ct = (ev.frames[mid] * hop + win * 0.5) / rate
                        if (ct >= ot) { ans = mid; hiI = mid - 1 } else loI = mid + 1
                    }
                    if (ans >= 8 && n - ans >= 8) cands.add(ans)
                }
            }
            cands.sort()
            val starts = ArrayList<Int>()
            starts.add(0)
            var lastStart = 0
            for (v in cands) {
                if (v - lastStart >= 8 && n - v >= 8) {
                    starts.add(v)
                    lastStart = v
                }
            }
            for (g in starts.indices) {
                val a0 = starts[g]
                val b0 = if (g + 1 < starts.size) starts[g + 1] - 1 else n - 1
                if (b0 - a0 + 1 < 5) continue
                val cnt = b0 - a0 + 1
                val pv = DoubleArray(cnt) { ev.p[a0 + it] }
                val fv = DoubleArray(cnt) { ev.f0[a0 + it] }
                val med = medianOfSorted(pv)
                val medF0 = medianOfSorted(fv)
                val nearest = med.roundToInt()
                val cents = (med - nearest) * 100.0
                val a = ev.frames[a0]
                val b = ev.frames[b0]
                val cA = min(nBlocks - 1, (a * hop + win / 2) / hop)
                val cB = min(nBlocks - 1, (b * hop + win / 2) / hop)
                var peakR = 0.0
                for (k in cA..cB) if (blkRms[k] > peakR) peakR = blkRms[k]
                if (peakR <= 0.0) peakR = blkRms[cA]
                val thr = max(gate, peakR * 0.30)
                var sSec = (a * hop + win * 0.5) / rate
                var eSec = min(durSec, (b * hop + win * 0.5 + hop) / rate)
                val lo = max(0, cA - 8)
                var k = cA
                while (k > lo && blkRms[k - 1] >= thr) k--
                if (k > 0 && blkRms[k - 1] < thr) sSec = k * hop.toDouble() / rate
                val hi = min(nBlocks - 1, cB + 8)
                k = cB
                while (k < hi && blkRms[k + 1] >= thr) k++
                if (k < nBlocks - 1 && blkRms[k + 1] < thr) eSec = min(durSec, (k + 1) * hop.toDouble() / rate)
                if (eSec - sSec < 0.06) continue
                notes.add(mapOf(
                    "id" to "note_${notes.size}",
                    "startSec" to sSec,
                    "endSec" to eSec,
                    "midi" to nearest,
                    "note" to noteNameOf(nearest),
                    "medianMidi" to med,
                    "medianF0" to medF0,
                    "cents" to cents,
                    "levelDb" to 20.0 * log10(peakR + 1e-9),
                    "voicedFrames" to cnt,
                ))
            }
        }
        val trimmedNotes = if (notes.size > 600) notes.subList(0, 600) else notes
        val contour = ArrayList<Map<String, Any?>>()
        for (i in 0 until frames) {
            if (!sm[i].isNaN()) contour.add(mapOf("t" to (i * hop + win * 0.5) / rate, "f0" to f0s[i], "midi" to sm[i]))
        }
        return mapOf(
            "ok" to true,
            "notes" to trimmedNotes,
            "contour" to contour,
            "durationSec" to durSec,
            "elapsedMs" to (System.currentTimeMillis() - tStart),
        )
    }

    // -----------------------------------------------------------------------
    // 频谱图（单轨编辑页 AU 风格预览）
    // -----------------------------------------------------------------------
    fun spectrogram(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val p = projectOf(args["id"]?.toString() ?: "")
        val track = trackOf(p, args["trackId"]?.toString())
        val cols = ((args["cols"] as? Number)?.toInt() ?: 160).coerceIn(40, 720)
        val rows = ((args["rows"] as? Number)?.toInt() ?: 256).coerceIn(64, 512)
        val rawFft = (args["fftSize"] as? Number)?.toInt() ?: 2048
        val win = if (rawFft == 1024 || rawFft == 2048 || rawFft == 4096 || rawFft == 8192) rawFft else 2048
        val winName = args["window"]?.toString()?.lowercase() ?: "hann"
        val scale = if (args["scale"]?.toString() == "linear") "linear" else "log"
        val dbRange = ((args["dbRange"] as? Number)?.toDouble() ?: 80.0).coerceIn(30.0, 120.0)
        val frames = track.frames()
        if (frames < 64) return mapOf("ok" to true, "rows" to rows, "cols" to emptyList<List<Double>>(), "fftSize" to win, "window" to winName, "scale" to scale, "dbRange" to dbRange)
        val ch = track.channels
        val mono = FloatArray(frames) { f ->
            if (ch == 1) track.pcm[f] / 32768f else (track.pcm[f * 2] / 32768f + track.pcm[f * 2 + 1] / 32768f) * 0.5f
        }
        val rate = p.rate
        val window = FloatArray(win) {
            val x = 2.0 * PI * it / (win - 1)
            when (winName) {
                "hamming" -> (0.54 - 0.46 * cos(x)).toFloat()
                "blackman" -> (0.42 - 0.5 * cos(x) + 0.08 * cos(2.0 * x)).toFloat()
                "rectangular" -> 1f
                else -> (0.5 - 0.5 * cos(x)).toFloat()
            }
        }
        val fLow = 30.0
        val fHigh = min(20000.0, rate / 2.0 * 0.96)
        val binHz = rate.toDouble() / win
        val maxBin = win / 2
        val lo = IntArray(rows); val hi = IntArray(rows)
        for (b in 0 until rows) {
            val c = if (scale == "linear") fLow + (fHigh - fLow) * b / (rows - 1.0)
            else fLow * (fHigh / fLow).pow(b / (rows - 1.0))
            // 以相邻行中点为频带边界，转换到 FFT bin 区间；高行频带窄于 bin 时至少取最近 bin。
            val cNext = if (scale == "linear") fLow + (fHigh - fLow) * (b + 0.5) / (rows - 1.0)
            else fLow * (fHigh / fLow).pow((b + 0.5) / (rows - 1.0))
            val cPrev = if (b == 0) fLow * 0.94 else (if (scale == "linear") fLow + (fHigh - fLow) * (b - 0.5) / (rows - 1.0) else fLow * (fHigh / fLow).pow((b - 0.5) / (rows - 1.0)))
            var a = floor((cPrev.coerceAtLeast(15.0)) / binHz).toInt().coerceIn(1, maxBin)
            var e = ceil(min(cNext, fHigh) / binHz).toInt().coerceIn(1, maxBin)
            if (e < a) e = a
            if (e == a) {
                val centerBin = (c / binHz).roundToInt().coerceIn(1, maxBin)
                // 频带比一个 bin 更窄时做线性插值，避免高频出现整行空洞/台阶
                val frac = (c / binHz - floor(c / binHz)).toFloat().coerceIn(0f, 1f)
                lo[b] = centerBin
                hi[b] = if (frac > 0.5f) (centerBin + 1).coerceAtMost(maxBin) else centerBin
            } else {
                lo[b] = a
                hi[b] = e
            }
        }
        val re = DoubleArray(win); val im = DoubleArray(win)
        val all = ArrayList<DoubleArray>(cols)
        var maxDb = -1e9
        for (cIdx in 0 until cols) {
            val center = if (cols == 1) frames / 2 else (cIdx.toDouble() / (cols - 1) * (frames - 1)).toInt()
            val start = center - win / 2
            for (i in 0 until win) {
                val idx = start + i
                re[i] = if (idx in 0 until frames) mono[idx] * window[i].toDouble() else 0.0
                im[i] = 0.0
            }
            AudioLab.LabFft.fft(re, im, false)
            val col = DoubleArray(rows)
            for (b in 0 until rows) {
                var s = 0.0
                for (k in lo[b]..hi[b]) s += re[k] * re[k] + im[k] * im[k]
                val db = 10.0 * log10(s / max(1, hi[b] - lo[b] + 1) + 1e-12)
                col[b] = db
                if (db > maxDb) maxDb = db
            }
            all.add(col)
        }
        val outCols = ArrayList<List<Double>>(cols)
        for (cIdx in 0 until cols) {
            val col = all[cIdx]
            outCols.add(List(rows) { b -> (((col[b] - (maxDb - dbRange)) / dbRange).coerceIn(0.0, 1.0) * 1000.0).roundToInt() / 1000.0 })
        }
        return mapOf(
            "ok" to true, "rows" to rows, "cols" to outCols,
            "fLow" to fLow, "fHigh" to fHigh, "durationSec" to track.durationSec(rate),
            "fftSize" to win, "window" to winName, "scale" to scale, "dbRange" to dbRange,
        )
    }

    // -----------------------------------------------------------------------
    // 撤销 / 重做
    // -----------------------------------------------------------------------
    private fun snapshotOf(p: StudioProject): UndoSnapshot = UndoSnapshot(
        p.tracks.map {
            it.ensureClips(p.rate)
            TrackSnapshot(it.id, it.name, it.pcm, it.channels, it.offsetSec, it.gainDb, it.pan, it.mute, it.solo, it.sourceName, it.clips.map { c -> c.copy() }, deepCopyMap(it.chain), it.busId, it.scSourceId, it.scAmountDb, it.autoVol.map { pt -> pt.copyOf() }, it.spaceOn, it.azimuth, it.distance)
        },
        p.markers.toList(),
        p.buses.map { StudioBus(it.id, it.name, it.gainDb, it.mute) },
    )

    private fun pushUndo(p: StudioProject) {
        val snap = snapshotOf(p)
        p.undo.addLast(snap)
        p.redo.clear()
        while (p.undo.size > MAX_UNDO_DEPTH) p.undo.removeFirst()
        while (p.undo.size > 1 && p.undo.sumOf { it.bytes() } > MAX_UNDO_BYTES) p.undo.removeFirst()
    }

    private fun restoreSnapshot(p: StudioProject, snap: UndoSnapshot) {
        p.tracks = snap.tracks.map {
            StudioTrack(it.id, it.name, it.pcm, it.channels, it.offsetSec, it.gainDb, it.pan, it.mute, it.solo, it.sourceName, it.clips.map { c -> c.copy() }.toMutableList(), deepCopyMap(it.chain), it.busId, it.scSourceId, it.scAmountDb, it.autoVol.map { pt -> pt.copyOf() }.toMutableList(), it.spaceOn, it.azimuth, it.distance)
        }.toMutableList()
        p.buses = snap.buses.map { StudioBus(it.id, it.name, it.gainDb, it.mute) }.toMutableList()
        p.markers = snap.markers.toMutableList()
        if (p.kind == "single") p.channels = p.tracks.firstOrNull()?.channels ?: p.channels
        p.tracks.forEach { it.ensureClips(p.rate) }
    }

    fun undo(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val p = projectOf(args["id"]?.toString() ?: "")
        if (p.undo.isEmpty()) throw IllegalStateException("没有可撤销的操作")
        stopPreview()
        val cur = snapshotOf(p)
        val snap = p.undo.removeLast()
        p.redo.addLast(cur)
        restoreSnapshot(p, snap)
        p.revision++
        saveProject(p)
        return projectInfo(p)
    }

    fun redo(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val p = projectOf(args["id"]?.toString() ?: "")
        if (p.redo.isEmpty()) throw IllegalStateException("没有可重做的操作")
        stopPreview()
        val cur = snapshotOf(p)
        val snap = p.redo.removeLast()
        p.undo.addLast(cur)
        restoreSnapshot(p, snap)
        p.revision++
        saveProject(p)
        return projectInfo(p)
    }

    // -----------------------------------------------------------------------
    // 编辑操作
    // -----------------------------------------------------------------------
    private fun rangeFrames(total: Int, args: Map<String, Any?>, rate: Int, requireSelection: Boolean): Pair<Int, Int> {
        val sRaw = (args["startSec"] as? Number)?.toDouble()
        val eRaw = (args["endSec"] as? Number)?.toDouble()
        if (sRaw != null && eRaw != null && eRaw > sRaw + 1e-6) {
            val s = (sRaw * rate).roundToInt().coerceIn(0, total)
            val e = (eRaw * rate).roundToInt().coerceIn(0, total)
            if (e > s) return Pair(s, e)
        }
        if (requireSelection) throw IllegalStateException("请先用选区工具在波形上选择一段区域")
        return Pair(0, total)
    }

    private fun splice(original: ShortArray, ch: Int, startFrame: Int, endFrame: Int, replacement: ShortArray): ShortArray {
        val total = StudioDsp.framesOf(original, ch)
        val s = startFrame.coerceIn(0, total)
        val e = endFrame.coerceIn(s, total)
        val a = original.copyOfRange(0, s * ch)
        val b = original.copyOfRange(e * ch, total * ch)
        val out = ShortArray(a.size + replacement.size + b.size)
        System.arraycopy(a, 0, out, 0, a.size)
        System.arraycopy(replacement, 0, out, a.size, replacement.size)
        System.arraycopy(b, 0, out, a.size + replacement.size, b.size)
        return out
    }

    private fun chainFrom(raw: Any?): Map<String, Any?> {
        val m = raw as? Map<*, *> ?: return emptyMap()
        val out = LinkedHashMap<String, Any?>()
        m.forEach { (k, v) -> out[k.toString()] = v }
        return out
    }

    private fun jsonToKotlin(v: Any?): Any? = when (v) {
        is JSONObject -> jsonMapToKotlin(v)
        is JSONArray -> (0 until v.length()).map { jsonToKotlin(v.opt(it)) }.toMutableList()
        JSONObject.NULL -> null
        else -> v
    }

    private fun jsonMapToKotlin(o: JSONObject?): Map<String, Any?> {
        if (o == null) return emptyMap()
        val out = LinkedHashMap<String, Any?>()
        val keys = o.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            out[k] = jsonToKotlin(o.opt(k))
        }
        return out
    }

    private fun toJsonValue(v: Any?): Any? = when (v) {
        is Map<*, *> -> JSONObject().also { o -> v.forEach { (k, vv) -> o.put(k.toString(), toJsonValue(vv)) } }
        is List<*> -> JSONArray().also { a -> v.forEach { a.put(toJsonValue(it)) } }
        JSONObject.NULL -> JSONObject.NULL
        else -> v
    }

    @Suppress("UNCHECKED_CAST")
    private fun normalizeValue(v: Any?): Any? = when (v) {
        is Map<*, *> -> {
            val out = LinkedHashMap<String, Any?>()
            v.forEach { (k, vv) -> out[k.toString()] = normalizeValue(vv) }
            out
        }
        is List<*> -> v.map { normalizeValue(it) }.toMutableList()
        else -> v
    }

    private fun deepCopyMap(m: Map<String, Any?>?): Map<String, Any?> {
        if (m.isNullOrEmpty()) return emptyMap()
        return normalizeValue(m) as Map<String, Any?>
    }

    private fun resetClipsToFull(t: StudioTrack) {
        t.clips.clear()
        t.clips.add(StudioClip(UUID.randomUUID().toString(), 0, t.frames(), 0.0))
        t.offsetSec = 0.0
    }

    private fun clipOf(t: StudioTrack, rate: Int, clipId: String?): StudioClip {
        t.ensureClips(rate)
        if (clipId == null) return t.clips.first()
        return t.clips.firstOrNull { it.id == clipId } ?: throw IllegalStateException("找不到指定片段，可能已被删除")
    }

    private fun clipEndSec(c: StudioClip, rate: Int): Double = c.timelineStartSec + c.durationSec(rate)

    /** 同一音轨同一时刻只允许一个片段（Logic No-Overlap / Ableton 单 clip 语义）：落点重叠即拒绝。 */
    private fun ensureNoOverlap(t: StudioTrack, rate: Int, startSec: Double, endSec: Double, excludeId: String?) {
        if (endSec <= startSec + 1e-5) throw IllegalStateException("片段时长为空")
        for (other in t.clips) {
            if (excludeId != null && other.id == excludeId) continue
            val os = other.timelineStartSec
            val oe = clipEndSec(other, rate)
            if (startSec < oe - 0.0005 && os < endSec - 0.0005) {
                throw IllegalStateException("同一音轨的片段不能重叠：请放在空白位置，或先裁短/移开相邻片段")
            }
        }
    }

    /**
     * 将片段引用的源 PCM 段复制追加到目标音轨，并返回引用新段的新片段（保留增益与淡变）。
     * 目标轨可以是空音轨；源轨的 PCM 不被修改。
     */
    private fun copyClipSegmentToTrack(srcTrack: StudioTrack, c: StudioClip, dest: StudioTrack, rate: Int, timelineStartSec: Double): StudioClip {
        val chS = srcTrack.channels.coerceIn(1, 2)
        val chD = dest.channels.coerceIn(1, 2)
        val total = StudioDsp.framesOf(srcTrack.pcm, chS)
        val a = c.srcStart.coerceIn(0, total)
        val b = c.srcEnd.coerceIn(a, total)
        var seg = if (b > a) srcTrack.pcm.copyOfRange(a * chS, b * chS) else ShortArray(0)
        if (chD != chS && seg.isNotEmpty()) seg = StudioDsp.convertFormat(seg, chS, rate, chD, rate)
        val segFrames = StudioDsp.framesOf(seg, chD)
        val startFrame = StudioDsp.framesOf(dest.pcm, chD)
        val merged = ShortArray(dest.pcm.size + seg.size)
        System.arraycopy(dest.pcm, 0, merged, 0, dest.pcm.size)
        System.arraycopy(seg, 0, merged, dest.pcm.size, seg.size)
        dest.pcm = merged
        dest.channels = chD
        return StudioClip(UUID.randomUUID().toString(), startFrame, startFrame + segFrames, timelineStartSec, c.gainDb, c.fadeInSec, c.fadeOutSec)
    }

    /** 片段边界与干声交替淡入淡出，减少相位声码器切换爆音。 */
    private fun blendEdges(dry: ShortArray, wet: ShortArray, ch: Int, edgeFrames: Int): ShortArray {
        val n = StudioDsp.framesOf(dry, ch)
        if (n <= 2 || edgeFrames <= 1 || dry.size != wet.size) return wet
        val e = edgeFrames.coerceAtMost(n / 3)
        val out = wet.copyOf()
        for (f in 0 until e) {
            val t = f.toFloat() / e
            for (c in 0 until ch) {
                val idx = f * ch + c
                out[idx] = (dry[idx] * (1 - t) + wet[idx] * t).roundToInt().toShort()
            }
        }
        for (f in 0 until e) {
            val idxF = n - 1 - f
            val t = f.toFloat() / e
            for (c in 0 until ch) {
                val idx = idxF * ch + c
                out[idx] = (dry[idx] * (1 - t) + wet[idx] * t).roundToInt().toShort()
            }
        }
        return out
    }

    private fun finishEdit(p: StudioProject): Map<String, Any?> {
        // 单轨工程只有一个隐式整段 clip：处理（变调/效果/降噪等）后始终让它与 PCM 帧数保持一致，
        // 避免编辑后片段引用失效导致“这一段消失”。
        if (p.kind == "single") {
            for (t in p.tracks) {
                val frames = t.frames()
                if (t.clips.isEmpty()) {
                    if (frames > 0) t.clips.add(StudioClip(UUID.randomUUID().toString(), 0, frames, 0.0))
                } else {
                    val c = t.clips[0]
                    c.srcStart = 0
                    c.srcEnd = frames
                    c.timelineStartSec = 0.0
                    t.offsetSec = 0.0
                    while (t.clips.size > 1) t.clips.removeAt(t.clips.size - 1)
                }
            }
        }
        p.revision++
        saveProject(p)
        stopPreview()
        return projectInfo(p)
    }

    /**
     * 统一编辑入口。args 包含 id、trackId?、op 及各操作参数。
     * op: trim | delete | insert | append | duplicate | fade | reverse | pitch | width | stretch | effect | normalize | addMarker | clearMarkers
     */
    fun edit(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val p = projectOf(args["id"]?.toString() ?: "")
        val op = args["op"]?.toString() ?: throw IllegalStateException("缺少编辑操作类型")
        // 空音轨操作：不依赖现有 PCM，必须先于“音轨为空”检查
        if (op == "addEmptyTrack") {
            if (p.kind != "multi") throw IllegalStateException("只有多轨工程可以添加空音轨")
            val rawIdx = (args["index"] as? Number)?.toInt()
            val idx = (rawIdx ?: p.tracks.size).coerceIn(0, p.tracks.size)
            val rawName = args["name"]?.toString()?.trim()
            val base = if (!rawName.isNullOrEmpty()) rawName else "空音轨 ${p.tracks.size + 1}"
            pushUndo(p)
            val t = StudioTrack(UUID.randomUUID().toString(), sanitizeName(base, "空音轨"), ShortArray(0), 2, sourceName = "")
            p.tracks.add(idx, t)
            return finishEdit(p)
        }
        val track = trackOf(p, args["trackId"]?.toString())
        val rate = p.rate
        if (op == "importIntoTrack") {
            if (p.kind != "multi") throw IllegalStateException("只有多轨工程可以导入音轨")
            val rawFiles = (args["files"] as? List<*>)?.filterIsInstance<Map<*, *>>() ?: emptyList()
            if (rawFiles.isEmpty()) throw IllegalStateException("请先选择要导入的音频文件")
            val input = parseInput(rawFiles.first())
            val dec = decodeInput(ctx, input, p.rate, 2)
            pushUndo(p)
            track.pcm = dec.pcm
            track.channels = 2
            if (track.name.startsWith("空音轨") || track.name.isBlank()) {
                track.name = sanitizeName(input.name.substringBeforeLast('.', input.name), "音轨")
            }
            track.sourceName = input.name
            track.offsetSec = 0.0
            track.clips = mutableListOf(StudioClip(UUID.randomUUID().toString(), 0, StudioDsp.framesOf(dec.pcm, 2), 0.0))
            return finishEdit(p)
        }
        val total = track.frames()
        if (total <= 0) throw IllegalStateException("音轨为空，无法编辑")
        val ch = track.channels

        when (op) {
            "trim" -> {
                val (s, e) = rangeFrames(total, args, rate, true)
                if (e <= s) throw IllegalStateException("选区为空")
                pushUndo(p)
                track.pcm = track.pcm.copyOfRange(s * ch, e * ch)
                resetClipsToFull(track)
                if (p.kind == "single") p.markers.clear()
                return finishEdit(p)
            }
            "delete" -> {
                val (s, e) = rangeFrames(total, args, rate, true)
                if (e - s >= total) throw IllegalStateException("不能删除整段音频；可改用裁剪保留选区，或重新导入")
                pushUndo(p)
                track.pcm = splice(track.pcm, ch, s, e, ShortArray(0))
                resetClipsToFull(track)
                return finishEdit(p)
            }
            "silence" -> {
                val (s, e) = rangeFrames(total, args, rate, true)
                pushUndo(p)
                val seg = ShortArray((e - s) * ch)
                track.pcm = splice(track.pcm, ch, s, e, seg)
                return finishEdit(p)
            }
            "insertSilence" -> {
                val posSec = (args["atSec"] as? Number)?.toDouble() ?: (total.toDouble() / rate)
                val durSec = (args["durationSec"] as? Number)?.toDouble() ?: 0.5
                if (durSec <= 0.005 || durSec > 60.0) throw IllegalStateException("插入静音时长范围为 0.005–60 秒")
                val posFrame = (posSec * rate).roundToInt().coerceIn(0, total)
                pushUndo(p)
                track.pcm = splice(track.pcm, ch, posFrame, posFrame, ShortArray((durSec * rate).roundToInt().coerceAtLeast(1) * ch))
                resetClipsToFull(track)
                return finishEdit(p)
            }
            "insert", "append" -> {
                val raw = args["file"] as? Map<*, *> ?: throw IllegalStateException("请选择要插入/拼接的音频文件")
                val input = parseInput(raw)
                val dec = decodeInput(ctx, input, rate, ch)
                val posSec = (args["atSec"] as? Number)?.toDouble() ?: (total.toDouble() / rate)
                val posFrame = (posSec * rate).roundToInt().coerceIn(0, total)
                pushUndo(p)
                track.pcm = splice(track.pcm, ch, posFrame, posFrame, dec.pcm)
                resetClipsToFull(track)
                return finishEdit(p)
            }
            "duplicate" -> {
                val (s, e) = rangeFrames(total, args, rate, true)
                val copy = track.pcm.copyOfRange(s * ch, e * ch)
                val at = ((args["atSec"] as? Number)?.toDouble() ?: (total.toDouble() / rate))
                val posFrame = (at * rate).roundToInt().coerceIn(0, total)
                pushUndo(p)
                track.pcm = splice(track.pcm, ch, posFrame, posFrame, copy)
                resetClipsToFull(track)
                return finishEdit(p)
            }
            "invert" -> {
                val (s, e) = rangeFrames(total, args, rate, false)
                pushUndo(p)
                val out = track.pcm.copyOf()
                for (i in s * ch until e * ch) out[i] = (-out[i].toInt()).coerceIn(-32768, 32767).toShort()
                track.pcm = out
                return finishEdit(p)
            }
            "fade" -> {
                val (s, e) = rangeFrames(total, args, rate, false)
                val fi = (((args["fadeInSec"] as? Number)?.toDouble() ?: 0.2) * rate).roundToInt().coerceAtLeast(0)
                val fo = (((args["fadeOutSec"] as? Number)?.toDouble() ?: 0.2) * rate).roundToInt().coerceAtLeast(0)
                val seg = track.pcm.copyOfRange(s * ch, e * ch)
                val f = StudioDsp.fadePcm(seg, ch, fi, fo)
                pushUndo(p)
                track.pcm = splice(track.pcm, ch, s, e, f)
                return finishEdit(p)
            }
            "reverse" -> {
                val (s, e) = rangeFrames(total, args, rate, true)
                val seg = StudioDsp.reversePcm(track.pcm.copyOfRange(s * ch, e * ch), ch)
                pushUndo(p)
                track.pcm = splice(track.pcm, ch, s, e, seg)
                return finishEdit(p)
            }
            "pitch" -> {
                val (s, e) = rangeFrames(total, args, rate, false)
                val semis = ((args["semitones"] as? Number)?.toDouble() ?: 0.0) + ((args["cents"] as? Number)?.toDouble() ?: 0.0) / 100.0
                if (abs(semis) < 0.01) throw IllegalStateException("音高变化量为 0")
                if (abs(semis) > 12.0) throw IllegalStateException("单次变调范围为 ±12 半音")
                var seg = StudioDsp.pitchShiftPcm(track.pcm.copyOfRange(s * ch, e * ch), ch, rate, semis)
                if (StudioDsp.framesOf(seg, ch) != e - s) seg = StudioDsp.resampleToLength(seg, ch, e - s)
                pushUndo(p)
                track.pcm = splice(track.pcm, ch, s, e, seg)
                return finishEdit(p)
            }
            "notePitch" -> {
                // Melodyne 式按音符修正：对单个音符区间做变调并做边界干湿交叉淡化，避免切音爆点
                val sRaw = (args["startSec"] as? Number)?.toDouble() ?: throw IllegalStateException("缺少音符起点")
                val eRaw = (args["endSec"] as? Number)?.toDouble() ?: throw IllegalStateException("缺少音符终点")
                val s = (sRaw * rate).roundToInt().coerceIn(0, total)
                val e = (eRaw * rate).roundToInt().coerceIn(s, total)
                if (e - s < rate * 0.03) throw IllegalStateException("音符区间过短")
                val semis = ((args["semitones"] as? Number)?.toDouble() ?: 0.0) + ((args["cents"] as? Number)?.toDouble() ?: 0.0) / 100.0
                if (abs(semis) < 0.005) throw IllegalStateException("音高变化量为 0")
                if (abs(semis) > 12.0) throw IllegalStateException("单音符单次变调范围为 ±12 半音")
                val dry = track.pcm.copyOfRange(s * ch, e * ch)
                var wet = StudioDsp.pitchShiftPcm(dry, ch, rate, semis)
                if (StudioDsp.framesOf(wet, ch) != e - s) wet = StudioDsp.resampleToLength(wet, ch, e - s)
                val edge = min((e - s) / 4, (rate * 0.025).roundToInt())
                val blended = blendEdges(dry, wet, ch, edge)
                pushUndo(p)
                track.pcm = splice(track.pcm, ch, s, e, blended)
                return finishEdit(p)
            }
            "pitchBatch" -> {
                // 批量音符修音（自动 Correct Pitch / Note Leveling）：一次撤销、原子保存
                val edits = args["edits"] as? List<*> ?: throw IllegalStateException("缺少修音列表")
                if (edits.isEmpty()) throw IllegalStateException("没有需要修正的音符")
                val out = track.pcm.copyOf()
                var changed = 0
                for (raw in edits) {
                    val m = raw as? Map<*, *> ?: continue
                    val s = (((m["startSec"] as? Number)?.toDouble() ?: 0.0) * rate).roundToInt().coerceIn(0, total)
                    val e = (((m["endSec"] as? Number)?.toDouble() ?: 0.0) * rate).roundToInt().coerceIn(s, total)
                    if (e - s < rate * 0.03) continue
                    val semis = ((m["semitones"] as? Number)?.toDouble() ?: 0.0) + ((m["cents"] as? Number)?.toDouble() ?: 0.0) / 100.0
                    if (abs(semis) < 0.005) continue
                    val dry = out.copyOfRange(s * ch, e * ch)
                    var wet = StudioDsp.pitchShiftPcm(dry, ch, rate, semis.coerceIn(-12.0, 12.0))
                    if (StudioDsp.framesOf(wet, ch) != e - s) wet = StudioDsp.resampleToLength(wet, ch, e - s)
                    val edge = min((e - s) / 4, (rate * 0.025).roundToInt())
                    val blended = blendEdges(dry, wet, ch, edge)
                    System.arraycopy(blended, 0, out, s * ch, blended.size)
                    changed++
                }
                if (changed == 0) throw IllegalStateException("没有需要修正的音符（偏差均在阈值内）")
                pushUndo(p)
                track.pcm = out
                return finishEdit(p)
            }
            "width" -> {
                if (ch != 2) throw IllegalStateException("立体声宽度只适用于双声道音频；当前音轨为单声道")
                val (s, e) = rangeFrames(total, args, rate, false)
                val w = (args["width"] as? Number)?.toDouble() ?: 1.0
                val seg = StudioDsp.stereoWidth(track.pcm.copyOfRange(s * ch, e * ch), ch, w)
                pushUndo(p)
                track.pcm = splice(track.pcm, ch, s, e, seg)
                return finishEdit(p)
            }
            "stretch" -> {
                val (s, e) = rangeFrames(total, args, rate, false)
                val factor = (args["factor"] as? Number)?.toDouble() ?: 1.0
                if (factor !in 0.5..2.0) throw IllegalStateException("时间伸缩倍数范围为 0.5×–2.0×")
                if (abs(factor - 1.0) < 0.005) throw IllegalStateException("时间伸缩倍数为 1.0×")
                val seg = StudioDsp.timeStretchPcm(track.pcm.copyOfRange(s * ch, e * ch), ch, rate, factor)
                pushUndo(p)
                track.pcm = splice(track.pcm, ch, s, e, seg)
                resetClipsToFull(track)
                return finishEdit(p)
            }
            "effect" -> {
                val chain = chainFrom(args["chain"])
                if (chain.isEmpty()) throw IllegalStateException("没有可应用的效果参数")
                val selOnly = args["selectionOnly"] == true
                val (s, e) = rangeFrames(total, args, rate, selOnly)
                var seg = track.pcm.copyOfRange(s * ch, e * ch)
                seg = StudioDsp.applyChain(seg, ch, rate, chain)
                // 局部处理边缘做 3ms 微淡入淡出，降低衔接爆音
                if (s > 0 || e < total) {
                    val edge = min(seg.size / ch / 4, (rate * 0.003).roundToInt().coerceAtLeast(1))
                    if (edge > 1) seg = StudioDsp.fadePcm(seg, ch, edge, edge)
                }
                pushUndo(p)
                track.pcm = splice(track.pcm, ch, s, e, seg)
                return finishEdit(p)
            }
            "normalize" -> {
                val targetDb = (args["targetDb"] as? Number)?.toDouble() ?: -1.0
                val selOnly = args["selectionOnly"] == true
                val (s, e) = rangeFrames(total, args, rate, selOnly)
                var seg = track.pcm.copyOfRange(s * ch, e * ch)
                seg = StudioDsp.applyChain(seg, ch, rate, mapOf("normalize" to mapOf("enabled" to true, "targetDb" to targetDb)))
                pushUndo(p)
                track.pcm = splice(track.pcm, ch, s, e, seg)
                return finishEdit(p)
            }
            "denoise" -> {
                // 一键降噪：自适应谱减（自动取最安静 8 帧估计噪声底），strength 0–100。
                val strength = (args["strength"] as? Number)?.toDouble() ?: 50.0
                val selOnly = args["selectionOnly"] == true
                val (s, e) = rangeFrames(total, args, rate, selOnly)
                var seg = track.pcm.copyOfRange(s * ch, e * ch)
                val reductionDb = (strength * 0.36).coerceIn(3.0, 36.0)
                seg = StudioDsp.applyChain(seg, ch, rate, mapOf(
                    "denoise" to mapOf(
                        "enabled" to true,
                        "mode" to "adaptive",
                        "strength" to strength,
                        "reductionDb" to reductionDb,
                        "floorDb" to -42.0,
                        "smooth" to 62.0,
                        "mix" to 100.0,
                    )
                ))
                // 选区处理边缘做 3ms 微淡入淡出，避免衔接爆音
                if (s > 0 || e < total) {
                    val edge = min(seg.size / ch / 4, (rate * 0.003).roundToInt().coerceAtLeast(1))
                    if (edge > 1) seg = StudioDsp.fadePcm(seg, ch, edge, edge)
                }
                pushUndo(p)
                track.pcm = splice(track.pcm, ch, s, e, seg)
                return finishEdit(p)
            }
            "vocalsep" -> {
                // 人声 / 伴奏二选一（Mid/Side 中央提取）。mode: "vocals" 保留中央人声 | "accompaniment" 去除中央、保留两侧伴奏。
                if (ch != 2) throw IllegalStateException("人声分离需要立体声音频（双声道）")
                val mode = args["mode"]?.toString() ?: "vocals"
                val (cg, sg) = if (mode == "accompaniment") 0.0 to 1.0 else 1.0 to 0.0
                val selOnly = args["selectionOnly"] == true
                val (s, e) = rangeFrames(total, args, rate, selOnly)
                var seg = track.pcm.copyOfRange(s * ch, e * ch)
                seg = StudioDsp.applyChain(seg, ch, rate, mapOf(
                    "center" to mapOf("enabled" to true, "centerGain" to cg, "sideGain" to sg)
                ))
                if (s > 0 || e < total) {
                    val edge = min(seg.size / ch / 4, (rate * 0.003).roundToInt().coerceAtLeast(1))
                    if (edge > 1) seg = StudioDsp.fadePcm(seg, ch, edge, edge)
                }
                pushUndo(p)
                track.pcm = splice(track.pcm, ch, s, e, seg)
                return finishEdit(p)
            }
            "addMarker" -> {
                val atSec = (args["atSec"] as? Number)?.toDouble() ?: 0.0
                val dur = total.toDouble() / rate
                if (atSec <= 0.02 || atSec >= dur - 0.02) throw IllegalStateException("分割点需要在音频内部（距两端超过 0.02 秒）")
                pushUndo(p)
                p.markers.add(atSec)
                p.markers.sort()
                return finishEdit(p)
            }
            "clearMarkers" -> {
                pushUndo(p)
                p.markers.clear()
                return finishEdit(p)
            }
            // ---------- 多轨 clip 非破坏剪辑 ----------
            "splitClip" -> {
                if (p.kind != "multi") throw IllegalStateException("clip 分割仅适用于多轨工程")
                track.ensureClips(rate)
                val atSec = (args["atSec"] as? Number)?.toDouble() ?: throw IllegalStateException("缺少分割时间点")
                val wantId = args["clipId"]?.toString()
                val isInside: (StudioClip) -> Boolean = { atSec > it.timelineStartSec + 0.02 && atSec < it.timelineStartSec + it.durationSec(rate) - 0.02 }
                val c = (if (wantId != null) track.clips.firstOrNull { it.id == wantId && isInside(it) } else null)
                    ?: track.clips.firstOrNull { it.id != wantId && isInside(it) }
                    ?: track.clips.firstOrNull { isInside(it) }
                    ?: throw IllegalStateException("该时间点不在任何片段内部（距片段边缘需超过 0.02 秒）")
                val localSec = atSec - c.timelineStartSec
                val cutFrame = c.srcStart + (localSec * rate).roundToInt().coerceIn(1, max(1, c.srcEnd - c.srcStart - 1))
                if (cutFrame <= c.srcStart || cutFrame >= c.srcEnd) throw IllegalStateException("分割点过靠近片段边缘")
                pushUndo(p)
                val right = StudioClip(UUID.randomUUID().toString(), cutFrame, c.srcEnd, atSec, c.gainDb, 0.0, c.fadeOutSec)
                c.srcEnd = cutFrame
                c.fadeOutSec = min(c.fadeOutSec, 0.03)
                c.fadeOutSec = 0.0
                right.fadeInSec = 0.0
                val idx = track.clips.indexOf(c)
                track.clips.add(idx + 1, right)
                return finishEdit(p)
            }
            "deleteClip" -> {
                if (p.kind != "multi") throw IllegalStateException("clip 删除仅适用于多轨工程")
                val c = clipOf(track, rate, args["clipId"]?.toString())
                pushUndo(p)
                track.clips.remove(c)
                return finishEdit(p)
            }
            "moveClip" -> {
                if (p.kind != "multi") throw IllegalStateException("clip 移动仅适用于多轨工程")
                val c = clipOf(track, rate, args["clipId"]?.toString())
                val target = (args["timelineStartSec"] as? Number)?.toDouble()
                    ?: (c.timelineStartSec + ((args["deltaSec"] as? Number)?.toDouble() ?: 0.0))
                val destId = args["targetTrackId"]?.toString()
                val dest = if (destId != null && destId.isNotEmpty() && destId != track.id) trackOf(p, destId) else track
                val dur = c.durationSec(rate)
                val pos = target.coerceIn(0.0, 24 * 3600.0)
                ensureNoOverlap(dest, rate, pos, pos + dur, c.id)
                pushUndo(p)
                if (dest === track) {
                    c.timelineStartSec = pos
                } else {
                    // 跨轨移动：把片段引用的 PCM 段复制追加到目标轨，保留时间线起点/增益/淡变，支持空轨与悬空片段
                    val moved = copyClipSegmentToTrack(track, c, dest, rate, pos)
                    track.clips.remove(c)
                    dest.clips.add(moved)
                }
                return finishEdit(p)
            }
            "duplicateClip" -> {
                if (p.kind != "multi") throw IllegalStateException("clip 复制仅适用于多轨工程")
                val c = clipOf(track, rate, args["clipId"]?.toString())
                val destId = args["targetTrackId"]?.toString()
                val dest = if (destId != null && destId.isNotEmpty()) trackOf(p, destId) else track
                val at = (args["timelineStartSec"] as? Number)?.toDouble() ?: (c.timelineStartSec + c.durationSec(rate))
                val pos = at.coerceIn(0.0, 24 * 3600.0)
                ensureNoOverlap(dest, rate, pos, pos + c.durationSec(rate), null)
                pushUndo(p)
                val copy = copyClipSegmentToTrack(track, c, dest, rate, pos)
                dest.clips.add(copy)
                return finishEdit(p)
            }
            "trimClip" -> {
                if (p.kind != "multi") throw IllegalStateException("clip 裁切仅适用于多轨工程")
                val c = clipOf(track, rate, args["clipId"]?.toString())
                val edge = args["edge"]?.toString() ?: "right"
                val newTime = (args["timeSec"] as? Number)?.toDouble() ?: throw IllegalStateException("缺少裁切时间")
                val dur = c.durationSec(rate)
                val minFrames = max(1, (rate * 0.05).roundToInt())
                pushUndo(p)
                if (edge == "left") {
                    val maxDelta = c.srcEnd - c.srcStart - minFrames
                    val prevEnd = track.clips.filter { it.id != c.id && it.timelineStartSec < c.timelineStartSec - 0.0005 }
                        .maxOfOrNull { clipEndSec(it, rate) } ?: 0.0
                    val lowerSec = maxOf(c.timelineStartSec - c.srcStart.toDouble() / rate, prevEnd)
                    val t = newTime.coerceIn(lowerSec, c.timelineStartSec + maxDelta.toDouble() / rate)
                    val deltaFrames = ((t - c.timelineStartSec) * rate).roundToInt()
                    val newSrcStart = (c.srcStart + deltaFrames).coerceIn(0, c.srcEnd - minFrames)
                    val actualStart = c.timelineStartSec + (newSrcStart - c.srcStart).toDouble() / rate
                    if (actualStart < prevEnd - 0.0005) throw IllegalStateException("左边缘不能越过前一个片段")
                    c.timelineStartSec = actualStart.coerceAtLeast(0.0)
                    c.srcStart = newSrcStart
                    c.fadeInSec = min(c.fadeInSec, c.durationSec(rate))
                } else {
                    val minEnd = c.timelineStartSec + minFrames.toDouble() / rate
                    val maxEnd = c.timelineStartSec + (c.srcEnd - c.srcStart).toDouble() / rate
                    val nextStart = track.clips.filter { it.id != c.id && it.timelineStartSec >= c.timelineStartSec + dur - 0.0005 }
                        .minOfOrNull { it.timelineStartSec } ?: Double.MAX_VALUE
                    val upper = minOf(maxEnd, nextStart)
                    val t = newTime.coerceIn(minEnd, maxOf(minEnd, upper))
                    c.srcEnd = (c.srcStart + ((t - c.timelineStartSec) * rate).roundToInt()).coerceIn(c.srcStart + minFrames, track.frames())
                    c.fadeOutSec = min(c.fadeOutSec, c.durationSec(rate))
                }
                return finishEdit(p)
            }
            "updateClip" -> {
                val c = clipOf(track, rate, args["clipId"]?.toString())
                val maxFade = c.durationSec(rate).coerceAtLeast(0.0) * 0.5
                pushUndo(p)
                (args["gainDb"] as? Number)?.let { c.gainDb = it.toDouble().coerceIn(-48.0, 24.0) }
                (args["fadeInSec"] as? Number)?.let { c.fadeInSec = it.toDouble().coerceIn(0.0, maxFade) }
                (args["fadeOutSec"] as? Number)?.let { c.fadeOutSec = it.toDouble().coerceIn(0.0, maxFade) }
                return finishEdit(p)
            }
            else -> throw IllegalStateException("不支持的编辑操作：$op")
        }
    }

    // 多轨轨道属性
    /**
     * Comping（多 take 拼接）：args.segments = [{trackId, startSec, endSec}, …]（时间线秒）。
     * 按时间顺序从各 take 取对应区间（经 clip → 源 PCM 映射、套音轨效果链与增益），
     * 相邻接缝处做交叉淡化（crossfadeMs，默认 8ms），拼成一条新音轨追加到本多轨工程。
     * 返回最新工程信息（新音轨为 tracks 的最后一条）。
     */
    fun comp(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val p = projectOf(args["id"]?.toString() ?: "")
        if (p.kind != "multi") throw IllegalStateException("拼接仅在多轨工程中可用")
        val raw = args["segments"] as? List<*> ?: throw IllegalStateException("缺少拼接片段")
        val rate = p.rate
        val outCh = p.channels.coerceIn(1, 2)
        val crossFrames = (((args["crossfadeMs"] as? Number)?.toDouble() ?: 8.0).coerceIn(0.0, 50.0) / 1000.0 * rate).toInt()
        class Seg(val t: StudioTrack, val sSec: Double, val eSec: Double)
        val segs = ArrayList<Seg>()
        for (item in raw) {
            val m = item as? Map<*, *> ?: continue
            val tid = m["trackId"]?.toString() ?: continue
            val tr = p.tracks.firstOrNull { it.id == tid && it.frames() > 0 } ?: continue
            val s0 = (m["startSec"] as? Number)?.toDouble() ?: continue
            val e0 = (m["endSec"] as? Number)?.toDouble() ?: continue
            if (e0 <= s0 + 1e-4) continue
            segs.add(Seg(tr, s0.coerceAtLeast(0.0), e0))
        }
        if (segs.isEmpty()) throw IllegalStateException("没有可拼接的片段")
        segs.sortBy { it.sSec }
        // 去掉重叠：后一片段起点不早于前一片段终点；空区间丢弃
        var prevEnd = 0.0
        val cleaned = ArrayList<Seg>()
        for (sg in segs) {
            val s1 = max(sg.sSec, prevEnd)
            if (sg.eSec - s1 > 0.01) {
                cleaned.add(Seg(sg.t, s1, sg.eSec))
                prevEnd = sg.eSec
            }
        }
        if (cleaned.isEmpty()) throw IllegalStateException("拼接片段互相重叠，没有可用区间")
        val totalStart = cleaned.first().sSec
        val totalEnd = cleaned.last().eSec
        val totalFrames = ((totalEnd - totalStart) * rate).roundToInt().coerceAtLeast(1)
        val acc = FloatArray(totalFrames * outCh)
        val effCache = HashMap<String, ShortArray>()
        for ((idx, sg) in cleaned.withIndex()) {
            val t = sg.t
            t.ensureClips(rate)
            val eff = effCache.getOrPut(t.id) { if (t.chain.isEmpty()) t.pcm else StudioDsp.applyChain(t.pcm, t.channels, rate, t.chain) }
            val tFrames = StudioDsp.framesOf(eff, t.channels)
            val gain = 10.0.pow(t.gainDb / 20.0)
            val segTL0 = (sg.sSec * rate).roundToInt()
            val segTL1 = (sg.eSec * rate).roundToInt()
            val len = (segTL1 - segTL0).coerceAtLeast(1)
            val tmp = FloatArray(len * outCh)
            for (c in t.clips) {
                val aSrc = c.srcStart.coerceIn(0, tFrames)
                val bSrc = c.srcEnd.coerceIn(aSrc, tFrames)
                if (bSrc <= aSrc) continue
                val tlStart = (c.timelineStartSec * rate).roundToInt()
                val f0 = max(aSrc, segTL0 - tlStart + aSrc)
                val f1 = min(bSrc, segTL1 - tlStart + aSrc)
                if (f1 <= f0) continue
                val cg = 10.0.pow(c.gainDb / 20.0)
                for (f in f0 until f1) {
                    val k = tlStart + (f - aSrc) - segTL0
                    if (k < 0 || k >= len) continue
                    val g = (gain * cg).toFloat()
                    val base = k * outCh
                    if (t.channels == 1) {
                        val v = (eff[f] / 32768f) * g
                        if (outCh == 1) tmp[base] += v else { tmp[base] += v; tmp[base + 1] += v }
                    } else {
                        val l = (eff[f * 2] / 32768f) * g
                        val r = (eff[f * 2 + 1] / 32768f) * g
                        if (outCh == 1) tmp[base] += (l + r) * 0.5f else { tmp[base] += l; tmp[base + 1] += r }
                    }
                }
            }
            // 接缝交叉淡化：与相邻片段紧贴时端点做淡入/淡出
            val prev = if (idx > 0) cleaned[idx - 1] else null
            val next = if (idx + 1 < cleaned.size) cleaned[idx + 1] else null
            val cf = crossFrames.coerceAtMost(len / 2)
            val fadeIn = if (prev != null && kotlin.math.abs(prev.eSec - sg.sSec) < 0.002 && cf > 0) cf else 0
            val fadeOut = if (next != null && kotlin.math.abs(next.sSec - sg.eSec) < 0.002 && cf > 0) cf else 0
            val outOff = ((sg.sSec - totalStart) * rate).roundToInt()
            for (k in 0 until len) {
                var w = 1f
                if (fadeIn > 0 && k < fadeIn) w *= (k + 1).toFloat() / (fadeIn + 1).toFloat()
                if (fadeOut > 0 && k >= len - fadeOut) w *= (len - k).toFloat() / (fadeOut + 1).toFloat()
                val oFrame = outOff + k
                if (oFrame < 0 || oFrame >= totalFrames) continue
                val src = k * outCh
                val dst = oFrame * outCh
                for (ch in 0 until outCh) acc[dst + ch] += tmp[src + ch] * w
            }
        }
        val out = ShortArray(totalFrames * outCh)
        for (i in out.indices) {
            out[i] = (acc[i].coerceIn(-1f, 1f) * 32767f).roundToInt().coerceIn(-32768, 32767).toShort()
        }
        pushUndo(p)
        val track = StudioTrack(
            id = UUID.randomUUID().toString(),
            name = args["name"]?.toString()?.trim()?.takeIf { it.isNotEmpty() } ?: "拼接音轨",
            pcm = out,
            channels = outCh,
            offsetSec = totalStart,
            sourceName = "Comping 拼接（${cleaned.size} 段）",
        )
        track.ensureClips(rate)
        p.tracks.add(track)
        return finishEdit(p)
    }

    fun updateTrack(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val p = projectOf(args["id"]?.toString() ?: "")
        val t = trackOf(p, args["trackId"]?.toString())
        pushUndo(p)
        args["name"]?.toString()?.trim()?.takeIf { it.isNotEmpty() }?.let { t.name = sanitizeName(it, t.name) }
        (args["offsetSec"] as? Number)?.let { t.offsetSec = it.toDouble().coerceIn(0.0, 24 * 3600.0) }
        (args["gainDb"] as? Number)?.let { t.gainDb = it.toDouble().coerceIn(-48.0, 24.0) }
        (args["pan"] as? Number)?.let { t.pan = it.toDouble().coerceIn(-1.0, 1.0) }
        (args["mute"] as? Boolean)?.let { t.mute = it }
        (args["solo"] as? Boolean)?.let { t.solo = it }
        if (args.containsKey("chain")) {
            val raw = args["chain"]
            t.chain = if (raw is Map<*, *> && raw.isNotEmpty()) deepCopyMap(raw as Map<String, Any?>) else emptyMap()
        }
        if (args.containsKey("busId")) {
            val bid = args["busId"]?.toString()?.trim() ?: ""
            t.busId = if (bid.isNotEmpty() && p.buses.any { it.id == bid }) bid else ""
        }
        if (args.containsKey("scSourceId")) {
            val sid = args["scSourceId"]?.toString()?.trim() ?: ""
            t.scSourceId = if (sid.isNotEmpty() && sid != t.id && p.tracks.any { it.id == sid }) sid else ""
        }
        (args["scAmountDb"] as? Number)?.let { t.scAmountDb = it.toDouble().coerceIn(0.0, 36.0) }
        if (args.containsKey("spaceOn")) t.spaceOn = args["spaceOn"] == true
        (args["azimuth"] as? Number)?.let { t.azimuth = it.toDouble().coerceIn(-180.0, 180.0) }
        (args["distance"] as? Number)?.let { t.distance = it.toDouble().coerceIn(0.0, 1.0) }
        if (args.containsKey("autoVol")) {
            t.autoVol = parseAutoVolList(args["autoVol"])
        }
        return finishEdit(p)
    }

    /** 新建 / 修改 / 删除分组总线。action: "upsert" | "delete"；总线 id 由调用方生成（删除时作参数）。 */
    fun updateBus(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val p = projectOf(args["id"]?.toString() ?: "")
        pushUndo(p)
        val action = args["action"]?.toString() ?: "upsert"
        val bid = args["busId"]?.toString()?.trim() ?: ""
        if (action == "delete") {
            p.buses.removeAll { it.id == bid }
            for (t in p.tracks) if (t.busId == bid) t.busId = ""
        } else {
            if (bid.isEmpty()) throw IllegalStateException("缺少总线 id")
            val existing = p.buses.firstOrNull { it.id == bid }
            if (existing == null) {
                if (p.buses.size >= 6) throw IllegalStateException("最多 6 条分组总线")
                val name = args["name"]?.toString()?.trim()?.takeIf { it.isNotEmpty() } ?: "总线 ${p.buses.size + 1}"
                p.buses.add(StudioBus(bid, sanitizeName(name, name), (args["gainDb"] as? Number)?.toDouble()?.coerceIn(-48.0, 24.0) ?: 0.0, args["mute"] == true))
            } else {
                args["name"]?.toString()?.trim()?.takeIf { it.isNotEmpty() }?.let { existing.name = sanitizeName(it, existing.name) }
                (args["gainDb"] as? Number)?.let { existing.gainDb = it.toDouble().coerceIn(-48.0, 24.0) }
                (args["mute"] as? Boolean)?.let { existing.mute = it }
            }
        }
        stopPreview()
        return finishEdit(p)
    }

    /** 混音台一次性提交多条音轨的电平/声像/静音/独奏：只占一条撤销记录、只触发一次重渲染。 */
    fun updateMix(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val p = projectOf(args["id"]?.toString() ?: "")
        val list = (args["tracks"] as? List<*>)?.filterIsInstance<Map<*, *>>() ?: emptyList()
        if (list.isEmpty()) throw IllegalStateException("没有可应用的混音设置")
        pushUndo(p)
        for (row in list) {
            val tid = row["id"]?.toString() ?: continue
            val t = p.tracks.firstOrNull { it.id == tid } ?: continue
            (row["gainDb"] as? Number)?.let { t.gainDb = it.toDouble().coerceIn(-48.0, 24.0) }
            (row["pan"] as? Number)?.let { t.pan = it.toDouble().coerceIn(-1.0, 1.0) }
            if (row.containsKey("spaceOn")) t.spaceOn = row["spaceOn"] == true
            (row["azimuth"] as? Number)?.let { t.azimuth = it.toDouble().coerceIn(-180.0, 180.0) }
            (row["distance"] as? Number)?.let { t.distance = it.toDouble().coerceIn(0.0, 1.0) }
            (row["mute"] as? Boolean)?.let { t.mute = it }
            (row["solo"] as? Boolean)?.let { t.solo = it }
        }
        stopPreview()
        return finishEdit(p)
    }

    fun removeTrack(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val p = projectOf(args["id"]?.toString() ?: "")
        if (p.kind != "multi") throw IllegalStateException("单轨工程不能删除唯一音轨")
        val t = trackOf(p, args["trackId"]?.toString())
        if (p.tracks.size <= 1) throw IllegalStateException("多轨工程至少保留 1 条音轨；可改为静音")
        pushUndo(p)
        p.tracks.remove(t)
        return finishEdit(p)
    }

    fun commitSingleToTrack(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val single = projectOf(args["id"]?.toString() ?: "")
        val originId = single.originMultiId ?: throw IllegalStateException("当前不是从多轨音轨进入的编辑工程")
        val multi = projects[originId] ?: run {
            val folder = single.originMultiFolder ?: throw IllegalStateException("找不到原多轨工程")
            val dir = resolveProjectDir(ctx, folder)
            parseProjectJson(ctx, dir, folder).also { projects[it.id] = it }
        }
        val track = trackOf(multi, single.originTrackId)
        val src = single.tracks.firstOrNull() ?: throw IllegalStateException("单轨工程为空")
        if (multi.rate != single.rate) throw IllegalStateException("工程采样率不一致，无法写回多轨")
        pushUndo(multi)
        track.pcm = if (track.channels == 2 && src.channels == 1) {
            val out = ShortArray(src.pcm.size * 2)
            for (i in src.pcm.indices) { out[i * 2] = src.pcm[i]; out[i * 2 + 1] = src.pcm[i] }
            out
        } else if (track.channels == src.channels) {
            src.pcm.copyOf()
        } else if (track.channels == 1 && src.channels == 2) {
            val frames = StudioDsp.framesOf(src.pcm, 2)
            ShortArray(frames) { f -> ((src.pcm[f * 2].toInt() + src.pcm[f * 2 + 1].toInt()) / 2).toShort() }
        } else src.pcm.copyOf()
        track.name = src.name
        track.sourceName = "${src.name}（单轨处理后）"
        // 更新多轨工程工作文件
        val info = finishEdit(multi)
        return mapOf("ok" to true, "multi" to info, "single" to projectInfo(single))
    }

    // -----------------------------------------------------------------------
    // 导出（单轨/多轨混音/分轨/多声道）
    // -----------------------------------------------------------------------
    private fun renderMixAtRate(p: StudioProject, startSec: Double, endSec: Double, outCh: Int): ShortArray {
        val rate = p.rate
        val totalFrames = max(1, (totalDurationSec(p) * rate).roundToInt())
        val s = (startSec * rate).roundToInt().coerceIn(0, totalFrames)
        val e = (endSec * rate).roundToInt().coerceIn(s, totalFrames)
        val frames = e - s
        if (frames <= 0) throw IllegalStateException("导出时间范围为空")
        val acc = FloatArray(frames * outCh)
        val busBuf = HashMap<String, FloatArray>()
        val anySolo = p.tracks.any { it.solo }
        for (t in p.tracks) {
            if (t.mute) continue
            if (anySolo && !t.solo) continue
            val tFrames = t.frames()
            if (tFrames <= 0) continue
            t.ensureClips(rate)
            // 非破坏音轨效果链：对整条源 PCM 统一处理后再按片段引用混音，保证切分片段之间效果连续
            val effPcm = if (t.chain.isEmpty()) t.pcm else StudioDsp.applyChain(t.pcm, t.channels, rate, t.chain)
            val gain = 10.0.pow(t.gainDb / 20.0)
            // 空间定位：开启后以「方位角」做等功率声像，并叠加距离衰减与空气吸收低通（距离越远高频越暗）
            val space = t.spaceOn
            val theta = if (space) (t.azimuth.coerceIn(-180.0, 180.0) + 180.0) / 360.0 * PI else (t.pan.coerceIn(-1.0, 1.0) + 1.0) * PI / 4.0
            val gl = cos(theta).toFloat() * 1.41421356f
            val gr = sin(theta).toFloat() * 1.41421356f
            val sDist = if (space) t.distance.coerceIn(0.0, 1.0) else 0.0
            val sGain = 10.0.pow(-18.0 * sDist / 20.0).toFloat()
            val sAlpha = if (sDist > 0.001) (1.0 - kotlin.math.exp(-2.0 * PI * (20000.0 * Math.pow(0.12, sDist)) / rate)).toFloat() else 1f
            var sLpL = 0f
            var sLpR = 0f
            // 分组总线：成员轨先汇入总线缓冲，全部轨处理完后再把总线（含总线增益）并入主输出
            val dst: FloatArray = if (t.busId.isNotEmpty() && p.buses.any { it.id == t.busId }) {
                busBuf.getOrPut(t.busId) { FloatArray(frames * outCh) }
            } else acc
            // 侧链：按触发源音轨的时间线信号生成逐帧闪避增益
            val scArr: FloatArray? = if (t.scSourceId.isNotEmpty() && t.scAmountDb > 0.0) {
                val key = p.tracks.firstOrNull { it.id == t.scSourceId && it.frames() > 0 }
                if (key != null && key.id != t.id) sidechainGain(p, s, frames, t.scAmountDb, key) else null
            } else null
            val autoPts = t.autoVol
            for (c in t.clips) {
                val clipStart = c.timelineStartSec
                val aSrc = c.srcStart.coerceIn(0, tFrames)
                val bSrc = c.srcEnd.coerceIn(aSrc, tFrames)
                if (bSrc <= aSrc) continue
                val tlStartFrame = (clipStart * rate).roundToInt()
                // 时间线帧 f_tl = tlStartFrame + (f_src - aSrc)，因此可见源帧窗口要整体平移 aSrc
                val f0 = max(aSrc, s - tlStartFrame + aSrc)
                val f1 = min(bSrc, e - tlStartFrame + aSrc)
                if (f1 <= f0) continue
                val fadeInFrames = (c.fadeInSec.coerceAtLeast(0.0) * rate).toInt()
                val fadeOutFrames = (c.fadeOutSec.coerceAtLeast(0.0) * rate).toInt()
                val cg = 10.0.pow(c.gainDb / 20.0).toFloat()
                for (f in f0 until f1) {
                    val outFrame = tlStartFrame + (f - aSrc) - s
                    if (outFrame < 0 || outFrame >= frames) continue
                    var env = cg
                    val lf = f - aSrc
                    if (fadeInFrames > 0 && lf < fadeInFrames) env *= (lf.toFloat() / fadeInFrames)
                    val remain = bSrc - 1 - f
                    if (fadeOutFrames > 0 && remain < fadeOutFrames) env *= (remain.toFloat() / fadeOutFrames).coerceAtLeast(0f)
                    env *= gain.toFloat()
                    if (autoPts.isNotEmpty()) env *= autoGainAt(autoPts, (tlStartFrame + (f - aSrc)).toDouble() / rate).toFloat()
                    if (scArr != null) env *= scArr[outFrame]
                    val base = outFrame * outCh
                    if (t.channels == 1) {
                        var v = (effPcm[f] / 32768f) * env
                        if (space) {
                            sLpL += sAlpha * (v - sLpL)
                            v = sLpL * sGain
                        }
                        if (outCh == 1) dst[base] += v else { dst[base] += v * gl; dst[base + 1] += v * gr }
                    } else {
                        val l = (effPcm[f * 2] / 32768f) * env
                        val r = (effPcm[f * 2 + 1] / 32768f) * env
                        if (space) {
                            // 立体声轨做点声源定位：先合并为单声道再按方位角声像
                            var m = (l + r) * 0.5f
                            sLpL += sAlpha * (m - sLpL)
                            m = sLpL * sGain
                            if (outCh == 1) dst[base] += m else { dst[base] += m * gl; dst[base + 1] += m * gr }
                        } else if (outCh == 1) dst[base] += (l + r) * 0.5f else { dst[base] += l * gl; dst[base + 1] += r * gr }
                    }
                }
            }
        }
        // 分组总线汇总到主输出
        for (b in p.buses) {
            if (b.mute) continue
            val buf = busBuf[b.id] ?: continue
            val bg = 10.0.pow(b.gainDb / 20.0).toFloat()
            for (i in acc.indices) acc[i] += buf[i] * bg
        }
        val out = ShortArray(frames * outCh)
        val limit = 0.96f
        for (i in acc.indices) {
            var v = acc[i]
            if (v > limit) v = (limit + (1f - limit) * kotlin.math.tanh(((v - limit) / (1f - limit)).toDouble()).toFloat())
            if (v < -limit) v = (-limit - (1f - limit) * kotlin.math.tanh(((-v - limit) / (1f - limit)).toDouble()).toFloat())
            out[i] = (v.coerceIn(-1f, 1f) * 32767f).roundToInt().coerceIn(-32768, 32767).toShort()
        }
        return out
    }

    /**
     * 侧链闪避增益：把触发源音轨混成单声道时间线 → 峰值包络（attack 5ms / release 120ms）→
     * 超过 -20 dBFS 视为满触发 → 增益 = 10^(-depthDb × env / 20)。返回长度 frames 的线性增益。
     */
    private fun sidechainGain(p: StudioProject, s: Int, frames: Int, depthDb: Double, key: StudioTrack): FloatArray {
        val rate = p.rate
        val out = FloatArray(frames) { 1f }
        if (depthDb <= 0.0) return out
        val totalSec = totalDurationSec(p)
        val sSec = s.toDouble() / rate
        val eSec = min((s + frames).toDouble() / rate, totalSec)
        val mono: ShortArray = try {
            if (eSec > sSec) renderTrackTimeline(p, key, sSec, eSec, 1) else ShortArray(0)
        } catch (_: Throwable) {
            ShortArray(0)
        }
        val aAtk = kotlin.math.exp(-1.0 / (0.005 * rate))
        val aRel = kotlin.math.exp(-1.0 / (0.12 * rate))
        val thr = 0.10 // ≈ -20 dBFS：触发源超过该电平即满深度闪避
        val depth = depthDb.coerceIn(0.0, 36.0)
        var cur = 0.0
        for (i in 0 until frames) {
            val x = if (i < mono.size) abs(mono[i] / 32768.0) else 0.0
            cur = if (x > cur) aAtk * cur + (1 - aAtk) * x else aRel * cur + (1 - aRel) * x
            val g = (cur / thr).coerceIn(0.0, 1.0)
            out[i] = 10.0.pow(-depth * g / 20.0).toFloat()
        }
        return out
    }

    private fun renderTrackTimeline(p: StudioProject, t: StudioTrack, startSec: Double, endSec: Double, outCh: Int): ShortArray {
        val rate = p.rate
        val totalFrames = max(1, (totalDurationSec(p) * rate).roundToInt())
        val s = (startSec * rate).roundToInt().coerceIn(0, totalFrames)
        val e = (endSec * rate).roundToInt().coerceIn(s, totalFrames)
        val frames = e - s
        if (frames <= 0) throw IllegalStateException("导出时间范围为空")
        val acc = FloatArray(frames * max(1, outCh))
        t.ensureClips(rate)
        val effPcm = if (t.chain.isEmpty()) t.pcm else StudioDsp.applyChain(t.pcm, t.channels, rate, t.chain)
        val tFrames = StudioDsp.framesOf(effPcm, t.channels)
        val gain = 10.0.pow(t.gainDb / 20.0)
        val spaceT = t.spaceOn
        val theta = if (spaceT) (t.azimuth.coerceIn(-180.0, 180.0) + 180.0) / 360.0 * PI else (t.pan.coerceIn(-1.0, 1.0) + 1.0) * PI / 4.0
        val gl = cos(theta) * 1.41421356
        val gr = sin(theta) * 1.41421356
        val sDist = if (spaceT) t.distance.coerceIn(0.0, 1.0) else 0.0
        val sGain = 10.0.pow(-18.0 * sDist / 20.0)
        val sAlpha = if (sDist > 0.001) 1.0 - kotlin.math.exp(-2.0 * PI * (20000.0 * Math.pow(0.12, sDist)) / rate) else 1.0
        var sLp = 0.0
        for (c in t.clips) {
            val aSrc = c.srcStart.coerceIn(0, tFrames)
            val bSrc = c.srcEnd.coerceIn(aSrc, tFrames)
            if (bSrc <= aSrc) continue
            val tlStart = (c.timelineStartSec * rate).roundToInt()
            val f0 = max(aSrc, s - tlStart + aSrc)
            val f1 = min(bSrc, e - tlStart + aSrc)
            if (f1 <= f0) continue
            val fadeInFrames = (c.fadeInSec.coerceAtLeast(0.0) * rate).toInt()
            val fadeOutFrames = (c.fadeOutSec.coerceAtLeast(0.0) * rate).toInt()
            val cg = 10.0.pow(c.gainDb / 20.0)
            for (f in f0 until f1) {
                val outFrame = tlStart + (f - aSrc) - s
                if (outFrame < 0 || outFrame >= frames) continue
                var env = cg * gain
                if (t.autoVol.isNotEmpty()) env *= autoGainAt(t.autoVol, (tlStart + (f - aSrc)).toDouble() / rate)
                val lf = f - aSrc
                if (fadeInFrames > 0 && lf < fadeInFrames) env *= lf.toDouble() / fadeInFrames
                val remain = bSrc - 1 - f
                if (fadeOutFrames > 0 && remain < fadeOutFrames) env *= remain.toDouble() / fadeOutFrames
                if (t.channels == 1) {
                    var v = effPcm[f] * env
                    if (spaceT) {
                        sLp += sAlpha * (v - sLp)
                        v = sLp * sGain
                    }
                    if (outCh == 1) {
                        acc[outFrame] += v.toFloat()
                    } else {
                        acc[outFrame * outCh] += (v * gl).toFloat()
                        acc[outFrame * outCh + 1] += (v * gr).toFloat()
                    }
                } else {
                    val l = effPcm[f * 2] * env
                    val r = effPcm[f * 2 + 1] * env
                    if (spaceT) {
                        var m = (l + r) * 0.5
                        sLp += sAlpha * (m - sLp)
                        m = sLp * sGain
                        if (outCh == 1) {
                            acc[outFrame] += m.toFloat()
                        } else {
                            acc[outFrame * outCh] += (m * gl).toFloat()
                            acc[outFrame * outCh + 1] += (m * gr).toFloat()
                        }
                    } else if (outCh == 1) {
                        acc[outFrame] += ((l + r) * 0.5).toFloat()
                    } else {
                        acc[outFrame * outCh] += (l * gl).toFloat()
                        acc[outFrame * outCh + 1] += (r * gr).toFloat()
                    }
                }
            }
        }
        val out = ShortArray(frames * outCh)
        for (i in out.indices) {
            out[i] = (acc[i] * 32767f).roundToInt().coerceIn(-32768, 32767).toShort()
        }
        return out
    }

    /** 多声道（每轨 1 通道，时间对齐、含增益与偏移；按静音/独奏规则筛选参与音轨）。 */
    private fun renderMultichannel(p: StudioProject, startSec: Double, endSec: Double, selected: List<StudioTrack>): ShortArray {
        val rate = p.rate
        val chN = selected.size
        val totalFrames = max(1, (totalDurationSec(p) * rate).roundToInt())
        val s = (startSec * rate).roundToInt().coerceIn(0, totalFrames)
        val e = (endSec * rate).roundToInt().coerceIn(s, totalFrames)
        val frames = e - s
        if (frames <= 0) throw IllegalStateException("导出时间范围为空")
        val out = ShortArray(frames * chN)
        selected.forEachIndexed { ci, t ->
            t.ensureClips(rate)
            val effPcm = if (t.chain.isEmpty()) t.pcm else StudioDsp.applyChain(t.pcm, t.channels, rate, t.chain)
            val tFrames = StudioDsp.framesOf(effPcm, t.channels)
            val gain = 10.0.pow(t.gainDb / 20.0).toFloat()
            for (c in t.clips) {
                val aSrc = c.srcStart.coerceIn(0, tFrames)
                val bSrc = c.srcEnd.coerceIn(aSrc, tFrames)
                if (bSrc <= aSrc) continue
                val tlStart = (c.timelineStartSec * rate).roundToInt()
                val f0 = max(aSrc, s - tlStart + aSrc)
                val f1 = min(bSrc, e - tlStart + aSrc)
                if (f1 <= f0) continue
                val fadeIn = (c.fadeInSec.coerceAtLeast(0.0) * rate).toInt()
                val fadeOut = (c.fadeOutSec.coerceAtLeast(0.0) * rate).toInt()
                val cg = 10.0.pow(c.gainDb / 20.0).toFloat()
                for (f in f0 until f1) {
                    val outFrame = tlStart + (f - aSrc) - s
                    if (outFrame < 0 || outFrame >= frames) continue
                    var env = cg * gain
                    val lf = f - aSrc
                    if (fadeIn > 0 && lf < fadeIn) env *= lf.toFloat() / fadeIn
                    val remain = bSrc - 1 - f
                    if (fadeOut > 0 && remain < fadeOut) env *= remain.toFloat() / fadeOut
                    val mono = if (t.channels == 1) effPcm[f].toFloat() else (effPcm[f * 2].toFloat() + effPcm[f * 2 + 1].toFloat()) * 0.5f
                    out[outFrame * chN + ci] = (mono * env).coerceIn(-32768f, 32767f).roundToInt().toShort()
                }
            }
        }
        return out
    }

    private fun resampleFixedChannels(pcm: ShortArray, ch: Int, srcRate: Int, dstRate: Int): ShortArray {
        if (ch <= 0) return ShortArray(0)
        if (srcRate == dstRate) return pcm
        val srcFrames = StudioDsp.framesOf(pcm, ch)
        if (srcFrames <= 0) return ShortArray(0)
        val dstFrames = max(1, (srcFrames.toDouble() * dstRate / srcRate).roundToInt())
        val out = ShortArray(dstFrames * ch)
        val step = if (dstFrames > 1) (srcFrames - 1).toDouble() / (dstFrames - 1) else 0.0
        for (i in 0 until dstFrames) {
            val pos = i * step
            val i0 = floor(pos).toInt().coerceIn(0, srcFrames - 1)
            val i1 = min(srcFrames - 1, i0 + 1)
            val fr = pos - floor(pos)
            for (c in 0 until ch) {
                val v = pcm[i0 * ch + c] * (1 - fr) + pcm[i1 * ch + c] * fr
                out[i * ch + c] = v.roundToInt().coerceIn(-32768, 32767).toShort()
            }
        }
        return out
    }

    private fun encodeToFile(tmp: File, pcm: ShortArray, ch: Int, rate: Int, container: String, bits: Int, bitrate: Int) {
        val writer = AudioLab.writerFor(tmp, container, rate, ch, bits, bitrate)
        try {
            val float = StudioDsp.toFloat(pcm)
            val frames = float.size / ch
            var pos = 0
            while (pos < frames) {
                val n = min(4096, frames - pos)
                val block = float.copyOfRange(pos * ch, (pos + n) * ch)
                val bytes = PcmPacker.pack(block, n, ch, bits, bits == 32 && container == "pcm")
                writer.writePcm(bytes, 0, bytes.size)
                pos += n
            }
            writer.finish()
        } catch (t: Throwable) {
            try { writer.finish() } catch (_: Throwable) { }
            throw t
        }
    }

    fun export(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        stopPreview()
        val p = projectOf(args["id"]?.toString() ?: "")
        val container = (args["container"]?.toString() ?: "wav").lowercase(Locale.US)
        val reqRate = (args["sampleRate"] as? Number)?.toInt() ?: p.rate
        val reqBits = (args["bitDepth"] as? Number)?.toInt() ?: 24
        val reqBitrate = (args["bitrateKbps"] as? Number)?.toInt() ?: 192
        val scope = args["scope"]?.toString() ?: "mix" // mix | tracks
        val multiMode = args["multiMode"]?.toString() ?: "stereo" // stereo | mono | multichannel
        val reqCh = ((args["channels"] as? Number)?.toInt() ?: 2).coerceIn(1, 2)
        val startSec = ((args["startSec"] as? Number)?.toDouble() ?: 0.0).coerceAtLeast(0.0)
        val endSec = (args["endSec"] as? Number)?.toDouble() ?: totalDurationSec(p)
        if (endSec <= startSec + 1e-4) throw IllegalStateException("导出范围为空")
        val targetRate = if (container == "ogg") 48000 else reqRate
        val targetBits = if (container in listOf("flac", "m4a", "aac", "mp3", "ogg")) 16 else reqBits
        AudioLab.validateTarget(container, targetRate, targetBits, reqBitrate)

        // 渲染清单：name + pcm + channels
        class Item(val name: String, val pcm: ShortArray, val channels: Int)
        val items = ArrayList<Item>()
        val anySolo = p.tracks.any { it.solo }
        val audible = p.tracks.filter { !it.mute && (!anySolo || it.solo) }

        if (scope == "tracks") {
            if (p.kind == "single") {
                val tr = p.tracks.first()
                val pcm = renderTrackTimeline(p, tr, startSec, endSec, reqCh)
                items.add(Item(tr.name, pcm, reqCh))
            } else {
                if (p.tracks.isEmpty()) throw IllegalStateException("工程中没有音轨")
                p.tracks.forEachIndexed { i, tr ->
                    val pcm = renderTrackTimeline(p, tr, startSec, endSec, reqCh)
                    items.add(Item("${i + 1}.${tr.name}", pcm, reqCh))
                }
            }
        } else if (p.kind == "multi" && multiMode == "multichannel") {
            if (container != "wav") throw IllegalStateException("多声道（每轨一通道）导出仅支持 WAV；其他格式请选择立体声或单声道混音")
            if (audible.isEmpty()) throw IllegalStateException("当前静音/独奏设置下没有可导出的音轨")
            if (audible.size > 8) throw IllegalStateException("多声道导出最多支持 8 条音轨（当前 ${audible.size} 条）")
            val pcm = renderMultichannel(p, startSec, endSec, audible)
            items.add(Item("${p.name}_${audible.size}声道", pcm, audible.size))
        } else {
            var outCh = reqCh
            if (p.kind == "multi" && multiMode == "mono") outCh = 1
            val pcm = if (p.kind == "single") {
                val tr = p.tracks.firstOrNull() ?: throw IllegalStateException("工程为空")
                renderTrackTimeline(p, tr, startSec, endSec, outCh)
            } else {
                renderMixAtRate(p, startSec, endSec, outCh)
            }
            items.add(Item("${p.name}_混音", pcm, outCh))
        }

        val stamp = stamp()
        val folder = AudioLab.uniqueFolder("导出", "${sanitizeName(p.name, "工程")}-处理-$stamp")
        val relDir = "声镜/导出/$folder"
        val tmpDir = File(ctx.cacheDir, "studio_export").apply { mkdirs() }
        val outFiles = ArrayList<Map<String, Any?>>()
        try {
            items.forEachIndexed { idx, item ->
                val outCh = item.channels
                // 多声道 WAV 用固定通道重采样；1/2 声道可直接用 convertFormat
                val converted = if (outCh <= 2) {
                    StudioDsp.convertFormat(item.pcm, item.channels, p.rate, outCh, targetRate)
                } else {
                    resampleFixedChannels(item.pcm, outCh, p.rate, targetRate)
                }
                val tmp = File(tmpDir, "exp_${idx}_${UUID.randomUUID()}.${AudioLab.targetExt(container)}")
                try {
                    encodeToFile(tmp, converted, outCh, targetRate, container, targetBits, reqBitrate)
                    val kbps = if (container in listOf("m4a", "aac", "mp3", "ogg")) "_${reqBitrate}kbps" else ""
                    val chTxt = if (outCh > 2) "_${outCh}ch" else ""
                    val name = "${item.name}_${container.uppercase(Locale.US)}_${targetRate / 1000.0}kHz_${targetBits}bit${kbps}${chTxt}.${AudioLab.targetExt(container)}".replace(".0kHz", "kHz")
                    val clean = AudioLab.sanitize(name, "导出.${AudioLab.targetExt(container)}", 96)
                    val saved = AudioLab.saveToDownloads(ctx, relDir, clean, AudioLab.targetMime(container), tmp)
                    outFiles.add(mapOf("name" to clean, "path" to saved.first, "bytes" to tmp.length(), "channels" to outCh))
                } finally {
                    try { tmp.delete() } catch (_: Throwable) { }
                }
            }
        } catch (t: Throwable) {
            throw IllegalStateException("导出失败：${t.message ?: "未知错误"}")
        }
        return mapOf(
            "ok" to true,
            "folder" to "Download/$relDir",
            "files" to outFiles,
            "count" to outFiles.size,
            "container" to container,
            "sampleRate" to targetRate,
            "bitDepth" to targetBits,
            "bitrateKbps" to reqBitrate,
            "channels" to (outFiles.firstOrNull()?.get("channels") ?: reqCh),
        )
    }

    // -----------------------------------------------------------------------
    // 自动母带 / 自动混音（纯规则 + 现有 DSP，可撤销可 A/B）
    // -----------------------------------------------------------------------

    /** 轨道角色归类：优先按轨道名，无标签时用 crest factor 粗判（瞬态密集→鼓、持续→氛围）。 */
    private fun guessRole(name: String, crestDb: Double): String {
        val n = name.lowercase(Locale.US)
        return when {
            n.contains("vocal") || n.contains("voice") || n.contains("唱") || n.contains("人声") || n.contains("主唱") -> "vocal"
            n.contains("drum") || n.contains("鼓") || n.contains("perc") || n.contains("打击") || n.contains("beat") || n.contains("kick") || n.contains("snare") || n.contains("hat") -> "drum"
            n.contains("bass") || n.contains("贝斯") || n.contains("低音") || n.contains("贝司") -> "bass"
            n.contains("guitar") || n.contains("吉他") -> "guitar"
            n.contains("piano") || n.contains("钢琴") || n.contains("keys") || n.contains("键盘") || n.contains("synth") || n.contains("合成") -> "keys"
            n.contains("pad") || n.contains("氛围") || n.contains("string") || n.contains("弦") || n.contains("ambient") || n.contains("choir") || n.contains("合唱") -> "pad"
            else -> if (crestDb > 15.0) "drum" else if (crestDb < 8.0) "pad" else "other"
        }
    }

    /** 自动母带：测量 → 增益/真峰值限幅/抖动 → 收敛到目标响度与峰值，输出成品 WAV + A/B 参考。 */
    fun autoMaster(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        stopPreview()
        val p = projectOf(args["id"]?.toString() ?: "")
        val targetLufs = (args["targetLufs"] as? Number)?.toDouble() ?: -14.0
        val targetPeak = (args["targetPeak"] as? Number)?.toDouble() ?: -1.0
        val character = args["character"]?.toString() ?: "balanced"
        val rate = p.rate
        val total = totalDurationSec(p)
        if (total <= 0.05) throw IllegalStateException("工程太短，无法母带")
        val ch = 2

        // 1) 渲染混音（多轨混音 / 单轨处理）
        val raw: ShortArray = if (p.kind == "multi") {
            renderMixAtRate(p, 0.0, total, ch)
        } else {
            val tr = p.tracks.firstOrNull() ?: throw IllegalStateException("工程为空")
            renderTrackTimeline(p, tr, 0.0, total, ch)
        }

        // 2) 测量原始响度
        val before = StudioDsp.loudnessReport(raw, ch, rate)
        val beforeLufs = (before["integratedLufs"] as? Number)?.toDouble() ?: -70.0

        // 3) 构造母带链：可选目标曲线（warm/open）→ 增益 → 真峰值限幅 → TPDF 抖动
        fun buildChain(gainDb: Double): Map<String, Any?> {
            val c = defaultChain()
            c["gainDb"] = gainDb.coerceIn(-24.0, 24.0)
            c["limiter"] = linkedMapOf<String, Any?>(
                "enabled" to true,
                "ceilingDb" to targetPeak.coerceIn(-12.0, 0.0),
                "releaseMs" to 100.0,
                "lookaheadMs" to 4.0,
                "truePeak" to true,
                "inputGainDb" to 0.0,
            )
            c["dither"] = true
            val bands = ArrayList<Map<String, Any?>>()
            when (character) {
                "warm" -> {
                    bands.add(linkedMapOf("enabled" to true, "type" to "lowshelf", "freq" to 120.0, "gainDb" to 1.5, "q" to 0.7, "slope" to 12.0, "channel" to "stereo"))
                    bands.add(linkedMapOf("enabled" to true, "type" to "highshelf", "freq" to 9000.0, "gainDb" to -0.5, "q" to 0.7, "slope" to 12.0, "channel" to "stereo"))
                }
                "open" -> {
                    bands.add(linkedMapOf("enabled" to true, "type" to "highshelf", "freq" to 8000.0, "gainDb" to 1.2, "q" to 0.7, "slope" to 12.0, "channel" to "stereo"))
                    bands.add(linkedMapOf("enabled" to true, "type" to "lowshelf", "freq" to 100.0, "gainDb" to -0.8, "q" to 0.7, "slope" to 12.0, "channel" to "stereo"))
                }
                else -> { /* balanced：不动音色，只做响度与峰值 */ }
            }
            if (bands.isNotEmpty()) c["eq"] = linkedMapOf("enabled" to true, "bands" to bands, "outputGainDb" to 0.0)
            return c
        }

        // 4) 迭代：增益 → 限幅 → 重测 → 补增益（每次用 raw 重新处理，最多 3 轮收敛）
        var gain = targetLufs - beforeLufs
        var processed = raw
        var afterReport: Map<String, Any?> = before
        for (round in 0 until 3) {
            processed = StudioDsp.applyChain(raw, ch, rate, buildChain(gain))
            afterReport = StudioDsp.loudnessReport(processed, ch, rate)
            val afterLufs = (afterReport["integratedLufs"] as? Number)?.toDouble() ?: -70.0
            val diff = targetLufs - afterLufs
            if (kotlin.math.abs(diff) <= 0.5) break
            gain = (gain + diff).coerceIn(-24.0, 24.0)
        }

        // 5) 写母带成品（16bit，已抖动）+ A/B 参考（原始混音）
        val stamp = stamp()
        val folder = AudioLab.uniqueFolder("母带", "${sanitizeName(p.name, "工程")}-母带-$stamp")
        val relDir = "声镜/母带/$folder"
        val tmpDir = File(ctx.cacheDir, "studio_master").apply { mkdirs() }
        val outFiles = ArrayList<Map<String, Any?>>()
        try {
            val tmpM = File(tmpDir, "m_${UUID.randomUUID()}.wav")
            try {
                encodeToFile(tmpM, processed, ch, rate, "wav", 16, 192)
                val cleanM = AudioLab.sanitize("${p.name}_母带_16bit.wav", "母带.wav", 96)
                val savedM = AudioLab.saveToDownloads(ctx, relDir, cleanM, "audio/wav", tmpM)
                outFiles.add(mapOf("kind" to "master", "name" to cleanM, "path" to savedM.first, "bytes" to tmpM.length()))
            } finally { try { tmpM.delete() } catch (_: Throwable) { } }
            val tmpA = File(tmpDir, "a_${UUID.randomUUID()}.wav")
            try {
                encodeToFile(tmpA, raw, ch, rate, "wav", 16, 192)
                val cleanA = AudioLab.sanitize("${p.name}_原声参考.wav", "参考.wav", 96)
                val savedA = AudioLab.saveToDownloads(ctx, relDir, cleanA, "audio/wav", tmpA)
                outFiles.add(mapOf("kind" to "reference", "name" to cleanA, "path" to savedA.first, "bytes" to tmpA.length()))
            } finally { try { tmpA.delete() } catch (_: Throwable) { } }
        } catch (t: Throwable) {
            throw IllegalStateException("母带导出失败：${t.message ?: "未知错误"}")
        }
        return mapOf(
            "ok" to true,
            "folder" to "Download/$relDir",
            "files" to outFiles,
            "before" to before,
            "after" to afterReport,
            "gainDb" to gain,
            "targetLufs" to targetLufs,
            "targetPeak" to targetPeak,
            "character" to character,
        )
    }

    /** 自动混音：逐轨分析 → 角色归类 → 增益平衡 / 声像建议（结果可撤销、可手动改）。 */
    fun autoMix(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val p = projectOf(args["id"]?.toString() ?: "")
        if (p.kind != "multi") throw IllegalStateException("自动混音只适用于多轨工程")
        val rate = p.rate
        val total = totalDurationSec(p)
        if (total <= 0.05) throw IllegalStateException("工程太短，无法自动混音")

        data class Stat(val id: String, val name: String, val rmsDb: Double, val crestDb: Double, val role: String)

        val stats = ArrayList<Stat>()
        for (t in p.tracks) {
            if (t.mute) continue
            val pcm = renderTrackTimeline(p, t, 0.0, total, 1)
            val report = StudioDsp.loudnessReport(pcm, 1, rate)
            val rms = (report["rmsDb"] as? Number)?.toDouble() ?: -120.0
            val crest = (report["crestDb"] as? Number)?.toDouble() ?: 0.0
            stats.add(Stat(t.id, t.name, rms, crest, guessRole(t.name, crest)))
        }
        if (stats.isEmpty()) throw IllegalStateException("没有可混音的音轨")

        // 以人声（或响度最高轨）为 0 dB 参考
        val ref = stats.firstOrNull { it.role == "vocal" } ?: stats.maxByOrNull { it.rmsDb }!!
        val roleTarget = mapOf("vocal" to 0.0, "drum" to -3.0, "bass" to -4.0, "guitar" to -6.0, "keys" to -6.0, "pad" to -8.0, "other" to -6.0)
        val guitarCount = stats.count { it.role == "guitar" }
        val rows = stats.map { s ->
            val target = roleTarget[s.role] ?: -6.0
            val gainDb = (target - (s.rmsDb - ref.rmsDb)).coerceIn(-12.0, 6.0)
            val pan = when (s.role) {
                "drum", "bass", "vocal" -> 0.0
                "guitar" -> if (guitarCount > 1) 0.5 else 0.0
                "keys" -> -0.3
                else -> 0.0
            }
            linkedMapOf<String, Any?>("id" to s.id, "name" to s.name, "role" to s.role, "gainDb" to gainDb, "pan" to pan)
        }
        return mapOf("ok" to true, "tracks" to rows, "refRole" to ref.role)
    }

    // -----------------------------------------------------------------------
    // 预设（普通模式内置 + 自定义保存）
    // -----------------------------------------------------------------------
    private fun presetsFile(ctx: Context): File = File(ctx.filesDir, "studio_presets.json")

    private fun defaultBands(): List<Map<String, Any?>> {
        val freqs = doubleArrayOf(31.0, 63.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0)
        return freqs.mapIndexed { i, f ->
            linkedMapOf<String, Any?>(
                "enabled" to true,
                "type" to when (i) { 2 -> "lowshelf"; 9 -> "highshelf"; else -> "bell" },
                "freq" to f,
                "gainDb" to 0.0,
                "q" to when (i) { 2, 9 -> 0.7; else -> 1.0 },
                "slope" to 12.0,
                "channel" to "stereo",
            )
        }
    }

    internal fun defaultChain(): MutableMap<String, Any?> = linkedMapOf(
        "version" to 2,
        "highpassHz" to 0.0, "lowpassHz" to 0.0, "dehumHz" to 0.0, "gainDb" to 0.0, "stereoWidth" to 1.0,
        "dcRemove" to false, "invertPolarity" to false,
        "eq" to linkedMapOf("enabled" to false, "bands" to defaultBands(), "outputGainDb" to 0.0),
        "dehum" to linkedMapOf("enabled" to false, "baseHz" to 50.0, "harmonics" to 4.0, "q" to 30.0, "mix" to 100.0),
        "denoise" to linkedMapOf("enabled" to false, "mode" to "print", "strength" to 40.0, "reductionDb" to 18.0, "floorDb" to -40.0, "smooth" to 50.0, "mix" to 100.0, "noiseSampleStartSec" to 0.0, "noiseSampleEndSec" to 0.3),
        "declick" to linkedMapOf("enabled" to false, "thresholdDb" to -30.0, "maxWidthMs" to 1.5, "strength" to 80.0),
        "dereverb" to linkedMapOf("enabled" to false, "decay" to 50.0, "dry" to 60.0),
        "deesser" to linkedMapOf("enabled" to false, "freqHz" to 6500.0, "thresholdDb" to -28.0, "rangeDb" to 6.0, "attackMs" to 2.0, "releaseMs" to 80.0, "mode" to "split", "listen" to false),
        "center" to linkedMapOf("enabled" to false, "centerGain" to 1.0, "sideGain" to 0.0),
        "compressor" to linkedMapOf("enabled" to false, "thresholdDb" to -20.0, "ratio" to 3.0, "kneeDb" to 6.0, "attackMs" to 10.0, "releaseMs" to 120.0, "makeupDb" to 0.0, "hpfHz" to 80.0, "detector" to "rms", "mix" to 100.0),
        "gate" to linkedMapOf("enabled" to false, "thresholdDb" to -45.0, "rangeDb" to -40.0, "ratio" to 2.0, "attackMs" to 2.0, "holdMs" to 50.0, "releaseMs" to 120.0, "hysteresisDb" to 3.0),
        "limiter" to linkedMapOf("enabled" to false, "ceilingDb" to -1.0, "releaseMs" to 100.0, "lookaheadMs" to 4.0, "truePeak" to true, "inputGainDb" to 0.0),
        "chorus" to linkedMapOf("enabled" to false, "mix" to 25.0, "depthMs" to 3.0, "delayMs" to 12.0, "rateHz" to 0.8),
        "reverb" to linkedMapOf("enabled" to false, "decaySec" to 1.6, "preDelayMs" to 0.0, "damping" to 40.0, "size" to 0.5, "dryDb" to 0.0, "wetDb" to -14.0),
        "distortion" to linkedMapOf("enabled" to false, "drive" to 30.0, "tone" to 50.0, "mix" to 100.0, "mode" to "soft"),
        "delay" to linkedMapOf("enabled" to false, "timeMs" to 300.0, "feedback" to 30.0, "mix" to 25.0),
        "tremolo" to linkedMapOf("enabled" to false, "rateHz" to 5.0, "depth" to 60.0),
        "phaser" to linkedMapOf("enabled" to false, "rateHz" to 0.5, "depth" to 70.0, "feedback" to 40.0, "mix" to 40.0, "stages" to 4.0),
        "normalize" to linkedMapOf("enabled" to false, "targetDb" to -1.0),
    )

    private fun builtinPresets(): List<Map<String, Any?>> {
        fun chain(block: (MutableMap<String, Any?>) -> Unit): Map<String, Any?> {
            val c = defaultChain(); block(c); return c
        }
        fun eq(c: MutableMap<String, Any?>, low: Double, lowMid: Double, mid: Double, pres: Double, air: Double) {
            c["eq"] = linkedMapOf("enabled" to true, "lowShelfDb" to low, "lowMidDb" to lowMid, "midDb" to mid, "presenceDb" to pres, "airDb" to air)
        }
        fun comp(c: MutableMap<String, Any?>, th: Double, ratio: Double, makeup: Double) {
            c["compressor"] = linkedMapOf("enabled" to true, "thresholdDb" to th, "ratio" to ratio, "attackMs" to 10.0, "releaseMs" to 120.0, "makeupDb" to makeup)
        }
        return listOf(
            mapOf("id" to "builtin_vocal_clear", "name" to "人声清晰", "desc" to "口播/讲解：轻度低切、提亮临场感、温和压缩", "builtin" to true,
                "chain" to chain { c -> c["highpassHz"] = 80.0; eq(c, -2.0, -1.0, 1.0, 3.0, 2.0); comp(c, -20.0, 3.0, 2.0); (c["normalize"] as MutableMap<String, Any?>)["enabled"] = true }),
            mapOf("id" to "builtin_podcast", "name" to "播客访谈", "desc" to "降低浑浊、稳定响度，适合长时间说话", "builtin" to true,
                "chain" to chain { c -> c["highpassHz"] = 70.0; eq(c, -1.0, -2.0, 1.0, 2.0, 1.0); comp(c, -18.0, 2.5, 1.5); (c["normalize"] as MutableMap<String, Any?>)["enabled"] = true }),
            mapOf("id" to "builtin_bright_youth", "name" to "明亮少年感", "desc" to "提亮 1–12 kHz，收一点低频浑浊，人声更轻盈", "builtin" to true,
                "chain" to chain { c -> c["highpassHz"] = 90.0; eq(c, -1.5, -1.0, 1.5, 4.0, 4.0); comp(c, -20.0, 2.5, 1.5); (c["normalize"] as MutableMap<String, Any?>)["enabled"] = true }),
            mapOf("id" to "builtin_warm_low", "name" to "低沉磁性", "desc" to "增加 120 Hz 以下厚度与胸腔感，柔化高频", "builtin" to true,
                "chain" to chain { c -> c["highpassHz"] = 60.0; eq(c, 3.0, 1.0, 0.0, 1.0, -1.0); comp(c, -22.0, 3.0, 2.0); (c["normalize"] as MutableMap<String, Any?>)["enabled"] = true }),
            mapOf("id" to "builtin_soft_air", "name" to "温柔气声", "desc" to "轻压缩与少量小空间混响，保留气声细节", "builtin" to true,
                "chain" to chain { c -> c["highpassHz"] = 90.0; eq(c, -2.0, -1.0, 1.0, 2.0, 3.0); comp(c, -20.0, 2.0, 1.0); c["reverb"] = linkedMapOf("enabled" to true, "dryDb" to 0.0, "wetDb" to -18.0, "decaySec" to 1.2); (c["normalize"] as MutableMap<String, Any?>)["targetDb"] = -2.0; (c["normalize"] as MutableMap<String, Any?>)["enabled"] = true }),
            mapOf("id" to "builtin_denoise", "name" to "降噪干净人声", "desc" to "谱门限降噪 45% + 轻度临场感提升（建议开头留 0.3 秒环境声）", "builtin" to true,
                "chain" to chain { c -> c["highpassHz"] = 80.0; c["denoise"] = linkedMapOf("enabled" to true, "strength" to 45.0); eq(c, 0.0, 0.0, 0.5, 1.5, 0.5); (c["normalize"] as MutableMap<String, Any?>)["enabled"] = true }),
            mapOf("id" to "builtin_debackground", "name" to "除背景音（中央声道）", "desc" to "立体声 Mid/Side 保留中央人声、移除两侧背景；单声道不可用", "builtin" to true,
                "chain" to chain { c -> c["highpassHz"] = 70.0; c["center"] = linkedMapOf("enabled" to true, "centerGain" to 1.0, "sideGain" to 0.0); (c["normalize"] as MutableMap<String, Any?>)["enabled"] = true }),
            mapOf("id" to "builtin_room", "name" to "小房间混响", "desc" to "Schroeder 混响，短衰减，适合增加空间包围感", "builtin" to true,
                "chain" to chain { c -> c["highpassHz"] = 80.0; c["reverb"] = linkedMapOf("enabled" to true, "dryDb" to 0.0, "wetDb" to -13.0, "decaySec" to 1.6); (c["normalize"] as MutableMap<String, Any?>)["enabled"] = true }),
            mapOf("id" to "builtin_radio", "name" to "电台暖声", "desc" to "较明显压缩 + 低频暖度，接近电台人声质感", "builtin" to true,
                "chain" to chain { c -> c["highpassHz"] = 70.0; eq(c, 2.0, 1.0, 0.0, 1.5, 0.0); comp(c, -22.0, 4.0, 3.0); (c["normalize"] as MutableMap<String, Any?>)["enabled"] = true }),
            mapOf("id" to "builtin_normalize", "name" to "响度标准化", "desc" to "仅把峰值归一化到 -1 dBFS，不做音色染色", "builtin" to true,
                "chain" to chain { c -> (c["normalize"] as MutableMap<String, Any?>)["enabled"] = true }),
        )
    }

    private fun loadCustomPresets(ctx: Context): MutableList<MutableMap<String, Any?>> {
        val out = ArrayList<MutableMap<String, Any?>>()
        val f = presetsFile(ctx)
        if (!f.exists()) return out
        try {
            val arr = JSONArray(f.readText(Charsets.UTF_8))
            for (i in 0 until arr.length()) {
                val o = arr.optJSONObject(i) ?: continue
                out.add(fromJsonObject(o))
            }
        } catch (_: Throwable) { }
        return out
    }

    private fun fromJsonObject(o: JSONObject): MutableMap<String, Any?> {
        val m = LinkedHashMap<String, Any?>()
        val it = o.keys()
        while (it.hasNext()) {
            val k = it.next()
            val v = o.opt(k)
            m[k] = when (v) {
                is JSONObject -> fromJsonObject(v)
                is JSONArray -> List(v.length()) { i -> v.opt(i) }
                JSONObject.NULL -> null
                else -> v
            }
        }
        return m
    }

    private fun saveCustomPresets(ctx: Context, list: List<Map<String, Any?>>) {
        val arr = JSONArray()
        for (m in list) arr.put(JSONObject(m))
        presetsFile(ctx).writeText(arr.toString(2), Charsets.UTF_8)
    }

    private fun presetTags(raw: Any?): List<String> =
        (raw as? List<*>)?.mapNotNull { it?.toString()?.trim()?.takeIf { s -> s.isNotEmpty() } }?.distinct()?.take(12) ?: emptyList()

    private fun normalizedStoredPreset(raw: Map<String, Any?>): MutableMap<String, Any?> {
        val now = nowStr()
        val out = LinkedHashMap<String, Any?>(raw)
        out["builtin"] = false
        out["schemaVersion"] = (raw["schemaVersion"] as? Number)?.toInt() ?: 1
        out["category"] = raw["category"]?.toString()?.ifBlank { "自定义" } ?: "自定义"
        out["tags"] = presetTags(raw["tags"])
        out["createdAt"] = raw["createdAt"]?.toString()?.ifBlank { raw["updatedAt"]?.toString() ?: now } ?: now
        out["updatedAt"] = raw["updatedAt"]?.toString()?.ifBlank { now } ?: now
        if (out["desc"] == null) out["desc"] = "自定义预设"
        return out
    }

    fun getPresets(ctx: Context): Map<String, Any?> = mapOf(
        "ok" to true,
        "schemaVersion" to 1,
        "defaults" to defaultChain(),
        "builtin" to builtinPresets().map { p ->
            val m = LinkedHashMap<String, Any?>(p)
            m["schemaVersion"] = 1
            m["category"] = "内置"
            m["tags"] = emptyList<String>()
            m["createdAt"] = ""
            m["updatedAt"] = ""
            m
        },
        "custom" to loadCustomPresets(ctx).map { normalizedStoredPreset(it) },
    )

    fun savePreset(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val name = args["name"]?.toString()?.trim().orEmpty()
        if (name.isEmpty()) throw IllegalStateException("请输入预设名称")
        val desc = args["desc"]?.toString()?.trim().orEmpty().ifEmpty { "自定义预设" }
        val chain = chainFrom(args["chain"])
        if (chain.isEmpty()) throw IllegalStateException("预设参数为空")
        val list = loadCustomPresets(ctx).map { normalizedStoredPreset(it) }.toMutableList()
        val now = nowStr()
        val existingIdx = list.indexOfFirst { it["name"]?.toString() == name }
        val id = if (existingIdx >= 0) list[existingIdx]["id"]?.toString() ?: "custom_${UUID.randomUUID().toString().take(8)}" else "custom_${UUID.randomUUID().toString().take(8)}"
        val prev = if (existingIdx >= 0) list[existingIdx] else null
        val item = linkedMapOf<String, Any?>(
            "id" to id, "name" to name, "desc" to desc, "builtin" to false,
            "schemaVersion" to 1,
            "category" to (args["category"]?.toString()?.trim()?.ifEmpty { null } ?: prev?.get("category") ?: "自定义"),
            "tags" to presetTags(args["tags"] ?: prev?.get("tags")),
            "createdAt" to (prev?.get("createdAt")?.toString()?.ifBlank { now } ?: now),
            "updatedAt" to now,
            "chain" to chain,
        )
        if (existingIdx >= 0) list[existingIdx] = item else list.add(item)
        saveCustomPresets(ctx, list)
        return getPresets(ctx)
    }

    fun renamePreset(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val id = args["id"]?.toString() ?: throw IllegalStateException("缺少预设 ID")
        val name = args["name"]?.toString()?.trim().orEmpty()
        if (name.isEmpty()) throw IllegalStateException("请输入预设名称")
        val list = loadCustomPresets(ctx).map { normalizedStoredPreset(it) }.toMutableList()
        val idx = list.indexOfFirst { it["id"]?.toString() == id }
        if (idx < 0) throw IllegalStateException("预设不存在，可能已被删除")
        if (list.anyIndexed { i, p -> i != idx && p["name"]?.toString() == name }) throw IllegalStateException("已存在同名预设「$name」")
        list[idx]["name"] = name
        list[idx]["updatedAt"] = nowStr()
        saveCustomPresets(ctx, list)
        return getPresets(ctx)
    }

    private inline fun <T> List<T>.anyIndexed(pred: (Int, T) -> Boolean): Boolean {
        for (i in indices) if (pred(i, this[i])) return true
        return false
    }

    fun updatePreset(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val id = args["id"]?.toString() ?: throw IllegalStateException("缺少预设 ID")
        val list = loadCustomPresets(ctx).map { normalizedStoredPreset(it) }.toMutableList()
        val idx = list.indexOfFirst { it["id"]?.toString() == id }
        if (idx < 0) throw IllegalStateException("预设不存在，可能已被删除")
        val chain = chainFrom(args["chain"])
        if (chain.isEmpty()) throw IllegalStateException("预设参数为空")
        list[idx]["chain"] = chain
        args["desc"]?.toString()?.trim()?.takeIf { it.isNotEmpty() }?.let { list[idx]["desc"] = it }
        args["category"]?.toString()?.trim()?.takeIf { it.isNotEmpty() }?.let { list[idx]["category"] = it }
        if (args.containsKey("tags")) list[idx]["tags"] = presetTags(args["tags"])
        list[idx]["updatedAt"] = nowStr()
        saveCustomPresets(ctx, list)
        return getPresets(ctx)
    }

    fun duplicatePreset(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val srcId = args["id"]?.toString() ?: throw IllegalStateException("缺少预设 ID")
        val all = builtinPresets().map { normalizedStoredPreset(it).also { m -> m["builtin"] = true } } +
            loadCustomPresets(ctx).map { normalizedStoredPreset(it) }
        val src = all.firstOrNull { it["id"]?.toString() == srcId } ?: throw IllegalStateException("预设不存在，可能已被删除")
        val custom = loadCustomPresets(ctx).map { normalizedStoredPreset(it) }.toMutableList()
        val baseName = "${src["name"]?.toString() ?: "预设"} 副本"
        var name = baseName
        var n = 2
        while (custom.any { it["name"]?.toString() == name }) { name = "$baseName $n"; n++ }
        val now = nowStr()
        val item = linkedMapOf<String, Any?>(
            "id" to "custom_${UUID.randomUUID().toString().take(8)}",
            "name" to name,
            "desc" to (src["desc"]?.toString() ?: "自定义预设"),
            "builtin" to false,
            "schemaVersion" to 1,
            "category" to (if (src["builtin"] == true) "复制自内置" else (src["category"]?.toString() ?: "自定义")),
            "tags" to presetTags(src["tags"]),
            "createdAt" to now,
            "updatedAt" to now,
            "chain" to deepCopyMap(chainFrom(src["chain"])),
        )
        custom.add(item)
        saveCustomPresets(ctx, custom)
        return getPresets(ctx)
    }

    fun deletePreset(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val id = args["id"]?.toString() ?: throw IllegalStateException("缺少预设 ID")
        val list = loadCustomPresets(ctx).map { normalizedStoredPreset(it) }.toMutableList()
        list.removeAll { it["id"]?.toString() == id }
        saveCustomPresets(ctx, list)
        return getPresets(ctx)
    }

    private val presetParamRanges: Map<String, ClosedFloatingPointRange<Double>> = mapOf(
        "gainDb" to -48.0..48.0, "highpassHz" to 0.0..2000.0, "lowpassHz" to 0.0..22050.0,
        "dehumHz" to 0.0..120.0, "stereoWidth" to 0.0..2.0,
        "thresholdDb" to -90.0..0.0, "ratio" to 1.0..20.0, "kneeDb" to 0.0..24.0,
        "attackMs" to 0.1..300.0, "releaseMs" to 5.0..2000.0, "makeupDb" to -12.0..24.0,
        "hpfHz" to 0.0..1000.0, "ceilingDb" to -12.0..0.0, "lookaheadMs" to 0.0..20.0,
        "inputGainDb" to -24.0..24.0, "dryDb" to -60.0..12.0, "wetDb" to -60.0..12.0,
        "decaySec" to 0.05..10.0, "preDelayMs" to 0.0..200.0, "damping" to 0.0..100.0,
        "size" to 0.0..1.0, "mix" to 0.0..100.0, "strength" to 0.0..100.0,
        "reductionDb" to 0.0..60.0, "floorDb" to -90.0..0.0, "smooth" to 0.0..100.0,
        "noiseSampleStartSec" to 0.0..10.0, "noiseSampleEndSec" to 0.0..10.0,
        "decay" to 0.0..100.0, "dry" to 0.0..100.0,
        "freqHz" to 20.0..20000.0, "rangeDb" to 0.0..30.0, "centerGain" to 0.0..4.0,
        "sideGain" to 0.0..4.0, "q" to 0.1..30.0, "freq" to 20.0..20000.0, "slope" to 6.0..48.0,
        "chord" to 0.0..12.0, "drive" to 0.0..100.0, "tone" to 0.0..100.0,
        "timeMs" to 0.0..3000.0, "feedback" to 0.0..95.0, "rateHz" to 0.05..20.0,
        "depthMs" to 0.0..30.0, "delayMs" to 0.0..100.0, "depth" to 0.0..100.0,
        "targetDb" to -40.0..0.0, "baseHz" to 40.0..70.0, "harmonics" to 1.0..10.0,
        "maxWidthMs" to 0.1..20.0, "holdMs" to 0.0..500.0, "hysteresisDb" to 0.0..12.0,
        "outputGainDb" to -24.0..24.0,
    )

    private fun clampPresetValue(key: String, v: Any?): Any? {
        if (v is Number) {
            val r = presetParamRanges[key] ?: return v
            val d = v.toDouble()
            val c = d.coerceIn(r.start, r.endInclusive)
            return if (d != c) c else v
        }
        return v
    }

    private fun sanitizePresetChain(raw: Map<String, Any?>, warnings: MutableList<String>): MutableMap<String, Any?> {
        val defaults = defaultChain()
        val out = LinkedHashMap<String, Any?>()
        for ((k, defVal) in defaults) {
            if (!raw.containsKey(k)) continue
            val v = raw[k]
            if (defVal is Map<*, *>) {
                val src = v as? Map<*, *> ?: continue
                if (src !is Map<*, *>) continue
                val clean = LinkedHashMap<String, Any?>()
                var clamped = false
                for ((mk, _) in defVal) {
                    val mKey = mk.toString()
                    if (!src.containsKey(mKey) && !src.containsKey(mKey)) continue
                    val mv = src[mKey]
                    if (mKey == "bands" && mv is List<*>) {
                        val bands = ArrayList<Map<String, Any?>>()
                        for (b in mv.take(20)) {
                            val bm = b as? Map<*, *> ?: continue
                            val bb = LinkedHashMap<String, Any?>()
                            for (fk in listOf("enabled", "type", "freq", "gainDb", "q", "slope", "channel")) {
                                if (!bm.containsKey(fk)) continue
                                val fv = bm[fk]
                                bb[fk] = when (fk) {
                                    "enabled" -> fv == true
                                    "type" -> when (fv?.toString()) { "bell", "lowshelf", "highshelf", "highpass", "lowpass", "notch" -> fv.toString(); else -> "bell" }
                                    "channel" -> when (fv?.toString()) { "left", "right", "mid", "side" -> fv.toString(); else -> "stereo" }
                                    else -> clampPresetValue(fk, fv)
                                }
                            }
                            bands.add(bb)
                        }
                        clean["bands"] = bands
                    } else if (mv is Map<*, *>) {
                        val sub = LinkedHashMap<String, Any?>()
                        for ((sk, sv) in mv) {
                            val sKey = sk.toString()
                            if (sKey in listOf("enabled", "mode", "type", "detector", "listen", "truePeak", "channel")) sub[sKey] = when (sKey) {
                                "enabled", "listen", "truePeak" -> sv == true
                                else -> sv?.toString() ?: ""
                            } else {
                                val cv = clampPresetValue(sKey, sv)
                                if (cv is Number && sv is Number && cv.toDouble() != sv.toDouble()) clamped = true
                                sub[sKey] = cv
                            }
                        }
                        clean[mKey] = sub
                    } else {
                        var cv: Any? = when (mKey) {
                            "dcRemove", "invertPolarity" -> mv == true
                            else -> clampPresetValue(mKey, mv)
                        }
                        if (cv is Number && mv is Number && cv.toDouble() != mv.toDouble()) { clamped = true; cv = cv }
                        clean[mKey] = cv
                    }
                }
                if (clamped) warnings.add("模块「$k」中有参数超出范围，已按合法范围调整")
                out[k] = clean
            } else {
                out[k] = when (k) {
                    "dcRemove", "invertPolarity" -> v == true
                    else -> clampPresetValue(k, v)
                }
            }
        }
        for (k in raw.keys) if (k !in defaults && k != "version") warnings.add("已跳过未知模块/字段「$k」")
        if (out["eq"] is Map<*, *> && ((out["eq"] as Map<*, *>)["enabled"] == true)) {
            val eq = out["eq"] as Map<*, *>
            if (!eq.containsKey("bands") || (eq["bands"] as? List<*>)?.isEmpty() != false) out["eq"] = defaults["eq"]
        }
        out["version"] = 2
        return out
    }

    fun importPreset(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val text = args["json"]?.toString() ?: throw IllegalStateException("缺少预设文件内容")
        val root = try { JSONObject(text) } catch (_: Throwable) { throw IllegalStateException("预设文件不是有效的 JSON，无法导入") }
        if (root.optString("format").isNotEmpty() && root.optString("format") != "voicemirror-preset") throw IllegalStateException("这不是声镜效果链预设文件")
        val schema = root.optInt("schemaVersion", 1)
        if (schema > 1) throw IllegalStateException("预设文件版本过高（schemaVersion=$schema），请升级声镜后再导入")
        val p = root.optJSONObject("preset") ?: throw IllegalStateException("预设文件缺少 preset 内容")
        val rawChainObj = p.optJSONObject("chain") ?: throw IllegalStateException("预设文件缺少效果链快照")
        val rawChain = jsonMapToKotlin(rawChainObj)
        if (rawChain.isEmpty()) throw IllegalStateException("预设效果链为空")
        val warnings = ArrayList<String>()
        val chain = sanitizePresetChain(rawChain, warnings)
        val baseName = p.optString("name").trim().ifEmpty { "导入的预设" }
        val desc = p.optString("desc").trim().ifEmpty { "导入自定义预设" }
        val custom = loadCustomPresets(ctx).map { normalizedStoredPreset(it) }.toMutableList()
        var name = baseName
        var n = 2
        while (custom.any { it["name"]?.toString() == name }) { name = "$baseName (导入${if (n > 2) " $n" else ""})"; n++ }
        val now = nowStr()
        val item = linkedMapOf<String, Any?>(
            "id" to "custom_${UUID.randomUUID().toString().take(8)}",
            "name" to name,
            "desc" to desc,
            "builtin" to false,
            "schemaVersion" to 1,
            "category" to p.optString("category").trim().ifEmpty { "导入" },
            "tags" to presetTags(if (p.has("tags")) jsonToKotlin(p.opt("tags")) else null),
            "createdAt" to now,
            "updatedAt" to now,
            "chain" to chain,
        )
        custom.add(item)
        saveCustomPresets(ctx, custom)
        val result = LinkedHashMap<String, Any?>(getPresets(ctx))
        result["imported"] = item
        result["warnings"] = warnings
        return result
    }

    // -----------------------------------------------------------------------
    // 试听（离线渲染预览段 → MediaPlayer，主线程操作）
    // -----------------------------------------------------------------------
    private fun <T> mainSync(block: () -> T): T {
        if (Looper.myLooper() == Looper.getMainLooper()) return block()
        val latch = CountDownLatch(1)
        val ref = AtomicReference<Any?>()
        val err = AtomicReference<Throwable?>()
        Handler(Looper.getMainLooper()).post {
            try { ref.set(block()) } catch (t: Throwable) { err.set(t) } finally { latch.countDown() }
        }
        if (!latch.await(8, TimeUnit.SECONDS)) throw IllegalStateException("音频预览初始化超时")
        err.get()?.let { throw it }
        @Suppress("UNCHECKED_CAST")
        return ref.get() as T
    }

    private fun stopPreviewInternal() {
        try { previewPlayer?.stop() } catch (_: Throwable) { }
        try { previewPlayer?.release() } catch (_: Throwable) { }
        previewPlayer = null
        previewCompleted = false
    }

    fun stopPreview() {
        try { mainSync { stopPreviewInternal() } } catch (_: Throwable) { stopPreviewInternal() }
    }

    fun preview(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val id = args["id"]?.toString() ?: ""
        val p = projectOf(id)
        val dur = totalDurationSec(p)
        val startRaw = (args["startSec"] as? Number)?.toDouble() ?: 0.0
        val endRaw = (args["endSec"] as? Number)?.toDouble() ?: dur
        val s = startRaw.coerceIn(0.0, max(0.0, dur - 0.02))
        val e = endRaw.coerceIn(s + 0.02, max(s + 0.02, dur))
        if (dur <= 0.02) throw IllegalStateException("工程为空，无法试听")
        val renderStart = s
        val renderEnd = min(e, dur)
        val pcm: ShortArray
        val ch: Int
        if (p.kind == "single") {
            val tr = p.tracks.firstOrNull() ?: throw IllegalStateException("音轨为空")
            val f0 = (renderStart * p.rate).roundToInt().coerceIn(0, tr.frames())
            val f1 = (renderEnd * p.rate).roundToInt().coerceIn(f0, tr.frames())
            pcm = tr.pcm.copyOfRange(f0 * tr.channels, f1 * tr.channels)
            ch = tr.channels
        } else {
            pcm = renderMixAtRate(p, renderStart, renderEnd, 2)
            ch = 2
        }
        val tmp = File(ctx.cacheDir, "studio_preview.wav")
        // 先停止旧预览，避免旧 MediaPlayer 仍占用同名临时文件
        try { mainSync { stopPreviewInternal() } } catch (_: Throwable) { stopPreviewInternal() }
        // 单轨：若传入当前机架链，先离线渲染预览（不写回工程、不改源 PCM）
        val previewChain = chainFrom(args["chain"])
        val finalPcm: ShortArray = if (p.kind == "single" && previewChain.isNotEmpty()) {
            StudioDsp.applyChain(pcm, ch, p.rate, previewChain)
        } else pcm
        val finalCh = ch
        writeWav16(tmp, finalPcm, p.rate, finalCh)
        val loopPlayback = args["loop"] == true
        val segDur = finalPcm.size.toDouble() / finalCh / p.rate
        return mainSync {
            stopPreviewInternal()
            val mp = MediaPlayer()
            mp.setDataSource(tmp.absolutePath)
            mp.prepare()
            if (loopPlayback) {
                mp.isLooping = true
            } else {
                mp.setOnCompletionListener { previewCompleted = true }
            }
            previewPlayer = mp
            previewProjectId = id
            previewStartSec = renderStart
            previewEndSec = renderStart + segDur
            previewCompleted = false
            mp.start()
            previewStateInternal()
        }
    }

    fun pausePreview(): Map<String, Any?> = mainSync {
        try { previewPlayer?.pause() } catch (_: Throwable) { }
        previewStateInternal()
    }

    fun resumePreview(): Map<String, Any?> = mainSync {
        try {
            val mp = previewPlayer
            if (mp != null && !previewCompleted) mp.start()
        } catch (_: Throwable) { }
        previewStateInternal()
    }

    fun seekPreview(args: Map<String, Any?>): Map<String, Any?> = mainSync {
        val posSec = (args["positionSec"] as? Number)?.toDouble() ?: previewStartSec
        val mp = previewPlayer
        if (mp != null) {
            val relMs = ((posSec - previewStartSec) * 1000.0).roundToInt().coerceAtLeast(0)
            try { mp.seekTo(relMs) } catch (_: Throwable) { }
            previewCompleted = false
        }
        previewStateInternal()
    }

    fun previewStatus(args: Map<String, Any?>): Map<String, Any?> = mainSync {
        val id = args["id"]?.toString()
        if (id != null && id.isNotEmpty() && previewProjectId != id) {
            mapOf("ok" to true, "active" to false, "playing" to false, "completed" to false)
        } else {
            previewStateInternal()
        }
    }

    private fun previewStateInternal(): Map<String, Any?> {
        val mp = previewPlayer
        if (mp == null) return mapOf("ok" to true, "active" to false, "playing" to false, "completed" to previewCompleted, "positionSec" to previewStartSec, "segmentStartSec" to previewStartSec, "segmentEndSec" to previewEndSec)
        var playing = false
        var ms = 0
        try {
            playing = mp.isPlaying
            ms = mp.currentPosition
        } catch (_: Throwable) { }
        val pos = (previewStartSec + ms / 1000.0).coerceIn(previewStartSec, max(previewStartSec, previewEndSec))
        return mapOf(
            "ok" to true, "active" to true, "playing" to playing, "completed" to previewCompleted,
            "positionSec" to pos, "segmentStartSec" to previewStartSec, "segmentEndSec" to previewEndSec,
        )
    }

    fun stopPreviewResult(): Map<String, Any?> {
        stopPreview()
        return mapOf("ok" to true, "active" to false, "playing" to false)
    }

    /** 响度计量：单轨工程直接测当前 PCM；多轨可传 trackId 测单轨时间线，或默认测整段混音。 */
    fun loudness(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val p = projectOf(args["id"]?.toString() ?: "")
        val rate = p.rate
        val trackId = args["trackId"]?.toString()
        val startArg = (args["startSec"] as? Number)?.toDouble() ?: 0.0
        val pcm: ShortArray
        val ch: Int
        if (p.kind == "multi") {
            val startSec = startArg.coerceAtLeast(0.0)
            if (!trackId.isNullOrEmpty()) {
                val t = trackOf(p, trackId)
                val end = max((args["endSec"] as? Number)?.toDouble() ?: totalDurationSec(p), t.timelineEndSec(rate))
                if (t.frames() <= 0 || t.clips.isEmpty() || end <= startSec + 0.001) {
                    val empty = StudioDsp.loudnessReport(ShortArray(0), 2, rate)
                    return empty + mapOf("ok" to true, "id" to p.id, "trackId" to t.id, "isEmpty" to true)
                }
                val e = end.coerceAtMost(max(t.timelineEndSec(rate), startSec + 0.02))
                pcm = renderTrackTimeline(p, t, startSec, e, 2)
                ch = 2
            } else {
                val total = totalDurationSec(p)
                if (total <= startSec + 0.001) {
                    val empty = StudioDsp.loudnessReport(ShortArray(0), 2, rate)
                    return empty + mapOf("ok" to true, "id" to p.id, "isEmpty" to true)
                }
                val e = ((args["endSec"] as? Number)?.toDouble() ?: total).coerceIn(startSec + 0.02, total)
                pcm = renderMixAtRate(p, startSec, e, 2)
                ch = 2
            }
        } else {
            val t = trackOf(p, trackId)
            val frames = t.frames()
            val totalSec = frames.toDouble() / rate
            val s = (startArg.coerceIn(0.0, totalSec) * rate).roundToInt().coerceIn(0, frames)
            val e = (((args["endSec"] as? Number)?.toDouble() ?: totalSec).coerceIn(0.0, totalSec) * rate).roundToInt().coerceIn(s, frames)
            pcm = if (e > s) t.pcm.copyOfRange(s * t.channels, e * t.channels) else ShortArray(0)
            ch = t.channels.coerceIn(1, 2)
        }
        val report = StudioDsp.loudnessReport(pcm, ch, rate)
        return report + mapOf("ok" to true, "id" to p.id, "trackId" to (trackId ?: ""), "sampleRate" to rate)
    }

    /**
     * AU 式按视口真实波形查询：
     * 按当前可见时间范围与屏幕列数，直接扫描源 PCM 返回每列 [min,max]（未归一化，0 dBFS = ±1.0）；
     * 放大到每列不足 2 个采样时返回原始采样点序列（mode=samples）供前端连折线。
     * 参数：id / trackId / 可选 clipId / startSec / endSec / columns / 可选 mix。
     * clipId 为空时按整条音轨时间线（含所有 clip 编排与空隙）取波；clipId 存在时只取该片段。
     */
    fun waveform(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val p = projectOf(args["id"]?.toString() ?: "")
        val t = trackOf(p, args["trackId"]?.toString())
        val rate = p.rate
        t.ensureClips(rate)
        // 快照引用，避免与后台编辑并发替换 PCM/片段列表时读到半成品
        val pcm = t.pcm
        val chActual = max(1, t.channels)
        val totalFrames = StudioDsp.framesOf(pcm, chActual)
        val mix = args["mix"] == true || chActual > 2
        val outCh = if (mix) 1 else chActual.coerceAtMost(2)
        val columns = (((args["columns"] as? Number)?.toDouble() ?: 600.0).toInt()).coerceIn(16, 3200)
        var startSec = (args["startSec"] as? Number)?.toDouble() ?: 0.0
        if (!startSec.isFinite()) startSec = 0.0
        startSec = startSec.coerceAtLeast(0.0)
        var endSec = (args["endSec"] as? Number)?.toDouble() ?: 0.0
        if (!endSec.isFinite() || endSec <= startSec + 1e-6) endSec = startSec + 0.02
        val clipIdArg = args["clipId"]?.toString()?.trim()?.takeIf { it.isNotEmpty() }
        val allClips = t.clips.map { it.copy() }
        val clips = if (clipIdArg != null) {
            val one = allClips.filter { it.id == clipIdArg }
            if (one.isEmpty()) throw IllegalStateException("片段不存在")
            one
        } else allClips

        fun baseMap(mode: String, data: List<List<Double>>, cols: Int, ch: Int): MutableMap<String, Any?> =
            mutableMapOf(
                "ok" to true,
                "id" to p.id,
                "trackId" to t.id,
                "clipId" to (clipIdArg ?: ""),
                "mode" to mode,
                "channelCount" to ch,
                "columns" to cols,
                "startSec" to startSec,
                "endSec" to endSec,
                "sampleRate" to rate,
                "mix" to mix,
                "data" to data,
            )

        if (totalFrames <= 0 || clips.isEmpty()) {
            val zeros = List(outCh) { List(columns * 2) { 0.0 } }
            return baseMap("peaks", zeros, columns, outCh)
        }

        // 采样级：相交片段只有 1 个，且该区间采样数不超过列数 2 倍（最多 4096 帧）时返回原始采样序列
        val overlapClips = clips.filter { c ->
            val cf = c.srcFrames()
            if (cf <= 0) return@filter false
            val cs = c.timelineStartSec
            val ce = cs + cf.toDouble() / rate
            ce > startSec + 1e-6 && cs < endSec - 1e-6
        }
        if (overlapClips.size == 1) {
            val c = overlapClips[0]
            val cs = c.timelineStartSec
            val cf = c.srcFrames()
            val ce = cs + cf.toDouble() / rate
            val ovS = max(startSec, cs)
            val ovE = min(endSec, ce)
            val f0 = (c.srcStart + floor((ovS - cs) * rate).toInt()).coerceIn(c.srcStart, c.srcEnd)
            val f1 = (c.srcStart + ceil((ovE - cs) * rate).toInt()).coerceIn(f0, c.srcEnd).coerceAtMost(totalFrames)
            val n = f1 - f0
            if (n in 1..4096 && n <= columns * 2 + 2) {
                val data = ArrayList<List<Double>>(outCh)
                for (oc in 0 until outCh) {
                    val arr = ArrayList<Double>(n)
                    for (f in f0 until f1) {
                        val base = f * chActual
                        if (mix) {
                            var sum = 0.0
                            for (cc in 0 until chActual) sum += pcm[base + cc].toInt()
                            arr.add((sum / chActual / 32768.0).coerceIn(-1.0, 1.0))
                        } else {
                            arr.add((pcm[base + oc].toInt() / 32768.0).coerceIn(-1.0, 1.0))
                        }
                    }
                    data.add(arr)
                }
                val res = baseMap("samples", data, n, outCh)
                res["timelineStartSec"] = cs + (f0 - c.srcStart).toDouble() / rate
                res["frames"] = n
                return res
            }
        }

        // 峰值模式：每个屏幕列从真实 PCM 扫出 [min,max]，空隙保持 0
        val minA = Array(outCh) { IntArray(columns) }
        val maxA = Array(outCh) { IntArray(columns) }
        val touched = Array(outCh) { BooleanArray(columns) }
        val span = endSec - startSec
        for (c in clips) {
            val cf = c.srcFrames()
            if (cf <= 0) continue
            val cs = c.timelineStartSec
            val ce = cs + cf.toDouble() / rate
            val ovS = max(startSec, cs)
            val ovE = min(endSec, ce)
            if (ovE <= ovS) continue
            val c0 = floor((ovS - startSec) / span * columns).toInt().coerceIn(0, columns - 1)
            val c1 = ceil((ovE - startSec) / span * columns).toInt().coerceIn(c0 + 1, columns)
            for (col in c0 until c1) {
                val ts = startSec + (col.toDouble() / columns) * span
                val te = startSec + ((col + 1).toDouble() / columns) * span
                val aT = max(ts, cs)
                val bT = min(te, ce)
                if (bT <= aT) continue
                val relA = floor((aT - cs) * rate).toInt().coerceIn(0, cf - 1)
                val relB = ceil((bT - cs) * rate).toInt().coerceIn(relA + 1, cf)
                val f0 = (c.srcStart + relA).coerceIn(0, totalFrames - 1)
                val f1 = (c.srcStart + relB).coerceIn(f0 + 1, totalFrames)
                var s = f0
                while (s < f1) {
                    val base = s * chActual
                    if (mix) {
                        var fmn = 32767
                        var fmx = -32768
                        for (cc in 0 until chActual) {
                            val v = pcm[base + cc].toInt()
                            if (v < fmn) fmn = v
                            if (v > fmx) fmx = v
                        }
                        if (!touched[0][col]) {
                            touched[0][col] = true
                            minA[0][col] = fmn
                            maxA[0][col] = fmx
                        } else {
                            if (fmn < minA[0][col]) minA[0][col] = fmn
                            if (fmx > maxA[0][col]) maxA[0][col] = fmx
                        }
                    } else {
                        for (cc in 0 until outCh) {
                            val v = pcm[base + cc].toInt()
                            if (!touched[cc][col]) {
                                touched[cc][col] = true
                                minA[cc][col] = v
                                maxA[cc][col] = v
                            } else {
                                if (v < minA[cc][col]) minA[cc][col] = v
                                if (v > maxA[cc][col]) maxA[cc][col] = v
                            }
                        }
                    }
                    s++
                }
            }
        }
        val data = ArrayList<List<Double>>(outCh)
        for (oc in 0 until outCh) {
            val arr = ArrayList<Double>(columns * 2)
            for (col in 0 until columns) {
                arr.add(minA[oc][col] / 32768.0)
                arr.add(maxA[oc][col] / 32768.0)
            }
            data.add(arr)
        }
        return baseMap("peaks", data, columns, outCh)
    }

    // -----------------------------------------------------------------------
    // 方法分发（MainActivity 的 chenglu/studio 通道）
    // -----------------------------------------------------------------------
    fun handle(ctx: Context, method: String, args: Map<String, Any?>): Map<String, Any?> = when (method) {
        "studioCreateSingle" -> createSingle(ctx, args)
        "studioCreateMulti" -> createMulti(ctx, args)
        "studioCreateSingleFromTrack" -> createSingleFromTrack(ctx, args)
        "studioProjectTracks" -> projectTracks(ctx, args)
        "studioCreateSingleFromProject" -> createSingleFromProject(ctx, args)
        "studioCreateMultiFromProject" -> createMultiFromProject(ctx, args)
        "studioAddProjectTracks" -> addProjectTracks(ctx, args)
        "studioAddTracks" -> addTracks(ctx, args)
        "studioListProjects" -> listProjects(ctx, args)
        "studioRenameProject" -> renameProject(ctx, args)
        "studioDeleteProject" -> deleteProject(ctx, args)
        "studioExportProject" -> exportProject(ctx, args)
        "studioImportProject" -> importProject(ctx, args)
        "studioOpenProject" -> openProject(ctx, args)
        "studioPitchNotes" -> pitchNotes(ctx, args)
        "studioGetProject" -> getProject(ctx, args)
        "studioEdit" -> edit(ctx, args)
        "studioUndo" -> undo(ctx, args)
        "studioRedo" -> redo(ctx, args)
        "studioUpdateTrack" -> updateTrack(ctx, args)
        "studioUpdateMix" -> updateMix(ctx, args)
        "studioUpdateBus" -> updateBus(ctx, args)
        "studioComp" -> comp(ctx, args)
        "studioRemoveTrack" -> removeTrack(ctx, args)
        "studioCommitSingleToTrack" -> commitSingleToTrack(ctx, args)
        "studioSpectrogram" -> spectrogram(ctx, args)
        "studioWaveform" -> waveform(ctx, args)
        "studioLoudness" -> loudness(ctx, args)
        "studioAutoMaster" -> autoMaster(ctx, args)
        "studioAutoMix" -> autoMix(ctx, args)
        "studioExport" -> export(ctx, args)
        "studioGetPresets" -> getPresets(ctx)
        "studioSavePreset" -> savePreset(ctx, args)
        "studioRenamePreset" -> renamePreset(ctx, args)
        "studioUpdatePreset" -> updatePreset(ctx, args)
        "studioDuplicatePreset" -> duplicatePreset(ctx, args)
        "studioImportPreset" -> importPreset(ctx, args)
        "studioDeletePreset" -> deletePreset(ctx, args)
        "studioPreview" -> preview(ctx, args)
        "studioPreviewPause" -> pausePreview()
        "studioPreviewResume" -> resumePreview()
        "studioPreviewSeek" -> seekPreview(args)
        "studioPreviewStatus" -> previewStatus(args)
        "studioPreviewStop" -> stopPreviewResult()
        else -> throw IllegalStateException("未知的音频处理方法：$method")
    }

    fun closeProject(ctx: Context, id: String) {
        stopPreview()
        projects.remove(id)
    }
}


