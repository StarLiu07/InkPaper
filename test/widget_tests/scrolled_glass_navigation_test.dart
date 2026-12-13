// ============================================================
// 📖 帮助中心 · 滚动区真玻璃清理回归
//
// 分类条是横向 ListView，内容区是纵向 SingleChildScrollView。真玻璃
// （GlassLayerScope / GlassPill / LiquidGlassLayer）在滚动 / 位移祖先下会把
// 底面画到组原点，留下脱离内容的深灰框。这里锁死帮助中心整页不再出现液态
// 玻璃，并验证分类胶囊落在纯盒模型 PaperPill 上、交互选中正常。
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/screens/help_screen.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';

const Size _wideViewport = Size(800, 1400);
const Size _narrowViewport = Size(360, 760);

Key _categoryKey(int index) => ValueKey<String>('helpCategory_$index');

Future<void> _pumpHelpScreen(
  WidgetTester tester, {
  Size viewport = _wideViewport,
}) async {
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh', 'CN'),
      supportedLocales: const <Locale>[Locale('zh', 'CN'), Locale('en', 'US')],
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppLocalizationsSimple.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.lightTheme(),
      home: const HelpScreen(),
    ),
  );
  await tester.pumpAndSettle();
}

ScrollableState _scrollableOf(WidgetTester tester, Finder ancestor) {
  return tester.state<ScrollableState>(
    find.descendant(of: ancestor, matching: find.byType(Scrollable)).first,
  );
}

void main() {
  group('HelpScreen · 滚动区玻璃清理', () {
    testWidgets('NAV-01 整页及内容滚动后均不渲染液态玻璃', (tester) async {
      await _pumpHelpScreen(tester);

      expect(find.byType(LiquidGlass), findsNothing);
      expect(find.byType(LiquidGlassLayer), findsNothing);
      expect(find.byType(GlassPill), findsNothing);

      final content = find.byType(SingleChildScrollView);
      expect(content, findsOneWidget);
      final scrollable = _scrollableOf(tester, content);
      expect(scrollable.position.maxScrollExtent, greaterThan(0));

      await tester.drag(content, const Offset(0, -420));
      await tester.pumpAndSettle();
      expect(scrollable.position.pixels, greaterThan(0));

      expect(find.byType(PaperPill), findsWidgets);
      expect(find.byType(LiquidGlass), findsNothing);
      expect(find.byType(LiquidGlassLayer), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('NAV-02 横向分类条用 PaperPill 并能随内容滚动', (tester) async {
      await _pumpHelpScreen(tester, viewport: _narrowViewport);

      final list = find.byType(ListView);
      expect(list, findsOneWidget);
      // 横向 ListView 只构建视口内的胶囊，窄屏下不要求一次建满 6 颗。
      expect(
        find.descendant(of: list, matching: find.byType(PaperPill)),
        findsWidgets,
      );
      expect(
        find.descendant(of: list, matching: find.byType(GlassPill)),
        findsNothing,
      );
      expect(
        find.descendant(of: list, matching: find.byType(LiquidGlassLayer)),
        findsNothing,
      );

      final scrollable = _scrollableOf(tester, list);
      expect(scrollable.position.maxScrollExtent, greaterThan(0));
      await tester.drag(list, const Offset(-240, 0));
      await tester.pumpAndSettle();
      expect(scrollable.position.pixels, greaterThan(0));

      expect(find.byType(LiquidGlass), findsNothing);
      expect(find.byType(LiquidGlassLayer), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('NAV-03 点击分类胶囊切换选中态并联动内容', (tester) async {
      await _pumpHelpScreen(tester);

      PaperPill categoryPill(int index) =>
          tester.widget<PaperPill>(find.byKey(_categoryKey(index)));
      expect(categoryPill(0).selected, isTrue);
      expect(categoryPill(5).selected, isFalse);

      final categoryChip = find.descendant(
        of: find.byType(ListView),
        matching: find.text('常见问题'),
      );
      expect(categoryChip, findsOneWidget);
      await tester.tap(categoryChip);
      await tester.pumpAndSettle();

      expect(categoryPill(5).selected, isTrue);
      expect(categoryPill(0).selected, isFalse);
      expect(
        find.byKey(const ValueKey<String>('glassAccordionContent_help-5-0')),
        findsOneWidget,
      );
      expect(find.byType(LiquidGlass), findsNothing);
      expect(find.byType(LiquidGlassLayer), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
