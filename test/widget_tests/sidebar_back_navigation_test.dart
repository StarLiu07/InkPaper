import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/models/app_config_model.dart';
import 'package:inkpaper/models/note_media_filter.dart';
import 'package:inkpaper/models/sidebar_config.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/routes/sidebar_page.dart';
import 'package:inkpaper/widgets/sidebar.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 侧边栏里除了「全部笔记」，进去的都是二级页。
///
/// 早先统一用 `go()` 做平级切换，GoRouter 会把栈替换成只剩目标页 —— 于是
/// 系统返回键没有可退的路由，直接把 App 退到后台。用户从「周期回顾 / AI
/// 洞察」按返回，期望是回笔记列表。现在从首页出发用 `push()`，栈里始终留着
/// `/`；已经在二级页之间横跳则用 `replace()`，免得越叠越深要按好几次返回。
///
/// 注意别用 `router.routerDelegate.currentConfiguration.uri` 做断言：`push()`
/// 是命令式的，不经过 RouteInformationProvider，那个 uri 会一直停在旧值，
/// 明明已经 push 成功（`canPop()` 为 true）却测出「没跳转」。这里改成看顶层
/// 页面自己的 key —— Navigator 会把被盖住的 route 置为 offstage，`find`
/// 默认跳过 offstage，所以只会命中当前这一页。
Widget _wrap(GoRouter router) => ChangeNotifierProvider(
      create: (_) => AppProvider(),
      child: MaterialApp.router(routerConfig: router),
    );

GoRouter _buildRouter(String initialLocation) => GoRouter(
      initialLocation: initialLocation,
      routes: [
        for (final path in const [
          '/',
          '/random-review',
          '/random-walk',
          '/periodic-review',
          '/ai-insight',
          '/settings',
        ])
          GoRoute(
            path: path,
            // isDrawer: false —— 测试里 Sidebar 是整页，不是抽屉，避开
            // 「先 pop 关抽屉」那一步，只验导航栈语义。
            builder: (context, state) => Sidebar(
              key: ValueKey('page:$path'),
              isDrawer: false,
            ),
          ),
      ],
    );

/// 当前可见（非 offstage）的是哪一页。
void _expectVisiblePage(String path) {
  expect(
    find.byKey(ValueKey('page:$path')),
    findsOneWidget,
    reason: '当前应该停在 $path',
  );
  for (final other in const [
    '/',
    '/random-review',
    '/random-walk',
    '/periodic-review',
    '/ai-insight',
    '/settings',
  ]) {
    if (other == path) {
      continue;
    }
    expect(
      find.byKey(ValueKey('page:$other')),
      findsNothing,
      reason: '$other 不应该还在前台',
    );
  }
}

/// 默认测试视口只有 800×600，侧栏下半截（设置）落在屏幕外，
/// `tap` 打不中也不会报错 —— 只会静默「点了没反应」。放大到手机比例。
void _useTallScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// 侧栏点击后等页面落位。抽屉场景由 `_DrawerHarness` 自己按帧观察。
Future<void> _tapMenu(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pumpAndSettle();
}

/// 某一行的 onTap：当前选中项 / 媒体筛选在收起途中走的就是它。
VoidCallback _rowOnTap(WidgetTester tester, String label) => tester
    .widget<InkWell>(
      find.ancestor(of: find.text(label), matching: find.byType(InkWell)).first,
    )
    .onTap!;

const List<String> _featurePaths = [
  '/',
  '/random-review',
  '/random-walk',
  '/periodic-review',
  '/ai-insight',
  '/settings',
];

/// 真实 `Scaffold.drawer` + GoRouter 的观测台。
///
/// 之前的「丝滑导航」是固定 120ms 延迟后跳转：抽屉收起的 fling 要 246ms
/// 左右，于是目标页在抽屉还没收完时就挂在了暗幕下面，首帧直接被首页那套
/// 位移 / 缩放 / 透明度联动拖慢。这里按 16ms 逐帧记录「抽屉是否还在树里」
/// 与「目标页是否已经挂载」，把「以真正收起为准」变成可断言的事实。
class _DrawerHarness {
  _DrawerHarness({this.fadeEntries = false}) {
    for (final path in _featurePaths) {
      _scaffoldKeys[path] = GlobalKey<ScaffoldState>(
        debugLabel: 'scaffold:$path',
      );
      _pageKeys[path] = ValueKey<String>('page:$path');
    }
    router = GoRouter(
      initialLocation: '/',
      routes: [
        for (final path in _featurePaths)
          GoRoute(
            path: path,
            pageBuilder: (context, state) => fadeEntries
                ? SidebarFadePage(
                    key: state.pageKey,
                    child: _page(path),
                  )
                : MaterialPage<void>(
                    key: state.pageKey,
                    child: _page(path),
                  ),
          ),
      ],
    );
  }

  /// 目标页是否用真实的 [SidebarFadePage] 进入：只有要量「淡入何时结束」
  /// 时才需要，其余用例维持最朴素的 MaterialPage。
  final bool fadeEntries;

  AppProvider? _provider;
  AppProvider get provider => _provider!;

  final Map<String, GlobalKey<ScaffoldState>> _scaffoldKeys = {};
  final Map<String, ValueKey<String>> _pageKeys = {};
  late final GoRouter router;

  Widget _page(String path) => Scaffold(
        key: _scaffoldKeys[path],
        drawer: const Sidebar(),
        body: _PageMarker(
          path: path,
          key: _pageKeys[path],
        ),
      );

  Widget wrap() => ChangeNotifierProvider(
        // 抽屉只是导航容器：热力图统计卡在测试字体下会撑爆 320dp 内容宽，
        // 和本次要验的收起时序无关，按用户可关的开关关掉。
        create: (_) => _provider = AppProvider(
          initialConfig: AppConfig(
            sidebarConfig: SidebarConfig(showHeatmap: false),
          ),
        ),
        child: MaterialApp.router(routerConfig: router),
      );

  Key pageKey(String path) => _pageKeys[path]!;

  /// 目标页是否已经在树里（含被盖住的 offstage，能区分「还没挂载」）。
  bool pageMounted(String path) =>
      find.byKey(_pageKeys[path]!, skipOffstage: false).evaluate().isNotEmpty;

  bool get drawerInTree => find.byType(Sidebar).evaluate().isNotEmpty;

  Future<void> openDrawer(WidgetTester tester) async {
    final scaffold = tester.state<ScaffoldState>(
      find.byKey(_scaffoldKeys['/']!, skipOffstage: false),
    );
    scaffold.openDrawer();
    await tester.pumpAndSettle();
  }

  /// 按 16ms 逐帧采样，直到「抽屉已卸载且目标页已挂载」或采样窗口用尽。
  Future<List<_FrameSample>> recordFrames(
    WidgetTester tester, {
    required String destination,
    int frames = 40,
  }) async {
    final samples = <_FrameSample>[];
    for (var frame = 1; frame <= frames; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      samples.add(
        _FrameSample(
          ms: frame * 16,
          drawer: drawerInTree,
          destination: pageMounted(destination),
        ),
      );
      if (!samples.last.drawer && samples.last.destination) {
        break;
      }
    }
    return samples;
  }
}

/// 一帧的观测结果：抽屉是否还在树里、目标页是否已经挂载。
class _FrameSample {
  const _FrameSample({
    required this.ms,
    required this.drawer,
    required this.destination,
  });

  final int ms;
  final bool drawer;
  final bool destination;
}

class _PageMarker extends StatefulWidget {
  const _PageMarker({required this.path, super.key});

  final String path;

  @override
  State<_PageMarker> createState() => _PageMarkerState();
}

class _PageMarkerState extends State<_PageMarker> {
  int counter = 0;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: GestureDetector(
        onTap: () => setState(() => counter += 1),
        child: Text('${widget.path}:$counter'),
      ),
    );
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('随机漫步是独立侧栏入口，系统返回回到首页', (tester) async {
    _useTallScreen(tester);
    final router = _buildRouter('/');
    await tester.pumpWidget(_wrap(router));
    await tester.pumpAndSettle();

    await _tapMenu(tester, '随机漫步');
    _expectVisiblePage('/random-walk');
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    _expectVisiblePage('/');
  });

  testWidgets('SBG-07 进「周期回顾」后按返回，回「全部笔记」而不是退出 App', (
    tester,
  ) async {
    _useTallScreen(tester);
    final router = _buildRouter('/');
    await tester.pumpWidget(_wrap(router));
    await tester.pumpAndSettle();

    await _tapMenu(tester, '周期回顾');
    _expectVisiblePage('/periodic-review');
    expect(
      router.canPop(),
      isTrue,
      reason: '栈里必须留着首页，否则返回键退出 App',
    );

    // 模拟 Android 返回键：false 就代表「系统该退到桌面了」
    final handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(handled, isTrue, reason: '返回事件要由 App 自己处理掉');
    _expectVisiblePage('/');

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('SBG-08 二级页之间横跳不叠栈，一次返回就回首页', (tester) async {
    _useTallScreen(tester);
    final router = _buildRouter('/');
    await tester.pumpWidget(_wrap(router));
    await tester.pumpAndSettle();

    await _tapMenu(tester, '周期回顾');
    _expectVisiblePage('/periodic-review');

    await _tapMenu(tester, 'AI 洞察');
    _expectVisiblePage('/ai-insight');

    final handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(handled, isTrue);
    _expectVisiblePage('/');

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('SBG-09 从二级页点「全部笔记」，栈清成只剩首页', (tester) async {
    _useTallScreen(tester);
    final router = _buildRouter('/');
    await tester.pumpWidget(_wrap(router));
    await tester.pumpAndSettle();

    await _tapMenu(tester, '随机回顾');
    _expectVisiblePage('/random-review');

    await _tapMenu(tester, '全部笔记');
    _expectVisiblePage('/');
    expect(
      router.canPop(),
      isFalse,
      reason: '回首页要 go，不能把二级页留在栈底',
    );

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('SBG-10 非抽屉侧栏直接响应，不等任何延迟', (tester) async {
    _useTallScreen(tester);
    final router = _buildRouter('/');
    await tester.pumpWidget(_wrap(router));
    await tester.pumpAndSettle();

    await tester.tap(find.text('随机回顾'));
    // 没有抽屉可等：切页在点击当下就发出，GoRouter 自己的解析走一个
    // 微任务 + 下一帧，所以两帧内必须能查到目标页 —— 中途只要还挂着
    // 任何定时器（以前是 50ms）这里就只会停在首页。
    await tester.pump();
    await tester.pump();
    expect(
      find.byKey(const ValueKey('page:/random-review')),
      findsOneWidget,
      reason: '非抽屉侧栏不应该等任何延迟',
    );

    await tester.pumpAndSettle();
    _expectVisiblePage('/random-review');

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('SBG-11 抽屉真收起前不挂载目标页，收起后下一帧就挂载', (tester) async {
    _useTallScreen(tester);
    final harness = _DrawerHarness();
    await tester.pumpWidget(harness.wrap());
    await tester.pumpAndSettle();
    await harness.openDrawer(tester);

    expect(harness.pageMounted('/random-review'), isFalse);

    await tester.tap(find.text('随机回顾'));
    final frames = await harness.recordFrames(
      tester,
      destination: '/random-review',
    );

    final drawerGone = frames.indexWhere((frame) => !frame.drawer);
    final mounted = frames.indexWhere((frame) => frame.destination);
    expect(
      drawerGone,
      greaterThanOrEqualTo(0),
      reason: '抽屉必须在采样窗口内真正卸载',
    );
    for (final frame in frames.take(drawerGone)) {
      expect(
        frame.destination,
        isFalse,
        reason: '第 ${frame.ms}ms 抽屉还在动画里，目标页不能提前挂载',
      );
    }

    expect(mounted, greaterThanOrEqualTo(drawerGone));
    expect(
      mounted - drawerGone,
      lessThanOrEqualTo(1),
      reason: '抽屉卸载后紧接下一帧就该挂载，不能额外停顿',
    );

    debugPrint(
      '[SBG-11] 抽屉卸载@${frames[drawerGone].ms}ms '
      '目标页挂载@${frames[mounted].ms}ms',
    );

    await tester.pumpAndSettle();
    expect(harness.pageMounted('/random-review'), isTrue);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('SBG-12 抽屉收起途中的连点不叠加跳转', (tester) async {
    _useTallScreen(tester);
    final harness = _DrawerHarness();
    await tester.pumpWidget(harness.wrap());
    await tester.pumpAndSettle();
    await harness.openDrawer(tester);

    // 同一个连点序列：第二下还在第一下的同一帧里，抽屉位置还没动。
    await tester.tap(find.text('随机回顾'));
    await tester.tap(find.text('周期回顾'));

    // 收完整个抽屉 + 转场：期间若把第二下也发出去了，这里就会两页都在栈里。
    await tester.pumpAndSettle();

    expect(
      harness.pageMounted('/periodic-review'),
      isFalse,
      reason: '收起途中的第二下应该被丢掉，不能把两页都推进栈',
    );
    await tester.pumpAndSettle();
    expect(harness.pageMounted('/random-review'), isTrue);
    expect(harness.pageMounted('/periodic-review'), isFalse);
    expect(harness.router.canPop(), isTrue);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('SBG-13 收起被打断重开：旧意图作废，按新点执行', (tester) async {
    _useTallScreen(tester);
    final harness = _DrawerHarness();
    await tester.pumpWidget(harness.wrap());
    await tester.pumpAndSettle();
    await harness.openDrawer(tester);

    await tester.tap(find.text('随机回顾'));
    await tester.pump(const Duration(milliseconds: 48));
    expect(harness.drawerInTree, isTrue, reason: '48ms 时抽屉应该还在收起中');

    // 收起中途又把抽屉拉回来
    await harness.openDrawer(tester);
    await tester.pump(const Duration(milliseconds: 96));
    expect(
      harness.pageMounted('/random-review'),
      isFalse,
      reason: '被打断的旧意图不能补跳',
    );

    await tester.tap(find.text('周期回顾'));
    final frames = await harness.recordFrames(
      tester,
      destination: '/periodic-review',
    );
    final drawerGone = frames.indexWhere((frame) => !frame.drawer);
    expect(
      drawerGone,
      greaterThanOrEqualTo(0),
      reason: '重置后的收起也必须真的走完',
    );
    for (final frame in frames.take(drawerGone)) {
      expect(frame.destination, isFalse);
    }
    await tester.pumpAndSettle();

    expect(harness.pageMounted('/periodic-review'), isTrue);
    expect(harness.pageMounted('/random-review'), isFalse);

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('SBG-14 抽屉入口进二级页后返回，回首页且首页状态还在', (tester) async {
    _useTallScreen(tester);
    final harness = _DrawerHarness();
    await tester.pumpWidget(harness.wrap());
    await tester.pumpAndSettle();

    await tester.tap(find.text('/:0'));
    await tester.pump();
    expect(find.text('/:1'), findsOneWidget);

    await harness.openDrawer(tester);
    await tester.tap(find.text('随机回顾'));
    await tester.pumpAndSettle();
    expect(harness.pageMounted('/random-review'), isTrue);
    expect(harness.router.canPop(), isTrue);

    final handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(handled, isTrue, reason: '返回事件要由 App 自己处理掉');
    expect(find.text('/:1'), findsOneWidget, reason: '首页状态必须原样保留');
    expect(harness.router.canPop(), isFalse);

    // 返回之后侧栏还能照常用（旧的回调不能把后续点击堵死）
    await harness.openDrawer(tester);
    await tester.tap(find.text('周期回顾'));
    await tester.pumpAndSettle();
    expect(harness.pageMounted('/periodic-review'), isTrue);

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('SBG-15 tap 到淡入 AnimationStatus.completed 不超过 480ms', (
    tester,
  ) async {
    _useTallScreen(tester);
    final harness = _DrawerHarness(fadeEntries: true);
    await tester.pumpWidget(harness.wrap());
    await tester.pumpAndSettle();
    await harness.openDrawer(tester);

    await tester.tap(find.text('随机回顾'));

    // 点击本身不推进时钟：第一帧 `pump(16ms)` 既启动抽屉收起动画，也是
    // 计时起点，所以这里不再先 `pump()` 空转一帧（否则多算一帧）。
    var elapsed = 0;
    int? drawerGoneAt;
    int? mountedAt;
    int? completedAt;
    Animation<double>? fade;
    for (var frame = 1; frame <= 40 && completedAt == null; frame++) {
      elapsed = frame * 16;
      await tester.pump(const Duration(milliseconds: 16));

      if (drawerGoneAt == null && !harness.drawerInTree) {
        drawerGoneAt = elapsed;
      }
      if (fade == null && harness.pageMounted('/random-review')) {
        mountedAt = elapsed;
        final pageContext = tester.element(
          find.byKey(harness.pageKey('/random-review'), skipOffstage: false),
        );
        fade = ModalRoute.of(pageContext)!.animation!;
        fade.addStatusListener((status) {
          if (status == AnimationStatus.completed) {
            completedAt ??= elapsed;
          }
        });
      }
    }

    expect(drawerGoneAt, isNotNull, reason: '抽屉必须在采样窗口内真正卸载');
    expect(mountedAt, isNotNull, reason: '目标页必须在采样窗口内挂载');
    expect(completedAt, isNotNull, reason: '淡入必须在采样窗口内跑完');
    expect(
      mountedAt,
      greaterThanOrEqualTo(drawerGoneAt!),
      reason: '淡入不能和抽屉收起重叠',
    );
    expect(
      completedAt,
      lessThanOrEqualTo(480),
      reason: 'tap 到动画完成要短于旧版的 480ms',
    );

    debugPrint(
      '[SBG-15] 抽屉卸载@${drawerGoneAt}ms 进入@${mountedAt}ms '
      '淡入完成@${completedAt}ms',
    );

    await tester.pumpAndSettle();
    expect(fade!.status, AnimationStatus.completed);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('SBG-16 收起被打断后重开、不另选就关闭，仍停在原页', (tester) async {
    _useTallScreen(tester);
    final harness = _DrawerHarness();
    await tester.pumpWidget(harness.wrap());
    await tester.pumpAndSettle();
    await harness.openDrawer(tester);

    await tester.tap(find.text('随机回顾'));
    await tester.pump(const Duration(milliseconds: 48));
    expect(harness.drawerInTree, isTrue, reason: '48ms 时抽屉应该还在收起中');

    // 收起途中重新拉开，并等它稳定
    await harness.openDrawer(tester);
    await tester.pumpAndSettle();

    // 点遮罩关掉，没有另选任何入口：这一次不能把旧意图补跳出去
    await tester.tapAt(const Offset(900, 1200));
    await tester.pumpAndSettle();

    expect(
      harness.pageMounted('/random-review'),
      isFalse,
      reason: '被重新拉开取消掉的意图不能补跳',
    );
    expect(find.text('/:0'), findsOneWidget, reason: '必须停回原来的页面');
    expect(harness.router.canPop(), isFalse);

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('SBG-17 收起途中的当前项 / 媒体筛选点击不再 pop 原路由或切筛选', (
    tester,
  ) async {
    _useTallScreen(tester);
    final harness = _DrawerHarness();
    await tester.pumpWidget(harness.wrap());
    await tester.pumpAndSettle();
    await harness.openDrawer(tester);

    await tester.tap(find.byKey(const ValueKey('sidebarMediaFilterToggle')));
    await tester.pumpAndSettle();
    expect(find.text('有图片'), findsOneWidget);

    await tester.tap(find.text('随机回顾'));
    await tester.pump(const Duration(milliseconds: 48));
    expect(harness.drawerInTree, isTrue, reason: '48ms 时抽屉应该还在收起中');

    // 收起途中手指又落在抽屉里：真手指会被 DrawerController 的拖拽识别器
    // 接走（重新拉开），测不到「残留点击」这条路径，这里直接触发两行的
    // onTap，验的就是那一下的处理逻辑。
    _rowOnTap(tester, '全部笔记')();
    _rowOnTap(tester, '有图片')();
    await tester.pumpAndSettle();

    expect(
      harness.provider.mediaFilter,
      NoteMediaFilter.all,
      reason: '收起途中的筛选点击必须丢掉',
    );
    expect(harness.pageMounted('/random-review'), isTrue);
    expect(
      harness.pageMounted('/'),
      isTrue,
      reason: '首页路由不能被多 pop 一次弹掉',
    );

    await tester.pump(const Duration(seconds: 3));
  });
}
