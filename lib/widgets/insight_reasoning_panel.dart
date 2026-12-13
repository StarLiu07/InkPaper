import 'package:flutter/material.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/glass_surface.dart';

/// 洞察报告里「推理过程」那一块折叠区。
///
/// 结果页和历史回看页都用它：思考过程一般比正文长好几倍，默认收起，想看
/// 再展开。展开状态由自己管，外层不需要再记一份。
///
/// 材质用轻量纸卡（[PaperSurfaceCard]）而不是玻璃：思考链可能有上万字，
/// 展开时逐行排版，纸卡没有背景读回，不会掉帧。
class InsightReasoningPanel extends StatefulWidget {
  const InsightReasoningPanel({required this.reasoning, super.key});

  /// 模型的思考链原文，调用方负责判空（空就别挂了）。
  final String reasoning;

  @override
  State<InsightReasoningPanel> createState() => _InsightReasoningPanelState();
}

class _InsightReasoningPanelState extends State<InsightReasoningPanel> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final muted = colorScheme.onSurfaceVariant;
    final expanded = _expanded;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return PaperSurfaceCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      onTap: () => setState(() => _expanded = !expanded),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const GlassIconBadge(
                icon: Icons.account_tree_outlined,
                size: 20,
                iconSize: 12,
              ),
              const SizedBox(width: 8),
              Text(
                '推理过程',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: muted.withValues(alpha: 0.95),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${widget.reasoning.length} 字',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 11,
                  color: muted.withValues(alpha: 0.55),
                ),
              ),
              const Spacer(),
              Text(
                expanded ? '收起' : '展开',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 11.5,
                  color: muted.withValues(alpha: 0.7),
                ),
              ),
              AnimatedRotation(
                turns: expanded ? 0.5 : 0,
                duration: reduceMotion ? Duration.zero : AppTheme.motionFast,
                curve: AppTheme.motionCurve,
                child: Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: muted.withValues(alpha: 0.6),
                ),
              ),
            ],
          ),
          _ReasoningFoldBody(
            expanded: expanded,
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                widget.reasoning,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 12.5,
                  height: 1.75,
                  color: muted.withValues(alpha: 0.9),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 思考链正文的高度 / 透明度过渡。
///
/// 思考链可能上万字：正文作为 [AnimatedBuilder.child] 只构建一次，动画帧里
/// 只重建外面的裁剪 / 透明度层，不会每帧重排文本。收起时正文跟着一起淡出，
/// 落位后才摘出树，不占高度也不再参与命中测试。
///
/// 系统开启「减弱动态」时时长为 [Duration.zero]，直接落终态。
class _ReasoningFoldBody extends StatefulWidget {
  const _ReasoningFoldBody({
    required this.expanded,
    required this.child,
  });

  final bool expanded;
  final Widget child;

  @override
  State<_ReasoningFoldBody> createState() => _ReasoningFoldBodyState();
}

class _ReasoningFoldBodyState extends State<_ReasoningFoldBody>
    with TickerProviderStateMixin {
  /// 高度 220ms、透明度 160ms：两条一起起跑，透明度先落位，收尾不会留一
  /// 条半透明的残影。
  late final AnimationController _size = AnimationController(
    vsync: this,
    value: widget.expanded ? 1 : 0,
  );
  late final AnimationController _fade = AnimationController(
    vsync: this,
    value: widget.expanded ? 1 : 0,
  );

  late final Animation<double> _height =
      _size.drive(CurveTween(curve: AppTheme.motionCurve));
  late final Animation<double> _opacity =
      _fade.drive(CurveTween(curve: AppTheme.motionCurve));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    _size.duration = reduceMotion ? Duration.zero : AppTheme.motionNormal;
    _fade.duration = reduceMotion ? Duration.zero : AppTheme.motionFast;
  }

  @override
  void didUpdateWidget(_ReasoningFoldBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.expanded == oldWidget.expanded) {
      return;
    }
    if (widget.expanded) {
      _size.forward();
      _fade.forward();
    } else {
      _size.reverse();
      _fade.reverse();
    }
  }

  @override
  void dispose() {
    _size.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: AnimatedBuilder(
        animation: _size,
        child: FadeTransition(opacity: _opacity, child: widget.child),
        builder: (context, child) {
          if (_size.isDismissed) {
            // 收起落位后正文整个摘出：不再占高度，也不会再响应点击。
            return const SizedBox(width: double.infinity);
          }
          return SizeTransition(
            // 顶部对齐：正文从标题下沿展开，而不是整块从中间撑开。
            alignment: AlignmentDirectional.topStart,
            sizeFactor: _height,
            child: child,
          );
        },
      ),
    );
  }
}
