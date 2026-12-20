// 首页底部输入条与下拉快捷胶囊的玻璃交互回归。
//
// 输入条的 `+` 与「记点什么…」本来是两颗相邻 InkWell，中间那颗没有圆角、
// 走 M3 默认 InkSparkle，叠在 LiquidGlass 的片元上就会在按下的瞬间留下一块
// 从 `+` 右缘硬切的深灰矩形；快捷胶囊挂在 ListView 第 0 项，随下拉位移成长，
// 属于滚动流内容，改用 PaperPill 后不能再出现任何 LiquidGlassLayer 系组件。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/config/app_config.dart' as app_config;
import 'package:inkpaper/models/app_config_model.dart' show AppConfig;
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/home_screen.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/note_editor.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Note _note(String id, String content) {
  final date = DateTime(2026, 11, 1, 10);
  return Note(id: id, content: content, createdAt: date, updatedAt: date);
}

/// 讯飞三件套填全时语音入口才出现（`AppConfig.speechInputEnabled`）。
AppConfig _speechConfig() => AppConfig(
      iflytekSpeechEnabled: true,
      iflytekAppId: 'test-app-id',
      iflytekApiKey: 'test-api-key',
      iflytekApiSecret: 'test-api-secret',
    );

/// 首页其余部分都按「已初始化、有几条笔记」处理，只关心组件树形状。
class _ComposerProvider extends AppProvider {
  _ComposerProvider({super.initialConfig})
      : super(initialFeed: <Note>[_note('n1', '一条笔记')]);

  @override
  bool get isInitialized => true;

  @override
  Future<void> refreshLoadedNotesWindow() async {}

  @override
  Future<void> loadMoreNotes() async {}

  @override
  Future<List<Note>> loadNotesOnThisDay({
    DateTime? today,
    bool forceRefresh = false,
  }) async =>
      <Note>[];
}

Future<void> _pumpHome(
  WidgetTester tester, {
  AppConfig? initialConfig,
  Size size = const Size(430, 1600),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  debugResetShortcutPillsRevealed();

  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>(
      create: (_) => _ComposerProvider(initialConfig: initialConfig),
      child: MediaQuery(
        data: MediaQueryData(size: size),
        child: const MaterialApp(home: HomeScreen()),
      ),
    ),
  );
  // 首页有常驻动画（欢迎卡淡入、玻璃层），`pumpAndSettle` 等不到静止，
  // 这里固定推几帧把首屏铺开。
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// 底部输入条本体：挂在 [Scaffold.bottomNavigationBar] 上，不随列表滚动。
Finder _composerBar(WidgetTester tester) {
  final scaffold = tester.widget<Scaffold>(
    find.byWidgetPredicate(
      (widget) => widget is Scaffold && widget.bottomNavigationBar != null,
    ),
  );
  return find.byWidget(scaffold.bottomNavigationBar!);
}

/// 首页有个 10 秒后刷新通知的定时器，测试结束前要先把它推过去，
/// 否则框架会报「A Timer is still pending」。
Future<void> _tearDown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 10));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      app_config.AppConfig.prefKeyFirstLaunch: false,
    });
  });

  testWidgets('COMPOSER-01 语音关闭时 + 与占位文案共用一颗 InkWell', (tester) async {
    await _pumpHome(tester);
    final bar = _composerBar(tester);
    final inBar = find.descendant(of: bar, matching: find.byType(InkWell));

    // 拆成两颗时中间那条无圆角热区就是黑框的来源，这里锁死只有一颗。
    expect(inBar, findsOneWidget);
    expect(
      find.descendant(of: bar, matching: find.byIcon(Icons.add_rounded)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: bar, matching: find.textContaining('记点什么')),
      findsOneWidget,
    );

    // `+` 与文案必须是同一颗 InkWell 的子节点，两者之间没有第二条热区分界。
    final ink = tester.widget<InkWell>(inBar);
    expect(
      find.descendant(
        of: find.byWidget(ink),
        matching: find.byIcon(Icons.add_rounded),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byWidget(ink),
        matching: find.textContaining('记点什么'),
      ),
      findsOneWidget,
    );

    await _tearDown(tester);
  });

  testWidgets('COMPOSER-02 语音开启时输入条是 + 文案 + 麦克风两颗热区', (tester) async {
    await _pumpHome(tester, initialConfig: _speechConfig());
    final bar = _composerBar(tester);
    final inBar = find.descendant(of: bar, matching: find.byType(InkWell));

    expect(inBar, findsNWidgets(2));
    expect(
      find.descendant(of: bar, matching: find.byIcon(Icons.mic_none_rounded)),
      findsOneWidget,
    );

    await _tearDown(tester);
  });

  testWidgets('COMPOSER-03 输入条内 InkWell 全部压制 Material 默认反馈', (tester) async {
    await _pumpHome(tester, initialConfig: _speechConfig());
    final bar = _composerBar(tester);
    final inks = find.descendant(of: bar, matching: find.byType(InkWell));

    expect(inks, findsNWidgets(2));
    for (final element in inks.evaluate()) {
      final ink = element.widget as InkWell;
      expect(ink.canRequestFocus, isFalse, reason: '玻璃上不该出现键盘焦点框');
      expect(ink.focusColor, Colors.transparent, reason: '焦点底色会叠在玻璃上');
      expect(ink.hoverColor, Colors.transparent, reason: '悬停底色会叠在玻璃上');
      expect(
        ink.splashFactory,
        same(NoSplash.splashFactory),
        reason: 'InkSparkle 的片元会和玻璃片元打架',
      );
      expect(ink.splashColor, Colors.transparent, reason: '水波会溢出圆角');
      expect(ink.borderRadius, isNotNull, reason: '玻璃内热区必须带同形圆角');
      expect(ink.highlightColor, isNotNull);
      expect(
        ink.highlightColor!.a,
        lessThanOrEqualTo(0.10),
        reason: '按下高光不能叠出深灰块',
      );
    }

    final glass = tester.widget<LiquidGlass>(
      find.descendant(of: bar, matching: find.byType(LiquidGlass)).first,
    );
    expect(
      glass.clipBehavior,
      Clip.antiAlias,
      reason: '不裁圆角的话 ink 会在玻璃边缘画成直角灰块',
    );
    final shape = glass.shape;
    expect(shape, isA<LiquidRoundedSuperellipse>());
    expect(
      (shape as LiquidRoundedSuperellipse).borderRadius,
      AppRadius.sheet,
      reason: '输入条圆角统一走 AppRadius.sheet',
    );

    await _tearDown(tester);
  });

  testWidgets('COMPOSER-04 点 + 区域能进编辑器', (tester) async {
    await _pumpHome(tester);
    final bar = _composerBar(tester);

    await tester.tap(
      find.descendant(of: bar, matching: find.byIcon(Icons.add_rounded)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(NoteEditor), findsOneWidget);

    await _tearDown(tester);
  });

  testWidgets('COMPOSER-05 点文案区域能进编辑器', (tester) async {
    await _pumpHome(tester);
    final bar = _composerBar(tester);

    await tester.tap(
      find.descendant(of: bar, matching: find.textContaining('记点什么')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(NoteEditor), findsOneWidget);

    await _tearDown(tester);
  });

  testWidgets('PILL-01 下拉快捷入口用 PaperPill，子树内没有真玻璃', (tester) async {
    await _pumpHome(tester);
    await tester.drag(find.byType(ListView).first, const Offset(0, 100));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    for (final label in <String>['AI 洞察', '随机漫步', '随机回顾']) {
      final pill = find.ancestor(
        of: find.text(label),
        matching: find.byType(PaperPill),
      );
      expect(pill, findsOneWidget, reason: '$label 应该由 PaperPill 承载');
      expect(
        find.descendant(of: pill, matching: find.byType(LiquidGlass)),
        findsNothing,
        reason: '$label 会随列表滚走，不能引用 LiquidGlass',
      );
      expect(
        find.descendant(of: pill, matching: find.byType(LiquidGlassLayer)),
        findsNothing,
        reason: '$label 会随列表滚走，不能引用 LiquidGlassLayer',
      );
    }

    await _tearDown(tester);
  });
}
