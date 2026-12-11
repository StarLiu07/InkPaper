import 'package:flutter/material.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/principle_decision_models.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/decision_audit_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/principle_decision_ui.dart';
import 'package:provider/provider.dart';

/// 决策单里内嵌的多轮 AI 原则审视面板。
///
/// 面板自己不持有决策正文：困境、备选方案与当前倾向都通过回调向父级实时
/// 读取，用户改一个字再点「开始审视」拿到的就是最新内容。AI 未配置、网络
/// 失败都只在面板内提示，绝不阻塞离线记录决策。
class DecisionAuditPanel extends StatefulWidget {
  const DecisionAuditPanel({
    required this.allNotes,
    required this.getDilemma,
    required this.onAdopt,
    super.key,
    this.getOptions,
    this.getChoice,
    this.notesReady = true,
    this.notesLoadFailed = false,
    this.auditService = const DecisionAuditService(),
  });

  /// 全量笔记（复盘召回原则与历史老坑都靠它）。
  final List<Note> allNotes;

  /// 全量笔记快照是否已就绪。
  ///
  /// 父级异步读取全库时，`allNotes` 在读完前只是一个空列表；此时开始审视
  /// 会得到「一条原则都没命中」的假结论，所以必须先等它就绪。
  final bool notesReady;

  /// 全量笔记快照是否读取失败（区别于「确实没有生效原则」）。
  final bool notesLoadFailed;

  /// 实时读取决策困境。
  final String Function() getDilemma;

  /// 采纳推荐原则与审视摘要。
  final void Function(List<PrincipleLinkItem> recommendedLinks, String summary)
      onAdopt;

  /// 实时读取备选方案。
  final String Function()? getOptions;

  /// 实时读取当前倾向 / 最终选择。
  final String Function()? getChoice;

  /// 审视服务，测试可注入替身。
  final DecisionAuditService? auditService;

  @override
  State<DecisionAuditPanel> createState() => _DecisionAuditPanelState();
}

class _DecisionAuditPanelState extends State<DecisionAuditPanel> {
  final TextEditingController _followUpController = TextEditingController();
  final List<_FollowUpRound> _rounds = [];

  late final DecisionAuditService _service =
      widget.auditService ?? const DecisionAuditService();

  bool _running = false;
  bool _followUpRunning = false;
  bool _adopted = false;
  bool _notConfigured = false;

  /// 递增的请求序号：回包时序号变了说明已被新一轮审视 / 追问取代，直接丢弃，
  /// 免得旧结果挂到新快照下串台。
  int _auditSeq = 0;
  int _followUpSeq = 0;

  String _streamingContent = '';
  String _streamingReasoning = '';
  String _followUpStreamingContent = '';
  String _followUpStreamingReasoning = '';

  String? _hint;
  String? _error;
  String? _followUpError;

  DecisionAuditResult? _initialResult;
  DecisionAuditContextSnapshot? _snapshot;

  @override
  void dispose() {
    _followUpController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    final theme = Theme.of(context);
    final result = _initialResult;

    return PaperSurfaceCard(
      borderRadius: 18,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const GlassIconBadge(icon: Icons.fact_check_outlined),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  l10n.decisionAuditTitle,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton.icon(
                key: const Key('decision-audit-start-button'),
                // 追问未回包时重新审视会让追问结果挂到新快照下，先禁用。
                onPressed: (_running || _followUpRunning) ? null : _startAudit,
                icon: _running
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.play_arrow_rounded, size: 16),
                label: Text(
                  l10n.decisionAuditStart,
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ],
          ),
          if (_hint != null) ...[
            const SizedBox(height: 8),
            PdNoticeBanner(
              key: const Key('decision-audit-dilemma-hint'),
              tone: PrincipleDecisionSemanticTone.warning,
              icon: Icons.edit_note,
              text: _hint!,
            ),
          ],
          if (_running) ...[
            const SizedBox(height: 8),
            _StreamingBlock(
              title: l10n.decisionAuditRunning,
              thinkingLabel: l10n.decisionAuditThinking,
              content: _streamingContent,
              reasoning: _streamingReasoning,
              runningKey: const Key('decision-audit-running'),
            ),
          ],
          if (_notConfigured) ...[
            const SizedBox(height: 8),
            PdNoticeBanner(
              key: const Key('decision-audit-not-configured'),
              tone: PrincipleDecisionSemanticTone.warning,
              icon: Icons.cloud_off_outlined,
              text: l10n.decisionAuditNotConfigured,
              detail: _error,
            ),
          ] else if (_error != null) ...[
            const SizedBox(height: 8),
            PdNoticeBanner(
              key: const Key('decision-audit-error'),
              tone: PrincipleDecisionSemanticTone.error,
              icon: Icons.error_outline,
              text: _error!,
            ),
          ],
          if (!_running && result != null) ...[
            const SizedBox(height: 12),
            ..._buildInitialResult(l10n, result),
            const SizedBox(height: 16),
            _buildFollowUpSection(context, l10n),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton.icon(
                key: const Key('decision-audit-adopt-button'),
                onPressed: _adopt,
                icon: Icon(
                  _adopted ? Icons.check_circle_outline : Icons.playlist_add,
                  size: 18,
                ),
                label: Text(
                  _adopted
                      ? l10n.decisionAuditAdopted
                      : l10n.decisionAuditAdopt,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildInitialResult(
    AppLocalizationsSimple l10n,
    DecisionAuditResult result,
  ) {
    return [
      if (result.principlesTruncated) ...[
        PdNoticeBanner(
          key: const Key('decision-audit-truncated'),
          tone: PrincipleDecisionSemanticTone.warning,
          icon: Icons.content_cut,
          text: l10n.decisionAuditTruncatedHint,
        ),
        const SizedBox(height: 8),
      ],
      if (result.reasoning.isNotEmpty) ...[
        _ThinkingPanel(
          key: const Key('decision-audit-thinking-initial'),
          title: l10n.decisionAuditThinking,
          reasoning: result.reasoning,
        ),
        const SizedBox(height: 12),
      ],
      if (result.error != null) ...[
        PdNoticeBanner(
          tone: PrincipleDecisionSemanticTone.error,
          icon: Icons.error_outline,
          text: result.error!,
        ),
        const SizedBox(height: 8),
      ],
      _AuditBody(result: result),
    ];
  }

  Widget _buildFollowUpSection(
    BuildContext context,
    AppLocalizationsSimple l10n,
  ) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var index = 0; index < _rounds.length; index++) ...[
          _FollowUpRoundView(
            key: Key('decision-audit-round-$index'),
            l10n: l10n,
            thinkingKey: Key('decision-audit-thinking-follow-up-$index'),
            round: _rounds[index],
          ),
          const SizedBox(height: 12),
        ],
        if (_followUpRunning)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _StreamingBlock(
              title: l10n.decisionAuditRunning,
              thinkingLabel: l10n.decisionAuditThinking,
              content: _followUpStreamingContent,
              reasoning: _followUpStreamingReasoning,
              runningKey: const Key('decision-audit-follow-up-running'),
            ),
          ),
        if (_followUpError != null) ...[
          PdNoticeBanner(
            key: const Key('decision-audit-follow-up-error'),
            tone: PrincipleDecisionSemanticTone.error,
            icon: Icons.error_outline,
            text: _followUpError!,
          ),
          const SizedBox(height: 8),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: TextField(
                key: const Key('decision-audit-follow-up-field'),
                controller: _followUpController,
                enabled: !_followUpRunning,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _sendFollowUp(),
                decoration: pdInputDecoration(
                  context,
                  hintText: l10n.decisionAuditFollowUpHint,
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              key: const Key('decision-audit-follow-up-send'),
              tooltip: l10n.decisionAuditSend,
              onPressed: _followUpRunning ? null : _sendFollowUp,
              icon: Icon(
                Icons.send_rounded,
                size: 18,
                color: theme.colorScheme.onPrimary,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _startAudit() async {
    if (_running || _followUpRunning) {
      return;
    }
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    final dilemma = widget.getDilemma().trim();
    if (dilemma.isEmpty) {
      setState(() => _hint = l10n.decisionAuditNeedDilemma);
      return;
    }
    // 全库快照没读完就审视等于拿空列表当「没有原则」，宁可先拦住。
    if (widget.notesLoadFailed) {
      setState(() => _hint = l10n.decisionAuditNotesLoadFailed);
      return;
    }
    if (!widget.notesReady) {
      setState(() => _hint = l10n.decisionAuditNotesLoading);
      return;
    }
    final config = Provider.of<AppProvider>(
      context,
      listen: false,
    ).appConfig;
    final requestId = ++_auditSeq;
    // 新审视会让上一轮追问的上下文失效，先把在途追问请求作废。
    _followUpSeq++;
    setState(() {
      _running = true;
      _hint = null;
      _error = null;
      _followUpError = null;
      _notConfigured = false;
      _adopted = false;
      _streamingContent = '';
      _streamingReasoning = '';
      _followUpRunning = false;
      _followUpStreamingContent = '';
      _followUpStreamingReasoning = '';
      _initialResult = null;
      _snapshot = null;
      _rounds.clear();
    });
    final result = await _service.audit(
      config: config,
      dilemma: dilemma,
      allNotes: widget.allNotes,
      options: widget.getOptions?.call(),
      choice: widget.getChoice?.call(),
      onProgress: (delta, {required reasoning}) =>
          _onInitialProgress(requestId, delta, reasoning: reasoning),
    );
    if (!mounted || requestId != _auditSeq) {
      return;
    }
    setState(() {
      _running = false;
      _streamingContent = '';
      _streamingReasoning = '';
      if (result.isError) {
        _notConfigured = result.isAiNotConfigured;
        _error = result.error ?? l10n.decisionAuditFailed;
        _snapshot = result.contextSnapshot;
        return;
      }
      _initialResult = result;
      _snapshot = result.contextSnapshot;
    });
  }

  void _onInitialProgress(
    int requestId,
    String delta, {
    required bool reasoning,
  }) {
    if (!mounted || requestId != _auditSeq) {
      return;
    }
    setState(() {
      if (reasoning) {
        _streamingReasoning += delta;
      } else {
        _streamingContent += delta;
      }
    });
  }

  void _onFollowUpProgress(
    int requestId,
    String delta, {
    required bool reasoning,
  }) {
    if (!mounted || requestId != _followUpSeq) {
      return;
    }
    setState(() {
      if (reasoning) {
        _followUpStreamingReasoning += delta;
      } else {
        _followUpStreamingContent += delta;
      }
    });
  }

  Future<void> _sendFollowUp() async {
    final snapshot = _snapshot;
    final initial = _initialResult;
    final question = _followUpController.text.trim();
    if (_followUpRunning || _running || snapshot == null || question.isEmpty) {
      return;
    }
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    final config = Provider.of<AppProvider>(
      context,
      listen: false,
    ).appConfig;
    final history = <DecisionAuditTurn>[
      // 首轮审视回复是追问的上下文起点：缺了它，模型就看不到自己上一轮
      // 到底说了什么，容易把刚给过的判断再推翻一遍。
      if (initial != null && initial.rawText.trim().isNotEmpty)
        DecisionAuditTurn(
          role: 'assistant',
          content: initial.rawText,
          reasoning: initial.reasoning,
        ),
      for (final round in _rounds) ...[
        DecisionAuditTurn(role: 'user', content: round.question),
        DecisionAuditTurn(
          role: 'assistant',
          content: round.result.rawText,
          reasoning: round.result.reasoning,
        ),
      ],
    ];
    final requestId = ++_followUpSeq;
    final auditRequestId = _auditSeq;
    setState(() {
      _followUpRunning = true;
      _followUpError = null;
      _followUpStreamingContent = '';
      _followUpStreamingReasoning = '';
    });
    final result = await _service.followUp(
      config: config,
      contextSnapshot: snapshot,
      history: history,
      question: question,
      onProgress: (delta, {required reasoning}) =>
          _onFollowUpProgress(requestId, delta, reasoning: reasoning),
    );
    // 已被新一轮审视 / 追问取代的旧回包直接丢弃。
    if (!mounted || requestId != _followUpSeq || auditRequestId != _auditSeq) {
      return;
    }
    setState(() {
      _followUpRunning = false;
      _followUpStreamingContent = '';
      _followUpStreamingReasoning = '';
      if (result.isError) {
        _followUpError = result.isAiNotConfigured
            ? l10n.decisionAuditNotConfigured
            : (result.error ?? l10n.decisionAuditFailed);
        return;
      }
      _rounds.add(_FollowUpRound(question: question, result: result));
      _followUpController.clear();
    });
  }

  void _adopt() {
    final initial = _initialResult;
    if (initial == null) {
      return;
    }
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    widget.onAdopt(
      _mergeRecommendedLinks(initial),
      initial.buildSummaryForNote(),
    );
    setState(() => _adopted = true);
    SnackBarUtils.showSuccess(context, l10n.decisionAuditAdopted);
  }

  /// 合并首轮与全部追问的推荐原则：同一原则只要任一轮标了「破例」，
  /// 最终就以破例落盘——宁可多问一句，也别把违背写成遵循。
  List<PrincipleLinkItem> _mergeRecommendedLinks(DecisionAuditResult initial) {
    final merged = <String, PrincipleLinkItem>{};
    void take(DecisionAuditResult result) {
      for (final link in result.toRecommendedLinks()) {
        final existing = merged[link.principleId];
        if (existing == null) {
          merged[link.principleId] = link;
          continue;
        }
        if (existing.kind == PrincipleRelationKind.violated) {
          merged[link.principleId] = existing.copyWith(
            title: existing.title.isEmpty ? link.title : existing.title,
          );
          continue;
        }
        if (link.kind == PrincipleRelationKind.violated) {
          merged[link.principleId] = link.copyWith(
            title: link.title.isEmpty ? existing.title : link.title,
            exceptionReason: link.exceptionReason.isEmpty
                ? existing.exceptionReason
                : link.exceptionReason,
          );
          continue;
        }
        if (existing.title.isEmpty && link.title.isNotEmpty) {
          merged[link.principleId] = existing.copyWith(title: link.title);
        }
      }
    }

    take(initial);
    for (final round in _rounds) {
      take(round.result);
    }
    return merged.values.toList(growable: false);
  }
}

/// 一轮追问的问题与回复。
class _FollowUpRound {
  const _FollowUpRound({required this.question, required this.result});

  final String question;
  final DecisionAuditResult result;
}

/// 追问历史里的一轮对话卡片。
class _FollowUpRoundView extends StatelessWidget {
  const _FollowUpRoundView({
    required this.l10n,
    required this.thinkingKey,
    required this.round,
    super.key,
  });

  final AppLocalizationsSimple l10n;
  final Key thinkingKey;
  final _FollowUpRound round;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      decoration: BoxDecoration(
        color: pdInputFillColor(theme),
        borderRadius: BorderRadius.circular(14),
        border: Border.fromBorderSide(AppTheme.hairlineBorder(isDark)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const GlassIconBadge(
                icon: Icons.help_outline,
                size: 22,
                iconSize: 12,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  round.question,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (round.result.reasoning.isNotEmpty) ...[
            _ThinkingPanel(
              key: thinkingKey,
              title: l10n.decisionAuditThinking,
              reasoning: round.result.reasoning,
            ),
            const SizedBox(height: 8),
          ],
          _AuditBody(result: round.result),
        ],
      ),
    );
  }
}

/// 审视结果正文：有结构化三段就分卡片，否则原样展示。
class _AuditBody extends StatelessWidget {
  const _AuditBody({required this.result});

  final DecisionAuditResult result;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    final sections = result.sections;
    final bodyStyle = theme.textTheme.bodySmall?.copyWith(height: 1.7);
    if (!sections.hasStructuredSections) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          PdMarkdownContent(data: result.rawText, style: bodyStyle),
          ..._buildSources(context, l10n, theme),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (sections.matchedPrinciples.trim().isNotEmpty) ...[
          _SectionCard(
            key: const Key('decision-audit-section-matched'),
            icon: Icons.verified_outlined,
            title: l10n.decisionAuditSectionMatched,
            body: sections.matchedPrinciples,
            tone: PrincipleDecisionSemanticTone.success,
          ),
          const SizedBox(height: 8),
        ],
        if (sections.potentialViolations.trim().isNotEmpty) ...[
          _SectionCard(
            key: const Key('decision-audit-section-violations'),
            icon: Icons.report_outlined,
            title: l10n.decisionAuditSectionViolations,
            body: sections.potentialViolations,
            tone: PrincipleDecisionSemanticTone.error,
          ),
          const SizedBox(height: 8),
        ],
        if (sections.blindSpotQuestions.trim().isNotEmpty)
          _SectionCard(
            key: const Key('decision-audit-section-blind-spots'),
            icon: Icons.visibility_off_outlined,
            title: l10n.decisionAuditSectionBlindSpots,
            body: sections.blindSpotQuestions,
            tone: PrincipleDecisionSemanticTone.primary,
          ),
        ..._buildSources(context, l10n, theme),
      ],
    );
  }

  /// 只列正文真正引用到的编号，避免把整张编号表都摆出来。
  List<Widget> _buildSources(
    BuildContext context,
    AppLocalizationsSimple l10n,
    ThemeData theme,
  ) {
    final snapshot = result.contextSnapshot;
    if (snapshot == null) {
      return const [];
    }
    final upper = result.rawText.toUpperCase();
    bool cited(String code, {String? noteId}) {
      final normalized = code.trim().toUpperCase();
      if (normalized.isNotEmpty && upper.contains('[$normalized]')) {
        return true;
      }
      if (noteId == null) {
        return false;
      }
      return result.matchedPrincipleIds.contains(noteId) ||
          result.violatedPrincipleIds.contains(noteId);
    }

    final principles = snapshot.principleSources
        .where((source) => cited(source.code, noteId: source.noteId))
        .toList(growable: false);
    final notes = snapshot.noteSources
        .where((source) => cited(source.code))
        .toList(growable: false);
    if (principles.isEmpty && notes.isEmpty) {
      return const [];
    }
    return [
      const SizedBox(height: 12),
      Text(
        l10n.decisionAuditSourcesTitle,
        style: theme.textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final source in principles)
            _buildSourceChip(
              context,
              code: source.code,
              title: source.title,
              detail:
                  source.categoryPath == null || source.categoryPath!.isEmpty
                      ? null
                      : '#${PrincipleDecisionTags.principleRoot}/'
                          '${source.categoryPath}',
            ),
          for (final source in notes)
            _buildSourceChip(
              context,
              code: source.code,
              title: source.title,
              detail: _formatDate(source.createdAt),
            ),
        ],
      ),
    ];
  }

  Widget _buildSourceChip(
    BuildContext context, {
    required String code,
    required String title,
    String? detail,
  }) {
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    return ActionChip(
      key: Key('decision-audit-source-$code'),
      avatar: const Icon(Icons.link, size: 16),
      label: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 200),
        child: Text(
          '[$code] $title',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      onPressed: () => _showSourceDetail(
        context,
        dialogTitle: l10n.decisionAuditSourcesTitle,
        code: code,
        sourceTitle: title,
        detail: detail,
      ),
    );
  }

  Future<void> _showSourceDetail(
    BuildContext context, {
    required String dialogTitle,
    required String code,
    required String sourceTitle,
    String? detail,
  }) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        return AlertDialog(
          key: const Key('decision-audit-source-detail'),
          title: Text(dialogTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '[$code] $sourceTitle',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (detail != null && detail.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(detail, style: theme.textTheme.bodySmall),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(
                MaterialLocalizations.of(dialogContext).closeButtonLabel,
              ),
            ),
          ],
        );
      },
    );
  }

  String _formatDate(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)}';
  }
}

/// 一段结构化审视结果。
class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.body,
    required this.tone,
    required this.icon,
    super.key,
  });

  final String title;
  final String body;
  final PrincipleDecisionSemanticTone tone;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final toneStyle = PrincipleDecisionPalette.resolve(theme, tone);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      decoration: BoxDecoration(
        color: toneStyle.background,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: toneStyle.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              GlassIconBadge(
                icon: icon,
                color: toneStyle.foreground,
                size: 20,
                iconSize: 12,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: toneStyle.foreground,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          PdMarkdownContent(
            data: body.trim(),
            style: theme.textTheme.bodySmall?.copyWith(height: 1.7),
          ),
        ],
      ),
    );
  }
}

/// 可折叠的思考链（默认收起）。
class _ThinkingPanel extends StatefulWidget {
  const _ThinkingPanel({
    required this.title,
    required this.reasoning,
    super.key,
  });

  final String title;
  final String reasoning;

  @override
  State<_ThinkingPanel> createState() => _ThinkingPanelState();
}

class _ThinkingPanelState extends State<_ThinkingPanel> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final expanded = _expanded;
    return Semantics(
      button: true,
      expanded: expanded,
      child: Material(
        color: pdInputFillColor(theme),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => _expanded = !expanded),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.account_tree_outlined,
                      size: 15,
                      color: muted.withValues(alpha: 0.85),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      widget.title,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: muted.withValues(alpha: 0.95),
                      ),
                    ),
                    const Spacer(),
                    Icon(
                      expanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: muted.withValues(alpha: 0.6),
                    ),
                  ],
                ),
                if (expanded) ...[
                  const SizedBox(height: 8),
                  Text(
                    widget.reasoning,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 12.5,
                      height: 1.75,
                      color: muted.withValues(alpha: 0.9),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 流式生成中的实时预览。
class _StreamingBlock extends StatelessWidget {
  const _StreamingBlock({
    required this.title,
    required this.thinkingLabel,
    required this.content,
    required this.reasoning,
    required this.runningKey,
  });

  final String title;
  final String thinkingLabel;
  final String content;
  final String reasoning;
  final Key runningKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Container(
      key: runningKey,
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      decoration: BoxDecoration(
        color: pdInputFillColor(theme),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 8),
              Text(
                title,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontSize: 12.5,
                  color: muted,
                ),
              ),
            ],
          ),
          if (reasoning.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              thinkingLabel,
              style: theme.textTheme.labelSmall?.copyWith(
                color: muted.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              reasoning,
              maxLines: 8,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 12,
                height: 1.7,
                color: muted.withValues(alpha: 0.85),
              ),
            ),
          ],
          if (content.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              content,
              maxLines: 12,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(height: 1.7),
            ),
          ],
        ],
      ),
    );
  }
}
