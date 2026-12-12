// ROUTE-MOTION-001：共享路由转场的动画生命周期回归。
// 普通路由的主 CurvedAnimation 必须由持有方创建一次并释放，抽屉转场
// 在同一帧只能挂载一份带 GlobalKey 的路由子树。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/routes/app_router.dart';
import 'package:inkpaper/routes/sidebar_page.dart';

/// 可计数、可手动驱动的假动画，用来区分转场 widget 自己的监听与
/// CurvedAnimation 在父动画上注册的状态监听。
class _RecordingAnimation extends Animation<double> {
  _RecordingAnimation(this._value);

  double _value;
  AnimationStatus _status = AnimationStatus.dismissed;
  final List<VoidCallback> _valueListeners = <VoidCallback>[];
  final List<AnimationStatusListener> _statusListeners =
      <AnimationStatusListener>[];
  int valueListenerCount = 0;
  int statusListenerCount = 0;

  @override
  double get value => _value;

  @override
  AnimationStatus get status => _status;

  void updateValue(double value) {
    _value = value;
    for (final listener in List<VoidCallback>.of(_valueListeners)) {
      listener();
    }
  }

  void updateStatus(AnimationStatus status) {
    _status = status;
    for (final listener in List<AnimationStatusListener>.of(
      _statusListeners,
    )) {
      listener(status);
    }
  }

  @override
  void addListener(VoidCallback listener) {
    valueListenerCount += 1;
    _valueListeners.add(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    valueListenerCount -= 1;
    _valueListeners.remove(listener);
  }

  @override
  void addStatusListener(AnimationStatusListener listener) {
    statusListenerCount += 1;
    _statusListeners.add(listener);
  }

  @override
  void removeStatusListener(AnimationStatusListener listener) {
    statusListenerCount -= 1;
    _statusListeners.remove(listener);
  }
}

class _IdentifiedPage extends StatefulWidget {
  const _IdentifiedPage({required this.label, super.key});

  final String label;

  @override
  State<_IdentifiedPage> createState() => _IdentifiedPageState();
}

class _IdentifiedPageState extends State<_IdentifiedPage> {
  int counter = 0;

  void increment() {
    setState(() {
      counter += 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.label)),
      body: Center(
        child: Text('${widget.label}:$counter'),
      ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FloatingActionButton(
            heroTag: '${widget.label}-increment',
            tooltip: 'increment',
            onPressed: increment,
            child: const Icon(Icons.add),
          ),
          const SizedBox(height: 8),
          FloatingActionButton(
            heroTag: '${widget.label}-navigate',
            tooltip: 'navigate',
            onPressed: () {
              final router = GoRouter.of(context);
              if (widget.label == 'drawer') {
                unawaited(router.push<void>('/detail'));
              } else {
                router.pop();
              }
            },
            child: const Icon(Icons.navigate_next),
          ),
        ],
      ),
    );
  }
}

/// 记录自己所在路由的 secondaryAnimation：被下一层盖住时，它是否被驱动。
class _SecondaryAnimationProbe extends StatefulWidget {
  const _SecondaryAnimationProbe({required this.label, super.key});

  final String label;

  @override
  State<_SecondaryAnimationProbe> createState() =>
      _SecondaryAnimationProbeState();
}

class _SecondaryAnimationProbeState extends State<_SecondaryAnimationProbe> {
  final List<double> samples = <double>[];
  Animation<double>? _secondary;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final secondary = ModalRoute.of(context)!.secondaryAnimation!;
    if (identical(secondary, _secondary)) {
      return;
    }
    _secondary?.removeListener(_record);
    _secondary = secondary;
    secondary.addListener(_record);
    samples
      ..clear()
      ..add(secondary.value);
  }

  void _record() {
    if (mounted) {
      samples.add(_secondary!.value);
    }
  }

  @override
  void dispose() {
    _secondary?.removeListener(_record);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.label)),
      body: Center(child: Text('${widget.label}-probe')),
    );
  }
}

GoRouterState _stateFor(GoRouter router, String location) {
  final match = router.configuration.findMatch(location);
  return GoRouterState(
    router.configuration,
    uri: match.uri,
    matchedLocation: match.uri.path,
    fullPath: match.fullPath,
    pathParameters: match.pathParameters,
    pageKey: ValueKey<String>('route-motion-$location'),
  );
}

void main() {
  testWidgets('ROUTE-MOTION-01 普通转场每帧只保留一个主 CurvedAnimation', (
    tester,
  ) async {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (context, state) => const SizedBox()),
      ],
    );
    addTearDown(router.dispose);

    late BuildContext pageContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            pageContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    final page = buildSlideTransition(
      context: pageContext,
      state: _stateFor(router, '/'),
      child: const Text('content'),
    ) as CustomTransitionPage<void>;
    final transitionsBuilder = page.transitionsBuilder;

    final primary = _RecordingAnimation(0);
    final secondary = _RecordingAnimation(0);
    var currentPrimary = primary;

    Future<void> pumpTransition() {
      return tester.pumpWidget(
        MaterialApp(
          home: AnimatedBuilder(
            animation: Listenable.merge([currentPrimary, secondary]),
            builder: (context, _) {
              return transitionsBuilder(
                context,
                currentPrimary,
                secondary,
                const Text('content'),
              );
            },
          ),
        ),
      );
    }

    expect(primary.statusListenerCount, 0);
    expect(secondary.statusListenerCount, 0);

    await pumpTransition();
    expect(
      primary.statusListenerCount,
      1,
      reason: '构建器子树只应注册一个来自主 CurvedAnimation 的状态监听',
    );
    expect(
      secondary.statusListenerCount,
      0,
      reason: '副动画只走 Tween/CurveTween，不应注册状态监听',
    );
    final baselineValueListeners = primary.valueListenerCount;

    primary.updateStatus(AnimationStatus.forward);
    for (var frame = 1; frame <= 30; frame++) {
      primary.updateValue(frame / 30);
      secondary.updateValue(frame / 60);
      await tester.pump();
    }

    expect(primary.statusListenerCount, 1);
    expect(secondary.statusListenerCount, 0);
    expect(
      primary.valueListenerCount,
      baselineValueListeners,
      reason: '逐帧重建不应累积主曲线上的值监听',
    );

    final replacement = _RecordingAnimation(primary.value);
    currentPrimary = replacement;
    await pumpTransition();
    expect(
      primary.statusListenerCount,
      0,
      reason: '主动画对象被替换时旧 CurvedAnimation 应先释放',
    );
    expect(replacement.statusListenerCount, 1);
    expect(secondary.statusListenerCount, 0);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(replacement.statusListenerCount, 0);
    expect(replacement.valueListenerCount, 0);
    expect(secondary.statusListenerCount, 0);
    expect(secondary.valueListenerCount, 0);
  });

  testWidgets('ROUTE-MOTION-02 普通转场保持入场偏移、时长与回退时长', (
    tester,
  ) async {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (context, state) => const SizedBox()),
      ],
    );
    addTearDown(router.dispose);

    late BuildContext pageContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            pageContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    const subtreeKey = ValueKey<String>('slide-subtree');
    final primary = _RecordingAnimation(0);
    final secondary = _RecordingAnimation(0);
    late CustomTransitionPage<void> defaultPage;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            defaultPage = buildSlideTransition(
              context: context,
              state: _stateFor(router, '/'),
              child: const Text('content'),
            ) as CustomTransitionPage<void>;
            return KeyedSubtree(
              key: subtreeKey,
              child: defaultPage.transitionsBuilder(
                context,
                primary,
                secondary,
                const Text('content'),
              ),
            );
          },
        ),
      ),
    );

    expect(defaultPage.transitionDuration, const Duration(milliseconds: 350));
    expect(
      defaultPage.reverseTransitionDuration,
      const Duration(milliseconds: 300),
      reason: 'go_router 普通路由沿用默认 300 ms 回退时长',
    );

    final slideFinder = find.descendant(
      of: find.byKey(subtreeKey),
      matching: find.byType(SlideTransition),
    );
    final fadeFinder = find.descendant(
      of: find.byKey(subtreeKey),
      matching: find.byType(FadeTransition),
    );

    final slides = tester.widgetList<SlideTransition>(slideFinder).toList();
    expect(slides, hasLength(2));
    expect(slides.first.position.value, const Offset(0.25, 0));

    final fades = tester.widgetList<FadeTransition>(fadeFinder).toList();
    expect(fades, hasLength(2));
    expect(fades.first.opacity.value, 0, reason: '入场淡入从头开始');
    expect(fades.last.opacity.value, 1, reason: '旧页淡出从全亮开始');

    final shiftedPrimary = _RecordingAnimation(0);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            final shiftedPage = buildSlideTransition(
              context: pageContext,
              state: _stateFor(router, '/'),
              child: const Text('content'),
              begin: const Offset(-0.15, 0),
            ) as CustomTransitionPage<void>;
            return KeyedSubtree(
              key: subtreeKey,
              child: shiftedPage.transitionsBuilder(
                context,
                shiftedPrimary,
                secondary,
                const Text('content'),
              ),
            );
          },
        ),
      ),
    );
    expect(
      tester.widget<SlideTransition>(slideFinder.first).position.value,
      const Offset(-0.15, 0),
    );
  });

  testWidgets('ROUTE-MOTION-03 抽屉转场单子树且透明度按时长映射', (tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (context, state) => const SizedBox()),
      ],
    );
    addTearDown(router.dispose);

    late BuildContext pageContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            pageContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    const subtreeKey = ValueKey<String>('drawer-subtree');
    final primary = _RecordingAnimation(0.25);
    final secondary = _RecordingAnimation(0.5);
    final contentKey = GlobalKey();
    late CustomTransitionPage<void> page;

    Future<void> pumpTransition() {
      return tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              page = buildDrawerTransition(
                context: pageContext,
                state: _stateFor(router, '/'),
                child: const Text('content'),
              ) as CustomTransitionPage<void>;
              return KeyedSubtree(
                key: subtreeKey,
                child: page.transitionsBuilder(
                  context,
                  primary,
                  secondary,
                  _IdentifiedPage(key: contentKey, label: 'drawer'),
                ),
              );
            },
          ),
        ),
      );
    }

    await pumpTransition();
    expect(page.transitionDuration, const Duration(milliseconds: 400));
    expect(page.reverseTransitionDuration, const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expect(find.byKey(contentKey, skipOffstage: false), findsOneWidget);
    final fadeFinder = find.descendant(
      of: find.byKey(subtreeKey),
      matching: find.byType(FadeTransition),
    );
    var fades = tester.widgetList<FadeTransition>(fadeFinder).toList();
    expect(fades, hasLength(2));
    expect(fades.first.opacity.value, 0.25);
    expect(fades.last.opacity.value, 0.5);

    // 副动画开始运行时旧实现会走 Stack 分支，把同一子树挂两次。
    secondary.updateStatus(AnimationStatus.forward);
    secondary.updateValue(0.4);
    await pumpTransition();
    expect(tester.takeException(), isNull);
    expect(find.byKey(contentKey, skipOffstage: false), findsOneWidget);
    fades = tester.widgetList<FadeTransition>(fadeFinder).toList();
    expect(fades, hasLength(2));
    expect(fades.first.opacity.value, 0.25);
    expect(fades.last.opacity.value, closeTo(0.6, 0.0001));
  });

  testWidgets('ROUTE-MOTION-04 真实 push/pop 只挂载一份抽屉子树并保留状态', (
    tester,
  ) async {
    final drawerKey = GlobalKey();
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          pageBuilder: (context, state) => buildDrawerTransition(
            context: context,
            state: state,
            child: _IdentifiedPage(key: drawerKey, label: 'drawer'),
          ),
        ),
        GoRoute(
          path: '/detail',
          pageBuilder: (context, state) => buildSlideTransition(
            context: context,
            state: state,
            child: const _IdentifiedPage(label: 'detail'),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(find.byKey(drawerKey, skipOffstage: false), findsOneWidget);

    final drawerState = tester.state<_IdentifiedPageState>(
      find.byKey(drawerKey, skipOffstage: false),
    );
    drawerState.increment();
    await tester.pump();
    expect(drawerState.counter, 1);

    await tester.tap(find.byTooltip('increment').first);
    await tester.pump();
    expect(drawerState.counter, 2);

    // 普通路由前进 350 ms，逐帧检查推进中间帧不抛异常且子树唯一。
    await tester.tap(find.byTooltip('navigate').first);
    await tester.pump();
    for (var frame = 0; frame < 12; frame++) {
      await tester.pump(const Duration(milliseconds: 30));
      expect(tester.takeException(), isNull);
      expect(find.byKey(drawerKey, skipOffstage: false), findsOneWidget);
    }
    await tester.pumpAndSettle();
    expect(find.text('detail:0'), findsOneWidget);

    // 回退沿用 go_router 普通路由默认的 300 ms。
    await tester.tap(find.byTooltip('navigate').last);
    await tester.pump();
    for (var frame = 0; frame < 5; frame++) {
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.takeException(), isNull);
      expect(find.byKey(drawerKey, skipOffstage: false), findsOneWidget);
    }
    await tester.pumpAndSettle();

    final restoredState = tester.state<_IdentifiedPageState>(
      find.byKey(drawerKey, skipOffstage: false),
    );
    expect(identical(restoredState, drawerState), isTrue);
    expect(restoredState.counter, 2);
    expect(find.text('drawer:2'), findsOneWidget);
  });

  // ---- 侧栏主功能页入口：轻量单层淡入 -------------------------------------

  testWidgets('ROUTE-MOTION-05 侧栏主功能页入口是 128–140ms 单层淡入', (tester) async {
    final appRouter = AppRouter(AppProvider());
    final router = appRouter.router;
    addTearDown(router.dispose);

    late BuildContext pageContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            pageContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    for (final path in _sidebarFeaturePaths) {
      final goRoute = router.configuration.routes
          .whereType<GoRoute>()
          .firstWhere((route) => route.path == path);
      final pageBuilder = goRoute.pageBuilder;
      expect(pageBuilder, isNotNull, reason: '$path 必须用 pageBuilder');

      final page = pageBuilder!(
        pageContext,
        _stateFor(router, path),
      );
      final route = page.createRoute(pageContext) as TransitionRoute<void>;

      expect(
        route.transitionDuration.inMilliseconds,
        inInclusiveRange(128, 140),
        reason: '$path 的入场时长属于轻量档',
      );
      expect(
        route.reverseTransitionDuration.inMilliseconds,
        inInclusiveRange(128, 140),
        reason: '$path 的返回时长属于轻量档',
      );
      expect(
        route.canTransitionFrom(route),
        isFalse,
        reason: '$path 不能驱动上一页的 secondaryAnimation',
      );
    }
  });

  testWidgets('ROUTE-MOTION-06 系统减弱动画时入口转场时长归零', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
      tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );

    final appRouter = AppRouter(AppProvider());
    final router = appRouter.router;
    addTearDown(router.dispose);

    late BuildContext pageContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            pageContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(MediaQuery.disableAnimationsOf(pageContext), isTrue);

    for (final path in _sidebarFeaturePaths) {
      final goRoute = router.configuration.routes
          .whereType<GoRoute>()
          .firstWhere((route) => route.path == path);
      final route = goRoute.pageBuilder!(
        pageContext,
        _stateFor(router, path),
      )
          .createRoute(pageContext) as TransitionRoute<void>;

      expect(
        route.transitionDuration,
        Duration.zero,
        reason: '$path 在减弱动画下必须瞬切',
      );
    }
  });

  testWidgets('ROUTE-MOTION-07 入口淡入不驱动上一页 secondaryAnimation', (tester) async {
    final homeKey = GlobalKey();
    final featureKey = GlobalKey();
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          pageBuilder: (context, state) => buildSlideTransition(
            context: context,
            state: state,
            begin: const Offset(-0.15, 0),
            child: _SecondaryAnimationProbe(key: homeKey, label: 'home'),
          ),
        ),
        GoRoute(
          path: '/feature',
          pageBuilder: (context, state) => SidebarFadePage(
            key: state.pageKey,
            child: _IdentifiedPage(key: featureKey, label: 'feature'),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    final probe = tester.state<_SecondaryAnimationProbeState>(
      find.byKey(homeKey),
    );
    expect(probe.samples, everyElement(0.0));

    unawaited(router.push<void>('/feature'));
    await tester.pump();

    for (var frame = 0; frame < 20; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        probe.samples,
        everyElement(0.0),
        reason: '第 $frame 帧：首页的 secondaryAnimation 被驱动了',
      );
    }

    // 单层淡入：目标页上方只能有一层 FadeTransition（不是交叉溶解两层）。
    final fades = find.ancestor(
      of: find.byKey(featureKey),
      matching: find.byType(FadeTransition),
    );
    expect(fades, findsOneWidget);
    expect(
      tester.widget<FadeTransition>(fades).opacity.value,
      moreOrLessEquals(1, epsilon: 0.0001),
      reason: '128ms 后必须完全不透明',
    );

    await tester.pumpAndSettle();
    expect(find.text('feature:0'), findsOneWidget);
  });

  testWidgets('ROUTE-MOTION-08 减弱动画下入口页不挂淡入层', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
      tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );

    final featureKey = GlobalKey();
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const SizedBox.shrink(),
        ),
        GoRoute(
          path: '/feature',
          pageBuilder: (context, state) => SidebarFadePage(
            key: state.pageKey,
            child: _IdentifiedPage(key: featureKey, label: 'feature'),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    unawaited(router.push<void>('/feature'));
    await tester.pump();
    await tester.pump();

    expect(find.text('feature:0'), findsOneWidget);
    expect(
      find.ancestor(
        of: find.byKey(featureKey),
        matching: find.byType(FadeTransition),
      ),
      findsNothing,
      reason: '减弱动画时不应该有中间淡入层',
    );
  });

  testWidgets('ROUTE-MOTION-09 入口页被盖住再返回，状态原样保留', (tester) async {
    final featureKey = GlobalKey();
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const SizedBox.shrink(),
        ),
        GoRoute(
          path: '/feature',
          pageBuilder: (context, state) => SidebarFadePage(
            key: state.pageKey,
            child: _IdentifiedPage(key: featureKey, label: 'feature'),
          ),
        ),
        GoRoute(
          path: '/detail',
          pageBuilder: (context, state) => buildSlideTransition(
            context: context,
            state: state,
            child: const _IdentifiedPage(label: 'detail'),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    unawaited(router.push<void>('/feature'));
    await tester.pumpAndSettle();

    final featureState = tester.state<_IdentifiedPageState>(
      find.byKey(featureKey),
    );
    featureState.increment();
    await tester.pump();
    expect(find.text('feature:1'), findsOneWidget);

    unawaited(router.push<void>('/detail'));
    await tester.pumpAndSettle();
    expect(find.text('detail:0'), findsOneWidget);

    router.pop();
    await tester.pumpAndSettle();

    final restored = tester.state<_IdentifiedPageState>(
      find.byKey(featureKey),
    );
    expect(identical(restored, featureState), isTrue);
    expect(restored.counter, 1);
    expect(find.text('feature:1'), findsOneWidget);
  });

  testWidgets('ROUTE-MOTION-10 同 key 更新后入口 route 用最新的 child', (tester) async {
    var label = 'one';
    final router = GoRouter(
      initialLocation: '/feature',
      routes: [
        GoRoute(
          path: '/feature',
          // 每次 GoRouter 重整 pages 都会拿到新的 child，但 pageKey 不变：
          // 路由必须每次从 settings 里取，否则屏幕上还挂着上一帧的旧页。
          pageBuilder: (context, state) => SidebarFadePage(
            key: state.pageKey,
            child: _IdentifiedPage(label: label),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(find.text('one:0'), findsOneWidget);

    label = 'two';
    router.refresh();
    await tester.pumpAndSettle();

    expect(find.text('two:0'), findsOneWidget);
    expect(find.text('one:0'), findsNothing);
  });
}

/// 侧栏主功能入口：这些页面靠“抽屉收起 + 淡入”进入，不能再叠加首页那套
/// 位移 / 缩放 / 透明度联动。
const List<String> _sidebarFeaturePaths = <String>[
  '/random-review',
  '/random-walk',
  '/periodic-review',
  '/ai-insight',
  '/principles-decisions',
  '/tags',
  '/settings',
];
