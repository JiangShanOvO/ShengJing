package com.chenglu.recorder

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import java.util.Locale

/**
 * Microphone foreground service. Keeps capture alive when the screen is off or the
 * user switches apps, and mirrors the live state in an ongoing notification.
 */
class RecorderService : Service() {
    private var listener: ((Map<String, Any?>) -> Unit)? = null
    private var lastNotifyAt = 0L
    private var lastTitle = ""
    private var lastText = ""
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onCreate() {
        super.onCreate()
        RecorderEngine.init(applicationContext)
        createChannel()
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "chenglu:recording").apply {
                setReferenceCounted(false)
                acquire(6 * 60 * 60 * 1000L)
            }
        } catch (_: Throwable) { }
        val l: (Map<String, Any?>) -> Unit = { event -> handleEvent(event) }
        listener = l
        RecorderEngine.addListener(l)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            RecorderEngine.stopRecording { _ -> }
            return START_NOT_STICKY
        }
        // Android 14+ requires a running foreground service of type mediaProjection
        // BEFORE MediaProjectionManager.getMediaProjection() is called. This action is
        // dispatched from Activity.onActivityResult with the granted consent token.
        if (intent?.action == ACTION_SCREEN_CONSENT) {
            val code = intent.getIntExtra(EXTRA_RESULT_CODE, 0)
            val data = intent.getParcelableExtra<Intent>(EXTRA_RESULT_DATA)
            val n = buildNotification("屏幕音频已授权", "返回声镜，选择「屏幕声」后开始录音")
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
            } else {
                startForeground(NOTIF_ID, n)
            }
            val ok = try {
                ScreenAudioCapture.onConsentResult(applicationContext, code, data)
            } catch (_: Throwable) {
                false
            }
            ScreenAudioCapture.deliverConsent(ok)
            if (!ok) {
                stopForegroundCompat()
                stopSelf()
            }
            return START_NOT_STICKY
        }
        val screen = intent?.getBooleanExtra(EXTRA_SCREEN_CAPTURE, false) == true
        val n = buildNotification("声镜正在准备录音", "正在打开输入设备…")
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or (if (screen) ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION else 0))
        } else {
            startForeground(NOTIF_ID, n)
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        listener?.let { RecorderEngine.removeListener(it) }
        listener = null
        try { if (wakeLock?.isHeld == true) wakeLock?.release() } catch (_: Throwable) { }
        wakeLock = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun handleEvent(event: Map<String, Any?>) {
        when (event["type"]) {
            "tick" -> {
                val now = SystemClock.elapsedRealtime()
                if (now - lastNotifyAt < 900) return
                lastNotifyAt = now
                val state = event["state"] as? String ?: "recording"
                val elapsed = (event["elapsedMs"] as? Number)?.toLong() ?: 0L
                val tracks = (event["tracks"] as? List<*>)?.size ?: 0
                val title = when (state) {
                    RecorderEngine.STATE_PAUSED -> "录音已暂停 · $tracks 轨"
                    RecorderEngine.STATE_STOPPING -> "正在保存分轨…"
                    else -> "正在录音 · $tracks 轨"
                }
                val text = when (state) {
                    RecorderEngine.STATE_PAUSED -> "${fmt(elapsed)} · 点击通知回到声镜"
                    RecorderEngine.STATE_STOPPING -> "正在编码并保存分轨…"
                    else -> "${fmt(elapsed)} · 每轨独立保存 · 应用不处理原声"
                }
                push(title, text)
            }
            "state" -> {
                val st = event["state"] as? String ?: return
                if (st == RecorderEngine.STATE_IDLE) {
                    stopForegroundCompat()
                    stopSelf()
                } else {
                    val title = when (st) {
                        RecorderEngine.STATE_PAUSED -> "录音已暂停"
                        RecorderEngine.STATE_STOPPING -> "正在保存分轨…"
                        RecorderEngine.STATE_PREPARING -> "声镜正在准备录音"
                        RecorderEngine.STATE_RESUMING -> "正在恢复录音…"
                        else -> "声镜正在录音"
                    }
                    push(title, event["error"] as? String ?: "点击返回声镜")
                }
            }
        }
    }

    private fun push(title: String, text: String) {
        if (title == lastTitle && text == lastText) return
        lastTitle = title
        lastText = text
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        try { nm.notify(NOTIF_ID, buildNotification(title, text)) } catch (_: Throwable) { }
    }

    private fun stopForegroundCompat() {
        try {
            if (Build.VERSION.SDK_INT >= 24) stopForeground(STOP_FOREGROUND_REMOVE)
            else @Suppress("DEPRECATION") stopForeground(true)
        } catch (_: Throwable) { }
    }

    private fun fmt(ms: Long): String {
        val total = ms / 1000
        val h = total / 3600
        val m = (total % 3600) / 60
        val s = total % 60
        return if (h > 0) String.format(Locale.US, "%d:%02d:%02d", h, m, s) else String.format(Locale.US, "%02d:%02d", m, s)
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= 26) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (nm.getNotificationChannel(CHANNEL_ID) == null) {
                val ch = NotificationChannel(CHANNEL_ID, "录音状态", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "显示正在进行的多轨录音与时长"
                    setShowBadge(false)
                    enableVibration(false)
                    setSound(null, null)
                }
                nm.createNotificationChannel(ch)
            }
        }
    }

    private fun buildNotification(title: String, text: String): Notification {
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        val launch = packageManager.getLaunchIntentForPackage(packageName)?.apply {
            addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        val contentPi = if (launch != null) PendingIntent.getActivity(this, 100, launch, flags) else null
        val stopIntent = Intent(this, RecorderService::class.java).setAction(ACTION_STOP)
        val stopPi = PendingIntent.getService(this, 101, stopIntent, flags)

        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL_ID)
        else @Suppress("DEPRECATION") Notification.Builder(this)

        builder.setSmallIcon(R.drawable.ic_stat_mic)
            .setContentTitle(title)
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setShowWhen(false)
            .addAction(Notification.Action.Builder(
                android.graphics.drawable.Icon.createWithResource(this, R.drawable.ic_stat_stop),
                "停止并保存", stopPi).build())
        if (contentPi != null) builder.setContentIntent(contentPi)
        return builder.build()
    }

    companion object {
        const val CHANNEL_ID = "chenglu_recording"
        const val NOTIF_ID = 4581
        const val ACTION_STOP = "com.chenglu.recorder.action.STOP"
        const val ACTION_SCREEN_CONSENT = "com.chenglu.recorder.action.SCREEN_CONSENT"
        const val EXTRA_SCREEN_CAPTURE = "screen_capture"
        const val EXTRA_RESULT_CODE = "result_code"
        const val EXTRA_RESULT_DATA = "result_data"

        fun start(ctx: Context, includeScreenCapture: Boolean = false) {
            val i = Intent(ctx, RecorderService::class.java)
            i.putExtra(EXTRA_SCREEN_CAPTURE, includeScreenCapture)
            if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i) else ctx.startService(i)
        }

        fun startScreenConsent(ctx: Context, resultCode: Int, data: Intent) {
            val i = Intent(ctx, RecorderService::class.java).setAction(ACTION_SCREEN_CONSENT)
            i.putExtra(EXTRA_RESULT_CODE, resultCode)
            i.putExtra(EXTRA_RESULT_DATA, data)
            if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i) else ctx.startService(i)
        }

        fun stop(ctx: Context) {
            try { ctx.stopService(Intent(ctx, RecorderService::class.java)) } catch (_: Throwable) { }
        }
    }
}