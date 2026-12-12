// ============================================================
// 📄 编辑器 # 候选条 · 单行高度回归
//
// 候选条曾经写死 `height: 36`：扣掉外框 0.75×2、条内 6+6、卡片边框 0.5×2
// 和卡片内的 4+4，13px 的字只剩 13.5px 高。测试字体 13px 的自然行高是
// 19px，真机 Noto Sans CJK 也约 1.36em，于是「闪念、原则、碎碎念、道、反思」
// 的下半截被裁掉；系统字号放大后更明显。
//
// 这里不满足于「控件存在」：直接拿真实 RenderParagraph 的高度跟不受约束的
// 固有高度比，候选条只要还压着文字就立刻响。另锁住「最多 8 个」「窄屏可滑到
// 末项并点选插入」，避免为了改高度顺手改掉交互。
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/widgets/note_editor.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Size _normalViewport = Size(412, 915);
const Size _narrowViewport = Size(320, 640);

/// 编辑器底部工具栏高度（NoteEditor._editorToolbarHeight）。
const double _toolbarHeight = 50;

/// 标签与使用次数。次数决定候选排序，写死次数后顺序与运行时间无关。
/// 次数相同（碎碎念/道）时按名称兜底，仍是稳定顺序。
const Map<String, int> _tagUsage = <String, int>{
  '闪念': 5,
  '原则': 4,
  '碎碎念': 3,
  '道': 3,
  '反思': 2,
  '工作': 1,
  '旅行': 1,
  '旧事': 1,
  // 第 9、10 名：候选最多 8 个，这两个不该出现在候选条里
  '灵感': 1,
  '读书': 1,
};

List<Note> _buildNotes() {
  final date = DateTime(2024);
  final notes = <Note>[];
  _tagUsage.forEach((tag, count) {
    for (var index = 0; index < count; index++) {
      notes.add(
        Note(
          id: '$tag-$index',
          content: '备忘 $tag $index',
          tags: <String>[tag],
          createdAt: date,
          updatedAt: date,
        ),
      );
    }
  });
  return notes;
}

class _TagProvider extends AppProvider {
  final List<Note> _notes = _buildNotes();

  @override
  List<Note> get notes => _notes;
}

Widget _app({required double textScale}) => ChangeNotifierProvider<AppProvider>(
      create: (_) => _TagProvider(),
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) =>
                      NoteEditor(initialContent: '', onSave: (_) async {}),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

final Finder _editorField = find.byWidgetPredicate(
  (widget) => widget is TextField && widget.autofocus,
);

/// 触发一次 `#` 输入，让编辑器把候选条挂到 Overlay 上。
Future<void> _openTagSuggestions(
  WidgetTester tester, {
  required Size viewport,
  required double textScale,
}) async {
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(_app(textScale: textScale));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();

  await tester.enterText(_editorField, '#');
  await tester.pump();
}

/// 候选条里某个标签的整张卡片。
Finder _chipFor(String tag) =>
    find.ancestor(of: find.text(tag), matching: find.byType(InkWell)).first;

/// 候选条本身（横向滚动的那一条）。
Finder get _suggestionStrip => find
    .ancestor(
      of: find.text('碎碎念'),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is SingleChildScrollView &&
            widget.scrollDirection == Axis.horizontal,
      ),
    )
    .first;

/// 候选条的外层卡片（带阴影的那层）。高度、位置都看它。
Finder get _suggestionCard => find
    .ancestor(
      of: _suggestionStrip,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.decoration is BoxDecoration &&
            (widget.decoration! as BoxDecoration).boxShadow != null,
      ),
    )
    .first;

/// 断言文字按单行自然高度渲染：实际高度必须等于不受约束的固有高度。
/// 被祖先把高度压扁时，实际高度会小于固有高度。
void _expectNaturalSingleLine(
  WidgetTester tester,
  Finder finder,
  String label,
) {
  final paragraph = tester.renderObject<RenderParagraph>(finder);
  final naturalHeight = paragraph.getMaxIntrinsicHeight(double.infinity);
  expect(naturalHeight, greaterThan(0), reason: '$label 没有测到文字行高');
  expect(
    paragraph.size.height,
    moreOrLessEquals(naturalHeight, epsilon: 0.01),
    reason: '$label 被压扁了：实际 ${paragraph.size.height}，'
        '单行自然高度 $naturalHeight',
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  for (final scale in <double>[1.0, 1.5]) {
    testWidgets('字号 x$scale：# 与中文候选都保持单行自然高度', (tester) async {
      await _openTagSuggestions(
        tester,
        viewport: _normalViewport,
        textScale: scale,
      );

      for (final tag in const <String>['闪念', '原则', '碎碎念', '道', '反思']) {
        expect(find.text(tag), findsOneWidget, reason: '候选「$tag」没出现');
        _expectNaturalSingleLine(tester, find.text(tag), '候选「$tag」');
        _expectNaturalSingleLine(
          tester,
          find.descendant(of: _chipFor(tag), matching: find.text('#')),
          '「$tag」前面的 #',
        );

        // 卡片 = 文字 + 上下各 4 的 padding，说明垂直约束没有把卡片压矮。
        final textHeight =
            tester.renderObject<RenderParagraph>(find.text(tag)).size.height;
        expect(
          tester.getSize(_chipFor(tag)).height,
          greaterThanOrEqualTo(textHeight + 8 - 0.01),
          reason: '「$tag」卡片的上下 padding 被挤掉了',
        );
      }

      // 候选条贴着工具栏上沿，不能因为长高掉到工具栏后面或被裁掉。
      final cardRect = tester.getRect(_suggestionCard);
      expect(
        cardRect.bottom,
        moreOrLessEquals(
          _normalViewport.height - _toolbarHeight,
          epsilon: 0.5,
        ),
        reason: '候选条底边没有贴在工具栏上方',
      );
      expect(cardRect.top, greaterThan(0));
    });
  }

  testWidgets('放大字号时候选条高度随文字长高，不再卡在 36', (tester) async {
    await _openTagSuggestions(
      tester,
      viewport: _normalViewport,
      textScale: 1.5,
    );

    // 字号放大到 1.5 后单行自然高度 28px，再加条内 6+6 和卡片 4+4，
    // 36 无论如何装不下——这正是真机上中文下半截被裁的根因。
    expect(
      tester.getRect(_suggestionCard).height,
      greaterThan(36),
      reason: '候选条还是固定 36 高，没跟内容长',
    );
  });

  testWidgets('最多 8 个候选', (tester) async {
    await _openTagSuggestions(
      tester,
      viewport: _normalViewport,
      textScale: 1.0,
    );

    for (final tag in const <String>[
      '闪念',
      '原则',
      '碎碎念',
      '道',
      '反思',
      '工作',
      '旅行',
      '旧事',
    ]) {
      expect(find.text(tag), findsOneWidget, reason: '候选「$tag」没出现');
    }
    expect(find.text('灵感'), findsNothing, reason: '第 9 名不该出现');
    expect(find.text('读书'), findsNothing, reason: '第 10 名不该出现');
  });

  testWidgets('窄屏能滑到第 8 个候选并点选插入', (tester) async {
    await _openTagSuggestions(
      tester,
      viewport: _narrowViewport,
      textScale: 1.0,
    );

    // 8 个候选在 320 宽屏里放不下，末项一开始在视口外。
    expect(find.text('旧事'), findsOneWidget);
    expect(
      tester.getRect(_chipFor('旧事')).right,
      greaterThan(_narrowViewport.width),
    );

    await tester.drag(find.text('闪念'), const Offset(-400, 0));
    await tester.pumpAndSettle();

    final lastChipRect = tester.getRect(_chipFor('旧事'));
    expect(lastChipRect.left, greaterThanOrEqualTo(0));
    expect(lastChipRect.right, lessThanOrEqualTo(_narrowViewport.width));

    await tester.tap(find.text('旧事'));
    await tester.pumpAndSettle();

    final controller = tester.widget<TextField>(_editorField).controller!;
    expect(controller.text, '#旧事 ');
    expect(controller.selection.isCollapsed, isTrue);
    expect(find.text('旧事'), findsNothing, reason: '插入后候选条应收起');
  });
}
