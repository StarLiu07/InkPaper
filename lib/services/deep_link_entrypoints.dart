import 'dart:async';

import 'package:flutter/services.dart';

/// 深链的两个交付入口：热启动推送（`openDeepLink`）与冷启动待取
/// （`getInitialDeepLink`）。
///
/// 原生侧按「深链通道是否就绪」二选一交付，同一次点击只会走其中一条；这里把
/// 两条路径的落地动作收敛到同一个回调，避免两边各自维护一套延迟与跳转逻辑
/// （此前一处 250ms、一处 700ms，各自调用一次处理函数，于是同一次点击会开出
/// 两个编辑器）。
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

  /// 冷启动取用是否已经开始 / 结束。
  ///
  /// 分享与深链的就绪状态在原生侧是分开管理的，所以「分享已经取用完成」不再
  /// 意味着深链也就绪：那之后到达的深链仍会被原生缓存，等这一次取用一并带走。
  /// 但原生置位与 Dart 取用之间存在一个瞬间窗口，期间推送进来的点击必须排在
  /// 缓存里那些**之后**落地，否则最终会停在旧目标上。
  bool _coldStartStarted = false;
  bool _coldStartDone = false;

  /// 取用期间推送进来的点击，等缓存里的那些交付完再按到达顺序补上。
  final List<String> _pushedDuringColdStart = <String>[];

  /// 深链通道就绪后推送过来的那一条。
  ///
  /// 取用窗口内先攒着，由 [handleColdStartPayload] 排在缓存之后落地。
  Future<bool> handlePushed(Object? arguments) {
    if (arguments is! String || arguments.isEmpty) {
      return Future<bool>.value(false);
    }
    if (_coldStartStarted && !_coldStartDone) {
      _pushedDuringColdStart.add(arguments);
      return Future<bool>.value(true);
    }
    return _enqueue(() async {
      if (hotDelay > Duration.zero) {
        await Future<void>.delayed(hotDelay);
      }
      onDeepLink(arguments);
    }).then((_) => true, onError: (Object _) => false);
  }

  /// 冷启动时从原生缓存里取走的那些（就绪前连点几次就有几条）。
  ///
  /// 原生侧在返回缓存的同时把深链就绪置位，所以取用期间新到的点击会被直接
  /// 推送，不会落在两处之间丢掉；那些推送会先攒起来，排在缓存之后落地。
  /// 返回本次实际交付的条数（含取用期间补上的推送）。
  Future<int> handleColdStartPayload() {
    var handled = 0;
    _coldStartStarted = true;
    return _enqueue(() async {
      try {
        final cached = await channel.invokeMethod<Object?>(
          initialDeepLinkMethod,
        );
        for (final rawUrl in _cachedUrls(cached)) {
          if (await _deliver(rawUrl, coldStartDelay)) {
            handled++;
          }
        }
      } on Object catch (_) {
        // 取不到缓存不该把已经推送进来的那些一起丢掉。
      } finally {
        _coldStartDone = true;
      }
      // 缓存里的旧目标先落地，取用期间到的新的排在后面，最终停在新的那条。
      while (_pushedDuringColdStart.isNotEmpty) {
        final rawUrl = _pushedDuringColdStart.removeAt(0);
        if (await _deliver(rawUrl, coldStartDelay)) {
          handled++;
        }
      }
    }).then((_) => handled);
  }

  /// 交付一条。单条跳转失败只跳过它自己，不能让整批停下来——否则第一条出
  /// 问题，用户后面点的那些就全都丢了。
  Future<bool> _deliver(String rawUrl, Duration delay) async {
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    try {
      onDeepLink(rawUrl);
      return true;
    } on Object catch (_) {
      return false;
    }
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
