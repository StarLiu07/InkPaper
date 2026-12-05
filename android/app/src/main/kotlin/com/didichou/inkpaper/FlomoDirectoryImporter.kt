package com.didichou.inkpaper

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.provider.DocumentsContract
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * flomo 导入的 Android 目录会话。
 *
 * 系统选择器给的是 SAF 文档树，转成普通路径就再也读不到内容了（Xiaomi 14 上
 * `Directory.listSync` 找不到实际存在的 HTML 就是这个原因）。这里用
 * [DocumentsContract] 逐层查询，把整棵树流式复制到应用私有暂存区，Dart 侧只拿
 * 到一份普通目录，原有解析与持久化不用区分来源。
 *
 * 生命周期按会话管理：
 * - `pickDirectory` 选树并生成第一份完整快照，取消返回 null；
 * - `refreshDirectory` 从同一个已授权树重新生成快照，用于「原目录补图后重试」，
 *   旧快照在替换成功后才删除，失败时保留；
 * - `releaseDirectory` 只删本会话的暂存目录，不碰正式附件与用户原目录。
 *
 * 复制在单线程后台执行，所有 [MethodChannel.Result] 都回主线程且至多完成一次。
 */
class FlomoDirectoryImporter(
    private val context: Context,
    private val mainHandler: Handler,
) {
    companion object {
        /** 选择目录的请求码，独立于备份保存的 0x4950。 */
        const val REQUEST_PICK_DIRECTORY = 0x4644

        const val CHANNEL_NAME = "com.didichou.inkpaper/flomo_import"

        /** 暂存根目录，位于应用私有 filesDir 下，不受系统清缓存影响。 */
        private const val STAGING_DIR = "flomo_import"

        private const val COPY_BUFFER = 64 * 1024

        private const val CODE_PICK = "SAF_PICK"
        private const val CODE_PERMISSION = "SAF_PERMISSION"
        private const val CODE_READ = "SAF_READ"
        private const val CODE_BUSY = "SAF_BUSY"
        private const val CODE_SESSION = "SAF_SESSION"
    }

    /** 一个来源选择对应的会话。 */
    private class Session(
        val id: String,
        val treeUri: Uri,
    ) {
        var snapshotRoot: File? = null

        /** 正在执行的复制/刷新数量，释放要等它归零。 */
        var busy = 0

        var releasePending = false
    }

    private val sessions = mutableMapOf<String, Session>()

    private var pendingPick: MethodChannel.Result? = null

    private val copyExecutor: ExecutorService = Executors.newSingleThreadExecutor()

    init {
        // 进程启动时清掉上一次运行留下的暂存目录：只作用于本功能自己的
        // flomo_import 根目录，不碰正式附件和用户原目录。
        try {
            stagingRoot().listFiles()?.forEach { it.deleteRecursively() }
        } catch (_: Exception) {
            // 清理失败不影响本次导入，残留目录会在下次启动再清。
        }
    }

    /** 选择目录并生成快照。用户取消返回 null。 */
    fun pickDirectory(activity: Activity, result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error(CODE_BUSY, "目录选择尚未结束", null)
            return
        }
        val treeSelected = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION,
            )
        }
        pendingPick = result
        try {
            activity.startActivityForResult(treeSelected, REQUEST_PICK_DIRECTORY)
        } catch (e: Exception) {
            pendingPick = null
            result.error(CODE_PICK, e.message ?: "无法打开系统目录选择器", null)
        }
    }

    /** Activity 返回：接管本功能的选择结果，其它请求码不处理。 */
    fun handleActivityResult(resultCode: Int, data: Intent?) {
        val pending = pendingPick ?: return
        pendingPick = null
        if (resultCode != Activity.RESULT_OK) {
            pending.success(null)
            return
        }
        val treeUri = data?.data
        if (treeUri == null) {
            pending.success(null)
            return
        }
        val readFlag = data.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION
        var persisted = false
        try {
            if (readFlag != 0) {
                context.contentResolver.takePersistableUriPermission(treeUri, readFlag)
                persisted = true
            }
        } catch (_: SecurityException) {
            // 个别提供方不允许持久授权：本次复制仍可用，刷新时会明确报错。
        }

        val session = Session(UUID.randomUUID().toString(), treeUri)
        synchronized(sessions) { sessions[session.id] = session }
        beginOp(session)
        copyExecutor.execute {
            try {
                val root = createSnapshotDir(session.id)
                FlomoDirectoryCopier.copy(
                    ResolverTree(context, treeUri),
                    DocumentsContract.getTreeDocumentId(treeUri),
                    root,
                )
                synchronized(session) { session.snapshotRoot = root }
                mainHandler.post {
                    pending.success(
                        mapOf(
                            "sessionId" to session.id,
                            "localRootPath" to root.absolutePath,
                            "persisted" to persisted,
                        ),
                    )
                }
            } catch (e: Exception) {
                removeSession(session.id)
                releasePermission(treeUri, persisted)
                mainHandler.post {
                    pending.error(CODE_READ, e.message ?: "读取来源目录失败", null)
                }
            } finally {
                endOp(session)
            }
        }
    }

    /** 从同一个已授权树重新生成快照，成功后替换旧快照。 */
    fun refreshDirectory(sessionId: String?, result: MethodChannel.Result) {
        val session = synchronized(sessions) { sessions[sessionId] }
        if (sessionId.isNullOrEmpty() || session == null) {
            result.error(CODE_SESSION, "来源会话已释放，请重新选择目录", null)
            return
        }
        beginOp(session)
        copyExecutor.execute {
            try {
                val root = createSnapshotDir(session.id)
                FlomoDirectoryCopier.copy(
                    ResolverTree(context, session.treeUri),
                    DocumentsContract.getTreeDocumentId(session.treeUri),
                    root,
                )
                val previous = synchronized(session) {
                    val old = session.snapshotRoot
                    session.snapshotRoot = root
                    old
                }
                // 旧快照在新快照完整生成后才删，刷新失败时它仍然可读。
                previous?.deleteRecursively()
                mainHandler.post {
                    result.success(
                        mapOf(
                            "sessionId" to session.id,
                            "localRootPath" to root.absolutePath,
                        ),
                    )
                }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error(CODE_READ, e.message ?: "刷新来源目录失败", null)
                }
            } finally {
                endOp(session)
            }
        }
    }

    /** 释放会话暂存目录与持久授权。重复释放安全。 */
    fun releaseDirectory(sessionId: String?, result: MethodChannel.Result) {
        releaseSession(sessionId)
        result.success(true)
    }

    /** Activity 真正销毁（非旋转重建）时清掉所有会话。 */
    fun dispose() {
        pendingPick?.let { pending ->
            pendingPick = null
            mainHandler.post {
                pending.error(CODE_PICK, "页面已关闭，目录选择被取消", null)
            }
        }
        val all = synchronized(sessions) {
            val snapshot = sessions.values.toList()
            sessions.clear()
            snapshot
        }
        all.forEach { releaseSessionFiles(it) }
        copyExecutor.shutdown()
    }

    private fun releaseSession(sessionId: String?) {
        if (sessionId.isNullOrEmpty()) {
            return
        }
        val session = synchronized(sessions) { sessions.remove(sessionId) } ?: return
        synchronized(session) {
            if (session.busy > 0) {
                // 复制/刷新还在跑：等它结束后再删，避免删掉正在写入的目录。
                session.releasePending = true
                return
            }
        }
        releaseSessionFiles(session)
    }

    private fun releaseSessionFiles(session: Session) {
        session.snapshotRoot?.deleteRecursively()
        session.snapshotRoot = null
        stagingRoot().resolve(session.id)?.deleteRecursively()
        releasePermission(session.treeUri, persisted = true)
    }

    private fun releasePermission(treeUri: Uri, persisted: Boolean) {
        if (!persisted) {
            return
        }
        try {
            context.contentResolver.releasePersistableUriPermission(
                treeUri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION,
            )
        } catch (_: Exception) {
            // 授权已被系统回收或提供方不支持持久授权，忽略。
        }
    }

    private fun removeSession(sessionId: String) {
        val session = synchronized(sessions) { sessions.remove(sessionId) } ?: return
        session.snapshotRoot?.deleteRecursively()
        session.snapshotRoot = null
        stagingRoot().resolve(session.id)?.deleteRecursively()
    }

    private fun beginOp(session: Session) {
        synchronized(session) { session.busy += 1 }
    }

    private fun endOp(session: Session) {
        val shouldRelease = synchronized(session) {
            session.busy -= 1
            session.busy <= 0 && session.releasePending
        }
        if (shouldRelease) {
            releaseSessionFiles(session)
        }
    }

    private fun stagingRoot(): File = File(context.filesDir, STAGING_DIR)

    /**
     * 新建一份快照目录。
     *
     * 每次都生成独立目录，刷新期间旧快照仍可读；目录必须落在本会话的暂存根下，
     * 越界直接报错，避免任何路径拼接把文件写到别处。
     */
    @Throws(IOException::class)
    private fun createSnapshotDir(sessionId: String): File {
        val root = stagingRoot()
        val sessionDir = File(root, sessionId)
        val snapshot = File(sessionDir, UUID.randomUUID().toString())
        if (!snapshot.mkdirs()) {
            throw IOException("无法创建暂存目录")
        }
        val canonicalRoot = root.canonicalFile
        if (!snapshot.canonicalFile.toPath().startsWith(canonicalRoot.toPath())) {
            throw IOException("暂存目录越界")
        }
        return snapshot
    }
}

/** 文档树的一层子项。 */
data class FlomoDocumentEntry(
    val documentId: String,
    val displayName: String,
    val isDirectory: Boolean,
)

/**
 * 目录读取入口。
 *
 * 抽成接口是为了让复制逻辑能在 JVM 单测里用假树跑：真机上的 SAF 行为无法在
 * 桌面测试里复现，但「保留相对目录、文件名不变、流式写入、失败清理」这些规则
 * 可以脱离 Android 验证。
 */
interface FlomoDocumentTree {
    fun listChildren(documentId: String): List<FlomoDocumentEntry>

    fun openInput(documentId: String): InputStream
}

/**
 * 把一棵文档树复制到本地目录，保留相对目录与原始文件名。
 *
 * 失败时删除本次未完成的目录，调用方不需要另外清理。
 */
object FlomoDirectoryCopier {
    private const val BUFFER = 64 * 1024

    @Throws(IOException::class)
    fun copy(tree: FlomoDocumentTree, rootDocumentId: String, target: File) {
        if (!target.exists() && !target.mkdirs()) {
            throw IOException("无法创建目标目录")
        }
        try {
            copyDocument(tree, rootDocumentId, target, depth = 0)
        } catch (e: Exception) {
            target.deleteRecursively()
            throw e
        }
    }

    private fun copyDocument(
        tree: FlomoDocumentTree,
        documentId: String,
        target: File,
        depth: Int,
    ) {
        if (depth > 32) {
            throw IOException("目录层级过深")
        }
        for (entry in tree.listChildren(documentId)) {
            val child = File(target, sanitize(entry.displayName))
            if (entry.isDirectory) {
                if (!child.exists() && !child.mkdirs()) {
                    throw IOException("无法创建目录：${entry.displayName}")
                }
                copyDocument(tree, entry.documentId, child, depth + 1)
            } else {
                child.parentFile?.mkdirs()
                tree.openInput(entry.documentId).use { input ->
                    child.outputStream().use { output ->
                        input.copyTo(output, BUFFER)
                    }
                }
            }
        }
    }

    /**
     * 文件名只保留不能在路径里出现的字符之外的原始写法。
     *
     * 中文、空格、百分号、井号都原样保留（附件引用按原文件名解析）；只把路径
     * 分隔符和 `..` 这类会改变目录结构的写法换成下划线。
     */
    internal fun sanitize(rawName: String): String {
        val trimmed = rawName.trim()
        val base = if (trimmed.isEmpty()) "unnamed" else trimmed
        val cleaned = base
            .replace('/', '_')
            .replace('\\', '_')
            .replace("\u0000", "_")
        if (cleaned == "." || cleaned == "..") {
            return "_"
        }
        return cleaned
    }
}

/** 用 ContentResolver 读取一份已授权的文档树。 */
private class ResolverTree(
    private val context: Context,
    private val treeUri: Uri,
) : FlomoDocumentTree {
    override fun listChildren(documentId: String): List<FlomoDocumentEntry> {
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
            treeUri,
            documentId,
        )
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
        )
        val entries = mutableListOf<FlomoDocumentEntry>()
        val cursor = context.contentResolver.query(childrenUri, projection, null, null, null)
            ?: throw IOException("无法读取文档目录")
        cursor.use {
            val idIndex = it.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameIndex = it.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            val mimeIndex = it.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
            if (idIndex < 0 || nameIndex < 0) {
                throw IOException("文档目录结构异常")
            }
            while (it.moveToNext()) {
                val childId = it.getString(idIndex) ?: continue
                val name = it.getString(nameIndex) ?: continue
                val mime = if (mimeIndex >= 0) it.getString(mimeIndex) else null
                entries.add(
                    FlomoDocumentEntry(
                        documentId = childId,
                        displayName = name,
                        isDirectory = mime == DocumentsContract.Document.MIME_TYPE_DIR,
                    ),
                )
            }
        }
        return entries
    }

    override fun openInput(documentId: String): InputStream {
        val uri = DocumentsContract.buildDocumentUriUsingTree(treeUri, documentId)
        return context.contentResolver.openInputStream(uri)
            ?: throw IOException("无法读取文档：$documentId")
    }
}
