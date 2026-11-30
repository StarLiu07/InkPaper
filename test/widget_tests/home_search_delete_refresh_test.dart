// ============================================================
// 搜索结果详情页删除后不刷新（SDR）
//
// 真机现象：首页搜索到一条笔记 → 打开详情 → 「更多 → 删除」→ 确认 →
// 返回搜索页，那条笔记还在结果里，顶部条数也没变，直到改关键词才消失。
//
// 原因：搜索结果由 `HomeScreen._searchResults` 自己存一份，卡片上删除会顺手摘掉，
// 但详情页删除只 `maybePop()` 退回列表，页面收不到任何回调。
//
// 修法：搜索页盯 provider 的删除状态（`pendingDeletedNoteIds`），渲染时过滤；
// 迟到的续页同样过滤。这里都走生产入口（NoteCard → 详情页 → 更多菜单 →
// NoteActionsUi → AppProvider.deleteNote）。
// ============================================================

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/config/app_config.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/home_screen.dart';
import 'package:inkpaper/screens/note_detail_screen.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/note_search_pager.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 只实现删除链路用到的几条：`getNoteById` 查当前有效行，`softDeleteNote` 把它
/// 摘掉。真实 SQLite 在 widget 测试的 FakeAsync 里不推进，会卡住整条删除链路，
/// 所以这里用内存实现，语义与 `viewActiveNotes` 一致（软删后查不到）。
class _FakeDatabase implements DatabaseService {
  _FakeDatabase(Iterable<Note> notes) {
    for (final note in notes) {
      _notes[note.id] = note;
    }
  }

  final Map<String, Note> _notes = <String, Note>{};

  // 真实的 SQLite 读取比「软删」那一步慢，这里用一个小定时器还原这个先后：
  // 否则两次读取都在同一个微任务里完成，就测不出「详情页发现笔记没了 → 退回列表」。
  @override
  Future<Note?> getNoteById(String id) async {
    await Future<void>.delayed(const Duration(milliseconds: 1));
    return _notes[id];
  }

  @override
  Future<List<Note>> getNotesByIds(
    Iterable<String> ids, {
    DatabaseExecutor? executor,
  }) async =>
      <Note>[
        for (final id in ids)
          if (_notes[id] != null) _notes[id]!,
      ];

  @override
  Future<int> getNotesCount() async => _notes.length;

  @override
  Future<void> softDeleteNote(
    String id, {
    DatabaseExecutor? executor,
    DateTime? deletedAt,
  }) async {
    _notes.remove(id);
  }

  @override
  Future<void> restoreDeletedNote(
    String id, {
    DatabaseExecutor? executor,
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Note _note(String id, String content) {
  final date = DateTime(2026, 11, 1, 10);
  return Note(id: id, content: content, createdAt: date, updatedAt: date);
}

NoteSearchPage _page(
  List<Note> notes, {
  required bool hasMore,
  String? cursor,
}) {
  return NoteSearchPage(
    notes: notes,
    hasMore: hasMore,
    nextCreatedAt: hasMore ? '2026-11-01T10:00:00.000' : null,
    nextId: hasMore ? cursor : null,
  );
}

class _SearchCall {
  const _SearchCall(this.query, this.afterId, this.limit);

  final String query;
  final String? afterId;
  final int limit;
}

/// 真实 `AppProvider`：删除、撤销、`pendingDeletedNoteIds` 都是生产实现，
/// 只把搜索分页与数据库换成脚本/内存，便于控制时序。
class _SearchProvider extends AppProvider {
  _SearchProvider(this.handler, this._database)
      : super(databaseService: _database);

  final Future<NoteSearchPage> Function(
    String query,
    String? afterCreatedAt,
    String? afterId,
    int limit,
  ) handler;
  final _FakeDatabase _database;
  final List<_SearchCall> calls = <_SearchCall>[];

  /// 详情页第一次找笔记走这里。生产实现只查首页分页窗口，而 `deleteNote` 已经
  /// 先把它从窗口里摘掉了，所以这里同样按「删除状态」判 null。
  @override
  Note? getNoteById(String noteId) {
    if (pendingDeletedNoteIds.contains(noteId)) {
      return null;
    }
    return _database._notes[noteId];
  }

  @override
  bool get isInitialized => true;

  @override
  List<Note> get notes => <Note>[];

  @override
  int get loadedNotesCount => 0;

  @override
  int get totalNotesCount => 0;

  @override
  bool get hasMoreData => false;

  @override
  Future<NoteSearchPage> searchNotesPage(
    String query, {
    String? afterCreatedAt,
    String? afterId,
    int limit = 20,
  }) async {
    calls.add(_SearchCall(query, afterId, limit));
    return handler(query, afterCreatedAt, afterId, limit);
  }

  @override
  Future<void> loadMoreNotes() async {}

  @override
  Future<List<Note>> loadNotesOnThisDay({
    DateTime? today,
    bool forceRefresh = false,
  }) async =>
      <Note>[];
}

Future<void> _pumpHome(WidgetTester tester, AppProvider provider) async {
  // 默认 800x600 的测试画布太矮：「更多」菜单按 maxHeightRatio 0.66 限高，
  // 条目会挤在一起互相压住，点击落不到目标行。放大画布，让菜单按真实手机
  // 比例展开（真机上面板顺序是稳定的，不靠这个尺寸兜底）。
  tester.view.physicalSize = const Size(1200, 2200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final router = GoRouter(
    initialLocation: '/',
    routes: <RouteBase>[
      GoRoute(path: '/', builder: (_, __) => const HomeScreen()),
      GoRoute(
        path: '/note/:id',
        builder: (_, state) =>
            NoteDetailScreen(noteId: state.pathParameters['id']!),
      ),
    ],
  );
  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>.value(
      value: provider,
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

/// 「还有下一页」时尾巴一直在转圈，`pumpAndSettle` 会等到超时。
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _search(WidgetTester tester, String text) async {
  await tester.tap(find.byTooltip('搜索').first);
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField).first, text);
  await tester.pump(const Duration(milliseconds: 300));
  await _settle(tester);
}

/// 点位卡片进详情：详情页有进场动画，且页面里有常驻的动画（浏览计时/玻璃层），
/// `pumpAndSettle` 在这一路由上不一定推进到下一帧，先手动推完动画再 settle。
Future<void> _enterDetail(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pumpAndSettle();
}

Future<void> _tearDown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 10));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      AppConfig.prefKeyFirstLaunch: false,
    });
  });

  testWidgets('SDR-01 搜索 → 详情删除 → 返回：结果与条数立即更新', (tester) async {
    final notes = <Note>[_note('n1', '要删掉的笔记'), _note('n2', '留下的笔记')];
    final provider = _SearchProvider(
      (query, afterCreatedAt, afterId, limit) async =>
          _page(notes, hasMore: false),
      _FakeDatabase(notes),
    );

    await _pumpHome(tester, provider);
    await _search(tester, '笔记');
    expect(find.text('找到 2 条结果'), findsOneWidget);

    // 生产入口：点搜索结果里的卡片进详情
    await tester.tap(find.text('要删掉的笔记'));
    await _enterDetail(tester);
    expect(find.byType(NoteDetailScreen, skipOffstage: false), findsOneWidget);

    // 生产入口：详情页「更多 → 删除 → 确认」
    await tester.tap(find.byTooltip('更多').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.text('删除笔记'), findsOneWidget, reason: '应当弹出删除确认');

    await tester.tap(find.text('删除').last);
    // 确认框是 showGeneralDialog：pop 之后还要等 160ms 退场动画走完，
    // 它的 Future 才会完成，删除才会真正落到 provider 上。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();

    // 详情页发现笔记没了会自己退回列表
    expect(find.text('找到 1 条结果'), findsOneWidget, reason: '顶部条数要跟着更新');
    expect(find.text('留下的笔记'), findsOneWidget, reason: '其它结果要保留');
    expect(
      find.byKey(const ValueKey('card_n1')),
      findsNothing,
      reason: '删掉的那条要立即从结果里消失',
    );

    // 撤销后要回到原来的位置
    await tester.tap(find.text('撤销'));
    await _settle(tester);
    expect(find.text('找到 2 条结果'), findsOneWidget, reason: '撤销后条数要还回去');
    expect(
      find.byKey(const ValueKey('card_n1')),
      findsOneWidget,
      reason: '撤销后被删的条目要回到结果里',
    );

    await _tearDown(tester);
    provider.dispose();
  });

  testWidgets('SDR-02 删除与续页重叠：迟到的续页不能把已删项加回来', (tester) async {
    final secondPageGate = Completer<void>();
    final notes = <Note>[_note('n1', '续页途中被删'), _note('n2', '后来才到的')];
    final provider = _SearchProvider(
      (
        query,
        afterCreatedAt,
        afterId,
        limit,
      ) async {
        if (afterId == null) {
          return _page(<Note>[notes.first], hasMore: true, cursor: 'n1');
        }
        if (afterId == 'n1') {
          await secondPageGate.future;
          // 服务端在删除发生前就取好了这一页：里面还带着 n1
          return _page(notes, hasMore: true, cursor: 'n2');
        }
        return _page(const <Note>[], hasMore: false);
      },
      _FakeDatabase(notes),
    );

    await _pumpHome(tester, provider);
    await _search(tester, '续页');
    expect(find.text('续页途中被删'), findsOneWidget);
    expect(provider.calls.length, 2, reason: '首屏没填满会自动补一页');

    // 续页还挂着时，用生产删除入口把 n1 删掉
    unawaited(provider.deleteNote('n1'));
    await _settle(tester);
    expect(find.text('续页途中被删'), findsNothing, reason: '删除后要立即消失');

    // 放行迟到的那一页：里面带着已删的 n1
    secondPageGate.complete();
    await _settle(tester);
    await _settle(tester);

    expect(find.text('续页途中被删'), findsNothing, reason: '迟到的续页不能把已删项加回来');
    expect(find.text('后来才到的'), findsOneWidget, reason: '新的一页仍要正常追加');
    expect(
      provider.calls.map((call) => call.afterId),
      <String?>[null, 'n1', 'n2'],
      reason: '游标按服务端返回推进，不因删除回退',
    );

    await _tearDown(tester);
    provider.dispose();
  });
}
