// ============================================================
// 详情 / 编辑器 / 周期回顾 / 图库的轻按与锚点动画
//
// 这一档锁三件事：
// 1. `PressScale` 只旁听指针、绝不抢手势：按下缩到 pressedScale，松手 / 取消
//    复原，子组件的 onTap 照常触发；关闭动画（系统「移除动画」）时保持 1.0。
// 2. 编辑器底部子条不能「凭空出现 / 凭空消失」：展开 / 收起都要经过
//    `AnimatedSize` 的高度过渡，且重复点同一个键仍能稳稳收起。
// 3. 周期回顾的标签胶囊与图库瓦片都套上了 `PressScale`，并且滚动容器里
//    依旧不许出现液态玻璃（`LESSONS.md`：玻璃底面会在滚动后漂到组原点）。
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/app_config_model.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/image_gallery_screen.dart';
import 'package:inkpaper/screens/periodic_review_screen.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/note_editor.dart';
import 'package:inkpaper/widgets/press_scale.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const Key _formatButtonKey = Key('note_editor_format_button');

/// 子条高度 = 顶部 8 的外边距 + 46 的内容行 + 发丝描边；只做量级校验，
/// 具体值交给视觉层，避免描边宽度一变就报假差异。
const double _drawerMinHeight = 40;

/// 编辑器测试统一用常见的直板机尺寸，窄屏另见 note_editor_toolbar_test。
const Size _phoneViewport = Size(412, 915);

void _useViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// 正在渲染的真实缩放值（不是 `AnimatedScale` 上的目标值）。
double _renderedScale(WidgetTester tester) {
  final transition = tester.widget<ScaleTransition>(
    find.descendant(
      of: find.byType(AnimatedScale),
      matching: find.byType(ScaleTransition),
    ),
  );
  return transition.scale.value;
}

Widget _pressHarness({
  VoidCallback? onTap,
  bool enabled = true,
  bool disableAnimations = false,
}) =>
    MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: disableAnimations),
          child: Scaffold(
            body: Center(
              child: PressScale(
                pressedScale: 0.9,
                enabled: enabled,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onTap,
                  child: const SizedBox(
                    width: 80,
                    height: 80,
                    child: Center(child: Text('hit')),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

Widget _editorApp() => ChangeNotifierProvider(
      create: (_) => AppProvider(),
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) => NoteEditor(onSave: (_) {}),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

Future<void> _openEditor(WidgetTester tester) async {
  await tester.pumpWidget(_editorApp());
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  expect(find.byType(NoteEditor), findsOneWidget);
}

/// 周期回顾页的假数据源：不碰 SQLite，只提供页面要统计的笔记。
class _FakeAppProvider extends AppProvider {
  _FakeAppProvider({required this.snapshot});

  final List<Note> snapshot;

  @override
  AppConfig get appConfig => AppConfig();

  @override
  bool get isLoading => false;

  @override
  List<Note> get notes => snapshot;
}

List<Note> _todayNotes() {
  final now = DateTime.now();
  final day = DateTime(now.year, now.month, now.day, 10);
  return <Note>[
    Note(
      id: 'press-motion-1',
      content: '标签胶囊点下去要有一点手感。',
      tags: const <String>['界面', '测试'],
      createdAt: day,
      updatedAt: day,
    ),
    Note(
      id: 'press-motion-2',
      content: '图库缩略图也一样，按下去要收一下。',
      tags: const <String>['界面', '测试'],
      createdAt: day,
      updatedAt: day,
    ),
  ];
}

Future<void> _pumpPeriodicReview(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final provider = _FakeAppProvider(snapshot: _todayNotes());
  addTearDown(provider.dispose);

  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>.value(
      value: provider,
      child: MaterialApp(
        theme: AppTheme.lightTheme(),
        locale: const Locale('zh'),
        localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
          AppLocalizationsSimple.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const <Locale>[Locale('zh'), Locale('en')],
        home: const PeriodicReviewScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 内存库 + 同 isolate 的 FFI 工厂：widget 测试的假时钟里也能推进。
Future<Database> _openGalleryDb() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfiNoIsolate;
  return databaseFactory.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: DatabaseService.schemaVersion,
      singleInstance: false,
      onCreate: (db, version) async {
        await DatabaseService.createSchema(db);
      },
    ),
  );
}

Widget _galleryApp() => MaterialApp(
      theme: AppTheme.lightTheme(),
      locale: const Locale('zh'),
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppLocalizationsSimple.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const <Locale>[Locale('zh'), Locale('en')],
      home: const ImageGalleryScreen(),
    );

/// 图库瓦片要等后台 isolate 把窄列行整理完才出现。
Future<void> _waitForTiles(WidgetTester tester) async {
  for (var round = 0; round < 80; round++) {
    if (find.byType(GridView).evaluate().isNotEmpty) {
      break;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  group('PressScale 轻按微缩', () {
    testWidgets('PRS-01 按下缩到 pressedScale，松手恢复 1.0', (tester) async {
      await tester.pumpWidget(_pressHarness());

      expect(_renderedScale(tester), 1.0);

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(PressScale)),
      );
      await tester.pumpAndSettle();
      expect(
        _renderedScale(tester),
        moreOrLessEquals(0.9, epsilon: 0.001),
        reason: '按住时要缩到 pressedScale',
      );

      await gesture.up();
      await tester.pumpAndSettle();
      expect(_renderedScale(tester), 1.0, reason: '松手要弹回原尺寸');
    });

    testWidgets('PRS-02 指针被取消时同样复原', (tester) async {
      await tester.pumpWidget(_pressHarness());

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(PressScale)),
      );
      await tester.pumpAndSettle();
      expect(_renderedScale(tester), moreOrLessEquals(0.9, epsilon: 0.001));

      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(_renderedScale(tester), 1.0);
    });

    testWidgets('PRS-03 只旁听指针，不吞掉子组件的 onTap', (tester) async {
      var taps = 0;
      await tester.pumpWidget(_pressHarness(onTap: () => taps++));

      await tester.tap(find.text('hit'));
      await tester.pumpAndSettle();

      expect(taps, 1, reason: 'Listener 不能抢走子组件的点击');
      expect(_renderedScale(tester), 1.0);
    });

    testWidgets('PRS-04 系统关闭动画时保持 1.0，也不监听指针', (tester) async {
      await tester.pumpWidget(_pressHarness(disableAnimations: true));

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(PressScale)),
      );
      await tester.pumpAndSettle();
      expect(_renderedScale(tester), 1.0, reason: '关掉动画就不该再有缩放');

      await gesture.up();
      await tester.pumpAndSettle();
      expect(_renderedScale(tester), 1.0);
    });

    testWidgets('PRS-05 enabled == false 时不缩放', (tester) async {
      await tester.pumpWidget(_pressHarness(enabled: false));

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(PressScale)),
      );
      await tester.pumpAndSettle();
      expect(_renderedScale(tester), 1.0);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(_renderedScale(tester), 1.0);
    });
  });

  group('编辑器工具子条的锚点过渡', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    testWidgets('EDT-01 展开经过 AnimatedSize 高度过渡，重复点击仍能收起', (tester) async {
      _useViewport(tester, _phoneViewport);
      await _openEditor(tester);

      final drawerSize = find.descendant(
        of: find.byType(NoteEditor),
        matching: find.byType(AnimatedSize),
      );
      expect(drawerSize, findsOneWidget, reason: '子条必须走 AnimatedSize 过渡');
      expect(
        tester.getSize(drawerSize).height,
        0,
        reason: '收起时子条不占高度',
      );

      await tester.tap(find.byKey(_formatButtonKey));
      await tester.pump();
      await tester.pump(AppTheme.motionFast ~/ 2);
      final openingHeight = tester.getSize(drawerSize).height;
      expect(openingHeight, greaterThan(0), reason: '展开应当从底部托起');

      await tester.pumpAndSettle();
      final openHeight = tester.getSize(drawerSize).height;
      expect(openHeight, greaterThan(_drawerMinHeight));
      expect(
        openingHeight,
        lessThan(openHeight),
        reason: '半程时还没到顶，说明确实是过渡而不是瞬切',
      );
      expect(find.byIcon(Icons.format_underlined), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 重复点同一个键必须收起，且内容真正从树上移除。
      await tester.tap(find.byKey(_formatButtonKey));
      await tester.pump();
      await tester.pump(AppTheme.motionFast ~/ 2);
      final closingHeight = tester.getSize(drawerSize).height;
      expect(
        closingHeight,
        allOf(greaterThan(0), lessThan(openHeight)),
        reason: '收起也要走高度过渡，不能一下子塌掉',
      );

      await tester.pumpAndSettle();
      expect(tester.getSize(drawerSize).height, 0);
      expect(find.byIcon(Icons.format_underlined), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('周期回顾标签胶囊的按压反馈', () {
    testWidgets('PRV-01 胶囊包有 PressScale，点击语义保留且不引入液态玻璃', (tester) async {
      _useViewport(tester, _phoneViewport);
      await _pumpPeriodicReview(tester);

      final label = find.text('#测试 2');
      expect(label, findsOneWidget);

      final press = find.ancestor(
        of: label,
        matching: find.byType(PressScale),
      );
      expect(press, findsOneWidget, reason: '标签胶囊要能按出反馈');
      expect(tester.widget<PressScale>(press).pressedScale, 0.96);
      expect(
        find.descendant(of: press, matching: find.byType(InkWell)),
        findsOneWidget,
        reason: '缩放之外还要保留 InkWell 的点击与无障碍语义',
      );

      expect(find.byType(LiquidGlass), findsNothing);
      expect(find.byType(LiquidGlassLayer), findsNothing);
    });
  });

  group('图库瓦片的按压反馈', () {
    testWidgets('GAL-01 缩略图包有 PressScale，且不引入液态玻璃', (tester) async {
      _useViewport(tester, _phoneViewport);
      SharedPreferences.setMockInitialValues(<String, Object>{});

      final db = await tester.runAsync(_openGalleryDb);
      expect(db, isNotNull);
      addTearDown(() async {
        DatabaseService.debugOverrideDatabase(null);
        await tester.runAsync(db!.close);
      });

      final now = DateTime(2026, 11, 20, 9);
      await tester.runAsync(() async {
        await DatabaseService.upsertNote(
          db!,
          Note(
            id: 'gallery-press-motion',
            content: '这一页唯一的图：![](/tmp/inkpaper-gallery-missing.png)',
            createdAt: now,
            updatedAt: now,
          ),
        );
      });
      DatabaseService.debugOverrideDatabase(db);

      await tester.pumpWidget(_galleryApp());
      await _waitForTiles(tester);

      expect(find.byType(GridView), findsOneWidget, reason: '带图笔记应当铺成一格');

      final press = find.descendant(
        of: find.byType(GridView),
        matching: find.byType(PressScale),
      );
      expect(press, findsOneWidget, reason: '缩略图按住时要收一下');
      expect(tester.widget<PressScale>(press).pressedScale, 0.97);
      expect(
        find.descendant(of: press, matching: find.byType(InkWell)),
        findsOneWidget,
        reason: 'onTap 与无障碍语义仍由 InkWell 承担',
      );

      expect(find.byType(LiquidGlass), findsNothing);
      expect(find.byType(LiquidGlassLayer), findsNothing);
    });
  });
}
