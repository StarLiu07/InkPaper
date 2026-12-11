import 'package:flutter/material.dart';
import 'package:inkpaper/utils/insight_text_spans.dart';
import 'package:inkpaper/widgets/glass_surface.dart';

/// 洞察报告顶部的「分析摘要」卡片。
///
/// 摘要是模型对本次发现的几点可核对结论，不是内部思维链——后者另有
/// 折叠的「推理过程」面板展示。摘要默认展开，因为它比正文短得多，
/// 又不像推理那样绕，是读者判断「这份报告值不值得往下读」的入口。
///
/// 它是长文卡片，用 [PaperSurfaceCard] 而不是真玻璃：摘要常常有十几行，
/// 落在滚动容器里的玻璃层对下半段做背景采样并不可靠，会把长文盖成一块
/// 深色矩形。纸卡没有背景读回，滚动时也不掉帧。
///
/// 和正文一样用 Text.rich 渲染 `[序号]` 角标（编辑控件的 recognizer 不参与
/// 点击分发），所以调用方要把同一套 recognizers 与 onTapRef 传进来。
class InsightSummaryCard extends StatelessWidget {
  const InsightSummaryCard({
    required this.summary,
    required this.style,
    this.recognizers,
    this.onTapRef,
    super.key,
  });

  final String summary;
  final TextStyle style;
  final InsightRefRecognizers? recognizers;
  final ValueChanged<int>? onTapRef;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return PaperSurfaceCard(
      borderRadius: 20,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const GlassIconBadge(icon: Icons.summarize_outlined),
              const SizedBox(width: 8),
              Text(
                '分析摘要',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.primary.withValues(alpha: 0.9),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text.rich(
            TextSpan(
              children: buildInsightSpans(
                summary,
                style.copyWith(
                  fontSize: (style.fontSize ?? 15.5) - 1.5,
                  height: 1.7,
                  color: colorScheme.onSurface.withValues(alpha: 0.9),
                ),
                colorScheme,
                recognizers: recognizers,
                onTapRef: onTapRef,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
