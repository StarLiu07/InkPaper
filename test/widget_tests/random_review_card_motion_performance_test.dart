// ============================================================
// 🃏 随机回顾 · 牌堆逐帧重建门禁
//
// 牌堆的位移 / 旋转 / 深层抬升只允许重绘变化的外壳，不允许逐帧重建牌面
// （NotePreviewText 以及跟它同属一张卡的图片网格、标签与按钮）。这里用
// 框架的 `debugOnRebuildDirtyWidget` 钩子按「牌面元素被 rebuild 的次数」
// 计数，比截图比对稳定；再加一条实例身份断言，确认牌面组件根本没换新
// 实例。同时锁住反向的契约：输入的笔记变了，牌面必须跟着重建。
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/config/app_config.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/note_preview_text.dart';
import 'package:inkpaper/widgets/random_review_card_deck.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Note _note(String id, String content) {
  final time = DateTime(2026, 1, 1, 9);
  return Note(
    id: id,
    content: content,
    createdAt: time,
    updatedAt: time,
  );
}

/// 牌面重建计数器：只认 [NotePreviewText]，它和图片网格 / 底栏同属一张卡，
/// 由 `_ReviewCard` 一起重建，因此它被重建即代表整张牌面被重建。
class _CardBodyRebuilds {
  _CardBodyRebuilds() {
    _previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
      if (element.widget is NotePreviewText) {
        count++;
      }
    };
  }

  RebuildDirtyWidgetCallback? _previous;
  int count = 0;

  void reset() => count = 0;

  void dispose() {
    debugOnRebuildDirtyWidget = _previous;
  }
}

/// 测试用宿主：可改正文（模拟编辑 / 勾选落库后页面把新对象传下来）。
class _DeckHarness extends StatefulWidget {
  const _DeckHarness({required this.notes});

  final List<Note> notes;

  @override
  State<_DeckHarness> createState() => _DeckHarnessState();
}

class _DeckHarnessState extends State<_DeckHarness> {
  late final List<Note> notes = List<Note>.of(widget.notes);
  final RandomReviewDeckController controller = RandomReviewDeckController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  /// 模拟「当前这张被编辑」。
  void editTop(String content) {
    setState(() {
      notes[controller.index] =
          notes[controller.index].copyWith(content: content);
    });
  }

  @override
  Widget build(BuildContext context) {
    return RandomReviewCardDeck(
      notes: notes,
      controller: controller,
      onOpenNote: (_) {},
      onDeleteNote: (_) {},
      onNoteUpdated: (_) {},
      onRestart: controller.reset,
      onShuffle: () {},
    );
  }
}

Future<_DeckHarnessState> _pumpDeck(
  WidgetTester tester,
  List<Note> notes,
) async {
  tester.view.physicalSize = const Size(390, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>(
      create: (_) => AppProvider(),
      child: MaterialApp(
        theme: AppTheme.lightTheme(),
        home: Scaffold(body: _DeckHarness(notes: notes)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tester.state<_DeckHarnessState>(find.byType(_DeckHarness));
}

/// 取某张卡片的牌面正文组件实例（用于身份比对）。
NotePreviewText _previewOf(WidgetTester tester, String noteId) {
  return tester.widget<NotePreviewText>(
    find.descendant(
      of: find.byKey(ValueKey<String>('random_review_card_$noteId')),
      matching: find.byType(NotePreviewText),
    ),
  );
}

/// 拆树后把时间推完，避免牌堆里残留的动画定时器让测试收尾报错。
Future<void> _tearDownDeck(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      AppConfig.prefKeyFirstLaunch: false,
    });
  });

  final notes = <Note>[
    _note('a', '第一条正文'),
    _note('b', '第二条正文'),
    _note('c', '第三条正文'),
    _note('d', '第四条正文'),
  ];

  testWidgets('RRP-A01 拖动与飞出动画期间牌面不逐帧重建', (tester) async {
    final rebuilds = _CardBodyRebuilds();
    addTearDown(rebuilds.dispose);

    final state = await _pumpDeck(tester, notes);
    final before = _previewOf(tester, 'a');
    final center = tester.getCenter(find.byType(RandomReviewCardDeck));
    final gesture = await tester.startGesture(center);

    // 起手：手势识别器越过 slop，牌堆把 dragging 置真，这一帧允许一次重建。
    await gesture.moveBy(const Offset(-20, 0));
    await tester.pump();
    rebuilds.reset();

    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(-18, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
      find.text('← 松手切下一张'),
      findsOneWidget,
      reason: '拖过阈值时提示胶囊照常浮出',
    );
    expect(rebuilds.count, 0, reason: '拖动过程中牌面不得逐帧重建');
    expect(
      identical(before, _previewOf(tester, 'a')),
      isTrue,
      reason: '拖动过程中牌面组件实例应当被原样复用',
    );

    await gesture.up();
    rebuilds.reset();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(rebuilds.count, 0, reason: '飞出动画期间牌面不得逐帧重建');

    await tester.pumpAndSettle();
    expect(state.controller.index, 1);
    expect(find.text('第二条正文', findRichText: true), findsOneWidget);
    // 切到新一张后牌面才该重建（新笔记、新牌面）。
    expect(rebuilds.count, greaterThan(0), reason: '换牌之后牌面必须重建');

    await _tearDownDeck(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('RRP-A02 拖拽取消后的回弹动画期间牌面不重建', (tester) async {
    final rebuilds = _CardBodyRebuilds();
    addTearDown(rebuilds.dispose);

    final state = await _pumpDeck(tester, notes);
    final center = tester.getCenter(find.byType(RandomReviewCardDeck));
    final gesture = await tester.startGesture(center);
    await gesture.moveBy(const Offset(-20, 0));
    await tester.pump();

    rebuilds.reset();
    await gesture.moveBy(const Offset(-40, 0));
    await tester.pump(const Duration(milliseconds: 40));
    expect(rebuilds.count, 0, reason: '拖拽更新不得重建牌面');

    // 取消手势 → 回弹到原位。
    await gesture.cancel();
    rebuilds.reset();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(rebuilds.count, 0, reason: '回弹动画期间牌面不得逐帧重建');

    await tester.pumpAndSettle();
    expect(state.controller.index, 0);
    expect(find.text('第一条正文', findRichText: true), findsOneWidget);
    expect(find.text('← 松手切下一张'), findsNothing, reason: '松手后提示应当收起');

    await _tearDownDeck(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('RRP-A03 翻到上一张的滑入动画期间牌面不重建', (tester) async {
    final rebuilds = _CardBodyRebuilds();
    addTearDown(rebuilds.dispose);

    final state = await _pumpDeck(tester, notes);
    final next = state.controller.swipeNext();
    await tester.pumpAndSettle();
    await next;
    expect(state.controller.index, 1);

    final previous = state.controller.previous();
    // 下标先退的那一帧会换牌面，重建合理；之后的滑入动画不该再造新牌面。
    await tester.pump();
    rebuilds.reset();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(rebuilds.count, 0, reason: '上一张滑入期间牌面不得逐帧重建');

    await tester.pumpAndSettle();
    await previous;
    expect(state.controller.index, 0);
    expect(find.text('第一条正文', findRichText: true), findsOneWidget);

    await _tearDownDeck(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('RRP-A04 笔记被编辑时牌面重建并显示新正文', (tester) async {
    final rebuilds = _CardBodyRebuilds();
    addTearDown(rebuilds.dispose);

    final state = await _pumpDeck(tester, notes);
    final before = _previewOf(tester, 'a');

    rebuilds.reset();
    state.editTop('编辑后的正文');
    await tester.pump();

    expect(find.text('编辑后的正文', findRichText: true), findsOneWidget);
    expect(
      rebuilds.count,
      greaterThan(0),
      reason: '输入笔记变化时牌面必须重建',
    );
    expect(
      rebuilds.count,
      lessThanOrEqualTo(3),
      reason: '一次输入变化最多重建可见的三层牌面',
    );
    expect(
      identical(before, _previewOf(tester, 'a')),
      isFalse,
      reason: '正文变了，牌面必须是新实例',
    );

    await _tearDownDeck(tester);
    expect(tester.takeException(), isNull);
  });
}
