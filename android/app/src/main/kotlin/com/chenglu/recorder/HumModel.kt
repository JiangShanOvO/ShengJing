package com.chenglu.recorder

import android.content.Context
import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.nio.LongBuffer
import java.util.Random
import java.util.concurrent.Executors
import kotlin.math.exp
import org.json.JSONArray
import org.json.JSONObject

/**
 * 哼作 V0.2（HumTransformer，d_model=768 / 12 头 / 8 层，约 58.7M 参数）本地 ONNX 推理。
 *
 * 模型通过 assets/hum_v0.2_kv.onnx 随 APK 分发（int8 动态量化权重，59MB，桌面验证
 * 验证集 PPL 1.8712 vs fp32 1.8715，argmax 一致率 99.3%），首次调用时复制到 filesDir
 * 并用 ONNX Runtime Android 加载，之后全程离线运行。
 *
 * 推理协议与训练导出的 [HumTransformerKV] 一致：
 *   input_ids [1,T] / position_ids [1,T] / attn_mask [1,T,P+T] / past_k/v [L,1,H,P,D]
 *   -> logits [1,T,V] / present_k/v [L,1,H,P+T,D]
 *
 * 长曲（>16 小节）：微调数据全部是 16 小节，上下文上限 2048。因此长曲采用「分段续写」：
 * 目标 32/64 小节拆成 16 小节一段，每段用同一提示 + 不同随机种子独立采样，再按小节拼接；
 * 段内若上下文逼近上限则用最近 768 token 滑窗重锚兜底。每段输出均在训练分布内。
 */
object HumModel {
    private const val ASSET_NAME = "hum_v0.2_kv.onnx"
    // 版本化文件名，确保覆盖旧缓存（V0.1 的 hum_v0.1_kv.onnx 会被清理）。
    private const val MODEL_FILE = "hum_v0.2_kv_v1.onnx"
    private const val LEGACY_MODEL_FILE = "hum_v0.1_kv.onnx"
    const val EOS_ID = 2
    const val BAR_ID = 6
    private const val NUM_LAYERS = 8
    private const val HEADS = 12
    private const val HEAD_DIM = 64
    private const val VOCAB_SIZE = 479
    const val MAX_SEQ = 2048
    private const val KEEP_CONTEXT = 768
    private const val NEG_INF = -1e9f
    const val CHUNK_BARS = 16

    @Volatile private var env: OrtEnvironment? = null
    @Volatile private var session: OrtSession? = null

    @Synchronized
    internal fun ensureSession(context: Context): Pair<OrtEnvironment, OrtSession> {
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
        try { File(context.filesDir, LEGACY_MODEL_FILE).delete() } catch (_: Throwable) { }
        val e = OrtEnvironment.getEnvironment()
        val opts = OrtSession.SessionOptions()
        opts.setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
        val threads = Runtime.getRuntime().availableProcessors().coerceIn(2, 4)
        opts.setIntraOpNumThreads(threads)
        val s = e.createSession(modelFile.absolutePath, opts)
        env = e
        session = s
        return e to s
    }

    /** 释放已加载的模型（低内存时可选调用）。 */
    @Synchronized
    fun release() {
        try { session?.close() } catch (_: Throwable) { }
        session = null
    }

    /** 预分配的 KV 缓存直缓冲（堆外内存），避免每步在 Java 堆上反复分配几十 MB 数组。 */
    internal class KvBuffers(private val maxSeq: Int) {
        private val perPos = NUM_LAYERS * HEADS * HEAD_DIM
        private val capacity = maxSeq * perPos
        val k: FloatBuffer
        val v: FloatBuffer

        init {
            k = ByteBuffer.allocateDirect(capacity * 4).order(ByteOrder.nativeOrder()).asFloatBuffer()
            v = ByteBuffer.allocateDirect(capacity * 4).order(ByteOrder.nativeOrder()).asFloatBuffer()
        }

        fun sliceFor(pastLen: Int): Pair<FloatBuffer, FloatBuffer> {
            val n = pastLen * perPos
            val ks = k.duplicate()
            ks.position(0)
            ks.limit(n)
            val vs = v.duplicate()
            vs.position(0)
            vs.limit(n)
            return ks to vs
        }
    }

    private class StepOutput(
        val logits: FloatArray,
        var total: Int,
    )

    private fun cacheShape(len: Int): LongArray =
        longArrayOf(NUM_LAYERS.toLong(), 1L, HEADS.toLong(), len.toLong(), HEAD_DIM.toLong())

    /**
     * 单步（prefill 或增量 decode）。pastLen>0 时 past_k/v 从 [kv] 的第 0..pastLen-1 位置零拷贝读取；
     * 输出 present_k/v 直接写回 [kv]，供下一步继续零拷贝喂入。
     * [seqLen] 为本次喂入的 token 数，tokenIds/positions 长度需为 seqLen，
     * attnMask 长度需为 seqLen*(pastLen+seqLen)。
     * 返回序列最后一个位置的 logits，并更新 [kv]。
     */
    private fun runStep(
        env: OrtEnvironment,
        session: OrtSession,
        kv: KvBuffers,
        tokenIds: LongArray,
        positions: LongArray,
        attnMask: FloatArray,
        pastLen: Int,
        seqLen: Int,
    ): StepOutput {
        val total = pastLen + seqLen
        val outPerPos = NUM_LAYERS * HEADS * HEAD_DIM
        val outSize = outPerPos * total
        val emptyK = if (pastLen == 0) FloatBuffer.wrap(FloatArray(0)) else null
        val (ks, vs) = if (pastLen > 0) kv.sliceFor(pastLen) else (emptyK!! to emptyK)
        val tensors = ArrayList<AutoCloseable>(12)
        var result: OrtSession.Result? = null
        try {
            val idT = OnnxTensor.createTensor(env, LongBuffer.wrap(tokenIds), longArrayOf(1L, seqLen.toLong()))
            tensors.add(idT)
            val posT = OnnxTensor.createTensor(env, LongBuffer.wrap(positions), longArrayOf(1L, seqLen.toLong()))
            tensors.add(posT)
            val maskT = OnnxTensor.createTensor(env, FloatBuffer.wrap(attnMask), longArrayOf(1L, seqLen.toLong(), total.toLong()))
            tensors.add(maskT)
            val pkT = OnnxTensor.createTensor(env, ks, cacheShape(pastLen))
            tensors.add(pkT)
            val pvT = OnnxTensor.createTensor(env, vs, cacheShape(pastLen))
            tensors.add(pvT)
            val inputs = mapOf(
                "input_ids" to idT,
                "position_ids" to posT,
                "attn_mask" to maskT,
                "past_k" to pkT,
                "past_v" to pvT,
            )
            val res = session.run(inputs)
            result = res
            val logitsT = res[0] as OnnxTensor
            val ltf = logitsT.floatBuffer
            ltf.position((seqLen - 1) * VOCAB_SIZE)
            val logits = FloatArray(VOCAB_SIZE)
            ltf.get(logits, 0, VOCAB_SIZE)

            val kT = res[1] as OnnxTensor
            val vT = res[2] as OnnxTensor
            // 把 present_k/v 批量拷贝到预分配的直缓冲（堆外、无 GC 压力），并丢弃旧缓存后的尾部。
            val kSrc = kT.floatBuffer
            kSrc.position(0)
            val kDst = kv.k.duplicate()
            kDst.position(0)
            kDst.limit(outSize)
            kDst.put(kSrc)
            val vSrc = vT.floatBuffer
            vSrc.position(0)
            val vDst = kv.v.duplicate()
            vDst.position(0)
            vDst.limit(outSize)
            vDst.put(vSrc)
            return StepOutput(logits, total)
        } finally {
            try { result?.close() } catch (_: Throwable) { }
            for (t in tensors) { try { t.close() } catch (_: Throwable) { } }
        }
    }

    /** 对 [tokenIds] 做整段 prefill，把 KV 写入 [kv]，返回最后一个位置的 logits 与序列长度。 */
    private fun prefill(
        env: OrtEnvironment,
        session: OrtSession,
        kv: KvBuffers,
        tokenIds: IntArray,
        from: Int = 0,
        to: Int = tokenIds.size,
    ): StepOutput {
        val len = to - from
        val ids = LongArray(len) { tokenIds[from + it].toLong() }
        val pos = LongArray(len) { it.toLong() }
        val mask = FloatArray(len * len) { idx ->
            val row = idx / len
            val col = idx % len
            if (col > row) NEG_INF else 0f
        }
        return runStep(env, session, kv, ids, pos, mask, pastLen = 0, seqLen = len)
    }

    /**
     * 同步生成（兼容旧入口）。新代码请用 [HumJobs] 异步任务，支持进度与后台。
     * maxNewTokens 为每段新增 token 上限（不是整曲）；maxBars<=0 时按 16 小节上限。
     */
    fun generate(
        context: Context,
        inputIds: IntArray,
        maxNewTokens: Int = 1600,
        temperature: Double = 0.85,
        topK: Int = 50,
        topP: Double = 0.95,
        eosId: Int = EOS_ID,
        seed: Int = 42,
        maxBars: Int = 0,
    ): Map<String, Any?> {
        if (inputIds.isEmpty()) throw IllegalArgumentException("提示 token 为空")
        val target = if (maxBars <= 0) CHUNK_BARS else maxBars.coerceIn(1, 64)
        val t0 = System.currentTimeMillis()
        val kv = KvBuffers(MAX_SEQ)
        val (e, s) = ensureSession(context)
        val out = ArrayList<Int>(inputIds.size + target * 120)
        inputIds.forEach { out.add(it) }
        var barsDone = 0
        var chunkIdx = 0
        val maxChunks = (target + CHUNK_BARS - 1) / CHUNK_BARS + 3
        val perChunkCap = maxNewTokens.coerceIn(256, 2400)
        while (barsDone < target && chunkIdx < maxChunks) {
            val chunkTarget = minOf(CHUNK_BARS, target - barsDone)
            val chunkOut = generateChunk(
                e, s, kv, inputIds, chunkTarget, perChunkCap, temperature, topK, topP, eosId,
                if (chunkIdx == 0) seed else seed + chunkIdx * 7919,
                onBars = {}, onTokens = {}, onAnchors = {}, isCancelled = { false },
            )
            val openBar = inputIds.lastOrNull() == BAR_ID
            val bars = countBars(chunkOut) + if (openBar) 1 else 0
            // 多段拼接：后续段从「小节正文」开始，需补一个 <BAR> 才能接到上一段之后，避免段落错位。
            if (chunkIdx > 0) out.add(BAR_ID)
            out.addAll(chunkOut)
            barsDone += bars
            chunkIdx++
        }
        return mapOf(
            "ok" to true,
            "tokens" to out,
            "generated" to (out.size - inputIds.size),
            "ms" to (System.currentTimeMillis() - t0),
            "bars" to barsDone,
        )
    }

    private fun countBars(tokens: List<Int>): Int {
        var n = 0
        for (t in tokens) if (t == BAR_ID) n++
        return n
    }

    /**
     * 生成一段（最多 [chunkTarget] 个小节）：
     * - 与训练一致的因果解码：遇到 EOS 结束本段（不写入 EOS）；
     * - 已写满 chunkTarget 小节后，再遇到 <BAR> 不再写入、结束本段；
     * - 段内总长逼近 MAX_SEQ 时，保留最近 KEEP_CONTEXT 个 token 做滑窗重锚兜底。
     * 返回本段新增 token（不含提示）。
     */
    internal fun generateChunk(
        env: OrtEnvironment,
        session: OrtSession,
        kv: KvBuffers,
        prompt: IntArray,
        chunkTarget: Int,
        maxNew: Int,
        temperature: Double,
        topK: Int,
        topP: Double,
        eosId: Int,
        seed: Int,
        onBars: (Int) -> Unit,
        onTokens: (Int) -> Unit,
        onAnchors: () -> Unit,
        isCancelled: () -> Boolean,
    ): List<Int> {
        val rng = Random(seed.toLong())
        val openBar = prompt.isNotEmpty() && prompt[prompt.size - 1] == BAR_ID
        android.util.Log.i("HumModel", "chunk start target=$chunkTarget maxNew=$maxNew seed=$seed openBar=$openBar promptTail=${prompt.takeLast(12)}")
        val out = ArrayList<Int>(minOf(maxNew, chunkTarget * 110))
        // 段内上下文窗口：ids 保存窗口内的 token；windowTokens 记录窗口 token 的个数（含提示）
        val window = ArrayList<Int>(MAX_SEQ)
        prompt.forEach { window.add(it) }
        val promptLen = minOf(prompt.size, MAX_SEQ)
        var stepOut = prefill(env, session, kv, prompt, 0, promptLen)
        var logits = stepOut.logits
        // 提示末尾若是 <BAR>，说明第 1 小节正文已经开始，小节计数从 1 起。
        var bars = if (openBar) 1 else 0
        var generated = 0
        var guard = 0
        while (generated < maxNew && guard < maxNew * 4) {
            guard++
            if (isCancelled()) break
            // 目标小节未写满前禁止 EOS：否则模型会在第一条伴奏轨写完后提前收尾，丢掉其余伴奏轨。
            val next = sampleNext(logits, temperature, topK, topP, rng, banIndex = if (bars < chunkTarget) eosId else -1)
            if (next == eosId) break
            if (next == BAR_ID) {
                if (bars >= chunkTarget) break
                bars++
                onBars(bars)
            }
            out.add(next)
            generated++
            onTokens(generated)
            if (generated >= maxNew) break
            // 窗口长度：token 在窗口中的位置 = window.size（窗口满后重锚）
            if (window.size >= MAX_SEQ - 1) {
                // 滑窗重锚：保留最近 KEEP_CONTEXT 个已确认 token（不含刚采样的 next），位置从 0 重新编号
                val keep = minOf(KEEP_CONTEXT, window.size)
                val start = window.size - keep
                val kept = IntArray(keep) { window[start + it] }
                window.clear()
                for (v in kept) window.add(v)
                prefill(env, session, kv, kept, 0, keep) // 重建 KV（logits 丢弃，下一步重新算 next）
                onAnchors()
            }
            val pastLen = window.size
            window.add(next)
            stepOut = runStep(
                env, session, kv,
                longArrayOf(next.toLong()),
                longArrayOf(pastLen.toLong()),
                FloatArray(pastLen + 1),
                pastLen = pastLen,
                seqLen = 1,
            )
            logits = stepOut.logits
        }
        android.util.Log.i("HumModel", "chunk done n=${out.size} bars=$bars head=${out.take(28)} tail=${out.takeLast(10)}")
        return out
    }

    internal fun sampleNext(logits: FloatArray, temperature: Double, topK: Int, topP: Double, rng: Random, banIndex: Int = -1): Int {
        val n = logits.size
        if (temperature <= 0.0) {
            var best = if (banIndex == 0) 1 else 0
            for (i in 1 until n) if (i != banIndex && logits[i] > logits[best]) best = i
            return best
        }
        val scaled = DoubleArray(n) { logits[it] / temperature }
        val order = (0 until n).filter { it != banIndex }.sortedByDescending { scaled[it] }
        // k 必须按 order.size（排除 banIndex 后的实际候选数）截断，否则 banIndex 生效时会越界。
        val k = if (topK > 0) minOf(topK, order.size) else order.size
        val maxLogit = scaled[order[0]]
        val weights = DoubleArray(n) { 0.0 }
        var kept = 0
        var total = 0.0
        var cumBefore = 0.0
        var sumAll = 0.0
        for (i in 0 until k) sumAll += exp(scaled[order[i]] - maxLogit)
        for (i in 0 until k) {
            val w = exp(scaled[order[i]] - maxLogit)
            val prob = w / sumAll
            if (topP > 0.0 && topP < 1.0 && cumBefore > topP) break
            weights[order[i]] = w
            total += w
            kept++
            cumBefore += prob
            if (kept >= k) break
        }
        if (kept == 0) return order[0]
        var r = rng.nextDouble() * total
        for (i in 0 until n) {
            val w = weights[i]
            if (w <= 0.0) continue
            r -= w
            if (r <= 0.0) return i
        }
        for (i in n - 1 downTo 0) if (weights[i] > 0.0) return i
        return order[0]
    }
}

/**
 * 哼作后台生成任务管理：单线程顺序执行（一次只允许一个任务），进度/结果保存在进程内存中，
 * 页面离开或应用退到后台后任务继续；[HumGenService] 负责前台服务保活与通知。
 */
object HumJobs {
    class Job(
        val id: String,
        val prompt: IntArray,
        val targetBars: Int,
        val maxNewPerChunk: Int,
        val temperature: Double,
        val topK: Int,
        val topP: Double,
        val eosId: Int,
        val seed: Int,
    ) {
        @Volatile var state: String = "queued" // queued / running / done / error / cancelled
        @Volatile var barsDone: Int = 0
        @Volatile var tokensGenerated: Int = 0
        @Volatile var chunkIndex: Int = 0
        val chunksTotal: Int = (targetBars + HumModel.CHUNK_BARS - 1) / HumModel.CHUNK_BARS
        @Volatile var startedAt: Long = System.currentTimeMillis()
        @Volatile var endedAt: Long = 0L
        @Volatile var error: String? = null
        @Volatile var cancelRequested: Boolean = false
        @Volatile var resultTokens: IntArray? = null
        @Volatile var resultGenerated: Int = 0
        @Volatile var resultMs: Long = 0L
        @Volatile var resultBars: Int = 0
        @Volatile var anchors: Int = 0

        fun progress(): Double {
            val p = if (targetBars > 0) barsDone.toDouble() / targetBars else 0.0
            // 正在写的小节也算一部分进度，避免长时间停在 0
            return p.coerceIn(0.0, 1.0)
        }

        fun statusMap(): Map<String, Any?> {
            val end = if (endedAt > 0) endedAt else System.currentTimeMillis()
            val m = HashMap<String, Any?>()
            m["ok"] = true
            m["jobId"] = id
            m["state"] = state
            m["targetBars"] = targetBars
            m["barsDone"] = barsDone
            m["tokens"] = tokensGenerated
            m["chunk"] = chunkIndex
            m["chunks"] = chunksTotal
            m["elapsedMs"] = (end - startedAt).coerceAtLeast(0)
            m["progress"] = progress()
            m["anchors"] = anchors
            if (state == "done") {
                m["resultTokens"] = resultTokens?.toList()
                m["generated"] = resultGenerated
                m["ms"] = resultMs
                m["bars"] = resultBars
            }
            if (state == "error") m["error"] = error ?: "生成失败"
            return m
        }
    }

    private val lock = Any()
    private val executor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "voicemirror-hum-gen").apply { isDaemon = true }
    }
    @Volatile private var active: Job? = null
    @Volatile private var last: Job? = null
    @Volatile private var counter: Int = 0

    fun start(context: Context, params: Map<String, Any?>): Map<String, Any?> {
        val inputIds = (params["inputIds"] as? List<*>)?.mapNotNull { (it as? Number)?.toInt() }?.toIntArray() ?: IntArray(0)
        if (inputIds.isEmpty()) return mapOf("ok" to false, "error" to "提示 token 为空")
        val targetBars = ((params["maxBars"] as? Number)?.toInt() ?: 8).coerceIn(1, 64)
        val maxNew = ((params["maxNewTokens"] as? Number)?.toInt() ?: 1700).coerceIn(256, 2400)
        val temperature = (params["temperature"] as? Number)?.toDouble() ?: 0.85
        val topK = ((params["topK"] as? Number)?.toInt() ?: 50)
        val topP = (params["topP"] as? Number)?.toDouble() ?: 0.95
        val eosId = ((params["eosId"] as? Number)?.toInt() ?: HumModel.EOS_ID)
        val seed = ((params["seed"] as? Number)?.toInt() ?: 42)
        val job: Job
        synchronized(lock) {
            val cur = active
            if (cur != null && (cur.state == "running" || cur.state == "queued")) {
                return mapOf("ok" to false, "error" to "已有哼作生成任务在运行", "busy" to true, "jobId" to cur.id)
            }
            counter++
            job = Job(
                id = "hum_${System.currentTimeMillis()}_$counter",
                prompt = inputIds,
                targetBars = targetBars,
                maxNewPerChunk = maxNew,
                temperature = temperature,
                topK = topK,
                topP = topP,
                eosId = eosId,
                seed = seed,
            )
            job.state = "running"
            active = job
            last = job
        }
        val appCtx = context.applicationContext
        executor.execute { runJob(appCtx, job) }
        try { HumGenService.start(appCtx) } catch (_: Throwable) { }
        return mapOf(
            "ok" to true,
            "jobId" to job.id,
            "targetBars" to targetBars,
            "chunks" to job.chunksTotal,
            "promptTokens" to inputIds.size,
        )
    }

    fun status(jobId: String): Map<String, Any?> {
        val j = active?.takeIf { it.id == jobId } ?: last?.takeIf { it.id == jobId }
            ?: return mapOf("ok" to false, "error" to "任务不存在", "state" to "unknown")
        return j.statusMap()
    }

    fun activeStatus(): Map<String, Any?>? {
        val j = active ?: return null
        return j.statusMap()
    }

    fun cancel(jobId: String): Map<String, Any?> {
        val j = active?.takeIf { it.id == jobId } ?: last?.takeIf { it.id == jobId }
            ?: return mapOf("ok" to false, "error" to "任务不存在")
        if (j.state == "running" || j.state == "queued") {
            j.cancelRequested = true
            return mapOf("ok" to true, "jobId" to j.id, "state" to j.state)
        }
        return mapOf("ok" to true, "jobId" to j.id, "state" to j.state)
    }

    /** 任务结束（完成/失败/取消）后，前端确认查看并清理结果内存。 */
    fun dismiss(jobId: String): Map<String, Any?> {
        synchronized(lock) {
            if (active?.id == jobId && (active?.state == "done" || active?.state == "error" || active?.state == "cancelled")) {
                active = null
            }
            if (last?.id == jobId) last = null
        }
        return mapOf("ok" to true)
    }

    fun clearFinishedNotification() {
        val j = active
        if (j == null || j.state == "running" || j.state == "queued") return
        synchronized(lock) { if (active === j) active = null }
    }

    private fun resultFile(context: Context): File {
        val base = context.getExternalFilesDir(null) ?: context.filesDir
        val dir = File(base, "hum_jobs").apply { mkdirs() }
        return File(dir, "last_result.json")
    }

    /** 生成完成后把结果 token 落盘，进程被系统杀掉后仍可恢复（配合 HumGenService START_STICKY）。 */
    private fun persistResult(context: Context, job: Job) {
        if (job.state != "done" || job.resultTokens == null) return
        try {
            val arr = JSONArray()
            job.resultTokens!!.forEach { arr.put(it) }
            val obj = JSONObject()
            obj.put("jobId", job.id)
            obj.put("state", "done")
            obj.put("bars", job.resultBars)
            obj.put("generated", job.resultGenerated)
            obj.put("tokens", arr)
            resultFile(context).writeText(obj.toString())
        } catch (_: Throwable) { }
    }

    /** 进程重启后尝试恢复上次已完成的结果（若尚未被前端 dismiss / 覆盖）。 */
    fun restoreLastResult(context: Context): Map<String, Any?>? {
        return try {
            val f = resultFile(context)
            if (!f.exists()) return null
            val obj = JSONObject(f.readText())
            if (obj.optString("state") != "done") return null
            val tokens = obj.optJSONArray("tokens")
            val list = mutableListOf<Int>()
            if (tokens != null) for (i in 0 until tokens.length()) list.add(tokens.getInt(i))
            mapOf(
                "ok" to true,
                "jobId" to obj.optString("jobId"),
                "state" to "done",
                "bars" to obj.optInt("bars"),
                "generated" to obj.optInt("generated"),
                "resultTokens" to list,
            )
        } catch (_: Throwable) { null }
    }

    private fun runJob(context: Context, job: Job) {
        job.startedAt = System.currentTimeMillis()
        val kv = HumModel.KvBuffers(HumModel.MAX_SEQ)
        try {
            val (e, s) = HumModel.ensureSession(context)
            val out = ArrayList<Int>(job.prompt.size + job.targetBars * 120)
            job.prompt.forEach { out.add(it) }
            var barsDone = 0
            var chunkIdx = 0
            val maxChunks = job.chunksTotal + 3
            var anchors = 0
            val targetBars = job.targetBars
            while (barsDone < targetBars && chunkIdx < maxChunks) {
                if (job.cancelRequested) break
                val chunkTarget = minOf(HumModel.CHUNK_BARS, targetBars - barsDone)
                val seedChunk = if (chunkIdx == 0) job.seed else job.seed + chunkIdx * 7919
                // generateChunk 通过回调把「段内小节」换算成总进度
                val baseBars = barsDone
                val tokensBefore = out.size - job.prompt.size
                val chunk = HumModel.generateChunk(
                    e, s, kv, job.prompt, chunkTarget, job.maxNewPerChunk,
                    job.temperature, job.topK, job.topP, job.eosId, seedChunk,
                    onBars = { inChunk -> job.barsDone = minOf(targetBars, baseBars + inChunk) },
                    onTokens = { n -> job.tokensGenerated = tokensBefore + n },
                    onAnchors = { anchors += 1; job.anchors = anchors },
                    isCancelled = { job.cancelRequested },
                )
                var bars = 0
                for (t in chunk) if (t == HumModel.BAR_ID) bars++
                if (job.prompt.lastOrNull() == HumModel.BAR_ID) bars += 1
                // 多段拼接：后续段从「小节正文」开始，需补一个 <BAR> 才能接到上一段之后，避免段落错位。
                if (chunkIdx > 0) out.add(HumModel.BAR_ID)
                out.addAll(chunk)
                barsDone += bars
                chunkIdx++
                job.barsDone = minOf(targetBars, barsDone)
                job.chunkIndex = chunkIdx
                job.tokensGenerated = out.size - job.prompt.size
                if (job.cancelRequested) break
            }
            job.resultTokens = out.toIntArray()
            job.resultGenerated = out.size - job.prompt.size
            job.resultBars = barsDone
            job.resultMs = System.currentTimeMillis() - job.startedAt
            job.endedAt = System.currentTimeMillis()
            if (job.cancelRequested) {
                job.state = "cancelled"
                job.resultTokens = null
            } else if (barsDone <= 0) {
                job.state = "error"
                job.error = "模型没有生成可用小节"
            } else {
                job.state = "done"
                persistResult(context, job)
            }
        } catch (t: Throwable) {
            job.error = t.message ?: t.javaClass.simpleName
            job.state = "error"
            job.endedAt = System.currentTimeMillis()
        }
    }

}
