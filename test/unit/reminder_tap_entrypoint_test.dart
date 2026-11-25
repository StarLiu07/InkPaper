// ============================================================
// OPT-06B-1 返修 · 通知点击的两条生产入口共用一套处理逻辑
//
// 原生侧有两条路把「用户点了提醒通知」送到 Dart：
// - 热启动：应用已在前台，原生直接推 `openNote`；
// - 冷启动：进程被通知点起来，原生先缓存，Dart 用 `getInitialPayload` 取走。
//
// 两者以前各自写着自己那份「解析 → 延迟 → 导航 → 清提醒」，延迟回调互不
// 知情：冷启动要等首页加载（1s），反而可能比随后到的热启动点击（500ms）
// 更晚落地，把用户从刚打开的新笔记拽回旧笔记。
//
// 这里不测 `main.dart` 里的私有闭包，而是测生产入口本身
// （`ReminderTapEntrypoints` + 真实 `MethodChannel` 台），确保两条通道走的
// 就是线上那份逻辑：同一令牌只处理一次、迟到的旧点击不覆盖新点击、提醒
// 清理对首页窗口外的笔记同样生效。
// ============================================================

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/config/app_config.dart' as Config;
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/reminder_tap_entrypoints.dart';
import 'package:inkpaper/services/reminder_tap_payload.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 记录导航与提醒消费，并把两条入口接到同一个 coordinator 上。
class _Harness {
  _Harness();

  /// 提醒清理额外耗时；留着给需要覆盖「导航已完成、清理未完成」的场景。
  Duration consumeDelay = Duration.zero;
  final List<String> navigations = <String>[];
  final List<String> consumed = <String>[];
  final MethodChannel channel = const MethodChannel(
    Config.AppConfig.channelNativeAlarm,
  );

  /// 原生侧缓存的冷启动载荷：新格式是 Map，老格式是裸 int，可能是 null。
  Object? pendingInitialPayload;
  Map<int, String> legacyMapping = <int, String>{};

  /// 生产入口里接的是 `appProvider.cancelNoteReminder`；默认记一笔就行。
  Future<void> Function(String noteIdString)? realConsume;

  ReminderTapEntrypoints build() {
    final coordinator = ReminderTapCoordinator(
      navigate: navigations.add,
      onReminderConsumed: (noteIdString) async {
        if (consumeDelay > Duration.zero) {
          await Future<void>.delayed(consumeDelay);
        }
        final real = realConsume;
        if (real != null) {
          await real(noteIdString);
        }
        consumed.add(noteIdString);
      },
      legacyNoteIdLookup: (noteId) => legacyMapping[noteId],
    );
    return ReminderTapEntrypoints(coordinator: coordinator, channel: channel);
  }

  /// 装上台通道：冷启动取缓存载荷，其余方法按空处理。
  void installChannel() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == ReminderTapEntrypoints.initialPayloadMethod) {
        return pendingInitialPayload;
      }
      return null;
    });
  }

  void removeChannel() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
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

Future<Database> _openTestDb() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  return databaseFactory.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: DatabaseService.schemaVersion,
      singleInstance: false,
      onCreate: (db, version) async {
        await DatabaseService.createSchema(db);
      },
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Harness harness;

  setUp(() {
    harness = _Harness();
    harness.installChannel();
  });

  tearDown(() {
    harness.removeChannel();
  });

  group('两条生产入口共用一个处理入口', () {
    test('同一令牌从冷启动与热启动两个入口到达，只处理一次', () async {
      final entrypoints = harness.build();
      final payload = _payload(noteIdString: 'uuid-a', tapToken: '42-9000');
      harness.pendingInitialPayload = payload;

      // 就绪切换窗口里，同一次点击会被两条通道各送一次。
      final cold = entrypoints.handleColdStartPayload();
      final hot = entrypoints.handleOpenNote(payload);

      expect(await hot, isTrue);
      // 冷启动那次是同一令牌，直接判重丢弃。
      expect(await cold, isFalse);

      expect(harness.navigations, <String>['uuid-a']);
      expect(harness.consumed, <String>['uuid-a']);
    });

    test('冷启动点击先到但后跳，不覆盖随后推送的新点击', () async {
      final entrypoints = harness.build();
      harness.pendingInitialPayload = _payload(
        noteIdString: 'uuid-cold',
        tapToken: '42-9000',
      );

      // 冷启动点击先到，但要等首页加载（1s）。
      final cold = entrypoints.handleColdStartPayload();
      // 稍后用户又点了一条通知，热启动通道 500ms 后就跳。
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final hot = entrypoints.handleOpenNote(
        _payload(noteIdString: 'uuid-hot', tapToken: '43-9001'),
      );

      expect(await hot, isTrue);
      // 冷启动的延迟导航发现已有更新的点击交付过，放弃。
      expect(await cold, isFalse);

      expect(harness.navigations, <String>['uuid-hot']);
      expect(harness.consumed, <String>['uuid-hot']);
    });

    test('冷启动没有缓存载荷时不导航', () async {
      final entrypoints = harness.build();
      harness.pendingInitialPayload = null;

      expect(await entrypoints.handleColdStartPayload(), isFalse);
      expect(harness.navigations, isEmpty);
    });

    test('老格式裸数字载荷经冷启动入口仍按内存映射导航', () async {
      final entrypoints = harness.build();
      harness.pendingInitialPayload = 42;
      harness.legacyMapping = <int, String>{42: 'uuid-legacy'};

      expect(await entrypoints.handleColdStartPayload(), isTrue);
      expect(harness.navigations, <String>['uuid-legacy']);
    });

    test('老格式裸数字且映射已空时安全回退，不导航', () async {
      final entrypoints = harness.build();
      harness.pendingInitialPayload = 42;
      harness.legacyMapping = <int, String>{};

      expect(await entrypoints.handleColdStartPayload(), isFalse);
      expect(harness.navigations, isEmpty);
    });

    test('认不出的载荷经热启动入口不导航', () async {
      final entrypoints = harness.build();

      expect(await entrypoints.handleOpenNote(null), isFalse);
      expect(await entrypoints.handleOpenNote(<String, Object?>{}), isFalse);
      expect(await entrypoints.handleOpenNote(true), isFalse);
      expect(harness.navigations, isEmpty);
    });
  });

  group('生产入口触发的提醒清理', () {
    late Database db;

    setUp(() async {
      db = await _openTestDb();
      DatabaseService.debugOverrideDatabase(db);
    });

    tearDown(() async {
      DatabaseService.debugOverrideDatabase(null);
      await db.close();
    });

    test('提醒清理走真实 AppProvider，能清掉首页窗口外的笔记', () async {
      final provider = AppProvider();
      addTearDown(provider.dispose);

      const deepNoteId = 'deep-page-note';
      final deepNote = Note(
        id: deepNoteId,
        content: '正文应保持原样',
        createdAt: DateTime(2026, 3, 1, 9, 30),
        updatedAt: DateTime(2026, 3, 1, 11, 30),
        tags: const <String>['读书'],
        isPinned: true,
        reminderTime: DateTime(2026, 3, 2, 8),
      );
      await DatabaseService.upsertNote(db, deepNote);

      // 前置断言：这条只存在于库里，首页窗口里没有它。
      expect(provider.notes.any((note) => note.id == deepNoteId), isFalse);

      // 生产入口里 onReminderConsumed 接的就是 provider.cancelNoteReminder。
      harness.realConsume = provider.cancelNoteReminder;
      final entrypoints = harness.build();
      harness.pendingInitialPayload = _payload(
        noteIdString: deepNoteId,
        tapToken: '42-9100',
      );

      expect(await entrypoints.handleColdStartPayload(), isTrue);
      expect(harness.navigations, <String>[deepNoteId]);

      final reloaded = await DatabaseService().getNoteById(deepNoteId);
      expect(reloaded, isNotNull);
      expect(reloaded!.reminderTime, isNull);
      // 只动提醒时间，正文与其它字段原样保留。
      expect(reloaded.content, deepNote.content);
      expect(reloaded.tags, deepNote.tags);
      expect(reloaded.isPinned, deepNote.isPinned);
      expect(reloaded.updatedAt, deepNote.updatedAt);
    });
  });
}
