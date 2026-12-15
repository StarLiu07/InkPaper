package com.didichou.inkpaper

import android.appwidget.AppWidgetManager
import android.content.Context
import android.widget.RemoteViews

/// 快捷入口 · 2×2：记一条 / 随机回顾 / 两个最常用标签。
///
/// 四个热区都是带 18dp 矢量图标和文字的 LinearLayout；标签文案去掉 `#`
/// 前缀呈现干净标签名。没有标签数据时左下退化为「语音记」，右下退化为
/// 「全部笔记」，绝不出现空块或两个毫无区分的图标。
class InkPaperQuickEntryWidgetProvider : BaseInkPaperWidgetProvider() {
    override fun updateWidget(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int
    ) {
        val views = RemoteViews(context.packageName, R.layout.inkpaper_quick_entry_widget)
        views.setOnClickPendingIntent(
            R.id.inkpaper_widget_entry_compose,
            deepLinkPendingIntent(context, "inkpaper://quick-note", 70)
        )
        views.setOnClickPendingIntent(
            R.id.inkpaper_widget_entry_review,
            deepLinkPendingIntent(context, "inkpaper://random-review", 71)
        )

        val quickTags = snapshot(context)?.optJSONArray("quickTags")
        bindTagSlot(
            context = context,
            views = views,
            index = 0,
            quickTags = quickTags,
            slotId = R.id.inkpaper_widget_entry_tag_1,
            iconId = R.id.inkpaper_widget_entry_tag_1_icon,
            labelId = R.id.inkpaper_widget_entry_tag_1_label,
            requestCode = 72,
            fallbackLabel = "语音记",
            fallbackIcon = R.drawable.ic_widget_mic,
            fallbackDescription = "语音记",
            fallbackDeepLink = "inkpaper://quick-note?voice=1"
        )
        bindTagSlot(
            context = context,
            views = views,
            index = 1,
            quickTags = quickTags,
            slotId = R.id.inkpaper_widget_entry_tag_2,
            iconId = R.id.inkpaper_widget_entry_tag_2_icon,
            labelId = R.id.inkpaper_widget_entry_tag_2_label,
            requestCode = 73,
            fallbackLabel = "全部笔记",
            fallbackIcon = R.drawable.ic_widget_card,
            fallbackDescription = "全部笔记",
            fallbackDeepLink = null
        )

        applyGlassBackground(context, views)
        appWidgetManager.updateAppWidget(appWidgetId, views)
    }

    private fun bindTagSlot(
        context: Context,
        views: RemoteViews,
        index: Int,
        quickTags: org.json.JSONArray?,
        slotId: Int,
        iconId: Int,
        labelId: Int,
        requestCode: Int,
        fallbackLabel: String,
        fallbackIcon: Int,
        fallbackDescription: String,
        fallbackDeepLink: String?
    ) {
        val tag = quickTags
            ?.optString(index)
            ?.trim()
            ?.trimStart('#')
            ?.trim()
            .orEmpty()
        if (tag.isBlank()) {
            views.setTextViewText(labelId, fallbackLabel)
            views.setImageViewResource(iconId, fallbackIcon)
            views.setContentDescription(slotId, fallbackDescription)
            views.setOnClickPendingIntent(
                slotId,
                if (fallbackDeepLink != null) {
                    deepLinkPendingIntent(context, fallbackDeepLink, requestCode)
                } else {
                    launchAppPendingIntent(context, requestCode)
                }
            )
            return
        }

        views.setTextViewText(labelId, tag)
        views.setImageViewResource(iconId, R.drawable.ic_widget_card)
        views.setContentDescription(slotId, "标签 $tag")
        views.setOnClickPendingIntent(
            slotId,
            deepLinkPendingIntent(
                context,
                "inkpaper://tag/${android.net.Uri.encode(tag)}",
                requestCode
            )
        )
    }
}

/// 快速记录 · 4×1 细条：整条点击进编辑，右侧独立语音按钮进语音速记。
class InkPaperQuickRecordBarWidgetProvider : BaseInkPaperWidgetProvider() {
    override fun updateWidget(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int
    ) {
        val views = RemoteViews(context.packageName, R.layout.inkpaper_quick_record_bar_widget)
        val todayCount = snapshot(context)
            ?.optJSONObject("today")
            ?.optInt("notes", 0)
            ?: 0
        views.setTextViewText(R.id.inkpaper_widget_bar_count, "今日 $todayCount 条")
        views.setOnClickPendingIntent(
            R.id.inkpaper_widget_glass_root,
            deepLinkPendingIntent(context, "inkpaper://quick-note", 75)
        )
        views.setOnClickPendingIntent(
            R.id.inkpaper_widget_bar_mic,
            deepLinkPendingIntent(context, "inkpaper://quick-note?voice=1", 76)
        )
        appWidgetManager.updateAppWidget(appWidgetId, views)
    }
}
