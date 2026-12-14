import 'dart:async';

import 'package:flutter/material.dart';
import 'package:inkpaper/themes/app_theme.dart';

/// 列表行「落纸」入场。
///
/// 与 `SlideOutRow` 互为镜像：新建笔记成功后，新行先让下方内容被高度渐展
/// 推开，卡片自身再轻微下坠、放大、淡入，落定后回调 [onEntered]。
///
/// 零滚动开销：只有 [animate] 为 true 且真正起播后才包过渡层；普通历史行
/// 的 `build` 直接返回 [child]。`animate` 从 true 变回 false 时不改变子树
/// 结构，避免把整张 `NoteCard` 重建一次。
class DropInRow extends StatefulWidget {
  const DropInRow({
    required this.animate,
    required this.child,
    this.delay = const Duration(milliseconds: 70),
    this.duration = AppTheme.motionSlow,
    this.onEntered,
    super.key,
  });

  /// 是否播放本次入场。只在「新行刚插入」的那一次为 true。
  final bool animate;
  final Widget child;

  /// 起播前的等待，和编辑器向上递出自然重叠。
  final Duration delay;

  /// 常规模式下的入场时长。
  final Duration duration;

  /// 入场播完（或减弱动态模式下的淡入播完）后回调。
  ///
  /// 只会在动画状态变化时调用，绝不在 `build` 期同步触发。
  final VoidCallback? onEntered;

  @override
  State<DropInRow> createState() => _DropInRowState();
}

class _DropInRowState extends State<DropInRow>
    with SingleTickerProviderStateMixin {
  /// 减弱动态模式下只保留的淡入时长。
  static const Duration _reducedMotionFadeDuration = Duration(
    milliseconds: 160,
  );

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  );

  /// 是否已经起播过。起播后永远保持过渡层结构，`animate` 再变回 false
  /// 也不改树形，避免重建子卡片。
  bool _started = false;
  Timer? _delayTimer;

  late Animation<double> _sizeFactor;
  late Animation<double> _motionProgress;
  late Animation<double> _fade;

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener(_handleStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started && widget.animate) {
      _start();
    }
  }

  @override
  void didUpdateWidget(DropInRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.duration != oldWidget.duration && !_started) {
      _controller.duration = widget.duration;
    }
    if (!_started && widget.animate) {
      _start();
    }
  }

  void _start() {
    if (_started) {
      return;
    }
    _started = true;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    if (reduceMotion) {
      // 跳过高度渐展、位移与缩放，只留一段安静的淡入。
      _controller.duration = _reducedMotionFadeDuration;
      _sizeFactor = const AlwaysStoppedAnimation<double>(1);
      _motionProgress = const AlwaysStoppedAnimation<double>(1);
      _fade = CurvedAnimation(parent: _controller, curve: Curves.easeOut);
      _controller.forward();
      return;
    }

    _controller.duration = widget.duration;
    // 高度先走：前 72% 把下方卡片推开，后段保持满高。
    _sizeFactor = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0, 0.72, curve: Curves.easeOutCubic),
      ),
    );
    // 卡片自身的落位比高度晚 8% 起跑，先让出空间再落下来。
    _motionProgress = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.08, 1, curve: Cubic(0.23, 1, 0.32, 1)),
    );
    _fade = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.08, 1, curve: Curves.easeOut),
    );

    if (widget.delay <= Duration.zero) {
      _controller.forward();
      return;
    }
    _delayTimer = Timer(widget.delay, () {
      if (mounted) {
        _controller.forward();
      }
    });
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      widget.onEntered?.call();
    }
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _controller.removeStatusListener(_handleStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_started) {
      return widget.child;
    }

    return SizeTransition(
      // 顶部对齐：新行从上方展开，下方内容被平滑推开。
      alignment: Alignment.topCenter,
      sizeFactor: _sizeFactor,
      child: FadeTransition(
        opacity: _fade,
        child: AnimatedBuilder(
          animation: _motionProgress,
          child: widget.child,
          builder: (context, child) {
            final progress = _motionProgress.value;
            return Transform.translate(
              // 从下方 20dp 处落回原位；位移按 dp 算，不随行高缩放。
              offset: Offset(0, 20 * (1 - progress)),
              child: Transform.scale(
                // 起始 0.96，绝不从 0 缩放：整张卡片突然从无到有会像闪屏。
                scale: 0.96 + 0.04 * progress,
                child: child,
              ),
            );
          },
        ),
      ),
    );
  }
}
