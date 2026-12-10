import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/image_viewer_screen.dart';
import 'package:inkpaper/widgets/note_editor.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 1×1 透明 PNG：够让 Image 真正解码成功，不会走 errorBuilder 干扰布局测量。
const String _tinyPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

Widget _app(String content) => ChangeNotifierProvider(
      create: (_) => AppProvider(),
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showGeneralDialog<void>(
                  context: context,
                  barrierDismissible: true,
                  barrierLabel: 'note-composer',
                  barrierColor: Colors.transparent,
                  pageBuilder: (_, __, ___) => NoteEditor(
                    initialContent: content,
                    onSave: (_) async {},
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

/// 造 [count] 张图的正文。刻意挤在同一行：正文行数会改变输入框自适应高度，
/// 拆成多行就分不清「文字框变了」是图片挤的，还是行数多出来的。
String _imageMarkdown(File image, int count) =>
    '${List.generate(count, (i) => '![图$i](${image.path})').join(' ')}\n';

void main() {
  late File image;

  setUpAll(() {
    image = File('${Directory.systemTemp.path}/inkpaper_image_grid_test.png')
      ..writeAsBytesSync(base64Decode(_tinyPngBase64));
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// 编辑器高度按屏幕算；默认测试画布 800×600 是横屏比例，图片区会被可用高度
  /// 一路钳住，量不出「行数越多越高」。换成常见手机比例（411×914 逻辑像素）。
  void usePhoneCanvas(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
  }

  Future<void> openEditor(WidgetTester tester, int imageCount) async {
    // 同一个 tester 里换场景时，先卸载整棵树：只替换 MaterialApp 会复用 Navigator，
    // 上一个编辑器还盖在按钮上面，点 open 会命中对话框。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    await tester.pumpWidget(_app(_imageMarkdown(image, imageCount)));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(NoteEditor), findsOneWidget);
  }

  final imageSection = find.byKey(const ValueKey('note-editor-image-section'));

  Finder textField() => find.byWidgetPredicate(
        (widget) => widget is TextField && widget.autofocus,
      );

  testWidgets('图片区默认就是九宫格，不再有单行横滑与展开按钮', (tester) async {
    usePhoneCanvas(tester);
    await openEditor(tester, 1);

    // 单行横滑那套（ReorderableListView + 右上角九宫格按钮 + 收起按钮）应当整体消失
    expect(find.byType(ReorderableListView), findsNothing);
    expect(find.byIcon(Icons.grid_view_rounded), findsNothing);
    expect(find.byIcon(Icons.expand_more_rounded), findsNothing);

    // 每一格都是长按可拖动的九宫格单元
    expect(find.byType(LongPressDraggable<int>), findsOneWidget);
    expect(find.text('1 张图片 · 长按拖动排序'), findsOneWidget);
  });

  testWidgets('图片区高度随行数增长，正文区不跟着缩水', (tester) async {
    usePhoneCanvas(tester);

    final heights = <double>[];
    double? textHeight;

    // 1 张 → 1 行，4 张 → 2 行，7 张 → 3 行
    for (final count in [1, 4, 7]) {
      await openEditor(tester, count);
      final text = tester.getRect(textField());
      final section = tester.getRect(imageSection);
      textHeight ??= text.height;
      expect(
        text.height,
        closeTo(textHeight, 0.5),
        reason: '图片区是卡片长高让出来的空间，不能从正文区抢（$count 张图）：'
            '文字 $textHeight → ${text.height}，图片区 ${section.height}',
      );
      heights.add(section.height);
    }

    expect(
      heights[1],
      greaterThan(heights[0] + 100),
      reason: '两行九宫格必须比一行高出一整行',
    );
    expect(
      heights[2],
      greaterThan(heights[1] + 100),
      reason: '三行九宫格必须比两行高出一整行',
    );
  });

  testWidgets('行数超过屏幕可用高度后区高封顶，改为内部滚动', (tester) async {
    usePhoneCanvas(tester);

    // 10 张 = 4 行、16 张 = 6 行：都超过卡片能长的高度，区高应当停在同一个值
    await openEditor(tester, 10);
    final capped = tester.getRect(imageSection).height;

    // 区高必须落在整行边界上：给半行的话第二行只露一条上沿，看着像图片没加载完。
    final tile = tester.getRect(find.byType(AnimatedSlide).first).height;
    const headerAndTop = 22.0 + 4.0 + 16.0;
    const spacing = 8.0;
    final visibleRows = (capped - headerAndTop + spacing) / (tile + spacing);
    expect(
      visibleRows,
      closeTo(visibleRows.roundToDouble(), 0.01),
      reason: '图片区高度 $capped 不是整数行（一行 $tile），会露出半行残图',
    );

    await openEditor(tester, 16);
    final taller = tester.getRect(imageSection).height;

    expect(
      taller,
      closeTo(capped, 1.0),
      reason: '卡片高度被屏幕钳住后图片区不再长高，多出来的行交给内部滚动',
    );

    final grid = find.byType(GridView);
    expect(grid, findsOneWidget);
    final controller = tester.widget<GridView>(grid).controller;
    expect(controller, isNotNull);

    await tester.drag(grid, const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(
      controller!.offset,
      greaterThan(0),
      reason: '被裁掉的行必须能滚出来，否则最后几张图永远看不到',
    );
  });

  /// 卡片外框。新实现带 `note-editor-surface` key；旧实现没有 key，退回到
  /// 卡片正文所在的 ClipRRect（与卡片同尺寸），这样红灯来自几何而不是 finder 失败。
  Finder editorSurface() {
    final keyed = find.byKey(const ValueKey('note-editor-surface'));
    if (keyed.evaluate().isNotEmpty) {
      return keyed;
    }
    return find
        .ancestor(
          of: find.byIcon(Icons.photo_outlined),
          matching: find.byType(ClipRRect),
        )
        .first;
  }

  /// 逐帧喂一个物理像素的 IME inset，并推进一帧（16ms）。
  Future<void> pumpIme(WidgetTester tester, double physicalBottom) async {
    tester.view.viewInsets = FakeViewPadding(bottom: physicalBottom);
    await tester.pump(const Duration(milliseconds: 16));
  }

  testWidgets('键盘逐帧推送时卡片每帧贴住 IME 上沿，没有应用侧补间', (tester) async {
    usePhoneCanvas(tester);
    await openEditor(tester, 7);

    final dpr = tester.view.devicePixelRatio;
    final viewport = tester.view.physicalSize / dpr;
    // 卡片基础高度 = max(屏高 * 0.35, 300)，本画布屏高 914.29 → 320。
    final baseEditorHeight = math.max(viewport.height * 0.35, 300.0);

    final initialCard = tester.getRect(editorSurface());
    final initialSectionHeight = tester.getRect(imageSection).height;

    void expectFrame(double physicalBottom, String stage) {
      final inset = physicalBottom / dpr;
      final surface = tester.getRect(editorSurface());
      final section = tester.getRect(imageSection);
      final cardBottom = viewport.height - inset;
      expect(
        surface.bottom,
        closeTo(cardBottom, 1),
        reason: '$stage：卡片底边应贴在 IME 上沿 $cardBottom，'
            '实际 ${surface.bottom}',
      );
      expect(
        surface.height,
        closeTo(math.min(initialCard.height, cardBottom * 0.92), 1),
        reason: '$stage：卡片高度应由本帧可用高度直接钳制',
      );
      // 底部工具栏（50px）完整可见：图片区的底边就是工具栏顶边。
      expect(
        section.bottom,
        closeTo(surface.bottom - 50, 1),
        reason: '$stage：图片区不能把工具栏顶出卡片',
      );
      expect(
        section.height,
        lessThanOrEqualTo(initialSectionHeight + 1),
        reason: '$stage：键盘只会压缩图片区，不会让它长高',
      );
      expect(
        section.height,
        lessThanOrEqualTo(
          math.max(surface.height - baseEditorHeight, 0) + 1,
        ),
        reason: '$stage：图片区高度不能超过本帧预算',
      );
    }

    expectFrame(0, '零 inset');
    for (final physical in [180.0, 360.0, 540.0, 720.0, 900.0]) {
      await pumpIme(tester, physical);
      expectFrame(physical, '键盘张开 ${physical.toInt()} 物理像素');
    }
    for (final physical in [720.0, 540.0, 360.0, 180.0, 0.0]) {
      await pumpIme(tester, physical);
      expectFrame(physical, '键盘收起 ${physical.toInt()} 物理像素');
    }
    // 途中逆转：0 → 360 → 180 → 0
    for (final physical in [360.0, 180.0, 0.0]) {
      await pumpIme(tester, physical);
      expectFrame(physical, '途中逆转 ${physical.toInt()} 物理像素');
    }
    // 单次终点输入（API 24–29 只给起止值的情形）
    await pumpIme(tester, 900);
    expectFrame(900, '单次终点输入');

    final settled = tester.getRect(editorSurface());
    await tester.pump(const Duration(milliseconds: 180));
    expect(
      tester.getRect(editorSurface()),
      settled,
      reason: '键盘停下后卡片几何不能再动',
    );
  });

  Widget fsApp(String content) => ChangeNotifierProvider(
        create: (_) => AppProvider(),
        child: MaterialApp(
          home: NoteEditor(
            fullScreen: true,
            initialContent: content,
            onSave: (_) async {},
          ),
        ),
      );

  Future<void> openFullscreenEditor(WidgetTester tester, int imageCount) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(fsApp(_imageMarkdown(image, imageCount)));
    await tester.pumpAndSettle();
    expect(find.byType(NoteEditor), findsOneWidget);
    // 全屏编辑器打开后有个 180ms 聚焦定时器，推掉避免 pending timer
    await tester.pump(const Duration(seconds: 1));
  }

  /// 全屏编辑专属（注意：底部卡片那几条测试锁的是旧行为，勿混改）。
  group('全屏编辑图片区两态', () {
    testWidgets('FSG-04 加载尾随图片不往正文尾部堆空行', (tester) async {
      usePhoneCanvas(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        fsApp('今天写了三行笔记\n![图片](a.png)\n![图片](b.png)\n![图片](c.png)'),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));

      // 图片全进九宫格（3 张只有一行，不满足展开条件，提示是普通文案）
      expect(find.text('3 张图片 · 长按拖动排序'), findsOneWidget);
      // 正文尾部不再挂着 N 个分隔空行（旧实现里 3 张图 = 3 个空行）
      final controller =
          tester.widget<TextField>(find.byType(TextField).first).controller!;
      expect(controller.text, '今天写了三行笔记');
    });
    testWidgets('FSG-01 图片区默认只露一行九宫格，正文不被挤', (tester) async {
      usePhoneCanvas(tester);
      await openFullscreenEditor(tester, 7);

      final section = tester.getRect(imageSection);
      final tile = tester.getRect(find.byType(AnimatedSlide).first).height;
      expect(
        section.height,
        closeTo(14.0 + 22.0 + 4.0 + tile + 16.0, 1.0),
        reason: '默认只露一行：拖拽横条 14 + 标题行 22 + 上内距 4 + 一格 + 底部留白 16',
      );
      // 正文始终可见：图片区顶边距顶栏要留出一大截（文字区高度）
      expect(
        section.top - 50,
        greaterThan(100),
        reason: '图片区只占一行，中间的文字区应该还有几百 px',
      );
      expect(find.text('7 张图片 · 长按拖动排序 · 上滑展开'), findsOneWidget);
    });

    testWidgets('FSG-02 上滑展开看全部，下滑收起回一行', (tester) async {
      usePhoneCanvas(tester);
      await openFullscreenEditor(tester, 7);

      final collapsed = tester.getRect(imageSection).height;
      // 只推两帧：240ms 展开动画应该还在半路，而不是一步到位
      // （第一帧只是启动动画，第二帧才真正采样到中间状态）
      await tester.fling(imageSection, const Offset(0, -300), 1000);
      await tester.pump(const Duration(milliseconds: 40));
      await tester.pump(const Duration(milliseconds: 60));
      final midFlight = tester.getRect(imageSection).height;
      expect(
        midFlight,
        greaterThan(collapsed + 1),
        reason: '展开是渐进动画，60ms 时高度应该已经离开收起值',
      );
      await tester.pumpAndSettle();

      final expanded = tester.getRect(imageSection).height;
      expect(
        expanded,
        greaterThan(collapsed + 100),
        reason: '展开后至少多露一整行',
      );
      expect(
        tester.getRect(imageSection).top - 50,
        greaterThan(100),
        reason: '展开后正文的最低保留高度仍在',
      );
      expect(find.text('7 张图片 · 长按拖动排序 · 下滑收起'), findsOneWidget);

      // 展开后格子自己吃纵向滚动，收起手势从标题行走
      await tester.fling(
        find.text('7 张图片 · 长按拖动排序 · 下滑收起'),
        const Offset(0, 300),
        1000,
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(imageSection).height, closeTo(collapsed, 1.0));
    });

    testWidgets('FSG-07 全屏编辑逐帧跟随 IME，顶边留在安全区、图片区不越预算', (tester) async {
      usePhoneCanvas(tester);
      // 真机的状态栏 / 手势条：全屏容器要正好落在两者之间。
      tester.view.padding = const FakeViewPadding(top: 63, bottom: 34);
      await openFullscreenEditor(tester, 7);

      final dpr = tester.view.devicePixelRatio;
      final viewport = tester.view.physicalSize / dpr;
      final safeTop = 63 / dpr;
      final safeBottom = 34 / dpr;

      // 展开图片区，让它顶到预算上限：逐帧检查时上下两条边界都能量到。
      await tester.fling(imageSection, const Offset(0, -300), 1000);
      await tester.pumpAndSettle();

      void expectFrame(double physicalBottom, String stage) {
        final inset = physicalBottom / dpr;
        final available = viewport.height - inset - safeTop - safeBottom;
        final surface = tester.getRect(editorSurface());
        final section = tester.getRect(imageSection);
        expect(
          surface.top,
          closeTo(safeTop, 1),
          reason: '$stage：顶边要落在状态栏下方 $safeTop，实际 ${surface.top}',
        );
        expect(
          surface.bottom,
          closeTo(viewport.height - inset - safeBottom, 1),
          reason: '$stage：底边贴 IME 上沿并让开手势条',
        );
        expect(
          surface.height,
          closeTo(available, 1),
          reason: '$stage：全屏卡片应由本帧可用高度直接决定',
        );
        expect(
          section.bottom,
          closeTo(surface.bottom - 50, 1),
          reason: '$stage：底部工具栏不能被图片区顶掉',
        );
        // 顶栏 50 + 正文最低 120：图片区不能越过这条预算线。
        expect(
          section.top,
          greaterThanOrEqualTo(surface.top + 50 + 120 - 1),
          reason: '$stage：图片区越过本帧预算，正文被挤没',
        );
      }

      expectFrame(0, '零 inset');
      for (final physical in [180.0, 360.0, 540.0, 720.0, 900.0]) {
        await pumpIme(tester, physical);
        expectFrame(physical, '键盘张开 ${physical.toInt()} 物理像素');
      }
      for (final physical in [720.0, 540.0, 360.0, 180.0, 0.0]) {
        await pumpIme(tester, physical);
        expectFrame(physical, '键盘收起 ${physical.toInt()} 物理像素');
      }
      // 途中逆转：0 → 360 → 180 → 0
      for (final physical in [360.0, 180.0, 0.0]) {
        await pumpIme(tester, physical);
        expectFrame(physical, '途中逆转 ${physical.toInt()} 物理像素');
      }
      // 单次终点输入（API 24–29 只给起止值的情形）
      await pumpIme(tester, 900);
      expectFrame(900, '单次终点输入');

      final settled = tester.getRect(editorSurface());
      await tester.pump(const Duration(milliseconds: 180));
      expect(
        tester.getRect(editorSurface()),
        settled,
        reason: '键盘停下后全屏几何不能再动',
      );
    });

    testWidgets('FSG-08 吸附途中打开键盘，可见图片区立刻收进新预算', (tester) async {
      usePhoneCanvas(tester);
      await openFullscreenEditor(tester, 7);

      final collapsed = tester.getRect(imageSection).height;
      await tester.fling(imageSection, const Offset(0, -300), 1000);
      await tester.pumpAndSettle();
      final expanded = tester.getRect(imageSection).height;
      expect(expanded, greaterThan(collapsed + 100));

      // 从标题行向下甩：松手后开始 240ms 收起吸附，推一帧让动画离开起点。
      await tester.fling(
        find.text('7 张图片 · 长按拖动排序 · 下滑收起'),
        const Offset(0, 120),
        1000,
      );
      await tester.pump(const Duration(milliseconds: 16));
      final midSnap = tester.getRect(imageSection).height;
      expect(
        midSnap,
        lessThan(expanded - 20),
        reason: '松手后应该已开始向收起高度吸附',
      );
      expect(
        midSnap,
        greaterThan(collapsed + 20),
        reason: '吸附还在半路，尚未到达收起高度',
      );

      // 吸附途中键盘打开：本帧预算立刻变小，图片区不能还按旧高度占着。
      await pumpIme(tester, 1200);
      final dpr = tester.view.devicePixelRatio;
      final viewport = tester.view.physicalSize / dpr;
      final available = viewport.height - 1200 / dpr;
      final surface = tester.getRect(editorSurface());
      final section = tester.getRect(imageSection);
      expect(
        section.height,
        lessThanOrEqualTo(available - 50 - 50 - 120 + 1),
        reason: '吸附在途时打开键盘，图片区要立刻收进新的可用预算',
      );
      expect(
        section.top,
        greaterThanOrEqualTo(surface.top + 50 + 120 - 1),
        reason: '正文最低高度要保住',
      );

      await tester.pumpAndSettle();
      expect(
        tester.getRect(imageSection).height,
        closeTo(collapsed, 1),
        reason: '吸附被打断后仍应落在收起的一行高度',
      );
    });

    testWidgets('FSG-05 拖动横条实时跟手，松手按位置吸附', (tester) async {
      usePhoneCanvas(tester);
      await openFullscreenEditor(tester, 7);

      final collapsed = tester.getRect(imageSection).height;

      // 逐段上拖 100px：高度应实时跟随（横条在图片区顶部，高度一动就跟着走）
      final gesture = await tester.startGesture(tester.getCenter(imageSection));
      // 第一段只过手势判定门槛（slop），触发 onStart，不期待高度变化
      await gesture.moveBy(const Offset(0, -40));
      await tester.pump();
      await gesture.moveBy(const Offset(0, -40));
      await tester.pump();
      final step1 = tester.getRect(imageSection).height;
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump();
      final step2 = tester.getRect(imageSection).height;
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump();
      final step3 = tester.getRect(imageSection).height;
      await gesture.up();
      await tester.pumpAndSettle();

      expect(step1, greaterThan(collapsed + 1), reason: '上拖时高度实时跟手');
      expect(step2, greaterThan(step1), reason: '继续上拖继续变高');
      expect(step3, greaterThan(step2));
      // 共拖 100px，没到展开区间一半（约 130），松手吸附回收起
      expect(
        tester.getRect(imageSection).height,
        closeTo(collapsed, 1.0),
        reason: '没过半就松手应回弹到收起',
      );

      // 拖过半（240px）再松手：吸附到展开
      final gesture2 =
          await tester.startGesture(tester.getCenter(imageSection));
      await gesture2.moveBy(const Offset(0, -40));
      await tester.pump();
      await gesture2.moveBy(const Offset(0, -70));
      await tester.pump();
      await gesture2.moveBy(const Offset(0, -70));
      await tester.pump();
      await gesture2.moveBy(const Offset(0, -70));
      await tester.pump();
      final held = tester.getRect(imageSection).height;
      await gesture2.up();
      await tester.pumpAndSettle();

      expect(held, greaterThan(collapsed + 100));
      expect(
        tester.getRect(imageSection).height,
        greaterThan(collapsed + 100),
        reason: '过半松手应停在展开',
      );
    });

    testWidgets('FSG-03 每格右上角有删除按钮，点击移除图片', (tester) async {
      usePhoneCanvas(tester);
      // 4 张 = 2 行：收起时只渲染第一行的 3 个删除钮
      await openFullscreenEditor(tester, 4);

      final deleteInGrid = find.descendant(
        of: imageSection,
        matching: find.byIcon(Icons.close),
      );
      expect(deleteInGrid, findsNWidgets(3));

      await tester.tap(deleteInGrid.first);
      await tester.pumpAndSettle();

      // 剩 3 张只有一行，不再可展开，提示回到普通文案
      expect(find.text('3 张图片 · 长按拖动排序'), findsOneWidget);
      expect(
        find.descendant(of: imageSection, matching: find.byIcon(Icons.close)),
        findsNWidgets(3),
      );
    });

    testWidgets('FSG-06 点图片格子打开大图查看器，从被点的那张开始', (tester) async {
      usePhoneCanvas(tester);
      await openFullscreenEditor(tester, 3);

      await tester.tap(find.byType(AnimatedSlide).last);
      // 查看器有加载动画（无限转圈）与 180ms 解码定时器，pumpAndSettle 会卡死，
      // 用定长 pump 越过淡入转场即可。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));

      final viewer =
          tester.widget<ImageViewerScreen>(find.byType(ImageViewerScreen));
      expect(viewer.imagePaths.length, 3, reason: '查看器要能左右翻这三张图');
      expect(viewer.initialIndex, 2, reason: '点第三格就该从第三张开始');

      // 关掉查看器，同时让内部的 550ms Live 播放定时器跑完，避免 pending timer
      await tester.pump(const Duration(seconds: 1));
      Navigator.of(tester.element(find.byType(ImageViewerScreen))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(ImageViewerScreen), findsNothing);
    });
  });
}
