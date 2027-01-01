package com.chenglu.recorder

import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.media.MediaRecorder
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.MediaStore
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.CopyOnWriteArrayList
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import kotlin.math.max
import kotlin.math.min

/**
 * Device-agnostic multitrack recording engine.
 *
 * Universal rules:
 *  - Every input capability (sample rates, encodings, channel counts) is read from AudioManager.
 *  - No phone model is hardcoded; device keys are built from Android's AudioDeviceInfo type/address.
 *  - Android's concurrent-capture limits are handled by planning as few AudioRecord streams as
 *    possible: two built-in microphones share one stereo array stream (split L/R into two tracks);
 *    Bluetooth SCO and USB/Type-C devices each get their own stream with a distinct audio source.
 *  - Every started stream is verified (route, silence flag, real frames) before recording is accepted.
 *  - The app never applies gain, noise suppression, resampling, mixing or other DSP. FLAC is lossless
 *    compression by the system MediaCodec encoder; WAV is a header around untouched PCM; RAW is pure PCM.
 */
object RecorderEngine {
    const val STATE_IDLE = "idle"
    const val STATE_PREPARING = "preparing"
    const val STATE_RECORDING = "recording"
    const val STATE_PAUSED = "paused"
    const val STATE_RESUMING = "resuming"
    const val STATE_STOPPING = "stopping"

    private const val APP_VERSION = "0.0.6"
    @Volatile private var envProbeStop = false
    @Volatile private var envProbeRunning = false
    private var envProbeThread: Thread? = null
    internal const val APP_NAME = "声镜"
    internal const val EXPORT_FOLDER = "声镜"
    /** 旧版本（声屿）录音所在目录；只用于兼容读取/重命名/删除旧录音。 */
    internal const val LEGACY_EXPORT_FOLDER = "声屿"
    internal fun exportRootOf(manifest: JSONObject): String {
        val df = manifest.optString("downloadFolder", "")
        return if (df.contains("/$LEGACY_EXPORT_FOLDER/") || df.startsWith("Download/$LEGACY_EXPORT_FOLDER")) LEGACY_EXPORT_FOLDER else EXPORT_FOLDER
    }

    private const val SPECTRUM_BINS = 28

    private lateinit var app: Context
    private lateinit var am: AudioManager
    private lateinit var sessionsRoot: File
    private lateinit var metadataRoot: File
    private var initDone = false

    private val main = Handler(Looper.getMainLooper())
    private val listeners = CopyOnWriteArrayList<(Map<String, Any?>) -> Unit>()
    private val lock = Any()

    @Volatile
    var state: String = STATE_IDLE
        private set

    fun isBusy(): Boolean = state != STATE_IDLE

    private var active: ActiveSession? = null
    private var ticker: Thread? = null

    private var scoOwnedByUs = false
    private var modeChangedByUs = false

    // ---------------------------------------------------------------------
    // Lifecycle / events
    // ---------------------------------------------------------------------

    fun init(ctx: Context) {
        synchronized(lock) {
            if (initDone) return
            app = ctx.applicationContext
            am = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager
            // Private working folder during capture only. Finished recordings are published to
            // public Download/澄录 and this temporary copy is removed (single final location).
            sessionsRoot = File(app.filesDir, "sessions")
            metadataRoot = File(app.filesDir, "metadata")
            sessionsRoot.mkdirs()
            metadataRoot.mkdirs()
            initDone = true
        }
    }

    private fun ensure() {
        if (!initDone) throw IllegalStateException("RecorderEngine.init 未调用")
    }

    fun addListener(l: (Map<String, Any?>) -> Unit) {
        listeners.add(l)
    }

    fun removeListener(l: (Map<String, Any?>) -> Unit) {
        listeners.remove(l)
    }

    private fun emit(event: Map<String, Any?>) {
        main.post {
            for (l in listeners) {
                try { l(event) } catch (_: Throwable) { }
            }
        }
    }

    private fun emitState(extra: Map<String, Any?> = emptyMap()) {
        emit(mapOf("type" to "state", "state" to state) + extra)
    }

    // ---------------------------------------------------------------------
    // Device discovery (fully dynamic, no model assumptions)
    // ---------------------------------------------------------------------

    private class DeviceEntry(val info: AudioDeviceInfo, val map: Map<String, Any?>) {
        val key: String get() = map["key"] as String
        val category: String get() = map["category"] as String
        val name: String get() = map["name"] as String
        val shortName: String get() = map["shortName"] as String
        @Suppress("UNCHECKED_CAST")
        val rates: List<Int> get() = map["sampleRates"] as List<Int>
        @Suppress("UNCHECKED_CAST")
        val encodings: List<Int> get() = map["encodings"] as List<Int>
        @Suppress("UNCHECKED_CAST")
        val channelCounts: List<Int> get() = map["channelCounts"] as List<Int>
        val maxChannels: Int get() = (map["maxChannels"] as? Int) ?: 1
        val address: String get() = info.address ?: ""
    }

    private fun keyOf(d: AudioDeviceInfo): String {
        val addr = d.address?.takeIf { it.isNotBlank() }
        return "${d.type}:${addr ?: "id_${d.id}"}"
    }

    private fun typeShort(type: Int): String = when (type) {
        AudioDeviceInfo.TYPE_BUILTIN_MIC -> "内置"
        AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> "蓝牙 SCO"
        AudioDeviceInfo.TYPE_BLE_HEADSET -> "蓝牙 LE"
        AudioDeviceInfo.TYPE_USB_HEADSET -> "USB-C 耳机"
        AudioDeviceInfo.TYPE_USB_DEVICE -> "USB 声卡"
        AudioDeviceInfo.TYPE_USB_ACCESSORY -> "USB 配件"
        AudioDeviceInfo.TYPE_WIRED_HEADSET -> "有线耳麦"
        else -> "TYPE_$type"
    }

    private fun describeBuiltin(d: AudioDeviceInfo): Triple<String, String, String> {
        val addr = (d.address ?: "").lowercase(Locale.US)
        return when {
            addr == "bottom" || addr.contains("bottom") || addr.contains("main") ->
                Triple("内置主麦", "内置主麦", "底部内置麦克风 · 双麦阵列主通道")
            addr == "back" || addr.contains("back") || addr.contains("rear") ->
                Triple("内置副麦", "内置副麦", "背部内置麦克风 · 双麦阵列副通道")
            else -> Triple("内置麦克风", "内置麦克风", "手机内置麦克风输入")
        }
    }

    private fun describe(d: AudioDeviceInfo): DeviceEntry? {
        val category: String
        val title: String
        val shortName: String
        val detail: String
        val badge: String
        val pn = d.productName?.toString()?.trim().orEmpty()
        when (d.type) {
            AudioDeviceInfo.TYPE_BUILTIN_MIC -> {
                val (t, s, de) = describeBuiltin(d)
                title = t; shortName = s; detail = de; category = "builtin"; badge = "内置"
            }
            AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> {
                category = "bluetooth"; badge = "蓝牙"
                shortName = "蓝牙耳麦"
                title = if (pn.isNotBlank() && pn != "unknown") "蓝牙耳麦 · $pn" else "蓝牙耳麦"
                detail = "蓝牙 SCO 输入 · 按系统协议能力采样"
            }
            AudioDeviceInfo.TYPE_BLE_HEADSET -> {
                category = "bluetooth"; badge = "蓝牙 LE"
                shortName = "蓝牙 LE 耳麦"
                title = if (pn.isNotBlank() && pn != "unknown") "蓝牙 LE · $pn" else "蓝牙 LE 耳麦"
                detail = "蓝牙 LE Audio 输入"
            }
            AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_ACCESSORY -> {
                category = "usb"; badge = "USB-C"
                shortName = if (d.type == AudioDeviceInfo.TYPE_USB_HEADSET) "USB-C 耳麦" else "USB 声卡"
                title = if (pn.isNotBlank() && pn != "unknown") "$shortName · $pn" else "$shortName（外接音频）"
                detail = "Type-C / USB 外接耳机、麦克风或声卡输入"
            }
            AudioDeviceInfo.TYPE_WIRED_HEADSET -> {
                category = "wired"; badge = "有线"
                shortName = "有线耳麦"
                title = if (pn.isNotBlank() && pn != "unknown") "有线耳麦 · $pn" else "有线耳麦"
                detail = "3.5mm 或 Type-C 转接耳麦输入"
            }
            else -> return null // remote submix, telephony, FM tuner, etc. are not usable microphones
        }

        val rates = try { d.sampleRates.filter { it > 0 }.distinct().sorted() } catch (_: Throwable) { emptyList() }
        val encs = try { d.encodings.toList() } catch (_: Throwable) { emptyList() }
        val chans = try { d.channelCounts.filter { it > 0 }.distinct().sorted() } catch (_: Throwable) { emptyList() }
        val depths = mutableListOf<Int>()
        if (encs.contains(AudioFormat.ENCODING_PCM_16BIT)) depths.add(16)
        if (encs.contains(AudioFormat.ENCODING_PCM_24BIT_PACKED)) depths.add(24)
        if (encs.contains(AudioFormat.ENCODING_PCM_FLOAT) || encs.contains(AudioFormat.ENCODING_PCM_32BIT)) depths.add(32)
        if (depths.isEmpty()) depths.add(16)

        val map = linkedMapOf<String, Any?>(
            "key" to keyOf(d),
            "id" to d.id,
            "type" to d.type,
            "typeName" to (d.type.toString()),
            "address" to (d.address ?: ""),
            "productName" to pn,
            "name" to title,
            "shortName" to shortName,
            "detail" to detail,
            "category" to category,
            "badge" to badge,
            "sampleRates" to rates,
            "encodings" to encs,
            "channelCounts" to chans,
            "bitDepths" to depths,
            "maxChannels" to (chans.maxOrNull() ?: 1),
            "minChannels" to (chans.minOrNull() ?: 1),
        )
        return DeviceEntry(d, map)
    }

    private fun discover(): List<DeviceEntry> {
        ensure()
        val raw = try {
            am.getDevices(AudioManager.GET_DEVICES_INPUTS).toList()
        } catch (_: SecurityException) {
            emptyList()
        } catch (_: Throwable) {
            emptyList()
        }
        val out = mutableListOf<DeviceEntry>()
        val seen = mutableSetOf<String>()
        for (d in raw) {
            val e = describe(d) ?: continue
            // De-duplicate identical descriptors (some devices expose multiple profiles of one port).
            val dedupeKey = if (e.category == "bluetooth" || e.category == "usb" || e.category == "wired") {
                "${e.category}:${e.address}:${e.info.type}"
            } else e.key
            if (seen.add(dedupeKey)) out.add(e)
        }
        val order = mapOf("builtin" to 0, "bluetooth" to 1, "usb" to 2, "wired" to 3)
        out.sortWith(compareBy<DeviceEntry> { order[it.category] ?: 9 }
            .thenBy { if (it.category == "builtin") builtinRank(it) else 0 }
            .thenBy { it.name })
        return out
    }

    private fun builtinRank(e: DeviceEntry): Int {
        val addr = e.address.lowercase(Locale.US)
        return when {
            addr.contains("bottom") || addr.contains("main") -> 0
            addr.contains("back") || addr.contains("rear") -> 1
            else -> 2
        }
    }

    fun listDevices(): Map<String, Any?> {
        return try {
            mapOf("ok" to true, "devices" to discover().map { it.map })
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to (t.message ?: "读取音频设备失败"), "devices" to emptyList<Any?>())
        }
    }

    // ---------------------------------------------------------------------
    // Flac encoder availability
    // ---------------------------------------------------------------------

    private fun flacEncoderAvailable(): Boolean {
        return try {
            val list = MediaCodecList(MediaCodecList.REGULAR_CODECS)
            var found = false
            for (info in list.codecInfos) {
                if (!info.isEncoder) continue
                for (t in info.supportedTypes) {
                    if (t.equals(MediaFormat.MIMETYPE_AUDIO_FLAC, ignoreCase = true)) found = true
                }
            }
            found
        } catch (_: Throwable) {
            false
        }
    }

    // ---------------------------------------------------------------------
    // Public bootstrap / queries
    // ---------------------------------------------------------------------

    fun bootstrap(): Map<String, Any?> {
        ensure()
        val devices = try { discover().map { it.map } } catch (_: Throwable) { emptyList<Any?>() }
        val activeSnapshot = active?.let { tickEvent(it) }
        return mapOf(
            "ok" to true,
            "sdk" to Build.VERSION.SDK_INT,
            "model" to Build.MODEL.trim(),
            "manufacturer" to Build.MANUFACTURER.trim(),
            "androidRelease" to Build.VERSION.RELEASE,
            "state" to state,
            "unprocessedSupported" to unprocessedProperty(),
            "bluetoothScoAvailable" to try { am.isBluetoothScoAvailableOffCall } catch (_: Throwable) { false },
            "flacEncoderAvailable" to flacEncoderAvailable(),
            "devices" to devices,
            "sessions" to scanSessionSummaries(),
            "active" to activeSnapshot,
        )
    }

    private fun unprocessedProperty(): Boolean {
        return try {
            am.getProperty(AudioManager.PROPERTY_SUPPORT_AUDIO_SOURCE_UNPROCESSED) == "true"
        } catch (_: Throwable) {
            false
        }
    }

    fun getSessions(): Map<String, Any?> {
        ensure()
        return mapOf("ok" to true, "sessions" to scanSessionSummaries())
    }

    private fun sessionDir(id: String): File {
        if (!Regex("^[A-Za-z0-9_\\-]+$").matches(id)) throw EngineException("会话编号无效")
        return File(sessionsRoot, id)
    }

    private fun metadataFile(id: String): File {
        if (!Regex("^[A-Za-z0-9_\\-]+$").matches(id)) throw EngineException("会话编号无效")
        return File(metadataRoot, "$id.json")
    }

    private fun readJsonFile(f: File, what: String): JSONObject {
        if (!f.exists()) throw EngineException("找不到$what")
        return try { JSONObject(f.readText(Charsets.UTF_8)) } catch (_: Throwable) { throw EngineException("$what 损坏") }
    }

    private fun readMetadata(id: String): JSONObject = readJsonFile(metadataFile(id), "录音清单")

    private fun scanSessionSummaries(): List<Map<String, Any?>> {
        val out = mutableListOf<Map<String, Any?>>()
        val files = try { metadataRoot.listFiles()?.filter { it.isFile && it.name.endsWith(".json") } ?: emptyList() } catch (_: Throwable) { emptyList() }
        for (f in files) {
            try {
                val m = JSONObject(f.readText(Charsets.UTF_8))
                out.add(summaryFromManifest(m, null))
            } catch (_: Throwable) {
                // Ignore malformed metadata rather than crashing the library.
            }
        }
        out.sortByDescending { (it["createdAtMs"] as? Number)?.toLong() ?: 0L }
        return out
    }

    private fun summaryFromManifest(m: JSONObject, legacyDir: File?): Map<String, Any?> {
        val tracks = m.optJSONArray("tracks") ?: JSONArray()
        var totalBytes = 0L
        var maxTrackDuration = 0L
        for (i in 0 until tracks.length()) {
            val t = tracks.optJSONObject(i) ?: continue
            var bytes = t.optLong("bytes", 0L)
            if (bytes <= 0L && legacyDir != null) {
                val f = File(legacyDir, t.optString("fileName"))
                if (f.exists()) bytes = f.length()
            }
            totalBytes += bytes
            val dur = t.optLong("durationMs", 0L)
            if (dur > maxTrackDuration) maxTrackDuration = dur
        }
        val status = m.optString("status", "completed")
        var durationMs = m.optLong("durationMs", 0L)
        if (status == "recording" && durationMs <= 0L && maxTrackDuration > 0L) durationMs = maxTrackDuration
        val req = m.optJSONObject("requestedSpec") ?: JSONObject()
        val finalStatus = if (status == "recording") "interrupted" else status
        return linkedMapOf(
            "id" to m.optString("id", ""),
            "title" to m.optString("title", "未命名录音"),
            "createdAtMs" to m.optLong("createdAtMs", 0L),
            "durationMs" to durationMs,
            "status" to finalStatus,
            "error" to (if (m.has("error") && !m.isNull("error")) m.optString("error") else null),
            "trackCount" to tracks.length(),
            "totalBytes" to totalBytes,
            "presetName" to m.optString("presetName", "自定义规格"),
            "sampleRate" to req.optInt("sampleRate", 48000),
            "bitDepth" to req.optInt("bitDepth", 24),
            "channels" to req.optInt("channels", 1),
            "container" to req.optString("container", "wav"),
            "autoNamed" to m.optBoolean("autoNamed", false),
            "folderName" to m.optString("folderName", ""),
            "downloadPath" to m.optString("downloadPath", ""),
        )
    }

    private fun ensureWaveforms(m: JSONObject) {
        val tracks = m.optJSONArray("tracks") ?: return
        var changed = false
        for (i in 0 until tracks.length()) {
            val o = tracks.optJSONObject(i) ?: continue
            val existing = o.optJSONArray("waveform")
            if (existing != null && existing.length() > 0) continue
            val uri = o.optString("downloadUri")
            val file = if (uri.isBlank()) resolvePlaybackPath(o.optString("downloadPath")) else null
            if (uri.isBlank() && file == null) continue
            val tempDir = File(app.cacheDir, "wf_tmp").apply { mkdirs() }
            var opened: OpenedPcmSource? = null
            try {
                opened = SourceOpener.open(
                    app, uri, file, o.optString("container", "wav"),
                    o.optInt("sampleRate", 48000), o.optInt("channels", 1).coerceAtLeast(1), o.optInt("bitDepth", 16), tempDir,
                )
                val peaks = WaveformUtil.peaksFromSource(opened, 800)
                if (peaks.isNotEmpty()) {
                    val arr = JSONArray()
                    for (v in peaks) arr.put(v)
                    o.put("waveform", arr)
                    changed = true
                }
            } catch (_: Throwable) {
            } finally {
                try { opened?.close() } catch (_: Throwable) { }
                try { tempDir.listFiles()?.forEach { if (it.isFile && it.name.startsWith("dec_")) it.delete() } } catch (_: Throwable) { }
            }
        }
        if (changed) {
            try { writeMetadataAtomic(m) } catch (_: Throwable) { }
        }
    }

    fun getSession(id: String): Map<String, Any?> {
        ensure()
        return try {
            val m = readMetadata(id)
            ensureWaveforms(m)
            val j = jsonToAny(m)
            @Suppress("UNCHECKED_CAST")
            mapOf("ok" to true, "session" to j)
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to (t.message ?: "读取会话失败"))
        }
    }

    fun setMonitor(enabled: Boolean): Map<String, Any?> {
        ensure()
        return try {
            val s = active
            if (s == null) {
                // Remembered by the UI; the live loopback is opened at recording start.
                return mapOf("ok" to true, "enabled" to enabled)
            }
            if (enabled) {
                val rate = s.tracks.firstOrNull()?.sampleRate ?: 48000
                EarMonitor.configure(true, rate)
                s.monitor = true
            } else {
                EarMonitor.release()
                s.monitor = false
            }
            mapOf("ok" to true, "enabled" to EarMonitor.isEnabled())
        } catch (t: Throwable) {
            fail(t.message ?: "切换耳返失败")
        }
    }

    fun exportSession(args: Map<String, Any?>): Map<String, Any?> {
        ensure()
        return try {
            if (active != null) throw EngineException("正在录音时请先停止保存，再导出")
            val id = (args["id"] as? String)?.takeIf { it.isNotBlank() } ?: throw EngineException("缺少录音会话编号")
            val m = readMetadata(id)
            val rawOptions = args["options"] as? Map<*, *> ?: throw EngineException("缺少导出参数")
            val opts = HashMap<String, Any?>()
            for ((k, v) in rawOptions) {
                val key = k as? String ?: continue
                opts[key] = if (v is Map<*, *>) {
                    val sub = HashMap<String, Any?>()
                    for ((sk, sv) in v) sub[sk.toString()] = sv
                    sub
                } else v
            }
            // Accept both nested effects map and top-level effect fields (converted by bridge).
            if (opts["effects"] !is Map<*, *>) {
                val fx = HashMap<String, Any?>()
                for (k in listOf("gainEnabled", "gainDb", "denoiseEnabled", "lowCutEnabled", "lowCutHz", "limiterEnabled")) {
                    if (opts.containsKey(k)) fx[k] = opts[k]
                }
                opts["effects"] = fx
            }
            AudioExporter.export(app, m, opts)
        } catch (t: Throwable) {
            fail(t.message ?: "导出失败")
        }
    }

    fun deleteSession(id: String): Map<String, Any?> {
        ensure()
        return try {
            if (active?.id == id) throw EngineException("正在录音或保存的会话不能删除")
            val mf = metadataFile(id)
            if (!mf.exists()) throw EngineException("会话不存在")
            val m = readMetadata(id)
            val uris = m.optJSONArray("downloadUris") ?: JSONArray()
            var deletedRemote = 0
            for (i in 0 until uris.length()) {
                val u = uris.optString(i)
                if (u.isBlank()) continue
                try {
                    if (app.contentResolver.delete(Uri.parse(u), null, null) > 0) deletedRemote++
                } catch (_: Throwable) { }
            }
            val folderName = m.optString("folderName", "")
            if (folderName.isNotBlank()) {
                if (deletedRemote == 0 || Build.VERSION.SDK_INT < 29) {
                    val pub = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "${exportRootOf(m)}/$folderName")
                    try { if (pub.exists()) pub.deleteRecursively() } catch (_: Throwable) { }
                }
            }
            try { File(sessionsRoot, id).deleteRecursively() } catch (_: Throwable) { }
            if (mf.delete()) {
                cleanupEmptyExportFolder(folderName)
                mapOf("ok" to true)
            } else {
                throw EngineException("删除失败")
            }
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to (t.message ?: "删除失败"))
        }
    }

    // ---------------------------------------------------------------------
    // Spec parsing / validation
    // ---------------------------------------------------------------------

    private class Spec(
        val sampleRate: Int,
        val bitDepth: Int,
        val channels: Int,
        val container: String,
        val bitrateKbps: Int,
        val presetName: String,
        val deviceKeys: List<String>,
        val title: String,
        val screenAudio: Boolean,
        val monitor: Boolean,
        val trackSpecs: Map<String, TrackReq>,
        val processingRaw: Any? = null,
        val trackProcessingRaw: Any? = null,
    )

    private class TrackReq(
        val sampleRate: Int,
        val bitDepth: Int,
        val channels: Int,
        val container: String,
        val bitrateKbps: Int,
    )

    private val MP3_RATES = setOf(8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000)
    private val AAC_RATES = setOf(8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000, 64000, 88200, 96000)

    private fun isLossy(container: String): Boolean = container == "m4a" || container == "ogg" || container == "mp3" || container == "aac"

    private fun validateFormat(container: String, bits: Int, rate: Int, channels: Int, bitrate: Int, prefix: String): String? {
        if (container !in listOf("wav", "flac", "pcm", "m4a", "ogg", "mp3", "aac")) return "${prefix}不支持的保存格式：$container"
        if (channels !in listOf(1, 2)) return "${prefix}声道数仅支持单声道或立体声"
        if (rate < 8000 || rate > 384000) return "${prefix}采样率超出范围（8–384 kHz）"
        when (container) {
            "wav" -> if (bits !in listOf(16, 24)) return "${prefix}WAV 仅支持 16 / 24-bit PCM"
            "flac" -> if (bits != 16) return "${prefix}FLAC 无损压缩仅支持 16-bit"
            "pcm" -> if (bits !in listOf(16, 24, 32)) return "${prefix}RAW PCM 支持 16 / 24-bit 整数或 32-bit float"
            "m4a" -> {
                if (bits != 16) return "${prefix}AAC (.m4a) 固定为 16-bit 编码输入"
                if (rate > 96000) return "${prefix}AAC 采样率最高 96 kHz，请降低采样率或改用 WAV / FLAC"
                if (bitrate !in 16..320) return "${prefix}AAC 码率范围 16–320 kbps"
            }
            "aac" -> {
                if (bits != 16) return "${prefix}AAC (.aac) 固定为 16-bit 编码输入"
                if (rate !in AAC_RATES) return "${prefix}AAC 支持 8 / 11.025 / 12 / 16 / 22.05 / 24 / 32 / 44.1 / 48 / 64 / 88.2 / 96 kHz 采样率"
                if (bitrate !in 16..320) return "${prefix}AAC 码率范围 16–320 kbps"
            }
            "mp3" -> {
                if (bits != 16) return "${prefix}MP3 固定为 16-bit 编码输入"
                if (rate !in MP3_RATES) return "${prefix}MP3 支持 8 / 11.025 / 12 / 16 / 22.05 / 24 / 32 / 44.1 / 48 kHz 采样率"
                if (bitrate !in 8..320) return "${prefix}MP3 码率范围 8–320 kbps"
            }
            "ogg" -> {
                if (bits != 16) return "${prefix}Opus (.ogg) 固定为 16-bit 编码输入"
                if (rate != 48000) return "${prefix}Opus (.ogg) 固定以 48 kHz 采样"
                if (bitrate !in 16..256) return "${prefix}Opus 码率范围 16–256 kbps"
            }
        }
        return null
    }

    private fun normalizeTrackReq(m: Map<*, *>, globalRate: Int, globalBits: Int, globalCh: Int, globalContainer: String, globalBitrate: Int): TrackReq {
        var container = ((m["container"] as? String) ?: globalContainer).lowercase(Locale.US)
        val rate0 = ((m["sampleRate"] as? Number)?.toInt()) ?: globalRate
        val bits0 = ((m["bitDepth"] as? Number)?.toInt()) ?: globalBits
        val ch0 = ((m["channels"] as? Number)?.toInt()) ?: globalCh
        val br0 = ((m["bitrateKbps"] as? Number)?.toInt()) ?: globalBitrate
        val rate = if (container == "ogg") 48000 else rate0
        var bits = bits0
        if (isLossy(container) || container == "flac") bits = 16
        if (container == "wav" && bits == 32) bits = 24
        val bitrate = if (isLossy(container)) br0.coerceIn(8, if (container == "ogg") 256 else 320) else 0
        validateFormat(container, bits, rate, ch0, bitrate, "逐轨规格：")?.let { throw EngineException(it) }
        return TrackReq(rate, bits, ch0, container, bitrate)
    }

    private fun parseSpec(args: Map<String, Any?>): Spec {
        val rate = ((args["sampleRate"] as? Number)?.toInt()) ?: 48000
        val bits = ((args["bitDepth"] as? Number)?.toInt()) ?: 24
        val chans = ((args["channels"] as? Number)?.toInt()) ?: 1
        val container = ((args["container"] as? String) ?: "wav").lowercase(Locale.US)
        val preset = (args["presetName"] as? String)?.takeIf { it.isNotBlank() } ?: "自定义规格"
        val keys = (args["deviceKeys"] as? List<*>)?.mapNotNull { it as? String }?.filter { it.isNotBlank() }?.distinct() ?: emptyList()
        // Blank means "generate 录音-N-设备 automatically"; a non-blank title is used only when
        // explicitly requested by the caller.
        val title = (args["title"] as? String)?.trim().orEmpty()
        val screenAudio = args["screenAudio"] == true
        val monitor = args["monitor"] == true
        val rawBitrate = ((args["bitrateKbps"] as? Number)?.toInt()) ?: 128
        val effBits = if (isLossy(container) || container == "flac") 16 else bits
        val effRate = if (container == "ogg") 48000 else rate
        val effBitrate = if (isLossy(container)) rawBitrate else 0
        validateFormat(container, effBits, effRate, chans, effBitrate, "")?.let { throw EngineException(it) }
        if (keys.isEmpty() && !screenAudio) throw EngineException("请至少选择 1 个输入设备（麦克风或屏幕声）")
        if (screenAudio && !ScreenAudioCapture.supported()) throw EngineException("屏幕音频内录需要 Android 10 及以上系统")
        val overrides = mutableMapOf<String, TrackReq>()
        val rawMap = args["trackSpecs"] as? Map<*, *>
        if (rawMap != null) {
            for ((k, v) in rawMap) {
                val key = k as? String ?: continue
                val m = v as? Map<*, *> ?: continue
                overrides[key] = normalizeTrackReq(m, effRate, if (isLossy(container) || container == "flac") 16 else effBits, chans, container, if (isLossy(container)) effBitrate else 128)
            }
        }
        // A stored global format always supplies schema-valid global values.
        val processingRaw = args["processing"]
        val trackProcessingRaw = args["trackProcessing"]
        return Spec(effRate, if (isLossy(container) || container == "flac") 16 else effBits, chans, container, effBitrate, preset, keys, title, screenAudio, monitor, overrides, processingRaw, trackProcessingRaw)
    }

    private fun reqFor(spec: Spec, slotKey: String): TrackReq {
        spec.trackSpecs[slotKey]?.let { return it }
        return TrackReq(spec.sampleRate, spec.bitDepth, spec.channels, spec.container, spec.bitrateKbps)
    }

    private fun extForContainer(container: String): String = when (container) {
        "wav" -> "wav"
        "flac" -> "flac"
        "m4a" -> "m4a"
        "aac" -> "aac"
        "mp3" -> "mp3"
        "ogg" -> "ogg"
        else -> "pcm"
    }

    private fun mimeForContainer(container: String): String = when (container) {
        "wav" -> "audio/wav"
        "flac" -> "audio/flac"
        "m4a" -> "audio/mp4"
        "aac" -> "audio/aac"
        "mp3" -> "audio/mpeg"
        "ogg" -> "audio/ogg"
        else -> "application/octet-stream"
    }

    private fun rateText(rate: Int): String =
        if (rate % 1000 == 0) "${rate / 1000} kHz" else String.format(Locale.US, "%.1f kHz", rate / 1000.0)

    private fun rateListText(rates: List<Int>): String =
        if (rates.isEmpty()) "未知" else rates.joinToString(" / ") { rateText(it) }

    private fun channelText(ch: Int): String = if (ch >= 2) "${ch} 声道" else "单声道"

    private fun bitsOfEncoding(enc: Int): Int = AudioMath.bitDepthForEncoding(enc)

    // ---------------------------------------------------------------------
    // Planning structures
    // ---------------------------------------------------------------------

    private class TrackPlan(
        val slotKey: String,
        val displayName: String,
        val deviceKey: String,
        val deviceLabel: String,
        val deviceCategory: String,
        val streamChannel: String, // "L", "R" or ""
        var sampleRate: Int,
        val channels: Int,
        var bitDepth: Int,
        var encoding: Int,
        var container: String,
        val bitrateKbps: Int = 0,
        val warnings: MutableList<String> = mutableListOf(),
    ) {
        var procConfig: ProcConfig? = null
        var processor: TrackProcessor? = null
        var procFile: File? = null
        var procWriter: BaseTrackFileWriter? = null
        @Volatile var processedFrames: Long = 0L
        var isProcessed: Boolean = false
        var sourceTrackId: String = ""
        var index: Int = 0
        var trackId: String = ""
        var fileName: String = ""
        var downloadName: String = ""
        var downloadUri: String = ""
        var downloadPath: String = ""
        var file: File? = null
        var writer: BaseTrackFileWriter? = null
        @Volatile var frames: Long = 0L
        @Volatile var lastPeak: Double = 0.0
        @Volatile var peakHold: Double = 0.0
        @Volatile var activeBytes: Long = 0L
        @Volatile var error: String? = null
        @Volatile var startedOffsetMs: Long = 0L
        val spectrum: FloatArray = FloatArray(SPECTRUM_BINS)
        // Live sliding-window waveform: one peak per 50 ms block (kept for the latest 24 s).
        val waveLock = Any()
        val wave = ArrayDeque<Float>()
        var waveBucketFrames: Int = 0
        var waveBucketPeak: Float = 0f
        var waveBucketSizeFrames: Int = max(1, sampleRate / 20)
        var fullWaveform: List<Double> = emptyList()

        fun targetEncodingCode(): Int = when {
            container == "flac" || isLossy(container) -> AudioFormat.ENCODING_PCM_16BIT
            bitDepth >= 32 -> if (container == "wav") AudioFormat.ENCODING_PCM_24BIT_PACKED else AudioFormat.ENCODING_PCM_FLOAT
            bitDepth == 24 -> AudioFormat.ENCODING_PCM_24BIT_PACKED
            else -> AudioFormat.ENCODING_PCM_16BIT
        }

        fun liveWaveform(maxBars: Int = 360): List<Double> = synchronized(waveLock) {
            val list = if (wave.size <= maxBars) wave.toList() else wave.toList().subList(wave.size - maxBars, wave.size)
            list.map { val d = it.toDouble().coerceIn(0.0, 1.0); round2d(d) }
        }

        fun pushWavePeak(peak: Float) {
            synchronized(waveLock) {
                if (wave.isNotEmpty()) {
                    // Keep a visible minimum so the window rhythm is readable.
                    wave.add(peak.coerceIn(0f, 1f))
                } else {
                    wave.add(peak.coerceIn(0f, 1f))
                }
                while (wave.size > 480) wave.removeFirst() // 24 s window at 50 ms per bar
            }
        }

        fun trimLiveToMs(ms: Long) {
            synchronized(waveLock) {
                val keep = max(0, (ms / 50L).toInt())
                while (wave.size > keep) wave.removeLast()
                waveBucketFrames = 0
                waveBucketPeak = 0f
            }
        }

        /** Overwrite resume starts a fresh live window at the cut point. */
        fun resetLiveWave() {
            synchronized(waveLock) {
                wave.clear()
                waveBucketFrames = 0
                waveBucketPeak = 0f
            }
        }

        private fun round2d(v: Double): Double = Math.round(v * 100.0) / 100.0
    }

    private class StreamPlan(
        var order: Int = 0,
        val deviceKey: String,
        val deviceTitle: String,
        val deviceCategory: String,
        val isBluetooth: Boolean,
        val splitStereo: Boolean,
        var sampleRate: Int,
        val channels: Int,
        var encoding: Int,
        val container: String,
        val tracks: List<TrackPlan>,
        val warnings: MutableList<String> = mutableListOf(),
        val isScreen: Boolean = false,
    ) {
        var source: Int = MediaRecorder.AudioSource.UNPROCESSED
        var entry: DeviceEntry? = null
        var record: AudioRecord? = null
        var worker: Thread? = null
        @Volatile var routed: String = ""
        @Volatile var routedOk: Boolean = false
        @Volatile var routeMismatch: String? = null
        @Volatile var bytes: Long = 0L
        @Volatile var frames: Long = 0L
        @Volatile var error: String? = null
        @Volatile var silenced: Boolean = false
        @Volatile var startedOffsetMs: Long = 0L
        @Volatile var sourceNote: String = ""
    }

    private class ActiveSession(
        val id: String,
        val title: String,
        val dir: File,
        val presetName: String,
        val requestedSpec: Spec,
        val streams: List<StreamPlan>,
        val tracks: List<TrackPlan>,
        val extraTracks: MutableList<TrackPlan> = mutableListOf(),
        val unprocessedSupported: Boolean,
        val model: String,
        val manufacturer: String,
        val androidRelease: String,
        val sdk: Int,
        val autoNamed: Boolean,
        @Volatile var monitor: Boolean = false,
    ) {
        @Volatile var accumulatedActiveMs: Long = 0L
        @Volatile var activeStartElapsed: Long = 0L
        @Volatile var running: Boolean = true
        @Volatile var paused: Boolean = false
        @Volatile var fatalError: String? = null
        var createdAtMs: Long = System.currentTimeMillis()
        @Volatile var stoppedAtMs: Long = 0L
        @Volatile var startedAtElapsed: Long = 0L
        var startVerified: Boolean = false
    }

    private val autoTitleRegex = Regex("^录音-(\\d+)-")

    /** Next number only counts recordings that still exist and were not manually renamed. */
    private fun nextAutoNumber(): Int {
        var maxNum = 0
        for (s in scanSessionSummaries()) {
            if (s["autoNamed"] != true) continue
            val title = s["title"]?.toString() ?: continue
            val n = autoTitleRegex.find(title)?.groupValues?.getOrNull(1)?.toIntOrNull() ?: continue
            if (n > maxNum) maxNum = n
        }
        return maxNum + 1
    }

    private fun deviceSummaryOf(streams: List<StreamPlan>): String {
        val labels = mutableListOf<String>()
        for (st in streams) {
            for (t in st.tracks) {
                val label = t.deviceLabel.takeIf { it.isNotBlank() } ?: st.deviceTitle
                if (!labels.contains(label)) labels.add(label)
            }
        }
        return labels.joinToString("+").ifBlank { "设备" }
    }

    private fun sanitizeFileName(input: String, fallback: String, maxLen: Int = 48): String {
        var s = input.trim().replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001F]"), "-")
        s = s.replace(Regex("\\s+"), " ").trim('.', ' ')
        if (s.isBlank()) s = fallback
        if (s.length > maxLen) s = s.take(maxLen).trim()
        return s.ifBlank { fallback }
    }

    private fun nextAutoTitle(deviceField: String): String {
        val n = nextAutoNumber()
        val dev = sanitizeFileName(deviceField, "设备", 28)
        return "录音-$n-$dev"
    }

    private class EngineException(message: String) : Exception(message)

    private fun negotiateRate(d: DeviceEntry, requested: Int): Int {
        val rates = d.rates
        if (rates.isEmpty() || rates.contains(requested)) return requested
        return rates.filter { it <= requested }.maxOrNull() ?: rates.minOrNull() ?: requested
    }

private fun negotiateCaptureEncoding(d: DeviceEntry, requestedBits: Int): Int {
        val allowedBits = listOf(16, 24, 32)
        val ordered = allowedBits.filter { it == requestedBits } +
            allowedBits.filter { it < requestedBits }.sortedDescending() +
            allowedBits.filter { it > requestedBits }.sorted()
        val declared = d.encodings
        for (bits in ordered) {
            val preferred: Int
            val alternate: Int?
            when (bits) {
                16 -> { preferred = AudioFormat.ENCODING_PCM_16BIT; alternate = null }
                24 -> { preferred = AudioFormat.ENCODING_PCM_24BIT_PACKED; alternate = null }
                else -> {
                    preferred = AudioFormat.ENCODING_PCM_FLOAT
                    alternate = AudioFormat.ENCODING_PCM_32BIT
                }
            }
            if (declared.isEmpty() || declared.contains(preferred)) return preferred
            if (alternate != null && declared.contains(alternate)) return alternate
        }
        return AudioFormat.ENCODING_PCM_16BIT
    }

    private fun fallbackNotesFor(
        d: DeviceEntry,
        rate: Int,
        enc: Int,
        channels: Int,
        reqRate: Int,
        reqBits: Int,
        reqChannels: Int,
    ): MutableList<String> {
        val notes = mutableListOf<String>()
        val bits = bitsOfEncoding(enc)
        if (rate != reqRate) {
            notes.add("${d.name} 最高可用 ${rateText(rate)} 采样，低于所选 ${rateText(reqRate)}；已自动按设备实际能力 ${rateText(rate)} 录制（不重采样）。")
        }
        if (bits < reqBits) {
            notes.add("${d.name} 不支持所选 ${reqBits}-bit，已自动按设备支持的 ${bits}-bit 录制。")
        }
        if (reqChannels == 2 && channels == 1) {
            notes.add("${d.name} 不支持立体声采集，已自动降级为单声道分轨。")
        }
        return notes
    }

    private fun buildStreams(spec: Spec): List<StreamPlan> {
        val available = discover()
        if (available.isEmpty() && !spec.screenAudio) {
            throw EngineException("没有检测到可用输入设备。请先授予麦克风/蓝牙权限，并确认系统音频服务正常。")
        }
        val selected = mutableListOf<DeviceEntry>()
        val missing = mutableListOf<String>()
        for (k in spec.deviceKeys) {
            val e = available.firstOrNull { it.key == k }
            if (e != null) selected.add(e) else missing.add(k)
        }
        if (missing.isNotEmpty()) throw EngineException("以下设备已断开或当前不可用：${missing.joinToString("、")}。请刷新设备列表后重选。")
        if (selected.isEmpty() && !spec.screenAudio) throw EngineException("请至少选择 1 个输入设备（麦克风或屏幕声）")

        val builtins = selected.filter { it.category == "builtin" }.sortedBy { builtinRank(it) }
        val bluetooths = selected.filter { it.category == "bluetooth" }
        val externals = selected.filter { it.category == "usb" || it.category == "wired" }
        if (bluetooths.size > 1) throw EngineException("同时仅支持接入 1 个蓝牙耳麦（系统 SCO 通道一次只能路由到 1 个蓝牙输入）")

        val streams = mutableListOf<StreamPlan>()

        // ---- Built-in microphones ------------------------------------------------
        if (builtins.isNotEmpty()) {
            val primary = builtins.first()
            if (builtins.size >= 2) {
                val secondary = builtins[1]
                val canStereo = primary.maxChannels >= 2 &&
                    (primary.channelCounts.isEmpty() || primary.channelCounts.contains(2))
                if (canStereo) {
                    val slotA = "${primary.key}|L"
                    val slotB = "${secondary.key}|R"
                    val rA = reqFor(spec, slotA)
                    val rB = reqFor(spec, slotB)
                    val pRate = negotiateRate(primary, min(rA.sampleRate, rB.sampleRate))
                    val wantBits = max(rA.bitDepth, rB.bitDepth)
                    val pEnc = negotiateCaptureEncoding(primary, wantBits)
                    val capBits = bitsOfEncoding(pEnc)
                    val firstLabel = uniqueBuiltinName(primary, builtins, 0)
                    val secondLabel = uniqueBuiltinName(secondary, builtins, 1)
                    val warnA = fallbackNotesFor(primary, pRate, pEnc, 1, rA.sampleRate, rA.bitDepth, 1)
                    val warnB = fallbackNotesFor(secondary, pRate, pEnc, 1, rB.sampleRate, rB.bitDepth, 1)
                    val sharedNote = "两条内置分轨来自同一条立体声阵列采集流（L/R 拆分），并非两次独立打开麦克风；应用不改变每声道样本。"
                    if (!warnA.contains(sharedNote)) warnA.add(sharedNote)
                    if (!warnB.contains(sharedNote)) warnB.add(sharedNote)
                    val a = TrackPlan(
                        slotKey = slotA, displayName = "$firstLabel · L", deviceKey = primary.key, deviceLabel = firstLabel,
                        deviceCategory = "builtin", streamChannel = "L", sampleRate = pRate,
                        channels = 1, bitDepth = rA.bitDepth, encoding = pEnc, container = rA.container,
                        bitrateKbps = rA.bitrateKbps, warnings = warnA
                    )
                    val b = TrackPlan(
                        slotKey = slotB, displayName = "$secondLabel · R", deviceKey = secondary.key, deviceLabel = secondLabel,
                        deviceCategory = "builtin", streamChannel = "R", sampleRate = pRate,
                        channels = 1, bitDepth = rB.bitDepth, encoding = pEnc, container = rB.container,
                        bitrateKbps = rB.bitrateKbps, warnings = warnB
                    )
                    streams.add(StreamPlan(
                        deviceKey = primary.key, deviceTitle = primary.name, deviceCategory = "builtin",
                        isBluetooth = false, splitStereo = true, sampleRate = pRate,
                        channels = 2, encoding = pEnc, container = rA.container, tracks = listOf(a, b), warnings = mutableListOf()))
                } else {
                    // Two independent mono streams; each device negotiates its own capability.
                    for ((i, d) in builtins.withIndex()) {
                        val slot = "${d.key}|"
                        val req = reqFor(spec, slot)
                        val rate = negotiateRate(d, req.sampleRate)
                        val enc = negotiateCaptureEncoding(d, req.bitDepth)
                        val label = uniqueBuiltinName(d, builtins, i)
                        val warn = fallbackNotesFor(d, rate, enc, 1, req.sampleRate, req.bitDepth, req.channels)
                        warn.add("当前内置麦克风不支持立体声阵列采集，已改为独立单声道采集流。")
                        val t = TrackPlan(slot, label, d.key, label, "builtin", "", rate, 1, req.bitDepth, enc, req.container, req.bitrateKbps, warn)
                        streams.add(StreamPlan(
                            deviceKey = d.key, deviceTitle = d.name, deviceCategory = "builtin",
                            isBluetooth = false, splitStereo = false, sampleRate = rate,
                            channels = 1, encoding = enc, container = req.container, tracks = listOf(t), warnings = mutableListOf()))
                    }
                }
            } else {
                val d = primary
                val slot = "${d.key}|"
                val req = reqFor(spec, slot)
                val rate = negotiateRate(d, req.sampleRate)
                val enc = negotiateCaptureEncoding(d, req.bitDepth)
                val canStereo = d.maxChannels >= 2 &&
                    (d.channelCounts.isEmpty() || d.channelCounts.contains(2))
                val ch = if (req.channels == 2 && canStereo) 2 else 1
                val targetCh = if (ch == 2) 2 else 1
                val warn = fallbackNotesFor(d, rate, enc, ch, req.sampleRate, req.bitDepth, req.channels)
                val label = uniqueBuiltinName(d, builtins, 0)
                val t = TrackPlan(slot, label, d.key, label, "builtin", "", rate, ch, req.bitDepth, enc, req.container, req.bitrateKbps, warn)
                streams.add(StreamPlan(
                    deviceKey = d.key, deviceTitle = d.name, deviceCategory = "builtin",
                    isBluetooth = false, splitStereo = false, sampleRate = rate,
                    channels = targetCh, encoding = enc, container = req.container, tracks = listOf(t), warnings = mutableListOf()))
            }
        }

        // ---- Bluetooth headsets ------------------------------------------------
        if (bluetooths.isNotEmpty()) {
            val bt = bluetooths[0]
            val slot = "${bt.key}|"
            val req = reqFor(spec, slot)
            val rates = bt.rates
            val btRate = when {
                req.sampleRate <= 8000 && rates.contains(8000) -> 8000
                rates.contains(16000) -> 16000
                rates.contains(8000) -> 8000
                rates.isNotEmpty() -> rates.first()
                else -> if (req.sampleRate <= 8000) 8000 else 16000
            }
            val warn = mutableListOf(
                "蓝牙输入由系统 SCO 通道提供，实际格式为 ${rateText(btRate)} · 16-bit · 单声道；应用不做重采样或增强。",
            )
            if (req.sampleRate != btRate || req.bitDepth != 16 || req.channels != 1) {
                warn.add("蓝牙 SCO 不适配所选规格，该轨已按系统蓝牙输入能力自动适配；可在此轨规格中单独设置输出格式。")
            }
            val label = "蓝牙耳麦"
            val t = TrackPlan(slot, bt.name, bt.key, label, "bluetooth", "", btRate, 1, 16, AudioFormat.ENCODING_PCM_16BIT, req.container, req.bitrateKbps, warn)
            streams.add(StreamPlan(
                deviceKey = bt.key, deviceTitle = bt.name, deviceCategory = "bluetooth", isBluetooth = true,
                splitStereo = false, sampleRate = btRate, channels = 1, encoding = AudioFormat.ENCODING_PCM_16BIT,
                container = req.container, tracks = listOf(t), warnings = mutableListOf()))
        }

        // ---- USB / Type-C / wired headsets & sound cards ------------------------
        val nameCounter = mutableMapOf<String, Int>()
        for (d in externals) {
            val canStereo = d.maxChannels >= 2 &&
                (d.channelCounts.isEmpty() || d.channelCounts.contains(2))
            val baseLabel = d.shortName
            val count = (nameCounter[baseLabel] ?: 0) + 1
            nameCounter[baseLabel] = count
            val label = if (count > 1) "$baseLabel $count" else baseLabel
            if (canStereo) {
                val slotL = "${d.key}|L"
                val slotR = "${d.key}|R"
                val rL = reqFor(spec, slotL)
                val rR = reqFor(spec, slotR)
                val rate = negotiateRate(d, min(rL.sampleRate, rR.sampleRate))
                val enc = negotiateCaptureEncoding(d, max(rL.bitDepth, rR.bitDepth))
                val warnL = fallbackNotesFor(d, rate, enc, 1, rL.sampleRate, rL.bitDepth, 1)
                val warnR = fallbackNotesFor(d, rate, enc, 1, rR.sampleRate, rR.bitDepth, 1)
                warnL.add("检测到外接设备提供 2 路输入，已拆分为 2 条独立分轨，可分别试听、导出或单独设置规格。")
                val t1 = TrackPlan(slotL, "$label · 输入 1", d.key, label, d.category, "L", rate, 1, rL.bitDepth, enc, rL.container, rL.bitrateKbps, warnL)
                val t2 = TrackPlan(slotR, "$label · 输入 2", d.key, label, d.category, "R", rate, 1, rR.bitDepth, enc, rR.container, rR.bitrateKbps, warnR)
                streams.add(StreamPlan(
                    deviceKey = d.key, deviceTitle = d.name, deviceCategory = d.category, isBluetooth = false,
                    splitStereo = true, sampleRate = rate, channels = 2, encoding = enc,
                    container = rL.container, tracks = listOf(t1, t2), warnings = mutableListOf()))
            } else {
                val slot = "${d.key}|"
                val req = reqFor(spec, slot)
                val rate = negotiateRate(d, req.sampleRate)
                val enc = negotiateCaptureEncoding(d, req.bitDepth)
                val warn = fallbackNotesFor(d, rate, enc, 1, req.sampleRate, req.bitDepth, req.channels)
                val t = TrackPlan(slot, "$label · 输入", d.key, label, d.category, "", rate, 1, req.bitDepth, enc, req.container, req.bitrateKbps, warn)
                streams.add(StreamPlan(
                    deviceKey = d.key, deviceTitle = d.name, deviceCategory = d.category, isBluetooth = false,
                    splitStereo = false, sampleRate = rate, channels = 1, encoding = enc,
                    container = req.container, tracks = listOf(t), warnings = mutableListOf()))
            }
        }

        // ---- Optional screen/internal audio capture -----------------------------
        if (spec.screenAudio) {
            val slot = "screen|"
            val req = reqFor(spec, slot)
            val scContainer = if (req.container == "ogg") "ogg" else req.container
            val scRate = ScreenAudioCapture.CAPTURE_RATE
            val scCh = ScreenAudioCapture.CAPTURE_CHANNELS
            val warn = mutableListOf("屏幕音频为系统内录（MediaProjection 播放捕获），固定 48 kHz · 立体声采集，可单独设置保存格式；受 DRM 保护的音频按系统策略可能为静音。")
            if (req.channels != scCh) warn.add("屏幕内录固定为立体声采集轨，无法降为单声道采集；可在导出时转为单声道。")
            val t = TrackPlan(slot, "屏幕音频", "screen", "屏幕音频", "screen", "", scRate, scCh, 16, AudioFormat.ENCODING_PCM_16BIT, scContainer,
                if (isLossy(scContainer)) req.bitrateKbps else 0, warn)
            streams.add(StreamPlan(
                deviceKey = "screen", deviceTitle = "屏幕音频", deviceCategory = "screen", isBluetooth = false,
                splitStereo = false, sampleRate = scRate, channels = scCh, encoding = AudioFormat.ENCODING_PCM_16BIT,
                container = scContainer, tracks = listOf(t), warnings = mutableListOf(), isScreen = true))
        }

        if (streams.isEmpty()) throw EngineException("没有可用的输入设备组合")

        // ---- Distinct audio sources per concurrent stream ------------------------
        val unproc = unprocessedProperty()
        val used = mutableSetOf<Int>()
        fun take(vararg candidates: Int): Int {
            for (c in candidates) {
                if (!used.contains(c)) { used.add(c); return c }
            }
            val c = candidates.last(); used.add(c); return c
        }
        for (s in streams.filter { it.isScreen }) {
            s.source = MediaRecorder.AudioSource.REMOTE_SUBMIX
            s.sourceNote = "屏幕内录（MediaProjection · AudioPlaybackCapture）"
        }
        for (s in streams.filter { it.isBluetooth }) {
            s.source = take(
                MediaRecorder.AudioSource.VOICE_RECOGNITION,
                MediaRecorder.AudioSource.CAMCORDER,
                MediaRecorder.AudioSource.MIC,
            )
            s.sourceNote = "蓝牙 SCO 输入 · 系统语音识别源"
        }
        for (s in streams.filter { !it.isBluetooth && !it.isScreen }) {
            s.source = if (unproc) {
                take(
                    MediaRecorder.AudioSource.UNPROCESSED,
                    MediaRecorder.AudioSource.CAMCORDER,
                    MediaRecorder.AudioSource.VOICE_RECOGNITION,
                    MediaRecorder.AudioSource.MIC,
                )
            } else {
                take(
                    MediaRecorder.AudioSource.VOICE_RECOGNITION,
                    MediaRecorder.AudioSource.CAMCORDER,
                    MediaRecorder.AudioSource.MIC,
                    MediaRecorder.AudioSource.UNPROCESSED,
                )
            }
            s.sourceNote = if (s.source == MediaRecorder.AudioSource.UNPROCESSED) "系统未处理源 UNPROCESSED"
            else "系统原始采集源 ${AudioMath.audioSourceName(s.source)}（应用层不处理；机型/系统可能带有底层调音）"
            if (s.source != MediaRecorder.AudioSource.UNPROCESSED) {
                val warnNote = "由于多路并发或设备限制，此轨使用 ${AudioMath.audioSourceName(s.source)} 源；应用不添加任何效果，但系统可能应用该源自带的底层调音。"
                s.warnings.add(warnNote)
                for (t in s.tracks) if (!t.warnings.contains(warnNote)) t.warnings.add(warnNote)
            }
        }

        // ---- 0.2.3 实时处理链配置（按音轨匹配；未指定时回退到全局配置） ----------
        val trackProcMap = spec.trackProcessingRaw as? Map<*, *>
        for (st in streams) {
            for (t in st.tracks) {
                val raw = trackProcMap?.let { m ->
                    m[t.slotKey] ?: m[t.deviceKey]
                        ?: (if (t.streamChannel.isNotEmpty()) m["${t.deviceKey}|${t.streamChannel}"] else null)
                }
                t.procConfig = ProcConfig.parse(spec.processingRaw, raw, st.isBluetooth)
            }
        }
        // ---- Assign track indexes and working file names ------------------------
        var idx = 1
        var usbN = 0
        var wiredN = 0
        for ((si, s) in streams.withIndex()) {
            s.order = si
            for (t in s.tracks) {
                t.index = idx
                t.trackId = "t%02d".format(Locale.US, idx)
                val suffix = when {
                    s.isScreen -> "screen"
                    s.isBluetooth -> "bluetooth"
                    t.deviceCategory == "builtin" && t.streamChannel == "L" -> "builtin_main"
                    t.deviceCategory == "builtin" && t.streamChannel == "R" -> "builtin_back"
                    t.deviceCategory == "builtin" -> "builtin"
                    t.deviceCategory == "usb" -> { usbN++; "usb_$usbN" }
                    t.deviceCategory == "wired" -> { wiredN++; "wired_$wiredN" }
                    else -> "input_$idx"
                }
                val ext = extForContainer(t.container)
                // If the device's capture bit depth is lower than requested, record at the
                // actual lower capability instead of zero-padding to a fake higher bit depth.
                if (t.container != "flac" && !isLossy(t.container)) {
                    val capBits = bitsOfEncoding(t.encoding)
                    if (t.bitDepth > capBits) t.bitDepth = capBits
                }
                t.fileName = "tracks/track_%02d_%s.%s".format(Locale.US, idx, suffix, ext)
                idx++
            }
        }
        return streams
    }

    private fun uniqueBuiltinName(d: DeviceEntry, all: List<DeviceEntry>, index: Int): String {
        val base = describeBuiltin(d.info).second
        if (base != "内置麦克风") return base
        return "内置麦克风 ${index + 1}"
    }

    // ---------------------------------------------------------------------
    // Shared memory / in-app Bluetooth SCO management
    // ---------------------------------------------------------------------

    private fun startScoAndWait(): Boolean {
        val alreadyOn = try { am.isBluetoothScoOn } catch (_: Throwable) { false }
        if (alreadyOn) { scoOwnedByUs = false; return true }
        scoOwnedByUs = true
        try {
            am.startBluetoothSco()
        } catch (_: SecurityException) {
            scoOwnedByUs = false
            return false
        } catch (_: Throwable) {
            scoOwnedByUs = false
            return false
        }
        var elapsed = 0
        while (elapsed < 4200) {
            if (try { am.isBluetoothScoOn } catch (_: Throwable) { false }) return true
            if (elapsed >= 1400 && !modeChangedByUs && am.mode == AudioManager.MODE_NORMAL) {
                try {
                    am.mode = AudioManager.MODE_IN_COMMUNICATION
                    modeChangedByUs = true
                } catch (_: Throwable) { }
            }
            try { Thread.sleep(100) } catch (_: InterruptedException) { break }
            elapsed += 100
        }
        return try { am.isBluetoothScoOn } catch (_: Throwable) { false }
    }

    private fun stopScoIfOwned() {
        try {
            if (scoOwnedByUs) {
                am.stopBluetoothSco()
                scoOwnedByUs = false
            }
        } catch (_: Throwable) { scoOwnedByUs = false }
        if (modeChangedByUs) {
            try { am.mode = AudioManager.MODE_NORMAL } catch (_: Throwable) { }
            modeChangedByUs = false
        }
    }

    // ---------------------------------------------------------------------
    // Start
    // ---------------------------------------------------------------------

    fun startRecording(args: Map<String, Any?>, callback: (Map<String, Any?>) -> Unit) {
        ensure()
        // 0.2.3：开始正式录音前立即结束环境检测并释放麦克风
        stopEnvironmentProbeBlocking()
        if (!hasPermission(android.Manifest.permission.RECORD_AUDIO)) {
            callback(fail("尚未授予麦克风权限（RECORD_AUDIO），无法开始录音"))
            return
        }
        synchronized(lock) {
            if (state != STATE_IDLE) {
                callback(fail("当前正忙（$state），请先结束现有录音"))
                return
            }
            state = STATE_PREPARING
        }
        emitState(mapOf("message" to "正在准备输入设备…"))
        // Foreground service must be up before AudioRecord starts capturing. MediaProjection
        // capture requires its own foreground service type on Android 14+.
        try {
            RecorderService.start(app, args["screenAudio"] == true)
        } catch (t: Throwable) {
            synchronized(lock) { state = STATE_IDLE }
            emitState()
            callback(fail("无法启动录音前台服务：${t.message ?: "未知错误"}"))
            return
        }
        Thread({
            var s: ActiveSession? = null
            try {
                s = prepareAndStart(args)
                synchronized(lock) {
                    active = s
                    state = STATE_RECORDING
                }
                emitState(mapOf("sessionId" to s.id))
                startTicker(s)
                callback(mapOf(
                    "ok" to true,
                    "session" to sessionRuntimeHeader(s),
                    "tracks" to s.tracks.map { trackRuntimeMap(it) },
                ))
            } catch (t: Throwable) {
                val msg = t.message ?: t.javaClass.simpleName
                if (s != null) {
                    try { cleanupPartial(s) } catch (_: Throwable) { }
                }
                stopScoIfOwned()
                synchronized(lock) { active = null; state = STATE_IDLE }
                RecorderService.stop(app)
                emitState(mapOf("error" to msg))
                callback(fail(msg))
            }
        }, "chenglu-start").start()
    }

private fun prepareAndStart(args: Map<String, Any?>): ActiveSession {
        val spec = parseSpec(args)
        val id = makeSessionId()
        val dir = File(sessionsRoot, id)
        if (!dir.mkdirs()) throw EngineException("无法创建录音文件夹（存储空间不足？）")
        val trackDir = File(dir, "tracks")
        if (!trackDir.mkdirs()) throw EngineException("无法创建分轨文件夹")
        val workDir = File(dir, "work")
        if (!workDir.mkdirs()) throw EngineException("无法创建临时工作区")

        val streams = buildStreams(spec)
        val tracks = streams.flatMap { it.tracks }
        val autoNamed = spec.title.isBlank()
        val finalTitle = if (autoNamed) nextAutoTitle(deviceSummaryOf(streams)) else sanitizeFileName(spec.title, "录音", 48)
        val baseTitle = sanitizeFileName(finalTitle, "录音", 48)
        for (t in tracks) {
            val ext = extForContainer(t.container)
            val devPart = sanitizeFileName(t.deviceLabel, "输入", 18)
            val chTag = when (t.streamChannel) { "L" -> "_L"; "R" -> "_R"; else -> "" }
            t.downloadName = "${baseTitle}_%02d_%s%s.%s".format(Locale.US, t.index, devPart, chTag, ext)
        }

        val s = ActiveSession(
            id = id, title = finalTitle, dir = dir, presetName = spec.presetName,
            requestedSpec = spec, streams = streams, tracks = tracks,
            unprocessedSupported = unprocessedProperty(),
            model = Build.MODEL.trim(), manufacturer = Build.MANUFACTURER.trim(),
            androidRelease = Build.VERSION.RELEASE, sdk = Build.VERSION.SDK_INT,
            autoNamed = autoNamed, monitor = spec.monitor,
        )

        try {
            // Bluetooth SCO first (if needed), then re-read devices so AudioDeviceInfo handles are fresh.
            if (streams.any { it.isBluetooth }) {
                if (!startScoAndWait()) {
                    throw EngineException("蓝牙耳麦未能建立 SCO 输入通道。请确认蓝牙耳麦已连接并允许“通话音频”，然后刷新设备重试。部分机型只能同时使用 1 个蓝牙耳麦。")
                }
            }
            val fresh = discover()
            for (st in streams) {
                if (st.isScreen) continue
                val e = fresh.firstOrNull { it.key == st.deviceKey }
                    ?: throw EngineException("设备在启动前断开：${st.deviceTitle}")
                if (st.isBluetooth && e.info.type != AudioDeviceInfo.TYPE_BLUETOOTH_SCO && e.info.type != AudioDeviceInfo.TYPE_BLE_HEADSET) {
                    throw EngineException("蓝牙设备 ${st.deviceTitle} 当前未处于可采集的 SCO 状态")
                }
                st.entry = e
            }

            // Build AudioRecord objects. USB / external devices may reject the planned format,
            // so each stream is probed with automatic fallbacks before giving up.
            val startOrder = streams.sortedWith(compareBy<StreamPlan> {
                when {
                    it.isBluetooth -> 0
                    it.deviceCategory == "builtin" -> 1
                    it.isScreen -> 3
                    else -> 2
                }
            })
            for (st in startOrder) {
                if (st.isScreen) {
                    val rec: AudioRecord = try {
                        ScreenAudioCapture.createRecord()
                    } catch (t: Throwable) {
                        throw EngineException(t.message ?: "无法创建屏幕音频采集通道")
                    }
                    st.record = rec
                    continue
                }
                st.record = createCaptureRecord(st, st.entry!!)
            }

            // Every track captures into a raw timeline work file first. The final container is
            // encoded from this timeline at stop time, so pause/overwrite works for every format
            // (including compressed formats that cannot be cut directly) without touching samples.
            // Writers are created only after the capture formats are final (fallback may change rate/encoding).
            for (t in tracks) {
                val wf = File(workDir, "%02d.work".format(Locale.US, t.index))
                wf.parentFile?.mkdirs()
                t.file = wf
                t.writer = TimelineWriter(wf, t.sampleRate, t.channels, t.encoding)
                // 0.2.3 实时处理链：仅当总开关开启且至少一个模块启用时构建处理器
                val pc = t.procConfig
                if (pc != null && pc.effective) {
                    if (spec.monitor || pc.shouldSaveProcessed) {
                        t.processor = TrackProcessor(pc, t.sampleRate, t.channels, t.encoding)
                    }
                    if (pc.shouldSaveProcessed) {
                        val pf = File(workDir, "%02d.proc".format(Locale.US, t.index))
                        t.procFile = pf
                        t.procWriter = TimelineWriter(pf, t.sampleRate, t.channels, t.encoding)
                    }
                }
            }

            // Optional live ear-monitor loopback (uses the first track's capture stream).
            if (spec.monitor) {
                EarMonitor.configure(true, tracks.firstOrNull()?.sampleRate ?: 48000)
            }

            // Start all hardware streams, then immediately launch reader threads.
            s.startedAtElapsed = SystemClock.elapsedRealtime()
            s.activeStartElapsed = s.startedAtElapsed
            for (st in startOrder) {
                val rec = st.record!!
                try {
                    rec.startRecording()
                } catch (t: Throwable) {
                    throw EngineException("启动「${st.deviceTitle}」采集失败：${t.message ?: "设备忙或不支持并发采集"}")
                }
                if (rec.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                    throw EngineException("「${st.deviceTitle}」未能进入录音状态（可能被其他应用占用）")
                }
                st.startedOffsetMs = SystemClock.elapsedRealtime() - s.startedAtElapsed
                for (t in st.tracks) t.startedOffsetMs = st.startedOffsetMs
                startWorker(s, st)
            }

            // Verification window: every stream must be routed correctly, not silenced and delivering frames.
            try { Thread.sleep(420) } catch (_: InterruptedException) { }
            val problems = mutableListOf<String>()
            for (st in startOrder) {
                val rec = st.record!!
                var ok: Boolean
                val silenced: Boolean
                if (st.isScreen) {
                    ok = true
                    silenced = false
                    st.routedOk = true
                    st.routed = "屏幕内录（MediaProjection）"
                } else {
                    val expected = st.entry!!.info
                    val routed = try { rec.routedDevice } catch (_: Throwable) { null }
                    ok = routeMatches(routed, expected)
                    st.routedOk = ok
                    st.routed = describeAudioDevice(routed)
                    if (!ok) {
                        val mismatch = if (st.routeMismatch != null) "${st.routeMismatch}，当前路由：${st.routed}" else "系统路由到「${st.routed}」，请求「${describeAudioDevice(expected)}」"
                        st.routeMismatch = mismatch
                    }
                    silenced = try {
                        val cfg = rec.activeRecordingConfiguration
                        cfg != null && cfg.isClientSilenced
                    } catch (_: Throwable) { false }
                    st.silenced = silenced
                }
                when {
                    rec.recordingState != AudioRecord.RECORDSTATE_RECORDING -> problems.add("${st.deviceTitle}：采集中断")
                    !ok -> problems.add("${st.deviceTitle}：${st.routeMismatch}")
                    silenced -> problems.add("${st.deviceTitle}：系统静音了输入")
                    st.frames <= 0L -> problems.add("${st.deviceTitle}：未收到数据")
                    st.error != null -> problems.add("${st.deviceTitle}：${st.error}")
                }
            }
            if (problems.isNotEmpty()) {
                throw EngineException("多轨启动校验未通过：" + problems.joinToString("；") + "。这通常表示系统音频策略不支持该并发组合，请减少同时选择的设备后重试。")
            }

            // Success: mark start time, persist initial manifest and mark verified.
            s.createdAtMs = System.currentTimeMillis()
            s.startVerified = true
            try {
                writeManifest(s, completed = false, stopReason = null)
            } catch (_: Throwable) {
                // Manifest rewrite at stop will handle it; recording itself shouldn't fail for this.
            }
            return s
        } catch (t: Throwable) {
            try { cleanupPartial(s) } catch (_: Throwable) { }
            EarMonitor.release()
            stopScoIfOwned()
            throw t
        }
    }

    /**
     * 创建一个采集流的 AudioRecord，并在设备拒绝规划格式时自动回退：
     * USB 声卡（UAC1/UAC2）常只支持 16-bit PCM 或仅特定采样率（48k/44.1k），或明确不支持浮点/24-bit 打包。
     * 回退顺序：原格式 → 原采样率 16-bit → 原采样率 32-bit（浮点失败时）→ 设备声明的采样率 × 原编码/16-bit。
     * 成功且格式发生变化时，把实际生效格式写回 StreamPlan / TrackPlan 并记录警告（不重采样、不改样本）。
     */
    private fun createCaptureRecord(st: StreamPlan, entry: DeviceEntry): AudioRecord {
        val channelMask = if (st.channels == 1) AudioFormat.CHANNEL_IN_MONO else AudioFormat.CHANNEL_IN_STEREO
        val candidates = mutableListOf<Pair<Int, Int>>() // rate to encoding
        fun add(r: Int, e: Int) {
            if (r > 0 && candidates.none { it.first == r && it.second == e }) candidates.add(r to e)
        }
        val origRate = st.sampleRate
        val origEnc = st.encoding
        add(origRate, origEnc)
        if (origEnc != AudioFormat.ENCODING_PCM_16BIT) add(origRate, AudioFormat.ENCODING_PCM_16BIT)
        if (origEnc == AudioFormat.ENCODING_PCM_FLOAT) add(origRate, AudioFormat.ENCODING_PCM_32BIT)
        val declared = entry.rates.filter { it > 0 }
        val orderedRates = if (declared.isEmpty()) listOf(48000, 44100) else declared.sortedByDescending {
            when (it) { 48000 -> 3; 44100 -> 2; 96000 -> 1; else -> 0 }
        }
        for (r in orderedRates) {
            if (r == origRate) continue
            add(r, origEnc)
            if (origEnc != AudioFormat.ENCODING_PCM_16BIT) add(r, AudioFormat.ENCODING_PCM_16BIT)
        }
        var lastError: Throwable? = null
        for ((rate, enc) in candidates) {
            val minBuf = try {
                AudioRecord.getMinBufferSize(rate, channelMask, enc)
            } catch (_: Throwable) { AudioRecord.ERROR_BAD_VALUE }
            if (minBuf <= 0) continue
            val bytesPerSec = rate * st.channels * AudioMath.bytesPerSample(enc)
            val bufferBytes = max(minBuf * 2, max(bytesPerSec / 4, 4096))
            val format = AudioFormat.Builder()
                .setEncoding(enc)
                .setSampleRate(rate)
                .setChannelMask(channelMask)
                .build()
            var rec: AudioRecord? = null
            try {
                rec = AudioRecord.Builder()
                    .setAudioSource(st.source)
                    .setAudioFormat(format)
                    .setBufferSizeInBytes(bufferBytes)
                    .build()
                if (rec.state != AudioRecord.STATE_INITIALIZED) {
                    try { rec.release() } catch (_: Throwable) { }
                    rec = null
                    continue
                }
                try {
                    val setOk = rec.setPreferredDevice(entry.info)
                    if (!setOk) st.routeMismatch = "系统拒绝了首选设备绑定"
                } catch (_: Throwable) { }
                if (rate != origRate || enc != origEnc) {
                    val bits = AudioMath.bitDepthForEncoding(enc)
                    val note = "「${st.deviceTitle}」不接受原定 ${rateText(origRate)} / ${AudioMath.bitDepthForEncoding(origEnc)}-bit 采集格式，已自动回退为 ${rateText(rate)} / $bits-bit（不重采样、不改样本）"
                    if (st.warnings.none { it.contains("自动回退") }) st.warnings.add(note)
                    for (t in st.tracks) {
                        t.sampleRate = rate
                        t.encoding = enc
                        t.bitDepth = bits
                        if (t.warnings.none { it.contains("自动回退") }) t.warnings.add(note)
                        t.waveBucketSizeFrames = max(1, rate / 20)
                    }
                    st.sampleRate = rate
                    st.encoding = enc
                }
                return rec
            } catch (t: Throwable) {
                lastError = t
                try { rec?.release() } catch (_: Throwable) { }
            }
        }
        throw EngineException("无法创建「${st.deviceTitle}」采集通道（${rateText(origRate)} · ${AudioMath.bitDepthForEncoding(origEnc)}-bit · ${channelText(st.channels)} · ${AudioMath.audioSourceName(st.source)}）：${lastError?.message ?: "设备不支持或并发资源不足"}")
    }

    /**
     * 多设备独立采集预检：在不真正启动录音的前提下，逐台打开输入、绑定首选设备并短暂采集，
     * 检查 (1) 系统实际路由是否到达所选设备、(2) 是否被系统静音、(3) 多台设备是否被系统折叠到同一个输入。
     * 返回 { ok, independent, reason, primaryKey, primaryTitle, results:[{key,title,ok,routed,routedOk,error,rate,bits}] }。
     * 仅探测可独立路由的硬件输入（屏幕内录 / 蓝牙 SCO 不参与独立判断）。
     */
    fun probeInputs(args: Map<String, Any?>): Map<String, Any?> {
        if (active != null) return mapOf("ok" to false, "error" to "正在录音中，无法检测输入设备", "independent" to false, "results" to emptyList<Any?>())
        val keys = (args["deviceKeys"] as? List<*>)?.mapNotNull { it?.toString() } ?: emptyList()
        if (keys.isEmpty()) return mapOf("ok" to true, "independent" to true, "results" to emptyList<Any?>())
        val opened = mutableListOf<AudioRecord>()
        var scoStarted = false
        try {
            val spec = parseSpec(args)
            val streams = buildStreams(spec)
            val fresh = discover()
            for (st in streams) {
                if (st.isScreen) continue
                val e = fresh.firstOrNull { it.key == st.deviceKey }
                    ?: throw EngineException("设备在检测前断开：${st.deviceTitle}")
                st.entry = e
            }
            if (streams.any { it.isBluetooth }) {
                scoStarted = try { startScoAndWait() } catch (_: Throwable) { false }
            }
            val probeStreams = streams.filter { !it.isScreen && !it.isBluetooth }
            val results = mutableListOf<Map<String, Any?>>()
            for (st in probeStreams) {
                val entry = st.entry!!
                val row = linkedMapOf<String, Any?>(
                    "key" to st.deviceKey,
                    "title" to st.deviceTitle,
                    "category" to st.deviceCategory,
                )
                var rec: AudioRecord? = null
                try {
                    rec = createCaptureRecord(st, entry)
                    opened.add(rec)
                    rec.startRecording()
                    if (rec.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                        throw IllegalStateException("未能进入录音状态（可能被占用）")
                    }
                    try { Thread.sleep(260) } catch (_: InterruptedException) { }
                    val routed = try { rec.routedDevice } catch (_: Throwable) { null }
                    val routedOk = routeMatches(routed, entry.info)
                    val silenced = try { rec.activeRecordingConfiguration?.isClientSilenced == true } catch (_: Throwable) { false }
                    row["ok"] = routedOk && !silenced
                    row["routedOk"] = routedOk
                    row["routed"] = describeAudioDevice(routed)
                    row["routedId"] = routed?.id ?: -1
                    row["routedType"] = routed?.type ?: -1
                    row["rate"] = st.sampleRate
                    row["bits"] = AudioMath.bitDepthForEncoding(st.encoding)
                    row["error"] = when {
                        silenced -> "系统静音了该输入（可能被其他应用或系统策略占用）"
                        !routedOk -> "系统实际路由到「${describeAudioDevice(routed)}」，不是所选设备"
                        else -> null
                    }
                } catch (t: Throwable) {
                    row["ok"] = false
                    row["routedOk"] = false
                    row["routed"] = null
                    row["error"] = t.message ?: "采集通道不可用"
                } finally {
                    if (rec != null) {
                        try { rec.stop() } catch (_: Throwable) { }
                        try { rec.release() } catch (_: Throwable) { }
                        opened.remove(rec)
                    }
                }
                results.add(row)
            }
            // Duplicate detection: if the system folded multiple devices onto one routed device/type,
            // Android reports the same AudioDeviceInfo id (or same type+address) for both captures.
            val signatures = results.mapNotNull { r ->
                if (r["ok"] != true) null else {
                    val id = (r["routedId"] as? Int) ?: -1
                    val text = r["routed"]?.toString().orEmpty().substringBefore(" (#")
                    if (id >= 0) "id:$id" else "t:$text"
                }
            }
            val duplicated = signatures.size != signatures.toSet().size
            val allOk = results.isNotEmpty() && results.all { it["ok"] == true }
            val independent = allOk && !duplicated
            val reason = when {
                independent -> null
                results.isEmpty() -> "没有可检测的硬件输入设备"
                !allOk -> results.filter { it["ok"] != true }.joinToString("；") { r -> "${r["title"]}：${r["error"] ?: "不可用"}" }
                duplicated -> "系统把多个设备合并到了同一个输入通道：" + results.joinToString("、") { r -> "${r["title"]}→${r["routed"]}" }
                else -> "无法确认设备能否独立采集"
            }
            val primary = results.firstOrNull { it["ok"] == true } ?: results.firstOrNull()
            val primaryKey = primary?.get("key")?.toString() ?: streams.firstOrNull()?.deviceKey
            val primaryTitle = primary?.get("title")?.toString() ?: streams.firstOrNull()?.deviceTitle
            return mapOf(
                "ok" to true,
                "independent" to independent,
                "reason" to reason,
                "primaryKey" to primaryKey,
                "primaryTitle" to primaryTitle,
                "results" to results,
                "suggestedMergedKeys" to listOfNotNull(primaryKey),
            )
        } catch (t: Throwable) {
            for (r in opened) {
                try { r.stop() } catch (_: Throwable) { }
                try { r.release() } catch (_: Throwable) { }
            }
            return mapOf("ok" to false, "error" to (t.message ?: "设备检测失败"), "independent" to false, "results" to emptyList<Any?>())
        } finally {
            if (scoStarted) try { stopScoIfOwned() } catch (_: Throwable) { }
        }
    }

    // ---------------------------------------------------------------------
    // 0.2.3 录音前环境检测（仅内存，不写文件；回调在后台线程返回）
    // ---------------------------------------------------------------------
    fun startEnvironmentProbe(args: Map<String, Any?>, callback: (Map<String, Any?>) -> Unit) {
        ensure()
        if (!hasPermission(android.Manifest.permission.RECORD_AUDIO)) {
            callback(fail("尚未授予麦克风权限（RECORD_AUDIO），无法环境检测"))
            return
        }
        if (envProbeRunning) {
            callback(fail("环境检测正在进行中"))
            return
        }
        val busy = synchronized(lock) { state != STATE_IDLE || active != null }
        if (busy) {
            callback(fail("正在录音中，请先结束录音再环境检测"))
            return
        }
        envProbeRunning = true
        envProbeStop = false
        val keys = (args["deviceKeys"] as? List<*>)?.mapNotNull { it as? String }?.filter { it.isNotBlank() } ?: emptyList()
        val clapTest = args["clapTest"] != false
        val maxSec = ((args["maxSec"] as? Number)?.toInt() ?: 11).coerceIn(5, 12)
        val th = Thread({
            var rec: AudioRecord? = null
            var scoStarted = false
            var result: Map<String, Any?>
            val startElapsed = SystemClock.elapsedRealtime()
            try {
                if (keys.isEmpty()) throw EngineException("请先选择要检测的输入设备")
                val probeArgs = mapOf(
                    "deviceKeys" to keys, "sampleRate" to 48000, "bitDepth" to 16, "channels" to 1,
                    "container" to "wav", "monitor" to false, "title" to "环境检测",
                )
                val spec = parseSpec(probeArgs)
                val streams = buildStreams(spec)
                val fresh = discover()
                for (st in streams) {
                    if (st.isScreen) continue
                    st.entry = fresh.firstOrNull { it.key == st.deviceKey }
                        ?: throw EngineException("设备已断开或不可用：${st.deviceTitle}")
                }
                val st = streams.firstOrNull { !it.isScreen } ?: throw EngineException("没有可检测的硬件输入设备")
                if (st.isBluetooth) {
                    scoStarted = try { startScoAndWait() } catch (_: Throwable) { false }
                    if (!scoStarted) throw EngineException("蓝牙麦克风未能建立 SCO 输入通道，请确认已连接并允许“通话音频”")
                }
                rec = createCaptureRecord(st, st.entry!!)
                rec.startRecording()
                if (rec.recordingState != AudioRecord.RECORDSTATE_RECORDING) throw EngineException("无法进入检测采集状态（麦克风可能被占用）")
                val rate = st.sampleRate
                val enc = st.encoding
                val ch = st.channels.coerceAtLeast(1)
                val bps = AudioMath.bytesPerSample(enc)
                val maxSamples = rate * maxSec
                val cap = ArrayList<Float>(maxSamples)
                val buf = ByteArray(max(4096, (rate / 10) * ch * bps))
                val deadline = startElapsed + maxSec * 1000L
                while (!envProbeStop && SystemClock.elapsedRealtime() < deadline && cap.size < maxSamples) {
                    val n = rec.read(buf, 0, buf.size)
                    if (n > 0) {
                        val usable = (n / (bps * ch)) * (bps * ch)
                        if (usable > 0) {
                            val samples = ProcPcm.decode(buf, 0, usable / bps, enc)
                            if (ch == 1) {
                                for (s in samples) if (cap.size < maxSamples) cap.add(s)
                            } else {
                                var i = 0
                                while (i + ch <= samples.size && cap.size < maxSamples) {
                                    var sum = 0f
                                    for (c in 0 until ch) sum += samples[i + c]
                                    cap.add(sum / ch)
                                    i += ch
                                }
                            }
                        }
                    } else if (n < 0) {
                        break
                    }
                }
                val samples = FloatArray(cap.size) { cap[it] }
                val elapsed = SystemClock.elapsedRealtime() - startElapsed
                result = EnvAnalyzer.analyze(samples, rate, elapsed, st.deviceTitle, st.isBluetooth, clapTest)
            } catch (t: Throwable) {
                result = fail(t.message ?: "环境检测失败")
            } finally {
                try { rec?.stop() } catch (_: Throwable) { }
                try { rec?.release() } catch (_: Throwable) { }
                if (scoStarted) try { stopScoIfOwned() } catch (_: Throwable) { }
                envProbeRunning = false
                envProbeThread = null
            }
            try { callback(result) } catch (_: Throwable) { }
        }, "chenglu-envprobe")
        envProbeThread = th
        th.start()
    }

    fun stopEnvironmentProbe(): Map<String, Any?> {
        envProbeStop = true
        return mapOf("ok" to true)
    }

    /** 开始正式录音前/离开录音台时调用：停止检测并等待麦克风释放。 */
    internal fun stopEnvironmentProbeBlocking(ms: Long = 1500) {
        if (!envProbeRunning) return
        envProbeStop = true
        try { envProbeThread?.join(ms) } catch (_: Throwable) { }
    }

    private fun routeMatches(routed: AudioDeviceInfo?, expected: AudioDeviceInfo): Boolean {
        if (routed == null) return false
        if (routed.type != expected.type) return false
        val ra = routed.address ?: ""
        val ea = expected.address ?: ""
        if (ea.isNotBlank() || ra.isNotBlank()) return ra == ea
        return routed.id == expected.id || (routed.productName?.toString() == expected.productName?.toString())
    }

    private fun describeAudioDevice(d: AudioDeviceInfo?): String {
        if (d == null) return "无"
        val addr = d.address?.takeIf { it.isNotBlank() }
        val pn = d.productName?.toString()?.takeIf { it.isNotBlank() && it != "unknown" }
        val extra = listOfNotNull(addr, pn).joinToString(" ")
        return "${typeShort(d.type)}${if (extra.isNotBlank()) " [$extra]" else ""} (#${d.id})"
    }

    private fun cleanupPartial(s: ActiveSession) {
        s.running = false
        for (st in s.streams) {
            try { st.record?.stop() } catch (_: Throwable) { }
        }
        for (st in s.streams) {
            try { st.worker?.join(600) } catch (_: Throwable) { }
        }
        for (st in s.streams) {
            try { st.record?.release() } catch (_: Throwable) { }
        }
        for (t in s.extraTracks) {
            try { t.writer?.finish() } catch (_: Throwable) { }
        }
        for (t in s.tracks) {
            try { t.procWriter?.finish() } catch (_: Throwable) { }
            try { t.writer?.finish() } catch (_: Throwable) { }
        }
        try { EarMonitor.release() } catch (_: Throwable) { }
        try { if (s.streams.any { it.isScreen }) ScreenAudioCapture.release() } catch (_: Throwable) { }
        try { s.dir.deleteRecursively() } catch (_: Throwable) { }
    }

    private fun makeSessionId(): String {
        val fmt = SimpleDateFormat("yyyyMMdd_HHmmss_SSS", Locale.US)
        var id = fmt.format(Date())
        var n = 0
        while (File(sessionsRoot, id).exists() || File(metadataRoot, "$id.json").exists()) {
            n++
            id = fmt.format(Date()) + "_$n"
        }
        return id
    }

    // ---------------------------------------------------------------------
    // Capture worker
    // ---------------------------------------------------------------------

    private fun startWorker(s: ActiveSession, st: StreamPlan) {
        val rec = st.record!!
        val frameBytes = st.channels * AudioMath.bytesPerSample(st.encoding)
        val blockBytes = max(frameBytes * 16, (st.sampleRate * frameBytes / 25).coerceAtMost(64 * 1024)) // ~40 ms per read
        val aligned = (blockBytes / frameBytes) * frameBytes
        val readBuf = ByteArray(max(aligned, frameBytes * 16))
        val splitLeft = if (st.splitStereo) ByteArray(readBuf.size / 2 + 8) else null
        val splitRight = if (st.splitStereo) ByteArray(readBuf.size / 2 + 8) else null
        val worker = Thread({
            try {
                while (s.running) {
                    if (s.paused) {
                        try { Thread.sleep(12) } catch (_: InterruptedException) { break }
                        continue
                    }
                    val n: Int
                    try {
                        n = rec.read(readBuf, 0, readBuf.size, AudioRecord.READ_BLOCKING)
                    } catch (t: Throwable) {
                        if (!s.running || s.paused) continue
                        throw t
                    }
                    if (n > 0) {
                        // AudioRecord.stop() can let a final in-flight read return after pause;
                        // drop it so nothing is appended past the pause/overwrite boundary.
                        if (s.paused) continue
                        val usable = (n / frameBytes) * frameBytes
                        if (usable <= 0) continue
                        val frames = (usable / frameBytes).toLong()
                        st.bytes += usable
                        st.frames += frames
                        if (st.splitStereo) {
                            val perChannel = AudioMath.deinterleaveStereo(readBuf, usable, st.encoding, splitLeft!!, splitRight!!)
                            if (perChannel > 0) {
                                writeTrack(st.tracks[0], splitLeft, perChannel, frames, s)
                                writeTrack(st.tracks[1], splitRight, perChannel, frames, s)
                            }
                        } else {
                            writeTrack(st.tracks[0], readBuf, usable, frames, s)
                        }
                    } else if (n < 0) {
                        if (!s.running || s.paused) continue
                        if (rec.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                            throw IllegalStateException("输入数据中断（错误码 $n）")
                        }
                    }
                }
            } catch (t: Throwable) {
                if (s.running && !s.paused) {
                    st.error = t.message ?: t.javaClass.simpleName
                    for (tr in st.tracks) if (tr.error == null) tr.error = st.error
                    if (s.fatalError == null) s.fatalError = "${st.deviceTitle}：${st.error}"
                }
            }
        }, "chenglu-stream-${st.order}")
        st.worker = worker
        worker.start()
    }

    private fun writeTrack(t: TrackPlan, data: ByteArray, len: Int, frames: Long, s: ActiveSession) {
        val w = t.writer ?: throw IllegalStateException("${t.displayName} 写入器不可用")
        val peak = AudioMath.peakMono(data, len, t.encoding)
        w.writePcm(data, 0, len)
        // 0.2.3：原件保持不变；处理器输出只写入独立的处理版 timeline，并用于监听
        var procBytes: ByteArray? = null
        val proc = t.processor
        if (proc != null) {
            try {
                val pb = proc.processBlock(data, 0, len)
                procBytes = pb
                t.procWriter?.writePcm(pb, 0, pb.size)
                if (t.procWriter != null) t.processedFrames += frames
            } catch (_: Throwable) {
                procBytes = null
            }
        }
        try {
            SpectrumAnalyzer.analyze(data, len, t.encoding, t.sampleRate, t.channels, t.spectrum, t.spectrum)
        } catch (_: Throwable) { }
        t.activeBytes += len
        t.frames += frames
        t.lastPeak = peak
        if (peak > t.peakHold) t.peakHold = peak
        // Live sliding-window waveform: aggregate capture blocks into 50 ms peak bars.
        synchronized(t.waveLock) {
            t.waveBucketFrames += frames.toInt()
            if (peak > t.waveBucketPeak) t.waveBucketPeak = peak.toFloat()
            val bucket = max(1, t.waveBucketSizeFrames)
            while (t.waveBucketFrames >= bucket) {
                t.waveBucketFrames -= bucket
                t.pushWavePeak(t.waveBucketPeak)
                t.waveBucketPeak = if (t.waveBucketFrames > 0) 0f else 0f
            }
        }
        if (s.monitor && s.tracks.isNotEmpty() && t === s.tracks[0]) {
            try {
                if (procBytes != null) EarMonitor.feed(procBytes, procBytes.size, t.encoding, t.channels, t.sampleRate)
                else EarMonitor.feed(data, len, t.encoding, t.channels, t.sampleRate)
            } catch (_: Throwable) { }
        }
        if (t.error != null && s.running) {
            // A previous transient read issue was marked; keep recording unless writer failed.
        }
    }

    private fun startTicker(s: ActiveSession) {
        val t = Thread({
            while (true) {
                val cur = active
                if (cur !== s) break
                if (cur.fatalError != null) {
                    val wasState: String? = synchronized(lock) {
                        if (active === cur && (state == STATE_RECORDING || state == STATE_PAUSED)) {
                            val w = state
                            state = STATE_STOPPING
                            w
                        } else null
                    }
                    if (wasState != null) {
                        emitState(mapOf("error" to cur.fatalError))
                        Thread({ finishSession(cur, wasState, null) }, "chenglu-finalize-fatal").start()
                    }
                    break
                }
                emit(tickEvent(cur))
                if (state == STATE_IDLE && active == null) break
                try { Thread.sleep(100) } catch (_: InterruptedException) { break }
            }
        }, "chenglu-ticker")
        ticker = t
        t.start()
    }

    private fun elapsedFor(s: ActiveSession): Long {
        return s.accumulatedActiveMs + if (state == STATE_RECORDING) {
            max(0L, SystemClock.elapsedRealtime() - s.activeStartElapsed)
        } else 0L
    }

    private fun tickEvent(s: ActiveSession): Map<String, Any?> {
        val trackMaps = s.tracks.sortedBy { it.index }.map { trackRuntimeMap(it) }
        return linkedMapOf(
            "type" to "tick",
            "state" to state,
            "sessionId" to s.id,
            "title" to s.title,
            "elapsedMs" to elapsedFor(s),
            "fatalError" to s.fatalError,
            "tracks" to trackMaps,
        )
    }

    private fun trackRuntimeMap(t: TrackPlan): Map<String, Any?> = linkedMapOf(
        "id" to t.trackId,
        "index" to t.index,
        "name" to t.displayName,
        "deviceLabel" to t.deviceLabel,
        "category" to t.deviceCategory,
        "streamChannel" to t.streamChannel,
        "sampleRate" to t.sampleRate,
        "channels" to t.channels,
        "bitDepth" to t.bitDepth,
        "container" to t.container,
        "levelDb" to AudioMath.dbfs(t.lastPeak),
        "peakHoldDb" to AudioMath.dbfs(t.peakHold),
        "frames" to t.frames,
        "durationMs" to if (t.sampleRate > 0) t.frames * 1000L / t.sampleRate else 0L,
        "bytes" to t.activeBytes,
        "error" to t.error,
        "warnings" to t.warnings.toList(),
        "fileName" to t.fileName,
        "downloadName" to t.downloadName,
        "bitDepth" to t.bitDepth,
        "container" to t.container,
        "bitrateKbps" to t.bitrateKbps,
        "slotKey" to t.slotKey,
        "spectrum" to synchronized(t.spectrum) { t.spectrum.map { round2(it.toDouble()) } },
        "waveform" to t.liveWaveform(),
        "pausedWaveform" to if (state == STATE_PAUSED) t.fullWaveform else emptyList<Double>(),
    )

    private fun sessionRuntimeHeader(s: ActiveSession): Map<String, Any?> = linkedMapOf(
        "id" to s.id,
        "title" to s.title,
        "presetName" to s.presetName,
        "sampleRate" to s.requestedSpec.sampleRate,
        "bitDepth" to s.requestedSpec.bitDepth,
        "channels" to s.requestedSpec.channels,
        "container" to s.requestedSpec.container,
        "trackCount" to s.tracks.size,
        "autoNamed" to s.autoNamed,
        "recordingMode" to if (s.streams.size > 1 || s.streams.any { it.splitStereo }) "多轨并发" else "单轨",
    )

    // ---------------------------------------------------------------------
    // Pause / resume / stop
    // ---------------------------------------------------------------------

    fun pauseRecording(callback: (Map<String, Any?>) -> Unit) {
        ensure()
        val s: ActiveSession
        val now = SystemClock.elapsedRealtime()
        synchronized(lock) {
            if (state != STATE_RECORDING || active == null) {
                callback(fail("当前没有正在进行的录音"))
                return
            }
            s = active!!
            state = STATE_PAUSED
            s.accumulatedActiveMs += max(0L, now - s.activeStartElapsed)
            s.paused = true
        }
        // Unblock worker reads without marking errors.
        for (st in s.streams) {
            try { st.record?.stop() } catch (_: Throwable) { }
        }
        // While paused the waveform must represent the WHOLE recording (not just the
        // last 24 s live window) so the timeline can be scrubbed to any overwrite point.
        emitState(mapOf("elapsedMs" to s.accumulatedActiveMs))
        Thread({
            try {
                for (t in s.tracks) {
                    val work = t.file
                    if (s.paused && work != null && work.exists()) {
                        val full = computeWaveformFromWork(work, t)
                        if (s.paused) t.fullWaveform = full
                    }
                }
                if (s.paused && active === s) emit(tickEvent(s))
            } catch (_: Throwable) { }
        }, "chenglu-pause-waveform").start()
        callback(mapOf("ok" to true, "state" to STATE_PAUSED, "elapsedMs" to s.accumulatedActiveMs))
    }

fun resumeRecording(overwriteMs: Long?, callback: (Map<String, Any?>) -> Unit) {
        ensure()
        val s: ActiveSession
        synchronized(lock) {
            if (state != STATE_PAUSED || active == null) {
                callback(fail("当前没有暂停中的录音"))
                return
            }
            s = active!!
            state = STATE_RESUMING
        }
        emitState()
        Thread({
            try {
                // Optional overwrite resume: discard everything after overwriteMs (in the raw
                // timeline work files) and continue recording from there. Clamped to [0, elapsed].
                val requested = overwriteMs
                if (requested != null) {
                    val targetMs = requested.coerceIn(0L, s.accumulatedActiveMs)
                    for (t in s.tracks) {
                        val frame = min(t.frames, targetMs * t.sampleRate / 1000L)
                        (t.writer as? TimelineWriter)?.truncateToFrame(frame)
                        synchronized(t.waveLock) {
                            t.frames = frame
                            t.activeBytes = frame * t.channels * AudioMath.bytesPerSample(t.encoding)
                            if (overwriteMs != null && overwriteMs < s.accumulatedActiveMs) {
                                t.resetLiveWave()
                            } else {
                                t.trimLiveToMs(targetMs)
                            }
                            t.fullWaveform = emptyList()
                            if (frame <= 0L) { t.peakHold = 0.0; t.lastPeak = 0.0 }
                        }
                    }
                    for (st in s.streams) {
                        // Keep the stream diagnostics consistent with the truncated timeline.
                        st.frames = st.tracks.sumOf { it.frames }
                        st.bytes = st.tracks.sumOf { it.activeBytes }
                    }
                    s.accumulatedActiveMs = targetMs
                }
                for (st in s.streams) {
                    val rec = st.record ?: throw EngineException("${st.deviceTitle} 采集器不存在")
                    try { rec.startRecording() } catch (t: Throwable) {
                        throw EngineException("恢复「${st.deviceTitle}」采集失败：${t.message ?: "设备已断开"}")
                    }
                    if (rec.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                        throw EngineException("「${st.deviceTitle}」未能恢复录音状态")
                    }
                    if (!st.isScreen) {
                        val expected = st.entry?.info
                        val routed = try { rec.routedDevice } catch (_: Throwable) { null }
                        if (expected != null && !routeMatches(routed, expected)) {
                            throw EngineException("「${st.deviceTitle}」恢复后路由异常，当前路由：${describeAudioDevice(routed)}")
                        }
                    }
                    st.startedOffsetMs = SystemClock.elapsedRealtime() - s.startedAtElapsed
                }
                s.activeStartElapsed = SystemClock.elapsedRealtime()
                s.paused = false
                synchronized(lock) { state = STATE_RECORDING }
                emitState(mapOf("elapsedMs" to s.accumulatedActiveMs))
                callback(mapOf("ok" to true, "state" to STATE_RECORDING, "elapsedMs" to s.accumulatedActiveMs))
            } catch (t: Throwable) {
                val msg = t.message ?: "恢复失败"
                synchronized(lock) { if (state == STATE_RESUMING) state = STATE_PAUSED }
                emitState(mapOf("error" to msg))
                callback(fail(msg))
            }
        }, "chenglu-resume").start()
    }

    fun stopRecording(callback: (Map<String, Any?>) -> Unit) {
        ensure()
        val s: ActiveSession
        val wasState: String
        synchronized(lock) {
            if ((state != STATE_RECORDING && state != STATE_PAUSED) || active == null) {
                callback(fail("当前没有正在进行的录音"))
                return
            }
            s = active!!
            wasState = state
            state = STATE_STOPPING
        }
        emitState()
        Thread({ finishSession(s, wasState, callback) }, "chenglu-finalize").start()
    }

    private fun finishSession(s: ActiveSession, wasState: String, callback: ((Map<String, Any?>) -> Unit)?) {
        val result = try {
            doFinalize(s, wasState)
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to ("保存录音时出错：" + (t.message ?: t.javaClass.simpleName)))
        }
        synchronized(lock) {
            if (active === s) active = null
            if (state == STATE_STOPPING || state == STATE_PAUSED || state == STATE_RECORDING || state == STATE_RESUMING) {
                state = STATE_IDLE
            }
        }
        try { RecorderService.stop(app) } catch (_: Throwable) { }
        stopScoIfOwned()
        if (result["ok"] == true) {
            emit(mapOf("type" to "saved", "session" to result["session"], "warning" to result["warning"]))
        }
        emitState(mapOf("error" to result["error"], "warning" to result["warning"]))
        callback?.invoke(result)
    }

private fun computeWaveformFromWork(work: File, t: TrackPlan): List<Double> {
        return try {
            val bits = AudioMath.bitDepthForEncoding(t.encoding)
            val isFloat = t.encoding == AudioFormat.ENCODING_PCM_FLOAT
            val src = StreamFloatSource(FileInputStream(work), t.sampleRate, t.channels, bits, isFloat, work.length())
            val opened = OpenedPcmSource(src)
            val peaks = WaveformUtil.peaksFromSource(opened, 800)
            opened.close()
            peaks
        } catch (_: Throwable) {
            emptyList()
        }
    }

    private fun encodeTimeline(work: File, t: TrackPlan, outFile: File, container: String, bits: Int, bitrate: Int): Long {
        outFile.parentFile?.mkdirs()
        val capsBits = AudioMath.bitDepthForEncoding(t.encoding)
        val capsFloat = t.encoding == AudioFormat.ENCODING_PCM_FLOAT
        val packBits = if (container == "flac" || isLossy(container)) 16 else bits
        val packFloat = packBits == 32 && container == "pcm"
        val writer: BaseTrackFileWriter = when (container) {
            "wav" -> WavFileWriter(outFile, t.sampleRate, t.channels, AudioMath.encodingForBitDepth(bits))
            "pcm" -> RawPcmFileWriter(outFile, t.sampleRate, t.channels, AudioMath.encodingForBitDepth(bits))
            "flac" -> FlacTrackFileWriter(outFile, t.sampleRate, t.channels)
            "m4a" -> AacM4aFileWriter(outFile, t.sampleRate, t.channels, bitrate.coerceAtLeast(64))
            "aac" -> AacAdtsFileWriter(outFile, t.sampleRate, t.channels, bitrate.coerceAtLeast(32))
            "mp3" -> Mp3FileWriter(outFile, t.sampleRate, t.channels, bitrate.coerceAtLeast(32))
            "ogg" -> OpusOggFileWriter(outFile, 48000, t.channels, bitrate.coerceAtLeast(24))
            else -> throw IllegalStateException("未知格式 $container")
        }
        var framesOut = 0L
        try {
            if (container == "ogg" && t.sampleRate != 48000) {
                val opened = OpenedPcmSource(StreamFloatSource(FileInputStream(work), t.sampleRate, t.channels, capsBits, capsFloat, work.length()))
                val adapter = PcmAdapter(opened, 48000, t.channels)
                try {
                    while (true) {
                        val block = adapter.read(2048) ?: break
                        val frames = block.size / t.channels
                        if (frames <= 0) break
                        val bytes = PcmPacker.pack(block, frames, t.channels, 16, false)
                        writer.writePcm(bytes, 0, bytes.size)
                        framesOut += frames
                    }
                } finally {
                    try { writer.finish() } catch (_: Throwable) { }
                    adapter.close()
                }
            } else {
                val src = StreamFloatSource(FileInputStream(work), t.sampleRate, t.channels, capsBits, capsFloat, work.length())
                try {
                    while (true) {
                        val block = src.read(4096) ?: break
                        val frames = block.size / t.channels
                        if (frames <= 0) break
                        val bytes = PcmPacker.pack(block, frames, t.channels, packBits, packFloat)
                        writer.writePcm(bytes, 0, bytes.size)
                        framesOut += frames
                    }
                } finally {
                    try { src.close() } catch (_: Throwable) { }
                    try { writer.finish() } catch (_: Throwable) { }
                }
            }
        } catch (tErr: Throwable) {
            try { outFile.delete() } catch (_: Throwable) { }
            throw tErr
        }
        return framesOut
    }

    private fun encodeTrack(s: ActiveSession, t: TrackPlan): File {
        val work = t.file ?: throw EngineException("分轨工作文件不可用：${t.displayName}")
        if (!work.exists()) throw EngineException("分轨工作文件缺失：${t.displayName}")
        val outFile = File(s.dir, t.fileName)
        val oldRate = t.sampleRate
        val oldFrames = t.frames
        try {
            val framesOut = encodeTimeline(work, t, outFile, t.container, t.bitDepth, t.bitrateKbps)
            if (t.container == "ogg" && oldRate != 48000) {
                t.sampleRate = 48000
                t.frames = framesOut
            }
            // Some encoders (AAC/Opus) may add priming/padding frames; keep the real captured
            // duration for the timeline/reporting fields.
            if (t.frames <= 0L) t.frames = framesOut
            return outFile
        } catch (e: Throwable) {
            try { outFile.delete() } catch (_: Throwable) { }
            // Lossy/FLAC encoder unavailable on this device: fall back losslessly to WAV 16-bit
            // from the untouched raw timeline instead of losing the recording.
            val base = t.fileName.substringBeforeLast('.')
            val fbName = "$base.wav"
            val fbFile = File(s.dir, fbName)
            val framesOut = try {
                encodeTimeline(work, t, fbFile, "wav", 16, 0)
            } catch (e2: Throwable) {
                throw EngineException("${t.displayName} 保存失败：${e2.message ?: e.message ?: "编码器错误"}")
            }
            t.warnings.add("目标格式（${t.container.uppercase(Locale.US)} ${if (isLossy(t.container)) "${t.bitrateKbps} kbps" else "${t.bitDepth}-bit"}）编码失败，已自动回退保存为 WAV 16-bit：${e.message ?: "系统编码器不可用"}")
            t.container = "wav"
            t.bitDepth = 16
            t.sampleRate = oldRate
            t.frames = if (oldFrames > 0L) oldFrames else framesOut
            t.fileName = fbName
            t.downloadName = t.downloadName.substringBeforeLast('.') + ".wav"
            return fbFile
        }
    }

    private fun doFinalize(s: ActiveSession, wasState: String): Map<String, Any?> {
        val now = SystemClock.elapsedRealtime()
        if (wasState == STATE_RECORDING) {
            s.accumulatedActiveMs += max(0L, now - s.activeStartElapsed)
        }
        s.running = false
        // Unblock reads before joining.
        for (st in s.streams) {
            try { st.record?.stop() } catch (_: Throwable) { }
        }
        for (st in s.streams) {
            try { st.worker?.join(2000) } catch (_: Throwable) { }
        }
        // Stop/release hardware before closing writers.
        for (st in s.streams) {
            try { st.record?.release() } catch (_: Throwable) { }
            st.record = null
        }
        try { EarMonitor.release() } catch (_: Throwable) { }
        try { if (s.streams.any { it.isScreen }) ScreenAudioCapture.release() } catch (_: Throwable) { }

        for (t in s.tracks) {
            try { t.procWriter?.finish() } catch (_: Throwable) { }
            try { t.writer?.finish() } catch (e: Throwable) {
                if (t.error == null) t.error = e.message ?: "文件收尾失败"
            }
        }
        for (t in s.tracks) {
            val work = t.file
            if (work != null && work.exists()) {
                t.fullWaveform = computeWaveformFromWork(work, t)
                try {
                    val finalFile = encodeTrack(s, t)
                    t.file = finalFile
                    t.activeBytes = finalFile.length()
                } catch (e: Throwable) {
                    t.error = e.message ?: "保存分轨失败"
                    if (s.fatalError == null) s.fatalError = "${t.displayName}：${t.error}"
                }
            } else {
                if (t.error == null) t.error = "工作文件缺失"
                if (s.fatalError == null) s.fatalError = "${t.displayName}：工作文件缺失"
            }
        }
        // 0.2.3：保存最终处理版（仅一份，与监听链一致；不保存任何中间阶段）
        for (orig in s.tracks.toList()) {
            val pf = orig.procFile
            if (pf == null || !pf.exists() || orig.procWriter == null) continue
            try {
                val ext = extForContainer(orig.container)
                val proc = TrackPlan(
                    orig.slotKey + "#proc", "${orig.displayName} · 处理版", orig.deviceKey, orig.deviceLabel,
                    orig.deviceCategory, orig.streamChannel, orig.sampleRate, orig.channels, orig.bitDepth,
                    orig.encoding, orig.container, orig.bitrateKbps, orig.warnings.toMutableList(),
                )
                proc.index = 100 + orig.index
                proc.trackId = orig.trackId + "_p"
                proc.fileName = "tracks/track_%02d_processed.%s".format(Locale.US, orig.index, ext)
                proc.downloadName = orig.downloadName.substringBeforeLast('.') + "_处理版.$ext"
                proc.isProcessed = true
                proc.sourceTrackId = orig.trackId
                proc.procConfig = orig.procConfig
                proc.startedOffsetMs = orig.startedOffsetMs
                proc.frames = if (orig.processedFrames > 0L) orig.processedFrames else orig.frames
                proc.peakHold = orig.peakHold
                proc.file = pf
                proc.fullWaveform = computeWaveformFromWork(pf, proc)
                val finalFile = encodeTrack(s, proc)
                proc.file = finalFile
                proc.activeBytes = finalFile.length()
                s.extraTracks.add(proc)
            } catch (e: Throwable) {
                orig.warnings.add("最终处理版保存失败：${e.message ?: "编码错误"}")
            }
        }
        // Remove the raw timeline work folder.
        try { File(s.dir, "work").deleteRecursively() } catch (_: Throwable) { }

        s.stoppedAtMs = System.currentTimeMillis()
        val manifest = writeManifest(s, completed = true, stopReason = s.fatalError)
        val published = publishSession(s, manifest)
        val summary = summaryFromManifest(published, null)
        val out = linkedMapOf<String, Any?>(
            "ok" to true,
            "session" to summary,
        )
        if (s.fatalError != null) out["warning"] = "录音因错误提前结束：${s.fatalError}"
        return out
    }

// ---------------------------------------------------------------------
    // Manifest writing / reading helpers
    // ---------------------------------------------------------------------

    private fun isoTime(ms: Long, utc: Boolean = false): String {
        val fmt = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSSXXX", Locale.US)
        fmt.timeZone = if (utc) TimeZone.getTimeZone("UTC") else TimeZone.getDefault()
        return fmt.format(Date(ms))
    }

    private fun mimeFor(container: String): String = mimeForContainer(container)

    private fun writeManifest(s: ActiveSession, completed: Boolean, stopReason: String?): JSONObject {
        val root = JSONObject()
        root.put("version", 2)
        root.put("app", APP_NAME)
        root.put("appVersion", APP_VERSION)
        root.put("id", s.id)
        root.put("title", s.title)
        root.put("createdAtMs", s.createdAtMs)
        root.put("createdAtIso", isoTime(s.createdAtMs, utc = true))
        val status = when {
            !completed -> "recording"
            stopReason != null -> "error"
            else -> "completed"
        }
        root.put("status", status)
        if (stopReason != null) root.put("error", stopReason) else root.put("error", JSONObject.NULL)
        if (completed) {
            root.put("stoppedAtMs", s.stoppedAtMs)
            root.put("stoppedAtIso", isoTime(s.stoppedAtMs, utc = true))
            root.put("durationMs", s.accumulatedActiveMs)
        } else {
            root.put("durationMs", 0L)
        }
        root.put("presetName", s.presetName)
        root.put("autoNamed", s.autoNamed)
        root.put("folderName", "")
        root.put("downloadFolder", "")
        root.put("downloadPath", "")
        root.put("downloadUris", JSONArray())
        val req = JSONObject()
        req.put("sampleRate", s.requestedSpec.sampleRate)
        req.put("bitDepth", s.requestedSpec.bitDepth)
        req.put("channels", s.requestedSpec.channels)
        req.put("container", s.requestedSpec.container)
        req.put("bitrateKbps", s.requestedSpec.bitrateKbps)
        req.put("screenAudio", s.requestedSpec.screenAudio)
        req.put("monitor", s.requestedSpec.monitor)
        root.put("requestedSpec", req)
        root.put("device", JSONObject().apply {
            put("model", s.model)
            put("manufacturer", s.manufacturer)
            put("androidRelease", s.androidRelease)
            put("sdk", s.sdk)
        })
        root.put("unprocessedSourceSupported", s.unprocessedSupported)
        val procNote = if (s.extraTracks.isNotEmpty())
            " 本次录音在录音台开启了实时处理链：原始分轨保持不变，另存一份全部处理完成后的最终处理版（文件名含「_处理版」），不保存任何中间阶段文件。"
        else ""
        root.put("processingPolicy", "录音阶段应用层默认不做增益、降噪、混音、重采样或动态处理；每轨先写入原声时间线，停止时无损封装为 WAV/FLAC、裸流 RAW，或按所选码率编码为 AAC(.m4a)/Opus(.ogg)。增益、噪声门、低切、限幅仅用于用户主动发起的导出副本，原分轨文件保持不变。" + procNote)
        root.put("splitPolicy", "每条分轨独立写文件；内置双麦由同一条立体声采集流按 L/R 拆分；外接声卡的多路输入同样拆分为独立分轨；每条分轨可独立设置录制规格与格式；暂停期间不写入静音填充，支持从时间线任意位置覆盖续录。")

        val tracksArr = JSONArray()
        val streamsArr = JSONArray()
        for (st in s.streams) {
            val so = JSONObject()
            so.put("index", st.order)
            so.put("deviceKey", st.deviceKey)
            so.put("deviceTitle", st.deviceTitle)
            so.put("deviceCategory", st.deviceCategory)
            so.put("isScreen", st.isScreen)
            so.put("category", st.deviceCategory)
            so.put("isBluetooth", st.isBluetooth)
            so.put("splitStereo", st.splitStereo)
            so.put("channels", st.channels)
            so.put("sampleRate", st.sampleRate)
            so.put("bitDepth", AudioMath.bitDepthForEncoding(st.encoding))
            so.put("encoding", st.encoding)
            so.put("encodingName", AudioMath.encodingName(st.encoding))
            so.put("source", st.source)
            so.put("sourceName", AudioMath.audioSourceName(st.source))
            so.put("sourceNote", st.sourceNote)
            so.put("routedDevice", st.routed)
            so.put("routedOk", st.routedOk)
            so.put("silenced", st.silenced)
            so.put("frames", st.frames)
            so.put("bytes", st.bytes)
            so.put("startOffsetMs", st.startedOffsetMs)
            so.put("error", st.error ?: JSONObject.NULL)
            so.put("warnings", JSONArray(st.warnings))
            streamsArr.put(so)
        }
        for (t in (s.tracks + s.extraTracks).sortedBy { it.index }) {
            val origin = if (t.isProcessed) (s.tracks.firstOrNull { it.trackId == t.sourceTrackId } ?: t) else t
            val st = s.streams.first { it.tracks.contains(origin) }
            val o = JSONObject()
            o.put("id", t.trackId)
            o.put("variant", if (t.isProcessed) "processed" else "original")
            o.put("sourceTrackId", t.sourceTrackId)
            o.put("index", t.index)
            o.put("name", t.displayName)
            val dlName = t.downloadName.ifBlank { File(t.fileName).name }
            o.put("fileName", "tracks/$dlName")
            o.put("downloadName", dlName)
            o.put("downloadUri", t.downloadUri)
            o.put("downloadPath", t.downloadPath)
            o.put("deviceKey", t.deviceKey)
            o.put("deviceLabel", t.deviceLabel)
            o.put("category", t.deviceCategory)
            o.put("streamIndex", st.order)
            o.put("streamChannel", t.streamChannel)
            o.put("sampleRate", t.sampleRate)
            o.put("channels", t.channels)
            o.put("bitDepth", t.bitDepth)
            val targetEnc = t.targetEncodingCode()
            o.put("encoding", AudioMath.encodingName(targetEnc))
            o.put("encodingCode", targetEnc)
            o.put("captureEncoding", AudioMath.encodingName(t.encoding))
            o.put("container", t.container)
            o.put("bitrateKbps", t.bitrateKbps)
            o.put("slotKey", t.slotKey)
            o.put("mime", mimeFor(t.container))
            val wfArr = JSONArray()
            if (completed) for (v in t.fullWaveform) wfArr.put(v)
            o.put("waveform", wfArr)
            val f = t.file
            val fileBytes = if (f != null && f.exists()) f.length() else t.activeBytes
            o.put("bytes", fileBytes)
            o.put("frames", t.frames)
            o.put("durationMs", if (t.sampleRate > 0) t.frames * 1000L / t.sampleRate else 0L)
            o.put("peakDbfs", round2(AudioMath.dbfs(t.peakHold)))
            o.put("source", st.source)
            o.put("sourceName", AudioMath.audioSourceName(st.source))
            o.put("routedDevice", st.routed)
            o.put("routedOk", st.routedOk)
            o.put("startOffsetMs", t.startedOffsetMs)
            o.put("status", if (t.error != null) "error" else if (completed) "completed" else "recording")
            o.put("error", t.error ?: JSONObject.NULL)
            o.put("warnings", JSONArray(t.warnings))
            tracksArr.put(o)
        }
        root.put("tracks", tracksArr)
        root.put("streams", streamsArr)

        val tmp = File(s.dir, "session.json.tmp")
        val target = File(s.dir, "session.json")
        val text = root.toString(2)
        try {
            tmp.writeText(text, Charsets.UTF_8)
            if (!tmp.renameTo(target)) {
                target.writeText(text, Charsets.UTF_8)
                tmp.delete()
            }
        } catch (_: Throwable) {
            try { target.writeText(text, Charsets.UTF_8) } catch (_: Throwable) { }
            try { tmp.delete() } catch (_: Throwable) { }
        }
        return root
    }

    private fun round2(v: Double): Double = Math.round(v * 100.0) / 100.0

    private fun jsonToAny(v: Any?): Any? {
        if (v == null || v === JSONObject.NULL) return null
        return when (v) {
            is String, is Number, is Boolean -> v
            is JSONObject -> {
                val map = linkedMapOf<String, Any?>()
                val it = v.keys()
                while (it.hasNext()) {
                    val k = it.next()
                    map[k] = jsonToAny(v.opt(k))
                }
                map
            }
            is JSONArray -> (0 until v.length()).map { jsonToAny(v.opt(it)) }
            else -> v.toString()
        }
    }

    private fun fail(message: String): Map<String, Any?> = mapOf("ok" to false, "error" to message)

    // ---------------------------------------------------------------------
    // Publish to public Download/澄录 (single final location), rename, playback
    // ---------------------------------------------------------------------

    /** Best-effort removal of empty directories left behind after MediaStore moves/deletes. */
    private fun cleanupEmptyExportFolder(folderName: String) {
        if (folderName.isBlank()) return
        try {
            val root = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "$EXPORT_FOLDER/$folderName")
            val tracks = File(root, "tracks")
            if (tracks.isDirectory && tracks.list()?.isEmpty() == true) tracks.delete()
            if (root.isDirectory && root.list()?.isEmpty() == true) root.delete()
        } catch (_: Throwable) { }
    }

    private fun folderInUse(folder: String, currentId: String): Boolean {
        try {
            val files = metadataRoot.listFiles()?.filter { it.isFile && it.name.endsWith(".json") } ?: emptyList()
            for (f in files) {
                try {
                    val m = JSONObject(f.readText(Charsets.UTF_8))
                    if (m.optString("id") != currentId && m.optString("folderName") == folder) return true
                } catch (_: Throwable) { }
            }
        } catch (_: Throwable) { }
        if (Build.VERSION.SDK_INT >= 29) {
            try {
                val resolver = app.contentResolver
                val uri = MediaStore.Downloads.EXTERNAL_CONTENT_URI
                val sel = "${MediaStore.Downloads.RELATIVE_PATH} LIKE ?"
                val arg = "${Environment.DIRECTORY_DOWNLOADS}/$EXPORT_FOLDER/$folder/%"
                resolver.query(uri, arrayOf(MediaStore.Downloads._ID), sel, arrayOf(arg), null)?.use { c ->
                    if (c.moveToFirst()) return true
                }
            } catch (_: Throwable) { }
        } else {
            val d = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "$EXPORT_FOLDER/$folder")
            if (d.exists()) return true
        }
        return false
    }

    private fun uniqueFolderName(title: String, currentId: String): String {
        val base = sanitizeFileName(title, "录音", 50)
        var candidate = base
        var n = 2
        while (folderInUse(candidate, currentId)) {
            candidate = "$base-$n"
            n++
        }
        return candidate
    }

    private fun writeMetadataAtomic(manifest: JSONObject) {
        val id = manifest.optString("id")
        val target = metadataFile(id)
        val tmp = File(metadataRoot, "$id.json.tmp")
        val text = manifest.toString(2)
        try {
            tmp.writeText(text, Charsets.UTF_8)
            if (!tmp.renameTo(target)) {
                target.writeText(text, Charsets.UTF_8)
                tmp.delete()
            }
        } catch (_: Throwable) {
            try { target.writeText(text, Charsets.UTF_8) } catch (_: Throwable) { }
            try { tmp.delete() } catch (_: Throwable) { }
        }
    }

    private fun publishSession(s: ActiveSession, manifest: JSONObject): JSONObject {
        val folder = uniqueFolderName(s.title, s.id)
        val relSession = "$EXPORT_FOLDER/$folder"
        val relTracks = "$relSession/tracks"
        val tracksArr = manifest.optJSONArray("tracks") ?: JSONArray()
        val uris = JSONArray()
        if (Build.VERSION.SDK_INT >= 29) {
            for (i in 0 until tracksArr.length()) {
                val o = tracksArr.optJSONObject(i) ?: continue
                val tId = o.optString("id")
                val plan = (s.tracks + s.extraTracks).firstOrNull { it.trackId == tId }
                    ?: throw EngineException("找不到待保存的分轨：$tId")
                val src = plan.file ?: throw EngineException("分轨写入文件不可用：${plan.displayName}")
                if (!src.exists()) throw EngineException("分轨文件缺失：${plan.displayName}")
                val dlName = o.optString("downloadName").ifBlank { File(o.optString("fileName")).name }
                val saved = recordToDownloads(relTracks, dlName, mimeFor(plan.container)) { os ->
                    FileInputStream(src).use { it.copyTo(os) }
                }
                val uri = saved["uri"].toString()
                o.put("downloadName", dlName)
                o.put("downloadUri", uri)
                o.put("downloadPath", "Download/$EXPORT_FOLDER/$folder/tracks/$dlName")
                uris.put(uri)
            }
            manifest.put("folderName", folder)
            manifest.put("downloadFolder", "Download/$EXPORT_FOLDER/$folder")
            manifest.put("downloadPath", "Download/$EXPORT_FOLDER/$folder")
            manifest.put("downloadUris", uris)
            val readmeSaved = recordToDownloads(relSession, "README.txt", "text/plain") { os ->
                os.write(buildReadme(manifest).toByteArray(Charsets.UTF_8))
            }
            val jsonSaved = recordToDownloads(relSession, "session.json", "application/json") { os ->
                os.write(manifest.toString(2).toByteArray(Charsets.UTF_8))
            }
            uris.put(readmeSaved["uri"].toString())
            uris.put(jsonSaved["uri"].toString())
            manifest.put("downloadUris", uris)
            manifest.put("readmeUri", readmeSaved["uri"].toString())
            manifest.put("sessionJsonUri", jsonSaved["uri"].toString())
            // Rewrite the exported manifest now that every file URI is known.
            try {
                overwriteDownloadsUri(jsonSaved["uri"].toString(), manifest.toString(2))
            } catch (_: Throwable) { }
        } else {
            val baseDir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "$EXPORT_FOLDER/$folder")
            val trackDir = File(baseDir, "tracks")
            if (!trackDir.mkdirs() && !trackDir.exists()) throw EngineException("无法创建下载目录")
            for (i in 0 until tracksArr.length()) {
                val o = tracksArr.optJSONObject(i) ?: continue
                val tId = o.optString("id")
                val plan = (s.tracks + s.extraTracks).firstOrNull { it.trackId == tId }
                    ?: throw EngineException("找不到待保存的分轨：$tId")
                val src = plan.file ?: throw EngineException("分轨写入文件不可用：${plan.displayName}")
                if (!src.exists()) throw EngineException("分轨文件缺失：${plan.displayName}")
                val dlName = o.optString("downloadName").ifBlank { File(o.optString("fileName")).name }
                val dst = File(trackDir, dlName)
                FileInputStream(src).use { input -> FileOutputStream(dst).use { input.copyTo(it) } }
                o.put("downloadName", dlName)
                o.put("downloadUri", "")
                o.put("downloadPath", "Download/$EXPORT_FOLDER/$folder/tracks/$dlName")
            }
            manifest.put("folderName", folder)
            manifest.put("downloadFolder", "Download/$EXPORT_FOLDER/$folder")
            manifest.put("downloadPath", "Download/$EXPORT_FOLDER/$folder")
            manifest.put("downloadUris", uris)
            File(baseDir, "README.txt").writeText(buildReadme(manifest), Charsets.UTF_8)
            File(baseDir, "session.json").writeText(manifest.toString(2), Charsets.UTF_8)
        }
        writeMetadataAtomic(manifest)
        // Single final copy: remove the temporary private working directory after publishing.
        try { s.dir.deleteRecursively() } catch (_: Throwable) { }
        return manifest
    }

    private fun overwriteDownloadsUri(uriString: String, text: String) {
        val uri = Uri.parse(uriString)
        val out = try {
            app.contentResolver.openOutputStream(uri, "wt")
        } catch (_: Throwable) { null } ?: app.contentResolver.openOutputStream(uri, "w")
        out?.use { it.write(text.toByteArray(Charsets.UTF_8)) } ?: throw EngineException("无法更新文件")
    }

    private fun recordToDownloads(
        relativeDir: String,
        name: String,
        mime: String,
        write: (java.io.OutputStream) -> Unit,
    ): Map<String, Any?> {
        val resolver = app.contentResolver
        val relPath = "${Environment.DIRECTORY_DOWNLOADS}/$relativeDir"
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, name)
            put(MediaStore.Downloads.MIME_TYPE, mime)
            put(MediaStore.Downloads.RELATIVE_PATH, relPath)
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri: Uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw EngineException("无法在系统“下载”目录创建文件")
        var total = 0L
        try {
            val out = resolver.openOutputStream(uri) ?: throw EngineException("无法写入系统下载目录")
            out.use { os ->
                val counting = object : java.io.FilterOutputStream(os) {
                    private val sink = os
                    override fun write(b: ByteArray, off: Int, len: Int) {
                        sink.write(b, off, len)
                        total += len
                    }
                    override fun write(b: Int) {
                        sink.write(b)
                        total += 1
                    }
                }
                write(counting)
            }
            val done = ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }
            resolver.update(uri, done, null, null)
            return mapOf("path" to "Download/$relativeDir/$name", "uri" to uri.toString(), "bytes" to total)
        } catch (t: Throwable) {
            try { resolver.delete(uri, null, null) } catch (_: Throwable) { }
            throw t
        }
    }

    fun renameSession(id: String, newTitle: String): Map<String, Any?> {
        ensure()
        return try {
            if (active?.id == id) throw EngineException("正在录音的会话不能重命名")
            val m = readMetadata(id)
            val clean = sanitizeFileName(newTitle, "", 50)
            if (clean.isBlank()) throw EngineException("名称不能为空")
            val oldTitle = m.optString("title")
            if (clean == oldTitle) return mapOf("ok" to true, "session" to jsonToAny(m))
            val oldFolder = m.optString("folderName", "")
            val rootName = exportRootOf(m)
            m.put("title", clean)
            // A manually renamed recording no longer participates in automatic numbering.
            m.put("autoNamed", false)
            var newFolder = oldFolder
            if (oldFolder.isNotBlank()) {
                newFolder = uniqueFolderName(clean, id)
                val folderChanged = newFolder != oldFolder
                val tracksArr = m.optJSONArray("tracks") ?: JSONArray()
                val hasMediaUris = Build.VERSION.SDK_INT >= 29 &&
                    (0 until tracksArr.length()).any { tracksArr.optJSONObject(it)?.optString("downloadUri").orEmpty().isNotBlank() }
                if (hasMediaUris) {
                    val resolver = app.contentResolver
                    for (i in 0 until tracksArr.length()) {
                        val o = tracksArr.optJSONObject(i) ?: continue
                        val oldName = o.optString("downloadName").ifBlank { File(o.optString("fileName")).name }
                        val ext = oldName.substringAfterLast('.', "")
                        val devPart = sanitizeFileName(o.optString("deviceLabel", "输入"), "输入", 18)
                        val ch = o.optString("streamChannel", "")
                        val chTag = when (ch) { "L" -> "_L"; "R" -> "_R"; else -> "" }
                        val newName = if (ext.isNotBlank()) {
                            "${clean}_%02d_%s%s.%s".format(Locale.US, o.optInt("index", i + 1), devPart, chTag, ext)
                        } else oldName
                        val uri = o.optString("downloadUri")
                        val cv = ContentValues().apply {
                            put(MediaStore.Downloads.DISPLAY_NAME, newName)
                            if (folderChanged) put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/$rootName/$newFolder/tracks")
                        }
                        val rows = try { resolver.update(Uri.parse(uri), cv, null, null) } catch (_: Throwable) { 0 }
                        if (rows <= 0) {
                            throw EngineException("系统“下载”目录拒绝重命名分轨 ${oldName}，请稍后重试")
                        }
                        o.put("downloadName", newName)
                        o.put("fileName", "tracks/$newName")
                        o.put("downloadPath", "Download/$rootName/$newFolder/tracks/$newName")
                    }
                    if (folderChanged) {
                        val newBase = "Download/$rootName/$newFolder"
                        m.put("folderName", newFolder)
                        m.put("downloadFolder", newBase)
                        m.put("downloadPath", newBase)
                    }
                    // Move and rewrite session.json/README.txt at their existing URIs.
                    val sessionUri = m.optString("sessionJsonUri")
                    val readmeUri = m.optString("readmeUri")
                    if (folderChanged) {
                        try {
                            if (sessionUri.isNotBlank()) {
                                app.contentResolver.update(Uri.parse(sessionUri), ContentValues().apply {
                                    put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/$rootName/$newFolder")
                                }, null, null)
                            }
                            if (readmeUri.isNotBlank()) {
                                app.contentResolver.update(Uri.parse(readmeUri), ContentValues().apply {
                                    put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/$rootName/$newFolder")
                                }, null, null)
                            }
                        } catch (_: Throwable) { }
                    }
                    if (sessionUri.isNotBlank()) {
                        try { overwriteDownloadsUri(sessionUri, m.toString(2)) } catch (_: Throwable) { }
                    }
                    if (readmeUri.isNotBlank()) {
                        try { overwriteDownloadsUri(readmeUri, buildReadme(m)) } catch (_: Throwable) { }
                    }
                } else if (oldFolder.isNotBlank()) {
                    // Legacy (<29) file-tree rename.
                    val baseRoot = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), rootName)
                    val oldDir = File(baseRoot, oldFolder)
                    val newDir = File(baseRoot, newFolder)
                    if (oldDir.exists()) {
                        if (folderChanged) {
                            try { oldDir.renameTo(newDir) } catch (_: Throwable) { }
                        }
                        val trackDir = File(if (newDir.exists()) newDir else oldDir, "tracks")
                        for (i in 0 until tracksArr.length()) {
                            val o = tracksArr.optJSONObject(i) ?: continue
                            val oldName = o.optString("downloadName").ifBlank { File(o.optString("fileName")).name }
                            val ext = oldName.substringAfterLast('.', "")
                            val devPart = sanitizeFileName(o.optString("deviceLabel", "输入"), "输入", 18)
                            val ch = o.optString("streamChannel", "")
                            val chTag = when (ch) { "L" -> "_L"; "R" -> "_R"; else -> "" }
                            val newName = "${clean}_%02d_%s%s.%s".format(Locale.US, o.optInt("index", i + 1), devPart, chTag, ext)
                            val oldFile = File(trackDir, oldName)
                            val newFile = File(trackDir, newName)
                            if (oldFile.exists() && oldName != newName) oldFile.renameTo(newFile)
                            o.put("downloadName", newName)
                            o.put("fileName", "tracks/$newName")
                            o.put("downloadPath", "Download/$rootName/$newFolder/tracks/$newName")
                        }
                        if (folderChanged) {
                            m.put("folderName", newFolder)
                            m.put("downloadFolder", "Download/$rootName/$newFolder")
                            m.put("downloadPath", "Download/$rootName/$newFolder")
                        }
                        val targetDir = if (newDir.exists()) newDir else oldDir
                        try { File(targetDir, "session.json").writeText(m.toString(2), Charsets.UTF_8) } catch (_: Throwable) { }
                        try { File(targetDir, "README.txt").writeText(buildReadme(m), Charsets.UTF_8) } catch (_: Throwable) { }
                    }
                }
            }
            writeMetadataAtomic(m)
            if (oldFolder.isNotBlank() && oldFolder != m.optString("folderName", oldFolder)) {
                cleanupEmptyExportFolder(oldFolder)
            }
            mapOf("ok" to true, "session" to jsonToAny(m))
        } catch (t: Throwable) {
            fail(t.message ?: "重命名失败")
        }
    }

    private fun resolvePlaybackPath(path: String): File? {
        if (path.isBlank()) return null
        val f = File(path)
        if (f.exists()) return f
        val rel = path.removePrefix("Download/").removePrefix("/")
        val candidate = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), rel)
        return if (candidate.exists()) candidate else null
    }

    fun playSession(id: String, trackIds: List<String>?, callback: (Map<String, Any?>) -> Unit) {
        ensure()
        try {
            if (active != null) throw EngineException("正在录音时请先停止保存，再试听已有录音")
            val m = readMetadata(id)
            val tracksArr = m.optJSONArray("tracks") ?: JSONArray()
            val out = mutableListOf<PlaybackTrack>()
            for (i in 0 until tracksArr.length()) {
                val o = tracksArr.optJSONObject(i) ?: continue
                val tid = o.optString("id")
                if (trackIds != null && trackIds.isNotEmpty() && !trackIds.contains(tid)) continue
                val uri = o.optString("downloadUri")
                val friendlyPath = o.optString("downloadPath")
                val file = if (uri.isBlank()) resolvePlaybackPath(friendlyPath) else null
                if (uri.isBlank() && file == null) continue
                out.add(
                    PlaybackTrack(
                        trackId = tid,
                        name = o.optString("name", tid),
                        uri = uri,
                        file = file,
                        container = o.optString("container", "wav"),
                        sampleRate = o.optInt("sampleRate", 48000),
                        channels = o.optInt("channels", 1).coerceAtLeast(1),
                        bitDepth = o.optInt("bitDepth", 16),
                        durationMs = o.optLong("durationMs", 0L),
                    )
                )
            }
            if (out.isEmpty()) throw EngineException("找不到可播放的分轨文件")
            AudioPlayback.play(app, out, callback)
        } catch (t: Throwable) {
            callback(fail(t.message ?: "无法开始试听"))
        }
    }

    fun pausePlayback(): Map<String, Any?> = AudioPlayback.pause()
    fun resumePlayback(): Map<String, Any?> = AudioPlayback.resume()
    fun seekPlayback(positionMs: Long): Map<String, Any?> = AudioPlayback.seek(positionMs)
    fun stopPlayback(): Map<String, Any?> = AudioPlayback.stop()
    fun getPlaybackState(): Map<String, Any?> = AudioPlayback.state()

    private fun buildReadme(m: JSONObject): String {
        val sb = StringBuilder()
        val tracks = m.optJSONArray("tracks") ?: JSONArray()
        val req = m.optJSONObject("requestedSpec") ?: JSONObject()
        sb.appendLine("声镜 · 专业音频工作台（非正式预览版 v$APP_VERSION）")
        sb.appendLine("========================================")
        sb.appendLine("标题：${m.optString("title")}")
        sb.appendLine("会话编号：${m.optString("id")}")
        sb.appendLine("录制时间：${isoFriendly(m.optLong("createdAtMs", 0L))}")
        sb.appendLine("总时长：${formatDuration(m.optLong("durationMs", 0L))}")
        sb.appendLine("预设/规格：${m.optString("presetName")}（请求 ${rateText(req.optInt("sampleRate", 48000))} · ${req.optInt("bitDepth", 24)}-bit · ${channelText(req.optInt("channels", 1))} · ${req.optString("container").uppercase(Locale.US)}）")
        sb.appendLine("保存位置：${m.optString("downloadFolder", "")}")
        val dev = m.optJSONObject("device")
        sb.appendLine("设备：${dev?.optString("manufacturer")} ${dev?.optString("model")} · Android ${dev?.optString("androidRelease")}")
        sb.appendLine()
        sb.appendLine("分轨清单：")
        for (i in 0 until tracks.length()) {
            val t = tracks.optJSONObject(i) ?: continue
            sb.appendLine("  ${t.optString("fileName")}  |  ${t.optString("name")}  |  ${rateText(t.optInt("sampleRate"))} · ${t.optInt("bitDepth")}-bit · ${channelText(t.optInt("channels"))} · ${t.optString("container").uppercase(Locale.US)}${if (t.optInt("bitrateKbps", 0) > 0) " · ${t.optInt("bitrateKbps")} kbps" else ""}  |  ${formatDuration(t.optLong("durationMs"))}")
        }
        sb.appendLine()
        sb.appendLine("说明：")
        sb.appendLine("1. 每条分轨都是独立文件，可直接拖入 DAW / 音频编辑软件对齐时间线（startOffsetMs 为启动偏移）。")
        sb.appendLine("2. 录音阶段应用层不做增益、降噪、混响、混音、重采样或动态处理。WAV 为标准 PCM 容器，RAW(.pcm) 为纯裸流 PCM，FLAC 为无损压缩；AAC(.m4a) 与 Opus(.ogg) 为可选有损压缩格式（码率见各轨 bitrateKbps）。")
        sb.appendLine("3. 内置双麦分轨来自手机内置立体声阵列采集流的 L/R 拆分（真实并发）；并非两次独立打开麦克风。")
        sb.appendLine("4. 蓝牙耳麦的格式由系统 SCO 协议决定（通常 16 kHz / 16-bit / 单声道），已在各轨元数据与界面中标注。")
        sb.appendLine("5. Type-C / USB 耳机、麦克风或声卡按系统上报能力采集；检测到 2 路输入时会拆分为输入 1 / 输入 2 两条独立分轨，每轨可独立设置录制规格与格式。")
        sb.appendLine("6. 若设备能力低于所选规格，应用自动按设备实际支持的最高采样率/位深/声道录制，并在各轨 warnings 中注明，不做重采样。")
        sb.appendLine("7. 所有音频只保存在手机“下载/声镜/<录音名>/”这一个位置；应用内只保留轻量索引。导出副本位于“下载/声镜/导出/”。")
        sb.appendLine("8. RAW PCM 为小端有符号整数（16/24-bit）或 float32（32-bit），无文件头；参数见 session.json。")
        sb.appendLine("9. 增益、噪声门降噪、低切与限幅仅作用于用户主动发起的“导出为其他规格/格式”副本，原始分轨不被改写。")
        return sb.toString()
    }

    private fun isoFriendly(ms: Long): String {
        return try { SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.CHINA).format(Date(ms)) } catch (_: Throwable) { "$ms" }
    }

    private fun formatDuration(ms: Long): String {
        val total = ms / 1000
        val h = total / 3600
        val m = (total % 3600) / 60
        val s = total % 60
        return if (h > 0) String.format(Locale.US, "%d:%02d:%02d", h, m, s) else String.format(Locale.US, "%02d:%02d", m, s)
    }

    // ---------------------------------------------------------------------
    // Test helpers (not exposed in production UI)
    // ---------------------------------------------------------------------

    fun hasPermission(permission: String): Boolean {
        ensure()
        return app.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
    }
}
