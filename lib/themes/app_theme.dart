import 'package:flutter/material.dart';
import 'package:inkpaper/models/app_config_model.dart' as models;
import 'package:inkpaper/models/imported_interface_font.dart';

class AppTheme {
  // 亮色模式：「素纸 + 深墨 + 青瓷印泥」，中性色阶与认知地图纸底对齐。
  // 品牌主色（全站唯一强调色，不要扩散到 chrome 图标）
  static const Color primaryColor = Color(0xFF2C9678);
  static const Color primaryLightColor = Color(0xFF5DB79F); // 主色浅色变体
  static const Color primaryDarkColor = Color(0xFF1A7559); // 主色深色变体
  static const Color accentColor = Color(0xFF47B995);

  // 纸白底色与表面层级
  static const Color backgroundColor = Color(0xFFF7F6F1);
  static const Color surfaceColor = Color(0xFFFCFBF7);
  // 选中行、输入框与次级底块
  static const Color surfaceSubtleColor = Color(0xFFF0EFE8);

  // 墨色文字
  static const Color textPrimaryColor = Color(0xFF232523);
  static const Color textSecondaryColor = Color(0xFF5D605D);
  static const Color textTertiaryColor = Color(0xFF838783);

  // 时间戳：首页卡片与详情页共用同一档（对齐 flomo 的 textSubtle）。
  // 与 textTertiary 同值但语义独立；不要改用 textSecondaryColor —— 那个偏深。
  static const Color timestampColor = Color(0xFF838783);
  static const Color darkTimestampColor = Color(0xFF858A86);

  // 辅助颜色
  static const Color dividerColor = Color(0xFFE7E5DC);
  static const Color errorColor = Color(0xFFE57373);
  static const Color successColor = Color(0xFF66BB6A);
  static const Color warningColor = Color(0xFFFFB74D);

  // 深色模式：深墨炭色阶，靠表面层级 + hairline 表达深度，不依赖阴影。
  static const Color darkBackgroundColor = Color(0xFF141716);
  static const Color darkSurfaceColor = Color(0xFF191D1C);
  static const Color darkCardColor = Color(0xFF212624);
  // 卡片之上的浮层：输入框、选中块、弹出层
  static const Color darkSurfaceRaisedColor = Color(0xFF2A302E);
  static const Color darkDividerColor = Color(0xFF2E3432);
  static const Color darkTextPrimaryColor = Color(0xFFF0EFEA);
  static const Color darkTextSecondaryColor = Color(0xFFB3B6B1);
  static const Color darkTextTertiaryColor = Color(0xFF858A86);

  // 统一动效：淡入与位移只用这三档时长，配同一条缓动曲线。
  static const Curve motionCurve = Curves.easeOutCubic;
  static const Duration motionFast = Duration(milliseconds: 160);
  static const Duration motionNormal = Duration(milliseconds: 220);
  static const Duration motionSlow = Duration(milliseconds: 320);

  // 8% 主文字色的发丝线：暗色模式用它替代阴影表达层级，亮色模式分担分割。
  static Color hairlineColor(bool isDark) =>
      (isDark ? darkTextPrimaryColor : textPrimaryColor)
          .withValues(alpha: 0.08);

  static BorderSide hairlineBorder(bool isDark, {double width = 0.75}) =>
      BorderSide(color: hairlineColor(isDark), width: width);

  // 纸片卡片阴影：暗色模式不用阴影，亮色只留一层极轻的中性投影。
  static List<BoxShadow> paperCardShadow({bool isDark = false}) => isDark
      ? const <BoxShadow>[]
      : [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ];

  // 旧拟态阴影名保留为代理，Wave 2/3 清完调用点后删除。
  static List<BoxShadow> neuCardShadow({bool isDark = false}) =>
      paperCardShadow(isDark: isDark);

  // 亮/暗主题共用的中文排版基线：字距归零（中文不套拉丁正字距）、
  // 正文 1.55 行高、标题不超过 w600。
  static TextTheme _paperTextTheme({
    required Color primary,
    required Color secondary,
  }) =>
      TextTheme(
        displayLarge: TextStyle(
          color: primary,
          fontSize: 28,
          fontWeight: FontWeight.w600,
          letterSpacing: 0,
          height: 1.25,
        ),
        displayMedium: TextStyle(
          color: primary,
          fontSize: 24,
          fontWeight: FontWeight.w600,
          letterSpacing: 0,
          height: 1.28,
        ),
        displaySmall: TextStyle(
          color: primary,
          fontSize: 22,
          fontWeight: FontWeight.w600,
          letterSpacing: 0,
          height: 1.3,
        ),
        headlineLarge: TextStyle(
          color: primary,
          fontSize: 22,
          fontWeight: FontWeight.w600,
          letterSpacing: 0,
          height: 1.3,
        ),
        headlineMedium: TextStyle(
          color: primary,
          fontSize: 20,
          fontWeight: FontWeight.w600,
          letterSpacing: 0,
          height: 1.35,
        ),
        headlineSmall: TextStyle(
          color: primary,
          fontSize: 18,
          fontWeight: FontWeight.w600,
          letterSpacing: 0,
          height: 1.35,
        ),
        titleLarge: TextStyle(
          color: primary,
          fontSize: 20,
          fontWeight: FontWeight.w600,
          letterSpacing: 0,
          height: 1.35,
        ),
        titleMedium: TextStyle(
          color: primary,
          fontSize: 16,
          fontWeight: FontWeight.w600,
          letterSpacing: 0,
          height: 1.4,
        ),
        titleSmall: TextStyle(
          color: primary,
          fontSize: 14,
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
          height: 1.4,
        ),
        bodyLarge: TextStyle(
          color: primary,
          fontSize: 15,
          fontWeight: FontWeight.w400,
          letterSpacing: 0,
          height: 1.55,
        ),
        bodyMedium: TextStyle(
          color: secondary,
          fontSize: 14,
          fontWeight: FontWeight.w400,
          letterSpacing: 0,
          height: 1.5,
        ),
        bodySmall: TextStyle(
          color: secondary,
          fontSize: 12,
          fontWeight: FontWeight.w400,
          letterSpacing: 0,
          height: 1.45,
        ),
        labelLarge: TextStyle(
          color: primary,
          fontSize: 13,
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
          height: 1.4,
        ),
        labelMedium: TextStyle(
          color: secondary,
          fontSize: 12,
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
          height: 1.35,
        ),
        labelSmall: TextStyle(
          color: secondary,
          fontSize: 11,
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
          height: 1.35,
        ),
      );

  static TextStyle? getFontStyle(String fontFamily) {
    final normalized = models.AppConfig.normalizeInterfaceFont(fontFamily);
    final family = switch (normalized) {
      models.AppConfig.FONT_FAMILY_DEFAULT => null,
      models.AppConfig.FONT_FAMILY_NOTO_SANS => 'sans-serif',
      models.AppConfig.FONT_FAMILY_NOTO_SERIF => 'serif',
      _ => ImportedInterfaceFont.parse(normalized)?.family ?? normalized,
    };
    return family == null ? null : TextStyle(fontFamily: family);
  }

  // 获取根据主题模式的主题
  static ThemeData getTheme(
    String mode,
    bool isDark, {
    String fontFamily = models.AppConfig.FONT_FAMILY_DEFAULT,
  }) {
    switch (mode) {
      case 'default':
      default:
        return isDark
            ? darkTheme(fontFamily: fontFamily)
            : lightTheme(fontFamily: fontFamily);
    }
  }

  // 亮色主题
  static ThemeData lightTheme({
    String fontFamily = models.AppConfig.FONT_FAMILY_DEFAULT,
  }) {
    final baseFontStyle = getFontStyle(fontFamily);

    return ThemeData(
      useMaterial3: true,
      primaryColor: primaryColor,
      fontFamily: baseFontStyle?.fontFamily,
      colorScheme: const ColorScheme.light(
        primary: primaryColor,
        secondary: accentColor,
        surface: surfaceColor,
        onSecondary: Colors.white,
        onSurface: textPrimaryColor,
        // 显式覆盖 M3 默认的紫灰描边：默认值在素纸底上会冒出纯黑/发紫硬线。
        outline: dividerColor,
        outlineVariant: dividerColor,
        onSurfaceVariant: textSecondaryColor,
      ),
      scaffoldBackgroundColor: backgroundColor,
      appBarTheme: AppBarTheme(
        backgroundColor: backgroundColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleTextStyle: TextStyle(
          fontFamily: baseFontStyle?.fontFamily,
          color: textPrimaryColor,
          fontSize: 18,
          fontWeight: FontWeight.w600,
        ),
        iconTheme: const IconThemeData(color: textSecondaryColor),
      ),
      textTheme: _paperTextTheme(
        primary: textPrimaryColor,
        secondary: textSecondaryColor,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.all<Color>(primaryColor),
          foregroundColor: WidgetStateProperty.all<Color>(Colors.white),
          textStyle: WidgetStateProperty.all<TextStyle>(
            const TextStyle(fontWeight: FontWeight.w600),
          ),
          padding: WidgetStateProperty.all<EdgeInsets>(
            const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          ),
          shape: WidgetStateProperty.all<RoundedRectangleBorder>(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          elevation: WidgetStateProperty.all(0),
          shadowColor: WidgetStateProperty.all(Colors.transparent),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceSubtleColor,
        hintStyle: const TextStyle(color: textTertiaryColor),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: primaryColor, width: 1.5),
        ),
      ),
      cardTheme: const CardThemeData(
        color: surfaceColor,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
        ),
        margin: EdgeInsets.zero,
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: primaryDarkColor,
        unselectedLabelColor: textSecondaryColor,
        indicatorColor: primaryColor,
        dividerColor: hairlineColor(false),
        dividerHeight: 0.75,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: Colors.transparent,
        selectedColor: primaryColor.withValues(alpha: 0.10),
        side: BorderSide.none,
        showCheckmark: false,
        elevation: 0,
        pressElevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        shape: const StadiumBorder(),
        labelStyle: const TextStyle(
          color: textSecondaryColor,
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
        ),
        secondaryLabelStyle: const TextStyle(
          color: primaryDarkColor,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0,
        ),
      ),
      iconTheme: const IconThemeData(
        color: textSecondaryColor,
        size: 20,
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: primaryColor,
        foregroundColor: Colors.white,
        elevation: 4,
        shape: CircleBorder(),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: surfaceColor,
        modalBackgroundColor: surfaceColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surfaceColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: textPrimaryColor,
        contentTextStyle: TextStyle(color: Colors.white),
        behavior: SnackBarBehavior.floating,
      ),
      dividerTheme: const DividerThemeData(
        color: dividerColor,
        thickness: 1,
        space: 1,
      ),
      listTileTheme: const ListTileThemeData(
        textColor: textPrimaryColor,
        iconColor: textSecondaryColor,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return primaryColor;
          }
          return Colors.grey[400];
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return primaryColor.withValues(alpha: 0.4);
          }
          return Colors.grey[300];
        }),
      ),
    );
  }

  // 暗色主题
  static ThemeData darkTheme({
    String fontFamily = models.AppConfig.FONT_FAMILY_DEFAULT,
  }) {
    final baseFontStyle = getFontStyle(fontFamily);

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      primaryColor: primaryColor,
      fontFamily: baseFontStyle?.fontFamily,
      colorScheme: const ColorScheme.dark(
        primary: primaryColor,
        secondary: primaryLightColor,
        surface: darkSurfaceColor,
        onPrimary: Colors.white,
        onSecondary: Colors.white,
        onSurface: darkTextPrimaryColor,
        // 与亮色对齐：描边走炭色分隔线，不留 M3 默认灰白硬线。
        outline: darkDividerColor,
        outlineVariant: darkDividerColor,
        onSurfaceVariant: darkTextSecondaryColor,
      ),
      scaffoldBackgroundColor: darkBackgroundColor,
      appBarTheme: AppBarTheme(
        backgroundColor: darkBackgroundColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleTextStyle: TextStyle(
          fontFamily: baseFontStyle?.fontFamily,
          color: darkTextPrimaryColor,
          fontSize: 18,
          fontWeight: FontWeight.w600,
        ),
        iconTheme: const IconThemeData(color: darkTextSecondaryColor),
      ),
      textTheme: _paperTextTheme(
        primary: darkTextPrimaryColor,
        secondary: darkTextSecondaryColor,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.all<Color>(primaryColor),
          foregroundColor: WidgetStateProperty.all<Color>(Colors.white),
          textStyle: WidgetStateProperty.all<TextStyle>(
            const TextStyle(fontWeight: FontWeight.w600),
          ),
          padding: WidgetStateProperty.all<EdgeInsets>(
            const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          ),
          shape: WidgetStateProperty.all<RoundedRectangleBorder>(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          elevation: WidgetStateProperty.all(0),
          shadowColor: WidgetStateProperty.all(Colors.transparent),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: darkSurfaceRaisedColor,
        hintStyle: const TextStyle(color: darkTextTertiaryColor),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: primaryColor, width: 1.5),
        ),
      ),
      cardTheme: const CardThemeData(
        color: darkCardColor,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
        ),
        margin: EdgeInsets.zero,
      ),
      iconTheme: const IconThemeData(
        color: darkTextSecondaryColor,
        size: 20,
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: primaryColor,
        foregroundColor: Colors.white,
        elevation: 0,
        shape: CircleBorder(),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: darkCardColor,
        modalBackgroundColor: darkCardColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: darkCardColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: primaryLightColor,
        unselectedLabelColor: darkTextSecondaryColor,
        indicatorColor: primaryColor,
        dividerColor: hairlineColor(true),
        dividerHeight: 0.75,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: Colors.transparent,
        selectedColor: primaryLightColor.withValues(alpha: 0.16),
        side: BorderSide.none,
        showCheckmark: false,
        elevation: 0,
        pressElevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        shape: const StadiumBorder(),
        labelStyle: const TextStyle(
          color: darkTextSecondaryColor,
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
        ),
        secondaryLabelStyle: const TextStyle(
          color: primaryLightColor,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0,
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: darkCardColor,
        contentTextStyle: TextStyle(color: darkTextPrimaryColor),
        behavior: SnackBarBehavior.floating,
      ),
      dividerTheme: const DividerThemeData(
        color: darkDividerColor,
        thickness: 1,
        space: 1,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return primaryColor;
          }
          return Colors.grey[600];
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return primaryColor.withValues(alpha: 0.4);
          }
          return Colors.grey[800];
        }),
      ),
      listTileTheme: const ListTileThemeData(
        tileColor: darkCardColor,
        iconColor: darkTextSecondaryColor,
        textColor: darkTextPrimaryColor,
      ),
    );
  }
}
