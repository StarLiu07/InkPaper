// 新建笔记「上扬 · 落墨印点」三拍动效的回归门禁。
//
// 1. DropInRow 只在需要时挂过渡层，常规入场从 0.96 缩放落位，减弱动态只淡入；
// 2. NoteCard 的新建 / 编辑微光互不串味，播完必须回到干净态；
// 3. 首页保存成功走上扬递出、按 id 落在置顶笔记下方，取消只淡出。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/config/app_config.dart' as app_config;
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/home_screen.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/drop_in_row.dart';
import 'package:inkpaper/widgets/note_card.dart';
import 'package:inkpaper/widgets/note_editor.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Key _childKey = Key('drop_in_child');
const Key _composerExitMotion = Key('note_composer_exit_motion');
const Key _composerExitScale = Key('note_composer_exit_scale');

Widget _wrapDropIn({
  required bool animate,
  bool disableAnimations = false,
  VoidCallback? onEntered,
}) {
  return MaterialApp(
    theme: AppTheme.lightTheme(),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: disableAnimations,
        ),
        child: Scaffold(
          body: ListView(
            children: [
              DropInRow(
                animate: animate,
                onEntered: onEntered,
                child: const SizedBox(
                  key: _childKey,
                  height: 80,
                  child: Text('落纸'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Note _note(
  String id, {
  String content = '一条用来测试落墨印点的笔记',
  bool pinned = false,
}) {
  final date = DateTime(2026, 12, 14, 10);
  return Note(
    id: id,
    content: content,
    createdAt: date,
    updatedAt: date,
    isPinned: pinned,
  );
}

Widget _wrapCard(
  Note note, {
  NoteCardHighlightKind? highlightKind,
  int highlightToken = 0,
  bool disableAnimations = false,
}) {
  return ChangeNotifierProvider(
    create: (_) => AppProvider(),
    child: MaterialApp(
      theme: AppTheme.lightTheme(),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: disableAnimations,
          ),
          child: Scaffold(
            body: SingleChildScrollView(
              child: NoteCard(
                note: note,
                onEdit: () {},
                onDelete: () {},
                onPin: () {},
                highlightKind: highlightKind,
                highlightToken: highlightToken,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Finder _highlightOverlay(String noteId) =>
    find.byKey(ValueKey<String>('note_card_highlight_$noteId'));

Finder _inkDot(String noteId) =>
    find.byKey(ValueKey<String>('note_card_ink_dot_$noteId'));

/// 编辑器发送钮里那层箭头轻推（`Transform.translate` 包着箭头图标）。
Finder _sendArrowLift() => find.ancestor(
      of: find.byIcon(Icons.arrow_upward_rounded),
      matching: find.byType(Transform),
    );

double _translateY(Transform transform) => transform.transform.storage[13];

double _scaleX(Transform transform) => transform.transform.storage[0];

Widget _wrapEditor({
  required AppProvider provider,
  required Future<void> Function(String) onSave,
  bool disableAnimations = false,
}) {
  return ChangeNotifierProvider<AppProvider>.value(
    value: provider,
    child: MediaQuery(
      data: MediaQueryData(
        size: const Size(430, 900),
        disableAnimations: disableAnimations,
      ),
      child: MaterialApp(
        theme: AppTheme.lightTheme(),
        home: Scaffold(body: NoteEditor(onSave: onSave)),
      ),
    ),
  );
}

/// 首页其余部分都按「已初始化、有几条笔记」处理，只接管列表与落库。
class _MotionProvider extends AppProvider {
  _MotionProvider({List<Note> initial = const <Note>[]})
      : _items = List<Note>.of(initial) {
    _refreshVisible();
  }

  final List<Note> _items;
  List<Note> _visible = const <Note>[];
  int createCount = 0;
  int updateCount = 0;
  String? lastCreatedId;

  @override
  bool get isInitialized => true;

  @override
  List<Note> get notes => _visible;

  @override
  int get totalNotesCount => _items.length;

  /// 列表底部的"还有更多"转圈会一直调度帧，测试里让一页就到底。
  @override
  bool get hasMoreData => false;

  @override
  Future<void> refreshLoadedNotesWindow() async {}

  @override
  Future<void> loadMoreNotes() async {}

  @override
  Future<List<Note>> loadNotesOnThisDay({
    DateTime? today,
    bool forceRefresh = false,
  }) async =>
      const <Note>[];

  @override
  Future<Note> createNote(
    String content, {
    DateTime? createdAt,
    DateTime? updatedAt,
  }) async {
    createCount += 1;
    final now = DateTime.now();
    final note = Note(
      id: 'created-$createCount',
      content: content,
      createdAt: createdAt ?? now,
      updatedAt: updatedAt ?? now,
    );
    _items.insert(0, note);
    lastCreatedId = note.id;
    _refreshVisible();
    notifyListeners();
    return note;
  }

  @override
  Future<bool> updateNote(Note note, String newContent) async {
    final index = _items.indexWhere((item) => item.id == note.id);
    if (index < 0) {
      return false;
    }
    updateCount += 1;
    _items[index] = note.copyWith(
      content: newContent,
      updatedAt: DateTime.now(),
    );
    _refreshVisible();
    notifyListeners();
    return true;
  }

  void _refreshVisible() {
    _visible = List<Note>.unmodifiable(<Note>[
      ..._items.where((note) => note.isPinned),
      ..._items.where((note) => !note.isPinned),
    ]);
  }
}

Future<void> _pumpHome(
  WidgetTester tester,
  _MotionProvider provider, {
  bool disableAnimations = false,
}) async {
  const size = Size(430, 1600);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  debugResetShortcutPillsRevealed();

  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>.value(
      value: provider,
      child: MediaQuery(
        data: MediaQueryData(size: size, disableAnimations: disableAnimations),
        child: const MaterialApp(home: HomeScreen()),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _openComposer(WidgetTester tester) async {
  final scaffold = tester.widget<Scaffold>(
    find.byWidgetPredicate(
      (widget) => widget is Scaffold && widget.bottomNavigationBar != null,
    ),
  );
  final bar = find.byWidget(scaffold.bottomNavigationBar!);
  await tester.tap(
    find.descendant(of: bar, matching: find.byIcon(Icons.add_rounded)),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  expect(find.byType(NoteEditor), findsOneWidget);
}

Future<void> _tearDown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 10));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      app_config.AppConfig.prefKeyFirstLaunch: false,
    });
  });

  group('DropInRow 落纸入场', () {
    testWidgets('DROP-01 animate=false 直接透传子组件，不包过渡层', (tester) async {
      await tester.pumpWidget(_wrapDropIn(animate: false));

      final row = find.byType(DropInRow, skipOffstage: false);
      expect(row, findsOneWidget);
      expect(
        find.descendant(
          of: row,
          matching: find.byType(SizeTransition, skipOffstage: false),
          skipOffstage: false,
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: row,
          matching: find.byType(FadeTransition, skipOffstage: false),
          skipOffstage: false,
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: row,
          matching: find.byType(Transform, skipOffstage: false),
          skipOffstage: false,
        ),
        findsNothing,
      );
      expect(find.byKey(_childKey, skipOffstage: false), findsOneWidget);
    });

    testWidgets('DROP-02 animate=true 先推高度再落位，起始缩放不低于 0.95', (
      tester,
    ) async {
      var entered = 0;
      await tester.pumpWidget(
        _wrapDropIn(animate: true, onEntered: () => entered += 1),
      );

      final row = find.byType(DropInRow, skipOffstage: false);
      expect(
        find.descendant(
          of: row,
          matching: find.byType(SizeTransition, skipOffstage: false),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(entered, 0, reason: 'delay 结束前不该回调 onEntered');

      // 70ms delay 之后起播，抓一帧极早期的缩放。
      await tester.pump(const Duration(milliseconds: 70));
      await tester.pump(const Duration(milliseconds: 16));

      final transforms = tester
          .widgetList<Transform>(
            find.descendant(
              of: row,
              matching: find.byType(Transform, skipOffstage: false),
              skipOffstage: false,
            ),
          )
          .toList();
      expect(transforms, isNotEmpty);
      for (final transform in transforms) {
        expect(
          _scaleX(transform),
          greaterThanOrEqualTo(0.95),
          reason: '入场不能从 0 缩放，起始不得低于 0.95',
        );
      }
      expect(entered, 0);

      await tester.pump(const Duration(milliseconds: 400));
      expect(entered, 1, reason: '落位完成后应回调一次 onEntered');
      expect(find.byKey(_childKey), findsOneWidget);
    });

    testWidgets('DROP-03 减弱动态只淡入，不位移缩放、不在构建期抛错', (
      tester,
    ) async {
      var entered = 0;
      await tester.pumpWidget(
        _wrapDropIn(
          animate: true,
          disableAnimations: true,
          onEntered: () => entered += 1,
        ),
      );
      expect(tester.takeException(), isNull);

      final row = find.byType(DropInRow);
      final transforms = tester
          .widgetList<Transform>(
            find.descendant(of: row, matching: find.byType(Transform)),
          )
          .toList();
      expect(transforms, isNotEmpty);
      for (final transform in transforms) {
        expect(_translateY(transform), 0, reason: '减弱动态不做位移动画');
        expect(_scaleX(transform), 1, reason: '减弱动态不做缩放动画');
      }

      final sizeTransition = tester.widget<SizeTransition>(
        find.descendant(of: row, matching: find.byType(SizeTransition)),
      );
      expect(sizeTransition.sizeFactor.value, 1, reason: '减弱动态不撑高度');

      await tester.pump(const Duration(milliseconds: 200));
      expect(entered, 1);
    });

    testWidgets('DROP-04 animate 由 true 变回 false 不改子树结构', (tester) async {
      var animate = true;
      late StateSetter setHostState;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return ListView(
                  children: [
                    DropInRow(
                      animate: animate,
                      child: const SizedBox(key: _childKey, height: 80),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 80));
      expect(
        find.descendant(
          of: find.byType(DropInRow, skipOffstage: false),
          matching: find.byType(SizeTransition, skipOffstage: false),
          skipOffstage: false,
        ),
        findsOneWidget,
      );

      setHostState(() => animate = false);
      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(DropInRow, skipOffstage: false),
          matching: find.byType(SizeTransition, skipOffstage: false),
          skipOffstage: false,
        ),
        findsOneWidget,
        reason: '播过入场的行不能因为 animate 变 false 就拆掉过渡层',
      );
      expect(find.byKey(_childKey, skipOffstage: false), findsOneWidget);
    });
  });

  group('NoteCard 落墨印点', () {
    testWidgets('CARD-01 默认卡片没有额外高光覆盖', (tester) async {
      final note = _note('plain');
      await tester.pumpWidget(_wrapCard(note));

      expect(_highlightOverlay(note.id), findsNothing);
      expect(_inkDot(note.id), findsNothing);
    });

    testWidgets('CARD-02 created 渲染印点与高光，结束后恢复干净态', (tester) async {
      final note = _note('created');
      await tester.pumpWidget(
        _wrapCard(
          note,
          highlightKind: NoteCardHighlightKind.created,
          highlightToken: 1,
        ),
      );

      expect(_highlightOverlay(note.id), findsOneWidget);
      expect(_inkDot(note.id), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 700));
      expect(_highlightOverlay(note.id), findsNothing);
      expect(_inkDot(note.id), findsNothing);
    });

    testWidgets('CARD-03 edited 只亮描边，不渲染印点', (tester) async {
      final note = _note('edited');
      await tester.pumpWidget(
        _wrapCard(
          note,
          highlightKind: NoteCardHighlightKind.edited,
          highlightToken: 1,
        ),
      );

      expect(_highlightOverlay(note.id), findsOneWidget);
      expect(_inkDot(note.id), findsNothing);

      await tester.pump(const Duration(milliseconds: 600));
      expect(_highlightOverlay(note.id), findsNothing);
    });

    testWidgets('CARD-04 减弱动态时 created 不渲染印点涟漪', (tester) async {
      final note = _note('reduced');
      await tester.pumpWidget(
        _wrapCard(
          note,
          highlightKind: NoteCardHighlightKind.created,
          highlightToken: 1,
          disableAnimations: true,
        ),
      );

      expect(_highlightOverlay(note.id), findsOneWidget);
      expect(_inkDot(note.id), findsNothing);

      await tester.pump(const Duration(milliseconds: 700));
      expect(_highlightOverlay(note.id), findsNothing);
      expect(_inkDot(note.id), findsNothing);
    });

    testWidgets('CARD-05 同一张卡片再次触发 created 会重新播一遍', (tester) async {
      final note = _note('retrigger');
      var token = 0;
      NoteCardHighlightKind? kind;
      late StateSetter setHostState;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return SingleChildScrollView(
                  child: NoteCard(
                    note: note,
                    onEdit: () {},
                    onDelete: () {},
                    onPin: () {},
                    highlightKind: kind,
                    highlightToken: token,
                  ),
                );
              },
            ),
          ),
        ),
      );
      expect(_highlightOverlay(note.id), findsNothing);

      setHostState(() {
        kind = NoteCardHighlightKind.created;
        token = 1;
      });
      await tester.pump();
      expect(_inkDot(note.id), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 700));
      expect(_inkDot(note.id), findsNothing);

      setHostState(() => token = 2);
      await tester.pump();
      expect(_inkDot(note.id), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 700));
      expect(_inkDot(note.id), findsNothing);
    });
  });

  group('NoteEditor 发送箭头', () {
    // 保存挂起不返回：把「正在保存」这一段稳定停在箭头轻推上。
    Future<void> pumpSaving(
      WidgetTester tester, {
      required Completer<void> save,
      required bool disableAnimations,
    }) async {
      final provider = _MotionProvider();
      addTearDown(provider.dispose);
      await tester.pumpWidget(
        _wrapEditor(
          provider: provider,
          onSave: (_) => save.future,
          disableAnimations: disableAnimations,
        ),
      );
      await tester.pump();
      await tester.enterText(
        find.byType(TextField).first,
        '一条用来测试发送箭头的笔记',
      );
      await tester.pump();

      await tester.tap(find.byKey(const Key('note_editor_send_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
    }

    testWidgets('SEND-01 保存触发时箭头向上轻推', (tester) async {
      final save = Completer<void>();
      await pumpSaving(tester, save: save, disableAnimations: false);

      final lifts = tester.widgetList<Transform>(_sendArrowLift()).toList();
      expect(lifts, isNotEmpty, reason: '保存过程中箭头应仍然在场');
      expect(
        _translateY(lifts.first),
        lessThan(0),
        reason: '保存那一拍箭头要先向上递出',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('SEND-02 减弱动态时箭头不位移，直接切保存转圈', (tester) async {
      final save = Completer<void>();
      await pumpSaving(tester, save: save, disableAnimations: true);

      final sendButton = find.byKey(const Key('note_editor_send_button'));
      expect(
        find.descendant(
          of: sendButton,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
        reason: '不播推箭头就直接进保存态',
      );
      for (final lift in tester.widgetList<Transform>(
        find.descendant(of: sendButton, matching: find.byType(Transform)),
      )) {
        expect(_translateY(lift), 0, reason: '减弱动态不做箭头位移');
      }

      await tester.pump(const Duration(milliseconds: 200));
      for (final lift in tester.widgetList<Transform>(
        find.descendant(of: sendButton, matching: find.byType(Transform)),
      )) {
        expect(_translateY(lift), 0, reason: '减弱动态全程不位移');
      }

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
    });
  });

  group('首页新建 / 取消 / 编辑集成', () {
    testWidgets('HOME-01 保存成功向上递出，新卡片按 id 落在置顶笔记下方', (
      tester,
    ) async {
      final provider = _MotionProvider(
        initial: <Note>[
          _note('normal', content: '普通笔记'),
          _note('pinned', content: '置顶笔记', pinned: true),
        ],
      );
      addTearDown(provider.dispose);
      await _pumpHome(tester, provider);
      await _openComposer(tester);

      await tester.enterText(find.byType(TextField).first, '刚写下的新笔记');
      await tester.pump();
      await tester.tap(find.byKey(const Key('note_editor_send_button')));
      await tester.pump();

      // 退场进行中：编辑器向上递出并轻微缩小。
      await tester.pump(const Duration(milliseconds: 80));
      final exitMotion = tester.widget<Transform>(
        find.byKey(_composerExitMotion),
      );
      final exitScale =
          tester.widget<Transform>(find.byKey(_composerExitScale));
      expect(
        _translateY(exitMotion),
        lessThan(0),
        reason: '保存成功必须向上递出，而不是原地淡出',
      );
      expect(
        _scaleX(exitScale),
        lessThan(1),
        reason: '退场时卡片应轻微缩小到 0.96 方向',
      );

      // 退场 220ms 后路由移除；此时新行刚落纸，创建态还没被兜底清掉。
      await tester.pump(const Duration(milliseconds: 240));
      await tester.pump();
      expect(provider.createCount, 1);

      final createdId = provider.lastCreatedId!;
      final createdCard = find.byKey(ValueKey<String>('card_$createdId'));
      final pinnedCard = find.byKey(const ValueKey<String>('card_pinned'));
      expect(createdCard, findsOneWidget);
      expect(pinnedCard, findsOneWidget);

      final createdDrop = tester.widget<DropInRow>(
        find.ancestor(of: createdCard, matching: find.byType(DropInRow)).first,
      );
      final pinnedDrop = tester.widget<DropInRow>(
        find.ancestor(of: pinnedCard, matching: find.byType(DropInRow)).first,
      );
      expect(createdDrop.animate, isTrue, reason: '新笔记应播放落纸入场');
      expect(pinnedDrop.animate, isFalse, reason: '置顶旧笔记不能跟着入场');

      expect(
        tester.getTopLeft(createdCard).dy,
        greaterThan(tester.getTopLeft(pinnedCard).dy),
        reason: '新笔记应落在置顶区下方，不能硬编码 index == 0',
      );

      await _tearDown(tester);
    });

    testWidgets('HOME-02 取消关闭只淡出，不递出也不落纸', (tester) async {
      final provider = _MotionProvider(
        initial: <Note>[_note('existing', content: '已有笔记')],
      );
      addTearDown(provider.dispose);
      await _pumpHome(tester, provider);
      await _openComposer(tester);

      final editor = find.byType(NoteEditor);
      await tester.tap(
        find.descendant(of: editor, matching: find.byIcon(Icons.close)).first,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      final exitMotion = tester.widget<Transform>(
        find.byKey(_composerExitMotion),
      );
      final exitScale =
          tester.widget<Transform>(find.byKey(_composerExitScale));
      expect(_translateY(exitMotion), 0, reason: '取消关闭不能向上递出');
      expect(_scaleX(exitScale), 1, reason: '取消关闭不能缩小');

      await tester.pumpAndSettle();
      expect(provider.createCount, 0);
      expect(find.byType(NoteEditor), findsNothing);

      await _tearDown(tester);
    });

    testWidgets('HOME-03 编辑保存给对应卡片一次轻量微光', (tester) async {
      final provider = _MotionProvider(
        initial: <Note>[_note('editable', content: '编辑前的正文')],
      );
      addTearDown(provider.dispose);
      await _pumpHome(tester, provider);

      final card = find.byKey(const ValueKey<String>('card_editable'));
      expect(card, findsOneWidget);

      await tester.tap(card);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(find.text('完成'), findsOneWidget, reason: '双击卡片应进入全屏编辑');

      await tester.enterText(find.byType(TextField).first, '编辑后的正文');
      await tester.pump();
      await tester.tap(find.text('完成'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      expect(provider.updateCount, 1);
      expect(
        _highlightOverlay('editable'),
        findsOneWidget,
        reason: '编辑保存成功应对应卡片亮一次微光',
      );
      expect(
        _inkDot('editable'),
        findsNothing,
        reason: '编辑态不播印点',
      );

      await tester.pumpAndSettle();
      expect(_highlightOverlay('editable'), findsNothing);

      await _tearDown(tester);
    });

    testWidgets('HOME-04 连续快写打断：只保留最后一次落纸且无残留状态', (
      tester,
    ) async {
      final provider = _MotionProvider(
        initial: <Note>[_note('base', content: '底稿')],
      );
      addTearDown(provider.dispose);
      await _pumpHome(tester, provider);

      Future<void> write(String text) async {
        await _openComposer(tester);
        await tester.enterText(find.byType(TextField).first, text);
        await tester.pump();
        await tester.tap(find.byKey(const Key('note_editor_send_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        await tester.pumpAndSettle();
      }

      await write('第一条快写');
      final firstId = provider.lastCreatedId!;
      await write('第二条快写');
      final secondId = provider.lastCreatedId!;
      expect(firstId, isNot(secondId));

      final firstDrop = tester.widget<DropInRow>(
        find
            .ancestor(
              of: find.byKey(ValueKey<String>('card_$firstId')),
              matching: find.byType(DropInRow),
            )
            .first,
      );
      final secondDrop = tester.widget<DropInRow>(
        find
            .ancestor(
              of: find.byKey(ValueKey<String>('card_$secondId')),
              matching: find.byType(DropInRow),
            )
            .first,
      );
      expect(firstDrop.animate, isFalse, reason: '新的创建要覆盖旧的创建态');
      expect(secondDrop.animate, isTrue);

      // 兜底超时 + 入场播完后，所有落纸状态都必须收干净。
      await tester.pump(const Duration(milliseconds: 1000));
      for (final drop in tester.widgetList<DropInRow>(
        find.byType(DropInRow),
      )) {
        expect(drop.animate, isFalse);
      }
      expect(_highlightOverlay(firstId), findsNothing);
      expect(_highlightOverlay(secondId), findsNothing);

      await _tearDown(tester);
    });

    testWidgets('HOME-05 减弱动态时保存退场不向上推、不缩小', (tester) async {
      final provider = _MotionProvider(
        initial: <Note>[_note('reduced', content: '底稿')],
      );
      addTearDown(provider.dispose);
      await _pumpHome(tester, provider, disableAnimations: true);
      await _openComposer(tester);

      await tester.enterText(find.byType(TextField).first, '减弱动态的新笔记');
      await tester.pump();
      await tester.tap(find.byKey(const Key('note_editor_send_button')));
      await tester.pump();

      // 退场动画仍在跑，但减弱动态下位移与缩放必须恒为恒等值。
      for (var frame = 0; frame < 3; frame += 1) {
        await tester.pump(const Duration(milliseconds: 60));
        final exitMotion = tester.widget<Transform>(
          find.byKey(_composerExitMotion),
        );
        final exitScale = tester.widget<Transform>(
          find.byKey(_composerExitScale),
        );
        expect(_translateY(exitMotion), 0, reason: '减弱动态保存退出不能向上推');
        expect(_scaleX(exitScale), 1, reason: '减弱动态保存退出不能缩放');
      }

      await tester.pumpAndSettle();
      expect(provider.createCount, 1);
      expect(find.byType(NoteEditor), findsNothing);

      await _tearDown(tester);
    });
  });
}
