import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/memos_content_helper.dart';
import 'package:inkpaper/utils/text_style_helper.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/note_preview_text.dart';
import 'package:intl/intl.dart';

/// 卡片时间戳格式：与列表里的笔记卡片一致（往年显示完整日期与时间）。
final DateFormat _onThisDayDateFormat = DateFormat('yyyy-MM-dd HH:mm');

/// 「那年今日」卡片：首页列表顶部的可滑动回顾。
///
/// 卡片里按年份从近到远排列往年同月同日的笔记，左右滑动切换；
/// 右上角的关闭按钮由调用方处理（当天不再出现）。
class OnThisDayCard extends StatefulWidget {
  const OnThisDayCard({
    required this.notes,
    required this.onClose,
    required this.onOpenNote,
    this.onTagTap,
    super.key,
  });

  /// 往年同月同日的笔记，第一条应是最近的年份（去年优先）。
  final List<Note> notes;

  /// 点关闭按钮：调用方负责持久化「今天不再展示」。
  final VoidCallback onClose;

  /// 点卡片正文：打开对应笔记详情。
  final ValueChanged<Note> onOpenNote;

  /// 点正文里的 #标签：为空走默认的 tag-notes 路由。
  final ValueChanged<String>? onTagTap;

  @override
  State<OnThisDayCard> createState() => _OnThisDayCardState();
}

class _OnThisDayCardState extends State<OnThisDayCard> {
  /// 单页高度：年份行 + 四行正文。
  static const double _pageHeight = 128;

  late final PageController _controller = PageController();
  int _currentIndex = 0;

  @override
  void didUpdateWidget(covariant OnThisDayCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.notes.length != oldWidget.notes.length) {
      _currentIndex = 0;
      if (_controller.hasClients) {
        _controller.jumpToPage(0);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.notes.isEmpty) {
      return const SizedBox.shrink();
    }

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final textColor =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final secondaryTextColor = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    // 卡片外观对齐列表里的笔记卡片：纯中性纸卡 + 同一档时间戳灰
    final timestampColor =
        isDarkMode ? AppTheme.darkTimestampColor : AppTheme.timestampColor;
    final multiple = widget.notes.length > 1;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: PaperSurfaceCard(
        borderRadius: AppRadius.xl,
        padding: EdgeInsets.zero,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
              child: Row(
                children: [
                  OnThisDayBadge(label: '那年今日', color: timestampColor),
                  const Spacer(),
                  if (multiple)
                    Text(
                      '${_currentIndex + 1}/${widget.notes.length}',
                      style: TextStyle(
                        fontSize: 12,
                        color: secondaryTextColor,
                      ),
                    ),
                  IconButton(
                    icon: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: secondaryTextColor,
                    ),
                    tooltip: '关闭',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    onPressed: widget.onClose,
                  ),
                ],
              ),
            ),
            SizedBox(
              height: _pageHeight,
              child: PageView.builder(
                controller: _controller,
                itemCount: widget.notes.length,
                onPageChanged: (index) => setState(() => _currentIndex = index),
                itemBuilder: (context, index) {
                  final note = widget.notes[index];
                  return _buildPage(
                    context,
                    note,
                    isDarkMode: isDarkMode,
                    timestampColor: timestampColor,
                    textColor: textColor,
                    secondaryTextColor: secondaryTextColor,
                  );
                },
              ),
            ),
            if (multiple)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < widget.notes.length; i++)
                      // 横滑切页时胶囊宽度与深浅一起过渡，不要瞬间跳到新位置
                      AnimatedContainer(
                        duration:
                            reduceMotion ? Duration.zero : AppTheme.motionFast,
                        curve: AppTheme.motionCurve,
                        width: i == _currentIndex ? 14 : 5,
                        height: 5,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: i == _currentIndex
                              ? secondaryTextColor.withValues(alpha: 0.85)
                              : secondaryTextColor.withValues(alpha: 0.25),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPage(
    BuildContext context,
    Note note, {
    required bool isDarkMode,
    required Color timestampColor,
    required Color textColor,
    required Color secondaryTextColor,
  }) {
    final preview = MemosContentHelper.previewVisibleText(note.content);

    return InkWell(
      onTap: () => widget.onOpenNote(note),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              // 不 toLocal：Memos 时间字段值是本地挂钟时间（详见 formatNoteTimestamp）
              _onThisDayDateFormat.format(note.createdAt),
              style: AppTextStyles.tabular(
                TextStyle(
                  fontSize: 10,
                  height: 1.1,
                  fontWeight: FontWeight.w300,
                  letterSpacing: 0,
                  color: timestampColor,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: preview.isEmpty
                  ? Text(
                      '（无文字内容）',
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.5,
                        color: secondaryTextColor,
                      ),
                    )
                  : NotePreviewText(
                      content: note.content,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.5,
                        color: textColor,
                      ),
                      maxLines: 4,
                      // 与首页卡片同一套富文本渲染：标签高亮、可点击
                      accentColor: isDarkMode
                          ? AppTheme.primaryLightColor
                          : AppTheme.primaryColor,
                      onTagTap: widget.onTagTap ??
                          (tagPath) => context.pushNamed(
                                'tag-notes',
                                queryParameters: {'tag': tagPath},
                              ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 列表顶部临时条（首页「那年今日」、未读通知条、随机回顾页的年今日横条）
/// 的进场与收场。
///
/// 直接按可见性切换会在异步数据落地或用户关闭时把下面的笔记列表硬顶 / 硬拉
/// 一段；这里让 [AnimatedSize] 收放高度、[AnimatedSwitcher] 负责淡入 + 微缩，
/// 两者同一条曲线，位移与透明度一起结束。[visible] 为 false 时不再构建
/// [child]，避免隐藏的卡片继续跑布局。
class MotionReveal extends StatelessWidget {
  const MotionReveal({
    required this.visible,
    required this.child,
    super.key,
  });

  /// 是否展示 [child]；置 false 后内容淡出、高度收回到 0。
  final bool visible;

  /// 展示时的内容。
  final Widget child;

  /// 减弱动态时的时长：比 [AppTheme.motionNormal] 短得多，但不为零。
  ///
  /// [AnimatedSize] 的控制器时长为零时会在自己的 layout 里同步触发重布局
  /// （Framework 直接断言），所以这里用一帧多一点点的短过渡代替 `Duration.zero`。
  static const Duration _reducedMotionDuration = Duration(milliseconds: 80);

  @override
  Widget build(BuildContext context) {
    // 减弱动态时只留纯淡入淡出：短很多，且不做缩放。
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final duration =
        reduceMotion ? _reducedMotionDuration : AppTheme.motionNormal;

    return ClipRect(
      child: AnimatedSize(
        duration: duration,
        curve: AppTheme.motionCurve,
        alignment: Alignment.topCenter,
        child: AnimatedSwitcher(
          duration: duration,
          switchInCurve: AppTheme.motionCurve,
          switchOutCurve: AppTheme.motionCurve,
          transitionBuilder: (child, animation) {
            final faded = FadeTransition(opacity: animation, child: child);
            if (reduceMotion) {
              return faded;
            }
            return ScaleTransition(
              scale: Tween<double>(begin: 0.97, end: 1).animate(animation),
              child: faded,
            );
          },
          // 稳定的 key 把「有内容 / 空占位」区分开：只有可见性翻转才触发
          // 过渡，内容本身更新（换了一批笔记）不该重播进场动画。
          child: visible
              ? KeyedSubtree(
                  key: const ValueKey<String>('motion-reveal-shown'),
                  child: child,
                )
              : const SizedBox.shrink(
                  key: ValueKey<String>('motion-reveal-hidden'),
                ),
        ),
      ),
    );
  }
}

/// 「那年今日」小胶囊标签，首页卡片与随机回顾页共用。
class OnThisDayBadge extends StatelessWidget {
  const OnThisDayBadge({
    required this.label,
    required this.color,
    super.key,
  });

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.history_rounded, size: 12, color: color),
            const SizedBox(width: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      );
}
