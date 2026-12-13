// ============================================================
// 🌿 启动封面 · 方案 C「墨韵涟漪」组件测试
//
// 固定启动封面在裸 runApp 场景下的契约：不依赖 MaterialApp / Theme /
// MediaQuery 也能挂载，日夜两套底色与系统栏样式不串味，呼吸动画可安全
// 开关与销毁，原生开屏只在 logo 首帧后移除一次。
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/startup_cover.dart';

const Size _viewport = Size(400, 800);

Future<void> _pumpCover(
  WidgetTester tester, {
  Brightness? brightness,
  bool animate = false,
  VoidCallback? onFirstFrameReady,
  bool? disableAnimations,
}) async {
  tester.view.physicalSize = _viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final cover = StartupCover(
    brightnessOverride: brightness,
    animate: animate,
    onFirstFrameReady: onFirstFrameReady,
  );

  await tester.pumpWidget(
    disableAnimations == null
        ? cover
        : MediaQuery(
            data: MediaQueryData(disableAnimations: disableAnimations),
            child: cover,
          ),
  );
}

void main() {
  group('裸根挂载', () {
    testWidgets('浅色模式：无 MaterialApp 也能正常挂载且内容齐全', (tester) async {
      final semantics = tester.ensureSemantics();

      await _pumpCover(tester, brightness: Brightness.light);

      expect(tester.takeException(), isNull);
      expect(find.text('InkPaper'), findsOneWidget);
      expect(find.text('记录是为了成为更好的自己'), findsOneWidget);
      expect(
        find.bySemanticsLabel('InkPaper 记录是为了成为更好的自己'),
        findsOneWidget,
      );

      final image = tester.widget<Image>(find.byType(Image));
      expect(image.image, isA<AssetImage>());
      expect(
        (image.image as AssetImage).assetName,
        'assets/images/logo.png',
      );

      expect(find.byKey(const Key('startupCoverRipples')), findsOneWidget);
      expect(find.byKey(const Key('startupCoverLogoBadge')), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const Key('startupCoverLogoBadge'))),
        const Size(92, 92),
      );

      final ripples = tester.widget<CustomPaint>(
        find.byKey(const Key('startupCoverRipples')),
      );
      expect(ripples.painter, isNotNull);

      // 显式 DefaultTextStyle 兜底，避免裸 Text 的黄底双下划线调试样式。
      final defaultStyle = tester.widget<DefaultTextStyle>(
        find.byType(DefaultTextStyle).first,
      );
      expect(defaultStyle.style.decoration, TextDecoration.none);

      semantics.dispose();
    });

    testWidgets('深色模式：同样可作为独立根 Widget 挂载', (tester) async {
      await _pumpCover(tester, brightness: Brightness.dark);

      expect(tester.takeException(), isNull);
      expect(find.text('InkPaper'), findsOneWidget);
      expect(find.text('记录是为了成为更好的自己'), findsOneWidget);
      expect(find.byKey(const Key('startupCoverRipples')), findsOneWidget);
    });
  });

  group('日夜两套视觉', () {
    testWidgets('浅色模式：纸白渐变 + 深色系统栏图标 + 墨色落款', (tester) async {
      await _pumpCover(tester, brightness: Brightness.light);

      final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
        find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
      );
      expect(region.value.statusBarColor, Colors.transparent);
      expect(
        region.value.systemNavigationBarColor,
        const Color(0xFFECEAE2),
      );
      expect(region.value.statusBarIconBrightness, Brightness.dark);
      expect(region.value.systemNavigationBarIconBrightness, Brightness.dark);

      final background = tester.widget<DecoratedBox>(
        find.byKey(const Key('startupCoverBackground')),
      );
      final gradient =
          (background.decoration as BoxDecoration).gradient! as RadialGradient;
      expect(gradient.center, const Alignment(0, -0.16));
      expect(gradient.radius, 1.05);
      expect(gradient.colors, const [
        Color(0xFFFFFFFF),
        Color(0xFFF6F5F0),
        Color(0xFFECEAE2),
      ]);
      expect(gradient.stops, const [0, 0.58, 1]);

      expect(
        tester.widget<Text>(find.text('InkPaper')).style!.color,
        const Color(0xFF1F2421),
      );
      expect(
        tester.widget<Text>(find.text('记录是为了成为更好的自己')).style!.color,
        AppTheme.textTertiaryColor,
      );
    });

    testWidgets('深色模式：深墨渐变 + 浅色系统栏图标 + 月白落款', (tester) async {
      await _pumpCover(tester, brightness: Brightness.dark);

      final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
        find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
      );
      expect(region.value.statusBarColor, Colors.transparent);
      expect(
        region.value.systemNavigationBarColor,
        const Color(0xFF0F1312),
      );
      expect(region.value.statusBarIconBrightness, Brightness.light);
      expect(region.value.systemNavigationBarIconBrightness, Brightness.light);

      final background = tester.widget<DecoratedBox>(
        find.byKey(const Key('startupCoverBackground')),
      );
      final gradient =
          (background.decoration as BoxDecoration).gradient! as RadialGradient;
      expect(gradient.center, const Alignment(0, -0.16));
      expect(gradient.radius, 1.05);
      expect(gradient.colors, const [
        Color(0xFF1D2523),
        Color(0xFF141918),
        Color(0xFF0F1312),
      ]);
      expect(gradient.stops, const [0, 0.55, 1]);

      expect(
        tester.widget<Text>(find.text('InkPaper')).style!.color,
        AppTheme.darkTextPrimaryColor,
      );
      expect(
        tester.widget<Text>(find.text('记录是为了成为更好的自己')).style!.color,
        const Color(0xFF848C87),
      );
    });
  });

  group('呼吸微动效', () {
    testWidgets('默认开启呼吸动画，销毁后无 ticker 泄漏', (tester) async {
      await _pumpCover(tester, brightness: Brightness.light, animate: true);
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.hasRunningAnimations, isTrue);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      expect(tester.hasRunningAnimations, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('animate: false 时静态渲染，pumpAndSettle 立即收敛', (tester) async {
      await _pumpCover(tester, brightness: Brightness.light);

      await tester.pumpAndSettle();

      expect(tester.hasRunningAnimations, isFalse);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('系统 disableAnimations 时即使 animate 开启也静态渲染', (tester) async {
      await _pumpCover(
        tester,
        brightness: Brightness.dark,
        animate: true,
        disableAnimations: true,
      );

      await tester.pumpAndSettle();

      expect(tester.hasRunningAnimations, isFalse);
      expect(tester.takeException(), isNull);
    });
  });

  group('原生开屏移除', () {
    testWidgets('logo 首帧后回调且仅触发一次', (tester) async {
      var calls = 0;
      await _pumpCover(
        tester,
        brightness: Brightness.light,
        onFirstFrameReady: () => calls++,
      );

      // 真图解码走引擎线程，FakeAsync 不推进，先放行一段真实时间。
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 600)),
      );
      await tester.pump();
      await tester.pump();

      expect(calls, 1);

      // 模拟启动过程中封面被再次 build：frameBuilder 会再次看到已就绪的帧，
      // 但原生开屏回调不能再触发。
      await tester.pumpWidget(
        StartupCover(
          brightnessOverride: Brightness.light,
          onFirstFrameReady: () => calls++,
        ),
      );
      await tester.pump();
      await tester.pump();

      await tester.pump(const Duration(milliseconds: 500));
      expect(calls, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('未提供回调时也能安全挂载与销毁', (tester) async {
      await _pumpCover(tester, brightness: Brightness.light);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      expect(tester.takeException(), isNull);
    });
  });
}
