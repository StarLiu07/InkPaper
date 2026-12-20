import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/app_config_model.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/note_detail_screen.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/note_preview_builder.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/note_preview_text.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';
import 'package:provider/provider.dart';

/// 详情页正文与卡片预览共用 NotePreviewText，但阅读态的排版口径不同：
/// 详情页落入舒展的阅读纸卡，中文长文行高保持 1.66（约 15 × 1.66），
/// 段落之间的空行仍占满一整行，不在阅读态被压成 8px 紧凑块；
/// 卡片预览继续走紧凑空行。
const TextStyle _bodyStyle = TextStyle(
  fontSize: 15,
  height: 1.66,
  letterSpacing: 0,
);

/// 单行高：15 × 1.66 ≈ 24.9，行盒按字型度量取整为 25。
const double _lineHeight = 25;

Widget _wrap(Widget child) => MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(alignment: Alignment.topLeft, child: child),
        ),
      ),
    );

class _DetailProvider extends AppProvider {
  _DetailProvider(this.note) : appConfig = AppConfig();

  final Note note;

  @override
  final AppConfig appConfig;

  @override
  Note? getNoteById(String noteId) => note.id == noteId ? note : null;
}

Future<double> _heightOf(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(_wrap(child));
  await tester.pumpAndSettle();
  return tester.getSize(find.byType(NotePreviewText)).height;
}

void main() {
  testWidgets('详情页的段落空行占满一整行，不被卡片预览压紧', (tester) async {
    const content = '第一段。\n\n第二段。';

    final detailHeight = await _heightOf(
      tester,
      const NotePreviewText(
        content: content,
        style: _bodyStyle,
        compactBlankLines: false,
      ),
    );
    // 两段文字 + 一个完整空行 = 3 行
    expect(detailHeight, _lineHeight * 3);
  });

  testWidgets('卡片预览仍然紧凑，空行压到 8px', (tester) async {
    const content = '第一段。\n\n第二段。';

    final cardHeight = await _heightOf(
      tester,
      const NotePreviewText(content: content, style: _bodyStyle),
    );
    // 两行文字 + 一个 8px 的空行
    expect(cardHeight, _lineHeight * 2 + 8);
  });

  testWidgets('详情页传全文上限时不再截断长笔记', (tester) async {
    final long = '${'很长的正文内容。' * 700}结尾标记ABC';
    await tester.pumpWidget(
      _wrap(
        NotePreviewText(
          content: long,
          style: _bodyStyle,
          compactBlankLines: false,
          parseLimit: long.length,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final rendered =
        tester.widget<Text>(find.byType(Text).first).textSpan!.toPlainText();
    expect(rendered.length, long.length);
    expect(rendered.endsWith('结尾标记ABC'), isTrue);
  });

  testWidgets('同一片段可同时保留正文样式、高亮和交互', (tester) async {
    final tags = <String>[];
    final urls = <String>[];
    final tasks = <int>[];
    await tester.pumpWidget(
      _wrap(
        NotePreviewText(
          content: '- [ ] **#读书** [站点](https://example.com)',
          style: _bodyStyle,
          highlightQuery: '读',
          onTagTap: tags.add,
          onLinkTap: urls.add,
          onCheckboxTap: tasks.add,
        ),
      ),
    );

    final root = tester.widget<Text>(find.byType(Text).first).textSpan!;
    final children = (root as TextSpan).children!.cast<TextSpan>();
    final highlighted = children.singleWhere((span) => span.text == '读');
    expect(highlighted.style?.backgroundColor, isNotNull);
    (highlighted.recognizer! as TapGestureRecognizer).onTap!();
    for (final text in ['☐', '站点']) {
      final span = children.singleWhere((part) => part.text == text);
      (span.recognizer! as TapGestureRecognizer).onTap!();
    }
    expect(tags, ['读书']);
    expect(urls, ['https://example.com']);
    expect(tasks, [0]);
  });

  testWidgets('长文可后台解析，分段排版保留全文和折行', (tester) async {
    final document = '${'**重点** 普通文字 ' * 1200}结尾标记';
    final parsed = await tester.runAsync(
      () =>
          NotePreviewCache.resolveAsync(document, parseLimit: document.length),
    );
    expect(parsed, isNotNull);
    expect(
      identical(
        NotePreviewCache.resolve(document, parseLimit: document.length),
        parsed,
      ),
      isTrue,
    );

    final preview = NotePreviewText(
      content: document,
      style: _bodyStyle,
      compactBlankLines: false,
      parseLimit: document.length,
    );
    await tester.pumpWidget(_wrap(SingleChildScrollView(child: preview)));
    await tester.pumpAndSettle();
    final texts = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(NotePreviewText),
            matching: find.byType(Text),
          ),
        )
        .toList();
    expect(texts.length, greaterThan(1));
    expect(
      texts.map((text) => text.textSpan!.toPlainText()).join(),
      parsed!.text,
    );

    final context = tester.element(find.byType(NotePreviewText));
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
        style: DefaultTextStyle.of(context).style.merge(_bodyStyle),
        children: [for (final text in texts) text.textSpan!],
      ),
    )..layout(maxWidth: tester.getSize(find.byType(NotePreviewText)).width);
    addTearDown(painter.dispose);
    expect(tester.getSize(find.byType(NotePreviewText)).height, painter.height);
  });

  testWidgets('详情页实际渲染采用 15sp × 1.66 阅读行高并落在纯中性 xl 纸卡上', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final note = Note(
      id: 'detail-body-style',
      content: '第一段。\n\n第二段。',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>(
        create: (_) => _DetailProvider(note),
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          home: NoteDetailScreen(noteId: note.id),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final bodyText = tester.widget<Text>(
      find
          .descendant(
            of: find.byType(NotePreviewText),
            matching: find.byType(Text),
          )
          .first,
    );
    expect(bodyText.style?.fontSize, 15);
    expect(bodyText.style?.height, closeTo(1.66, 0.001));

    final readingCard = tester.widget<PaperSurfaceCard>(
      find.ancestor(
        of: find.byType(NotePreviewText),
        matching: find.byType(PaperSurfaceCard),
      ),
    );
    expect(readingCard.borderRadius, AppRadius.xl);
    // 滚动正文内只用纯盒模型纸卡，不出现捕获式液态玻璃。
    expect(find.byType(LiquidGlass), findsNothing);
    expect(find.byType(LiquidGlassLayer), findsNothing);
  });
}
