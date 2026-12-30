package com.chenglu.recorder

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.os.SystemClock
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min

/** PCM helpers shared by the capture loop, writers and diagnostics. */
object AudioMath {
    fun bytesPerSample(encoding: Int): Int = when (encoding) {
        AudioFormat.ENCODING_PCM_16BIT -> 2
        AudioFormat.ENCODING_PCM_24BIT_PACKED -> 3
        AudioFormat.ENCODING_PCM_32BIT, AudioFormat.ENCODING_PCM_FLOAT -> 4
        else -> throw IllegalArgumentException("unsupported encoding $encoding")
    }

    fun encodingForBitDepth(bits: Int): Int = when (bits) {
        16 -> AudioFormat.ENCODING_PCM_16BIT
        24 -> AudioFormat.ENCODING_PCM_24BIT_PACKED
        32 -> AudioFormat.ENCODING_PCM_FLOAT
        else -> throw IllegalArgumentException("unsupported bit depth $bits")
    }

    fun bitDepthForEncoding(encoding: Int): Int = when (encoding) {
        AudioFormat.ENCODING_PCM_16BIT -> 16
        AudioFormat.ENCODING_PCM_24BIT_PACKED -> 24
        AudioFormat.ENCODING_PCM_FLOAT, AudioFormat.ENCODING_PCM_32BIT -> 32
        else -> 16
    }

    fun encodingName(encoding: Int): String = when (encoding) {
        AudioFormat.ENCODING_PCM_16BIT -> "PCM_16BIT"
        AudioFormat.ENCODING_PCM_24BIT_PACKED -> "PCM_24BIT_PACKED"
        AudioFormat.ENCODING_PCM_FLOAT -> "PCM_FLOAT"
        AudioFormat.ENCODING_PCM_32BIT -> "PCM_32BIT"
        else -> "UNKNOWN_$encoding"
    }

    fun audioSourceName(source: Int): String = when (source) {
        android.media.MediaRecorder.AudioSource.UNPROCESSED -> "UNPROCESSED"
        android.media.MediaRecorder.AudioSource.VOICE_RECOGNITION -> "VOICE_RECOGNITION"
        android.media.MediaRecorder.AudioSource.CAMCORDER -> "CAMCORDER"
        android.media.MediaRecorder.AudioSource.MIC -> "MIC"
        android.media.MediaRecorder.AudioSource.VOICE_COMMUNICATION -> "VOICE_COMMUNICATION"
        else -> "SOURCE_$source"
    }

    /** Peak absolute sample value in 0..1 for a mono stream. */
    fun peakMono(buffer: ByteArray, length: Int, encoding: Int): Double {
        var peak = 0.0
        when (encoding) {
            AudioFormat.ENCODING_PCM_16BIT -> {
                var i = 0
                while (i + 1 < length) {
                    val s = ((buffer[i + 1].toInt() shl 8) or (buffer[i].toInt() and 0xFF)).toShort().toInt()
                    val a = abs(s) / 32768.0
                    if (a > peak) peak = a
                    i += 2
                }
            }
            AudioFormat.ENCODING_PCM_24BIT_PACKED -> {
                var i = 0
                while (i + 2 < length) {
                    var v = (buffer[i].toInt() and 0xFF) or ((buffer[i + 1].toInt() and 0xFF) shl 8) or (buffer[i + 2].toInt() shl 16)
                    if (v and 0x800000 != 0) v = v or -0x1000000
                    val a = abs(v) / 8388608.0
                    if (a > peak) peak = a
                    i += 3
                }
            }
            AudioFormat.ENCODING_PCM_FLOAT, AudioFormat.ENCODING_PCM_32BIT -> {
                val bb = ByteBuffer.wrap(buffer, 0, length).order(ByteOrder.LITTLE_ENDIAN)
                while (bb.remaining() >= 4) {
                    val v = bb.float.toDouble()
                    if (!v.isNaN()) {
                        val a = abs(v)
                        if (a > peak) peak = a
                    }
                }
            }
        }
        return min(1.0, peak)
    }

    /**
     * Deinterleaves a stereo byte block into two mono blocks. [dstL] and [dstR] must have
     * at least length/2 bytes. Returns bytes written per channel.
     */
    fun deinterleaveStereo(src: ByteArray, length: Int, encoding: Int, dstL: ByteArray, dstR: ByteArray): Int {
        val bps = bytesPerSample(encoding)
        val frames = length / (bps * 2)
        var si = 0
        var di = 0
        if (bps == 2) {
            for (f in 0 until frames) {
                dstL[di] = src[si]; dstL[di + 1] = src[si + 1]
                dstR[di] = src[si + 2]; dstR[di + 1] = src[si + 3]
                si += 4; di += 2
            }
        } else if (bps == 3) {
            for (f in 0 until frames) {
                dstL[di] = src[si]; dstL[di + 1] = src[si + 1]; dstL[di + 2] = src[si + 2]
                dstR[di] = src[si + 3]; dstR[di + 1] = src[si + 4]; dstR[di + 2] = src[si + 5]
                si += 6; di += 3
            }
        } else {
            for (f in 0 until frames) {
                dstL[di] = src[si]; dstL[di + 1] = src[si + 1]; dstL[di + 2] = src[si + 2]; dstL[di + 3] = src[si + 3]
                dstR[di] = src[si + 4]; dstR[di + 1] = src[si + 5]; dstR[di + 2] = src[si + 6]; dstR[di + 3] = src[si + 7]
                si += 8; di += 4
            }
        }
        return frames * bps
    }

    fun dbfs(linearPeak: Double): Double = if (linearPeak <= 0.0000005) -120.0 else 20.0 * log10(linearPeak)
}

/** Writes raw PCM with no container header at all. */
class RawPcmFileWriter(
    file: File,
    sampleRate: Int,
    channels: Int,
    encoding: Int,
) : BaseTrackFileWriter(file, sampleRate, channels, encoding) {
    private val out = FileOutputStream(file, false)
    private var closed = false

    override fun writePcm(buffer: ByteArray, offset: Int, length: Int) {
        if (length <= 0) return
        out.write(buffer, offset, length)
        bytesWritten += length
    }

    override fun finish() {
        if (closed) return
        closed = true
        try { out.flush() } finally { out.close() }
    }
}

/** Writes a standard RIFF/WAVE file, patching the header sizes when recording ends. */
class WavFileWriter(
    file: File,
    sampleRate: Int,
    channels: Int,
    encoding: Int,
) : BaseTrackFileWriter(file, sampleRate, channels, encoding) {
    private val raf = RandomAccessFile(file, "rw")
    private var closed = false
    private val bits = AudioMath.bitDepthForEncoding(encoding)
    private val isFloat = encoding == AudioFormat.ENCODING_PCM_FLOAT

    init {
        raf.setLength(0)
        raf.write(buildHeader(0L))
    }

    private fun buildHeader(dataBytes: Long): ByteArray {
        val blockAlign = channels * (bits / 8)
        val byteRate = sampleRate * blockAlign
        val bb = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
        bb.put("RIFF".toByteArray(Charsets.US_ASCII))
        bb.putInt((36L + dataBytes).coerceAtMost(0xFFFFFFFFL).toInt())
        bb.put("WAVE".toByteArray(Charsets.US_ASCII))
        bb.put("fmt ".toByteArray(Charsets.US_ASCII))
        bb.putInt(16)
        bb.putShort((if (isFloat) 3 else 1).toShort())
        bb.putShort(channels.toShort())
        bb.putInt(sampleRate)
        bb.putInt(byteRate)
        bb.putShort(blockAlign.toShort())
        bb.putShort(bits.toShort())
        bb.put("data".toByteArray(Charsets.US_ASCII))
        bb.putInt(dataBytes.coerceAtMost(0xFFFFFFFFL).toInt())
        return bb.array()
    }

    override fun writePcm(buffer: ByteArray, offset: Int, length: Int) {
        if (length <= 0) return
        raf.seek(44L + bytesWritten)
        raf.write(buffer, offset, length)
        bytesWritten += length
    }

    override fun finish() {
        if (closed) return
        closed = true
        try {
            // Patch RIFF size + data size without touching a single PCM byte.
            raf.seek(4L)
            raf.write(intLe(36L + bytesWritten))
            raf.seek(40L)
            raf.write(intLe(bytesWritten))
            raf.setLength(44L + bytesWritten)
            raf.close()
        } catch (_: Throwable) {
            try { raf.close() } catch (_: Throwable) {}
        }
    }

    private fun intLe(v: Long): ByteArray = byteArrayOf(
        (v and 0xFF).toByte(), ((v ushr 8) and 0xFF).toByte(),
        ((v ushr 16) and 0xFF).toByte(), ((v ushr 24) and 0xFF).toByte(),
    )
}

/**
 * Wraps Android's MediaCodec FLAC encoder. The encoder emits a native "fLaC" stream
 * whose STREAMINFO total-sample field is zero; we patch that 36-bit field at finish
 * so every produced .flac decodes with the exact duration. Samples are fed unchanged.
 */
class FlacTrackFileWriter(
    file: File,
    sampleRate: Int,
    channels: Int,
) : BaseTrackFileWriter(file, sampleRate, channels, AudioFormat.ENCODING_PCM_16BIT) {
    private val out = FileOutputStream(file, false)
    private val info = MediaCodec.BufferInfo()
    private val codec: MediaCodec
    private val frameBytes = channels * 2
    private var closed = false
    private var inputFrames = 0L
    private var eosDrained = false
    private var isEosQueued = false

    init {
        val c = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_FLAC)
        val fmt = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_FLAC, sampleRate, channels)
        fmt.setInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
        fmt.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 65536)
        c.configure(fmt, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        c.start()
        codec = c
    }

    private fun ptsUs(): Long = inputFrames * 1_000_000L / sampleRate

    override fun writePcm(buffer: ByteArray, offset: Int, length: Int) {
        var pos = offset
        val end = offset + length
        while (pos < end) {
            var inIdx = -1
            var tries = 0
            while (inIdx < 0 && tries < 100) {
                inIdx = codec.dequeueInputBuffer(2_000)
                if (inIdx < 0) drain(false)
                tries++
            }
            if (inIdx < 0) throw IllegalStateException("FLAC 编码器输入超时")
            val ib = codec.getInputBuffer(inIdx) ?: throw IllegalStateException("FLAC 编码器输入缓冲不可用")
            ib.clear()
            val capacity = ib.capacity()
            var chunk = min(end - pos, min(capacity, 16384))
            chunk -= chunk % frameBytes
            if (chunk <= 0) {
                codec.queueInputBuffer(inIdx, 0, 0, ptsUs(), 0)
                drain(false)
                continue
            }
            ib.put(buffer, pos, chunk)
            codec.queueInputBuffer(inIdx, 0, chunk, ptsUs(), 0)
            inputFrames += chunk / frameBytes
            bytesWritten += chunk
            pos += chunk
            drain(false)
        }
    }

    private fun drain(waitForEos: Boolean) {
        while (true) {
            val timeout = if (waitForEos) 10_000L else 0L
            val oi = codec.dequeueOutputBuffer(info, timeout)
            when {
                oi == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> continue
                oi == MediaCodec.INFO_TRY_AGAIN_LATER -> return
                oi < 0 -> continue
                else -> {
                    val ob = codec.getOutputBuffer(oi)
                    if (ob != null && info.size > 0) {
                        ob.position(info.offset)
                        ob.limit(info.offset + info.size)
                        val arr = ByteArray(info.size)
                        ob.get(arr)
                        out.write(arr)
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
            if (!isEosQueued) {
                var inIdx = -1
                var tries = 0
                while (inIdx < 0 && tries < 100) {
                    inIdx = codec.dequeueInputBuffer(2_000)
                    if (inIdx < 0) drain(false)
                    tries++
                }
                if (inIdx >= 0) {
                    codec.queueInputBuffer(inIdx, 0, 0, ptsUs(), MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                    isEosQueued = true
                }
            }
            val deadline = SystemClock.elapsedRealtime() + 4_000
            while (!eosDrained && SystemClock.elapsedRealtime() < deadline) drain(true)
            out.flush()
        } catch (_: Throwable) {
            // Keep whatever was already encoded; header patching below still runs.
        } finally {
            try { out.close() } catch (_: Throwable) {}
            try { codec.stop() } catch (_: Throwable) {}
            try { codec.release() } catch (_: Throwable) {}
            patchTotalSamples(file, inputFrames)
        }
    }

    companion object {
        /** Patches the 36-bit total-samples field inside the STREAMINFO metadata block. */
        fun patchTotalSamples(file: File, totalSamples: Long) {
            if (totalSamples <= 0 || !file.exists() || file.length() < 42) return
            try {
                RandomAccessFile(file, "rw").use { raf ->
                    val magic = ByteArray(4)
                    raf.readFully(magic)
                    if (String(magic, Charsets.US_ASCII) != "fLaC") return
                    val hdr = ByteArray(4)
                    raf.readFully(hdr)
                    val blockType = hdr[0].toInt() and 0x7F
                    val blockLen = ((hdr[1].toInt() and 0xFF) shl 16) or ((hdr[2].toInt() and 0xFF) shl 8) or (hdr[3].toInt() and 0xFF)
                    if (blockType != 0 || blockLen < 34) return
                    val streamInfoStart = 8L
                    raf.seek(streamInfoStart + 13)
                    val current = raf.readUnsignedByte()
                    val high4 = ((totalSamples ushr 32) and 0x0F).toInt()
                    raf.seek(streamInfoStart + 13)
                    raf.write((current and 0xF0) or high4)
                    raf.seek(streamInfoStart + 14)
                    raf.writeInt((totalSamples and 0xFFFFFFFFL).toInt())
                }
            } catch (_: Throwable) {
            }
        }
    }
}

abstract class BaseTrackFileWriter(
    val file: File,
    val sampleRate: Int,
    val channels: Int,
    val encoding: Int,
) {
    var bytesWritten: Long = 0L
        protected set

    abstract fun writePcm(buffer: ByteArray, offset: Int, length: Int)
    abstract fun finish()
}