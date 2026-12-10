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

/// 同上，取 `AppTypography` 的响应式字阶。
Future<TextTheme> _captureAppTypography(WidgetTester tester) async {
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
  group('AppTheme 纸墨中性色阶', () {
    test('亮色用微暖纸白与深墨炭字色', () {
      expect(AppTheme.backgroundColor, const Color(0xFFF7F6F1));
      expect(AppTheme.surfaceColor, const Color(0xFFFCFBF7));
      expect(AppTheme.surfaceSubtleColor, const Color(0xFFF0EFE8));
      expect(AppTheme.textPrimaryColor, const Color(0xFF232523));
      expect(AppTheme.textSecondaryColor, const Color(0xFF5D605D));
      expect(AppTheme.textTertiaryColor, const Color(0xFF838783));
      expect(AppTheme.timestampColor, const Color(0xFF838783));
      expect(AppTheme.dividerColor, const Color(0xFFE7E5DC));
    });

    test('暗色用深墨炭层级与米白字色', () {
      expect(AppTheme.darkBackgroundColor, const Color(0xFF141716));
      expect(AppTheme.darkSurfaceColor, const Color(0xFF191D1C));
      expect(AppTheme.darkCardColor, const Color(0xFF212624));
      expect(AppTheme.darkSurfaceRaisedColor, const Color(0xFF2A302E));
      expect(AppTheme.darkDividerColor, const Color(0xFF2E3432));
      expect(AppTheme.darkTextPrimaryColor, const Color(0xFFF0EFEA));
      expect(AppTheme.darkTextSecondaryColor, const Color(0xFFB3B6B1));
      expect(AppTheme.darkTextTertiaryColor, const Color(0xFF858A86));
      expect(AppTheme.darkTimestampColor, const Color(0xFF858A86));
    });

    test('品牌翡翠青主色保持不变', () {
      expect(AppTheme.primaryColor, const Color(0xFF2C9678));
      expect(AppTheme.primaryLightColor, const Color(0xFF5DB79F));
      expect(AppTheme.primaryDarkColor, const Color(0xFF1A7559));
      expect(AppTheme.accentColor, const Color(0xFF47B995));
    });

    test('认知地图纸底与主题背景一致', () {
      // 认知地图画布硬编码这两个值（lib/widgets/cognitive_map_canvas.dart）。
      expect(AppTheme.backgroundColor, const Color(0xFFF7F6F1));
      expect(AppTheme.darkSurfaceColor, const Color(0xFF191D1C));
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

    test('neuCardShadow 仍是 paperCardShadow 的代理', () {
      expect(AppTheme.neuCardShadow(isDark: true), isEmpty);
      expect(AppTheme.neuCardShadow(), AppTheme.paperCardShadow());
    });

    test('统一动效常量', () {
      expect(AppTheme.motionCurve, Curves.easeOutCubic);
      expect(AppTheme.motionFast, const Duration(milliseconds: 160));
      expect(AppTheme.motionNormal, const Duration(milliseconds: 220));
      expect(AppTheme.motionSlow, const Duration(milliseconds: 320));
    });
  });

  group('AppTheme 主题装配', () {
    test('亮色表面层级用纸白而非纯白', () {
      final theme = AppTheme.lightTheme();
      expect(theme.scaffoldBackgroundColor, AppTheme.backgroundColor);
      expect(theme.colorScheme.surface, AppTheme.surfaceColor);
      expect(theme.cardTheme.color, AppTheme.surfaceColor);
      expect(theme.inputDecorationTheme.fillColor, AppTheme.surfaceSubtleColor);
      expect(theme.bottomSheetTheme.backgroundColor, AppTheme.surfaceColor);
      expect(theme.dialogTheme.backgroundColor, AppTheme.surfaceColor);
    });

    test('暗色表面层级 = 背景 < 表面 < 卡片 < 浮层', () {
      final theme = AppTheme.darkTheme();
      expect(theme.scaffoldBackgroundColor, AppTheme.darkBackgroundColor);
      expect(theme.colorScheme.surface, AppTheme.darkSurfaceColor);
      expect(theme.cardTheme.color, AppTheme.darkCardColor);
      expect(
        theme.inputDecorationTheme.fillColor,
        AppTheme.darkSurfaceRaisedColor,
      );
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

    test('文字主题字距归零且正文行高放宽', () {
      for (final theme in [AppTheme.lightTheme(), AppTheme.darkTheme()]) {
        final textTheme = theme.textTheme;
        expect(textTheme.bodyLarge?.letterSpacing, 0);
        expect(textTheme.bodyMedium?.letterSpacing, 0);
        expect(textTheme.bodySmall?.letterSpacing, 0);
        expect(textTheme.titleMedium?.letterSpacing, 0);
        expect(textTheme.labelLarge?.letterSpacing, 0);
        expect(textTheme.labelMedium?.letterSpacing, 0);
        expect(textTheme.labelSmall?.letterSpacing, 0);

        expect(textTheme.bodyLarge?.fontSize, 15);
        expect(textTheme.bodyLarge?.height, 1.55);
        expect(textTheme.bodyMedium?.fontSize, 14);
        expect(textTheme.bodyMedium?.height, 1.5);
        expect(textTheme.bodySmall?.fontSize, 12);
        expect(textTheme.bodySmall?.height, 1.45);
        expect(textTheme.labelSmall?.fontSize, 11);

        expect(textTheme.titleLarge?.fontWeight, FontWeight.w600);
        expect(textTheme.titleMedium?.fontWeight, FontWeight.w600);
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
    testWidgets('响应式字阶字距归零、正文行高 1.55', (tester) async {
      final theme = await _captureAppTypography(tester);

      expect(theme.bodyLarge?.letterSpacing, 0);
      expect(theme.bodyMedium?.letterSpacing, 0);
      expect(theme.bodySmall?.letterSpacing, 0);
      expect(theme.titleMedium?.letterSpacing, 0);
      expect(theme.titleSmall?.letterSpacing, 0);
      expect(theme.labelLarge?.letterSpacing, 0);
      expect(theme.labelMedium?.letterSpacing, 0);
      expect(theme.labelSmall?.letterSpacing, 0);

      expect(theme.bodyLarge?.height, 1.55);
      expect(theme.bodyMedium?.height, 1.5);
      expect(theme.bodySmall?.height, 1.45);
      expect(theme.labelSmall?.fontSize, greaterThanOrEqualTo(11));
      expect(theme.bodySmall?.fontSize, greaterThanOrEqualTo(12));
    });
  });
}
