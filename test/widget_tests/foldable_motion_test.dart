// 折叠动效回归门禁：侧栏、标签树、洞察「推理过程」的展开/收起必须走
// 「同一枚箭头 AnimatedRotation 转 90° + SizeTransition 高度平滑过渡」，
// 且系统开启「减弱动态」时直接落终态（Duration.zero），不留中间帧。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/insight_reasoning_panel.dart';
import 'package:inkpaper/widgets/sidebar.dart';
import 'package:inkpaper/widgets/tag_tree_item.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _mediaToggleKey = ValueKey('sidebarMediaFilterToggle');
const _mediaBodyKey = ValueKey('sidebarMediaFilterBody');
const _tagsBodyKey = ValueKey('sidebarTagsBody');

const _reasoning = '先确认时间范围，再核对支出分类，最后按周聚合看趋势。'
    '这一步只是过程记录，用来复核结论有没有跳步。';

void _useTallScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Widget _wrapSidebar({bool disableAnimations = false}) {
  return ChangeNotifierProvider(
    create: (_) => AppProvider(),
    child: MaterialApp.router(
      routerConfig: GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: disableAnimations,
              ),
              child: const Sidebar(),
            ),
          ),
        ],
      ),
    ),
  );
}

/// 「全部标签」那一行的箭头：文字和箭头同在一个 Row 里，取最近的祖先 Row。
Finder _tagsHeaderArrow() => find.descendant(
      of: find
          .ancestor(of: find.text('全部标签'), matching: find.byType(Row))
          .first,
      matching: find.byType(AnimatedRotation),
    );

/// 折叠体内部的高度过渡；完全收起后子树被摘出，返回 null。
SizeTransition? _foldTransition(WidgetTester tester, Finder body) {
  final finder = find.descendant(
    of: body,
    matching: find.byType(SizeTransition),
  );
  if (finder.evaluate().isEmpty) {
    return null;
  }
  return tester.widget<SizeTransition>(finder.first);
}

TagNode _sampleTree() => TagNode(
      name: '工作',
      fullPath: '工作',
      noteCount: 3,
      children: [
        TagNode(name: '项目A', fullPath: '工作/项目A', noteCount: 2),
      ],
    );

Widget _wrapTagTree({bool disableAnimations = false}) {
  return MaterialApp(
    theme: AppTheme.lightTheme(),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: disableAnimations,
        ),
        child: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: TagTreeItem(
              node: _sampleTree(),
              onTagSelect: (_) {},
              onTagTap: (_) {},
            ),
          ),
        ),
      ),
    ),
  );
}

Widget _wrapReasoningPanel({bool disableAnimations = false}) {
  return MaterialApp(
    theme: AppTheme.lightTheme(),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: disableAnimations,
        ),
        child: const Scaffold(
          body: SingleChildScrollView(
            padding: EdgeInsets.all(16),
            child: InsightReasoningPanel(reasoning: _reasoning),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('侧栏折叠', () {
    testWidgets('FM-01 媒体筛选展开/收起：箭头转 90°、高度逐帧过渡', (tester) async {
      _useTallScreen(tester);
      await tester.pumpWidget(_wrapSidebar());
      await tester.pump(const Duration(milliseconds: 1200));

      final toggle = find.byKey(_mediaToggleKey);
      final arrow = find.descendant(
        of: toggle,
        matching: find.byType(AnimatedRotation),
      );
      final body = find.byKey(_mediaBodyKey);
      double bodyHeight() => tester.getSize(body).height;

      expect(arrow, findsOneWidget);
      expect(tester.widget<AnimatedRotation>(arrow).turns, 0);
      expect(
        tester.widget<AnimatedRotation>(arrow).duration,
        AppTheme.motionFast,
      );
      expect(bodyHeight(), 0);
      expect(find.text('有图片'), findsNothing, reason: '收起的子树不留在树上');

      await tester.tap(toggle);
      await tester.pump();
      expect(tester.widget<AnimatedRotation>(arrow).turns, 0.25);

      await tester.pump(AppTheme.motionNormal ~/ 2);
      final midway = bodyHeight();
      expect(midway, greaterThan(0), reason: '中途要真的长出一截高度');

      await tester.pumpAndSettle();
      final expanded = bodyHeight();
      expect(find.text('有图片'), findsOneWidget);
      expect(
        expanded,
        greaterThan(midway),
        reason: '高度必须是逐帧长起来的，不能一帧硬切',
      );

      await tester.tap(toggle);
      await tester.pump();
      expect(tester.widget<AnimatedRotation>(arrow).turns, 0);

      await tester.pump(AppTheme.motionNormal ~/ 2);
      final collapsing = bodyHeight();
      expect(collapsing, greaterThan(0));
      expect(
        collapsing,
        lessThan(expanded),
        reason: '收起同样要逐帧收高度',
      );

      await tester.pumpAndSettle();
      expect(bodyHeight(), 0);
      expect(find.text('有图片'), findsNothing);
    });

    testWidgets('FM-02「全部标签」展开/收起：同一枚箭头旋转 + 平滑高度', (tester) async {
      _useTallScreen(tester);
      await tester.pumpWidget(_wrapSidebar());
      await tester.pump(const Duration(milliseconds: 1200));

      final arrow = _tagsHeaderArrow();
      final body = find.byKey(_tagsBodyKey);
      double? sizeFactor() => _foldTransition(tester, body)?.sizeFactor.value;

      expect(arrow, findsOneWidget);
      expect(tester.widget<AnimatedRotation>(arrow).turns, 0);
      expect(sizeFactor(), isNull, reason: '收起落位后子树整个摘出');

      await tester.tap(arrow);
      await tester.pump();
      expect(tester.widget<AnimatedRotation>(arrow).turns, 0.25);
      expect(sizeFactor(), 0);

      await tester.pump(AppTheme.motionNormal ~/ 2);
      final midway = sizeFactor()!;
      expect(midway, greaterThan(0));
      expect(midway, lessThan(1), reason: '高度因子必须是插值出来的中间值');

      await tester.pumpAndSettle();
      expect(sizeFactor(), 1);

      await tester.tap(arrow);
      await tester.pump();
      expect(tester.widget<AnimatedRotation>(arrow).turns, 0);

      await tester.pump(AppTheme.motionNormal ~/ 2);
      final reversing = sizeFactor()!;
      expect(reversing, greaterThan(0));
      expect(reversing, lessThan(1));

      await tester.pumpAndSettle();
      expect(sizeFactor(), isNull);
    });

    testWidgets('FM-03 减弱动态时侧栏折叠时长为 0、一帧落终态', (tester) async {
      _useTallScreen(tester);
      await tester.pumpWidget(_wrapSidebar(disableAnimations: true));
      await tester.pump(const Duration(milliseconds: 1200));

      final mediaArrow = find.descendant(
        of: find.byKey(_mediaToggleKey),
        matching: find.byType(AnimatedRotation),
      );
      final tagsArrow = _tagsHeaderArrow();
      expect(
        tester.widget<AnimatedRotation>(mediaArrow).duration,
        Duration.zero,
      );
      expect(
        tester.widget<AnimatedRotation>(tagsArrow).duration,
        Duration.zero,
      );

      await tester.tap(find.byKey(_mediaToggleKey));
      await tester.pump();
      expect(tester.widget<AnimatedRotation>(mediaArrow).turns, 0.25);
      final mediaFold = _foldTransition(tester, find.byKey(_mediaBodyKey));
      expect(mediaFold, isNotNull, reason: '落终态后仍应是完整高度的折叠体');
      expect(mediaFold!.sizeFactor.value, 1);
      expect(tester.getSize(find.byKey(_mediaBodyKey)).height, greaterThan(0));

      await tester.tap(tagsArrow);
      await tester.pump();
      expect(tester.widget<AnimatedRotation>(tagsArrow).turns, 0.25);
      final tagsFold = _foldTransition(tester, find.byKey(_tagsBodyKey));
      expect(tagsFold, isNotNull);
      expect(tagsFold!.sizeFactor.value, 1);
    });
  });

  group('标签树折叠', () {
    testWidgets('FM-04 展开/收起：箭头旋转 + 高度过渡，不铺液态玻璃', (tester) async {
      await tester.pumpWidget(_wrapTagTree());
      await tester.pump();

      final item = find.byType(TagTreeItem);
      final arrow = find.descendant(
        of: item,
        matching: find.byType(AnimatedRotation),
      );

      expect(arrow, findsOneWidget);
      expect(tester.widget<AnimatedRotation>(arrow).turns, 0);
      expect(find.byType(LiquidGlass), findsNothing);
      expect(find.byType(LiquidGlassLayer), findsNothing);
      expect(find.text('项目A'), findsNothing);
      expect(_foldTransition(tester, item), isNull);

      await tester.tap(arrow);
      await tester.pump();
      expect(tester.widget<AnimatedRotation>(arrow).turns, 0.25);
      expect(_foldTransition(tester, item)?.sizeFactor.value, 0);

      await tester.pump(AppTheme.motionNormal ~/ 2);
      final midway = _foldTransition(tester, item)!.sizeFactor.value;
      expect(midway, greaterThan(0));
      expect(midway, lessThan(1));

      await tester.pumpAndSettle();
      expect(_foldTransition(tester, item)?.sizeFactor.value, 1);
      expect(find.text('项目A'), findsOneWidget);

      await tester.tap(arrow);
      await tester.pump();
      expect(tester.widget<AnimatedRotation>(arrow).turns, 0);

      await tester.pumpAndSettle();
      expect(_foldTransition(tester, item), isNull);
      expect(find.text('项目A'), findsNothing);
    });

    testWidgets('FM-05 减弱动态时子节点时长为 0、一帧落终态', (tester) async {
      await tester.pumpWidget(_wrapTagTree(disableAnimations: true));
      await tester.pump();

      final item = find.byType(TagTreeItem);
      final arrow = find.descendant(
        of: item,
        matching: find.byType(AnimatedRotation),
      );
      expect(tester.widget<AnimatedRotation>(arrow).duration, Duration.zero);

      await tester.tap(arrow);
      await tester.pump();
      expect(tester.widget<AnimatedRotation>(arrow).turns, 0.25);
      expect(_foldTransition(tester, item)?.sizeFactor.value, 1);
      expect(find.text('项目A'), findsOneWidget);
    });
  });

  group('推理过程折叠', () {
    testWidgets('FM-06 展开/收起：箭头旋转 + 高度过渡，正文随之显隐', (tester) async {
      await tester.pumpWidget(_wrapReasoningPanel());
      await tester.pump();

      final panel = find.byType(InsightReasoningPanel);
      final arrow = find.descendant(
        of: panel,
        matching: find.byType(AnimatedRotation),
      );
      expect(arrow, findsOneWidget);
      expect(tester.widget<AnimatedRotation>(arrow).turns, 0);
      expect(find.text(_reasoning), findsNothing, reason: '收起时不留在树上');
      expect(_foldTransition(tester, panel), isNull);

      await tester.tap(find.text('推理过程'));
      await tester.pump();
      expect(tester.widget<AnimatedRotation>(arrow).turns, 0.5);
      expect(_foldTransition(tester, panel)?.sizeFactor.value, 0);

      await tester.pump(AppTheme.motionNormal ~/ 2);
      final midway = _foldTransition(tester, panel)!.sizeFactor.value;
      expect(midway, greaterThan(0));
      expect(midway, lessThan(1));

      await tester.pumpAndSettle();
      expect(_foldTransition(tester, panel)?.sizeFactor.value, 1);
      expect(find.text(_reasoning), findsOneWidget);
      expect(tester.getSize(find.text(_reasoning)).height, greaterThan(0));

      await tester.tap(find.text('收起'));
      await tester.pump();
      expect(tester.widget<AnimatedRotation>(arrow).turns, 0);
      expect(_foldTransition(tester, panel), isNotNull);

      await tester.pumpAndSettle();
      expect(_foldTransition(tester, panel), isNull);
      expect(find.text(_reasoning), findsNothing);
    });

    testWidgets('FM-07 减弱动态时正文时长为 0、一帧落终态', (tester) async {
      await tester.pumpWidget(_wrapReasoningPanel(disableAnimations: true));
      await tester.pump();

      final panel = find.byType(InsightReasoningPanel);
      final arrow = find.descendant(
        of: panel,
        matching: find.byType(AnimatedRotation),
      );
      expect(tester.widget<AnimatedRotation>(arrow).duration, Duration.zero);

      await tester.tap(find.text('推理过程'));
      await tester.pump();
      expect(tester.widget<AnimatedRotation>(arrow).turns, 0.5);
      expect(_foldTransition(tester, panel)?.sizeFactor.value, 1);
      expect(find.text(_reasoning), findsOneWidget);
    });
  });
}
