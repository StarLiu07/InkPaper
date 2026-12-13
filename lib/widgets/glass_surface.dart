// ============================================================
// 🧊 Glass-Paper Design Kit
//
// 「素纸水墨晕染 + 液态玻璃 + 青瓷印泥」的全站设计底座。AI 洞察页验证过的
// 视觉语言在这里收口成一套可复用原语，Wave 2–4 的页面只挑组件，不重复实
// 现材质：
//
// - 真玻璃（[GlassPanel] / [GlassPill] / [GlassLayerScope]）只落在有纹理、
//   有滚动内容的背景上，负责英雄卡、筛选栏、悬浮条、引导卡这类少量控件。
// - 长列表、设置行、表单区一律走轻量纸卡（[PaperSurfaceCard] /
//   [PaperGroupContainer]），不付全屏背景读回的代价，保证 120fps 滚动。
// - 会随列表滚走的胶囊标签（筛选栏、快捷入口）走 [PaperPill]：纯盒模型
//   绘制，不会像捕获式折射那样把底面画到组原点留下深灰黑框。
// - [GlassCircleButton] 这类 30dp 小圆片用同一套光学语言手绘：小控件上的
//   倒角折射几乎不可见，却要多付一次整屏采样，不值得。
//
// 底纹：[GlassPaperBackdrop] 默认不画方格网格线（用户明确要求），只保留
// 素纸渐变与左上青瓷 / 右下暖石两团水墨晕染。
// ============================================================

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';

/// 素纸 + 水墨晕染底纹。
///
/// 纯色底上的毛玻璃会发灰，这里铺两层极轻的纸面信息给折射做素材：素纸渐
/// 变底、左上青瓷 / 右下暖石两团水墨晕染。
/// [showGrid] 默认 `false`：方格网格线只在显式开启时绘制。
class GlassPaperBackdrop extends StatelessWidget {
  /// 创建纸面底纹。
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

  /// 是否渲染青瓷 / 暖石水墨晕染。
  final bool showAccents;

  /// 底纹之上的内容。
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? <Color>[
                  AppTheme.darkBackgroundColor,
                  AppTheme.darkCardColor,
                ]
              : <Color>[AppTheme.surfaceColor, AppTheme.backgroundColor],
        ),
      ),
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _PaperBackdropPainter(
                    isDark: isDark,
                    gridExtent: gridExtent,
                    showGrid: showGrid,
                    showAccents: showAccents,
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

class _PaperBackdropPainter extends CustomPainter {
  const _PaperBackdropPainter({
    required this.isDark,
    required this.gridExtent,
    required this.showGrid,
    required this.showAccents,
  });

  final bool isDark;
  final double gridExtent;
  final bool showGrid;
  final bool showAccents;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      return;
    }
    final rect = Offset.zero & size;
    if (showGrid) {
      _paintGrid(canvas, rect);
    }
    if (showAccents) {
      _paintWashes(canvas, rect);
    }
  }

  void _paintGrid(Canvas canvas, Rect rect) {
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

  void _paintWashes(Canvas canvas, Rect rect) {
    final celadon = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    _paintWash(
      canvas,
      rect,
      Offset(
        rect.left + rect.width * 0.18,
        rect.top + rect.height * 0.12,
      ),
      rect.longestSide * 0.52,
      celadon,
      isDark ? 0.10 : 0.07,
    );
    _paintWash(
      canvas,
      rect,
      Offset(
        rect.right - rect.width * 0.12,
        rect.bottom - rect.height * 0.18,
      ),
      rect.longestSide * 0.42,
      AppTheme.warmStoneColor,
      isDark ? 0.07 : 0.06,
    );
  }

  void _paintWash(
    Canvas canvas,
    Rect rect,
    Offset center,
    double radius,
    Color color,
    double alpha,
  ) {
    final paint = Paint()
      ..shader = ui.Gradient.radial(center, radius, <Color>[
        color.withValues(alpha: alpha),
        color.withValues(alpha: 0),
      ]);
    canvas.drawRect(rect, paint);
  }

  @override
  bool shouldRepaint(_PaperBackdropPainter oldDelegate) =>
      isDark != oldDelegate.isDark ||
      gridExtent != oldDelegate.gridExtent ||
      showGrid != oldDelegate.showGrid ||
      showAccents != oldDelegate.showAccents;
}

/// 液态玻璃的统一光学预设。
///
/// 真玻璃只落在有纹理 / 滚动内容的背景上；[settings] 把 iOS 27 regular 的
/// 倒角折射收窄到小控件尺度，[appearance] 再叠一层极轻的青瓷 tint，让玻璃
/// 读作「一片透过来的纸」而不是发灰的磨砂塑料。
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
      tintAmount: floating ? 0.35 : (isDark ? 0.30 : 0.20),
    ).copyWith(refractionHeight: 14, refractionAmount: 40);
  }

  /// 透出纸纹的青瓷 tint。默认亮色 0.10 / 暗色 0.16。
  static Color celadonTint({required bool isDark, double? alpha}) {
    final base = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    return base.withValues(alpha: alpha ?? (isDark ? 0.16 : 0.10));
  }

  /// 与 [settings] 配套的材质外观；[tint] 默认为 [celadonTint]。
  static LiquidGlassAppearance appearance({
    required bool isDark,
    Color? tint,
  }) {
    return LiquidGlassAppearance.ios27Regular(
      brightness: isDark ? Brightness.dark : Brightness.light,
      tint: tint ?? celadonTint(isDark: isDark),
    );
  }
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
    this.padding = const EdgeInsets.all(16),
    this.borderRadius = 20,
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

  /// 圆角，默认 `20`。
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
          highlightColor: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : AppTheme.textPrimaryColor.withValues(alpha: 0.06),
          onTap: onTap,
          onLongPress: onLongPress,
          child: content,
        ),
      );
    }

    final glass = LiquidGlass(
      shape: LiquidRoundedSuperellipse(borderRadius: borderRadius),
      shadows: shadows,
      clipBehavior: Clip.antiAlias,
      child: content,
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
    this.borderRadius = 24,
    this.minHeight = 40,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
  });

  /// 自定义前置部件；优先于 [icon]。
  final Widget? leading;

  /// 前置图标，自动套一层 [GlassIconBadge]。
  final IconData? icon;

  /// 主标签。
  final String? label;

  /// 尾部部件（数值、箭头、关闭键等）。
  final Widget? trailing;

  /// 青瓷高亮态。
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

  /// 圆角，默认 `24`。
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
      if (leading != null || icon != null) const SizedBox(width: 8),
      if (label != null) Text(label!, style: labelStyle),
      if (trailing != null) ...[
        const SizedBox(width: 8),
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
          customBorder: const StadiumBorder(),
          canRequestFocus: false,
          focusColor: Colors.transparent,
          hoverColor: Colors.transparent,
          splashFactory: NoSplash.splashFactory,
          highlightColor: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : AppTheme.textPrimaryColor.withValues(alpha: 0.06),
          onTap: onTap,
          onLongPress: onLongPress,
          child: content,
        ),
      );
    }

    final glass = LiquidGlass(
      shape: LiquidRoundedSuperellipse(borderRadius: borderRadius),
      clipBehavior: Clip.antiAlias,
      appearance: selected
          ? GlassMaterial.appearance(
              isDark: isDark,
              tint: GlassMaterial.celadonTint(isDark: isDark, alpha: 0.24),
            )
          : null,
      child: content,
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

/// 滚动容器内的素纸青瓷胶囊。
///
/// 视觉对齐期回顾页已验证过的素纸胶囊：半透纸底、选中态青瓷淡染 + 青瓷发丝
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
    this.borderRadius = 24,
    this.minHeight = 40,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    this.surfaceKey,
  });

  /// 自定义前置部件；优先于 [icon]。
  final Widget? leading;

  /// 前置图标，自动套一层 [GlassIconBadge]。
  final IconData? icon;

  /// 主标签。
  final String? label;

  /// 尾部部件（数值、箭头、关闭键等）。
  final Widget? trailing;

  /// 青瓷高亮态。
  final bool selected;

  /// 点按回调。
  final VoidCallback? onTap;

  /// 长按回调。
  final VoidCallback? onLongPress;

  /// 圆角，默认 `24`。
  final double borderRadius;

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
      if (leading != null || icon != null) const SizedBox(width: 8),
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
        const SizedBox(width: 8),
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
    this.padding = const EdgeInsets.all(16),
    this.borderRadius = 16,
    this.onTap,
    this.onLongPress,
  });

  /// 卡片内容。
  final Widget child;

  /// 内容内边距。
  final EdgeInsetsGeometry padding;

  /// 圆角，默认 `16`。
  final double borderRadius;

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
        onTap: onTap,
        onLongPress: onLongPress,
        child: content,
      );
    }
    return DecoratedBox(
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
    this.borderRadius = 18,
    this.dividerInset = 16,
  });

  /// 分组内的行，按顺序铺在同一个纸面上。
  final List<Widget> children;

  /// 圆角，默认 `18`。
  final double borderRadius;

  /// 发丝线左右缩进，默认 `16`。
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

/// 青瓷淡底圆徽章：图标在玻璃 / 纸面上有自己的落点。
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

  /// 徽章主色，默认青瓷（亮色 [AppTheme.primaryColor] / 暗色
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
/// 一次整屏背景采样，所以这里用同一套光学语言（半透底 + 发丝描边 + 顶部
/// 高光）手绘，视觉上仍读作一颗玻璃钮。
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
    final fillTop = isDark
        ? const Color(0xFFFFFFFF).withValues(alpha: 0.14)
        : const Color(0xFFFFFFFF).withValues(alpha: 0.66);
    final fillBottom = isDark
        ? const Color(0xFFFFFFFF).withValues(alpha: 0.05)
        : const Color(0xFFFFFFFF).withValues(alpha: 0.30);
    final borderColor = isDark
        ? const Color(0xFFFFFFFF).withValues(alpha: 0.16)
        : AppTheme.hairlineColor(isDark);

    return Semantics(
      key: semanticsKey,
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[fillTop, fillBottom],
            ),
            border: Border.all(
              color:
                  enabled ? borderColor : borderColor.withValues(alpha: 0.35),
              width: 0.75,
            ),
          ),
          child: Material(
            color: Colors.transparent,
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
    );
  }

  static void _swallowTap() {}

  Widget _buildTapTarget(Color foreground) {
    return InkWell(
      customBorder: const CircleBorder(),
      canRequestFocus: false,
      focusColor: Colors.transparent,
      hoverColor: Colors.transparent,
      onTap: onTap,
      child: Icon(icon, size: iconSize, color: foreground),
    );
  }
}

/// 青瓷印泥胶囊主按钮（对齐「开始洞察」按钮）。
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
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: accent,
        foregroundColor: foreground,
        disabledBackgroundColor: accent.withValues(alpha: 0.35),
        disabledForegroundColor: foreground.withValues(alpha: 0.7),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        minimumSize: minimumSize,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: const StadiumBorder(),
        textStyle: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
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
    );
  }
}

/// 分组标题小标签。
class GlassSectionHeader extends StatelessWidget {
  /// 创建分组标题。
  const GlassSectionHeader({
    required this.title,
    super.key,
    this.padding = const EdgeInsets.fromLTRB(8, 0, 8, 8),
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

/// 素纸弹窗外壳：模糊底 + 半透纸面 + 顶部圆角 + 发丝描边 + 拖手。
class GlassSheetSurface extends StatelessWidget {
  /// 创建弹窗外壳。
  const GlassSheetSurface({
    required this.child,
    super.key,
    this.showHandle = true,
    this.borderRadius = 24,
    this.blurSigma = 18,
  });

  /// 弹窗内容。
  final Widget child;

  /// 是否绘制顶部居中拖手。
  final bool showHandle;

  /// 顶部圆角，默认 `24`。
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
                  padding: const EdgeInsets.only(top: 8, bottom: 4),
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
              borderRadius: BorderRadius.circular(22),
              side: AppTheme.hairlineBorder(isDark),
            ),
          ),
        ),
        child: builder(dialogContext),
      );
    },
  );
}

/// 把整个页面铺在素纸底纹上的脚手架。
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

  /// 是否渲染水墨晕染。
  final bool showAccents;

  /// 构建统一材质的透明 AppBar。
  ///
  /// 标题居中 `18sp w600`，导航按钮统一青瓷色：抽屉入口用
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
