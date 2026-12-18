package com.didichou.inkpaper

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.database.sqlite.SQLiteDatabase
import android.net.Uri
import android.os.Build
import android.text.SpannableString
import android.text.Spanned
import android.text.style.StrikethroughSpan
import android.view.View
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors

internal val pinnedWidgetPrefsLock = Any()

private data class PinnedTodoItem(
    val line: Int,
    val checked: Boolean,
    val text: String,
)

private val PINNED_TOGGLE_LINE =
    Regex("""^(\s*(?:[-*+]|\d{1,9}[.)])\s+)\[([ xX])\](\s+.+)$""")
private val PINNED_FENCE_MARKER = Regex("""^[ \t]*(`{3,}|~{3,})(.*)$""")

/// 与 Dart 侧 MarkdownFence 同口径：跟踪围栏代码块，块内不解析待办。
private class PinnedMarkdownFence {
    private var opening: String? = null

    fun consume(line: String): Boolean {
        val current = opening
        val match = PINNED_FENCE_MARKER.find(line)
        if (current != null) {
            if (match != null) {
                val marker = match.groupValues[1]
                if (marker.startsWith(current) &&
                    match.groupValues[2].trim().isEmpty()
                ) {
                    opening = null
                }
            }
            return true
        }
        if (match == null) {
            return false
        }
        opening = match.groupValues[1]
        return true
    }
}

private fun parsePinnedTodos(pinned: JSONObject): List<PinnedTodoItem> {
    val array = pinned.optJSONArray("todos") ?: return emptyList()
    val result = mutableListOf<PinnedTodoItem>()
    for (index in 0 until array.length()) {
        val item = array.optJSONObject(index) ?: continue
        val text = item.optString("text")
        val line = item.optInt("line", -1)
        if (line < 0) {
            continue
        }
        result.add(
            PinnedTodoItem(
                line = line,
                checked = item.optBoolean("checked", false),
                text = text,
            )
        )
    }
    return result.sortedWith(
        compareBy<PinnedTodoItem> { it.checked }.thenBy { it.line }
    )
}

private fun toggleTodoLine(content: String, lineNumber: Int): String? {
    val lines = content.split('\n').toMutableList()
    if (lineNumber < 0 || lineNumber >= lines.size) {
        return null
    }
    val fence = PinnedMarkdownFence()
    for (index in 0..lineNumber) {
        if (fence.consume(lines[index]) && index == lineNumber) {
            return null
        }
    }
    val match = PINNED_TOGGLE_LINE.find(lines[lineNumber]) ?: return null
    val prefix = match.groupValues[1]
    val checkStatus = match.groupValues[2]
    val suffix = match.groupValues[3]
    val newStatus = if (checkStatus.trim().isEmpty()) "x" else " "
    lines[lineNumber] = "$prefix[$newStatus]$suffix"
    return lines.joinToString("\n")
}

/// 置顶笔记小组件：把 Note.isPinned 的那一条常驻桌面。
/// 对应 flomo 的「置顶」组件（大 4×4 / 小 4×2 两档）。
///
/// 正文区用 ListView 呈现：待办清单可逐行勾选、普通长文可上下滚动。
/// 点击头部/底部/外层容器直达笔记详情页；没有置顶时退回首页。
abstract class BasePinnedWidgetProvider : BaseInkPaperWidgetProvider() {
    protected abstract val wide: Boolean

    override fun updateWidget(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int
    ) {
        val layoutRes = if (wide) {
            R.layout.inkpaper_pinned_widget_large
        } else {
            R.layout.inkpaper_pinned_widget_compact
        }
        val views = RemoteViews(context.packageName, layoutRes)
        val snapshot = snapshot(context)
        val hasSnapshot = !snapshot?.optString("generatedAt").isNullOrBlank()
        val pinned = snapshot?.optJSONObject("pinnedNote")

        applyGlassBackground(context, views)

        if (pinned == null) {
            views.setViewVisibility(R.id.inkpaper_widget_pinned_list, View.GONE)
            views.setViewVisibility(R.id.inkpaper_widget_pinned_text, View.VISIBLE)
            views.setTextViewText(
                R.id.inkpaper_widget_pinned_text,
                if (hasSnapshot) {
                    "还没有置顶笔记。长按一条笔记选「置顶」，它就会一直待在这里。"
                } else {
                    "打开 InkPaper 同步小组件"
                }
            )
            views.setTextViewText(R.id.inkpaper_widget_pinned_label, "置顶")
            views.setViewVisibility(R.id.inkpaper_widget_pinned_title, View.VISIBLE)
            views.setTextViewText(R.id.inkpaper_widget_pinned_title, "")
            views.setViewVisibility(R.id.inkpaper_widget_pinned_progress, View.GONE)
            views.setTextViewText(R.id.inkpaper_widget_pinned_time, "")
            views.setOnClickPendingIntent(
                R.id.inkpaper_widget_glass_root,
                launchAppPendingIntent(context, 20 + layoutRes)
            )
            appWidgetManager.updateAppWidget(appWidgetId, views)
            return
        }

        val noteId = pinned.optString("id")
        val hasNoteId = noteId.isNotBlank()
        val todos = parsePinnedTodos(pinned)
        val todoMode = todos.isNotEmpty()
        val title = if (pinned.isNull("title")) {
            ""
        } else {
            pinned.optString("title").trim()
        }

        views.setViewVisibility(R.id.inkpaper_widget_pinned_text, View.GONE)
        views.setViewVisibility(R.id.inkpaper_widget_pinned_list, View.VISIBLE)
        views.setViewVisibility(R.id.inkpaper_widget_pinned_title, View.VISIBLE)
        views.setTextViewText(R.id.inkpaper_widget_pinned_title, title)

        if (todoMode) {
            views.setTextViewText(
                R.id.inkpaper_widget_pinned_label,
                if (title.isEmpty()) "置顶待办" else "待办"
            )
            val total = todos.size
            val completed = todos.count { it.checked }
            views.setViewVisibility(R.id.inkpaper_widget_pinned_progress, View.VISIBLE)
            views.setTextViewText(
                R.id.inkpaper_widget_pinned_progress,
                if (completed == total && total > 0) {
                    "✓ $completed/$total"
                } else {
                    "$completed/$total"
                }
            )
            if (wide) {
                views.setViewVisibility(R.id.inkpaper_widget_pinned_time, View.VISIBLE)
                views.setTextViewText(R.id.inkpaper_widget_pinned_time, caption(pinned))
            } else {
                views.setViewVisibility(R.id.inkpaper_widget_pinned_time, View.GONE)
            }
        } else {
            views.setTextViewText(R.id.inkpaper_widget_pinned_label, "置顶")
            views.setViewVisibility(R.id.inkpaper_widget_pinned_progress, View.GONE)
            views.setViewVisibility(R.id.inkpaper_widget_pinned_time, View.VISIBLE)
            views.setTextViewText(
                R.id.inkpaper_widget_pinned_time,
                if (wide) caption(pinned) else createdAtLabel(pinned)
            )
        }

        val adapterIntent = Intent(context, InkPaperPinnedListService::class.java).apply {
            putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId)
            putExtra(InkPaperPinnedListService.EXTRA_NOTE_ID, noteId)
            putExtra(InkPaperPinnedListService.EXTRA_WIDE, wide)
            data = Uri.parse(
                "inkpaperwidget://pinned/$appWidgetId/${if (wide) "wide" else "compact"}"
            )
        }
        views.setRemoteAdapter(R.id.inkpaper_widget_pinned_list, adapterIntent)
        views.setPendingIntentTemplate(
            R.id.inkpaper_widget_pinned_list,
            if (todoMode) {
                toggleTodoTemplatePendingIntent(context)
            } else {
                textTemplatePendingIntent(context)
            }
        )

        val deepLink = if (hasNoteId) {
            deepLinkPendingIntent(context, "inkpaper://note/$noteId", 40 + layoutRes)
        } else {
            launchAppPendingIntent(context, 20 + layoutRes)
        }
        views.setOnClickPendingIntent(R.id.inkpaper_widget_glass_root, deepLink)
        views.setOnClickPendingIntent(R.id.inkpaper_widget_pinned_header, deepLink)
        if (wide) {
            views.setOnClickPendingIntent(R.id.inkpaper_widget_pinned_footer, deepLink)
        }

        appWidgetManager.updateAppWidget(appWidgetId, views)
        appWidgetManager.notifyAppWidgetViewDataChanged(
            appWidgetId,
            R.id.inkpaper_widget_pinned_list
        )
    }

    /// 待办行点击模板：携带动作的广播模板，行内 fillInIntent 补上 noteId 与行号。
    /// Android 12+ 必须用 FLAG_MUTABLE，否则系统无法填入行级 extras。
    private fun toggleTodoTemplatePendingIntent(context: Context): PendingIntent {
        val intent = Intent(
            context,
            InkPaperPinnedTodoToggleReceiver::class.java
        ).apply {
            action = ACTION_TOGGLE_PINNED_TODO
        }
        val mutableFlag =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                PendingIntent.FLAG_MUTABLE
            } else {
                0
            }
        return PendingIntent.getBroadcast(
            context,
            70 + (if (wide) 1 else 0),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or mutableFlag
        )
    }

    /// 普通文本行点击模板：与随机回顾同款，行内 fillInIntent 带笔记深链。
    private fun textTemplatePendingIntent(context: Context): PendingIntent {
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setPackage(context.packageName)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val mutableFlag =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                PendingIntent.FLAG_MUTABLE
            } else {
                0
            }
        return PendingIntent.getActivity(
            context,
            72 + (if (wide) 1 else 0),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or mutableFlag
        )
    }

    /// 大卡底部一行：「时间 · #标签」；标签为空就只留时间。
    private fun caption(note: JSONObject): String {
        val time = createdAtLabel(note)
        if (time.isBlank()) return ""
        val tags = note.optJSONArray("tags") ?: return time
        val tagText = buildString {
            for (index in 0 until tags.length()) {
                val tag = tags.optString(index).trim()
                if (tag.isEmpty()) continue
                if (isNotEmpty()) append(' ')
                append(if (tag.startsWith("#")) tag else "#$tag")
            }
        }
        return if (tagText.isBlank()) time else "$time · $tagText"
    }

    /// Dart 侧格式化好的本地时间直接取用；老快照才退回裁 ISO 串。
    /// 这里坚决不解析成时间对象——Memos 的 ISO 串带 Z 但其实是本地挂钟时间。
    private fun createdAtLabel(note: JSONObject): String {
        val label = note.optString("createdAtLabel")
        if (label.isNotBlank()) return label
        val iso = note.optString("createdAt")
        if (iso.length < 16) return ""
        return iso.substring(0, 10) + " " + iso.substring(11, 16)
    }

    companion object {
        const val ACTION_TOGGLE_PINNED_TODO =
            "com.didichou.inkpaper.action.TOGGLE_PINNED_TODO"
        const val EXTRA_NOTE_ID = "inkpaper.pinnedNoteId"
        const val EXTRA_LINE_NUMBER = "inkpaper.pinnedLineNumber"
        const val KEY_WIDGET_MUTATED_NOTE_IDS = "widget_mutated_note_ids"
    }
}

/// 置顶 · 4×4：整条读完的量。
class InkPaperPinnedWidgetProvider : BasePinnedWidgetProvider() {
    override val wide = true
}

/// 置顶 · 4×2：更紧凑的横条。
class InkPaperPinnedCompactWidgetProvider : BasePinnedWidgetProvider() {
    override val wide = false
}

/// 待办行勾选的私有广播接收器：与桌面 Provider 分离，只由 RemoteViews 点击模板触发。
class InkPaperPinnedTodoToggleReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != BasePinnedWidgetProvider.ACTION_TOGGLE_PINNED_TODO) {
            return
        }
        val noteId = intent.getStringExtra(BasePinnedWidgetProvider.EXTRA_NOTE_ID).orEmpty()
        val lineNumber = intent.getIntExtra(BasePinnedWidgetProvider.EXTRA_LINE_NUMBER, -1)
        if (noteId.isBlank() || lineNumber < 0) {
            return
        }
        val appContext = context.applicationContext
        val pendingResult = goAsync()
        toggleExecutor.execute {
            try {
                togglePinnedTodo(appContext, noteId, lineNumber)
            } catch (e: Exception) {
                ReleaseLog.e("PinnedWidget", "❌ 切换置顶待办失败: ${e.message}")
            } finally {
                pendingResult.finish()
            }
        }
    }

    /// 在后台线程直接改本地 notes.db：按 Dart TodoParser.toggleTodoAtLine 的
    /// 同一套围栏跳过与正则规则翻转目标行，并同步 updatedAt。
    private fun togglePinnedTodo(context: Context, noteId: String, lineNumber: Int) {
        val dbFile = context.getDatabasePath("notes.db")
        if (!dbFile.exists()) {
            ReleaseLog.e("PinnedWidget", "❌ notes.db 不存在，无法切换待办")
            return
        }
        val db = SQLiteDatabase.openDatabase(
            dbFile.path,
            null,
            SQLiteDatabase.OPEN_READWRITE
        )
        try {
            db.rawQuery("PRAGMA busy_timeout = 3000", null).use { cursor ->
                cursor.moveToFirst()
            }
            var content: String? = null
            db.rawQuery(
                "SELECT content FROM notes WHERE id = ? " +
                    "AND IFNULL(rowStatus, 'NORMAL') <> 'DELETED'",
                arrayOf(noteId)
            ).use { cursor ->
                if (cursor.moveToFirst()) {
                    content = cursor.getString(0)
                }
            }
            val original = content ?: return
            val toggled = toggleTodoLine(original, lineNumber) ?: return
            val updatedAt = SimpleDateFormat(
                "yyyy-MM-dd'T'HH:mm:ss.SSS",
                Locale.US
            ).format(Date())
            val values = ContentValues().apply {
                put("content", toggled)
                put("updatedAt", updatedAt)
            }
            val updated = db.update("notes", values, "id = ?", arrayOf(noteId))
            if (updated <= 0) {
                return
            }
        } finally {
            db.close()
        }

        updateSnapshotAfterToggle(context, noteId, lineNumber)
        MainActivity.notifyWidgetNoteMutated(noteId)
        notifyPinnedWidgets(context)
    }

    /// 乐观更新快照里的 pinnedNote.todos / todoStats / today.pendingTodos，
    /// 并把 noteId 记入待 Flutter 回读的集合，避免桌面短暂显示旧数据。
    private fun updateSnapshotAfterToggle(
        context: Context,
        noteId: String,
        lineNumber: Int
    ) {
        val prefs = context.getSharedPreferences(
            BaseInkPaperWidgetProvider.PREFS_NAME,
            Context.MODE_PRIVATE
        )
        synchronized(pinnedWidgetPrefsLock) {
            val editor = prefs.edit()
            val raw = prefs.getString(BaseInkPaperWidgetProvider.SNAPSHOT_KEY, null)
            if (!raw.isNullOrBlank()) {
                try {
                    val snapshot = JSONObject(raw)
                    val pinned = snapshot.optJSONObject("pinnedNote")
                    val todos = pinned?.optJSONArray("todos")
                    if (pinned != null &&
                        pinned.optString("id") == noteId &&
                        todos != null
                    ) {
                        val entries = mutableListOf<PinnedTodoItem>()
                        var oldPending = 0
                        var targetFound = false
                        for (index in 0 until todos.length()) {
                            val item = todos.optJSONObject(index) ?: continue
                            val line = item.optInt("line", -1)
                            if (line < 0) continue
                            val checked = item.optBoolean("checked", false)
                            if (!checked) {
                                oldPending++
                            }
                            if (line == lineNumber) {
                                targetFound = true
                            }
                            entries.add(
                                PinnedTodoItem(
                                    line = line,
                                    checked = if (line == lineNumber) !checked else checked,
                                    text = item.optString("text"),
                                )
                            )
                        }
                        if (targetFound && entries.isNotEmpty()) {
                            val sorted = entries.sortedWith(
                                compareBy<PinnedTodoItem> { it.checked }
                                    .thenBy { it.line }
                            )
                            val nextTodos = JSONArray()
                            for (todo in sorted) {
                                nextTodos.put(
                                    JSONObject()
                                        .put("line", todo.line)
                                        .put("checked", todo.checked)
                                        .put("text", todo.text)
                                )
                            }
                            pinned.put("todos", nextTodos)
                            val total = sorted.size
                            val completed = sorted.count { it.checked }
                            val newPending = total - completed
                            pinned.put(
                                "todoStats",
                                JSONObject()
                                    .put("total", total)
                                    .put("completed", completed)
                                    .put("pending", newPending)
                            )
                            val today = snapshot.optJSONObject("today")
                            if (today != null) {
                                val currentPending = today.optInt("pendingTodos", 0)
                                today.put(
                                    "pendingTodos",
                                    (currentPending + newPending - oldPending)
                                        .coerceAtLeast(0)
                                )
                            }
                            editor.putString(
                                BaseInkPaperWidgetProvider.SNAPSHOT_KEY,
                                snapshot.toString()
                            )
                        }
                    }
                } catch (e: Exception) {
                    ReleaseLog.e("PinnedWidget", "❌ 更新待办快照失败: ${e.message}")
                }
            }

            val mutated = prefs.getStringSet(
                BasePinnedWidgetProvider.KEY_WIDGET_MUTATED_NOTE_IDS,
                emptySet()
            )?.toMutableSet() ?: mutableSetOf()
            mutated.add(noteId)
            editor.putStringSet(
                BasePinnedWidgetProvider.KEY_WIDGET_MUTATED_NOTE_IDS,
                mutated
            )
            editor.apply()
        }
    }

    private fun notifyPinnedWidgets(context: Context) {
        val manager = AppWidgetManager.getInstance(context)
        val components = arrayOf(
            ComponentName(context, InkPaperPinnedWidgetProvider::class.java),
            ComponentName(context, InkPaperPinnedCompactWidgetProvider::class.java),
        )
        for (component in components) {
            val ids = manager.getAppWidgetIds(component)
            if (ids.isNotEmpty()) {
                manager.notifyAppWidgetViewDataChanged(
                    ids,
                    R.id.inkpaper_widget_pinned_list
                )
            }
        }
        updateAllInkPaperWidgets(context)
    }

    companion object {
        private val toggleExecutor = Executors.newSingleThreadExecutor()
    }
}

/// 置顶笔记正文/待办清单的滚动数据源（RemoteViews 集合视图）。
class InkPaperPinnedListService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsService.RemoteViewsFactory =
        InkPaperPinnedListFactory(this, intent)

    companion object {
        const val EXTRA_NOTE_ID = "inkpaper.pinnedNoteId"
        const val EXTRA_WIDE = "inkpaper.pinnedWide"
    }
}

class InkPaperPinnedListFactory(
    private val context: Context,
    private val intent: Intent
) : RemoteViewsService.RemoteViewsFactory {
    private var todos: List<PinnedTodoItem> = emptyList()
    private var todoMode = false
    private var noteId = ""
    private var plainText = ""
    private var hasSnapshot = false

    override fun onCreate() {}

    override fun onDataSetChanged() {
        val raw = context
            .getSharedPreferences(BaseInkPaperWidgetProvider.PREFS_NAME, Context.MODE_PRIVATE)
            .getString(BaseInkPaperWidgetProvider.SNAPSHOT_KEY, null)
        val snapshot = try {
            if (raw.isNullOrBlank()) null else JSONObject(raw)
        } catch (e: Exception) {
            null
        }
        hasSnapshot = !snapshot?.optString("generatedAt").isNullOrBlank()
        val pinned = snapshot?.optJSONObject("pinnedNote")
        noteId = pinned?.optString("id").orEmpty()
        if (pinned == null) {
            todos = emptyList()
            todoMode = false
            plainText = if (hasSnapshot) {
                "还没有置顶笔记。长按一条笔记选「置顶」，它就会一直待在这里。"
            } else {
                "打开 InkPaper 同步小组件"
            }
            return
        }
        val parsed = parsePinnedTodos(pinned)
        if (parsed.isNotEmpty()) {
            todos = parsed
            todoMode = true
            plainText = ""
            return
        }
        todos = emptyList()
        todoMode = false
        val wide = intent.getBooleanExtra(InkPaperPinnedListService.EXTRA_WIDE, true)
        val preview = if (wide) {
            pinned.optString("previewLong").takeIf { it.isNotBlank() }
                ?: pinned.optString("preview")
        } else {
            pinned.optString("preview")
        }
        plainText = preview.takeIf { it.isNotBlank() } ?: "这条笔记没有正文"
    }

    override fun onDestroy() {
        todos = emptyList()
    }

    override fun getCount(): Int = if (todoMode) todos.size else 1

    override fun getViewAt(position: Int): RemoteViews {
        val wide = intent.getBooleanExtra(InkPaperPinnedListService.EXTRA_WIDE, true)
        if (!todoMode) {
            return plainTextRow(wide)
        }
        val todo = todos.getOrNull(position) ?: return plainTextRow(wide)
        val layoutRes = if (todo.checked) {
            if (wide) {
                R.layout.inkpaper_widget_pinned_todo_done_row_large
            } else {
                R.layout.inkpaper_widget_pinned_todo_done_row_compact
            }
        } else {
            if (wide) {
                R.layout.inkpaper_widget_pinned_todo_row_large
            } else {
                R.layout.inkpaper_widget_pinned_todo_row_compact
            }
        }
        val views = RemoteViews(context.packageName, layoutRes)
        if (todo.checked) {
            val text = SpannableString(todo.text)
            text.setSpan(
                StrikethroughSpan(),
                0,
                text.length,
                Spanned.SPAN_EXCLUSIVE_EXCLUSIVE,
            )
            views.setTextViewText(R.id.inkpaper_widget_pinned_row_text, text)
        } else {
            views.setTextViewText(R.id.inkpaper_widget_pinned_row_text, todo.text)
        }
        val fillInIntent = Intent().apply {
            putExtra(BasePinnedWidgetProvider.EXTRA_NOTE_ID, noteId)
            putExtra(BasePinnedWidgetProvider.EXTRA_LINE_NUMBER, todo.line)
        }
        views.setOnClickFillInIntent(R.id.inkpaper_widget_pinned_row, fillInIntent)
        return views
    }

    private fun plainTextRow(wide: Boolean): RemoteViews {
        val layoutRes = if (wide) {
            R.layout.inkpaper_widget_pinned_text_row_large
        } else {
            R.layout.inkpaper_widget_pinned_text_row_compact
        }
        val views = RemoteViews(context.packageName, layoutRes)
        views.setTextViewText(R.id.inkpaper_widget_pinned_row_text, plainText)
        views.setOnClickFillInIntent(
            R.id.inkpaper_widget_pinned_row,
            Intent(Intent.ACTION_VIEW, Uri.parse("inkpaper://note/$noteId"))
        )
        return views
    }

    override fun getLoadingView(): RemoteViews? = null

    override fun getViewTypeCount(): Int = 3

    override fun getItemId(position: Int): Long = position.toLong()

    override fun hasStableIds(): Boolean = false
}
