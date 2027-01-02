package com.chenglu.recorder

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.Context
import android.media.AudioFormat
import com.chenglu.recorder.StemModel.BINS
import com.chenglu.recorder.StemModel.CHANNELS
import com.chenglu.recorder.StemModel.CHUNK
import com.chenglu.recorder.StemModel.FRAMES
import com.chenglu.recorder.StemModel.HOP
import com.chenglu.recorder.StemModel.N_FFT
import com.chenglu.recorder.StemModel.OVERLAP
import com.chenglu.recorder.StemModel.SAMPLE_RATE
import com.chenglu.recorder.StemModel.SPECTRUM_SIZE
import com.chenglu.recorder.StemModel.STRIDE
import java.io.File
import java.nio.FloatBuffer
import java.util.concurrent.Executors
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import org.json.JSONObject

/**
 * 音源分离（Open-Unmix umxhq 4-stem ONNX 端侧，MIT）。
 *
 * 4 个 stem 模型（drums / bass / other / vocals，各 ~17.8MB，fp16 存储、运行时 fp32）随 APK
 * 分发，首次调用复制到 filesDir。模型输入为幅度谱 [1, 2, 2049, 431]（44.1kHz 立体声、
 * n_fft=4096、hop=1024、中心填充，固定 431 帧 ≈ 9.98s），输出为该 stem 的幅度谱；
 * 本管线用「输出幅度 / 混合幅度」作为 soft mask 乘回复数谱（复用混合相位），再 iSTFT
 * 回到时域。长音频按固定 431 帧分块（overlap 64 帧 = 65536 采样）线性交叉淡化拼成整首，
 * 输出 4 条 stem 16-bit 立体声 WAV，可直接导入为多轨工程。
 */
object StemModel {
    const val SAMPLE_RATE = 44100
    const val CHANNELS = 2
    val STEMS = arrayOf("drums", "bass", "other", "vocals")
    const val MAX_SECONDS = 360         // 最长 6 分钟，控制内存

    const val N_FFT = 4096
    const val HOP = 1024
    const val BINS = N_FFT / 2 + 1               // 2049
    const val FRAMES = 431                        // 模型固定帧数
    const val CHUNK = (FRAMES - 1) * HOP          // 440320 采样 ≈ 9.98s
    const val OVERLAP = 64 * HOP                  // 65536 采样 ≈ 1.49s
    const val STRIDE = CHUNK - OVERLAP            // 374784
    const val SPECTRUM_SIZE = CHANNELS * BINS * FRAMES

    private const val MODEL_VERSION = "v1"
    fun assetName(stem: String) = "umxhq_$stem.onnx"
    fun modelFileName(stem: String) = "umxhq_${stem}_$MODEL_VERSION.onnx"

    @Volatile private var envCache: OrtEnvironment? = null
    @Volatile private var sessionsCache: Array<OrtSession>? = null

    @Synchronized
    fun ensureSessions(context: Context): Pair<OrtEnvironment, Array<OrtSession>> {
        val e0 = envCache
        val s0 = sessionsCache
        if (e0 != null && s0 != null) return e0 to s0

        // 旧版 HTDemucs 模型（约 166MB）已弃用，清掉释放空间。
        try { File(context.filesDir, "htdemucs_fp16weights_v1.onnx").delete() } catch (_: Throwable) { }

        val env = OrtEnvironment.getEnvironment()
        val opts = OrtSession.SessionOptions()
        opts.setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
        opts.setIntraOpNumThreads(Runtime.getRuntime().availableProcessors().coerceIn(2, 4))
        try {
            val sessions = Array(STEMS.size) { i ->
                val stem = STEMS[i]
                val asset = assetName(stem)
                val dst = File(context.filesDir, modelFileName(stem))
                var upToDate = false
                if (dst.exists() && dst.length() > (1 shl 20)) {
                    val want = try {
                        context.assets.open(asset).use { it.available().toLong() }
                    } catch (_: Throwable) { -1L }
                    upToDate = want <= 0L || want == dst.length()
                }
                if (!upToDate) copyAsset(context, asset, dst)
                env.createSession(dst.absolutePath, opts)
            }
            envCache = env
            sessionsCache = sessions
            return env to sessions
        } finally {
            try { opts.close() } catch (_: Throwable) { }
        }
    }

    private fun copyAsset(context: Context, asset: String, dst: File) {
        val tmp = File(dst.parentFile, dst.name + ".tmp")
        if (tmp.exists()) tmp.delete()
        context.assets.open(asset).use { input ->
            tmp.outputStream().use { output -> input.copyTo(output, 1 shl 16) }
        }
        if (dst.exists()) dst.delete()
        if (!tmp.renameTo(dst)) {
            tmp.copyTo(dst, overwrite = true)
            tmp.delete()
        }
    }

    /** 分离完成后释放 4 个模型 session，回收内存（释放后下次调用会重新加载）。 */
    @Synchronized
    fun release() {
        val arr = sessionsCache
        sessionsCache = null
        envCache = null
        arr?.forEach { try { it.close() } catch (_: Throwable) { } }
    }
}

/**
 * Open-Unmix 推理管线（STFT → 4 个 stem 模型 → 相位复用 → iSTFT）。
 * 单个实例内复用全部中间缓冲，逐块（[StemModel.CHUNK] 采样）处理。
 */
class UmxSeparator(
    private val env: OrtEnvironment,
    private val sessions: Array<OrtSession>,
) {
    private val win = FloatArray(N_FFT) { (0.5 - 0.5 * cos(2.0 * PI * it / N_FFT)).toFloat() }
    private val normEnv = FloatArray(CHUNK + N_FFT)

    private val padded = FloatArray(CHUNK + N_FFT)
    private val reMix = FloatArray(SPECTRUM_SIZE)
    private val imMix = FloatArray(SPECTRUM_SIZE)
    private val mag = FloatArray(SPECTRUM_SIZE)
    private val ratio = FloatArray(SPECTRUM_SIZE)
    private val outBuf = FloatArray(SPECTRUM_SIZE)
    private val fftRe = FloatArray(N_FFT)
    private val fftIm = FloatArray(N_FFT)
    private val acc = FloatArray(CHUNK + N_FFT)
    private val chOut0 = FloatArray(CHUNK)
    private val chOut1 = FloatArray(CHUNK)

    init {
        for (t in 0 until FRAMES) {
            val base = t * HOP
            for (n in 0 until N_FFT) {
                val w = win[n]
                normEnv[base + n] += w * w
            }
        }
    }

    /**
     * 分离一块音频。输入 [ch0]/[ch1] 为长度 [CHUNK] 的左右声道波形（-1..1）；
     * 输出 [outs] 与 [StemModel.STEMS] 对齐，每项为长度 CHUNK*2 的交错立体声波形。
     */
    fun separateChunk(ch0: FloatArray, ch1: FloatArray, outs: Array<FloatArray>) {
        stft(ch0, 0)
        stft(ch1, 1)
        val shape = longArrayOf(1L, 2L, BINS.toLong(), FRAMES.toLong())
        for (s in sessions.indices) {
            val input = OnnxTensor.createTensor(env, FloatBuffer.wrap(mag), shape)
            var result: OrtSession.Result? = null
            try {
                result = sessions[s].run(mapOf("spec" to input))
                val out = result[0] as OnnxTensor
                out.floatBuffer.get(outBuf)
            } finally {
                try { result?.close() } catch (_: Throwable) { }
                try { input.close() } catch (_: Throwable) { }
            }
            for (i in 0 until SPECTRUM_SIZE) {
                val m = mag[i]
                ratio[i] = if (m > 1e-7f) outBuf[i] / m else 0f
            }
            istft(0, chOut0)
            istft(1, chOut1)
            val o = outs[s]
            for (i in 0 until CHUNK) {
                o[i * 2] = chOut0[i]
                o[i * 2 + 1] = chOut1[i]
            }
        }
    }

    /** 对单声道 [x]（长度 [CHUNK]）做 torch.stft(center=True, pad_mode=reflect, hann) 等价变换。 */
    private fun stft(x: FloatArray, ch: Int) {
        val pad = N_FFT / 2
        // reflect pad：左侧 [x[pad] .. x[1]]，右侧 [x[CHUNK-2] .. x[CHUNK-1-pad]]
        for (i in 0 until pad) padded[i] = x[pad - i]
        System.arraycopy(x, 0, padded, pad, CHUNK)
        for (k in 0 until pad) padded[pad + CHUNK + k] = x[CHUNK - 2 - k]

        val re = fftRe
        val im = fftIm
        val chOff = ch * BINS * FRAMES
        for (t in 0 until FRAMES) {
            val base = t * HOP
            for (n in 0 until N_FFT) {
                re[n] = padded[base + n] * win[n]
                im[n] = 0f
            }
            Fft4096.fft(re, im, false)
            val idxT = chOff + t
            for (b in 0 until BINS) {
                val idx = idxT + b * FRAMES
                val r = re[b]
                val i2 = im[b]
                reMix[idx] = r
                imMix[idx] = i2
                mag[idx] = sqrt(r * r + i2 * i2)
            }
        }
    }

    /** 用 [ratio]（soft mask）对混合复数谱做相位复用逆变换，输出 [CHUNK] 采样单声道波形。 */
    private fun istft(ch: Int, out: FloatArray) {
        java.util.Arrays.fill(acc, 0f)
        val re = fftRe
        val im = fftIm
        val chOff = ch * BINS * FRAMES
        for (t in 0 until FRAMES) {
            val idxT = chOff + t
            for (b in 0 until BINS) {
                val idx = idxT + b * FRAMES
                val m = ratio[idx]
                re[b] = reMix[idx] * m
                im[b] = imMix[idx] * m
            }
            // 共轭对称补全 2049..4095
            for (b in BINS until N_FFT) {
                val k = N_FFT - b
                re[b] = re[k]
                im[b] = -im[k]
            }
            Fft4096.fft(re, im, true)
            val base = t * HOP
            for (n in 0 until N_FFT) acc[base + n] += re[n] * win[n]
        }
        val pad = N_FFT / 2
        for (i in 0 until CHUNK) {
            val ne = normEnv[pad + i]
            out[i] = if (ne > 1e-6f) acc[pad + i] / ne else 0f
        }
    }
}

/** 定长 4096 点基 2 FFT（float），逆变换按 1/N 归一化。 */
private object Fft4096 {
    private const val N = 4096
    private val rev = IntArray(N)
    private val cosTab = FloatArray(N / 2)
    private val sinTab = FloatArray(N / 2)

    init {
        for (i in 0 until N) {
            var x = i
            var r = 0
            for (b in 0 until 12) {
                r = (r shl 1) or (x and 1)
                x = x ushr 1
            }
            rev[i] = r
        }
        for (k in 0 until N / 2) {
            val ang = -2.0 * PI * k / N
            cosTab[k] = cos(ang).toFloat()
            sinTab[k] = sin(ang).toFloat()
        }
    }

    fun fft(re: FloatArray, im: FloatArray, inverse: Boolean) {
        for (i in 0 until N) {
            val j = rev[i]
            if (i < j) {
                val tr = re[i]; re[i] = re[j]; re[j] = tr
                val ti = im[i]; im[i] = im[j]; im[j] = ti
            }
        }
        var len = 2
        while (len <= N) {
            val half = len shr 1
            val step = N / len
            var start = 0
            while (start < N) {
                var k = 0
                for (j in 0 until half) {
                    val wr = cosTab[k]
                    val wi = if (inverse) -sinTab[k] else sinTab[k]
                    val ar = re[start + j]
                    val ai = im[start + j]
                    val br = re[start + j + half] * wr - im[start + j + half] * wi
                    val bi = re[start + j + half] * wi + im[start + j + half] * wr
                    re[start + j] = ar + br
                    im[start + j] = ai + bi
                    re[start + j + half] = ar - br
                    im[start + j + half] = ai - bi
                    k += step
                }
                start += len
            }
            len = len shl 1
        }
        if (inverse) {
            val inv = 1f / N
            for (i in 0 until N) {
                re[i] *= inv
                im[i] *= inv
            }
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
        Thread(r, "voicemirror-stem-sep").apply { isDaemon = true }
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
        if (frames < StemModel.CHUNK / 2) {
            job.error = "音频太短（不足约 5 秒），无法分离"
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

        // 2) 分块 overlap 线性交叉淡化流式分离。
        val (env, sessions) = StemModel.ensureSessions(context)
        val sep = UmxSeparator(env, sessions)
        val outDir = resultDir(context, job)
        job.resultDir = outDir.absolutePath
        val writers = Array(4) { s ->
            WavFileWriter(File(outDir, "${StemModel.STEMS[s]}.wav"), StemModel.SAMPLE_RATE, StemModel.CHANNELS, AudioFormat.ENCODING_PCM_16BIT)
        }
        val prevTail = Array(4) { FloatArray(StemModel.OVERLAP * 2) }
        val outs = Array(4) { FloatArray(StemModel.CHUNK * 2) }
        val ch0 = FloatArray(StemModel.CHUNK)
        val ch1 = FloatArray(StemModel.CHUNK)
        val wavScratch = ByteArray(StemModel.CHUNK * 4)

        val totalBlocks = (frames + StemModel.STRIDE - 1) / StemModel.STRIDE
        job.totalBlocks = totalBlocks

        var blockIdx = 0
        try {
            while (blockIdx < totalBlocks) {
                if (job.cancelRequested) break
                val start = blockIdx * StemModel.STRIDE
                // 构建输入块（超出音频尾部补零）
                for (f in 0 until StemModel.CHUNK) {
                    val srcFrame = start + f
                    if (srcFrame < frames) {
                        ch0[f] = pcm[srcFrame * 2]
                        ch1[f] = pcm[srcFrame * 2 + 1]
                    } else {
                        ch0[f] = 0f
                        ch1[f] = 0f
                    }
                }
                sep.separateChunk(ch0, ch1, outs)

                val isFirst = blockIdx == 0
                val isLast = blockIdx == totalBlocks - 1
                val headCount = min(StemModel.OVERLAP, frames - start)
                val midStartAbs = start + StemModel.OVERLAP
                val midCount = if (midStartAbs < frames) min(StemModel.CHUNK - 2 * StemModel.OVERLAP, frames - midStartAbs) else 0
                val tailStartAbs = start + StemModel.CHUNK - StemModel.OVERLAP
                val tailCount = if (isLast && tailStartAbs < frames) min(StemModel.OVERLAP, frames - tailStartAbs) else 0

                for (s in 0 until 4) {
                    val cur = outs[s]
                    val wav = writers[s]
                    // 头部（前 OVERLAP 帧）：与上一个 block 的尾部线性 cross-fade。
                    if (headCount > 0) {
                        if (isFirst) {
                            writeRange(wav, wavScratch, cur, 0, headCount)
                        } else {
                            val pt = prevTail[s]
                            val denom = (StemModel.OVERLAP - 1).toFloat()
                            var o = 0
                            for (w in 0 until headCount) {
                                val ramp = w / denom
                                val inv = 1f - ramp
                                val b = w * 2
                                o = put16(wavScratch, o, cur[b] * ramp + pt[b] * inv)
                                o = put16(wavScratch, o, cur[b + 1] * ramp + pt[b + 1] * inv)
                            }
                            wav.writePcm(wavScratch, 0, headCount * 4)
                        }
                    }
                    // 中间（窗 = 1）。
                    if (midCount > 0) {
                        writeRange(wav, wavScratch, cur, StemModel.OVERLAP, midCount)
                    }
                    // 尾部（后 OVERLAP 帧）：非最后一个 block 缓存等待叠加，最后一个 block 直接写出。
                    if (isLast) {
                        if (tailCount > 0) {
                            writeRange(wav, wavScratch, cur, StemModel.CHUNK - StemModel.OVERLAP, tailCount)
                        }
                    } else if (tailStartAbs < frames) {
                        System.arraycopy(cur, (StemModel.CHUNK - StemModel.OVERLAP) * 2, prevTail[s], 0, StemModel.OVERLAP * 2)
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

    /** 把交错的立体声 float 片段（从 [fromFrame] 起 [count] 帧）转 16-bit LE 写出。 */
    private fun writeRange(wav: WavFileWriter, scratch: ByteArray, src: FloatArray, fromFrame: Int, count: Int) {
        var o = 0
        for (i in 0 until count) {
            val b = (fromFrame + i) * 2
            o = put16(scratch, o, src[b])
            o = put16(scratch, o, src[b + 1])
        }
        wav.writePcm(scratch, 0, count * 4)
    }

    private fun put16(buf: ByteArray, o: Int, v: Float): Int {
        val s = (v.coerceIn(-1f, 1f) * 32767f).roundToInt().coerceIn(-32768, 32767)
        buf[o] = (s and 0xFF).toByte()
        buf[o + 1] = ((s ushr 8) and 0xFF).toByte()
        return o + 2
    }
}
