// ============================================================
// 侧栏热力图 · 单遍统计与指标口径回归
// ============================================================
//
// 目标：把「总字数 / 记录天数 / 今日纯文字字数 / 今日笔记 / 今日标签 /
// 每日热力格」这些统计合成一次遍历，避免抽屉打开后点功能区时被
// 6~7 遍全表扫描 + 逐条 DateFormat 拖住 UI 线程。
//
// 这里用计数 List（ListBase + 计数 operator[]）量化每次渲染读取笔记的
// 次数：单次构建必须至多遍历一遍（reads <= notes.length）。

import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/widgets/heatmap.dart';
import 'package:intl/intl.dart' show DateFormat;

/// 计数列表：每次通过 `[]` / elementAt 取值都会累加，用来量化遍历次数。
class _CountingNotes extends ListBase<Note> {
  _CountingNotes(this._inner);

  final List<Note> _inner;
  int reads = 0;

  void resetReads() => reads = 0;

  @override
  int get length => _inner.length;

  @override
  set length(int value) => throw UnsupportedError('length is read-only');

  @override
  Note operator [](int index) {
    reads++;
    return _inner[index];
  }

  @override
  void operator []=(int index, Note value) => _inner[index] = value;
}

Widget _wrap(Widget child, {Brightness brightness = Brightness.light}) =>
    MaterialApp(
      locale: const Locale('zh'),
      supportedLocales: const [Locale('zh'), Locale('en')],
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppLocalizationsSimple.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(brightness: brightness),
      home: Scaffold(
        body: SizedBox(
          width: 320,
          child: SingleChildScrollView(child: child),
        ),
      ),
    );

/// 窄屏宿主：260dp 侧栏宽度 + 可关闭动效，用于溢出 / 减弱动效回归。
Widget _wrapNarrow(
  Widget child, {
  Brightness brightness = Brightness.light,
  bool disableAnimations = false,
}) =>
    MaterialApp(
      locale: const Locale('zh'),
      supportedLocales: const [Locale('zh'), Locale('en')],
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppLocalizationsSimple.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(brightness: brightness),
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(260, 900),
          disableAnimations: disableAnimations,
        ),
        child: Scaffold(
          body: SizedBox(
            width: 260,
            child: SingleChildScrollView(child: child),
          ),
        ),
      ),
    );

/// 首帧只负责把异步加载的本地化 delegate 推完；这一帧会重建整棵子树，
/// 计入读数会污染「单次构建」的测量，所以随后单独测一次重建。
Future<void> _pumpHeatmap(
  WidgetTester tester,
  List<Note> notes, {
  Brightness brightness = Brightness.light,
}) async {
  await tester.pumpWidget(_wrap(Heatmap(notes: notes), brightness: brightness));
  await tester.pump();
}

/// 清零计数后强制重建一次热力图，返回这一次构建读取笔记的次数。
Future<int> _measureSingleBuild(
  WidgetTester tester,
  _CountingNotes counted, {
  Brightness brightness = Brightness.light,
}) async {
  counted.resetReads();
  await tester.pumpWidget(
    _wrap(Heatmap(notes: counted), brightness: brightness),
  );
  return counted.reads;
}

/// 读取统计卡片的数值（数值 Text 是卡片 Column 的第一个 Text）。
String _statValue(WidgetTester tester, String label) {
  final card =
      find.ancestor(of: find.text(label), matching: find.byType(Column)).first;
  final values = tester
      .widgetList<Text>(find.descendant(of: card, matching: find.byType(Text)))
      .map((text) => text.data)
      .toList();
  return values.first!;
}

String _rangeLabelText(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((text) => text.data)
    .whereType<String>()
    .firstWhere((data) => data.contains(' - '));

/// 指定日期热力格的 Tooltip（日期 + 条数），用于校验每日计数。
Finder _cellTooltip(String dayLabel, String countText) =>
    find.byWidgetPredicate(
      (widget) =>
          widget is Tooltip &&
          widget.message != null &&
          widget.message!.startsWith(dayLabel) &&
          widget.message!.contains(countText),
    );

DateTime _day(DateTime date) => DateTime(date.year, date.month, date.day);

/// 区间内各活跃档位的青瓷印泥配色（与 `heatmap.dart` 色阶保持一致）。
/// 档位由「当日条数 / 区间内单日峰值」决定，这里固定峰值 = 8：
/// 0 条 → 档 0，1 条 → 档 1，2 条 → 档 2，4 条 → 档 3，8 条 → 档 4。
const _lightLevelColors = <Color>[
  Color(0xFFEAE7DE),
  Color(0xFFD0ECE2),
  Color(0xFF96D4BF),
  Color(0xFF54B396),
  Color(0xFF2C9678),
];

const _darkLevelColors = <Color>[
  Color(0xFF232927),
  Color(0xFF1A3A30),
  Color(0xFF225747),
  Color(0xFF2E7E66),
  Color(0xFF5DB79F),
];

/// 取指定日期热力格的底色装饰；格子最外层的 DecoratedBox 才是填充本体。
BoxDecoration _cellDecoration(
  WidgetTester tester,
  String dayLabel,
  String countText,
) {
  final tooltip = _cellTooltip(dayLabel, countText);
  expect(tooltip, findsOneWidget);
  final boxes = find.descendant(
    of: tooltip,
    matching: find.byType(DecoratedBox),
  );
  expect(boxes, findsWidgets);
  return tester.widget<DecoratedBox>(boxes.first).decoration as BoxDecoration;
}

/// 热力格落到最底部时真正可见的填充色：有渐变时由最末色标决定，
/// 一旦末色标是透明的，格子底色就被透明渐变冲淡成纸白。
Color _cellResolvedFill(BoxDecoration decoration) {
  final gradient = decoration.gradient;
  if (gradient is LinearGradient) {
    return gradient.colors.last;
  }
  final color = decoration.color;
  expect(color, isNotNull, reason: '热力格必须渲染出可见底色');
  return color!;
}

Note _note({
  required String id,
  required String content,
  required DateTime createdAt,
  required List<String> tags,
}) =>
    Note(
      id: id,
      content: content,
      createdAt: createdAt,
      updatedAt: createdAt,
      tags: tags,
    );

void main() {
  late DateTime today;

  setUp(() {
    today = _day(DateTime.now());
  });

  List<Note> sampleNotes() => [
        _note(
          id: 'a',
          content: '今天笔记一。',
          createdAt: today,
          tags: const ['t1', 't2'],
        ),
        _note(
          id: 'b',
          content: 'Today，第二篇',
          createdAt: today,
          tags: const ['t2', 't3'],
        ),
        _note(
          id: 'c',
          content: '昨天',
          createdAt: DateTime(today.year, today.month, today.day - 1),
          tags: const ['old'],
        ),
        _note(
          id: 'd',
          content: '上个月',
          createdAt: DateTime(today.year, today.month - 1, 15),
          tags: const ['old'],
        ),
        _note(
          id: 'e',
          content: '去年',
          createdAt: DateTime(today.year - 1, today.month, 3),
          tags: const ['old'],
        ),
        _note(
          id: 'f',
          content: '两年前',
          createdAt: DateTime(today.year - 2, today.month, 5),
          tags: const ['old'],
        ),
      ];

  testWidgets('HM-01 单次构建至多遍历一遍笔记（原实现约 7 遍）', (tester) async {
    final notes = sampleNotes();
    final counted = _CountingNotes(notes);

    await _pumpHeatmap(tester, counted);

    // 指标口径与重构前一致：
    // 总字数 = 原始 content 长度之和；记录天数 = 唯一创建日；
    // 今日字数只算纯文字（去掉标点）；活跃标签跨当天笔记去重。
    final totalWords = notes.fold(0, (sum, note) => sum + note.content.length);
    expect(_statValue(tester, '总字数'), totalWords.toString());
    expect(_statValue(tester, '记录天数'), '5');
    expect(_statValue(tester, '今日字数'), '13'); // 今天笔记一(5) + Today第二篇(8)
    expect(_statValue(tester, '新增笔记'), '2');
    expect(_statValue(tester, '新增标签'), '3'); // t1 / t2 / t3

    final reads = await _measureSingleBuild(tester, counted);
    expect(reads, greaterThan(0));
    expect(
      reads,
      lessThanOrEqualTo(notes.length),
      reason: '单次构建只允许遍历一遍笔记列表，实际读取 $reads 次',
    );
  });

  testWidgets('HM-02 翻月只走一遍数据，且历史统计不随之变化', (tester) async {
    final notes = sampleNotes();
    final counted = _CountingNotes(notes);

    await _pumpHeatmap(tester, counted);
    final firstPageLabel = _rangeLabelText(tester);
    expect(firstPageLabel, contains('${today.year}年'));

    // 首页窗口 = 当前月 + 前两个月：上个月 15 号那条应在页内
    final previousMonth = DateTime(today.year, today.month - 1, 15);
    final previousLabel = DateFormat('yyyy年MM月dd日').format(previousMonth);
    expect(_cellTooltip(previousLabel, '1 条笔记'), findsOneWidget);

    counted.resetReads();
    await tester.tap(find.byIcon(Icons.chevron_left));
    await tester.pump();
    final flipReads = counted.reads;

    expect(_rangeLabelText(tester), isNot(firstPageLabel));
    // 统计口径是全局的，翻月不该改变总字数/记录天数
    final totalWords = notes.fold(0, (sum, note) => sum + note.content.length);
    expect(_statValue(tester, '总字数'), totalWords.toString());
    expect(_statValue(tester, '记录天数'), '5');
    expect(
      flipReads,
      lessThanOrEqualTo(notes.length),
      reason: '翻月重建也只允许遍历一遍，实际读取 $flipReads 次',
    );

    // 上一页窗口 = 前 3 个月：上个月那条应移出页面，窗口内新日期渲染为空
    expect(_cellTooltip(previousLabel, '1 条笔记'), findsNothing);
    final outsideMonth = DateTime(today.year, today.month - 3, 15);
    final outsideLabel = DateFormat('yyyy年MM月dd日').format(outsideMonth);
    expect(_cellTooltip(outsideLabel, '0 条笔记'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pump();
    expect(_rangeLabelText(tester), firstPageLabel);
    expect(_cellTooltip(previousLabel, '1 条笔记'), findsOneWidget);
  });

  testWidgets('HM-03 同日多条笔记与今日指标口径', (tester) async {
    // 同日两条：热力格 = 2；今日字数 = 纯文字；标签去重
    final notes = [
      _note(
        id: 'x',
        content: '`代码`你好，世界！',
        createdAt: today,
        tags: const ['t1', 't2'],
      ),
      _note(
        id: 'y',
        content: 'ab',
        createdAt: today,
        tags: const ['t2', 't3'],
      ),
    ];

    final counted = _CountingNotes(notes);
    await _pumpHeatmap(tester, counted);

    expect(_statValue(tester, '总字数'), '12');
    expect(_statValue(tester, '记录天数'), '1');
    expect(_statValue(tester, '今日字数'), '6'); // 你好世界(4) + ab(2)
    expect(_statValue(tester, '新增笔记'), '2');
    expect(_statValue(tester, '新增标签'), '3');

    final label = DateFormat('yyyy年MM月dd日').format(today);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Tooltip &&
            widget.message != null &&
            widget.message!.startsWith(label) &&
            widget.message!.contains('2 条笔记'),
      ),
      findsOneWidget,
    );

    final reads = await _measureSingleBuild(tester, counted);
    expect(reads, lessThanOrEqualTo(notes.length));
  });

  testWidgets('HM-04 同长度不同数据不残留旧统计（含原地替换元素）', (tester) async {
    final first = [
      _note(id: '1', content: 'aa', createdAt: today, tags: const []),
      _note(id: '2', content: 'bb', createdAt: today, tags: const []),
      _note(id: '3', content: 'cc', createdAt: today, tags: const []),
    ];
    final counted = _CountingNotes(first);

    await _pumpHeatmap(tester, counted);
    expect(_statValue(tester, '总字数'), '6');

    // 同长度、全新列表实例
    final second = [
      _note(id: '1', content: 'aaaa', createdAt: today, tags: const []),
      _note(id: '2', content: 'bbbb', createdAt: today, tags: const []),
      _note(id: '3', content: 'cccc', createdAt: today, tags: const []),
    ];
    await _pumpHeatmap(tester, _CountingNotes(second));
    expect(_statValue(tester, '总字数'), '12');

    // 同长度、原地替换元素（可变 list 情形，不能读到陈旧数据）
    counted[0] = _note(
      id: '1',
      content: 'aaaaa',
      createdAt: today,
      tags: const [],
    );
    final reads = await _measureSingleBuild(tester, counted);
    expect(_statValue(tester, '总字数'), '9');
    expect(_statValue(tester, '记录天数'), '1');
    expect(reads, lessThanOrEqualTo(counted.length));
  });

  testWidgets('HM-05 翻到跨年区间仍能定位历史笔记', (tester) async {
    final notes = sampleNotes();
    final counted = _CountingNotes(notes);

    await _pumpHeatmap(tester, counted);
    // 每页 3 个自然月，去年同月需要翻 4 页
    for (var i = 0; i < 4; i++) {
      final before = counted.reads;
      await tester.tap(find.byIcon(Icons.chevron_left));
      await tester.pump();
      expect(counted.reads - before, lessThanOrEqualTo(notes.length));
    }

    final lastYear = DateTime(today.year - 1, today.month, 3);
    final label = DateFormat('yyyy年MM月dd日').format(lastYear);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Tooltip &&
            widget.message != null &&
            widget.message!.startsWith(label) &&
            widget.message!.contains('1 条笔记'),
      ),
      findsOneWidget,
    );
    // 全局统计不受翻页影响
    expect(_statValue(tester, '记录天数'), '5');
    expect(tester.takeException(), isNull);
  });

  testWidgets('HM-06 深色主题下统计与单遍上限保持一致', (tester) async {
    final notes = sampleNotes();
    final counted = _CountingNotes(notes);

    await _pumpHeatmap(tester, counted, brightness: Brightness.dark);

    expect(_statValue(tester, '今日字数'), '13');
    final reads = await _measureSingleBuild(
      tester,
      counted,
      brightness: Brightness.dark,
    );
    expect(reads, lessThanOrEqualTo(notes.length));
    expect(tester.takeException(), isNull);
  });

  testWidgets('HM-07 末周越界淡格的 Tooltip 不暴露区间外条数', (tester) async {
    // 区间末尾不是周日时，最后一列会向右溢出到区间外的日期；这些格子必须
    // 始终是「无活动」（0 条），不能把区间外的真实笔记数泄漏到淡格上。
    // 末页末尾 = 当前月往前 p*3 个月的月末，逐页找第一个非周日，
    // 不依赖「今天恰好是某一天」。
    DateTime? rangeEnd;
    var pages = 0;
    for (var p = 1; p <= 6; p++) {
      final candidate = DateTime(today.year, today.month - p * 3 + 1, 0);
      if (candidate.weekday != DateTime.sunday) {
        rangeEnd = _day(candidate);
        pages = p;
        break;
      }
    }
    expect(rangeEnd, isNotNull, reason: '6 页内必然出现末周溢出的历史区间');

    // 区间外但仍在网格里的那一天（末周溢出的第一格）
    final outside = rangeEnd!.add(const Duration(days: 1));
    // 同一区间的整月内日期，保证落在区间内且带数据
    final singleDay = DateTime(rangeEnd.year, rangeEnd.month);
    final doubleDay = DateTime(rangeEnd.year, rangeEnd.month, 2);

    final notes = [
      _note(
        id: 'outside',
        content: '区间外的一条',
        createdAt: outside,
        tags: const ['out'],
      ),
      _note(
        id: 'single',
        content: '区间内一条',
        createdAt: singleDay,
        tags: const [],
      ),
      _note(
        id: 'double-a',
        content: 'aa',
        createdAt: doubleDay,
        tags: const [],
      ),
      _note(
        id: 'double-b',
        content: 'bb',
        createdAt: doubleDay,
        tags: const [],
      ),
    ];

    await _pumpHeatmap(tester, notes);
    for (var i = 0; i < pages; i++) {
      await tester.tap(find.byIcon(Icons.chevron_left));
      await tester.pump();
    }

    final label = DateFormat('yyyy年MM月dd日');
    // 越界淡格：格子仍渲染（Tooltip 存在），但条数回落为 0
    expect(_cellTooltip(label.format(outside), '0 条笔记'), findsOneWidget);
    expect(_cellTooltip(label.format(outside), '1 条笔记'), findsNothing);
    // 区间内的格子照常显示真实条数
    expect(_cellTooltip(label.format(singleDay), '1 条笔记'), findsOneWidget);
    expect(_cellTooltip(label.format(doubleDay), '2 条笔记'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('HM-08 轻触方格查看当日详情，再点 / 翻页收起，越界淡格不可选', (tester) async {
    final notes = [
      _note(id: 'a', content: '今天一', createdAt: today, tags: const []),
      _note(id: 'b', content: '今天二', createdAt: today, tags: const []),
    ];
    final label = DateFormat('yyyy年MM月dd日');
    final todayLabel = label.format(today);

    await _pumpHeatmap(tester, notes);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.close), findsNothing);

    // 轻触有笔记的格子：底部图例切换为当日详情胶囊
    await tester.tap(_cellTooltip(todayLabel, '2 条笔记'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.close), findsOneWidget);
    expect(find.text(todayLabel), findsOneWidget);
    expect(find.text('2 条笔记'), findsOneWidget);

    // 再次点击同格：收起选中态
    await tester.tap(_cellTooltip(todayLabel, '2 条笔记'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.close), findsNothing);

    // 选中后翻页：自动清空
    await tester.tap(_cellTooltip(todayLabel, '2 条笔记'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.close), findsOneWidget);
    await tester.tap(find.byIcon(Icons.chevron_left));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.close), findsNothing);

    // 回今天，让后面的越界淡格检查从第 0 页开始（Heatmap State 在
    // 同型重新 pumpWidget 时会复用，_pageOffset 不会自动归零）。
    await tester.tap(find.text('今'));
    await tester.pumpAndSettle();
    expect(find.text('今'), findsNothing);

    // 末周越界淡格：渲染 Tooltip 但点击不触发选中
    DateTime? rangeEnd;
    var pages = 0;
    for (var p = 1; p <= 6; p++) {
      final candidate = DateTime(today.year, today.month - p * 3 + 1, 0);
      if (candidate.weekday != DateTime.sunday) {
        rangeEnd = _day(candidate);
        pages = p;
        break;
      }
    }
    expect(rangeEnd, isNotNull, reason: '6 页内必然出现末周溢出的历史区间');
    final outside = rangeEnd!.add(const Duration(days: 1));

    await _pumpHeatmap(tester, [
      _note(id: 'o', content: '区间外', createdAt: outside, tags: const []),
      _note(
        id: 'i',
        content: '区间内',
        createdAt: DateTime(rangeEnd.year, rangeEnd.month),
        tags: const [],
      ),
    ]);
    await tester.pumpAndSettle();
    for (var i = 0; i < pages; i++) {
      await tester.tap(find.byIcon(Icons.chevron_left));
      await tester.pumpAndSettle();
    }

    await tester.tap(_cellTooltip(label.format(outside), '0 条笔记'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.close), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('HM-09 向历史翻页后出现「今」胶囊，一点回到当前区间', (tester) async {
    final notes = sampleNotes();
    final counted = _CountingNotes(notes);

    await _pumpHeatmap(tester, counted);
    final firstPageLabel = _rangeLabelText(tester);
    expect(find.text('今'), findsNothing);

    counted.resetReads();
    await tester.tap(find.byIcon(Icons.chevron_left));
    await tester.pump();
    expect(find.text('今'), findsOneWidget);
    expect(_rangeLabelText(tester), isNot(firstPageLabel));
    expect(
      counted.reads,
      lessThanOrEqualTo(notes.length),
      reason: '历史页重建也只允许遍历一遍，实际读取 ${counted.reads} 次',
    );

    // 一键回到最近区间，且仍然只读一遍
    counted.resetReads();
    await tester.tap(find.text('今'));
    await tester.pump();
    expect(_rangeLabelText(tester), firstPageLabel);
    expect(find.text('今'), findsNothing);
    expect(
      counted.reads,
      lessThanOrEqualTo(notes.length),
      reason: '回今天重建也只允许遍历一遍，实际读取 ${counted.reads} 次',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('HM-10 减弱动效 + 260dp 窄屏亮暗主题无溢出，动画帧不重读笔记', (tester) async {
    final notes = sampleNotes();

    // 关闭动效 + 窄屏：亮 / 暗两套主题都必须正常渲染、无溢出异常
    for (final brightness in const [Brightness.light, Brightness.dark]) {
      final counted = _CountingNotes(notes);
      await tester.pumpWidget(
        _wrapNarrow(
          Heatmap(notes: counted),
          brightness: brightness,
          disableAnimations: true,
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.chevron_left), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);

      counted.resetReads();
      await tester.pumpWidget(
        _wrapNarrow(
          Heatmap(notes: counted),
          brightness: brightness,
          disableAnimations: true,
        ),
      );
      expect(
        counted.reads,
        lessThanOrEqualTo(notes.length),
        reason: '单次构建只允许遍历一遍笔记列表，实际读取 ${counted.reads} 次',
      );
    }

    // 动效开启时：水墨入场动画帧不得触发外层 build 重新读笔记。
    // 主题切换本身会跑一段 AnimatedTheme（会合法地重建一次子树），所以先等
    // 全部动效落稳，再用翻页重新拉起晕染，只测纯动画帧。
    final counted = _CountingNotes(notes);
    await tester.pumpWidget(_wrap(Heatmap(notes: counted)));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.chevron_left));
    await tester.pump();
    counted.resetReads();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(
      counted.reads,
      0,
      reason: '翻页晕染动画帧不得重新遍历笔记，实际读取 ${counted.reads} 次',
    );
    await tester.pumpAndSettle();
    expect(counted.reads, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('HM-11 亮 / 深色主题下 Level 0–4 热力格呈现真实底色', (tester) async {
    // 区间内单日峰值 = 8，覆盖 0 / 1 / 2 / 3 / 4 全部档位。
    final dates = <int, DateTime>{
      0: DateTime(today.year, today.month - 2, 18),
      1: DateTime(today.year, today.month - 2, 10),
      2: DateTime(today.year, today.month - 2, 12),
      3: DateTime(today.year, today.month - 2, 14),
      4: DateTime(today.year, today.month - 2, 16),
    };
    final counts = <int, int>{0: 0, 1: 1, 2: 2, 3: 4, 4: 8};
    final notes = <Note>[
      for (final level in [1, 2, 3, 4])
        for (var i = 0; i < counts[level]!; i++)
          _note(
            id: 'l$level-$i',
            content: 'a',
            createdAt: dates[level]!,
            tags: const [],
          ),
    ];
    final label = DateFormat('yyyy年MM月dd日');

    for (final brightness in const [Brightness.light, Brightness.dark]) {
      final palette =
          brightness == Brightness.light ? _lightLevelColors : _darkLevelColors;
      await tester.pumpWidget(
        _wrap(Heatmap(notes: notes), brightness: brightness),
      );
      await tester.pumpAndSettle();

      for (final level in [0, 1, 2, 3, 4]) {
        final dayLabel = label.format(dates[level]!);
        final countText = '${counts[level]} 条笔记';
        final decoration = _cellDecoration(tester, dayLabel, countText);
        final fill = _cellResolvedFill(decoration);

        expect(
          fill,
          palette[level],
          reason: '$brightness 下 $dayLabel（Level $level）底色被透明渐变冲淡 / 变白',
        );
        expect(
          fill.a,
          1.0,
          reason: '$brightness 下 $dayLabel（Level $level）底色不透明度必须为 1',
        );
        if (decoration.gradient != null) {
          // `color` 与 `gradient` 同时设置时 Flutter 会忽略 `color`：
          // 只在渐变里叠极轻顶部柔光，必须把 `color` 置 null，不留无效属性。
          expect(
            decoration.color,
            isNull,
            reason: '$brightness 下 $dayLabel 不应同时设置 color 与 gradient',
          );
        }
      }
    }
    expect(tester.takeException(), isNull);
  });
}
