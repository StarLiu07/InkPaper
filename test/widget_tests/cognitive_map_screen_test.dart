import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/cognitive_map_models.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/screens/cognitive_map_screen.dart';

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
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(400, 800);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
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
        loadNotes: (ids) async {
          requested?.addAll(ids);
          return [
            for (final id in ids)
              if (_notes[id] case final note?) note,
          ];
        },
        onOpenNote: (note) => opened?.add(note),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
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
    // 月份条把快照里的月份都列出来。
    expect(find.text('2026年1月'), findsOneWidget);
    expect(find.text('2026年2月'), findsOneWidget);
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

    await tester.tap(find.text('2026年1月'));
    await tester.pumpAndSettle();
    expect(find.text('2 条笔记'), findsOneWidget);

    // 点回「全部时间」恢复。
    await tester.tap(find.text('全部时间').first);
    await tester.pumpAndSettle();
    expect(find.text('3 条笔记'), findsOneWidget);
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
    source.emit(CognitiveMapState(status: CognitiveMapStatus.ready, data: data));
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
