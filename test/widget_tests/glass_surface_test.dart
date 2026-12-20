// ============================================================
// 🧊 Glass-Paper Design Kit · 组件测试
//
// 锁定全站设计底座的渲染与交互契约：纯净画布默认不画网格线、玻璃脚手架
// 全透明、玻璃卡片 / 胶囊 / 圆钮 / 主按钮的点击行为、长列表纸卡与分组发丝
// 线，以及弹窗 / 对话框的统一外壳。另锁定触屏高亮契约（主题 focus / hover
// 透明）、滚动容器用纸胶囊 [PaperPill]，以及各原语 InkWell 不吃焦点 / hover
// 叠层。
// ============================================================

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';

const Size _viewport = Size(600, 900);

void _noop() {}

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  bool dark = false,
}) async {
  tester.view.physicalSize = _viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
      home: home,
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('AppTheme · 触屏高亮', () {
    test('亮 / 暗主题都关闭 focus 与 hover 叠层', () {
      for (final theme in <ThemeData>[
        AppTheme.lightTheme(),
        AppTheme.darkTheme(),
      ]) {
        // InkPaper 只跑 Android 触屏：硬件键 / 返回键 / IME 一旦把
        // FocusHighlightMode 切成 traditional，Material 默认的灰黑 focus /
        // hover 叠层会在任意 InkWell / ListTile 上留一块常驻框。
        expect(theme.focusColor, Colors.transparent);
        expect(theme.hoverColor, Colors.transparent);
      }
    });
  });

  group('GlassPaperBackdrop', () {
    testWidgets('亮色纯净 #F5F5F7 画布，默认无网格 / 无水墨晕染', (tester) async {
      await _pump(
        tester,
        const Scaffold(body: GlassPaperBackdrop(child: Text('纸面'))),
      );

      final backdrop = tester.widget<GlassPaperBackdrop>(
        find.byType(GlassPaperBackdrop),
      );
      expect(backdrop.showGrid, isFalse);
      expect(backdrop.gridExtent, 26);
      expect(backdrop.showAccents, isTrue);
      expect(find.text('纸面'), findsOneWidget);
      final decoration = tester
          .widget<DecoratedBox>(
            find
                .descendant(
                  of: find.byType(GlassPaperBackdrop),
                  matching: find.byType(DecoratedBox),
                )
                .first,
          )
          .decoration as BoxDecoration;
      expect(decoration.color, AppTheme.backgroundColor);
      expect(decoration.gradient, isNull);
      expect(
        find.descendant(
          of: find.byType(GlassPaperBackdrop),
          matching: find.byType(CustomPaint),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('暗色为纯黑 OLED 画布，显式开启 showGrid 仍可绘制', (tester) async {
      await _pump(
        tester,
        const Scaffold(
          body: GlassPaperBackdrop(showGrid: true, showAccents: false),
        ),
        dark: true,
      );

      final backdrop = tester.widget<GlassPaperBackdrop>(
        find.byType(GlassPaperBackdrop),
      );
      expect(backdrop.showGrid, isTrue);
      expect(backdrop.showAccents, isFalse);
      final decoration = tester
          .widget<DecoratedBox>(
            find
                .descendant(
                  of: find.byType(GlassPaperBackdrop),
                  matching: find.byType(DecoratedBox),
                )
                .first,
          )
          .decoration as BoxDecoration;
      expect(decoration.color, AppTheme.darkBackgroundColor);
      expect(decoration.gradient, isNull);
      expect(
        find.descendant(
          of: find.byType(GlassPaperBackdrop),
          matching: find.byType(CustomPaint),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('GlassMaterial', () {
    test('亮 / 暗与悬浮预设的 tintAmount 与折射参数', () {
      final light = GlassMaterial.settings(isDark: false);
      expect(light.tintAmount, 0.18);
      expect(light.refractionHeight, 16);
      expect(light.refractionAmount, 42);

      final lightFloating = GlassMaterial.settings(
        isDark: false,
        floating: true,
      );
      expect(lightFloating.tintAmount, 0.24);
      expect(lightFloating.refractionHeight, 16);
      expect(lightFloating.refractionAmount, 42);

      final dark = GlassMaterial.settings(isDark: true);
      expect(dark.tintAmount, 0.22);
      expect(dark.refractionHeight, 16);
      expect(dark.refractionAmount, 42);

      final darkFloating = GlassMaterial.settings(
        isDark: true,
        floating: true,
      );
      expect(darkFloating.tintAmount, 0.28);
      expect(darkFloating.refractionHeight, 16);
      expect(darkFloating.refractionAmount, 42);
    });

    test('crystalTint 为纯白低透明，celadonTint 兼容转发', () {
      for (final isDark in <bool>[false, true]) {
        final tint = GlassMaterial.crystalTint(isDark: isDark);
        expect(tint.r, 1);
        expect(tint.g, 1);
        expect(tint.b, 1);
        expect(tint.a, closeTo(isDark ? 0.16 : 0.10, 1e-6));
        expect(GlassMaterial.celadonTint(isDark: isDark), tint);
        expect(
          GlassMaterial.celadonTint(isDark: isDark, alpha: 0.3).a,
          closeTo(0.3, 1e-6),
        );
        expect(GlassMaterial.appearance(isDark: isDark).tint, tint);
      }
    });
  });

  group('GlassSpecular', () {
    test('138° 镜面微高光常量与纯白低透明渐变', () {
      expect(GlassSpecular.angleDegrees, 138);
      expect(GlassSpecular.borderWidth, 1);
      for (final isDark in <bool>[false, true]) {
        final gradient = GlassSpecular.gradient(isDark: isDark);
        for (final color in gradient.colors) {
          expect(color.r, 1);
          expect(color.g, 1);
          expect(color.b, 1);
          expect(color.a, lessThanOrEqualTo(0.78));
        }
        expect(gradient.colors.first.a, greaterThan(gradient.colors.last.a));
      }
    });
  });

  group('GlassScaffold', () {
    testWidgets('透明 Scaffold + 透明居中 AppBar', (tester) async {
      await _pump(
        tester,
        Builder(
          builder: (context) => GlassScaffold(
            appBar: GlassScaffold.buildGlassAppBar(context, title: '设置'),
            body: const Text('页面内容'),
          ),
        ),
      );

      expect(find.byType(GlassPaperBackdrop), findsOneWidget);
      expect(
        tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
        Colors.transparent,
      );
      final appBar = tester.widget<AppBar>(find.byType(AppBar));
      expect(appBar.backgroundColor, Colors.transparent);
      expect(appBar.elevation, 0);
      expect(appBar.scrolledUnderElevation, 0);
      expect(appBar.surfaceTintColor, Colors.transparent);
      expect(appBar.centerTitle, isTrue);
      expect(find.text('设置'), findsOneWidget);
      expect(find.text('页面内容'), findsOneWidget);
    });

    testWidgets('抽屉菜单按钮触发回调，二级页自动给返回键', (tester) async {
      var menuTaps = 0;
      await _pump(
        tester,
        Builder(
          builder: (context) => GlassScaffold(
            appBar: GlassScaffold.buildGlassAppBar(
              context,
              title: '首页',
              showMenuButton: true,
              onMenuPressed: () => menuTaps++,
            ),
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (routeContext) => GlassScaffold(
                      appBar: GlassScaffold.buildGlassAppBar(
                        routeContext,
                        title: '二级页',
                      ),
                      body: const Text('二级内容'),
                    ),
                  ),
                ),
                child: const Text('打开二级页'),
              ),
            ),
          ),
        ),
      );

      expect(find.byIcon(Icons.arrow_back_ios_new_rounded), findsNothing);
      await tester.tap(find.byIcon(Icons.menu_rounded));
      expect(menuTaps, 1);

      await tester.tap(find.text('打开二级页'));
      await tester.pumpAndSettle();
      expect(find.text('二级页'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_back_ios_new_rounded), findsOneWidget);

      await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
      await tester.pumpAndSettle();
      expect(find.text('首页'), findsOneWidget);
    });
  });

  group('GlassPanel', () {
    testWidgets('渲染自有玻璃层，支持点按与长按', (tester) async {
      var taps = 0;
      var longs = 0;
      await _pump(
        tester,
        Scaffold(
          body: Center(
            child: GlassPanel(
              onTap: () => taps++,
              onLongPress: () => longs++,
              child: const Text('玻璃卡'),
            ),
          ),
        ),
      );

      expect(find.byType(LiquidGlass), findsOneWidget);
      expect(find.byType(LiquidGlassLayer), findsOneWidget);
      expect(
        tester.widget<GlassPanel>(find.byType(GlassPanel)).borderRadius,
        AppRadius.xl,
      );
      final glass = tester.widget<LiquidGlass>(find.byType(LiquidGlass));
      expect(glass.clipBehavior, Clip.antiAlias);
      expect(
        (glass.shape as LiquidRoundedSuperellipse).borderRadius,
        AppRadius.xl,
      );
      expect(
        find.descendant(
          of: find.byType(GlassPanel),
          matching: find.byType(GlassSpecularBorder),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('玻璃卡'));
      expect(taps, 1);
      await tester.longPress(find.text('玻璃卡'));
      expect(longs, 1);
    });

    testWidgets('inExistingLayer 复用外层玻璃层', (tester) async {
      await _pump(
        tester,
        const Scaffold(
          body: Center(
            child: GlassLayerScope(
              child: GlassPanel(
                inExistingLayer: true,
                child: Text('复用'),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(LiquidGlass), findsOneWidget);
      expect(find.byType(LiquidGlassLayer), findsOneWidget);
      expect(find.text('复用'), findsOneWidget);
    });
  });

  group('GlassPill', () {
    testWidgets('图标自动套徽章，尾部部件与点按生效', (tester) async {
      var taps = 0;
      await _pump(
        tester,
        Scaffold(
          body: Center(
            child: GlassPill(
              icon: Icons.auto_awesome_outlined,
              label: '视角',
              trailing: const Text('3'),
              onTap: () => taps++,
            ),
          ),
        ),
      );

      expect(find.byType(GlassIconBadge), findsOneWidget);
      expect(find.text('视角'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      final pill = tester.widget<GlassPill>(find.byType(GlassPill));
      expect(pill.borderRadius, AppRadius.pill);
      final glass = tester.widget<LiquidGlass>(find.byType(LiquidGlass));
      expect(glass.appearance, isNull);
      expect(glass.clipBehavior, Clip.antiAlias);
      expect(
        find.descendant(
          of: find.byType(GlassPill),
          matching: find.byType(GlassSpecularBorder),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('视角'));
      expect(taps, 1);
    });

    testWidgets('selected 叠一层更浓的 crystal tint', (tester) async {
      await _pump(
        tester,
        const Scaffold(
          body: Center(
            child: GlassPill(label: '选中', selected: true),
          ),
        ),
      );

      final appearance =
          tester.widget<LiquidGlass>(find.byType(LiquidGlass)).appearance;
      expect(appearance, isNotNull);
      expect(appearance!.tint.r, 1);
      expect(appearance.tint.g, 1);
      expect(appearance.tint.b, 1);
      expect(appearance.tint.a, closeTo(0.24, 1e-6));
    });
  });

  group('PaperPill', () {
    testWidgets('滚动容器里的胶囊不引入真玻璃，图标 / 尾部件 / 回调都生效', (tester) async {
      var taps = 0;
      var longs = 0;
      const surfaceKey = ValueKey<String>('paperPillSurface');
      await _pump(
        tester,
        Scaffold(
          body: Center(
            child: PaperPill(
              surfaceKey: surfaceKey,
              icon: Icons.auto_awesome_outlined,
              label: '视角',
              trailing: const Text('3'),
              onTap: () => taps++,
              onLongPress: () => longs++,
            ),
          ),
        ),
      );

      expect(find.byType(GlassIconBadge), findsOneWidget);
      expect(find.text('视角'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(
        tester.widget<PaperPill>(find.byType(PaperPill)).borderRadius,
        AppRadius.pill,
      );
      // 捕获式折射在滚动 / 位移祖先下会把底面画到组原点。
      expect(find.byType(LiquidGlass), findsNothing);
      expect(find.byType(LiquidGlassLayer), findsNothing);
      expect(
        find.descendant(
          of: find.byType(PaperPill),
          matching: find.byType(GlassSpecularBorder),
        ),
        findsOneWidget,
      );

      // 底面就是胶囊自己的盒模型，尺寸完全同框。
      expect(
        tester.getRect(find.byKey(surfaceKey)),
        tester.getRect(find.byType(PaperPill)),
      );
      expect(
        tester.getSize(find.byType(PaperPill)).height,
        greaterThanOrEqualTo(40),
      );

      await tester.tap(find.text('视角'));
      expect(taps, 1);
      await tester.longPress(find.text('视角'));
      expect(longs, 1);

      final semantics = tester.widget<Semantics>(
        find
            .ancestor(
              of: find.byKey(surfaceKey),
              matching: find.byType(Semantics),
            )
            .first,
      );
      expect(semantics.properties.button, isTrue);
      expect(semantics.properties.selected, isFalse);
    });

    testWidgets('选中态在亮 / 暗主题下叠主色淡染与主色描边', (tester) async {
      const surfaceKey = ValueKey<String>('paperPillSelected');
      for (final dark in <bool>[false, true]) {
        await _pump(
          tester,
          const Scaffold(
            body: Center(
              child: PaperPill(
                surfaceKey: surfaceKey,
                label: '选中',
                selected: true,
                onTap: _noop,
              ),
            ),
          ),
          dark: dark,
        );

        final accent =
            dark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
        final paper = dark ? AppTheme.darkCardColor : AppTheme.surfaceColor;
        final decoration = tester
            .widget<AnimatedContainer>(find.byKey(surfaceKey))
            .decoration! as BoxDecoration;
        expect(
          decoration.color,
          Color.alphaBlend(
            accent.withValues(alpha: dark ? 0.18 : 0.12),
            paper.withValues(alpha: dark ? 0.82 : 0.88),
          ),
        );
        expect(
          decoration.border,
          Border.fromBorderSide(
            BorderSide(
              color: accent.withValues(alpha: dark ? 0.36 : 0.28),
              width: 0.75,
            ),
          ),
        );
        expect(find.byType(LiquidGlass), findsNothing);
        final semantics = tester.widget<Semantics>(
          find
              .ancestor(
                of: find.byKey(surfaceKey),
                matching: find.byType(Semantics),
              )
              .first,
        );
        expect(semantics.properties.selected, isTrue);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('未选中态用素纸底，自定义 leading 优先于 icon', (tester) async {
      const surfaceKey = ValueKey<String>('paperPillPlain');
      await _pump(
        tester,
        const Scaffold(
          body: Center(
            child: PaperPill(
              surfaceKey: surfaceKey,
              leading: Icon(Icons.tag_rounded),
              icon: Icons.auto_awesome_outlined,
              label: '标签',
            ),
          ),
        ),
      );

      final decoration = tester
          .widget<AnimatedContainer>(find.byKey(surfaceKey))
          .decoration! as BoxDecoration;
      expect(
        decoration.color,
        AppTheme.surfaceColor.withValues(alpha: 0.78),
      );
      expect(
        decoration.border,
        Border.fromBorderSide(AppTheme.hairlineBorder(false)),
      );
      expect(find.byIcon(Icons.tag_rounded), findsOneWidget);
      expect(find.byType(GlassIconBadge), findsNothing);
      // 无回调时不进按钮语义，也不插 InkWell。
      final semantics = tester.widget<Semantics>(
        find
            .ancestor(
              of: find.byKey(surfaceKey),
              matching: find.byType(Semantics),
            )
            .first,
      );
      expect(semantics.properties.button, isFalse);
      expect(find.byType(InkWell), findsNothing);
    });
  });

  group('InkWell · 焦点与按压加固', () {
    testWidgets('亮色：都不吃焦点 / hover，真玻璃与纸胶囊不产生涟漪', (tester) async {
      await _pump(
        tester,
        const Scaffold(
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              GlassPanel(onTap: _noop, child: Text('玻璃卡')),
              GlassPill(label: '玻璃胶囊', onTap: _noop),
              PaperPill(label: '纸胶囊', onTap: _noop),
              PaperSurfaceCard(onTap: _noop, child: Text('纸卡')),
            ],
          ),
        ),
      );

      final wells = tester.widgetList<InkWell>(find.byType(InkWell)).toList();
      expect(wells, hasLength(4));
      for (final well in wells) {
        expect(well.canRequestFocus, isFalse);
        expect(well.focusColor, Colors.transparent);
        expect(well.hoverColor, Colors.transparent);
        // Material 3 默认的 InkSparkle 是自定义片元着色器，与 LiquidGlass 同层
        // 叠画会在点击 / 弹窗时留下黑灰残影。
        expect(well.splashFactory, NoSplash.splashFactory);
        expect(well.splashColor, Colors.transparent);
        expect(well.borderRadius, isNotNull);
        expect(
          well.highlightColor,
          AppTheme.textPrimaryColor.withValues(alpha: 0.06),
        );
      }
      for (final glass
          in tester.widgetList<LiquidGlass>(find.byType(LiquidGlass))) {
        expect(glass.clipBehavior, Clip.antiAlias);
      }
    });

    testWidgets('暗色：玻璃与纸胶囊的按压高光改用白色淡叠', (tester) async {
      await _pump(
        tester,
        const Scaffold(
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              GlassPanel(onTap: _noop, child: Text('玻璃卡')),
              GlassPill(label: '玻璃胶囊', onTap: _noop),
              PaperPill(label: '纸胶囊', onTap: _noop),
            ],
          ),
        ),
        dark: true,
      );

      final wells = tester.widgetList<InkWell>(find.byType(InkWell)).toList();
      expect(wells, hasLength(3));
      for (final well in wells) {
        expect(well.canRequestFocus, isFalse);
        expect(well.focusColor, Colors.transparent);
        expect(well.hoverColor, Colors.transparent);
        expect(well.splashFactory, NoSplash.splashFactory);
        expect(well.splashColor, Colors.transparent);
        expect(well.borderRadius, isNotNull);
        expect(well.highlightColor, Colors.white.withValues(alpha: 0.08));
      }
      for (final glass
          in tester.widgetList<LiquidGlass>(find.byType(LiquidGlass))) {
        expect(glass.clipBehavior, Clip.antiAlias);
      }
    });
  });

  group('PaperSurfaceCard', () {
    testWidgets('亮色半透纸底 + 发丝描边 + 轻影', (tester) async {
      var taps = 0;
      await _pump(
        tester,
        Scaffold(
          body: Center(
            child: PaperSurfaceCard(
              onTap: () => taps++,
              child: const Text('纸卡'),
            ),
          ),
        ),
      );

      final card = tester.widget<PaperSurfaceCard>(
        find.byType(PaperSurfaceCard),
      );
      expect(card.borderRadius, AppRadius.xl);
      expect(find.byType(LiquidGlass), findsNothing);
      expect(find.byType(LiquidGlassLayer), findsNothing);
      expect(
        find.descendant(
          of: find.byType(PaperSurfaceCard),
          matching: find.byType(GlassSpecularBorder),
        ),
        findsOneWidget,
      );
      final decoration = tester
          .widget<DecoratedBox>(
            find
                .descendant(
                  of: find.byType(PaperSurfaceCard),
                  matching: find.byType(DecoratedBox),
                )
                .first,
          )
          .decoration as BoxDecoration;
      expect(
        decoration.color,
        AppTheme.surfaceColor.withValues(alpha: 0.88),
      );
      expect(
        decoration.border,
        Border.fromBorderSide(AppTheme.hairlineBorder(false)),
      );
      expect(decoration.boxShadow, AppTheme.paperCardShadow());
      await tester.tap(find.text('纸卡'));
      expect(taps, 1);
    });

    testWidgets('暗色改用暗纸底且不投影', (tester) async {
      await _pump(
        tester,
        const Scaffold(
          body: Center(child: PaperSurfaceCard(child: Text('暗纸卡'))),
        ),
        dark: true,
      );

      final decoration = tester
          .widget<DecoratedBox>(
            find
                .descendant(
                  of: find.byType(PaperSurfaceCard),
                  matching: find.byType(DecoratedBox),
                )
                .first,
          )
          .decoration as BoxDecoration;
      expect(
        decoration.color,
        AppTheme.darkCardColor.withValues(alpha: 0.82),
      );
      expect(
        decoration.border,
        Border.fromBorderSide(AppTheme.hairlineBorder(true)),
      );
      expect(decoration.boxShadow, isEmpty);
    });
  });

  group('PaperGroupContainer', () {
    testWidgets('多个子行共用一块纸面，行间只有发丝线', (tester) async {
      await _pump(
        tester,
        const Scaffold(
          body: Padding(
            padding: EdgeInsets.all(16),
            child: PaperGroupContainer(
              children: <Widget>[
                Padding(padding: EdgeInsets.all(12), child: Text('第一行')),
                Padding(padding: EdgeInsets.all(12), child: Text('第二行')),
                Padding(padding: EdgeInsets.all(12), child: Text('第三行')),
              ],
            ),
          ),
        ),
      );

      expect(find.byType(Card), findsNothing);
      expect(find.byType(Divider), findsNothing);
      expect(find.byType(LiquidGlass), findsNothing);
      expect(find.byType(LiquidGlassLayer), findsNothing);
      final group = tester.widget<PaperGroupContainer>(
        find.byType(PaperGroupContainer),
      );
      expect(group.borderRadius, AppRadius.lg);
      expect(group.dividerInset, AppSpacing.lg);
      expect(
        tester
            .widget<PaperSurfaceCard>(find.byType(PaperSurfaceCard))
            .borderRadius,
        AppRadius.lg,
      );
      final separators = tester
          .widgetList<SizedBox>(
            find.descendant(
              of: find.byType(PaperGroupContainer),
              matching: find.byType(SizedBox),
            ),
          )
          .where((box) => box.height == 0.75)
          .length;
      expect(separators, 2);
    });
  });

  group('GlassIconBadge', () {
    testWidgets('默认主色淡底圆形徽章', (tester) async {
      await _pump(
        tester,
        const Scaffold(
          body: Center(
            child: GlassIconBadge(icon: Icons.tune_rounded),
          ),
        ),
      );

      final decoration = tester
          .widget<DecoratedBox>(
            find.descendant(
              of: find.byType(GlassIconBadge),
              matching: find.byType(DecoratedBox),
            ),
          )
          .decoration as BoxDecoration;
      expect(decoration.shape, BoxShape.circle);
      expect(
        decoration.color,
        AppTheme.primaryColor.withValues(alpha: 0.12),
      );
      final icon = tester.widget<Icon>(find.byType(Icon));
      expect(icon.size, 14);
      expect(icon.color, AppTheme.primaryColor);
    });

    testWidgets('暗色与自定义色 / 尺寸', (tester) async {
      await _pump(
        tester,
        const Scaffold(
          body: Center(
            child: GlassIconBadge(
              icon: Icons.history_rounded,
              color: AppTheme.warmStoneColor,
              size: 30,
              iconSize: 18,
            ),
          ),
        ),
        dark: true,
      );

      final decoration = tester
          .widget<DecoratedBox>(
            find.descendant(
              of: find.byType(GlassIconBadge),
              matching: find.byType(DecoratedBox),
            ),
          )
          .decoration as BoxDecoration;
      expect(
        decoration.color,
        AppTheme.warmStoneColor.withValues(alpha: 0.16),
      );
      final icon = tester.widget<Icon>(find.byType(Icon));
      expect(icon.size, 18);
      expect(icon.color, AppTheme.warmStoneColor);
      expect(
        tester.getSize(find.byType(GlassIconBadge)),
        const Size(30, 30),
      );
    });
  });

  group('GlassCircleButton', () {
    testWidgets('默认 30dp，点击回调生效', (tester) async {
      var taps = 0;
      const key = ValueKey<String>('circle');
      await _pump(
        tester,
        Scaffold(
          body: Center(
            child: GlassCircleButton(
              semanticsKey: key,
              icon: Icons.close_rounded,
              label: '关闭',
              onTap: () => taps++,
            ),
          ),
        ),
      );

      expect(
        tester.getSize(find.byType(GlassCircleButton)),
        const Size(30, 30),
      );
      expect(
        tester.widget<Semantics>(find.byKey(key)).properties.enabled,
        isTrue,
      );
      expect(
        tester
            .widget<GlassSpecularBorder>(
              find.descendant(
                of: find.byType(GlassCircleButton),
                matching: find.byType(GlassSpecularBorder),
              ),
            )
            .width,
        GlassSpecular.borderWidth,
      );
      final decoration = tester
          .widget<DecoratedBox>(
            find
                .descendant(
                  of: find.byType(GlassCircleButton),
                  matching: find.byType(DecoratedBox),
                )
                .first,
          )
          .decoration as BoxDecoration;
      expect(decoration.gradient, isNull);
      expect(decoration.border, isNull);
      expect(
        decoration.color,
        AppTheme.surfaceColor.withValues(alpha: 0.72),
      );
      await tester.tap(find.byIcon(Icons.close_rounded));
      expect(taps, 1);
    });

    testWidgets('禁用时语义关闭且吞掉点击', (tester) async {
      const key = ValueKey<String>('circle-disabled');
      await _pump(
        tester,
        const Scaffold(
          body: Center(
            child: GlassCircleButton(
              semanticsKey: key,
              icon: Icons.close_rounded,
              label: '关闭',
            ),
          ),
        ),
      );

      expect(
        tester.widget<Semantics>(find.byKey(key)).properties.enabled,
        isFalse,
      );
      expect(
        tester
            .widget<GlassSpecularBorder>(
              find.descendant(
                of: find.byType(GlassCircleButton),
                matching: find.byType(GlassSpecularBorder),
              ),
            )
            .opacity,
        0.35,
      );
      await tester.tap(find.byIcon(Icons.close_rounded));
      expect(tester.takeException(), isNull);
    });
  });

  group('GlassPrimaryButton', () {
    testWidgets('主色胶囊主按钮可点击，禁用后不触发', (tester) async {
      var taps = 0;
      await _pump(
        tester,
        Scaffold(
          body: Center(
            child: GlassPrimaryButton(
              label: '开始洞察',
              onPressed: () => taps++,
            ),
          ),
        ),
      );

      final enabled = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(enabled.onPressed, isNotNull);
      final shape = enabled.style!.shape!.resolve(<WidgetState>{});
      expect(shape, isA<StadiumBorder>());
      expect(
        find.descendant(
          of: find.byType(GlassPrimaryButton),
          matching: find.byType(GlassSpecularBorder),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('开始洞察'));
      expect(taps, 1);

      await _pump(
        tester,
        const Scaffold(
          body: Center(child: GlassPrimaryButton(label: '禁用')),
        ),
      );
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
    });
  });

  group('GlassSectionHeader', () {
    testWidgets('12.5sp w600 柔和墨色标签', (tester) async {
      await _pump(
        tester,
        const Scaffold(body: GlassSectionHeader(title: '外观')),
      );

      final text = tester.widget<Text>(find.text('外观'));
      expect(text.style?.fontSize, 12.5);
      expect(text.style?.fontWeight, FontWeight.w600);
      expect(
        text.style?.color,
        isNot(AppTheme.textPrimaryColor),
      );
    });
  });

  group('GlassSheetSurface', () {
    testWidgets('顶部 26 圆角 + 背景模糊 + 拖手', (tester) async {
      await _pump(
        tester,
        const Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: GlassSheetSurface(
              child: SizedBox(height: 120, child: Text('弹窗内容')),
            ),
          ),
        ),
      );

      expect(
        tester
            .widget<GlassSheetSurface>(find.byType(GlassSheetSurface))
            .borderRadius,
        AppRadius.sheet,
      );
      final clip = tester.widget<ClipRRect>(
        find.descendant(
          of: find.byType(GlassSheetSurface),
          matching: find.byType(ClipRRect),
        ),
      );
      expect(
        clip.borderRadius,
        const BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
      );
      expect(
        find.descendant(
          of: find.byType(GlassSheetSurface),
          matching: find.byType(GlassSpecularBorder),
        ),
        findsOneWidget,
      );
      expect(find.byType(BackdropFilter), findsOneWidget);
      final filter = tester.widget<BackdropFilter>(find.byType(BackdropFilter));
      expect(filter.filter, isA<ui.ImageFilter>());
      expect(
        tester.getSize(
          find.byWidgetPredicate(
            (widget) => widget is SizedBox && widget.width == 36,
          ),
        ),
        const Size(36, 4),
      );
      expect(find.text('弹窗内容'), findsOneWidget);
    });

    testWidgets('showGlassBottomSheet 打开并可关闭', (tester) async {
      await _pump(
        tester,
        Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => TextButton(
                onPressed: () => showGlassBottomSheet<void>(
                  context: context,
                  builder: (sheetContext) => Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        const Text('底部弹窗'),
                        TextButton(
                          onPressed: () => Navigator.of(sheetContext).pop(),
                          child: const Text('关闭弹窗'),
                        ),
                      ],
                    ),
                  ),
                ),
                child: const Text('打开弹窗'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开弹窗'));
      await tester.pumpAndSettle();
      expect(find.byType(GlassSheetSurface), findsOneWidget);
      expect(find.text('底部弹窗'), findsOneWidget);

      await tester.tap(find.text('关闭弹窗'));
      await tester.pumpAndSettle();
      expect(find.byType(GlassSheetSurface), findsNothing);
    });
  });

  group('showGlassDialog', () {
    testWidgets('统一 20dp 圆角仍可承载 AlertDialog', (tester) async {
      await _pump(
        tester,
        Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => TextButton(
                onPressed: () => showGlassDialog<void>(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    title: const Text('对话框'),
                    content: const Text('对话框内容'),
                    actions: <Widget>[
                      TextButton(
                        onPressed: () => Navigator.of(dialogContext).pop(),
                        child: const Text('好'),
                      ),
                    ],
                  ),
                ),
                child: const Text('打开对话框'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开对话框'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      final dialogContext = tester.element(find.byType(AlertDialog));
      final shape =
          Theme.of(dialogContext).dialogTheme.shape! as RoundedRectangleBorder;
      expect(
        shape.borderRadius,
        BorderRadius.circular(AppRadius.xl),
      );

      await tester.tap(find.text('好'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });
  });
}
