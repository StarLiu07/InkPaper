import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/principle_decision_models.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/utils/principle_decision_helper.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/widgets/decision_review_sheet.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/principle_decision_ui.dart';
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

  /// 依赖全库的统计结果：只在笔记 / 快照真的变了才重算。
  ///
  /// 之前每次 `build()` 都扫一遍全库，详情页每次状态切换、键盘弹起都会
  /// 触发一次 O(全库) 的开销。
  late PrincipleUsageStats _stats;
  late String? _category;

  @override
  void initState() {
    super.initState();
    _status = PrincipleDecisionHelper.getPrincipleStatus(widget.note);
    _recomputeDerived();
  }

  @override
  void didUpdateWidget(covariant PrincipleDetailBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    final noteChanged = oldWidget.note.id != widget.note.id ||
        oldWidget.note.content != widget.note.content ||
        oldWidget.note.tags != widget.note.tags;
    final snapshotChanged = !identical(oldWidget.allNotes, widget.allNotes);
    if (noteChanged) {
      _status = PrincipleDecisionHelper.getPrincipleStatus(widget.note);
    }
    if (noteChanged || snapshotChanged) {
      _recomputeDerived();
    }
  }

  void _recomputeDerived() {
    _stats = PrincipleDecisionHelper.computePrincipleStats(
      widget.note,
      widget.allNotes,
    );
    _category = PrincipleDecisionHelper.extractPrincipleCategoryPath(
      widget.note,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    final stats = _stats;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: PdSurfaceCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Wrap 而不是 Row + Spacer：1.3× 字号下分类与按钮会换行而不是
            // 被挤到只剩省略号。
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _CategoryBadge(category: _category, l10n: l10n),
                TextButton.icon(
                  key: const Key('principle-history-button'),
                  onPressed: _openHistory,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  icon: const Icon(Icons.timeline, size: 16),
                  label: Text(l10n.principleViewHistory),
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
                PdStatusBadge(
                  label: l10n.principleFollowedCount(stats.followedCount),
                  tone: PrincipleDecisionSemanticTone.success,
                  icon: Icons.check_circle_outline,
                ),
                PdStatusBadge(
                  label: l10n.principleViolatedCount(stats.violatedCount),
                  tone: PrincipleDecisionSemanticTone.error,
                  icon: Icons.warning_amber_outlined,
                ),
                PdStatusBadge(
                  label: l10n.principleEvidenceCount(stats.evidenceCount),
                  tone: PrincipleDecisionSemanticTone.primary,
                  icon: Icons.link,
                ),
              ],
            ),
            if (stats.followedDecisions.isNotEmpty) ...[
              _BacklinkSectionHeader(
                title: l10n.principleBacklinksFollowed,
                tone: PrincipleDecisionSemanticTone.success,
              ),
              for (final note in stats.followedDecisions)
                _BacklinkTile(
                  key: Key('principle-followed-${note.id}'),
                  note: note,
                  tone: PrincipleDecisionSemanticTone.success,
                  onTap: () => _openNote(note.id),
                ),
            ],
            if (stats.violatedDecisions.isNotEmpty) ...[
              _BacklinkSectionHeader(
                title: l10n.principleBacklinksViolated,
                tone: PrincipleDecisionSemanticTone.error,
              ),
              for (final note in stats.violatedDecisions)
                _BacklinkTile(
                  key: Key('principle-violated-${note.id}'),
                  note: note,
                  tone: PrincipleDecisionSemanticTone.error,
                  reason: stats.violationReasonsByDecisionId[note.id],
                  onTap: () => _openNote(note.id),
                ),
            ],
            if (stats.evidenceNotes.isNotEmpty) ...[
              _BacklinkSectionHeader(
                title: l10n.principleBacklinksEvidence,
                tone: PrincipleDecisionSemanticTone.primary,
              ),
              for (final note in stats.evidenceNotes)
                _BacklinkTile(
                  key: Key('principle-evidence-${note.id}'),
                  note: note,
                  tone: PrincipleDecisionSemanticTone.primary,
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
      SnackBarUtils.showError(context, l10n.principleStatusUpdateFailed);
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
      child: PdSurfaceCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _DecisionStatusBadge(
                  status: status,
                  overdue: overdue,
                  overdueDays: overdueDays,
                  l10n: l10n,
                ),
                if (attribution != null)
                  _AttributionBadge(attribution: attribution, l10n: l10n),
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
    final toneStyle = PrincipleDecisionPalette.resolve(
      theme,
      PrincipleDecisionSemanticTone.primary,
    );
    final label = category ?? l10n.principleUncategorized;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: toneStyle.background,
        borderRadius: BorderRadius.circular(999),
        border: Border.fromBorderSide(BorderSide(color: toneStyle.border)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 3, 9, 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlassIconBadge(
              icon: Icons.sell_outlined,
              color: toneStyle.foreground,
              size: 18,
              iconSize: 10,
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                category == null ? label : '#$label',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: toneStyle.foreground,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BacklinkSectionHeader extends StatelessWidget {
  const _BacklinkSectionHeader({required this.title, required this.tone});

  final String title;
  final PrincipleDecisionSemanticTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final toneStyle = PrincipleDecisionPalette.resolve(theme, tone);
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 4),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 12,
            decoration: BoxDecoration(
              color: toneStyle.foreground,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurfaceVariant,
              ),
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
    required this.tone,
    required this.onTap,
    this.reason,
    super.key,
  });

  final Note note;
  final PrincipleDecisionSemanticTone tone;
  final VoidCallback onTap;
  final String? reason;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    final toneStyle = PrincipleDecisionPalette.resolve(theme, tone);
    final trimmedReason = reason?.trim() ?? '';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: ConstrainedBox(
          // Android 触控规范：整行可点区域不低于 48dp。
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Row(
              children: [
                GlassIconBadge(
                  icon: Icons.article_outlined,
                  color: toneStyle.foreground,
                  size: 22,
                  iconSize: 12,
                ),
                const SizedBox(width: 10),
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
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                      if (trimmedReason.isNotEmpty)
                        Text(
                          l10n.decisionViolationReason(trimmedReason),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: toneStyle.foreground,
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
    final (label, tone, icon) = switch (status) {
      DecisionStatus.reviewed => (
          l10n.decisionStatusReviewed,
          PrincipleDecisionSemanticTone.success,
          Icons.check_circle_outline,
        ),
      DecisionStatus.pendingReview when overdue => (
          l10n.decisionOverdueDays(overdueDays),
          PrincipleDecisionSemanticTone.error,
          Icons.notification_important_outlined,
        ),
      DecisionStatus.pendingReview => (
          l10n.decisionStatusPending,
          PrincipleDecisionSemanticTone.warning,
          Icons.schedule,
        ),
    };
    return PdStatusBadge(label: label, tone: tone, icon: icon, bordered: true);
  }
}

class _AttributionBadge extends StatelessWidget {
  const _AttributionBadge({required this.attribution, required this.l10n});

  final DecisionAttribution attribution;
  final AppLocalizationsSimple l10n;

  @override
  Widget build(BuildContext context) {
    return PdStatusBadge(
      label: _attributionLabel(l10n, attribution),
      tone: _attributionTone(attribution),
      bordered: true,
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

PrincipleDecisionSemanticTone _attributionTone(
  DecisionAttribution attribution,
) =>
    switch (attribution) {
      DecisionAttribution.goodDecisionGoodOutcome =>
        PrincipleDecisionSemanticTone.success,
      DecisionAttribution.goodDecisionBadOutcome =>
        PrincipleDecisionSemanticTone.warning,
      DecisionAttribution.badDecisionGoodOutcome =>
        PrincipleDecisionSemanticTone.info,
      DecisionAttribution.badDecisionBadOutcome =>
        PrincipleDecisionSemanticTone.error,
    };

String _formatReminder(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}';
}
