package com.didichou.inkpaper

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.io.IOException
import java.util.UUID

/**
 * 会话账本的 JVM 单测。
 *
 * 真机上「复制还没结束就 dispose」很难稳定触发，这里直接把时序摆出来：
 * 挂起一次操作 → 释放或销毁 → 放行操作，看清理发生在什么时刻、发生几次。
 */
class FlomoImportSessionRegistryTest {
    private class Recorder(private val deleteSnapshots: Boolean = false) {
        val cleaned = mutableListOf<String>()
        val registry = FlomoSessionRegistry<String> { session ->
            cleaned.add(session.id)
            if (deleteSnapshots) {
                session.snapshot?.deleteRecursively()
            }
        }
    }

    private fun sessionId(): String = UUID.randomUUID().toString()

    @Test
    fun `dispose while a copy is running defers cleanup until it ends`() {
        val recorder = Recorder()
        val id = sessionId()
        val session = recorder.registry.register(id, "content://tree")!!
        recorder.registry.beginOp(session)

        recorder.registry.close()

        assertTrue("销毁后不接受新会话", recorder.registry.isClosed)
        assertTrue("复制未结束时不能删目录", recorder.cleaned.isEmpty())

        val cleanedOnEnd = recorder.registry.endOp(session)

        assertTrue("任务收尾时才清理", cleanedOnEnd)
        assertEquals(listOf(id), recorder.cleaned)

        // 收尾之后重复通知不能再删一次。
        assertFalse(recorder.registry.endOp(session))
        assertEquals(listOf(id), recorder.cleaned)
    }

    @Test
    fun `a copy that ends after dispose must not hand back a deleted snapshot`() {
        val recorder = Recorder(deleteSnapshots = true)
        val snapshot = File.createTempFile("flomo-snapshot", "").apply {
            deleteOnExit()
            delete()
            mkdirs()
        }
        val session = recorder.registry.register(sessionId(), "content://tree")!!
        recorder.registry.attachSnapshot(session, snapshot)
        recorder.registry.beginOp(session)

        recorder.registry.close()
        val cleanedOnEnd = recorder.registry.endOp(session)

        assertTrue("已释放的会话必须告知调用方，不能交付快照", cleanedOnEnd)
        assertFalse("快照目录应已删除", snapshot.exists())
    }

    @Test
    fun `dispose cleans idle sessions right away`() {
        val recorder = Recorder()
        val idle = recorder.registry.register(sessionId(), "content://idle")!!

        recorder.registry.close()

        assertEquals(listOf(idle.id), recorder.cleaned)
        assertFalse(recorder.registry.endOp(idle))
        assertEquals(1, recorder.cleaned.size)
    }

    @Test
    fun `closed registry rejects new sessions and lookups`() {
        val recorder = Recorder()
        val existing = recorder.registry.register(sessionId(), "content://tree")!!

        recorder.registry.close()

        assertNull(recorder.registry.register(sessionId(), "content://late"))
        assertNull("销毁后刷新拿不到旧会话", recorder.registry.find(existing.id))
    }

    @Test
    fun `release while busy waits for the running op and cleans once`() {
        val recorder = Recorder()
        val id = sessionId()
        val session = recorder.registry.register(id, "content://tree")!!
        recorder.registry.beginOp(session)

        assertTrue(recorder.registry.release(id))
        assertTrue("忙碌时只登记，不删", recorder.cleaned.isEmpty())
        assertFalse("重复释放是空操作", recorder.registry.release(id))

        assertTrue(recorder.registry.endOp(session))
        assertEquals(listOf(id), recorder.cleaned)
    }

    @Test
    fun `release of an idle session cleans immediately`() {
        val recorder = Recorder()
        val id = sessionId()
        recorder.registry.register(id, "content://tree")

        assertTrue(recorder.registry.release(id))

        assertEquals(listOf(id), recorder.cleaned)
        assertFalse(recorder.registry.release(id))
    }

    @Test
    fun `endOp without a pending release reports nothing cleaned`() {
        val recorder = Recorder()
        val session = recorder.registry.register(sessionId(), "content://tree")!!
        recorder.registry.beginOp(session)

        assertFalse(recorder.registry.endOp(session))
        assertTrue(recorder.cleaned.isEmpty())
    }

    @Test
    fun `snapshot swap keeps the previous snapshot for the caller to delete`() {
        val recorder = Recorder()
        val session = recorder.registry.register(sessionId(), "content://tree")!!
        val first = File(System.getProperty("java.io.tmpdir"), "flomo-old-${UUID.randomUUID()}")
        val second = File(System.getProperty("java.io.tmpdir"), "flomo-new-${UUID.randomUUID()}")

        recorder.registry.attachSnapshot(session, first)
        val previous = recorder.registry.swapSnapshot(session, second)

        assertEquals(first, previous)
        assertNotNull(second)
    }

    @Test
    fun `isLive tracks release and close`() {
        val recorder = Recorder()
        val session = recorder.registry.register(sessionId(), "content://tree")!!
        assertTrue(recorder.registry.isLive(session))

        recorder.registry.release(session.id)
        assertFalse("释放后不能再交付快照", recorder.registry.isLive(session))

        val other = recorder.registry.register(sessionId(), "content://tree")!!
        recorder.registry.close()
        assertFalse("销毁后不能再交付快照", recorder.registry.isLive(other))
    }

    @Test
    fun `security failures during copy are classified as permission loss`() {
        assertEquals(
            FlomoImportErrors.CODE_PERMISSION,
            FlomoImportErrors.codeFor(SecurityException("Permission Denial")),
        )
        assertEquals(
            FlomoImportErrors.CODE_PERMISSION,
            FlomoImportErrors.codeFor(IOException("读取失败", SecurityException("revoked"))),
        )
        assertEquals(
            FlomoImportErrors.CODE_READ,
            FlomoImportErrors.codeFor(IOException("输入流中断")),
        )
        assertEquals(
            FlomoImportErrors.CODE_READ,
            FlomoImportErrors.codeFor(IOException("外层", IllegalStateException("内层"))),
        )
    }

    @Test
    fun `error codes match the Dart channel contract`() {
        assertEquals("SAF_PICK", FlomoImportErrors.CODE_PICK)
        assertEquals("SAF_PERMISSION", FlomoImportErrors.CODE_PERMISSION)
        assertEquals("SAF_READ", FlomoImportErrors.CODE_READ)
        assertEquals("SAF_BUSY", FlomoImportErrors.CODE_BUSY)
        assertEquals("SAF_SESSION", FlomoImportErrors.CODE_SESSION)
    }
}
