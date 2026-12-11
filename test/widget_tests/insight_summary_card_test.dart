// ============================================================
// 📄 洞察报告「分析摘要」纸卡 · 组件测试
//
// 摘要是报告里唯一曾走真玻璃的长文卡：玻璃对滚动容器中的长摘要下半段采样
// 失败，会在屏幕上画出一块深色矩形。这里锁死它落在 PaperSurfaceCard 上、
// 子树里不再有 GlassPanel / LiquidGlass，并在明暗主题下各渲染一遍，另覆盖
// `[序号]` 角标点按仍能打开来源。
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/insight_text_spans.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/insight_summary_card.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';

const Size _viewport = Size(480, 720);

const String _longSummary = '过去两个月里，你反复回到「先把一件小事做完」这个念头 [1]，'
    '它出现得比任何宏大目标都频繁。你倾向于在深夜记录技术问题 [2]，'
    '而清晨写下的多是生活片段 [3]，这种时间上的分工已经稳定了四周。'
    '你不是缺少计划，而是计划总被新问题打断 [4]——'
    '记录本身成了你对抗打断的方式 [5]。'
    '如果把「完成」重新定义为「留下一条可复用的记录」[6]，'
    '你会发现自己其实一直在完成。'
    '接下来值得观察的是：当一件小事连续三天没被做完 [7]，'
    '你会主动缩小它的范围，还是再开一件新的事 [8]。'
    '这两条路径在过去两个月出现次数几乎相同 [9]。';

InsightSummaryCard _summaryCard({
  String summary = _longSummary,
  InsightRefRecognizers? recognizers,
  ValueChanged<int>? onTapRef,
}) {
  return InsightSummaryCard(
    summary: summary,
    style: const TextStyle(fontSize: 15.5, height: 1.7),
    recognizers: recognizers,
    onTapRef: onTapRef,
  );
}

Future<void> _pumpReport(
  WidgetTester tester, {
  required bool dark,
  String summary = _longSummary,
  InsightRefRecognizers? recognizers,
  ValueChanged<int>? onTapRef,
}) async {
  tester.view.physicalSize = _viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
      home: Scaffold(
        body: GlassPaperBackdrop(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  '你如何对待未完成的事',
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 16),
                _summaryCard(
                  summary: summary,
                  recognizers: recognizers,
                  onTapRef: onTapRef,
                ),
                const SizedBox(height: 16),
                const Text('正文：报告其余部分留在纸面上。'),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _summaryPaperCard() => find.descendant(
      of: find.byType(InsightSummaryCard),
      matching: find.byType(PaperSurfaceCard),
    );

Finder _summaryRichText() => find
    .descendant(
      of: find.byType(InsightSummaryCard),
      matching: find.byType(RichText),
    )
    .last;

void _expectPaperImplementation(WidgetTester tester) {
  expect(_summaryPaperCard(), findsOneWidget);
  expect(
    find.descendant(
      of: find.byType(InsightSummaryCard),
      matching: find.byType(GlassPanel),
    ),
    findsNothing,
  );
  expect(
    find.descendant(
      of: find.byType(InsightSummaryCard),
      matching: find.byType(LiquidGlass),
    ),
    findsNothing,
  );
  final card = tester.widget<PaperSurfaceCard>(_summaryPaperCard());
  expect(card.borderRadius, 20);
  // 长摘要是多行文本，且整段都落在纸卡边界内（不是被卡片裁掉）。
  final cardRect = tester.getRect(_summaryPaperCard());
  final textRect = tester.getRect(_summaryRichText());
  expect(textRect.height, greaterThan(200));
  expect(textRect.bottom, lessThanOrEqualTo(cardRect.bottom));
}

void main() {
  for (final dark in <bool>[false, true]) {
    testWidgets('长摘要在${dark ? '深' : '浅'}色主题下渲染为纸卡', (tester) async {
      await _pumpReport(tester, dark: dark);
      expect(find.byType(SingleChildScrollView), findsOneWidget);
      _expectPaperImplementation(tester);
    });
  }

  testWidgets('摘要角标仍可点开来源', (tester) async {
    final tapped = <int>[];
    final recognizers = InsightRefRecognizers();
    addTearDown(recognizers.dispose);
    await _pumpReport(
      tester,
      dark: false,
      recognizers: recognizers,
      onTapRef: tapped.add,
    );

    final paragraph = tester.renderObject<RenderParagraph>(_summaryRichText());
    final plain = paragraph.text.toPlainText();
    final start = plain.indexOf('[1]');
    expect(start, greaterThanOrEqualTo(0));
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: start, extentOffset: start + 3),
    );
    expect(boxes, isNotEmpty);
    await tester.tapAt(paragraph.localToGlobal(boxes.first.toRect().center));
    await tester.pump();

    expect(tapped, <int>[1]);
  });
}
