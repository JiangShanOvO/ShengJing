package com.chenglu.recorder

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.media.MediaPlayer
import android.net.Uri
import android.os.SystemClock
import java.io.BufferedInputStream
import java.io.File
import java.io.FileInputStream
import java.io.InputStream
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.min

data class PlaybackTrack(
    val trackId: String,
    val name: String,
    val uri: String,
    val file: File?,
    val container: String,
    val sampleRate: Int,
    val channels: Int,
    val bitDepth: Int,
    val durationMs: Long,
)

/**
 * Preview-only playback manager.
 *
 *  - WAV and RAW PCM are decoded/streamed locally (16/24-bit PCM or float32 -> 16-bit preview
 *    AudioTrack); the original file is never modified.
 *  - FLAC is decoded by the system MediaPlayer.
 *  - Multiple tracks can be started together with one shared master clock (整组试听) or a single
 *    track can be auditioned on its own. Pause / resume / seek / stop are supported.
 */
object AudioPlayback {
    private val lock = Any()
    private val executor = Executors.newSingleThreadExecutor()
    private var app: Context? = null
    private var players: List<TrackPlayer> = emptyList()
    private var token: Int = 0
    private var mode: String = "idle" // idle | preparing | playing | paused
    private var positionBaseMs: Long = 0L
    private var startedElapsed: Long = 0L
    private var durationMs: Long = 0L
    private var lastError: String? = null
    private var target: String = ""
    private var probe: PlaybackProbe? = null

    fun play(context: Context, tracks: List<PlaybackTrack>, callback: (Map<String, Any?>) -> Unit) {
        val myToken: Int
        val old: List<TrackPlayer>
        synchronized(lock) {
            app = context.applicationContext
            token++
            myToken = token
            mode = "preparing"
            lastError = null
            positionBaseMs = 0L
            startedElapsed = 0L
            durationMs = max(1L, tracks.maxOfOrNull { it.durationMs } ?: 0L)
            target = if (tracks.size == 1) tracks[0].trackId else "group"
            old = players
            players = emptyList()
        }
        executor.execute {
            old.forEach { it.release() }
            val fresh = mutableListOf<TrackPlayer>()
            try {
                for (t in tracks) {
                    val p = createPlayer(context.applicationContext, t)
                    p.prepare()
                    fresh.add(p)
                }
                var cancelled = false
                val newProbe = try {
                    val probeTrack = tracks.firstOrNull { it.container.lowercase() == "wav" || it.container.lowercase() == "pcm" } ?: tracks.first()
                    PlaybackProbe(context.applicationContext, probeTrack)
                } catch (_: Throwable) { null }
                var oldProbe: PlaybackProbe? = null
                synchronized(lock) {
                    if (token != myToken) {
                        cancelled = true
                        newProbe?.release()
                    } else {
                        players = fresh
                        oldProbe = probe
                        probe = newProbe
                        mode = "playing"
                        positionBaseMs = 0L
                        startedElapsed = SystemClock.elapsedRealtime()
                        fresh.forEach { it.start() }
                    }
                }
                oldProbe?.release()
                if (cancelled) {
                    fresh.forEach { it.release() }
                    callback(mapOf("ok" to false, "error" to "播放已取消", "mode" to "idle", "positionMs" to 0L, "durationMs" to 0L))
                } else {
                    callback(mapOf("ok" to true) + stateSnapshot())
                }
            } catch (t: Throwable) {
                fresh.forEach { it.release() }
                synchronized(lock) {
                    if (token == myToken) {
                        players = emptyList()
                        mode = "idle"
                        positionBaseMs = 0L
                        lastError = t.message ?: "无法播放该音频"
                    }
                }
                callback(
                    mapOf(
                        "ok" to false,
                        "error" to (t.message ?: "无法播放该音频"),
                        "mode" to "idle",
                        "positionMs" to 0L,
                        "durationMs" to durationMs,
                    )
                )
            }
        }
    }

    private fun createPlayer(ctx: Context, t: PlaybackTrack): TrackPlayer {
        return when (t.container.lowercase()) {
            "flac", "m4a", "ogg", "mp3", "aac" -> MediaFlacPlayer(ctx, t)
            else -> PcmTrackPlayer(ctx, t)
        }
    }

    fun state(): Map<String, Any?> = stateSnapshot()

    private fun stateSnapshot(): Map<String, Any?> {
        synchronized(lock) {
            var pos = positionBaseMs
            if (mode == "playing") {
                val elapsed = max(0L, SystemClock.elapsedRealtime() - startedElapsed)
                pos = min(durationMs, positionBaseMs + elapsed)
                if (pos >= durationMs && durationMs > 0L) {
                    positionBaseMs = durationMs
                    pos = durationMs
                    mode = "paused"
                    val snapshot = players
                    executor.execute { snapshot.forEach { it.pause() } }
                }
            }
            val spec = if (mode == "playing" || mode == "paused") {
                try { probe?.spectrumAt(pos) ?: emptyList<Double>() } catch (_: Throwable) { emptyList<Double>() }
            } else emptyList<Double>()
            return mapOf(
                "ok" to true,
                "mode" to mode,
                "positionMs" to pos,
                "durationMs" to durationMs,
                "target" to target,
                "error" to lastError,
                "spectrum" to spec,
            )
        }
    }

    fun pause(): Map<String, Any?> {
        val snapshot: List<TrackPlayer>
        synchronized(lock) {
            if (mode != "playing") return stateSnapshot()
            val elapsed = max(0L, SystemClock.elapsedRealtime() - startedElapsed)
            positionBaseMs = min(durationMs, positionBaseMs + elapsed)
            mode = "paused"
            snapshot = players
        }
        executor.execute { snapshot.forEach { it.pause() } }
        return stateSnapshot()
    }

    fun resume(): Map<String, Any?> {
        val snapshot: List<TrackPlayer>
        var restart = false
        synchronized(lock) {
            if (mode != "paused" || players.isEmpty()) return stateSnapshot()
            if (positionBaseMs >= durationMs) {
                positionBaseMs = 0L
                restart = true
            }
            mode = "playing"
            startedElapsed = SystemClock.elapsedRealtime()
            snapshot = players
        }
        executor.execute {
            if (restart) snapshot.forEach { it.seekTo(0L) }
            snapshot.forEach { it.start() }
        }
        return stateSnapshot()
    }

    fun seek(positionMs: Long): Map<String, Any?> {
        val snapshot: List<TrackPlayer>
        var shouldPause = false
        var wasPlaying = false
        var targetMs = 0L
        synchronized(lock) {
            if (players.isEmpty() || mode == "idle" || mode == "preparing") {
                return mapOf("ok" to false, "error" to "当前没有可定位的播放", "mode" to mode, "positionMs" to positionBaseMs, "durationMs" to durationMs)
            }
            targetMs = positionMs.coerceIn(0L, durationMs)
            positionBaseMs = targetMs
            wasPlaying = mode == "playing"
            if (mode == "playing") {
                startedElapsed = SystemClock.elapsedRealtime()
                if (targetMs >= durationMs) {
                    mode = "paused"
                    shouldPause = true
                }
            }
            snapshot = players
        }
        executor.execute {
            if (shouldPause) snapshot.forEach { it.pause() }
            else snapshot.forEach { it.seekTo(targetMs) }
        }
        return stateSnapshot()
    }

    fun stop(): Map<String, Any?> {
        val snapshot: List<TrackPlayer>
        synchronized(lock) {
            token++
            mode = "idle"
            positionBaseMs = 0L
            durationMs = 0L
            lastError = null
            snapshot = players
            players = emptyList()
        }
        executor.execute { snapshot.forEach { it.release() } }
        val oldProbe: PlaybackProbe?
        synchronized(lock) {
            oldProbe = probe
            probe = null
        }
        oldProbe?.release()
        return mapOf("ok" to true, "mode" to "idle", "positionMs" to 0L, "durationMs" to 0L, "target" to "", "error" to null, "spectrum" to emptyList<Double>())
    }

    private interface TrackPlayer {
        fun prepare()
        fun start()
        fun pause()
        fun seekTo(ms: Long)
        fun release()
    }

    private class MediaFlacPlayer(private val ctx: Context, private val track: PlaybackTrack) : TrackPlayer {
        private var mp: MediaPlayer? = null

        override fun prepare() {
            val p = MediaPlayer()
            try {
                p.setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build()
                )
                if (track.uri.isNotBlank()) {
                    p.setDataSource(ctx, Uri.parse(track.uri))
                } else {
                    val f = track.file ?: throw IllegalStateException("FLAC 文件不存在")
                    p.setDataSource(f.absolutePath)
                }
                p.prepare()
                p.setLooping(false)
                p.setVolume(1f, 1f)
                mp = p
            } catch (t: Throwable) {
                try { p.release() } catch (_: Throwable) { }
                throw t
            }
        }

        override fun start() {
            val p = mp ?: return
            try {
                val dur = max(track.durationMs, p.duration.toLong())
                if (dur > 0 && p.currentPosition >= dur - 30) p.seekTo(0, MediaPlayer.SEEK_CLOSEST)
                p.start()
            } catch (_: Throwable) { }
        }

        override fun pause() {
            try { if (mp?.isPlaying == true) mp?.pause() } catch (_: Throwable) { }
        }

        override fun seekTo(ms: Long) {
            try { mp?.seekTo(ms.coerceAtLeast(0L), MediaPlayer.SEEK_CLOSEST) } catch (_: Throwable) { }
        }

        override fun release() {
            try { mp?.stop() } catch (_: Throwable) { }
            try { mp?.release() } catch (_: Throwable) { }
            mp = null
        }
    }

    /**
     * Streams WAV (16/24-bit PCM) or RAW PCM (.pcm 16/24-bit or float32) through a 16-bit
     * AudioTrack. Only the preview is down-converted in memory; saved files remain untouched.
     */
    private class PcmTrackPlayer(private val ctx: Context, private val track: PlaybackTrack) : TrackPlayer {
        private val lock = java.lang.Object()
        private var input: InputStream? = null
        private var audioTrack: AudioTrack? = null
        private var readerThread: Thread? = null
        private var playing = false
        private var released = false
        private var generation = 0
        private var session: ReadSession? = null
        private var totalFrames: Long = 0L

        private var outChannels: Int = 1
        private var outRate: Int = 48000
        private var frameBytesIn: Int = 2
        private var frameBytesOut: Int = 2
        private var bits: Int = 16
        private var isFloat: Boolean = false
        private var fmtChannels: Int = 1
        private var fmtRate: Int = 48000

        private inner class ReadSession(val gen: Int, val stream: InputStream, var remaining: Long)

        override fun prepare() {
            synchronized(lock) {
                reopenLocked(0L)
            }
        }

        private fun openRawStream(): InputStream {
            return if (track.uri.isNotBlank()) {
                ctx.contentResolver.openInputStream(Uri.parse(track.uri))
                    ?: throw IllegalStateException("无法读取音频文件")
            } else {
                val f = track.file ?: throw IllegalStateException("音频文件不存在")
                FileInputStream(f)
            }
        }

        private class WavHeader(
            var channels: Int,
            var sampleRate: Int,
            var bits: Int,
            var isFloat: Boolean,
            var dataSize: Long,
        )

        private fun readFully(s: InputStream, buf: ByteArray, off: Int = 0, len: Int = buf.size): Boolean {
            var got = 0
            while (got < len) {
                val n = try { s.read(buf, off + got, len - got) } catch (_: Throwable) { -1 }
                if (n < 0) return false
                got += n
            }
            return true
        }

        private fun skipFully(s: InputStream, count: Long): Boolean {
            var left = count
            if (left <= 0) return true
            val scratch = ByteArray(8192)
            while (left > 0) {
                val want = min(left, scratch.size.toLong()).toInt()
                val n = try { s.read(scratch, 0, want) } catch (_: Throwable) { -1 }
                if (n < 0) return false
                left -= n
            }
            return true
        }

        private fun le16(b: ByteArray, off: Int): Int =
            (b[off].toInt() and 0xFF) or ((b[off + 1].toInt() and 0xFF) shl 8)

        private fun le32(b: ByteArray, off: Int): Long =
            (b[off].toLong() and 0xFF) or
                ((b[off + 1].toLong() and 0xFF) shl 8) or
                ((b[off + 2].toLong() and 0xFF) shl 16) or
                ((b[off + 3].toLong() and 0xFF) shl 24)

        private fun parseWav(s: InputStream): WavHeader {
            val head = ByteArray(12)
            if (!readFully(s, head)) throw IllegalStateException("WAV 文件头不完整")
            val riff = String(head, 0, 4, Charsets.US_ASCII)
            val wave = String(head, 8, 4, Charsets.US_ASCII)
            if (riff != "RIFF" || wave != "WAVE") throw IllegalStateException("不是有效的 WAV 文件")
            var channels = track.channels.coerceAtLeast(1)
            var rate = track.sampleRate
            var bits = track.bitDepth
            var isFloat = false
            var foundFmt = false
            var dataSize = -1L
            val chunkHead = ByteArray(8)
            var guard = 0
            while (guard++ < 64) {
                if (!readFully(s, chunkHead)) break
                val id = String(chunkHead, 0, 4, Charsets.US_ASCII)
                val size = le32(chunkHead, 4)
                when (id) {
                    "fmt " -> {
                        if (size < 16L || size > 4096L) throw IllegalStateException("WAV fmt 块无效")
                        val fmt = ByteArray(size.toInt())
                        if (!readFully(s, fmt)) throw IllegalStateException("WAV fmt 块不完整")
                        val tag = le16(fmt, 0)
                        channels = le16(fmt, 2).coerceAtLeast(1)
                        rate = le32(fmt, 4).toInt().coerceAtLeast(8000)
                        bits = le16(fmt, 14).coerceAtLeast(8)
                        isFloat = tag == 3 || (bits == 32 && tag != 1)
                        foundFmt = true
                        if (size % 2L == 1L) skipFully(s, 1)
                    }
                    "data" -> {
                        dataSize = size
                        break
                    }
                    else -> {
                        val toSkip = size + (size and 1L)
                        if (size < 0 || toSkip > 64L * 1024 * 1024) throw IllegalStateException("WAV 数据块过大")
                        if (!skipFully(s, toSkip)) break
                    }
                }
            }
            if (!foundFmt || dataSize < 0) throw IllegalStateException("WAV 文件缺少 fmt / data 块")
            return WavHeader(channels, rate, bits, isFloat, dataSize)
        }

        private fun reopenLocked(targetFrame: Long) {
            generation++
            val gen = generation
            try { input?.close() } catch (_: Throwable) { }
            val raw = try { openRawStream() } catch (t: Throwable) {
                throw IllegalStateException("无法打开音频文件：${t.message ?: "读取失败"}")
            }
            val buffered = BufferedInputStream(raw, 65536)
            var dataSize = -1L
            if (track.container.lowercase() == "wav") {
                val h = parseWav(buffered)
                fmtChannels = h.channels
                fmtRate = h.sampleRate
                bits = h.bits
                isFloat = h.isFloat
                dataSize = h.dataSize
            } else {
                fmtChannels = track.channels.coerceAtLeast(1)
                fmtRate = track.sampleRate.coerceAtLeast(8000)
                bits = track.bitDepth
                isFloat = bits >= 32
            }
            if (bits != 16 && bits != 24 && bits != 32) {
                try { buffered.close() } catch (_: Throwable) { }
                throw IllegalStateException("暂不支持试听 ${bits}-bit 的 PCM 文件")
            }
            frameBytesIn = (bits / 8) * fmtChannels
            outChannels = fmtChannels.coerceIn(1, 2)
            outRate = fmtRate
            frameBytesOut = outChannels * 2
            val durationFrames = (track.durationMs.coerceAtLeast(0L) * fmtRate / 1000L)
            totalFrames = if (dataSize > 0) dataSize / frameBytesIn else durationFrames.coerceAtLeast(1L)
            if (dataSize > 0 && totalFrames <= 0L) totalFrames = 1L
            val clampedFrame = targetFrame.coerceIn(0L, max(0L, totalFrames))
            val skipBytes = clampedFrame * frameBytesIn
            if (skipBytes > 0 && !skipFully(buffered, skipBytes)) {
                // seek beyond actual EOF -> clamp to EOF, remaining 0
            }
            val remaining = if (dataSize > 0) (dataSize - skipBytes).coerceAtLeast(0L) else -1L
            input = buffered
            session = ReadSession(gen, buffered, remaining)

            val oldTrack = audioTrack
            val channelMaskOut = if (outChannels >= 2) AudioFormat.CHANNEL_OUT_STEREO else AudioFormat.CHANNEL_OUT_MONO
            val minBuf = try { AudioTrack.getMinBufferSize(outRate, channelMaskOut, AudioFormat.ENCODING_PCM_16BIT) } catch (_: Throwable) { -1 }
            if (minBuf <= 0) throw IllegalStateException("当前设备无法播放 ${outRate} Hz 音频")
            val bufSize = max(minBuf * 2, 8192)
            val at = AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build()
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(outRate)
                        .setChannelMask(channelMaskOut)
                        .build()
                )
                .setBufferSizeInBytes(bufSize)
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
            if (at.state != AudioTrack.STATE_INITIALIZED) {
                try { at.release() } catch (_: Throwable) { }
                throw IllegalStateException("AudioTrack 初始化失败")
            }
            audioTrack = at
            try { oldTrack?.release() } catch (_: Throwable) { }
        }

        private fun isCurrent(gen: Int): Boolean {
            synchronized(lock) { return !released && generation == gen }
        }

        private fun readChunk(s: ReadSession): ByteArray? {
            if (!isCurrent(s.gen)) return null
            val cap = if (s.remaining >= 0L) {
                min(4096L, s.remaining).toInt().let { (it / frameBytesIn) * frameBytesIn }
            } else 4096 - (4096 % frameBytesIn)
            if (cap < frameBytesIn) return ByteArray(0)
            val raw = ByteArray(cap)
            var got = 0
            while (got < cap) {
                val n = try { s.stream.read(raw, got, cap - got) } catch (_: Throwable) { -1 }
                if (n < 0) break
                got += n
            }
            if (got < frameBytesIn) return ByteArray(0)
            val usable = (got / frameBytesIn) * frameBytesIn
            if (s.remaining >= 0L) s.remaining = (s.remaining - usable).coerceAtLeast(0L)
            val frames = usable / frameBytesIn
            val out = ByteArray(frames * frameBytesOut)
            var srcPos = 0
            var dstPos = 0
            for (i in 0 until frames) {
                for (c in 0 until fmtChannels) {
                    val off = srcPos + c * (bits / 8)
                    var v16: Int
                    when {
                        bits == 16 -> {
                            v16 = (raw[off].toInt() and 0xFF) or (raw[off + 1].toInt() shl 8)
                            v16 = v16.toShort().toInt()
                        }
                        bits == 24 -> {
                            var v = (raw[off].toInt() and 0xFF) or
                                ((raw[off + 1].toInt() and 0xFF) shl 8) or
                                (raw[off + 2].toInt() shl 16)
                            if (v and 0x800000 != 0) v = v or -0x1000000
                            v16 = v shr 8
                        }
                        else -> {
                            val bits32 = (raw[off].toInt() and 0xFF) or
                                ((raw[off + 1].toInt() and 0xFF) shl 8) or
                                ((raw[off + 2].toInt() and 0xFF) shl 16) or
                                (raw[off + 3].toInt() shl 24)
                            val f = if (isFloat) Float.fromBits(bits32).coerceIn(-1f, 1f) else bits32.toFloat() / 2147483648f
                            v16 = (f * 32767f).toInt().coerceIn(-32768, 32767)
                        }
                    }
                    if (c < outChannels) {
                        out[dstPos++] = (v16 and 0xFF).toByte()
                        out[dstPos++] = ((v16 shr 8) and 0xFF).toByte()
                    }
                }
                srcPos += frameBytesIn
            }
            return out
        }

        private fun writerLoop() {
            while (true) {
                val at: AudioTrack
                val sess: ReadSession
                val myGen: Int
                synchronized(lock) {
                    while (!released && (!playing || audioTrack == null || session == null)) {
                        if (released) return
                        try { lock.wait() } catch (_: InterruptedException) { return }
                    }
                    if (released) return
                    at = audioTrack ?: continue
                    sess = session ?: continue
                    myGen = generation
                }
                try {
                    val chunk = readChunk(sess) ?: continue
                    if (chunk.isEmpty()) {
                        synchronized(lock) {
                            if (!released && generation == myGen) {
                                playing = false
                                try { at.pause() } catch (_: Throwable) { }
                            }
                        }
                        continue
                    }
                    synchronized(lock) {
                        if (released || generation != myGen || !playing) continue
                    }
                    at.write(chunk, 0, chunk.size, AudioTrack.WRITE_BLOCKING)
                } catch (_: Throwable) {
                    synchronized(lock) {
                        if (released) return
                        if (generation == myGen) playing = false
                    }
                    try { Thread.sleep(8) } catch (_: InterruptedException) { return }
                }
            }
        }

        override fun start() {
            synchronized(lock) {
                if (released) return
                if (session == null) return
                playing = true
                try { audioTrack?.play() } catch (_: Throwable) { }
                if (readerThread == null) {
                    val th = Thread({ writerLoop() }, "chenglu-pcm-player")
                    th.isDaemon = true
                    readerThread = th
                    th.start()
                }
                lock.notifyAll()
            }
        }

        override fun pause() {
            synchronized(lock) {
                if (released) return
                playing = false
                try { audioTrack?.pause() } catch (_: Throwable) { }
                lock.notifyAll()
            }
        }

        override fun seekTo(ms: Long) {
            synchronized(lock) {
                if (released) return
                val wasPlaying = playing
                playing = false
                try { audioTrack?.pause() } catch (_: Throwable) { }
                val targetFrame = ms.coerceAtLeast(0L) * fmtRate / 1000L
                reopenLocked(targetFrame)
                if (wasPlaying) {
                    playing = true
                    try { audioTrack?.play() } catch (_: Throwable) { }
                }
                lock.notifyAll()
            }
        }

        override fun release() {
            val oldTrack: AudioTrack?
            val oldInput: InputStream?
            synchronized(lock) {
                if (released) return
                released = true
                playing = false
                generation++
                oldTrack = audioTrack
                audioTrack = null
                oldInput = input
                input = null
                session = null
                lock.notifyAll()
            }
            try { oldInput?.close() } catch (_: Throwable) { }
            try { oldTrack?.pause() } catch (_: Throwable) { }
            try { oldTrack?.release() } catch (_: Throwable) { }
        }
    }
}
