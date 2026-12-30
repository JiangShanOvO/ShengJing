package com.chenglu.recorder

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.net.Uri
import android.os.Build
import java.io.File

/**
 * 录音台背景音（伴奏 / 参考音）播放器。
 *
 * 约束：
 *  - 只走独立监听输出（MediaPlayer），不参与 RecordEngine/AudioPipeline 的写盘，也不会混入任何录音分轨；
 *  - 设置 ALLOW_CAPTURE_BY_NONE（Android 10+），即使开启「屏幕声」内录也无法把背景音抓进内录音轨；
 *  - 播放路径固定为应用私有目录 filesDir/guide/，避免系统选择器的临时 URI 授权过期；
 *  - 手机扬声器外放时仍可能被麦克风声学拾取，UI 会提示佩戴耳机。
 */
object GuidePlayer {
    private const val PREFS = "shenglu_guide"
    private const val K_PATH = "path"
    private const val K_NAME = "name"
    private const val K_VOLUME = "volume"
    private const val K_LOOP = "loop"

    private var mp: MediaPlayer? = null
    private var preparedPath: String? = null
    private var durationMs: Int = 0

    private fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun savedPath(ctx: Context): String {
        val p = prefs(ctx).getString(K_PATH, "") ?: ""
        if (p.isEmpty()) return ""
        return if (File(p).isFile) p else ""
    }

    private fun savedName(ctx: Context): String = prefs(ctx).getString(K_NAME, "") ?: ""

    private fun savedVolume(ctx: Context): Float = prefs(ctx).getFloat(K_VOLUME, 0.6f).coerceIn(0f, 1f)

    private fun savedLoop(ctx: Context): Boolean = prefs(ctx).getBoolean(K_LOOP, true)

    /** 读取已保存的背景音信息（不创建 MediaPlayer）。 */
    @Synchronized
    fun status(ctx: Context): Map<String, Any?> {
        val path = savedPath(ctx)
        val name = savedName(ctx)
        val playing = try {
            mp?.isPlaying == true
        } catch (_: Throwable) {
            false
        }
        val pos = try {
            mp?.currentPosition ?: 0
        } catch (_: Throwable) {
            0
        }
        val dur = try {
            if (preparedPath == path && durationMs > 0) durationMs else mp?.duration ?: 0
        } catch (_: Throwable) {
            0
        }
        return mapOf(
            "ok" to true,
            "hasTrack" to path.isNotEmpty(),
            "path" to path,
            "name" to name,
            "volume" to savedVolume(ctx).toDouble(),
            "loop" to savedLoop(ctx),
            "playing" to playing,
            "positionMs" to pos,
            "durationMs" to dur,
            "prepared" to (preparedPath != null && preparedPath == path && mp != null),
        )
    }

    /**
     * 把系统文件选择器返回的 content:// 音频复制到应用私有目录，避免授权过期。
     * 返回 {ok, path, name, bytes, durationMs}，随后播放器会自动准备但不自动播放。
     */
    @Synchronized
    fun importUri(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val uriStr = args["uri"]?.toString() ?: args["path"]?.toString() ?: ""
        if (uriStr.isEmpty()) return mapOf("ok" to false, "error" to "未选择音频文件")
        val uri = Uri.parse(uriStr)
        val display = (args["name"]?.toString() ?: "").ifBlank { "背景音" }
        val dir = File(ctx.filesDir, "guide").apply { mkdirs() }
        val rawExt = display.substringAfterLast('.', "").lowercase()
        val ext = if (rawExt.length in 1..5 && rawExt.all { it.isLetterOrDigit() }) rawExt else "audio"
        val target = File(dir, "background.$ext")
        try {
            val input = ctx.contentResolver.openInputStream(uri)
                ?: return mapOf("ok" to false, "error" to "无法读取该音频文件")
            input.use { ins -> target.outputStream().use { outs -> ins.copyTo(outs, 64 * 1024) } }
            if (target.length() <= 0L) {
                target.delete()
                return mapOf("ok" to false, "error" to "音频文件为空")
            }
            // 清理旧扩展名残留文件
            for (f in dir.listFiles().orEmpty()) {
                if (f.isFile && f.name != target.name) {
                    try {
                        f.delete()
                    } catch (_: Throwable) {
                    }
                }
            }
            val sp = prefs(ctx)
            sp.edit().putString(K_PATH, target.absolutePath).putString(K_NAME, display).apply()
            return mapOf("ok" to true, "path" to target.absolutePath, "name" to display, "bytes" to target.length())
        } catch (t: Throwable) {
            return mapOf("ok" to false, "error" to (t.message ?: "导入背景音失败"))
        }
    }

    private fun releasePlayer() {
        try {
            mp?.reset()
        } catch (_: Throwable) {
        }
        try {
            mp?.release()
        } catch (_: Throwable) {
        }
        mp = null
        preparedPath = null
        durationMs = 0
    }

    private fun buildPlayer(ctx: Context, path: String, volume: Float, loop: Boolean): MediaPlayer {
        val p = MediaPlayer()
        val attrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
        if (Build.VERSION.SDK_INT >= 29) {
            // 禁止被系统内录/屏幕声采集，确保背景音绝不会混入录音数据
            attrs.setAllowedCapturePolicy(AudioAttributes.ALLOW_CAPTURE_BY_NONE)
        }
        p.setAudioAttributes(attrs.build())
        p.setDataSource(path)
        p.isLooping = loop
        p.setVolume(volume, volume)
        p.prepare()
        return p
    }

    /** 预加载（暂停在 0 ms），让开录瞬间可以立刻播放。 */
    @Synchronized
    fun load(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val path = args["path"]?.toString()?.takeIf { it.isNotEmpty() } ?: savedPath(ctx)
        if (path.isEmpty()) return mapOf("ok" to false, "error" to "还没有导入背景音")
        val volume = savedVolume(ctx)
        val loop = savedLoop(ctx)
        try {
            if (mp == null || preparedPath != path) {
                releasePlayer()
                val p = buildPlayer(ctx, path, volume, loop)
                mp = p
                preparedPath = path
                durationMs = try {
                    p.duration
                } catch (_: Throwable) {
                    0
                }
            } else {
                mp?.setVolume(volume, volume)
                mp?.isLooping = loop
            }
            return mapOf("ok" to true, "path" to path, "name" to savedName(ctx), "durationMs" to durationMs)
        } catch (t: Throwable) {
            releasePlayer()
            return mapOf("ok" to false, "error" to (t.message ?: "背景音加载失败"))
        }
    }

    /** 从头开始播放（自动播放或手动试听）。 */
    @Synchronized
    fun start(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val path = args["path"]?.toString()?.takeIf { it.isNotEmpty() } ?: savedPath(ctx)
        if (path.isEmpty()) return mapOf("ok" to false, "error" to "还没有导入背景音")
        val fromStart = args["fromStart"] != false
        val volume = (args["volume"] as? Number)?.toFloat()?.coerceIn(0f, 1f) ?: savedVolume(ctx)
        val loop = args["loop"] as? Boolean ?: savedLoop(ctx)
        try {
            if (mp == null || preparedPath != path) {
                releasePlayer()
                mp = buildPlayer(ctx, path, volume, loop)
                preparedPath = path
                durationMs = try {
                    mp?.duration ?: 0
                } catch (_: Throwable) {
                    0
                }
            }
            val p = mp ?: return mapOf("ok" to false, "error" to "背景音加载失败")
            p.setVolume(volume, volume)
            p.isLooping = loop
            if (fromStart) {
                try {
                    p.seekTo(0)
                } catch (_: Throwable) {
                }
            }
            p.start()
            return mapOf("ok" to true, "durationMs" to durationMs, "path" to path)
        } catch (t: Throwable) {
            releasePlayer()
            return mapOf("ok" to false, "error" to (t.message ?: "背景音播放失败"))
        }
    }

    @Synchronized
    fun pause(): Map<String, Any?> {
        try {
            val p = mp
            if (p != null && p.isPlaying) p.pause()
            return mapOf("ok" to true)
        } catch (t: Throwable) {
            return mapOf("ok" to false, "error" to (t.message ?: "暂停失败"))
        }
    }

    @Synchronized
    fun resume(): Map<String, Any?> {
        try {
            val p = mp ?: return mapOf("ok" to false, "error" to "背景音尚未加载")
            if (!p.isPlaying) p.start()
            return mapOf("ok" to true)
        } catch (t: Throwable) {
            return mapOf("ok" to false, "error" to (t.message ?: "继续播放失败"))
        }
    }

    /** 停止并回到开头，保持已准备状态以便下次立即播放。 */
    @Synchronized
    fun stop(): Map<String, Any?> {
        try {
            val p = mp
            if (p != null) {
                if (p.isPlaying) p.pause()
                p.seekTo(0)
            }
            return mapOf("ok" to true)
        } catch (t: Throwable) {
            return mapOf("ok" to false, "error" to (t.message ?: "停止失败"))
        }
    }

    @Synchronized
    fun setVolume(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val v = (args["volume"] as? Number)?.toFloat()?.coerceIn(0f, 1f) ?: 0.6f
        prefs(ctx).edit().putFloat(K_VOLUME, v).apply()
        try {
            mp?.setVolume(v, v)
        } catch (_: Throwable) {
        }
        return mapOf("ok" to true, "volume" to v.toDouble())
    }

    @Synchronized
    fun setLoop(ctx: Context, args: Map<String, Any?>): Map<String, Any?> {
        val loop = args["loop"] as? Boolean ?: true
        prefs(ctx).edit().putBoolean(K_LOOP, loop).apply()
        try {
            mp?.isLooping = loop
        } catch (_: Throwable) {
        }
        return mapOf("ok" to true, "loop" to loop)
    }

    @Synchronized
    fun clear(ctx: Context): Map<String, Any?> {
        releasePlayer()
        val dir = File(ctx.filesDir, "guide")
        for (f in dir.listFiles().orEmpty()) {
            try {
                f.delete()
            } catch (_: Throwable) {
            }
        }
        prefs(ctx).edit().remove(K_PATH).remove(K_NAME).apply()
        return mapOf("ok" to true)
    }

    @Synchronized
    fun releaseAll() {
        releasePlayer()
    }
}