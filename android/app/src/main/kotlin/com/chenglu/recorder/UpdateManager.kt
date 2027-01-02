package com.chenglu.recorder

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import org.json.JSONObject

/**
 * 手动检查更新（关于页）：不主动联网，只在用户点「检查更新」时请求所选更新源（GitHub / Gitee）的最新 Release，
 * 有更新版本时由用户点「下载」→ 进度条 → 下载完成后按钮变「安装」→ 调起系统安装器。
 *
 * 状态均为进程内内存状态（与 StemJobs 一致），UI 通过 [status] 轮询。
 * 安装包缓存目录：cacheDir/update/VoiceMirror-<version>.apk；新版本装好后旧安装包在下次
 * [status]/[check] 时自动清理。
 */
object UpdateManager {
    private const val REPO = "JiangShanOvO/VoiceMirror"
    private const val API_LATEST = "https://api.github.com/repos/$REPO/releases/latest"
    private const val API_LATEST_GITEE = "https://gitee.com/api/v5/repos/$REPO/releases/latest"
    private const val USER_AGENT = "VoiceMirror-Updater"
    private const val PREF_SOURCE = "update_source"
    const val SOURCE_GITHUB = "github"
    const val SOURCE_GITEE = "gitee"

    private val executor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "voicemirror-update").apply { isDaemon = true }
    }

    @Volatile private var state: String = "idle" // idle / checking / uptodate / available / downloading / downloaded / error
    @Volatile private var latestTag: String = ""
    @Volatile private var latestVersion: String = ""
    @Volatile private var apkUrl: String = ""
    @Volatile private var apkParts: List<AssetPart> = emptyList()
    @Volatile private var apkSize: Long = 0L
    @Volatile private var downloaded: Long = 0L
    @Volatile private var error: String? = null
    @Volatile private var notes: String = ""
    @Volatile private var publishedAt: String = ""
    @Volatile private var htmlUrl: String = ""
    @Volatile private var apkFile: String = ""
    @Volatile private var cancelRequested: Boolean = false

    private fun updateDir(context: Context): File =
        File(context.cacheDir, "update").apply { mkdirs() }

    private fun prefs(context: Context) =
        context.getSharedPreferences("shengyu_settings", Context.MODE_PRIVATE)

    private fun selectedSource(context: Context): String =
        if (prefs(context).getString(PREF_SOURCE, SOURCE_GITHUB) == SOURCE_GITEE) SOURCE_GITEE else SOURCE_GITHUB

    private fun resetResult() {
        state = "idle"
        latestTag = ""
        latestVersion = ""
        notes = ""
        publishedAt = ""
        htmlUrl = ""
        apkUrl = ""
        apkParts = emptyList()
        apkSize = 0L
        downloaded = 0L
        error = null
    }

    /** 切换更新源（GitHub / Gitee）并持久化；只清空上次检查结果，不主动发起网络请求。 */
    fun setSource(context: Context, source: String): Map<String, Any?> {
        if (source != SOURCE_GITHUB && source != SOURCE_GITEE) {
            return mapOf("ok" to false, "source" to selectedSource(context), "error" to "不支持的更新源")
        }
        synchronized(this) {
            if (state == "checking" || state == "downloading") {
                return mapOf("ok" to false, "source" to selectedSource(context), "error" to "正在检查或下载更新，请稍候再切换更新源")
            }
            prefs(context.applicationContext).edit().putString(PREF_SOURCE, source).apply()
            resetResult()
        }
        return mapOf("ok" to true, "source" to source)
    }

    fun currentVersion(context: Context): String {
        return try {
            val pm = context.packageManager
            @Suppress("DEPRECATION")
            pm.getPackageInfo(context.packageName, 0).versionName ?: "0"
        } catch (_: Throwable) { "0" }
    }

    /** 比较 x.y.z 版本号，a > b 返回 1，相等 0，小于 -1。 */
    fun compareVersion(a: String, b: String): Int {
        val pa = a.trim().removePrefix("v").removePrefix("V").split('.', '-', '+')
        val pb = b.trim().removePrefix("v").removePrefix("V").split('.', '-', '+')
        val n = maxOf(pa.size, pb.size)
        for (i in 0 until n) {
            val x = pa.getOrNull(i)?.toIntOrNull() ?: 0
            val y = pb.getOrNull(i)?.toIntOrNull() ?: 0
            if (x != y) return if (x > y) 1 else -1
        }
        return 0
    }

    private fun versionOfApk(fileName: String): String {
        // VoiceMirror-0.2.1.apk -> 0.2.1
        val base = fileName.removeSuffix(".apk").removeSuffix(".part")
        return base.removePrefix("VoiceMirror-")
    }

    /** 清理已经安装过的旧安装包（version <= 当前已装版本），并识别是否已有更新的已下载安装包。 */
    private fun cleanupAndProbe(context: Context) {
        if (state == "downloading" || state == "checking") return
        val cur = currentVersion(context)
        val dir = updateDir(context)
        var bestFile: File? = null
        var bestVer: String? = null
        val files = dir.listFiles() ?: return
        for (f in files) {
            if (!f.isFile) continue
            val isApk = f.name.endsWith(".apk")
            val isPart = f.name.endsWith(".apk.part")
            if (!isApk && !isPart) continue
            val v = versionOfApk(f.name)
            val usable = isApk && f.length() >= (1 shl 20) && compareVersion(v, cur) > 0
            if (!usable) {
                try { f.delete() } catch (_: Throwable) { }
                continue
            }
            if (bestVer == null || compareVersion(v, bestVer) > 0) {
                bestVer = v
                bestFile = f
            }
        }
        if (bestFile != null && bestVer != null) {
            apkFile = bestFile.absolutePath
            if (latestVersion.isEmpty() || compareVersion(bestVer, latestVersion) >= 0) latestVersion = bestVer
            if (state != "downloaded") state = "downloaded"
        } else if (state == "downloaded") {
            state = "idle"
        }
    }

    fun status(context: Context): Map<String, Any?> {
        cleanupAndProbe(context)
        val m = HashMap<String, Any?>()
        m["ok"] = true
        m["source"] = selectedSource(context)
        m["state"] = state
        m["currentVersion"] = currentVersion(context)
        m["latestVersion"] = latestVersion
        m["latestTag"] = latestTag
        m["notes"] = notes
        m["publishedAt"] = publishedAt
        m["htmlUrl"] = htmlUrl
        m["apkUrl"] = apkUrl
        m["apkSize"] = apkSize
        m["downloaded"] = downloaded
        m["progress"] = if (apkSize > 0) (downloaded.toDouble() / apkSize).coerceIn(0.0, 1.0) else 0.0
        m["apkFile"] = apkFile
        m["error"] = error
        return m
    }

    fun check(context: Context): Map<String, Any?> {
        val app = context.applicationContext
        val source = selectedSource(app)
        synchronized(this) {
            if (state == "checking" || state == "downloading") {
                return mapOf("ok" to true, "busy" to true, "state" to state)
            }
            state = "checking"
            error = null
        }
        executor.execute {
            try {
                val (tag, name, body, html, published, assetName, assetUrl, assetSize, parts) = fetchLatest(source)
                val ver = tag.removePrefix("v").removePrefix("V")
                latestTag = tag
                latestVersion = ver
                notes = body.take(1200)
                publishedAt = published
                htmlUrl = html
                apkUrl = assetUrl
                apkParts = parts
                apkSize = assetSize
                downloaded = 0L
                val cur = currentVersion(app)
                val local = File(updateDir(app), "VoiceMirror-$ver.apk")
                apkFile = if (local.exists() && local.length() > 1024L * 1024L) local.absolutePath else ""
                state = when {
                    compareVersion(ver, cur) <= 0 -> "uptodate"
                    apkFile.isNotEmpty() -> "downloaded"
                    else -> "available"
                }
            } catch (t: Throwable) {
                error = t.message ?: t.javaClass.simpleName
                state = "error"
            }
            cleanupOldOnly(app)
        }
        return mapOf("ok" to true, "state" to "checking")
    }

    private fun cleanupOldOnly(context: Context) {
        val cur = currentVersion(context)
        val files = updateDir(context).listFiles() ?: return
        for (f in files) {
            if (!f.isFile || !f.name.endsWith(".apk")) continue
            if (f.absolutePath == apkFile) continue
            if (compareVersion(versionOfApk(f.name), cur) <= 0) {
                try { f.delete() } catch (_: Throwable) { }
            }
        }
    }

    private data class AssetPart(val url: String, val size: Long)

    private data class Latest(
        val tag: String, val name: String, val body: String, val html: String, val published: String,
        val assetName: String, val assetUrl: String, val assetSize: Long,
        val parts: List<AssetPart> = emptyList(),
    )

    private fun fetchLatest(source: String): Latest =
        if (source == SOURCE_GITEE) fetchLatestGitee() else fetchLatestGithub()

    private fun fetchLatestGithub(): Latest {
        val conn = (URL(API_LATEST).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 15000
            readTimeout = 20000
            setRequestProperty("User-Agent", USER_AGENT)
            setRequestProperty("Accept", "application/vnd.github+json")
        }
        try {
            val code = conn.responseCode
            if (code != 200) {
                throw IllegalStateException(if (code == 403 || code == 429) "请求太频繁，请稍后再试" else "检查更新失败（HTTP $code）")
            }
            val text = conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
            val obj = JSONObject(text)
            val tag = obj.optString("tag_name")
            if (tag.isBlank()) throw IllegalStateException("未找到可用的版本信息")
            val name = obj.optString("name")
            val body = obj.optString("body")
            val html = obj.optString("html_url")
            val published = obj.optString("published_at")
            var aName = ""
            var aUrl = ""
            var aSize = 0L
            val assets = obj.optJSONArray("assets")
            if (assets != null) {
                for (i in 0 until assets.length()) {
                    val a = assets.optJSONObject(i) ?: continue
                    val n = a.optString("name")
                    if (n.endsWith(".apk", ignoreCase = true)) {
                        aName = n
                        aUrl = a.optString("browser_download_url")
                        aSize = a.optLong("size")
                        break
                    }
                }
            }
            if (aUrl.isBlank()) {
                aName = "VoiceMirror-$tag.apk"
                aUrl = "https://github.com/$REPO/releases/download/$tag/$aName"
            }
            return Latest(tag, name, body, html, published, aName, aUrl, aSize)
        } finally {
            try { conn.disconnect() } catch (_: Throwable) { }
        }
    }

    private fun fetchLatestGitee(): Latest {
        val conn = (URL(API_LATEST_GITEE).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 15000
            readTimeout = 20000
            setRequestProperty("User-Agent", USER_AGENT)
            setRequestProperty("Accept", "application/json")
        }
        try {
            val code = conn.responseCode
            if (code != 200) {
                val msg = when (code) {
                    404 -> "Gitee 暂无已发布版本"
                    403, 429 -> "请求太频繁，请稍后再试"
                    else -> "检查更新失败（HTTP $code）"
                }
                throw IllegalStateException(msg)
            }
            val text = conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
            val obj = JSONObject(text)
            val tag = obj.optString("tag_name")
            if (tag.isBlank()) throw IllegalStateException("未找到可用的版本信息")
            val name = obj.optString("name")
            val body = obj.optString("body")
            val html = "https://gitee.com/$REPO/releases/tag/$tag"
            val published = obj.optString("created_at")
            var aName = ""
            var aUrl = ""
            var aSize = 0L
            val parts = ArrayList<Pair<Int, AssetPart>>()
            val partPattern = Regex("(?i)^.*\\.apk\\.part(\\d+)$")
            val assets = obj.optJSONArray("assets")
            if (assets != null) {
                for (i in 0 until assets.length()) {
                    val a = assets.optJSONObject(i) ?: continue
                    val n = a.optString("name")
                    if (n.endsWith(".apk", ignoreCase = true)) {
                        aName = n
                        aUrl = a.optString("browser_download_url")
                        aSize = a.optLong("size")
                        break
                    }
                    val m = partPattern.matchEntire(n)
                    if (m != null) {
                        val idx = m.groupValues[1].toIntOrNull() ?: continue
                        val u = a.optString("browser_download_url")
                        if (u.isNotBlank()) parts.add(idx to AssetPart(u, a.optLong("size")))
                    }
                }
            }
            if (aUrl.isBlank() && parts.isNotEmpty()) {
                val ordered = parts.sortedBy { it.first }.map { it.second }
                // Gitee releases API 不返回附件 size，用 HEAD 补全总分卷大小，进度条与断点校验才有依据。
                val sized = ordered.map { if (it.size > 0) it else it.copy(size = headSize(it.url)) }
                aName = "VoiceMirror-$tag.apk"
                aUrl = sized.first().url
                aSize = sized.sumOf { it.size }
                return Latest(tag, name, body, html, published, aName, aUrl, aSize, sized)
            }
            if (aUrl.isBlank()) {
                aName = "VoiceMirror-$tag.apk"
                aUrl = "https://gitee.com/$REPO/releases/download/$tag/$aName"
            }
            return Latest(tag, name, body, html, published, aName, aUrl, aSize)
        } finally {
            try { conn.disconnect() } catch (_: Throwable) { }
        }
    }

    /** 跟随 Gitee 302 跳转，用 HEAD 取附件 Content-Length；失败返回 0，不阻断下载。 */
    private fun headSize(url: String): Long {
        var current = try { URL(url) } catch (_: Throwable) { return 0L }
        for (hop in 0 until 5) {
            val conn = (current.openConnection() as HttpURLConnection).apply {
                requestMethod = "HEAD"
                connectTimeout = 15000
                readTimeout = 15000
                instanceFollowRedirects = false
                setRequestProperty("User-Agent", USER_AGENT)
                setRequestProperty("Accept", "application/octet-stream")
            }
            try {
                val code = conn.responseCode
                if (code in 300..399) {
                    val loc = conn.getHeaderField("Location") ?: return 0L
                    current = URL(current, loc)
                    continue
                }
                if (code != 200) return 0L
                return (conn.getHeaderField("Content-Length") ?: "").toLongOrNull()?.coerceAtLeast(0L) ?: 0L
            } catch (_: Throwable) {
                return 0L
            } finally {
                try { conn.disconnect() } catch (_: Throwable) { }
            }
        }
        return 0L
    }

    fun download(context: Context): Map<String, Any?> {
        val app = context.applicationContext
        synchronized(this) {
            if (state == "downloading") return mapOf("ok" to true, "busy" to true, "state" to state)
            if (state == "downloaded") return mapOf("ok" to true, "state" to state)
            if (state != "available") return mapOf("ok" to false, "error" to "当前没有可下载的新版本", "state" to state)
            if (apkUrl.isBlank()) return mapOf("ok" to false, "error" to "缺少下载地址", "state" to state)
            state = "downloading"
            downloaded = 0L
            error = null
            cancelRequested = false
        }
        executor.execute {
            try {
                downloading(app)
            } catch (t: Throwable) {
                error = if (cancelRequested) "已取消下载" else (t.message ?: t.javaClass.simpleName)
                state = if (cancelRequested) "available" else "error"
            }
        }
        return mapOf("ok" to true, "state" to "downloading")
    }

    fun cancelDownload(): Map<String, Any?> {
        if (state == "downloading") cancelRequested = true
        return mapOf("ok" to true)
    }

    private fun downloading(context: Context) {
        val ver = latestVersion
        val dir = updateDir(context)
        val part = File(dir, "VoiceMirror-$ver.apk.part")
        val dst = File(dir, "VoiceMirror-$ver.apk")
        try { part.delete() } catch (_: Throwable) { }
        try { dst.delete() } catch (_: Throwable) { }
        if (apkParts.isNotEmpty()) {
            downloadingParts(part, dst)
            return
        }
        val conn = (URL(apkUrl).openConnection() as HttpURLConnection).apply {
            connectTimeout = 20000
            readTimeout = 30000
            instanceFollowRedirects = true
            setRequestProperty("User-Agent", USER_AGENT)
            setRequestProperty("Accept", "application/octet-stream")
        }
        try {
            val code = conn.responseCode
            if (code != 200) {
                val msg = if (code == 404) "下载失败（HTTP 404）：该更新源暂未提供安装包" else "下载失败（HTTP $code）"
                throw IllegalStateException(msg)
            }
            val total = conn.contentLengthLong
            if (total > 0) {
                apkSize = total
            }
            var written = 0L
            conn.inputStream.use { input ->
                part.outputStream().use { out ->
                    val buf = ByteArray(1 shl 16)
                    while (true) {
                        if (cancelRequested) throw IllegalStateException("cancelled")
                        val n = input.read(buf)
                        if (n < 0) break
                        out.write(buf, 0, n)
                        written += n
                        downloaded = written
                    }
                }
            }
            val len = part.length()
            val expect = if (apkSize > 0) apkSize else len
            if (len < 1024L * 1024L || len < expect * 95 / 100) {
                throw IllegalStateException("下载不完整，请重试")
            }
            if (dst.exists()) dst.delete()
            if (!part.renameTo(dst)) {
                part.copyTo(dst, overwrite = true)
                part.delete()
            }
            apkFile = dst.absolutePath
            downloaded = len
            apkSize = len
            state = "downloaded"
        } finally {
            try { conn.disconnect() } catch (_: Throwable) { }
            if (state != "downloaded") { try { part.delete() } catch (_: Throwable) { } }
        }
    }

    /** Gitee 单附件上限 100MB，因此大于 100MB 的安装包按 VoiceMirror-<tag>.apk.partN 分卷上传，下载后按序拼接。 */
    private fun downloadingParts(part: File, dst: File) {
        val parts = apkParts
        val expected = if (apkSize > 0) apkSize else parts.sumOf { it.size }
        var written = 0L
        try {
            part.outputStream().use { out ->
                for ((index, asset) in parts.withIndex()) {
                    val conn = (URL(asset.url).openConnection() as HttpURLConnection).apply {
                        connectTimeout = 20000
                        readTimeout = 30000
                        instanceFollowRedirects = true
                        setRequestProperty("User-Agent", USER_AGENT)
                        setRequestProperty("Accept", "application/octet-stream")
                    }
                    try {
                        val code = conn.responseCode
                        if (code != 200) {
                            val msg = if (code == 404) "下载失败（HTTP 404）：该更新源暂未提供安装包" else "下载失败（HTTP $code）"
                            throw IllegalStateException(msg)
                        }
                        var partBytes = 0L
                        conn.inputStream.use { input ->
                            val buf = ByteArray(1 shl 16)
                            while (true) {
                                if (cancelRequested) throw IllegalStateException("cancelled")
                                val n = input.read(buf)
                                if (n < 0) break
                                out.write(buf, 0, n)
                                partBytes += n
                                written += n
                                downloaded = written
                            }
                        }
                        if (asset.size > 0 && partBytes != asset.size) {
                            throw IllegalStateException("第 ${index + 1} 个分卷下载不完整，请重试")
                        }
                    } finally {
                        try { conn.disconnect() } catch (_: Throwable) { }
                    }
                }
            }
            val len = part.length()
            val target = if (expected > 0) expected else len
            if (len < 1024L * 1024L || len < target * 95 / 100) {
                throw IllegalStateException("下载不完整，请重试")
            }
            if (dst.exists()) dst.delete()
            if (!part.renameTo(dst)) {
                part.copyTo(dst, overwrite = true)
                part.delete()
            }
            apkFile = dst.absolutePath
            downloaded = len
            apkSize = len
            state = "downloaded"
        } finally {
            if (state != "downloaded") { try { part.delete() } catch (_: Throwable) { } }
        }
    }

    /** 调起系统安装器；未授予「安装未知应用」时先跳到该设置页。 */
    fun install(context: Context): Map<String, Any?> {
        val file = apkFile.takeIf { it.isNotBlank() }?.let { File(it) }
        if (file == null || !file.exists() || file.length() < 1024L * 1024L) {
            return mapOf("ok" to false, "error" to "安装包不存在，请重新下载")
        }
        try {
            if (Build.VERSION.SDK_INT >= 26 && !context.packageManager.canRequestPackageInstalls()) {
                val i = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}"))
                i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(i)
                return mapOf("ok" to true, "needPermission" to true)
            }
            val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                clipData = android.content.ClipData.newRawUri("apk", uri)
                putExtra(Intent.EXTRA_NOT_UNKNOWN_SOURCE, true)
            }
            val res = context.packageManager.queryIntentActivities(intent, 0)
            if (res.isNullOrEmpty()) return mapOf("ok" to false, "error" to "系统没有可用的安装器")
            context.startActivity(intent)
            return mapOf("ok" to true, "needPermission" to false)
        } catch (t: Throwable) {
            return mapOf("ok" to false, "error" to (t.message ?: "无法调起安装"))
        }
    }
}
