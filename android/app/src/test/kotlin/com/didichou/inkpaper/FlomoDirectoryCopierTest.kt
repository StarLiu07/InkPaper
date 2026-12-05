package com.didichou.inkpaper

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.UUID

/**
 * flomo 目录复制的 JVM 单测。
 *
 * 真机上 SAF 的授权、ContentResolver 查询行为无法在桌面复现，这部分交给 Codex
 * 用真实导出包验收；这里用假文档树固定「保留相对目录与文件名、流式复制、失败
 * 清理、名称安全」这些与平台无关的规则。
 */
class FlomoDirectoryCopierTest {
    private class FakeTree(
        private val children: Map<String, List<FlomoDocumentEntry>> = emptyMap(),
        private val files: Map<String, ByteArray> = emptyMap(),
        private val failing: Set<String> = emptySet(),
    ) : FlomoDocumentTree {
        override fun listChildren(documentId: String): List<FlomoDocumentEntry> =
            children[documentId].orEmpty()

        override fun openInput(documentId: String): InputStream {
            if (documentId in failing) {
                throw IOException("读取失败：$documentId")
            }
            return ByteArrayInputStream(files[documentId] ?: ByteArray(0))
        }
    }

    private fun dir(id: String, name: String) = FlomoDocumentEntry(id, name, true)

    private fun file(id: String, name: String) = FlomoDocumentEntry(id, name, false)

    private fun tempTarget(): File {
        val base = File(System.getProperty("java.io.tmpdir"), "flomo-copy-${UUID.randomUUID()}")
        base.mkdirs()
        return File(base, "snapshot")
    }

    @Test
    fun `copy keeps nested relative paths and original names`() {
        val target = tempTarget()
        val tree = FakeTree(
            children = mapOf(
                "root" to listOf(
                    dir("dir1", "导出 目录 %23"),
                    file("html", "清单 1.HTML"),
                ),
                "dir1" to listOf(
                    dir("dir2", "子 #目录"),
                    file("img1", "a b.jpg"),
                ),
                "dir2" to listOf(file("img2", "说明%2F.png")),
            ),
            files = mapOf(
                "html" to "<html>清单</html>".toByteArray(),
                "img1" to "jpg-1".toByteArray(),
                "img2" to "png-2".toByteArray(),
            ),
        )

        FlomoDirectoryCopier.copy(tree, "root", target)

        assertTrue(File(target, "清单 1.HTML").isFile)
        assertEquals("<html>清单</html>", File(target, "清单 1.HTML").readText())
        assertEquals("jpg-1", File(target, "导出 目录 %23/a b.jpg").readText())
        assertEquals(
            "png-2",
            File(target, "导出 目录 %23/子 #目录/说明%2F.png").readText(),
        )
    }

    @Test
    fun `copy streams large files completely`() {
        val target = tempTarget()
        val payload = ByteArray(300 * 1024) { (it % 251).toByte() }
        val tree = FakeTree(
            children = mapOf("root" to listOf(file("big", "big.html"))),
            files = mapOf("big" to payload),
        )

        FlomoDirectoryCopier.copy(tree, "root", target)

        assertTrue(payload.contentEquals(File(target, "big.html").readBytes()))
    }

    @Test
    fun `copy removes the partial snapshot when a read fails`() {
        val target = tempTarget()
        val tree = FakeTree(
            children = mapOf(
                "root" to listOf(file("ok", "first.html"), file("bad", "broken.jpg")),
            ),
            files = mapOf("ok" to "ok".toByteArray()),
            failing = setOf("bad"),
        )

        var failed = false
        try {
            FlomoDirectoryCopier.copy(tree, "root", target)
        } catch (_: IOException) {
            failed = true
        }

        assertTrue("读取失败应向上抛出", failed)
        assertFalse("未完成的快照必须清理，避免半份目录被当成来源", target.exists())
    }

    @Test
    fun `names that could escape the target are flattened inside it`() {
        val target = tempTarget()
        val tree = FakeTree(
            children = mapOf(
                "root" to listOf(
                    file("escape", "../escape.jpg"),
                    file("sep", "sub/inner.jpg"),
                    file("blank", "   "),
                ),
            ),
            files = mapOf(
                "escape" to "e".toByteArray(),
                "sep" to "s".toByteArray(),
                "blank" to "b".toByteArray(),
            ),
        )

        FlomoDirectoryCopier.copy(tree, "root", target)

        val copied = target.listFiles()!!.map { it.name }.toSet()
        assertEquals(setOf(".._escape.jpg", "sub_inner.jpg", "unnamed"), copied)
        assertFalse(
            "不得写到快照目录之外",
            File(target.parentFile, "escape.jpg").exists(),
        )
    }

    @Test
    fun `deeply nested trees stop at the depth limit`() {
        val target = tempTarget()
        val children = mutableMapOf<String, List<FlomoDocumentEntry>>(
            "root" to listOf(dir("d0", "d0")),
        )
        for (index in 0 until 40) {
            children["d$index"] = listOf(dir("d${index + 1}", "d${index + 1}"))
        }
        val tree = FakeTree(children = children)

        var failed = false
        try {
            FlomoDirectoryCopier.copy(tree, "root", target)
        } catch (_: IOException) {
            failed = true
        }

        assertTrue("层级过深应报错而不是无限递归", failed)
        assertFalse(target.exists())
    }

    @Test
    fun `permission loss during copy surfaces as SecurityException`() {
        val target = tempTarget()
        val tree = object : FlomoDocumentTree {
            override fun listChildren(documentId: String) = listOf(
                FlomoDocumentEntry("html", "flomo.html", false),
            )

            override fun openInput(documentId: String): InputStream {
                throw SecurityException("Permission Denial: reading document")
            }
        }

        var permissionDenied = false
        try {
            FlomoDirectoryCopier.copy(tree, "root", target)
        } catch (e: SecurityException) {
            // 复制层原样抛出权限异常，由 importer 的 FlomoImportErrors 归类。
            permissionDenied = FlomoImportErrors.codeFor(e) == FlomoImportErrors.CODE_PERMISSION
        }

        assertTrue("权限异常不能被吞掉或改写成普通读取失败", permissionDenied)
        assertFalse("失败后不留半份快照", target.exists())
    }
}
