import 'package:flutter/foundation.dart';
import 'package:inkpaper/models/note_model.dart';

/// 搜索结果的一页（`OPT-05`）。
///
/// 首页搜索改为「先拿首批、再按需续页」：一次只构造一页的 [Note]，避免上万条
/// 命中时把整库都从 map 转成对象（单条 3 次 `DateTime.parse`，实测 20k 库
/// 一万条命中要 600ms 以上）。
@immutable
class NoteSearchPage {
  const NoteSearchPage({
    required this.notes,
    required this.hasMore,
    required this.nextOffset,
  });

  /// 本页最终可见的笔记（已经按调用方的可见性规则过滤过）。
  final List<Note> notes;

  /// 数据库是否还有没读到的行。
  ///
  /// 判定只认最后一次查询的结果：刚好凑满一页时这里是 true，等下一段读回来
  /// 是空（或不足一页）才翻成 false，所以「到底了」永远由数据库说了算。
  final bool hasMore;

  /// 下一次从数据库的第几行继续读。
  ///
  /// 计数包含被过滤掉的行，续页才能接着原来的扫描位置往下走，不会回头重复读。
  final int nextOffset;

  static const NoteSearchPage empty = NoteSearchPage(
    notes: <Note>[],
    hasMore: false,
    nextOffset: 0,
  );
}

/// 从数据库按顺序收一段搜索结果（`OPT-05`）。
///
/// 数据库只负责「按稳定顺序给一段行」，「哪些行算命中、要不要继续凑」是业务
/// 过滤，放在这里可以用假的取数函数直接覆盖「整批被过滤」「末端到底」这些分支，
/// 不必摆一个大库来触发。
///
/// - [fetchRows] 必须按调用方给的 `limit`/`offset` 返回一段行，且不构造 [Note]；
/// - [isVisible] 与首页原来的过滤口径一致（可见性 + 有正文或有附件）；
/// - [inMemoryById] 是首页缓存里按 id 建好的索引，用来保留「内存里更新过的
///   同一条笔记优先生效」这个既有行为；传 null 表示内存里没有可替代的版本。
///
/// 单页可见结果不足 [limit] 时会继续向数据库要下一段，直到凑满或数据库给不出
/// 更多行——被过滤掉的记录不会让后面的可见结果被跳过。
Future<NoteSearchPage> collectNoteSearchPage({
  required Future<List<Map<String, dynamic>>> Function(int limit, int offset)
      fetchRows,
  required bool Function(Note note) isVisible,
  required int limit,
  int offset = 0,
  Set<String> pendingDeletedIds = const <String>{},
  Map<String, Note>? inMemoryById,
}) async {
  if (limit <= 0 || offset < 0) {
    return NoteSearchPage.empty;
  }

  final visible = <Note>[];
  var cursor = offset;
  var drained = false;

  while (visible.length < limit) {
    // 每次都按整批要：被过滤的行多时，按缺口逐行要会把一次扫描拆成一串
    // 往返查询（一行一次），比多读几行贵得多。
    final rows = await fetchRows(limit, cursor);
    if (rows.isEmpty) {
      drained = true;
      break;
    }

    for (final row in rows) {
      // 每看过一行游标就前进一步：续页必须接着原来的扫描位置往下走。
      // 提前凑满时这一批里没看的行不算消费，下一次会重新读到。
      cursor++;
      final id = row['id'];
      // 点了删除、还在撤销窗口里的行不必构造 Note，按 id 就能判掉
      if (id is String && pendingDeletedIds.contains(id)) {
        continue;
      }
      final note = Note.fromMap(row);
      final current = inMemoryById?[note.id] ?? note;
      if (isVisible(current)) {
        visible.add(current);
        if (visible.length == limit) {
          break;
        }
      }
    }

    // 这一段没取满，说明数据库后面已经没有了；提前凑满一页时这里不成立，
    // 「还有没有下一页」留给下一次查询去确认。
    if (rows.length < limit) {
      drained = true;
      break;
    }
  }

  return NoteSearchPage(notes: visible, hasMore: !drained, nextOffset: cursor);
}
