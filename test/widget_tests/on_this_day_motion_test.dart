// ============================================================
// 「那年今日」/ 未读通知条的进出场动效（OTM）
//
// 真机现象：那年今日与未读通知条都是异步数据，晚到几帧或点关闭时整块卡片
// 直接插入 / 摘掉，下面的笔记列表被硬顶或硬拉一段；多条那年今日横滑时页码
// 胶囊从 5 直接跳到 14，像闪了一下。
//
// 修法：外层 ClipRect + AnimatedSize 收放高度，内层 AnimatedSwitcher
// 淡入 + 微缩；页码胶囊改用 AnimatedContainer；减弱动态时全部退化为瞬时。
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/config/app_config.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/home_screen.dart';
import 'package:inkpaper/screens/random_review_screen.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/on_this_day_card.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

Note _note(String id, int year) {
  final time = DateTime(year, 10, 27, 9, 30);
  return Note(
    id: id,
    content: '$year 年的记录',
    createdAt: time,
    updatedAt: time,
  );
}

/// 统一宿主：`disableAnimations` 必须给在 MaterialApp 外层，
/// `MediaQuery.fromView` 会把父级的平台数据合并进来。
Widget _wrap(Widget child, {bool disableAnimations = false}) => MediaQuery(
      data: MediaQueryData(
        size: const Size(390, 800),
        textScaler: const TextScaler.linear(1),
        disableAnimations: disableAnimations,
      ),
      child: MaterialApp(
        theme: AppTheme.lightTheme(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(width: 390, child: child),
          ),
        ),
      ),
    );

List<AnimatedContainer> _dots(WidgetTester tester) => tester
    .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
    .toList();

/// 胶囊宽度落在 `constraints`（AnimatedContainer 把 width/height 归一成
/// tight 约束），过渡时逐帧回插，读它才能看到动画到哪一格。
double _dotWidth(AnimatedContainer dot) => dot.constraints!.maxWidth;

Color _dotColor(AnimatedContainer dot) =>
    (dot.decoration! as BoxDecoration).color!;

/// 过渡容器自身的高度：`AnimatedSize` 收放的就是它。
double _revealHeight(WidgetTester tester) =>
    tester.getSize(find.byType(MotionReveal)).height;

/// 首页那年今日那一格的过渡容器高度（页面上不止一个 [MotionReveal]，
/// 用调用方给的 key 定位；卡片淡出后还能继续量到收放进度）。
///
/// 收完之后这一格高度归零，`SliverList` 会把它算成 offstage，所以这里关掉
/// `skipOffstage`，否则最后几帧找不到元素、量不到「已收到 0」。
double _cardRevealHeight(WidgetTester tester) => tester
    .getSize(
      find.byKey(
        const ValueKey<String>('home-on-this-day-reveal'),
        skipOffstage: false,
      ),
    )
    .height;

/// 逐帧采样高度：只看单帧没法区分「平滑长出来」与「一瞬间跳到位」。
Future<List<double>> _sampleHeights(
  WidgetTester tester,
  double Function() read, {
  Duration step = const Duration(milliseconds: 20),
  int steps = 30,
}) async {
  final heights = <double>[];
  for (var i = 0; i < steps; i++) {
    await tester.pump(step);
    heights.add(read());
  }
  return heights;
}

/// 高度只能单向变化，并且中间必须真的出现过过渡帧（否则就是从 48 跳到 0）。
void _expectSmoothResize(List<double> heights, {required double from}) {
  expect(heights.first, closeTo(from, 0.5));
  expect(heights.last, 0);
  expect(
    heights.where((height) => height > 0 && height < from),
    isNotEmpty,
    reason: '中间缺过渡帧：高度是跳变的（$heights）',
  );
  for (var i = 1; i < heights.length; i++) {
    expect(
      heights[i],
      lessThanOrEqualTo(heights[i - 1] + 0.01),
      reason: '高度不应该回弹（$heights）',
    );
  }
}

/// 首页其余部分按「已初始化、有一条笔记」处理，只关心那年今日。
class _HomeProvider extends AppProvider {
  _HomeProvider(this.onThisDayNotes)
      : super(initialFeed: <Note>[_note('n1', 2026)]);

  final List<Note> onThisDayNotes;

  @override
  bool get isInitialized => true;

  @override
  Future<void> refreshLoadedNotesWindow() async {}

  @override
  Future<void> loadMoreNotes() async {}

  @override
  Future<List<Note>> loadNotesOnThisDay({
    DateTime? today,
    bool forceRefresh = false,
  }) async =>
      onThisDayNotes;
}

/// 随机回顾只读两条链路：窄列候选（这里给空）与那年今日。
class _ReviewDatabase implements DatabaseService {
  _ReviewDatabase(this.onThisDayNotes);

  final List<Note> onThisDayNotes;

  @override
  Future<List<RandomReviewCandidate>> getRandomReviewCandidates({
    bool includeTagFields = false,
    DatabaseExecutor? executor,
  }) async =>
      const <RandomReviewCandidate>[];

  @override
  Future<List<Note>> getNotesByIds(
    Iterable<String> ids, {
    DatabaseExecutor? executor,
  }) async =>
      const <Note>[];

  @override
  Future<int> getNotesCount() async => 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ReviewProvider extends AppProvider {
  _ReviewProvider(this._database) : super(databaseService: _database);

  final _ReviewDatabase _database;

  @override
  bool get isInitialized => true;

  @override
  List<Note> get notes => const <Note>[];

  @override
  int get loadedNotesCount => 0;

  @override
  int get totalNotesCount => 0;

  @override
  bool get hasMoreData => false;

  @override
  Future<List<Note>> loadNotesOnThisDay({
    DateTime? today,
    bool forceRefresh = false,
  }) async =>
      _database.onThisDayNotes;
}

Future<void> _pumpHome(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 2200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final provider =
      _HomeProvider(<Note>[_note('old', 2024), _note('older', 2023)]);
  addTearDown(provider.dispose);

  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>.value(
      value: provider,
      child: MediaQuery(
        data: const MediaQueryData(
          size: Size(1200, 2200),
          textScaler: TextScaler.linear(1),
        ),
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          home: const HomeScreen(),
        ),
      ),
    ),
  );
  // 首页有常驻动画（欢迎卡、玻璃层），`pumpAndSettle` 等不到静止，
  // 这里固定推几帧把首屏与那年今日的进场铺开。
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _pumpRandomReview(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 2200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final provider = _ReviewProvider(_ReviewDatabase(<Note>[_note('old', 2024)]));
  addTearDown(provider.dispose);

  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>.value(
      value: provider,
      child: MaterialApp(
        theme: AppTheme.lightTheme(),
        home: const RandomReviewScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 首页有常驻动画：卸载页面后再推一段，把延迟任务走完。
Future<void> _tearDown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 10));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      AppConfig.prefKeyFirstLaunch: false,
    });
  });

  group('OTM-A 那年今日页码胶囊', () {
    testWidgets('OTM-A01 胶囊用 AnimatedContainer 过渡宽度与深浅', (tester) async {
      await tester.pumpWidget(
        _wrap(
          OnThisDayCard(
            notes: [_note('b', 2025), _note('a', 2024), _note('c', 2023)],
            onClose: () {},
            onOpenNote: (_) {},
          ),
        ),
      );

      var dots = _dots(tester);
      expect(dots, hasLength(3));
      for (final dot in dots) {
        expect(dot.duration, AppTheme.motionFast);
        expect(dot.curve, AppTheme.motionCurve);
      }
      expect(_dotWidth(dots[0]), 14);
      expect(_dotWidth(dots[1]), 5);
      expect(_dotColor(dots[0]).a, closeTo(0.85, 0.001));
      expect(_dotColor(dots[1]).a, closeTo(0.25, 0.001));

      await tester.drag(find.byType(PageView), const Offset(-320, 0));
      await tester.pumpAndSettle();

      dots = _dots(tester);
      expect(_dotWidth(dots[0]), 5);
      expect(_dotWidth(dots[1]), 14);
      expect(_dotColor(dots[1]).a, closeTo(0.85, 0.001));
      expect(_dotColor(dots[0]).a, closeTo(0.25, 0.001));
    });

    testWidgets('OTM-A02 减弱动态时胶囊时长为零', (tester) async {
      await tester.pumpWidget(
        _wrap(
          OnThisDayCard(
            notes: [_note('b', 2025), _note('a', 2024)],
            onClose: () {},
            onOpenNote: (_) {},
          ),
          disableAnimations: true,
        ),
      );

      final dots = _dots(tester);
      expect(dots, hasLength(2));
      for (final dot in dots) {
        expect(dot.duration, Duration.zero);
      }
    });
  });

  group('OTM-B 过渡容器', () {
    testWidgets('OTM-B01 淡入 + 微缩，且不引玻璃层', (tester) async {
      final visible = ValueNotifier<bool>(true);
      addTearDown(visible.dispose);

      await tester.pumpWidget(
        _wrap(
          ValueListenableBuilder<bool>(
            valueListenable: visible,
            builder: (context, shown, _) => MotionReveal(
              visible: shown,
              child: const SizedBox(height: 48, child: Text('那年今日')),
            ),
          ),
        ),
      );

      expect(find.byType(ClipRect), findsOneWidget);
      expect(find.byType(AnimatedSize), findsOneWidget);
      expect(find.byType(AnimatedSwitcher), findsOneWidget);
      expect(find.byType(LiquidGlass), findsNothing);
      expect(find.byType(LiquidGlassLayer), findsNothing);

      final size = tester.widget<AnimatedSize>(find.byType(AnimatedSize));
      expect(size.duration, AppTheme.motionNormal);
      expect(size.curve, AppTheme.motionCurve);
      expect(size.alignment, Alignment.topCenter);

      // 收起：内容先淡出（此刻高度还没变），随后高度再收回去。
      visible.value = false;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(
        find.descendant(
          of: find.byType(MotionReveal),
          matching: find.byType(ScaleTransition),
        ),
        findsWidgets,
      );
      expect(find.text('那年今日'), findsOneWidget);
      expect(_revealHeight(tester), 48);

      final collapsing =
          await _sampleHeights(tester, () => _revealHeight(tester));
      expect(find.text('那年今日'), findsNothing);
      _expectSmoothResize(collapsing, from: 48);

      // 展开：高度长回来，内容同时淡入。
      visible.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('那年今日'), findsOneWidget);

      final growing = await _sampleHeights(tester, () => _revealHeight(tester));
      expect(growing.last, 48);
      expect(
        growing.where((height) => height > 0 && height < 48),
        isNotEmpty,
        reason: '中间缺过渡帧：高度是跳变的（$growing）',
      );
      for (var i = 1; i < growing.length; i++) {
        expect(growing[i], greaterThanOrEqualTo(growing[i - 1] - 0.01));
      }
    });

    testWidgets('OTM-B02 减弱动态时缩短时长且不缩放', (tester) async {
      final visible = ValueNotifier<bool>(true);
      addTearDown(visible.dispose);

      await tester.pumpWidget(
        _wrap(
          ValueListenableBuilder<bool>(
            valueListenable: visible,
            builder: (context, shown, _) => MotionReveal(
              visible: shown,
              child: const SizedBox(height: 48, child: Text('那年今日')),
            ),
          ),
          disableAnimations: true,
        ),
      );

      const reducedMotion = Duration(milliseconds: 80);
      expect(
        tester.widget<AnimatedSize>(find.byType(AnimatedSize)).duration,
        reducedMotion,
      );
      expect(
        tester.widget<AnimatedSwitcher>(find.byType(AnimatedSwitcher)).duration,
        reducedMotion,
      );

      visible.value = false;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      // 只有淡入淡出，没有缩放（限定在自家过渡容器内：Scaffold 自己也有
      // 悬浮按钮的 ScaleTransition）。
      expect(
        find.descendant(
          of: find.byType(MotionReveal),
          matching: find.byType(ScaleTransition),
        ),
        findsNothing,
      );

      await tester.pump(const Duration(milliseconds: 200));
      // 淡出与收高各 80ms，且第二次要等淡出走完才开始；单帧只能推进一段，
      // 再逐帧推完，才能确认最终真的收到 0。
      await tester.pumpAndSettle();
      expect(find.text('那年今日'), findsNothing);
      expect(_revealHeight(tester), 0);
    });
  });

  group('OTM-C 首页接入', () {
    testWidgets('OTM-C01 那年今日包在平滑过渡容器里且不在玻璃层内', (tester) async {
      await _pumpHome(tester);

      final card = find.byType(OnThisDayCard);
      expect(card, findsOneWidget);

      final reveal = find.byKey(
        const ValueKey<String>('home-on-this-day-reveal'),
      );
      expect(reveal, findsOneWidget);
      expect(
        find.ancestor(of: card, matching: reveal),
        findsOneWidget,
      );
      expect(
        find.descendant(of: reveal, matching: find.byType(AnimatedSize)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: reveal, matching: find.byType(AnimatedSwitcher)),
        findsOneWidget,
      );
      expect(
        find.ancestor(of: card, matching: find.byType(LiquidGlass)),
        findsNothing,
      );
      expect(
        find.ancestor(of: card, matching: find.byType(LiquidGlassLayer)),
        findsNothing,
      );

      await _tearDown(tester);
    });

    testWidgets('OTM-C02 关闭那年今日时先淡出再收回高度', (tester) async {
      await _pumpHome(tester);

      final card = find.byType(OnThisDayCard);
      expect(card, findsOneWidget);
      final fullHeight = _cardRevealHeight(tester);
      expect(fullHeight, greaterThan(0));

      await tester.tap(
        find.descendant(of: card, matching: find.byIcon(Icons.close_rounded)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      // 淡出途中内容还在，高度也还没收，避免列表立刻被拉一段。
      expect(card, findsOneWidget);
      expect(_cardRevealHeight(tester), closeTo(fullHeight, 0.5));

      final collapsing = await _sampleHeights(
        tester,
        () => _cardRevealHeight(tester),
      );
      expect(card, findsNothing);
      _expectSmoothResize(collapsing, from: fullHeight);

      await _tearDown(tester);
    });
  });

  group('OTM-D 随机回顾页接入', () {
    testWidgets('OTM-D01 横条包在平滑过渡容器里，关闭按钮走水波纹', (tester) async {
      await _pumpRandomReview(tester);

      final strip = find.text('查看 ›');
      expect(strip, findsOneWidget);
      expect(
        find.ancestor(of: strip, matching: find.byType(MotionReveal)),
        findsOneWidget,
      );
      expect(
        find.ancestor(
          of: find.byIcon(Icons.close_rounded),
          matching: find.byType(InkResponse),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(strip, findsOneWidget);

      await tester.pumpAndSettle();
      expect(strip, findsNothing);
      // 关闭按钮没有误触整条横条的点击（否则会弹出那年今日弹窗）。
      expect(find.text('那年今日'), findsNothing);
    });
  });
}
