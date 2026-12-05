package com.didichou.inkpaper

import java.io.File

/**
 * flomo 目录读取的错误码与分类。
 *
 * 这些字符串是 Dart 侧 `FlomoImportDirectoryService` 的契约：`SAF_PERMISSION`
 * 会让页面提示重新授权并停止自动重试，`SAF_READ` 只是本次读取失败、可以再试。
 * 真机上授权被回收时，`ContentResolver` 抛的是 [SecurityException]（有时被别的
 * 异常包了一层），因此按 cause 链判断，而不是只看最外层类型。
 */
internal object FlomoImportErrors {
    const val CODE_PICK = "SAF_PICK"
    const val CODE_PERMISSION = "SAF_PERMISSION"
    const val CODE_READ = "SAF_READ"
    const val CODE_BUSY = "SAF_BUSY"
    const val CODE_SESSION = "SAF_SESSION"

    /** 读取途中的权限异常 → 授权失效；其余都算普通读取失败。 */
    fun codeFor(error: Throwable): String = if (isPermissionDenied(error)) {
        CODE_PERMISSION
    } else {
        CODE_READ
    }

    fun isPermissionDenied(error: Throwable): Boolean {
        var current: Throwable? = error
        var depth = 0
        while (current != null && depth < 8) {
            if (current is SecurityException) {
                return true
            }
            val next = current.cause
            if (next === current) {
                break
            }
            current = next
            depth += 1
        }
        return false
    }
}

/**
 * 目录会话的账本：谁在用这份快照，什么时候可以删。
 *
 * 只做记账，不碰 Android 与通道，所以可以在 JVM 单测里复现「复制还没结束就
 * dispose」这种真机上很难稳定触发的时序：
 * - [beginOp] / [endOp] 标记复制与刷新；
 * - [release] 对应页面释放，忙碌时只登记，等 [endOp] 归零再清理；
 * - [close] 对应 Activity 销毁，规则与 [release] 相同，同时不再接受新会话。
 *
 * 清理动作（删目录、归还授权）由 [onCleanup] 注入，保证每个会话至多一次。
 */
internal class FlomoSessionRegistry<T>(
    private val onCleanup: (Session<T>) -> Unit,
) {
    class Session<T> internal constructor(
        val id: String,
        val payload: T,
    ) {
        /** 正在执行的复制/刷新数量。 */
        internal var busy = 0

        /** 已请求释放，但要等在途操作结束。 */
        internal var releasePending = false

        /** 本会话当前的快照目录，刷新时会被替换。 */
        internal var snapshot: File? = null

        /** 清理只允许发生一次，避免重复删目录或重复归还授权。 */
        internal var cleaned = false
    }

    private val sessions = LinkedHashMap<String, Session<T>>()
    private var closed = false

    /** 销毁之后不再接受新会话，也不再查询旧会话。 */
    val isClosed: Boolean
        get() = synchronized(this) { closed }

    fun register(id: String, payload: T): Session<T>? = synchronized(this) {
        if (closed) {
            null
        } else {
            Session(id, payload).also { sessions[id] = it }
        }
    }

    fun find(id: String?): Session<T>? = synchronized(this) {
        if (closed || id == null) null else sessions[id]
    }

    /**
     * 会话是否仍然有效：没被释放、没被关闭，且还在账本里。
     *
     * 结果回调排队期间可能已经发生释放或销毁，交付前要用它再确认一次。
     */
    fun isLive(session: Session<T>): Boolean = synchronized(this) {
        !closed && sessions[session.id] === session
    }

    fun attachSnapshot(session: Session<T>, snapshot: File) {
        synchronized(session) { session.snapshot = snapshot }
    }

    /** 换上新的快照并返回旧快照，调用方在新快照完整生成后删除旧目录。 */
    fun swapSnapshot(session: Session<T>, snapshot: File): File? = synchronized(session) {
        val previous = session.snapshot
        session.snapshot = snapshot
        previous
    }

    fun beginOp(session: Session<T>) {
        synchronized(session) { session.busy += 1 }
    }

    /**
     * 结束一次操作。
     *
     * 返回 true 表示这次调用完成了清理：此时会话已被释放，不能再把快照路径
     * 交给 Dart，否则交付的是即将或已经删除的目录。
     */
    fun endOp(session: Session<T>): Boolean {
        val shouldCleanup = synchronized(session) {
            if (session.busy > 0) {
                session.busy -= 1
            }
            session.busy <= 0 && session.releasePending
        }
        if (!shouldCleanup) {
            return false
        }
        return cleanupOnce(session)
    }

    /** 页面释放；未知会话直接忽略，重复释放安全。 */
    fun release(id: String?): Boolean {
        val session = synchronized(this) {
            if (id == null) {
                null
            } else {
                sessions.remove(id)
            }
        } ?: return false
        val busy = synchronized(session) {
            if (session.busy > 0) {
                session.releasePending = true
                true
            } else {
                false
            }
        }
        if (!busy) {
            cleanupOnce(session)
        }
        return true
    }

    /** Activity 销毁：不再接受新会话，空闲的立刻清理，忙碌的等任务收尾。 */
    fun close() {
        val pending = synchronized(this) {
            closed = true
            val all = sessions.values.toList()
            sessions.clear()
            all
        }
        pending.forEach { session ->
            val busy = synchronized(session) {
                if (session.busy > 0) {
                    session.releasePending = true
                    true
                } else {
                    false
                }
            }
            if (!busy) {
                cleanupOnce(session)
            }
        }
    }

    private fun cleanupOnce(session: Session<T>): Boolean {
        val first = synchronized(session) {
            if (session.cleaned) {
                false
            } else {
                session.cleaned = true
                true
            }
        }
        if (first) {
            onCleanup(session)
        }
        return first
    }
}
