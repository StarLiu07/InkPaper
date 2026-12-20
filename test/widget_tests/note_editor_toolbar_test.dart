import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/note_editor.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 编辑器底部工具栏（中性胶囊悬浮岛）。
///
/// 旧形态是「全宽分割线 + 8 键横向滚动条 + 70dp 胶囊发送钮」：320dp 窄屏上
/// 最后一个键永远在屏幕外，分割线又把纸面切成两截。这里锁住新形态的四条底线：
/// 1. 窄屏下 5 个胶囊键与 40×40 发送钮都完整落在屏内、互不重叠、无溢出；
/// 2. 媒体 / 排版 / AI 三个上浮子条严格互斥，展开时不抢编辑器焦点；
/// 3. 发送钮的空态 / 可发态样式与尺寸，以及全屏模式不渲染它；
/// 4. 弹层圆角、背景、拖拽条、抽屉与胶囊标签均对齐 AppRadius / AppSpacing Token。

const Key _islandKey = Key('note_editor_toolbar_island');
const Key _sendKey = Key('note_editor_send_button');
const Key _tagKey = Key('note_editor_tag_button');
const Key _mediaKey = Key('note_editor_media_button');
const Key _todoKey = Key('note_editor_todo_button');
const Key _formatKey = Key('note_editor_format_button');
const Key _aiKey = Key('note_editor_ai_button');

const List<Key> _islandButtonKeys = <Key>[
  _tagKey,
  _mediaKey,
  _todoKey,
  _formatKey,
  _aiKey,
];

Widget _app({
  bool fullScreen = false,
  String? content,
  void Function(String content)? onSave,
  ThemeData? theme,
}) =>
    ChangeNotifierProvider(
      create: (_) => AppProvider(),
      child: MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () {
                  if (fullScreen) {
                    Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => NoteEditor(
                          initialContent: content,
                          fullScreen: true,
                          onSave: onSave ?? (_) {},
                        ),
                      ),
                    );
                    return;
                  }
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor: Colors.transparent,
                    builder: (_) => NoteEditor(
                      initialContent: content,
                      onSave: onSave ?? (_) {},
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

Future<void> _open(
  WidgetTester tester, {
  bool fullScreen = false,
  String? content,
  void Function(String content)? onSave,
  ThemeData? theme,
}) async {
  await tester.pumpWidget(
    _app(
      fullScreen: fullScreen,
      content: content,
      onSave: onSave,
      theme: theme,
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void _useViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

BoxDecoration _sendDecoration(WidgetTester tester) {
  final container = tester.widget<AnimatedContainer>(
    find.descendant(
      of: find.byKey(_sendKey),
      matching: find.byType(AnimatedContainer),
    ),
  );
  return container.decoration! as BoxDecoration;
}

/// 发送钮当前是否可点：禁用态 `InkWell.onTap` 为 null。
VoidCallback? _sendOnTap(WidgetTester tester) => tester
    .widget<InkWell>(
      find.descendant(of: find.byKey(_sendKey), matching: find.byType(InkWell)),
    )
    .onTap;

Icon _sendIcon(WidgetTester tester) =>
    tester.widget<Icon>(find.byIcon(Icons.arrow_upward_rounded));

bool _editorFocused(WidgetTester tester) =>
    tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus;

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('TB-01 320×640 窄屏：5 键浮在胶囊内，与发送钮互不重叠、无溢出', (
    tester,
  ) async {
    _useViewport(tester, const Size(320, 640));
    await _open(tester);

    final island = tester.getRect(find.byKey(_islandKey));
    final send = tester.getRect(find.byKey(_sendKey));

    expect(island.height, 40, reason: '悬浮胶囊高度必须是 40');
    expect(island.left, moreOrLessEquals(12, epsilon: 0.01));
    expect(send.size, const Size(40, 40), reason: '发送钮是 40×40 胶囊');
    expect(
      send.left - island.right,
      moreOrLessEquals(AppSpacing.sm, epsilon: 0.01),
      reason: '胶囊与发送钮之间的间距对齐 AppSpacing.sm',
    );
    expect(send.right, moreOrLessEquals(320 - 12, epsilon: 0.01));
    // 工具栏底部留 8、顶部留 2：50 = 2 + 40 + 8
    expect(send.bottom, moreOrLessEquals(640 - 8, epsilon: 0.01));
    expect(island.top, moreOrLessEquals(640 - 8 - 40, epsilon: 0.01));

    // 弹层容器：顶部 AppRadius.sheet 圆角、纯白底、顶缘发丝描边。
    final surface = tester.widget<Container>(
      find.byKey(const ValueKey('note-editor-surface')),
    );
    final surfaceDecoration = surface.decoration! as BoxDecoration;
    expect(surfaceDecoration.color, AppTheme.surfaceColor);
    expect(
      surfaceDecoration.borderRadius,
      const BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
    );
    expect(surface.foregroundDecoration, isA<BoxDecoration>());
    expect(
      (surface.foregroundDecoration! as BoxDecoration).border,
      isNotNull,
      reason: '弹层顶缘需要发丝描边',
    );

    // 拖动指示条：36×4，半透明中性灰，圆角 pill。
    final handleFinder = find.byWidgetPredicate(
      (widget) =>
          widget is Container &&
          widget.constraints?.maxWidth == 36 &&
          widget.constraints?.maxHeight == 4,
    );
    expect(handleFinder, findsOneWidget);
    final handleDecoration =
        tester.widget<Container>(handleFinder).decoration! as BoxDecoration;
    expect(
      handleDecoration.color,
      AppTheme.textTertiaryColor.withValues(alpha: 0.55),
    );
    expect(
      handleDecoration.borderRadius,
      BorderRadius.circular(AppRadius.pill),
    );

    // 5 个键不滚动、不裁切：逐个落在胶囊内，且相邻不重叠。
    final rects = <Rect>[
      for (final key in _islandButtonKeys) tester.getRect(find.byKey(key)),
    ];
    for (var index = 0; index < rects.length; index++) {
      final rect = rects[index];
      expect(rect.width, 34, reason: '第 $index 个键的触控区被压窄了');
      expect(
        rect.left,
        greaterThanOrEqualTo(island.left),
        reason: '第 $index 个键被胶囊左边裁掉',
      );
      expect(
        rect.right,
        lessThanOrEqualTo(island.right),
        reason: '第 $index 个键被胶囊右边裁掉',
      );
      if (index > 0) {
        expect(
          rect.left,
          greaterThanOrEqualTo(rects[index - 1].right),
          reason: '第 $index 个键和上一个重叠了',
        );
      }
    }

    // 展开子条后仍然不溢出（窄屏最容易在这里炸 RenderFlex）。
    await tester.tap(find.byKey(_formatKey));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.format_underlined), findsOneWidget);
    expect(tester.takeException(), isNull, reason: '工具栏或子条溢出了');
  });

  testWidgets('TB-02 媒体 / 排版 / AI 子条严格互斥，且不抢编辑器焦点', (tester) async {
    _useViewport(tester, const Size(412, 915));
    await _open(tester);

    Future<void> tapIsland(Key key) async {
      await tester.tap(find.byKey(key));
      await tester.pumpAndSettle();
    }

    await tapIsland(_mediaKey);
    expect(find.text('选图片'), findsOneWidget);
    expect(find.text('选视频'), findsOneWidget);
    expect(find.byIcon(Icons.format_underlined), findsNothing);
    expect(find.text('AI 续写'), findsNothing);
    expect(_editorFocused(tester), isTrue, reason: '展开媒体子条后丢了焦点');

    // 抽屉外框统一 AppRadius.md，内部动作芯片统一 AppRadius.pill，图标 20dp。
    final drawer = find.ancestor(
      of: find.text('选图片'),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.decoration is BoxDecoration &&
            (widget.decoration! as BoxDecoration).borderRadius ==
                BorderRadius.circular(AppRadius.md),
      ),
    );
    expect(drawer, findsOneWidget, reason: '展开子抽屉圆角必须是 AppRadius.md');
    final chipMaterial = find.ancestor(
      of: find.text('选图片'),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Material &&
            widget.shape is RoundedRectangleBorder &&
            (widget.shape! as RoundedRectangleBorder).borderRadius ==
                BorderRadius.circular(AppRadius.pill),
      ),
    );
    expect(chipMaterial, findsOneWidget, reason: '抽屉动作芯片必须是 pill 胶囊');
    final drawerIcon = find.descendant(
      of: drawer,
      matching: find.byIcon(Icons.photo_outlined),
    );
    expect(tester.widget<Icon>(drawerIcon).size, 20);

    await tapIsland(_formatKey);
    expect(find.text('选图片'), findsNothing);
    expect(find.text('AI 续写'), findsNothing);
    for (final icon in const <IconData>[
      Icons.format_bold_rounded,
      Icons.format_underlined,
      Icons.title,
      Icons.format_list_bulleted,
      Icons.format_quote,
      Icons.code,
      Icons.link,
      Icons.alternate_email,
    ]) {
      expect(find.byIcon(icon), findsOneWidget, reason: '排版子条缺了 $icon');
    }
    expect(_editorFocused(tester), isTrue, reason: '展开排版子条后丢了焦点');

    await tapIsland(_aiKey);
    expect(find.text('AI 续写'), findsOneWidget);
    expect(find.text('智能标签'), findsOneWidget);
    expect(find.byIcon(Icons.format_underlined), findsNothing);
    expect(find.text('选图片'), findsNothing);
    expect(_editorFocused(tester), isTrue, reason: '展开 AI 子条后丢了焦点');

    // 再点同一个键收起
    await tapIsland(_aiKey);
    expect(find.text('AI 续写'), findsNothing);
    expect(find.text('智能标签'), findsNothing);
    expect(_editorFocused(tester), isTrue);

    // 媒体子条里的两个动作都能点开（不再需要先找隐藏的第二个入口）
    await tapIsland(_mediaKey);
    expect(find.text('选图片'), findsOneWidget);
    expect(find.text('选视频'), findsOneWidget);
  });

  testWidgets('TB-03 发送钮：空态禁用、输入后可发、点击触发保存', (tester) async {
    _useViewport(tester, const Size(412, 915));
    String? saved;
    await _open(tester, onSave: (content) => saved = content);

    expect(_sendOnTap(tester), isNull, reason: '空笔记的发送钮应当禁用');
    expect(
      _sendDecoration(tester).color,
      AppTheme.surfaceSubtleColor,
      reason: '空态是淡中性底',
    );
    expect(
      _sendDecoration(tester).borderRadius,
      BorderRadius.circular(AppRadius.pill),
    );
    expect(_sendDecoration(tester).border, isNotNull);
    expect(
      _sendIcon(tester).color,
      AppTheme.textTertiaryColor,
      reason: '空态箭头不能是白图标，浅底上看不见',
    );

    await tester.tap(find.byKey(_sendKey));
    await tester.pumpAndSettle();
    expect(saved, isNull, reason: '空笔记点发送不该触发保存');
    expect(find.byKey(_sendKey), findsOneWidget);

    await tester.enterText(find.byType(TextField), '今天写一点');
    await tester.pumpAndSettle();

    expect(_sendOnTap(tester), isNotNull, reason: '有内容就该能发');
    expect(_sendDecoration(tester).color, AppTheme.primaryColor);
    expect(
      _sendDecoration(tester).borderRadius,
      BorderRadius.circular(AppRadius.pill),
    );
    expect(
      _sendDecoration(tester).boxShadow,
      isNotNull,
      reason: '亮色可发态带极轻中性阴影',
    );
    expect(
      _sendIcon(tester).color,
      AppTheme.buttonForegroundColor(isDark: false),
    );

    await tester.tap(find.byKey(_sendKey));
    await tester.pumpAndSettle();

    expect(saved, '今天写一点');
    expect(find.byKey(_sendKey), findsNothing, reason: '保存后编辑器关闭');
  });

  testWidgets('TB-04 全屏模式不渲染发送钮，胶囊撑满左右各 12', (tester) async {
    _useViewport(tester, const Size(412, 915));
    await _open(tester, fullScreen: true);

    expect(find.byKey(_sendKey), findsNothing);

    final island = tester.getRect(find.byKey(_islandKey));
    expect(island.left, moreOrLessEquals(12, epsilon: 0.01));
    expect(island.right, moreOrLessEquals(412 - 12, epsilon: 0.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('TB-05 深色模式：纯哑炭灰弹层，空态深墨浮层、可发态纯白且不加阴影', (
    tester,
  ) async {
    _useViewport(tester, const Size(412, 915));
    await _open(tester, theme: ThemeData(brightness: Brightness.dark));

    final surface = tester.widget<Container>(
      find.byKey(const ValueKey('note-editor-surface')),
    );
    final surfaceDecoration = surface.decoration! as BoxDecoration;
    expect(surfaceDecoration.color, AppTheme.darkCardColor);
    expect(
      surfaceDecoration.borderRadius,
      const BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
    );

    expect(_sendDecoration(tester).color, AppTheme.darkSurfaceRaisedColor);
    expect(_sendDecoration(tester).boxShadow, isNull);
    expect(
      _sendIcon(tester).color,
      AppTheme.darkTextTertiaryColor,
      reason: '深色空态靠淡墨箭头表达禁用',
    );

    await tester.enterText(find.byType(TextField), '深色模式下的一行');
    await tester.pumpAndSettle();

    expect(
      _sendDecoration(tester).color,
      AppTheme.buttonBackgroundColor(isDark: true),
    );
    expect(_sendDecoration(tester).boxShadow, isNull, reason: '暗色不用阴影');
    expect(
      _sendIcon(tester).color,
      AppTheme.buttonForegroundColor(isDark: true),
    );
    expect(
      _sendDecoration(tester).borderRadius,
      BorderRadius.circular(AppRadius.pill),
    );
  });
}
