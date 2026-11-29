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

      // handled 数的是这一批实际交付的条数，含取用期间补上的推送。
      expect(await cold, 2);
      expect(await hot, isTrue);
      expect(delivered, <String>[
        'inkpaper://quick-note',
        'inkpaper://note/late',
      ]);
    });

    test('分享已就绪、深链仍未取用时，旧目标先落地、新目标后落地并最终留在屏幕上', () async {
      // 复现顺序：旧深链已缓存 → 分享先完成取用（原生置的是分享自己的就绪位，
      // 深链仍是未就绪）→ 新深链到达 → Dart 才开始取深链缓存。
      // 原生把新深链排进了缓存队列，同时 Dart 正在 await 这次取用，于是这条
      // 推送落在「已开始、未结束」的窗口里，必须先攒着、排在缓存之后落地。
      spy.initialDeepLinks = <String>['inkpaper://quick-note?tag=old'];
      spy.initialDeepLinkLatency = const Duration(milliseconds: 60);
      final entry = build(
        coldStartDelay: const Duration(milliseconds: 40),
      );

      final cold = entry.handleColdStartPayload();
      // 让取用先进入等待通道返回的状态，再模拟新深链被推送进来。
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final hot = entry.handlePushed('inkpaper://quick-note?tag=new');

      expect(await cold, 2);
      expect(await hot, isTrue);
      expect(delivered, <String>[
        'inkpaper://quick-note?tag=old',
        'inkpaper://quick-note?tag=new',
      ]);
      expect(
        delivered.last,
        'inkpaper://quick-note?tag=new',
        reason: '最终要停在用户最后那次意图上',
      );
    });

    test('取不到深链缓存时，取用期间推送进来的点击仍然落地', () async {
      spy.throwOnInitialDeepLink = true;
      // 也要有延迟，否则异常在调用推送之前就抛完了，窗口根本不存在。
      spy.initialDeepLinkLatency = const Duration(milliseconds: 60);
      final entry = build(
        coldStartDelay: const Duration(milliseconds: 40),
      );

      final cold = entry.handleColdStartPayload();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final hot = entry.handlePushed('inkpaper://note/late');

      expect(await cold, 1);
      expect(await hot, isTrue);
      expect(delivered, <String>['inkpaper://note/late']);
    });
  });

  group('冷启动批次的错误隔离', () {
    test('第一条跳转抛异常，后面那条仍然落地', () async {
      spy.initialDeepLinks = <String>[
        'inkpaper://note/boom',
        'inkpaper://note/ok',
      ];
      final entry = DeepLinkEntrypoints(
        channel: spy.channel,
        onDeepLink: (rawUrl) {
          if (rawUrl.endsWith('boom')) {
            throw StateError('路由还没准备好');
          }
          delivered.add(rawUrl);
        },
      );

      final handled = await entry.handleColdStartPayload();

      expect(handled, 1, reason: '只有成功那条计入交付数');
      expect(delivered, <String>['inkpaper://note/ok']);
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

  /// 让 `getInitialDeepLink` 晚一点返回，用来复现「取用还没完成、新深链已被
  /// 推送进来」的窗口。
  Duration initialDeepLinkLatency = Duration.zero;

  /// 模拟取用缓存本身失败。
  bool throwOnInitialDeepLink = false;

  final List<String> calls = <String>[];

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == DeepLinkEntrypoints.initialDeepLinkMethod) {
        if (initialDeepLinkLatency > Duration.zero) {
          await Future<void>.delayed(initialDeepLinkLatency);
        }
        if (throwOnInitialDeepLink) {
          throw PlatformException(code: 'boom');
        }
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
