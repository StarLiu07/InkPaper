import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:inkpaper/themes/app_theme.dart';

const menuListDensity = VisualDensity(vertical: -2);

class CompactMenuSwitch extends StatelessWidget {
  const CompactMenuSwitch({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Transform.scale(
      scale: 0.88,
      alignment: AlignmentDirectional.centerEnd,
      transformHitTests: false,
      child: Switch(
        value: value,
        onChanged: onChanged,
        dragStartBehavior: DragStartBehavior.down,
        materialTapTargetSize: MaterialTapTargetSize.padded,
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        // Material uses the same thumb radius in both states when an icon
        // slot is present. An empty icon keeps the thumb plain.
        thumbIcon: const WidgetStatePropertyAll(Icon(null)),
        activeTrackColor:
            isDark ? const Color(0xFF408873) : AppTheme.primaryColor,
        inactiveTrackColor:
            isDark ? AppTheme.darkTextTertiaryColor : AppTheme.dividerColor,
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    );
  }
}

class MenuSwitch extends StatelessWidget {
  const MenuSwitch({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final foreground = Theme.of(context).colorScheme.onSurface;
    return MergeSemantics(
      child: ListTile(
        visualDensity: menuListDensity,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        leading: Icon(icon, color: foreground.withValues(alpha: 0.84)),
        title: Text(title),
        subtitle: Text(
          subtitle,
          style: TextStyle(color: foreground.withValues(alpha: 0.68)),
        ),
        trailing: CompactMenuSwitch(value: value, onChanged: onChanged),
        onTap: () => onChanged(!value),
      ),
    );
  }
}

class MenuSection extends StatelessWidget {
  const MenuSection({required this.title, required this.children, super.key});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Text(
              title,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.68),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          ...children,
        ],
      ),
    );
  }
}

class MenuRow extends StatelessWidget {
  const MenuRow({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.value,
    this.iconColor,
    this.trailingIcon = Icons.chevron_right_rounded,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String? value;
  final Color? iconColor;
  final IconData trailingIcon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = Theme.of(context).colorScheme.onSurface;
    final secondary = foreground.withValues(alpha: 0.68);
    final subtitle = this.subtitle;
    final value = this.value;
    return ListTile(
      visualDensity: menuListDensity,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading:
          Icon(icon, color: iconColor ?? foreground.withValues(alpha: 0.84)),
      title: Text(title),
      subtitle: subtitle == null
          ? null
          : Text(subtitle, style: TextStyle(color: secondary)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (value != null) Text(value, style: TextStyle(color: secondary)),
          Icon(trailingIcon, color: foreground.withValues(alpha: 0.52)),
        ],
      ),
      onTap: onTap,
    );
  }
}
