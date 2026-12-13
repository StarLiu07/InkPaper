// 全部标签页的大标签库回归门禁：根列表必须按视口惰性挂载，同一份笔记数据与
// 搜索词只建一次标签树；纯 UI 通知不能触发整树重建。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/tags_screen.dart';
import 'package:inkpaper/widgets/tag_tree_item.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const int _rootTagCount = 240;

Note _noteWithRootTag(int index) {
  final suffix = index.toString().padLeft(3, '0');
  final date = DateTime(2026);
  return Note(
    id: 'note_$index',
    content: '标签 $suffix',
    tags: ['标签$suffix/子$suffix'],
    createdAt: date,
    updatedAt: date,
  );
}

class _TagsScreenProvider extends AppProvider {
  _TagsScreenProvider(this._notes);

  final List<Note> _notes;
  int fetchCount = 0;

  @override
  bool get isInitialized => true;

  @override
  Future<List<Note>> getAllVisibleNotes() async {
    fetchCount++;
    return _notes;
  }

  @override
  Future<void> refreshAllNoteTagsWithDatabase() async {}
}

Note _noteWithDeepTag(int index) {
  final date = DateTime(2026);
  return Note(
    id: 'deep_$index',
    content: '深层标签 $index',
    tags: ['目标根/子层/叶子级'],
    createdAt: date,
    updatedAt: date,
  );
}

Finder _tagTreeItemFor(String fullPath) => find.byWidgetPredicate(
      (widget) => widget is TagTreeItem && widget.node.fullPath == fullPath,
    );

Future<void> _tapExpandArrow(WidgetTester tester, String fullPath) async {
  await tester.tap(
    find
        .descendant(
          of: _tagTreeItemFor(fullPath),
          matching: find.byIcon(Icons.keyboard_arrow_right_rounded),
        )
        .first,
  );
  await tester.pumpAndSettle();
}

Future<void> _selectExpandMenu(WidgetTester tester, String label) async {
  await tester.tap(find.byType(PopupMenuButton<String>));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<_TagsScreenProvider> _pumpTagsScreen(
  WidgetTester tester,
  List<Note> notes,
) async {
  final provider = _TagsScreenProvider(notes);
  addTearDown(provider.dispose);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>.value(
      value: provider,
      child: const MaterialApp(home: TagsScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return provider;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('大标签库只挂载视口附近的根行，并能滚动到远端标签', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await _pumpTagsScreen(
      tester,
      List.generate(_rootTagCount, _noteWithRootTag),
    );

    final mountedAtOpen = find.byType(TagTreeItem).evaluate().length;
    expect(mountedAtOpen, lessThan(40));
    expect(find.text('标签000'), findsOneWidget);
    expect(find.text('标签239'), findsNothing);

    await tester.scrollUntilVisible(
      find.text('标签239'),
      400,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 200,
    );

    expect(find.text('标签239'), findsOneWidget);
    expect(find.byType(TagTreeItem).evaluate().length, lessThan(40));
  });

  testWidgets('同一份数据和搜索词只建一次树，展开与纯 UI 通知不重建', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    TagNode.debugBuildCount = 0;
    final provider = await _pumpTagsScreen(
      tester,
      List.generate(_rootTagCount, _noteWithRootTag),
    );

    expect(provider.fetchCount, 1);
    expect(TagNode.debugBuildCount, 1);

    await tester.tap(find.byIcon(Icons.keyboard_arrow_right_rounded).first);
    await tester.pumpAndSettle();
    expect(find.text('子000'), findsOneWidget);
    expect(TagNode.debugBuildCount, 1);

    provider.notifyUiStateChanged();
    await tester.pump();
    expect(TagNode.debugBuildCount, 1);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(TagNode.debugBuildCount, 1);

    await tester.tap(find.byIcon(Icons.search_rounded).first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '标签001');
    await tester.pumpAndSettle();

    expect(TagNode.debugBuildCount, 2);
    expect(
      find.descendant(
        of: find.byType(TagTreeItem),
        matching: find.text('标签001'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('根行滚出视口再滚回后，已展开的深层子级仍保持展开', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await _pumpTagsScreen(
      tester,
      [
        // 目标根计数更高，稳定排在第一行，便于确定性回收。
        for (var i = 0; i < 3; i++) _noteWithDeepTag(i),
        ...List.generate(_rootTagCount, _noteWithRootTag),
      ],
    );

    expect(find.text('目标根'), findsOneWidget);
    expect(find.byType(TagTreeItem).evaluate().length, lessThan(40));

    await _tapExpandArrow(tester, '目标根');
    expect(find.text('子层'), findsOneWidget);
    await _tapExpandArrow(tester, '目标根/子层');
    expect(find.text('叶子级'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('标签239'),
      400,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 200,
    );

    // 目标根行确实已被 ListView 回收，子树 widget 全部销毁。
    expect(find.text('目标根'), findsNothing);
    expect(find.text('叶子级'), findsNothing);
    expect(find.byType(TagTreeItem).evaluate().length, lessThan(40));

    await tester.scrollUntilVisible(
      find.text('目标根'),
      -400,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 200,
    );
    await tester.pumpAndSettle();

    expect(find.text('子层'), findsOneWidget);
    expect(find.text('叶子级'), findsOneWidget);
  });

  testWidgets('收起模式下手动展开后点「收起所有」，手动展开的子级消失', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await _pumpTagsScreen(tester, [_noteWithDeepTag(0)]);

    await _tapExpandArrow(tester, '目标根');
    expect(find.text('子层'), findsOneWidget);

    await _selectExpandMenu(tester, '收起所有');

    expect(find.text('子层'), findsNothing);
  });

  testWidgets('展开模式下手动收起后点「展开所有」，子级重新出现', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await _pumpTagsScreen(tester, [_noteWithDeepTag(0)]);

    await _selectExpandMenu(tester, '展开所有');
    expect(find.text('子层'), findsOneWidget);

    // 展开态不再换图标，而是把同一枚箭头转到 90°：这里校验旋转状态。
    final expandArrow = find
        .descendant(
          of: _tagTreeItemFor('目标根'),
          matching: find.byType(AnimatedRotation),
        )
        .first;
    expect(tester.widget<AnimatedRotation>(expandArrow).turns, 0.25);

    await tester.tap(
      find.descendant(
        of: expandArrow,
        matching: find.byIcon(Icons.keyboard_arrow_right_rounded),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('子层'), findsNothing);

    await _selectExpandMenu(tester, '展开所有');

    expect(find.text('子层'), findsOneWidget);
  });
}
