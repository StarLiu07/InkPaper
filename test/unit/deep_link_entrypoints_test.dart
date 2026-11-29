import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/config/app_config.dart';
import 'package:inkpaper/services/deep_link_entrypoints.dart';

/// 深链交付：每次点击只落地一次，两次点击各自落地（OPT-06B-2 / EVT-03）。
///
/// 守两件事：原生「就绪后推送 / 未就绪先缓存」二选一交付时，Dart 这边不能再
/// 各走一遍；以及不能为了去重把连点两次同一组件也吞掉。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _ChannelSpy spy;
  late List<String> delivered;

  setUp(() {
    spy = _ChannelSpy()..install();
    delivered = <String>[];
  });

  tearDown(() => spy.remove());

  DeepLinkEntrypoints build({
    Duration hotDelay = Duration.zero,
    Duration coldStartDelay = Duration.zero,
  }) {
    return DeepLinkEntrypoints(
      channel: spy.channel,
      onDeepLink: delivered.add,
      hotDelay: hotDelay,
      coldStartDelay: coldStartDelay,
    );
  }

  group('冷启动', () {
    test('缓存里那一条由 getInitialDeepLink 取走，只落地一次', () async {
      spy.initialDeepLinks = <String>['inkpaper://quick-note'];
      final entry = build();

      final handled = await entry.handleColdStartPayload();

      expect(handled, 1);
      expect(delivered, <String>['inkpaper://quick-note']);
      expect(spy.calls, <String>[DeepLinkEntrypoints.initialDeepLinkMethod]);
    });

    test('就绪前连点两次同一个链接，两条都落地（互不顶掉）', () async {
      spy.initialDeepLinks = <String>[
        'inkpaper://quick-note',
        'inkpaper://quick-note',
      ];
      final entry = build();

      final handled = await entry.handleColdStartPayload();

      expect(handled, 2);
      expect(delivered, <String>[
        'inkpaper://quick-note',
        'inkpaper://quick-note',
      ]);
    });

    test('原生没有缓存时不落地任何东西', () async {
      spy.initialDeepLinks = const <String>[];
      final entry = build();

      expect(await entry.handleColdStartPayload(), 0);
      expect(delivered, isEmpty);
    });

    test('兼容早期只回单条字符串的原生实现', () async {
      spy.initialDeepLinks = 'inkpaper://note/abc';
      final entry = build();

      expect(await entry.handleColdStartPayload(), 1);
      expect(delivered, <String>['inkpaper://note/abc']);
    });
  });

  group('热启动', () {
    test('就绪后推送的那一条直接落地', () async {
      final entry = build();

      expect(await entry.handlePushed('inkpaper://random-review'), isTrue);

      expect(delivered, <String>['inkpaper://random-review']);
      expect(spy.calls, isEmpty, reason: '热启动不该再去问原生要缓存');
    });

    test('同一次点击只落地一次：冷启动取走之后不再重复推送', () async {
      // 原生侧就绪门控保证二选一，这里守的是 Dart 侧不会额外补一次。
      spy.initialDeepLinks = <String>['inkpaper://quick-note'];
      final entry = build();

      await entry.handleColdStartPayload();

      expect(delivered, <String>['inkpaper://quick-note']);
      expect(delivered.length, 1);
    });
  });

  group('就绪切换', () {
    test('取用缓存期间推送进来的新点击，两条都落地', () async {
      spy.initialDeepLinks = <String>['inkpaper://quick-note'];
      // 冷启动延迟拉开窗口，模拟「缓存还没落地，热启动推送已经进来」。
      final entry = build(
        coldStartDelay: const Duration(milliseconds: 80),
      );

      final cold = entry.handleColdStartPayload();
      final hot = entry.handlePushed('inkpaper://note/late');

      expect(await cold, 1);
      expect(await hot, isTrue);
      expect(delivered, <String>[
        'inkpaper://quick-note',
        'inkpaper://note/late',
      ]);
    });
  });

  group('重复点击同一个 URL', () {
    test('两次独立点击各落地一次', () async {
      final entry = build();

      await entry.handlePushed('inkpaper://quick-note');
      await entry.handlePushed('inkpaper://quick-note');

      expect(delivered, <String>[
        'inkpaper://quick-note',
        'inkpaper://quick-note',
      ]);
    });

    test('冷启动缓存与之后的热启动推送即使同 URL 也各自落地', () async {
      spy.initialDeepLinks = <String>['inkpaper://quick-note'];
      final entry = build();

      await entry.handleColdStartPayload();
      await entry.handlePushed('inkpaper://quick-note');

      expect(delivered.length, 2);
    });
  });

  group('非法载荷', () {
    test('null / 空串 / 非字符串都不落地', () async {
      final entry = build();

      expect(await entry.handlePushed(null), isFalse);
      expect(await entry.handlePushed(''), isFalse);
      expect(await entry.handlePushed(<String, Object?>{'url': 'x'}), isFalse);
      expect(delivered, isEmpty);
    });

    test('缓存里混入非字符串项时只落地合法的那些', () async {
      spy.initialDeepLinks = <Object?>[
        'inkpaper://quick-note',
        null,
        42,
        '',
      ];
      final entry = build();

      expect(await entry.handleColdStartPayload(), 1);
      expect(delivered, <String>['inkpaper://quick-note']);
    });
  });
}

class _ChannelSpy {
  final MethodChannel channel = const MethodChannel(
    AppConfig.channelNativeAlarm,
  );

  Object? initialDeepLinks;

  final List<String> calls = <String>[];

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == DeepLinkEntrypoints.initialDeepLinkMethod) {
        return initialDeepLinks;
      }
      return null;
    });
  }

  void remove() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  }
}
