// OPT-05 搜索分页：分页器自身的取数/过滤/游标行为。
//
// 这一层只认「数据库给一段行、业务决定留不留」，所以用假取数函数就能覆盖
// 整批被过滤、末端到底、重复取数这些真实库不好构造的边界。

import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/services/note_search_pager.dart';

Map<String, dynamic> _row(
  String id, {
  String content = '正文',
  String createdAt = '2026-11-01T10:00:00.000',
  String tags = '',
  String resourceList = '[]',
}) =>
    <String, dynamic>{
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
      'rowStatus': 'NORMAL',
      'resourceList': resourceList,
      'relations': '[]',
    };

void main() {
  group('collectNoteSearchPage', () {
    test('零命中直接返回空页，不宣称还有下一页', () async {
      var fetches = 0;
      final page = await collectNoteSearchPage(
        fetchRows: (limit, offset) async {
          fetches++;
          return <Map<String, dynamic>>[];
        },
        isVisible: (_) => true,
        limit: 50,
      );

      expect(fetches, 1);
      expect(page.notes, isEmpty);
      expect(page.hasMore, isFalse);
      expect(page.nextOffset, 0);
    });

    test('非法 limit/offset 不发起取数', () async {
      var fetches = 0;
      Future<List<Map<String, dynamic>>> fetchRows(
        int limit,
        int offset,
      ) async {
        fetches++;
        return <Map<String, dynamic>>[_row('x')];
      }

      final zeroLimit = await collectNoteSearchPage(
        fetchRows: fetchRows,
        isVisible: (_) => true,
        limit: 0,
      );
      final negativeOffset = await collectNoteSearchPage(
        fetchRows: fetchRows,
        isVisible: (_) => true,
        limit: 10,
        offset: -1,
      );

      expect(fetches, 0);
      expect(zeroLimit.notes, isEmpty);
      expect(zeroLimit.hasMore, isFalse);
      expect(negativeOffset.notes, isEmpty);
      expect(negativeOffset.hasMore, isFalse);
    });

    test('命中数少于一批时一次取完并收尾', () async {
      final page = await collectNoteSearchPage(
        fetchRows: (limit, offset) async => offset > 0
            ? <Map<String, dynamic>>[]
            : <Map<String, dynamic>>[_row('only')],
        isVisible: (_) => true,
        limit: 50,
      );

      expect(page.notes.map((note) => note.id), <String>['only']);
      expect(page.hasMore, isFalse);
      expect(page.nextOffset, 1);
    });

    test('常见词按批续页，恰好满批时仍然宣称还有下一页', () async {
      final rows = List.generate(120, (index) => _row('n$index'));
      final offsets = <int>[];

      Future<List<Map<String, dynamic>>> fetchRows(
        int limit,
        int offset,
      ) async {
        offsets.add(offset);
        return rows.skip(offset).take(limit).toList();
      }

      final first = await collectNoteSearchPage(
        fetchRows: fetchRows,
        isVisible: (_) => true,
        limit: 50,
      );
      expect(first.notes, hasLength(50));
      expect(first.hasMore, isTrue);
      expect(first.nextOffset, 50);

      final second = await collectNoteSearchPage(
        fetchRows: fetchRows,
        isVisible: (_) => true,
        limit: 50,
        offset: first.nextOffset,
      );
      expect(second.notes, hasLength(50));
      expect(second.hasMore, isTrue);
      expect(second.nextOffset, 100);

      final third = await collectNoteSearchPage(
        fetchRows: fetchRows,
        isVisible: (_) => true,
        limit: 50,
        offset: second.nextOffset,
      );
      expect(third.notes, hasLength(20));
      expect(third.hasMore, isFalse);
      expect(third.nextOffset, 120);
      expect(offsets, <int>[0, 50, 100]);
    });

    test('整批被过滤时继续向后取，直到凑满一批或查完', () async {
      final rows = <Map<String, dynamic>>[
        ...List.generate(3, (index) => _row('hidden$index')),
        ...List.generate(2, (index) => _row('visible$index')),
        ...List.generate(4, (index) => _row('hidden_tail$index')),
      ];
      final offsets = <int>[];

      final page = await collectNoteSearchPage(
        fetchRows: (limit, offset) async {
          offsets.add(offset);
          return rows.skip(offset).take(limit).toList();
        },
        isVisible: (note) => note.id.startsWith('visible'),
        limit: 3,
      );

      expect(page.notes.map((note) => note.id), <String>[
        'visible0',
        'visible1',
      ]);
      // 第一页 3 行全被过滤，后面几页仍按整批取，直到取空才收尾。
      expect(offsets, <int>[0, 3, 6, 9]);
      expect(page.hasMore, isFalse);
      expect(page.nextOffset, 9);
    });

    test('待删除的笔记直接跳过，不构造 Note', () async {
      final page = await collectNoteSearchPage(
        fetchRows: (limit, offset) async => offset > 0
            ? <Map<String, dynamic>>[]
            : <Map<String, dynamic>>[_row('gone'), _row('kept')],
        isVisible: (_) => true,
        limit: 5,
        pendingDeletedIds: <String>{'gone'},
      );

      expect(page.notes.map((note) => note.id), <String>['kept']);
      expect(page.hasMore, isFalse);
      expect(page.nextOffset, 2);
    });

    test('内存里的较新状态优先于库里的那一行', () async {
      final edited = Note(
        id: 'edited',
        content: '刚改过的正文',
        createdAt: DateTime(2026, 11, 1, 10),
        updatedAt: DateTime(2026, 11, 2, 9),
      );

      final page = await collectNoteSearchPage(
        fetchRows: (limit, offset) async => offset > 0
            ? <Map<String, dynamic>>[]
            : <Map<String, dynamic>>[_row('edited', content: '库里的旧正文')],
        isVisible: (_) => true,
        limit: 5,
        inMemoryById: <String, Note>{'edited': edited},
      );

      expect(page.notes, hasLength(1));
      expect(page.notes.single.content, '刚改过的正文');
      expect(page.notes.single.updatedAt, DateTime(2026, 11, 2, 9));
    });

    test('空页不会让游标倒退', () async {
      final page = await collectNoteSearchPage(
        fetchRows: (limit, offset) async => offset >= 100
            ? <Map<String, dynamic>>[]
            : <Map<String, dynamic>>[_row('n$offset')],
        isVisible: (_) => true,
        limit: 3,
        offset: 100,
      );

      expect(page.notes, isEmpty);
      expect(page.nextOffset, 100);
      expect(page.hasMore, isFalse);
    });
  });
}
