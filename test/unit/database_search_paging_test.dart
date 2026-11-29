// OPT-05 搜索分页：真实库上的取数、翻页稳定性与匹配语义。
//
// 用生产建表逻辑在内存库里跑，比复刻 SQL 更能说明「分页查询与原来的整表搜索
// 是同一套语义」。

import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/note_search_pager.dart';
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

Future<void> _insert(
  Database db,
  String id, {
  required String content,
  String createdAt = '2026-11-01T10:00:00.000',
  String tags = '',
  String rowStatus = 'NORMAL',
}) =>
    db.insert('notes', <String, Object?>{
      'id': id,
      'content': content,
      'createdAt': createdAt,
      'updatedAt': createdAt,
      'displayTime': createdAt,
      'tags': tags,
      'creator': 'local',
      'is_synced': 1,
      'isPinned': 0,
      'visibility': 'PRIVATE',
      'rowStatus': rowStatus,
      'resourceList': '[]',
      'relations': '[]',
    });

/// 固定宽度的 createdAt：字符串比较与 SQLite 的文本排序一致。
String _stamp(int index) =>
    '2026-11-01T10:00:00.${(999 - index).toString().padLeft(3, '0')}';

Future<NoteSearchPage> _page(
  DatabaseService service,
  String query, {
  required int limit,
  NoteSearchPage? from,
}) =>
    collectNoteSearchPage(
      fetchRows: (want, afterCreatedAt, afterId) => service.searchNoteRowsAfter(
        query,
        limit: want,
        afterCreatedAt: afterCreatedAt,
        afterId: afterId,
      ),
      isVisible: (_) => true,
      limit: limit,
      afterCreatedAt: from?.nextCreatedAt,
      afterId: from?.nextId,
    );

/// 一直续页到数据库说没有更多，返回按页拼接后的 id 顺序。
Future<List<String>> _drainAllIds(
  DatabaseService service,
  String query, {
  int limit = 3,
}) async {
  final ids = <String>[];
  var page = await _page(service, query, limit: limit);
  ids.addAll(page.notes.map((note) => note.id));
  var guard = 0;
  var lastCursor = '${page.nextCreatedAt}|${page.nextId}';
  while (page.hasMore) {
    page = await _page(service, query, limit: limit, from: page);
    ids.addAll(page.notes.map((note) => note.id));
    final cursor = '${page.nextCreatedAt}|${page.nextId}';
    // 游标没前进说明续页判断有问题，炸出来而不是死循环
    expect(cursor, isNot(lastCursor));
    lastCursor = cursor;
    guard++;
    expect(guard, lessThan(100));
  }
  return ids;
}

void main() {
  late Database db;
  late DatabaseService service;

  setUp(() async {
    db = await _openTestDb();
    DatabaseService.debugOverrideDatabase(db);
    service = DatabaseService();
  });

  tearDown(() async {
    DatabaseService.debugOverrideDatabase(null);
    await db.close();
  });

  group('searchNoteRowsAfter', () {
    test('空查询、非法条数与越界游标都返回空', () async {
      await _insert(db, 'a', content: '今天开会');

      final blank = await service.searchNoteRowsAfter('   ', limit: 10);
      final zeroLimit = await service.searchNoteRowsAfter('开会', limit: 0);
      final beyondEnd = await service.searchNoteRowsAfter(
        '开会',
        limit: 10,
        afterCreatedAt: '2000-01-01T00:00:00.000',
        afterId: 'zzz',
      );
      final hit = await service.searchNoteRowsAfter('开会', limit: 10);

      expect(blank, isEmpty);
      expect(zeroLimit, isEmpty);
      expect(beyondEnd, isEmpty);
      expect(hit, hasLength(1));
    });

    test('已删除的笔记不会出现在结果里', () async {
      await _insert(db, 'alive', content: '待办清单');
      await _insert(db, 'gone', content: '待办清单已删', rowStatus: 'DELETED');

      final rows = await service.searchNoteRowsAfter('待办', limit: 10);
      expect(rows.map((row) => row['id']), <String>['alive']);
    });

    test('并列创建时间下按 id 兜底排序，翻页不重不漏', () async {
      for (var index = 0; index < 10; index++) {
        await _insert(db, 'tie_$index', content: '并列时间的笔记');
      }

      final firstPage = await _page(service, '并列', limit: 4);
      final secondPage = await _page(service, '并列', limit: 4, from: firstPage);
      final firstIds = firstPage.notes.map((note) => note.id).toList();
      final secondIds = secondPage.notes.map((note) => note.id).toList();

      // id 兜底倒序：tie_9 ... tie_0
      expect(firstIds, <String>['tie_9', 'tie_8', 'tie_7', 'tie_6']);
      expect(secondIds, <String>['tie_5', 'tie_4', 'tie_3', 'tie_2']);
      expect(firstIds.toSet().intersection(secondIds.toSet()), isEmpty);

      final drained = await _drainAllIds(service, '并列');
      expect(drained, hasLength(10));
      expect(drained.toSet(), hasLength(10));
      expect(drained.first, 'tie_9');
      expect(drained.last, 'tie_0');
    });

    test('翻页中途删掉首批里的一条，第二条页不会跳过下一条', () async {
      // 独立复现过的问题：删掉首批一条后，OFFSET 会把原第 51 条跳过去；
      // 游标续页按「最后一条已消费的行」往下走，行号前移不影响它。
      for (var index = 0; index < 120; index++) {
        await _insert(db, 'n$index', content: '常见词', createdAt: _stamp(index));
      }

      final first = await _page(service, '常见词', limit: 50);
      expect(first.notes, hasLength(50));
      expect(first.nextId, 'n49');

      await db.delete('notes', where: 'id = ?', whereArgs: ['n10']);

      final second = await _page(service, '常见词', limit: 50, from: first);
      expect(second.notes.first.id, 'n50');
      expect(second.notes, hasLength(50));

      final drained = await _drainAllIds(service, '常见词', limit: 50);
      expect(drained, hasLength(119));
      expect(drained.toSet(), hasLength(119));
      expect(drained.contains('n10'), isFalse);
      // 与整表搜索（已删掉 n10）的结果顺序完全一致
      final legacy = await service.searchNotes('常见词');
      expect(drained, legacy.map((note) => note.id).toList());
    });

    test('分页取完的顺序与不带分页的 searchNotes 完全一致', () async {
      for (var index = 0; index < 7; index++) {
        await _insert(
          db,
          'seq$index',
          content: index.isEven ? '摘要笔记 工作' : '摘要笔记 灵感',
          createdAt: '2026-11-0${index + 1}T10:00:00.000',
          tags: index.isEven ? '工作,项目' : '灵感',
        );
      }

      for (final query in <String>['摘要', '工作', '灵感', '%', '_']) {
        final legacy = await service.searchNotes(query);
        final paged = await _drainAllIds(service, query);
        expect(
          paged,
          legacy.map((note) => note.id).toList(),
          reason: '查询 "$query" 的分页结果应与整表搜索一致',
        );
      }
    });

    test('正文与标签的既有匹配语义不变', () async {
      await _insert(db, 'body', content: '今天开会讨论排期', tags: '工作,工作会议');
      await _insert(db, 'tagOnly', content: '摘要', tags: '会议记录');
      await _insert(db, 'ascii', content: 'Flutter 页面重构', tags: 'flutter');
      await _insert(db, 'percent', content: '100% 完成', tags: '项目');
      await _insert(db, 'under', content: 'a_b 命名', tags: '项目');

      Future<List<String>> idsOf(String query) async =>
          (await service.searchNoteRowsAfter(query, limit: 50))
              .map((row) => row['id'] as String)
              .toList();

      // 标签是子串匹配
      expect(await idsOf('会议'), containsAll(<String>['body', 'tagOnly']));
      // ASCII 大小写不敏感
      expect(await idsOf('flutter'), <String>['ascii']);
      expect(await idsOf('FLUTTER'), <String>['ascii']);
      // 通配符仍未被转义（历史语义，本轮不改）
      expect(await idsOf('%'), hasLength(5));
      expect(await idsOf('_'), hasLength(5));
      // 前后空格由调用方 trim
      expect(await idsOf(' 会议 '), containsAll(<String>['body', 'tagOnly']));
    });

    test('这一页的 Note 字段完整（id/正文/标签/创建时间）', () async {
      await _insert(
        db,
        'note1',
        content: '带标签的笔记',
        tags: '工作,项目',
        createdAt: '2026-11-05T08:30:00.000',
      );

      final page = await _page(service, '带标签', limit: 10);
      expect(page.notes, hasLength(1));
      expect(page.notes.single.id, 'note1');
      expect(page.notes.single.content, '带标签的笔记');
      expect(page.notes.single.tags, <String>['工作', '项目']);
      expect(page.notes.single.createdAt, DateTime(2026, 11, 5, 8, 30));
      expect(page.hasMore, isFalse);
    });
  });
}
