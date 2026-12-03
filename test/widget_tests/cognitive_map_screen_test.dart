import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/cognitive_map_models.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/screens/cognitive_map_screen.dart';
import 'package:inkpaper/widgets/cognitive_map_canvas.dart';

/// 可控的数据源：测试里手动推状态，验证页面怎么反应。
class _FakeSource implements CognitiveMapSource {
  final _controller = StreamController<CognitiveMapState>.broadcast();
  int refreshCalls = 0;
  Exception? refreshError;
  CognitiveMapState? _current;

  void emit(CognitiveMapState state) {
    _current = state;
    _controller.add(state);
  }

  @override
  Stream<CognitiveMapState> watch() async* {
    if (_current case final current?) {
      yield current;
    }
    yield* _controller.stream;
  }

  @override
  Future<void> refresh() async {
    refreshCalls++;
    if (refreshError case final error?) {
      throw error;
    }
    emit(
      CognitiveMapState(
        status: CognitiveMapStatus.ready,
        data: _current?.data,
      ),
    );
  }

  Future<void> close() => _controller.close();
}

Note _note(String id, String content, DateTime createdAt) => Note(
      id: id,
      content: content,
      createdAt: createdAt,
      updatedAt: createdAt,
    );

CognitiveMapData _data({bool withTheme = true}) => CognitiveMapData(
      points: [
        CognitiveMapPoint(
          noteId: 'a',
          x: 0.24,
          y: 0.30,
          themeId: withTheme ? 't1' : null,
          monthKey: '2026-01',
          tags: const ['writing'],
        ),
        CognitiveMapPoint(
          noteId: 'b',
          x: 0.32,
          y: 0.38,
          themeId: withTheme ? 't1' : null,
          monthKey: '2026-01',
          tags: const ['writing', 'reading'],
        ),
        CognitiveMapPoint(
          noteId: 'c',
          x: 0.72,
          y: 0.66,
          themeId: withTheme ? 't2' : null,
          monthKey: '2026-02',
          tags: const ['reading'],
        ),
      ],
      themes: withTheme
          ? const [
              CognitiveMapTheme(
                id: 't1',
                title: '写作习惯',
                x: 0.28,
                y: 0.34,
                keywords: ['写作', '习惯'],
                representativeNoteIds: ['a'],
              ),
              CognitiveMapTheme(
                id: 't2',
                title: '阅读笔记',
                x: 0.72,
                y: 0.66,
                keywords: ['阅读'],
                representativeNoteIds: ['c'],
              ),
            ]
          : const [],
    );

final _notes = {
  'a': _note('a', '写作是一件需要耐心的事', DateTime(2026, 1, 5)),
  'b': _note('b', '每天写一点，习惯就长出来了', DateTime(2026, 1, 18)),
  'c': _note('c', '读完之后把想法写下来', DateTime(2026, 2, 9)),
};

Future<void> _pump(
  WidgetTester tester,
  _FakeSource source, {
  List<Note>? opened,
  List<String>? requested,
  Locale locale = const Locale('zh', 'CN'),
  Map<String, Note>? notes,
  Future<List<Note>> Function(List<String> ids)? loadNotes,
  Future<List<String>> Function(List<String> ids)? orderNoteIds,
  void Function(Note note)? onOpenNote,
  GlobalKey<NavigatorState>? navigatorKey,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(400, 800);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final library = notes ?? _notes;
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigatorKey,
      locale: locale,
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      localizationsDelegates: const [
        AppLocalizationsSimple.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: CognitiveMapScreen(
        source: source,
        orderNoteIds: orderNoteIds,
        loadNotes: loadNotes ??
            (ids) async {
              requested?.addAll(ids);
              return [
                for (final id in ids)
                  if (library[id] case final note?) note,
              ];
            },
        onOpenNote: onOpenNote ?? (note) => opened?.add(note),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

/// 30 条笔记、一个主题，用来验证分页与「滚到后面再回来」。
/// 日期随序号递增，所以「按创建时间从新到旧」就是 n29 → n00。
final _bulkNotes = <String, Note>{
  for (var i = 0; i < 30; i++)
    _bulkId(i): _note(
      _bulkId(i),
      '第$i条笔记',
      DateTime(2026).add(Duration(days: i)),
    ),
};

String _bulkId(int index) => 'n${index.toString().padLeft(2, '0')}';

CognitiveMapData _bulkData({Set<String> without = const <String>{}}) =>
    CognitiveMapData(
      points: [
        for (var i = 0; i < 30; i++)
          if (!without.contains(_bulkId(i)))
            CognitiveMapPoint(
              noteId: _bulkId(i),
              x: 0.10 + (i % 6) * 0.14,
              y: 0.12 + (i ~/ 6) * 0.15,
              themeId: 't1',
              monthKey: '2026-01',
            ),
      ],
      themes: const [
        CognitiveMapTheme(
          id: 't1',
          title: '批量主题',
          x: 0.5,
          y: 0.5,
          keywords: ['批量'],
          representativeNoteIds: ['n20'],
        ),
      ],
    );

/// 主题面板里那个列表的滚动位置。
ScrollPosition _sheetPosition(WidgetTester tester) => tester
    .state<ScrollableState>(
      find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    )
    .position;

/// 把主题面板滚到底：滚到底会触发一次续页。
Future<void> _scrollSheetToBottom(WidgetTester tester, {int times = 6}) async {
  for (var i = 0; i < times; i++) {
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
  }
}

/// 一个主题、成员由 [ids] 决定的地图，用来验证「成员变了要重新排」。
CognitiveMapData _triData(Set<String> ids) => CognitiveMapData(
      points: [
        for (final (index, id) in const ['a', 'b', 'c'].indexed)
          if (ids.contains(id))
            CognitiveMapPoint(
              noteId: id,
              x: 0.20 + index * 0.24,
              y: 0.30,
              themeId: 't1',
              monthKey: '2026-01',
            ),
      ],
      themes: const [
        CognitiveMapTheme(
          id: 't1',
          title: '写作习惯',
          x: 0.30,
          y: 0.30,
          keywords: ['写作'],
          representativeNoteIds: ['a'],
        ),
      ],
    );

/// 面板列表里此刻的笔记正文顺序。
List<String> _sheetOrder(WidgetTester tester) {
  const contents = {
    '写作是一件需要耐心的事',
    '每天写一点，习惯就长出来了',
    '读完之后把想法写下来',
  };
  return [
    for (final text in tester.widgetList<Text>(
      find.descendant(of: find.byType(ListView), matching: find.byType(Text)),
    ))
      if (text.data case final data? when contents.contains(data)) data,
  ];
}

/// 打开主题列表里标题为 [title] 的那一项。
Future<void> _openThemeSheet(WidgetTester tester, String title) async {
  await tester.tap(find.byTooltip('主题列表'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(title).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('builds from the first snapshot and reports the range', (
    tester,
  ) async {
    final source = _FakeSource();
    addTearDown(source.close);
    source.emit(
      CognitiveMapState(status: CognitiveMapStatus.ready, data: _data()),
    );
    await _pump(tester, source);

    expect(find.text('认知地图'), findsOneWidget);
    expect(find.text('全部时间'), findsWidgets);
    expect(find.text('3 条笔记'), findsOneWidget);
    final january = find.text('2026年1月');
    final february = find.text('2026年2月');
    expect(
      tester.getCenter(february).dx,
      lessThan(tester.getCenter(january).dx),
    );
  });

  testWidgets('month chip narrows the count and can be cleared', (
    tester,
  ) async {
    final source = _FakeSource();
    addTearDown(source.close);
    source.emit(
      CognitiveMapState(status: CognitiveMapStatus.ready, data: _data()),
    );
    await _pump(tester, source);

    ({List<Offset> dots, int terrainPaths}) drawMap() {
      final drawing = tester.widget<CustomPaint>(
        find.descendant(
          of: find.descendant(
            of: find.byType(CognitiveMapCanvas),
            matching: find.byType(InteractiveViewer),
          ),
          matching: find.byWidgetPredicate(
            (widget) => widget is CustomPaint && widget.painter != null,
          ),
        ),
      );
      final canvas = TestRecordingCanvas();
      drawing.painter!.paint(canvas, drawing.size);
      final calls = canvas.invocations.map((entry) => entry.invocation);
      return (
        dots: [
          for (final call in calls)
            if (call.memberName == #drawCircle)
              call.positionalArguments.first as Offset,
        ],
        terrainPaths:
            calls.where((call) => call.memberName == #drawPath).length,
      );
    }

    final complete = drawMap();
    expect(complete.dots, hasLength(3));
    await tester.tap(find.text('2026年1月'));
    await tester.pumpAndSettle();
    expect(find.text('2 条笔记'), findsOneWidget);
    final january = drawMap();
    expect(january.dots, complete.dots.take(2));
    expect(january.terrainPaths, lessThan(complete.terrainPaths));

    // 点回「全部时间」恢复。
    await tester.tap(find.text('全部时间').first);
    await tester.pumpAndSettle();
    expect(find.text('3 条笔记'), findsOneWidget);
    expect(drawMap().dots, complete.dots);
  });

  testWidgets('empty month shows a hint that clears the filter', (
    tester,
  ) async {
    final source = _FakeSource();
    addTearDown(source.close);
    source.emit(
      CognitiveMapState(status: CognitiveMapStatus.ready, data: _data()),
    );
    await _pump(tester, source);

    // 先选一个标签，再选一个没有该标签的月份。
    await tester.tap(find.text('标签'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('#writing'));
    await tester.pumpAndSettle();
    expect(find.text('2 条笔记'), findsOneWidget);

    await tester.tap(find.text('2026年2月'));
    await tester.pumpAndSettle();
    expect(find.text('这个月还没有笔记'), findsOneWidget);
    await tester.tap(find.text('看全部'));
    await tester.pumpAndSettle();
    expect(find.text('2 条笔记'), findsOneWidget);
  });

  testWidgets('theme list opens a sheet and the row loads notes', (
    tester,
  ) async {
    final source = _FakeSource();
    addTearDown(source.close);
    final requested = <String>[];
    final opened = <Note>[];
    source.emit(
      CognitiveMapState(status: CognitiveMapStatus.ready, data: _data()),
    );
    await _pump(tester, source, opened: opened, requested: requested);

    await tester.tap(find.byTooltip('主题列表'));
    await tester.pumpAndSettle();
    expect(find.text('写作习惯'), findsWidgets);
    expect(find.text('阅读笔记'), findsWidgets);

    await tester.tap(find.text('写作习惯').last);
    await tester.pumpAndSettle();
    // 详情页按代表笔记顺序，第一条是 a。
    expect(find.text('写作是一件需要耐心的事'), findsOneWidget);
    expect(requested, containsAll(<String>['a', 'b']));

    await tester.tap(find.text('写作是一件需要耐心的事'));
    await tester.pumpAndSettle();
    expect(opened.single.id, 'a');
  });

  testWidgets('a note that cannot be loaded is hidden and reported', (
    tester,
  ) async {
    final source = _FakeSource();
    addTearDown(source.close);
    final opened = <Note>[];
    final data = CognitiveMapData(
      points: const [
        CognitiveMapPoint(noteId: 'ghost', x: 0.4, y: 0.4, monthKey: '2026-01'),
      ],
      themes: const [],
    );
    source
        .emit(CognitiveMapState(status: CognitiveMapStatus.ready, data: data));
    await _pump(tester, source, opened: opened);

    // 单点没有主题，只能靠「未归组」入口打开。
    await tester.tap(find.byTooltip('主题列表'));
    await tester.pumpAndSettle();
    expect(find.text('未归组'), findsWidgets);
    await tester.tap(find.text('未归组').last);
    await tester.pumpAndSettle();
    expect(find.text('这个范围内还没有笔记'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('empty library explains what to do next', (tester) async {
    final source = _FakeSource();
    addTearDown(source.close);
    source.emit(const CognitiveMapState.emptyLibrary());
    await _pump(tester, source);

    expect(find.text('还没有可以整理的笔记'), findsOneWidget);
    expect(find.text('写下几条笔记，它们会自己聚成主题'), findsOneWidget);
  });

  testWidgets('building shows the stage and progress', (tester) async {
    final source = _FakeSource();
    addTearDown(source.close);
    source.emit(
      const CognitiveMapState(
        status: CognitiveMapStatus.building,
        stage: CognitiveMapStage.grouping,
        progress: 0.6,
      ),
    );
    await _pump(tester, source);

    expect(find.text('正在整理你的笔记'), findsOneWidget);
    expect(find.text('归纳主题'), findsOneWidget);
    expect(find.text('60%'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('failed refresh keeps the previous map and offers retry', (
    tester,
  ) async {
    final source = _FakeSource();
    addTearDown(source.close);
    source.emit(
      CognitiveMapState(status: CognitiveMapStatus.ready, data: _data()),
    );
    await _pump(tester, source);
    expect(find.text('3 条笔记'), findsOneWidget);

    source.emit(
      CognitiveMapState(
        status: CognitiveMapStatus.failed,
        data: _data(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('这次没整理成，先看上一张图'), findsOneWidget);
    // 旧图还在，计数没变。
    expect(find.text('3 条笔记'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(source.refreshCalls, 1);
  });

  testWidgets('theme detail reads notes one page at a time, reps first', (
    tester,
  ) async {
    final source = _FakeSource();
    addTearDown(source.close);
    final requested = <String>[];
    source.emit(
      CognitiveMapState(status: CognitiveMapStatus.ready, data: _bulkData()),
    );
    await _pump(
      tester,
      source,
      notes: _bulkNotes,
      requested: requested,
      orderNoteIds: (ids) async {
        final sorted = [...ids]..sort(
            (left, right) => _bulkNotes[right]!.createdAt.compareTo(
                  _bulkNotes[left]!.createdAt,
                ),
          );
        return sorted;
      },
    );

    await _openThemeSheet(tester, '批量主题');
    // 首屏只读一页，代表笔记排在最前。
    expect(requested, hasLength(24));
    expect(requested.first, 'n20');
    expect(find.text('第20条笔记'), findsOneWidget);

    // 「按时间浏览」是全局时间序：最新的一条在最前。
    await tester.tap(find.text('按时间浏览'));
    await tester.pumpAndSettle();
    expect(find.text('第29条笔记'), findsOneWidget);

    await _scrollSheetToBottom(tester);
    expect(requested, hasLength(30));
    expect(requested.toSet(), hasLength(30));
    expect(find.text('第0条笔记'), findsOneWidget);
  });

  testWidgets('a failed page keeps loaded notes and retry continues', (
    tester,
  ) async {
    final source = _FakeSource();
    addTearDown(source.close);
    final requested = <String>[];
    var failNext = true;
    source.emit(
      CognitiveMapState(status: CognitiveMapStatus.ready, data: _bulkData()),
    );
    await _pump(
      tester,
      source,
      loadNotes: (ids) async {
        if (requested.isNotEmpty && failNext) {
          failNext = false;
          throw Exception('offline');
        }
        requested.addAll(ids);
        return [
          for (final id in ids)
            if (_bulkNotes[id] case final note?) note,
        ];
      },
    );

    await _openThemeSheet(tester, '批量主题');
    expect(find.text('第20条笔记'), findsOneWidget);

    await _scrollSheetToBottom(tester);
    // 这一批没读出来：已读的还在，缺失的不算「已不可用」。
    expect(find.text('这一批没读出来'), findsOneWidget);
    expect(find.textContaining('已不可用'), findsNothing);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('这一批没读出来'), findsNothing);
    expect(requested, hasLength(30));
    expect(requested.toSet(), hasLength(30));
  });

  testWidgets('a deleted note leaves the sheet and comes back on undo', (
    tester,
  ) async {
    final source = _FakeSource();
    addTearDown(source.close);
    source.emit(
      CognitiveMapState(status: CognitiveMapStatus.ready, data: _data()),
    );
    await _pump(tester, source);

    await _openThemeSheet(tester, '写作习惯');
    expect(find.text('每天写一点，习惯就长出来了'), findsOneWidget);

    // b 被删掉：快照里没有它了，列表跟着少一条。
    source.emit(
      CognitiveMapState(
        status: CognitiveMapStatus.ready,
        data: CognitiveMapData(
          points: [
            const CognitiveMapPoint(
              noteId: 'a',
              x: 0.24,
              y: 0.30,
              themeId: 't1',
              monthKey: '2026-01',
            ),
          ],
          themes: const [
            CognitiveMapTheme(
              id: 't1',
              title: '写作习惯',
              x: 0.28,
              y: 0.34,
              keywords: ['写作', '习惯'],
              representativeNoteIds: ['a'],
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('每天写一点，习惯就长出来了'), findsNothing);
    expect(find.text('写作是一件需要耐心的事'), findsOneWidget);

    // 撤销删除：笔记回到图里，已读内容直接从缓存回来。
    source.emit(
      CognitiveMapState(status: CognitiveMapStatus.ready, data: _data()),
    );
    await tester.pumpAndSettle();
    expect(find.text('每天写一点，习惯就长出来了'), findsOneWidget);
  });

  testWidgets('an all-missing first page keeps reading until something shows', (
    tester,
  ) async {
    final source = _FakeSource();
    addTearDown(source.close);
    final requested = <String>[];
    // 库里只剩 7 条，首屏那一页（代表笔记 + 前 23 条）恰好一条都读不出来。
    final library = <String, Note>{
      for (var i = 23; i < 30; i++) _bulkId(i): _bulkNotes[_bulkId(i)]!,
    };
    source.emit(
      CognitiveMapState(status: CognitiveMapStatus.ready, data: _bulkData()),
    );
    await _pump(tester, source, notes: library, requested: requested);

    await _openThemeSheet(tester, '批量主题');
    // 一页全空不能就停在空白上：接着补一页，把还能读的读出来。
    expect(requested.length, greaterThan(24));
    expect(find.text('第23条笔记'), findsOneWidget);

    await _scrollSheetToBottom(tester);
    expect(find.textContaining('已不可用'), findsOneWidget);
  });

  testWidgets('a missing note is read again when the map changes', (
    tester,
  ) async {
    final source = _FakeSource();
    addTearDown(source.close);
    var flaky = true;
    source.emit(
      CognitiveMapState(status: CognitiveMapStatus.ready, data: _data()),
    );
    await _pump(
      tester,
      source,
      loadNotes: (ids) async => [
        for (final id in ids)
          if (!(flaky && id == 'b'))
            if (_notes[id] case final note?) note,
      ],
    );

    await _openThemeSheet(tester, '写作习惯');
    expect(find.text('每天写一点，习惯就长出来了'), findsNothing);
    expect(find.textContaining('已不可用'), findsOneWidget);

    // 撤销删除：快照里的成员集合没变（删到撤销之间没有新快照），
    // 但笔记确实回来了，不能因为「看起来没变」就一直当成已不可用。
    flaky = false;
    source.emit(
      CognitiveMapState(status: CognitiveMapStatus.ready, data: _data()),
    );
    await tester.pumpAndSettle();
    expect(find.text('每天写一点，习惯就长出来了'), findsOneWidget);
    expect(find.textContaining('已不可用'), findsNothing);
  });

  testWidgets('members changing re-sorts and a late result does not win', (
    tester,
  ) async {
    final source = _FakeSource();
    addTearDown(source.close);
    final calls = <List<String>>[];
    final first = Completer<List<String>>();
    final second = Completer<List<String>>();
    source.emit(
      CognitiveMapState(
        status: CognitiveMapStatus.ready,
        data: _triData({'a', 'b'}),
      ),
    );
    await _pump(
      tester,
      source,
      orderNoteIds: (ids) {
        calls.add([...ids]);
        return calls.length == 1 ? first.future : second.future;
      },
    );

    await tester.tap(find.byTooltip('主题列表'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('写作习惯').last);
    // 排序还没回来，面板正转圈，不能 pumpAndSettle（转圈动画不会停）。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(calls, hasLength(1));

    // 成员变了：多了一条 c，得重新排一次。
    source.emit(
      CognitiveMapState(
        status: CognitiveMapStatus.ready,
        data: _triData({'a', 'b', 'c'}),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, hasLength(2));
    second.complete(['c', 'b', 'a']);
    await tester.pumpAndSettle();
    // 代表笔记 a 恒在最前，其余按新的时间序 c → b。
    const newest = ['写作是一件需要耐心的事', '读完之后把想法写下来', '每天写一点，习惯就长出来了'];
    expect(_sheetOrder(tester), newest);

    // 第一次排序这时才回来，成员还是旧的 [a, b]：直接丢掉，不许盖掉新的。
    first.complete(['a', 'b']);
    await tester.pumpAndSettle();
    expect(calls, hasLength(2));
    expect(_sheetOrder(tester), newest);
  });

  testWidgets('opening a note and coming back keeps the sheet position', (
    tester,
  ) async {
    final source = _FakeSource();
    addTearDown(source.close);
    final navigatorKey = GlobalKey<NavigatorState>();
    final opened = <Note>[];
    source.emit(
      CognitiveMapState(status: CognitiveMapStatus.ready, data: _bulkData()),
    );
    await _pump(
      tester,
      source,
      notes: _bulkNotes,
      opened: opened,
      navigatorKey: navigatorKey,
      onOpenNote: (note) {
        opened.add(note);
        unawaited(
          navigatorKey.currentState!.push(
            MaterialPageRoute<void>(
              builder: (context) => Scaffold(
                appBar: AppBar(title: Text('原文 ${note.id}')),
                body: const SizedBox.shrink(),
              ),
            ),
          ),
        );
      },
    );

    await _openThemeSheet(tester, '批量主题');
    await _scrollSheetToBottom(tester);
    final before = _sheetPosition(tester).pixels;
    expect(before, greaterThan(0));

    // 滚到后面之后，点当前屏幕上真实可点的那一条。
    final visible = [
      for (var i = 0; i < 30; i++) '第$i条笔记',
    ].firstWhere((text) => find.text(text).hitTestable().evaluate().isNotEmpty);

    await tester.tap(find.text(visible));
    await tester.pumpAndSettle();
    expect(find.textContaining('原文 n'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(opened, hasLength(1));
    // 同一个主题、同一份已读范围，滚动位置没变。
    expect(find.text('批量主题'), findsWidgets);
    expect(find.text(visible), findsWidgets);
    expect(_sheetPosition(tester).pixels, before);
  });

  testWidgets('english locale uses english copy', (tester) async {
    final source = _FakeSource();
    addTearDown(source.close);
    source.emit(
      CognitiveMapState(status: CognitiveMapStatus.ready, data: _data()),
    );
    await _pump(tester, source, locale: const Locale('en', 'US'));

    expect(find.text('Cognitive map'), findsOneWidget);
    expect(find.text('All time'), findsWidgets);
    expect(find.text('3 notes'), findsOneWidget);
    expect(find.text('Jan 2026'), findsOneWidget);
  });
}
