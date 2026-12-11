import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/glass_surface.dart';

/// 「原则与决策」系列界面使用的语义色调。
enum PrincipleDecisionSemanticTone {
  /// 成功 / 已完成。
  success,

  /// 警示 / 待确认。
  warning,

  /// 错误 / 冲突。
  error,

  /// 信息 / 提示。
  info,

  /// 主操作 / 强调。
  primary,

  /// 中性 / 未分类。
  neutral,
}

/// 单一语义色调的前景、背景与描边配色。
class PrincipleDecisionToneStyle {
  /// 创建一套语义色调配色。
  const PrincipleDecisionToneStyle({
    required this.foreground,
    required this.background,
    required this.border,
  });

  /// 文字与图标颜色（与背景对比度不低于 4.5:1）。
  final Color foreground;

  /// 胶囊 / 横幅背景色（带透明度，需叠加在卡片底色上使用）。
  final Color background;

  /// 描边颜色（带透明度）。
  final Color border;
}

/// 高对比度（WCAG AA 不低于 4.5:1）语义调色板。
abstract final class PrincipleDecisionPalette {
  /// 解析指定色调在当前主题下的配色。
  static PrincipleDecisionToneStyle resolve(
    ThemeData theme,
    PrincipleDecisionSemanticTone tone,
  ) {
    final isDark = theme.brightness == Brightness.dark;
    final foreground = _foreground(tone, isDark: isDark);
    return PrincipleDecisionToneStyle(
      foreground: foreground,
      background: foreground.withValues(alpha: isDark ? 0.16 : 0.09),
      border: foreground.withValues(alpha: isDark ? 0.34 : 0.24),
    );
  }

  /// 当前主题下卡片与表单的底色。
  static Color surfaceColor(ThemeData theme) {
    return theme.brightness == Brightness.dark
        ? AppTheme.darkCardColor
        : AppTheme.surfaceColor;
  }

  /// 当前主题下的分隔线 / 描边颜色。
  static Color borderColor(ThemeData theme) {
    return theme.brightness == Brightness.dark
        ? AppTheme.darkDividerColor
        : AppTheme.dividerColor;
  }

  /// 把带透明度的前景色按标准 source-over 公式合成到底色上。
  static Color compositeOver(Color foreground, Color background) {
    final foregroundAlpha = foreground.a;
    if (foregroundAlpha >= 1) {
      return foreground;
    }
    if (background.a <= 0) {
      return foreground;
    }
    final outAlpha = foregroundAlpha + background.a * (1 - foregroundAlpha);
    if (outAlpha <= 0) {
      return const Color(0x00000000);
    }
    final red = (foreground.r * foregroundAlpha +
            background.r * background.a * (1 - foregroundAlpha)) /
        outAlpha;
    final green = (foreground.g * foregroundAlpha +
            background.g * background.a * (1 - foregroundAlpha)) /
        outAlpha;
    final blue = (foreground.b * foregroundAlpha +
            background.b * background.a * (1 - foregroundAlpha)) /
        outAlpha;
    return Color.fromARGB(
      _toByte(outAlpha),
      _toByte(red),
      _toByte(green),
      _toByte(blue),
    );
  }

  /// 按 WCAG 2.x 相对亮度计算两色之间的对比度。
  static double wcagContrastRatio(Color foreground, Color background) {
    final base = background.a < 1
        ? compositeOver(background, const Color(0xFFFFFFFF))
        : background;
    final top = foreground.a < 1 ? compositeOver(foreground, base) : foreground;
    final first = _relativeLuminance(top);
    final second = _relativeLuminance(base);
    final lighter = math.max(first, second);
    final darker = math.min(first, second);
    return (lighter + 0.05) / (darker + 0.05);
  }

  /// 把 0..1 的浮点通道量化为 0..255 整数通道。
  static int _toByte(double value) {
    final clamped = value.clamp(0.0, 1.0);
    return (clamped * 255).round();
  }

  /// WCAG 2.x 相对亮度。
  static double _relativeLuminance(Color color) {
    double linearize(double channel) {
      return channel <= 0.03928
          ? channel / 12.92
          : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();
    }

    return 0.2126 * linearize(color.r) +
        0.7152 * linearize(color.g) +
        0.0722 * linearize(color.b);
  }

  /// 按主题与色调返回前景色。
  static Color _foreground(
    PrincipleDecisionSemanticTone tone, {
    required bool isDark,
  }) {
    switch (tone) {
      case PrincipleDecisionSemanticTone.success:
        return isDark ? const Color(0xFF81C784) : const Color(0xFF1E6B3A);
      case PrincipleDecisionSemanticTone.warning:
        return isDark ? const Color(0xFFFFB74D) : const Color(0xFF9A5500);
      case PrincipleDecisionSemanticTone.error:
        return isDark ? const Color(0xFFF28B82) : const Color(0xFFB3261E);
      case PrincipleDecisionSemanticTone.info:
        return isDark ? const Color(0xFF80CBC4) : const Color(0xFF1A6B5C);
      case PrincipleDecisionSemanticTone.primary:
        return isDark ? AppTheme.primaryLightColor : AppTheme.primaryDarkColor;
      case PrincipleDecisionSemanticTone.neutral:
        return isDark
            ? AppTheme.darkTextSecondaryColor
            : AppTheme.textSecondaryColor;
    }
  }
}

/// 半透暖纸底：亮色 88% 纸面、暗色 84% 墨卡。
///
/// 卡片与输入框都留出这一点透明度，让 [GlassPaperBackdrop] 的水墨晕染与
/// 等高线微微透出来——只透一层，不再叠整屏背景读回，长列表照样跑满帧。
Color pdPaperSurfaceColor(ThemeData theme) {
  return theme.brightness == Brightness.dark
      ? AppTheme.darkCardColor.withValues(alpha: 0.84)
      : AppTheme.surfaceColor.withValues(alpha: 0.88);
}

/// 半透次级纸底：输入框、内嵌块用的 `surfaceSubtle` / `darkSurfaceRaised`。
Color pdInputFillColor(ThemeData theme) {
  final isDark = theme.brightness == Brightness.dark;
  return (isDark
          ? AppTheme.darkSurfaceRaisedColor
          : AppTheme.surfaceSubtleColor)
      .withValues(alpha: 0.85);
}

/// 统一的输入框装饰：半透次级纸底 + `r14` + 发丝描边。
InputDecoration pdInputDecoration(
  BuildContext context, {
  String? labelText,
  String? hintText,
  String? errorText,
  bool isDense = false,
  Widget? prefixIcon,
  Widget? suffixIcon,
}) {
  final theme = Theme.of(context);
  final isDark = theme.brightness == Brightness.dark;
  final hairline = AppTheme.hairlineBorder(isDark);
  final radius = BorderRadius.circular(14);

  OutlineInputBorder buildBorder(BorderSide side) {
    return OutlineInputBorder(borderRadius: radius, borderSide: side);
  }

  return InputDecoration(
    labelText: labelText,
    hintText: hintText,
    errorText: errorText,
    isDense: isDense,
    prefixIcon: prefixIcon,
    suffixIcon: suffixIcon,
    filled: true,
    fillColor: pdInputFillColor(theme),
    border: buildBorder(hairline),
    enabledBorder: buildBorder(hairline),
    disabledBorder: buildBorder(hairline),
    focusedBorder: buildBorder(
      BorderSide(color: theme.colorScheme.primary, width: 1.5),
    ),
    errorBorder: buildBorder(
      BorderSide(color: theme.colorScheme.error, width: 0.75),
    ),
    focusedErrorBorder: buildBorder(
      BorderSide(color: theme.colorScheme.error, width: 1.5),
    ),
  );
}

/// 展示统一的「放弃修改」确认弹窗，取消或关闭时返回 false。
Future<bool> confirmDiscardChanges(
  BuildContext context, {
  required String title,
  required String message,
  required String cancelLabel,
  required String confirmLabel,
}) async {
  const minimumSize = Size(64, 48);
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final dialogTheme = Theme.of(dialogContext);
      return AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            style: TextButton.styleFrom(minimumSize: minimumSize),
            child: Text(cancelLabel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              minimumSize: minimumSize,
              backgroundColor: dialogTheme.colorScheme.error,
              foregroundColor: dialogTheme.colorScheme.onError,
            ),
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
  return result ?? false;
}

/// 统一表面卡片：素纸纸片质感（发丝描边 + 极轻投影），可选左侧书签竖标。
class PdSurfaceCard extends StatelessWidget {
  /// 创建表面卡片。
  const PdSurfaceCard({
    required this.child,
    this.onTap,
    this.inkKey,
    this.padding = const EdgeInsets.fromLTRB(14, 12, 14, 12),
    this.borderColor,
    this.accentBarColor,
    this.borderRadius = 16,
    super.key,
  });

  /// 卡片内容。
  final Widget child;

  /// 点击回调，为空时仅展示不可点击。
  final VoidCallback? onTap;

  /// 水波纹组件的 Key，便于测试定位。
  final Key? inkKey;

  /// 内容内边距。
  final EdgeInsetsGeometry padding;

  /// 覆盖默认发丝描边颜色。
  final Color? borderColor;

  /// 卡片内左侧书签竖标颜色，为空时不绘制。
  final Color? accentBarColor;

  /// 卡片圆角。
  final double borderRadius;

  /// 书签竖标宽度与内容左移量。
  static const double _accentBarWidth = 3;
  static const double _accentBarGap = 10;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final radius = BorderRadius.circular(borderRadius);
    final accentColor = accentBarColor;
    final body = accentColor == null
        ? child
        : Stack(
            children: [
              Positioned(
                left: 0,
                top: 2,
                bottom: 2,
                width: _accentBarWidth,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: accentColor,
                    borderRadius: BorderRadius.circular(_accentBarWidth / 2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(
                  left: _accentBarWidth + _accentBarGap,
                ),
                child: child,
              ),
            ],
          );
    final content = Padding(padding: padding, child: body);
    final tapHandler = onTap;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: pdPaperSurfaceColor(theme),
        borderRadius: radius,
        border: Border.fromBorderSide(
          BorderSide(
            color: borderColor ?? AppTheme.hairlineColor(isDark),
            width: 0.75,
          ),
        ),
        boxShadow: AppTheme.paperCardShadow(isDark: isDark),
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: tapHandler == null
            ? content
            : InkWell(
                key: inkKey,
                onTap: tapHandler,
                borderRadius: radius,
                child: content,
              ),
      ),
    );
  }
}

/// 统一分组卡片：图标 + 标题 + 子内容。
class PdSectionCard extends StatelessWidget {
  /// 创建分组卡片。
  const PdSectionCard({
    required this.icon,
    required this.title,
    required this.children,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(14, 12, 14, 14),
    super.key,
  });

  /// 标题行图标。
  final IconData icon;

  /// 标题文本。
  final String title;

  /// 子内容。
  final List<Widget> children;

  /// 标题行尾部组件。
  final Widget? trailing;

  /// 内容内边距。
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final radius = BorderRadius.circular(16);
    final trailingWidget = trailing;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: pdPaperSurfaceColor(theme),
        borderRadius: radius,
        border: Border.fromBorderSide(AppTheme.hairlineBorder(isDark)),
        boxShadow: AppTheme.paperCardShadow(isDark: isDark),
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: padding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  GlassIconBadge(icon: icon, size: 26, iconSize: 15),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (trailingWidget != null) ...[
                    const SizedBox(width: 8),
                    trailingWidget,
                  ],
                ],
              ),
              const SizedBox(height: 10),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}

/// 统一底部表单外壳：拖动手柄 + 标题行 + 滚动内容 + 固定底栏。
class PdSheetFrame extends StatelessWidget {
  /// 创建底部表单外壳。
  const PdSheetFrame({
    required this.child,
    this.icon,
    this.title,
    this.subtitle,
    this.onClose,
    this.closeTooltip,
    this.footer,
    this.scrollable = true,
    this.contentPadding = const EdgeInsets.fromLTRB(20, 8, 20, 20),
    super.key,
  });

  /// 主体内容。
  final Widget child;

  /// 标题图标。
  final IconData? icon;

  /// 标题。
  final String? title;

  /// 副标题。
  final String? subtitle;

  /// 关闭回调。
  final VoidCallback? onClose;

  /// 关闭按钮提示文案。
  final String? closeTooltip;

  /// 固定在底部的操作区。
  final Widget? footer;

  /// 是否由外壳提供滚动（false 时由 child 自行滚动）。
  final bool scrollable;

  /// 内容内边距。
  final EdgeInsetsGeometry contentPadding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mediaQuery = MediaQuery.of(context);
    final bottomInset = mediaQuery.viewInsets.bottom;
    final footerWidget = footer;
    final hasHeader = title != null || onClose != null;

    final padded = Padding(padding: contentPadding, child: child);
    final Widget body;
    if (scrollable) {
      body = Flexible(
        child: SingleChildScrollView(
          padding: EdgeInsets.only(
            bottom: footerWidget == null ? bottomInset : 0,
          ),
          child: padded,
        ),
      );
    } else {
      body = Expanded(child: padded);
    }

    return GlassSheetSurface(
      // 拖手由外壳自己画，这样才能和固定底栏一起贴在纸面边缘。
      showHandle: false,
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: mediaQuery.size.height * 0.92),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 8),
              SizedBox(
                width: 36,
                height: 4,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: (theme.brightness == Brightness.dark
                            ? AppTheme.darkTextTertiaryColor
                            : AppTheme.textTertiaryColor)
                        .withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              if (hasHeader) _buildHeader(context, theme),
              body,
              if (footerWidget != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(20, 8, 20, 12 + bottomInset),
                  child: footerWidget,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, ThemeData theme) {
    final headerIcon = icon;
    final headerTitle = title;
    final headerSubtitle = subtitle;
    final closeHandler = onClose;
    final tooltip =
        closeTooltip ?? MaterialLocalizations.of(context).closeButtonTooltip;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 8, 4),
      child: Row(
        children: [
          if (headerIcon != null) ...[
            GlassIconBadge(icon: headerIcon, size: 26, iconSize: 15),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (headerTitle != null)
                  Text(
                    headerTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                if (headerSubtitle != null)
                  Text(
                    headerSubtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppTheme.textSecondaryColor,
                    ),
                  ),
              ],
            ),
          ),
          if (closeHandler != null)
            IconButton(
              onPressed: closeHandler,
              tooltip: tooltip,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              iconSize: 20,
              icon: const Icon(Icons.close),
            ),
        ],
      ),
    );
  }
}

/// 统一状态徽标（胶囊形）。
class PdStatusBadge extends StatelessWidget {
  /// 创建状态徽标。
  const PdStatusBadge({
    required this.label,
    required this.tone,
    this.icon,
    this.bordered = false,
    super.key,
  });

  /// 徽标文案。
  final String label;

  /// 语义色调。
  final PrincipleDecisionSemanticTone tone;

  /// 左侧小图标。
  final IconData? icon;

  /// 是否绘制描边。
  final bool bordered;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final toneStyle = PrincipleDecisionPalette.resolve(theme, tone);
    final badgeIcon = icon;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: toneStyle.background,
        borderRadius: BorderRadius.circular(999),
        border: bordered
            ? Border.fromBorderSide(BorderSide(color: toneStyle.border))
            : null,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (badgeIcon != null) ...[
              Icon(badgeIcon, size: 12, color: toneStyle.foreground),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: toneStyle.foreground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 统一提示横幅，支持操作按钮与关闭按钮。
class PdNoticeBanner extends StatelessWidget {
  /// 创建提示横幅。
  const PdNoticeBanner({
    required this.text,
    required this.tone,
    required this.icon,
    this.detail,
    this.actionLabel,
    this.onAction,
    this.actionKey,
    this.onDismiss,
    this.dismissTooltip,
    this.dismissKey,
    this.padding = const EdgeInsets.fromLTRB(12, 8, 8, 8),
    super.key,
  });

  /// 主文案。
  final String text;

  /// 语义色调。
  final PrincipleDecisionSemanticTone tone;

  /// 左侧图标。
  final IconData icon;

  /// 次级说明文案。
  final String? detail;

  /// 操作按钮文案。
  final String? actionLabel;

  /// 操作按钮回调。
  final VoidCallback? onAction;

  /// 操作按钮 Key。
  final Key? actionKey;

  /// 关闭回调。
  final VoidCallback? onDismiss;

  /// 关闭按钮提示文案。
  final String? dismissTooltip;

  /// 关闭按钮 Key。
  final Key? dismissKey;

  /// 内边距。
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final toneStyle = PrincipleDecisionPalette.resolve(theme, tone);
    final detailText = detail;
    final actionLabelText = actionLabel;
    final actionHandler = onAction;
    final dismissHandler = onDismiss;
    final bodyStyle =
        (theme.textTheme.bodyMedium ?? const TextStyle()).copyWith(
      color: toneStyle.foreground,
      fontWeight: FontWeight.w600,
    );
    final detailStyle =
        (theme.textTheme.bodySmall ?? const TextStyle()).copyWith(
      color: toneStyle.foreground,
    );
    final isDark = theme.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        // 半透暖纸底 + 语义色发丝描边：徽标里那抹语义色只管图标与文字，
        // 整块底不再铺彩色，免得在长列表里堆出一片色斑。
        color: pdPaperSurfaceColor(theme),
        borderRadius: BorderRadius.circular(14),
        border: Border.fromBorderSide(BorderSide(color: toneStyle.border)),
        boxShadow: AppTheme.paperCardShadow(isDark: isDark),
      ),
      child: Padding(
        padding: padding,
        child: Row(
          children: [
            GlassIconBadge(
              icon: icon,
              color: toneStyle.foreground,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(text, style: bodyStyle),
                  if (detailText != null) Text(detailText, style: detailStyle),
                ],
              ),
            ),
            if (actionLabelText != null && actionHandler != null)
              TextButton(
                key: actionKey,
                onPressed: actionHandler,
                style: TextButton.styleFrom(
                  foregroundColor: toneStyle.foreground,
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                child: Text(actionLabelText),
              ),
            if (dismissHandler != null)
              IconButton(
                key: dismissKey,
                onPressed: dismissHandler,
                tooltip: dismissTooltip ??
                    MaterialLocalizations.of(context).closeButtonTooltip,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                iconSize: 18,
                color: toneStyle.foreground,
                icon: const Icon(Icons.close),
              ),
          ],
        ),
      ),
    );
  }
}

/// 统一搜索框：浅暖灰内凹无框材质，聚焦时只留一道细青瓷描边。
class PdSearchField extends StatelessWidget {
  /// 创建搜索框。
  const PdSearchField({
    required this.controller,
    required this.hintText,
    this.onChanged,
    this.clearTooltip,
    this.enabled = true,
    this.fieldKey,
    this.clearKey,
    this.focusNode,
    super.key,
  });

  /// 文本控制器。
  final TextEditingController controller;

  /// 占位文案。
  final String hintText;

  /// 文本变化回调。
  final ValueChanged<String>? onChanged;

  /// 清除按钮提示文案。
  final String? clearTooltip;

  /// 是否可用。
  final bool enabled;

  /// 输入框 Key。
  final Key? fieldKey;

  /// 清除按钮 Key。
  final Key? clearKey;

  /// 聚焦节点，供外部展开时自动聚焦。
  final FocusNode? focusNode;

  void _handleClear() {
    controller.clear();
    onChanged?.call('');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final fillColor = pdInputFillColor(theme);
    final hintColor =
        isDark ? AppTheme.darkTextTertiaryColor : AppTheme.textTertiaryColor;
    final iconColor = theme.colorScheme.onSurfaceVariant;

    OutlineInputBorder border({Color? color}) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: color == null
              ? AppTheme.hairlineBorder(isDark)
              : BorderSide(color: color),
        );

    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, child) {
        final hasText = value.text.isNotEmpty;
        return TextField(
          key: fieldKey,
          controller: controller,
          focusNode: focusNode,
          enabled: enabled,
          onChanged: onChanged,
          textInputAction: TextInputAction.search,
          style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13.5),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: fillColor,
            hintText: hintText,
            hintStyle: TextStyle(color: hintColor, fontSize: 13.5),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
            border: border(),
            enabledBorder: border(),
            disabledBorder: border(),
            focusedBorder: border(
              color: theme.colorScheme.primary.withValues(alpha: 0.55),
            ),
            prefixIcon: Icon(Icons.search, size: 18, color: iconColor),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 38,
              minHeight: 38,
            ),
            suffixIcon: hasText
                ? IconButton(
                    key: clearKey,
                    onPressed: enabled ? _handleClear : null,
                    tooltip: clearTooltip,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 40,
                      minHeight: 40,
                    ),
                    iconSize: 16,
                    icon: Icon(Icons.clear, color: iconColor),
                  )
                : null,
            suffixIconConstraints: const BoxConstraints(
              minWidth: 40,
              minHeight: 40,
            ),
          ),
        );
      },
    );
  }
}

/// 统一 Markdown 渲染（默认可选中复制）。
class PdMarkdownContent extends StatelessWidget {
  /// 创建 Markdown 渲染组件。
  const PdMarkdownContent({
    required this.data,
    this.style,
    this.selectable = true,
    super.key,
  });

  /// Markdown 原文。
  final String data;

  /// 基础文本样式，默认跟随主题正文。
  final TextStyle? style;

  /// 是否包一层可选中区域。
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final baseSource = style ?? theme.textTheme.bodyMedium ?? const TextStyle();
    final baseStyle = baseSource.copyWith(
      height: 1.6,
      color: baseSource.color ?? theme.colorScheme.onSurface,
      fontSize: baseSource.fontSize ?? 14,
    );
    final baseTextTheme = theme.textTheme.copyWith(bodyMedium: baseStyle);
    final styleSheet = MarkdownStyleSheet.fromTheme(
      theme.copyWith(textTheme: baseTextTheme),
    ).copyWith(
      p: baseStyle,
      strong: baseStyle.copyWith(fontWeight: FontWeight.w700),
      em: baseStyle.copyWith(fontStyle: FontStyle.italic),
      listBullet: baseStyle,
      blockSpacing: 8,
      code: baseStyle.copyWith(
        fontFamily: 'monospace',
        backgroundColor: PrincipleDecisionPalette.borderColor(theme),
      ),
      blockquotePadding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      blockquoteDecoration: BoxDecoration(
        color: pdInputFillColor(theme),
        borderRadius: BorderRadius.circular(8),
        border: Border.fromBorderSide(
          BorderSide(color: PrincipleDecisionPalette.borderColor(theme)),
        ),
      ),
      blockquote: baseStyle,
    );
    // selectable 采用默认值 false，选中能力由外层 SelectionArea 提供。
    final content = MarkdownBody(
      data: data,
      softLineBreak: true,
      styleSheetTheme: MarkdownStyleSheetBaseTheme.material,
      styleSheet: styleSheet,
    );
    return selectable ? SelectionArea(child: content) : content;
  }
}
