import 'package:flutter/material.dart';
import 'package:inkpaper/models/app_config_model.dart' as models;
import 'package:inkpaper/models/imported_interface_font.dart';

/// 全站圆角 Token 阶梯（组件主题与材质原语的唯一圆角来源）。
abstract final class AppRadius {
  static const double xs = 6;
  static const double sm = 10;
  static const double md = 14;
  static const double lg = 18;
  static const double xl = 20;
  static const double sheet = 26;
  static const double pill = 999;
}

/// 全站间距 Token 阶梯（组件主题与材质原语的唯一间距来源）。
abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
}

class AppTheme {
  // 亮色模式：纯净中性灰白体系，纯墨主色与正文同色，不再使用黄米纸或青瓷绿。
  // 品牌主色（全站唯一强调色，不要扩散到 chrome 图标）
  static const Color primaryColor = Color(0xFF1C1C1E);
  static const Color primaryLightColor = Color(0xFFF5F5F7); // 暗色主色
  static const Color primaryDarkColor = Color(0xFF000000); // 主色深色变体
  static const Color accentColor = Color(0xFF6E6E73);
  // 中性暖石控件点缀（开关等），不再带黄调。
  static const Color warmStoneColor = Color(0xFFAEAEB2);

  // 亮色表面层级：纯净画布 / 纯白卡片 / 次级底
  static const Color backgroundColor = Color(0xFFF5F5F7);
  static const Color surfaceColor = Color(0xFFFFFFFF);
  // 选中行、输入框与次级底块
  static const Color surfaceSubtleColor = Color(0xFFF0F0F3);

  // 墨色文字
  static const Color textPrimaryColor = Color(0xFF1C1C1E);
  static const Color textSecondaryColor = Color(0xFF6E6E73);
  static const Color textTertiaryColor = Color(0xFF8E8E93);

  // 时间戳：首页卡片与详情页共用同一档（对齐 flomo 的 textSubtle）。
  // 与 textTertiary 同值但语义独立；不要改用 textSecondaryColor —— 那个偏深。
  static const Color timestampColor = Color(0xFF8E8E93);
  static const Color darkTimestampColor = Color(0xFF7C7C82);

  // 辅助颜色（语义色）
  static const Color dividerColor = Color(0xFFE5E5EA);
  static const Color errorColor = Color(0xFFE5484D);
  static const Color successColor = Color(0xFF30A46C);
  static const Color warningColor = Color(0xFFE59400);

  // 深色模式：纯黑 OLED 层级，靠表面层级 + hairline 表达深度，不依赖阴影。
  static const Color darkBackgroundColor = Color(0xFF000000);
  static const Color darkSurfaceColor = Color(0xFF0C0C0E);
  static const Color darkCardColor = Color(0xFF161618);
  // 卡片之上的浮层：输入框、选中块、弹出层
  static const Color darkSurfaceRaisedColor = Color(0xFF242426);
  static const Color darkDividerColor = Color(0xFF2C2C2E);
  static const Color darkTextPrimaryColor = Color(0xFFF5F5F7);
  static const Color darkTextSecondaryColor = Color(0xFFA1A1AA);
  static const Color darkTextTertiaryColor = Color(0xFF7C7C82);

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

  // 旧拟态阴影名 neuCardShadow 已删除（0 调用点）；新代码统一用
  // paperCardShadow，暗色模式靠表面层级 + hairline 表达深度。

  /// 主按钮底色：亮色纯墨、暗色纯白（在纯黑底上更清晰）。
  static Color buttonBackgroundColor({required bool isDark}) =>
      isDark ? primaryLightColor : primaryColor;

  /// 主按钮文字色：亮色白字、暗色纯黑字。
  static Color buttonForegroundColor({required bool isDark}) =>
      isDark ? darkBackgroundColor : Colors.white;

  /// 主按钮（Elevated / Filled）统一样式：主色底 + 胶囊形 + 禁用态淡出。
  static ButtonStyle _primaryButtonStyle({
    required bool isDark,
    required OutlinedBorder shape,
  }) {
    final background = buttonBackgroundColor(isDark: isDark);
    final foreground = buttonForegroundColor(isDark: isDark);
    return ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith<Color>((states) {
        if (states.contains(WidgetState.disabled)) {
          return background.withValues(alpha: 0.35);
        }
        return background;
      }),
      foregroundColor: WidgetStateProperty.resolveWith<Color>((states) {
        if (states.contains(WidgetState.disabled)) {
          return foreground.withValues(alpha: 0.7);
        }
        return foreground;
      }),
      overlayColor: WidgetStateProperty.resolveWith<Color>((states) {
        if (states.contains(WidgetState.pressed)) {
          return foreground.withValues(alpha: 0.08);
        }
        return Colors.transparent;
      }),
      elevation: const WidgetStatePropertyAll<double>(0),
      shadowColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
      padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
        EdgeInsets.symmetric(
          horizontal: AppSpacing.xl,
          vertical: AppSpacing.sm,
        ),
      ),
      minimumSize: const WidgetStatePropertyAll<Size>(Size(0, 40)),
      textStyle: const WidgetStatePropertyAll<TextStyle>(
        TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0),
      ),
      shape: WidgetStatePropertyAll<OutlinedBorder>(shape),
    );
  }

  /// 描边按钮：主色文字 + 主色发丝描边 + `r14`。
  static ButtonStyle _outlinedButtonStyle({required bool isDark}) {
    final accent = buttonBackgroundColor(isDark: isDark);
    return ButtonStyle(
      foregroundColor: WidgetStatePropertyAll<Color>(accent),
      backgroundColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
      side: WidgetStatePropertyAll<BorderSide>(
        BorderSide(color: accent.withValues(alpha: 0.45), width: 0.75),
      ),
      elevation: const WidgetStatePropertyAll<double>(0),
      padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
        EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.sm,
        ),
      ),
      minimumSize: const WidgetStatePropertyAll<Size>(Size(0, 40)),
      textStyle: const WidgetStatePropertyAll<TextStyle>(
        TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0),
      ),
      shape: const WidgetStatePropertyAll<OutlinedBorder>(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.md)),
        ),
      ),
    );
  }

  /// 文本按钮：主色文字 + `r14`，不铺底色。
  static ButtonStyle _textButtonStyle({required bool isDark}) {
    final accent = buttonBackgroundColor(isDark: isDark);
    return ButtonStyle(
      foregroundColor: WidgetStatePropertyAll<Color>(accent),
      padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
        EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
      ),
      minimumSize: const WidgetStatePropertyAll<Size>(Size(0, 36)),
      textStyle: const WidgetStatePropertyAll<TextStyle>(
        TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0),
      ),
      shape: const WidgetStatePropertyAll<OutlinedBorder>(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.md)),
        ),
      ),
    );
  }

  /// 输入框：半透次级底 + `r14` + 发丝描边，聚焦时 `1.5dp` 主色描边。
  static InputDecorationTheme _inputDecorationTheme({required bool isDark}) {
    final accent = isDark ? primaryLightColor : primaryColor;
    const radius = BorderRadius.all(Radius.circular(AppRadius.md));
    final hairline = hairlineBorder(isDark);
    return InputDecorationTheme(
      filled: true,
      fillColor: (isDark ? darkSurfaceRaisedColor : surfaceSubtleColor)
          .withValues(alpha: 0.85),
      hintStyle: TextStyle(
        color: isDark ? darkTextTertiaryColor : textTertiaryColor,
      ),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.lg,
      ),
      border: OutlineInputBorder(borderRadius: radius, borderSide: hairline),
      enabledBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: hairline,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: accent, width: 1.5),
      ),
      errorBorder: const OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: errorColor, width: 0.75),
      ),
      focusedErrorBorder: const OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: errorColor, width: 1.5),
      ),
    );
  }

  /// 卡片：`r20` + 发丝描边，零 elevation（暗色不靠阴影表达层级）。
  static CardThemeData _cardTheme({required bool isDark}) {
    return CardThemeData(
      color: isDark ? darkCardColor : surfaceColor,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(AppRadius.xl)),
        side: hairlineBorder(isDark),
      ),
    );
  }

  /// 对话框：`r20` + 发丝描边。
  static DialogThemeData _dialogTheme({required bool isDark}) {
    return DialogThemeData(
      backgroundColor: isDark ? darkCardColor : surfaceColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        side: hairlineBorder(isDark),
      ),
    );
  }

  /// 底部弹窗：顶部 `r26` + 圆角裁剪，避免纸面方角盖住圆角。
  static BottomSheetThemeData _bottomSheetTheme({required bool isDark}) {
    final surface = isDark ? darkCardColor : surfaceColor;
    return BottomSheetThemeData(
      backgroundColor: surface,
      modalBackgroundColor: surface,
      clipBehavior: Clip.antiAlias,
      dragHandleColor: (isDark ? darkTextTertiaryColor : textTertiaryColor)
          .withValues(alpha: 0.55),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.sheet),
        ),
      ),
    );
  }

  /// 开关：主色选中态，未选中用暖石 / 炭灰 token，不再落 Material 灰。
  static SwitchThemeData _switchTheme({required bool isDark}) {
    final active = isDark ? primaryLightColor : primaryColor;
    final inactiveThumb = isDark ? darkTextTertiaryColor : warmStoneColor;
    final inactiveTrack =
        isDark ? darkDividerColor : warmStoneColor.withValues(alpha: 0.30);
    return SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith<Color>((states) {
        if (states.contains(WidgetState.selected)) {
          return active;
        }
        return inactiveThumb;
      }),
      trackColor: WidgetStateProperty.resolveWith<Color>((states) {
        if (states.contains(WidgetState.selected)) {
          return active.withValues(alpha: 0.4);
        }
        return inactiveTrack;
      }),
      trackOutlineColor:
          const WidgetStatePropertyAll<Color>(Colors.transparent),
    );
  }

  // 亮/暗主题共用的中文排版基线：正文/次级/辅助三档行高，
  // 字距归零（中文不套拉丁正字距），标题 w600 克制字重、字距 -0.2。
  static TextTheme _paperTextTheme({
    required Color primary,
    required Color secondary,
  }) =>
      TextTheme(
        displayLarge: TextStyle(
          color: primary,
          fontSize: 28,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          height: 1.25,
        ),
        displayMedium: TextStyle(
          color: primary,
          fontSize: 24,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          height: 1.28,
        ),
        displaySmall: TextStyle(
          color: primary,
          fontSize: 22,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          height: 1.3,
        ),
        headlineLarge: TextStyle(
          color: primary,
          fontSize: 22,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          height: 1.3,
        ),
        headlineMedium: TextStyle(
          color: primary,
          fontSize: 20,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          height: 1.35,
        ),
        headlineSmall: TextStyle(
          color: primary,
          fontSize: 18,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          height: 1.35,
        ),
        titleLarge: TextStyle(
          color: primary,
          fontSize: 20,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          height: 1.35,
        ),
        titleMedium: TextStyle(
          color: primary,
          fontSize: 16,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          height: 1.4,
        ),
        titleSmall: TextStyle(
          color: primary,
          fontSize: 14,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          height: 1.4,
        ),
        bodyLarge: TextStyle(
          color: primary,
          fontSize: 15,
          fontWeight: FontWeight.w400,
          letterSpacing: 0,
          height: 1.6,
        ),
        bodyMedium: TextStyle(
          color: secondary,
          fontSize: 14,
          fontWeight: FontWeight.w400,
          letterSpacing: 0,
          height: 1.55,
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
    const pillShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(AppRadius.pill)),
    );

    return ThemeData(
      useMaterial3: true,
      primaryColor: primaryColor,
      fontFamily: baseFontStyle?.fontFamily,
      // InkPaper 只维护 Android 触屏：一旦硬件键 / 返回键 / IME 让 FocusManager
      // 进入 traditional 高亮模式，Material 默认的灰色 focus / hover 叠层会在
      // 任意 InkWell / ListTile 上留一块常驻深灰黑框。全站不需要键鼠高亮。
      focusColor: Colors.transparent,
      hoverColor: Colors.transparent,
      colorScheme: const ColorScheme.light(
        primary: primaryColor,
        secondary: accentColor,
        onSecondary: Colors.white,
        onSurface: textPrimaryColor,
        error: errorColor,
        // 显式覆盖 M3 默认的紫灰描边：默认值在纯白底上会冒出纯黑/发紫硬线。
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
          letterSpacing: -0.2,
        ),
        iconTheme: const IconThemeData(color: textSecondaryColor),
      ),
      textTheme: _paperTextTheme(
        primary: textPrimaryColor,
        secondary: textSecondaryColor,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: _primaryButtonStyle(isDark: false, shape: const StadiumBorder()),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: _primaryButtonStyle(isDark: false, shape: const StadiumBorder()),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: _outlinedButtonStyle(isDark: false),
      ),
      textButtonTheme: TextButtonThemeData(
        style: _textButtonStyle(isDark: false),
      ),
      inputDecorationTheme: _inputDecorationTheme(isDark: false),
      cardTheme: _cardTheme(isDark: false),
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
        shape: pillShape,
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
      bottomSheetTheme: _bottomSheetTheme(isDark: false),
      dialogTheme: _dialogTheme(isDark: false),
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
      switchTheme: _switchTheme(isDark: false),
    );
  }

  // 暗色主题
  static ThemeData darkTheme({
    String fontFamily = models.AppConfig.FONT_FAMILY_DEFAULT,
  }) {
    final baseFontStyle = getFontStyle(fontFamily);
    const pillShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(AppRadius.pill)),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      primaryColor: primaryLightColor,
      fontFamily: baseFontStyle?.fontFamily,
      // 同亮色：暗色下的 Material 默认 focus / hover 叠层更接近纯黑，一旦被
      // 硬件键触发就会在纯黑纸面上糊出黑块，这里统一关掉。
      focusColor: Colors.transparent,
      hoverColor: Colors.transparent,
      colorScheme: const ColorScheme.dark(
        primary: primaryLightColor,
        secondary: darkTextSecondaryColor,
        surface: darkSurfaceColor,
        onSurface: darkTextPrimaryColor,
        error: errorColor,
        onError: Colors.white,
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
          letterSpacing: -0.2,
        ),
        iconTheme: const IconThemeData(color: darkTextSecondaryColor),
      ),
      textTheme: _paperTextTheme(
        primary: darkTextPrimaryColor,
        secondary: darkTextSecondaryColor,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: _primaryButtonStyle(isDark: true, shape: const StadiumBorder()),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: _primaryButtonStyle(isDark: true, shape: const StadiumBorder()),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: _outlinedButtonStyle(isDark: true),
      ),
      textButtonTheme: TextButtonThemeData(
        style: _textButtonStyle(isDark: true),
      ),
      inputDecorationTheme: _inputDecorationTheme(isDark: true),
      cardTheme: _cardTheme(isDark: true),
      iconTheme: const IconThemeData(
        color: darkTextSecondaryColor,
        size: 20,
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: primaryLightColor,
        foregroundColor: darkBackgroundColor,
        elevation: 0,
        shape: CircleBorder(),
      ),
      bottomSheetTheme: _bottomSheetTheme(isDark: true),
      dialogTheme: _dialogTheme(isDark: true),
      tabBarTheme: TabBarThemeData(
        labelColor: primaryLightColor,
        unselectedLabelColor: darkTextSecondaryColor,
        indicatorColor: primaryLightColor,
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
        shape: pillShape,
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
      switchTheme: _switchTheme(isDark: true),
      listTileTheme: const ListTileThemeData(
        tileColor: Colors.transparent,
        iconColor: darkTextSecondaryColor,
        textColor: darkTextPrimaryColor,
      ),
    );
  }
}
