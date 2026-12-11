import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/principle_decision_models.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/utils/note_reference.dart';
import 'package:inkpaper/utils/principle_decision_helper.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/widgets/principle_decision_ui.dart';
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
    this.onReviewSaved,
  });

  /// 被复盘的决策笔记。
  final Note decisionNote;

  /// 决策正文里关联到的原则（已过滤删除 / 不存在）。
  final List<Note> linkedPrinciples;

  /// 点击「修订相关原则」时的跳转回调。
  final void Function(String principleId)? onOpenPrinciple;

  /// 「沉淀新原则」的自定义实现。
  final Future<void> Function(Note decisionNote)? onDraftNewPrinciple;

  /// 复盘已落盘时的回调。
  ///
  /// 收尾页不能只靠 `Navigator.pop(true)` 回传结果：用户点蒙层、下拉或
  /// 系统返回时弹层自己 pop 出 `null`，调用方会误以为「什么都没发生」。
  /// [show] 用它把「已保存」这个事实独立记下来。
  final VoidCallback? onReviewSaved;

  /// 弹出复盘表单；只要复盘已落盘就返回 `true`（无论怎么关闭）。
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

    var completed = false;
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => DecisionReviewSheet(
        decisionNote: decisionNote,
        linkedPrinciples: linkedPrinciples,
        onOpenPrinciple: onOpenPrinciple,
        onDraftNewPrinciple: onDraftNewPrinciple,
        onReviewSaved: () => completed = true,
      ),
    );
    final closedWithTrue = result ?? false;
    return closedWithTrue || completed;
  }

  @override
  State<DecisionReviewSheet> createState() => _DecisionReviewSheetState();
}

class _DecisionReviewSheetState extends State<DecisionReviewSheet> {
  late final TextEditingController _actualOutcomeController;
  late final TextEditingController _reflectionController;
  late final DecisionParsedSections _originalSections;
  DecisionAttribution? _attribution;
  String? _actualOutcomeError;
  String? _attributionError;
  bool _submitting = false;
  bool _completed = false;
  bool _originalContextExpanded = true;

  AppLocalizationsSimple get _l10n =>
      AppLocalizationsSimple.of(context) ??
      AppLocalizationsSimple(Localizations.localeOf(context));

  /// 表单里是否已经有用户输入（用于离开前的防丢确认）。
  bool get _hasUnsavedInput =>
      _actualOutcomeController.text.trim().isNotEmpty ||
      _reflectionController.text.trim().isNotEmpty ||
      _attribution != null;

  @override
  void initState() {
    super.initState();
    _actualOutcomeController = TextEditingController();
    _reflectionController = TextEditingController();
    // 原上下文只解析一次：正文在表单生命周期内不会变，没必要每次重建都解析。
    _originalSections = PrincipleDecisionHelper.extractDecisionSections(
      widget.decisionNote.content,
    );
  }

  @override
  void dispose() {
    _actualOutcomeController.dispose();
    _reflectionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = _l10n;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return PopScope<bool>(
      // 关弹层的路径太多（蒙层、下拉、系统返回）：一律先过脏数据检查，
      // 已经落盘的复盘则直接关闭并把 `true` 交还给调用方。
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _submitting) {
          return;
        }
        unawaited(_requestClose());
      },
      child: PdSheetFrame(
        icon: _completed
            ? Icons.check_circle_outline
            : Icons.rate_review_outlined,
        title: _completed
            ? l10n.decisionReviewNextStepTitle
            : l10n.decisionReviewTitle,
        subtitle: _completed
            ? null
            : PrincipleDecisionHelper.extractNoteTitle(widget.decisionNote),
        onClose: () => unawaited(_requestClose()),
        contentPadding: EdgeInsets.fromLTRB(20, 8, 20, 20 + bottomInset),
        child: _completed
            ? _buildNextSteps(context, l10n)
            : _buildReviewForm(context, l10n),
      ),
    );
  }

  Widget _buildReviewForm(BuildContext context, AppLocalizationsSimple l10n) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildOriginalContext(context, l10n),
        const SizedBox(height: 18),
        TextField(
          key: const Key('decision-actual-outcome-field'),
          controller: _actualOutcomeController,
          enabled: !_submitting,
          minLines: 3,
          maxLines: 5,
          decoration: pdInputDecoration(
            context,
            labelText: l10n.decisionReviewActualOutcomeLabel,
            hintText: l10n.decisionReviewActualOutcomeHint,
            errorText: _actualOutcomeError,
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
          decoration: pdInputDecoration(
            context,
            labelText: l10n.decisionReviewReflectionLabel,
            hintText: l10n.decisionReviewReflectionHint,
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
        _buildAttributionGrid(context, l10n),
        if (_attributionError != null)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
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
            style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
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

  /// 记忆断桥修复：复盘时把「当时的选择与预期」摆回眼前，而不是让用户
  /// 只凭标题回忆几个月前的上下文。
  Widget _buildOriginalContext(
    BuildContext context,
    AppLocalizationsSimple l10n,
  ) {
    final theme = Theme.of(context);
    final sections = _originalSections;
    final toneStyle = PrincipleDecisionPalette.resolve(
      theme,
      PrincipleDecisionSemanticTone.info,
    );
    final showChoice = sections.choice.isNotEmpty;
    final showExpectation = sections.expectation.isNotEmpty;
    final showDilemma = !showChoice && !showExpectation;
    final linked = widget.linkedPrinciples;

    return PdSurfaceCard(
      key: const Key('decision-review-original-context'),
      borderColor: toneStyle.border,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            button: true,
            expanded: _originalContextExpanded,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(
                () => _originalContextExpanded = !_originalContextExpanded,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(
                  children: [
                    Icon(
                      Icons.history,
                      size: 16,
                      color: toneStyle.foreground,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        l10n.decisionReviewOriginalContext,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: toneStyle.foreground,
                        ),
                      ),
                    ),
                    Icon(
                      _originalContextExpanded
                          ? Icons.expand_less
                          : Icons.expand_more,
                      size: 18,
                      color: toneStyle.foreground,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_originalContextExpanded) ...[
            const SizedBox(height: 4),
            if (showChoice)
              _buildOriginalContextEntry(
                context,
                label: l10n.decisionChoiceLabel,
                value: sections.choice,
                color: toneStyle.foreground,
              ),
            if (showExpectation)
              _buildOriginalContextEntry(
                context,
                label: l10n.decisionExpectationLabel,
                value: sections.expectation,
                color: toneStyle.foreground,
              ),
            if (showDilemma && sections.dilemma.isNotEmpty)
              _buildOriginalContextEntry(
                context,
                label: l10n.decisionDilemmaLabel,
                value: sections.dilemma,
                color: toneStyle.foreground,
              ),
            if (linked.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                l10n.decisionLinkedPrinciplesLabel,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: toneStyle.foreground,
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final principle in linked)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: toneStyle.background,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.fromBorderSide(
                          BorderSide(color: toneStyle.border),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Text(
                          PrincipleDecisionHelper.extractNoteTitle(principle),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: toneStyle.foreground,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildOriginalContextEntry(
    BuildContext context, {
    required String label,
    required String value,
    required Color color,
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurface,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  /// 2×2 归因：按「好决策 / 坏决策」分组，比原来四张堆叠的大卡更容易一眼
  /// 找到目标项，也避免窄屏下文字被压到只剩图标。
  Widget _buildAttributionGrid(
    BuildContext context,
    AppLocalizationsSimple l10n,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildAttributionGroup(
          context,
          title: l10n.decisionReviewQualityGood,
          attributions: const [
            DecisionAttribution.goodDecisionGoodOutcome,
            DecisionAttribution.goodDecisionBadOutcome,
          ],
          l10n: l10n,
        ),
        const SizedBox(height: 10),
        _buildAttributionGroup(
          context,
          title: l10n.decisionReviewQualityBad,
          attributions: const [
            DecisionAttribution.badDecisionGoodOutcome,
            DecisionAttribution.badDecisionBadOutcome,
          ],
          l10n: l10n,
        ),
      ],
    );
  }

  Widget _buildAttributionGroup(
    BuildContext context, {
    required String title,
    required List<DecisionAttribution> attributions,
    required AppLocalizationsSimple l10n,
  }) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: theme.textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.w600,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var index = 0; index < attributions.length; index++) ...[
                if (index > 0) const SizedBox(width: 8),
                Expanded(
                  child: _AttributionCard(
                    key: Key(
                      'decision-attribution-${attributions[index].name}',
                    ),
                    label: _attributionLabel(l10n, attributions[index]),
                    tone: _attributionTone(attributions[index]),
                    icon: _attributionIcon(attributions[index]),
                    selected: _attribution == attributions[index],
                    onTap: _submitting
                        ? null
                        : () => setState(() {
                              _attribution = attributions[index];
                              _attributionError = null;
                            }),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildNextSteps(BuildContext context, AppLocalizationsSimple l10n) {
    final theme = Theme.of(context);
    final linked = widget.linkedPrinciples;
    final attribution = _attribution;
    final emphasizeDone =
        attribution == DecisionAttribution.goodDecisionGoodOutcome ||
            attribution == DecisionAttribution.goodDecisionBadOutcome;
    // 坏决策 + 坏结果时，改原则才是真正该做的事，把它提成主按钮。
    final emphasizeRevise =
        attribution == DecisionAttribution.badDecisionBadOutcome &&
            linked.length == 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (attribution != null) ...[
          PdNoticeBanner(
            key: const Key('decision-review-attribution-summary'),
            text: _attributionSummary(l10n, attribution),
            tone: _attributionTone(attribution),
            icon: _attributionIcon(attribution),
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          ),
          const SizedBox(height: 16),
        ],
        if (linked.isNotEmpty) ...[
          if (linked.length == 1)
            SizedBox(
              width: double.infinity,
              child: emphasizeRevise
                  ? FilledButton.tonalIcon(
                      key: const Key('decision-revise-principle-button'),
                      onPressed: () => _openPrinciple(linked.single),
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: Text(l10n.decisionReviewRevisePrinciple),
                    )
                  : OutlinedButton.icon(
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
          child: emphasizeDone
              ? FilledButton.tonal(
                  key: const Key('decision-review-done-button'),
                  onPressed: () => Navigator.of(context).pop(true),
                  child: Text(l10n.decisionReviewDone),
                )
              : TextButton(
                  key: const Key('decision-review-done-button'),
                  onPressed: () => Navigator.of(context).pop(true),
                  child: Text(l10n.decisionReviewDone),
                ),
        ),
      ],
    );
  }

  /// 关闭表单前的唯一出口：有未保存输入时先确认；已落盘则带回 `true`。
  Future<void> _requestClose() async {
    if (_submitting) {
      return;
    }
    if (!_completed && _hasUnsavedInput) {
      final l10n = _l10n;
      final discard = await confirmDiscardChanges(
        context,
        title: l10n.discardChangesTitle,
        message: l10n.discardChangesMessage,
        cancelLabel: l10n.keepEditing,
        confirmLabel: l10n.discardAndLeave,
      );
      if (!discard || !mounted) {
        return;
      }
    }
    if (!mounted) {
      return;
    }
    Navigator.of(context).pop(_completed);
  }

  Future<void> _submitReview() async {
    final l10n = _l10n;
    final actualOutcome = _actualOutcomeController.text.trim();
    final attribution = _attribution;
    setState(() {
      _actualOutcomeError = actualOutcome.isEmpty
          ? l10n.decisionReviewActualOutcomeRequired
          : null;
      _attributionError =
          attribution == null ? l10n.decisionAttributionRequired : null;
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
      SnackBarUtils.showError(context, l10n.decisionReviewSaveFailed);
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
    widget.onReviewSaved?.call();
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
    // 没有覆盖回调时走默认路由：先记下 router、关掉弹层，再跳详情。
    final router = GoRouter.of(context);
    Navigator.of(context).pop(true);
    unawaited(router.push('/note/${principle.id}'));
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
    required this.tone,
    required this.icon,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final String label;
  final PrincipleDecisionSemanticTone tone;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final toneStyle = PrincipleDecisionPalette.resolve(theme, tone);
    final radius = BorderRadius.circular(14);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? toneStyle.background : pdInputFillColor(theme),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: selected ? toneStyle.foreground : toneStyle.border,
            width: selected ? 1.8 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: ConstrainedBox(
            // Android 触控规范：48dp 起的整块可点击区域。
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Icon(icon, size: 18, color: toneStyle.foreground),
                      const Spacer(),
                      if (selected)
                        Icon(
                          Icons.check_circle,
                          size: 16,
                          color: toneStyle.foreground,
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected
                          ? toneStyle.foreground
                          : theme.colorScheme.onSurface,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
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

String _attributionSummary(
  AppLocalizationsSimple l10n,
  DecisionAttribution attribution,
) =>
    switch (attribution) {
      DecisionAttribution.goodDecisionGoodOutcome =>
        l10n.decisionReviewAttributionGoodGoodSummary,
      DecisionAttribution.goodDecisionBadOutcome =>
        l10n.decisionReviewAttributionGoodBadSummary,
      DecisionAttribution.badDecisionGoodOutcome =>
        l10n.decisionReviewAttributionBadGoodSummary,
      DecisionAttribution.badDecisionBadOutcome =>
        l10n.decisionReviewAttributionBadBadSummary,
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
