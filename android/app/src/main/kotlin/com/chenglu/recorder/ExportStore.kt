package com.chenglu.recorder

import android.content.ClipData
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID

/**
 * 下载 / 导出历史中心（0.2.3）。
 *
 * 文件真实位置仍是「下载/声镜/...」；这里维护一份可重建的索引，支持：
 * 扫描历史文件、登记新导出、按工作台筛选、重命名、删除、本应用/其他应用打开。
 * 索引只是缓存，丢失后可通过 [scan] 重新从 MediaStore / 文件系统恢复。
 */
object ExportStore {
    private const val PREFS = "voicemirror_export_center"
    private const val KEY_RECORDS = "records_v1"
    private const val EXPORT_ROOT = "声镜"
    private val lock = Any()

    private val ALLOWED_EXT = setOf(
        "wav", "flac", "mp3", "m4a", "aac", "ogg", "opus", "pcm", "raw",
        "mid", "midi", "pdf", "zip", "sjpreset", "musicxml", "mxl", "mp4", "mov", "mkv", "webm",
    )

    private fun prefs(ctx: Context) = ctx.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun load(ctx: Context): MutableList<JSONObject> {
        val out = mutableListOf<JSONObject>()
        try {
            val raw = prefs(ctx).getString(KEY_RECORDS, "[]") ?: "[]"
            val arr = JSONArray(raw)
            for (i in 0 until arr.length()) arr.optJSONObject(i)?.let { out.add(it) }
        } catch (_: Throwable) { }
        return out
    }

    private fun save(ctx: Context, records: List<JSONObject>) {
        val arr = JSONArray()
        for (r in records) arr.put(r)
        prefs(ctx).edit().putString(KEY_RECORDS, arr.toString()).apply()
    }

    fun mimeOf(name: String): String {
        return when (name.substringAfterLast('.', "").lowercase(Locale.US)) {
            "wav" -> "audio/wav"
            "flac" -> "audio/flac"
            "mp3" -> "audio/mpeg"
            "m4a" -> "audio/mp4"
            "aac" -> "audio/aac"
            "ogg", "opus" -> "audio/ogg"
            "mid", "midi" -> "audio/midi"
            "pdf" -> "application/pdf"
            "zip" -> "application/zip"
            "musicxml" -> "application/vnd.recordare.musicxml+xml"
            "mxl" -> "application/vnd.recordare.musicxml"
            "sjpreset" -> "application/x-voicemirror-preset"
            "mp4" -> "video/mp4"
            "mov" -> "video/quicktime"
            "mkv" -> "video/x-matroska"
            "webm" -> "video/webm"
            else -> "application/octet-stream"
        }
    }

    private fun workspaceFor(relativeDir: String, name: String): String {
        val p = relativeDir.replace('\\', '/').trim('/')
        val n = name.lowercase(Locale.US)
        return when {
            p.contains("/tracks") || p.contains("录音目录") || p.startsWith("声镜/录音/") -> "recording"
            p.contains("分析报告") -> "analysis"
            p.contains("转换") -> "convert"
            p.contains("音源分离") || p.contains("分离") -> "stem"
            p.contains("单轨") -> "single"
            p.contains("多轨") || p.contains("母带") -> "multi"
            p.contains("编曲") || p.contains("工程导出") -> "composer"
            p.contains("扒谱") -> "transcribe"
            p.contains("哼作") -> "hum"
            p.contains("预设") -> "preset"
            p.contains("体检报告") -> "analysis"
            p.contains("旋律草稿") -> "composer"
            p.contains("拼接") -> "other"
            p.contains("导入") -> "other"
            n.endsWith(".sjpreset") -> "preset"
            else -> "other"
        }
    }

    private fun isNoise(name: String, relativeDir: String): Boolean {
        val n = name.lowercase(Locale.US)
        if (n.startsWith(".") || n.endsWith(".tmp") || n.endsWith(".part")) return true
        if (n == "session.json" || n == "project.json" || n == "preview.wav") return true
        val rel = (relativeDir + "/" + name).replace('\\', '/')
        if (rel.contains("/work/") || rel.contains("/tmp/") || rel.contains("/cache/")) return true
        return false
    }

    private fun relativeDirOf(relativePath: String): String {
        val p = relativePath.replace('\\', '/').trim('/')
        return p.substringBeforeLast('/', "")
    }

    private fun pathKeyOf(relativePath: String): String =
        relativePath.replace('\\', '/').trim('/').removePrefix("Download/").removePrefix("/")

    private fun newRecord(
        relativeDir: String,
        name: String,
        mime: String,
        uri: String,
        localPath: String,
        size: Long,
        modifiedAt: Long,
        workspace: String = "",
    ): JSONObject {
        val rel = "Download/${relativeDir.trim('/')}/$name".replace("//", "/")
        val o = JSONObject()
        o.put("id", UUID.randomUUID().toString().replace("-", "").take(16))
        o.put("displayName", name)
        o.put("relativePath", rel)
        o.put("relativeDir", relativeDir.trim('/'))
        o.put("workspace", workspace.ifBlank { workspaceFor(relativeDir, name) })
        o.put("mime", mime.ifBlank { mimeOf(name) })
        o.put("uri", uri)
        o.put("localPath", localPath)
        o.put("size", size)
        o.put("modifiedAt", modifiedAt)
        o.put("createdAt", System.currentTimeMillis())
        return o
    }

    private fun querySize(ctx: Context, uri: Uri): Long {
        try {
            val pfd = ctx.contentResolver.openFileDescriptor(uri, "r") ?: return 0L
            pfd.use { return it.statSize }
        } catch (_: Throwable) { }
        return 0L
    }

    private fun uriExists(ctx: Context, uriStr: String): Boolean {
        if (uriStr.isBlank()) return false
        return try {
            ctx.contentResolver.openAssetFileDescriptor(Uri.parse(uriStr), "r")?.use { true } ?: false
        } catch (_: Throwable) { false }
    }

    /** 由统一保存入口调用；已存在同路径记录时更新而不是新增。 */
    fun register(
        ctx: Context,
        relativeDir: String,
        name: String,
        mime: String,
        uri: Uri?,
        workspaceHint: String = "",
    ) {
        val dir = relativeDir.trim('/')
        val rel = "Download/$dir/$name"
        val key = pathKeyOf(rel)
        synchronized(lock) {
            val list = load(ctx)
            val old = list.firstOrNull { pathKeyOf(it.optString("relativePath")) == key }
            val size = uri?.let { querySize(ctx, it) } ?: run {
                @Suppress("DEPRECATION")
                val f = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), rel.removePrefix("Download/"))
                if (f.exists()) f.length() else 0L
            }
            val mod = System.currentTimeMillis()
            val rec = old ?: newRecord(dir, name, mime, uri?.toString() ?: "", "", size, mod, workspaceHint)
            rec.put("displayName", name)
            rec.put("relativePath", rel)
            rec.put("relativeDir", dir)
            rec.put("mime", mime.ifBlank { mimeOf(name) })
            if (uri != null) rec.put("uri", uri.toString())
            rec.put("size", size)
            rec.put("modifiedAt", mod)
            if (workspaceHint.isNotBlank()) rec.put("workspace", workspaceHint)
            else if (rec.optString("workspace").isBlank() || rec.optString("workspace") == "other") {
                rec.put("workspace", workspaceFor(dir, name))
            }
            if (old == null) list.add(rec)
            save(ctx, list)
        }
    }

    private fun scanMediaStore(ctx: Context): List<JSONObject> {
        if (Build.VERSION.SDK_INT < 29) return emptyList()
        val out = mutableListOf<JSONObject>()
        val resolver = ctx.contentResolver
        val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
        val cols = arrayOf(
            MediaStore.Downloads._ID,
            MediaStore.Downloads.DISPLAY_NAME,
            MediaStore.Downloads.RELATIVE_PATH,
            MediaStore.Downloads.MIME_TYPE,
            MediaStore.Downloads.SIZE,
            MediaStore.Downloads.DATE_MODIFIED,
        )
        try {
            val sel = "${MediaStore.Downloads.RELATIVE_PATH} LIKE ?"
            val args = arrayOf("Download/$EXPORT_ROOT/%")
            resolver.query(collection, cols, sel, args, "${MediaStore.Downloads.DATE_MODIFIED} DESC")?.use { c ->
                val iId = c.getColumnIndexOrThrow(MediaStore.Downloads._ID)
                val iName = c.getColumnIndexOrThrow(MediaStore.Downloads.DISPLAY_NAME)
                val iRel = c.getColumnIndexOrThrow(MediaStore.Downloads.RELATIVE_PATH)
                val iMime = c.getColumnIndexOrThrow(MediaStore.Downloads.MIME_TYPE)
                val iSize = c.getColumnIndexOrThrow(MediaStore.Downloads.SIZE)
                val iMod = c.getColumnIndexOrThrow(MediaStore.Downloads.DATE_MODIFIED)
                while (c.moveToNext()) {
                    val name = c.getString(iName) ?: continue
                    val relPath = (c.getString(iRel) ?: "").trimEnd('/')
                    val dir = relativeDirOf(relPath)
                    if (isNoise(name, dir)) continue
                    val ext = name.substringAfterLast('.', "").lowercase(Locale.US)
                    val mime = c.getString(iMime) ?: mimeOf(name)
                    if (ext !in ALLOWED_EXT && !mime.startsWith("audio/") && !mime.startsWith("video/")) continue
                    val uri = ContentUris.withAppendedId(collection, c.getLong(iId))
                    @Suppress("DEPRECATION")
                    val local = File(
                        Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
                        "$relPath/$name".removePrefix("Download/"),
                    ).absolutePath
                    out.add(newRecord(dir, name, mime, uri.toString(), local, c.getLong(iSize), c.getLong(iMod) * 1000L))
                }
            }
        } catch (_: Throwable) { }
        return out
    }

    private fun scanFilesystemLegacy(ctx: Context): List<JSONObject> {
        val out = mutableListOf<JSONObject>()
        try {
            @Suppress("DEPRECATION")
            val root = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), EXPORT_ROOT)
            if (!root.exists() || !root.isDirectory) return out
            root.walkTopDown().maxDepth(5).forEach { f ->
                if (!f.isFile) return@forEach
                val name = f.name
                val relNoDownload = f.absolutePath.substringAfter("/Download/", "")
                val dir = "Download/$relNoDownload".substringBeforeLast('/', "")
                if (isNoise(name, dir)) return@forEach
                val ext = name.substringAfterLast('.', "").lowercase(Locale.US)
                if (ext !in ALLOWED_EXT) return@forEach
                out.add(newRecord(dir, name, mimeOf(name), "", f.absolutePath, f.length(), f.lastModified()))
            }
        } catch (_: Throwable) { }
        return out
    }

    private fun scanInto(ctx: Context, existing: MutableList<JSONObject>): List<JSONObject> {
        val found = linkedMapOf<String, JSONObject>()
        val candidates = mutableListOf<JSONObject>()
        candidates.addAll(scanMediaStore(ctx))
        // 旧系统或 MediaStore 暂不可见时，直接扫公共下载目录补全（仅对自身应用可读写范围生效）。
        for (c in scanFilesystemLegacy(ctx)) {
            val key = pathKeyOf(c.optString("relativePath"))
            if (key.isNotEmpty()) found.putIfAbsent(key, c)
        }
        for (c in candidates) {
            val key = pathKeyOf(c.optString("relativePath"))
            if (key.isNotEmpty()) found[key] = c
        }
        val byKey = existing.associateBy { pathKeyOf(it.optString("relativePath")) }.toMutableMap()
        val merged = mutableListOf<JSONObject>()
        val now = System.currentTimeMillis()
        for ((key, fresh) in found) {
            val old = byKey.remove(key)
            if (old != null) {
                old.put("uri", fresh.optString("uri"))
                old.put("localPath", fresh.optString("localPath"))
                old.put("size", fresh.optLong("size"))
                old.put("modifiedAt", fresh.optLong("modifiedAt"))
                old.put("mime", fresh.optString("mime"))
                old.put("displayName", fresh.optString("displayName"))
                old.put("relativePath", fresh.optString("relativePath"))
                old.put("relativeDir", fresh.optString("relativeDir"))
                if (old.optString("workspace").isBlank() || old.optString("workspace") == "other") {
                    old.put("workspace", fresh.optString("workspace"))
                }
                merged.add(old)
            } else {
                merged.add(fresh)
            }
        }
        // 保留尚未被扫描到、但 URI / 本地文件仍可访问的旧记录（例如任务输出尚未入 MediaStore）。
        for (old in byKey.values) {
            val uri = old.optString("uri")
            val local = old.optString("localPath")
            if (uriExists(ctx, uri) || (local.isNotBlank() && File(local).exists())) {
                // 兼容此前已手动重命名但扫描源尚未刷新：以磁盘存在为准保留。
                merged.add(old)
            }
        }
        synchronized(lock) {
            // 清理明显过期且无法访问的记录。
            existing.clear()
            existing.addAll(merged)
            save(ctx, existing)
        }
        return merged
    }

    private fun recordToMap(r: JSONObject): Map<String, Any?> = linkedMapOf(
        "id" to r.optString("id"),
        "displayName" to r.optString("displayName"),
        "relativePath" to r.optString("relativePath"),
        "relativeDir" to r.optString("relativeDir"),
        "workspace" to r.optString("workspace").ifBlank { "other" },
        "mime" to r.optString("mime"),
        "uri" to r.optString("uri"),
        "localPath" to r.optString("localPath"),
        "size" to r.optLong("size"),
        "modifiedAt" to r.optLong("modifiedAt"),
        "createdAt" to r.optLong("createdAt"),
        "ext" to r.optString("displayName").substringAfterLast('.', "").lowercase(Locale.US),
    )

    fun list(ctx: Context): Map<String, Any?> {
        val existing = synchronized(lock) { load(ctx) }
        val merged = scanInto(ctx, existing)
        val list = merged.sortedByDescending { it.optLong("modifiedAt") }.map { recordToMap(it) }
        return mapOf("ok" to true, "files" to list)
    }

    /** 批量任务持久化（由 Dart 侧 BatchTaskCenter 维护 JSON 队列）。 */
    fun loadTasks(ctx: Context): String = prefs(ctx).getString("batch_tasks_v1", "[]") ?: "[]"

    fun saveTasks(ctx: Context, json: String) {
        prefs(ctx).edit().putString("batch_tasks_v1", json).apply()
    }

    private fun find(ctx: Context, id: String): Pair<MutableList<JSONObject>, JSONObject>? {
        val list = load(ctx)
        val rec = list.firstOrNull { it.optString("id") == id } ?: return null
        return list to rec
    }

    private fun sanitizeName(raw: String, extFallback: String): String {
        var n = raw.trim().replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001F]"), "-").trim('.', ' ')
        if (n.isBlank()) n = "未命名"
        if (!n.contains('.')) n = "$n.$extFallback"
        if (n.length > 120) n = n.take(120)
        return n
    }

    private fun uriOf(ctx: Context, rec: JSONObject): Uri? {
        val u = rec.optString("uri")
        if (u.isNotBlank()) {
            try {
                val uri = Uri.parse(u)
                if (uriExists(ctx, u)) return uri
            } catch (_: Throwable) { }
        }
        val p = rec.optString("localPath")
        if (p.isNotBlank()) {
            val f = File(p)
            if (f.exists()) {
                return try {
                    FileProvider.getUriForFile(ctx, "${ctx.packageName}.fileprovider", f)
                } catch (_: Throwable) { null }
            }
        }
        return null
    }

    private fun contentUri(ctx: Context, rec: JSONObject): Uri? {
        val u = rec.optString("uri")
        if (u.isNotBlank()) {
            try {
                val uri = Uri.parse(u)
                if (uriExists(ctx, u)) return uri
            } catch (_: Throwable) { }
        }
        return uriOf(ctx, rec)
    }

    fun rename(ctx: Context, id: String, newNameRaw: String): Map<String, Any?> {
        synchronized(lock) {
            val pair = find(ctx, id) ?: return mapOf("ok" to false, "error" to "文件记录不存在，请刷新列表")
            val (list, rec) = pair
            val oldName = rec.optString("displayName")
            val newName = sanitizeName(newNameRaw, oldName.substringAfterLast('.', "bin"))
            if (newName == oldName) return mapOf("ok" to true, "file" to recordToMap(rec))
            if (list.any { it.optString("id") != id && it.optString("relativeDir") == rec.optString("relativeDir") && it.optString("displayName").equals(newName, ignoreCase = true) }) {
                return mapOf("ok" to false, "error" to "同一目录下已有同名文件")
            }
            val oldPath = rec.optString("localPath")
            val uriStr = rec.optString("uri")
            if (uriStr.isNotBlank() && uriExists(ctx, uriStr)) {
                try {
                    val values = ContentValues().apply { put(MediaStore.MediaColumns.DISPLAY_NAME, newName) }
                    val n = ctx.contentResolver.update(Uri.parse(uriStr), values, null, null)
                    if (n <= 0) {
                        // 某些 ROM 的 MediaStore 更新返回 0 但不抛错，再尝试直接查不到则报错。
                        return mapOf("ok" to false, "error" to "系统不允许重命名该文件")
                    }
                } catch (t: Throwable) {
                    return mapOf("ok" to false, "error" to "重命名失败：${t.message ?: "系统存储拒绝"}")
                }
            } else if (oldPath.isNotBlank()) {
                val oldFile = File(oldPath)
                if (!oldFile.exists()) return mapOf("ok" to false, "error" to "文件已不存在")
                val dst = File(oldFile.parentFile, newName)
                if (!oldFile.renameTo(dst)) return mapOf("ok" to false, "error" to "重命名失败")
                rec.put("localPath", dst.absolutePath)
            } else {
                return mapOf("ok" to false, "error" to "找不到可重命名的文件")
            }
            rec.put("displayName", newName)
            rec.put("mime", rec.optString("mime").ifBlank { mimeOf(newName) })
            val relPath = rec.optString("relativePath")
            val dir = relPath.substringBeforeLast('/', "")
            rec.put("relativePath", "$dir/$newName")
            save(ctx, list)
            return mapOf("ok" to true, "file" to recordToMap(rec))
        }
    }

    fun delete(ctx: Context, id: String): Map<String, Any?> {
        synchronized(lock) {
            val pair = find(ctx, id) ?: return mapOf("ok" to false, "error" to "文件记录不存在")
            val (list, rec) = pair
            val uriStr = rec.optString("uri")
            var removed = false
            if (uriStr.isNotBlank() && uriExists(ctx, uriStr)) {
                try {
                    removed = ctx.contentResolver.delete(Uri.parse(uriStr), null, null) > 0
                } catch (_: Throwable) { removed = false }
            }
            val p = rec.optString("localPath")
            if (!removed && p.isNotBlank()) {
                val f = File(p)
                if (f.exists()) removed = try { f.delete() } catch (_: Throwable) { false } else removed = true
            }
            if (!removed && uriStr.isNotBlank()) {
                // 文件已不存在时仍允许清理记录。
                removed = true
            }
            if (!removed) return mapOf("ok" to false, "error" to "删除失败，文件可能被占用或系统存储拒绝")
            list.removeAll { it.optString("id") == id }
            save(ctx, list)
            return mapOf("ok" to true)
        }
    }

    fun openExternal(ctx: Context, id: String, share: Boolean = false): Map<String, Any?> {
        val rec = synchronized(lock) { find(ctx, id)?.second } ?: return mapOf("ok" to false, "error" to "文件记录不存在")
        val uri = contentUri(ctx, rec) ?: return mapOf("ok" to false, "error" to "文件已不存在")
        val mime = rec.optString("mime").ifBlank { mimeOf(rec.optString("displayName")) }
        return try {
            val intent = if (share) {
                Intent(Intent.ACTION_SEND).apply {
                    type = mime
                    putExtra(Intent.EXTRA_STREAM, uri)
                    clipData = ClipData.newUri(ctx.contentResolver, rec.optString("displayName"), uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
            } else {
                Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, mime)
                    clipData = ClipData.newUri(ctx.contentResolver, rec.optString("displayName"), uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            }
            val chooser = Intent.createChooser(intent, if (share) "分享到" else "用其他应用打开").apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            ctx.startActivity(chooser)
            mapOf("ok" to true)
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to "没有可打开这个文件的应用：${t.message ?: ""}")
        }
    }

    /**
     * 应用内 PDF 预览：返回页数；[renderPdfPage] 按宽度渲染成 PNG 字节。
     */
    fun pdfInfo(ctx: Context, id: String): Map<String, Any?> {
        val rec = synchronized(lock) { find(ctx, id)?.second } ?: return mapOf("ok" to false, "error" to "文件记录不存在")
        val uri = contentUri(ctx, rec) ?: return mapOf("ok" to false, "error" to "文件已不存在")
        return try {
            val pfd = ctx.contentResolver.openFileDescriptor(uri, "r") ?: return mapOf("ok" to false, "error" to "无法打开 PDF")
            pfd.use {
                PdfRenderer(it).use { r ->
                    mapOf("ok" to true, "pages" to r.pageCount, "name" to rec.optString("displayName"))
                }
            }
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to "无法预览 PDF：${t.message ?: "文件损坏或加密"}")
        }
    }

    fun renderPdfPage(ctx: Context, id: String, page: Int, width: Int): Map<String, Any?> {
        val rec = synchronized(lock) { find(ctx, id)?.second } ?: return mapOf("ok" to false, "error" to "文件记录不存在")
        val uri = contentUri(ctx, rec) ?: return mapOf("ok" to false, "error" to "文件已不存在")
        return try {
            val pfd = ctx.contentResolver.openFileDescriptor(uri, "r") ?: return mapOf("ok" to false, "error" to "无法打开 PDF")
            pfd.use {
                PdfRenderer(it).use { r ->
                    if (page !in 0 until r.pageCount) return mapOf("ok" to false, "error" to "页码超出范围")
                    r.openPage(page).use { p ->
                        val w = width.coerceIn(240, 2400)
                        val h = (w.toFloat() * p.height / p.width).toInt().coerceAtLeast(1)
                        val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                        bmp.eraseColor(Color.WHITE)
                        p.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                        val bos = ByteArrayOutputStream()
                        bmp.compress(Bitmap.CompressFormat.PNG, 92, bos)
                        bmp.recycle()
                        mapOf("ok" to true, "png" to bos.toByteArray(), "width" to w, "height" to h, "pages" to r.pageCount)
                    }
                }
            }
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to "无法渲染 PDF：${t.message ?: "文件损坏或加密"}")
        }
    }

    /** 读取文件字节（供曲谱 / MusicXML / JSON 导入等应用内功能使用）。 */
    fun readBytes(ctx: Context, id: String): ByteArray? {
        val rec = synchronized(lock) { find(ctx, id)?.second } ?: return null
        val uri = contentUri(ctx, rec) ?: return null
        return try { ctx.contentResolver.openInputStream(uri)?.use { it.readBytes() } } catch (_: Throwable) { null }
    }

    data class ShareItem(
        val id: String,
        val name: String,
        val mime: String,
        val localPath: String,
        val uri: String,
        val size: Long,
    )

    fun filesToMap(list: List<ShareItem>): Map<String, Any?> =
        mapOf("ok" to true, "files" to list.map {
            linkedMapOf(
                "id" to it.id,
                "displayName" to it.name,
                "mime" to it.mime,
                "localPath" to it.localPath,
                "uri" to it.uri,
                "size" to it.size,
                "ext" to it.name.substringAfterLast('.', "").lowercase(Locale.US),
            )
        })

    fun displayNameOf(ctx: Context, uri: Uri): String {
        if (uri.scheme == "content") {
            try {
                ctx.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                    if (c.moveToFirst()) {
                        val n = c.getString(0)
                        if (!n.isNullOrBlank()) return n
                    }
                }
            } catch (_: Throwable) { }
        }
        return uri.lastPathSegment?.substringAfterLast('/')?.takeIf { it.isNotBlank() } ?: "导入文件"
    }

    fun mimeOfUri(ctx: Context, uri: Uri): String {
        try {
            ctx.contentResolver.getType(uri)?.takeIf { it.isNotBlank() }?.let { return it }
        } catch (_: Throwable) { }
        return mimeOf(displayNameOf(ctx, uri))
    }
}

/**
 * 跨应用分享进来的文件暂存区：复制到应用私有 imports 目录，等待用户选择处理入口。
 */
object ShareInbox {
    private const val PREFS = "voicemirror_export_center"
    private const val KEY_PENDING = "pending_imports_v1"

    private fun prefs(ctx: Context) = ctx.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun load(ctx: Context): MutableList<JSONObject> {
        val out = mutableListOf<JSONObject>()
        try {
            val arr = JSONArray(prefs(ctx).getString(KEY_PENDING, "[]") ?: "[]")
            for (i in 0 until arr.length()) arr.optJSONObject(i)?.let { out.add(it) }
        } catch (_: Throwable) { }
        return out
    }

    private fun save(ctx: Context, list: List<JSONObject>) {
        val arr = JSONArray()
        for (x in list) arr.put(x)
        prefs(ctx).edit().putString(KEY_PENDING, arr.toString()).apply()
    }

    private fun uniqueName(dir: File, base: String): File {
        val safe = base.replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001F]"), "-").trim('.', ' ').ifBlank { "导入文件" }
        var f = File(dir, safe)
        if (!f.exists()) return f
        val stem = safe.substringBeforeLast('.', safe)
        val ext = if (safe.contains('.')) "." + safe.substringAfterLast('.') else ""
        var n = 2
        while (f.exists()) {
            f = File(dir, "$stem-${n++}$ext")
        }
        return f
    }

    fun acceptIntent(ctx: Context, intent: Intent?): List<ExportStore.ShareItem> {
        if (intent == null) return emptyList()
        val action = intent.action ?: return emptyList()
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return emptyList()
        val uris = mutableListOf<Uri>()
        if (action == Intent.ACTION_SEND) {
            @Suppress("DEPRECATION")
            (intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))?.let { uris.add(it) }
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.let { uris.addAll(it) }
        }
        if (uris.isEmpty()) {
            intent.clipData?.let { cd -> for (i in 0 until cd.itemCount) cd.getItemAt(i).uri?.let { uris.add(it) } }
        }
        val out = mutableListOf<ExportStore.ShareItem>()
        if (uris.isEmpty()) return out
        val dir = File(ctx.filesDir, "imports").apply { mkdirs() }
        for (uri in uris.take(20)) {
            try {
                val name = ExportStore.displayNameOf(ctx, uri)
                val mime = ExportStore.mimeOfUri(ctx, uri)
                val tmp = File(dir, ".incoming_${UUID.randomUUID()}")
                var total = 0L
                ctx.contentResolver.openInputStream(uri)?.use { ins ->
                    FileOutputStream(tmp).use { outs -> total = ins.copyTo(outs) }
                } ?: continue
                val dst = uniqueName(dir, name)
                if (!tmp.renameTo(dst)) {
                    tmp.copyTo(dst, overwrite = true)
                    tmp.delete()
                }
                val id = UUID.randomUUID().toString().replace("-", "").take(16)
                val rec = JSONObject()
                rec.put("id", id)
                rec.put("displayName", dst.name)
                rec.put("mime", mime)
                rec.put("localPath", dst.absolutePath)
                rec.put("size", total)
                rec.put("importedAt", System.currentTimeMillis())
                val list = load(ctx)
                list.add(rec)
                save(ctx, list)
                out.add(ExportStore.ShareItem(id, dst.name, mime, dst.absolutePath, "", total))
            } catch (_: Throwable) { }
        }
        return out
    }

    fun list(ctx: Context): Map<String, Any?> {
        val items = load(ctx).mapNotNull { r ->
            val p = r.optString("localPath")
            if (p.isBlank() || !File(p).exists()) return@mapNotNull null
            ExportStore.ShareItem(
                r.optString("id"), r.optString("displayName"), r.optString("mime"),
                p, "", r.optLong("size"),
            )
        }
        return ExportStore.filesToMap(items)
    }

    fun ack(ctx: Context, ids: List<String>) {
        val list = load(ctx)
        val keep = list.filter { it.optString("id") !in ids }
        save(ctx, keep)
        // 用户已明确处理/关闭后，清掉对应缓存副本，避免占用空间。
        for (r in list) {
            if (r.optString("id") in ids) {
                try { File(r.optString("localPath")).delete() } catch (_: Throwable) { }
            }
        }
    }

    fun openExternal(ctx: Context, id: String, share: Boolean = false): Map<String, Any?> {
        val rec = load(ctx).firstOrNull { it.optString("id") == id } ?: return mapOf("ok" to false, "error" to "文件不存在或已处理")
        val p = rec.optString("localPath")
        val f = File(p)
        if (p.isBlank() || !f.exists()) return mapOf("ok" to false, "error" to "文件已不存在")
        return try {
            val uri = androidx.core.content.FileProvider.getUriForFile(ctx, ctx.packageName + ".fileprovider", f)
            val mime = rec.optString("mime").ifBlank { ExportStore.mimeOf(f.name) }
            val intent = if (share) {
                Intent(Intent.ACTION_SEND).apply {
                    type = mime
                    putExtra(Intent.EXTRA_STREAM, uri)
                    clipData = ClipData.newUri(ctx.contentResolver, f.name, uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
            } else {
                Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, mime)
                    clipData = ClipData.newUri(ctx.contentResolver, f.name, uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            }
            val chooser = Intent.createChooser(intent, if (share) "分享到" else "用其他应用打开").apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            ctx.startActivity(chooser)
            mapOf("ok" to true)
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to "没有可打开这个文件的应用：${t.message ?: ""}")
        }
    }

    fun clearAll(ctx: Context) {
        val list = load(ctx)
        for (r in list) {
            try { File(r.optString("localPath")).delete() } catch (_: Throwable) { }
        }
        save(ctx, emptyList())
    }
}
