// ============================================================
// OPT-06B-3 · 提醒记录保存的两个入口
//
// 闹钟响的时候 `AlarmReceiver` 会发一条「把这次触发记进提醒记录」的 Intent。
// 这条事件以前只有热启动一条路：Dart 没就绪就直接推，消息落进引擎那块容量
// 为 1 的启动缓冲，被紧随其后的通知点击顶掉；而且载荷不带字符串笔记 ID，
// Dart 靠内存映射反查，进程重启后映射是空的——记录整条丢掉。
//
// 这里验证新的交付约定：
// - 冷启动：原生先缓存，`getInitialReminderSave` 一次取走；
// - 热启动：就绪后直接推送；
// - 同一次触发（令牌相同）从两条路各来一次也只落一条记录；
// - 同一笔记的两次独立触发（令牌不同）各留一条；
// - 旧格式载荷（无字符串 ID、无令牌）靠映射兜底，映射也没有就安全结束。
// ============================================================

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/config/app_config.dart' as Config;
import 'package:inkpaper/services/reminder_save_entrypoints.dart';
import 'package:inkpaper/services/reminder_save_payload.dart';

/// 记录原生通道上的调用，并按用例配置返回值。
class _ChannelSpy {
  _ChannelSpy();

  final MethodChannel channel = const MethodChannel(
    Config.AppConfig.channelNativeAlarm,
  );

  /// 冷启动时原生缓存的保存事件（单条 Map 或多条 List）。
  Object? initialSaves;

  /// 冷启动取载荷要卡多久，用来制造「取用窗口」。
  Duration initialLatency = Duration.zero;

  final List<String> calls = <String>[];

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == ReminderSaveEntrypoints.initialSaveMethod) {
        if (initialLatency > Duration.zero) {
          await Future<void>.delayed(initialLatency);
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

/// 一条原生载荷；[token] 为空时表示老版本闹钟（没有令牌、没有字符串 ID）。
Map<String, Object?> _payload({
  int noteId = 7,
  String? noteIdString = 'uuid-7',
  String? token = '7-1700000000000',
  int triggerTime = 1700000000000,
  String title = '提醒标题',
  String body = '提醒正文',
}) {
  return <String, Object?>{
    'noteId': noteId,
    if (noteIdString != null) 'noteIdString': noteIdString,
    if (token != null) 'saveToken': token,
    'triggerTime': triggerTime,
    'title': title,
    'body': body,
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _ChannelSpy spy;
  late List<ReminderSave> saved;

  setUp(() {
    spy = _ChannelSpy();
    saved = <ReminderSave>[];
  });

  tearDown(() => spy.remove());

  ReminderSaveEntrypoints build({
    Future<bool> Function(ReminderSave save)? onSave,
  }) {
    return ReminderSaveEntrypoints(
      channel: spy.channel,
      onSave: onSave ??
          (save) async {
            saved.add(save);
            return true;
          },
    );
  }

  group('载荷解析', () {
    test('新格式带字符串笔记 ID 与令牌', () {
      final save = parseReminderSave(_payload());

      expect(save, isNotNull);
      expect(save!.noteId, 7);
      expect(save.noteIdString, 'uuid-7');
      expect(save.saveToken, '7-1700000000000');
      expect(save.triggerTime.millisecondsSinceEpoch, 1700000000000);
      expect(save.title, '提醒标题');
      expect(save.body, '提醒正文');
    });

    test('老格式没有令牌时按数字 ID 与触发时刻现算一个稳定令牌', () {
      final raw = _payload(noteIdString: null, token: null);
      final first = parseReminderSave(raw);
      final second = parseReminderSave(raw);

      expect(first!.saveToken, '7-1700000000000');
      expect(second!.saveToken, first.saveToken, reason: '同一份载荷算出来的令牌必须一致');
      expect(first.noteIdString, isNull);
    });

    test('认不出来的载荷返回 null', () {
      expect(parseReminderSave(null), isNull);
      expect(parseReminderSave('inkpaper://note/7'), isNull);
      expect(parseReminderSave(<String, Object?>{}), isNull);
      expect(
        parseReminderSave(_payload(triggerTime: 0)),
        isNull,
        reason: '触发时刻缺失就无法定位这一次触发',
      );
    });
  });

  group('冷启动取用', () {
    test('缓存的触发被一次取走并落库', () async {
      spy.install();
      spy.initialSaves = _payload();

      final entrypoints = build();
      expect(await entrypoints.handleColdStartPayload(), 1);

      expect(spy.calls, <String>[ReminderSaveEntrypoints.initialSaveMethod]);
      expect(saved, hasLength(1));
      expect(saved.single.noteIdString, 'uuid-7');
    });

    test('缓存是多条时按顺序逐条落库', () async {
      spy.install();
      spy.initialSaves = <Object?>[
        _payload(token: '7-100'),
        _payload(noteId: 8, noteIdString: 'uuid-8', token: '8-200'),
      ];

      expect(await build().handleColdStartPayload(), 2);
      expect(
        saved.map((save) => save.noteIdString),
        <String>['uuid-7', 'uuid-8'],
      );
    });

    test('没有缓存时不落库', () async {
      spy.install();
      spy.initialSaves = null;

      expect(await build().handleColdStartPayload(), 0);
      expect(saved, isEmpty);
    });
  });

  group('热启动推送', () {
    test('就绪后推送的触发直接落库', () async {
      spy.install();
      final entrypoints = build();

      expect(await entrypoints.handlePushed(_payload()), isTrue);
      expect(saved, hasLength(1));
      expect(entrypoints.handledSaveCount, 1);
      expect(spy.calls, isEmpty, reason: '热启动不该再去取冷启动缓存');
    });

    test('非法载荷不落库也不抛异常', () async {
      spy.install();
      final entrypoints = build();

      expect(await entrypoints.handlePushed(null), isFalse);
      expect(await entrypoints.handlePushed(<String, Object?>{}), isFalse);
      expect(saved, isEmpty);
    });
  });

  group('同一次触发只落一条记录', () {
    test('热启动先到、冷启动随后取到同一条，只落一条', () async {
      spy.install();
      spy.initialSaves = _payload(token: 'same-token');
      final entrypoints = build();

      expect(
        await entrypoints.handlePushed(_payload(token: 'same-token')),
        isTrue,
      );
      expect(
        await entrypoints.handleColdStartPayload(),
        0,
        reason: '冷启动取到的这条已经在热启动时落过库了',
      );
      expect(saved, hasLength(1));
      expect(entrypoints.handledSaveCount, 1);
    });

    test('冷启动取用期间推送同一条，取用结束后也只落一条', () async {
      spy.install();
      spy.initialLatency = const Duration(milliseconds: 60);
      spy.initialSaves = _payload(token: 'same-token');
      final entrypoints = build();

      final cold = entrypoints.handleColdStartPayload();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      // 窗口内推送同一条：先接住（返回 true 表示这次事件不会丢），
      // 等缓存那批落完之后再补，补的时候令牌已经处理过，不会重复落库。
      expect(
        await entrypoints.handlePushed(_payload(token: 'same-token')),
        isTrue,
      );

      expect(await cold, 1);
      expect(saved, hasLength(1), reason: '同一次触发只该有一条记录');
      expect(entrypoints.handledSaveCount, 1);
    });

    test('同令牌热推送两次，只落一条', () async {
      spy.install();
      final entrypoints = build();

      expect(await entrypoints.handlePushed(_payload(token: 't')), isTrue);
      expect(await entrypoints.handlePushed(_payload(token: 't')), isFalse);
      expect(saved, hasLength(1));
      expect(entrypoints.handledSaveCount, 1);
    });

    test('同一笔记的两次独立触发令牌不同，各留一条', () async {
      spy.install();
      final entrypoints = build();

      expect(
        await entrypoints.handlePushed(_payload(token: '7-1000')),
        isTrue,
      );
      expect(
        await entrypoints.handlePushed(
          _payload(token: '7-2000', triggerTime: 2000),
        ),
        isTrue,
      );

      expect(saved, hasLength(2));
      expect(
        saved.map((save) => save.noteIdString),
        <String>['uuid-7', 'uuid-7'],
        reason: '同一笔记两次独立触发是两条记录',
      );
      expect(entrypoints.handledSaveCount, 2);
    });
  });

  group('取用窗口内推送进来的事件', () {
    test('取用还没结束时推送的触发排在缓存之后落地', () async {
      spy.install();
      spy.initialLatency = const Duration(milliseconds: 60);
      spy.initialSaves = _payload(noteId: 1, noteIdString: 'old', token: 'old');
      final entrypoints = build();

      final cold = entrypoints.handleColdStartPayload();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final hot = entrypoints.handlePushed(
        _payload(noteId: 2, noteIdString: 'new', token: 'new'),
      );

      expect(await cold, 2, reason: '取用期间补上的推送也算这次交付');
      expect(await hot, isTrue);
      expect(
        saved.map((save) => save.noteIdString),
        <String>['old', 'new'],
        reason: '旧触发先落地，新触发排后面',
      );
    });

    test('取不到缓存时，取用期间推送的触发仍然落地', () async {
      spy.install();
      spy.initialLatency = const Duration(milliseconds: 60);
      spy.initialSaves = null;
      final entrypoints = build();

      final cold = entrypoints.handleColdStartPayload();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      unawaited(
        entrypoints.handlePushed(_payload(noteIdString: 'late', token: 'late')),
      );

      expect(await cold, 1);
      expect(saved.single.noteIdString, 'late');
    });
  });

  group('落库失败与旧格式回退', () {
    test('落库回调返回 false 时不算交付，重投还能再试', () async {
      spy.install();
      var attempts = 0;
      final entrypoints = build(
        onSave: (save) async {
          attempts++;
          return attempts > 1;
        },
      );

      expect(await entrypoints.handlePushed(_payload(token: 't')), isFalse);
      expect(entrypoints.handledSaveCount, 0, reason: '没落库就不该记作已处理');
      expect(await entrypoints.handlePushed(_payload(token: 't')), isTrue);
      expect(attempts, 2);
    });

    test('落库回调抛异常时只跳过这一条，后面的照常落地', () async {
      spy.install();
      spy.initialSaves = <Object?>[
        _payload(noteId: 1, noteIdString: 'boom', token: 'boom'),
        _payload(noteId: 2, noteIdString: 'ok', token: 'ok'),
      ];

      final entrypoints = build(
        onSave: (save) async {
          if (save.noteIdString == 'boom') {
            throw StateError('数据库还没打开');
          }
          saved.add(save);
          return true;
        },
      );

      expect(await entrypoints.handleColdStartPayload(), 1);
      expect(saved.single.noteIdString, 'ok');
    });
  });
}
