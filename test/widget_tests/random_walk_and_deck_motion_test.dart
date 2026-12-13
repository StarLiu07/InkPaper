// ============================================================
// 🎞️ 随机漫步 / 随机回顾 · 动效断层门禁
//
// 锁住两处曾经「第 0 帧闪变」的观感契约：
//   · 随机漫步画布：阅读态撑开/收拢时卡片定位与相机同时走 300ms
//     easeOutCubic；摘要 ↔ 完整正文用 220ms 淡入淡出接住；底栏状态胶囊
//     显隐走 160ms 轻量过渡；减弱动态下三者都退化为零时长。
//   · 随机回顾牌堆：拖动提示胶囊在 0.12 → 0.28 卡宽之间随跟手位移连续
//     渐现（不再在 0.25 松手阈值处从无到全显）；翻完最后一张时收官卡
//     用 TweenAnimationBuilder 淡入 + 上浮，减弱动态下只留 100ms 淡入。
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/config/app_config.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/random_walk_index.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/random_review_card_deck.dart';
import 'package:inkpaper/widgets/random_walk_canvas.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Note _note(String id, String content) => Note(
      id: id,
      content: content,
      createdAt: DateTime(2024, 3, 1, 9),
      updatedAt: DateTime(2024, 3, 1, 9),
    );

WalkNote _preview(Note note) =>
    (id: note.id, preview: note.content, createdAt: note.createdAt);

const _swipeHintOpacityKey =
    ValueKey<String>('random_review_swipe_hint_opacity');
const _swipeHintScaleKey = ValueKey<String>('random_review_swipe_hint_scale');
const _finishedEnterKey = ValueKey<String>('random_review_finished_card_enter');
const _finishedOpacityKey =
    ValueKey<String>('random_review_finished_card_opacity');
const _finishedScaleKey = ValueKey<String>('random_review_finished_card_scale');
const _finishedTranslateKey =
    ValueKey<String>('random_review_finished_card_translate');

// ------------------------------------------------------------------
// 随机漫步画布
// ------------------------------------------------------------------

class _CanvasHarness extends StatefulWidget {
  const _CanvasHarness({
    required this.notes,
    required this.current,
    this.togglableStatus = false,
  });

  final List<WalkNote> notes;
  final Note current;
  final bool togglableStatus;

  @override
  State<_CanvasHarness> createState() => _CanvasHarnessState();
}

class _CanvasHarnessState extends State<_CanvasHarness> {
  bool _showStatus = true;

  @override
  Widget build(BuildContext context) {
    return RandomWalkCanvas(
      notes: widget.notes,
      edges: const <WalkConnection>[
        ('start', 'next', WalkRelation.text, 'shared line'),
      ],
      path: const ['start'],
      current: widget.current,
      onSelect: (_) {},
      status: _showStatus ? const Text('Saved to walk') : null,
      action: widget.togglableStatus
          ? TextButton(
              onPressed: () => setState(() => _showStatus = !_showStatus),
              child: const Text('Toggle status'),
            )
          : TextButton(onPressed: () {}, child: const Text('Recap')),
    );
  }
}

Future<void> _pumpCanvas(
  WidgetTester tester, {
  bool reduceMotion = false,
  bool togglableStatus = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 640);
  addTearDown(tester.view.reset);

  final start = _note('start', 'Start note body');
  final next = _note('next', 'Next note body');
  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>(
      create: (_) => AppProvider(initialFeed: <Note>[start, next]),
      child: MaterialApp(
        theme: AppTheme.lightTheme(),
        builder: (context, child) => MediaQuery(
          data:
              MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
          child: child!,
        ),
        home: Scaffold(
          body: _CanvasHarness(
            notes: <WalkNote>[_preview(start), _preview(next)],
            current: start,
            togglableStatus: togglableStatus,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _focusCard() => find.byKey(const ValueKey('start'));

AnimatedPositioned _focusPositioned(WidgetTester tester) =>
    tester.widget<AnimatedPositioned>(_focusCard());

/// 焦点卡片当前实际占的宽度（AnimatedPositioned 每帧改写 left / width）。
double _focusWidth(WidgetTester tester) => tester.getSize(_focusCard()).width;

AnimatedSwitcher _cardBodySwitcher(WidgetTester tester) =>
    tester.widget<AnimatedSwitcher>(
      find.descendant(
        of: _focusCard(),
        matching: find.byKey(const ValueKey('walk_card_body_switcher')),
      ),
    );

// ------------------------------------------------------------------
// 随机回顾牌堆
// ------------------------------------------------------------------

class _DeckHarness extends StatefulWidget {
  const _DeckHarness({required this.notes});

  final List<Note> notes;

  @override
  State<_DeckHarness> createState() => _DeckHarnessState();
}

class _DeckHarnessState extends State<_DeckHarness> {
  late final List<Note> notes = List<Note>.of(widget.notes);
  final RandomReviewDeckController controller = RandomReviewDeckController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RandomReviewCardDeck(
      notes: notes,
      controller: controller,
      onOpenNote: (_) {},
      onDeleteNote: (_) {},
      onNoteUpdated: (_) {},
      onRestart: controller.reset,
      onShuffle: () {},
    );
  }
}

Future<_DeckHarnessState> _pumpDeck(
  WidgetTester tester,
  List<Note> notes, {
  bool reduceMotion = false,
}) async {
  tester.view.physicalSize = const Size(390, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>(
      create: (_) => AppProvider(),
      child: MaterialApp(
        theme: AppTheme.lightTheme(),
        builder: (context, child) => MediaQuery(
          data:
              MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
          child: child!,
        ),
        home: Scaffold(body: _DeckHarness(notes: notes)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tester.state<_DeckHarnessState>(find.byType(_DeckHarness));
}

/// 拆树后把时间推完，避免牌堆残留的动画定时器让测试收尾报错。
Future<void> _tearDownDeck(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 1));
}

final _deckNotes = <Note>[
  _note('a', '第一条正文'),
  _note('b', '第二条正文'),
  _note('c', '第三条正文'),
];

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      AppConfig.prefKeyFirstLaunch: false,
    });
  });

  group('RWM-A 随机漫步阅读态', () {
    testWidgets('RWM-A01 撑开阅读态时卡片定位与相机同频走 300ms', (tester) async {
      await _pumpCanvas(tester);

      final positioned = _focusPositioned(tester);
      expect(
        positioned.duration,
        const Duration(milliseconds: 300),
        reason: '卡片定位时长必须与相机飞行一致',
      );
      expect(positioned.curve, AppTheme.motionCurve);

      final collapsedWidth = _focusWidth(tester);
      expect(collapsedWidth, 216);

      await tester.tap(find.text('Expand'));
      await tester.pump();
      // 半程：卡片宽度介于摘要态与阅读态之间，说明它不是第 0 帧闪变。
      await tester.pump(const Duration(milliseconds: 150));
      final midway = _focusWidth(tester);
      expect(midway, greaterThan(collapsedWidth), reason: '半程就该比摘要态宽');
      expect(midway, lessThan(288), reason: '半程还不到阅读态全宽');

      await tester.pumpAndSettle();
      expect(_focusWidth(tester), 288, reason: '收尾落在阅读态尺寸');

      await tester.tap(find.text('Collapse'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      final shrinking = _focusWidth(tester);
      expect(shrinking, lessThan(288), reason: '收拢同样逐步进行');
      expect(shrinking, greaterThan(collapsedWidth));
      await tester.pumpAndSettle();
      expect(_focusWidth(tester), collapsedWidth);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RWM-A02 减弱动态时卡片与正文切换都退化为零时长', (tester) async {
      await _pumpCanvas(tester, reduceMotion: true);

      expect(_focusPositioned(tester).duration, Duration.zero);
      expect(_cardBodySwitcher(tester).duration, Duration.zero);
      expect(_focusWidth(tester), 216);

      await tester.tap(find.text('Expand'));
      await tester.pump();
      expect(
        _focusWidth(tester),
        288,
        reason: '减弱动态下第一帧就到位，不再有中间态',
      );
      await tester.pumpAndSettle();
      expect(find.text('Collapse'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RWM-A03 摘要与完整正文切换走 220ms 淡入淡出', (tester) async {
      await _pumpCanvas(tester);
      final switcher = _cardBodySwitcher(tester);
      expect(switcher.duration, AppTheme.motionNormal);
      expect(switcher.switchInCurve, AppTheme.motionCurve);
      expect(switcher.switchOutCurve, AppTheme.motionCurve);
      expect(
        find.descendant(
          of: _focusCard(),
          matching: find.text('Start note body'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Expand'));
      await tester.pump();
      await tester.pump(AppTheme.motionNormal ~/ 2);
      // 过渡中：新旧正文都在树上，各自挂一层 FadeTransition。
      final fades = tester.widgetList<FadeTransition>(
        find.descendant(
          of: _focusCard(),
          matching: find.byType(FadeTransition),
        ),
      );
      expect(fades.length, greaterThanOrEqualTo(2));
      expect(
        fades.map((fade) => fade.opacity.value).any((v) => v > 0 && v < 1),
        isTrue,
        reason: '过渡中应有半透明的淡入/淡出层',
      );

      await tester.pumpAndSettle();
      final settled = tester.widgetList<FadeTransition>(
        find.descendant(
          of: _focusCard(),
          matching: find.byType(FadeTransition),
        ),
      );
      expect(
        settled.every((fade) => fade.opacity.value == 1),
        isTrue,
        reason: '过渡结束后不留半透明残留',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('RWM-A04 底栏状态胶囊显隐走 160ms 轻量过渡且不挡点击', (tester) async {
      await _pumpCanvas(tester, togglableStatus: true);

      final switcher = tester.widget<AnimatedSwitcher>(
        find.byKey(const ValueKey('walk_dock_status_switcher')),
      );
      expect(switcher.duration, AppTheme.motionFast);
      expect(switcher.switchInCurve, AppTheme.motionCurve);
      expect(find.text('Saved to walk'), findsOneWidget);

      await tester.tap(find.text('Toggle status'));
      await tester.pump();
      await tester.pump(AppTheme.motionFast ~/ 2);
      // 退场中：底栏按钮照常可点（过渡层不拦截点击）。
      await tester.tap(find.text('Toggle status'));
      await tester.pumpAndSettle();
      expect(find.text('Saved to walk'), findsOneWidget);

      await tester.tap(find.text('Toggle status'));
      await tester.pumpAndSettle();
      expect(find.text('Saved to walk'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('RWM-B 提示胶囊连续渐现', () {
    testWidgets('RWM-B01 拖过 0.12 卡宽后随跟手位移线性渐现', (tester) async {
      await _pumpDeck(tester, _deckNotes);

      final cardWidth = tester
          .getSize(find.byKey(const ValueKey('random_review_card_a')))
          .width;
      expect(cardWidth, greaterThan(0));

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(RandomReviewCardDeck)),
      );
      // 第一步越过手势 slop，位移被识别器吞掉；之后的每步都精确进入跟手位移。
      await gesture.moveBy(Offset(-cardWidth * 0.10, 0));
      await tester.pump();
      expect(
        find.byKey(_swipeHintOpacityKey),
        findsNothing,
        reason: '0.12 卡宽以内不该冒出提示胶囊',
      );

      final samples = <(double, double?)>[];
      var distance = 0.0;
      for (var step = 0; step < 15; step++) {
        await gesture.moveBy(Offset(-cardWidth * 0.02, 0));
        distance += cardWidth * 0.02;
        await tester.pump();
        final finder = find.byKey(_swipeHintOpacityKey);
        final opacitySoFar = finder.evaluate().isEmpty
            ? null
            : tester.widget<Opacity>(finder).opacity;
        samples.add((distance, opacitySoFar));
      }

      final visible =
          samples.where((sample) => sample.$2 != null).toList(growable: false);
      expect(visible, isNotEmpty, reason: '拖过 0.12 卡宽后胶囊必须出现');
      expect(
        visible.first.$2,
        lessThan(0.25),
        reason: '胶囊出现的第一帧必须是临近透明的起点，而不是硬闪到全显',
      );

      // 出现之后，透明度与跟手位移严格保持 1 / (0.16 卡宽) 的斜率。
      final (firstDistance, firstOpacity) = visible.first;
      for (final (sampleDistance, opacity) in visible.skip(1)) {
        final expected = (firstOpacity! +
                (sampleDistance - firstDistance) / (cardWidth * 0.16))
            .clamp(0.0, 1.0);
        expect(
          opacity,
          closeTo(expected, 0.02),
          reason: '0.12 → 0.28 卡宽之间应当线性渐现',
        );
      }

      // 相邻采样之间没有突跳（0.02 卡宽 ≈ 0.125 透明度），且单调不减。
      for (var i = 1; i < visible.length; i++) {
        final delta = visible[i].$2! - visible[i - 1].$2!;
        expect(delta, greaterThanOrEqualTo(-0.001), reason: '渐变不得回退');
        expect(delta, lessThan(0.2), reason: '单步增量远小于从无到全显');
      }

      // 旧实现只在 0.25 卡宽处从无到全显；现在这一段要跨越多帧。
      final partial = visible
          .where((sample) => sample.$2! > 0 && sample.$2! < 1)
          .toList(growable: false);
      expect(
        partial.length,
        greaterThanOrEqualTo(6),
        reason: '渐现必须跨越多帧，而不是在 0.25 处一步到位',
      );
      expect(visible.last.$2, 1.0, reason: '越过 0.28 卡宽后完全显形');
      expect(find.text('← 松手切下一张'), findsOneWidget);

      await gesture.up();
      await tester.pumpAndSettle();
      await _tearDownDeck(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RWM-B02 减弱动态时保留透明度渐变、省去缩放', (tester) async {
      await _pumpDeck(tester, _deckNotes, reduceMotion: true);

      final cardWidth = tester
          .getSize(find.byKey(const ValueKey('random_review_card_a')))
          .width;
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(RandomReviewCardDeck)),
      );
      await gesture.moveBy(Offset(-cardWidth * 0.10, 0));
      await tester.pump();
      for (var step = 0; step < 6; step++) {
        await gesture.moveBy(Offset(-cardWidth * 0.02, 0));
        await tester.pump();
      }

      final opacity =
          tester.widget<Opacity>(find.byKey(_swipeHintOpacityKey)).opacity;
      expect(opacity, greaterThan(0), reason: '减弱动态下透明度渐变照旧');
      expect(opacity, lessThan(1));
      expect(
        tester
            .widget<Transform>(find.byKey(_swipeHintScaleKey))
            .transform
            .storage[0],
        1.0,
        reason: '减弱动态下省去胶囊缩放',
      );

      await gesture.up();
      await tester.pumpAndSettle();
      await _tearDownDeck(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('RWM-C 收官卡入场', () {
    /// 翻到完成态：逐帧手动推进，好在收官卡挂载后再取入场中间态。
    Future<void> finishDeck(
      WidgetTester tester,
      _DeckHarnessState state,
      int count,
    ) async {
      for (var i = 0; i < count; i++) {
        final swipe = state.controller.swipeNext();
        await tester.pump();
        // 顶层卡片飞出 220ms：ticker 在跨过时长后的下一帧才判定完成，
        // 只 pump 满 220ms 会停在 value=1 / status=forward，`await swipe`
        // 永远等不到下标推进。多给 1ms 让动画真正收尾。
        await tester.pump(
          AppTheme.motionNormal + const Duration(milliseconds: 1),
        );
        // 飞出结束 → 下标推进 → 完成态在下一帧挂载（也是入场动画第 0 帧）。
        await tester.pump();
        await swipe;
      }
    }

    double finishedOpacity(WidgetTester tester) =>
        tester.widget<Opacity>(find.byKey(_finishedOpacityKey)).opacity;
    double finishedScale(WidgetTester tester) => tester
        .widget<Transform>(find.byKey(_finishedScaleKey))
        .transform
        .storage[0];
    double finishedTranslateY(WidgetTester tester) => tester
        .widget<Transform>(find.byKey(_finishedTranslateKey))
        .transform
        .storage[13];

    testWidgets('RWM-C01 翻完最后一张时收官卡淡入 + 上浮入场', (tester) async {
      final state = await _pumpDeck(tester, _deckNotes);
      await finishDeck(tester, state, _deckNotes.length);

      expect(state.controller.isFinished, isTrue);
      final enter = tester.widget<TweenAnimationBuilder<double>>(
        find.byKey(_finishedEnterKey),
      );
      expect(
        enter.duration,
        AppTheme.motionSlow,
        reason: '正常模式入场时长是 320ms',
      );
      expect(enter.curve, AppTheme.motionCurve);

      expect(finishedOpacity(tester), 0.0, reason: '入场从透明开始');
      expect(finishedScale(tester), closeTo(0.95, 0.001));
      expect(finishedTranslateY(tester), closeTo(10, 0.001));

      await tester.pump(AppTheme.motionSlow ~/ 2);
      final midway = AppTheme.motionCurve.transform(0.5);
      expect(finishedOpacity(tester), closeTo(midway, 0.01));
      expect(finishedScale(tester), closeTo(0.95 + 0.05 * midway, 0.001));
      expect(
        finishedTranslateY(tester),
        closeTo(10 * (1 - midway), 0.001),
      );

      await tester.pumpAndSettle();
      expect(finishedOpacity(tester), 1.0);
      expect(finishedScale(tester), closeTo(1.0, 0.001));
      expect(finishedTranslateY(tester), closeTo(0.0, 0.001));
      expect(find.text('这 3 张卡片都翻完啦'), findsOneWidget);

      await _tearDownDeck(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RWM-C02 减弱动态下收官卡只做 100ms 纯淡入', (tester) async {
      final state = await _pumpDeck(tester, _deckNotes, reduceMotion: true);
      await finishDeck(tester, state, _deckNotes.length);

      final enter = tester.widget<TweenAnimationBuilder<double>>(
        find.byKey(_finishedEnterKey),
      );
      expect(enter.duration, const Duration(milliseconds: 100));

      await tester.pump(const Duration(milliseconds: 50));
      expect(
        finishedOpacity(tester),
        closeTo(AppTheme.motionCurve.transform(0.5), 0.02),
      );
      expect(finishedScale(tester), 1.0, reason: '减弱动态下取消缩放入场');
      expect(finishedTranslateY(tester), 0.0, reason: '减弱动态下取消位上浮');

      await tester.pumpAndSettle();
      expect(finishedOpacity(tester), 1.0);

      await _tearDownDeck(tester);
      expect(tester.takeException(), isNull);
    });
  });
}
