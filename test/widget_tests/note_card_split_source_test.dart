// CARD-01「拆成卡片」源笔记选择页：空库/无结果、游标翻到老笔记、仅附件禁用、
// 查看正文、确认与取消的返回值。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/config/app_config.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/note_card_split_source_screen.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Note _note(
  String id,
  String content, {
  DateTime? createdAt,
  List<Map<String, dynamic>> resourceList = const <Map<String, dynamic>>[],
}) {
  final date = createdAt ?? DateTime(2026, 11, 1, 10);
  return Note(
    id: id,
    content: content,
    createdAt: date,
    updatedAt: date,
    resourceList: resourceList,
  );
}

/// 只实现选择页会用到的那两条取数，其余交给 `noSuchMethod`。
class _SplitDatabase implements DatabaseService {
  _SplitDatabase(this.notes);

  /// 已按 createdAt 倒序排好。
  final List<Note> notes;
  final List<String?> cursorLog = <String?>[];

  /// 设了就只在「带游标的续页」上等它，首批照常返回 —— 用来把一条续页
  /// 挂在空中，好复现「换词时旧请求还在飞」。
  Completer<void>? holdContinuation;

  /// 每次搜索请求的（关键词，游标），用来断言「新词配旧游标」这种组合没发出去。
  final List<({String query, String? afterId})> requestLog =
      <({String query, String? afterId})>[];

  @override
  Future<List<Map<String, dynamic>>> noteRowsAfter({
    required int limit,
    String? afterCreatedAt,
    String? afterId,
  }) async {
    cursorLog.add(afterId);
    return _slice(notes, limit: limit, afterId: afterId);
  }

  @override
  Future<List<Map<String, dynamic>>> searchNoteRowsAfter(
    String query, {
    required int limit,
    String? afterCreatedAt,
    String? afterId,
  }) async {
    cursorLog.add(afterId);
    requestLog.add((query: query, afterId: afterId));
    final hold = holdContinuation;
    if (afterId != null && hold != null) {
      await hold.future;
    }
    final matched = notes
        .where((note) => note.content.contains(query))
        .toList(growable: false);
    return _slice(matched, limit: limit, afterId: afterId);
  }

  List<Map<String, dynamic>> _slice(
    List<Note> source, {
    required int limit,
    String? afterId,
  }) {
    final start = afterId == null
        ? 0
        : source.indexWhere((note) => note.id == afterId) + 1;
    if (start >= source.length) {
      return const <Map<String, dynamic>>[];
    }
    return source
        .skip(start)
        .take(limit)
        .map((note) => note.toMap())
        .toList(growable: false);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SplitProvider extends AppProvider {
  _SplitProvider(this.database) : super(databaseService: database);

  final _SplitDatabase database;

  @override
  DatabaseService get databaseService => database;

  @override
  bool get isInitialized => true;

  @override
  List<Note> get notes => <Note>[];

  @override
  Future<void> loadMoreNotes() async {}

  @override
  Future<List<Note>> loadNotesOnThisDay({
    DateTime? today,
    bool forceRefresh = false,
  }) async =>
      <Note>[];
}

/// 用 GoRouter 起页面，好让 `context.pop` 有栈可退。
Future<Note?> _openScreen(
  WidgetTester tester,
  _SplitDatabase database,
) async {
  final provider = _SplitProvider(database);
  addTearDown(provider.dispose);

  final router = GoRouter(
    initialLocation: '/note-card-split/source',
    routes: <RouteBase>[
      GoRoute(
        path: '/',
        builder: (_, __) => const Scaffold(body: Text('首页占位')),
      ),
      GoRoute(
        path: '/note-card-split/source',
        builder: (_, __) => const NoteCardSplitSourceScreen(),
      ),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>.value(
      value: provider,
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await _settle(tester);
  return null;
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _search(WidgetTester tester, String text) async {
  await tester.enterText(
    find.byKey(const ValueKey('noteCardSplitSearchField')),
    text,
  );
  // 跳过 240ms 防抖
  await tester.pump(const Duration(milliseconds: 300));
  await _settle(tester);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      AppConfig.prefKeyFirstLaunch: false,
    });
  });

  testWidgets('CARD-SRC-01 空库给出明确的空库提示，不是「没有结果」', (tester) async {
    await _openScreen(tester, _SplitDatabase(<Note>[]));

    expect(find.text('还没有笔记可拆'), findsOneWidget);
    expect(find.text('没有找到可拆的笔记'), findsNothing);
    expect(
      find.byKey(const ValueKey('noteCardSplitConfirmButton')),
      findsNothing,
    );
  });

  testWidgets('CARD-SRC-02 有笔记但搜不到时给「没有找到可拆的笔记」', (tester) async {
    await _openScreen(
      tester,
      _SplitDatabase(<Note>[_note('n1', '一篇普通笔记')]),
    );
    expect(find.text('一篇普通笔记'), findsOneWidget);

    await _search(tester, '不存在的词');

    expect(find.text('没有找到可拆的笔记'), findsOneWidget);
    expect(find.text('还没有笔记可拆'), findsNothing);
  });

  testWidgets('CARD-SRC-03 滚动能翻到首页没加载的老笔记', (tester) async {
    // 首页只缓存最近 50 条，这里造 120 条，最后一条是很久以前的。
    final notes = <Note>[
      for (var i = 0; i < 120; i++)
        _note(
          'n${i.toString().padLeft(3, '0')}',
          '第 $i 条笔记',
          createdAt: DateTime(2026, 11).subtract(Duration(days: i)),
        ),
    ];
    final database = _SplitDatabase(notes);
    await _openScreen(tester, database);

    expect(database.cursorLog, <String?>[null]);
    expect(find.text('第 0 条笔记'), findsOneWidget);

    // 一路滚到底：每页 50 条，滚到最后应该把 120 条都翻出来。
    for (var i = 0; i < 12; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -4000));
      await _settle(tester);
    }

    expect(database.cursorLog.length, greaterThan(1));
    expect(find.text('已显示 120 条'), findsOneWidget);
  });

  testWidgets('CARD-SRC-04 仅含附件的笔记不能选中', (tester) async {
    await _openScreen(
      tester,
      _SplitDatabase(<Note>[
        _note(
          'n1',
          '![图](file:///tmp/a.png)',
          resourceList: <Map<String, dynamic>>[
            <String, dynamic>{'path': 'file:///tmp/a.png'},
          ],
        ),
      ]),
    );

    expect(find.text('仅附件'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('noteCardSplitNote_n1')));
    await _settle(tester);

    // 点不动：既没有展开正文，也没有出现确认条。
    expect(find.text('所选笔记正文'), findsNothing);
    expect(
      find.byKey(const ValueKey('noteCardSplitConfirmButton')),
      findsNothing,
    );
  });

  testWidgets('CARD-SRC-07 换词时挂着的旧续页不能污染新一轮，新词仍能从 50 翻到 120', (
    tester,
  ) async {
    // 两批笔记：`目标` 那批 120 条是这一轮要翻完的；`旧词` 那批 60 条只
    // 用来挂一条续页在空中。两批内容不同，旧续页一旦被追加就看得见。
    final notes = <Note>[
      for (var i = 0; i < 120; i++)
        _note(
          't${i.toString().padLeft(3, '0')}',
          '目标笔记 第 $i 条',
          createdAt: DateTime(2026, 11).subtract(Duration(days: i)),
        ),
      for (var i = 0; i < 60; i++)
        _note(
          'o${i.toString().padLeft(3, '0')}',
          '旧词笔记 第 $i 条',
          createdAt: DateTime(2026, 9).subtract(Duration(days: i)),
        ),
    ];
    final database = _SplitDatabase(notes);
    database.holdContinuation = Completer<void>();
    final hold = database.holdContinuation!;

    await _openScreen(tester, database);

    // 先用旧词查一批，再把它的续页挂住。
    await _search(tester, '旧词');
    await tester.drag(find.byType(ListView), const Offset(0, -4000));
    await _settle(tester);
    final heldRequest = database.requestLog.last;
    expect(heldRequest.query, '旧词');
    expect(heldRequest.afterId, isNotNull, reason: '要挂住的是一条带游标的续页');
    final oldCursor = heldRequest.afterId;

    // 换词：旧续页此刻还挂在网络上。防抖窗口里就往下滚 —— 这一下绝不能用
    // 新关键词配旧游标发出去。
    await tester.enterText(
      find.byKey(const ValueKey('noteCardSplitSearchField')),
      '目标',
    );
    await tester.drag(find.byType(ListView), const Offset(0, -4000));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      database.requestLog.where(
        (request) => request.query == '目标' && request.afterId == oldCursor,
      ),
      isEmpty,
      reason: '防抖期间不能拿新关键词和旧游标发续页',
    );

    // 防抖到点：新一轮首批从「无游标」重开。
    await tester.pump(const Duration(milliseconds: 300));
    await _settle(tester);
    final newRoundRequests = database.requestLog
        .where((request) => request.query == '目标')
        .toList(growable: false);
    expect(newRoundRequests, isNotEmpty);
    expect(newRoundRequests.first.afterId, isNull, reason: '换词后必须从第一页重开');

    // 放行旧请求：它带的是旧词的结果与旧游标，必须整条丢掉。
    database.holdContinuation = null;
    hold.complete();
    await _settle(tester);

    // 既不能追加旧词那批，也不能把这一轮的游标改回旧值。
    expect(find.textContaining('旧词笔记'), findsNothing);
    expect(
      database.requestLog
          .where((request) => request.afterId == oldCursor)
          .length,
      1,
      reason: '旧游标只该出现在那次被丢弃的请求里',
    );

    // 滚到底：从新词自己的 50 条接着翻，一直翻到 120 条。
    for (var i = 0; i < 14; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -4000));
      await _settle(tester);
    }

    // 120 条全在、顺序到末尾、没有重复（计数等于去重后的条数）。
    expect(find.text('已显示 120 条'), findsOneWidget);
    expect(find.textContaining('旧词笔记'), findsNothing);
    expect(find.text('目标笔记 第 119 条'), findsOneWidget);
    final targetCursors = database.requestLog
        .where((request) => request.query == '目标' && request.afterId != null)
        .map((request) => request.afterId!)
        .toSet();
    expect(
      targetCursors,
      <String>{'t049', 't099'},
      reason: '续页游标只能沿新词自己那批往前走，不能带旧词的位置',
    );
  });

  testWidgets('CARD-SRC-08 清空搜索后回到列表顶部，旧续页失败不影响全库翻页', (tester) async {
    final database = _SplitDatabase([
      for (var i = 0; i < 120; i++)
        _note(
          'n$i',
          '工作笔记第 $i 条',
          createdAt: DateTime(2026, 11).subtract(Duration(days: i)),
        ),
    ]);
    final gate = database.holdContinuation = Completer<void>();
    await _openScreen(tester, database);
    await _search(tester, '工作');
    await tester.drag(find.byType(ListView), const Offset(0, -4000));
    await _settle(tester);
    expect(database.requestLog.last.afterId, 'n49');

    await tester.tap(find.byKey(const ValueKey('noteCardSplitClearQuery')));
    await _settle(tester);
    expect(database.cursorLog, [null, null, 'n49', null]);
    gate.completeError(StateError('旧搜索续页失败'));
    await _settle(tester);

    final list = tester.widget<ListView>(find.byType(ListView));
    expect(list.controller!.offset, 0);
    for (var i = 0; i < 12; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -4000));
      await _settle(tester);
    }
    expect(database.cursorLog, [null, null, 'n49', null, 'n49', 'n99']);
    expect(
      find.byKey(const ValueKey('noteCardSplitLoadMoreRetry')),
      findsNothing,
    );
    expect(find.text('已显示 120 条'), findsOneWidget);
  });

  testWidgets('CARD-SRC-05 选中后展开正文，确认把这条笔记交回去', (tester) async {
    final note = _note('n1', '第一行正文\n第二行正文\n第三行正文');
    Note? returned;

    final provider = _SplitProvider(_SplitDatabase(<Note>[note]));
    addTearDown(provider.dispose);
    final router = GoRouter(
      initialLocation: '/',
      routes: <RouteBase>[
        GoRoute(
          path: '/',
          builder: (context, __) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  returned = await context.push<Note>(
                    '/note-card-split/source',
                  );
                },
                child: const Text('打开选择页'),
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/note-card-split/source',
          builder: (_, __) => const NoteCardSplitSourceScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: provider,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开选择页'));
    await tester.pumpAndSettle();
    await _settle(tester);

    await tester.tap(find.byKey(const ValueKey('noteCardSplitNote_n1')));
    await _settle(tester);
    expect(find.text('所选笔记正文'), findsOneWidget);
    expect(find.textContaining('第三行正文'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('noteCardSplitConfirmButton')));
    await tester.pumpAndSettle();

    expect(returned?.id, 'n1');
    expect(find.text('打开选择页'), findsOneWidget);
  });

  testWidgets('CARD-SRC-06 取消返回空，不带上任何笔记', (tester) async {
    Note? returned;
    var returnedCalls = 0;

    final provider = _SplitProvider(
      _SplitDatabase(<Note>[_note('n1', '一篇普通笔记')]),
    );
    addTearDown(provider.dispose);
    final router = GoRouter(
      initialLocation: '/',
      routes: <RouteBase>[
        GoRoute(
          path: '/',
          builder: (context, __) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  returned = await context.push<Note>(
                    '/note-card-split/source',
                  );
                  returnedCalls++;
                },
                child: const Text('打开选择页'),
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/note-card-split/source',
          builder: (_, __) => const NoteCardSplitSourceScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: provider,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开选择页'));
    await tester.pumpAndSettle();
    await _settle(tester);

    // 先选中，再用左上角的关闭退出：取消不该把选中项带回去。
    await tester.tap(find.byKey(const ValueKey('noteCardSplitNote_n1')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('noteCardSplitCancel')));
    await tester.pumpAndSettle();

    expect(returnedCalls, 1);
    expect(returned, isNull);
  });
}
