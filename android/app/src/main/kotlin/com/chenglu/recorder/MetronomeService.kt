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

/**
 * 节拍器前台服务：让节拍器在应用退到后台 / 锁屏后继续走拍。
 * 声音由 [MetronomeEngine] 的 AudioTrack 线程产生；本服务只负责前台通知与 WakeLock。
 */
class MetronomeService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onCreate() {
        super.onCreate()
        createChannel()
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "chenglu:metronome").apply {
                setReferenceCounted(false)
                acquire(6 * 60 * 60 * 1000L)
            }
        } catch (_: Throwable) { }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            MetronomeEngine.stopLoop()
            stopForegroundCompat()
            stopSelf()
            return START_NOT_STICKY
        }
        val n = buildNotification(this)
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        } else {
            startForeground(NOTIF_ID, n)
        }
        MetronomeEngine.startLoop()
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        MetronomeEngine.stopLoop()
        try { if (wakeLock?.isHeld == true) wakeLock?.release() } catch (_: Throwable) { }
        wakeLock = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun stopForegroundCompat() {
        try {
            if (Build.VERSION.SDK_INT >= 24) stopForeground(STOP_FOREGROUND_REMOVE)
            else @Suppress("DEPRECATION") stopForeground(true)
        } catch (_: Throwable) { }
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= 26) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (nm.getNotificationChannel(CHANNEL_ID) == null) {
                val ch = NotificationChannel(CHANNEL_ID, "节拍器", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "节拍器在后台播放时的状态与停止按钮"
                    setShowBadge(false)
                    enableVibration(false)
                    setSound(null, null)
                }
                nm.createNotificationChannel(ch)
            }
        }
    }

    private fun buildNotification(ctx: Context): Notification {
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        val launch = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)?.apply {
            addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        val contentPi = if (launch != null) PendingIntent.getActivity(ctx, 200, launch, flags) else null
        val stopIntent = Intent(ctx, MetronomeService::class.java).setAction(ACTION_STOP)
        val stopPi = PendingIntent.getService(ctx, 201, stopIntent, flags)
        val text = "${MetronomeEngine.bpm.toInt()} BPM · ${MetronomeEngine.beatsPerBar}/4 拍 · 后台播放中"
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, CHANNEL_ID)
        else @Suppress("DEPRECATION") Notification.Builder(ctx)

        builder.setSmallIcon(R.drawable.ic_stat_mic)
            .setContentTitle("声镜节拍器")
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setShowWhen(false)
            .addAction(
                Notification.Action.Builder(
                    android.graphics.drawable.Icon.createWithResource(ctx, R.drawable.ic_stat_stop),
                    "停止", stopPi
                ).build()
            )
        if (contentPi != null) builder.setContentIntent(contentPi)
        return builder.build()
    }

    companion object {
        const val CHANNEL_ID = "chenglu_metronome"
        const val NOTIF_ID = 4592
        const val ACTION_STOP = "com.chenglu.recorder.action.METRO_STOP"

        fun start(ctx: Context) {
            val i = Intent(ctx, MetronomeService::class.java)
            if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i) else ctx.startService(i)
        }

        fun stop(ctx: Context) {
            try { ctx.stopService(Intent(ctx, MetronomeService::class.java)) } catch (_: Throwable) { }
        }

        /** BPM / 拍号变更后刷新通知文本。 */
        fun refreshNotification(ctx: Context) {
            if (!MetronomeEngine.running) return
            try {
                val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                    (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
                val launch = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)?.apply {
                    addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                }
                val contentPi = if (launch != null) PendingIntent.getActivity(ctx, 200, launch, flags) else null
                val stopIntent = Intent(ctx, MetronomeService::class.java).setAction(ACTION_STOP)
                val stopPi = PendingIntent.getService(ctx, 201, stopIntent, flags)
                val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, CHANNEL_ID)
                else @Suppress("DEPRECATION") Notification.Builder(ctx)
                val text = "${MetronomeEngine.bpm.toInt()} BPM · ${MetronomeEngine.beatsPerBar}/4 拍 · 后台播放中"
                builder.setSmallIcon(R.drawable.ic_stat_mic)
                    .setContentTitle("声镜节拍器")
                    .setContentText(text)
                    .setOngoing(true)
                    .setOnlyAlertOnce(true)
                    .setCategory(Notification.CATEGORY_SERVICE)
                    .setShowWhen(false)
                    .addAction(
                        Notification.Action.Builder(
                            android.graphics.drawable.Icon.createWithResource(ctx, R.drawable.ic_stat_stop),
                            "停止", stopPi
                        ).build()
                    )
                if (contentPi != null) builder.setContentIntent(contentPi)
                nm.notify(NOTIF_ID, builder.build())
            } catch (_: Throwable) { }
        }
    }
}