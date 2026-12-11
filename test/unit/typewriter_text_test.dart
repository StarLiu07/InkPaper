import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/utils/typewriter_text.dart';
import 'package:inkpaper/widgets/insight_live_output.dart';

String _shown(TypewriterText text) =>
    List.generate(text.blockCount, text.blockAt).join();

const Size _liveViewport = Size(400, 600);

// 引擎把字高按 ascent / descent 各自取整：12×1.65 → round(15.84)+round(3.96)
// = 20；14×1.65 → round(18.48)+round(4.62) = 23。行高必须严格等于其中一档。
const double _reasoningLineHeight = 20;
const double _bodyLineHeight = 23;

Key _caretKey() => const ValueKey('insight-live-caret');

Future<InsightLiveOutputController> _pumpLive(
  WidgetTester tester, {
  Size viewport = _liveViewport,
  bool disableAnimations = false,
}) async {
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final controller = InsightLiveOutputController();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: disableAnimations,
          ),
          child: Scaffold(body: InsightLiveOutput(controller: controller)),
        ),
      ),
    ),
  );
  return controller;
}

/// 按 16ms 节拍把待吐字符全部推完，再多走几帧让滚动跟随收敛。
Future<void> _stream(
  WidgetTester tester,
  InsightLiveOutputController controller, {
  int settleFrames = 4,
  int maxFrames = 4000,
}) async {
  for (var frame = 0; frame < maxFrames; frame++) {
    if (!controller.reasoning.hasPending && !controller.content.hasPending) {
      break;
    }
    await tester.pump(const Duration(milliseconds: 16));
  }
  for (var frame = 0; frame < settleFrames; frame++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

ScrollPosition? _tryPosition(WidgetTester tester) {
  final finder = find.byType(Scrollable);
  if (finder.evaluate().isEmpty) {
    return null;
  }
  return tester.state<ScrollableState>(finder).position;
}

ScrollPosition _position(WidgetTester tester) => _tryPosition(tester)!;

RenderParagraph _paragraph(WidgetTester tester, String plain) {
  final matches = tester
      .renderObjectList<RenderParagraph>(find.byType(RichText))
      .where(
        (paragraph) =>
            paragraph.text.toPlainText(includePlaceholders: false) == plain,
      )
      .toList();
  expect(matches, hasLength(1), reason: 'expected one paragraph for "$plain"');
  return matches.single;
}

void main() {
  test('short bursts appear gradually and the last character catches up', () {
    final text = TypewriterText()..append('今天爬山');
    expect(text.advance(), isTrue);
    expect(_shown(text), '今');
    expect(text.advance(), isTrue);
    expect(_shown(text), '今天');
    expect(text.advance(), isTrue);
    expect(text.advance(), isFalse);
    expect(text.advance(allowTail: true), isTrue);
    expect(_shown(text), '今天爬山');
  });

  test('limits each burst and retains the complete original across blocks', () {
    final output = '${'字' * 600}\n\n收尾';
    final text = TypewriterText()..append(output);
    expect(text.advance(allowTail: true), isTrue);
    expect(_shown(text), '字' * 12);
    while (text.advance(allowTail: true)) {}
    expect(text.blockCount, greaterThan(3));
    expect(_shown(text), output);
    expect(text.hasPending, isFalse);
  });

  test('joins streamed graphemes before drawing them', () {
    final text = TypewriterText()..append('👩');
    expect(text.advance(), isFalse);
    text.append('\u200d💻好');
    expect(text.advance(), isTrue);
    expect(_shown(text), '👩\u200d💻');
    text.advance(allowTail: true);
    expect(_shown(text), '👩\u200d💻好');
  });

  testWidgets('every streamed line keeps one identical line height',
      (tester) async {
    final controller = await _pumpLive(tester);

    // 空行 + 光标：末尾空块带光标时仍必须是一整行高。
    controller.append('甲\nABC 123\n\n', reasoning: true);
    await _stream(tester, controller);
    final caretLine = _paragraph(tester, '');
    expect(find.byKey(_caretKey()), findsOneWidget);
    expect(caretLine.size.height, closeTo(_reasoningLineHeight, 0.01));

    // CJK / ASCII / 空行 / 光标行同高。
    controller.append('尾巴', reasoning: true);
    await _stream(tester, controller);
    final heights = <String, double>{
      '甲': _paragraph(tester, '甲').size.height,
      'ABC 123': _paragraph(tester, 'ABC 123').size.height,
      ' ': _paragraph(tester, ' ').size.height,
      '尾巴': _paragraph(tester, '尾巴').size.height,
    };
    for (final entry in heights.entries) {
      expect(
        entry.value,
        closeTo(_reasoningLineHeight, 0.01),
        reason: 'line "${entry.key}"',
      );
    }
    expect(
      find.byKey(_caretKey()),
      findsOneWidget,
      reason: 'caret stays on the reasoning tail',
    );

    // 正文块同样钉死字号与行高。
    controller.append('\n', reasoning: true);
    controller.append('正文第一行\n正文第二行', reasoning: false);
    await _stream(tester, controller);
    expect(
      _paragraph(tester, '正文第一行').size.height,
      closeTo(_bodyLineHeight, 0.01),
    );
    expect(
      _paragraph(tester, '正文第二行').size.height,
      closeTo(_bodyLineHeight, 0.01),
    );
    expect(find.byKey(_caretKey()), findsOneWidget);
    controller.stop();
  });

  testWidgets('every line block pins strut and even height behavior',
      (tester) async {
    final controller = await _pumpLive(tester);
    controller.append('甲\nABC 123\n\n尾巴', reasoning: true);
    await _stream(tester, controller);
    controller.append('\n正文', reasoning: false);
    await _stream(tester, controller);

    final lineBlocks = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(ListView),
            matching: find.byType(Text),
          ),
        )
        .where((text) => text.style?.height == 1.65)
        .toList();
    expect(lineBlocks.length, greaterThanOrEqualTo(6));
    for (final block in lineBlocks) {
      final strut = block.strutStyle;
      expect(strut, isNotNull);
      expect(strut!.forceStrutHeight, isTrue);
      expect(strut.height, 1.65);
      expect(strut.leadingDistribution, TextLeadingDistribution.even);
      expect(
        block.textHeightBehavior?.leadingDistribution,
        TextLeadingDistribution.even,
      );
      expect(block.style?.fontSize, anyOf(12.0, 14.0));
    }
    controller.stop();
  });

  testWidgets('caret never adds a wrapped line at the width boundary',
      (tester) async {
    final controller = await _pumpLive(tester);
    controller.append('${'字' * 5}\n', reasoning: true);
    await _stream(tester, controller);

    // 先量出行宽与字步进，再把视口调成「末行只剩 2px 余量」：
    // 光标若仍占宽 4px，这一行就必然被挤到下一行。
    final probe = _paragraph(tester, '字' * 5);
    final advance = probe.getMaxIntrinsicWidth(0) / 5;
    final slack = probe.size.width % advance;
    tester.view.physicalSize =
        Size(_liveViewport.width + (2 - slack) % advance, 600);
    await tester.pump();
    final contentWidth = _paragraph(tester, '字' * 5).size.width;
    final count = (contentWidth / advance).floor();
    final remaining = contentWidth - count * advance;
    expect(remaining, greaterThan(0));
    expect(remaining, lessThan(3));

    final line = '字' * count;
    controller.append(line, reasoning: true);
    await _stream(tester, controller);
    final withCaret = _paragraph(tester, line);
    expect(withCaret.size.height, closeTo(_reasoningLineHeight, 0.01));
    expect(
      tester.getSize(find.byKey(_caretKey())).width,
      0,
      reason: 'caret must occupy zero layout width',
    );

    // 光标移到下一行后，这一行的高度不得回缩。
    controller.append('\n', reasoning: true);
    await _stream(tester, controller);
    final withoutCaret = _paragraph(tester, line);
    expect(withoutCaret.size.height, closeTo(withCaret.size.height, 0.01));
    controller.stop();
  });

  testWidgets('reasoning to report switch never shrinks a line',
      (tester) async {
    final controller = await _pumpLive(tester);
    controller.append('思考已以换行收尾：\n', reasoning: true);
    await _stream(tester, controller);
    final trailingBefore = _paragraph(tester, '');
    expect(trailingBefore.size.height, closeTo(_reasoningLineHeight, 0.01));

    controller.append('正文开始输出', reasoning: false);
    await _stream(tester, controller);
    // 末尾空块保留等高占位，不再折叠成 0px。
    final trailingAfter = _paragraph(tester, ' ');
    expect(trailingAfter.size.height, closeTo(_reasoningLineHeight, 0.01));
    controller.stop();
  });

  testWidgets('streaming keeps scroll monotonic and pinned to the newest line',
      (tester) async {
    // 前段是多行长块、后段是单行块：列表对尚未布局的尾部只能估算高度，
    // 平均值一变 `maxScrollExtent` 就会回缩。只有把布局缓存铺开到整段内容
    // 才能让逐帧的 max / pixels 严格单调。
    final controller = await _pumpLive(tester, viewport: const Size(300, 300));
    var lastMax = 0.0;
    var lastPixels = 0.0;

    void checkFrame(String context) {
      final position = _tryPosition(tester);
      if (position == null) {
        // 首个字落进列表前只有占位骨架，没有可滚动的 Scrollable。
        return;
      }
      final max = position.maxScrollExtent;
      final pixels = position.pixels;
      expect(
        max,
        greaterThanOrEqualTo(lastMax - 0.01),
        reason: 'maxScrollExtent regressed after $context',
      );
      expect(
        pixels,
        greaterThanOrEqualTo(lastPixels - 0.01),
        reason: 'pixels regressed after $context',
      );
      expect(
        pixels,
        lessThanOrEqualTo(max + 0.01),
        reason: 'pixels overshot after $context',
      );
      lastMax = max;
      lastPixels = pixels;
    }

    Future<void> append(String delta, {bool reasoning = true}) async {
      controller.append(delta, reasoning: reasoning);
      while (controller.reasoning.hasPending || controller.content.hasPending) {
        await tester.pump(const Duration(milliseconds: 16));
        checkFrame('"$delta"');
      }
    }

    await append('${'长' * 57}\n');
    await append('${'长' * 57}\n');
    await append('ASCII 0123456789 abc\n');
    await append('${'长' * 40}\n');
    for (var line = 0; line < 20; line++) {
      await append('短行 $line\n');
    }
    await append('正式报告第一段。\n', reasoning: false);
    await append('正式报告第二段${'字' * 20}', reasoning: false);

    // 尾部收敛：单帧最小步进 0.5px，最后几像素要几帧才对齐。
    for (var frame = 0; frame < 60; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      checkFrame('tail');
      if (_position(tester).extentAfter < 0.5) {
        break;
      }
    }
    expect(_position(tester).extentAfter, lessThan(1));
    controller.stop();
  });

  testWidgets('toggling Jump to latest does not move the output list',
      (tester) async {
    final controller = await _pumpLive(tester);
    controller.append('较长的思考内容，用来验证阅读位置。\n' * 60, reasoning: true);
    await _stream(tester, controller);
    final topBefore = tester.getTopLeft(find.byType(ListView)).dy;
    expect(find.text('Jump to latest'), findsNothing);

    await tester.drag(find.byType(ListView), const Offset(0, 270));
    for (var frame = 0; frame < 10; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Jump to latest'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byType(ListView)).dy,
      closeTo(topBefore, 0.01),
    );
    controller.stop();
  });

  testWidgets('disableAnimations jumps straight to the newest line',
      (tester) async {
    final controller = await _pumpLive(
      tester,
      viewport: const Size(400, 400),
      disableAnimations: true,
    );
    controller.append('无动画时也必须贴住最新一行。\n' * 40, reasoning: true);
    await _stream(tester, controller, settleFrames: 6);
    expect(_position(tester).extentAfter, lessThan(1));
    controller.stop();
  });

  testWidgets('typing cursor follows the stream from reasoning to report',
      (tester) async {
    final controller = InsightLiveOutputController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: InsightLiveOutput(controller: controller)),
      ),
    );
    expect(find.text('Reading through your notes…'), findsOneWidget);

    controller.append('今天爬山', reasoning: true);
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('Thinking…'), findsOneWidget);
    final caret = find.byKey(_caretKey());
    expect(caret, findsOneWidget);
    expect(
      tester.widgetList<RichText>(find.byType(RichText)).any(
            (widget) =>
                widget.text.toPlainText(includePlaceholders: false) == '今',
          ),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 16));
    expect(
      tester.widgetList<RichText>(find.byType(RichText)).any(
            (widget) =>
                widget.text.toPlainText(includePlaceholders: false) == '今天',
          ),
      isTrue,
    );

    controller.append('正式报告', reasoning: false);
    await tester.pump(const Duration(milliseconds: 90));
    expect(find.text('Writing the report…'), findsOneWidget);
    expect(find.text('Reasoning'), findsOneWidget);
    expect(find.text('Insight report'), findsOneWidget);
    expect(caret, findsOneWidget);
    controller.stop();
  });

  testWidgets('reading earlier lines pauses following until Jump to latest',
      (tester) async {
    final controller = InsightLiveOutputController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InsightLiveOutput(controller: controller),
        ),
      ),
    );
    controller.append('较长的思考内容，用来验证阅读位置。\n' * 28, reasoning: true);
    for (var frame = 0; frame < 200; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(_position(tester).extentAfter, lessThan(2));

    await tester.drag(find.byType(ListView), const Offset(0, 270));
    for (var frame = 0; frame < 10; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final oldOffset = _position(tester).pixels;
    expect(_position(tester).extentAfter, greaterThan(12));
    final latest = find.text('Jump to latest');
    expect(latest, findsOneWidget);

    controller.append('接下来继续生成新的思考。\n' * 7, reasoning: true);
    for (var frame = 0; frame < 30; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(_position(tester).pixels, closeTo(oldOffset, 1));

    await tester.tap(latest);
    for (var frame = 0; frame < 60; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (_position(tester).extentAfter < 1) {
        break;
      }
    }
    expect(_position(tester).extentAfter, lessThan(2));
    expect(latest, findsNothing);
    controller.stop();
  });
}
