// ============================================================
// 📖 帮助中心 · 玻璃砖手风琴回归
//
// 锁定帮助中心的材质与折叠契约：素纸底纹（GlassPaperBackdrop）上 6 组
// tiles 玻璃砖，「开始使用 / 常见问题」默认撑开首条，分类条联动滚动，
// 以及中 / 英文、亮 / 暗主题下的渲染。
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/screens/help_screen.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/glass_accordion.dart';

const Size _viewport = Size(800, 1400);

Key _headerKey(String value) => ValueKey<String>('glassAccordionHeader_$value');
Key _contentKey(String value) =>
    ValueKey<String>('glassAccordionContent_$value');

/// 与页面 `_sectionValue` 对齐的稳定键：主题下标-段落下标。
String _section(int topicIndex, int sectionIndex) =>
    'help-$topicIndex-$sectionIndex';

Future<void> _pumpHelpScreen(
  WidgetTester tester, {
  Locale locale = const Locale('zh', 'CN'),
  bool dark = false,
}) async {
  tester.view.physicalSize = _viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: const <Locale>[Locale('zh', 'CN'), Locale('en', 'US')],
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppLocalizationsSimple.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
      home: const HelpScreen(),
    ),
  );
  await tester.pumpAndSettle();
}

List<GlassAccordion<String>> _accordions(WidgetTester tester) => tester
    .widgetList<GlassAccordion<String>>(find.byType(GlassAccordion<String>))
    .toList();

void main() {
  group('HelpScreen · 玻璃砖手风琴', () {
    testWidgets('HELP-01 纸面底纹上渲染 6 组 tiles 玻璃砖', (tester) async {
      await _pumpHelpScreen(tester);

      expect(find.byType(GlassPaperBackdrop), findsOneWidget);

      final accordions = _accordions(tester);
      expect(accordions, hasLength(6));
      for (final accordion in accordions) {
        expect(accordion.variant, GlassAccordionVariant.tiles);
        expect(accordion.tempo, GlassAccordionTempo.standard);
        expect(accordion.bounce, isTrue);
        expect(accordion.collapsible, isTrue);
        expect(accordion.multiple, isFalse);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('HELP-02 「开始使用」首条默认展开，其余主题整块闭合', (tester) async {
      await _pumpHelpScreen(tester);

      expect(find.byKey(_contentKey(_section(0, 0))), findsOneWidget);
      expect(find.byKey(_contentKey(_section(0, 1))), findsNothing);
      // 「常见问题」同样默认撑开首条，进页就能看到砖块裂开。
      expect(find.byKey(_contentKey(_section(5, 0))), findsOneWidget);
      // 其余主题保持整块玻璃砖。
      expect(find.byKey(_contentKey(_section(1, 0))), findsNothing);
      expect(find.byKey(_contentKey(_section(2, 0))), findsNothing);
      expect(find.byKey(_contentKey(_section(3, 0))), findsNothing);
      expect(find.byKey(_contentKey(_section(4, 0))), findsNothing);
    });

    testWidgets('HELP-03 同组切换展开，再次点击收起', (tester) async {
      await _pumpHelpScreen(tester);

      await tester.tap(find.byKey(_headerKey(_section(0, 1))));
      await tester.pumpAndSettle();

      expect(find.byKey(_contentKey(_section(0, 1))), findsOneWidget);
      expect(find.byKey(_contentKey(_section(0, 0))), findsNothing);

      await tester.tap(find.byKey(_headerKey(_section(0, 1))));
      await tester.pumpAndSettle();

      expect(find.byKey(_contentKey(_section(0, 1))), findsNothing);
      expect(find.byKey(_contentKey(_section(0, 0))), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('HELP-04 点击顶部分类联动滚动无异常', (tester) async {
      await _pumpHelpScreen(tester);

      final categoryChip = find.descendant(
        of: find.byType(ListView),
        matching: find.text('常见问题'),
      );
      expect(categoryChip, findsOneWidget);

      await tester.tap(categoryChip);
      await tester.pumpAndSettle();

      // 切到 FAQ 后，首条仍然保持撑开，页面滚动到该主题。
      expect(find.byKey(_contentKey(_section(5, 0))), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('HELP-05 中文 / 英文与亮 / 暗主题均可渲染', (tester) async {
      for (final locale in const <Locale>[
        Locale('zh', 'CN'),
        Locale('en', 'US'),
      ]) {
        for (final dark in <bool>[false, true]) {
          await _pumpHelpScreen(tester, locale: locale, dark: dark);

          expect(
            find.byType(GlassPaperBackdrop),
            findsOneWidget,
            reason: '$locale / dark=$dark 缺少纸面底纹',
          );
          expect(
            _accordions(tester),
            hasLength(6),
            reason: '$locale / dark=$dark 手风琴数量不对',
          );
          expect(
            find.byKey(_contentKey(_section(0, 0))),
            findsOneWidget,
            reason: '$locale / dark=$dark 默认展开项缺失',
          );
          // 未展开条目的标题仍跟随本地化；展开状态的键不随语言变化。
          final closedTitle =
              locale.languageCode == 'zh' ? '第一次使用' : 'First-Time Setup';
          expect(find.text(closedTitle), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      }
    });
  });
}
