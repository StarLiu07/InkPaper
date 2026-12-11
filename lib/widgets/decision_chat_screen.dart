import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/app_config_model.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/principle_decision_models.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/decision_audit_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/principle_decision_helper.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/widgets/decision_composer_screen.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/principle_decision_ui.dart';
import 'package:provider/provider.dart';

/// AI 决策对话全屏页。
///
/// 新建决策的唯一入口：先聊天，用户自己把选项和取舍说清楚，再点「整理为
/// 决策」把讨论整理成结构化草稿，确认预览后才落成一条标准决策笔记。
///
/// 手动填表没有消失，只是降级成次级入口（`openManualForm` 由外部注入），
/// 未配置 AI 或不想聊天时仍然可以纯离线记录；手动保存的结果会原样回传给
/// 外层，让工作台照常刷新。
class DecisionChatScreen extends StatefulWidget {
  const DecisionChatScreen({
    super.key,
    this.auditService,
    this.nowProvider,
    this.openManualForm,
    this.allNotes,
    this.openDraftInForm,
  });

  /// 讨论 / 整理服务，测试可注入替身。
  final DecisionAuditService? auditService;

  /// 当前时间来源，便于测试锁定默认 30 天复盘提醒。
  final DateTime Function()? nowProvider;

  /// 打开手动记录表单（原决策单），返回保存的笔记。
  ///
  /// 为 null 时不展示「手动记录」入口，避免出现点了没反应的按钮。
  final Future<Note?> Function(BuildContext context)? openManualForm;

  /// 全量笔记；预览弹窗用它挂载「关联原则」。
  ///
  /// 为 null 时由预览弹窗异步读取全库快照兜底。
  final List<Note>? allNotes;

  /// 预览弹窗里点「在决策单中微调」时打开手动决策单，返回保存的笔记。
  ///
  /// 为 null 时回退到直接推入 [DecisionComposerScreen]。
  final Future<Note?> Function(BuildContext context, DecisionChatSummary draft)?
      openDraftInForm;

  /// 默认复盘提醒：确认保存时明确展示，用户可以关掉。
  static const Duration reminderDelay = Duration(days: 30);

  static Future<Note?> push(
    BuildContext context, {
    DecisionAuditService? auditService,
    DateTime Function()? nowProvider,
    Future<Note?> Function(BuildContext context)? openManualForm,
    List<Note>? allNotes,
    Future<Note?> Function(BuildContext context, DecisionChatSummary draft)?
        openDraftInForm,
  }) {
    return Navigator.of(context).push<Note>(
      MaterialPageRoute<Note>(
        builder: (_) => DecisionChatScreen(
          auditService: auditService,
          nowProvider: nowProvider,
          openManualForm: openManualForm,
          allNotes: allNotes,
          openDraftInForm: openDraftInForm,
        ),
      ),
    );
  }

  @override
  State<DecisionChatScreen> createState() => _DecisionChatScreenState();
}

/// 一条已经出现在对话里的消息。
class _ChatEntry {
  _ChatEntry.user(this.content)
      : role = 'user',
        error = null;

  _ChatEntry.assistant(this.content)
      : role = 'assistant',
        error = null;

  final String role;
  final String content;

  /// 非空表示这条用户消息没发出去（或 AI 没回），可以重试。
  String? error;
}

class _DecisionChatScreenState extends State<DecisionChatScreen> {
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final List<_ChatEntry> _entries = [];
  final List<DecisionAuditTurn> _turns = [];

  late final DecisionAuditService _service =
      widget.auditService ?? const DecisionAuditService();

  bool _sending = false;
  bool _summarizing = false;

  /// 输入框里是否有非空文本：只在空 ↔ 非空时刷新，避免每次敲字整页重建。
  bool _inputHasText = false;

  String _streamingContent = '';

  String? _summaryError;
  bool _undecided = false;

  AppLocalizationsSimple get _l10n =>
      AppLocalizationsSimple.of(context) ??
      AppLocalizationsSimple(Localizations.localeOf(context));

  AppConfig get _appConfig => context.read<AppProvider>().appConfig;

  /// 有任何聊天记录或未发送草稿就视为「离开会丢内容」。
  bool get _hasUnsavedDraft => _entries.isNotEmpty || _inputHasText;

  bool _canSendWith(String? configError, String text) =>
      configError == null &&
      !_sending &&
      !_summarizing &&
      text.trim().isNotEmpty;

  /// 至少完成一轮（用户发过一句 + AI 回过一句）才能整理。
  bool get _canSummarize =>
      !_sending &&
      !_summarizing &&
      _turns.any((turn) => turn.role == 'assistant');

  @override
  void initState() {
    super.initState();
    _inputController.addListener(_handleInputChanged);
  }

  @override
  void dispose() {
    _inputController.removeListener(_handleInputChanged);
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _handleInputChanged() {
    final hasText = _inputController.text.trim().isNotEmpty;
    if (hasText == _inputHasText) {
      return;
    }
    setState(() => _inputHasText = hasText);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = _l10n;
    final theme = Theme.of(context);
    final configError = DecisionAuditService.validateConfig(
      context.watch<AppProvider>().appConfig,
    );

    return PopScope<Note>(
      canPop: !_hasUnsavedDraft || _sending || _summarizing,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop || _sending || _summarizing) {
          return;
        }
        final navigator = Navigator.of(context);
        final discard = await confirmDiscardChanges(
          context,
          title: l10n.discardChangesTitle,
          message: l10n.discardChangesMessage,
          cancelLabel: l10n.keepEditing,
          confirmLabel: l10n.discardAndLeave,
        );
        if (!discard) {
          return;
        }
        navigator.pop();
      },
      child: GlassScaffold(
        // 顶栏保持 `BackButton`：离开前的未保存草稿拦截挂在 PopScope 上，
        // 这里只负责把返回入口铺成青瓷色。
        appBar: GlassScaffold.buildGlassAppBar(
          context,
          title: l10n.decisionChatTitle,
          leading: BackButton(color: theme.colorScheme.primary),
          actions: [
            Tooltip(
              message: _canSummarize
                  ? l10n.decisionChatSummarize
                  : l10n.decisionChatNeedTurn,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                // 未满一轮时按钮是禁用的，用外层手势给出「为什么点不了」。
                onTap: (!_canSummarize && !_sending && !_summarizing)
                    ? () => SnackBarUtils.showInfo(
                          context,
                          l10n.decisionChatNeedTurn,
                        )
                    : null,
                child: AbsorbPointer(
                  absorbing: !_canSummarize,
                  child: TextButton(
                    key: const Key('decision-chat-summarize'),
                    onPressed:
                        _canSummarize ? () => unawaited(_summarize()) : null,
                    child: Text(l10n.decisionChatSummarize),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              if (configError != null) ...[
                const SizedBox(height: 12),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: _buildAiHint(l10n),
                ),
              ],
              Expanded(child: _buildTranscript(l10n, theme)),
              _buildComposer(l10n, theme, configError),
            ],
          ),
        ),
      ),
    );
  }

  // ── 未配置 AI 的提示 ────────────────────────────────────────────────────

  Widget _buildAiHint(AppLocalizationsSimple l10n) {
    return PdNoticeBanner(
      key: const Key('decision-chat-not-configured'),
      tone: PrincipleDecisionSemanticTone.warning,
      icon: Icons.cloud_off_outlined,
      text: l10n.decisionChatNotConfigured,
      actionLabel: l10n.decisionChatOpenAiSettings,
      actionKey: const Key('decision-chat-open-ai-settings'),
      onAction: _openAiSettings,
    );
  }

  // ── 对话主体 ────────────────────────────────────────────────────────────

  Widget _buildTranscript(AppLocalizationsSimple l10n, ThemeData theme) {
    final showStreaming = _sending;
    return ListView.builder(
      key: const Key('decision-chat-transcript'),
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      itemCount: _entries.length + 1 + (showStreaming ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == 0) {
          return _buildIntro(l10n, theme);
        }
        final entryIndex = index - 1;
        if (entryIndex >= _entries.length) {
          return _buildReplying(theme);
        }
        return _buildEntry(theme, _entries[entryIndex], entryIndex);
      },
    );
  }

  Widget _buildIntro(AppLocalizationsSimple l10n, ThemeData theme) {
    final isDark = theme.brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const GlassIconBadge(
            icon: Icons.forum_outlined,
            size: 28,
            iconSize: 15,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Container(
              key: const Key('decision-chat-intro'),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              decoration: BoxDecoration(
                color: pdPaperSurfaceColor(theme),
                borderRadius: BorderRadius.circular(14),
                border: Border.fromBorderSide(AppTheme.hairlineBorder(isDark)),
                boxShadow: AppTheme.paperCardShadow(isDark: isDark),
              ),
              child: Text(
                l10n.decisionChatIntro,
                style: theme.textTheme.bodyMedium?.copyWith(
                  height: 1.6,
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEntry(ThemeData theme, _ChatEntry entry, int index) {
    final isUser = entry.role == 'user';
    final isDark = theme.brightness == Brightness.dark;
    // 用户气泡是印泥青瓷；AI 气泡是半透暖纸，读作一张递回来的稿纸。
    final bubbleColor =
        isUser ? theme.colorScheme.primary : pdPaperSurfaceColor(theme);
    final bodyStyle = theme.textTheme.bodyMedium?.copyWith(
      height: 1.65,
      color: isUser ? theme.colorScheme.onPrimary : theme.colorScheme.onSurface,
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment:
            isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Align(
            alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              key: Key('decision-chat-message-$index'),
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * 0.82,
              ),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              decoration: BoxDecoration(
                color: bubbleColor,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(14),
                  topRight: const Radius.circular(14),
                  bottomLeft: Radius.circular(isUser ? 14 : 4),
                  bottomRight: Radius.circular(isUser ? 4 : 14),
                ),
                border: isUser
                    ? null
                    : Border.fromBorderSide(AppTheme.hairlineBorder(isDark)),
              ),
              // 用户消息保持纯文本；AI 回复按 Markdown 渲染且可选中复制。
              child: isUser
                  ? Text(entry.content, style: bodyStyle)
                  : PdMarkdownContent(data: entry.content, style: bodyStyle),
            ),
          ),
          if (entry.error != null) ...[
            const SizedBox(height: 4),
            Row(
              key: Key('decision-chat-message-error-$index'),
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 14,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    entry.error!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
                TextButton(
                  key: Key('decision-chat-retry-$index'),
                  onPressed: (_sending || _summarizing)
                      ? null
                      : () => unawaited(_retry(index)),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  child: Text(
                    _l10n.retry,
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildReplying(ThemeData theme) {
    final text = _streamingContent.trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        key: const Key('decision-chat-replying'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _l10n.decisionChatThinking,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                if (text.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  PdMarkdownContent(
                    data: text,
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.65),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── 底部输入 ────────────────────────────────────────────────────────────

  Widget _buildComposer(
    AppLocalizationsSimple l10n,
    ThemeData theme,
    String? configError,
  ) {
    final isDark = theme.brightness == Brightness.dark;
    final busy = _sending || _summarizing;
    final inputEnabled = configError == null && !busy;

    return Container(
      decoration: BoxDecoration(
        // 半透纸面 + 发丝上边：对话滚到输入区时从纸面下穿过，而不是被硬切。
        color: (isDark ? AppTheme.darkCardColor : AppTheme.surfaceColor)
            .withValues(alpha: 0.94),
        border: Border(top: AppTheme.hairlineBorder(isDark)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_undecided) ...[
            PdNoticeBanner(
              key: const Key('decision-chat-undecided'),
              tone: PrincipleDecisionSemanticTone.warning,
              icon: Icons.help_outline,
              text: l10n.decisionChatUndecided,
              onDismiss: () => setState(() => _undecided = false),
              dismissKey: const Key('decision-chat-dismiss-notice'),
              dismissTooltip: l10n.cancel,
            ),
            const SizedBox(height: 8),
          ],
          if (_summaryError != null) ...[
            PdNoticeBanner(
              key: const Key('decision-chat-summarize-error'),
              tone: PrincipleDecisionSemanticTone.error,
              icon: Icons.error_outline,
              text: _summaryError!,
              actionLabel: l10n.retry,
              actionKey: const Key('decision-chat-summarize-retry'),
              onAction: () => unawaited(_summarize()),
            ),
            const SizedBox(height: 8),
          ],
          if (_summarizing) ...[
            Row(
              key: const Key('decision-chat-summarizing'),
              children: [
                const SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.decisionChatSummarizing,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  key: const Key('decision-chat-input'),
                  controller: _inputController,
                  enabled: inputEnabled,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => unawaited(_send()),
                  decoration: pdInputDecoration(
                    context,
                    hintText: l10n.decisionChatInputHint,
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // 只重建发送键，输入法每敲一个字都不再整页 setState。
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _inputController,
                builder: (context, value, child) {
                  final canSend = _canSendWith(configError, value.text);
                  return IconButton.filled(
                    key: const Key('decision-chat-send'),
                    tooltip: l10n.decisionChatSend,
                    onPressed: canSend ? () => unawaited(_send()) : null,
                    icon: const Icon(Icons.arrow_upward, size: 20),
                  );
                },
              ),
            ],
          ),
          if (widget.openManualForm != null) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: configError != null
                  // 没配 AI 时手动记录就是唯一能走通的路，给足视觉权重。
                  ? FilledButton.tonalIcon(
                      key: const Key('decision-chat-manual-entry'),
                      onPressed:
                          busy ? null : () => unawaited(_openManualForm()),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                      icon: const Icon(Icons.edit_note, size: 18),
                      label: Text(l10n.decisionChatManualEntry),
                    )
                  : TextButton.icon(
                      key: const Key('decision-chat-manual-entry'),
                      onPressed:
                          busy ? null : () => unawaited(_openManualForm()),
                      style: TextButton.styleFrom(
                        foregroundColor: theme.colorScheme.onSurfaceVariant,
                        minimumSize: const Size(0, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      icon: const Icon(Icons.edit_note, size: 16),
                      label: Text(
                        l10n.decisionChatManualEntry,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
            ),
          ],
        ],
      ),
    );
  }

  // ── 发送 / 重试 ─────────────────────────────────────────────────────────

  Future<void> _send() async {
    final text = _inputController.text.trim();
    if (text.isEmpty || _sending || _summarizing) {
      return;
    }
    if (DecisionAuditService.validateConfig(_appConfig) != null) {
      // 没配 AI 时输入框已经禁用，这里再兜一层，避免空跑一次请求。
      return;
    }
    _inputController.clear();
    await _requestReply(_ChatEntry.user(text));
  }

  Future<void> _retry(int index) async {
    if (_sending || _summarizing || index < 0 || index >= _entries.length) {
      return;
    }
    final entry = _entries[index];
    if (entry.error == null) {
      return;
    }
    await _requestReply(entry);
  }

  Future<void> _requestReply(_ChatEntry entry) async {
    final history = List<DecisionAuditTurn>.unmodifiable(_turns);
    setState(() {
      // 重发放在最新一轮，显示顺序和模型收到的上下文一致。
      _entries.remove(entry);
      _entries.add(entry);
      entry.error = null;
      _sending = true;
      _streamingContent = '';
      _summaryError = null;
      _undecided = false;
    });
    _scrollToBottom();

    final result = await _service.discuss(
      config: _appConfig,
      history: history,
      message: entry.content,
      onProgress: _onProgress,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _sending = false;
      _streamingContent = '';
      if (result.isError) {
        entry.error = result.error ?? _l10n.decisionChatFailed;
        return;
      }
      _turns
        ..add(DecisionAuditTurn(role: 'user', content: entry.content))
        ..add(DecisionAuditTurn(role: 'assistant', content: result.content));
      _entries.add(_ChatEntry.assistant(result.content));
    });
    _scrollToBottom();
  }

  void _onProgress(String delta, {required bool reasoning}) {
    if (!mounted || reasoning) {
      return;
    }
    setState(() => _streamingContent += delta);
  }

  // ── 整理为决策 ──────────────────────────────────────────────────────────

  Future<void> _summarize() async {
    if (!_canSummarize) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _summarizing = true;
      _summaryError = null;
      _undecided = false;
    });
    final result = await _service.summarizeDecision(
      config: _appConfig,
      history: List<DecisionAuditTurn>.unmodifiable(_turns),
    );
    if (!mounted) {
      return;
    }
    if (result.isError) {
      setState(() {
        _summarizing = false;
        _summaryError = result.error ?? _l10n.decisionChatSummarizeFailed;
      });
      return;
    }
    setState(() => _summarizing = false);
    final summary = result.summary;
    if (result.isUndecided || summary == null) {
      // 用户还没选定：不生成预览，也不落盘。
      setState(() => _undecided = true);
      return;
    }

    final outcome = await _DecisionPreviewSheet.show(
      context,
      summary: summary,
      allNotes: widget.allNotes,
      nowProvider: widget.nowProvider,
      reminderDelay: DecisionChatScreen.reminderDelay,
    );
    if (!mounted || outcome == null) {
      // 返回讨论：不落盘，历史都还在，可以聊清楚再整理一次。
      return;
    }
    if (outcome.editInForm) {
      // 在表单里微调并保存成功：直接带着笔记退出聊天页。
      final edited = await _openDraftInForm(summary);
      if (!mounted || edited == null) {
        return;
      }
      Navigator.of(context).pop(edited);
      return;
    }
    final created = outcome.note;
    if (created == null) {
      return;
    }
    Navigator.of(context).pop(created);
  }

  // ── 手动记录 / 表单微调 / AI 设置 ───────────────────────────────────────

  Future<void> _openManualForm() async {
    final builder = widget.openManualForm;
    if (builder == null) {
      return;
    }
    final note = await builder(context);
    if (!mounted || note == null) {
      return;
    }
    // 手动保存的笔记直接回传外层，工作台照常刷新。
    Navigator.of(context).pop(note);
  }

  Future<Note?> _openDraftInForm(DecisionChatSummary draft) {
    final builder = widget.openDraftInForm;
    if (builder != null) {
      return builder(context, draft);
    }
    return Navigator.of(context).push<Note>(
      MaterialPageRoute<Note>(
        builder: (_) => DecisionComposerScreen(
          allNotes: widget.allNotes,
          auditService: widget.auditService,
          nowProvider: widget.nowProvider,
          initialDraft: draft,
        ),
      ),
    );
  }

  void _openAiSettings() {
    final router = GoRouter.maybeOf(context);
    if (router == null) {
      return;
    }
    unawaited(router.push<void>('/ai-settings'));
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) {
        return;
      }
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }
}

/// 预览弹窗的操作结果：落盘成功，或转去手动决策单微调。
class _PreviewOutcome {
  const _PreviewOutcome.created(Note this.note) : editInForm = false;

  const _PreviewOutcome.editInForm()
      : note = null,
        editInForm = true;

  final Note? note;
  final bool editInForm;
}

/// 确认预览：未点「保存」之前不会写库。
class _DecisionPreviewSheet extends StatefulWidget {
  const _DecisionPreviewSheet({
    required this.summary,
    required this.reminderDelay,
    this.allNotes,
    this.nowProvider,
  });

  final DecisionChatSummary summary;
  final Duration reminderDelay;
  final List<Note>? allNotes;
  final DateTime Function()? nowProvider;

  static Future<_PreviewOutcome?> show(
    BuildContext context, {
    required DecisionChatSummary summary,
    required Duration reminderDelay,
    List<Note>? allNotes,
    DateTime Function()? nowProvider,
  }) {
    return showModalBottomSheet<_PreviewOutcome>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      elevation: 0,
      builder: (_) => _DecisionPreviewSheet(
        summary: summary,
        reminderDelay: reminderDelay,
        allNotes: allNotes,
        nowProvider: nowProvider,
      ),
    );
  }

  @override
  State<_DecisionPreviewSheet> createState() => _DecisionPreviewSheetState();
}

class _DecisionPreviewSheetState extends State<_DecisionPreviewSheet> {
  late final DateTime _reminderTime = _now().add(widget.reminderDelay);

  /// 可供关联的生效原则（筛选规则与手动决策单一致）。
  List<Note> _principles = const [];

  /// 已勾选的关联原则：id → 引用。
  final Map<String, PrincipleLinkItem> _selectedLinks = {};

  bool _reminderEnabled = true;
  bool _saving = false;
  String? _error;

  DateTime _now() => widget.nowProvider?.call() ?? DateTime.now();

  AppLocalizationsSimple get _l10n =>
      AppLocalizationsSimple.of(context) ??
      AppLocalizationsSimple(Localizations.localeOf(context));

  @override
  void initState() {
    super.initState();
    final provided = widget.allNotes;
    if (provided != null) {
      _principles = _activePrinciples(provided);
    } else {
      unawaited(_loadPrinciples());
    }
  }

  Future<void> _loadPrinciples() async {
    try {
      final notes = await context.read<AppProvider>().loadAllNotesSnapshot();
      if (!mounted) {
        return;
      }
      setState(() => _principles = _activePrinciples(notes));
    } on Object {
      // 原则只是可选的补充信息，读不到就不显示，不打断预览。
      if (!mounted) {
        return;
      }
      setState(() => _principles = const []);
    }
  }

  List<Note> _activePrinciples(List<Note> notes) {
    return notes
        .where(
          (note) =>
              !note.isDeleted &&
              note.deletedAt == null &&
              PrincipleDecisionHelper.isPrincipleNote(note) &&
              PrincipleDecisionHelper.getPrincipleStatus(note) ==
                  PrincipleStatus.active,
        )
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = _l10n;
    final theme = Theme.of(context);
    final summary = widget.summary;

    return PopScope<_PreviewOutcome>(
      canPop: !_saving,
      child: PdSheetFrame(
        key: const Key('decision-preview-sheet'),
        scrollable: false,
        title: l10n.decisionPreviewTitle,
        subtitle: l10n.decisionPreviewHint,
        onClose: _saving ? null : () => Navigator.of(context).pop(),
        closeTooltip: l10n.cancel,
        contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
        footer: _buildFooter(l10n, theme),
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                summary.displayTitle,
                key: const Key('decision-preview-title'),
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 16),
              if (summary.background.isNotEmpty)
                _buildField(l10n.decisionDilemmaLabel, summary.background),
              if (summary.options.isNotEmpty)
                _buildField(l10n.decisionOptionsLabel, summary.options),
              if (summary.choice.isNotEmpty)
                _buildField(l10n.decisionChoiceLabel, summary.choice),
              if (summary.reasoning.isNotEmpty)
                _buildField(l10n.decisionPreviewReasoning, summary.reasoning),
              if (summary.expectation.isNotEmpty)
                _buildField(l10n.decisionExpectationLabel, summary.expectation),
              if (summary.topic.isNotEmpty)
                _buildField(l10n.decisionTopicLabel, summary.topic),
              _buildPrincipleLinks(l10n, theme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFooter(AppLocalizationsSimple l10n, ThemeData theme) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 底部表单外壳自带底色，SwitchListTile 的水波纹要画在自己的 Material 上。
        Material(
          type: MaterialType.transparency,
          child: SwitchListTile(
            key: const Key('decision-preview-reminder'),
            value: _reminderEnabled,
            onChanged: _saving
                ? null
                : (value) => setState(() => _reminderEnabled = value),
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(
              l10n.decisionPreviewReminder,
              style: theme.textTheme.bodyMedium,
            ),
            subtitle: Text(
              _reminderEnabled
                  ? l10n.decisionPreviewReminderOn(
                      _formatDateTime(_reminderTime),
                    )
                  : l10n.decisionReminderNone,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
        if (_error != null)
          Padding(
            key: const Key('decision-preview-error'),
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Icon(
                  Icons.error_outline,
                  size: 15,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _error!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              ],
            ),
          ),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: OutlinedButton.icon(
            key: const Key('decision-preview-edit'),
            onPressed: _saving ? null : _editInForm,
            icon: const Icon(Icons.edit_note, size: 18),
            label: Text(l10n.decisionPreviewEditInForm),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 48,
                child: TextButton(
                  key: const Key('decision-preview-back'),
                  onPressed: _saving ? null : () => Navigator.of(context).pop(),
                  child: Text(l10n.decisionPreviewBack),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: SizedBox(
                height: 48,
                child: FilledButton.icon(
                  key: const Key('decision-preview-save'),
                  onPressed: _saving ? null : _save,
                  icon: _saving
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check, size: 18),
                  label: Text(l10n.decisionPreviewSave),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPrincipleLinks(AppLocalizationsSimple l10n, ThemeData theme) {
    if (_principles.isEmpty) {
      // 没有生效原则时不制造噪声。
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.decisionPreviewLinkPrinciples,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final note in _principles)
                FilterChip(
                  key: Key('decision-preview-principle-${note.id}'),
                  label: Text(
                    PrincipleDecisionHelper.extractNoteTitle(note),
                    style: const TextStyle(fontSize: 12),
                  ),
                  selected: _selectedLinks.containsKey(note.id),
                  onSelected: _saving
                      ? null
                      : (selected) => _togglePrinciple(note, selected),
                ),
            ],
          ),
        ],
      ),
    );
  }

  void _togglePrinciple(Note note, bool selected) {
    setState(() {
      if (!selected) {
        _selectedLinks.remove(note.id);
        return;
      }
      _selectedLinks[note.id] = PrincipleLinkItem(
        principleId: note.id,
        title: PrincipleDecisionHelper.extractNoteTitle(note),
      );
    });
  }

  Widget _buildField(String label, String value) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
          ),
        ],
      ),
    );
  }

  void _editInForm() {
    if (_saving) {
      return;
    }
    Navigator.of(context).pop(const _PreviewOutcome.editInForm());
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    final l10n = _l10n;
    final provider = context.read<AppProvider>();
    final markdown = widget.summary.toMarkdown(
      principleLinks: _selectedLinks.values.toList(growable: false),
    );
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final created = await provider.createNote(markdown);
      var reminderScheduled = false;
      if (_reminderEnabled) {
        try {
          reminderScheduled = await provider.setNoteReminder(
            created.id,
            _reminderTime,
          );
        } on Object {
          // 提醒只是附加动作：排不上提醒也不能把已经写好的决策弄丢。
          reminderScheduled = false;
        }
      }
      if (!mounted) {
        return;
      }
      // 按真实提醒结果给准确反馈，别在失败时说「已提醒」。
      if (!_reminderEnabled) {
        SnackBarUtils.showSuccess(context, l10n.decisionCreatedNoReminder);
      } else if (reminderScheduled) {
        SnackBarUtils.showSuccess(context, l10n.decisionCreated);
      } else {
        SnackBarUtils.showWarning(
          context,
          l10n.decisionCreatedReminderFailed,
        );
      }
      Navigator.of(context).pop(_PreviewOutcome.created(created));
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _saving = false;
        _error = l10n.decisionPreviewSaveFailed;
      });
    }
  }

  String _formatDateTime(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)} '
        '${two(time.hour)}:${two(time.minute)}';
  }
}
