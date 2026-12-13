import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:inkpaper/themes/app_theme.dart';

/// 启动封面 · 方案 C「墨韵涟漪（Zen Ink Ripple）」。
///
/// 由 `runApp` 直接挂载在 [MaterialApp] 之前，此时既没有 `Theme.of` 也没有
/// 本地化上下文，因此：
/// - 明暗只跟随系统亮度（可用 [brightnessOverride] 覆盖，供测试使用）；
/// - 颜色取自 [AppTheme] 常量，文字样式就地声明；
/// - 根节点自带 [Directionality] / [DefaultTextStyle]，杜绝黄色双下划线；
/// - 没有 `MediaQuery` 祖先时（裸 `runApp`）用 [MediaQuery.fromView] 补一个，
///   让底部落款仍能通过 [SafeArea] 避开系统手势条。
class StartupCover extends StatefulWidget {
  const StartupCover({
    super.key,
    this.brightnessOverride,
    this.animate = true,
    this.onFirstFrameReady,
  });

  static const String logoAsset = 'assets/images/logo.png';
  static const String brandName = 'InkPaper';
  static const String tagline = '记录是为了成为更好的自己';
  static const String semanticsLabel = '$brandName $tagline';

  /// 覆盖系统亮度，仅用于组件测试覆盖浅 / 深两态。
  final Brightness? brightnessOverride;

  /// 三圈涟漪是否呼吸；系统开启「移除动画」时会自动关闭。
  final bool animate;

  /// logo 首帧（或加载失败兜底）后回调一次，用于移除原生开屏。
  final VoidCallback? onFirstFrameReady;

  @override
  State<StartupCover> createState() => _StartupCoverState();
}

class _StartupCoverState extends State<StartupCover>
    with SingleTickerProviderStateMixin {
  static const Duration _breathPeriod = Duration(milliseconds: 2600);

  late final AnimationController _breathController;
  late final Animation<double> _breath;

  bool _animateEnabled = false;
  bool _firstFrameNotified = false;

  @override
  void initState() {
    super.initState();
    _breathController = AnimationController(
      vsync: this,
      duration: _breathPeriod,
    );
    _breath = _breathController.drive(
      CurveTween(curve: Curves.easeInOutSine),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncBreath();
  }

  @override
  void didUpdateWidget(covariant StartupCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate != widget.animate) {
      _syncBreath();
    }
  }

  @override
  void dispose() {
    _breathController.dispose();
    super.dispose();
  }

  void _syncBreath() {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _animateEnabled = widget.animate && !reduceMotion;
    if (_animateEnabled) {
      if (!_breathController.isAnimating) {
        _breathController.repeat(reverse: true);
      }
    } else {
      _breathController
        ..stop()
        ..value = 0;
    }
  }

  void _notifyFirstFrame() {
    if (_firstFrameNotified) {
      return;
    }
    _firstFrameNotified = true;
    final callback = widget.onFirstFrameReady;
    if (callback == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => callback());
  }

  Widget _buildLogoFrame(
    BuildContext context,
    Widget child,
    int? frame,
    bool wasSynchronouslyLoaded,
  ) {
    if (wasSynchronouslyLoaded || frame != null) {
      _notifyFirstFrame();
    }
    return child;
  }

  Widget _buildLogoError(
    BuildContext context,
    Object error,
    StackTrace? stackTrace,
  ) {
    _notifyFirstFrame();
    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    final brightness = widget.brightnessOverride ??
        MediaQuery.maybePlatformBrightnessOf(context) ??
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final palette = _CoverPalette.of(brightness);
    final hasMediaQuery = MediaQuery.maybeOf(context) != null;

    Widget cover = DecoratedBox(
      key: const Key('startupCoverBackground'),
      decoration: BoxDecoration(gradient: palette.backgroundGradient),
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // 竖屏时完整 248 的外框（236 外环 + 呼吸缩放余量）；
            // 极矮的横屏里按可用高度收缩，避免 Column 溢出。
            final emblemExtent = math.min(
              _StartupEmblem.extent,
              constraints.maxHeight * 0.44,
            );
            return Column(
              children: [
                const Spacer(flex: 6),
                SizedBox.square(
                  dimension: emblemExtent,
                  child: FittedBox(
                    child: SizedBox.square(
                      dimension: _StartupEmblem.extent,
                      child: _StartupEmblem(
                        palette: palette,
                        breath: _breath,
                        animated: _animateEnabled,
                        frameBuilder: _buildLogoFrame,
                        errorBuilder: _buildLogoError,
                      ),
                    ),
                  ),
                ),
                const Spacer(flex: 5),
                Padding(
                  padding: const EdgeInsets.only(bottom: 40),
                  child: _BrandSignature(palette: palette),
                ),
              ],
            );
          },
        ),
      ),
    );

    if (!hasMediaQuery) {
      cover = MediaQuery.fromView(view: View.of(context), child: cover);
    }

    return Directionality(
      textDirection: TextDirection.ltr,
      child: Semantics(
        container: true,
        excludeSemantics: true,
        label: StartupCover.semanticsLabel,
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: palette.overlayStyle,
          child: DefaultTextStyle(
            style: const TextStyle(
              color: Color(0xFF1F2421),
              decoration: TextDecoration.none,
            ),
            textAlign: TextAlign.center,
            child: cover,
          ),
        ),
      ),
    );
  }
}

/// 中心图标：三圈同心涟漪 + 青瓷微光晕 + 纸色圆角图标块。
class _StartupEmblem extends StatelessWidget {
  const _StartupEmblem({
    required this.palette,
    required this.breath,
    required this.animated,
    required this.frameBuilder,
    required this.errorBuilder,
  });

  /// 外环 236 + 两侧各 6 的呼吸缩放余量，避免描边被 Stack 裁掉。
  static const double extent = 248;
  static const double iconExtent = 92;
  static const double iconRadius = 26;
  static const double glowExtent = 152;

  final _CoverPalette palette;
  final Animation<double> breath;
  final bool animated;
  final ImageFrameBuilder frameBuilder;
  final ImageErrorWidgetBuilder errorBuilder;

  _RipplePainter _painter(double progress) => _RipplePainter(
        innerColor: palette.rippleInner,
        middleColor: palette.rippleMiddle,
        outerColor: palette.rippleOuter,
        progress: progress,
      );

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: animated
              ? AnimatedBuilder(
                  animation: breath,
                  builder: (context, child) => CustomPaint(
                    key: const Key('startupCoverRipples'),
                    painter: _painter(breath.value),
                  ),
                )
              : CustomPaint(
                  key: const Key('startupCoverRipples'),
                  painter: _painter(0),
                ),
        ),
        Container(
          width: glowExtent,
          height: glowExtent,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [palette.glowStart, palette.glowEnd],
            ),
          ),
        ),
        Container(
          key: const Key('startupCoverLogoBadge'),
          width: iconExtent,
          height: iconExtent,
          decoration: BoxDecoration(
            color: const Color(0xFFF4F2EB),
            borderRadius: BorderRadius.circular(iconRadius),
            border: Border.all(color: palette.iconBorderColor),
            boxShadow: palette.iconShadows,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(iconRadius - 1),
            child: Image.asset(
              StartupCover.logoAsset,
              width: iconExtent,
              height: iconExtent,
              fit: BoxFit.cover,
              excludeFromSemantics: true,
              frameBuilder: frameBuilder,
              errorBuilder: errorBuilder,
            ),
          ),
        ),
      ],
    );
  }
}

/// 底部品牌落款：品牌名 + 标语。
class _BrandSignature extends StatelessWidget {
  const _BrandSignature({required this.palette});

  final _CoverPalette palette;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          StartupCover.brandName,
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w500,
            letterSpacing: 2.4,
            color: palette.brandColor,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          StartupCover.tagline,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w400,
            letterSpacing: 1.4,
            color: palette.taglineColor,
          ),
        ),
      ],
    );
  }
}

/// 方案 C 的日夜两套视觉常量。
class _CoverPalette {
  const _CoverPalette({
    required this.backgroundGradient,
    required this.overlayStyle,
    required this.rippleInner,
    required this.rippleMiddle,
    required this.rippleOuter,
    required this.glowStart,
    required this.glowEnd,
    required this.iconBorderColor,
    required this.iconShadows,
    required this.brandColor,
    required this.taglineColor,
  });

  factory _CoverPalette.of(Brightness brightness) =>
      brightness == Brightness.dark ? _dark : _light;

  static final _CoverPalette _light = _CoverPalette(
    backgroundGradient: const RadialGradient(
      center: Alignment(0, -0.16),
      radius: 1.05,
      colors: [Color(0xFFFFFFFF), Color(0xFFF6F5F0), Color(0xFFECEAE2)],
      stops: [0, 0.58, 1],
    ),
    overlayStyle: SystemUiOverlayStyle.dark.copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: const Color(0xFFECEAE2),
      // `SystemUiOverlayStyle.dark` 自带浅色导航栏图标（默认黑底场景），
      // 纸白导航栏上必须显式换回深色，否则图标看不见。
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
    rippleInner: AppTheme.primaryColor.withValues(alpha: 0.22),
    rippleMiddle: AppTheme.textPrimaryColor.withValues(alpha: 0.085),
    rippleOuter: AppTheme.textPrimaryColor.withValues(alpha: 0.045),
    glowStart: AppTheme.primaryColor.withValues(alpha: 0.11),
    glowEnd: AppTheme.primaryColor.withValues(alpha: 0),
    iconBorderColor: Colors.white.withValues(alpha: 0.90),
    iconShadows: const [
      BoxShadow(
        color: Color(0x1C192622),
        blurRadius: 28,
        offset: Offset(0, 14),
      ),
      BoxShadow(
        color: Color(0x0F192622),
        blurRadius: 6,
        offset: Offset(0, 2),
      ),
    ],
    brandColor: const Color(0xFF1F2421),
    taglineColor: AppTheme.textTertiaryColor,
  );

  static final _CoverPalette _dark = _CoverPalette(
    backgroundGradient: const RadialGradient(
      center: Alignment(0, -0.16),
      radius: 1.05,
      colors: [Color(0xFF1D2523), Color(0xFF141918), Color(0xFF0F1312)],
      stops: [0, 0.55, 1],
    ),
    overlayStyle: SystemUiOverlayStyle.light.copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: const Color(0xFF0F1312),
      systemNavigationBarIconBrightness: Brightness.light,
    ),
    rippleInner: AppTheme.primaryLightColor.withValues(alpha: 0.24),
    rippleMiddle: AppTheme.darkTextPrimaryColor.withValues(alpha: 0.09),
    rippleOuter: AppTheme.darkTextPrimaryColor.withValues(alpha: 0.045),
    glowStart: AppTheme.primaryLightColor.withValues(alpha: 0.16),
    glowEnd: AppTheme.primaryLightColor.withValues(alpha: 0),
    iconBorderColor: Colors.white.withValues(alpha: 0.16),
    iconShadows: [
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.48),
        blurRadius: 30,
        offset: const Offset(0, 14),
      ),
    ],
    brandColor: AppTheme.darkTextPrimaryColor,
    taglineColor: const Color(0xFF848C87),
  );

  final RadialGradient backgroundGradient;
  final SystemUiOverlayStyle overlayStyle;
  final Color rippleInner;
  final Color rippleMiddle;
  final Color rippleOuter;
  final Color glowStart;
  final Color glowEnd;
  final Color iconBorderColor;
  final List<BoxShadow> iconShadows;
  final Color brandColor;
  final Color taglineColor;
}

/// 三圈同心涟漪：尺寸固定，只随呼吸进度做阶梯缩放与透明度微起伏。
class _RipplePainter extends CustomPainter {
  const _RipplePainter({
    required this.innerColor,
    required this.middleColor,
    required this.outerColor,
    required this.progress,
  });

  static const double innerDiameter = 138;
  static const double middleDiameter = 186;
  static const double outerDiameter = 236;

  final Color innerColor;
  final Color middleColor;
  final Color outerColor;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;

    _paintRing(
      canvas,
      center,
      paint,
      color: innerColor,
      diameter: innerDiameter,
      strokeWidth: 0.9,
      stagger: 0.035,
    );
    _paintRing(
      canvas,
      center,
      paint,
      color: middleColor,
      diameter: middleDiameter,
      strokeWidth: 0.75,
      stagger: 0.026,
    );
    _paintRing(
      canvas,
      center,
      paint,
      color: outerColor,
      diameter: outerDiameter,
      strokeWidth: 0.75,
      stagger: 0.018,
    );
  }

  void _paintRing(
    Canvas canvas,
    Offset center,
    Paint paint, {
    required Color color,
    required double diameter,
    required double strokeWidth,
    required double stagger,
  }) {
    final scale = 1 + stagger * progress;
    paint
      ..color = color.withValues(
        alpha: color.a * (1 + 0.10 * progress),
      )
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, diameter / 2 * scale, paint);
  }

  @override
  bool shouldRepaint(covariant _RipplePainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.innerColor != innerColor ||
      oldDelegate.middleColor != middleColor ||
      oldDelegate.outerColor != outerColor;
}
