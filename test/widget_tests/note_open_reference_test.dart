import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/note_detail_screen.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/utils/note_reference.dart';
import 'package:inkpaper/widgets/memo_editing_controller.dart';
import 'package:inkpaper/widgets/note_card.dart';
import 'package:inkpaper/widgets/note_editor.dart';
import 'package:inkpaper/widgets/note_preview_text.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

Note _note(String id, String content) => Note(
      id: id,
      content: content,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

class _NoteDatabase implements DatabaseService {
  _NoteDatabase([this.notes = const {}]);

  final Map<String, Note> notes;
  bool fail = false;

  @override
  Future<Note?> getNoteById(String id) async {
    if (fail) {
      throw StateError('Could not read note');
    }
    return notes[id];
  }

  @override
  Future<List<Note>> getNotesByIds(
    Iterable<String> ids, {
    DatabaseExecutor? executor,
  }) async =>
      [
        for (final id in ids)
          if (notes[id] case final note?) note,
      ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('手动添加引用时可编辑默认标题，正文仍保存目标 ID', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final target = _note('target', '被引用的第一句。还有后文。');
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>(
        create: (_) => AppProvider(initialFeed: [target]),
        child: MaterialApp(
          home: NoteEditor(
            fullScreen: true,
            initialContent: '正文：',
            onSave: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('note_editor_format_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.alternate_email));
    await tester.pumpAndSettle();
    await tester.tap(find.text(target.content, findRichText: true));
    await tester.pumpAndSettle();

    final titleField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(EditableText),
    );
    expect(
      tester.widget<EditableText>(titleField).controller.text,
      '被引用的第一句',
    );
    await tester.enterText(titleField, '自定义引用标题');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    final controller = tester
        .widget<EditableText>(find.byType(EditableText))
        .controller as MemoEditingController;
    expect(controller.text, '正文：自定义引用标题');
    final expected = const NoteReference('target', title: '自定义引用标题').payload;
    expect(controller.toMarkdown(), '正文：[[$expected]]');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('欢迎卡片点击进入编辑入口', (tester) async {
    var edits = 0;
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>(
        create: (_) => AppProvider(),
        child: MaterialApp(
          home: Scaffold(
            body: NoteCard(
              note: _note('welcome_note_guide', '欢迎使用小纸'),
              isExample: true,
              onEdit: () => edits++,
              onDelete: () {},
              onPin: () {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('欢迎使用小纸', findRichText: true));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(edits, 1);
  });

  testWidgets('从选区插入引用后，可以在光标处继续添加第二条', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final first = _note('first', '第一条引用。');
    final second = _note('second', '第二条引用。');
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>(
        create: (_) => AppProvider(initialFeed: [first, second]),
        child: MaterialApp(
          home: NoteEditor(
            fullScreen: true,
            initialContent: '替换',
            onSave: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final controller = tester
        .widget<EditableText>(find.byType(EditableText))
        .controller as MemoEditingController;
    controller.selection = const TextSelection(baseOffset: 0, extentOffset: 2);
    for (final target in [first, second]) {
      await tester.tap(find.byKey(const Key('note_editor_format_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.alternate_email));
      await tester.pumpAndSettle();
      await tester.tap(find.text(target.content, findRichText: true));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
    }
    expect(controller.text, '第一条引用第二条引用');
    final markdown = controller.toMarkdown();
    expect(NoteReference.containsTarget(markdown, 'first'), isTrue);
    expect(NoteReference.containsTarget(markdown, 'second'), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('详情正文中的两条引用只显示标题，带下划线也能分别打开', (tester) async {
    final first = _note('first', '第一条目标的正文');
    final second = _note('second', '第二条目标的正文');
    final firstRef = const NoteReference('first', title: '普通引用').payload;
    final secondRef = const NoteReference('second', title: '带下划线的引用').payload;
    final source = _note('source', '[[$firstRef]] 和 <u>[[$secondRef]]</u>');
    final router = GoRouter(
      initialLocation: '/note/source',
      routes: [
        GoRoute(
          path: '/note/:id',
          builder: (_, state) =>
              NoteDetailScreen(noteId: state.pathParameters['id']!),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>(
        create: (_) => AppProvider(
          initialFeed: [source, first, second],
          databaseService: _NoteDatabase({
            source.id: source,
            first.id: first,
            second.id: second,
          }),
        ),
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    for (final (target, title) in [(first, '普通引用'), (second, '带下划线的引用')]) {
      final rich = find.descendant(
        of: find.byType(NotePreviewText),
        matching: find.byType(RichText),
      );
      final paragraph = tester.renderObject<RenderParagraph>(rich);
      final text = paragraph.text.toPlainText();
      expect(text, '普通引用 和 带下划线的引用');
      final start = text.indexOf(title);
      final selection = TextSelection(
        baseOffset: start,
        extentOffset: start + title.length,
      );
      final box = paragraph.getBoxesForSelection(selection).first;
      await tester.tapAt(paragraph.localToGlobal(box.toRect().center));
      await tester.pumpAndSettle();
      expect(find.text(target.content, findRichText: true), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('详情读取异常可重试，缺失笔记停止加载', (tester) async {
    final db = _NoteDatabase()..fail = true;
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>(
        create: (_) => AppProvider(databaseService: db),
        child: const MaterialApp(home: NoteDetailScreen(noteId: 'gone')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('加载失败'), findsOneWidget);
    db.fail = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('笔记不存在或已删除'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('首页旧引用显示目标首句，点击打开首页窗口之外的目标', (tester) async {
    final source = _note('source', '[[memos/target]]');
    final target = _note('target', '被引用的第一句。还有后文。');
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, __) => Scaffold(
            body: NoteCard(
              note: source,
              onEdit: () {},
              onDelete: () {},
              onPin: () {},
            ),
          ),
        ),
        GoRoute(
          path: '/note/:id',
          builder: (_, state) =>
              NoteDetailScreen(noteId: state.pathParameters['id']!),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>(
        create: (_) => AppProvider(
          initialFeed: [source],
          databaseService: _NoteDatabase({'target': target}),
        ),
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    final rich = find.descendant(
      of: find.byType(NotePreviewText),
      matching: find.byType(RichText),
    );
    final paragraph = tester.renderObject<RenderParagraph>(rich);
    final text = paragraph.text.toPlainText();
    expect(text, '被引用的第一句');
    final box = paragraph
        .getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: text.length),
        )
        .first;
    await tester.tapAt(paragraph.localToGlobal(box.toRect().center));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(
      tester.widget<NoteDetailScreen>(find.byType(NoteDetailScreen)).noteId,
      'target',
    );
    expect(find.text(target.content, findRichText: true), findsOneWidget);
  });
}
