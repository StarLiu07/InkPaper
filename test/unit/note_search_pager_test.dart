// OPT-05 搜索分页：分页器自身的取数/过滤/游标行为。
//
// 这一层只认「数据库按 (createdAt, id) 稳定顺序给一段行、业务决定留不留」，
// 所以用假取数函数就能覆盖整批被过滤、末端到底、翻页中途删行这些真实库不好
// 构造的边界。假取数函数按 SQL 的语义实现：只返回严格排在游标之后的行。

import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/services/note_search_pager.dart';

/// 固定宽度的 createdAt，保证字符串比较与 SQLite 的文本排序一致。
String _stamp(int index) =>
    '2026-11-01T10:00:00.${(999 - index).toString().padLeft(3, '0')}';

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

/// 行是否严格排在游标之后（与 `createdAt DESC, id DESC` 同一套比较）。
bool _isAfterCursor(
  Map<String, dynamic> row,
  String? afterCreatedAt,
  String? afterId,
) {
  if (afterCreatedAt == null || afterId == null) {
    return true;
  }
  final rowCreatedAt = row['createdAt']! as String;
  final rowId = row['id']! as String;
  if (rowCreatedAt != afterCreatedAt) {
    return rowCreatedAt.compareTo(afterCreatedAt) < 0;
  }
  return rowId.compareTo(afterId) < 0;
}

/// 假数据库：按 `(createdAt, id)` 游标切片。调用方传进来的行必须已排好序。
List<Map<String, dynamic>> _slice(
  List<Map<String, dynamic>> rows,
  int limit,
  String? afterCreatedAt,
  String? afterId,
) =>
    rows
        .where((row) => _isAfterCursor(row, afterCreatedAt, afterId))
        .take(limit)
        .toList();

List<String> _ids(List<Note> notes) => notes.map((note) => note.id).toList();

Future<List<NoteSearchPage>> _drain(
  List<Map<String, dynamic>> rows, {
  required int limit,
  bool Function(Note note)? isVisible,
}) async {
  final pages = <NoteSearchPage>[];
  var page = await collectNoteSearchPage(
    fetchRows: (want, afterCreatedAt, afterId) async =>
        _slice(rows, want, afterCreatedAt, afterId),
    isVisible: isVisible ?? (_) => true,
    limit: limit,
  );
  pages.add(page);
  // guard：游标不停前进才会有这么多页，卡住就直接失败而不是挂住测试
  while (page.hasMore && pages.length < 100) {
    page = await collectNoteSearchPage(
      fetchRows: (want, afterCreatedAt, afterId) async =>
          _slice(rows, want, afterCreatedAt, afterId),
      isVisible: isVisible ?? (_) => true,
      limit: limit,
      afterCreatedAt: page.nextCreatedAt,
      afterId: page.nextId,
    );
    pages.add(page);
  }
  return pages;
}

void main() {
  group('collectNoteSearchPage', () {
    test('零命中直接返回空页，不宣称还有下一页', () async {
      var fetches = 0;
      final page = await collectNoteSearchPage(
        fetchRows: (limit, afterCreatedAt, afterId) async {
          fetches++;
          return <Map<String, dynamic>>[];
        },
        isVisible: (_) => true,
        limit: 50,
      );

      expect(fetches, 1);
      expect(page.notes, isEmpty);
      expect(page.hasMore, isFalse);
      expect(page.hasCursor, isFalse);
    });

    test('非法 limit 不发起取数', () async {
      var fetches = 0;
      final page = await collectNoteSearchPage(
        fetchRows: (limit, afterCreatedAt, afterId) async {
          fetches++;
          return <Map<String, dynamic>>[_row('x')];
        },
        isVisible: (_) => true,
        limit: 0,
      );

      expect(fetches, 0);
      expect(page.notes, isEmpty);
      expect(page.hasMore, isFalse);
    });

    test('命中数少于一批时一次取完并收尾', () async {
      final rows = <Map<String, dynamic>>[_row('only')];
      final page = await collectNoteSearchPage(
        fetchRows: (limit, afterCreatedAt, afterId) async =>
            _slice(rows, limit, afterCreatedAt, afterId),
        isVisible: (_) => true,
        limit: 50,
      );

      expect(_ids(page.notes), <String>['only']);
      expect(page.hasMore, isFalse);
      expect(page.nextCreatedAt, '2026-11-01T10:00:00.000');
      expect(page.nextId, 'only');
    });

    test('常见词按批续页，恰好满批时仍然宣称还有下一页', () async {
      final rows = List.generate(
        120,
        (index) => _row('n$index', createdAt: _stamp(index)),
      );
      final cursors = <String?>[];

      Future<List<Map<String, dynamic>>> fetchRows(
        int limit,
        String? afterCreatedAt,
        String? afterId,
      ) async {
        cursors.add(afterId);
        return _slice(rows, limit, afterCreatedAt, afterId);
      }

      final first = await collectNoteSearchPage(
        fetchRows: fetchRows,
        isVisible: (_) => true,
        limit: 50,
      );
      expect(first.notes, hasLength(50));
      expect(first.hasMore, isTrue);
      expect(first.nextId, 'n49');

      final second = await collectNoteSearchPage(
        fetchRows: fetchRows,
        isVisible: (_) => true,
        limit: 50,
        afterCreatedAt: first.nextCreatedAt,
        afterId: first.nextId,
      );
      expect(second.notes, hasLength(50));
      expect(second.hasMore, isTrue);
      expect(second.nextId, 'n99');

      final third = await collectNoteSearchPage(
        fetchRows: fetchRows,
        isVisible: (_) => true,
        limit: 50,
        afterCreatedAt: second.nextCreatedAt,
        afterId: second.nextId,
      );
      expect(third.notes, hasLength(20));
      expect(third.hasMore, isFalse);
      expect(third.nextId, 'n119');
      // 第一次取数不带游标，之后都接着上一页最后一条已消费的行
      expect(cursors, <String?>[null, 'n49', 'n99']);
    });

    test('翻页中途删掉首批里的一条，后面的结果不会被跳过', () async {
      // OFFSET 分页的漏项复现：删掉首批第 11 条后，OFFSET 50 会从原来的第 52 条
      // 开始读，把第 51 条漏掉。游标续页从「最后一条已消费的行」之后读，行号
      // 前移不影响它。
      final rows = List.generate(
        120,
        (index) => _row('n$index', createdAt: _stamp(index)),
      );

      final first = await collectNoteSearchPage(
        fetchRows: (limit, afterCreatedAt, afterId) async =>
            _slice(rows, limit, afterCreatedAt, afterId),
        isVisible: (_) => true,
        limit: 50,
      );
      expect(first.notes, hasLength(50));
      expect(first.nextId, 'n49');

      final deletedId = first.notes[10].id;
      rows.removeWhere((row) => row['id'] == deletedId);

      final second = await collectNoteSearchPage(
        fetchRows: (limit, afterCreatedAt, afterId) async =>
            _slice(rows, limit, afterCreatedAt, afterId),
        isVisible: (_) => true,
        limit: 50,
        afterCreatedAt: first.nextCreatedAt,
        afterId: first.nextId,
      );

      // 第二批第一条必须是原序列里紧接 n49 的那条，不能因为删了一条就跳过 n50
      expect(second.notes.first.id, 'n50');

      final rest = await collectNoteSearchPage(
        fetchRows: (limit, afterCreatedAt, afterId) async =>
            _slice(rows, limit, afterCreatedAt, afterId),
        isVisible: (_) => true,
        limit: 50,
        afterCreatedAt: second.nextCreatedAt,
        afterId: second.nextId,
      );
      // 首页会把删掉的那条从已加载结果里移除，这里同样把它剔掉再核对集合
      final collected = <String>[
        ..._ids(first.notes),
        ..._ids(second.notes),
        ..._ids(rest.notes),
      ]..removeWhere((id) => id == deletedId);
      expect(collected, hasLength(119));
      expect(collected.toSet(), hasLength(119));
      expect(collected.contains(deletedId), isFalse);
      expect(rest.hasMore, isFalse);
    });

    test('整批被过滤时继续向后取，直到凑满一批或查完', () async {
      // 三组行按 createdAt 倒序排好（同一组里的下标越大越旧），与 SQL 的
      // `createdAt DESC, id DESC` 一致
      final rows = <Map<String, dynamic>>[
        for (var index = 0; index < 3; index++)
          _row('hidden$index', createdAt: '2026-11-02T10:0${2 - index}:00.000'),
        for (var index = 0; index < 2; index++)
          _row(
            'visible$index',
            createdAt: '2026-11-01T10:0${1 - index}:00.000',
          ),
        for (var index = 0; index < 4; index++)
          _row(
            'hidden_tail$index',
            createdAt: '2026-10-30T10:0${3 - index}:00.000',
          ),
      ];
      final cursors = <String?>[];

      final page = await collectNoteSearchPage(
        fetchRows: (limit, afterCreatedAt, afterId) async {
          cursors.add(afterId);
          return _slice(rows, limit, afterCreatedAt, afterId);
        },
        isVisible: (note) => note.id.startsWith('visible'),
        limit: 3,
      );

      expect(_ids(page.notes), <String>['visible0', 'visible1']);
      // 被过滤的行同样推进游标：批次依次跨过 hidden0-2、visible0-1、hidden_tail0-3
      expect(cursors, <String?>[
        null,
        'hidden2',
        'hidden_tail0',
        'hidden_tail3',
      ]);
      expect(page.hasMore, isFalse);
      expect(page.nextId, 'hidden_tail3');
    });

    test('并列创建时间跨页时按 id 兜底，不重不漏', () async {
      final rows = List.generate(10, (index) => _row('t${9 - index}'));

      final pages = await _drain(rows, limit: 3);
      final collected = <String>[
        for (final page in pages) ..._ids(page.notes),
      ];

      expect(collected, <String>[
        't9',
        't8',
        't7',
        't6',
        't5',
        't4',
        't3',
        't2',
        't1',
        't0',
      ]);
      expect(pages.last.hasMore, isFalse);
    });

    test('待删除的笔记直接跳过，不构造 Note', () async {
      final rows = <Map<String, dynamic>>[
        _row('gone'),
        _row('kept', createdAt: '2026-10-31T10:00:00.000'),
      ];
      final page = await collectNoteSearchPage(
        fetchRows: (limit, afterCreatedAt, afterId) async =>
            _slice(rows, limit, afterCreatedAt, afterId),
        isVisible: (_) => true,
        limit: 5,
        pendingDeletedIds: <String>{'gone'},
      );

      expect(_ids(page.notes), <String>['kept']);
      expect(page.hasMore, isFalse);
      expect(page.nextId, 'kept');
    });

    test('内存里的较新状态优先于库里的那一行', () async {
      final edited = Note(
        id: 'edited',
        content: '刚改过的正文',
        createdAt: DateTime(2026, 11, 1, 10),
        updatedAt: DateTime(2026, 11, 2, 9),
      );
      final rows = <Map<String, dynamic>>[_row('edited', content: '库里的旧正文')];

      final page = await collectNoteSearchPage(
        fetchRows: (limit, afterCreatedAt, afterId) async =>
            _slice(rows, limit, afterCreatedAt, afterId),
        isVisible: (_) => true,
        limit: 5,
        inMemoryById: <String, Note>{'edited': edited},
      );

      expect(page.notes, hasLength(1));
      expect(page.notes.single.content, '刚改过的正文');
      expect(page.notes.single.updatedAt, DateTime(2026, 11, 2, 9));
    });

    test('空页不会让游标倒退回起点', () async {
      final rows = <Map<String, dynamic>>[_row('head')];
      final page = await collectNoteSearchPage(
        fetchRows: (limit, afterCreatedAt, afterId) async =>
            _slice(rows, limit, afterCreatedAt, afterId),
        isVisible: (_) => true,
        limit: 3,
        afterCreatedAt: '2026-11-01T10:00:00.000',
        afterId: 'head',
      );

      expect(page.notes, isEmpty);
      expect(page.hasCursor, isFalse);
      expect(page.hasMore, isFalse);
    });

    test('末尾短批只消费了一部分时仍可续页，剩下的行留给下一页', () async {
      // 真实库按 createdAt DESC, id DESC 给的顺序是 e, d, c, b, a，其中 e 被
      // 可见性过滤掉。页长 3：首批跨两批才凑满（e,d,c 过滤掉 e；b,a 里取 b），
      // 此时 b,a 这一批只消费了 b，a 必须留给下一页，不能因为短批就判到底。
      final rows = <Map<String, dynamic>>[
        _row('e', createdAt: _stamp(0)),
        _row('d', createdAt: _stamp(1)),
        _row('c', createdAt: _stamp(2)),
        _row('b', createdAt: _stamp(3)),
        _row('a', createdAt: _stamp(4)),
      ];

      final first = await collectNoteSearchPage(
        fetchRows: (limit, afterCreatedAt, afterId) async =>
            _slice(rows, limit, afterCreatedAt, afterId),
        isVisible: (note) => note.id != 'e',
        limit: 3,
      );

      expect(_ids(first.notes), <String>['d', 'c', 'b']);
      expect(first.hasMore, isTrue);
      expect(first.nextId, 'b');

      final second = await collectNoteSearchPage(
        fetchRows: (limit, afterCreatedAt, afterId) async =>
            _slice(rows, limit, afterCreatedAt, afterId),
        isVisible: (note) => note.id != 'e',
        limit: 3,
        afterCreatedAt: first.nextCreatedAt,
        afterId: first.nextId,
      );

      expect(_ids(second.notes), <String>['a']);
      expect(second.hasMore, isFalse);
    });
  });
}
