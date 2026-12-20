// ============================================================
// 🧊 Glass-Paper Design Kit
//
// 「Apple iOS 26 纯净水晶液态玻璃 × 中性秩序」的全站设计底座。
// 视觉语言在这里收口成一套可复用原语，Wave 2–4 的页面只挑组件，不重复实
// 现材质：
//
// - 真玻璃（[GlassPanel] / [GlassPill] / [GlassLayerScope]）只落在有滚动
//   内容的背景上，负责英雄卡、筛选栏、悬浮条、引导卡这类少量控件。
// - 长列表、设置行、表单区一律走轻量纸卡（[PaperSurfaceCard] /
//   [PaperGroupContainer]），不付全屏背景读回的代价，保证 120fps 滚动。
// - 会随列表滚走的胶囊标签（筛选栏、快捷入口）走 [PaperPill]：纯盒模型
//   绘制，不会像捕获式折射那样把底面画到组原点留下深灰黑框。
// - [GlassCircleButton] 这类 30dp 小圆片用同一套光学语言手绘：小控件上的
//   倒角折射几乎不可见，却要多付一次整屏采样，不值得。
//
// 底纹：[GlassPaperBackdrop] 默认不画方格网格线，亮色为干净 #F5F5F7
// 纯净画布、暗色为纯黑 OLED #000000 画布，彻底移除旧版水墨晕染。
// ============================================================

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';

/// 纯净中性画布底纹。
///
/// 亮色呈现干净 `#F5F5F7` 画布，暗色呈现纯黑 OLED `#000000` 画布；
/// [showGrid] 默认 `false`，只在显式开启时绘制中心渐隐的细方格网格线。
/// [showAccents] 保留参数以兼容既有调用，新视觉不再绘制水墨晕染。
class GlassPaperBackdrop extends StatelessWidget {
  /// 创建纯净画布底纹。
  const GlassPaperBackdrop({
    super.key,
    this.gridExtent = 26,
    this.showGrid = false,
    this.showAccents = true,
    this.child,
  });

  /// 细方格边长，单位逻辑像素。仅 [showGrid] 为 `true` 时生效。
  final double gridExtent;

  /// 是否绘制中心渐隐的细方格网格线。默认 `false`。
  final bool showGrid;

  /// 兼容旧调用保留；纯净画布不再渲染水墨晕染。
  final bool showAccents;

  /// 底纹之上的内容。
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkBackgroundColor : AppTheme.backgroundColor,
      ),
      child: Stack(
        children: <Widget>[
          if (showGrid)
            Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _BackdropGridPainter(
                      isDark: isDark,
                      gridExtent: gridExtent,
                    ),
                  ),
                ),
              ),
            ),
          if (child != null) child!,
        ],
      ),
    );
  }
}

class _BackdropGridPainter extends CustomPainter {
  const _BackdropGridPainter({
    required this.isDark,
    required this.gridExtent,
  });

  final bool isDark;
  final double gridExtent;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      return;
    }
    final rect = Offset.zero & size;
    final ink =
        isDark ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final line = ink.withValues(alpha: isDark ? 0.055 : 0.045);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..shader = ui.Gradient.radial(
        rect.center,
        rect.longestSide * 0.55,
        <Color>[line, line.withValues(alpha: 0)],
      );
    final extent = gridExtent < 8 ? 8.0 : gridExtent;
    var x = rect.left + extent;
    while (x < rect.right) {
      canvas.drawLine(Offset(x, rect.top), Offset(x, rect.bottom), paint);
      x += extent;
    }
    var y = rect.top + extent;
    while (y < rect.bottom) {
      canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), paint);
      y += extent;
    }
  }

  @override
  bool shouldRepaint(_BackdropGridPainter oldDelegate) =>
      isDark != oldDelegate.isDark || gridExtent != oldDelegate.gridExtent;
}

/// 液态玻璃的统一光学预设。
///
/// 亮色为纯净水晶无色玻璃，暗色为纯黑曜石烟熏水晶玻璃；[settings] 把
/// iOS 27 regular 的倒角折射收窄到小控件尺度，[appearance] 叠一层纯白低
/// 透明 crystal tint，不再带青瓷绿偏色。
abstract final class GlassMaterial {
  /// 整组玻璃层的统一光学参数。
  ///
  /// [floating] 用于悬浮条 / 抬起的工具条，tint 略重一点以从内容里浮出来。
  static LiquidGlassSettings settings({
    required bool isDark,
    bool floating = false,
  }) {
    final brightness = isDark ? Brightness.dark : Brightness.light;
    return LiquidGlassSettings.ios27Regular(
      brightness: brightness,
      tintAmount: floating ? (isDark ? 0.28 : 0.24) : (isDark ? 0.22 : 0.18),
    ).copyWith(refractionHeight: 16, refractionAmount: 42);
  }

  /// 纯白低透明水晶 tint：亮色纯净无色，暗色黑曜石烟熏高光。
  static Color crystalTint({required bool isDark, double? alpha}) {
    return Colors.white.withValues(alpha: alpha ?? (isDark ? 0.16 : 0.10));
  }

  /// 兼容旧方法名，转发到 [crystalTint]。
  static Color celadonTint({required bool isDark, double? alpha}) =>
      crystalTint(isDark: isDark, alpha: alpha);

  /// 与 [settings] 配套的材质外观；[tint] 默认为 [crystalTint]。
  static LiquidGlassAppearance appearance({
    required bool isDark,
    Color? tint,
  }) {
    return LiquidGlassAppearance.ios27Regular(
      brightness: isDark ? Brightness.dark : Brightness.light,
      tint: tint ?? crystalTint(isDark: isDark),
    );
  }
}

/// 全站共用的 138° 镜面微高光边框光学常量。
abstract final class GlassSpecular {
  /// 镜面受光方向（度，顺时针自正上方）。
  static const double angleDegrees = 138;

  /// 极细镜面描边宽度。
  static const double borderWidth = 1;

  /// 按 138° 受光角生成亮 / 暗主题的镜面微高光渐变。
  static LinearGradient gradient({required bool isDark, double opacity = 1}) {
    const radians = angleDegrees * math.pi / 180;
    final dx = math.sin(radians);
    final dy = -math.cos(radians);
    return LinearGradient(
      begin: Alignment(-dx, -dy),
      end: Alignment(dx, dy),
      colors: <Color>[
        Colors.white.withValues(
          alpha: (isDark ? 0.22 : 0.78) * opacity,
        ),
        Colors.white.withValues(
          alpha: (isDark ? 0.06 : 0.18) * opacity,
        ),
        Colors.white.withValues(
          alpha: (isDark ? 0.02 : 0.04) * opacity,
        ),
      ],
      stops: const <double>[0, 0.38, 1],
    );
  }
}

/// 在任意圆角 / 圆形 / 超椭圆形状上绘制 138° 镜面微高光边框。
class GlassSpecularBorder extends StatelessWidget {
  /// 创建镜面高光边框。
  const GlassSpecularBorder({
    required this.child,
    required this.shape,
    required this.isDark,
    super.key,
    this.width = GlassSpecular.borderWidth,
    this.opacity = 1,
  });

  /// 边框内的内容。
  final Widget child;

  /// 与内容一致的形状路径。
  final OutlinedBorder shape;

  /// 是否暗色主题。
  final bool isDark;

  /// 描边宽度，默认 `1dp`。
  final double width;

  /// 描边整体透明度，用于禁用态淡出。
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      foregroundPainter: _GlassSpecularPainter(
        shape: shape,
        isDark: isDark,
        width: width,
        opacity: opacity,
      ),
      child: child,
    );
  }
}

class _GlassSpecularPainter extends CustomPainter {
  const _GlassSpecularPainter({
    required this.shape,
    required this.isDark,
    required this.width,
    required this.opacity,
  });

  final OutlinedBorder shape;
  final bool isDark;
  final double width;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || width <= 0 || opacity <= 0) {
      return;
    }
    final rect = Offset.zero & size;
    final insetRect = rect.deflate(width / 2);
    if (insetRect.isEmpty) {
      return;
    }
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..shader = GlassSpecular.gradient(
        isDark: isDark,
        opacity: opacity,
      ).createShader(rect);
    canvas.drawPath(shape.getOuterPath(insetRect), paint);
  }

  @override
  bool shouldRepaint(_GlassSpecularPainter oldDelegate) =>
      shape != oldDelegate.shape ||
      isDark != oldDelegate.isDark ||
      width != oldDelegate.width ||
      opacity != oldDelegate.opacity;
}

/// 一层液态玻璃的渲染范围。
///
/// 同一平面上的多个玻璃控件放进同一个 [GlassLayerScope]，再配合
/// `BackdropGroup` + `useBackdropGroup: true`，整屏背景只读回一次。
class GlassLayerScope extends StatelessWidget {
  /// 创建玻璃层。
  const GlassLayerScope({
    required this.child,
    super.key,
    this.useBackdropGroup = false,
    this.floating = false,
    this.settings,
    this.appearance,
  });

  /// 层内内容，至少包含一个 [LiquidGlass]。
  final Widget child;

  /// 是否复用最近的 [BackdropGroup] 背景采样。
  final bool useBackdropGroup;

  /// 悬浮条预设（tint 略重）。
  final bool floating;

  /// 覆盖默认光学参数。
  final LiquidGlassSettings? settings;

  /// 覆盖默认材质外观。
  final LiquidGlassAppearance? appearance;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return LiquidGlassLayer(
      settings: settings ??
          GlassMaterial.settings(isDark: isDark, floating: floating),
      defaultAppearance: appearance ?? GlassMaterial.appearance(isDark: isDark),
      useBackdropGroup: useBackdropGroup,
      child: child,
    );
  }
}

/// 独立液态玻璃卡片（英雄卡 / 总结卡 / 筛选栏 / 引导卡）。
///
/// 自带一层 [LiquidGlassLayer]；若外层已有一层同平面玻璃（例如整组手势
/// 容器），传 [inExistingLayer] 复用那一层，别再多读一次背景。
class GlassPanel extends StatelessWidget {
  /// 创建玻璃卡片。
  const GlassPanel({
    required this.child,
    super.key,
    this.padding = const EdgeInsets.all(AppSpacing.lg),
    this.borderRadius = AppRadius.xl,
    this.shadows = const <BoxShadow>[],
    this.onTap,
    this.onLongPress,
    this.useBackdropGroup = false,
    this.inExistingLayer = false,
    this.floating = false,
  });

  /// 卡片内容。
  final Widget child;

  /// 内容内边距。
  final EdgeInsetsGeometry padding;

  /// 圆角，默认 [AppRadius.xl]。
  final double borderRadius;

  /// 玻璃投影；暗色下建议留空，用发丝描边表达层级。
  final List<BoxShadow> shadows;

  /// 点按回调；为 `null` 时卡片不吃手势。
  final VoidCallback? onTap;

  /// 长按回调。
  final VoidCallback? onLongPress;

  /// 是否复用最近的 [BackdropGroup] 背景采样。
  final bool useBackdropGroup;

  /// 是否复用外层已有的 [LiquidGlassLayer]。
  final bool inExistingLayer;

  /// 悬浮预设（tint 略重）。
  final bool floating;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    Widget content = Padding(padding: padding, child: child);
    if (onTap != null || onLongPress != null) {
      content = Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(borderRadius),
          // 玻璃内部不再叠 Material 默认的 focus / hover / 涟漪：InkSparkle 的
          // 自定义片元着色器与 LiquidGlass 同层叠画会在点击 / 弹窗时留下黑灰
          // 残影，小控件上也读不出水花，只保留一层柔和按压高光。
          canRequestFocus: false,
          focusColor: Colors.transparent,
          hoverColor: Colors.transparent,
          splashFactory: NoSplash.splashFactory,
          splashColor: Colors.transparent,
          highlightColor: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : AppTheme.textPrimaryColor.withValues(alpha: 0.06),
          onTap: onTap,
          onLongPress: onLongPress,
          child: content,
        ),
      );
    }

    final shape = LiquidRoundedSuperellipse(borderRadius: borderRadius);
    final glass = GlassSpecularBorder(
      shape: shape,
      isDark: isDark,
      child: LiquidGlass(
        shape: shape,
        shadows: shadows,
        clipBehavior: Clip.antiAlias,
        child: content,
      ),
    );
    if (inExistingLayer) {
      return glass;
    }
    return GlassLayerScope(
      useBackdropGroup: useBackdropGroup,
      floating: floating,
      child: glass,
    );
  }
}

/// 液态玻璃胶囊（对齐 AI 洞察视角的胶囊形态）。
class GlassPill extends StatelessWidget {
  /// 创建玻璃胶囊。
  const GlassPill({
    super.key,
    this.leading,
    this.icon,
    this.label,
    this.trailing,
    this.selected = false,
    this.onTap,
    this.onLongPress,
    this.inExistingLayer = false,
    this.useBackdropGroup = false,
    this.floating = false,
    this.borderRadius = AppRadius.pill,
    this.minHeight = 40,
    this.padding = const EdgeInsets.symmetric(
      horizontal: 14,
      vertical: AppSpacing.sm,
    ),
  });

  /// 自定义前置部件；优先于 [icon]。
  final Widget? leading;

  /// 前置图标，自动套一层 [GlassIconBadge]。
  final IconData? icon;

  /// 主标签。
  final String? label;

  /// 尾部部件（数值、箭头、关闭键等）。
  final Widget? trailing;

  /// 主色高亮态。
  final bool selected;

  /// 点按回调。
  final VoidCallback? onTap;

  /// 长按回调。
  final VoidCallback? onLongPress;

  /// 是否复用外层已有的 [LiquidGlassLayer]。
  final bool inExistingLayer;

  /// 是否复用最近的 [BackdropGroup] 背景采样。
  final bool useBackdropGroup;

  /// 悬浮预设（tint 略重）。
  final bool floating;

  /// 圆角，默认 [AppRadius.pill]。
  final double borderRadius;

  /// 最小高度，默认 `40`。
  final double minHeight;

  /// 内容内边距。
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final labelStyle = theme.textTheme.bodyMedium?.copyWith(
      fontSize: 13.5,
      height: 1.2,
      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      color: selected ? accent : theme.colorScheme.onSurface,
    );

    final children = <Widget>[
      if (leading != null) leading!,
      if (leading == null && icon != null) GlassIconBadge(icon: icon!),
      if (leading != null || icon != null) const SizedBox(width: AppSpacing.sm),
      if (label != null) Text(label!, style: labelStyle),
      if (trailing != null) ...[
        const SizedBox(width: AppSpacing.sm),
        trailing!,
      ],
    ];

    Widget content = ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Padding(
        padding: padding,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: children,
        ),
      ),
    );

    if (onTap != null || onLongPress != null) {
      content = Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(borderRadius),
          customBorder: const StadiumBorder(),
          canRequestFocus: false,
          focusColor: Colors.transparent,
          hoverColor: Colors.transparent,
          splashFactory: NoSplash.splashFactory,
          splashColor: Colors.transparent,
          highlightColor: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : AppTheme.textPrimaryColor.withValues(alpha: 0.06),
          onTap: onTap,
          onLongPress: onLongPress,
          child: content,
        ),
      );
    }

    final shape = LiquidRoundedSuperellipse(borderRadius: borderRadius);
    final glass = GlassSpecularBorder(
      shape: shape,
      isDark: isDark,
      child: LiquidGlass(
        shape: shape,
        clipBehavior: Clip.antiAlias,
        appearance: selected
            ? GlassMaterial.appearance(
                isDark: isDark,
                tint: GlassMaterial.crystalTint(isDark: isDark, alpha: 0.24),
              )
            : null,
        child: content,
      ),
    );
    final pill = Semantics(
      button: onTap != null || onLongPress != null,
      selected: selected,
      child: glass,
    );
    if (inExistingLayer) {
      return pill;
    }
    return GlassLayerScope(
      useBackdropGroup: useBackdropGroup,
      floating: floating,
      child: pill,
    );
  }
}

/// 滚动容器内的素纸胶囊。
///
/// 视觉对齐期回顾页已验证过的素纸胶囊：半透纸底、选中态主色淡染 + 主色发丝
/// 描边，纯盒模型绘制。它**不能**用 [GlassPill]：[GlassLayerScope] 的捕获式
/// 折射在滚动 / 位移祖先下会把底面画到组原点，留下脱离内容的深灰半截框，所以
/// 筛选标签、快捷胶囊这类会随列表滚走的控件一律用它。
class PaperPill extends StatelessWidget {
  /// 创建素纸胶囊。
  const PaperPill({
    super.key,
    this.leading,
    this.icon,
    this.label,
    this.trailing,
    this.selected = false,
    this.onTap,
    this.onLongPress,
    double? borderRadius,
    this.minHeight = 40,
    this.padding = const EdgeInsets.symmetric(
      horizontal: 14,
      vertical: AppSpacing.sm,
    ),
    this.surfaceKey,
  }) : _borderRadius = borderRadius;

  /// 自定义前置部件；优先于 [icon]。
  final Widget? leading;

  /// 前置图标，自动套一层 [GlassIconBadge]。
  final IconData? icon;

  /// 主标签。
  final String? label;

  /// 尾部部件（数值、箭头、关闭键等）。
  final Widget? trailing;

  /// 主色高亮态。
  final bool selected;

  /// 点按回调。
  final VoidCallback? onTap;

  /// 长按回调。
  final VoidCallback? onLongPress;

  final double? _borderRadius;

  /// 圆角，默认 [AppRadius.pill]。
  double get borderRadius => _borderRadius ?? AppRadius.pill;

  /// 最小高度，默认 `40`。
  final double minHeight;

  /// 内容内边距。
  final EdgeInsetsGeometry padding;

  /// 挂在底面容器上的定位 Key，供测试与业务页断言。
  final Key? surfaceKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final paper = isDark ? AppTheme.darkCardColor : AppTheme.surfaceColor;
    final radius = BorderRadius.circular(borderRadius);
    final fill = selected
        ? Color.alphaBlend(
            accent.withValues(alpha: isDark ? 0.18 : 0.12),
            paper.withValues(alpha: isDark ? 0.82 : 0.88),
          )
        : paper.withValues(alpha: isDark ? 0.72 : 0.78);
    final border = selected
        ? BorderSide(
            color: accent.withValues(alpha: isDark ? 0.36 : 0.28),
            width: 0.75,
          )
        : AppTheme.hairlineBorder(isDark);
    final labelStyle = theme.textTheme.bodyMedium?.copyWith(
      fontSize: 13.5,
      height: 1.2,
      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      color: selected ? accent : theme.colorScheme.onSurface,
    );

    final children = <Widget>[
      if (leading != null) leading!,
      if (leading == null && icon != null) GlassIconBadge(icon: icon!),
      if (leading != null || icon != null) const SizedBox(width: AppSpacing.sm),
      if (label != null)
        Flexible(
          child: Text(
            label!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: labelStyle,
          ),
        ),
      if (trailing != null) ...<Widget>[
        const SizedBox(width: AppSpacing.sm),
        trailing!,
      ],
    ];

    Widget content = ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Padding(
        padding: padding,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: children,
        ),
      ),
    );

    if (onTap != null || onLongPress != null) {
      content = InkWell(
        borderRadius: radius,
        canRequestFocus: false,
        focusColor: Colors.transparent,
        hoverColor: Colors.transparent,
        splashFactory: NoSplash.splashFactory,
        splashColor: Colors.transparent,
        highlightColor: isDark
            ? Colors.white.withValues(alpha: 0.08)
            : AppTheme.textPrimaryColor.withValues(alpha: 0.06),
        onTap: onTap,
        onLongPress: onLongPress,
        child: content,
      );
    }

    return Semantics(
      button: onTap != null || onLongPress != null,
      selected: selected,
      child: GlassSpecularBorder(
        shape: RoundedRectangleBorder(borderRadius: radius),
        isDark: isDark,
        child: AnimatedContainer(
          key: surfaceKey,
          duration: AppTheme.motionFast,
          curve: AppTheme.motionCurve,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: radius,
            border: Border.fromBorderSide(border),
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: radius,
            clipBehavior: Clip.antiAlias,
            child: content,
          ),
        ),
      ),
    );
  }
}

/// 轻量高通透暖纸卡片。
///
/// 长列表、设置分组、表单区用它：没有背景读回，只有一层半透纸底 + 发丝
/// 描边，滚动时不掉帧。
class PaperSurfaceCard extends StatelessWidget {
  /// 创建纸卡。
  const PaperSurfaceCard({
    required this.child,
    super.key,
    this.padding = const EdgeInsets.all(AppSpacing.lg),
    double? borderRadius,
    this.onTap,
    this.onLongPress,
  }) : _borderRadius = borderRadius;

  /// 卡片内容。
  final Widget child;

  /// 内容内边距。
  final EdgeInsetsGeometry padding;

  final double? _borderRadius;

  /// 圆角，默认 [AppRadius.xl]。
  double get borderRadius => _borderRadius ?? AppRadius.xl;

  /// 点按回调。
  final VoidCallback? onTap;

  /// 长按回调。
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(borderRadius);
    Widget content = Padding(padding: padding, child: child);
    if (onTap != null || onLongPress != null) {
      content = InkWell(
        borderRadius: radius,
        canRequestFocus: false,
        focusColor: Colors.transparent,
        hoverColor: Colors.transparent,
        splashFactory: NoSplash.splashFactory,
        splashColor: Colors.transparent,
        highlightColor: isDark
            ? Colors.white.withValues(alpha: 0.08)
            : AppTheme.textPrimaryColor.withValues(alpha: 0.06),
        onTap: onTap,
        onLongPress: onLongPress,
        child: content,
      );
    }
    return GlassSpecularBorder(
      shape: RoundedRectangleBorder(borderRadius: radius),
      isDark: isDark,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isDark
              ? AppTheme.darkCardColor.withValues(alpha: 0.82)
              : AppTheme.surfaceColor.withValues(alpha: 0.88),
          borderRadius: radius,
          border: Border.fromBorderSide(AppTheme.hairlineBorder(isDark)),
          boxShadow: AppTheme.paperCardShadow(isDark: isDark),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: content,
        ),
      ),
    );
  }
}

/// 圆角纸感分组容器：多行共用一块纸面，行间用发丝线分隔。
///
/// 不用 `Card` / `Divider`：长列表里每条分隔都由固定高度的极细色块绘制，
/// 没有额外语义节点，也不会给滚动加一层昂贵的光学材质。
class PaperGroupContainer extends StatelessWidget {
  /// 创建分组容器。
  const PaperGroupContainer({
    required this.children,
    super.key,
    this.borderRadius = AppRadius.lg,
    this.dividerInset = AppSpacing.lg,
  });

  /// 分组内的行，按顺序铺在同一个纸面上。
  final List<Widget> children;

  /// 圆角，默认 [AppRadius.lg]。
  final double borderRadius;

  /// 发丝线左右缩进，默认 [AppSpacing.lg]。
  final double dividerInset;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hairline = AppTheme.hairlineColor(isDark);
    return PaperSurfaceCard(
      borderRadius: borderRadius,
      padding: EdgeInsets.zero,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (var i = 0; i < children.length; i++) ...<Widget>[
            if (i > 0)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: dividerInset),
                child: SizedBox(
                  height: 0.75,
                  child: ColoredBox(color: hairline),
                ),
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// 主色淡底圆徽章：图标在玻璃 / 纸面上有自己的落点。
class GlassIconBadge extends StatelessWidget {
  /// 创建图标徽章。
  const GlassIconBadge({
    required this.icon,
    super.key,
    this.color,
    this.size = 24,
    this.iconSize = 14,
  });

  /// 徽章图标。
  final IconData icon;

  /// 徽章主色，默认主色（亮色 [AppTheme.primaryColor] / 暗色
  /// [AppTheme.primaryLightColor]）。
  final Color? color;

  /// 徽章直径，默认 `24`。
  final double size;

  /// 图标尺寸，默认 `14`。
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent =
        color ?? (isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor);
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: accent.withValues(alpha: isDark ? 0.16 : 0.12),
          shape: BoxShape.circle,
        ),
        child: Center(
          child: Icon(icon, size: iconSize, color: accent),
        ),
      ),
    );
  }
}

/// 手绘光学玻璃圆钮。
///
/// 30dp 的小圆片上倒角折射几乎不可见，却要为 `liquid_glass_renderer` 多付
/// 一次整屏背景采样，所以这里用同一套光学语言（半透水晶底 + 1px 极细
/// 138° 镜面描边）手绘，不画任何 2007 径向高光球。
class GlassCircleButton extends StatelessWidget {
  /// 创建玻璃圆钮。
  const GlassCircleButton({
    required this.icon,
    super.key,
    this.label,
    this.onTap,
    this.semanticsKey,
    this.size = 30,
    this.iconSize = 18,
  });

  /// 图形。
  final IconData icon;

  /// 无障碍标签。
  final String? label;

  /// 点按回调；为 `null` 时按钮置灰且吞掉点击，避免穿透到下层卡片。
  final VoidCallback? onTap;

  /// 挂在 [Semantics] 上的定位 Key，供测试与业务页查找。
  final Key? semanticsKey;

  /// 直径，默认 `30`。
  final double size;

  /// 图标尺寸，默认 `18`。
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final enabled = onTap != null;
    final foreground = enabled
        ? (isDark ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor)
        : (isDark
            ? AppTheme.darkTextTertiaryColor
            : AppTheme.textTertiaryColor);
    final fill = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : AppTheme.surfaceColor.withValues(alpha: 0.72);

    return Semantics(
      key: semanticsKey,
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: GlassSpecularBorder(
          shape: const CircleBorder(),
          isDark: isDark,
          opacity: enabled ? 1 : 0.35,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: fill,
            ),
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(size / 2),
              clipBehavior: Clip.antiAlias,
              // 置灰按钮仍要吃掉这次点击：InkWell 没有 onTap 时不会进入手势竞技
              // 场，指针会穿透到下层卡片，把当前卡片的展开状态误切换掉。
              child: enabled
                  ? _buildTapTarget(foreground)
                  : GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _swallowTap,
                      child: _buildTapTarget(foreground),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  static void _swallowTap() {}

  Widget _buildTapTarget(Color foreground) {
    return InkWell(
      borderRadius: BorderRadius.circular(size / 2),
      customBorder: const CircleBorder(),
      canRequestFocus: false,
      focusColor: Colors.transparent,
      hoverColor: Colors.transparent,
      splashFactory: NoSplash.splashFactory,
      splashColor: Colors.transparent,
      highlightColor: foreground.withValues(alpha: 0.08),
      onTap: onTap,
      child: Icon(icon, size: iconSize, color: foreground),
    );
  }
}

/// 主色胶囊主按钮（对齐「开始洞察」按钮）。
class GlassPrimaryButton extends StatelessWidget {
  /// 创建主按钮。
  const GlassPrimaryButton({
    required this.label,
    super.key,
    this.onPressed,
    this.icon,
    this.minimumSize = const Size(0, 34),
  });

  /// 按钮文案。
  final String label;

  /// 点按回调；为 `null` 时置灰禁用。
  final VoidCallback? onPressed;

  /// 可选前置图标。
  final IconData? icon;

  /// 最小尺寸，默认高 `34`。
  final Size minimumSize;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final foreground = isDark ? AppTheme.darkBackgroundColor : Colors.white;
    final iconData = icon;
    return GlassSpecularBorder(
      shape: const StadiumBorder(),
      isDark: isDark,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: foreground,
          disabledBackgroundColor: accent.withValues(alpha: 0.35),
          disabledForegroundColor: foreground.withValues(alpha: 0.7),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          minimumSize: minimumSize,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: const StadiumBorder(),
          textStyle: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            letterSpacing: 0,
          ),
        ),
        child: iconData == null
            ? Text(label)
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(iconData, size: 16),
                  const SizedBox(width: 6),
                  Text(label),
                ],
              ),
      ),
    );
  }
}

/// 分组标题小标签。
class GlassSectionHeader extends StatelessWidget {
  /// 创建分组标题。
  const GlassSectionHeader({
    required this.title,
    super.key,
    this.padding = const EdgeInsets.fromLTRB(
      AppSpacing.sm,
      0,
      AppSpacing.sm,
      AppSpacing.sm,
    ),
  });

  /// 标题文案。
  final String title;

  /// 外边距，默认左右 `8`、下 `8`。
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: padding,
      child: Text(
        title,
        style: theme.textTheme.labelLarge?.copyWith(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: theme.colorScheme.onSurface.withValues(alpha: 0.62),
        ),
      ),
    );
  }
}

/// 纯净弹窗外壳：模糊底 + 半透纸面 + 顶部圆角 + 发丝描边 + 拖手。
class GlassSheetSurface extends StatelessWidget {
  /// 创建弹窗外壳。
  const GlassSheetSurface({
    required this.child,
    super.key,
    this.showHandle = true,
    this.borderRadius = AppRadius.sheet,
    this.blurSigma = 18,
  });

  /// 弹窗内容。
  final Widget child;

  /// 是否绘制顶部居中拖手。
  final bool showHandle;

  /// 顶部圆角，默认 [AppRadius.sheet]。
  final double borderRadius;

  /// 背景模糊强度，默认 `18`。
  final double blurSigma;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.vertical(top: Radius.circular(borderRadius));
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: GlassSpecularBorder(
          shape: RoundedRectangleBorder(borderRadius: radius),
          isDark: isDark,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: (isDark ? AppTheme.darkCardColor : AppTheme.surfaceColor)
                  .withValues(alpha: 0.92),
              borderRadius: radius,
              border: Border.fromBorderSide(AppTheme.hairlineBorder(isDark)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (showHandle)
                  Padding(
                    padding: const EdgeInsets.only(
                      top: AppSpacing.sm,
                      bottom: AppSpacing.xs,
                    ),
                    child: Center(
                      child: SizedBox(
                        width: 36,
                        height: 4,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: (isDark
                                    ? AppTheme.darkTextTertiaryColor
                                    : AppTheme.textTertiaryColor)
                                .withValues(alpha: 0.55),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ),
                  ),
                Flexible(child: child),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 打开统一材质的底部弹窗。
Future<T?> showGlassBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  bool isDismissible = true,
  bool enableDrag = true,
  bool useSafeArea = true,
  bool showHandle = true,
  Color? barrierColor,
  String? barrierLabel,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    useSafeArea: useSafeArea,
    backgroundColor: Colors.transparent,
    barrierColor: barrierColor,
    barrierLabel: barrierLabel,
    elevation: 0,
    builder: (sheetContext) => GlassSheetSurface(
      showHandle: showHandle,
      child: builder(sheetContext),
    ),
  );
}

/// 打开统一材质的对话框。
///
/// 只覆盖 `dialogTheme` 的圆角与描边，[builder] 仍可返回标准 `AlertDialog`，
/// 因此无障碍语义与现有测试行为都不变。
Future<T?> showGlassDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  String? barrierLabel,
}) {
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: barrierLabel,
    builder: (dialogContext) {
      final theme = Theme.of(dialogContext);
      final isDark = theme.brightness == Brightness.dark;
      return Theme(
        data: theme.copyWith(
          dialogTheme: theme.dialogTheme.copyWith(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.xl),
              side: AppTheme.hairlineBorder(isDark),
            ),
          ),
        ),
        child: builder(dialogContext),
      );
    },
  );
}

/// 把整个页面铺在纯净画布上的脚手架。
///
/// `Scaffold` 背景透明、AppBar 透明且零 elevation，页面底纹从状态栏一直
/// 透到导航栏，消除 AppBar 与内容之间的硬切缝。
class GlassScaffold extends StatelessWidget {
  /// 创建玻璃脚手架。
  const GlassScaffold({
    required this.body,
    super.key,
    this.appBar,
    this.floatingActionButton,
    this.floatingActionButtonLocation,
    this.bottomNavigationBar,
    this.drawer,
    this.endDrawer,
    this.resizeToAvoidBottomInset,
    this.extendBody = false,
    this.extendBodyBehindAppBar = false,
    this.showGrid = false,
    this.showAccents = true,
  });

  /// 页面主体。
  final Widget body;

  /// 顶部栏，推荐用 [buildGlassAppBar] 构建。
  final PreferredSizeWidget? appBar;

  /// 悬浮按钮。
  final Widget? floatingActionButton;

  /// 悬浮按钮位置。
  final FloatingActionButtonLocation? floatingActionButtonLocation;

  /// 底部导航。
  final Widget? bottomNavigationBar;

  /// 左侧抽屉。
  final Widget? drawer;

  /// 右侧抽屉。
  final Widget? endDrawer;

  /// 见 `Scaffold.resizeToAvoidBottomInset`。
  final bool? resizeToAvoidBottomInset;

  /// 见 `Scaffold.extendBody`。
  final bool extendBody;

  /// 见 `Scaffold.extendBodyBehindAppBar`。
  final bool extendBodyBehindAppBar;

  /// 是否绘制底纹网格线。默认 `false`。
  final bool showGrid;

  /// 兼容旧调用保留；纯净画布不再渲染水墨晕染。
  final bool showAccents;

  /// 构建统一材质的透明 AppBar。
  ///
  /// 标题居中 `18sp w600`，导航按钮统一主色：抽屉入口用
  /// [Icons.menu_rounded]，返回用 [Icons.arrow_back_ios_new_rounded]。不传
  /// [leading] 时，有上级路由才自动给返回键，避免顶层页凭空多一个返回。
  static AppBar buildGlassAppBar(
    BuildContext context, {
    String? title,
    Widget? titleWidget,
    List<Widget>? actions,
    Widget? leading,
    bool showMenuButton = false,
    VoidCallback? onMenuPressed,
    bool implyBack = true,
    PreferredSizeWidget? bottom,
    double toolbarHeight = kToolbarHeight,
    String menuTooltip = '菜单',
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final ink =
        isDark ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;

    var resolvedLeading = leading;
    if (resolvedLeading == null && showMenuButton) {
      resolvedLeading = Builder(
        builder: (buttonContext) => _navButton(
          context: buttonContext,
          icon: Icons.menu_rounded,
          size: 22,
          tooltip: menuTooltip,
          onPressed:
              onMenuPressed ?? () => Scaffold.of(buttonContext).openDrawer(),
        ),
      );
    } else if (resolvedLeading == null &&
        implyBack &&
        Navigator.of(context).canPop()) {
      resolvedLeading = _navButton(
        context: context,
        icon: Icons.arrow_back_ios_new_rounded,
        size: 18,
        tooltip: Localizations.of<MaterialLocalizations>(
              context,
              MaterialLocalizations,
            )?.backButtonTooltip ??
            'Back',
        onPressed: () => Navigator.of(context).maybePop(),
      );
    }

    return AppBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      centerTitle: true,
      automaticallyImplyLeading: false,
      leadingWidth: resolvedLeading == null ? null : 56,
      leading: resolvedLeading,
      title: titleWidget ?? (title == null ? null : Text(title)),
      titleTextStyle: TextStyle(
        color: ink,
        fontSize: 18,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
      ),
      iconTheme: IconThemeData(color: accent, size: 22),
      actions: actions,
      toolbarHeight: toolbarHeight,
      bottom: bottom,
    );
  }

  static Widget _navButton({
    required BuildContext context,
    required IconData icon,
    required double size,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return IconButton(
      icon: Icon(icon, size: size),
      tooltip: tooltip,
      onPressed: onPressed,
    );
  }

  @override
  Widget build(BuildContext context) {
    return GlassPaperBackdrop(
      showGrid: showGrid,
      showAccents: showAccents,
      child: SizedBox.expand(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: appBar,
          body: body,
          floatingActionButton: floatingActionButton,
          floatingActionButtonLocation: floatingActionButtonLocation,
          bottomNavigationBar: bottomNavigationBar,
          drawer: drawer,
          endDrawer: endDrawer,
          resizeToAvoidBottomInset: resizeToAvoidBottomInset,
          extendBody: extendBody,
          extendBodyBehindAppBar: extendBodyBehindAppBar,
        ),
      ),
    );
  }
}
