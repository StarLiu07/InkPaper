// ============================================================
// 🧊 AI 洞察视角 · Liquid Glass 手风琴接入
//
// 覆盖：素纸底纹 + pills 手风琴的渲染与节奏、默认展开首项、点按切换展开、
// 上下步进与关闭、长按提示词菜单，以及亮 / 暗两套主题的渲染回归。
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/screens/ai_insight_screen.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/glass_accordion.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Size _viewport = Size(600, 900);

// 内置视角 id（见 builtInInsightLenses）。
const String _defaultLens = 'default';
const String _valuesLens = 'values';

Key _headerKey(String value) => ValueKey<String>('glassAccordionHeader_$value');
Key _itemKey(String value) => ValueKey<String>('glassAccordionItem_$value');
Key _surfaceKey(String value) =>
    ValueKey<String>('glassAccordionSurface_$value');
Key _contentKey(String value) =>
    ValueKey<String>('glassAccordionContent_$value');
Key _prevKey(String value) => ValueKey<String>('glassAccordionPrev_$value');
Key _nextKey(String value) => ValueKey<String>('glassAccordionNext_$value');
Key _closeKey(String value) => ValueKey<String>('glassAccordionClose_$value');

GlassAccordion<String> _accordion(WidgetTester tester) =>
    tester.widget<GlassAccordion<String>>(
      find.byType(GlassAccordion<String>),
    );

Future<void> _pumpScreen(
  WidgetTester tester, {
  bool dark = false,
  Map<String, Object> prefs = const <String, Object>{},
  Size viewport = _viewport,
  Offset offset = Offset.zero,
}) async {
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(prefs);
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
      locale: const Locale('zh'),
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppLocalizationsSimple.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const <Locale>[Locale('zh'), Locale('en')],
      // 位移祖先：模拟 ListView 滚动 / 页面切换后控件不在页面原点的情况。
      home: Transform.translate(
        offset: offset,
        child: const AiInsightScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('AI 洞察视角 · GlassAccordion', () {
    testWidgets('AII-01 首屏渲染素纸底纹与 pills 手风琴，默认展开首项', (tester) async {
      await _pumpScreen(tester);

      expect(find.byType(GlassPaperBackdrop), findsOneWidget);
      expect(find.byType(GlassAccordion<String>), findsOneWidget);
      // 底纹必须铺满整页，否则胶囊背后没有可折射的内容。
      final backdrop = tester.getSize(find.byType(GlassPaperBackdrop));
      expect(backdrop.width, 600);
      expect(backdrop.height, greaterThan(600));

      final accordion = _accordion(tester);
      expect(accordion.variant, GlassAccordionVariant.pills);
      expect(accordion.tempo, GlassAccordionTempo.standard);
      expect(accordion.showControls, isTrue);
      expect(accordion.values, <String>{_defaultLens});

      // 「深度挖掘」既在胶囊标题里，也在展开后的卡片里。
      expect(find.byKey(_contentKey(_defaultLens)), findsOneWidget);
      expect(find.byKey(_contentKey(_valuesLens)), findsNothing);
      expect(find.text('深度挖掘'), findsAtLeastNWidgets(1));
      expect(
        find.text('从反复出现的实际行为中，发现行为模式、内在张力和隐含代价。'),
        findsOneWidget,
      );
      expect(find.text('开始洞察'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AII-02 保留范围、历史与新建视角入口', (tester) async {
      await _pumpScreen(tester);

      expect(find.text('分析范围'), findsOneWidget);
      expect(find.text('历史'), findsOneWidget);
      expect(find.text('新建视角'), findsOneWidget);
      expect(find.text('长按视角可以查看或修改它的提示词。'), findsOneWidget);
    });

    testWidgets('AII-03 点按另一胶囊切换展开的卡片', (tester) async {
      await _pumpScreen(tester);

      await tester.tap(find.byKey(_headerKey(_valuesLens)));
      await tester.pumpAndSettle();

      expect(find.byKey(_contentKey(_defaultLens)), findsNothing);
      expect(find.byKey(_contentKey(_valuesLens)), findsOneWidget);
      expect(
        find.text('从实际投入和取舍中，识别用户真正重视的东西，而不是照搬用户口头表达的价值观。'),
        findsOneWidget,
      );
      expect(find.text('价值澄清'), findsAtLeastNWidgets(1));
      expect(_accordion(tester).values, <String>{_valuesLens});
      // 展开的卡片里只有一个「开始洞察」。
      expect(find.text('开始洞察'), findsOneWidget);
    });

    testWidgets('AII-04 上下步进与关闭按钮工作正常', (tester) async {
      await _pumpScreen(tester);

      // 首项：没有上一项；下一项跳到「价值澄清」。
      await tester.tap(find.byKey(_nextKey(_defaultLens)));
      await tester.pumpAndSettle();
      expect(find.byKey(_contentKey(_valuesLens)), findsOneWidget);

      // 再上一项回到「深度挖掘」。
      await tester.tap(find.byKey(_prevKey(_valuesLens)));
      await tester.pumpAndSettle();
      expect(find.byKey(_contentKey(_defaultLens)), findsOneWidget);

      // 关闭当前卡片：整组收起，控制钮随之消失。
      await tester.tap(find.byKey(_closeKey(_defaultLens)));
      await tester.pumpAndSettle();
      expect(find.byKey(_contentKey(_defaultLens)), findsNothing);
      expect(find.byKey(_closeKey(_defaultLens)), findsNothing);
      expect(_accordion(tester).values, isEmpty);
    });

    testWidgets('AII-05 长按视角弹出提示词菜单', (tester) async {
      await _pumpScreen(tester);

      await tester.longPress(find.byKey(_headerKey(_defaultLens)));
      await tester.pumpAndSettle();

      expect(find.text('查看提示词'), findsOneWidget);
      expect(find.text('编辑提示词'), findsOneWidget);

      // 点遮罩收起菜单，避免把弹层带进测试收尾。
      await tester.tapAt(const Offset(300, 40));
      await tester.pumpAndSettle();
      expect(find.text('查看提示词'), findsNothing);
    });

    testWidgets('AII-06 暗色主题下渲染无异常', (tester) async {
      await _pumpScreen(tester, dark: true);

      expect(find.byType(GlassPaperBackdrop), findsOneWidget);
      expect(find.byKey(_contentKey(_defaultLens)), findsOneWidget);
      expect(find.text('开始洞察'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AII-07 删除自定义视角后展开集合自动剔除失效 id', (tester) async {
      await _pumpScreen(
        tester,
        prefs: <String, Object>{
          'ai_insight_custom_lenses': '[{"id":"custom_test","name":"我的视角",'
              '"description":"自定义的一段描述。",'
              '"prompt":"这是自定义视角的提示词，长度足够通过校验。",'
              '"icon":"custom","author":"我"}]',
        },
      );

      await tester.tap(find.byKey(_headerKey('custom_test')));
      await tester.pumpAndSettle();
      expect(find.byKey(_contentKey('custom_test')), findsOneWidget);

      await tester.longPress(find.byKey(_headerKey('custom_test')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除这个视角'));
      await tester.pumpAndSettle();

      expect(find.byKey(_contentKey('custom_test')), findsNothing);
      // 失效 id 不能残留在受控值里。
      expect(_accordion(tester).values, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AII-09 窄屏与位移下胶囊底面贴合自身盒模型，不依赖整组捕获', (tester) async {
      await _pumpScreen(
        tester,
        viewport: const Size(320, 720),
        offset: const Offset(9, 13),
      );

      // 底面必须由每颗胶囊自己的盒模型绘制。整组 LiquidGlass 捕获在窄屏 /
      // 位移 / 滚动下会画到组原点，留下向左下漂移的深灰底。
      expect(find.byType(LiquidGlass), findsNothing);
      expect(find.byType(LiquidGlassLayer), findsNothing);

      void expectSurfaceTracksPill(String value) {
        final pill = tester.getRect(find.byKey(_itemKey(value)));
        final surface = tester.getRect(find.byKey(_surfaceKey(value)));
        expect(
          surface,
          pill,
          reason: '底面 $value 必须与胶囊同框，不得脱离组件位置',
        );
      }

      expectSurfaceTracksPill(_defaultLens);
      expectSurfaceTracksPill(_valuesLens);

      // 滚动后底面仍随胶囊移动，而不是停在捕获时的整组原点。
      await tester.dragFrom(
        tester.getCenter(find.text('分析范围')),
        const Offset(0, -40),
      );
      await tester.pumpAndSettle();
      expectSurfaceTracksPill(_defaultLens);
      expectSurfaceTracksPill(_valuesLens);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AII-08 卡片底部展示署名、已修改标识与当前分析范围', (tester) async {
      await _pumpScreen(
        tester,
        prefs: <String, Object>{
          'ai_insight_lens_overrides': '{"default":"这是用户改过的提示词，足够长以避免被当成空值。"}',
        },
      );

      expect(find.byKey(_contentKey(_defaultLens)), findsOneWidget);
      expect(find.text('InkPaper'), findsOneWidget);
      expect(find.text('已修改'), findsOneWidget);
      // 范围同时出现在顶部范围行与卡片元信息里。
      expect(find.text('全部笔记'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });
  });
}
