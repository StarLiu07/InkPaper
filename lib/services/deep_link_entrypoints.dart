import 'dart:async';

import 'package:flutter/services.dart';

/// 深链的两个交付入口：热启动推送（`openDeepLink`）与冷启动待取
/// （`getInitialDeepLink`）。
///
/// 原生侧现在按「Flutter 就绪与否」二选一交付，同一次点击只会走其中一条；
/// 这里把两条路径的落地动作收敛到同一个回调，避免两边各自维护一套延迟与
/// 跳转逻辑（此前一处 250ms、一处 700ms，各自调用一次处理函数，于是同一次
/// 点击会开出两个编辑器）。
///
/// 刻意不按 URL 做去重：两次独立点击同一个组件链接（例如连点两次桌面
/// 「快速记录」）是两次用户意图，必须各开一次编辑器。
class DeepLinkEntrypoints {
  DeepLinkEntrypoints({
    required this.channel,
    required this.onDeepLink,
    this.hotDelay = defaultHotDelay,
    this.coldStartDelay = defaultColdStartDelay,
  });

  /// 热启动：首帧已在，短延迟只为让路由先处理完当前这次跳转。
  static const Duration defaultHotDelay = Duration(milliseconds: 250);

  /// 冷启动：等首页把笔记加载出来再跳，避免落在空列表上。
  static const Duration defaultColdStartDelay = Duration(milliseconds: 700);

  /// 冷启动取用深链缓存的原生方法名。
  static const String initialDeepLinkMethod = 'getInitialDeepLink';

  final MethodChannel channel;

  /// 解析并跳转；`lib/main.dart` 里的 `_handleInkPaperDeepLink` 就是它。
  final void Function(String rawUrl) onDeepLink;

  final Duration hotDelay;
  final Duration coldStartDelay;

  /// 所有交付按**到达顺序**串成一条链：后到的点击排在后面，最终占住屏幕的
  /// 是用户最后那次意图。若各自独立延迟，冷启动那条（700ms）会晚于随后推送
  /// 的那条（250ms）落地，把用户更新的意图盖掉。
  ///
  /// 入队发生在**入口被调用的那一刻**，不是取到载荷之后——冷启动入口要先
  /// await 一次通道调用，若等它返回再入队，同窗口内推送进来的点击就排到前面
  /// 去了。
  Future<void> _tail = Future<void>.value();

  /// 原生就绪后推送过来的深链。
  Future<bool> handlePushed(Object? arguments) {
    if (arguments is! String || arguments.isEmpty) {
      return Future<bool>.value(false);
    }
    return _enqueue(() async {
      if (hotDelay > Duration.zero) {
        await Future<void>.delayed(hotDelay);
      }
      onDeepLink(arguments);
    }).then((_) => true);
  }

  /// 冷启动时从原生缓存里取走的那些（就绪前连点几次就有几条）。
  ///
  /// 原生侧在返回缓存的同时把「就绪」置位，所以取用期间新到的点击会被直接
  /// 推送，不会落在两处之间丢掉。返回实际交付的条数。
  Future<int> handleColdStartPayload() {
    var handled = 0;
    return _enqueue(() async {
      final cached = await channel.invokeMethod<Object?>(initialDeepLinkMethod);
      for (final rawUrl in _cachedUrls(cached)) {
        if (coldStartDelay > Duration.zero) {
          await Future<void>.delayed(coldStartDelay);
        }
        onDeepLink(rawUrl);
        handled++;
      }
    }).then((_) => handled);
  }

  /// 兼容两种缓存形态：早期原生只回一条 `String`，现在回 `List`。
  static List<String> _cachedUrls(Object? cached) {
    if (cached is String) {
      return cached.isEmpty ? const <String>[] : <String>[cached];
    }
    if (cached is List) {
      return cached
          .whereType<String>()
          .where((url) => url.isNotEmpty)
          .toList(growable: false);
    }
    return const <String>[];
  }

  Future<void> _enqueue(Future<void> Function() body) {
    final next = _tail.then((_) => body());
    // 单次跳转失败不该把后续交付一起卡死。
    _tail = next.catchError((Object _) {});
    return next;
  }
}
