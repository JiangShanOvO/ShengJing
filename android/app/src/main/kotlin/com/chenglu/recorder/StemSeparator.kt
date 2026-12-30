package com.chenglu.recorder

import android.content.Context
import android.media.AudioFormat
import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import java.io.File
import java.nio.FloatBuffer
import java.util.concurrent.Executors
import kotlin.math.min
import kotlin.math.roundToInt
import org.json.JSONObject

/**
 * 音源分离（HTDemucs 4-stem ONNX 端侧）。
 *
 * 模型 `htdemucs_fp16weights.onnx`（StemSplitio/htdemucs-onnx，in-graph 导出，权重 fp16、
 * 运行时 fp32）随 APK 分发，首次调用复制到 filesDir。输入固定 7.8 秒（343980 采样 @44.1kHz
 * 立体声），长音频按 stride=segment-overlap 分块 + 三角窗 overlap-add 流式写出 4 条 stem
 * （drums / bass / other / vocals）16-bit WAV，结果可直接导入为多轨工程。
 */
object StemModel {
    const val ASSET_NAME = "htdemucs_fp16weights.onnx"
    const val MODEL_FILE = "htdemucs_fp16weights_v1.onnx"
    const val SEGMENT = 343980          // 7.8s @ 44.1kHz
    const val OVERLAP = 85995           // 0.25 * segment
    const val STRIDE = SEGMENT - OVERLAP
    const val SAMPLE_RATE = 44100
    const val CHANNELS = 2
    val STEMS = arrayOf("drums", "bass", "other", "vocals")
    const val MAX_SECONDS = 360         // 最长 6 分钟，控制内存

    @Volatile private var env: OrtEnvironment? = null
    @Volatile private var session: OrtSession? = null

    @Synchronized
    fun ensureSession(context: Context): Pair<OrtEnvironment, OrtSession> {
        env?.let { e -> session?.let { s -> return e to s } }
        val modelFile = File(context.filesDir, MODEL_FILE)
        if (!modelFile.exists() || modelFile.length() < 1024L) {
            val tmp = File(context.filesDir, "$MODEL_FILE.tmp")
            if (tmp.exists()) tmp.delete()
            context.assets.open(ASSET_NAME).use { input ->
                tmp.outputStream().use { output -> input.copyTo(output, 1 shl 16) }
            }
            if (modelFile.exists()) modelFile.delete()
            if (!tmp.renameTo(modelFile)) {
                tmp.copyTo(modelFile, overwrite = true)
                tmp.delete()
            }
        }
        val e = OrtEnvironment.getEnvironment()
        val opts = OrtSession.SessionOptions()
        // 关键：htdemucs fp16 模型在 CPU 上启用图优化（BASIC/ALL_OPT）会把中间张量
        // 一次性物化，单块（7.8s）峰值内存飙到 ~6.7GB，真机必然 OOM 崩溃。
        // 实测关闭图优化后峰值降到 ~1.8GB（2 线程），推理结果完全一致，仅略慢
        // （~4.8s/块 ≈ 1.6x 实时，仍在可接受范围）。故强制 NO_OPT。
        opts.setOptimizationLevel(OrtSession.SessionOptions.OptLevel.NO_OPT)
        // 线程数固定 1：实测峰值 1 线程≈1.0GB、2 线程≈1.8GB、4 线程≈3.5GB。
        // 真机低可用内存（约 1.9GB）下 2 线程仍可能 OOM，固定 1 线程最稳（略慢，约 0.9x 实时）。
        opts.setIntraOpNumThreads(1)
        val s = e.createSession(modelFile.absolutePath, opts)
        env = e
        session = s
        return e to s
    }

    /** 分离完成后释放模型，回收内存（模型较大，约 166MB 权重）。 */
    @Synchronized
    fun release() {
        try { session?.close() } catch (_: Throwable) { }
        session = null
        env = null
    }

    /**
     * 对一段固定长度音频做分离。输入 [mix] 为交错 2 声道 float（长度 2*SEGMENT，-1..1），
     * 返回 4 条 stem 的交错 float，布局为 stem-major：[s][ch][f] 位于 [(s*2+ch)*SEGMENT + f]。
     */
    fun separateBlock(env: OrtEnvironment, session: OrtSession, mix: FloatArray): FloatArray {
        // 反交错：ONNX 输入 (1, channels, samples)，ch0 在前、ch1 在后。
        val ch0 = FloatArray(SEGMENT)
        val ch1 = FloatArray(SEGMENT)
        for (f in 0 until SEGMENT) {
            ch0[f] = mix[f * 2]
            ch1[f] = mix[f * 2 + 1]
        }
        val planar = FloatArray(2 * SEGMENT)
        System.arraycopy(ch0, 0, planar, 0, SEGMENT)
        System.arraycopy(ch1, 0, planar, SEGMENT, SEGMENT)

        val inputTensor = OnnxTensor.createTensor(env, FloatBuffer.wrap(planar), longArrayOf(1L, 2L, SEGMENT.toLong()))
        var result: OrtSession.Result? = null
        try {
            result = session.run(mapOf("mix" to inputTensor))
            val out = result[0] as OnnxTensor
            val buf = out.floatBuffer
            val stems = FloatArray(4 * 2 * SEGMENT)
            buf.get(stems)
            return stems
        } finally {
            try { result?.close() } catch (_: Throwable) { }
            try { inputTensor.close() } catch (_: Throwable) { }
        }
    }
}

/**
 * 音源分离后台任务：单线程顺序执行（一次只允许一个任务），进度 / 结果保存在进程内存，
 * 页面离开后线程继续；[StemGenService] 负责前台服务保活与通知。
 */
object StemJobs {
    class Job(val id: String, val path: String, val name: String) {
        @Volatile var state: String = "queued" // queued / running / done / error / cancelled
        @Volatile var progress: Double = 0.0
        @Volatile var doneBlocks: Int = 0
        @Volatile var totalBlocks: Int = 0
        @Volatile var startedAt: Long = System.currentTimeMillis()
        @Volatile var endedAt: Long = 0L
        @Volatile var error: String? = null
        @Volatile var cancelRequested: Boolean = false
        @Volatile var resultDir: String? = null
        @Volatile var resultFiles: Map<String, String>? = null // stem 名 -> 绝对路径
        @Volatile var resultDurationSec: Double = 0.0

        fun statusMap(): Map<String, Any?> {
            val end = if (endedAt > 0) endedAt else System.currentTimeMillis()
            val m = HashMap<String, Any?>()
            m["ok"] = true
            m["jobId"] = id
            m["state"] = state
            m["progress"] = progress
            m["blocks"] = doneBlocks
            m["totalBlocks"] = totalBlocks
            m["elapsedMs"] = (end - startedAt).coerceAtLeast(0)
            if (state == "done") {
                m["dir"] = resultDir
                m["files"] = resultFiles
                m["durationSec"] = resultDurationSec
            }
            if (state == "error") m["error"] = error ?: "分离失败"
            return m
        }
    }

    private val lock = Any()
    private val executor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "shenjing-stem-sep").apply { isDaemon = true }
    }
    @Volatile private var active: Job? = null
    @Volatile private var last: Job? = null
    @Volatile private var counter: Int = 0

    fun start(context: Context, params: Map<String, Any?>): Map<String, Any?> {
        val path = params["path"]?.toString() ?: ""
        if (path.isBlank()) return mapOf("ok" to false, "error" to "缺少音频文件路径")
        val name = params["name"]?.toString() ?: "音频"
        synchronized(lock) {
            val cur = active
            if (cur != null && (cur.state == "running" || cur.state == "queued")) {
                return mapOf("ok" to false, "error" to "已有音源分离任务在运行", "busy" to true, "jobId" to cur.id)
            }
            counter++
            val job = Job("stem_${System.currentTimeMillis()}_$counter", path, name)
            job.state = "running"
            active = job
            last = job
        }
        val appCtx = context.applicationContext
        executor.execute { runJob(appCtx, active!!) }
        try { StemGenService.start(appCtx) } catch (_: Throwable) { }
        return mapOf("ok" to true, "jobId" to active!!.id)
    }

    fun status(jobId: String): Map<String, Any?> {
        val j = active?.takeIf { it.id == jobId } ?: last?.takeIf { it.id == jobId }
            ?: return mapOf("ok" to false, "error" to "任务不存在", "state" to "unknown")
        return j.statusMap()
    }

    fun activeStatus(): Map<String, Any?>? = active?.statusMap()

    fun cancel(jobId: String): Map<String, Any?> {
        val j = active?.takeIf { it.id == jobId } ?: last?.takeIf { it.id == jobId }
            ?: return mapOf("ok" to false, "error" to "任务不存在")
        if (j.state == "running" || j.state == "queued") {
            j.cancelRequested = true
        }
        return mapOf("ok" to true, "jobId" to j.id, "state" to j.state)
    }

    fun dismiss(jobId: String): Map<String, Any?> {
        synchronized(lock) {
            val j = active?.takeIf { it.id == jobId } ?: last?.takeIf { it.id == jobId }
            if (j != null && (j.state == "done" || j.state == "error" || j.state == "cancelled")) {
                if (active?.id == jobId) active = null
                if (last?.id == jobId) last = null
            }
        }
        return mapOf("ok" to true)
    }

    fun clearFinishedNotification() {
        val j = active
        if (j == null || j.state == "running" || j.state == "queued") return
        synchronized(lock) { if (active === j) active = null }
    }

    private fun resultDir(context: Context, job: Job): File {
        val base = context.getExternalFilesDir(null) ?: context.filesDir
        return File(base, "stem_jobs/${job.id}").apply { mkdirs() }
    }

    private fun persistMeta(context: Context, job: Job) {
        if (job.state != "done") return
        try {
            val obj = JSONObject()
            obj.put("jobId", job.id)
            obj.put("state", "done")
            obj.put("name", job.name)
            obj.put("dir", job.resultDir ?: "")
            obj.put("durationSec", job.resultDurationSec)
            val files = JSONObject()
            job.resultFiles?.forEach { (k, v) -> files.put(k, v) }
            obj.put("files", files)
            val base = context.getExternalFilesDir(null) ?: context.filesDir
            File(base, "stem_jobs").mkdirs()
            File(base, "stem_jobs/last_result.json").writeText(obj.toString())
        } catch (_: Throwable) { }
    }

    /** 进程重启后尝试恢复上次完成的结果（若尚未被前端 dismiss / 覆盖）。 */
    fun restoreLastResult(context: Context): Map<String, Any?>? {
        return try {
            val base = context.getExternalFilesDir(null) ?: context.filesDir
            val f = File(base, "stem_jobs/last_result.json")
            if (!f.exists()) return null
            val obj = JSONObject(f.readText())
            if (obj.optString("state") != "done") return null
            val dir = obj.optString("dir")
            if (dir.isBlank() || !File(dir).exists()) return null
            val filesObj = obj.optJSONObject("files")
            val files = HashMap<String, String>()
            if (filesObj != null) {
                val keys = filesObj.keys()
                while (keys.hasNext()) { val k = keys.next(); files[k] = filesObj.optString(k) }
            }
            mapOf(
                "ok" to true,
                "jobId" to obj.optString("jobId"),
                "state" to "done",
                "name" to obj.optString("name"),
                "dir" to dir,
                "files" to files,
                "durationSec" to obj.optDouble("durationSec"),
            )
        } catch (_: Throwable) { null }
    }

    private fun runJob(context: Context, job: Job) {
        job.startedAt = System.currentTimeMillis()
        try {
            val localPath = materializeSource(context, job.path, job.name)
            separate(context, job, localPath)
        } catch (t: Throwable) {
            job.error = t.message ?: t.javaClass.simpleName
            job.state = "error"
            job.endedAt = System.currentTimeMillis()
        } finally {
            StemModel.release()
        }
    }

    /** content:// URI 的临时读权限可能在长任务期间失效，先拷贝到私有目录，用本地路径做分离。 */
    private fun materializeSource(context: Context, path: String, name: String): String {
        if (!path.startsWith("content://")) return path
        val uri = android.net.Uri.parse(path)
        val ext = AudioLab.extOf(name).ifEmpty { "wav" }
        val dir = File(context.filesDir, "stem_src").apply { mkdirs() }
        val dst = File(dir, "src_${System.currentTimeMillis()}.$ext")
        context.contentResolver.openInputStream(uri)?.use { input ->
            dst.outputStream().use { output -> input.copyTo(output) }
        } ?: throw IllegalStateException("无法读取所选文件")
        return dst.absolutePath
    }

    private fun separate(context: Context, job: Job, srcPath: String) {
        val input = LabInput(
            name = job.name,
            path = srcPath,
            container = AudioLab.containerFromName(job.name, srcPath),
            sampleRate = 0,
            channels = 0,
            bitDepth = 0,
        )
        val tmpDir = File(context.cacheDir, "stem_decode").apply { mkdirs() }

        // 1) 解码 + 重采样到 44.1kHz 立体声（一次性读入，最长 6 分钟）。
        val pcm: FloatArray
        val opened = AudioLab.openSource(context, input, tmpDir)
        try {
            val adapter = PcmAdapter(opened, StemModel.SAMPLE_RATE, StemModel.CHANNELS)
            val maxFrames = StemModel.SAMPLE_RATE * StemModel.MAX_SECONDS
            var arr = FloatArray(0)
            var size = 0
            try {
                while (size < maxFrames * StemModel.CHANNELS) {
                    if (job.cancelRequested) { job.state = "cancelled"; return }
                    val block = adapter.read(8192) ?: break
                    if (block.isEmpty()) break
                    if (size + block.size > arr.size) {
                        val grown = FloatArray(maxOf(arr.size * 2, size + block.size))
                        System.arraycopy(arr, 0, grown, 0, size)
                        arr = grown
                    }
                    System.arraycopy(block, 0, arr, size, block.size)
                    size += block.size
                }
            } finally {
                try { adapter.close() } catch (_: Throwable) { }
            }
            pcm = if (size == arr.size) arr else arr.copyOf(size)
        } finally {
            try { opened.close() } catch (_: Throwable) { }
        }

        val frames = pcm.size / StemModel.CHANNELS
        if (frames <= StemModel.SEGMENT / 2) {
            job.error = "音频太短（不足约 4 秒），无法分离"
            job.state = "error"
            job.endedAt = System.currentTimeMillis()
            return
        }
        if (frames > StemModel.SAMPLE_RATE * StemModel.MAX_SECONDS) {
            job.error = "音频超过 ${StemModel.MAX_SECONDS / 60} 分钟，暂不支持"
            job.state = "error"
            job.endedAt = System.currentTimeMillis()
            return
        }

        // 2) 分块 overlap-add 流式分离。
        val (env, session) = StemModel.ensureSession(context)
        val outDir = resultDir(context, job)
        job.resultDir = outDir.absolutePath
        val writers = Array(4) { s ->
            WavFileWriter(File(outDir, "${StemModel.STEMS[s]}.wav"), StemModel.SAMPLE_RATE, StemModel.CHANNELS, AudioFormat.ENCODING_PCM_16BIT)
        }
        val prevTail = Array(4) { Array(2) { FloatArray(StemModel.OVERLAP) } }

        val totalBlocks = (frames + StemModel.STRIDE - 1) / StemModel.STRIDE
        job.totalBlocks = totalBlocks

        var blockIdx = 0
        val mix = FloatArray(2 * StemModel.SEGMENT)
        try {
            while (blockIdx < totalBlocks) {
                if (job.cancelRequested) break
                val start = blockIdx * StemModel.STRIDE
                // 构建输入块（超出音频尾部补零）
                for (f in 0 until StemModel.SEGMENT) {
                    val srcFrame = start + f
                    if (srcFrame < frames) {
                        mix[f * 2] = pcm[srcFrame * 2]
                        mix[f * 2 + 1] = pcm[srcFrame * 2 + 1]
                    } else {
                        mix[f * 2] = 0f
                        mix[f * 2 + 1] = 0f
                    }
                }
                val stems = StemModel.separateBlock(env, session, mix)

                val isFirst = blockIdx == 0
                val isLast = blockIdx == totalBlocks - 1
                for (s in 0 until 4) {
                    for (ch in 0 until 2) {
                        val base = (s * 2 + ch) * StemModel.SEGMENT
                        val wav = writers[s]
                        // 头部（前 OVERLAP 帧）：与上一个 block 的尾部三角窗 cross-fade。
                        val headCount = min(StemModel.OVERLAP, frames - start)
                        if (headCount > 0) {
                            val head = FloatArray(headCount)
                            for (w in 0 until headCount) {
                                val cur = stems[base + w]
                                head[w] = if (isFirst) cur else {
                                    val rampIn = w.toFloat() / (StemModel.OVERLAP - 1).toFloat()
                                    cur * rampIn + prevTail[s][ch][w] * (1f - rampIn)
                                }
                            }
                            wav.writePcm(toInt16Bytes(head, headCount), 0, headCount * 2)
                        }
                        // 中间（窗 = 1）。
                        val midStart = start + StemModel.OVERLAP
                        val midCount = if (midStart < frames) min(StemModel.SEGMENT - 2 * StemModel.OVERLAP, frames - midStart) else 0
                        if (midCount > 0) {
                            val mid = FloatArray(midCount)
                            System.arraycopy(stems, base + StemModel.OVERLAP, mid, 0, midCount)
                            wav.writePcm(toInt16Bytes(mid, midCount), 0, midCount * 2)
                        }
                        // 尾部（后 OVERLAP 帧）：非最后一个 block 缓存原始值等待叠加，最后一个 block 直接写出。
                        val tailStart = start + StemModel.SEGMENT - StemModel.OVERLAP
                        if (isLast) {
                            val tailCount = if (tailStart < frames) min(StemModel.OVERLAP, frames - tailStart) else 0
                            if (tailCount > 0) {
                                val tail = FloatArray(tailCount)
                                System.arraycopy(stems, base + StemModel.SEGMENT - StemModel.OVERLAP, tail, 0, tailCount)
                                wav.writePcm(toInt16Bytes(tail, tailCount), 0, tailCount * 2)
                            }
                        } else if (tailStart < frames) {
                            System.arraycopy(stems, base + StemModel.SEGMENT - StemModel.OVERLAP, prevTail[s][ch], 0, StemModel.OVERLAP)
                        }
                    }
                }
                blockIdx++
                job.doneBlocks = blockIdx
                job.progress = if (totalBlocks > 0) blockIdx.toDouble() / totalBlocks else 1.0
            }
        } finally {
            for (w in writers) { try { w.finish() } catch (_: Throwable) { } }
        }

        // 3) 汇总结果。
        val files = HashMap<String, String>()
        for (s in 0 until 4) files[StemModel.STEMS[s]] = File(outDir, "${StemModel.STEMS[s]}.wav").absolutePath
        job.resultFiles = files
        job.resultDurationSec = frames.toDouble() / StemModel.SAMPLE_RATE
        job.endedAt = System.currentTimeMillis()
        if (job.cancelRequested) {
            job.state = "cancelled"
            // 清理半成品
            for (s in 0 until 4) { try { File(outDir, "${StemModel.STEMS[s]}.wav").delete() } catch (_: Throwable) { } }
        } else {
            job.state = "done"
            persistMeta(context, job)
        }
    }

    private fun toInt16Bytes(values: FloatArray, count: Int): ByteArray {
        val out = ByteArray(count * 2)
        var o = 0
        for (i in 0 until count) {
            val v = (values[i].coerceIn(-1f, 1f) * 32767f).roundToInt().coerceIn(-32768, 32767)
            out[o++] = (v and 0xFF).toByte()
            out[o++] = ((v ushr 8) and 0xFF).toByte()
        }
        return out
    }
}
