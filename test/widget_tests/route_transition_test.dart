// ROUTE-MOTION-001：共享路由转场的动画生命周期回归。
// 普通路由的主 CurvedAnimation 必须由持有方创建一次并释放，抽屉转场
// 在同一帧只能挂载一份带 GlobalKey 的路由子树。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/routes/app_router.dart';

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
                router.push<void>('/detail');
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
}
