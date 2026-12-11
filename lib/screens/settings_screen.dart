import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/menu_list.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context);
    return GlassScaffold(
      appBar: GlassScaffold.buildGlassAppBar(
        context,
        title: l10n?.settings ?? '设置',
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                MenuSection(
                  title: l10n?.settingsGeneral ?? '通用',
                  children: [
                    MenuRow(
                      icon: Icons.tune_rounded,
                      title: l10n?.preferences ?? '偏好设置',
                      onTap: () => context.push('/preferences'),
                    ),
                    MenuRow(
                      icon: Icons.hub_outlined,
                      title: l10n?.aiSettings ?? 'AI 助手',
                      onTap: () => context.push('/ai-settings'),
                    ),
                  ],
                ),
                MenuSection(
                  title: l10n?.settingsDataManagement ?? '数据管理',
                  children: [
                    MenuRow(
                      icon: Icons.backup_outlined,
                      title: l10n?.importExport ?? '备份与导入',
                      onTap: () => context.push('/settings/import-export'),
                    ),
                    MenuRow(
                      icon: Icons.drafts_outlined,
                      title: '草稿箱',
                      onTap: () => context.push('/draft-box'),
                    ),
                    MenuRow(
                      icon: Icons.cleaning_services_outlined,
                      title: l10n?.dataCleanup ?? '数据清理',
                      onTap: () => context.push('/data-cleanup'),
                    ),
                  ],
                ),
                MenuSection(
                  title: l10n?.advancedSettings ?? '高级',
                  children: [
                    MenuRow(
                      icon: Icons.science_outlined,
                      title: l10n?.laboratory ?? '实验室',
                      onTap: () => context.push('/laboratory'),
                    ),
                  ],
                ),
                MenuSection(
                  title: l10n?.settingsSupport ?? '支持',
                  children: [
                    MenuRow(
                      icon: Icons.help_outline_rounded,
                      title: l10n?.help ?? '帮助',
                      onTap: () => context.push('/settings/help'),
                    ),
                    MenuRow(
                      icon: Icons.info_outline_rounded,
                      title: l10n?.about ?? '关于',
                      onTap: () => context.push('/settings/about'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
