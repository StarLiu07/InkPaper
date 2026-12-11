import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/menu_list.dart';

/// 导入导出主页面
/// 提供各种导入导出功能的入口
class ImportExportMainScreen extends StatelessWidget {
  const ImportExportMainScreen({super.key});

  String _text(BuildContext context, String zh, String en) =>
      Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context);
    final secondaryColor =
        Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.68);

    return GlassScaffold(
      appBar: GlassScaffold.buildGlassAppBar(
        context,
        title: l10n?.importExport ?? '备份与导入',
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: <Widget>[
                MenuSection(
                  title: _text(context, '备份与同步', 'Backup & sync'),
                  children: <Widget>[
                    MenuRow(
                      icon: Icons.backup_rounded,
                      title: l10n?.localBackupRestore ?? '本地备份与恢复',
                      subtitle: l10n?.localBackupDescription ??
                          '备份数据到本地文件，或从本地文件恢复数据',
                      onTap: () =>
                          context.push('/settings/local-backup-restore'),
                    ),
                    MenuRow(
                      icon: Icons.cloud_sync_rounded,
                      title: l10n?.webdavSync ?? 'WebDAV 备份与恢复',
                      subtitle: _text(
                        context,
                        '通过 WebDAV 服务（如坚果云）在多台设备间备份与恢复数据',
                        'Back up and restore across devices through a WebDAV '
                            'service such as Nutstore',
                      ),
                      onTap: () => context.push('/webdav-settings'),
                    ),
                  ],
                ),
                MenuSection(
                  title: _text(context, '导入笔记', 'Import notes'),
                  children: <Widget>[
                    MenuRow(
                      icon: Icons.file_download_rounded,
                      title: l10n?.flomoImport ?? 'Flomo 笔记导入',
                      subtitle: l10n?.flomoImportDescription ??
                          '从 Flomo 导出的 HTML 文件导入笔记',
                      onTap: () => context.push('/settings/flomo-import'),
                    ),
                    MenuRow(
                      icon: Icons.download_for_offline_rounded,
                      title: l10n?.memosImport ?? '从 Memos 导入',
                      subtitle: l10n?.memosImportDescription ??
                          '填写服务器地址和访问令牌，把 Memos 里的笔记读到本机',
                      onTap: () => context.push('/settings/memos-import'),
                    ),
                  ],
                ),
                PaperSurfaceCard(
                  borderRadius: 18,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const GlassIconBadge(icon: Icons.info_outline_rounded),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _text(
                            context,
                            '提示：建议定期备份数据，以防数据丢失。导入数据前请仔细检查文件格式。',
                            'Tip: back up regularly to avoid data loss. Check '
                                'the file format before importing.',
                          ),
                          style: TextStyle(
                            color: secondaryColor,
                            fontSize: 14,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
