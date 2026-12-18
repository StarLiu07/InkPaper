// ============================================================
// 单元测试 · 桌面小组件置顶待办的原生写库回读同步
// 原生侧直接改 SQLite 后，Flutter 内存态要能增量跟上且幂等
// ============================================================

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/config/app_config.dart' as Config;
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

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

Note _note(String id, String content, DateTime time) => Note(
      id: id,
      content: content,
      createdAt: time,
      updatedAt: time,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const widgetChannel = MethodChannel(Config.AppConfig.channelNativeAlarm);
  var savedSnapshotCalls = 0;

  late Database db;
  late DatabaseService service;

  setUp(() async {
    savedSnapshotCalls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(widgetChannel, (call) async {
      if (call.method == 'saveWidgetSnapshot') {
        savedSnapshotCalls++;
      }
      return null;
    });
    db = await _openTestDb();
    DatabaseService.debugOverrideDatabase(db);
    service = DatabaseService();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(widgetChannel, null);
    DatabaseService.debugOverrideDatabase(null);
    await db.close();
  });

  Future<void> waitForWidgetSnapshot() async {
    for (var i = 0; i < 50 && savedSnapshotCalls == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('PTS-01 外部更新 SQLite 行后回读刷新内存并只通知一次', () async {
    final created = DateTime(2026, 12, 18, 9);
    final oldNote = _note('todo-1', '- [ ] 待办一\n- [x] 待办二', created);
    await service.saveNote(oldNote);
    final provider = AppProvider(
      databaseService: service,
      initialFeed: <Note>[oldNote],
    );

    var notifications = 0;
    provider.addListener(() => notifications++);

    final updatedAt = DateTime(2026, 12, 18, 10);
    await db.update(
      'notes',
      <String, Object?>{
        'content': '- [x] 待办一\n- [x] 待办二',
        'updatedAt': updatedAt.toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: <Object?>['todo-1'],
    );

    final revisionBefore = DatabaseService.notesRevision;
    final changed = await provider.syncNoteFromDatabase('todo-1');

    expect(changed, isTrue);
    expect(DatabaseService.notesRevision, revisionBefore + 1);
    final synced = provider.getNoteById('todo-1');
    expect(synced, isNotNull);
    expect(synced!.content, '- [x] 待办一\n- [x] 待办二');
    expect(synced.updatedAt, updatedAt);
    expect(notifications, 1);

    await waitForWidgetSnapshot();
    expect(savedSnapshotCalls, 1);

    final again = await provider.syncNoteFromDatabase('todo-1');
    expect(again, isFalse);
    expect(DatabaseService.notesRevision, revisionBefore + 1);
    expect(notifications, 1);
  });

  test('PTS-02 批量同步去重计数，缺失或非活跃笔记不刷新', () async {
    final created = DateTime(2026, 12, 18, 9);
    final first = _note('batch-1', '第一条', created);
    final second = _note('batch-2', '第二条', created);
    await service.saveNotes(<Note>[first, second]);
    final provider = AppProvider(
      databaseService: service,
      initialFeed: <Note>[first, second],
    );

    var notifications = 0;
    provider.addListener(() => notifications++);

    final updatedAt = DateTime(2026, 12, 18, 11);
    await db.update(
      'notes',
      <String, Object?>{
        'content': '第一条 #新标签',
        'updatedAt': updatedAt.toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: <Object?>['batch-1'],
    );
    await db.update(
      'notes',
      <String, Object?>{
        'content': '第二条已改',
        'updatedAt': updatedAt.toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: <Object?>['batch-2'],
    );
    await db.update(
      'notes',
      <String, Object?>{'rowStatus': 'ARCHIVED'},
      where: 'id = ?',
      whereArgs: <Object?>['batch-2'],
    );

    final updated = await provider.syncWidgetMutatedNotes(
      <String>['batch-1', 'batch-1', ' batch-2 ', 'missing', ''],
    );

    expect(updated, 1);
    expect(notifications, 1);
    expect(provider.getNoteById('batch-1')!.content, '第一条 #新标签');
    expect(provider.getNoteById('batch-1')!.tags, contains('新标签'));
    // 非活跃状态或不存在都不应当做更新
    expect(await provider.syncNoteFromDatabase('batch-2'), isFalse);
    expect(await provider.syncNoteFromDatabase('missing'), isFalse);
    expect(provider.getNoteById('batch-2')!.content, '第二条');

    await waitForWidgetSnapshot();
    expect(savedSnapshotCalls, 1);
  });
}
