import 'package:flutter/services.dart';

import 'package:inkpaper/services/reminder_save_payload.dart';

/// 「提醒已触发、把这次触发记进提醒记录」这条通道的两个入口。
///
/// 原生侧在闹钟响时既发通知，也发一条保存 Intent。以前保存事件只有热启动
/// 一条路：Dart 还没准备好就直接推送，消息落进引擎那块容量为 1 的启动缓冲，
/// 要么被后面的通知点击顶掉，要么在 Flutter 注册处理器前就丢了。
///
/// 现在原生侧按就绪状态二选一（冷启动先缓存、由 [initialSaveMethod] 一次取走，
/// 就绪后直接推送），这里把两条路收敛到同一个处理入口，并用
/// [ReminderSave.saveToken] 兜底去重：同一次触发从两条路各来一次也只落一条记录。
class ReminderSaveEntrypoints {
  ReminderSaveEntrypoints({
    required this.channel,
    required this.onSave,
    this.hotDelay = Duration.zero,
    this.coldStartDelay = Duration.zero,
  });

  /// 冷启动时向原生取走缓存的保存事件。
  static const String initialSaveMethod = 'getInitialReminderSave';

  final MethodChannel channel;

  /// 真正落库的回调，参数是解析好的保存事件。
  ///
  /// 返回 false 表示这条事件没能落库（比如旧格式载荷且内存映射已空，定位不到
  /// 笔记）——那就当作没交付：令牌放回去，也不计入已处理条数。
  final Future<bool> Function(ReminderSave save) onSave;

  final Duration hotDelay;
  final Duration coldStartDelay;

  /// 已经处理过的触发令牌，同一次触发只落一条记录。
  final Set<String> _handledSaveTokens = <String>{};

  /// 队列尾：让热推送与冷启动取用按到达顺序落地，不会互相插队。
  Future<void> _tail = Future<void>.value();

  /// 冷启动取用是否已经开始 / 是否已经结束，用于接住这个窗口里推送进来的事件。
  bool _coldStartStarted = false;
  bool _coldStartDone = false;
  final List<ReminderSave> _pushedDuringColdStart = <ReminderSave>[];

  /// 已处理过的触发数量，供测试断言。
  int get handledSaveCount => _handledSaveTokens.length;

  /// 热启动：原生侧就绪后直接推过来的保存事件。
  Future<bool> handlePushed(Object? arguments) {
    final save = parseReminderSave(arguments);
    if (save == null) {
      return Future<bool>.value(false);
    }
    if (_coldStartStarted && !_coldStartDone) {
      // 取用还没结束：先攒着，等缓存那批落完再按顺序补上，避免插到旧事件前面。
      _pushedDuringColdStart.add(save);
      return Future<bool>.value(true);
    }
    return _enqueue(() => _deliver(save, hotDelay));
  }

  /// 冷启动：把原生缓存的保存事件一次取走，逐条落地。
  ///
  /// 返回实际落库的条数（含取用期间补上的推送）。
  Future<int> handleColdStartPayload() {
    var handled = 0;
    _coldStartStarted = true;
    return _enqueue<int>(() async {
      try {
        final cached = await channel.invokeMethod<Object?>(initialSaveMethod);
        for (final save in _cachedSaves(cached)) {
          if (await _deliver(save, coldStartDelay)) {
            handled++;
          }
        }
      } on Object catch (_) {
        // 取不到缓存不算错：可能本来就没有待处理的触发。
      } finally {
        _coldStartDone = true;
      }
      while (_pushedDuringColdStart.isNotEmpty) {
        final save = _pushedDuringColdStart.removeAt(0);
        if (await _deliver(save, coldStartDelay)) {
          handled++;
        }
      }
      return handled;
    });
  }

  /// 落地一条保存事件；同一令牌第二次到达直接跳过。
  Future<bool> _deliver(ReminderSave save, Duration delay) async {
    if (!_handledSaveTokens.add(save.saveToken)) {
      return false;
    }
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    try {
      final saved = await onSave(save);
      if (!saved) {
        // 没落库就不算交付，令牌放回去，下次重投还能再试。
        _handledSaveTokens.remove(save.saveToken);
      }
      return saved;
    } on Object catch (_) {
      // 落库失败就把令牌放回去，下次重投还能再试一次。
      _handledSaveTokens.remove(save.saveToken);
      return false;
    }
  }

  /// 把原生返回的载荷统一成列表，兼容单条与多条。
  static List<ReminderSave> _cachedSaves(Object? cached) {
    if (cached == null) {
      return const <ReminderSave>[];
    }
    final items = cached is List ? cached : <Object?>[cached];
    final saves = <ReminderSave>[];
    for (final item in items) {
      final save = parseReminderSave(item);
      if (save != null) {
        saves.add(save);
      }
    }
    return saves;
  }

  Future<T> _enqueue<T>(Future<T> Function() body) {
    final next = _tail.then((_) => body());
    _tail = next.then((_) {}, onError: (Object _) {});
    return next;
  }
}
