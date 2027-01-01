package com.chenglu.recorder

import android.content.Context
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Build
import android.os.SystemClock
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * 0.2.3 多手机主从同步录音（本地局域网/热点，纯本地无外网）。
 * 主设备建 TCP 会话服务；子设备加入后本地各录一条轨，只同步指令与电平状态，不实时传音频。
 * 录音结束后子设备可选自动回传或保留本地；主设备保留会话与占位轨，子设备重连后可申请回传。
 */
object SyncEngine {
    private const val PREFS = "sync_child_prefs"
    private val lock = Any()

    private var appCtx: Context? = null

    private class SyncTrack(
        var deviceId: String,
        var name: String,
        var model: String = "",
        var isMaster: Boolean = false,
        var autoUpload: Boolean = true,
        var status: String = "idle", // idle / recording / uploaded / pending / uploading / requested / rejected
        var uploadedName: String = "",
        var path: String = "",
        var localTrackName: String = "",
        var size: Long = 0,
        var sha256: String = "",
        var durationMs: Long = 0,
        var offsetMs: Double = Double.NaN,
        var confidence: Double = 0.0,
        var manualOffsetMs: Double = Double.NaN,
        var alignedPath: String = "",
        var uploadedForSession: Boolean = false,
    ) {
        fun toJson(): JSONObject = JSONObject().apply {
            put("deviceId", deviceId); put("name", name); put("model", model); put("isMaster", isMaster)
            put("autoUpload", autoUpload); put("status", status); put("uploadedName", uploadedName)
            put("path", path); put("localTrackName", localTrackName); put("size", size); put("sha256", sha256)
            put("durationMs", durationMs); put("offsetMs", offsetMs); put("confidence", confidence)
            put("manualOffsetMs", manualOffsetMs); put("alignedPath", alignedPath); put("uploadedForSession", uploadedForSession)
        }
    }

    private class SyncSess(
        var id: String,
        var name: String,
        var code: String,
        var port: Int,
        var createdAt: Long,
        var state: String = "idle",
        var calibrationMs: Long = 0,
    ) {
        val tracks = CopyOnWriteArrayList<SyncTrack>()
        fun toJson(): JSONObject = JSONObject().apply {
            put("id", id); put("name", name); put("code", code); put("port", port)
            put("createdAt", createdAt); put("state", state); put("calibrationMs", calibrationMs)
            put("tracks", JSONArray().also { arr -> tracks.forEach { arr.put(it.toJson()) } })
        }
    }

    private class ClientConn(
        val socket: Socket,
        val deviceId: String,
        val name: String,
        val model: String,
    ) {
        val out: OutputStream = socket.getOutputStream()
        @Volatile var online: Boolean = true
        @Volatile var autoUpload: Boolean = true
        @Volatile var levelDb: Double = -120.0
        @Volatile var state: String = "idle"
        @Volatile var elapsedMs: Long = 0L
        @Volatile var hasLocalTrack: Boolean = false
        @Volatile var localTrackName: String = ""
        @Volatile var uploadedForSession: Boolean = false
    }

    private var role = "" // "" / master / child
    private var session: SyncSess? = null
    private var server: ServerSocket? = null
    private var acceptThread: Thread? = null
    private val clients = ConcurrentHashMap<String, ClientConn>()
    @Volatile private var masterPort: Int = 47831
    private var masterIp: String = ""

    // 子设备状态
    private var childSocket: Socket? = null
    private var childOut: OutputStream? = null
    private var childIn: InputStream? = null
    private var childReader: Thread? = null
    @Volatile private var childConnected = false
    @Volatile private var childSessionId = ""
    @Volatile private var childDeviceId = ""
    @Volatile private var childSessionCode = ""
    @Volatile private var childHostIp = ""
    @Volatile private var childAutoUpload = true
    @Volatile private var childLocalPath = ""
    @Volatile private var childLocalName = ""
    @Volatile private var childLocalSize = 0L
    @Volatile private var childUploaded = false
    @Volatile private var childLastUploadedSession = ""
    @Volatile private var childPendingUploadRequest: String? = null
    @Volatile private var childLastUploadResult: String? = null
    @Volatile private var childUploading = false
    @Volatile private var childUploadProgress = 0
    @Volatile private var childLastError = ""
    private val childCommands = ArrayDeque<String>()

    private fun ctx(): Context = appCtx ?: throw IllegalStateException("同步引擎未初始化")

    private fun ensure(ctx: Context) {
        appCtx = ctx.applicationContext
    }

    private fun prefs(): android.content.SharedPreferences = ctx().getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun sessionsDir(ctx: Context): File = File(ctx.filesDir, "sync_sessions").apply { mkdirs() }
    private fun sessionFile(ctx: Context, id: String): File = File(sessionsDir(ctx), "$id.json")
    private fun sessionTracksDir(ctx: Context, id: String): File = File(sessionsDir(ctx), "$id/tracks").apply { mkdirs() }

    private fun nowStr(): String = java.text.SimpleDateFormat("yyyy-MM-dd HH:mm:ss", java.util.Locale.US).format(java.util.Date())

    private fun safeName(raw: String, fallback: String = "track"): String =
        raw.replace(Regex("[\\\\/:*?\"<>|\\x00-\\x1f]"), "_").trim().take(48).ifEmpty { fallback }

    // ---------------------------------------------------------------------
    // 会话持久化
    // ---------------------------------------------------------------------
    private fun saveSession(s: SyncSess) {
        try {
            sessionFile(ctx(), s.id).writeText(s.toJson().toString(), Charsets.UTF_8)
        } catch (_: Throwable) { }
    }

    private fun loadSession(ctx: Context, id: String): SyncSess? {
        val f = sessionFile(ctx, id)
        if (!f.exists()) return null
        return try {
            val o = JSONObject(f.readText(Charsets.UTF_8))
            val s = SyncSess(
                o.optString("id", id), o.optString("name", "多机会话"), o.optString("code", ""),
                o.optInt("port", 47831), o.optLong("createdAt", System.currentTimeMillis()),
                o.optString("state", "idle"), o.optLong("calibrationMs", 0L),
            )
            val arr = o.optJSONArray("tracks") ?: JSONArray()
            for (i in 0 until arr.length()) {
                val t = arr.optJSONObject(i) ?: continue
                s.tracks.add(SyncTrack(
                    deviceId = t.optString("deviceId"), name = t.optString("name", "设备"),
                    model = t.optString("model", ""), isMaster = t.optBoolean("isMaster", false),
                    autoUpload = t.optBoolean("autoUpload", true), status = t.optString("status", "idle"),
                    uploadedName = t.optString("uploadedName", ""), path = t.optString("path", ""),
                    localTrackName = t.optString("localTrackName", ""), size = t.optLong("size", 0L),
                    sha256 = t.optString("sha256", ""), durationMs = t.optLong("durationMs", 0L),
                    offsetMs = t.optDouble("offsetMs", Double.NaN),
                    confidence = t.optDouble("confidence", 0.0),
                    manualOffsetMs = t.optDouble("manualOffsetMs", Double.NaN),
                    alignedPath = t.optString("alignedPath", ""),
                    uploadedForSession = t.optBoolean("uploadedForSession", false),
                ))
            }
            s
        } catch (_: Throwable) { null }
    }

    private fun trackOf(s: SyncSess, deviceId: String): SyncTrack? = s.tracks.firstOrNull { it.deviceId == deviceId }

    // ---------------------------------------------------------------------
    // 工具：IP / 校验 / 协议读写
    // ---------------------------------------------------------------------
    private fun localIp(): String {
        try {
            val ifaces = NetworkInterface.getNetworkInterfaces()?.toList() ?: emptyList()
            var fallback = ""
            for (nif in ifaces) {
                if (!nif.isUp || nif.isLoopback) continue
                val name = nif.name.lowercase()
                for (addr in nif.inetAddresses.toList()) {
                    if (addr.isLoopbackAddress || !addr.isSiteLocalAddress) continue
                    val ip = addr.hostAddress ?: continue
                    if (name.startsWith("wlan") || name.startsWith("ap") || name.startsWith("swlan")) return ip
                    if (fallback.isEmpty()) fallback = ip
                }
            }
            if (fallback.isNotEmpty()) return fallback
        } catch (_: Throwable) { }
        return "127.0.0.1"
    }

    private fun sha256(data: ByteArray): String {
        val md = MessageDigest.getInstance("SHA-256")
        return md.digest(data).joinToString("") { "%02x".format(it) }
    }

    private fun readLineBytes(ins: InputStream, cap: Int = 131072): String? {
        val buf = java.io.ByteArrayOutputStream()
        while (true) {
            val b = ins.read()
            if (b < 0) return if (buf.size() == 0) null else buf.toString("UTF-8")
            if (b == '\n'.code) return buf.toString("UTF-8")
            buf.write(b)
            if (buf.size() > cap) throw IllegalStateException("同步消息过长")
        }
    }

    private fun sendJson(out: OutputStream, o: JSONObject) {
        synchronized(out) {
            out.write((o.toString() + "\n").toByteArray(Charsets.UTF_8))
            out.flush()
        }
    }

    private fun readFully(ins: InputStream, out: File, size: Long, progress: (Int) -> Unit): String {
        val md = MessageDigest.getInstance("SHA-256")
        val buf = ByteArray(64 * 1024)
        var left = size
        var done = 0L
        FileOutputStream(out).use { fos ->
            while (left > 0) {
                val n = ins.read(buf, 0, min(buf.size.toLong(), left).toInt())
                if (n <= 0) throw IllegalStateException("上传连接提前关闭（已收 $done / $size 字节）")
                fos.write(buf, 0, n)
                md.update(buf, 0, n)
                left -= n
                done += n
                progress(((done * 100) / max(1L, size)).toInt())
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    // ---------------------------------------------------------------------
    // 主设备：创建 / 重新打开会话
    // ---------------------------------------------------------------------
    private fun bindServer(port: Int): ServerSocket {
        var lastErr: Throwable? = null
        val candidates = if (port > 0) listOf(port, 0) else listOf(0)
        for (p in candidates) {
            try {
                return ServerSocket().apply {
                    reuseAddress = true
                    bind(InetSocketAddress(p), 16)
                }
            } catch (t: Throwable) {
                lastErr = t
            }
        }
        throw IllegalStateException("无法创建多机协同会话端口：${lastErr?.message ?: "端口被占用"}")
    }

    private fun startAcceptLoop(s: SyncSess) {
        server?.let { try { it.close() } catch (_: Throwable) { } }
        val ss = bindServer(s.port)
        server = ss
        masterPort = ss.localPort
        s.port = masterPort
        masterIp = localIp()
        acceptThread = Thread({
            while (!ss.isClosed) {
                try {
                    val sock = ss.accept()
                    sock.tcpNoDelay = true
                    Thread({ handleMasterConn(s, sock) }, "chenglu-sync-conn").start()
                } catch (_: Throwable) {
                    if (ss.isClosed) break
                }
            }
        }, "chenglu-sync-accept").apply { isDaemon = true; start() }
    }

    fun host(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        ensure(ctx)
        synchronized(lock) {
            leaveInternal(keepChildPrefs = true)
            val name = args["name"]?.toString()?.trim().orEmpty().ifEmpty { "多机会话 ${nowStr().substring(5, 16)}" }
            val code = (100000 + (Math.random() * 900000).toInt()).toString()
            val s = SyncSess(UUID.randomUUID().toString().substring(0, 8), name, code, 47831, System.currentTimeMillis())
            s.tracks.add(SyncTrack("master", Build.MODEL, Build.MODEL, isMaster = true, autoUpload = true, status = "idle"))
            session = s
            role = "master"
            startAcceptLoop(s)
            saveSession(s)
            return mapOf(
                "ok" to true, "role" to "master", "sessionId" to s.id, "name" to s.name,
                "code" to s.code, "ip" to masterIp, "port" to s.port,
            )
        }
    }

    fun openSession(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        ensure(ctx)
        synchronized(lock) {
            val id = args["sessionId"]?.toString() ?: throw IllegalStateException("缺少会话 ID")
            val loaded = loadSession(ctx, id) ?: throw IllegalStateException("找不到该多机会话记录")
            leaveInternal(keepChildPrefs = true)
            loaded.tracks.forEach { t ->
                if (!t.isMaster) t.status = if (t.status == "uploaded") "uploaded" else "pending"
            }
            session = loaded
            role = "master"
            startAcceptLoop(loaded)
            saveSession(loaded)
            return mapOf(
                "ok" to true, "role" to "master", "sessionId" to loaded.id, "name" to loaded.name,
                "code" to loaded.code, "ip" to masterIp, "port" to loaded.port,
            )
        }
    }

    private fun handleMasterConn(s: SyncSess, sock: Socket) {
        var conn: ClientConn? = null
        try {
            val ins = sock.getInputStream()
            sock.soTimeout = 0
            while (true) {
                val line = readLineBytes(ins) ?: break
                val msg = try { JSONObject(line) } catch (_: Throwable) { continue }
                when (msg.optString("type")) {
                    "hello" -> {
                        val code = msg.optString("code")
                        if (code != s.code) {
                            sendJson(sock.getOutputStream(), JSONObject().apply { put("type", "error"); put("error", "会话码不正确") })
                            break
                        }
                        val requested = msg.optString("deviceId")
                        val existing = if (requested.isNotBlank()) trackOf(s, requested) else null
                        val devId = existing?.deviceId ?: ("dev_" + UUID.randomUUID().toString().substring(0, 6))
                        val t = existing ?: SyncTrack(devId, msg.optString("name", "子设备"), msg.optString("model", "")).also { s.tracks.add(it) }
                        t.name = msg.optString("name", t.name).ifBlank { t.name }
                        t.model = msg.optString("model", t.model)
                        t.autoUpload = msg.optBoolean("autoUpload", true)
                        val already = msg.optBoolean("alreadyUploaded", false)
                        val hasLocal = msg.optString("localTrackName", "").isNotBlank()
                        t.localTrackName = msg.optString("localTrackName", "")
                        if (hasLocal) t.status = if (already && t.status == "uploaded") "uploaded" else "pending"
                        if (msg.optLong("localTrackSize", 0L) > 0) t.size = msg.optLong("localTrackSize", 0L)
                        conn = ClientConn(sock, devId, t.name, t.model).also {
                            it.autoUpload = t.autoUpload
                            it.hasLocalTrack = hasLocal
                            it.localTrackName = t.localTrackName
                            it.uploadedForSession = already
                        }
                        clients[devId] = conn
                        sendJson(sock.getOutputStream(), JSONObject().apply {
                            put("type", "welcome"); put("sessionId", s.id); put("sessionName", s.name)
                            put("deviceId", devId); put("deviceName", t.name); put("code", s.code)
                        })
                        saveSession(s)
                    }
                    "status" -> {
                        val c = conn ?: continue
                        c.levelDb = msg.optDouble("levelDb", -120.0)
                        c.state = msg.optString("state", c.state)
                        c.elapsedMs = msg.optLong("elapsedMs", c.elapsedMs)
                        val t = trackOf(s, c.deviceId)
                        if (t != null && c.state == "recording" && t.status != "uploaded") t.status = "recording"
                    }
                    "upload_begin" -> {
                        val c = conn ?: continue
                        val size = msg.optLong("size", 0L)
                        val name = safeName(msg.optString("name", "track.wav"), "track.wav")
                        val t = trackOf(s, c.deviceId) ?: continue
                        t.status = "uploading"
                        saveSession(s)
                        val part = File(sessionTracksDir(ctx(), s.id), "${c.deviceId}_${name}.part")
                        val expectSha = msg.optString("sha256", "")
                        val gotSha = readFully(ins, part, size) { pct ->
                            // 进度保存在内存字段，poll 时读取
                            c.elapsedMs = pct.toLong()
                        }
                        if (expectSha.isNotBlank() && !gotSha.equals(expectSha, ignoreCase = true)) {
                            part.delete()
                            t.status = "rejected"
                            sendJson(sock.getOutputStream(), JSONObject().apply { put("type", "upload_result"); put("ok", false); put("error", "文件校验和不一致，请重新回传") })
                            saveSession(s)
                            continue
                        }
                        val finalFile = File(sessionTracksDir(ctx(), s.id), "${c.deviceId}_$name")
                        if (finalFile.exists()) finalFile.delete()
                        if (!part.renameTo(finalFile)) {
                            part.copyTo(finalFile, overwrite = true); part.delete()
                        }
                        t.path = finalFile.absolutePath
                        t.uploadedName = name
                        t.size = size
                        t.sha256 = gotSha
                        t.status = "uploaded"
                        t.uploadedForSession = true
                        analyzeAlignment(t)
                        c.hasLocalTrack = false
                        c.uploadedForSession = true
                        c.elapsedMs = 0
                        sendJson(sock.getOutputStream(), JSONObject().apply { put("type", "upload_result"); put("ok", true); put("name", name) })
                        saveSession(s)
                    }
                    "local_track" -> {
                        val c = conn ?: continue
                        c.hasLocalTrack = true
                        c.localTrackName = msg.optString("name", "")
                        c.elapsedMs = 0
                        val t = trackOf(s, c.deviceId)
                        if (t != null) {
                            t.localTrackName = c.localTrackName
                            t.size = msg.optLong("size", t.size)
                            if (t.path.isBlank()) t.status = "pending"
                            saveSession(s)
                            if (c.autoUpload && t.path.isBlank()) {
                                try {
                                    sendJson(sock.getOutputStream(), JSONObject().apply {
                                        put("type", "upload_request"); put("sessionId", s.id); put("sessionName", s.name)
                                    })
                                    t.status = "requested"
                                    saveSession(s)
                                } catch (_: Throwable) { }
                            }
                        }
                    }
                    "upload_reject" -> {
                        val c = conn ?: continue
                        val t = trackOf(s, c.deviceId)
                        if (t != null) {
                            t.status = if (t.path.isNotBlank()) "uploaded" else "rejected"
                            saveSession(s)
                        }
                    }
                    "bye" -> break
                }
            }
        } catch (_: Throwable) {
        } finally {
            try { sock.close() } catch (_: Throwable) { }
            conn?.let { c ->
                c.online = false
                if (clients[c.deviceId] === c) clients.remove(c.deviceId)
            }
        }
    }

    // ---------------------------------------------------------------------
    // 子设备：加入会话 / 接收指令
    // ---------------------------------------------------------------------
    fun join(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        ensure(ctx)
        synchronized(lock) {
            leaveInternal(keepChildPrefs = true)
            val ip = args["ip"]?.toString()?.trim().orEmpty()
            val port = ((args["port"] as? Number)?.toInt() ?: 47831).coerceIn(1, 65535)
            val code = args["code"]?.toString()?.trim().orEmpty()
            if (ip.isEmpty()) throw IllegalStateException("请填写主设备显示的热点/局域网 IP")
            if (code.length != 6 || code.toIntOrNull() == null) throw IllegalStateException("请填写主设备显示的 6 位会话码")
            val sock = Socket()
            try {
                sock.connect(InetSocketAddress(ip, port), 5000)
                sock.tcpNoDelay = true
            } catch (t: Throwable) {
                try { sock.close() } catch (_: Throwable) { }
                throw IllegalStateException("连接主设备失败：请确认两台手机在同一 Wi-Fi/热点、主设备已打开会话、IP 与端口正确（${t.message ?: "超时"}）")
            }
            val p = prefs()
            val devId = p.getString("deviceId", "") ?: ""
            val localPath = p.getString("trackPath", "") ?: ""
            val localName = p.getString("trackName", "") ?: ""
            val localSession = p.getString("sessionId", "") ?: ""
            val uploadedSession = p.getString("uploadedSession", "") ?: ""
            val useLocal = localPath.isNotBlank() && File(localPath).exists() && (localSession == "" || localSession == "" || true)
            val out = sock.getOutputStream()
            val ins = sock.getInputStream()
            childSocket = sock
            childOut = out
            childIn = ins
            childSessionCode = code
            childHostIp = ip
            childLastError = ""
            childPendingUploadRequest = null
            childLastUploadResult = null
            childConnected = false
            role = "child"
            sendJson(out, JSONObject().apply {
                put("type", "hello")
                put("code", code)
                put("name", Build.MODEL)
                put("model", Build.MODEL)
                put("autoUpload", args["autoUpload"] != false)
                if (devId.isNotBlank()) put("deviceId", devId)
                if (useLocal) {
                    put("localTrackName", localName)
                    put("localTrackSize", File(localPath).length())
                    put("alreadyUploaded", uploadedSession.isNotBlank() && uploadedSession == localSession)
                }
            })
            // 等待 welcome（读线程尚未启动，直接在当前线程读一行）
            sock.soTimeout = 6000
            val line = try { readLineBytes(ins) } catch (t: Throwable) { throw IllegalStateException("主设备没有响应：${t.message ?: "超时"}") }
            if (line == null) throw IllegalStateException("主设备拒绝了连接")
            val resp = try { JSONObject(line) } catch (_: Throwable) { throw IllegalStateException("主设备返回格式异常") }
            if (resp.optString("type") == "error") throw IllegalStateException(resp.optString("error", "无法加入会话"))
            if (resp.optString("type") != "welcome") throw IllegalStateException("主设备返回异常：${resp.optString("type")}")
            sock.soTimeout = 0
            childConnected = true
            childSessionId = resp.optString("sessionId", "")
            childDeviceId = resp.optString("deviceId", "")
            childAutoUpload = args["autoUpload"] != false
            p.edit().putString("deviceId", childDeviceId).apply()
            // 若是同一会话且本地已有录音，恢复本地轨迹；否则保留本地记录但不在本会话自动标为已传
            if (useLocal && localSession == childSessionId) {
                childLocalPath = localPath
                childLocalName = localName
                childLocalSize = File(localPath).length()
                childUploaded = uploadedSession == childSessionId
                childLastUploadedSession = uploadedSession
            } else {
                childLocalPath = ""
                childLocalName = ""
                childLocalSize = 0
                childUploaded = false
            }
            startChildReader(sock)
            return mapOf(
                "ok" to true, "role" to "child", "sessionId" to childSessionId, "deviceId" to childDeviceId,
                "name" to resp.optString("sessionName", ""), "code" to code, "ip" to ip, "port" to port,
                "connected" to true, "autoUpload" to childAutoUpload,
                "hasLocalTrack" to childLocalPath.isNotBlank(),
            )
        }
    }

    private fun startChildReader(sock: Socket) {
        childReader = Thread({
            val ins = sock.getInputStream()
            try {
                while (true) {
                    val line = readLineBytes(ins) ?: break
                    val msg = try { JSONObject(line) } catch (_: Throwable) { continue }
                    when (msg.optString("type")) {
                        "cmd" -> {
                            val a = msg.optString("action")
                            synchronized(childCommands) { childCommands.addLast(a) }
                        }
                        "set_auto_upload" -> childAutoUpload = msg.optBoolean("value", childAutoUpload)
                        "upload_request" -> childPendingUploadRequest = msg.toString()
                        "upload_result" -> childLastUploadResult = msg.toString()
                        "bye", "error" -> {
                            childLastError = msg.optString("error", "")
                            break
                        }
                    }
                }
            } catch (_: Throwable) {
            } finally {
                childConnected = false
            }
        }, "chenglu-sync-child-reader").apply { isDaemon = true; start() }
    }

    // ---------------------------------------------------------------------
    // 通用：退出 / 状态轮询 / 指令
    // ---------------------------------------------------------------------
    private fun leaveInternal(keepChildPrefs: Boolean) {
        try { server?.close() } catch (_: Throwable) { }
        server = null
        acceptThread = null
        for (c in clients.values) {
            try { sendJson(c.out, JSONObject().apply { put("type", "bye") }) } catch (_: Throwable) { }
            try { c.socket.close() } catch (_: Throwable) { }
        }
        clients.clear()
        try { childOut?.let { o -> sendJson(o, JSONObject().apply { put("type", "bye") }) } } catch (_: Throwable) { }
        try { childSocket?.close() } catch (_: Throwable) { }
        childSocket = null; childOut = null; childIn = null; childReader = null
        childConnected = false
        synchronized(childCommands) { childCommands.clear() }
        role = ""
        session = null
    }

    fun leave(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        ensure(ctx)
        synchronized(lock) { leaveInternal(keepChildPrefs = true) }
        return mapOf("ok" to true)
    }

    fun command(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        ensure(ctx)
        val s = session ?: throw IllegalStateException("当前不是主设备会话")
        val action = args["action"]?.toString() ?: throw IllegalStateException("缺少指令")
        s.state = when (action) {
            "start" -> "recording"
            "stop" -> "stopped"
            "prepare" -> "ready"
            else -> s.state
        }
        if (action == "start") {
            s.calibrationMs = 0
            s.tracks.forEach { t -> if (!t.isMaster && t.status != "uploaded") t.status = "recording" }
        } else if (action == "stop") {
            s.tracks.forEach { t -> if (!t.isMaster && t.status == "recording") t.status = if (t.path.isNotBlank()) "uploaded" else "pending" }
        }
        saveSession(s)
        var sent = 0
        for (c in clients.values) {
            try {
                sendJson(c.out, JSONObject().apply { put("type", "cmd"); put("action", action) })
                sent++
            } catch (_: Throwable) { }
        }
        return mapOf("ok" to true, "sent" to sent, "state" to s.state)
    }

    fun setAutoUpload(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        ensure(ctx)
        val s = session ?: throw IllegalStateException("当前不是主设备会话")
        val id = args["deviceId"]?.toString() ?: throw IllegalStateException("缺少设备 ID")
        val value = args["value"] == true
        val t = trackOf(s, id) ?: throw IllegalStateException("设备不存在")
        t.autoUpload = value
        clients[id]?.let { c ->
            c.autoUpload = value
            try { sendJson(c.out, JSONObject().apply { put("type", "set_auto_upload"); put("value", value) }) } catch (_: Throwable) { }
        }
        saveSession(s)
        return mapOf("ok" to true, "value" to value)
    }

    fun requestUpload(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        ensure(ctx)
        val s = session ?: throw IllegalStateException("当前不是主设备会话")
        val id = args["deviceId"]?.toString() ?: throw IllegalStateException("缺少设备 ID")
        val t = trackOf(s, id) ?: throw IllegalStateException("设备不存在")
        val c = clients[id] ?: throw IllegalStateException("设备当前未连接：请让子设备打开声镜并加入本会话后再申请回传")
        if (!c.online) throw IllegalStateException("设备已离线")
        try {
            sendJson(c.out, JSONObject().apply { put("type", "upload_request"); put("sessionId", s.id); put("sessionName", s.name) })
        } catch (e: Throwable) {
            throw IllegalStateException("发送回传申请失败：${e.message}")
        }
        t.status = "requested"
        saveSession(s)
        return mapOf("ok" to true)
    }

    fun poll(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        ensure(ctx)
        if (role == "master") {
            val s = session ?: return mapOf("ok" to true, "role" to "master", "connected" to false, "devices" to emptyList<Any?>())
            val out = ArrayList<Map<String, Any?>>()
            for (t in s.tracks) {
                val c = clients[t.deviceId]
                val online = t.isMaster || c?.online == true
                val pct = if (t.isMaster) 0 else (c?.elapsedMs?.toInt() ?: 0)
                val uploadProgress = if (t.status == "uploading") pct else 100
                val hasLocal = if (t.isMaster) t.path.isNotBlank() else (c?.hasLocalTrack ?: t.localTrackName.isNotBlank())
                out.add(mapOf(
                    "deviceId" to t.deviceId, "name" to t.name, "model" to t.model, "isMaster" to t.isMaster,
                    "online" to online, "autoUpload" to t.autoUpload, "status" to t.status,
                    "levelDb" to (c?.levelDb ?: -120.0), "elapsedMs" to (c?.elapsedMs ?: 0L),
                    "state" to (c?.state ?: if (t.isMaster) s.state else "idle"),
                    "uploadedName" to t.uploadedName, "path" to t.path, "localTrackName" to (c?.localTrackName ?: t.localTrackName),
                    "hasLocalTrack" to hasLocal, "size" to t.size, "sha256" to t.sha256,
                    "uploadProgress" to uploadProgress,
                    "offsetMs" to if (t.offsetMs.isNaN()) null else t.offsetMs,
                    "confidence" to t.confidence,
                    "manualOffsetMs" to if (t.manualOffsetMs.isNaN()) null else t.manualOffsetMs,
                    "aligned" to (t.alignedPath.isNotBlank() || t.path.isNotBlank()),
                ))
            }
            return mapOf(
                "ok" to true, "role" to "master", "sessionId" to s.id, "sessionName" to s.name,
                "code" to s.code, "ip" to masterIp, "port" to s.port, "state" to s.state,
                "calibrationMs" to s.calibrationMs, "devices" to out,
                "connectedCount" to clients.values.count { it.online },
            )
        }
        if (role == "child") {
            val cmds = synchronized(childCommands) {
                val l = childCommands.toList(); childCommands.clear(); l
            }
            val req = childPendingUploadRequest
            return mapOf(
                "ok" to true, "role" to "child", "connected" to childConnected,
                "sessionId" to childSessionId, "deviceId" to childDeviceId, "code" to childSessionCode,
                "ip" to childHostIp, "commands" to cmds,
                "uploadRequest" to (if (req == null) null else try { jsonMap(JSONObject(req)) } catch (_: Throwable) { null }),
                "uploadResult" to (childLastUploadResult?.let { try { jsonMap(JSONObject(it)) } catch (_: Throwable) { null } }),
                "autoUpload" to childAutoUpload,
                "hasLocalTrack" to childLocalPath.isNotBlank(),
                "localTrackName" to childLocalName,
                "localTrackPath" to childLocalPath,
                "uploaded" to childUploaded,
                "uploading" to childUploading,
                "uploadProgress" to childUploadProgress,
                "error" to childLastError,
                "lastUploadMessage" to (childLastUploadResult?.let { try { JSONObject(it).optString("error", "") } catch (_: Throwable) { "" } } ?: ""),
            )
        }
        return mapOf("ok" to true, "role" to "", "connected" to false)
    }

    private fun jsonMap(o: JSONObject): Map<String, Any?> {
        val m = LinkedHashMap<String, Any?>()
        val it = o.keys()
        while (it.hasNext()) {
            val k = it.next()
            m[k] = when (val v = o.opt(k)) {
                is JSONObject -> jsonMap(v)
                is JSONArray -> List(v.length()) { i -> v.opt(i) }
                JSONObject.NULL -> null
                else -> v
            }
        }
        return m
    }

    fun status(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        ensure(ctx)
        val level = (args["levelDb"] as? Number)?.toDouble() ?: -120.0
        val st = args["state"]?.toString() ?: "idle"
        val elapsed = (args["elapsedMs"] as? Number)?.toLong() ?: 0L
        if (role == "child") {
            val out = childOut ?: return mapOf("ok" to false, "error" to "未连接")
            if (!childConnected) return mapOf("ok" to false, "error" to "已离线")
            try {
                sendJson(out, JSONObject().apply {
                    put("type", "status"); put("levelDb", level); put("state", st); put("elapsedMs", elapsed)
                })
                return mapOf("ok" to true)
            } catch (e: Throwable) {
                childConnected = false
                return mapOf("ok" to false, "error" to e.message)
            }
        } else if (role == "master") {
            val s = session ?: return mapOf("ok" to false)
            val m = trackOf(s, "master")
            if (m != null) {
                // 主设备自己电平不通过 conn；仅更新状态供 UI 读取
                m.status = when (st) {
                    "recording" -> if (m.path.isNotBlank()) m.status else "recording"
                    else -> m.status
                }
            }
            return mapOf("ok" to true)
        }
        return mapOf("ok" to false, "error" to "未加入会话")
    }

    // ---------------------------------------------------------------------
    // 本地轨注册 / 回传 / 回应申请 / 回传结果
    // ---------------------------------------------------------------------
    fun registerLocalTrack(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        ensure(ctx)
        var path = args["path"]?.toString()?.trim().orEmpty()
        if (path.isEmpty()) {
            val sid = args["sessionId"]?.toString()?.trim().orEmpty()
            val fn = args["fileName"]?.toString()?.trim().orEmpty()
            if (sid.isNotEmpty() && fn.isNotEmpty() && Regex("^[A-Za-z0-9_\\-]+$").matches(sid)) {
                val cand = File(File(ctx().filesDir, "sessions"), "$sid/${File(fn).name}")
                if (cand.exists()) path = cand.absolutePath
            }
        }
        val name = safeName(args["name"]?.toString()?.orEmpty().orEmpty().ifEmpty { File(path).name }, "track.wav")
        val dur = (args["durationMs"] as? Number)?.toLong() ?: 0L
        if (role == "master") {
            val s = session ?: throw IllegalStateException("当前不是主设备会话")
            val m = trackOf(s, "master") ?: SyncTrack("master", Build.MODEL, Build.MODEL, isMaster = true).also { s.tracks.add(it) }
            if (path.isNotEmpty() && File(path).exists()) {
                m.path = path
                m.uploadedName = name
                m.size = File(path).length()
                m.status = "uploaded"
                m.localTrackName = ""
                m.durationMs = dur
                analyzeAlignment(m)
                saveSession(s)
                return mapOf("ok" to true, "offsetMs" to if (m.offsetMs.isNaN()) null else m.offsetMs, "confidence" to m.confidence)
            }
            return mapOf("ok" to false, "error" to "主设备本地录音文件不存在")
        }
        if (path.isEmpty() || !File(path).exists()) return mapOf("ok" to false, "error" to "本地录音文件不存在")
        childLocalPath = path
        childLocalName = name
        childLocalSize = File(path).length()
        childUploaded = false
        val p = prefs()
        p.edit()
            .putString("trackPath", path)
            .putString("trackName", name)
            .putString("sessionId", childSessionId)
            .putString("uploadedSession", "")
            .putString("deviceId", childDeviceId)
            .apply()
        // 通知主设备本机已有本地占位录音
        if (childConnected) {
            try {
                childOut?.let { o ->
                    sendJson(o, JSONObject().apply {
                        put("type", "local_track"); put("name", name); put("size", File(path).length())
                    })
                }
            } catch (_: Throwable) { }
        }
        return mapOf("ok" to true, "role" to "child", "localTrackName" to name)
    }

    fun uploadLocal(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        ensure(ctx)
        val path = childLocalPath.ifEmpty { prefs().getString("trackPath", "") ?: "" }
        val name = childLocalName.ifEmpty { prefs().getString("trackName", "") ?: "track.wav" }
        if (path.isEmpty() || !File(path).exists()) return mapOf("ok" to false, "error" to "本机没有可回传的录音文件")
        if (role != "child") return mapOf("ok" to false, "error" to "只有子设备可以回传")
        if (!childConnected) return mapOf("ok" to false, "error" to "与主设备断开连接，稍后重连后再上传")
        if (childUploading) return mapOf("ok" to false, "error" to "正在上传中")
        startChildUpload(File(path), name)
        return mapOf("ok" to true, "started" to true)
    }

    fun respondUpload(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        ensure(ctx)
        if (role != "child") return mapOf("ok" to false, "error" to "当前不是子设备")
        val accept = args["accept"] == true
        val req = childPendingUploadRequest
        childPendingUploadRequest = null
        val out = childOut
        if (out == null || !childConnected) return mapOf("ok" to false, "error" to "与主设备断开连接")
        if (!accept) {
            try { sendJson(out, JSONObject().apply { put("type", "upload_reject"); put("reason", "user_rejected") }) } catch (_: Throwable) { }
            return mapOf("ok" to true, "accepted" to false)
        }
        val path = childLocalPath.ifEmpty { prefs().getString("trackPath", "") ?: "" }
        val name = childLocalName.ifEmpty { prefs().getString("trackName", "") ?: "track.wav" }
        if (path.isEmpty() || !File(path).exists()) {
            try { sendJson(out, JSONObject().apply { put("type", "upload_reject"); put("reason", "no_local_file") }) } catch (_: Throwable) { }
            return mapOf("ok" to false, "error" to "本机录音文件已不存在，无法回传")
        }
        if (childUploading) return mapOf("ok" to false, "error" to "正在上传中")
        startChildUpload(File(path), name)
        return mapOf("ok" to true, "started" to true, "requestId" to req)
    }

    private fun startChildUpload(file: File, rawName: String) {
        val name = safeName(rawName, "track.wav")
        childUploading = true
        childUploadProgress = 0
        childLastError = ""
        Thread({
            var ok = false
            var err = ""
            try {
                val out = childOut ?: throw IllegalStateException("未连接")
                val bytes = file.readBytes()
                val sha = sha256(bytes)
                sendJson(out, JSONObject().apply {
                    put("type", "upload_begin"); put("name", name); put("size", bytes.size.toLong()); put("sha256", sha)
                })
                var off = 0
                val chunk = 64 * 1024
                while (off < bytes.size) {
                    val n = min(chunk, bytes.size - off)
                    synchronized(out) {
                        out.write(bytes, off, n)
                        out.flush()
                    }
                    off += n
                    childUploadProgress = ((off * 100L) / max(1, bytes.size)).toInt()
                }
                ok = true
                childUploaded = true
                childLastUploadedSession = childSessionId
                prefs().edit().putString("uploadedSession", childSessionId).apply()
            } catch (t: Throwable) {
                err = t.message ?: "上传失败"
                childLastError = err
            } finally {
                childUploading = false
            }
            // 结果由主设备通过 upload_result 返回；本地也记录一份，便于无响应时提示
            if (!ok) {
                childLastUploadResult = JSONObject().apply { put("type", "upload_result"); put("ok", false); put("error", err) }.toString()
            }
        }, "chenglu-sync-upload").start()
    }

    fun setOffset(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        ensure(ctx)
        val s = session ?: throw IllegalStateException("当前不是主设备会话")
        val id = args["deviceId"]?.toString() ?: throw IllegalStateException("缺少设备 ID")
        val t = trackOf(s, id) ?: throw IllegalStateException("设备不存在")
        val ms = args["offsetMs"]
        t.manualOffsetMs = if (ms is Number) ms.toDouble() else Double.NaN
        t.alignedPath = ""
        saveSession(s)
        return mapOf("ok" to true, "manualOffsetMs" to if (t.manualOffsetMs.isNaN()) null else t.manualOffsetMs)
    }

    // ---------------------------------------------------------------------
    // 校准音与对齐
    // ---------------------------------------------------------------------
    fun playCalibrationTone(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        ensure(ctx)
        val sr = 48000
        val n = sr / 10 // 100 ms
        val buf = ShortArray(n)
        for (i in 0 until n) {
            val env = min(1.0, min(i / 240.0, (n - i) / 240.0)).coerceAtLeast(0.0)
            buf[i] = (sin(2.0 * Math.PI * 1000.0 * i / sr) * 0.85 * env * 32767).toInt().toShort()
        }
        try {
            val track = AudioTrack.Builder()
                .setAudioAttributes(android.media.AudioAttributes.Builder()
                    .setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                    .setContentType(android.media.AudioAttributes.CONTENT_TYPE_MUSIC).build())
                .setAudioFormat(AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(sr)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                .setBufferSizeInBytes(buf.size * 2)
                .setTransferMode(AudioTrack.MODE_STATIC)
                .build()
            track.write(buf, 0, buf.size)
            track.play()
            Thread.sleep(220)
            try { track.stop(); track.release() } catch (_: Throwable) { }
            if (role == "master") {
                session?.let { s ->
                    s.calibrationMs = SystemClock.elapsedRealtime()
                    saveSession(s)
                }
            }
            return mapOf("ok" to true, "toneMs" to 100)
        } catch (t: Throwable) {
            return mapOf("ok" to false, "error" to "校准音播放失败：${t.message}")
        }
    }

    private fun analyzeAlignment(t: SyncTrack) {
        if (t.path.isBlank()) return
        try {
            val r = SyncAlign.detectCalibration(File(t.path))
            if (r != null) {
                t.offsetMs = r.first
                t.confidence = r.second
                t.alignedPath = ""
            } else {
                t.offsetMs = Double.NaN
                t.confidence = 0.0
            }
        } catch (_: Throwable) {
            t.offsetMs = Double.NaN
            t.confidence = 0.0
        }
    }

    // ---------------------------------------------------------------------
    // 一键创建多轨工程 / 会话列表
    // ---------------------------------------------------------------------
    fun buildMulti(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        ensure(ctx)
        val s = session ?: throw IllegalStateException("当前不是主设备会话")
        val uploaded = s.tracks.filter { it.path.isNotBlank() && File(it.path).exists() }
        val missing = s.tracks.filter { it.path.isBlank() || !File(it.path).exists() }.map { it.name }
        if (uploaded.isEmpty()) throw IllegalStateException("还没有可用的已回传轨道，无法创建多轨工程")
        // 目标对齐偏移：优先人工偏移；否则以各轨校准音起点的最大值作为统一起点（保留 500ms 缓冲）
        val offsets = uploaded.map { t ->
            if (!t.manualOffsetMs.isNaN()) t.manualOffsetMs else if (!t.offsetMs.isNaN()) t.offsetMs else 0.0
        }
        val maxOff = offsets.maxOrNull() ?: 0.0
        val files = ArrayList<Map<String, Any?>>()
        val outDir = File(sessionTracksDir(ctx, s.id), "aligned").apply { mkdirs() }
        for ((i, t) in uploaded.withIndex()) {
            val off = offsets[i]
            val trim = max(0.0, maxOff - off - 500.0)
            val dst = File(outDir, "aligned_${t.deviceId}.wav")
            val ok = try { SyncAlign.writeTrimmedWav(File(t.path), dst, trim) } catch (_: Throwable) { false }
            val use = if (ok) dst.absolutePath else t.path
            if (ok) t.alignedPath = dst.absolutePath
            files.add(mapOf("path" to use, "name" to (t.name.ifBlank { "设备" } + " · " + t.uploadedName)))
        }
        saveSession(s)
        val info = StudioEngine.handle(ctx, "studioCreateMulti", mapOf("files" to files, "name" to s.name))
        val warnings = ArrayList<String>()
        if (missing.isNotEmpty()) warnings.add("以下设备的轨尚未回传，未加入本次工程：${missing.joinToString("、")}")
        val lowConf = uploaded.filter { it.manualOffsetMs.isNaN() && (it.offsetMs.isNaN() || it.confidence < 0.35) }.map { it.name }
        if (lowConf.isNotEmpty()) warnings.add("以下轨道未检出/未稳定检出校准音，已回退网络时间近似对齐，可在列表手动输入偏移毫秒后重新创建：${lowConf.joinToString("、")}")
        return mapOf("ok" to true, "project" to info, "warnings" to warnings, "missing" to missing, "maxOffsetMs" to maxOff)
    }

    fun listSessions(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        ensure(ctx)
        val dir = sessionsDir(ctx)
        val rows = ArrayList<Map<String, Any?>>()
        val files = dir.listFiles { f -> f.isFile && f.name.endsWith(".json") }?.sortedByDescending { it.lastModified() } ?: emptyList()
        for (f in files) {
            try {
                val o = JSONObject(f.readText(Charsets.UTF_8))
                val id = o.optString("id")
                val tracks = o.optJSONArray("tracks") ?: JSONArray()
                val devs = ArrayList<Map<String, Any?>>()
                var uploadedCnt = 0
                var totalSub = 0
                for (i in 0 until tracks.length()) {
                    val t = tracks.optJSONObject(i) ?: continue
                    val isMaster = t.optBoolean("isMaster", false)
                    if (!isMaster) totalSub++
                    val hasPath = t.optString("path", "").isNotBlank()
                    if (hasPath) uploadedCnt++
                    devs.add(mapOf(
                        "deviceId" to t.optString("deviceId"), "name" to t.optString("name"),
                        "isMaster" to isMaster, "status" to t.optString("status"),
                        "hasTrack" to hasPath, "uploadedName" to t.optString("uploadedName", ""),
                        "uploadedForSession" to t.optBoolean("uploadedForSession", false),
                    ))
                }
                rows.add(mapOf(
                    "sessionId" to id, "name" to o.optString("name"), "code" to o.optString("code"),
                    "port" to o.optInt("port", 47831), "createdAt" to o.optLong("createdAt"),
                    "state" to o.optString("state"), "trackCount" to uploadedCnt,
                    "missingCount" to (tracks.length() - uploadedCnt), "devices" to devs,
                    "isOpen" to (session?.id == id && role == "master"),
                ))
            } catch (_: Throwable) { }
        }
        return mapOf("ok" to true, "sessions" to rows, "role" to role, "currentSessionId" to (session?.id ?: ""))
    }
}

/**
 * 校准音（1 kHz，约 100 ms）检测与 WAV 对齐裁剪。
 * 仅支持 PCM16/24/32/float WAV；非 WAV 或无校准音时返回 null（调用方回退为手动/网络近似）。
 */
object SyncAlign {
    private class WavInfo(val rate: Int, val channels: Int, val bits: Int, val format: Int, val dataOffset: Int, val dataBytes: Int)

    private fun parseWav(f: File): WavInfo? {
        if (!f.exists() || f.length() < 44) return null
        val raf = java.io.RandomAccessFile(f, "r")
        try {
            val head = ByteArray(12)
            raf.readFully(head)
            if (String(head, 0, 4, Charsets.US_ASCII) != "RIFF" || String(head, 8, 4, Charsets.US_ASCII) != "WAVE") return null
            var fmt = 1; var ch = 1; var rate = 48000; var bits = 16
            var dataOff = -1; var dataLen = 0
            val total = raf.length()
            var pos = 12L
            val b4 = ByteArray(4)
            while (pos + 8 <= total) {
                raf.seek(pos)
                raf.readFully(b4)
                val id = String(b4, Charsets.US_ASCII)
                raf.readFully(b4)
                val size = ByteBuffer.wrap(b4).order(ByteOrder.LITTLE_ENDIAN).int.toLong() and 0xffffffffL
                val body = pos + 8
                if (id == "fmt ") {
                    val fmtBytes = ByteArray(min(size, 40L).toInt())
                    raf.readFully(fmtBytes)
                    val bb = ByteBuffer.wrap(fmtBytes).order(ByteOrder.LITTLE_ENDIAN)
                    fmt = bb.short.toInt() and 0xffff
                    ch = bb.short.toInt() and 0xffff
                    rate = bb.int
                    bb.int // byte rate
                    bb.short // block align
                    bits = bb.short.toInt() and 0xffff
                    if (fmt == 0xFFFE && fmtBytes.size >= 26) {
                        // WAVE_FORMAT_EXTENSIBLE：子格式 GUID 前 2 字节为实际格式
                        fmt = bb.short.toInt() and 0xffff
                    }
                } else if (id == "data") {
                    dataOff = body.toInt(); dataLen = min(size, total - body).toInt(); break
                }
                pos = body + size + (size and 1L)
            }
            if (dataOff < 0 || dataLen <= 0 || ch !in 1..8) return null
            if (fmt != 1 && fmt != 3) return null
            if (fmt == 1 && bits !in listOf(16, 24, 32)) return null
            if (fmt == 3 && bits != 32) return null
            return WavInfo(rate, ch, bits, fmt, dataOff, dataLen)
        } catch (_: Throwable) {
            return null
        } finally {
            try { raf.close() } catch (_: Throwable) { }
        }
    }

    private fun readMonoM16(f: File, info: WavInfo, maxFrames: Int): FloatArray {
        val bps = info.bits / 8
        val frameBytes = bps * info.channels
        val frames = min(maxFrames, info.dataBytes / frameBytes)
        val out = FloatArray(frames)
        java.io.RandomAccessFile(f, "r").use { raf ->
            raf.seek(info.dataOffset.toLong())
            val buf = ByteArray(min(info.dataBytes, frames * frameBytes))
            raf.readFully(buf)
            val bb = ByteBuffer.wrap(buf).order(ByteOrder.LITTLE_ENDIAN)
            for (i in 0 until frames) {
                var sum = 0f
                for (c in 0 until info.channels) {
                    val v = when {
                        info.format == 3 -> bb.getFloat()
                        info.bits == 16 -> bb.getShort() / 32768f
                        info.bits == 24 -> {
                            val b0 = bb.get().toInt() and 0xff
                            val b1 = bb.get().toInt() and 0xff
                            val b2 = bb.get().toInt()
                            val v24 = (b2 shl 16) or (b1 shl 8) or b0
                            (v24 / 8388608f)
                        }
                        else -> (bb.getInt() / 2147483648f)
                    }
                    sum += v
                }
                out[i] = sum / info.channels
            }
        }
        return out
    }

    /** 返回 (校准音起点毫秒, 置信度)，无校准音返回 null。 */
    fun detectCalibration(f: File): Pair<Double, Double>? {
        val info = parseWav(f) ?: return null
        val sr = info.rate
        val maxSec = 40
        val samples = readMonoM16(f, info, sr * maxSec)
        if (samples.size < sr / 5) return null
        val win = max(64, (sr * 0.02).toInt())
        val hop = max(32, (sr * 0.005).toInt())
        var prevRatio = 0.0
        var bestIdx = -1
        var bestScore = 0.0
        var i = 0
        val w = 2.0 * Math.PI * 1000.0 / sr
        val coeff = 2.0 * cos(w)
        while (i + win <= samples.size) {
            var s0 = 0.0; var s1 = 0.0; var s2 = 0.0
            var energy = 0.0
            for (j in 0 until win) {
                val x = samples[i + j].toDouble()
                s0 = x + coeff * s1 - s2
                s2 = s1; s1 = s0
                energy += x * x
            }
            val power = s1 * s1 + s2 * s2 - coeff * s1 * s2
            val rms = sqrt(energy / win)
            val ratio = if (energy > 1e-9) (power / win) / (energy / win + 1e-12) else 0.0
            // Goertzel 幅度平方约等于 (N/2)^2 * A^2/4，这里用功率/总能量近似纯度
            val purity = (power * 2.0 / (win * energy + 1e-9)).coerceIn(0.0, 1.0)
            if (rms > 0.01 && purity > 0.55 && purity - prevRatio > 0.25 && purity > bestScore) {
                bestScore = purity
                bestIdx = i
            }
            prevRatio = prevRatio * 0.8 + purity * 0.2
            i += hop
        }
        if (bestIdx < 0) return null
        val onset = max(0, bestIdx - (sr * 0.002).toInt())
        return Pair(onset * 1000.0 / sr, bestScore)
    }

    /** 把 WAV 从 trimMs 起裁剪（保留末尾），生成 16-bit WAV 到 dst；失败返回 false。 */
    fun writeTrimmedWav(src: File, dst: File, trimMs: Double): Boolean {
        val info = parseWav(src) ?: return false
        val bps = info.bits / 8
        val frameBytes = bps * info.channels
        val totalFrames = info.dataBytes / frameBytes
        val skip = if (trimMs <= 0.5) 0 else min(totalFrames - 1, (trimMs * info.rate / 1000.0).toInt())
        val frames = totalFrames - skip
        if (frames <= 0) return false
        dst.parentFile?.mkdirs()
        val dataBytes = frames * info.channels * 2
        java.io.RandomAccessFile(src, "r").use { raf ->
            raf.seek(info.dataOffset.toLong() + skip.toLong() * frameBytes)
            FileOutputStream(dst).use { fos ->
                val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
                header.put("RIFF".toByteArray(Charsets.US_ASCII))
                header.putInt(36 + dataBytes)
                header.put("WAVE".toByteArray(Charsets.US_ASCII))
                header.put("fmt ".toByteArray(Charsets.US_ASCII))
                header.putInt(16); header.putShort(1); header.putShort(info.channels.toShort())
                header.putInt(info.rate); header.putInt(info.rate * info.channels * 2)
                header.putShort((info.channels * 2).toShort()); header.putShort(16)
                header.put("data".toByteArray(Charsets.US_ASCII)); header.putInt(dataBytes)
                fos.write(header.array())
                val frameBuf = ByteArray(frameBytes * 2048)
                var leftFrames = frames.toLong()
                while (leftFrames > 0) {
                    val nFrames = min(2048L, leftFrames).toInt()
                    val need = nFrames * frameBytes
                    var got = 0
                    while (got < need) {
                        val r = raf.read(frameBuf, got, need - got)
                        if (r <= 0) break
                        got += r
                    }
                    if (got <= 0) break
                    val actual = got / frameBytes
                    val out = ByteArray(actual * info.channels * 2)
                    val bb = ByteBuffer.wrap(frameBuf, 0, got).order(ByteOrder.LITTLE_ENDIAN)
                    var o = 0
                    for (fr in 0 until actual) {
                        for (c in 0 until info.channels) {
                            val s = when {
                                info.format == 3 -> (bb.getFloat().coerceIn(-1f, 1f) * 32767f).toInt().toShort()
                                info.bits == 16 -> bb.getShort()
                                info.bits == 24 -> {
                                    val b0 = bb.get().toInt() and 0xff
                                    val b1 = bb.get().toInt() and 0xff
                                    val b2 = bb.get().toInt()
                                    val v24 = (b2 shl 16) or (b1 shl 8) or b0
                                    (v24 shr 8).coerceIn(-32768, 32767).toShort()
                                }
                                else -> (bb.getInt() / 65536).coerceIn(-32768, 32767).toShort()
                            }
                            out[o++] = (s.toInt() and 0xff).toByte()
                            out[o++] = ((s.toInt() shr 8) and 0xff).toByte()
                        }
                    }
                    fos.write(out, 0, o)
                    leftFrames -= actual
                }
            }
        }
        return dst.exists() && dst.length() > 44
    }
}
