import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/principle_decision_models.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/note_reference.dart';
import 'package:inkpaper/utils/principle_decision_helper.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/widgets/principle_editor_sheet.dart';
import 'package:provider/provider.dart';

/// 决策的事后复盘表单。
///
/// 第一阶段收集实际结果、可选反思与四象限归因；保存成功后切换到收尾动作
/// 条，让用户顺手修订关联原则或沉淀一条新原则。
class DecisionReviewSheet extends StatefulWidget {
  const DecisionReviewSheet({
    required this.decisionNote,
    super.key,
    this.linkedPrinciples = const [],
    this.onOpenPrinciple,
    this.onDraftNewPrinciple,
  });

  /// 被复盘的决策笔记。
  final Note decisionNote;

  /// 决策正文里关联到的原则（已过滤删除 / 不存在）。
  final List<Note> linkedPrinciples;

  /// 点击「修订相关原则」时的跳转回调。
  final void Function(String principleId)? onOpenPrinciple;

  /// 「沉淀新原则」的自定义实现。
  final Future<void> Function(Note decisionNote)? onDraftNewPrinciple;

  /// 弹出复盘表单；保存复盘后返回 `true`。
  static Future<bool?> show(
    BuildContext context, {
    required Note decisionNote,
    List<Note>? allNotes,
    void Function(String principleId)? onOpenPrinciple,
    Future<void> Function(Note decisionNote)? onDraftNewPrinciple,
  }) async {
    final appProvider = Provider.of<AppProvider>(context, listen: false);
    final notes = allNotes ?? await appProvider.loadAllNotesSnapshot();
    if (!context.mounted) {
      return null;
    }

    final notesById = <String, Note>{};
    final knownPrincipleIds = <String>{};
    for (final note in notes) {
      if (note.isDeleted || note.deletedAt != null) {
        continue;
      }
      notesById[note.id] = note;
      if (PrincipleDecisionHelper.isPrincipleNote(note)) {
        knownPrincipleIds.add(note.id);
      }
    }

    final links = PrincipleDecisionHelper.parseDecisionLinks(
      decisionNote.content,
      knownPrincipleIds: knownPrincipleIds,
    );
    final linkedPrinciples = <Note>[];
    for (final link in links) {
      final principle = notesById[link.principleId];
      if (principle != null) {
        linkedPrinciples.add(principle);
      }
    }

    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => DecisionReviewSheet(
        decisionNote: decisionNote,
        linkedPrinciples: linkedPrinciples,
        onOpenPrinciple: onOpenPrinciple,
        onDraftNewPrinciple: onDraftNewPrinciple,
      ),
    );
  }

  @override
  State<DecisionReviewSheet> createState() => _DecisionReviewSheetState();
}

class _DecisionReviewSheetState extends State<DecisionReviewSheet> {
  late final TextEditingController _actualOutcomeController;
  late final TextEditingController _reflectionController;
  DecisionAttribution? _attribution;
  String? _actualOutcomeError;
  String? _attributionError;
  bool _submitting = false;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    _actualOutcomeController = TextEditingController();
    _reflectionController = TextEditingController();
  }

  @override
  void dispose() {
    _actualOutcomeController.dispose();
    _reflectionController.dispose();
    super.dispose();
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
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: surfaceColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(
          color: borderColor.withValues(alpha: isDark ? 0.6 : 0.8),
        ),
      ),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.9,
          ),
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 8, 20, 20 + bottomInset),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.onSurfaceVariant.withValues(
                        alpha: 0.3,
                      ),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                if (_completed)
                  _buildNextSteps(context, l10n)
                else
                  _buildReviewForm(context, l10n),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildReviewForm(BuildContext context, AppLocalizationsSimple l10n) {
    final theme = Theme.of(context);
    final title = PrincipleDecisionHelper.extractNoteTitle(widget.decisionNote);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(
              Icons.rate_review_outlined,
              size: 20,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                l10n.decisionReviewTitle,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            IconButton(
              tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
              onPressed:
                  _submitting ? null : () => Navigator.of(context).pop(false),
              icon: const Icon(Icons.close, size: 20),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 18),
        TextField(
          key: const Key('decision-actual-outcome-field'),
          controller: _actualOutcomeController,
          enabled: !_submitting,
          minLines: 3,
          maxLines: 5,
          decoration: InputDecoration(
            labelText: l10n.decisionReviewActualOutcomeLabel,
            hintText: l10n.decisionReviewActualOutcomeHint,
            errorText: _actualOutcomeError,
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) {
            if (_actualOutcomeError == null) {
              return;
            }
            setState(() => _actualOutcomeError = null);
          },
        ),
        const SizedBox(height: 14),
        TextField(
          key: const Key('decision-reflection-field'),
          controller: _reflectionController,
          enabled: !_submitting,
          minLines: 2,
          maxLines: 4,
          decoration: InputDecoration(
            labelText: l10n.decisionReviewReflectionLabel,
            hintText: l10n.decisionReviewReflectionHint,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          l10n.decisionAttributionLabel,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        for (final attribution in DecisionAttribution.values) ...[
          _AttributionCard(
            key: Key('decision-attribution-${attribution.name}'),
            label: _attributionLabel(l10n, attribution),
            color: _attributionColor(attribution),
            icon: _attributionIcon(attribution),
            selected: _attribution == attribution,
            onTap: _submitting
                ? null
                : () => setState(() {
                      _attribution = attribution;
                      _attributionError = null;
                    }),
          ),
          const SizedBox(height: 8),
        ],
        if (_attributionError != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              _attributionError!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            key: const Key('decision-submit-button'),
            onPressed: _submitting ? null : _submitReview,
            icon: _submitting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check, size: 18),
            label: Text(l10n.decisionReviewSubmit),
          ),
        ),
      ],
    );
  }

  Widget _buildNextSteps(BuildContext context, AppLocalizationsSimple l10n) {
    final theme = Theme.of(context);
    final linked = widget.linkedPrinciples;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            const Icon(
              Icons.check_circle,
              size: 22,
              color: AppTheme.successColor,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                l10n.decisionReviewNextStepTitle,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (linked.isNotEmpty) ...[
          if (linked.length == 1)
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('decision-revise-principle-button'),
                onPressed: () => _openPrinciple(linked.single),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(l10n.decisionReviewRevisePrinciple),
              ),
            )
          else ...[
            Text(
              l10n.decisionReviewRevisePrinciple,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            for (final principle in linked)
              ListTile(
                key: Key('decision-linked-principle-${principle.id}'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Icon(
                  Icons.lightbulb_outline,
                  size: 20,
                  color: theme.colorScheme.primary,
                ),
                title: Text(
                  PrincipleDecisionHelper.extractNoteTitle(principle),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right, size: 20),
                onTap: () => _openPrinciple(principle),
              ),
          ],
          const SizedBox(height: 10),
        ],
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            key: const Key('decision-draft-principle-button'),
            onPressed: _draftNewPrinciple,
            icon: const Icon(Icons.add, size: 18),
            label: Text(l10n.decisionReviewDraftNewPrinciple),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: TextButton(
            key: const Key('decision-review-done-button'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.decisionReviewDone),
          ),
        ),
      ],
    );
  }

  Future<void> _submitReview() async {
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    final actualOutcome = _actualOutcomeController.text.trim();
    final attribution = _attribution;
    setState(() {
      _actualOutcomeError = actualOutcome.isEmpty
          ? l10n.decisionReviewActualOutcomeRequired
          : null;
      _attributionError = attribution == null ? '请选择归因' : null;
    });
    if (actualOutcome.isEmpty || attribution == null || _submitting) {
      return;
    }

    final appProvider = Provider.of<AppProvider>(context, listen: false);
    final updatedContent = PrincipleDecisionHelper.appendDecisionReview(
      widget.decisionNote.content,
      actualOutcome: actualOutcome,
      reflection: _reflectionController.text,
      attribution: attribution,
    );

    setState(() => _submitting = true);
    var saved = false;
    try {
      saved = await appProvider.updateNote(widget.decisionNote, updatedContent);
    } on Object {
      saved = false;
    }
    if (!mounted) {
      return;
    }
    if (!saved) {
      setState(() => _submitting = false);
      SnackBarUtils.showError(context, '复盘保存失败，请重试');
      return;
    }

    try {
      await appProvider.cancelNoteReminder(widget.decisionNote.id);
    } on Object {
      // 复盘已经落盘，提醒清理失败只能算残留噪音，不能把用户卡在表单里。
    }
    if (!mounted) {
      return;
    }
    SnackBarUtils.showSuccess(context, l10n.decisionReviewSaved);
    setState(() {
      _submitting = false;
      _completed = true;
    });
  }

  void _openPrinciple(Note principle) {
    final callback = widget.onOpenPrinciple;
    if (callback != null) {
      callback(principle.id);
      return;
    }
    context.push('/note/${principle.id}');
  }

  Future<void> _draftNewPrinciple() async {
    final callback = widget.onDraftNewPrinciple;
    if (callback != null) {
      await callback(widget.decisionNote);
      return;
    }

    final navigatorContext = Navigator.of(context).context;
    Navigator.of(context).pop(true);
    if (!navigatorContext.mounted) {
      return;
    }
    await PrincipleEditorSheet.show(
      navigatorContext,
      initialStatus: PrincipleStatus.draft,
      initialEvidenceRefs: [
        NoteReference(
          widget.decisionNote.id,
          title: PrincipleDecisionHelper.extractNoteTitle(widget.decisionNote),
        ),
      ],
    );
  }
}

class _AttributionCard extends StatelessWidget {
  const _AttributionCard({
    required this.label,
    required this.color,
    required this.icon,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final String label;
  final Color color;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final borderColor =
        isDark ? AppTheme.darkDividerColor : AppTheme.dividerColor;
    return Material(
      color: selected
          ? color.withValues(alpha: isDark ? 0.2 : 0.12)
          : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected ? color : borderColor,
          width: selected ? 1.6 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected ? color : theme.colorScheme.onSurface,
                  ),
                ),
              ),
              if (selected) Icon(Icons.check_circle, size: 18, color: color),
            ],
          ),
        ),
      ),
    );
  }
}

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

Color _attributionColor(DecisionAttribution attribution) =>
    switch (attribution) {
      DecisionAttribution.goodDecisionGoodOutcome => AppTheme.successColor,
      DecisionAttribution.goodDecisionBadOutcome => AppTheme.warningColor,
      DecisionAttribution.badDecisionGoodOutcome => AppTheme.primaryLightColor,
      DecisionAttribution.badDecisionBadOutcome => AppTheme.errorColor,
    };

IconData _attributionIcon(
  DecisionAttribution attribution,
) =>
    switch (attribution) {
      DecisionAttribution.goodDecisionGoodOutcome =>
        Icons.thumb_up_alt_outlined,
      DecisionAttribution.goodDecisionBadOutcome => Icons.air_outlined,
      DecisionAttribution.badDecisionGoodOutcome => Icons.casino_outlined,
      DecisionAttribution.badDecisionBadOutcome =>
        Icons.thumb_down_alt_outlined,
    };
