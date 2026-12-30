package com.chenglu.recorder

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.Looper

/**
 * Optional "record screen audio" source. Uses the platform MediaProjection +
 * AudioPlaybackCapture API to capture internal media/game playback as one
 * standalone stereo 48 kHz / 16-bit track. Protected audio (DRM) stays silent by
 * platform policy; microphone capture is unaffected.
 */
object ScreenAudioCapture {
    const val REQUEST_CODE = 9301
    const val CAPTURE_RATE = 48000
    const val CAPTURE_CHANNELS = 2

    private var manager: MediaProjectionManager? = null
    private var projection: MediaProjection? = null
    private var projectionCallback: MediaProjection.Callback? = null
    /** Invoked on the main thread with the outcome of the most recent consent result. */
    private var consentListener: ((Boolean) -> Unit)? = null
    @Volatile
    var lastError: String? = null
        private set

    fun supported(): Boolean = Build.VERSION.SDK_INT >= 29

    fun setConsentListener(listener: ((Boolean) -> Unit)?) {
        consentListener = listener
    }

    fun deliverConsent(ok: Boolean) {
        val l = consentListener
        consentListener = null
        try { l?.invoke(ok) } catch (_: Throwable) { }
    }

    fun hasProjection(): Boolean = projection != null

    fun createIntent(activity: Activity): Intent? {
        if (!supported()) return null
        return try {
            val mgr = activity.getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
            manager = mgr
            mgr.createScreenCaptureIntent()
        } catch (_: Throwable) {
            null
        }
    }

    /**
     * Called on the main thread AFTER a foreground service of type mediaProjection has
     * been started. Android 14+ (API 34+) requires that order: calling getMediaProjection()
     * before the FGS is running throws a SecurityException, which previously surfaced as
     * "未授予屏幕音频录制权限".
     */
    fun onConsentResult(context: Context, resultCode: Int, data: Intent?): Boolean {
        if (!supported()) return false
        if (resultCode != Activity.RESULT_OK || data == null) {
            lastError = "用户取消了屏幕录制授权"
            return false
        }
        release()
        lastError = null
        return try {
            val mgr = manager ?: (context.getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager).also { manager = it }
            val mp = mgr.getMediaProjection(resultCode, data)
            if (mp == null) {
                false
            } else {
                val cb = object : MediaProjection.Callback() {
                    override fun onStop() {
                        // System revoked the projection (user tapped Stop casting or FGS stopped).
                        if (projection === mp) {
                            projection = null
                            projectionCallback = null
                        }
                    }
                }
                // Register before any createRecord()/virtual display use, as required on API 34+.
                mp.registerCallback(cb, Handler(Looper.getMainLooper()))
                projectionCallback = cb
                projection = mp
                true
            }
        } catch (t: Throwable) {
            lastError = "获取屏幕内录授权失败：${t.javaClass.simpleName}${t.message?.let { " · $it" } ?: ""}"
            false
        }
    }

    fun createRecord(): AudioRecord {
        if (!supported()) throw IllegalStateException("屏幕音频内录需要 Android 10 及以上系统")
        val mp = projection ?: throw IllegalStateException("尚未获得屏幕音频录制授权，请重新打开「屏幕音频」开关并在系统弹窗中允许")
        val config = AudioPlaybackCaptureConfiguration.Builder(mp)
            .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
            .addMatchingUsage(AudioAttributes.USAGE_GAME)
            .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
            .build()
        val format = AudioFormat.Builder()
            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
            .setSampleRate(CAPTURE_RATE)
            .setChannelMask(AudioFormat.CHANNEL_IN_STEREO)
            .build()
        val minBuf = AudioRecord.getMinBufferSize(CAPTURE_RATE, AudioFormat.CHANNEL_IN_STEREO, AudioFormat.ENCODING_PCM_16BIT)
            .coerceAtLeast(CAPTURE_RATE * 2 * 2 / 5)
        val rec = AudioRecord.Builder()
            .setAudioFormat(format)
            .setBufferSizeInBytes(minBuf * 2)
            .setAudioPlaybackCaptureConfig(config)
            .build()
        if (rec.state != AudioRecord.STATE_INITIALIZED) {
            try { rec.release() } catch (_: Throwable) { }
            throw IllegalStateException("屏幕音频采集通道初始化失败（系统可能限制内录）")
        }
        return rec
    }

    fun release() {
        val mp = projection
        projection = null
        val cb = projectionCallback
        projectionCallback = null
        try { if (cb != null) mp?.unregisterCallback(cb) } catch (_: Throwable) { }
        try { mp?.stop() } catch (_: Throwable) { }
    }

    fun reset() {
        release()
    }
}
