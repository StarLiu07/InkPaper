// ============================================================
// 沉墨静囊 · 标签胶囊
//
// 正文是视觉焦点，标签只做安静的注脚：素纸底 + 发丝描边 + 次级墨色文字，
// 左侧留一颗 5px 的青瓷圆点代替 `#`。层级标签（`AI/产品`）把 `/` 压淡，
// 让层级透气；点按进对应标签的笔记列表，且不向父级冒泡（卡片打开、详情页
// 进编辑态都不该被一次标签点击触发）。
// ============================================================

import 'package:flutter/material.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/text_style_helper.dart';

/// 单枚标签胶囊。
class NoteTagPill extends StatelessWidget {
  const NoteTagPill({
    required this.tag,
    this.onTap,
    this.highlightQuery,
    this.dotColor,
    super.key,
  });

  /// 不带 `#` 的标签路径，可含 `/` 层
  /// 级分隔（如 `工作/产品/复盘`）。
  final String tag;

  /// 点按回调，参数为 [tag] 原文。为空时胶囊不可点。
  final ValueChanged<String>? onTap;

  /// 搜索词：命中标签名任意子串时给命中片段加高亮底色。
  final String? highlightQuery;

  /// 圆点自定义配色（预留给 `TagColor`；纸底与文字保持克制，不跟着变）。
  final Color? dotColor;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor =
        isDark ? AppTheme.darkTextSecondaryColor : AppTheme.textSecondaryColor;
    final background =
        isDark ? AppTheme.darkSurfaceRaisedColor : AppTheme.surfaceSubtleColor;
    final borderColor = isDark
        ? AppTheme.darkTextPrimaryColor.withValues(alpha: 0.07)
        : AppTheme.textPrimaryColor.withValues(alpha: 0.065);
    final dot = dotColor ??
        (isDark
            ? AppTheme.primaryLightColor.withValues(alpha: 0.90)
            : AppTheme.primaryColor.withValues(alpha: 0.85));
    final radius = BorderRadius.circular(999);
    final baseStyle = AppTextStyles.custom(
      context,
      12,
      color: textColor,
      fontWeight: FontWeight.w500,
      height: 1.25,
    );
    final label = tag.trim();
    final query = highlightQuery?.trim() ?? '';

    // 用 Ink 而不是 Container：胶囊底色画在 Material 的墨层上，InkWell 的水波
    // 才不会被一层不透明背景盖住，点按反馈是看得见的。
    final pill = Ink(
      decoration: BoxDecoration(
        color: background,
        borderRadius: radius,
        border: Border.all(color: borderColor, width: 0.75),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(7, 2.5, 9, 2.5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 5,
              height: 5,
              child: DecoratedBox(
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text.rich(
                TextSpan(
                  style: baseStyle,
                  children: _labelSpans(label, query, textColor),
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );

    return Semantics(
      label: '标签 $label',
      button: onTap != null,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap == null ? null : () => onTap!(label),
          child: pill,
        ),
      ),
    );
  }

  /// 标签名 → 文本片段：`/` 压淡成更透气的分隔符，命中片段加高亮底色。
  List<InlineSpan> _labelSpans(String label, String query, Color textColor) {
    final segments = label.split('/');
    if (segments.length <= 1) {
      return _highlightSpans(label, query);
    }
    final spans = <InlineSpan>[];
    for (var i = 0; i < segments.length; i++) {
      if (i > 0) {
        spans.add(
          TextSpan(
            text: '\u2009/\u2009',
            style: TextStyle(
              color: textColor.withValues(alpha: 0.42),
              fontWeight: FontWeight.w400,
            ),
          ),
        );
      }
      spans.addAll(_highlightSpans(segments[i], query));
    }
    return spans;
  }

  List<InlineSpan> _highlightSpans(String text, String query) {
    if (text.isEmpty || query.isEmpty) {
      return <InlineSpan>[TextSpan(text: text)];
    }
    final haystack = text.toLowerCase();
    final needle = query.toLowerCase();
    final spans = <InlineSpan>[];
    var from = 0;
    while (true) {
      final at = haystack.indexOf(needle, from);
      if (at < 0) {
        break;
      }
      if (at > from) {
        spans.add(TextSpan(text: text.substring(from, at)));
      }
      spans.add(
        TextSpan(
          text: text.substring(at, at + needle.length),
          style: TextStyle(
            backgroundColor: const Color(0xFFFFE082).withValues(alpha: 0.65),
          ),
        ),
      );
      from = at + needle.length;
    }
    if (spans.isEmpty) {
      return <InlineSpan>[TextSpan(text: text)];
    }
    if (from < text.length) {
      spans.add(TextSpan(text: text.substring(from)));
    }
    return spans;
  }
}

/// 一组标签胶囊：按 6px 间距换行排布，空列表时不占位。
class NoteTagWrap extends StatelessWidget {
  const NoteTagWrap({
    required this.tags,
    this.onTagTap,
    this.highlightQuery,
    this.spacing = 6,
    this.runSpacing = 6,
    super.key,
  });

  final List<String> tags;
  final ValueChanged<String>? onTagTap;
  final String? highlightQuery;
  final double spacing;
  final double runSpacing;

  @override
  Widget build(BuildContext context) {
    if (tags.isEmpty) {
      return const SizedBox.shrink();
    }
    return Wrap(
      spacing: spacing,
      runSpacing: runSpacing,
      children: [
        for (final tag in tags)
          NoteTagPill(
            tag: tag,
            highlightQuery: highlightQuery,
            onTap: onTagTap,
          ),
      ],
    );
  }
}
