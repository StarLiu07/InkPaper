import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/app_config_model.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/decision_audit_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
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
  });

  /// 讨论 / 整理服务，测试可注入替身。
  final DecisionAuditService? auditService;

  /// 当前时间来源，便于测试锁定默认 30 天复盘提醒。
  final DateTime Function()? nowProvider;

  /// 打开手动记录表单（原决策单），返回保存的笔记。
  ///
  /// 为 null 时不展示「手动记录」入口，避免出现点了没反应的按钮。
  final Future<Note?> Function(BuildContext context)? openManualForm;

  /// 默认复盘提醒：确认保存时明确展示，用户可以关掉。
  static const Duration reminderDelay = Duration(days: 30);

  static Future<Note?> push(
    BuildContext context, {
    DecisionAuditService? auditService,
    DateTime Function()? nowProvider,
    Future<Note?> Function(BuildContext context)? openManualForm,
  }) {
    return Navigator.of(context).push<Note>(
      MaterialPageRoute<Note>(
        builder: (_) => DecisionChatScreen(
          auditService: auditService,
          nowProvider: nowProvider,
          openManualForm: openManualForm,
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

  String _streamingContent = '';
  String _streamingReasoning = '';

  String? _summaryError;
  bool _undecided = false;

  AppLocalizationsSimple get _l10n =>
      AppLocalizationsSimple.of(context) ??
      AppLocalizationsSimple(Localizations.localeOf(context));

  AppConfig get _appConfig => context.read<AppProvider>().appConfig;

  bool get _canSend =>
      !_sending && !_summarizing && _inputController.text.trim().isNotEmpty;

  /// 至少完成一轮（用户发过一句 + AI 回过一句）才能整理。
  bool get _canSummarize =>
      !_sending &&
      !_summarizing &&
      _turns.any((turn) => turn.role == 'assistant');

  @override
  void dispose() {
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = _l10n;
    final theme = Theme.of(context);
    final configError = DecisionAuditService.validateConfig(
      context.watch<AppProvider>().appConfig,
    );

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: Text(l10n.decisionChatTitle),
        actions: [
          Tooltip(
            message: _canSummarize
                ? l10n.decisionChatSummarize
                : l10n.decisionChatNeedTurn,
            child: TextButton(
              key: const Key('decision-chat-summarize'),
              onPressed: _canSummarize ? () => unawaited(_summarize()) : null,
              child: Text(
                _summarizing
                    ? l10n.decisionChatSummarizing
                    : l10n.decisionChatSummarize,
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
            if (configError != null) _buildAiHint(l10n, theme),
            Expanded(child: _buildTranscript(l10n, theme)),
            _buildComposer(l10n, theme),
          ],
        ),
      ),
    );
  }

  // ── 未配置 AI 的提示 ────────────────────────────────────────────────────

  Widget _buildAiHint(AppLocalizationsSimple l10n, ThemeData theme) {
    return Container(
      key: const Key('decision-chat-not-configured'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
      color: AppTheme.warningColor.withValues(alpha: 0.12),
      child: Row(
        children: [
          const Icon(
            Icons.cloud_off_outlined,
            size: 16,
            color: AppTheme.warningColor,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l10n.decisionChatNotConfigured,
              style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
            ),
          ),
          TextButton(
            key: const Key('decision-chat-open-ai-settings'),
            onPressed: _openAiSettings,
            child: Text(
              l10n.decisionChatOpenAiSettings,
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }

  // ── 对话主体 ────────────────────────────────────────────────────────────

  Widget _buildTranscript(AppLocalizationsSimple l10n, ThemeData theme) {
    final showStreaming = _sending;
    return ListView.builder(
      key: const Key('decision-chat-transcript'),
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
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
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              Icons.auto_awesome,
              size: 15,
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Container(
              key: const Key('decision-chat-intro'),
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(14),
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
    final bubbleColor = isUser
        ? theme.colorScheme.primary
        : (isDark ? AppTheme.darkCardColor : AppTheme.surfaceColor);
    final borderColor =
        isDark ? AppTheme.darkDividerColor : AppTheme.dividerColor;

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
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
              decoration: BoxDecoration(
                color: bubbleColor,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(14),
                  topRight: const Radius.circular(14),
                  bottomLeft: Radius.circular(isUser ? 14 : 4),
                  bottomRight: Radius.circular(isUser ? 4 : 14),
                ),
                border: isUser ? null : Border.all(color: borderColor),
              ),
              child: Text(
                entry.content,
                style: theme.textTheme.bodyMedium?.copyWith(
                  height: 1.65,
                  color: isUser
                      ? theme.colorScheme.onPrimary
                      : theme.colorScheme.onSurface,
                ),
              ),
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
                const SizedBox(width: 5),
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
                    minimumSize: const Size(0, 30),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
    final reasoning = _streamingReasoning.trim();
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
          const SizedBox(width: 10),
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
                if (reasoning.isNotEmpty && text.isEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    reasoning,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                ],
                if (text.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    text,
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

  Widget _buildComposer(AppLocalizationsSimple l10n, ThemeData theme) {
    final isDark = theme.brightness == Brightness.dark;
    final surfaceColor =
        isDark ? AppTheme.darkCardColor : AppTheme.surfaceColor;
    final borderColor =
        isDark ? AppTheme.darkDividerColor : AppTheme.dividerColor;

    return Container(
      decoration: BoxDecoration(
        color: surfaceColor,
        border: Border(top: BorderSide(color: borderColor)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_undecided) ...[
            _buildNotice(
              key: const Key('decision-chat-undecided'),
              text: l10n.decisionChatUndecided,
              color: AppTheme.warningColor,
              icon: Icons.help_outline,
              onClose: () => setState(() => _undecided = false),
            ),
            const SizedBox(height: 8),
          ],
          if (_summaryError != null) ...[
            _buildNotice(
              key: const Key('decision-chat-summarize-error'),
              text: _summaryError!,
              color: theme.colorScheme.error,
              icon: Icons.error_outline,
              onRetry: () => unawaited(_summarize()),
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
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => unawaited(_send()),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: l10n.decisionChatInputHint,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                key: const Key('decision-chat-send'),
                tooltip: l10n.decisionChatSend,
                onPressed: _canSend ? () => unawaited(_send()) : null,
                icon: const Icon(Icons.arrow_upward, size: 20),
              ),
            ],
          ),
          if (widget.openManualForm != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('decision-chat-manual-entry'),
                onPressed: (_sending || _summarizing)
                    ? null
                    : () => unawaited(_openManualForm()),
                style: TextButton.styleFrom(
                  foregroundColor: theme.colorScheme.onSurfaceVariant,
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.edit_note, size: 16),
                label: Text(
                  l10n.decisionChatManualEntry,
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildNotice({
    required Key key,
    required String text,
    required Color color,
    required IconData icon,
    VoidCallback? onRetry,
    VoidCallback? onClose,
  }) {
    return Container(
      key: key,
      padding: EdgeInsets.fromLTRB(
        10,
        6,
        onClose == null && onRetry == null ? 10 : 4,
        6,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    height: 1.5,
                    color: color,
                  ),
            ),
          ),
          if (onRetry != null)
            TextButton(
              key: const Key('decision-chat-summarize-retry'),
              onPressed: onRetry,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 30),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                _l10n.retry,
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
          if (onClose != null)
            IconButton(
              key: const Key('decision-chat-dismiss-notice'),
              tooltip: _l10n.cancel,
              onPressed: onClose,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.close, size: 15),
            ),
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
    final history = List<DecisionAuditTurn>.unmodifiable(_turns);
    _inputController.clear();
    final entry = _ChatEntry.user(text);
    setState(() {
      _entries.add(entry);
      _sending = true;
      _streamingContent = '';
      _streamingReasoning = '';
    });
    _scrollToBottom();

    final result = await _service.discuss(
      config: _appConfig,
      history: history,
      message: text,
      onProgress: _onProgress,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _sending = false;
      _streamingContent = '';
      _streamingReasoning = '';
      if (result.isError) {
        entry.error = result.error ?? _l10n.decisionChatFailed;
        return;
      }
      _turns
        ..add(DecisionAuditTurn(role: 'user', content: text))
        ..add(DecisionAuditTurn(role: 'assistant', content: result.content));
      _entries.add(_ChatEntry.assistant(result.content));
    });
    _scrollToBottom();
  }

  Future<void> _retry(int index) async {
    if (_sending || _summarizing) {
      return;
    }
    if (index < 0 || index >= _entries.length) {
      return;
    }
    final entry = _entries[index];
    if (entry.error == null) {
      return;
    }
    // 失败的这一轮从未写进历史：重试时按原来的上下文重新发一遍。
    final history = List<DecisionAuditTurn>.unmodifiable(_turns);
    setState(() {
      entry.error = null;
      _sending = true;
      _streamingContent = '';
      _streamingReasoning = '';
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
      _streamingReasoning = '';
      if (result.isError) {
        entry.error = result.error ?? _l10n.decisionChatFailed;
        return;
      }
      _turns
        ..add(DecisionAuditTurn(role: 'user', content: entry.content))
        ..add(DecisionAuditTurn(role: 'assistant', content: result.content));
      _entries.insert(index + 1, _ChatEntry.assistant(result.content));
    });
    _scrollToBottom();
  }

  void _onProgress(String delta, {required bool reasoning}) {
    if (!mounted) {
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

  // ── 整理为决策 ──────────────────────────────────────────────────────────

  Future<void> _summarize() async {
    if (!_canSummarize) {
      return;
    }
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

    final created = await _DecisionPreviewSheet.show(
      context,
      summary: summary,
      nowProvider: widget.nowProvider,
      reminderDelay: DecisionChatScreen.reminderDelay,
    );
    if (!mounted || created == null) {
      // 返回讨论：不落盘，历史都还在，可以聊清楚再整理一次。
      return;
    }
    Navigator.of(context).pop(created);
  }

  // ── 手动记录 / AI 设置 ──────────────────────────────────────────────────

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

/// 确认预览：未点「保存」之前不会写库。
class _DecisionPreviewSheet extends StatefulWidget {
  const _DecisionPreviewSheet({
    required this.summary,
    required this.reminderDelay,
    this.nowProvider,
  });

  final DecisionChatSummary summary;
  final Duration reminderDelay;
  final DateTime Function()? nowProvider;

  static Future<Note?> show(
    BuildContext context, {
    required DecisionChatSummary summary,
    required Duration reminderDelay,
    DateTime Function()? nowProvider,
  }) {
    final theme = Theme.of(context);
    return showModalBottomSheet<Note>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: theme.scaffoldBackgroundColor,
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.94,
        child: _DecisionPreviewSheet(
          summary: summary,
          reminderDelay: reminderDelay,
          nowProvider: nowProvider,
        ),
      ),
    );
  }

  @override
  State<_DecisionPreviewSheet> createState() => _DecisionPreviewSheetState();
}

class _DecisionPreviewSheetState extends State<_DecisionPreviewSheet> {
  late final DateTime _reminderTime = _now().add(widget.reminderDelay);
  late final String _markdown = widget.summary.toMarkdown();

  bool _reminderEnabled = true;
  bool _saving = false;
  String? _error;

  DateTime _now() => widget.nowProvider?.call() ?? DateTime.now();

  AppLocalizationsSimple get _l10n =>
      AppLocalizationsSimple.of(context) ??
      AppLocalizationsSimple(Localizations.localeOf(context));

  @override
  Widget build(BuildContext context) {
    final l10n = _l10n;
    final theme = Theme.of(context);
    final summary = widget.summary;

    return SafeArea(
      top: false,
      child: Column(
        key: const Key('decision-preview-sheet'),
        children: [
          const SizedBox(height: 8),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 8, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.decisionPreviewTitle,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l10n.decisionPreviewHint,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: const Key('decision-preview-close'),
                  tooltip: l10n.cancel,
                  onPressed: _saving ? null : () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    summary.title.isEmpty
                        ? l10n.decisionTitleLabel
                        : summary.title,
                    key: const Key('decision-preview-title'),
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (summary.background.isNotEmpty)
                    _buildField(l10n.decisionDilemmaLabel, summary.background),
                  if (summary.options.isNotEmpty)
                    _buildField(l10n.decisionOptionsLabel, summary.options),
                  if (summary.choice.isNotEmpty)
                    _buildField(l10n.decisionChoiceLabel, summary.choice),
                  if (summary.reasoning.isNotEmpty)
                    _buildField(
                      l10n.decisionPreviewReasoning,
                      summary.reasoning,
                    ),
                  if (summary.expectation.isNotEmpty)
                    _buildField(
                      l10n.decisionExpectationLabel,
                      summary.expectation,
                    ),
                  if (summary.topic.isNotEmpty)
                    _buildField(
                      l10n.decisionTopicLabel,
                      '#${summary.topic}',
                    ),
                  const SizedBox(height: 6),
                  Text(
                    l10n.decisionPreviewMarkdown,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    key: const Key('decision-preview-markdown'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color:
                          theme.colorScheme.onSurface.withValues(alpha: 0.03),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: theme.colorScheme.outlineVariant
                            .withValues(alpha: 0.6),
                      ),
                    ),
                    child: Text(
                      _markdown,
                      style: theme.textTheme.bodySmall?.copyWith(
                        height: 1.6,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          SwitchListTile(
            key: const Key('decision-preview-reminder'),
            value: _reminderEnabled,
            onChanged: _saving
                ? null
                : (value) => setState(() => _reminderEnabled = value),
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            title: Text(
              l10n.decisionPreviewReminder,
              style: theme.textTheme.bodyMedium,
            ),
            subtitle: Text(
              _reminderEnabled
                  ? l10n
                      .decisionPreviewReminderOn(_formatDateTime(_reminderTime))
                  : l10n.decisionReminderNone,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (_error != null)
            Padding(
              key: const Key('decision-preview-error'),
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                children: [
                  Icon(
                    Icons.error_outline,
                    size: 15,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(width: 6),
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
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: TextButton(
                    key: const Key('decision-preview-back'),
                    onPressed:
                        _saving ? null : () => Navigator.of(context).pop(),
                    child: Text(l10n.decisionPreviewBack),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: SizedBox(
                    height: 46,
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
          ),
        ],
      ),
    );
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
          const SizedBox(height: 3),
          Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
          ),
        ],
      ),
    );
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    final l10n = _l10n;
    final provider = context.read<AppProvider>();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final created = await provider.createNote(_markdown);
      if (_reminderEnabled) {
        try {
          await provider.setNoteReminder(created.id, _reminderTime);
        } on Object {
          // 提醒只是附加动作：排不上提醒也不能把已经写好的决策弄丢。
        }
      }
      if (!mounted) {
        return;
      }
      SnackBarUtils.showSuccess(context, l10n.decisionCreated);
      Navigator.of(context).pop(created);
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
