package com.chenglu.recorder

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Random

/**
 * 哼作采样器纯函数回归测试：锁住 topK / topP / temperature / banIndex 各分支，
 * 后续对齐训练侧采样实现时跑这一组即可发现回归，无需真机试错。
 */
class HumModelSampleTest {

    @Test
    fun greedyReturnsArgmaxExcludingBan() {
        val logits = floatArrayOf(0.1f, 0.9f, 0.5f, 0.3f)
        // temperature <= 0 走 argmax
        assertEquals(1, HumModel.sampleNext(logits, 0.0, 50, 0.95, Random(1)))
        // ban 掉最大项后应落到次大项
        assertEquals(2, HumModel.sampleNext(logits, 0.0, 50, 0.95, Random(1), banIndex = 1))
    }

    @Test
    fun topKOnePicksDominantToken() {
        // 只有一个高 logit，topK=1 时无论随机数如何都应稳定选中它
        val logits = floatArrayOf(0f, 5f, 0f, 0f)
        for (seed in 0 until 20) {
            val r = Random(seed.toLong())
            assertEquals(1, HumModel.sampleNext(logits, 0.8, 1, 0.95, r))
        }
    }

    @Test
    fun deterministicForSameSeed() {
        val logits = floatArrayOf(1f, 2f, 3f, 4f, 5f)
        val a = (0 until 10).map { HumModel.sampleNext(logits, 0.85, 50, 0.95, Random(42)) }
        val b = (0 until 10).map { HumModel.sampleNext(logits, 0.85, 50, 0.95, Random(42)) }
        assertEquals(a, b)
    }

    @Test
    fun neverReturnsBannedIndex() {
        val logits = floatArrayOf(0f, 0f, 0f, 0f, 0f, 10f)
        for (seed in 0 until 30) {
            val r = Random(seed.toLong())
            val v = HumModel.sampleNext(logits, 0.85, 50, 0.95, r, banIndex = 5)
            assertTrue("返回了被禁用的索引 $v", v != 5)
        }
    }

    @Test
    fun allTopProbabilitiesRemainWithinRange() {
        val logits = floatArrayOf(0.2f, 0.3f, 0.1f, 0.4f, 0.05f)
        for (seed in 0 until 50) {
            val r = Random(seed.toLong())
            val v = HumModel.sampleNext(logits, 0.85, 50, 0.95, r)
            assertTrue("采样索引越界 $v", v in logits.indices)
        }
    }
}
