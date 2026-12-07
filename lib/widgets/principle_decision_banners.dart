import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/principle_decision_models.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/principle_decision_helper.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/widgets/decision_review_sheet.dart';
import 'package:provider/provider.dart';

/// 笔记详情页顶部的原则专属横幅。
///
/// 负责状态切换、演进史入口与反向引用展示。最外层用空白 `onTap` 的吸收
/// 手势，避免在横幅里点空白时触发详情页的「进入编辑」。
class PrincipleDetailBanner extends StatefulWidget {
  const PrincipleDetailBanner({
    required this.note,
    required this.allNotes,
    super.key,
    this.onStatusChanged,
    this.onOpenHistory,
    this.onOpenNote,
  });

  /// 当前原则笔记。
  final Note note;

  /// 全量笔记（用于计算遵循 / 破例 / 证据）。
  final List<Note> allNotes;

  /// 状态更新成功后的回调，回传新的正文。
  final ValueChanged<String>? onStatusChanged;

  /// 打开演进史的覆盖回调。
  final VoidCallback? onOpenHistory;

  /// 打开反向引用笔记的覆盖回调。
  final ValueChanged<String>? onOpenNote;

  @override
  State<PrincipleDetailBanner> createState() => _PrincipleDetailBannerState();
}

class _PrincipleDetailBannerState extends State<PrincipleDetailBanner> {
  late PrincipleStatus _status;

  @override
  void initState() {
    super.initState();
    _status = PrincipleDecisionHelper.getPrincipleStatus(widget.note);
  }

  @override
  void didUpdateWidget(covariant PrincipleDetailBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.note.id != widget.note.id ||
        oldWidget.note.content != widget.note.content ||
        oldWidget.note.tags != widget.note.tags) {
      _status = PrincipleDecisionHelper.getPrincipleStatus(widget.note);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final surfaceColor =
        isDark ? AppTheme.darkCardColor : AppTheme.surfaceColor;
    final borderColor =
        isDark ? AppTheme.darkDividerColor : AppTheme.dividerColor;
    final stats = PrincipleDecisionHelper.computePrincipleStats(
      widget.note,
      widget.allNotes,
    );
    final category = PrincipleDecisionHelper.extractPrincipleCategoryPath(
      widget.note,
    );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(
          color: surfaceColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: borderColor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Flexible(
                  child: _CategoryBadge(category: category, l10n: l10n),
                ),
                const Spacer(),
                TextButton.icon(
                  key: const Key('principle-history-button'),
                  onPressed: _openHistory,
                  icon: const Icon(Icons.timeline, size: 16),
                  label: Text(
                    l10n.principleViewHistory,
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final status in PrincipleStatus.values)
                  ChoiceChip(
                    key: Key('principle-banner-status-${status.name}'),
                    label: Text(_statusLabel(l10n, status)),
                    selected: _status == status,
                    onSelected: (_) => _changeStatus(status),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _CountPill(
                  label: l10n.principleFollowedCount(stats.followedCount),
                  color: AppTheme.successColor,
                  icon: Icons.check_circle_outline,
                ),
                _CountPill(
                  label: l10n.principleViolatedCount(stats.violatedCount),
                  color: AppTheme.errorColor,
                  icon: Icons.warning_amber_outlined,
                ),
                _CountPill(
                  label: l10n.principleEvidenceCount(stats.evidenceCount),
                  color: AppTheme.primaryLightColor,
                  icon: Icons.link,
                ),
              ],
            ),
            if (stats.followedDecisions.isNotEmpty) ...[
              _BacklinkSectionHeader(
                title: l10n.principleBacklinksFollowed,
                color: AppTheme.successColor,
              ),
              for (final note in stats.followedDecisions)
                _BacklinkTile(
                  key: Key('principle-followed-${note.id}'),
                  note: note,
                  color: AppTheme.successColor,
                  onTap: () => _openNote(note.id),
                ),
            ],
            if (stats.violatedDecisions.isNotEmpty) ...[
              _BacklinkSectionHeader(
                title: l10n.principleBacklinksViolated,
                color: AppTheme.errorColor,
              ),
              for (final note in stats.violatedDecisions)
                _BacklinkTile(
                  key: Key('principle-violated-${note.id}'),
                  note: note,
                  color: AppTheme.errorColor,
                  reason: stats.violationReasonsByDecisionId[note.id],
                  onTap: () => _openNote(note.id),
                ),
            ],
            if (stats.evidenceNotes.isNotEmpty) ...[
              _BacklinkSectionHeader(
                title: l10n.principleBacklinksEvidence,
                color: AppTheme.primaryLightColor,
              ),
              for (final note in stats.evidenceNotes)
                _BacklinkTile(
                  key: Key('principle-evidence-${note.id}'),
                  note: note,
                  color: AppTheme.primaryLightColor,
                  onTap: () => _openNote(note.id),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _changeStatus(PrincipleStatus target) async {
    if (target == _status) {
      return;
    }
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    final appProvider = Provider.of<AppProvider>(context, listen: false);
    final updatedContent = PrincipleDecisionHelper.withPrincipleStatus(
      widget.note.content,
      target,
    );
    final saved = await appProvider.updateNote(widget.note, updatedContent);
    if (!mounted) {
      return;
    }
    if (!saved) {
      SnackBarUtils.showError(context, '原则状态更新失败');
      return;
    }
    setState(() => _status = target);
    widget.onStatusChanged?.call(updatedContent);
    SnackBarUtils.showSuccess(context, l10n.principleStatusUpdated);
  }

  void _openHistory() {
    final callback = widget.onOpenHistory;
    if (callback != null) {
      callback();
      return;
    }
    context.push('/note-history/${widget.note.id}');
  }

  void _openNote(String noteId) {
    final callback = widget.onOpenNote;
    if (callback != null) {
      callback(noteId);
      return;
    }
    context.push('/note/$noteId');
  }
}

/// 笔记详情页顶部的决策专属横幅。
class DecisionDetailBanner extends StatelessWidget {
  const DecisionDetailBanner({
    required this.note,
    super.key,
    this.onStartReview,
    this.now,
  });

  /// 当前决策笔记。
  final Note note;

  /// 「立即复盘」的覆盖回调。
  final VoidCallback? onStartReview;

  /// 逾期判定的参考时间，便于单测锁定。
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final surfaceColor =
        isDark ? AppTheme.darkCardColor : AppTheme.surfaceColor;
    final borderColor =
        isDark ? AppTheme.darkDividerColor : AppTheme.dividerColor;
    final status = PrincipleDecisionHelper.getDecisionStatus(note);
    final overdue = PrincipleDecisionHelper.isDecisionOverdue(note, now: now);
    final overdueDays = PrincipleDecisionHelper.overdueDays(note, now: now);
    final attribution = PrincipleDecisionHelper.parseDecisionAttribution(
      note.content,
    );
    final reminder = note.reminderTime;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(
          color: surfaceColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: borderColor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Flexible(
                  child: _DecisionStatusBadge(
                    status: status,
                    overdue: overdue,
                    overdueDays: overdueDays,
                    l10n: l10n,
                  ),
                ),
                if (attribution != null) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: _AttributionBadge(
                      attribution: attribution,
                      l10n: l10n,
                    ),
                  ),
                ],
              ],
            ),
            if (reminder != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(
                    Icons.alarm,
                    size: 14,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      '${l10n.decisionReminderTimePrefix} ${_formatReminder(reminder)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (status == DecisionStatus.pendingReview) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const Key('decision-review-now-button'),
                  onPressed: () => _startReview(context),
                  icon: const Icon(Icons.fact_check_outlined, size: 18),
                  label: Text(l10n.decisionReviewNow),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _startReview(BuildContext context) async {
    final callback = onStartReview;
    if (callback != null) {
      callback();
      return;
    }
    await DecisionReviewSheet.show(context, decisionNote: note);
  }
}

class _CategoryBadge extends StatelessWidget {
  const _CategoryBadge({required this.category, required this.l10n});

  final String? category;
  final AppLocalizationsSimple l10n;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = category ?? l10n.principleUncategorized;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.sell_outlined, size: 13, color: theme.colorScheme.primary),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              category == null ? label : '#$label',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CountPill extends StatelessWidget {
  const _CountPill({
    required this.label,
    required this.color,
    required this.icon,
  });

  final String label;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _BacklinkSectionHeader extends StatelessWidget {
  const _BacklinkSectionHeader({required this.title, required this.color});

  final String title;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 4),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 12,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            title,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _BacklinkTile extends StatelessWidget {
  const _BacklinkTile({
    required this.note,
    required this.color,
    required this.onTap,
    this.reason,
    super.key,
  });

  final Note note;
  final Color color;
  final VoidCallback onTap;
  final String? reason;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final trimmedReason = reason?.trim() ?? '';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.article_outlined, size: 16, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      PrincipleDecisionHelper.extractNoteTitle(note),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 13,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    if (trimmedReason.isNotEmpty)
                      Text(
                        '破例原因：$trimmedReason',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: color,
                        ),
                      ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right,
                size: 16,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DecisionStatusBadge extends StatelessWidget {
  const _DecisionStatusBadge({
    required this.status,
    required this.overdue,
    required this.overdueDays,
    required this.l10n,
  });

  final DecisionStatus status;
  final bool overdue;
  final int overdueDays;
  final AppLocalizationsSimple l10n;

  @override
  Widget build(BuildContext context) {
    final (label, color, icon) = switch (status) {
      DecisionStatus.reviewed => (
          l10n.decisionStatusReviewed,
          AppTheme.successColor,
          Icons.check_circle_outline,
        ),
      DecisionStatus.pendingReview when overdue => (
          l10n.decisionOverdueDays(overdueDays),
          AppTheme.errorColor,
          Icons.notification_important_outlined,
        ),
      DecisionStatus.pendingReview => (
          l10n.decisionStatusPending,
          AppTheme.warningColor,
          Icons.schedule,
        ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AttributionBadge extends StatelessWidget {
  const _AttributionBadge({required this.attribution, required this.l10n});

  final DecisionAttribution attribution;
  final AppLocalizationsSimple l10n;

  @override
  Widget build(BuildContext context) {
    final color = switch (attribution) {
      DecisionAttribution.goodDecisionGoodOutcome => AppTheme.successColor,
      DecisionAttribution.goodDecisionBadOutcome => AppTheme.warningColor,
      DecisionAttribution.badDecisionGoodOutcome => AppTheme.primaryLightColor,
      DecisionAttribution.badDecisionBadOutcome => AppTheme.errorColor,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        _attributionLabel(l10n, attribution),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w500,
          color: color,
        ),
      ),
    );
  }
}

String _statusLabel(AppLocalizationsSimple l10n, PrincipleStatus status) =>
    switch (status) {
      PrincipleStatus.draft => l10n.principleStatusDraft,
      PrincipleStatus.active => l10n.principleStatusActive,
      PrincipleStatus.deprecated => l10n.principleStatusDeprecated,
    };

String _attributionLabel(
  AppLocalizationsSimple l10n,
  DecisionAttribution attribution,
) =>
    switch (attribution) {
      DecisionAttribution.goodDecisionGoodOutcome =>
        l10n.decisionAttributionGoodGood,
      DecisionAttribution.goodDecisionBadOutcome =>
        l10n.decisionAttributionGoodBad,
      DecisionAttribution.badDecisionGoodOutcome =>
        l10n.decisionAttributionBadGood,
      DecisionAttribution.badDecisionBadOutcome =>
        l10n.decisionAttributionBadBad,
    };

String _formatReminder(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}';
}
