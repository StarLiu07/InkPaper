import 'package:flutter/material.dart';

/// 侧栏主功能页之间用的轻量转场页。
///
/// 侧栏点击时抽屉正在收起，此刻再叠首页那套位移 / 缩放 / 透明度联动，等于
/// 在同一段时间里跑两份昂贵动画。这里只保留单层淡入：
///
/// - 新页在 128ms 内 easeOut 淡入（抽屉收起本身已经占了 300ms 上下，
///   再叠 210ms 淡入比旧版 480ms 还慢）；
/// - `canTransitionFrom` 返回 false，被盖住的上一页拿不到 secondaryAnimation
///   （见 `TransitionRoute._updateSecondaryAnimation`），首页的位移 / 缩放 /
///   透明度联动一次都不会跑；
/// - 时长与「减弱动画」开关在 `createRoute` 里按当时的 MediaQuery 决定，
///   不在 pageBuilder 闭包里固化，系统设置改了之后新开的页面立刻生效；
///   转场进行中开关被打开时，transitionsBuilder 也会直接交出整页。
class SidebarFadePage extends Page<void> {
  const SidebarFadePage({required this.child, super.key, super.name});

  /// 侧栏入口的转场时长：轻量档，比首页的 350ms / 抽屉的 400ms 都短。
  ///
  /// 定在 128ms 是为了跟 16ms 帧对齐：抽屉收起完到淡入结束要控制在 480ms
  /// 以内，128 正好能在两帧之内收干净，再长一帧就超预算了。
  static const Duration transitionDuration = Duration(milliseconds: 128);

  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    late final _SidebarFadeRoute route;
    route = _SidebarFadeRoute(
      settings: this,
      duration: reduceMotion ? Duration.zero : transitionDuration,
      // 建页时现取 `route.settings`：Navigator 会用同 key 的新 Page 原地更新
      // settings（`_updateSettings`），构造这一帧捕获的 child 会一直停在旧实例。
      pageBuilder: (context, animation, secondaryAnimation) =>
          (route.settings as SidebarFadePage).child,
    );
    return route;
  }
}

class _SidebarFadeRoute extends PageRouteBuilder<void> {
  _SidebarFadeRoute({
    required Duration duration,
    required super.pageBuilder,
    required super.settings,
  }) : super(
          transitionDuration: duration,
          reverseTransitionDuration: duration,
          transitionsBuilder: _buildFade,
        );

  RouteSettings? _builtSettings;

  // settings 换成同 key 的新 Page 时，ModalRoute 缓存的页面子树不会自己重建，
  // 得主动要求重跑一次 pageBuilder，否则屏幕上还是旧 child。
  @override
  void changedInternalState() {
    super.changedInternalState();
    if (identical(_builtSettings, settings)) {
      return;
    }
    _builtSettings = settings;
    changedExternalState();
  }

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
