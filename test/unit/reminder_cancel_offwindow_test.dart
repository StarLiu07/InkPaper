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

import 'package:flutter_test/flutter_test.dart';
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
  });
}
