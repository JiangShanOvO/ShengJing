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
import android.os.Handler
import android.os.IBinder
import android.os.Looper

/**
 * 音源分离后台前台服务：把正在跑的 HTDemucs 推理提升为前台服务，应用退到后台 / 锁屏后
 * 仍继续分离（配合 [StemJobs] 的工作线程），并在通知栏显示分块进度与取消按钮；
 * 完成后发一条普通通知提示回来查看。推理本身不依赖本服务存活，服务只负责保活与通知。
 */
class StemGenService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private var tick: Runnable? = null

    override fun onCreate() {
        super.onCreate()
        createChannels()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_CANCEL) {
            StemJobs.activeStatus()?.let { st ->
                val id = st["jobId"] as? String ?: ""
                if (id.isNotEmpty()) StemJobs.cancel(id)
            }
            return START_NOT_STICKY
        }
        val n = buildOngoing(this)
        try {
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(NOTIF_ID, n)
            }
        } catch (_: Throwable) {
            try { startForeground(NOTIF_ID, n) } catch (_: Throwable) { }
        }
        startTicker()
        return START_STICKY
    }

    private fun startTicker() {
        tick?.let { handler.removeCallbacks(it) }
        val r = object : Runnable {
            override fun run() {
                val st = StemJobs.activeStatus()
                val state = st?.get("state") as? String
                if (st == null || (state != "running" && state != "queued")) {
                    finish(st)
                    return
                }
                try {
                    val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    nm.notify(NOTIF_ID, buildOngoing(this@StemGenService))
                } catch (_: Throwable) { }
                handler.postDelayed(this, 600)
            }
        }
        tick = r
        handler.postDelayed(r, 600)
    }

    private fun finish(st: Map<String, Any?>?) {
        val state = st?.get("state") as? String
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (state == "done") {
                nm.notify(NOTIF_ID_DONE, buildDone(this))
            }
            nm.cancel(NOTIF_ID)
        } catch (_: Throwable) { }
        try { stopForeground(STOP_FOREGROUND_REMOVE) } catch (_: Throwable) { }
        stopSelf()
    }

    override fun onDestroy() {
        tick?.let { handler.removeCallbacks(it) }
        tick = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun createChannels() {
        if (Build.VERSION.SDK_INT >= 26) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (nm.getNotificationChannel(CHANNEL_ONGOING) == null) {
                val ch = NotificationChannel(CHANNEL_ONGOING, "音源分离", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "音源分离进行中的进度与取消按钮"
                    setShowBadge(false)
                    enableVibration(false)
                    setSound(null, null)
                }
                nm.createNotificationChannel(ch)
            }
            if (nm.getNotificationChannel(CHANNEL_DONE) == null) {
                val ch = NotificationChannel(CHANNEL_DONE, "音源分离完成", NotificationManager.IMPORTANCE_DEFAULT).apply {
                    description = "音源分离完成后提醒回来查看"
                    setShowBadge(true)
                }
                nm.createNotificationChannel(ch)
            }
        }
    }

    private fun launchIntent(ctx: Context): PendingIntent? {
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        val launch = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)?.apply {
            addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        return if (launch != null) PendingIntent.getActivity(ctx, 320, launch, flags) else null
    }

    private fun buildOngoing(ctx: Context): Notification {
        val st = StemJobs.activeStatus()
        val blocks = (st?.get("blocks") as? Number)?.toInt() ?: 0
        val total = (st?.get("totalBlocks") as? Number)?.toInt() ?: 0
        val pct = if (total > 0) ((blocks.toDouble() / total) * 100).toInt().coerceIn(0, 100) else 0
        val text = "已分离 $blocks/$total 片段 · 可切到其他页面或锁屏"
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, CHANNEL_ONGOING)
        else @Suppress("DEPRECATION") Notification.Builder(ctx)

        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        val cancelPi = PendingIntent.getService(
            ctx, 321, Intent(ctx, StemGenService::class.java).setAction(ACTION_CANCEL), flags
        )
        builder.setSmallIcon(R.drawable.ic_stat_mic)
            .setContentTitle("音源分离中")
            .setContentText(text)
            .setSubText(if (total > 0) "$pct%" else null)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setShowWhen(false)
            .setProgress(100, pct, blocks == 0)
            .addAction(
                Notification.Action.Builder(
                    android.graphics.drawable.Icon.createWithResource(ctx, R.drawable.ic_stat_stop),
                    "取消", cancelPi
                ).build()
            )
        launchIntent(ctx)?.let { builder.setContentIntent(it) }
        return builder.build()
    }

    private fun buildDone(ctx: Context): Notification {
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, CHANNEL_DONE)
        else @Suppress("DEPRECATION") Notification.Builder(ctx)
        builder.setSmallIcon(R.drawable.ic_stat_mic)
            .setContentTitle("音源分离完成")
            .setContentText("已分离出鼓 / 贝斯 / 其他 / 人声，点击回到声镜查看")
            .setAutoCancel(true)
            .setCategory(Notification.CATEGORY_MESSAGE)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
        launchIntent(ctx)?.let { builder.setContentIntent(it) }
        return builder.build()
    }

    companion object {
        const val CHANNEL_ONGOING = "chenglu_stem_sep"
        const val CHANNEL_DONE = "chenglu_stem_done"
        const val NOTIF_ID = 4831
        const val NOTIF_ID_DONE = 4832
        const val ACTION_CANCEL = "com.chenglu.recorder.action.STEM_SEP_CANCEL"

        fun start(ctx: Context) {
            try {
                val i = Intent(ctx, StemGenService::class.java)
                if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i) else ctx.startService(i)
            } catch (_: Throwable) { }
        }

        fun stop(ctx: Context) {
            try { ctx.stopService(Intent(ctx, StemGenService::class.java)) } catch (_: Throwable) { }
        }
    }
}
