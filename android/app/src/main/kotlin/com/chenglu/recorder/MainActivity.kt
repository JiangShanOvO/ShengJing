package com.chenglu.recorder

import android.Manifest
import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.database.Cursor
import android.media.MediaPlayer
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var eventSink: EventChannel.EventSink? = null
    private var composerPlayer: MediaPlayer? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingScreenResult: MethodChannel.Result? = null
    private var pendingPickerResult: MethodChannel.Result? = null
    private var pendingPickerKind: String = "audio"
    private val executor = Executors.newCachedThreadPool()

    companion object {
        private const val REQ_PICK_AUDIO = 9201
        private const val REQ_PICK_VIDEO = 9202
        private const val REQ_PICK_PROJECT = 9203
    }

    private val engineListener: (Map<String, Any?>) -> Unit = { event ->
        try { eventSink?.success(event) } catch (_: Throwable) { }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        try { ShareInbox.acceptIntent(applicationContext, intent) } catch (_: Throwable) { }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        try { ShareInbox.acceptIntent(applicationContext, intent) } catch (_: Throwable) { }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        RecorderEngine.init(applicationContext)
        RecorderEngine.addListener(engineListener)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "chenglu/events").setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }
                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            }
        )

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chenglu/recorder").setMethodCallHandler { call, result ->
            when (call.method) {
                "getPermissions" -> result.success(permissionSnapshot())
                "requestPermissions" -> requestRecordingPermissions(result)
                "openAppSettings" -> {
                    try {
                        val i = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
                        i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(i)
                        result.success(mapOf("ok" to true))
                    } catch (t: Throwable) {
                        result.success(mapOf("ok" to false, "error" to (t.message ?: "无法打开系统设置")))
                    }
                }
                "bootstrap" -> runAsync(result) { RecorderEngine.bootstrap() }
                "getDevices" -> runAsync(result) { RecorderEngine.listDevices() }
                "getSessions" -> runAsync(result) { RecorderEngine.getSessions() }
                "getSession" -> {
                    val id = call.argument<String>("id") ?: ""
                    runAsync(result) { RecorderEngine.getSession(id) }
                }
                "deleteSession" -> {
                    val id = call.argument<String>("id") ?: ""
                    runAsync(result) { RecorderEngine.deleteSession(id) }
                }
                "renameSession" -> {
                    val id = call.argument<String>("id") ?: ""
                    val title = call.argument<String>("title") ?: ""
                    runAsync(result) { RecorderEngine.renameSession(id, title) }
                }
                "playSession" -> {
                    val id = call.argument<String>("id") ?: ""
                    val rawIds = call.argument<List<*>>("trackIds")
                    val trackIds = rawIds?.mapNotNull { it as? String }
                    RecorderEngine.playSession(id, trackIds) { res ->
                        runOnUiThread { result.success(res) }
                    }
                }
                "pausePlayback" -> runAsync(result) { RecorderEngine.pausePlayback() }
                "resumePlayback" -> runAsync(result) { RecorderEngine.resumePlayback() }
                "seekPlayback" -> {
                    val position = (call.argument<Number>("positionMs") ?: 0).toLong()
                    runAsync(result) { RecorderEngine.seekPlayback(position) }
                }
                "stopPlayback" -> runAsync(result) { RecorderEngine.stopPlayback() }
                "getPlaybackState" -> runAsync(result) { RecorderEngine.getPlaybackState() }
                "startRecording" -> {
                    val args = call.arguments as? Map<String, Any?> ?: emptyMap()
                    RecorderEngine.startRecording(args) { res ->
                        runOnUiThread { result.success(res) }
                    }
                }
                "probeInputs" -> {
                    val args = call.arguments as? Map<String, Any?> ?: emptyMap()
                    runAsync(result) { RecorderEngine.probeInputs(args) }
                }
                "pauseRecording" -> {
                    RecorderEngine.pauseRecording { res ->
                        runOnUiThread { result.success(res) }
                    }
                }
                "resumeRecording" -> {
                    val ow = call.argument<Number>("overwriteMs")?.toLong()
                    RecorderEngine.resumeRecording(ow) { res ->
                        runOnUiThread { result.success(res) }
                    }
                }
                "setMonitor" -> {
                    val enabled = call.argument<Boolean>("enabled") == true
                    runAsync(result) { RecorderEngine.setMonitor(enabled) }
                }
                "exportSession" -> {
                    val args = call.arguments as? Map<String, Any?> ?: emptyMap()
                    runAsync(result) { RecorderEngine.exportSession(args) }
                }
                "requestScreenCapture" -> requestScreenCapture(result)
                "releaseScreenCapture" -> runAsync(result) {
                    ScreenAudioCapture.release()
                    if (!RecorderEngine.isBusy()) RecorderService.stop(applicationContext)
                    mapOf("ok" to true)
                }
                "screenCaptureStatus" -> result.success(mapOf(
                    "supported" to ScreenAudioCapture.supported(),
                    "hasProjection" to ScreenAudioCapture.hasProjection(),
                ))
                "stopRecording" -> {
                    RecorderEngine.stopRecording { res ->
                        runOnUiThread { result.success(res) }
                    }
                }
                "openDocumentPicker" -> {
                    val kind = call.argument<String>("kind") ?: "audio"
                    val multiple = call.argument<Boolean>("multiple") ?: true
                    openDocumentPicker(kind, multiple, result)
                }
                "analyzeAudio" -> {
                    val raw = call.argument<List<*>>("files") ?: emptyList<Any>()
                    val inputs = raw.mapNotNull { item ->
                        val m = item as? Map<*, *> ?: return@mapNotNull null
                        LabInput(
                            name = m["name"]?.toString() ?: "音频",
                            path = m["path"]?.toString() ?: "",
                            container = m["container"]?.toString() ?: "",
                            sampleRate = (m["sampleRate"] as? Number)?.toInt() ?: 0,
                            channels = (m["channels"] as? Number)?.toInt() ?: 0,
                            bitDepth = (m["bitDepth"] as? Number)?.toInt() ?: 0,
                            gender = m["gender"]?.toString() ?: "",
                        )
                    }
                    runAsync(result) {
                        val outs = AudioAnalyzer.analyze(applicationContext, inputs)
                        mapOf("ok" to true, "files" to outs)
                    }
                }
                "convertAudio" -> {
                    val args = call.arguments as? Map<String, Any?> ?: emptyMap()
                    runAsync(result) { AudioLab.convert(applicationContext, args) }
                }
                "exportAnalysisPdf" -> {
                    val json = call.argument<String>("json") ?: "{}"
                    val share = call.argument<Boolean>("share") ?: false
                    runAsync(result) { AnalysisPdf.export(applicationContext, json, share) }
                }
                "exportHealthPdf" -> {
                    val json = call.argument<String>("json") ?: "{}"
                    runAsync(result) { HealthPdf.export(applicationContext, json) }
                }
                "startEnvProbe" -> {
                    @Suppress("UNCHECKED_CAST")
                    val args = (call.arguments as? Map<String, Any?>) ?: emptyMap()
                    RecorderEngine.startEnvironmentProbe(args) { res ->
                        runOnUiThread { result.success(res) }
                    }
                }
                "stopEnvProbe" -> result.success(RecorderEngine.stopEnvironmentProbe())
                "syncHost", "syncJoin", "syncLeave", "syncPoll", "syncCommand", "syncStatus",
                "syncRegisterLocalTrack", "syncUploadLocal", "syncRespondUpload", "syncRequestUpload",
                "syncSetAutoUpload", "syncPlayTone", "syncListSessions", "syncOpenSession",
                "syncBuildMulti", "syncSetOffset" -> {
                    @Suppress("UNCHECKED_CAST")
                    val args = (call.arguments as? Map<String, Any?>) ?: emptyMap()
                    runAsync(result) {
                        when (call.method) {
                            "syncHost" -> SyncEngine.host(applicationContext, args)
                            "syncJoin" -> SyncEngine.join(applicationContext, args)
                            "syncLeave" -> SyncEngine.leave(applicationContext, args)
                            "syncPoll" -> SyncEngine.poll(applicationContext, args)
                            "syncCommand" -> SyncEngine.command(applicationContext, args)
                            "syncStatus" -> SyncEngine.status(applicationContext, args)
                            "syncRegisterLocalTrack" -> SyncEngine.registerLocalTrack(applicationContext, args)
                            "syncUploadLocal" -> SyncEngine.uploadLocal(applicationContext, args)
                            "syncRespondUpload" -> SyncEngine.respondUpload(applicationContext, args)
                            "syncRequestUpload" -> SyncEngine.requestUpload(applicationContext, args)
                            "syncSetAutoUpload" -> SyncEngine.setAutoUpload(applicationContext, args)
                            "syncPlayTone" -> SyncEngine.playCalibrationTone(applicationContext, args)
                            "syncListSessions" -> SyncEngine.listSessions(applicationContext, args)
                            "syncOpenSession" -> SyncEngine.openSession(applicationContext, args)
                            "syncBuildMulti" -> SyncEngine.buildMulti(applicationContext, args)
                            "syncSetOffset" -> SyncEngine.setOffset(applicationContext, args)
                            else -> mapOf("ok" to false, "error" to "未知同步操作")
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }

        // 应用设置持久化（主题色系 / 夜间模式等）
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chenglu/prefs").setMethodCallHandler { call, result ->
            try {
                val sp = getSharedPreferences("shengyu_settings", MODE_PRIVATE)
                when (call.method) {
                    "getPrefs" -> {
                        val out = HashMap<String, Any?>()
                        for ((k, v) in sp.all) out[k] = v
                        result.success(out)
                    }
                    "setPref" -> {
                        val key = call.argument<String>("key") ?: ""
                        val value = call.arguments as? Map<*, *>
                        if (key.isNotEmpty()) {
                            val v = value?.get("value")
                            when (v) {
                                null -> sp.edit().remove(key).apply()
                                is Boolean -> sp.edit().putBoolean(key, v).apply()
                                is Number -> sp.edit().putString(key, v.toString()).apply()
                                else -> sp.edit().putString(key, v.toString()).apply()
                            }
                        }
                        result.success(mapOf("ok" to true))
                    }
                    "setAppIcon" -> {
                        val id = (call.arguments as? Map<*, *>)?.get("id")?.toString() ?: "sky"
                        result.success(applyLauncherIcon(id))
                    }
                    else -> result.notImplemented()
                }
            } catch (t: Throwable) {
                result.success(mapOf("ok" to false, "error" to (t.message ?: "设置读写失败")))
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chenglu/studio").setMethodCallHandler { call, result ->
            val args = call.arguments as? Map<String, Any?> ?: emptyMap()
            if (call.method == "studioCloseProject") {
                val id = args["id"]?.toString() ?: ""
                runAsync(result) {
                    StudioEngine.closeProject(applicationContext, id)
                    mapOf("ok" to true)
                }
            } else if (call.method == "studioImportProject") {
                openProjectImportPicker(result)
            } else {
                runAsync(result) { StudioEngine.handle(applicationContext, call.method, args) }
            }
        }

        // 0.2.3：下载 / 导出历史与跨应用文件流转
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chenglu/export").setMethodCallHandler { call, result ->
            val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any?>()
            try {
                when (call.method) {
                    "exportsList" -> runAsync(result) { ExportStore.list(applicationContext) }
                    "exportsRename" -> runAsync(result) {
                        ExportStore.rename(applicationContext, args["id"]?.toString() ?: "", args["name"]?.toString() ?: "")
                    }
                    "exportsDelete" -> runAsync(result) {
                        ExportStore.delete(applicationContext, args["id"]?.toString() ?: "")
                    }
                    "exportsOpenExternal" -> runAsync(result) {
                        ExportStore.openExternal(applicationContext, args["id"]?.toString() ?: "", args["share"] == true)
                    }
                    "exportsPdfInfo" -> runAsync(result) {
                        ExportStore.pdfInfo(applicationContext, args["id"]?.toString() ?: "")
                    }
                    "exportsPdfPage" -> runAsync(result) {
                        ExportStore.renderPdfPage(
                            applicationContext,
                            args["id"]?.toString() ?: "",
                            (args["page"] as? Number)?.toInt() ?: 0,
                            (args["width"] as? Number)?.toInt() ?: 900,
                        )
                    }
                    "exportsReadBytes" -> runAsync(result) {
                        val bytes = ExportStore.readBytes(applicationContext, args["id"]?.toString() ?: "")
                        mapOf("ok" to (bytes != null), "bytes" to bytes)
                    }
                    "inboxList" -> result.success(ShareInbox.list(applicationContext))
                    "inboxAck" -> runAsync(result) {
                        val ids = (args["ids"] as? List<*>)?.mapNotNull { it as? String } ?: emptyList()
                        ShareInbox.ack(applicationContext, ids)
                        mapOf("ok" to true)
                    }
                    "inboxClear" -> runAsync(result) {
                        ShareInbox.clearAll(applicationContext)
                        mapOf("ok" to true)
                    }
                    "inboxOpenExternal" -> runAsync(result) {
                        ShareInbox.openExternal(applicationContext, call.argument<String>("id") ?: "", call.argument<Boolean>("share") == true)
                    }
                    "tasksLoad" -> result.success(mapOf("ok" to true, "json" to ExportStore.loadTasks(applicationContext)))
                    "tasksSave" -> runAsync(result) {
                        ExportStore.saveTasks(applicationContext, args["json"]?.toString() ?: "[]")
                        mapOf("ok" to true)
                    }
                    else -> result.notImplemented()
                }
            } catch (t: Throwable) {
                result.success(mapOf("ok" to false, "error" to (t.message ?: "操作失败")))
            }
        }

        // 调音器 / 和声检测：实时麦克风音高 + 色度分析
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chenglu/live").setMethodCallHandler { call, result ->
            val args = call.arguments as? Map<String, Any?> ?: emptyMap()
            when (call.method) {
                "liveStart" -> runAsync(result) { LiveAudio.start(applicationContext, args) }
                "liveRead" -> result.success(LiveAudio.read())
                "liveStop" -> runAsync(result) { LiveAudio.stop() }
                else -> result.notImplemented()
            }
        }

        // 实时扒谱：麦克风 / 屏幕内录 → 实时音高与音符切分
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chenglu/transcribe").setMethodCallHandler { call, result ->
            val args = call.arguments as? Map<String, Any?> ?: emptyMap()
            when (call.method) {
                "transcribeStart" -> runAsync(result) { LiveTranscribe.start(applicationContext, args) }
                "transcribeRead" -> result.success(LiveTranscribe.read(args))
                "transcribeStop" -> runAsync(result) { LiveTranscribe.stop() }
                else -> result.notImplemented()
            }
        }

        // 编曲模块：工程目录 + 预览播放（合成与导出由 Flutter/现有转换引擎完成）
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chenglu/composer").setMethodCallHandler { call, result ->
            when (call.method) {
                "composerRoot" -> {
                    val dir = File(applicationContext.filesDir, "composer")
                    dir.mkdirs()
                    result.success(mapOf("ok" to true, "dir" to dir.absolutePath))
                }
                "playFile" -> {
                    val path = call.argument<String>("path") ?: ""
                    try {
                        composerPlayer?.let { try { it.stop() } catch (_: Throwable) { }; try { it.release() } catch (_: Throwable) { } }
                        composerPlayer = null
                        val mp = MediaPlayer()
                        mp.setDataSource(path)
                        mp.prepare()
                        mp.start()
                        composerPlayer = mp
                        result.success(mapOf("ok" to true, "durationMs" to mp.duration))
                    } catch (t: Throwable) {
                        result.success(mapOf("ok" to false, "error" to (t.message ?: "无法播放预览")))
                    }
                }
                "stopFile" -> {
                    try {
                        composerPlayer?.let { try { it.stop() } catch (_: Throwable) { }; try { it.release() } catch (_: Throwable) { } }
                        composerPlayer = null
                        result.success(mapOf("ok" to true))
                    } catch (t: Throwable) {
                        result.success(mapOf("ok" to false, "error" to (t.message ?: "")))
                    }
                }
                "playerStatus" -> {
                    val mp = composerPlayer
                    val playing = try { mp?.isPlaying == true } catch (_: Throwable) { false }
                    val pos = try { mp?.currentPosition ?: 0 } catch (_: Throwable) { 0 }
                    val dur = try { mp?.duration ?: 0 } catch (_: Throwable) { 0 }
                    result.success(mapOf("ok" to true, "playing" to playing, "positionMs" to pos, "durationMs" to dur))
                }
                "saveFile" -> {
                    val path = call.argument<String>("path") ?: ""
                    val name = call.argument<String>("name") ?: "export.bin"
                    val mime = call.argument<String>("mime") ?: "application/octet-stream"
                    val rel = call.argument<String>("dir") ?: "声镜/导出"
                    try {
                        val src = java.io.File(path)
                        if (!src.exists()) throw IllegalStateException("文件不存在")
                        val saved = AudioLab.saveToDownloads(applicationContext, rel, name, mime, src)
                        val ws = call.argument<String>("workspace") ?: ""
                        if (ws.isNotBlank()) {
                            try {
                                ExportStore.register(applicationContext, rel, name, mime, saved.second, ws)
                            } catch (_: Throwable) { }
                        }
                        result.success(mapOf("ok" to true, "path" to saved.first))
                    } catch (t: Throwable) {
                        result.success(mapOf("ok" to false, "error" to (t.message ?: "保存失败")))
                    }
                }
                "readDocumentBytes" -> {
                    val uriStr = call.argument<String>("uri") ?: ""
                    try {
                        val bytes = if (uriStr.startsWith("content://")) {
                            applicationContext.contentResolver.openInputStream(android.net.Uri.parse(uriStr))
                                ?.use { it.readBytes() } ?: throw IllegalStateException("无法读取文件")
                        } else {
                            java.io.File(uriStr).readBytes()
                        }
                        result.success(bytes)
                    } catch (t: Throwable) {
                        result.error("read_failed", t.message ?: "无法读取文件", null)
                    }
                }
                "humModelGenerate" -> {
                    val inputIds = (call.argument<List<Int>>("inputIds") ?: emptyList()).toIntArray()
                    val maxNew = call.argument<Int>("maxNewTokens") ?: 512
                    val temperature = call.argument<Double>("temperature") ?: 0.85
                    val topK = call.argument<Int>("topK") ?: 50
                    val topP = call.argument<Double>("topP") ?: 0.95
                    val eosId = call.argument<Int>("eosId") ?: 2
                    val seed = call.argument<Int>("seed") ?: 42
                    val maxBars = call.argument<Int>("maxBars") ?: 0
                    runAsync(result) {
                        HumModel.generate(
                            applicationContext, inputIds, maxNew, temperature, topK, topP, eosId, seed, maxBars
                        )
                    }
                }
                // 哼作后台生成任务：启动后立即返回 jobId，页面离开/切后台仍继续，前端轮询进度
                "humJobStart" -> {
                    try {
                        result.success(HumJobs.start(applicationContext, call.arguments as? Map<String, Any?> ?: emptyMap()))
                    } catch (t: Throwable) {
                        result.success(mapOf("ok" to false, "error" to (t.message ?: "启动失败")))
                    }
                }
                "humJobStatus" -> {
                    val jobId = call.argument<String>("jobId") ?: ""
                    try {
                        result.success(if (jobId.isEmpty()) mapOf("ok" to false, "error" to "缺少 jobId") else HumJobs.status(jobId))
                    } catch (t: Throwable) {
                        result.success(mapOf("ok" to false, "error" to (t.message ?: "查询失败")))
                    }
                }
                "humJobActive" -> {
                    try { result.success(HumJobs.activeStatus() ?: mapOf("ok" to true, "state" to "idle")) }
                    catch (t: Throwable) { result.success(mapOf("ok" to false, "error" to (t.message ?: "查询失败"))) }
                }
                "humJobCancel" -> {
                    val jobId = call.argument<String>("jobId") ?: ""
                    try { result.success(HumJobs.cancel(jobId)) }
                    catch (t: Throwable) { result.success(mapOf("ok" to false, "error" to (t.message ?: "取消失败"))) }
                }
                "humJobDismiss" -> {
                    val jobId = call.argument<String>("jobId") ?: ""
                    try { result.success(HumJobs.dismiss(jobId)) }
                    catch (t: Throwable) { result.success(mapOf("ok" to false, "error" to (t.message ?: "清理失败"))) }
                }
                else -> result.notImplemented()
            }
        }

        // 音源分离（HTDemucs 4-stem ONNX）：选文件 → 后台分离 → 4 条 stem WAV
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chenglu/stem").setMethodCallHandler { call, result ->
            when (call.method) {
                "stemJobStart" -> {
                    try {
                        result.success(StemJobs.start(applicationContext, call.arguments as? Map<String, Any?> ?: emptyMap()))
                    } catch (t: Throwable) {
                        result.success(mapOf("ok" to false, "error" to (t.message ?: "启动失败")))
                    }
                }
                "stemJobStatus" -> {
                    val jobId = call.argument<String>("jobId") ?: ""
                    try {
                        result.success(if (jobId.isEmpty()) mapOf("ok" to false, "error" to "缺少 jobId") else StemJobs.status(jobId))
                    } catch (t: Throwable) {
                        result.success(mapOf("ok" to false, "error" to (t.message ?: "查询失败")))
                    }
                }
                "stemJobActive" -> {
                    try { result.success(StemJobs.activeStatus() ?: mapOf("ok" to true, "state" to "idle")) }
                    catch (t: Throwable) { result.success(mapOf("ok" to false, "error" to (t.message ?: "查询失败"))) }
                }
                "stemJobCancel" -> {
                    val jobId = call.argument<String>("jobId") ?: ""
                    try { result.success(StemJobs.cancel(jobId)) }
                    catch (t: Throwable) { result.success(mapOf("ok" to false, "error" to (t.message ?: "取消失败"))) }
                }
                "stemJobDismiss" -> {
                    val jobId = call.argument<String>("jobId") ?: ""
                    try { result.success(StemJobs.dismiss(jobId)) }
                    catch (t: Throwable) { result.success(mapOf("ok" to false, "error" to (t.message ?: "清理失败"))) }
                }
                "stemLastResult" -> {
                    try {
                        result.success(StemJobs.restoreLastResult(applicationContext) ?: mapOf("ok" to true, "state" to "idle"))
                    } catch (t: Throwable) {
                        result.success(mapOf("ok" to false, "error" to (t.message ?: "查询失败")))
                    }
                }
                else -> result.notImplemented()
            }
        }

        // 关于页：打开 GitHub 仓库 / 开源协议等外部链接
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chenglu/about").setMethodCallHandler { call, result ->
            when (call.method) {
                "openUrl" -> {
                    val url = call.argument<String>("url") ?: ""
                    if (url.isBlank()) {
                        result.success(mapOf("ok" to false, "error" to "链接为空"))
                        return@setMethodCallHandler
                    }
                    try {
                        val i = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                        i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(i)
                        result.success(mapOf("ok" to true))
                    } catch (t: Throwable) {
                        result.success(mapOf("ok" to false, "error" to (t.message ?: "无法打开链接")))
                    }
                }
                else -> result.notImplemented()
            }
        }

        // 关于页：手动检查更新（GitHub / Gitee 最新 Release）→ 下载（进度）→ 安装
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chenglu/update").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "status" -> result.success(UpdateManager.status(applicationContext))
                    "setSource" -> {
                        val source = call.argument<String>("source") ?: ""
                        result.success(UpdateManager.setSource(applicationContext, source))
                    }
                    "check" -> result.success(UpdateManager.check(applicationContext))
                    "download" -> result.success(UpdateManager.download(applicationContext))
                    "cancelDownload" -> result.success(UpdateManager.cancelDownload())
                    "install" -> result.success(UpdateManager.install(applicationContext))
                    else -> result.notImplemented()
                }
            } catch (t: Throwable) {
                result.success(mapOf("ok" to false, "error" to (t.message ?: "更新操作失败")))
            }
        }

        // 节拍器：声音由 MetronomeEngine 的 AudioTrack 线程产生，后台由 MetronomeService 维持
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chenglu/metronome").setMethodCallHandler { call, result ->
            val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any?>()
            try {
                when (call.method) {
                    "metronomeStatus" -> result.success(mapOf(
                        "ok" to true,
                        "running" to MetronomeEngine.running,
                        "beat" to MetronomeEngine.beatIndex,
                        "sub" to MetronomeEngine.subIndex,
                        "bpm" to MetronomeEngine.bpm,
                        "beatsPerBar" to MetronomeEngine.beatsPerBar,
                        "ticks" to MetronomeEngine.tickCount
                    ))
                    "metronomeStart" -> {
                        applyMetronomeArgs(args)
                        MetronomeService.start(applicationContext)
                        result.success(mapOf("ok" to true, "running" to true))
                    }
                    "metronomeUpdate" -> {
                        applyMetronomeArgs(args)
                        MetronomeService.refreshNotification(applicationContext)
                        result.success(mapOf("ok" to true))
                    }
                    "metronomeStop" -> {
                        MetronomeEngine.stopLoop()
                        MetronomeService.stop(applicationContext)
                        result.success(mapOf("ok" to true))
                    }
                    else -> result.notImplemented()
                }
            } catch (t: Throwable) {
                result.success(mapOf("ok" to false, "error" to (t.message ?: "节拍器操作失败")))
            }
        }

        // 录音台背景音（伴奏 / 参考音）：只监听播放，不写入任何录音分轨
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chenglu/guide").setMethodCallHandler { call, result ->
            val args = call.arguments as? Map<String, Any?> ?: emptyMap()
            try {
                when (call.method) {
                    "guideInfo", "guideStatus" -> result.success(GuidePlayer.status(applicationContext))
                    "guideImport" -> runAsync(result) { GuidePlayer.importUri(applicationContext, args) }
                    "guideLoad" -> runOnUiThread { result.success(GuidePlayer.load(applicationContext, args)) }
                    "guideStart" -> runOnUiThread { result.success(GuidePlayer.start(applicationContext, args)) }
                    "guidePause" -> runOnUiThread { result.success(GuidePlayer.pause()) }
                    "guideResume" -> runOnUiThread { result.success(GuidePlayer.resume()) }
                    "guideStop" -> runOnUiThread { result.success(GuidePlayer.stop()) }
                    "guideSetVolume" -> runOnUiThread { result.success(GuidePlayer.setVolume(applicationContext, args)) }
                    "guideSetLoop" -> runOnUiThread { result.success(GuidePlayer.setLoop(applicationContext, args)) }
                    "guideClear" -> runOnUiThread { result.success(GuidePlayer.clear(applicationContext)) }
                    else -> result.notImplemented()
                }
            } catch (t: Throwable) {
                result.success(mapOf("ok" to false, "error" to (t.message ?: "背景音操作失败")))
            }
        }
    }

    /** 切换桌面图标：通过启用目标 activity-alias 并停用其余入口实现，系统启动器会自动刷新。 */
    private fun applyLauncherIcon(id: String): Map<String, Any?> {
        val aliases = linkedMapOf(
            "sky" to ".LauncherSky",
            "ink" to ".LauncherInk",
            "amber" to ".LauncherAmber",
            "celadon" to ".LauncherCeladon",
        )
        val target = aliases[id] ?: aliases["sky"]!!
        try {
            val pm = packageManager
            val targetName = ComponentName(packageName, packageName + target)
            pm.setComponentEnabledSetting(targetName, PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP)
            for (alias in aliases.values) {
                if (alias == target) continue
                val cn = ComponentName(packageName, packageName + alias)
                pm.setComponentEnabledSetting(cn, PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP)
            }
            return mapOf("ok" to true, "icon" to id)
        } catch (t: Throwable) {
            return mapOf("ok" to false, "error" to (t.message ?: "切换桌面图标失败"))
        }
    }

    override fun onResume() {
        super.onResume()
        try { eventSink?.success(mapOf("type" to "resumed")) } catch (_: Throwable) { }
    }

    private fun requestScreenCapture(result: MethodChannel.Result) {
        if (!ScreenAudioCapture.supported()) {
            result.success(mapOf("ok" to false, "error" to "屏幕音频内录需要 Android 10 及以上系统"))
            return
        }
        if (pendingScreenResult != null) {
            result.success(mapOf("ok" to false, "error" to "屏幕录制授权弹窗正在进行，请稍候"))
            return
        }
        val intent = ScreenAudioCapture.createIntent(this)
        if (intent == null) {
            result.success(mapOf("ok" to false, "error" to "当前系统不支持屏幕音频内录"))
            return
        }
        pendingScreenResult = result
        try {
            startActivityForResult(intent, ScreenAudioCapture.REQUEST_CODE)
        } catch (t: Throwable) {
            pendingScreenResult = null
            result.success(mapOf("ok" to false, "error" to (t.message ?: "无法打开屏幕录制授权弹窗")))
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_PICK_AUDIO || requestCode == REQ_PICK_VIDEO) {
            handlePickerResult(resultCode, data)
            return
        }
        if (requestCode == REQ_PICK_PROJECT) {
            handleProjectImportResult(resultCode, data)
            return
        }
        if (requestCode != ScreenAudioCapture.REQUEST_CODE) return
        if (resultCode != RESULT_OK || data == null) {
            finishScreenConsent(false, "已取消屏幕音频授权")
            return
        }
        // Android 14+ needs a running mediaProjection foreground service before
        // getMediaProjection(); let RecorderService start it, then acquire the projection.
        ScreenAudioCapture.setConsentListener { ok -> runOnUiThread { finishScreenConsent(ok, null) } }
        try {
            RecorderService.startScreenConsent(applicationContext, resultCode, data)
        } catch (t: Throwable) {
            ScreenAudioCapture.setConsentListener(null)
            finishScreenConsent(false, "无法启动屏幕内录授权服务：${t.message ?: "未知错误"}")
        }
    }

    private fun finishScreenConsent(ok: Boolean, message: String?) {
        val r = pendingScreenResult
        pendingScreenResult = null
        if (r == null) return
        if (ok) {
            r.success(mapOf("ok" to true))
        } else {
            r.success(mapOf("ok" to false, "error" to (message ?: ScreenAudioCapture.lastError ?: "未授予屏幕音频录制权限（系统拒绝了内录授权或当前系统限制内录）")))
        }
    }

    private fun openProjectImportPicker(result: MethodChannel.Result) {
        if (pendingPickerResult != null) {
            result.success(mapOf("ok" to false, "error" to "系统文件选择器已打开，请先完成或取消当前选择"))
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        pendingPickerResult = result
        pendingPickerKind = "project"
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, REQ_PICK_PROJECT)
        } catch (t: Throwable) {
            pendingPickerResult = null
            result.success(mapOf("ok" to false, "error" to (t.message ?: "无法打开系统文件选择器")))
        }
    }

    private fun handleProjectImportResult(resultCode: Int, data: Intent?) {
        val result = pendingPickerResult ?: return
        pendingPickerResult = null
        val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
        if (uri == null) {
            result.success(mapOf("ok" to false, "cancelled" to true))
            return
        }
        executor.execute {
            val out = try {
                StudioEngine.importProject(applicationContext, mapOf("uri" to uri.toString()))
            } catch (t: Throwable) {
                mapOf("ok" to false, "error" to (t.message ?: "导入工程失败"))
            }
            runOnUiThread { result.success(out) }
        }
    }

    private fun applyMetronomeArgs(args: Map<*, *>) {
        (args["bpm"] as? Number)?.let { MetronomeEngine.bpm = it.toDouble().coerceIn(20.0, 300.0) }
        (args["beatsPerBar"] as? Number)?.let { MetronomeEngine.beatsPerBar = it.toInt().coerceIn(1, 12) }
        (args["subdivision"] as? Number)?.let { MetronomeEngine.subdivision = it.toInt().coerceIn(1, 4) }
        (args["accent"] as? Boolean)?.let { MetronomeEngine.accent = it }
        (args["volume"] as? Number)?.let { MetronomeEngine.volume = it.toDouble().coerceIn(0.0, 1.0) }
        (args["sound"] as? String)?.let { MetronomeEngine.sound = it }
    }

    private fun openDocumentPicker(kind: String, multiple: Boolean, result: MethodChannel.Result) {
        if (pendingPickerResult != null) {
            result.success(mapOf("ok" to false, "error" to "系统文件选择器已打开，请先完成或取消当前选择"))
            return
        }
        val isMidi = kind == "midi"
        val mime = when (kind) {
            "video" -> "video/*"
            "midi", "preset" -> "*/*"
            else -> "audio/*"
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mime
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                if (isMidi) arrayOf(
                    "audio/midi", "audio/x-midi", "application/x-midi",
                    "audio/mid", "application/octet-stream"
                ) else arrayOf(mime)
            )
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        pendingPickerResult = result
        pendingPickerKind = kind
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, if (kind == "video") REQ_PICK_VIDEO else REQ_PICK_AUDIO)
        } catch (t: Throwable) {
            pendingPickerResult = null
            result.success(mapOf("ok" to false, "error" to (t.message ?: "无法打开系统文件选择器")))
        }
    }

    private fun handlePickerResult(resultCode: Int, data: Intent?) {
        val result = pendingPickerResult ?: return
        pendingPickerResult = null
        if (resultCode != Activity.RESULT_OK || data == null) {
            result.success(mapOf("ok" to false, "cancelled" to true))
            return
        }
        val uris = ArrayList<Uri>()
        val clip = data.clipData
        if (clip != null) {
            for (i in 0 until clip.itemCount) {
                clip.getItemAt(i).uri?.let { uris.add(it) }
            }
        } else {
            data.data?.let { uris.add(it) }
        }
        if (uris.isEmpty()) {
            result.success(mapOf("ok" to false, "cancelled" to true))
            return
        }
        val kind = pendingPickerKind
        executor.execute {
            try {
                val resolver = contentResolver
                val files = ArrayList<Map<String, Any?>>()
                for (uri in uris) {
                    var display = uri.lastPathSegment ?: "音频文件"
                    var size = 0L
                    var cursor: Cursor? = null
                    try {
                        cursor = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)
                        if (cursor != null && cursor.moveToFirst()) {
                            val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                            val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                            if (nameIdx >= 0 && !cursor.isNull(nameIdx)) display = cursor.getString(nameIdx)
                            if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) size = cursor.getLong(sizeIdx)
                        }
                    } catch (_: Throwable) {
                    } finally {
                        try { cursor?.close() } catch (_: Throwable) { }
                    }
                    val mime = try { resolver.getType(uri) } catch (_: Throwable) { null } ?: ""
                    files.add(mapOf(
                        "name" to display,
                        "path" to uri.toString(),
                        "uri" to uri.toString(),
                        "size" to size,
                        "mime" to mime,
                        "kind" to if (mime.startsWith("video/") || kind == "video") "video" else "audio",
                        "container" to AudioLab.containerFromName(display),
                    ))
                }
                runOnUiThread {
                    result.success(mapOf("ok" to true, "files" to files))
                }
            } catch (t: Throwable) {
                runOnUiThread {
                    result.success(mapOf("ok" to false, "error" to (t.message ?: "读取文件信息失败")))
                }
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        RecorderEngine.removeListener(engineListener)
        eventSink = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        try { StudioEngine.stopPreview() } catch (_: Throwable) { }
        try { LiveAudio.stop() } catch (_: Throwable) { }
        try { GuidePlayer.releaseAll() } catch (_: Throwable) { }
        try { composerPlayer?.release() } catch (_: Throwable) { }
        composerPlayer = null
        executor.shutdownNow()
        super.onDestroy()
    }

    private fun runAsync(result: MethodChannel.Result, block: () -> Any?) {
        executor.execute {
            val out: Any? = try {
                block()
            } catch (t: Throwable) {
                mapOf("ok" to false, "error" to (t.message ?: "操作失败"))
            }
            runOnUiThread { result.success(out) }
        }
    }

    private fun missingPermissions(): List<String> {
        val wanted = mutableListOf(Manifest.permission.RECORD_AUDIO)
        if (Build.VERSION.SDK_INT < 29) {
            @Suppress("DEPRECATION")
            wanted.add(Manifest.permission.WRITE_EXTERNAL_STORAGE)
        }
        if (Build.VERSION.SDK_INT >= 31) wanted.add(Manifest.permission.BLUETOOTH_CONNECT)
        if (Build.VERSION.SDK_INT >= 33) wanted.add(Manifest.permission.POST_NOTIFICATIONS)
        return wanted.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
    }

    private fun permissionSnapshot(): Map<String, Any?> = mapOf(
        "microphone" to (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED),
        "bluetooth" to (Build.VERSION.SDK_INT < 31 || checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED),
        "notifications" to (Build.VERSION.SDK_INT < 33 || checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED),
        "sdk" to Build.VERSION.SDK_INT,
    )

    private fun requestRecordingPermissions(result: MethodChannel.Result) {
        val missing = missingPermissions()
        if (missing.isEmpty()) {
            result.success(permissionSnapshot())
            return
        }
        if (pendingPermissionResult != null) {
            result.success(mapOf("error" to "busy", "message" to "权限请求正在进行，请稍候"))
            return
        }
        pendingPermissionResult = result
        requestPermissions(missing.toTypedArray(), 9102)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 9102) {
            val r = pendingPermissionResult
            pendingPermissionResult = null
            r?.success(permissionSnapshot())
        }
    }
}