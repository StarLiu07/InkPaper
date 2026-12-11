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
}
