import 'package:flutter/material.dart';
import 'package:inkpaper/themes/app_theme.dart';

/// 轻按微缩：按住时轻微收小，松手立刻弹回 1.0。
///
/// 只旁听指针事件（`Listener`），不参与手势竞技场，所以不会抢走子组件的
/// `onTap` / 拖拽 / 滚动手势——凡是「点下去零反馈」的小卡片、缩略图，
/// 直接套一层即可，子组件的交互与语义原样保留。
class PressScale extends StatefulWidget {
  const PressScale({
    required this.child,
    super.key,
    this.pressedScale = 0.97,
    this.enabled = true,
  });

  final Widget child;

  /// 按住时的缩放比例。缩得越大反馈越强，但超过 0.95 会显得整块在跳。
  final double pressedScale;

  /// 关闭后既不缩放也不旁听指针（例如整块区域本来就不可点）。
  final bool enabled;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) {
      return;
    }
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final active = widget.enabled && !reduceMotion;
    return Listener(
      onPointerDown: active ? (_) => _setPressed(true) : null,
      onPointerUp: active ? (_) => _setPressed(false) : null,
      onPointerCancel: active ? (_) => _setPressed(false) : null,
      child: AnimatedScale(
        scale: active && _pressed ? widget.pressedScale : 1,
        duration: reduceMotion ? Duration.zero : AppTheme.motionFast,
        curve: AppTheme.motionCurve,
        child: widget.child,
      ),
    );
  }
}
