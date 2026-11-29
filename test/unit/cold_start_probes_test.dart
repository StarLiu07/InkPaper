// ============================================================
// OPT-06B-1 返修 · 冷启动三项探测互不阻塞
//
// 首帧之后要发三项冷启动载荷探测：通知点击、系统分享、深链。三件事的代价
// 差了两个数量级：
// - 分享与深链只是取一次载荷、看一眼内容，几百微秒结束；
// - 通知点击要等首页把笔记加载出来（1s）才导航，导航后还要回库清提醒。
//
// 以前三者串在一个 `await` 链上，通知点击那 1 秒结结实实叠在分享 / 深链
// 的延迟之前：从微信分享进来要等一秒多才看到编辑器。这里验证通知点击还在
// 等的时候，分享与深链的载荷读取已经发出、并且按时落地。
//
// 深链的取用走真实的 `DeepLinkEntrypoints`：缓存列表、取用窗口、单条错误
// 隔离都在它里面，这里只是按顺序触发，不能替它读载荷。
// ============================================================

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/config/app_config.dart' as Config;
import 'package:inkpaper/services/cold_start_probes.dart';
import 'package:inkpaper/services/deep_link_entrypoints.dart';
import 'package:inkpaper/services/reminder_save_entrypoints.dart';
import 'package:inkpaper/services/reminder_save_payload.dart';
import 'package:inkpaper/services/reminder_tap_entrypoints.dart';
import 'package:inkpaper/services/reminder_tap_payload.dart';

/// 记录原生通道上每次 `invokeMethod` 的时刻与方法名，用来判断发出顺序。
class _ChannelSpy {
  _ChannelSpy();

  final MethodChannel channel = const MethodChannel(
    Config.AppConfig.channelNativeAlarm,
  );

  Object? initialPayload;
  Object? sharedPayload;
  Object? initialDeepLinks;
  Object? initialSaves;

  final List<String> calls = <String>[];

  /// 通知点击那次取载荷要卡多久才返回；模拟「原生侧就绪判断还没走完」。
  Duration initialPayloadLatency = Duration.zero;

  /// 保存通道那次取载荷要卡多久才返回；模拟冷启动补记录时库里还没打开。
  Duration initialSaveLatency = Duration.zero;

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case ReminderTapEntrypoints.initialPayloadMethod:
          if (initialPayloadLatency > Duration.zero) {
            await Future<void>.delayed(initialPayloadLatency);
          }
          return initialPayload;
        case ColdStartProbes.sharedPayloadMethod:
          return sharedPayload;
        case DeepLinkEntrypoints.initialDeepLinkMethod:
          return initialDeepLinks;
        case ReminderSaveEntrypoints.initialSaveMethod:
          if (initialSaveLatency > Duration.zero) {
            await Future<void>.delayed(initialSaveLatency);
          }
          return initialSaves;
      }
      return null;
    });
  }

  void remove() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _ChannelSpy spy;
  late List<String> navigations;
  late List<String> consumed;
  late List<String> sharedContents;
  late List<String> deepLinks;
  late List<ReminderSave> saves;

  setUp(() {
    spy = _ChannelSpy();
    navigations = <String>[];
    consumed = <String>[];
    sharedContents = <String>[];
    deepLinks = <String>[];
    saves = <ReminderSave>[];
  });

  tearDown(() => spy.remove());

  ColdStartProbes buildProbes({Duration shareDelay = Duration.zero}) {
    final coordinator = ReminderTapCoordinator(
      navigate: navigations.add,
      onReminderConsumed: (noteIdString) async => consumed.add(noteIdString),
    );
    final deepLinkEntrypoints = DeepLinkEntrypoints(
      channel: spy.channel,
      onDeepLink: deepLinks.add,
      hotDelay: Duration.zero,
      coldStartDelay: Duration.zero,
    );
    return ColdStartProbes(
      reminderTaps: ReminderTapEntrypoints(
        coordinator: coordinator,
        channel: spy.channel,
      ),
      reminderSaves: ReminderSaveEntrypoints(
        channel: spy.channel,
        onSave: (save) async {
          saves.add(save);
          return true;
        },
      ),
      channel: spy.channel,
      onSharedContent: sharedContents.add,
      onColdStartDeepLink: deepLinkEntrypoints.handleColdStartPayload,
      shareDelay: shareDelay,
    );
  }

  group('冷启动三项探测互不阻塞', () {
    test('通知点击的载荷还没取回来，分享与深链的探测已经发出', () async {
      spy.install();
      // 通知点击通道卡住 300ms：模拟原生侧还在等首页 / 就绪判断。
      spy.initialPayloadLatency = const Duration(milliseconds: 300);
      spy.sharedPayload = <String, Object?>{
        'type': 'text',
        'content': '来自微信的分享',
      };
      spy.initialDeepLinks = <String>['inkpaper://note/abc'];

      final probes = buildProbes();
      final running = probes.run();

      // 刚发出就检查：通知点击那次调用还没返回，另两项应当已经在路上。
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        spy.calls,
        contains(ColdStartProbes.sharedPayloadMethod),
        reason: '分享探测不能被通知点击的延迟挡住',
      );
      expect(
        spy.calls,
        contains(DeepLinkEntrypoints.initialDeepLinkMethod),
        reason: '深链探测不能被通知点击的延迟挡住',
      );
      expect(
        navigations,
        isEmpty,
        reason: '前置条件：通知点击的载荷还没回来，不该已经导航',
      );

      await running;
      // 落地回调是 unawaited 的延迟任务，再让出一轮事件循环。
      await Future<void>.delayed(Duration.zero);
      // 三项最终都完成。
      expect(sharedContents, hasLength(1));
      expect(sharedContents.single, contains('来自微信的分享'));
      expect(deepLinks, <String>['inkpaper://note/abc']);
    });

    test('通知点击还没导航时，分享与深链已经落地', () async {
      spy.install();
      spy.initialPayloadLatency = const Duration(milliseconds: 300);
      spy.sharedPayload = <String, Object?>{'type': 'text', 'content': '分享正文'};
      spy.initialDeepLinks = <String>['inkpaper://note/deep'];

      final probes = buildProbes();
      await probes.run();
      // 落地回调是 unawaited 的延迟任务，再让出一轮事件循环。
      await Future<void>.delayed(Duration.zero);

      // run() 返回时只保证「三项都已发出」，不保证通知点击已经导航
      // （它内部还有 1s 的首页等待）。分享 / 深链应当已经处理完。
      expect(sharedContents, isNotEmpty);
      expect(deepLinks, <String>['inkpaper://note/deep']);
      expect(
        navigations,
        isEmpty,
        reason: '通知点击要等 1s 首页加载，此刻不该已经导航',
      );
    });

    test('分享与深链载荷为空时不产生任何跳转', () async {
      spy.install();
      spy.sharedPayload = null;
      spy.initialDeepLinks = null;

      await buildProbes().run();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(sharedContents, isEmpty);
      expect(deepLinks, isEmpty);
      expect(navigations, isEmpty);
    });

    test('分享探测抛异常不影响深链探测', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(spy.channel, (call) async {
        switch (call.method) {
          case ReminderTapEntrypoints.initialPayloadMethod:
            return null;
          case ColdStartProbes.sharedPayloadMethod:
            throw PlatformException(code: 'boom');
          case DeepLinkEntrypoints.initialDeepLinkMethod:
            return <String>['inkpaper://note/after-error'];
        }
        return null;
      });

      await buildProbes().run();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(sharedContents, isEmpty);
      expect(deepLinks, <String>['inkpaper://note/after-error']);
    });

    test('深链缓存是多条时按队列顺序全部落地', () async {
      spy.install();
      spy.initialDeepLinks = <String>[
        'inkpaper://quick-note?tag=old',
        'inkpaper://note/later',
      ];

      await buildProbes().run();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(deepLinks, <String>[
        'inkpaper://quick-note?tag=old',
        'inkpaper://note/later',
      ]);
    });

    test('保存探测也发出去了，且不耽误分享与深链', () async {
      spy.install();
      spy.initialPayloadLatency = const Duration(milliseconds: 300);
      spy.sharedPayload = <String, Object?>{'type': 'text', 'content': '分享正文'};
      spy.initialDeepLinks = <String>['inkpaper://note/abc'];
      spy.initialSaves = <Object?>[
        <String, Object?>{
          'noteId': 7,
          'noteIdString': 'uuid-7',
          'saveToken': '7-1700000000000',
          'triggerTime': 1700000000000,
          'title': '提醒标题',
          'body': '提醒正文',
        },
      ];

      await buildProbes().run();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // 保存事件自己落地了。
      expect(saves, hasLength(1));
      expect(saves.single.noteIdString, 'uuid-7');
      // 分享与深链没有被保存链路挡住。
      expect(sharedContents, hasLength(1));
      expect(deepLinks, <String>['inkpaper://note/abc']);
    });

    test('保存通道卡住时，分享与深链的探测已经发出', () async {
      spy.install();
      // 保存通道卡住 150ms：冷启动补记录要等数据库打开。
      spy.initialSaveLatency = const Duration(milliseconds: 150);
      spy.sharedPayload = <String, Object?>{
        'type': 'text',
        'content': '来自微信的分享',
      };
      spy.initialDeepLinks = <String>['inkpaper://note/abc'];
      spy.initialSaves = <Object?>[
        <String, Object?>{
          'noteId': 7,
          'noteIdString': 'uuid-7',
          'saveToken': '7-1700000000000',
          'triggerTime': 1700000000000,
          'title': '提醒标题',
          'body': '提醒正文',
        },
      ];

      unawaited(buildProbes().run());

      // 保存通道那次调用还没返回，分享与深链应当已经在路上。
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        spy.calls,
        contains(ColdStartProbes.sharedPayloadMethod),
        reason: '分享探测不能被保存链路的落库时间挡住',
      );
      expect(
        spy.calls,
        contains(DeepLinkEntrypoints.initialDeepLinkMethod),
        reason: '深链探测不能被保存链路的落库时间挡住',
      );

      // run() 不等保存链路，保存那次取用要等它自己回来。
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(saves, hasLength(1));
      expect(sharedContents, hasLength(1));
      expect(deepLinks, <String>['inkpaper://note/abc']);
    });
  });
}
