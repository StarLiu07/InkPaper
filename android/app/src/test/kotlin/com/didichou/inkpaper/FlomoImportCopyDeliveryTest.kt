package com.didichou.inkpaper

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.io.IOException
import java.util.UUID

/**
 * 结果交付的 JVM 单测。
 *
 * 复现审查指出的窗口：后台复制已经结束，结果排进主线程队列但还没执行，此时
 * 页面释放或 Activity 销毁把空闲会话删掉，排队的回调再执行就会交付已删除的
 * 快照。这里用可手动放行的投递队列把这个顺序摆出来，断言回调只能回
 * SAF_SESSION，且清理只发生一次。
 */
class FlomoImportCopyDeliveryTest {
    /** 记录结果回调，便于断言「只完成一次」。 */
    private class Outcome {
        var successPath: File? = null
        var successCount = 0
        var releasedCount = 0
        var failure: Throwable? = null
        var failureCount = 0

        val callbacks: Int get() = successCount + releasedCount + failureCount
    }

    /**
     * 可控制交付的测试台：
     * - `execute` 立即跑完复制（模拟后台已经结束）；
     * - `post` 只把回调排进队列，由测试决定何时放行；
     * - 清理回调真实删除快照，用来验证「不重复删、不交付死路径」。
     */
    private class Harness {
        val cleaned = mutableListOf<String>()
        val queue = ArrayDeque<() -> Unit>()
        val registry = FlomoSessionRegistry<String> { session ->
            cleaned.add(session.id)
            session.snapshot?.deleteRecursively()
        }
        val outcome = Outcome()

        val delivery = FlomoImportCopyDelivery(
            registry = registry,
            execute = { task ->
                task()
                true
            },
            post = { task -> queue.addLast(task) },
        )

        fun deliverNow() {
            while (queue.isNotEmpty()) {
                queue.removeFirst()()
            }
        }
    }

    private fun snapshotDir(): File {
        val dir = File(System.getProperty("java.io.tmpdir"), "flomo-delivery-${UUID.randomUUID()}")
        dir.mkdirs()
        File(dir, "flomo.html").writeText("<html></html>")
        return dir
    }

    /** pick 风格的交付：复制成功后把快照挂到会话上。 */
    private fun Harness.runPick(
        session: FlomoSessionRegistry.Session<String>,
        root: File = snapshotDir(),
    ) {
        delivery.run(
            session = session,
            copy = { root },
            publish = { registry.attachSnapshot(session, it) },
            onFailure = { error ->
                outcome.failure = error
                outcome.failureCount += 1
            },
            onSuccess = { created ->
                outcome.successPath = created
                outcome.successCount += 1
            },
            onReleased = { outcome.releasedCount += 1 },
        )
    }

    /** refresh 风格的交付：新快照替换旧快照，旧目录当场删除。 */
    private fun Harness.runRefresh(
        session: FlomoSessionRegistry.Session<String>,
        root: File = snapshotDir(),
    ) {
        delivery.run(
            session = session,
            copy = { root },
            publish = { registry.swapSnapshot(session, it)?.deleteRecursively() },
            onFailure = { error ->
                outcome.failure = error
                outcome.failureCount += 1
            },
            onSuccess = { created ->
                outcome.successPath = created
                outcome.successCount += 1
            },
            onReleased = { outcome.releasedCount += 1 },
        )
    }

    @Test
    fun `pick delivered after release must not hand back the deleted snapshot`() {
        val harness = Harness()
        val session = harness.registry.register(UUID.randomUUID().toString(), "tree")!!
        val root = snapshotDir()
        harness.runPick(session, root)

        // 复制已结束、结果还在主线程队列里；这时页面先释放了空闲会话。
        assertEquals(1, harness.queue.size)
        assertTrue(harness.registry.release(session.id))

        harness.deliverNow()

        assertNull("不能交付已删除的快照路径", harness.outcome.successPath)
        assertEquals(0, harness.outcome.successCount)
        assertEquals("应回 SAF_SESSION", 1, harness.outcome.releasedCount)
        assertEquals("结果只能完成一次", 1, harness.outcome.callbacks)
        assertEquals("清理只做一次", listOf(session.id), harness.cleaned)
        assertFalse("快照目录必须已经删掉", root.exists())
    }

    @Test
    fun `pick delivered after dispose must not hand back the deleted snapshot`() {
        val harness = Harness()
        val session = harness.registry.register(UUID.randomUUID().toString(), "tree")!!
        harness.runPick(session)

        harness.registry.close()
        harness.deliverNow()

        assertNull(harness.outcome.successPath)
        assertEquals(0, harness.outcome.successCount)
        assertEquals(1, harness.outcome.releasedCount)
        assertEquals(1, harness.outcome.callbacks)
        assertEquals(listOf(session.id), harness.cleaned)
    }

    @Test
    fun `refresh delivered after release must not hand back the refreshed snapshot`() {
        val harness = Harness()
        val session = harness.registry.register(UUID.randomUUID().toString(), "tree")!!
        val old = snapshotDir()
        harness.registry.attachSnapshot(session, old)

        harness.runRefresh(session)

        // 新快照已生成并替换，旧快照在 publish 里删掉；结果还没交付。
        assertFalse("旧快照应已删除", old.exists())
        assertTrue(harness.registry.release(session.id))

        harness.deliverNow()

        assertNull(harness.outcome.successPath)
        assertEquals(0, harness.outcome.successCount)
        assertEquals(1, harness.outcome.releasedCount)
        assertEquals(1, harness.outcome.callbacks)
        assertEquals("清理只做一次", listOf(session.id), harness.cleaned)
    }

    @Test
    fun `refresh delivered after dispose must not hand back the refreshed snapshot`() {
        val harness = Harness()
        val session = harness.registry.register(UUID.randomUUID().toString(), "tree")!!
        harness.registry.attachSnapshot(session, snapshotDir())

        harness.runRefresh(session)
        harness.registry.close()
        harness.deliverNow()

        assertNull(harness.outcome.successPath)
        assertEquals(0, harness.outcome.successCount)
        assertEquals(1, harness.outcome.releasedCount)
        assertEquals(1, harness.outcome.callbacks)
        assertEquals(listOf(session.id), harness.cleaned)
    }

    @Test
    fun `live session still delivers the snapshot once`() {
        val harness = Harness()
        val session = harness.registry.register(UUID.randomUUID().toString(), "tree")!!
        val root = snapshotDir()
        harness.runPick(session, root)

        harness.deliverNow()
        harness.deliverNow()

        assertEquals(root, harness.outcome.successPath)
        assertEquals(1, harness.outcome.successCount)
        assertEquals(0, harness.outcome.releasedCount)
        assertEquals(1, harness.outcome.callbacks)
        assertTrue("正常交付不应触发清理", harness.cleaned.isEmpty())
        assertTrue(root.exists())
    }

    @Test
    fun `release after delivery is still a single cleanup`() {
        val harness = Harness()
        val session = harness.registry.register(UUID.randomUUID().toString(), "tree")!!
        val root = snapshotDir()
        harness.runPick(session, root)
        harness.deliverNow()

        assertTrue(harness.registry.release(session.id))

        assertEquals(1, harness.outcome.successCount)
        assertEquals(1, harness.outcome.callbacks)
        assertEquals(listOf(session.id), harness.cleaned)
        assertFalse(root.exists())
    }

    @Test
    fun `copy failure keeps the failure classification and cleans once`() {
        val harness = Harness()
        val session = harness.registry.register(UUID.randomUUID().toString(), "tree")!!

        harness.delivery.run(
            session = session,
            copy = { throw IOException("输入流中断") },
            publish = { harness.registry.attachSnapshot(session, it) },
            onFailure = { error ->
                harness.outcome.failure = error
                harness.outcome.failureCount += 1
            },
            onSuccess = { harness.outcome.successPath = it; harness.outcome.successCount += 1 },
            onReleased = { harness.outcome.releasedCount += 1 },
        )
        harness.deliverNow()

        assertTrue(harness.outcome.failure is IOException)
        assertEquals(1, harness.outcome.failureCount)
        assertEquals(0, harness.outcome.successCount)
        assertEquals(1, harness.outcome.callbacks)
        assertEquals(listOf(session.id), harness.cleaned)
        assertEquals(FlomoImportErrors.CODE_READ, FlomoImportErrors.codeFor(harness.outcome.failure!!))
    }

    @Test
    fun `permission failure is still classified as permission loss`() {
        val harness = Harness()
        val session = harness.registry.register(UUID.randomUUID().toString(), "tree")!!

        harness.delivery.run(
            session = session,
            copy = { throw SecurityException("revoked") },
            publish = { harness.registry.attachSnapshot(session, it) },
            onFailure = { harness.outcome.failure = it; harness.outcome.failureCount += 1 },
            onSuccess = { harness.outcome.successPath = it; harness.outcome.successCount += 1 },
            onReleased = { harness.outcome.releasedCount += 1 },
        )
        harness.deliverNow()

        assertEquals(FlomoImportErrors.codeFor(harness.outcome.failure!!), FlomoImportErrors.CODE_PERMISSION)
    }

    @Test
    fun `task that cannot be queued reports released without delivering`() {
        val harness = Harness()
        val session = harness.registry.register(UUID.randomUUID().toString(), "tree")!!
        val closedDelivery = FlomoImportCopyDelivery(
            registry = harness.registry,
            execute = { false },
            post = { harness.queue.addLast(it) },
        )

        val queued = closedDelivery.run(
            session = session,
            copy = { snapshotDir() },
            publish = { },
            onFailure = { harness.outcome.failureCount += 1 },
            onSuccess = { harness.outcome.successCount += 1 },
            onReleased = { harness.outcome.releasedCount += 1 },
        )

        assertFalse(queued)
        assertEquals(0, harness.outcome.successCount)
        assertEquals(1, harness.outcome.releasedCount)
        assertTrue("没排上任务时不应留下快照", harness.cleaned.contains(session.id))
        assertTrue(harness.queue.isEmpty())
    }

    @Test
    fun `failed refresh preserves the old snapshot and allows another attempt`() {
        val harness = Harness()
        val session = harness.registry.register(UUID.randomUUID().toString(), "tree")!!
        val old = snapshotDir()
        harness.registry.attachSnapshot(session, old)
        harness.delivery.run(
            session = session,
            releaseOnFailure = false,
            copy = { throw IOException("refresh interrupted") },
            publish = { harness.registry.swapSnapshot(session, it)?.deleteRecursively() },
            onFailure = { harness.outcome.failureCount += 1 },
            onSuccess = { harness.outcome.successCount += 1 },
            onReleased = { harness.outcome.releasedCount += 1 },
        )
        harness.deliverNow()
        assertEquals(1, harness.outcome.failureCount)
        assertEquals(1, harness.outcome.callbacks)
        assertTrue("failed refresh must retain its source session", harness.registry.isLive(session))
        assertTrue("failed refresh must leave the old snapshot readable", old.exists())
        assertTrue(harness.cleaned.isEmpty())
        harness.runRefresh(session)
        harness.deliverNow()
        assertEquals(1, harness.outcome.successCount)
        assertFalse(old.exists())
        harness.registry.release(session.id)
        assertEquals(listOf(session.id), harness.cleaned)
    }
}
