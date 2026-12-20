import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/themes/app_typography.dart';
import 'package:inkpaper/utils/text_style_helper.dart';

/// 在真实 MediaQuery 下取一组 `AppTextStyles`（字号走响应式缩放，字距不走）。
Future<List<TextStyle>> _captureAppTextStyles(WidgetTester tester) async {
  late List<TextStyle> styles;
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.lightTheme(),
      home: Builder(
        builder: (context) {
          styles = [
            AppTextStyles.bodyLarge(context),
            AppTextStyles.bodyMedium(context),
            AppTextStyles.bodySmall(context),
            AppTextStyles.titleMedium(context),
            AppTextStyles.titleSmall(context),
            AppTextStyles.labelLarge(context),
            AppTextStyles.labelMedium(context),
            AppTextStyles.labelSmall(context),
            AppTextStyles.button(context),
            AppTextStyles.caption(context),
          ];
          return const SizedBox.shrink();
        },
      ),
    ),
  );
  return styles;
}

/// 同上，取 `AppTypography` 的响应式字阶（固定在手机宽度，避免平板倍率）。
Future<TextTheme> _captureAppTypography(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  late TextTheme theme;
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.lightTheme(),
      home: Builder(
        builder: (context) {
          theme = AppTypography.getResponsiveTextTheme(context);
          return const SizedBox.shrink();
        },
      ),
    ),
  );
  return theme;
}

void main() {
  group('AppTheme 纯净中性高对比色板', () {
    test('亮色用纯净灰白画布与纯白卡片、纯墨文字', () {
      expect(AppTheme.backgroundColor, const Color(0xFFF5F5F7));
      expect(AppTheme.surfaceColor, const Color(0xFFFFFFFF));
      expect(AppTheme.surfaceSubtleColor, const Color(0xFFF0F0F3));
      expect(AppTheme.textPrimaryColor, const Color(0xFF1C1C1E));
      expect(AppTheme.textSecondaryColor, const Color(0xFF6E6E73));
      expect(AppTheme.textTertiaryColor, const Color(0xFF8E8E93));
      expect(AppTheme.timestampColor, const Color(0xFF8E8E93));
      expect(AppTheme.dividerColor, const Color(0xFFE5E5EA));
    });

    test('暗色用纯黑 OLED 层级与纯白文字', () {
      expect(AppTheme.darkBackgroundColor, const Color(0xFF000000));
      expect(AppTheme.darkSurfaceColor, const Color(0xFF0C0C0E));
      expect(AppTheme.darkCardColor, const Color(0xFF161618));
      expect(AppTheme.darkSurfaceRaisedColor, const Color(0xFF242426));
      expect(AppTheme.darkDividerColor, const Color(0xFF2C2C2E));
      expect(AppTheme.darkTextPrimaryColor, const Color(0xFFF5F5F7));
      expect(AppTheme.darkTextSecondaryColor, const Color(0xFFA1A1AA));
      expect(AppTheme.darkTextTertiaryColor, const Color(0xFF7C7C82));
      expect(AppTheme.darkTimestampColor, const Color(0xFF7C7C82));
    });

    test('主色收口为纯墨 / 纯白，语义色与暖石更新', () {
      expect(AppTheme.primaryColor, const Color(0xFF1C1C1E));
      expect(AppTheme.primaryLightColor, const Color(0xFFF5F5F7));
      expect(AppTheme.primaryDarkColor, const Color(0xFF000000));
      expect(AppTheme.accentColor, const Color(0xFF6E6E73));
      expect(AppTheme.warmStoneColor, const Color(0xFFAEAEB2));
      expect(AppTheme.successColor, const Color(0xFF30A46C));
      expect(AppTheme.warningColor, const Color(0xFFE59400));
      expect(AppTheme.errorColor, const Color(0xFFE5484D));
    });
  });

  group('AppRadius / AppSpacing Token 阶梯', () {
    test('圆角 Token 唯一真源', () {
      expect(AppRadius.xs, 6);
      expect(AppRadius.sm, 10);
      expect(AppRadius.md, 14);
      expect(AppRadius.lg, 18);
      expect(AppRadius.xl, 20);
      expect(AppRadius.sheet, 26);
      expect(AppRadius.pill, 999);
    });

    test('间距 Token 唯一真源', () {
      expect(AppSpacing.xs, 4);
      expect(AppSpacing.sm, 8);
      expect(AppSpacing.md, 12);
      expect(AppSpacing.lg, 16);
      expect(AppSpacing.xl, 20);
      expect(AppSpacing.xxl, 24);
    });
  });

  group('AppTheme 共享 token', () {
    test('hairlineColor 是主文字色 8% 透明', () {
      final light = AppTheme.hairlineColor(false);
      expect(light, AppTheme.textPrimaryColor.withValues(alpha: 0.08));
      expect(light.a, closeTo(0.08, 1e-6));

      final dark = AppTheme.hairlineColor(true);
      expect(dark, AppTheme.darkTextPrimaryColor.withValues(alpha: 0.08));

      expect(AppTheme.hairlineBorder(false).width, 0.75);
      expect(AppTheme.hairlineBorder(false).color, light);
      expect(AppTheme.hairlineBorder(true, width: 1).width, 1);
    });

    test('paperCardShadow 亮色一层轻影、暗色无影', () {
      expect(AppTheme.paperCardShadow(isDark: true), isEmpty);

      final light = AppTheme.paperCardShadow();
      expect(light, hasLength(1));
      expect(light.single.color.a, closeTo(0.04, 1e-6));
      expect(light.single.blurRadius, 4);
      expect(light.single.offset, const Offset(0, 1));
      expect(light.single.spreadRadius, 0);
    });

    test('统一动效常量', () {
      expect(AppTheme.motionCurve, Curves.easeOutCubic);
      expect(AppTheme.motionFast, const Duration(milliseconds: 160));
      expect(AppTheme.motionNormal, const Duration(milliseconds: 220));
      expect(AppTheme.motionSlow, const Duration(milliseconds: 320));
    });
  });

  group('AppTheme 主题装配', () {
    test('亮色表面层级与组件圆角全部收口 Token', () {
      final theme = AppTheme.lightTheme();
      expect(theme.scaffoldBackgroundColor, AppTheme.backgroundColor);
      expect(theme.colorScheme.surface, AppTheme.surfaceColor);
      expect(theme.colorScheme.primary, AppTheme.primaryColor);
      expect(theme.colorScheme.error, AppTheme.errorColor);
      expect(theme.cardTheme.color, AppTheme.surfaceColor);
      expect(
        (theme.cardTheme.shape! as RoundedRectangleBorder).borderRadius,
        const BorderRadius.all(Radius.circular(AppRadius.xl)),
      );
      expect(
        theme.inputDecorationTheme.fillColor,
        AppTheme.surfaceSubtleColor.withValues(alpha: 0.85),
      );
      expect(
        (theme.inputDecorationTheme.enabledBorder! as OutlineInputBorder)
            .borderRadius,
        const BorderRadius.all(Radius.circular(AppRadius.md)),
      );
      expect(theme.bottomSheetTheme.backgroundColor, AppTheme.surfaceColor);
      expect(
        (theme.bottomSheetTheme.shape! as RoundedRectangleBorder).borderRadius,
        const BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
      );
      expect(theme.dialogTheme.backgroundColor, AppTheme.surfaceColor);
      expect(
        (theme.dialogTheme.shape! as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(AppRadius.xl),
      );
      expect(
        theme.chipTheme.shape,
        const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.pill)),
        ),
      );
      expect(
        theme.filledButtonTheme.style!.shape!.resolve(<WidgetState>{}),
        isA<StadiumBorder>(),
      );
      expect(
        theme.outlinedButtonTheme.style!.shape!.resolve(<WidgetState>{}),
        const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.md)),
        ),
      );
      expect(
        theme.textButtonTheme.style!.shape!.resolve(<WidgetState>{}),
        const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.md)),
        ),
      );
    });

    test('暗色表面层级 = 纯黑 OLED 基底 < 卡片 < 浮层', () {
      final theme = AppTheme.darkTheme();
      expect(theme.scaffoldBackgroundColor, AppTheme.darkBackgroundColor);
      expect(theme.colorScheme.surface, AppTheme.darkSurfaceColor);
      expect(theme.cardTheme.color, AppTheme.darkCardColor);
      expect(
        theme.inputDecorationTheme.fillColor,
        AppTheme.darkSurfaceRaisedColor.withValues(alpha: 0.85),
      );
      expect(theme.dividerTheme.color, AppTheme.darkDividerColor);
      expect(theme.bottomSheetTheme.backgroundColor, AppTheme.darkCardColor);
      expect(theme.dialogTheme.backgroundColor, AppTheme.darkCardColor);
      expect(
        (theme.dialogTheme.shape! as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(AppRadius.xl),
      );
      expect(
        (theme.bottomSheetTheme.shape! as RoundedRectangleBorder).borderRadius,
        const BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
      );
      expect(theme.colorScheme.primary, AppTheme.primaryLightColor);
      expect(theme.colorScheme.onSurface, AppTheme.darkTextPrimaryColor);
    });

    test('全局 chrome 图标回到中性次级色', () {
      final light = AppTheme.lightTheme();
      expect(light.appBarTheme.iconTheme?.color, AppTheme.textSecondaryColor);
      expect(light.iconTheme.color, AppTheme.textSecondaryColor);
      expect(light.iconTheme.size, 20);
      expect(light.listTileTheme.iconColor, AppTheme.textSecondaryColor);
      expect(light.iconTheme.color, isNot(AppTheme.primaryColor));

      final dark = AppTheme.darkTheme();
      expect(
        dark.appBarTheme.iconTheme?.color,
        AppTheme.darkTextSecondaryColor,
      );
      expect(dark.iconTheme.color, AppTheme.darkTextSecondaryColor);
      expect(dark.iconTheme.size, 20);
      expect(dark.listTileTheme.iconColor, AppTheme.darkTextSecondaryColor);
      expect(dark.iconTheme.color, isNot(AppTheme.primaryLightColor));
    });

    test('暗色不再依赖 elevation 阴影', () {
      final theme = AppTheme.darkTheme();
      final button = theme.elevatedButtonTheme.style!;

      expect(theme.cardTheme.elevation, 0);
      expect(theme.floatingActionButtonTheme.elevation, 0);
      expect(button.elevation!.resolve(<WidgetState>{}), 0);
      expect(
        button.shadowColor!.resolve(<WidgetState>{}),
        Colors.transparent,
      );
    });

    test('文字主题统一中文行高节奏，标题 w600 且字距 -0.2', () {
      for (final theme in [AppTheme.lightTheme(), AppTheme.darkTheme()]) {
        final textTheme = theme.textTheme;
        expect(textTheme.bodyLarge?.fontSize, 15);
        expect(textTheme.bodyLarge?.height, 1.6);
        expect(textTheme.bodyLarge?.letterSpacing, 0);
        expect(textTheme.bodyMedium?.fontSize, 14);
        expect(textTheme.bodyMedium?.height, 1.55);
        expect(textTheme.bodyMedium?.letterSpacing, 0);
        expect(textTheme.bodySmall?.fontSize, 12);
        expect(textTheme.bodySmall?.height, 1.45);
        expect(textTheme.bodySmall?.letterSpacing, 0);

        expect(textTheme.labelLarge?.letterSpacing, 0);
        expect(textTheme.labelMedium?.letterSpacing, 0);
        expect(textTheme.labelSmall?.letterSpacing, 0);
        expect(textTheme.labelSmall?.fontSize, 11);

        for (final title in <TextStyle?>[
          textTheme.displayLarge,
          textTheme.displayMedium,
          textTheme.displaySmall,
          textTheme.headlineLarge,
          textTheme.headlineMedium,
          textTheme.headlineSmall,
          textTheme.titleLarge,
          textTheme.titleMedium,
          textTheme.titleSmall,
        ]) {
          expect(title?.fontWeight, FontWeight.w600);
          expect(title?.letterSpacing, -0.2);
        }
      }
    });
  });

  group('AppTextStyles 中文排版', () {
    testWidgets('正文/标题/标签/按钮一律零字距且字号不再过小', (tester) async {
      final styles = await _captureAppTextStyles(tester);

      for (final style in styles) {
        expect(style.letterSpacing, 0);
      }
      // 响应式字号不会小于 1.0 倍，因此可以直接断言下限。
      expect(styles[2].fontSize, greaterThanOrEqualTo(12)); // bodySmall
      expect(styles[7].fontSize, greaterThanOrEqualTo(11)); // labelSmall
      expect(styles[0].height, 1.55); // bodyLarge
      expect(styles[1].height, 1.5); // bodyMedium
      expect(styles[2].height, 1.45); // bodySmall
    });

    test('tabular 为样式附加等宽数位', () {
      final style = AppTextStyles.tabular(const TextStyle(fontSize: 12));

      expect(style.fontSize, 12);
      expect(style.fontFeatures, hasLength(1));
      expect(style.fontFeatures!.single.feature, 'tnum');
      expect(style.fontFeatures!.single.value, 1);
    });
  });

  group('AppTypography 中文排版', () {
    testWidgets('响应式字阶对齐正文 1.60 / 1.55 / 1.45 与标题 -0.2 字距', (
      tester,
    ) async {
      final theme = await _captureAppTypography(tester);

      expect(theme.bodyLarge?.letterSpacing, 0);
      expect(theme.bodyMedium?.letterSpacing, 0);
      expect(theme.bodySmall?.letterSpacing, 0);
      expect(theme.labelLarge?.letterSpacing, 0);
      expect(theme.labelMedium?.letterSpacing, 0);
      expect(theme.labelSmall?.letterSpacing, 0);

      expect(theme.bodyLarge?.fontSize, 15);
      expect(theme.bodyLarge?.height, 1.6);
      expect(theme.bodyMedium?.fontSize, 14);
      expect(theme.bodyMedium?.height, 1.55);
      expect(theme.bodySmall?.fontSize, 12);
      expect(theme.bodySmall?.height, 1.45);
      expect(theme.labelSmall?.fontSize, greaterThanOrEqualTo(11));
      expect(theme.bodySmall?.fontSize, greaterThanOrEqualTo(12));

      for (final title in <TextStyle?>[
        theme.displayLarge,
        theme.displayMedium,
        theme.displaySmall,
        theme.headlineLarge,
        theme.headlineMedium,
        theme.headlineSmall,
        theme.titleLarge,
        theme.titleMedium,
        theme.titleSmall,
      ]) {
        expect(title?.fontWeight, FontWeight.w600);
        expect(title?.letterSpacing, -0.2);
      }
    });

    testWidgets('样式获取器与响应式字阶节奏一致', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late TextStyle body;
      late TextStyle title;
      late TextStyle caption;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme(),
          home: Builder(
            builder: (context) {
              body = AppTypography.getBodyStyle(context);
              title = AppTypography.getTitleStyle(context);
              caption = AppTypography.getCaptionStyle(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(body.fontSize, 15);
      expect(body.height, 1.6);
      expect(title.fontWeight, FontWeight.w600);
      expect(title.letterSpacing, -0.2);
      expect(caption.height, 1.45);
    });
  });
}
