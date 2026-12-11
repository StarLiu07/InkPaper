import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:inkpaper/themes/app_theme.dart';

/// 笔记操作的悬浮卡片外壳：三点菜单、删除确认、删除结果提示共用这一套。
///
/// 抽出来是因为它们本来就是同一个东西的三种状态：菜单浮在卡片右上角、
/// 确认框浮在屏幕中央、删除结果浮在底部。三处各写一遍材质，圆角、阴影、
/// 底色的数值迟早会分叉，看起来就像三个应用弹出的框。
///
/// 材质与「液态玻璃 + 素纸」统一：半透纸面 + 发丝描边，背后内容透过
/// `BackdropFilter` 晕开，不再是一块实心 iOS 灰。
class NoteActionCard extends StatelessWidget {
  /// 创建笔记操作卡片。
  const NoteActionCard({required this.child, super.key});

  /// 卡片内容。
  final Widget child;

  /// 卡片圆角，与三点菜单一致。
  static const double radius = 20;

  /// 危险操作的印泥红。
  static const Color danger = AppTheme.errorColor;

  /// 纸面底色。`SnackBar` 直接拿它铺底，所以这里返回不透明色。
  static Color surfaceOf(bool isDarkMode) =>
      isDarkMode ? AppTheme.darkCardColor : AppTheme.surfaceColor;

  /// 卡片内的发丝分隔线颜色。
  static Color dividerOf(bool isDarkMode) => AppTheme.hairlineColor(isDarkMode);

  /// 玻璃壳的背景模糊强度。
  static const double blurSigma = 18;

  @override
  Widget build(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final borderRadius = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: isDarkMode
            ? const <BoxShadow>[]
            : <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.10),
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: surfaceOf(isDarkMode).withValues(alpha: 0.92),
              borderRadius: borderRadius,
              border: Border.fromBorderSide(
                AppTheme.hairlineBorder(isDarkMode),
              ),
            ),
            child: Material(
              color: Colors.transparent,
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// 卡片里的一行：图标、文字、可选尾部。危险行整行变红。
class NoteActionCardRow extends StatelessWidget {
  /// 创建卡片行。
  const NoteActionCardRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.isDanger = false,
    this.trailing,
    this.fontSize = 15,
    super.key,
  });

  /// 前置图标。
  final IconData icon;

  /// 行文案。
  final String label;

  /// 点按回调。
  final VoidCallback onTap;

  /// 是否危险操作（整行印泥红）。
  final bool isDanger;

  /// 尾部部件。
  final Widget? trailing;

  /// 文案字号，默认 `15`。
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    final textColor = isDanger ? NoteActionCard.danger : onSurface;
    final iconColor =
        isDanger ? NoteActionCard.danger : onSurface.withValues(alpha: 0.62);

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Row(
          children: [
            Icon(icon, size: 20, color: iconColor),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(fontSize: fontSize, color: textColor),
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      ),
    );
  }
}

/// 卡片内的 0.75dp 发丝分隔线。
class NoteActionCardDivider extends StatelessWidget {
  /// 创建分隔线。
  const NoteActionCardDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    return Divider(
      height: 0.75,
      thickness: 0.75,
      color: NoteActionCard.dividerOf(isDarkMode),
    );
  }
}
