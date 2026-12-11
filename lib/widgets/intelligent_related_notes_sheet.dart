import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/services/random_walk_index.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/glass_surface.dart';

typedef RelatedNoteItem = ({Note note, RelatedNoteLink link, String preview});

class IntelligentRelatedNotesSheet extends StatelessWidget {
  const IntelligentRelatedNotesSheet({required this.items, super.key});

  final List<RelatedNoteItem> items;

  static Future<void> show(BuildContext context, List<RelatedNoteItem> items) =>
      showGlassBottomSheet<void>(
        context: context,
        builder: (context) => IntelligentRelatedNotesSheet(items: items),
      );

  static String _reason(RelatedNoteLink link, AppLocalizationsSimple l10n) {
    final label = switch (link.kind) {
      RelatedNoteEvidence.reference => l10n.randomWalkReference,
      RelatedNoteEvidence.backlink => l10n.randomWalkBacklink,
      RelatedNoteEvidence.text => l10n.randomWalkText,
      RelatedNoteEvidence.source => l10n.relatedNotesSameSource,
      RelatedNoteEvidence.tag => l10n.randomWalkTag,
    };
    final evidence = link.kind == RelatedNoteEvidence.tag
        ? '#${link.evidence}'
        : link.evidence;
    return evidence.isEmpty ? label : '$label · $evidence';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final secondary =
        theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.72);
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));

    return SafeArea(
      top: false,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.68,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Row(
                children: [
                  GlassIconBadge(
                    icon: Icons.auto_awesome_rounded,
                    color: accent,
                    size: 28,
                    iconSize: 15,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    l10n.relatedNotes,
                    style: theme.textTheme.titleLarge?.copyWith(fontSize: 18),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: SizedBox(
                height: 0.75,
                child: ColoredBox(color: AppTheme.hairlineColor(isDark)),
              ),
            ),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final item = items[index];
                  final reason = _reason(item.link, l10n);
                  return PaperSurfaceCard(
                    borderRadius: 14,
                    padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                    onTap: () async {
                      final router = GoRouter.of(context);
                      Navigator.of(context).pop();
                      await router.push('/note/${item.note.id}');
                    },
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.preview.isEmpty
                                    ? l10n.randomWalkAttachment
                                    : item.preview,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurface,
                                ),
                              ),
                              if (reason.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    Icon(
                                      Icons.link_rounded,
                                      size: 13,
                                      color: accent,
                                    ),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Text(
                                        reason,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(color: accent),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: secondary,
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
