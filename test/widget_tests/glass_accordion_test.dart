// ============================================================
// 🧊 Liquid Glass 手风琴 · 组件测试
//
// 覆盖 pills（AI 洞察视角）与 tiles（帮助中心 FAQ）两套形态的展开 / 切换 /
// 步进 / 关闭 / 长按 / 键盘 Escape，外加节奏、遥控器、减弱动效、明暗主题与
// 纸面底纹的渲染回归；tiles 已改为纯盒模型纸面，滚动页里不再引入
// LiquidGlass / LiquidGlassLayer。
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/glass_accordion.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';

const Size _viewport = Size(600, 900);

Key _itemKey(String value) => ValueKey<String>('glassAccordionItem_$value');
Key _headerKey(String value) => ValueKey<String>('glassAccordionHeader_$value');
Key _contentKey(String value) =>
    ValueKey<String>('glassAccordionContent_$value');
Key _gapKey(String value) => ValueKey<String>('glassAccordionGap_$value');
Key _clipKey(String value) => ValueKey<String>('glassAccordionClip_$value');

Key _prevKey(String value) => ValueKey<String>('glassAccordionPrev_$value');
Key _nextKey(String value) => ValueKey<String>('glassAccordionNext_$value');
Key _closeKey(String value) => ValueKey<String>('glassAccordionClose_$value');

GlassAccordionItem<String> _item(
  String value, {
  bool disabled = false,
  VoidCallback? onLongPress,
  bool keepMounted = false,
}) {
  return GlassAccordionItem<String>(
    value: value,
    title: value.toUpperCase(),
    content: Text('答案 $value'),
    disabled: disabled,
    onLongPress: onLongPress,
    keepMounted: keepMounted,
  );
}

Future<void> _pump(
  WidgetTester tester,
  Widget accordion, {
  bool dark = false,
  bool disableAnimations = false,
}) async {
  tester.view.physicalSize = _viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
      home: MediaQuery(
        data: MediaQueryData(
          size: _viewport,
          disableAnimations: disableAnimations,
        ),
        child: Scaffold(
          body: GlassPaperBackdrop(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: accordion,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

BorderRadius _clipRadius(WidgetTester tester, String value) {
  final clip = tester.widget<ClipRRect>(find.byKey(_clipKey(value)));
  return clip.borderRadius as BorderRadius;
}

double _gap(WidgetTester tester, String value) =>
    tester.getSize(find.byKey(_gapKey(value))).height;

bool _controlEnabled(WidgetTester tester, Key key) {
  final semantics = tester.widget<Semantics>(find.byKey(key));
  return semantics.properties.enabled ?? true;
}

void main() {
  group('GlassAccordion · pills（胶囊长成卡片）', () {
    testWidgets('PIL-01 点击胶囊展开成卡片', (tester) async {
      await _pump(
        tester,
        GlassAccordion<String>(
          variant: GlassAccordionVariant.pills,
          initialValues: const <String>{},
          items: <GlassAccordionItem<String>>[_item('a'), _item('b')],
        ),
      );

      final pillWidth = tester.getSize(find.byKey(_itemKey('a'))).width;
      expect(pillWidth, lessThan(400));
      expect(find.byKey(_contentKey('a')), findsNothing);
      expect(find.byKey(_prevKey('a')), findsNothing);

      await tester.tap(find.byKey(_headerKey('a')));
      await tester.pumpAndSettle();

      expect(find.byKey(_contentKey('a')), findsOneWidget);
      expect(tester.getSize(find.byKey(_itemKey('a'))).width, 400);
      expect(
        tester.getSize(find.byKey(_itemKey('a'))).height,
        greaterThan(44),
      );
      // 只有存在展开项时才出现控制钮。
      expect(find.byKey(_prevKey('a')), findsOneWidget);
      expect(find.byKey(_nextKey('a')), findsOneWidget);
      expect(find.byKey(_closeKey('a')), findsOneWidget);
      // 闭合项不提供控制钮。
      expect(find.byKey(_prevKey('b')), findsNothing);
    });

    testWidgets('PIL-02 点击另一胶囊顺滑切换', (tester) async {
      await _pump(
        tester,
        GlassAccordion<String>(
          variant: GlassAccordionVariant.pills,
          items: <GlassAccordionItem<String>>[_item('a'), _item('b')],
        ),
      );

      await tester.tap(find.byKey(_headerKey('a')));
      await tester.pumpAndSettle();
      expect(find.byKey(_contentKey('a')), findsOneWidget);

      await tester.tap(find.byKey(_headerKey('b')));
      await tester.pumpAndSettle();

      expect(find.byKey(_contentKey('a')), findsNothing);
      expect(find.byKey(_contentKey('b')), findsOneWidget);
    });

    testWidgets('PIL-03 上下步进跳过 disabled 项，边界置灰不跳动', (tester) async {
      await _pump(
        tester,
        GlassAccordion<String>(
          variant: GlassAccordionVariant.pills,
          initialValues: const <String>{'a'},
          items: <GlassAccordionItem<String>>[
            _item('a'),
            _item('b', disabled: true),
            _item('c'),
          ],
        ),
      );

      expect(find.byKey(_contentKey('a')), findsOneWidget);
      // 首项：没有上一项。
      expect(_controlEnabled(tester, _prevKey('a')), isFalse);
      expect(_controlEnabled(tester, _nextKey('a')), isTrue);

      await tester.tap(find.byKey(_nextKey('a')));
      await tester.pumpAndSettle();

      // b 被跳过，直接落到 c。
      expect(find.byKey(_contentKey('b')), findsNothing);
      expect(find.byKey(_contentKey('c')), findsOneWidget);
      // 末项：没有下一项，但按钮仍占位。
      expect(_controlEnabled(tester, _nextKey('c')), isFalse);
      expect(find.byKey(_nextKey('c')), findsOneWidget);
      final lastWidth = tester.getSize(find.byKey(_itemKey('c'))).width;

      await tester.tap(find.byKey(_nextKey('c')), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byKey(_contentKey('c')), findsOneWidget);
      expect(tester.getSize(find.byKey(_itemKey('c'))).width, lastWidth);

      await tester.tap(find.byKey(_prevKey('c')));
      await tester.pumpAndSettle();
      expect(find.byKey(_contentKey('a')), findsOneWidget);
      expect(find.byKey(_contentKey('c')), findsNothing);
    });

    testWidgets('PIL-04 点击 × 关闭当前卡片', (tester) async {
      await _pump(
        tester,
        GlassAccordion<String>(
          variant: GlassAccordionVariant.pills,
          initialValues: const <String>{'a'},
          items: <GlassAccordionItem<String>>[_item('a'), _item('b')],
        ),
      );

      await tester.tap(find.byKey(_closeKey('a')));
      await tester.pumpAndSettle();

      expect(find.byKey(_contentKey('a')), findsNothing);
      expect(find.byKey(_prevKey('a')), findsNothing);
      expect(find.byKey(_closeKey('a')), findsNothing);
    });

    testWidgets('PIL-05 长按触发 onLongPress 且不展开', (tester) async {
      var longPressed = 0;
      await _pump(
        tester,
        GlassAccordion<String>(
          variant: GlassAccordionVariant.pills,
          items: <GlassAccordionItem<String>>[
            _item('a', onLongPress: () => longPressed++),
            _item('b'),
          ],
        ),
      );

      await tester.longPress(find.byKey(_headerKey('a')));
      await tester.pumpAndSettle();

      expect(longPressed, 1);
      expect(find.byKey(_contentKey('a')), findsNothing);
    });

    testWidgets('PIL-06 键盘 Escape 关闭当前卡片', (tester) async {
      await _pump(
        tester,
        GlassAccordion<String>(
          variant: GlassAccordionVariant.pills,
          items: <GlassAccordionItem<String>>[_item('a'), _item('b')],
        ),
      );

      await tester.tap(find.byKey(_headerKey('a')));
      await tester.pumpAndSettle();
      expect(find.byKey(_contentKey('a')), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.byKey(_contentKey('a')), findsNothing);
    });

    testWidgets('PIL-07 整组 disabled 时点击无效', (tester) async {
      await _pump(
        tester,
        GlassAccordion<String>(
          variant: GlassAccordionVariant.pills,
          disabled: true,
          items: <GlassAccordionItem<String>>[_item('a'), _item('b')],
        ),
      );

      await tester.tap(find.byKey(_headerKey('a')), warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(find.byKey(_contentKey('a')), findsNothing);
    });
  });

  group('GlassAccordion · tiles（玻璃砖裂开）', () {
    testWidgets('TIL-01 点击展开，再次点击收起', (tester) async {
      await _pump(
        tester,
        GlassAccordion<String>(
          items: <GlassAccordionItem<String>>[
            _item('a'),
            _item('b'),
            _item('c'),
          ],
        ),
      );

      expect(find.byKey(_contentKey('a')), findsNothing);

      await tester.tap(find.byKey(_headerKey('a')));
      await tester.pumpAndSettle();
      expect(find.byKey(_contentKey('a')), findsOneWidget);

      await tester.tap(find.byKey(_headerKey('a')));
      await tester.pumpAndSettle();
      expect(find.byKey(_contentKey('a')), findsNothing);
    });

    testWidgets('TIL-02 collapsible: false 时至少保持一项展开', (tester) async {
      await _pump(
        tester,
        GlassAccordion<String>(
          collapsible: false,
          items: <GlassAccordionItem<String>>[_item('a'), _item('b')],
        ),
      );

      await tester.tap(find.byKey(_headerKey('a')));
      await tester.pumpAndSettle();
      expect(find.byKey(_contentKey('a')), findsOneWidget);

      await tester.tap(find.byKey(_headerKey('a')));
      await tester.pumpAndSettle();
      expect(find.byKey(_contentKey('a')), findsOneWidget);
    });

    testWidgets('TIL-03 multiple: true 可同时展开多项', (tester) async {
      await _pump(
        tester,
        GlassAccordion<String>(
          multiple: true,
          items: <GlassAccordionItem<String>>[
            _item('a'),
            _item('b'),
            _item('c'),
          ],
        ),
      );

      await tester.tap(find.byKey(_headerKey('a')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_headerKey('c')));
      await tester.pumpAndSettle();

      expect(find.byKey(_contentKey('a')), findsOneWidget);
      expect(find.byKey(_contentKey('c')), findsOneWidget);
    });

    testWidgets('TIL-04 展开中间项时上下缝隙与相邻朝向圆角同步', (tester) async {
      await _pump(
        tester,
        GlassAccordion<String>(
          items: <GlassAccordionItem<String>>[
            _item('a'),
            _item('b'),
            _item('c'),
          ],
        ),
      );

      // 闭合：砖块无缝平接，中段四角为 0 圆角。
      expect(_gap(tester, 'a'), 0);
      expect(_gap(tester, 'b'), 0);
      expect(_gap(tester, 'c'), 0);
      expect(_clipRadius(tester, 'a').bottomLeft.x, 0);
      expect(_clipRadius(tester, 'c').topLeft.x, 0);

      await tester.tap(find.byKey(_headerKey('b')));
      await tester.pumpAndSettle();

      // 首项顶边不额外留白，末项底边同样。
      expect(_gap(tester, 'a'), 0);
      // b 上下各撑开 10。
      expect(_gap(tester, 'b'), 10);
      expect(_gap(tester, 'c'), 10);

      // 自己四角圆化，紧邻上方项的底角与下方项的顶角同步圆化。
      expect(_clipRadius(tester, 'b').topLeft.x, 18);
      expect(_clipRadius(tester, 'b').bottomLeft.x, 18);
      expect(_clipRadius(tester, 'a').bottomLeft.x, 18);
      expect(_clipRadius(tester, 'a').bottomRight.x, 18);
      expect(_clipRadius(tester, 'c').topLeft.x, 18);
      expect(_clipRadius(tester, 'c').topRight.x, 18);
      // 外圈四角维持 18。
      expect(_clipRadius(tester, 'a').topLeft.x, 18);
      expect(_clipRadius(tester, 'c').bottomLeft.x, 18);
    });

    testWidgets('TIL-05 闭合时内容离开控件树，keepMounted 可保留', (tester) async {
      await _pump(
        tester,
        GlassAccordion<String>(
          items: <GlassAccordionItem<String>>[
            _item('a'),
            _item('b', keepMounted: true),
          ],
        ),
      );

      expect(find.byKey(_contentKey('a')), findsNothing);
      expect(find.byKey(_contentKey('b')), findsOneWidget);
    });

    testWidgets('TIL-06 滚动页里不依赖真玻璃，展开 / 收起与滚动均无异常', (tester) async {
      await _pump(
        tester,
        GlassAccordion<String>(
          multiple: true,
          items: <GlassAccordionItem<String>>[
            for (var i = 0; i < 20; i++) _item('t$i'),
          ],
        ),
      );

      // 帮助中心这类滚动页曾经用整组捕获式折射，滚走后底面会停在组原点，
      // 只剩一块深灰黑框。现在 tiles 只走自身盒模型。
      expect(find.byType(LiquidGlass), findsNothing);
      expect(find.byType(LiquidGlassLayer), findsNothing);

      await tester.tap(find.byKey(_headerKey('t0')));
      await tester.pumpAndSettle();
      expect(find.byKey(_contentKey('t0')), findsOneWidget);

      final before = tester.getRect(find.byKey(_clipKey('t0')));
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -200),
      );
      await tester.pumpAndSettle();

      // 底面随砖块一起滚走，不会停在捕获时的原点。
      final after = tester.getRect(find.byKey(_clipKey('t0')));
      expect(after.top, lessThan(before.top));
      expect(after.size, before.size);
      expect(find.byType(LiquidGlass), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, 400),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_headerKey('t0')));
      await tester.pumpAndSettle();

      expect(find.byKey(_contentKey('t0')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('GlassAccordion · 节奏与遥控', () {
    testWidgets('ACC-01 tempo 时长契约', (tester) async {
      expect(
        GlassAccordionTempo.standard.expansionDuration(
          GlassAccordionVariant.pills,
        ),
        const Duration(milliseconds: 450),
      );
      expect(
        GlassAccordionTempo.standard.collapseDuration(
          GlassAccordionVariant.pills,
        ),
        const Duration(milliseconds: 320),
      );
      expect(
        GlassAccordionTempo.quick.expansionDuration(
          GlassAccordionVariant.pills,
        ),
        const Duration(milliseconds: 300),
      );
      expect(
        GlassAccordionTempo.quick.collapseDuration(
          GlassAccordionVariant.pills,
        ),
        const Duration(milliseconds: 250),
      );
      expect(
        GlassAccordionTempo.standard.expansionDuration(
          GlassAccordionVariant.tiles,
        ),
        const Duration(milliseconds: 460),
      );
      expect(
        GlassAccordionTempo.quick.expansionDuration(
          GlassAccordionVariant.tiles,
        ),
        const Duration(milliseconds: 310),
      );
    });

    testWidgets('ACC-02 standard / quick 都能落到终点', (tester) async {
      for (final tempo in GlassAccordionTempo.values) {
        for (final variant in GlassAccordionVariant.values) {
          await _pump(
            tester,
            GlassAccordion<String>(
              key: ValueKey<String>('acc-$tempo-$variant'),
              tempo: tempo,
              variant: variant,
              items: <GlassAccordionItem<String>>[_item('a'), _item('b')],
            ),
          );
          await tester.tap(find.byKey(_headerKey('a')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pumpAndSettle();
          expect(
            find.byKey(_contentKey('a')),
            findsOneWidget,
            reason: '$tempo / $variant 展开未落位',
          );
        }
      }
    });

    testWidgets('ACC-03 控制器 open / closeAll 生效', (tester) async {
      final controller = GlassAccordionController<String>();
      final changes = <Set<String>>[];
      await _pump(
        tester,
        GlassAccordion<String>(
          variant: GlassAccordionVariant.pills,
          controller: controller,
          onValuesChanged: changes.add,
          items: <GlassAccordionItem<String>>[
            _item('a'),
            _item('b'),
            _item('c'),
          ],
        ),
      );

      expect(controller.isAttached, isTrue);
      expect(find.byKey(_contentKey('b')), findsNothing);

      controller.open('b');
      await tester.pumpAndSettle();
      expect(find.byKey(_contentKey('b')), findsOneWidget);
      expect(changes.last, <String>{'b'});

      controller.closeAll();
      await tester.pumpAndSettle();
      expect(find.byKey(_contentKey('b')), findsNothing);
      expect(changes.last, isEmpty);
    });

    testWidgets('ACC-04 受控模式跟随父组件传值', (tester) async {
      var values = <String>{'a'};
      late StateSetter setHostState;
      await _pump(
        tester,
        StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return GlassAccordion<String>(
              variant: GlassAccordionVariant.pills,
              values: values,
              onValuesChanged: (next) {
                setState(() {
                  values = next;
                });
              },
              items: <GlassAccordionItem<String>>[_item('a'), _item('b')],
            );
          },
        ),
      );

      expect(find.byKey(_contentKey('a')), findsOneWidget);
      expect(find.byKey(_contentKey('b')), findsNothing);

      setHostState(() {
        values = <String>{'b'};
      });
      await tester.pumpAndSettle();

      expect(find.byKey(_contentKey('a')), findsNothing);
      expect(find.byKey(_contentKey('b')), findsOneWidget);
    });

    testWidgets('ACC-05 减弱动效时立即落位、不做过冲位移', (tester) async {
      await _pump(
        tester,
        GlassAccordion<String>(
          items: <GlassAccordionItem<String>>[_item('a'), _item('b')],
        ),
        disableAnimations: true,
      );

      await tester.tap(find.byKey(_headerKey('a')));
      await tester.pump();

      expect(find.byKey(_contentKey('a')), findsOneWidget);
      final settled = tester.getSize(find.byKey(_clipKey('a'))).height;
      expect(settled, greaterThan(56));

      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.getSize(find.byKey(_clipKey('a'))).height, settled);
    });
  });

  group('GlassAccordion · 主题与底纹', () {
    testWidgets('THEME-01 亮色与暗色主题都能渲染', (tester) async {
      for (final variant in GlassAccordionVariant.values) {
        for (final dark in <bool>[false, true]) {
          await _pump(
            tester,
            GlassAccordion<String>(
              variant: variant,
              initialValues: const <String>{'a'},
              items: <GlassAccordionItem<String>>[
                _item('a'),
                _item('b', disabled: true),
              ],
            ),
            dark: dark,
          );
          expect(find.byKey(_contentKey('a')), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      }
    });

    testWidgets('THEME-02 GlassPaperBackdrop 渲染无异常', (tester) async {
      tester.view.physicalSize = _viewport;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme(),
          home: const Scaffold(body: GlassPaperBackdrop()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(GlassPaperBackdrop), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
