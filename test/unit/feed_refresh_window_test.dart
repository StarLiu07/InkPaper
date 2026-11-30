// ============================================================
// OPT-02B · 导入 / 恢复 / 同步之后刷新首页
//
// 旧行为：这些路径调 `AppProvider.loadNotesFromLocal()` —— 把整库塞进
// `notes`，同时把分页状态归零（currentPage=0、hasMoreData=true）。列表长度
// 变成全库，下一次滚动又从第 1 页（OFFSET 50）追加一遍：重复条目被 id 去重
// 兜住，页边界却和「已经加载到第几条」对不上，深页会被跳过。
//
// 这里验证改成「按当前排序重读已浏览的整页窗口」之后的行为：条数不变、
// 续页从窗口末端之后开始、库真读完了才显示没有更多。
// ============================================================

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/load_more_state.dart';
import 'package:inkpaper/models/note_media_filter.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/sort_order.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/utils/note_sorting_helper.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const int _pageSize = 50;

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

Note _sample(int index) => Note(
      id: 'f-${index.toString().padLeft(4, '0')}',
      content: '窗口刷新第 $index 条',
      createdAt: DateTime(2026).add(Duration(hours: index)),
      updatedAt: DateTime(2026).add(Duration(hours: index)),
    );

/// 给首页查询加闸门的 provider：用来复现「刷新与续页交错」的时序。
class _PausableProvider extends AppProvider {
  Completer<void>? pageGate;
  Completer<void>? windowGate;
  int? staleTotalCount;
  Future<void> Function(int call)? onFetchWindow;
  int windowCalls = 0;
  int pageCalls = 0;

  /// 非空时窗口查询直接抛这个错，用来复现「刷新失败」。
  Object? windowError;

  @override
  Future<List<Note>> fetchFeedPage(int page) async {
    pageCalls++;
    final gate = pageGate;
    if (gate != null) {
      await gate.future;
    }
    return super.fetchFeedPage(page);
  }

  @override
  Future<List<Note>> fetchFeedWindow(int pageSize) async {
    final call = windowCalls++;
    final gate = windowGate;
    if (gate != null) {
      await gate.future;
    }
    final hook = onFetchWindow;
    if (hook != null) {
      await hook(call);
    }
    final failure = windowError;
    if (failure is Error) {
      throw failure;
    }
    if (failure is Exception) {
      throw failure;
    }
    return super.fetchFeedWindow(pageSize);
  }

  @override
  Future<int> fetchFeedTotalCount() async {
    final stale = staleTotalCount;
    if (stale != null) {
      return stale;
    }
    return super.fetchFeedTotalCount();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database db;
  late _PausableProvider provider;
  late List<Note> samples;

  setUp(() async {
    db = await _openTestDb();
    DatabaseService.debugOverrideDatabase(db);
    samples = List<Note>.generate(120, _sample);
    for (final note in samples) {
      await DatabaseService.upsertNote(db, note);
    }
    provider = _PausableProvider();
  });

  tearDown(() async {
    provider.dispose();
    DatabaseService.debugOverrideDatabase(null);
    await db.close();
  });

  List<String> loadedIds() => provider.notes.map((note) => note.id).toList();

  List<String> expectedIds(List<Note> notes, SortOrder order) =>
      sortedNotesCopy(notes, order).map((note) => note.id).toList();

  Future<void> insertAll(Iterable<Note> notes) async {
    for (final note in notes) {
      await DatabaseService.upsertNote(db, note);
      samples = <Note>[...samples, note];
    }
  }

  Future<void> deleteIds(Iterable<String> ids) async {
    for (final id in ids) {
      await db.delete('notes', where: 'id = ?', whereArgs: <Object?>[id]);
    }
    final removed = ids.toSet();
    samples = samples.where((note) => !removed.contains(note.id)).toList();
  }

  test('FRW-01 加载两页后导入新笔记：窗口条数不变，续页从窗口末端接上', () async {
    await provider.loadInitialNotes();
    await provider.loadMoreNotes();
    expect(loadedIds().length, 2 * _pageSize);

    final imports = List<Note>.generate(20, (index) => _sample(1000 + index));
    await insertAll(imports);

    await provider.refreshLoadedNotesWindow();

    expect(
      loadedIds().length,
      2 * _pageSize,
      reason: '刷新只重读已浏览的窗口，不能把整库塞进列表',
    );
    expect(loadedIds().toSet().length, 2 * _pageSize, reason: '窗口里不能有重复');
    expect(provider.hasMoreData, isTrue);
    expect(
      loadedIds(),
      expectedIds(samples, SortOrder.newest).take(2 * _pageSize).toList(),
      reason: '窗口内容必须等于当前排序的前两页',
    );

    await provider.loadMoreNotes();

    expect(
      loadedIds(),
      expectedIds(samples, SortOrder.newest),
      reason: '续页必须从窗口末端往后接，既不能重复也不能跳过',
    );
    expect(provider.hasMoreData, isFalse);
  });

  test('FRW-02 刷新后继续下滑到底：结果集合与整库排序逐位一致', () async {
    await provider.loadInitialNotes();
    await provider.loadMoreNotes();
    await insertAll(List<Note>.generate(7, (index) => _sample(2000 + index)));

    await provider.refreshLoadedNotesWindow();
    while (provider.hasMoreData) {
      await provider.loadMoreNotes();
    }

    final all = expectedIds(samples, SortOrder.newest);
    expect(loadedIds(), all);
    expect(loadedIds().toSet().length, all.length, reason: '不能有重复条目');
    expect(provider.loadedNotesCount, samples.length, reason: '不能漏掉任何一条');
  });

  test('FRW-03 刷新时库变小：列表跟着缩短，并确认没有更多', () async {
    await provider.loadInitialNotes();
    await provider.loadMoreNotes();
    expect(loadedIds().length, 2 * _pageSize);

    await deleteIds(
      samples.skip(30).map((note) => note.id), // 只留最老的 30 条
    );

    await provider.refreshLoadedNotesWindow();

    expect(loadedIds().length, 30);
    expect(provider.hasMoreData, isFalse, reason: '库就读完了，不能再续页');
    expect(provider.notes.length, 30);
    expect(loadedIds(), expectedIds(samples, SortOrder.newest));

    await provider.loadMoreNotes();
    expect(loadedIds().length, 30, reason: '没有更多时续页不能再追加');
  });

  test('FRW-04 恢复后按当前排序重读窗口：oldest 下边界仍接在窗口末端', () async {
    await provider.setSortOrder(SortOrder.oldest);
    await provider.loadMoreNotes();
    expect(loadedIds().length, 2 * _pageSize);

    // 新笔记在 oldest 口径下排在最后，属于「窗口之后」的那一段
    await insertAll(List<Note>.generate(20, (index) => _sample(3000 + index)));

    await provider.refreshLoadedNotesWindow();

    expect(
      loadedIds(),
      expectedIds(samples, SortOrder.oldest).take(2 * _pageSize).toList(),
      reason: '刷新必须沿用当前排序，而不是固定回 newest',
    );

    while (provider.hasMoreData) {
      await provider.loadMoreNotes();
    }
    expect(loadedIds(), expectedIds(samples, SortOrder.oldest));
  });

  test('FRW-05 续页飞行中发起刷新：旧续页被丢弃，窗口不被叠加', () async {
    await provider.loadInitialNotes();
    expect(loadedIds().length, _pageSize);

    final more = provider.loadMoreNotes();
    final refresh = provider.refreshLoadedNotesWindow();
    await Future.wait(<Future<void>>[more, refresh]);

    expect(
      loadedIds(),
      expectedIds(samples, SortOrder.newest).take(_pageSize).toList(),
      reason: '刷新期间的那一页旧结果必须整份丢弃，不能追加到窗口后面',
    );
    expect(provider.hasMoreData, isTrue);

    await provider.loadMoreNotes();
    expect(loadedIds().length, 2 * _pageSize);
    expect(loadedIds().toSet().length, 2 * _pageSize);
  });

  test('FRW-06 恢复成另一份库：窗口按新库重读，续页不漏不重', () async {
    await provider.loadInitialNotes();
    await provider.loadMoreNotes();

    // 模拟「恢复」：删掉一部分、又补进另一批，总数与内容都变了
    await deleteIds(
      samples.take(40).map((note) => note.id),
    );
    await insertAll(List<Note>.generate(30, (index) => _sample(4000 + index)));

    await provider.refreshLoadedNotesWindow();
    expect(loadedIds().length, 2 * _pageSize, reason: '用户浏览到两页，刷新后仍是两页');

    while (provider.hasMoreData) {
      await provider.loadMoreNotes();
    }

    expect(loadedIds(), expectedIds(samples, SortOrder.newest));
    expect(loadedIds().toSet().length, samples.length);
  });

  test('FRW-08 媒体筛选生效时刷新窗口：筛出来的那份按新库重读且仍不分页', () async {
    Note imageNote(int index) => Note(
          id: 'img-${index.toString().padLeft(3, '0')}',
          content: '带图第 $index 条 ![图片](file:///images/a$index.png)',
          createdAt: DateTime(2026, 6).add(Duration(hours: index)),
          updatedAt: DateTime(2026, 6).add(Duration(hours: index)),
        );

    await provider.loadInitialNotes();
    await insertAll(List<Note>.generate(4, imageNote));
    await provider.setMediaFilter(NoteMediaFilter.images);
    expect(provider.feedNotes.length, 4, reason: '筛选口径走全量查询，不分页');
    expect(provider.hasMoreData, isFalse, reason: '筛选态由筛选结果自己决定有没有更多');

    await insertAll(List<Note>.generate(3, (index) => imageNote(10 + index)));
    await provider.refreshLoadedNotesWindow();

    // 媒体筛选的刷新是 unawaited 的，等它落地（最多 2 秒）
    for (var i = 0; i < 200 && provider.feedNotes.length != 7; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    expect(provider.feedNotes.length, 7, reason: '刷新后筛选结果必须按新库重读');
    expect(
      provider.feedNotes.map((note) => note.id).toSet().length,
      7,
      reason: '不能重复',
    );
    expect(provider.hasMoreData, isFalse);
  });

  test('FRW-07 空库刷新：列表清空且没有更多', () async {
    await provider.loadInitialNotes();
    expect(loadedIds().isNotEmpty, isTrue);

    await deleteIds(samples.map((note) => note.id));

    await provider.refreshLoadedNotesWindow();

    expect(loadedIds(), isEmpty);
    expect(provider.hasMoreData, isFalse);
    expect(provider.totalNotesCount, 0);
  });
  test('FRW-09 续页先发、刷新后提交：下一次续页从新边界开始，不重复读页', () async {
    await provider.loadInitialNotes();
    expect(loadedIds().length, _pageSize);

    // 让第二页停在「已发出、还没回来」的位置，再发起刷新
    final gate = provider.pageGate = Completer<void>();
    final more = provider.loadMoreNotes();
    await Future<void>.delayed(Duration.zero);
    final refresh = provider.refreshLoadedNotesWindow();
    await Future<void>.delayed(Duration.zero);

    gate.complete();
    provider.pageGate = null;
    await Future.wait(<Future<void>>[more, refresh]);

    expect(
      loadedIds().length,
      _pageSize,
      reason: '刷新期间那一页属于旧口径，必须整份作废',
    );

    await provider.loadMoreNotes();
    expect(loadedIds().length, 2 * _pageSize);
    expect(
      loadedIds().toSet().length,
      2 * _pageSize,
      reason: '同一段 OFFSET 不能被读两遍',
    );

    await provider.loadMoreNotes();
    final all = expectedIds(samples, SortOrder.newest);
    expect(loadedIds(), all, reason: '继续翻页不能重复也不能遗漏');
  });

  test('FRW-10 刷新先发、续页后发：续页等刷新落地后按新边界取', () async {
    await provider.loadInitialNotes();

    // 刷新停在窗口查询上，此时发起续页：续页必须排队，不能先读旧页号
    final gate = provider.windowGate = Completer<void>();
    final refresh = provider.refreshLoadedNotesWindow();
    await Future<void>.delayed(Duration.zero);
    final more = provider.loadMoreNotes();
    await Future<void>.delayed(Duration.zero);
    expect(
      loadedIds().length,
      _pageSize,
      reason: '刷新还没落地时续页不能先把结果追加进去',
    );

    gate.complete();
    provider.windowGate = null;
    await Future.wait(<Future<void>>[more, refresh]);

    expect(loadedIds().length, 2 * _pageSize);
    expect(
      loadedIds().toSet().length,
      2 * _pageSize,
      reason: '刷新与续页交错后不能出现重复页',
    );

    await provider.loadMoreNotes();
    final all = expectedIds(samples, SortOrder.newest);
    expect(loadedIds(), all, reason: '继续翻页不能重复也不能遗漏');
  });

  test('FRW-11 总数比实际窗口小：仍按读取边界判断有下一页，第 51 条能读到', () async {
    // 只留最老的 49 条，先加载到一屏（不足一页，显示没有更多）
    await deleteIds(samples.take(71).map((note) => note.id));
    await provider.loadInitialNotes();
    expect(loadedIds().length, 49);
    expect(provider.hasMoreData, isFalse);

    // COUNT 读到 49 之后、窗口查询之前又写入两条：总数偏小，实际已有 51 行
    provider.staleTotalCount = 49;
    await insertAll(List<Note>.generate(2, (index) => _sample(2000 + index)));

    await provider.refreshLoadedNotesWindow();

    expect(
      provider.hasMoreData,
      isTrue,
      reason: '窗口读满了整页就说明后面还有，不能被偏小的总数判成读完',
    );
    expect(provider.totalNotesCount, 51, reason: '总数要按实际读到的行数修正');
    expect(loadedIds().length, _pageSize);

    await provider.loadMoreNotes();

    final all = expectedIds(samples, SortOrder.newest);
    expect(loadedIds(), all, reason: '第 51 条必须能通过后续加载读到');
    expect(loadedIds().toSet().length, all.length);
    expect(provider.hasMoreData, isFalse);
  });
  test('FRW-12 刷新 A 之后又起刷新 B：续页等 B 落地才发出', () async {
    await provider.loadInitialNotes();
    expect(loadedIds().length, _pageSize);

    final aGate = Completer<void>();
    final bGate = Completer<void>();
    provider.onFetchWindow = (call) => call == 0 ? aGate.future : bGate.future;

    // 顺序：刷新 A → 续页 → 刷新 B
    final refreshA = provider.refreshLoadedNotesWindow();
    await Future<void>.delayed(Duration.zero);
    final more = provider.loadMoreNotes();
    await Future<void>.delayed(Duration.zero);
    final refreshB = provider.refreshLoadedNotesWindow();
    await Future<void>.delayed(Duration.zero);

    // A 落地，B 开始查窗口（被 bGate 拦住）
    aGate.complete();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(
      provider.pageCalls,
      0,
      reason: '最新的刷新 B 还没落地，续页不能先发出去',
    );
    expect(loadedIds().length, _pageSize);

    bGate.complete();
    provider.onFetchWindow = null;
    await Future.wait(<Future<void>>[refreshA, refreshB, more]);

    expect(provider.pageCalls, 1, reason: '续页只在最后一次刷新落地后发一次');
    expect(loadedIds().length, 2 * _pageSize);
    expect(
      loadedIds().toSet().length,
      2 * _pageSize,
      reason: '从 B 提交的边界继续，不能把同一段 OFFSET 读两遍',
    );

    await provider.loadMoreNotes();
    final all = expectedIds(samples, SortOrder.newest);
    expect(loadedIds(), all, reason: '继续翻页不能重复也不能遗漏');
  });

  test('FRW-13 总数快照偏小时，续页仍按实际返回行翻到 180 条', () async {
    // 先缩到 49 条并加载完（总数快照 = 49），再把库长到 180 条
    await deleteIds(samples.skip(49).map((note) => note.id));
    await provider.loadInitialNotes();
    expect(loadedIds().length, 49);
    expect(provider.hasMoreData, isFalse);

    provider.staleTotalCount = 49;
    await insertAll(List<Note>.generate(131, (index) => _sample(3000 + index)));

    await provider.refreshLoadedNotesWindow();
    expect(provider.hasMoreData, isTrue);

    while (provider.hasMoreData) {
      await provider.loadMoreNotes();
    }

    final all = expectedIds(samples, SortOrder.newest);
    expect(
      loadedIds().length,
      180,
      reason: '续页耗尽只看数据库实际返回的行，不能被偏小的总数收尾',
    );
    expect(loadedIds(), all, reason: '顺序与完整集合都要对上');
    expect(loadedIds().toSet().length, 180, reason: '不能有重复');
    expect(provider.totalNotesCount, 180);
    expect(provider.hasMoreData, isFalse);
  });

  test('FRW-14 续页被刷新作废、刷新又失败：续页从原边界重发，累计两页', () async {
    await provider.loadInitialNotes();
    expect(loadedIds().length, _pageSize);

    // 续页发出去并停在查询里，此时发起刷新：刷新的 epoch 让这一页作废
    final pageGate = provider.pageGate = Completer<void>();
    final more = provider.loadMoreNotes();
    await Future<void>.delayed(Duration.zero);
    expect(provider.pageCalls, 1);

    provider.windowError = StateError('刷新窗口查询失败');
    final refresh = provider.refreshLoadedNotesWindow();
    await Future<void>.delayed(Duration.zero);

    // 释放那一页：结果属于旧口径，被丢弃；刷新自己的查询随后抛错
    pageGate.complete();
    provider.pageGate = null;
    await more;
    await expectLater(refresh, throwsA(isA<StateError>()));

    expect(
      provider.pageCalls,
      1,
      reason: '被作废的那一页不会自己再发一次，只有调用方重新请求才发',
    );
    expect(loadedIds().length, _pageSize, reason: '作废的那一页不能进列表');

    // 再次请求续页：必须从原边界（第 1 页 = OFFSET 50）重新发，而不是停在
    // 「加载中」或者跳到第 2 页把 51..100 整段跳过
    provider.windowError = null;
    await provider.loadMoreNotes();

    expect(provider.pageCalls, 2, reason: '应从原边界重新发起一次续页查询');
    expect(loadedIds().length, 2 * _pageSize, reason: '两次续页应累计到 100 条');
    expect(
      loadedIds().toSet().length,
      2 * _pageSize,
      reason: '同一条笔记不能出现两次',
    );
    expect(
      loadedIds(),
      expectedIds(samples, SortOrder.newest).take(2 * _pageSize).toList(),
      reason: '顺序正确且没有漏项',
    );
  });

  test('FRW-15 刷新失败后分页状态退回本轮起点：列表还能继续翻页', () async {
    await provider.loadInitialNotes();
    await provider.loadMoreNotes();
    expect(loadedIds().length, 2 * _pageSize);

    provider.windowError = StateError('刷新窗口查询失败');
    await expectLater(
      provider.refreshLoadedNotesWindow(),
      throwsA(isA<StateError>()),
    );
    provider.windowError = null;

    expect(
      provider.loadMoreState,
      LoadMoreState.idle,
      reason: '刷新失败不能把状态留在加载中，否则列表再也翻不动',
    );
    expect(provider.hasMoreData, isTrue);

    // 退回动手前的边界：下一次续页接着第 3 页（OFFSET 100）取，把剩下 20 条读完
    await provider.loadMoreNotes();
    expect(provider.pageCalls, 2, reason: '续页只补发一次，接着上一页往下取');
    expect(loadedIds().length, samples.length, reason: '剩余 20 条要能接着读完');
    expect(loadedIds().toSet().length, samples.length);
    expect(
      loadedIds(),
      expectedIds(samples, SortOrder.newest).toList(),
      reason: '顺序正确且没有漏项',
    );
    expect(provider.hasMoreData, isFalse, reason: '整库 120 条读完后没有下一页');
  });

  test('FRW-16 刷新失败时新一轮刷新已接手：保留新操作的分页状态', () async {
    await provider.loadInitialNotes();

    // 刷新 A 卡在窗口查询上，刷新 B 随后接手并成功
    final aGate = Completer<void>();
    final bGate = Completer<void>();
    provider.onFetchWindow = (call) async {
      if (call == 0) {
        await aGate.future;
        throw StateError('A 的窗口查询失败');
      }
      await bGate.future;
    };
    final refreshA = provider.refreshLoadedNotesWindow();
    await Future<void>.delayed(Duration.zero);
    final refreshB = provider.refreshLoadedNotesWindow();
    await Future<void>.delayed(Duration.zero);

    // A 先失败退出，B 随后成功：分页状态必须留在 B 给出的边界上
    aGate.complete();
    await expectLater(refreshA, throwsA(isA<StateError>()));
    bGate.complete();
    await refreshB;
    provider.onFetchWindow = null;

    expect(provider.loadMoreState, LoadMoreState.idle);
    expect(provider.hasMoreData, isTrue);
    final pageCallsAfterB = provider.pageCalls;

    await provider.loadMoreNotes();
    expect(provider.pageCalls, pageCallsAfterB + 1, reason: '续页只发一次');
    expect(loadedIds().length, 2 * _pageSize, reason: '续页要接在 B 的边界之后');
    expect(loadedIds().toSet().length, 2 * _pageSize, reason: '不能有重复');
    expect(
      loadedIds(),
      expectedIds(samples, SortOrder.newest).take(2 * _pageSize).toList(),
      reason: '顺序正确且没有漏项',
    );
  });
}
