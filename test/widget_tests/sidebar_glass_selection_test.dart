import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/sidebar.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrap(String location) => ChangeNotifierProvider(
      create: (_) => AppProvider(),
      child: MaterialApp.router(
        routerConfig: GoRouter(
          initialLocation: location,
          routes: [
            GoRoute(
              path: '/',
              builder: (context, state) => const Sidebar(),
            ),
            GoRoute(
              path: '/random-review',
              builder: (context, state) => const Sidebar(),
            ),
          ],
        ),
      ),
    );

const _selectedRow = ValueKey('sidebarSelectedRow');
const _mediaToggle = ValueKey('sidebarMediaFilterToggle');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('SBG-01 只有选中项带纯中性高亮胶囊，抽屉内无液态玻璃', (tester) async {
    await tester.pumpWidget(_wrap('/'));
    // 侧栏已不再播逐项入场动画，推一帧让首帧布局稳定即可
    await tester.pump(const Duration(milliseconds: 1200));

    expect(find.text('全部笔记'), findsOneWidget);
    expect(find.byKey(_selectedRow), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text('全部笔记'),
        matching: find.byKey(_selectedRow),
      ),
      findsOneWidget,
    );

    // 未选中项不应该连带铺底色
    expect(
      find.ancestor(of: find.text('随机回顾'), matching: find.byKey(_selectedRow)),
      findsNothing,
    );

    final row = tester.widget<Container>(find.byKey(_selectedRow));
    final decoration = row.decoration! as BoxDecoration;
    expect(decoration.color, AppTheme.surfaceColor);
    expect(decoration.borderRadius, BorderRadius.circular(AppRadius.md));
    expect(decoration.gradient, isNull);
    expect(decoration.boxShadow, isNull);

    // 抽屉长滚动容器内绝不允许出现 LiquidGlassLayer。
    expect(find.byType(LiquidGlassLayer), findsNothing);

    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('SBG-02 切到随机回顾后底色跟着选中项走', (tester) async {
    await tester.pumpWidget(_wrap('/random-review'));
    await tester.pump(const Duration(milliseconds: 1200));

    expect(
      find.ancestor(
        of: find.text('随机回顾'),
        matching: find.byKey(_selectedRow),
      ),
      findsOneWidget,
    );
    expect(
      find.ancestor(of: find.text('全部笔记'), matching: find.byKey(_selectedRow)),
      findsNothing,
    );
    expect(find.byKey(_selectedRow), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('SBG-03 菜单文案「周期回顾」', (tester) async {
    await tester.pumpWidget(_wrap('/'));
    await tester.pump(const Duration(milliseconds: 1200));

    expect(find.text('周期回顾'), findsOneWidget);
    expect(find.text('回顾'), findsNothing);

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('SBG-04「有图片 / 有视频」默认收在「全部笔记」下面', (tester) async {
    await tester.pumpWidget(_wrap('/'));
    await tester.pump(const Duration(milliseconds: 1200));

    // 顶层不再平铺这两个筛选项
    expect(find.text('有图片'), findsNothing);
    expect(find.text('有视频'), findsNothing);
    expect(find.byKey(_mediaToggle), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('SBG-05 点箭头展开出两个筛选，再点收起', (tester) async {
    await tester.pumpWidget(_wrap('/'));
    await tester.pump(const Duration(milliseconds: 1200));

    await tester.tap(find.byKey(_mediaToggle));
    await tester.pumpAndSettle();

    expect(find.text('有图片'), findsOneWidget);
    expect(find.text('有视频'), findsOneWidget);

    await tester.tap(find.byKey(_mediaToggle));
    await tester.pumpAndSettle();

    expect(find.text('有图片'), findsNothing);
    expect(find.text('有视频'), findsNothing);

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('SBG-06「全部标签」与上方菜单项左对齐', (tester) async {
    await tester.pumpWidget(_wrap('/'));
    // 必须等入场动画播完：SlideTransition 会把整行水平位移 -0.3 屏宽，
    // 动画没结束时测出来的左边缘是负值，会误判成布局错位。
    await tester.pumpAndSettle();

    final tags = find.text('全部标签');
    final review = find.text('周期回顾');
    expect(tags, findsOneWidget);
    expect(review, findsOneWidget);

    // 「全部标签」是单独实现的可展开项，早先自己写了一套 16/16/8 的参数，
    // 图标列比普通菜单项右移 8dp、圆角还只有一半。现在两边共用一个常量，
    // 这条测试就是防止有人再给某一行单独调参。
    expect(
      tester.getTopLeft(tags).dx,
      moreOrLessEquals(tester.getTopLeft(review).dx, epsilon: 0.5),
      reason: '两行文字的左边缘必须落在同一条竖线上',
    );

    await tester.pump(const Duration(seconds: 3));
  });
}
