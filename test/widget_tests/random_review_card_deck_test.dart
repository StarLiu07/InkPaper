// ============================================================
// 🃏 随机回顾 · 堆叠卡片测试
//
// 锁定牌堆的可观察契约：年龄胶囊的档位边界、首屏三层叠放、左滑翻到下一张 /
// 右滑撤销上一页（含短距离 fling 与首张无历史）、不足阈值回弹、控制器首尾
// 边界、完成态的两个出口与右滑回末张、长文本内部滚动与双主题无溢出、删除
// 当前笔记后的下标夹紧，以及页面侧首帧状态与删末卡。
// ============================================================

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/config/app_config.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/random_review_screen.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/tag_utils.dart' as tag_utils;
import 'package:inkpaper/widgets/random_review_card_deck.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

Note _note(
  String id,
  String content, {
  DateTime? createdAt,
  bool isPinned = false,
  List<String> tags = const <String>[],
}) {
  final time = createdAt ?? DateTime(2026, 1, 1, 9);
  return Note(
    id: id,
    content: content,
    createdAt: time,
    updatedAt: time,
    isPinned: isPinned,
    tags: tags,
  );
}

/// 测试用宿主：把牌堆放在可交互的页面里，并暴露控制器与回调计数。
class _DeckHarness extends StatefulWidget {
  const _DeckHarness({required this.notes});

  final List<Note> notes;

  @override
  State<_DeckHarness> createState() => _DeckHarnessState();
}

class _DeckHarnessState extends State<_DeckHarness> {
  late final List<Note> notes = List<Note>.of(widget.notes);
  final RandomReviewDeckController controller = RandomReviewDeckController();
  final List<String> opened = <String>[];
  int restartCount = 0;
  int shuffleCount = 0;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  /// 模拟「删除当前这张」：父级把这条从批次里摘掉，并像页面一样同步下标。
  void deleteCurrent() {
    setState(() {
      if (controller.index < notes.length) {
        notes.removeAt(controller.index);
      }
      controller.syncBatch(length: notes.length);
    });
  }

  @override
  Widget build(BuildContext context) {
    return RandomReviewCardDeck(
      notes: notes,
      controller: controller,
      onOpenNote: (note) => opened.add(note.id),
      onDeleteNote: (note) => deleteCurrent(),
      onNoteUpdated: (_) {},
      onRestart: () {
        restartCount++;
        controller.reset();
      },
      onShuffle: () => shuffleCount++,
    );
  }
}

Future<_DeckHarnessState> _pumpDeck(
  WidgetTester tester,
  List<Note> notes, {
  bool dark = false,
  Size viewSize = const Size(390, 720),
}) async {
  tester.view.physicalSize = viewSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>(
      create: (_) => AppProvider(),
      child: MaterialApp(
        theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
        home: Scaffold(body: _DeckHarness(notes: notes)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tester.state<_DeckHarnessState>(find.byType(_DeckHarness));
}

/// 在牌堆中心做一次水平拖拽；[step] 决定松手时的速度。
Future<void> _dragDeck(
  WidgetTester tester,
  double dx, {
  int steps = 10,
  Duration step = const Duration(milliseconds: 16),
}) async {
  final center = tester.getCenter(find.byType(RandomReviewCardDeck));
  final gesture = await tester.startGesture(center);
  for (var i = 0; i < steps; i++) {
    await gesture.moveBy(Offset(dx / steps, 0));
    await tester.pump(step);
  }
  await gesture.up();
  await tester.pumpAndSettle();
}

/// 通过控制器切卡并等动画播完（不能直接 await：动画要靠 pump 推进）。
Future<void> _swipeNext(WidgetTester tester, _DeckHarnessState state) async {
  final future = state.controller.swipeNext();
  await tester.pumpAndSettle();
  await future;
}

/// 真实 [RandomReviewScreen] 用的最小数据库：随机回顾只读全量、软删一条。
class _ReviewDatabase implements DatabaseService {
  _ReviewDatabase(Iterable<Note> notes) {
    for (final note in notes) {
      _notes[note.id] = note;
    }
  }

  final Map<String, Note> _notes = <String, Note>{};

  /// 与生产同口径：存储标签非空，或正文里有有效 `#标签`。
  static bool _hasAnyTag(Note note) =>
      note.tags.any((tag) => tag.trim().isNotEmpty) ||
      tag_utils.tagMatchesOutsideUrls(note.content).isNotEmpty;

  @override
  Future<List<Note>> getNotes() async {
    throw StateError(
      '随机回顾不应整库构造 Note：走 getRandomReviewCandidates',
    );
  }

  @override
  Future<List<RandomReviewCandidate>> getRandomReviewCandidates({
    bool includeTagFields = false,
    DatabaseExecutor? executor,
  }) async =>
      [
        for (final note in _notes.values)
          if (note.isNormal && _hasAnyTag(note))
            RandomReviewCandidate(
              id: note.id,
              displayTime: note.displayTime,
              content: includeTagFields ? note.content : null,
              tags: includeTagFields ? note.tags : const <String>[],
              hasTags: true,
            ),
      ];

  @override
  Future<List<Note>> getNotesByIds(
    Iterable<String> ids, {
    DatabaseExecutor? executor,
  }) async =>
      [
        for (final id in ids)
          if (_notes[id] != null) _notes[id]!,
      ];

  @override
  Future<Note?> getNoteById(String id) async => _notes[id];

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
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 真实 `AppProvider`：删除链路走生产实现，只把数据库换成内存实现。
class _ReviewProvider extends AppProvider {
  _ReviewProvider(this._database) : super(databaseService: _database);

  final _ReviewDatabase _database;

  @override
  bool get isInitialized => true;

  @override
  List<Note> get notes => <Note>[];

  @override
  int get loadedNotesCount => 0;

  @override
  int get totalNotesCount => _database._notes.length;

  @override
  bool get hasMoreData => false;

  @override
  Future<List<Note>> loadNotesOnThisDay({
    DateTime? today,
    bool forceRefresh = false,
  }) async =>
      const <Note>[];
}

/// 挂载真实页面，等首批抽签落地。
Future<void> _pumpReviewScreen(WidgetTester tester, List<Note> notes) async {
  tester.view.physicalSize = const Size(1200, 2200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final provider = _ReviewProvider(_ReviewDatabase(notes));
  addTearDown(provider.dispose);

  final router = GoRouter(
    initialLocation: '/',
    routes: <RouteBase>[
      GoRoute(path: '/', builder: (_, __) => const RandomReviewScreen()),
    ],
  );
  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>.value(
      value: provider,
      child: MaterialApp.router(
        theme: AppTheme.lightTheme(),
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      AppConfig.prefKeyFirstLaunch: false,
    });
  });

  group('RRD-A formatReviewAgeLabel', () {
    // 固定「今天」，所有断言都在它上面偏移，跑多久都不会漂。
    final now = DateTime(2026, 11, 17, 15, 30);

    String label(DateTime time) => formatReviewAgeLabel(time, now: now);

    test('RRD-A01 当天与「未来」脏数据都算今天', () {
      expect(label(DateTime(2026, 11, 17, 8)), '今天');
      expect(label(DateTime(2026, 11, 17, 23, 59)), '今天');
    });

    test('RRD-A02 只按字段值比较，不做 toLocal 偏移', () {
      // Memos 的伪 UTC 数据：字段值就是发布者的挂钟时间。
      expect(label(DateTime.utc(2026, 11, 17, 8)), '今天');
    });

    test('RRD-A03 30 天以内按天说', () {
      expect(label(DateTime(2026, 11, 16, 23)), '1 天前');
      expect(label(DateTime(2026, 11, 10)), '7 天前');
      expect(label(DateTime(2026, 10, 19)), '29 天前');
    });

    test('RRD-A04 满 30 天进位到月，满 365 天进位到年', () {
      expect(label(DateTime(2026, 10, 18)), '1 个月前');
      expect(label(DateTime(2026)), '10 个月前');
      expect(label(DateTime(2025, 11, 18)), '11 个月前');
      expect(label(DateTime(2025, 11, 17)), '1 年前');
      expect(label(DateTime(2023, 11, 17)), '3 年前');
    });
  });

  group('RRD-B 首屏与手势', () {
    final notes = <Note>[
      _note('a', '第一条正文'),
      _note('b', '第二条正文'),
      _note('c', '第三条正文'),
      _note('d', '第四条正文'),
      _note('e', '第五条正文'),
    ];

    testWidgets('RRD-B01 首屏只渲染前 3 层，顶层显示第一条', (tester) async {
      final state = await _pumpDeck(tester, notes);

      expect(state.controller.index, 0);
      expect(
        find.byKey(const ValueKey<String>('random_review_card_a')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('random_review_card_b')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('random_review_card_c')),
        findsOneWidget,
      );
      // 第 4、5 条不该被挂到树上。
      expect(
        find.byKey(const ValueKey<String>('random_review_card_d')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('random_review_card_e')),
        findsNothing,
      );
      expect(find.text('第一条正文', findRichText: true), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RRD-B01b 后两张的错位、缩放与微倾符合方案 C 几何', (tester) async {
      await _pumpDeck(tester, notes);

      List<Transform> transformsOf(String id) => tester
          .widgetList<Transform>(
            find.ancestor(
              of: find.byKey(ValueKey<String>('random_review_card_$id')),
              matching: find.byType(Transform),
            ),
          )
          .take(3)
          .toList();

      // 由内到外：scale → rotate → translate；缩放与微倾都绕底边中点。
      final second = transformsOf('b');
      expect(second, hasLength(3));
      expect(second[0].alignment, Alignment.bottomCenter);
      expect(second[0].transform.storage[0], closeTo(0.95, 0.0001));
      expect(second[1].alignment, Alignment.bottomCenter);
      expect(
        math.atan2(
          second[1].transform.storage[1],
          second[1].transform.storage[0],
        ),
        closeTo(1.85 * math.pi / 180, 0.0001),
      );
      expect(second[2].transform.storage[12], closeTo(6, 0.0001));
      expect(second[2].transform.storage[13], closeTo(12, 0.0001));

      final third = transformsOf('c');
      expect(third, hasLength(3));
      expect(third[0].alignment, Alignment.bottomCenter);
      expect(third[0].transform.storage[0], closeTo(0.90, 0.0001));
      expect(third[1].alignment, Alignment.bottomCenter);
      expect(
        math.atan2(
          third[1].transform.storage[1],
          third[1].transform.storage[0],
        ),
        closeTo(-2.2 * math.pi / 180, 0.0001),
      );
      expect(third[2].transform.storage[12], closeTo(-7, 0.0001));
      expect(third[2].transform.storage[13], closeTo(23, 0.0001));
    });

    testWidgets('RRD-B01c 矮屏与高屏静止态都露出后两张的底边与左右角', (tester) async {
      for (final size in const <Size>[Size(360, 560), Size(390, 844)]) {
        await _pumpDeck(tester, notes, viewSize: size);

        Finder card(String id) =>
            find.byKey(ValueKey<String>('random_review_card_$id'));

        // 底边中线（旋转绕底边中点，两底角中点即真实底边位置）严格逐层下移。
        double bottomCenterY(String id) =>
            (tester.getBottomLeft(card(id)).dy +
                tester.getBottomRight(card(id)).dy) /
            2;
        final topBottom = bottomCenterY('a');
        expect(
          bottomCenterY('b'),
          greaterThan(topBottom),
          reason: '$size 下第 2 张底边应当露在第 1 张之下',
        );
        expect(
          bottomCenterY('c'),
          greaterThan(bottomCenterY('b')),
          reason: '$size 下第 3 张底边应当露在第 2 张之下',
        );

        // 微倾方向：第 2 张右角、第 3 张左角额外下沉；后两张任何底角都不高过顶层。
        expect(
          tester.getBottomRight(card('b')).dy,
          greaterThan(tester.getBottomRight(card('a')).dy),
          reason: '$size 下第 2 张右侧底角应当露出',
        );
        expect(
          tester.getBottomLeft(card('c')).dy,
          greaterThan(tester.getBottomLeft(card('b')).dy),
          reason: '$size 下第 3 张左侧底角应当露出',
        );
        for (final id in const <String>['b', 'c']) {
          expect(
            tester.getBottomLeft(card(id)).dy,
            greaterThan(topBottom),
            reason: '$size 下第 $id 层左侧底角不得被顶层盖住',
          );
          expect(
            tester.getBottomRight(card(id)).dy,
            greaterThan(topBottom),
            reason: '$size 下第 $id 层右侧底角不得被顶层盖住',
          );
        }

        // 左右错落：第 2 张偏右，第 3 张偏左。
        expect(
          tester.getCenter(card('b')).dx,
          greaterThan(tester.getCenter(card('a')).dx),
          reason: '$size 下第 2 张应当偏右',
        );
        expect(
          tester.getCenter(card('c')).dx,
          lessThan(tester.getCenter(card('b')).dx),
          reason: '$size 下第 3 张应当偏左',
        );
        expect(
          tester.getCenter(card('c')).dx,
          lessThan(tester.getCenter(card('a')).dx),
          reason: '$size 下第 3 张应当偏左',
        );
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('RRD-B01d 背卡静止不留半截正文，拖拽时下一张淡入扶正', (tester) async {
      final state = await _pumpDeck(tester, notes);

      Finder card(String id) =>
          find.byKey(ValueKey<String>('random_review_card_$id'));
      Finder fade(String id) => find.byKey(
            ValueKey<String>('random_review_card_content_fade_$id'),
          );
      double fadeOf(String id) => tester.widget<Opacity>(fade(id)).opacity;

      expect(fadeOf('b'), 0.0, reason: '静止时第 2 张正文必须完全隐藏');
      expect(fadeOf('c'), 0.0, reason: '静止时第 3 张正文必须完全隐藏');
      expect(fade('a'), findsNothing, reason: '顶层正文始终可见，不包淡入层');

      final topBefore = tester.getCenter(card('a'));
      final topBoxBefore = tester.getTopLeft(card('a'));
      final secondBefore = tester.getCenter(card('b'));
      final secondBottomBefore = tester.getBottomLeft(card('b')).dy;
      final cardWidth = tester.getSize(card('a')).width;

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(RandomReviewCardDeck)),
      );
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(Offset(-cardWidth * 0.5 / 10, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }

      final secondAfter = tester.getCenter(card('b'));
      final secondBottomAfter = tester.getBottomLeft(card('b')).dy;
      expect(state.controller.index, 0, reason: '拖拽中途还没切卡');
      expect(
        secondAfter.dx,
        lessThan(secondBefore.dx),
        reason: '左拖时第 2 张向左扶正',
      );
      expect(
        (secondAfter.dx - topBefore.dx).abs(),
        lessThan((secondBefore.dx - topBefore.dx).abs()),
        reason: '第 2 张应该向顶层位置平滑逼近',
      );
      expect(
        secondBottomAfter,
        lessThan(secondBottomBefore),
        reason: '第 2 张应该向上抬升',
      );
      expect(
        fadeOf('b'),
        greaterThan(0.0),
        reason: '一拖动，下一张正文就该开始淡入',
      );
      expect(tester.takeException(), isNull);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(state.controller.index, 1, reason: '拖过阈值后正常切到下一张');
      expect(find.text('第二条正文', findRichText: true), findsOneWidget);
      // 切卡瞬间第 2 张已经插值到顶层位姿，换下标后落点不得跳变。
      expect(tester.getTopLeft(card('b')).dx, closeTo(topBoxBefore.dx, 0.5));
      expect(tester.getTopLeft(card('b')).dy, closeTo(topBoxBefore.dy, 0.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('RRD-B02 左滑切到下一张，拖过阈值时浮出提示胶囊', (tester) async {
      final state = await _pumpDeck(tester, notes);
      final center = tester.getCenter(find.byType(RandomReviewCardDeck));
      final gesture = await tester.startGesture(center);
      // 分多步移动：手势识别器会把手势起点的位移当作 slop 丢掉。
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(const Offset(-20, 0));
        await tester.pump();
      }
      expect(find.text('← 松手切下一张'), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();

      expect(state.controller.index, 1);
      expect(find.text('第二条正文', findRichText: true), findsOneWidget);
    });

    testWidgets('RRD-B03 左滑翻到下一张后右滑撤销，回到上一张', (tester) async {
      final state = await _pumpDeck(tester, notes);
      await _dragDeck(tester, -220);
      expect(state.controller.index, 1);
      expect(find.text('第二条正文', findRichText: true), findsOneWidget);

      await _dragDeck(tester, 220);
      expect(state.controller.index, 0);
      expect(find.text('第一条正文', findRichText: true), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RRD-B03b 首张右滑只归位：不推进也不浮出撤销胶囊', (tester) async {
      final state = await _pumpDeck(tester, notes);
      final center = tester.getCenter(find.byType(RandomReviewCardDeck));
      final gesture = await tester.startGesture(center);
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(const Offset(20, 0));
        await tester.pump();
      }
      expect(find.text('松手回到上一张 →'), findsNothing);
      await gesture.up();
      await tester.pumpAndSettle();

      expect(state.controller.index, 0);
      expect(find.text('第一条正文', findRichText: true), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RRD-B03c 有上一张时右拖浮出撤销提示，松手回到上一张', (tester) async {
      final state = await _pumpDeck(tester, notes);
      await _dragDeck(tester, -220);
      expect(state.controller.index, 1);

      final center = tester.getCenter(find.byType(RandomReviewCardDeck));
      final gesture = await tester.startGesture(center);
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(const Offset(20, 0));
        await tester.pump();
      }
      expect(find.text('松手回到上一张 →'), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();

      expect(state.controller.index, 0);
      expect(find.text('第一条正文', findRichText: true), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RRD-B03d 右滑短距离 fling 靠速度撤销', (tester) async {
      final state = await _pumpDeck(tester, notes);
      await _dragDeck(tester, -220);
      expect(state.controller.index, 1);

      // 80px 不到卡宽 25%（390 * 0.25 = 97.5），但 1600px/s 远超 550px/s。
      await tester.fling(
        find.byType(RandomReviewCardDeck),
        const Offset(80, 0),
        1600,
      );
      await tester.pumpAndSettle();

      expect(state.controller.index, 0);
      expect(find.text('第一条正文', findRichText: true), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RRD-B04 拖拽不足阈值时回弹，不切卡', (tester) async {
      final state = await _pumpDeck(tester, notes);
      // 慢速拖 60px：既不到卡宽 25%，速度也远低于 550px/s。
      await _dragDeck(
        tester,
        -60,
        steps: 20,
        step: const Duration(milliseconds: 40),
      );

      expect(state.controller.index, 0);
      expect(
        find.byKey(const ValueKey<String>('random_review_card_a')),
        findsOneWidget,
      );
      expect(find.text('← 松手切下一张'), findsNothing);

      // 翻到第二张后，慢速右拖 60px 同样只归位：不撤销、不浮出撤销提示。
      await _dragDeck(tester, -220);
      expect(state.controller.index, 1);
      await _dragDeck(
        tester,
        60,
        steps: 20,
        step: const Duration(milliseconds: 40),
      );

      expect(state.controller.index, 1);
      expect(find.text('第二条正文', findRichText: true), findsOneWidget);
      expect(find.text('松手回到上一张 →'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RRD-B06 点击正文仍然打开笔记详情', (tester) async {
      final state = await _pumpDeck(tester, notes);
      await tester.tap(find.text('第一条正文', findRichText: true));
      await tester.pumpAndSettle();

      expect(state.opened, <String>['a']);
      expect(tester.takeException(), isNull);
    });
  });

  group('RRD-C 控制器', () {
    testWidgets('RRD-C01 swipeNext / previous / reset 与首尾边界', (tester) async {
      final state = await _pumpDeck(tester, <Note>[
        _note('a', '第一条正文'),
        _note('b', '第二条正文'),
        _note('c', '第三条正文'),
      ]);
      final controller = state.controller;

      // 首张：没有上一张，previous 是空操作。
      expect(controller.canGoPrevious, isFalse);
      final previousAtFirst = controller.previous();
      await tester.pumpAndSettle();
      await previousAtFirst;
      expect(controller.index, 0);

      await _swipeNext(tester, state);
      expect(controller.index, 1);
      expect(controller.canGoPrevious, isTrue);

      // previous 反向滑回上一张。
      final previous = controller.previous();
      await tester.pumpAndSettle();
      await previous;
      expect(controller.index, 0);

      await _swipeNext(tester, state);
      await _swipeNext(tester, state);
      expect(controller.index, 2);

      // 最后一张再翻一次进入完成态；翻完后再翻不越界。
      await _swipeNext(tester, state);
      expect(controller.index, 3);
      expect(controller.isFinished, isTrue);
      final overflow = controller.swipeNext();
      await tester.pumpAndSettle();
      await overflow;
      expect(controller.index, 3);

      controller.reset();
      await tester.pumpAndSettle();
      expect(controller.index, 0);
      expect(controller.isFinished, isFalse);
    });
  });

  group('RRD-D 完成态', () {
    testWidgets('RRD-D02 末张左滑完成本批，完成页右滑回到末张', (tester) async {
      final state = await _pumpDeck(tester, <Note>[
        _note('a', '第一条正文'),
        _note('b', '第二条正文'),
      ]);

      await _dragDeck(tester, -220);
      expect(state.controller.index, 1);
      await _dragDeck(tester, -220);
      expect(state.controller.isFinished, isTrue);
      expect(find.text('这 2 张卡片都翻完啦'), findsOneWidget);
      expect(find.text('右滑回到最后一张，或者换一批继续翻。'), findsOneWidget);

      await _dragDeck(tester, 220);
      expect(state.controller.index, 1);
      expect(find.text('第二条正文', findRichText: true), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RRD-D01 翻完后展示完成态，「重看本批」与「换一批」各自生效', (tester) async {
      final state = await _pumpDeck(tester, <Note>[
        _note('a', '第一条正文'),
        _note('b', '第二条正文'),
      ]);

      await _swipeNext(tester, state);
      await _swipeNext(tester, state);
      expect(state.controller.isFinished, isTrue);
      expect(find.text('这 2 张卡片都翻完啦'), findsOneWidget);

      await tester.tap(find.text('重看本批'));
      await tester.pumpAndSettle();
      expect(state.restartCount, 1);
      expect(state.controller.index, 0);
      expect(find.text('第一条正文', findRichText: true), findsOneWidget);

      await _swipeNext(tester, state);
      await _swipeNext(tester, state);
      await tester.tap(find.text('换一批'));
      await tester.pumpAndSettle();
      expect(state.shuffleCount, 1);
    });
  });

  group('RRD-E 内容与主题', () {
    final longContent = List<String>.generate(
      120,
      (index) => '第 $index 行长文本，用来确认卡片正文可以独立上下滚动。',
    ).join('\n');

    testWidgets('RRD-E01 长文本卡片内部可滚动', (tester) async {
      await _pumpDeck(tester, <Note>[
        _note('a', longContent),
        _note('b', '第二条正文'),
      ]);

      final topCard =
          find.byKey(const ValueKey<String>('random_review_card_a'));
      final scrollable = find.descendant(
        of: topCard,
        matching: find.byType(Scrollable),
      );
      expect(scrollable, findsOneWidget);
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.pixels, 0);

      await tester.drag(scrollable, const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(0));
      expect(tester.takeException(), isNull);
    });

    testWidgets('RRD-E02 亮色主题渲染无溢出', (tester) async {
      await _pumpDeck(tester, <Note>[
        _note('a', longContent, tags: <String>['日记', '读书', '旅行', '随笔']),
        _note('b', '第二条正文'),
      ]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RRD-E03 暗色主题渲染无溢出', (tester) async {
      await _pumpDeck(
        tester,
        <Note>[
          _note('a', longContent, tags: <String>['日记', '读书']),
          _note('b', '第二条正文'),
        ],
        dark: true,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('RRD-F 删除后的下标', () {
    testWidgets('RRD-F01 删除当前笔记后下标合法且不抛越界异常', (tester) async {
      final state = await _pumpDeck(tester, <Note>[
        _note('a', '第一条正文'),
        _note('b', '第二条正文'),
        _note('c', '第三条正文'),
      ]);

      await _swipeNext(tester, state);
      expect(state.controller.index, 1);

      state.deleteCurrent();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(state.controller.index, lessThanOrEqualTo(state.notes.length));
      expect(find.text('第三条正文', findRichText: true), findsOneWidget);
    });

    testWidgets('RRD-F02 删除最后一张后进入完成态而不是越界', (tester) async {
      final state = await _pumpDeck(tester, <Note>[
        _note('a', '第一条正文'),
        _note('b', '第二条正文'),
      ]);

      await _swipeNext(tester, state);
      expect(state.controller.index, 1);

      state.deleteCurrent();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(state.controller.isFinished, isTrue);
      expect(find.text('这 1 张卡片都翻完啦'), findsOneWidget);
    });
  });

  group('RRD-G 页面首帧与删末卡', () {
    /// 固定「一天前」的笔记：落在默认 365 天回顾窗口内，不随真实时钟漂移。
    List<Note> batchOf(int count) {
      final createdAt = DateTime.now().subtract(const Duration(days: 1));
      return <Note>[
        for (var i = 0; i < count; i++)
          _note(
            'r$i',
            '第 ${i + 1} 条正文',
            createdAt: createdAt,
            tags: const <String>['回顾'],
          ),
      ];
    }

    /// 页面已移除底部悬浮操作栏：旧按钮与提示都不能再出现。
    void expectNoBottomBar(WidgetTester tester) {
      expect(find.text('下一张 →'), findsNothing);
      expect(find.text('完成本批 →'), findsNothing);
      expect(
        find.text('左滑下一张 · 右滑上一张 · 点击卡片查看详情'),
        findsNothing,
        reason: '底栏手势提示随底栏一起移除',
      );
      expect(
        find.text('右滑回到最后一张'),
        findsNothing,
        reason: '底栏完成态提示随底栏一起移除',
      );
      for (final label in const <String>['上一张', '置顶', '编辑']) {
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Semantics &&
                (widget.properties.button ?? false) &&
                widget.properties.label == label,
            description: '底栏「$label」按钮',
          ),
          findsNothing,
          reason: '底栏「$label」按钮已移除',
        );
      }
    }

    testWidgets('RRD-G01 首批落地的那一帧就是 1/N，且页面没有底部操作栏', (tester) async {
      await _pumpReviewScreen(tester, batchOf(3));

      // 回归：牌堆控制器的条数要等子组件 initState 才填，页面首帧若按它算
      // `index >= 0` 就会误判「已翻完」——进度 N/N、按钮变「换一批」。
      expect(
        find.text('1/3'),
        findsOneWidget,
        reason: '首帧进度应当是第 1 张 / 共 3 张',
      );
      expect(find.text('3/3'), findsNothing);
      expect(find.text('换一批'), findsNothing, reason: '首帧不应出现完成态的主按钮');
      expect(find.text('这 3 张卡片都翻完啦'), findsNothing);
      expectNoBottomBar(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RRD-G03 完成态卡片保留右滑回末张，页面不再有底栏提示', (tester) async {
      await _pumpReviewScreen(tester, batchOf(2));
      final deck = tester.widget<RandomReviewCardDeck>(
        find.byType(RandomReviewCardDeck),
      );
      for (var i = 0; i < 2; i++) {
        final future = deck.controller.swipeNext();
        await tester.pumpAndSettle();
        await future;
      }
      expect(deck.controller.isFinished, isTrue);
      expect(find.text('这 2 张卡片都翻完啦'), findsOneWidget);
      expectNoBottomBar(tester);

      // 完成页右滑回到最后一张。
      await tester.fling(
        find.byType(RandomReviewCardDeck),
        const Offset(160, 0),
        1600,
      );
      await tester.pumpAndSettle();
      expect(deck.controller.index, deck.notes.length - 1);
      expect(
        find.text(deck.notes.last.content, findRichText: true),
        findsOneWidget,
        reason: '右滑回来应当显示本批实际末张的正文',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('RRD-G04 左滑切卡沿左侧飞出并更新进度', (tester) async {
      await _pumpReviewScreen(tester, batchOf(2));

      final deck = tester.widget<RandomReviewCardDeck>(
        find.byType(RandomReviewCardDeck),
      );
      final topCard = find.byKey(
        ValueKey<String>(
          'random_review_card_${deck.notes[deck.controller.index].id}',
        ),
      );
      expect(topCard, findsOneWidget, reason: '当前顶层卡片应当已挂到树上');
      final before = tester.getCenter(topCard);

      await tester.fling(
        find.byType(RandomReviewCardDeck),
        const Offset(-160, 0),
        1600,
      );
      await tester.pump();
      await tester.pump(AppTheme.motionNormal ~/ 2);

      expect(
        tester.getCenter(topCard).dx,
        lessThan(before.dx),
        reason: '左滑切卡应当把卡片往左侧送走',
      );

      await tester.pumpAndSettle();
      expect(find.text('2/2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RRD-G02 删掉当前最后一张后不抛 RangeError，落到完成态', (tester) async {
      await _pumpReviewScreen(tester, batchOf(3));

      final deck = tester.widget<RandomReviewCardDeck>(
        find.byType(RandomReviewCardDeck),
      );
      final controller = deck.controller;
      final batch = List<Note>.of(deck.notes);

      // 翻到最后一张（index == length - 1）。
      for (var i = 0; i < batch.length - 1; i++) {
        final future = controller.swipeNext();
        await tester.pumpAndSettle();
        await future;
      }
      expect(controller.index, batch.length - 1);
      expectNoBottomBar(tester);

      // 回归：删的是最后一张，页面同一帧重建时若还用旧下标裸访问就会越界。
      final lastNote = batch.last;
      final topCard = find.byKey(
        ValueKey<String>('random_review_card_${lastNote.id}'),
      );
      expect(topCard, findsOneWidget, reason: '最后一张就是当前顶层卡片');

      // 生产入口：卡片「更多 → 删除 → 确认」。
      await tester.tap(
        find.descendant(of: topCard, matching: find.byTooltip('更多')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(find.text('删除笔记'), findsOneWidget, reason: '应当弹出删除确认');

      await tester.tap(find.text('删除').last);
      // 确认框是 showGeneralDialog：pop 之后还要等退场动画走完才轮到回调。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull, reason: '不得抛 RangeError');
      expect(
        find.text('这 2 张卡片都翻完啦'),
        findsOneWidget,
        reason: '删末卡后落到完成态',
      );
      expect(
        find.text('换一批'),
        findsOneWidget,
        reason: '「换一批」只来自完成态卡片本身，页面没有底栏按钮',
      );
      expectNoBottomBar(tester);

      // 删除后的撤销窗口、SnackBar 都还挂着定时器：先拆树再把时间推完，
      // 否则测试结束时会报「A Timer is still pending」。
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('RRD-G05 混排无标签笔记时只展示带标签的笔记', (tester) async {
      final createdAt = DateTime.now().subtract(const Duration(days: 1));
      await _pumpReviewScreen(tester, <Note>[
        _note('tagged-1', '带标签的第一条 #回顾', createdAt: createdAt),
        _note('untagged-1', '无标签的纯文本', createdAt: createdAt),
        _note(
          'tagged-2',
          '带标签的第二条',
          createdAt: createdAt,
          tags: const <String>['回顾'],
        ),
        _note('untagged-2', '无标签的标题\n## 二级标题', createdAt: createdAt),
      ]);

      final deck = tester.widget<RandomReviewCardDeck>(
        find.byType(RandomReviewCardDeck),
      );
      expect(
        deck.notes.map((note) => note.id).toSet(),
        <String>{'tagged-1', 'tagged-2'},
        reason: '混排时页面只能收到带标签的笔记',
      );
      expect(find.text('无标签的纯文本', findRichText: true), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RRD-G06 全为无标签笔记时展示空态', (tester) async {
      final createdAt = DateTime.now().subtract(const Duration(days: 1));
      await _pumpReviewScreen(tester, <Note>[
        _note('untagged-1', '无标签的纯文本', createdAt: createdAt),
        _note('untagged-2', '## 只有标题', createdAt: createdAt),
      ]);

      expect(find.byType(RandomReviewCardDeck), findsNothing);
      expect(find.text('没有可回顾的笔记'), findsOneWidget);
      expect(
        find.text('仅回顾带标签的笔记，换个时间范围或标签再试试'),
        findsOneWidget,
        reason: '空态副文案要说明为什么不回顾这些笔记',
      );
      expect(tester.takeException(), isNull);
    });
  });
}
