package com.chenglu.recorder

import android.content.ContentValues
import android.content.Context
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import de.sciss.jump3r.mp3.BitStream
import de.sciss.jump3r.mp3.GainAnalysis
import de.sciss.jump3r.mp3.ID3Tag
import de.sciss.jump3r.mp3.Lame
import de.sciss.jump3r.mp3.LameGlobalFlags
import de.sciss.jump3r.mp3.MPEGMode
import de.sciss.jump3r.mp3.Parse
import de.sciss.jump3r.mp3.Presets
import de.sciss.jump3r.mp3.Quantize
import de.sciss.jump3r.mp3.QuantizePVT
import de.sciss.jump3r.mp3.Reservoir
import de.sciss.jump3r.mp3.Takehiro
import de.sciss.jump3r.mp3.VBRTag
import de.sciss.jump3r.mp3.VbrMode
import de.sciss.jump3r.mp3.Version
import de.sciss.jump3r.mpg.Common
import de.sciss.jump3r.mpg.Interface
import de.sciss.jump3r.mpg.MPGLib
import java.io.BufferedInputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.util.UUID
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sqrt

// ===========================================================================
// Timeline work-file writer (raw capture). Recording always lands in a raw
// timeline file so pause + overwrite can truncate any final format losslessly;
// the final container is encoded from this timeline when recording stops.
// ===========================================================================

class TimelineWriter(
    file: File,
    sampleRate: Int,
    channels: Int,
    encoding: Int,
) : BaseTrackFileWriter(file, sampleRate, channels, encoding) {
    private val raf = java.io.RandomAccessFile(file, "rw")
    private var closed = false
    private val frameBytes = channels * AudioMath.bytesPerSample(encoding)

    init {
        raf.setLength(0)
    }

    @Synchronized
    override fun writePcm(buffer: ByteArray, offset: Int, length: Int) {
        if (length <= 0 || closed) return
        raf.seek(bytesWritten)
        raf.write(buffer, offset, length)
        bytesWritten += length
    }

    @Synchronized
    fun truncateToFrame(frame: Long) {
        val bytePos = max(0L, frame) * frameBytes
        raf.setLength(bytePos)
        bytesWritten = bytePos
    }

    @Synchronized
    override fun finish() {
        if (closed) return
        closed = true
        try { raf.close() } catch (_: Throwable) { }
    }
}

// ===========================================================================
// Lossy writers (MediaCodec + MediaMuxer)
// ===========================================================================

class AacM4aFileWriter(
    file: File,
    sampleRate: Int,
    channels: Int,
    bitrateKbps: Int,
) : BaseTrackFileWriter(file, sampleRate, channels, AudioFormat.ENCODING_PCM_16BIT) {
    private val info = MediaCodec.BufferInfo()
    private val codec: MediaCodec
    private var muxer: MediaMuxer? = null
    private var muxerTrack = -1
    private var muxerStarted = false
    private var inputFrames = 0L
    private var eosQueued = false
    private var eosDrained = false
    private var closed = false
    private val frameBytes = channels * 2

    init {
        try {
            val c = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            val fmt = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, sampleRate, channels)
            fmt.setInteger(MediaFormat.KEY_AAC_PROFILE, android.media.MediaCodecInfo.CodecProfileLevel.AACObjectLC)
            fmt.setInteger(MediaFormat.KEY_BIT_RATE, bitrateKbps.coerceIn(16, 512) * 1000)
            fmt.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 65536)
            c.configure(fmt, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            c.start()
            codec = c
        } catch (t: Throwable) {
            throw IllegalStateException("系统 AAC 编码器不可用：${t.message ?: "初始化失败"}")
        }
    }

    private fun ptsUs(): Long = inputFrames * 1_000_000L / sampleRate

    override fun writePcm(buffer: ByteArray, offset: Int, length: Int) {
        var pos = offset
        val end = offset + length
        var guard = 0
        while (pos < end && guard++ < 20000) {
            val idx = codec.dequeueInputBuffer(5_000)
            if (idx < 0) {
                drain(false)
                continue
            }
            val ib = codec.getInputBuffer(idx) ?: continue
            ib.clear()
            var chunk = min(end - pos, min(ib.capacity(), 16384))
            chunk -= chunk % frameBytes
            if (chunk <= 0) {
                codec.queueInputBuffer(idx, 0, 0, ptsUs(), 0)
                drain(false)
                continue
            }
            ib.put(buffer, pos, chunk)
            codec.queueInputBuffer(idx, 0, chunk, ptsUs(), 0)
            inputFrames += chunk / frameBytes
            bytesWritten += chunk
            pos += chunk
            drain(false)
        }
    }

    private fun drain(waitForEos: Boolean) {
        val deadline = System.currentTimeMillis() + if (waitForEos) 6_000 else 0
        while (true) {
            val timeout = if (waitForEos) 10_000L else 0L
            val oi = codec.dequeueOutputBuffer(info, timeout)
            when {
                oi == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                    if (waitForEos && System.currentTimeMillis() < deadline) continue
                    return
                }
                oi == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    if (muxer == null) {
                        val m = MediaMuxer(file.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
                        muxerTrack = m.addTrack(codec.outputFormat)
                        m.start()
                        muxer = m
                        muxerStarted = true
                    }
                }
                oi < 0 -> continue
                else -> {
                    val ob = codec.getOutputBuffer(oi)
                    val isConfig = (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                    if (ob != null && info.size > 0 && !isConfig && muxerStarted) {
                        ob.position(info.offset)
                        ob.limit(info.offset + info.size)
                        try { muxer?.writeSampleData(muxerTrack, ob, info) } catch (_: Throwable) { }
                    }
                    val eos = (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0
                    codec.releaseOutputBuffer(oi, false)
                    if (eos) {
                        eosDrained = true
                        return
                    }
                }
            }
        }
    }

    override fun finish() {
        if (closed) return
        closed = true
        try {
            if (!eosQueued) {
                var idx = -1
                var tries = 0
                while (idx < 0 && tries++ < 80) {
                    idx = codec.dequeueInputBuffer(2_000)
                    if (idx < 0) drain(false)
                }
                if (idx >= 0) {
                    codec.queueInputBuffer(idx, 0, 0, ptsUs(), MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                    eosQueued = true
                }
            }
            val deadline = System.currentTimeMillis() + 5_000
            while (!eosDrained && System.currentTimeMillis() < deadline) drain(true)
        } catch (_: Throwable) {
        } finally {
            try { codec.stop() } catch (_: Throwable) { }
            try { codec.release() } catch (_: Throwable) { }
            try { if (muxerStarted) muxer?.stop() } catch (_: Throwable) { }
            try { muxer?.release() } catch (_: Throwable) { }
            muxer = null
        }
    }
}

class OpusOggFileWriter(
    file: File,
    sampleRate: Int,
    channels: Int,
    bitrateKbps: Int,
) : BaseTrackFileWriter(file, sampleRate, channels, AudioFormat.ENCODING_PCM_16BIT) {
    private val info = MediaCodec.BufferInfo()
    private val codec: MediaCodec
    private var muxer: MediaMuxer? = null
    private var muxerTrack = -1
    private var muxerStarted = false
    private var inputFrames = 0L
    private var eosQueued = false
    private var eosDrained = false
    private var closed = false
    private val frameBytes = channels * 2

    init {
        if (Build.VERSION.SDK_INT < 29) {
            throw IllegalStateException("Opus (.ogg) 录制需要 Android 10 及以上系统")
        }
        try {
            val c = MediaCodec.createEncoderByType("audio/opus")
            val fmt = MediaFormat.createAudioFormat("audio/opus", 48000, channels)
            fmt.setInteger(MediaFormat.KEY_BIT_RATE, bitrateKbps.coerceIn(6, 510) * 1000)
            fmt.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 65536)
            c.configure(fmt, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            c.start()
            codec = c
        } catch (t: Throwable) {
            throw IllegalStateException("系统 Opus 编码器不可用：${t.message ?: "初始化失败"}")
        }
    }

    private fun ptsUs(): Long = inputFrames * 1_000_000L / 48000L

    override fun writePcm(buffer: ByteArray, offset: Int, length: Int) {
        var pos = offset
        val end = offset + length
        var guard = 0
        while (pos < end && guard++ < 20000) {
            val idx = codec.dequeueInputBuffer(5_000)
            if (idx < 0) {
                drain(false)
                continue
            }
            val ib = codec.getInputBuffer(idx) ?: continue
            ib.clear()
            var chunk = min(end - pos, min(ib.capacity(), 16384))
            chunk -= chunk % frameBytes
            if (chunk <= 0) {
                codec.queueInputBuffer(idx, 0, 0, ptsUs(), 0)
                drain(false)
                continue
            }
            ib.put(buffer, pos, chunk)
            codec.queueInputBuffer(idx, 0, chunk, ptsUs(), 0)
            inputFrames += chunk / frameBytes
            bytesWritten += chunk
            pos += chunk
            drain(false)
        }
    }

    private fun drain(waitForEos: Boolean) {
        val deadline = System.currentTimeMillis() + if (waitForEos) 6_000 else 0
        while (true) {
            val timeout = if (waitForEos) 10_000L else 0L
            val oi = codec.dequeueOutputBuffer(info, timeout)
            when {
                oi == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                    if (waitForEos && System.currentTimeMillis() < deadline) continue
                    return
                }
                oi == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    if (muxer == null) {
                        val m = MediaMuxer(file.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_OGG)
                        muxerTrack = m.addTrack(codec.outputFormat)
                        m.start()
                        muxer = m
                        muxerStarted = true
                    }
                }
                oi < 0 -> continue
                else -> {
                    val ob = codec.getOutputBuffer(oi)
                    val isConfig = (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                    if (ob != null && info.size > 0 && !isConfig && muxerStarted) {
                        ob.position(info.offset)
                        ob.limit(info.offset + info.size)
                        try { muxer?.writeSampleData(muxerTrack, ob, info) } catch (_: Throwable) { }
                    }
                    val eos = (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0
                    codec.releaseOutputBuffer(oi, false)
                    if (eos) {
                        eosDrained = true
                        return
                    }
                }
            }
        }
    }

    override fun finish() {
        if (closed) return
        closed = true
        try {
            if (!eosQueued) {
                var idx = -1
                var tries = 0
                while (idx < 0 && tries++ < 80) {
                    idx = codec.dequeueInputBuffer(2_000)
                    if (idx < 0) drain(false)
                }
                if (idx >= 0) {
                    codec.queueInputBuffer(idx, 0, 0, ptsUs(), MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                    eosQueued = true
                }
            }
            val deadline = System.currentTimeMillis() + 5_000
            while (!eosDrained && System.currentTimeMillis() < deadline) drain(true)
        } catch (_: Throwable) {
        } finally {
            try { codec.stop() } catch (_: Throwable) { }
            try { codec.release() } catch (_: Throwable) { }
            try { if (muxerStarted) muxer?.stop() } catch (_: Throwable) { }
            try { muxer?.release() } catch (_: Throwable) { }
            muxer = null
        }
    }
}

// ===========================================================================
// Raw AAC ADTS writer (hardware system AAC encoder, no container muxer)
// ===========================================================================

class AacAdtsFileWriter(
    file: File,
    rate: Int,
    ch: Int,
    kbps: Int,
) : BaseTrackFileWriter(file, rate, ch, AudioFormat.ENCODING_PCM_16BIT) {
    private val info = MediaCodec.BufferInfo()
    private val codec: MediaCodec
    private val out = FileOutputStream(file)
    private var inputFrames = 0L
    private var eosQueued = false
    private var eosDrained = false
    private var closed = false
    private val frameBytes = ch * 2

    init {
        try {
            val c = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            val fmt = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, rate, ch)
            fmt.setInteger(MediaFormat.KEY_AAC_PROFILE, android.media.MediaCodecInfo.CodecProfileLevel.AACObjectLC)
            fmt.setInteger(MediaFormat.KEY_BIT_RATE, kbps.coerceIn(16, 512) * 1000)
            fmt.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 65536)
            c.configure(fmt, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            c.start()
            codec = c
        } catch (t: Throwable) {
            try { out.close() } catch (_: Throwable) { }
            throw IllegalStateException("系统 AAC 编码器不可用：${t.message ?: "初始化失败"}")
        }
    }

    private fun ptsUs(): Long = inputFrames * 1_000_000L / sampleRate

    private fun sampleIndex(rate: Int): Int = when (rate) {
        96000 -> 0
        88200 -> 1
        64000 -> 2
        48000 -> 3
        44100 -> 4
        32000 -> 5
        24000 -> 6
        22050 -> 7
        16000 -> 8
        12000 -> 9
        11025 -> 10
        8000 -> 11
        7350 -> 12
        else -> 4
    }

    private fun writeAdts(frame: ByteArray) {
        val len = frame.size + 7
        val h = ByteArray(7)
        val chCfg = if (channels == 2) 2 else 1
        h[0] = 0xFF.toByte()
        h[1] = 0xF1.toByte()
        h[2] = ((1 shl 6) or (sampleIndex(sampleRate) shl 2) or ((chCfg shr 2) and 1)).toByte()
        h[3] = (((chCfg and 3) shl 6) or ((len shr 11) and 3)).toByte()
        h[4] = ((len shr 3) and 0xFF).toByte()
        h[5] = (((len and 7) shl 5) or 0x1F).toByte()
        h[6] = 0xFC.toByte()
        out.write(h)
        out.write(frame)
    }

    override fun writePcm(buffer: ByteArray, offset: Int, length: Int) {
        var pos = offset
        val end = offset + length
        var guard = 0
        while (pos < end && guard++ < 20000) {
            val idx = codec.dequeueInputBuffer(5_000)
            if (idx < 0) {
                drain(false)
                continue
            }
            val ib = codec.getInputBuffer(idx) ?: continue
            ib.clear()
            var chunk = min(end - pos, min(ib.capacity(), 16384))
            chunk -= chunk % frameBytes
            if (chunk <= 0) {
                codec.queueInputBuffer(idx, 0, 0, ptsUs(), 0)
                drain(false)
                continue
            }
            ib.put(buffer, pos, chunk)
            codec.queueInputBuffer(idx, 0, chunk, ptsUs(), 0)
            inputFrames += chunk / frameBytes
            bytesWritten += chunk
            pos += chunk
            drain(false)
        }
    }

    private fun drain(waitForEos: Boolean) {
        val deadline = System.currentTimeMillis() + if (waitForEos) 6_000 else 0
        while (true) {
            val timeout = if (waitForEos) 10_000L else 0L
            val oi = codec.dequeueOutputBuffer(info, timeout)
            when {
                oi == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                    if (waitForEos && System.currentTimeMillis() < deadline) continue
                    return
                }
                oi == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> continue
                oi < 0 -> continue
                else -> {
                    val ob = codec.getOutputBuffer(oi)
                    val isConfig = (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                    if (ob != null && info.size > 0 && !isConfig) {
                        ob.position(info.offset)
                        ob.limit(info.offset + info.size)
                        val frame = ByteArray(info.size)
                        ob.get(frame, 0, info.size)
                        try { writeAdts(frame) } catch (_: Throwable) { }
                    }
                    val eos = (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0
                    codec.releaseOutputBuffer(oi, false)
                    if (eos) {
                        eosDrained = true
                        return
                    }
                }
            }
        }
    }

    override fun finish() {
        if (closed) return
        closed = true
        try {
            if (!eosQueued) {
                var idx = -1
                var tries = 0
                while (idx < 0 && tries++ < 80) {
                    idx = codec.dequeueInputBuffer(2_000)
                    if (idx < 0) drain(false)
                }
                if (idx >= 0) {
                    codec.queueInputBuffer(idx, 0, 0, ptsUs(), MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                    eosQueued = true
                }
            }
            val deadline = System.currentTimeMillis() + 5_000
            while (!eosDrained && System.currentTimeMillis() < deadline) drain(true)
        } catch (_: Throwable) {
        } finally {
            try { out.flush() } catch (_: Throwable) { }
            try { out.close() } catch (_: Throwable) { }
            try { codec.stop() } catch (_: Throwable) { }
            try { codec.release() } catch (_: Throwable) { }
        }
    }
}

// ===========================================================================
// MP3 writer — pure Java LAME port (jump3r), no native library and no
// javax.sound dependency. Only the CBR MP3 encoder core is used.
// ===========================================================================

class Mp3FileWriter(
    file: File,
    sampleRate: Int,
    channels: Int,
    bitrateKbps: Int,
) : BaseTrackFileWriter(file, sampleRate, channels, AudioFormat.ENCODING_PCM_16BIT) {
    private val out = FileOutputStream(file)
    private val lame = Lame()
    private val gfp: LameGlobalFlags
    private val frameBytes = channels * 2
    private val mp3Buf = ByteArray(32768)
    private val left = IntArray(1152)
    private val right = IntArray(1152)
    private var carry = ByteArray(0)
    private var closed = false
    private var finished = false

    init {
        try {
            val ga = GainAnalysis()
            val bs = BitStream()
            val p = Presets()
            val qupvt = QuantizePVT()
            val qu = Quantize()
            val vbr = VBRTag()
            val ver = Version()
            val id3 = ID3Tag()
            val rv = Reservoir()
            val tak = Takehiro()
            val parse = Parse()
            val mpg = MPGLib()
            val intf = Interface()
            val common = Common()
            lame.setModules(ga, bs, p, qupvt, qu, vbr, ver, id3, mpg)
            bs.setModules(ga, mpg, ver, vbr)
            id3.setModules(bs, ver)
            p.setModules(lame)
            qu.setModules(bs, rv, qupvt, tak)
            qupvt.setModules(tak, rv, lame.enc.psy)
            rv.setModules(bs)
            tak.setModules(qupvt)
            vbr.setModules(lame, bs, ver)
            parse.setModules(ver, id3, p)
            mpg.setModules(intf, common)
            intf.setModules(vbr, common)
            val flags = lame.lame_init()
            flags.num_channels = channels
            flags.in_samplerate = sampleRate
            flags.out_samplerate = sampleRate
            flags.mode = if (channels == 1) MPEGMode.MONO else MPEGMode.JOINT_STEREO
            flags.VBR = VbrMode.vbr_off
            val maxBr = when {
                sampleRate >= 32000 -> 320
                sampleRate >= 16000 -> 160
                else -> 64
            }
            flags.brate = bitrateKbps.coerceIn(8, maxBr)
            flags.quality = 5
            id3.id3tag_init(flags)
            flags.write_id3tag_automatic = false
            flags.findReplayGain = false
            val rc = lame.lame_init_params(flags)
            if (rc < 0) throw IllegalStateException("LAME 参数不被支持（rc=$rc）")
            gfp = flags
        } catch (t: Throwable) {
            try { out.close() } catch (_: Throwable) { }
            throw IllegalStateException("MP3 编码器初始化失败：${t.message ?: "未知错误"}")
        }
    }

    private fun encodeFrames(data: ByteArray, start: Int, frames: Int) {
        var p = start
        for (i in 0 until frames) {
            val l = (((data[p + 1].toInt() shl 8) or (data[p].toInt() and 0xFF)).toShort().toInt()) shl 16
            left[i] = l
            if (channels == 2) {
                val r = (((data[p + 3].toInt() shl 8) or (data[p + 2].toInt() and 0xFF)).toShort().toInt()) shl 16
                right[i] = r
                p += 4
            } else {
                right[i] = l
                p += 2
            }
        }
        val res = lame.lame_encode_buffer_int(gfp, left, right, frames, mp3Buf, 0, mp3Buf.size)
        if (res < 0) throw IllegalStateException("MP3 编码失败（错误码 $res）")
        if (res > 0) out.write(mp3Buf, 0, res)
    }

    override fun writePcm(buffer: ByteArray, offset: Int, length: Int) {
        if (length <= 0 || closed) return
        val data: ByteArray
        val base: Int
        if (carry.isEmpty()) {
            data = buffer
            base = offset
        } else {
            data = ByteArray(carry.size + length)
            System.arraycopy(carry, 0, data, 0, carry.size)
            System.arraycopy(buffer, offset, data, carry.size, length)
            base = 0
        }
        val totalBytes = data.size - base
        val frames = totalBytes / frameBytes
        var done = 0
        while (done < frames) {
            val n = min(1152, frames - done)
            encodeFrames(data, base + done * frameBytes, n)
            done += n
        }
        val used = base + frames * frameBytes
        carry = if (used < data.size) data.copyOfRange(used, data.size) else ByteArray(0)
        bytesWritten += length
    }

    override fun finish() {
        if (finished) return
        finished = true
        closed = true
        try {
            // Flush any trailing partial frame (zero-padded) before closing.
            if (carry.isNotEmpty()) {
                val padded = ByteArray(frameBytes)
                System.arraycopy(carry, 0, padded, 0, min(carry.size, frameBytes))
                encodeFrames(padded, 0, 1)
                carry = ByteArray(0)
            }
            val res = lame.lame_encode_flush(gfp, mp3Buf, 0, mp3Buf.size)
            if (res > 0) out.write(mp3Buf, 0, res)
        } catch (_: Throwable) {
        } finally {
            try { out.flush() } catch (_: Throwable) { }
            try { out.close() } catch (_: Throwable) { }
            try { lame.lame_close(gfp) } catch (_: Throwable) { }
        }
    }
}

// ===========================================================================
// Float PCM stream sources & container helpers
// ===========================================================================

abstract class PcmFloatSource(val sampleRate: Int, val channels: Int) {
    abstract fun read(maxFrames: Int): FloatArray?
    abstract fun close()
}

class StreamFloatSource(
    stream: InputStream,
    sampleRate: Int,
    channels: Int,
    private val bits: Int,
    private val isFloat: Boolean,
    private val dataBytes: Long = -1L,
    private val owned: Boolean = true,
) : PcmFloatSource(sampleRate, channels) {
    private val input: InputStream = if (stream is BufferedInputStream) stream else BufferedInputStream(stream, 65536)
    private val bytesPerSample = if (bits == 24) 3 else bits / 8
    private val frameBytes = bytesPerSample * channels
    private var remaining: Long = dataBytes
    private var closed = false
    private var bytesRead: Long = 0L

    override fun read(maxFrames: Int): FloatArray? {
        if (closed) return null
        if (remaining == 0L) return null
        var wantFrames = maxFrames.coerceAtLeast(1)
        if (remaining > 0) {
            val leftFrames = (remaining / frameBytes).toInt()
            if (leftFrames <= 0) return null
            if (wantFrames > leftFrames) wantFrames = leftFrames
        }
        val wantBytes = wantFrames * frameBytes
        val raw = ByteArray(wantBytes)
        var got = 0
        while (got < wantBytes) {
            val n = try { input.read(raw, got, wantBytes - got) } catch (_: Throwable) { -1 }
            if (n < 0) break
            got += n
        }
        val frames = got / frameBytes
        if (frames <= 0) return null
        val usedBytes = frames * frameBytes
        bytesRead += usedBytes
        if (remaining > 0) remaining = (remaining - usedBytes).coerceAtLeast(0L)
        val out = FloatArray(frames * channels)
        var si = 0
        var di = 0
        val ff = isFloat
        if (bits == 16) {
            for (i in 0 until frames * channels) {
                val v = ((raw[si + 1].toInt() shl 8) or (raw[si].toInt() and 0xFF)).toShort().toInt()
                out[di++] = v / 32768f
                si += 2
            }
        } else if (bits == 24) {
            for (i in 0 until frames * channels) {
                var v = (raw[si].toInt() and 0xFF) or ((raw[si + 1].toInt() and 0xFF) shl 8) or (raw[si + 2].toInt() shl 16)
                if (v and 0x800000 != 0) v = v or -0x1000000
                out[di++] = v / 8388608f
                si += 3
            }
        } else {
            for (i in 0 until frames * channels) {
                val u = (raw[si].toInt() and 0xFF) or
                    ((raw[si + 1].toInt() and 0xFF) shl 8) or
                    ((raw[si + 2].toInt() and 0xFF) shl 16) or
                    (raw[si + 3].toInt() shl 24)
                out[di++] = if (ff) {
                    Float.fromBits(u).let { if (it.isNaN()) 0f else it.coerceIn(-1f, 1f) }
                } else {
                    u.toFloat() / 2147483648f
                }
                si += 4
            }
        }
        return out
    }

    override fun close() {
        if (closed) return
        closed = true
        if (owned) try { input.close() } catch (_: Throwable) { }
    }
}

class WavInfo(val sampleRate: Int, val channels: Int, val bits: Int, val isFloat: Boolean, val dataBytes: Long, val dataStart: Long)

object PcmUtil {
    fun le16(b: ByteArray, off: Int): Int = (b[off].toInt() and 0xFF) or ((b[off + 1].toInt() and 0xFF) shl 8)
    fun le32(b: ByteArray, off: Int): Long =
        (b[off].toLong() and 0xFF) or
            ((b[off + 1].toLong() and 0xFF) shl 8) or
            ((b[off + 2].toLong() and 0xFF) shl 16) or
            ((b[off + 3].toLong() and 0xFF) shl 24)

    fun parseWavStream(s: InputStream): WavInfo {
        val head = ByteArray(12)
        readFullyOrThrow(s, head)
        if (String(head, 0, 4, Charsets.US_ASCII) != "RIFF" || String(head, 8, 4, Charsets.US_ASCII) != "WAVE") {
            throw IllegalStateException("不是有效的 WAV 文件")
        }
        var channels = 1
        var rate = 48000
        var bits = 16
        var isFloat = false
        var dataSize = -1L
        var dataStart = 0L
        var pos = 12L
        val ch = ByteArray(8)
        var guard = 0
        while (guard++ < 64) {
            if (!readFully(s, ch)) break
            pos += 8
            val id = String(ch, 0, 4, Charsets.US_ASCII)
            val size = le32(ch, 4)
            if (id == "fmt ") {
                if (size < 16 || size > 4096) throw IllegalStateException("WAV fmt 块无效")
                val fmt = ByteArray(size.toInt())
                if (!readFully(s, fmt)) throw IllegalStateException("WAV fmt 块不完整")
                pos += size
                val tag = le16(fmt, 0)
                channels = le16(fmt, 2).coerceAtLeast(1)
                rate = le32(fmt, 4).toInt().coerceAtLeast(4000)
                bits = le16(fmt, 14).coerceAtLeast(8)
                isFloat = tag == 3 || (bits == 32 && tag != 1)
                if (size % 2L == 1L) { skipFully(s, 1); pos += 1 }
            } else if (id == "data") {
                dataSize = size
                dataStart = pos
                break
            } else {
                val toSkip = size + (size and 1L)
                if (size < 0 || toSkip > 512L * 1024 * 1024) throw IllegalStateException("WAV 数据块过大")
                skipFully(s, toSkip)
                pos += toSkip
            }
        }
        if (dataSize < 0) throw IllegalStateException("WAV 文件缺少 data 块")
        return WavInfo(rate, channels, bits, isFloat, dataSize, dataStart)
    }

    private fun readFully(s: InputStream, buf: ByteArray): Boolean {
        var got = 0
        while (got < buf.size) {
            val n = try { s.read(buf, got, buf.size - got) } catch (_: Throwable) { -1 }
            if (n < 0) return false
            got += n
        }
        return true
    }

    private fun readFullyOrThrow(s: InputStream, buf: ByteArray) {
        if (!readFully(s, buf)) throw IllegalStateException("文件头不完整")
    }

    private fun skipFully(s: InputStream, count: Long): Boolean {
        var left = count
        val scratch = ByteArray(8192)
        while (left > 0) {
            val want = min(left, scratch.size.toLong()).toInt()
            val n = try { s.read(scratch, 0, want) } catch (_: Throwable) { -1 }
            if (n < 0) return false
            left -= n
        }
        return true
    }
}

// ===========================================================================
// Compressed decode -> temp 16-bit PCM
// ===========================================================================

data class DecodedInfo(val sampleRate: Int, val channels: Int, val frames: Long)

object CompressedDecoder {
    fun decodeToTempPcm16(ctx: Context, uri: String, file: File?, outFile: File): DecodedInfo {
        val extractor = MediaExtractor()
        try {
            if (uri.isNotBlank()) {
                extractor.setDataSource(ctx, Uri.parse(uri), null)
            } else if (file != null) {
                extractor.setDataSource(file.absolutePath)
            } else {
                throw IllegalStateException("找不到音频文件")
            }
            var trackIndex = -1
            var format: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                val mime = f.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("audio/")) {
                    trackIndex = i
                    format = f
                    break
                }
            }
            if (trackIndex < 0 || format == null) throw IllegalStateException("压缩音频中没有可解码的音轨")
            extractor.selectTrack(trackIndex)
            val mime = format.getString(MediaFormat.KEY_MIME)!!
            var rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var ch = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
            val codec = MediaCodec.createDecoderByType(mime)
            codec.configure(format, null, null, 0)
            codec.start()
            val info = MediaCodec.BufferInfo()
            var totalFrames = 0L
            var inEos = false
            var outEos = false
            var guard = 0
            val out = FileOutputStream(outFile)
            try {
                while (!outEos && guard++ < 2_000_000) {
                    if (!inEos) {
                        val inIdx = codec.dequeueInputBuffer(10_000)
                        if (inIdx >= 0) {
                            val ib = codec.getInputBuffer(inIdx)
                            if (ib == null) {
                                codec.queueInputBuffer(inIdx, 0, 0, 0, 0)
                            } else {
                                val sz = extractor.readSampleData(ib, 0)
                                if (sz < 0) {
                                    codec.queueInputBuffer(inIdx, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                    inEos = true
                                } else {
                                    codec.queueInputBuffer(inIdx, 0, sz, extractor.sampleTime, 0)
                                    extractor.advance()
                                }
                            }
                        }
                    }
                    val outIdx = codec.dequeueOutputBuffer(info, 10_000)
                    when {
                        outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            val of = codec.outputFormat
                            rate = of.getInteger(MediaFormat.KEY_SAMPLE_RATE, rate)
                            ch = of.getInteger(MediaFormat.KEY_CHANNEL_COUNT, ch).coerceAtLeast(1)
                        }
                        outIdx >= 0 -> {
                            val ob = codec.getOutputBuffer(outIdx)
                            if (ob != null && info.size > 0) {
                                ob.position(info.offset)
                                ob.limit(info.offset + info.size)
                                val arr = ByteArray(info.size)
                                ob.get(arr)
                                out.write(arr)
                                totalFrames += info.size / (2 * ch)
                            }
                            codec.releaseOutputBuffer(outIdx, false)
                            if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) outEos = true
                        }
                        else -> {
                            if (inEos && outIdx == MediaCodec.INFO_TRY_AGAIN_LATER) {
                                // Wait next loop; guard prevents infinite loop.
                            }
                        }
                    }
                }
            } finally {
                try { out.flush() } catch (_: Throwable) { }
                try { out.close() } catch (_: Throwable) { }
                try { codec.stop() } catch (_: Throwable) { }
                try { codec.release() } catch (_: Throwable) { }
            }
            return DecodedInfo(rate, ch, totalFrames)
        } finally {
            try { extractor.release() } catch (_: Throwable) { }
        }
    }
}

class OpenedPcmSource(val source: PcmFloatSource, private val temp: File? = null) {
    fun close() {
        try { source.close() } catch (_: Throwable) { }
        if (temp != null) try { temp.delete() } catch (_: Throwable) { }
    }
}

object SourceOpener {
    fun open(
        ctx: Context,
        uri: String,
        file: File?,
        container: String,
        sampleRate: Int,
        channels: Int,
        bitDepth: Int,
        tempDir: File,
    ): OpenedPcmSource {
        tempDir.mkdirs()
        when (container.lowercase()) {
            "wav" -> {
                val raw = openRaw(ctx, uri, file)
                val buffered = BufferedInputStream(raw, 65536)
                val info = PcmUtil.parseWavStream(buffered)
                return OpenedPcmSource(StreamFloatSource(buffered, info.sampleRate, info.channels, info.bits, info.isFloat, info.dataBytes))
            }
            "pcm" -> {
                val raw = openRaw(ctx, uri, file)
                return OpenedPcmSource(StreamFloatSource(raw, sampleRate, channels.coerceAtLeast(1), bitDepth, bitDepth >= 32))
            }
            "flac", "m4a", "ogg", "mp3", "aac", "wav-compressed",
            "mp4", "m4v", "mov", "mkv", "webm", "3gp", "3g2", "avi", "ts", "flv", "wmv", "video", "wma", "amr" -> {
                val tmp = File(tempDir, "dec_${UUID.randomUUID()}.pcm")
                val di = CompressedDecoder.decodeToTempPcm16(ctx, uri, file, tmp)
                val stream = FileInputStream(tmp)
                return OpenedPcmSource(StreamFloatSource(stream, di.sampleRate, di.channels, 16, false, tmp.length()), tmp)
            }
            else -> throw IllegalStateException("不支持读取的格式：$container")
        }
    }

    private fun openRaw(ctx: Context, uri: String, file: File?): InputStream {
        return if (uri.isNotBlank()) {
            ctx.contentResolver.openInputStream(Uri.parse(uri)) ?: throw IllegalStateException("无法读取音频文件")
        } else {
            val f = file ?: throw IllegalStateException("音频文件不存在")
            if (!f.exists()) throw IllegalStateException("音频文件不存在")
            FileInputStream(f)
        }
    }
}

// ===========================================================================
// Streaming adapters, DSP processing and packing
// ===========================================================================

class LinearResampler(private val srcRate: Int, private val dstRate: Int, private val channels: Int) {
    private var tail = FloatArray(0)
    private var tailFrames = 0
    private var pos = 0.0

    fun process(input: FloatArray, inFrames: Int): FloatArray {
        if (inFrames <= 0) return FloatArray(0)
        if (srcRate == dstRate) return input
        val combined = FloatArray((tailFrames + inFrames) * channels)
        System.arraycopy(tail, 0, combined, 0, tailFrames * channels)
        System.arraycopy(input, 0, combined, tailFrames * channels, inFrames * channels)
        val n = tailFrames + inFrames
        val out = ArrayList<Float>(max(16, (n * dstRate / srcRate + 2) * channels))
        val ratio = srcRate.toDouble() / dstRate.toDouble()
        var p = pos
        while (p + 1.0 < n) {
            val i = p.toInt()
            val frac = (p - i).toFloat()
            val a = i * channels
            val b = a + channels
            for (c in 0 until channels) {
                out.add(combined[a + c] * (1f - frac) + combined[b + c] * frac)
            }
            p += ratio
        }
        val drop = min(p.toInt(), n - 1)
        tailFrames = n - drop
        tail = FloatArray(tailFrames * channels)
        System.arraycopy(combined, drop * channels, tail, 0, tailFrames * channels)
        pos = p - drop
        val arr = FloatArray(out.size)
        for (i in out.indices) arr[i] = out[i]
        return arr
    }

    fun flush(): FloatArray {
        if (srcRate == dstRate || tailFrames <= 0) return FloatArray(0)
        val out = ArrayList<Float>()
        val ratio = srcRate.toDouble() / dstRate.toDouble()
        var p = pos
        var guard = 0
        while (p < tailFrames && guard++ < 100000) {
            val i = min(p.toInt(), tailFrames - 1)
            val frac = (p - i).toFloat()
            val j = min(i + 1, tailFrames - 1)
            for (c in 0 until channels) {
                out.add(tail[i * channels + c] * (1f - frac) + tail[j * channels + c] * frac)
            }
            p += ratio
        }
        tail = FloatArray(0)
        tailFrames = 0
        pos = 0.0
        val arr = FloatArray(out.size)
        for (i in out.indices) arr[i] = out[i]
        return arr
    }
}

/** Adapts a source to target rate/channels and exposes a block reader. */
class PcmAdapter(
    private val opened: OpenedPcmSource,
    targetRate: Int,
    targetChannels: Int,
) {
    private val src = opened.source
    val sampleRate: Int = targetRate
    val channels: Int = targetChannels
    private val resampler = LinearResampler(src.sampleRate, targetRate, src.channels)
    private var pending = FloatArray(0)
    private var pendingFrames = 0
    private var eof = false
    private var closed = false

    private fun convertChannels(srcData: FloatArray, frames: Int): FloatArray {
        if (src.channels == channels) return srcData
        val out = FloatArray(frames * channels)
        if (src.channels == 1 && channels == 2) {
            for (i in 0 until frames) {
                val v = srcData[i]
                out[i * 2] = v
                out[i * 2 + 1] = v
            }
        } else if (src.channels >= 2 && channels == 1) {
            for (i in 0 until frames) {
                var sum = 0f
                for (c in 0 until src.channels) sum += srcData[i * src.channels + c]
                out[i] = sum / src.channels
            }
        } else {
            for (i in 0 until frames) {
                for (c in 0 until channels) {
                    out[i * channels + c] = srcData[i * src.channels + min(c, src.channels - 1)]
                }
            }
        }
        return out
    }

    private fun append(data: FloatArray, frames: Int) {
        if (frames <= 0) return
        val combined = FloatArray((pendingFrames + frames) * channels)
        System.arraycopy(pending, 0, combined, 0, pendingFrames * channels)
        System.arraycopy(data, 0, combined, pendingFrames * channels, frames * channels)
        pending = combined
        pendingFrames += frames
    }

    fun read(maxFrames: Int): FloatArray? {
        if (closed) return null
        while (pendingFrames < maxFrames && !eof) {
            val chunk = src.read(2048)
            if (chunk == null || chunk.isEmpty()) {
                eof = true
                val flushed = resampler.flush()
                if (flushed.isNotEmpty()) {
                    val srcFrames = flushed.size / src.channels
                    val conv = convertChannels(flushed, srcFrames)
                    append(conv, conv.size / channels)
                }
                break
            }
            val srcFrames = chunk.size / src.channels
            val converted = convertChannels(chunk, srcFrames)
            val resampled = resampler.process(converted, srcFrames)
            append(resampled, resampled.size / channels)
        }
        if (pendingFrames <= 0) return null
        val take = min(maxFrames, pendingFrames)
        val out = FloatArray(take * channels)
        System.arraycopy(pending, 0, out, 0, take * channels)
        val leftFrames = pendingFrames - take
        if (leftFrames > 0) {
            val left = FloatArray(leftFrames * channels)
            System.arraycopy(pending, take * channels, left, 0, left.size)
            pending = left
        } else {
            pending = FloatArray(0)
        }
        pendingFrames = leftFrames
        return out
    }

    fun close() {
        if (closed) return
        closed = true
        opened.close()
    }
}

class AudioEffectConfig(
    val gainEnabled: Boolean = false,
    val gainDb: Double = 0.0,
    val denoiseEnabled: Boolean = false,
    val lowCutEnabled: Boolean = false,
    val lowCutHz: Double = 80.0,
    val limiterEnabled: Boolean = false,
)

/** Streaming genuine DSP: low-cut biquad -> downward expander noise gate -> gain -> peak limiter. */
class AudioEffectChain(private val cfg: AudioEffectConfig, private val sampleRate: Int, private val channels: Int) {
    private val b0: Float
    private val b1: Float
    private val b2: Float
    private val a1: Float
    private val a2: Float
    private val x1 = FloatArray(channels)
    private val x2 = FloatArray(channels)
    private val y1 = FloatArray(channels)
    private val y2 = FloatArray(channels)
    private val gainLin: Float = 10.0.pow(cfg.gainDb / 20.0).toFloat()
    private var gateGain = 1f
    private val gateThreshold = 10.0.pow(-42.0 / 20.0).toFloat()
    private val ceiling = 10.0.pow(-1.0 / 20.0).toFloat()

    init {
        val fc = cfg.lowCutHz.coerceIn(20.0, 400.0)
        val w0 = 2.0 * Math.PI * fc / sampleRate
        val cosW = Math.cos(w0)
        val alpha = Math.sin(w0) / (2.0 * 0.707)
        val a0 = 1.0 + alpha
        b0 = ((1.0 + cosW) / 2.0 / a0).toFloat()
        b1 = (-(1.0 + cosW) / a0).toFloat()
        b2 = ((1.0 + cosW) / 2.0 / a0).toFloat()
        a1 = (-2.0 * cosW / a0).toFloat()
        a2 = ((1.0 - alpha) / a0).toFloat()
    }

    fun process(data: FloatArray, frames: Int) {
        if (frames <= 0) return
        if (cfg.lowCutEnabled) {
            for (i in 0 until frames) {
                for (c in 0 until channels) {
                    val x = data[i * channels + c]
                    val y = b0 * x + b1 * x1[c] + b2 * x2[c] - a1 * y1[c] - a2 * y2[c]
                    x2[c] = x1[c]; x1[c] = x
                    y2[c] = y1[c]; y1[c] = y
                    data[i * channels + c] = y
                }
            }
        }
        if (cfg.denoiseEnabled) {
            // Downward expander / noise gate driven by per-frame RMS envelope.
            for (i in 0 until frames) {
                var sum = 0.0
                for (c in 0 until channels) {
                    val v = data[i * channels + c].toDouble()
                    sum += v * v
                }
                val rms = sqrt(sum / channels).toFloat()
                val target = if (rms < gateThreshold) {
                    max(0.05f, (rms / gateThreshold).pow(1.6f))
                } else 1f
                val coeff = if (target < gateGain) 0.004f else 0.03f
                gateGain += (target - gateGain) * coeff
                for (c in 0 until channels) data[i * channels + c] *= gateGain
            }
        }
        if (cfg.gainEnabled) {
            for (i in 0 until frames * channels) data[i] *= gainLin
        }
        if (cfg.limiterEnabled) {
            for (i in 0 until frames * channels) {
                val v = data[i]
                if (v > ceiling) data[i] = ceiling
                else if (v < -ceiling) data[i] = -ceiling
            }
        }
    }
}

object PcmPacker {
    fun pack(samples: FloatArray, frames: Int, channels: Int, bits: Int, float: Boolean): ByteArray {
        val n = frames * channels
        val bps = if (bits == 24) 3 else bits / 8
        val out = ByteArray(n * bps)
        var o = 0
        for (i in 0 until n) {
            val s = if (samples[i].isNaN()) 0f else samples[i].coerceIn(-1f, 1f)
            if (bits == 16) {
                val v = (s * 32767f).toInt().coerceIn(-32768, 32767)
                out[o++] = (v and 0xFF).toByte()
                out[o++] = ((v shr 8) and 0xFF).toByte()
            } else if (bits == 24) {
                val v = (s * 8388607f).toInt().coerceIn(-8388608, 8388607)
                out[o++] = (v and 0xFF).toByte()
                out[o++] = ((v shr 8) and 0xFF).toByte()
                out[o++] = ((v shr 16) and 0xFF).toByte()
            } else {
                val bitsInt = if (float) java.lang.Float.floatToIntBits(s) else {
                    val v = (s.toDouble() * 2147483647.0).toLong().coerceIn(-2147483648L, 2147483647L)
                    v.toInt()
                }
                out[o++] = (bitsInt and 0xFF).toByte()
                out[o++] = ((bitsInt shr 8) and 0xFF).toByte()
                out[o++] = ((bitsInt shr 16) and 0xFF).toByte()
                out[o++] = ((bitsInt shr 24) and 0xFF).toByte()
            }
        }
        return out
    }
}

// ===========================================================================
// Waveform peaks
// ===========================================================================

object WaveformUtil {
    fun peaksFromSource(opened: OpenedPcmSource, maxBuckets: Int = 800): List<Double> {
        val src = opened.source
        val rate = src.sampleRate.coerceAtLeast(1)
        val framesPerBucket = max(1, rate / 20) // 50 ms per stored peak
        val raw = ArrayList<Float>()
        var bucketPeak = 0f
        var bucketFrames = 0
        var overallPeak = 0f
        while (true) {
            val block = src.read(2048) ?: break
            val frames = block.size / src.channels
            for (i in 0 until frames) {
                var framePeak = 0f
                for (c in 0 until src.channels) {
                    val a = abs(block[i * src.channels + c])
                    if (a > framePeak) framePeak = a
                }
                if (framePeak > bucketPeak) bucketPeak = framePeak
                bucketFrames++
                if (bucketFrames >= framesPerBucket) {
                    raw.add(bucketPeak)
                    if (bucketPeak > overallPeak) overallPeak = bucketPeak
                    bucketPeak = 0f
                    bucketFrames = 0
                }
            }
        }
        if (bucketFrames > 0) {
            raw.add(bucketPeak)
            if (bucketPeak > overallPeak) overallPeak = bucketPeak
        }
        if (raw.isEmpty()) return emptyList()
        val down = ArrayList<Double>(maxBuckets)
        if (raw.size <= maxBuckets) {
            for (v in raw) down.add(v.toDouble())
        } else {
            val step = raw.size.toDouble() / maxBuckets
            for (i in 0 until maxBuckets) {
                val from = (i * step).toInt()
                val to = min(raw.size, max(1, min(raw.size, ((i + 1) * step).toInt())))
                var m = 0f
                for (j in from until to) if (raw[j] > m) m = raw[j]
                down.add(m.toDouble())
            }
        }
        val norm = if (overallPeak > 0.0005f) overallPeak else 1f
        return down.map { (it / norm).coerceIn(0.0, 1.0) }
    }

    fun peaksFromManifestArray(arr: org.json.JSONArray?): List<Double> {
        if (arr == null) return emptyList()
        val out = ArrayList<Double>(arr.length())
        for (i in 0 until arr.length()) {
            out.add(arr.optDouble(i, 0.0).coerceIn(0.0, 1.0))
        }
        return out
    }
}

// ===========================================================================
// Export pipeline
// ===========================================================================

data class ExportRequest(
    val mode: String,
    val trackIds: List<String>,
    val container: String,
    val sampleRate: Int,
    val bitDepth: Int,
    val bitrateKbps: Int,
    val channels: Int,
    val effects: AudioEffectConfig,
)

object AudioExporter {
    fun parseOptions(args: Map<String, Any?>): ExportRequest {
        val trackIds = (args["trackIds"] as? List<*>)?.mapNotNull { it?.toString() }?.distinct() ?: emptyList()
        val container = ((args["container"] as? String) ?: "wav").lowercase()
        val rate = ((args["sampleRate"] as? Number)?.toInt()) ?: 48000
        val bits = ((args["bitDepth"] as? Number)?.toInt()) ?: 24
        val bitrate = ((args["bitrateKbps"] as? Number)?.toInt()) ?: 128
        val ch = ((args["channels"] as? Number)?.toInt())?.coerceIn(1, 2) ?: 1
        val mode = ((args["mode"] as? String) ?: "tracks").lowercase()
        if (container !in listOf("wav", "flac", "pcm", "m4a", "aac", "mp3", "ogg")) throw IllegalStateException("不支持的导出格式：$container")
        if (rate < 8000 || rate > 192000) throw IllegalStateException("导出采样率超出范围（8–192 kHz）")
        if (container == "ogg" && rate != 48000) throw IllegalStateException("Opus (.ogg) 固定以 48 kHz 采样，请选择 48 kHz")
        if (container == "wav" && bits !in listOf(16, 24)) throw IllegalStateException("WAV 仅支持 16 / 24-bit")
        if (container == "flac" && bits != 16) throw IllegalStateException("FLAC 仅支持 16-bit")
        if (container in listOf("m4a", "aac", "mp3", "ogg") && bits != 16) throw IllegalStateException("有损格式固定 16-bit 编码")
        if (container == "mp3" && rate !in listOf(8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000)) throw IllegalStateException("MP3 支持 8 / 11.025 / 12 / 16 / 22.05 / 24 / 32 / 44.1 / 48 kHz")
        if (container == "aac" && rate !in listOf(8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000, 64000, 88200, 96000)) throw IllegalStateException("AAC 采样率不受支持，请改用 8–96 kHz 的常用采样率")
        if (container == "mp3" && bitrate !in 8..320) throw IllegalStateException("MP3 码率范围 8–320 kbps")
        if (container == "pcm" && bits !in listOf(16, 24, 32)) throw IllegalStateException("RAW 仅支持 16 / 24 / 32-bit")
        if (trackIds.isEmpty()) throw IllegalStateException("请至少选择 1 条分轨")
        val fx = args["effects"] as? Map<*, *> ?: emptyMap<String, Any?>()
        val effects = AudioEffectConfig(
            gainEnabled = fx["gainEnabled"] == true,
            gainDb = ((fx["gainDb"] as? Number)?.toDouble() ?: 0.0).coerceIn(-36.0, 36.0),
            denoiseEnabled = fx["denoiseEnabled"] == true,
            lowCutEnabled = fx["lowCutEnabled"] == true,
            lowCutHz = ((fx["lowCutHz"] as? Number)?.toDouble() ?: 80.0).coerceIn(20.0, 300.0),
            limiterEnabled = fx["limiterEnabled"] == true,
        )
        return ExportRequest(mode, trackIds, container, rate, bits, bitrate, ch, effects)
    }

    private fun extFor(container: String): String = when (container) {
        "pcm" -> "pcm"
        else -> container
    }

    private fun mimeFor(container: String): String = when (container) {
        "wav" -> "audio/wav"
        "flac" -> "audio/flac"
        "m4a" -> "audio/mp4"
        "aac" -> "audio/aac"
        "mp3" -> "audio/mpeg"
        "ogg" -> "audio/ogg"
        else -> "application/octet-stream"
    }

    private fun writerFor(file: File, container: String, rate: Int, channels: Int, bits: Int, bitrate: Int): BaseTrackFileWriter {
        return when (container) {
            "wav" -> WavFileWriter(file, rate, channels, AudioMath.encodingForBitDepth(bits))
            "pcm" -> RawPcmFileWriter(file, rate, channels, AudioMath.encodingForBitDepth(bits))
            "flac" -> FlacTrackFileWriter(file, rate, channels)
            "m4a" -> AacM4aFileWriter(file, rate, channels, bitrate)
            "aac" -> AacAdtsFileWriter(file, rate, channels, bitrate)
            "mp3" -> Mp3FileWriter(file, rate, channels, bitrate)
            "ogg" -> OpusOggFileWriter(file, 48000, channels, bitrate)
            else -> throw IllegalStateException("未知导出格式：$container")
        }
    }

    private fun writerBits(container: String, requestedBits: Int): Int = when (container) {
        "flac", "m4a", "aac", "mp3", "ogg" -> 16
        else -> requestedBits
    }

    private fun saveToDownloads(ctx: Context, relativeDir: String, name: String, mime: String, src: File): Pair<String, Long> {
        val resolver = ctx.contentResolver
        if (Build.VERSION.SDK_INT >= 29) {
            val relPath = "${Environment.DIRECTORY_DOWNLOADS}/$relativeDir"
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.MIME_TYPE, mime)
                put(MediaStore.Downloads.RELATIVE_PATH, relPath)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri: Uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("无法在系统“下载”目录创建导出文件")
            var total = 0L
            try {
                val out = resolver.openOutputStream(uri) ?: throw IllegalStateException("无法写入系统下载目录")
                out.use { os -> FileInputStream(src).use { input -> total = input.copyTo(os) } }
                resolver.update(uri, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null)
                return "Download/$relativeDir/$name" to total
            } catch (t: Throwable) {
                try { resolver.delete(uri, null, null) } catch (_: Throwable) { }
                throw t
            }
        } else {
            @Suppress("DEPRECATION")
            val base = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "$relativeDir")
            base.mkdirs()
            val dst = File(base, name)
            FileInputStream(src).use { input -> FileOutputStream(dst).use { input.copyTo(it) } }
            return "Download/$relativeDir/$name" to dst.length()
        }
    }

    private fun sanitize(input: String, fallback: String, maxLen: Int = 48): String {
        var s = input.trim().replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001F]"), "-")
        s = s.replace(Regex("\\s+"), " ").trim('.', ' ')
        if (s.isBlank()) s = fallback
        if (s.length > maxLen) s = s.take(maxLen).trim()
        return s.ifBlank { fallback }
    }

    private fun uniqueExportFolder(ctx: Context, base: String): String {
        var candidate = base
        var n = 2
        val root = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "声镜/导出")
        while (File(root, candidate).exists()) {
            candidate = "$base-$n"
            n++
        }
        return candidate
    }

    private data class SourceRef(val id: String, val name: String, val uri: String, val file: File?, val container: String, val rate: Int, val channels: Int, val bits: Int)

    fun export(ctx: Context, manifest: org.json.JSONObject, rawArgs: Map<String, Any?>): Map<String, Any?> {
        val req = parseOptions(rawArgs)
        val tracksArr = manifest.optJSONArray("tracks") ?: org.json.JSONArray()
        val all = HashMap<String, SourceRef>()
        for (i in 0 until tracksArr.length()) {
            val o = tracksArr.optJSONObject(i) ?: continue
            val path = o.optString("downloadPath")
            val file = if (path.isNotBlank()) {
                val rel = path.removePrefix("Download/").removePrefix("/")
                @Suppress("DEPRECATION")
                val f = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), rel)
                if (f.exists()) f else null
            } else null
            val ref = SourceRef(
                id = o.optString("id"),
                name = o.optString("name", "分轨"),
                uri = o.optString("downloadUri"),
                file = file,
                container = o.optString("container", "wav"),
                rate = o.optInt("sampleRate", 48000),
                channels = o.optInt("channels", 1).coerceAtLeast(1),
                bits = o.optInt("bitDepth", 16),
            )
            all[ref.id] = ref
        }
        val selected = req.trackIds.mapNotNull { all[it] }
        if (selected.isEmpty()) throw IllegalStateException("找不到所选分轨的源文件")
        val title = sanitize(manifest.optString("title", "录音"), "录音", 30)
        val stamp = java.text.SimpleDateFormat("yyyyMMdd_HHmmss", java.util.Locale.US).format(java.util.Date())
        val folder = uniqueExportFolder(ctx, "$title-导出-$stamp")
        val relDir = "声镜/导出/$folder"
        val tmpDir = File(ctx.cacheDir, "export_tmp").apply { mkdirs() }
        val outputs = ArrayList<Map<String, Any?>>()
        val targetBits = writerBits(req.container, req.bitDepth)
        val targetRate = if (req.container == "ogg") 48000 else req.sampleRate
        val manifestFiles = org.json.JSONArray()

        try {
            if (req.mode == "mix") {
                val adapters = selected.map { ref ->
                    val opened = SourceOpener.open(ctx, ref.uri, ref.file, ref.container, ref.rate, ref.channels, ref.bits, tmpDir)
                    PcmAdapter(opened, targetRate, req.channels)
                }
                val fx = AudioEffectChain(req.effects, targetRate, req.channels)
                val tmpOut = File(tmpDir, "mix_${UUID.randomUUID()}.${extFor(req.container)}")
                val writer = writerFor(tmpOut, req.container, targetRate, req.channels, targetBits, req.bitrateKbps)
                val bufFrames = 2048
                var eofCount = 0
                val active = BooleanArray(adapters.size) { true }
                while (eofCount < adapters.size) {
                    var mixed: FloatArray? = null
                    for (i in adapters.indices) {
                        if (!active[i]) continue
                        val block = adapters[i].read(bufFrames)
                        if (block == null) {
                            active[i] = false
                            eofCount++
                            continue
                        }
                        if (mixed == null) mixed = FloatArray(block.size)
                        for (j in block.indices) mixed[j] += block[j]
                    }
                    if (mixed == null || mixed.isEmpty()) continue
                    val frames = mixed.size / req.channels
                    fx.process(mixed, frames)
                    val bytes = PcmPacker.pack(mixed, frames, req.channels, targetBits, targetBits == 32 && req.container == "pcm")
                    writer.writePcm(bytes, 0, bytes.size)
                }
                writer.finish()
                adapters.forEach { it.close() }
                val outName = "${title}_混音导出_${req.container}_${targetBits}bit.${extFor(req.container)}"
                val saved = saveToDownloads(ctx, relDir, outName, mimeFor(req.container), tmpOut)
                outputs.add(mapOf("name" to outName, "path" to saved.first, "bytes" to saved.second))
                try { tmpOut.delete() } catch (_: Throwable) { }
            } else {
                var seq = 0
                for (ref in selected) {
                    seq++
                    val opened = SourceOpener.open(ctx, ref.uri, ref.file, ref.container, ref.rate, ref.channels, ref.bits, tmpDir)
                    val adapter = PcmAdapter(opened, targetRate, req.channels)
                    val fx = AudioEffectChain(req.effects, targetRate, req.channels)
                    val tmpOut = File(tmpDir, "trk_${seq}_${UUID.randomUUID()}.${extFor(req.container)}")
                    val writer = writerFor(tmpOut, req.container, targetRate, req.channels, targetBits, req.bitrateKbps)
                    try {
                        while (true) {
                            val block = adapter.read(2048) ?: break
                            val frames = block.size / req.channels
                            if (frames <= 0) break
                            fx.process(block, frames)
                            val bytes = PcmPacker.pack(block, frames, req.channels, targetBits, targetBits == 32 && req.container == "pcm")
                            writer.writePcm(bytes, 0, bytes.size)
                        }
                    } finally {
                        try { writer.finish() } catch (_: Throwable) { }
                        adapter.close()
                    }
                    val devPart = sanitize(ref.name, "轨道", 20)
                    val outName = "${title}_%02d_%s_导出_%s_%dbit.%s".format(java.util.Locale.US, seq, devPart, req.container, targetBits, extFor(req.container))
                    val saved = saveToDownloads(ctx, relDir, outName, mimeFor(req.container), tmpOut)
                    outputs.add(mapOf("name" to outName, "path" to saved.first, "bytes" to saved.second))
                    try { tmpOut.delete() } catch (_: Throwable) { }
                }
            }
            val meta = org.json.JSONObject()
            meta.put("ok", true)
            meta.put("folder", "Download/$relDir")
            meta.put("folderName", folder)
            meta.put("mode", req.mode)
            meta.put("container", req.container)
            meta.put("sampleRate", targetRate)
            meta.put("bitDepth", targetBits)
            meta.put("bitrateKbps", req.bitrateKbps)
            meta.put("channels", req.channels)
            meta.put("sourceTrackIds", org.json.JSONArray(req.trackIds))
            val fxObj = org.json.JSONObject()
            fxObj.put("gainEnabled", req.effects.gainEnabled)
            fxObj.put("gainDb", req.effects.gainDb)
            fxObj.put("denoiseEnabled", req.effects.denoiseEnabled)
            fxObj.put("lowCutEnabled", req.effects.lowCutEnabled)
            fxObj.put("lowCutHz", req.effects.lowCutHz)
            fxObj.put("limiterEnabled", req.effects.limiterEnabled)
            meta.put("effects", fxObj)
            for (o in outputs) {
                val f = org.json.JSONObject()
                f.put("name", o["name"])
                f.put("path", o["path"])
                f.put("bytes", o["bytes"])
                manifestFiles.put(f)
            }
            meta.put("files", manifestFiles)
            val metaTmp = File(tmpDir, "export_${UUID.randomUUID()}.json")
            metaTmp.writeText(meta.toString(2), Charsets.UTF_8)
            saveToDownloads(ctx, relDir, "export.json", "application/json", metaTmp)
            try { metaTmp.delete() } catch (_: Throwable) { }
            @Suppress("UNCHECKED_CAST")
            return mapOf(
                "ok" to true,
                "folder" to "Download/$relDir",
                "count" to outputs.size,
                "files" to outputs,
                "mode" to req.mode,
                "container" to req.container,
                "sampleRate" to targetRate,
                "bitDepth" to targetBits,
                "bitrateKbps" to req.bitrateKbps,
                "channels" to req.channels,
            )
        } finally {
            try { tmpDir.listFiles()?.forEach { if (it.isFile && it.name.startsWith("dec_")) it.delete() } } catch (_: Throwable) { }
        }
    }
}

// ===========================================================================
// Ear monitor (low-latency live loopback). Only feeds captured samples to the
// selected output; never modifies the recording.
// ===========================================================================

object EarMonitor {
    private var track: android.media.AudioTrack? = null
    private var rate: Int = 0
    private val lock = Any()

    fun configure(enabled: Boolean, sampleRate: Int) {
        synchronized(lock) {
            if (!enabled) {
                releaseLocked()
                return
            }
            if (track != null && rate == sampleRate) return
            releaseLocked()
            try {
                val minBuf = android.media.AudioTrack.getMinBufferSize(
                    sampleRate,
                    AudioFormat.CHANNEL_OUT_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                )
                if (minBuf <= 0) return
                val at = android.media.AudioTrack.Builder()
                    .setAudioAttributes(
                        android.media.AudioAttributes.Builder()
                            .setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                            .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SPEECH)
                            .build()
                    )
                    .setAudioFormat(
                        AudioFormat.Builder()
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setSampleRate(sampleRate)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                            .build()
                    )
                    .setBufferSizeInBytes(max(minBuf * 2, 2048))
                    .setTransferMode(android.media.AudioTrack.MODE_STREAM)
                    .setPerformanceMode(android.media.AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
                    .build()
                if (at.state != android.media.AudioTrack.STATE_INITIALIZED) {
                    try { at.release() } catch (_: Throwable) { }
                    return
                }
                at.play()
                track = at
                rate = sampleRate
            } catch (_: Throwable) {
                track = null
                rate = 0
            }
        }
    }

    fun isEnabled(): Boolean = synchronized(lock) { track != null }

    fun feed(buffer: ByteArray, length: Int, encoding: Int, channels: Int, sampleRate: Int) {
        val at = synchronized(lock) { if (track == null || rate != sampleRate) null else track }
        at ?: return
        try {
            val bps = AudioMath.bytesPerSample(encoding)
            val frames = length / (bps * channels)
            if (frames <= 0) return
            val out = ShortArray(frames)
            var si = 0
            for (i in 0 until frames) {
                var sum = 0.0
                for (c in 0 until channels) {
                    val v = when (encoding) {
                        AudioFormat.ENCODING_PCM_16BIT -> {
                            val s = ((buffer[si + 1].toInt() shl 8) or (buffer[si].toInt() and 0xFF)).toShort().toInt()
                            s / 32768.0
                        }
                        AudioFormat.ENCODING_PCM_24BIT_PACKED -> {
                            var x = (buffer[si].toInt() and 0xFF) or ((buffer[si + 1].toInt() and 0xFF) shl 8) or (buffer[si + 2].toInt() shl 16)
                            if (x and 0x800000 != 0) x = x or -0x1000000
                            x / 8388608.0
                        }
                        else -> {
                            val u = (buffer[si].toInt() and 0xFF) or
                                ((buffer[si + 1].toInt() and 0xFF) shl 8) or
                                ((buffer[si + 2].toInt() and 0xFF) shl 16) or
                                (buffer[si + 3].toInt() shl 24)
                            if (encoding == AudioFormat.ENCODING_PCM_FLOAT) Float.fromBits(u).toDouble().coerceIn(-1.0, 1.0)
                            else u.toDouble() / 2147483648.0
                        }
                    }
                    sum += v
                    si += bps
                }
                val v = (sum / channels * 32767.0).toInt().coerceIn(-32768, 32767)
                out[i] = v.toShort()
            }
            at.write(out, 0, out.size, android.media.AudioTrack.WRITE_NON_BLOCKING)
        } catch (_: Throwable) {
        }
    }

    fun release() {
        synchronized(lock) { releaseLocked() }
    }

    private fun releaseLocked() {
        try { track?.pause() } catch (_: Throwable) { }
        try { track?.flush() } catch (_: Throwable) { }
        try { track?.release() } catch (_: Throwable) { }
        track = null
        rate = 0
    }
}

// ===========================================================================
// Playback spectrum probe: decodes the active preview track once into a temp
// 16-bit PCM file so sliding-window playback can report a real FFT spectrum at
// any position (works for WAV / RAW / FLAC / M4A / OGG).
// ===========================================================================

class PlaybackProbe(ctx: Context, track: PlaybackTrack) {
    private val rate: Int
    private val channels: Int
    private val probeFile: File
    private val raf: java.io.RandomAccessFile
    private val frameBytes: Int

    init {
        val dir = File(ctx.cacheDir, "play_probe").apply { mkdirs() }
        try { dir.listFiles()?.forEach { if (it.isFile && it.name.startsWith("probe_")) it.delete() } } catch (_: Throwable) { }
        probeFile = File(dir, "probe_${System.currentTimeMillis()}.pcm")
        val tempDir = File(ctx.cacheDir, "play_probe_src").apply { mkdirs() }
        val opened = SourceOpener.open(ctx, track.uri, track.file, track.container, track.sampleRate, track.channels, track.bitDepth, tempDir)
        var r = opened.source.sampleRate
        var c = opened.source.channels
        try {
            FileOutputStream(probeFile).use { out ->
                while (true) {
                    val block = opened.source.read(2048) ?: break
                    val frames = block.size / c
                    if (frames <= 0) break
                    val bytes = PcmPacker.pack(block, frames, c, 16, false)
                    out.write(bytes)
                }
            }
        } finally {
            opened.close()
        }
        try { tempDir.listFiles()?.forEach { if (it.isFile && it.name.startsWith("dec_")) it.delete() } } catch (_: Throwable) { }
        rate = r
        channels = c
        frameBytes = c * 2
        raf = java.io.RandomAccessFile(probeFile, "r")
    }

    fun spectrumAt(positionMs: Long): List<Double> {
        return try {
            val frames = 2048
            val totalFrames = raf.length() / frameBytes
            if (totalFrames <= 0) return emptyList()
            var start = (positionMs * rate / 1000L) - frames / 2
            start = start.coerceIn(0L, max(0L, totalFrames - frames))
            val data = ByteArray(frames * frameBytes)
            raf.seek(start * frameBytes)
            var got = 0
            while (got < data.size) {
                val n = raf.read(data, got, data.size - got)
                if (n < 0) break
                got += n
            }
            if (got <= 0) return emptyList()
            val bins = 28
            val out = FloatArray(bins)
            SpectrumAnalyzer.analyze(data, got, AudioFormat.ENCODING_PCM_16BIT, rate, channels, out, out)
            out.map { ((it.coerceIn(0f, 1f)) * 100.0).toInt() / 100.0 }
        } catch (_: Throwable) {
            emptyList()
        }
    }

    fun release() {
        try { raf.close() } catch (_: Throwable) { }
        try { probeFile.delete() } catch (_: Throwable) { }
    }
}
