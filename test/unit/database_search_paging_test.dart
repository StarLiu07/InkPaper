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

/// 分页把所有结果取完（`limit` 条一页），返回按页拼接后的顺序。
Future<List<String>> _drainAllIds(
  DatabaseService service,
  String query, {
  int limit = 3,
}) async {
  final ids = <String>[];
  var offset = 0;
  var guard = 0;
  while (true) {
    final page = await collectNoteSearchPage(
      fetchRows: (want, from) =>
          service.searchNoteRows(query, limit: want, offset: from),
      isVisible: (_) => true,
      limit: limit,
      offset: offset,
    );
    ids.addAll(page.notes.map((note) => note.id));
    if (!page.hasMore) {
      break;
    }
    // 游标没前进说明分页收尾判断有问题，先炸出来而不是死循环
    expect(page.nextOffset, greaterThan(offset));
    offset = page.nextOffset;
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

  group('searchNoteRows', () {
    test('空查询、非法分页参数与越界偏移都返回空', () async {
      await _insert(db, 'a', content: '今天开会');

      final blank = await service.searchNoteRows('   ', limit: 10);
      final zeroLimit = await service.searchNoteRows('开会', limit: 0);
      final negativeOffset = await service.searchNoteRows(
        '开会',
        limit: 10,
        offset: -1,
      );
      final beyondEnd = await service.searchNoteRows(
        '开会',
        limit: 10,
        offset: 99,
      );
      final hit = await service.searchNoteRows('开会', limit: 10);

      expect(blank, isEmpty);
      expect(zeroLimit, isEmpty);
      expect(negativeOffset, isEmpty);
      expect(beyondEnd, isEmpty);
      expect(hit, hasLength(1));
    });

    test('已删除的笔记不会出现在结果里', () async {
      await _insert(db, 'alive', content: '待办清单');
      await _insert(db, 'gone', content: '待办清单已删', rowStatus: 'DELETED');

      final rows = await service.searchNoteRows('待办', limit: 10);
      expect(rows.map((row) => row['id']), <String>['alive']);
    });

    test('并列创建时间下按 id 兜底排序，翻页不重不漏', () async {
      for (var index = 0; index < 10; index++) {
        await _insert(db, 'tie_$index', content: '并列时间的笔记');
      }

      final firstPage = await service.searchNoteRows('并列', limit: 4);
      final secondPage = await service.searchNoteRows(
        '并列',
        limit: 4,
        offset: 4,
      );
      final firstIds = firstPage.map((row) => row['id'] as String).toList();
      final secondIds = secondPage.map((row) => row['id'] as String).toList();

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
          (await service.searchNoteRows(query, limit: 50))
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

    test('searchNotesPage 返回的 Note 字段完整', () async {
      await _insert(
        db,
        'note1',
        content: '带标签的笔记',
        tags: '工作,项目',
        createdAt: '2026-11-05T08:30:00.000',
      );

      final page = await service.searchNotesPage('带标签', limit: 10);
      expect(page, hasLength(1));
      expect(page.single.id, 'note1');
      expect(page.single.content, '带标签的笔记');
      expect(page.single.tags, <String>['工作', '项目']);
      expect(page.single.createdAt, DateTime(2026, 11, 5, 8, 30));
    });
  });
}
