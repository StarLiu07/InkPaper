import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/services/reminder_tap_payload.dart';

/// 记录导航与「提醒已消费」的测试替身。
class _Recorder {
  final List<String> navigations = <String>[];
  final List<String> consumed = <String>[];

  void navigate(String noteIdString) => navigations.add(noteIdString);

  Future<void> consume(String noteIdString) async => consumed.add(noteIdString);

  ReminderTapCoordinator coordinator({
    Map<int, String>? legacyMapping,
    bool failConsume = false,
  }) {
    return ReminderTapCoordinator(
      navigate: navigate,
      onReminderConsumed: failConsume
          ? (noteIdString) async {
              throw StateError('笔记已被删除');
            }
          : consume,
      legacyNoteIdLookup:
          legacyMapping == null ? null : (noteId) => legacyMapping[noteId],
    );
  }
}

Map<String, Object?> _payload({
  int? noteId = 42,
  String? noteIdString,
  String? tapToken,
}) {
  return <String, Object?>{
    'noteId': noteId,
    'noteIdString': noteIdString,
    'tapToken': tapToken,
  };
}

void main() {
  group('parseReminderTap', () {
    test('新格式载荷解析出字符串 ID 与令牌', () {
      final tap = parseReminderTap(
        _payload(noteIdString: 'uuid-a', tapToken: '42-1000'),
      );

      expect(tap, isNotNull);
      expect(tap!.noteId, 42);
      expect(tap.noteIdString, 'uuid-a');
      expect(tap.tapToken, '42-1000');
      expect(tap.isStructured, isTrue);
    });

    test('只有字符串 ID、没有令牌也能解析', () {
      final tap = parseReminderTap(_payload(noteIdString: 'uuid-a'));

      expect(tap, isNotNull);
      expect(tap!.noteIdString, 'uuid-a');
      expect(tap.tapToken, isNull);
      expect(tap.isStructured, isTrue);
    });

    test('老格式裸 Int 解析成只有数字 ID 的点击', () {
      final tap = parseReminderTap(7);

      expect(tap, isNotNull);
      expect(tap!.noteId, 7);
      expect(tap.noteIdString, isNull);
      expect(tap.tapToken, isNull);
      expect(tap.isStructured, isFalse);
    });

    test('裸字符串按字符串笔记 ID 解析', () {
      final tap = parseReminderTap('uuid-ios');

      expect(tap, isNotNull);
      expect(tap!.noteIdString, 'uuid-ios');
      expect(tap.noteId, isNull);
    });

    test('Map 里数字是 num 时取整', () {
      final tap = parseReminderTap(<String, Object?>{'noteId': 9.0});

      expect(tap, isNotNull);
      expect(tap!.noteId, 9);
    });

    test('空白字符串与空 Map 视为无效', () {
      expect(parseReminderTap('   '), isNull);
      expect(parseReminderTap(<String, Object?>{}), isNull);
      expect(
        parseReminderTap(_payload(noteId: null, noteIdString: '  ')),
        isNull,
      );
    });

    test('非法类型一律无效', () {
      expect(parseReminderTap(null), isNull);
      expect(parseReminderTap(true), isNull);
      expect(parseReminderTap(<Object?>['uuid-a']), isNull);
      expect(parseReminderTap(3.5), isNull);
    });

    test('Map 里 noteIdString 不是字符串时忽略该字段', () {
      final tap = parseReminderTap(<String, Object?>{
        'noteId': 5,
        'noteIdString': 123,
        'tapToken': <String>['x'],
      });

      expect(tap, isNotNull);
      expect(tap!.noteId, 5);
      expect(tap.noteIdString, isNull);
      expect(tap.tapToken, isNull);
      expect(tap.isStructured, isFalse);
    });
  });

  group('ReminderTapCoordinator 去重', () {
    test('同一次点击（同令牌）只导航一次', () async {
      final recorder = _Recorder();
      final coordinator = recorder.coordinator();
      final payload = _payload(noteIdString: 'uuid-a', tapToken: '42-1000');

      expect(await coordinator.handle(payload), isTrue);
      expect(await coordinator.handle(payload), isFalse);

      expect(recorder.navigations, <String>['uuid-a']);
      expect(recorder.consumed, <String>['uuid-a']);
      expect(coordinator.handledTapTokenCount, 1);
    });

    test('同一笔记的不同令牌各导航一次', () async {
      final recorder = _Recorder();
      final coordinator = recorder.coordinator();

      expect(
        await coordinator.handle(
          _payload(noteIdString: 'uuid-a', tapToken: '42-1000'),
        ),
        isTrue,
      );
      expect(
        await coordinator.handle(
          _payload(noteIdString: 'uuid-a', tapToken: '42-2000'),
        ),
        isTrue,
      );

      expect(recorder.navigations, <String>['uuid-a', 'uuid-a']);
      expect(coordinator.handledTapTokenCount, 2);
    });

    test('冷启动缓存补投与就绪后直推拿到同一令牌，只导航一次', () async {
      final recorder = _Recorder();
      final coordinator = recorder.coordinator();
      // 冷启动：原生侧缓存，Dart 通过 getInitialPayload 一次取走。
      final cachedPayload = _payload(
        noteIdString: 'uuid-cold',
        tapToken: '42-3000',
      );

      expect(await coordinator.handle(cachedPayload), isTrue);
      // 就绪切换期间同一次点击又被直推一次（同一份载荷、同一令牌）。
      expect(await coordinator.handle(cachedPayload), isFalse);

      expect(recorder.navigations, <String>['uuid-cold']);
    });

    test('没有令牌的载荷不去重，每次都导航', () async {
      final recorder = _Recorder();
      final coordinator = recorder.coordinator();
      final payload = _payload(noteIdString: 'uuid-a');

      expect(await coordinator.handle(payload), isTrue);
      expect(await coordinator.handle(payload), isTrue);

      expect(recorder.navigations, <String>['uuid-a', 'uuid-a']);
      expect(coordinator.handledTapTokenCount, 0);
    });
  });

  group('冷启动与热启动', () {
    test('冷启动进程重启后内存映射为空，新格式仍能定位原笔记', () async {
      final recorder = _Recorder();
      final coordinator = recorder.coordinator(
        legacyMapping: <int, String>{},
      );

      final handled = await coordinator.handle(
        _payload(noteIdString: 'uuid-after-restart', tapToken: '42-4000'),
      );

      expect(handled, isTrue);
      expect(recorder.navigations, <String>['uuid-after-restart']);
    });

    test('热启动直推的载荷直接导航', () async {
      final recorder = _Recorder();
      final coordinator = recorder.coordinator();

      final handled = await coordinator.handle(
        _payload(noteIdString: 'uuid-hot', tapToken: '42-5000'),
      );

      expect(handled, isTrue);
      expect(recorder.navigations, <String>['uuid-hot']);
      expect(recorder.consumed, <String>['uuid-hot']);
    });

    test('取消提醒失败不影响已经完成的导航', () async {
      final recorder = _Recorder();
      final coordinator = recorder.coordinator(failConsume: true);

      final handled = await coordinator.handle(
        _payload(noteIdString: 'uuid-gone', tapToken: '42-6000'),
      );

      expect(handled, isTrue);
      expect(recorder.navigations, <String>['uuid-gone']);
      expect(recorder.consumed, isEmpty);
    });
  });

  group('旧数字载荷', () {
    test('内存映射还在时沿用映射导航', () async {
      final recorder = _Recorder();
      final coordinator = recorder.coordinator(
        legacyMapping: <int, String>{42: 'uuid-legacy'},
      );

      final handled = await coordinator.handle(42);

      expect(handled, isTrue);
      expect(recorder.navigations, <String>['uuid-legacy']);
    });

    test('映射缺失时安全回退，不导航', () async {
      final recorder = _Recorder();
      final coordinator = recorder.coordinator(
        legacyMapping: <int, String>{},
      );

      expect(await coordinator.handle(42), isFalse);
      expect(recorder.navigations, isEmpty);
    });

    test('没有映射查询回调时也不导航', () async {
      final recorder = _Recorder();
      final coordinator = recorder.coordinator();

      expect(await coordinator.handle(42), isFalse);
      expect(recorder.navigations, isEmpty);
    });

    test('新格式带字符串 ID 时不依赖内存映射', () async {
      final recorder = _Recorder();
      final coordinator = recorder.coordinator(
        legacyMapping: <int, String>{},
      );

      final handled = await coordinator.handle(
        _payload(noteIdString: 'uuid-new', tapToken: '42-7000'),
      );

      expect(handled, isTrue);
      expect(recorder.navigations, <String>['uuid-new']);
    });
  });

  group('迟到点击不覆盖新点击', () {
    test('冷启动点击先到但后跳，不覆盖随后到达的新点击', () async {
      final recorder = _Recorder();
      final coordinator = recorder.coordinator();

      // 冷启动入口等 1 秒才跳（要等首页加载），热启动入口等 500ms。
      // 冷启动的点击先到，热启动的点击后到，后者先跳。
      final cold = coordinator.handle(
        _payload(noteIdString: 'uuid-cold', tapToken: '42-9000'),
        delay: const Duration(milliseconds: 200),
      );
      final hot = coordinator.handle(
        _payload(noteIdString: 'uuid-hot', tapToken: '43-9001'),
        delay: const Duration(milliseconds: 40),
      );

      expect(await hot, isTrue);
      // 冷启动的延迟导航发现已有更新的点击交付过，放弃。
      expect(await cold, isFalse);

      expect(recorder.navigations, <String>['uuid-hot']);
      expect(recorder.consumed, <String>['uuid-hot']);
    });

    test('先跳的旧点击之后仍有新点击时，新点击照常导航', () async {
      final recorder = _Recorder();
      final coordinator = recorder.coordinator();

      expect(
        await coordinator.handle(
          _payload(noteIdString: 'uuid-old', tapToken: '42-9100'),
          delay: const Duration(milliseconds: 20),
        ),
        isTrue,
      );
      expect(
        await coordinator.handle(
          _payload(noteIdString: 'uuid-new', tapToken: '43-9101'),
          delay: const Duration(milliseconds: 40),
        ),
        isTrue,
      );

      expect(recorder.navigations, <String>['uuid-old', 'uuid-new']);
    });

    test('同一令牌从两个入口到达只处理一次，另一个不导航', () async {
      final recorder = _Recorder();
      final coordinator = recorder.coordinator();
      final payload = _payload(noteIdString: 'uuid-a', tapToken: '42-9200');

      // 原生侧就绪切换窗口里，同一次点击同时进了冷启动缓存与热启动直推，
      // 于是两个入口各调一次 handle。谁先到达谁认领令牌，另一个直接放弃。
      final first = coordinator.handle(
        payload,
        delay: const Duration(milliseconds: 120),
      );
      final second = coordinator.handle(
        payload,
        delay: const Duration(milliseconds: 20),
      );

      expect(await first, isTrue);
      expect(await second, isFalse);

      expect(recorder.navigations, <String>['uuid-a']);
      expect(recorder.consumed, <String>['uuid-a']);
      expect(coordinator.handledTapTokenCount, 1);
    });

    test('同一令牌先到的是热启动入口时，仍然只导航一次', () async {
      final recorder = _Recorder();
      final coordinator = recorder.coordinator();
      final payload = _payload(noteIdString: 'uuid-b', tapToken: '42-9201');

      // 顺序反过来：热启动入口先到，冷启动缓存补投后到。
      final hot = coordinator.handle(
        payload,
        delay: const Duration(milliseconds: 20),
      );
      final cold = coordinator.handle(
        payload,
        delay: const Duration(milliseconds: 120),
      );

      expect(await hot, isTrue);
      expect(await cold, isFalse);

      expect(recorder.navigations, <String>['uuid-b']);
      expect(coordinator.handledTapTokenCount, 1);
    });

    test('导航抛异常时不记为已交付，后续点击仍能导航', () async {
      var failNext = true;
      final navigations = <String>[];
      final coordinator = ReminderTapCoordinator(
        navigate: (noteIdString) {
          if (failNext) {
            failNext = false;
            throw StateError('路由尚未就绪');
          }
          navigations.add(noteIdString);
        },
      );

      expect(
        await coordinator.handle(
          _payload(noteIdString: 'uuid-a', tapToken: '42-9300'),
        ),
        isFalse,
      );
      expect(coordinator.latestDeliveredSeq, 0);

      expect(
        await coordinator.handle(
          _payload(noteIdString: 'uuid-b', tapToken: '43-9301'),
        ),
        isTrue,
      );
      expect(navigations, <String>['uuid-b']);
    });
  });

  group('非法载荷', () {
    test('认不出的载荷不导航', () async {
      final recorder = _Recorder();
      final coordinator = recorder.coordinator();

      expect(await coordinator.handle(null), isFalse);
      expect(await coordinator.handle(<String, Object?>{}), isFalse);
      expect(await coordinator.handle(''), isFalse);
      expect(await coordinator.handle(true), isFalse);
      expect(await coordinator.handle(<Object?>[]), isFalse);

      expect(recorder.navigations, isEmpty);
      expect(coordinator.handledTapTokenCount, 0);
    });

    test('非法载荷不占用令牌，后续合法载荷仍可导航', () async {
      final recorder = _Recorder();
      final coordinator = recorder.coordinator();

      expect(
        await coordinator.handle(<String, Object?>{'tapToken': '42-8000'}),
        isFalse,
      );
      expect(
        await coordinator.handle(
          _payload(noteIdString: 'uuid-a', tapToken: '42-8000'),
        ),
        isTrue,
      );

      expect(recorder.navigations, <String>['uuid-a']);
    });
  });
}
