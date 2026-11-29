// ============================================================
// OPT-06B-1 返修 · 提醒清理覆盖首页窗口外的笔记
//
// 通知点击可能落在首页分页窗口之外的笔记上：那种笔记不在 `AppProvider.notes`
// 里，但库里还在。以前 `cancelNoteReminder` 只查内存列表，查不到就抛
// 「笔记不存在」，提醒时间留在库里、闹钟也没取消。
//
// 这里用内存 SQLite 复现「库里有、内存里没有」的真实状态，验证：
// - 只清 `reminder_time`，正文、标签、时间戳、置顶等字段一个都不动；
// - 内存里已经加载的笔记仍然同步更新（不用重新查库）；
// - 库里也没有的 ID 才抛「笔记不存在」。
// ============================================================

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/notification_service.dart';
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

/// 一条带完整字段、带提醒时间的笔记，用来验证「只动提醒时间」。
Note _noteWithReminder(String id) {
  final created = DateTime(2026, 3, 1, 9, 30);
  return Note(
    id: id,
    content: '正文里有关键词 $id，还有 [[另一条]] 引用与 #标签',
    createdAt: created,
    updatedAt: created.add(const Duration(hours: 2)),
    tags: const <String>['读书', '提醒'],
    isPinned: true,
    isSynced: true,
    visibility: 'PUBLIC',
    reminderTime: DateTime(2026, 3, 2, 8),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database db;
  late AppProvider provider;

  setUp(() async {
    db = await _openTestDb();
    DatabaseService.debugOverrideDatabase(db);
    provider = AppProvider();
  });

  tearDown(() async {
    provider.dispose();
    DatabaseService.debugOverrideDatabase(null);
    await db.close();
  });

  test('首页窗口外的笔记可设置提醒，落库不覆盖正文', () async {
    final note = _noteWithReminder('off-window-schedule');
    await DatabaseService.upsertNote(db, note);
    expect(provider.getNoteById(note.id), isNull);
    final when = DateTime.now().add(const Duration(minutes: 5));
    MethodCall? nativeCall;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
    messenger.setMockMethodCallHandler(plugin, (_) async => true);
    messenger.setMockMethodCallHandler(
      NotificationService.platform,
      (call) async {
        if (call.method != 'scheduleAlarm') {
          return true;
        }
        nativeCall = call;
        await db.update(
          'notes',
          {'content': '调度期间编辑的正文'},
          where: 'id = ?',
          whereArgs: [note.id],
        );
        return true;
      },
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(plugin, null);
      messenger.setMockMethodCallHandler(NotificationService.platform, null);
      NotificationService.noteIdMapping.remove(note.id.hashCode);
    });

    expect(await provider.setNoteReminder(note.id, when), isTrue);
    expect(nativeCall?.method, 'scheduleAlarm');
    final arguments = nativeCall?.arguments as Map<Object?, Object?>?;
    expect(arguments?['noteIdString'], note.id);
    expect(arguments?['triggerTime'], when.millisecondsSinceEpoch);
    final reloaded = await DatabaseService().getNoteById(note.id);
    expect(reloaded?.reminderTime, when);
    expect(reloaded?.content, '调度期间编辑的正文');
    expect(provider.getNoteById(note.id), isNull);
  });

  group('cancelNoteReminder 覆盖首页窗口外的笔记', () {
    test('笔记在库里但不在首页窗口内，也能清掉提醒时间', () async {
      // 首页分页只加载了前几条，这条是深页里的笔记：库里有、内存没有。
      const deepNoteId = 'deep-page-note';
      final deepNote = _noteWithReminder(deepNoteId);
      await DatabaseService.upsertNote(db, deepNote);

      // 前置断言：内存里确实没有这条（模拟首页窗口外的真实状态）。
      expect(
        provider.notes.any((note) => note.id == deepNoteId),
        isFalse,
        reason: '这条笔记应只存在于数据库，不在首页已加载的列表里',
      );

      // 修复前这里会抛「笔记不存在」。
      await provider.cancelNoteReminder(deepNoteId);

      // 库里的提醒时间已清空。
      final reloaded = await DatabaseService().getNoteById(deepNoteId);
      expect(reloaded, isNotNull);
      expect(reloaded!.reminderTime, isNull);

      // 其余字段一个都没动。
      expect(reloaded.content, deepNote.content);
      expect(reloaded.tags, deepNote.tags);
      expect(reloaded.isPinned, deepNote.isPinned);
      expect(reloaded.isSynced, deepNote.isSynced);
      expect(reloaded.visibility, deepNote.visibility);
      expect(reloaded.createdAt, deepNote.createdAt);
      expect(reloaded.updatedAt, deepNote.updatedAt);
    });

    test('笔记已加载时同步更新内存状态，不用重新查库', () async {
      const loadedNoteId = 'loaded-note';
      final loadedNote = _noteWithReminder(loadedNoteId);
      await DatabaseService.upsertNote(db, loadedNote);

      // 用首屏快照把这条放进内存，模拟「首页已加载」。
      final loadedProvider = AppProvider(initialFeed: <Note>[loadedNote]);
      addTearDown(loadedProvider.dispose);

      expect(
        loadedProvider.notes.any((note) => note.id == loadedNoteId),
        isTrue,
      );

      await loadedProvider.cancelNoteReminder(loadedNoteId);

      // 内存里那份的提醒时间被就地清空。
      final inMemory = loadedProvider.notes.firstWhere(
        (note) => note.id == loadedNoteId,
      );
      expect(inMemory.reminderTime, isNull);
      // 正文没被回库读出的旧版本覆盖。
      expect(inMemory.content, loadedNote.content);

      // 库里也清空了。
      final reloaded = await DatabaseService().getNoteById(loadedNoteId);
      expect(reloaded!.reminderTime, isNull);
    });

    test('库里也没有的 ID 仍然抛「笔记不存在」', () async {
      await expectLater(
        provider.cancelNoteReminder('never-existed'),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('笔记不存在'),
          ),
        ),
      );
    });

    test('同一笔记重复清理是空操作，正文与修订号都不动', () async {
      const deepNoteId = 'deep-page-note-twice';
      final deepNote = _noteWithReminder(deepNoteId);
      await DatabaseService.upsertNote(db, deepNote);

      await provider.cancelNoteReminder(deepNoteId);
      final revisionAfterFirst = DatabaseService.notesRevision;
      final firstPass = await DatabaseService().getNoteById(deepNoteId);
      expect(firstPass!.reminderTime, isNull);

      // 提醒已清空后再来一次（重复点击、旧闹钟补发）：不该再写整行。
      await provider.cancelNoteReminder(deepNoteId);

      expect(DatabaseService.notesRevision, revisionAfterFirst);
      final secondPass = await DatabaseService().getNoteById(deepNoteId);
      expect(secondPass!.reminderTime, isNull);
      expect(secondPass.content, deepNote.content);
      expect(secondPass.tags, deepNote.tags);
      expect(secondPass.updatedAt, deepNote.updatedAt);
    });

    // 这是「整行 updateNote」最危险的地方：首页缓存里的那份是旧的，
    // 用户在别处（另一台设备同步、编辑页刚保存、引用更新）已经把库里的正文
    // 和 updatedAt 改新了。取消提醒若整行覆盖，就把新正文写回旧值——
    // 用户会看到刚写的字消失，同步也会把旧版本推上去。
    test('首页缓存是旧版时，清理提醒不会把库里的新正文与 updatedAt 覆盖回旧值', () async {
      const staleNoteId = 'stale-cache-note';

      // ① 先按「旧版」入库：这是首页缓存当初读到的样子。
      final cachedNote = _noteWithReminder(staleNoteId);
      await DatabaseService.upsertNote(db, cachedNote);

      // ② 库里的这份被别处更新成了新版：正文、标题、updatedAt 都变了，
      //    提醒时间还在（提醒还没被点掉）。
      const newContent = '新版正文：用户刚刚补完的那段话 $staleNoteId';
      final newUpdatedAt = cachedNote.updatedAt.add(const Duration(days: 3));
      await db.update(
        'notes',
        <String, Object?>{
          'content': newContent,
          'updatedAt': newUpdatedAt.toIso8601String(),
          'displayTime': newUpdatedAt.toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: <Object?>[staleNoteId],
      );

      // ③ 内存里放的仍是旧版（首页缓存没刷新）。
      final staleProvider = AppProvider(initialFeed: <Note>[cachedNote]);
      addTearDown(staleProvider.dispose);
      expect(
        staleProvider.notes.firstWhere((n) => n.id == staleNoteId).content,
        cachedNote.content,
        reason: '前置条件：内存里必须是旧正文',
      );

      await staleProvider.cancelNoteReminder(staleNoteId);

      // ④ 库里必须保留新版正文与新 updatedAt，只少了提醒时间。
      final reloaded = await DatabaseService().getNoteById(staleNoteId);
      expect(reloaded, isNotNull);
      expect(reloaded!.reminderTime, isNull, reason: '提醒时间应被清掉');
      expect(reloaded.content, newContent, reason: '库里新正文不能被旧缓存覆盖');
      expect(reloaded.updatedAt, newUpdatedAt, reason: '库里的 updatedAt 不能回退');

      // ⑤ 内存里那份的提醒状态同步清掉（界面上的提醒标记立刻消失），
      //    但它本来就没有新正文，这里不要求它凭空长出新内容。
      final inMemory = staleProvider.notes.firstWhere(
        (n) => n.id == staleNoteId,
      );
      expect(inMemory.reminderTime, isNull);
    });

    // 反方向的不一致：首页缓存里这条「看起来没提醒」，但库里其实还有。
    // 以前 `cancelNoteReminder` 用内存里的 `reminderTime != null` 当闸门，
    // 缓存为空就整个跳过，库里的提醒留着、闹钟也不会取消——用户点了通知，
    // 下次还会被同一条提醒叫起来。
    test('首页缓存里没有提醒时，库里还在的提醒也要清掉', () async {
      const driftNoteId = 'cache-without-reminder';

      // ① 库里这条带着提醒。
      final dbNote = _noteWithReminder(driftNoteId);
      await DatabaseService.upsertNote(db, dbNote);

      // ② 内存里的快照是旧的：`reminderTime` 为空（比如这条笔记是本次会话
      //    早些时候加载的，提醒是之后在别的设备 / 别的页面设的）。
      final staleSnapshot = Note(
        id: dbNote.id,
        content: dbNote.content,
        createdAt: dbNote.createdAt,
        updatedAt: dbNote.updatedAt,
        tags: dbNote.tags,
        isPinned: dbNote.isPinned,
        isSynced: dbNote.isSynced,
        visibility: dbNote.visibility,
      );
      expect(staleSnapshot.reminderTime, isNull);

      final driftProvider = AppProvider(initialFeed: <Note>[staleSnapshot]);
      addTearDown(driftProvider.dispose);
      expect(
        driftProvider.notes.firstWhere((n) => n.id == driftNoteId).reminderTime,
        isNull,
        reason: '前置条件：内存里这条必须没有提醒',
      );

      await driftProvider.cancelNoteReminder(driftNoteId);

      // ③ 库里的提醒被清掉了——这是这条用例的核心断言。
      final reloaded = await DatabaseService().getNoteById(driftNoteId);
      expect(reloaded, isNotNull);
      expect(reloaded!.reminderTime, isNull, reason: '库里残留的提醒必须被清掉');
      // 正文等字段依然不动。
      expect(reloaded.content, dbNote.content);
      expect(reloaded.updatedAt, dbNote.updatedAt);
    });

    test('数据库已经没有提醒时，重复取消不写入也不推进修订号', () async {
      const idempotentNoteId = 'idempotent-cancel';

      final dbNote = _noteWithReminder(idempotentNoteId);
      await DatabaseService.upsertNote(db, dbNote);

      await provider.cancelNoteReminder(idempotentNoteId);
      final revisionAfterFirst = DatabaseService.notesRevision;
      final firstPass = await DatabaseService().getNoteById(idempotentNoteId);
      expect(firstPass!.reminderTime, isNull);

      // 再点一次（重复通知、旧闹钟补发）：库里没有提醒可清，必须完全空操作。
      await provider.cancelNoteReminder(idempotentNoteId);

      expect(
        DatabaseService.notesRevision,
        revisionAfterFirst,
        reason: '没有提醒可清时不该推进笔记修订号',
      );
      final secondPass = await DatabaseService().getNoteById(idempotentNoteId);
      expect(secondPass!.reminderTime, isNull);
      expect(secondPass.content, dbNote.content);
      expect(secondPass.updatedAt, dbNote.updatedAt);
    });
  });
}
