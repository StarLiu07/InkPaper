// ============================================================
// 🪟 滚动流纸面回归 · 关于 / 反馈 / Memos 导入 / 引导
//
// 这几页的卡片与胶囊曾用真玻璃（GlassPanel / GlassPill + GlassLayerScope），
// 但它们都长在 SingleChildScrollView / ListView / PageView + SlideTransition
// 里。玻璃层按捕获时的组原点绘制底面，滚动或页面位移后就和组件自身错位，
// 真机上表现为卡片下半截的深灰黑框、胶囊底面被裁掉只剩悬空文字。这里锁死
// 滚动流内只落纯盒模型（PaperSurfaceCard / PaperPill），并覆盖窄屏、位移
// 祖先、滚动、亮 / 暗主题与点击交互。
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/config/app_config.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/screens/about_screen.dart';
import 'package:inkpaper/screens/feedback_screen.dart';
import 'package:inkpaper/screens/memos_import_screen.dart';
import 'package:inkpaper/screens/onboarding_screen.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Size _narrowViewport = Size(320, 720);

const String _quickFeedback = '界面清爽，用起来顺手';

const List<String> _themeLabels = <String>['浅色', '暗色'];

/// 滚动容器里不允许出现的真玻璃组件。
void _expectNoGlass() {
  expect(find.byType(LiquidGlass), findsNothing);
  expect(find.byType(LiquidGlassLayer), findsNothing);
  expect(find.byType(GlassPanel), findsNothing);
  expect(find.byType(GlassPill), findsNothing);
}

/// 纸面容器必须与卡片自身同框，不能漂到组原点。
void _expectSurfaceTracksWidget(
  WidgetTester tester,
  Finder widget, {
  required String reason,
}) {
  final surface =
      find.descendant(of: widget, matching: find.byType(DecoratedBox)).first;
  expect(tester.getRect(surface), tester.getRect(widget), reason: reason);
}

Future<void> _pumpScreen(
  WidgetTester tester,
  Widget screen, {
  required bool dark,
  Offset offset = Offset.zero,
}) async {
  tester.view.physicalSize = _narrowViewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(<String, Object>{});

  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
      locale: const Locale('zh'),
      supportedLocales: const <Locale>[Locale('zh'), Locale('en')],
      // 展开的 delegates 不是编译期常量，这个列表没法写成 const。
      // ignore: prefer_const_literals_to_create_immutables
      localizationsDelegates: <LocalizationsDelegate<dynamic>>[
        AppLocalizationsSimple.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      // 位移祖先：模拟滚动 / 页面切换后控件不在页面原点的情况。
      home: Transform.translate(offset: offset, child: screen),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _pillOf(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(PaperPill)).first;

void main() {
  for (var i = 0; i < _themeLabels.length; i++) {
    final dark = i == 1;
    final label = _themeLabels[i];

    testWidgets('SGR-01 关于页 $label：英雄卡是纸卡，滚动后仍无玻璃', (tester) async {
      await _pumpScreen(
        tester,
        const AboutScreen(),
        dark: dark,
        offset: const Offset(7, 11),
      );

      _expectNoGlass();

      final hero = find.ancestor(
        of: find.text(AppConfig.appName),
        matching: find.byType(PaperSurfaceCard),
      );
      expect(hero, findsOneWidget);
      _expectSurfaceTracksWidget(tester, hero, reason: '英雄卡纸面必须与卡片同框');

      await tester.drag(
        find.byType(SingleChildScrollView).first,
        const Offset(0, -360),
      );
      await tester.pumpAndSettle();

      // 滚动后卡片被移出视口，但仍是纸卡，且不引入任何玻璃层。
      expect(
        find.ancestor(
          of: find.text(AppConfig.appName),
          matching: find.byType(PaperSurfaceCard),
        ),
        findsOneWidget,
      );
      _expectSurfaceTracksWidget(
        tester,
        find
            .ancestor(
              of: find.text(AppConfig.appName),
              matching: find.byType(PaperSurfaceCard),
            )
            .first,
        reason: '滚动后英雄卡纸面仍须与卡片同框',
      );
      _expectNoGlass();
      expect(tester.takeException(), isNull);
    });

    testWidgets('SGR-02 反馈页 $label：胶囊是 PaperPill，点标签仍能填表', (tester) async {
      await _pumpScreen(
        tester,
        const FeedbackScreen(),
        dark: dark,
        offset: const Offset(5, 9),
      );

      _expectNoGlass();

      // 4 条快捷反馈 + 5 个反馈类型。
      expect(find.byType(PaperPill), findsNWidgets(9));
      for (final text in <String>[_quickFeedback, '功能建议', '问题反馈', '其他']) {
        expect(_pillOf(text), findsOneWidget);
        _expectSurfaceTracksWidget(
          tester,
          _pillOf(text),
          reason: '$text 胶囊底面必须与胶囊同框',
        );
      }

      // 快捷反馈：点一下就填进反馈内容输入框，并把类型复位到「功能建议」。
      await tester.ensureVisible(_pillOf(_quickFeedback));
      await tester.tap(_pillOf(_quickFeedback));
      await tester.pumpAndSettle();

      final formFields = tester.widgetList<TextFormField>(
        find.byType(TextFormField),
      );
      expect(formFields.last.controller?.text, _quickFeedback);
      expect(
        tester.widget<Text>(find.text('功能建议')).style?.fontWeight,
        FontWeight.w600,
      );

      // 反馈类型：切换后选中态跟着走。
      await tester.ensureVisible(_pillOf('问题反馈'));
      await tester.tap(_pillOf('问题反馈'));
      await tester.pumpAndSettle();

      expect(
        tester.widget<Text>(find.text('问题反馈')).style?.fontWeight,
        FontWeight.w600,
      );
      expect(
        tester.widget<Text>(find.text('功能建议')).style?.fontWeight,
        FontWeight.w500,
      );
      _expectNoGlass();
      expect(tester.takeException(), isNull);
    });

    testWidgets('SGR-03 Memos 导入页 $label：说明卡是纸卡，读取范围仍可切换', (tester) async {
      await _pumpScreen(
        tester,
        const MemosImportScreen(),
        dark: dark,
        offset: const Offset(3, 13),
      );

      _expectNoGlass();

      final intro = find.ancestor(
        of: find.byIcon(Icons.info_outline_rounded),
        matching: find.byType(PaperSurfaceCard),
      );
      expect(intro, findsOneWidget);
      _expectSurfaceTracksWidget(tester, intro, reason: '说明卡纸面必须与卡片同框');

      // 默认「最多 500 条」，切到「最多 2 万条」。
      final chipFinder = find.ancestor(
        of: find.text('最多 2 万条'),
        matching: find.byType(ChoiceChip),
      );
      await tester.scrollUntilVisible(
        chipFinder,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      var chips = tester.widgetList<ChoiceChip>(find.byType(ChoiceChip));
      expect(chips.elementAt(1).selected, isTrue);

      await tester.tap(chipFinder);
      await tester.pumpAndSettle();

      chips = tester.widgetList<ChoiceChip>(find.byType(ChoiceChip));
      expect(chips.elementAt(2).selected, isTrue);
      expect(chips.elementAt(1).selected, isFalse);

      // 滚动到表单底部再回滚，纸面卡片仍不引入玻璃层。
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -240));
      await tester.pumpAndSettle();
      _expectNoGlass();
      expect(tester.takeException(), isNull);
    });

    testWidgets('SGR-04 引导页 $label：亮点卡是纸卡，翻页后仍无玻璃', (tester) async {
      await _pumpScreen(
        tester,
        const OnboardingScreen(),
        dark: dark,
        offset: const Offset(6, 8),
      );

      // 引导卡长在 PageView + SlideTransition 里，位移祖先最常见。
      expect(find.byType(SlideTransition), findsWidgets);
      _expectNoGlass();

      final firstCard = find.ancestor(
        of: find.text('随手记录'),
        matching: find.byType(PaperSurfaceCard),
      );
      expect(firstCard, findsOneWidget);
      _expectSurfaceTracksWidget(tester, firstCard, reason: '引导卡纸面必须与卡片同框');

      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();

      expect(find.text('用标签整理'), findsOneWidget);
      expect(
        find.ancestor(
          of: find.text('用标签整理'),
          matching: find.byType(PaperSurfaceCard),
        ),
        findsOneWidget,
      );
      _expectNoGlass();
      expect(tester.takeException(), isNull);
    });
  }
}
