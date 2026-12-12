import 'package:flutter/material.dart';

/// 侧栏主功能页之间用的轻量转场页。
///
/// 侧栏点击时抽屉正在收起，此刻再叠首页那套位移 / 缩放 / 透明度联动，等于
/// 在同一段时间里跑两份昂贵动画。这里只保留单层淡入：
///
/// - 新页在 210ms 内 easeOut 淡入；
/// - `canTransitionFrom` 返回 false，被盖住的上一页拿不到 secondaryAnimation
///   （见 `TransitionRoute._updateSecondaryAnimation`），首页的位移 / 缩放 /
///   透明度联动一次都不会跑；
/// - 时长与「减弱动画」开关在 `createRoute` 里按当时的 MediaQuery 决定，
///   不在 pageBuilder 闭包里固化，系统设置改了之后新开的页面立刻生效；
///   转场进行中开关被打开时，transitionsBuilder 也会直接交出整页。
class SidebarFadePage extends Page<void> {
  const SidebarFadePage({required this.child, super.key, super.name});

  /// 侧栏入口的转场时长：轻量档，比首页的 350ms / 抽屉的 400ms 都短。
  static const Duration transitionDuration = Duration(milliseconds: 210);

  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return _SidebarFadeRoute(
      settings: this,
      child: child,
      duration: reduceMotion ? Duration.zero : transitionDuration,
    );
  }
}

class _SidebarFadeRoute extends PageRouteBuilder<void> {
  _SidebarFadeRoute({
    required Widget child,
    required Duration duration,
    required super.settings,
  }) : super(
          pageBuilder: (context, animation, secondaryAnimation) => child,
          transitionDuration: duration,
          reverseTransitionDuration: duration,
          transitionsBuilder: _buildFade,
        );

  // 不让上一页跟着联动：false 会让上一页的 secondaryAnimation 直接退回
  // kAlwaysDismissedAnimation，昂贵的旧页动画不会再逐帧重建。
  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;

  static Widget _buildFade(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      return child;
    }
    return FadeTransition(
      opacity: animation.drive(CurveTween(curve: Curves.easeOut)),
      child: child,
    );
  }
}
