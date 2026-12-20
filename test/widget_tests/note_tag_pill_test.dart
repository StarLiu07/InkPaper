// ============================================================
// 沉墨静囊 · 标签胶囊组件测试
//
// 锁定四件事：
// 1. 胶囊的视觉口径（素纸底、发丝描边、次级墨字、青瓷圆点、层级 `/` 透气）；
// 2. 末尾纯标签行不再作为「纯绿正文」出现，而是渲染成 NoteTagPill；
// 3. 混合行（正文 + 标签同一行）仍留在正文里；
// 4. 点标签只进标签页，不会冒泡成卡片打开 / 详情页进编辑态。
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/models/app_config_model.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/note_detail_screen.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/note_card.dart';
import 'package:inkpaper/widgets/note_editor_page.dart';
import 'package:inkpaper/widgets/note_preview_text.dart';
import 'package:inkpaper/widgets/note_tag_pill.dart';
import 'package:provider/provider.dart';

void _usePhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Widget _pillHost(Widget child, {bool dark = false}) => MaterialApp(
      theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
      home: Scaffold(body: Center(child: child)),
    );

/// 只认一条笔记的最小 Provider（详情页只需要 `getNoteById`）。
class _SingleNoteProvider extends AppProvider {
  _SingleNoteProvider(this.note) : appConfig = AppConfig();

  final Note note;

  @override
  final AppConfig appConfig;

  @override
  Note? getNoteById(String noteId) => note.id == noteId ? note : null;
}

Note _note(String content, {String id = 'tag-pill-note'}) => Note(
      id: id,
      content: content,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

/// 最小路由表：首页、标签页、详情页。用来验证「点标签只跳标签页」。
GoRouter _routerFor(Widget home) => GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(path: '/', builder: (context, state) => home),
        GoRoute(
          path: '/tags',
          name: 'tag-notes',
          builder: (context, state) => Scaffold(
            body: Text('标签页：${state.uri.queryParameters['tag']}'),
          ),
        ),
        GoRoute(
          path: '/note/:id',
          builder: (context, state) => const Scaffold(body: Text('笔记详情页')),
        ),
      ],
    );

Future<GoRouter> _pumpCard(
  WidgetTester tester,
  Note note, {
  ValueChanged<String>? onTagTap,
}) async {
  final router = _routerFor(
    Scaffold(
      body: NoteCard(
        note: note,
        onEdit: () {},
        onDelete: () {},
        onPin: () {},
        onTagTap: onTagTap,
      ),
    ),
  );
  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>(
      create: (_) => AppProvider(),
      child: MaterialApp.router(
        theme: AppTheme.lightTheme(),
        routerConfig: router,
      ),
    ),
  );
  await tester.pump();
  return router;
}

/// 展平 RichText 里的全部 TextSpan，方便按文本找样式。
List<TextSpan> _allSpans(WidgetTester tester, Finder root) {
  final rich = tester.widget<RichText>(root);
  final spans = <TextSpan>[];
  void walk(InlineSpan span) {
    if (span is! TextSpan) {
      return;
    }
    spans.add(span);
    for (final child in span.children ?? const <InlineSpan>[]) {
      walk(child);
    }
  }

  walk(rich.text);
  return spans;
}

Finder _pillRichText() => find.descendant(
      of: find.byType(NoteTagPill),
      matching: find.byType(RichText),
    );

BoxDecoration _pillDecoration(WidgetTester tester) {
  final ink = tester.widget<Ink>(
    find.descendant(of: find.byType(NoteTagPill), matching: find.byType(Ink)),
  );
  return ink.decoration! as BoxDecoration;
}

Color? _dotColor(WidgetTester tester) {
  final box = tester.widget<SizedBox>(
    find.byWidgetPredicate(
      (widget) => widget is SizedBox && widget.width == 5 && widget.height == 5,
    ),
  );
  final decorated = box.child! as DecoratedBox;
  return (decorated.decoration as BoxDecoration).color;
}

TextStyle _pillBaseStyle(WidgetTester tester) {
  final text = tester.widget<Text>(
    find.descendant(of: find.byType(NoteTagPill), matching: find.byType(Text)),
  );
  return text.textSpan!.style!;
}

void main() {
  group('NoteTagPill 视觉', () {
    testWidgets('NTP-01 亮色：柔和浅灰胶囊 + 发丝描边 + 次级墨字 + 中性微圆点', (tester) async {
      _usePhoneViewport(tester);
      await tester.pumpWidget(
        _pillHost(const NoteTagPill(tag: '读书')),
      );

      final decoration = _pillDecoration(tester);
      expect(decoration.color, AppTheme.surfaceSubtleColor);
      expect(decoration.borderRadius, BorderRadius.circular(AppRadius.pill));
      final border = decoration.border! as Border;
      expect(border.top.width, 0.75);
      expect(border.top.color, AppTheme.hairlineColor(false));

      final style = _pillBaseStyle(tester);
      expect(style.color, AppTheme.textSecondaryColor);
      expect(style.fontSize, 12);
      expect(style.fontWeight, FontWeight.w500);
      expect(style.height, 1.25);

      expect(
        _dotColor(tester),
        AppTheme.textTertiaryColor.withValues(alpha: 0.72),
      );
    });

    testWidgets('NTP-02 深色：炭纸底 + 更淡的描边 + 浅墨字 + 浅中性圆点', (tester) async {
      _usePhoneViewport(tester);
      await tester.pumpWidget(
        _pillHost(const NoteTagPill(tag: '读书'), dark: true),
      );

      final decoration = _pillDecoration(tester);
      expect(decoration.color, AppTheme.darkSurfaceRaisedColor);
      final border = decoration.border! as Border;
      expect(border.top.width, 0.75);
      expect(border.top.color, AppTheme.hairlineColor(true));

      expect(_pillBaseStyle(tester).color, AppTheme.darkTextSecondaryColor);
      expect(
        _dotColor(tester),
        AppTheme.darkTextTertiaryColor.withValues(alpha: 0.85),
      );
    });

    testWidgets('NTP-02b dotColor 仍可覆盖自定义标签色', (tester) async {
      _usePhoneViewport(tester);
      await tester.pumpWidget(
        _pillHost(
          const NoteTagPill(tag: '读书', dotColor: Color(0xFF7C3AED)),
        ),
      );

      expect(_dotColor(tester), const Color(0xFF7C3AED));
    });

    testWidgets('NTP-03 层级标签把 `/` 压淡成透气分隔符', (tester) async {
      _usePhoneViewport(tester);
      await tester.pumpWidget(
        _pillHost(const NoteTagPill(tag: 'AI/产品')),
      );

      final spans = _allSpans(tester, _pillRichText());
      final texts = [for (final span in spans) span.text];
      expect(texts.whereType<String>(), containsAll(<String>['AI', '产品']));

      final slash = spans.firstWhere((span) => span.text == '\u2009/\u2009');
      expect(slash.style!.fontWeight, FontWeight.w400);
      expect(slash.style!.color!.a, closeTo(0.42, 0.01));
    });

    testWidgets('NTP-04 搜索词命中标签名时给命中片段加高亮底色', (tester) async {
      _usePhoneViewport(tester);
      await tester.pumpWidget(
        _pillHost(const NoteTagPill(tag: '读书笔记', highlightQuery: '读书')),
      );

      final spans = _allSpans(tester, _pillRichText());
      final hit = spans.firstWhere((span) => span.text == '读书');
      expect(
        hit.style!.backgroundColor,
        const Color(0xFFFFE082).withValues(alpha: 0.65),
      );
      final rest = spans.firstWhere((span) => span.text == '笔记');
      expect(rest.style?.backgroundColor, isNull);
    });

    testWidgets('NTP-05 点按回调带回标签原文', (tester) async {
      _usePhoneViewport(tester);
      final tapped = <String>[];
      await tester.pumpWidget(
        _pillHost(NoteTagPill(tag: '读书', onTap: tapped.add)),
      );

      await tester.tap(find.byType(NoteTagPill));
      await tester.pump();

      expect(tapped, ['读书']);
    });

    testWidgets('NTP-06 NoteTagWrap 空列表不占位', (tester) async {
      _usePhoneViewport(tester);
      await tester.pumpWidget(
        _pillHost(const NoteTagWrap(tags: <String>[])),
      );

      expect(find.byType(Wrap), findsNothing);
      expect(find.byType(NoteTagPill), findsNothing);
      expect(tester.getSize(find.byType(NoteTagWrap)), Size.zero);
    });
  });

  group('NoteCard 末尾标签', () {
    testWidgets('NTP-07 末尾纯标签行渲染成胶囊，正文不再带 `#`', (tester) async {
      _usePhoneViewport(tester);
      await _pumpCard(tester, _note('今天读完一本好书\n\n#读书 #产品'));

      final pills =
          tester.widgetList<NoteTagPill>(find.byType(NoteTagPill)).toList();
      expect([for (final pill in pills) pill.tag], ['读书', '产品']);

      final body = tester.widget<RichText>(
        find.descendant(
          of: find.byType(NotePreviewText),
          matching: find.byType(RichText),
        ),
      );
      expect(body.text.toPlainText(), '今天读完一本好书');
    });

    testWidgets('NTP-08 混合行仍留在正文里原位渲染', (tester) async {
      _usePhoneViewport(tester);
      await _pumpCard(tester, _note('今天在 #读书 记笔记'));

      expect(find.byType(NoteTagPill), findsNothing);
      final body = tester.widget<RichText>(
        find.descendant(
          of: find.byType(NotePreviewText),
          matching: find.byType(RichText),
        ),
      );
      expect(body.text.toPlainText(), '今天在 #读书 记笔记');
    });

    testWidgets('NTP-09 纯标签笔记：没有正文，只剩胶囊行', (tester) async {
      _usePhoneViewport(tester);
      await _pumpCard(tester, _note('#闪念 #待整理'));

      final pills =
          tester.widgetList<NoteTagPill>(find.byType(NoteTagPill)).toList();
      expect([for (final pill in pills) pill.tag], ['闪念', '待整理']);
      expect(
        find.descendant(
          of: find.byType(NotePreviewText),
          matching: find.byType(RichText),
        ),
        findsNothing,
      );
    });

    testWidgets('NTP-10 点胶囊进标签页，不冒泡成打开卡片', (tester) async {
      _usePhoneViewport(tester);
      await _pumpCard(tester, _note('今天读完一本好书\n#读书'));

      await tester.tap(find.byType(NoteTagPill));
      // 卡片的双击识别器会扣住第一次抬手，等它超时后单击才落地
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      expect(find.text('标签页：读书'), findsOneWidget);
      expect(find.text('笔记详情页'), findsNothing);
    });

    testWidgets('NTP-11 外部 onTagTap 优先，卡片不被打开', (tester) async {
      _usePhoneViewport(tester);
      final tapped = <String>[];
      await _pumpCard(
        tester,
        _note('今天读完一本好书\n#读书'),
        onTagTap: tapped.add,
      );

      await tester.tap(find.byType(NoteTagPill));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      expect(tapped, ['读书']);
      expect(find.text('标签页：读书'), findsNothing);
      expect(find.text('笔记详情页'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('NTP-13 卡片统一到 AppRadius.xl 纯白纸卡与 12/0/12/10 外边距', (
      tester,
    ) async {
      _usePhoneViewport(tester);
      await _pumpCard(tester, _note('今天读完一本好书'));

      final cardContainer = tester
          .widgetList<Container>(find.byType(Container))
          .firstWhere(
            (container) =>
                container.margin == const EdgeInsets.fromLTRB(12, 0, 12, 10),
          );
      expect(cardContainer.margin, const EdgeInsets.fromLTRB(12, 0, 12, 10));

      final cardSurface = tester
          .widgetList<DecoratedBox>(
        find.descendant(
          of: find.byType(NoteCard),
          matching: find.byType(DecoratedBox),
        ),
      )
          .firstWhere((box) {
        final decoration = box.decoration;
        return decoration is BoxDecoration &&
            decoration.borderRadius == BorderRadius.circular(AppRadius.xl);
      });
      final decoration = cardSurface.decoration as BoxDecoration;
      expect(decoration.color, AppTheme.surfaceColor);
      expect(decoration.borderRadius, BorderRadius.circular(AppRadius.xl));
      final border = decoration.border! as Border;
      expect(border.top.width, 0.75);
      expect(border.top.color, AppTheme.hairlineColor(false));
      expect(decoration.boxShadow, isNull);
    });
  });

  group('NoteDetailScreen 末尾标签', () {
    testWidgets('NTP-12 末尾标签同步渲染，点标签进标签页而非编辑页', (tester) async {
      _usePhoneViewport(tester);
      final note = _note('第一段正文\n\n#读书 #产品', id: 'detail-tag');
      final router = _routerFor(NoteDetailScreen(noteId: note.id));

      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>(
          create: (_) => _SingleNoteProvider(note),
          child: MaterialApp.router(
            theme: AppTheme.lightTheme(),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final pills =
          tester.widgetList<NoteTagPill>(find.byType(NoteTagPill)).toList();
      expect([for (final pill in pills) pill.tag], ['读书', '产品']);
      final body = tester.widget<RichText>(
        find.descendant(
          of: find.byType(NotePreviewText),
          matching: find.byType(RichText),
        ),
      );
      expect(body.text.toPlainText(), '第一段正文');

      await tester.tap(find.byType(NoteTagPill).first);
      await tester.pumpAndSettle();

      expect(find.text('标签页：读书'), findsOneWidget);
      expect(find.byType(NoteEditorPage), findsNothing);
    });
  });
}
