import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/menu_list.dart';

/// 实验室
/// 收纳实验性或面向进阶用户的功能入口
class LaboratoryScreen extends StatelessWidget {
  const LaboratoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context);
    final isEnglish = Localizations.localeOf(context).languageCode != 'zh';

    return GlassScaffold(
      appBar: GlassScaffold.buildGlassAppBar(
        context,
        title: l10n?.laboratory ?? '实验室',
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                _buildIntro(context, l10n),
                MenuSection(
                  title: isEnglish ? 'Features' : '功能入口',
                  children: [
                    MenuRow(
                      icon: Icons.bubble_chart_outlined,
                      title: l10n?.cognitiveMap ?? '认知地图',
                      subtitle: l10n?.cognitiveMapDescription ??
                          '在本机按主题整理笔记，查看笔记之间的联系',
                      onTap: () => context.pushNamed('cognitiveMap'),
                    ),
                    MenuRow(
                      icon: Icons.dashboard_customize_outlined,
                      title: l10n?.noteCardSplit ?? '拆成卡片',
                      subtitle: l10n?.noteCardSplitDescription ??
                          '将一条笔记整理成可编辑的卡片，保存后可回到原笔记',
                      onTap: () => _openNoteCardSplit(context),
                    ),
                    MenuRow(
                      icon: Icons.auto_stories_rounded,
                      title: l10n?.wereadSync ?? '微信读书笔记同步',
                      subtitle: l10n?.wereadSyncDescription ??
                          '把微信读书的划线与想法增量导入本地，一条划线一条笔记',
                      onTap: () => context.push('/settings/weread-sync'),
                    ),
                    MenuRow(
                      icon: Icons.sync_rounded,
                      title: l10n?.notionSync ?? 'Notion 同步',
                      subtitle: l10n?.notionSyncDescription ??
                          '将笔记同步到 Notion，支持双向同步和自动同步',
                      onTap: () => context.push('/settings/notion-settings'),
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

  /// 顶部说明：纸面上一段低对比正文，不抢入口的注意力。
  Widget _buildIntro(BuildContext context, AppLocalizationsSimple? l10n) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 20),
      child: Text(
        l10n?.featureInDevelopment ?? '实验室功能正在重新整理，稳定后会在这里开放。',
        style: theme.textTheme.bodyMedium?.copyWith(
          height: 1.6,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Future<void> _openNoteCardSplit(BuildContext context) async {
    final source = await context.pushNamed<Note>('noteCardSplitSource');
    if (!context.mounted || source == null) {
      return;
    }
    await context.pushNamed<void>('noteCardSplitPreview', extra: source);
  }
}
