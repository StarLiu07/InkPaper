import 'package:flutter/material.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/principle_decision_models.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/decision_audit_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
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

  static const String _notesLoadingHint = '原则还在读取，请稍候再开始审视';
  static const String _notesLoadFailedHint = '原则列表加载失败，请先重新加载再审视';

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
    final isDark = theme.brightness == Brightness.dark;
    final surfaceColor =
        isDark ? AppTheme.darkCardColor : AppTheme.surfaceColor;
    final borderColor =
        isDark ? AppTheme.darkDividerColor : AppTheme.dividerColor;
    final result = _initialResult;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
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
              Icon(
                Icons.fact_check_outlined,
                size: 18,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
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
                    : const Icon(Icons.auto_awesome, size: 16),
                label: Text(
                  l10n.decisionAuditStart,
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ],
          ),
          if (_hint != null) ...[
            const SizedBox(height: 8),
            _NoticeRow(
              key: const Key('decision-audit-dilemma-hint'),
              icon: Icons.edit_note,
              color: AppTheme.warningColor,
              text: _hint!,
            ),
          ],
          if (_running) ...[
            const SizedBox(height: 10),
            _StreamingBlock(
              title: l10n.decisionAuditRunning,
              thinkingLabel: l10n.decisionAuditThinking,
              content: _streamingContent,
              reasoning: _streamingReasoning,
              runningKey: const Key('decision-audit-running'),
            ),
          ],
          if (_notConfigured) ...[
            const SizedBox(height: 10),
            _NoticeRow(
              key: const Key('decision-audit-not-configured'),
              icon: Icons.cloud_off_outlined,
              color: AppTheme.warningColor,
              text: l10n.decisionAuditNotConfigured,
              detail: _error,
            ),
          ] else if (_error != null) ...[
            const SizedBox(height: 10),
            _NoticeRow(
              key: const Key('decision-audit-error'),
              icon: Icons.error_outline,
              color: AppTheme.errorColor,
              text: _error!,
            ),
          ],
          if (!_running && result != null) ...[
            const SizedBox(height: 12),
            ..._buildInitialResult(l10n, result),
            const SizedBox(height: 14),
            _buildFollowUpSection(context, l10n),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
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
        _NoticeRow(
          key: const Key('decision-audit-truncated'),
          icon: Icons.content_cut,
          color: AppTheme.warningColor,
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
        const SizedBox(height: 10),
      ],
      if (result.error != null) ...[
        _NoticeRow(
          icon: Icons.error_outline,
          color: AppTheme.errorColor,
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
          const SizedBox(height: 10),
        ],
        if (_followUpRunning)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _StreamingBlock(
              title: l10n.decisionAuditRunning,
              thinkingLabel: l10n.decisionAuditThinking,
              content: _followUpStreamingContent,
              reasoning: _followUpStreamingReasoning,
              runningKey: const Key('decision-audit-follow-up-running'),
            ),
          ),
        if (_followUpError != null) ...[
          _NoticeRow(
            key: const Key('decision-audit-follow-up-error'),
            icon: Icons.error_outline,
            color: AppTheme.errorColor,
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
                decoration: InputDecoration(
                  hintText: l10n.decisionAuditFollowUpHint,
                  isDense: true,
                  border: const OutlineInputBorder(),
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
      setState(() => _hint = _notesLoadFailedHint);
      return;
    }
    if (!widget.notesReady) {
      setState(() => _hint = _notesLoadingHint);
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
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.onSurface.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? AppTheme.darkDividerColor : AppTheme.dividerColor,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.help_outline,
                size: 14,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 6),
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
    final sections = result.sections;
    if (!sections.hasStructuredSections) {
      return Text(
        result.rawText,
        style: theme.textTheme.bodySmall?.copyWith(height: 1.7),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (sections.matchedPrinciples.trim().isNotEmpty) ...[
          _SectionCard(
            key: const Key('decision-audit-section-matched'),
            title: '【命中的生效原则】',
            body: sections.matchedPrinciples,
            color: AppTheme.successColor,
          ),
          const SizedBox(height: 8),
        ],
        if (sections.potentialViolations.trim().isNotEmpty) ...[
          _SectionCard(
            key: const Key('decision-audit-section-violations'),
            title: '【潜在违背与历史老坑】',
            body: sections.potentialViolations,
            color: AppTheme.errorColor,
          ),
          const SizedBox(height: 8),
        ],
        if (sections.blindSpotQuestions.trim().isNotEmpty)
          _SectionCard(
            key: const Key('decision-audit-section-blind-spots'),
            title: '【盲区反问】',
            body: sections.blindSpotQuestions,
            color: AppTheme.primaryLightColor,
          ),
      ],
    );
  }
}

/// 一段结构化审视结果。
class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.body,
    required this.color,
    super.key,
  });

  final String title;
  final String body;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            body.trim(),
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
    return Material(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.035),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => setState(() => _expanded = !expanded),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.psychology_alt_outlined,
                    size: 15,
                    color: muted.withValues(alpha: 0.85),
                  ),
                  const SizedBox(width: 6),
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
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.onSurface.withValues(alpha: 0.03),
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
            const SizedBox(height: 2),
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

/// 温和的提示 / 错误行。
class _NoticeRow extends StatelessWidget {
  const _NoticeRow({
    required this.icon,
    required this.color,
    required this.text,
    super.key,
    this.detail,
  });

  final IconData icon;
  final Color color;
  final String text;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final trimmedDetail = detail?.trim() ?? '';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  text,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12.5,
                    color: color,
                  ),
                ),
                if (trimmedDetail.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      trimmedDetail,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
