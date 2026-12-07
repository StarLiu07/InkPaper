// ============================================================
// 原则笔记的永久演进史
//
// 普通笔记的快照按「最多 20 份 / 30 天」裁剪，原则笔记不应该被裁：原则的
// 演进史本身就是资产（半年后要能回看这条原则是怎么收紧边界的）。
// 这里全部走真实 SQLite（内存库），靠 `permanent` 开关对照两种口径。
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/app_config_model.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/note_edit_history_screen.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/note_edit_history_service.dart';
import 'package:provider/provider.dart';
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

Future<void> _insertSnapshot(
  Database db,
  String noteId,
  String content,
  DateTime createdAt,
) async {
  await db.insert(DatabaseService.tableEditHistory, {
    'note_id': noteId,
    'content': content,
    'created_at': createdAt.toIso8601String(),
  });
}

Future<List<String>> _contents(Database db, String noteId) async {
  final rows = await db.query(
    DatabaseService.tableEditHistory,
    where: 'note_id = ?',
    whereArgs: [noteId],
    orderBy: 'created_at DESC, id DESC',
  );
  return rows.map((row) => row['content']! as String).toList();
}

/// 真实 SQLite 查询跑在真实事件循环上，`tester.pump` 的假时钟推不动它，
/// 只能靠 [WidgetTester.runAsync] 放行后再 pump 回填界面。
Future<void> _flush(WidgetTester tester) async {
  for (var round = 0; round < 5; round++) {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
}

void main() {
  late Database db;
  final service = NoteEditHistoryService.instance;

  setUp(() async {
    db = await _openTestDb();
    DatabaseService.debugOverrideDatabase(db);
  });

  tearDown(() async {
    DatabaseService.debugOverrideDatabase(null);
    await db.close();
  });

  test('permanent: true 写入 25 份 + 90/60 天前的快照都不被清理', () async {
    await _insertSnapshot(
      db,
      'p1',
      'old-90',
      DateTime.now().subtract(const Duration(days: 90)),
    );
    await _insertSnapshot(
      db,
      'p1',
      'old-60',
      DateTime.now().subtract(const Duration(days: 60)),
    );

    for (var index = 0; index < 25; index++) {
      await service.addSnapshot(
        noteId: 'p1',
        content: 'v$index',
        permanent: true,
      );
    }

    final stored = await _contents(db, 'p1');
    expect(stored, hasLength(27));
    expect(stored, containsAll(['old-90', 'old-60', 'v0', 'v24']));

    final snapshots = await service.listSnapshots('p1', permanent: true);
    expect(snapshots, hasLength(27));
    expect(snapshots.first.content, 'v24');
    expect(
      snapshots.map((entry) => entry.content),
      containsAll(['old-90', 'old-60', 'v0', 'v24']),
    );
  });

  test('permanent: false 写入 25 份仍按 20 份上限裁剪', () async {
    for (var index = 0; index < 25; index++) {
      await service.addSnapshot(noteId: 'n1', content: 'v$index');
    }

    final stored = await _contents(db, 'n1');
    expect(stored, hasLength(NoteEditHistoryService.maxPerNote));
    expect(stored, containsAll(['v24', 'v5']));
    expect(stored, isNot(contains('v4')));

    final snapshots = await service.listSnapshots('n1');
    expect(snapshots, hasLength(NoteEditHistoryService.maxPerNote));
  });

  test('permanent: false 超过 30 天的快照既被裁剪也被读取时过滤', () async {
    await _insertSnapshot(
      db,
      'n2',
      'expired',
      DateTime.now().subtract(const Duration(days: 45)),
    );
    await service.addSnapshot(noteId: 'n2', content: 'fresh');

    final stored = await _contents(db, 'n2');
    expect(stored, isNot(contains('expired')));
    expect(stored, contains('fresh'));

    await _insertSnapshot(
      db,
      'n3',
      'expired',
      DateTime.now().subtract(const Duration(days: 45)),
    );
    await _insertSnapshot(
      db,
      'n3',
      'fresh',
      DateTime.now().subtract(const Duration(days: 1)),
    );

    final recent = await service.listSnapshots('n3');
    expect(recent.map((entry) => entry.content), ['fresh']);

    final all = await service.listSnapshots('n3', permanent: true);
    expect(
      all.map((entry) => entry.content),
      containsAll(['fresh', 'expired']),
    );
  });

  test('相同内容的最新快照仍然跳过，permanent 不影响去重', () async {
    await service.addSnapshot(noteId: 'p2', content: '同一份', permanent: true);
    await service.addSnapshot(noteId: 'p2', content: '同一份', permanent: true);

    final stored = await _contents(db, 'p2');
    expect(stored, ['同一份']);
  });

  testWidgets('Provider 未命中时回退数据库，原则笔记按永久演进史展示横幅', (
    tester,
  ) async {
    const noteId = 'p-db';
    final note = Note(
      id: noteId,
      content: '## 先写下来再判断\n\n信息不完整时先记下来。\n\n#原则/工作',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

    await tester.runAsync(() async {
      await db.insert('notes', note.toMap());
      await _insertSnapshot(
        db,
        noteId,
        '半年前的原则：先记下来。',
        DateTime.now().subtract(const Duration(days: 90)),
      );
    });

    final provider = AppProvider(initialConfig: AppConfig());
    addTearDown(provider.dispose);
    expect(provider.getNoteById(noteId), isNull);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: provider,
        child: const MaterialApp(
          home: NoteEditHistoryScreen(noteId: noteId),
        ),
      ),
    );
    await _flush(tester);

    // 横幅 = 走 DB 回退后认出这是原则笔记，并按 permanent: true 读取。
    expect(
      find.text('原则演进史永久保留，不受 20 份 / 30 天清理限制'),
      findsOneWidget,
    );
    // 90 天前的快照只有 permanent 才不会被 30 天保留期过滤掉。
    expect(find.text('半年前的原则：先记下来。'), findsOneWidget);
    expect(find.text('暂无历史版本'), findsNothing);
  });
}
