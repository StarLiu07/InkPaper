import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/notes_qa_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/notes_context_builder.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/sidebar.dart';
import 'package:provider/provider.dart';

/// 「问笔记」：以全库笔记为资料跟 AI 对话。
class NoteChatScreen extends StatefulWidget {
  const NoteChatScreen({super.key});

  @override
  State<NoteChatScreen> createState() => _NoteChatScreenState();
}

class _NoteChatScreenState extends State<NoteChatScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final NotesQaService _service = NotesQaService();
  final FocusNode _inputFocusNode = FocusNode();

  final List<_ChatMessage> _messages = <_ChatMessage>[];
  final List<QaTurn> _history = <QaTurn>[];

  bool _isSending = false;
  NotesContext? _lastContext;

  /// 悬浮输入条自身高度 + 呼吸留白，供列表底部让位。
  static const double _composerReserve = 78;

  /// 全量笔记快照：第一次提问时读一次，之后复用，避免每次发送都查一遍数据库
  List<Note>? _allNotesSnapshot;
  int _totalNoteCount = 0;

  static const List<String> _suggestions = <String>[
    '我这周主要在关注什么？',
    '关于运动，我的记录里有哪些进展？',
    '我最早关于运动的笔记是什么时候？',
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _preloadNotes();
    });
  }

  @override
  void dispose() {
    _inputController.dispose();
    _scrollController.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  /// 预取全量笔记：首页列表是分页的，直接用 provider.notes 只能拿到几十条
  Future<void> _preloadNotes() async {
    final provider = Provider.of<AppProvider>(context, listen: false);
    final notes = await provider.loadAllNotesSnapshot();
    if (!mounted) {
      return;
    }
    setState(() {
      _allNotesSnapshot = notes;
      _totalNoteCount = notes.length;
    });
  }

  void _openDrawer() => _scaffoldKey.currentState?.openDrawer();

  String _contextLabel(NotesContext context) {
    final base = context.truncated
        ? '已读入 ${context.noteCount} / ${context.totalCandidates} 条'
        : '已读入 ${context.noteCount} 条笔记';
    if (!context.hasRetrieval) {
      return base;
    }
    return '$base · 相关 ${context.relevantCount} 条';
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) {
        return;
      }
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _send([String? preset]) async {
    final question = (preset ?? _inputController.text).trim();
    if (question.isEmpty || _isSending) {
      return;
    }

    final provider = Provider.of<AppProvider>(context, listen: false);
    setState(() {
      _isSending = true;
      _messages.add(_ChatMessage.user(question));
      _messages.add(_ChatMessage.pending());
      _inputController.clear();
    });
    _scrollToBottom();

    final notes = _allNotesSnapshot ?? await provider.loadAllNotesSnapshot();
    _allNotesSnapshot = notes;

    final result = await _service.ask(
      config: provider.appConfig,
      notes: notes,
      history: List<QaTurn>.from(_history),
      question: question,
    );

    if (!mounted) {
      return;
    }
    setState(() {
      _messages.removeLast(); // 去掉 pending
      _lastContext = result.context;
      if (result.isError) {
        _messages.add(_ChatMessage.error(result.error!));
      } else {
        _messages.add(_ChatMessage.ai(result.answer));
        _history.add(QaTurn(question: question, answer: result.answer));
      }
      _isSending = false;
    });
    _scrollToBottom();
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) {
      return;
    }
    SnackBarUtils.showSuccess(
      context,
      AppLocalizationsSimple.of(context)?.reviewCopiedShort ?? '已复制',
    );
  }

  /// 清空对话前先确认：一次误触会连上下文一起清掉。
  Future<void> _confirmClear() async {
    final l10n = AppLocalizationsSimple.of(context);
    final confirmed = await showGlassDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清空对话'),
        content: const Text('会连同这轮对话的上下文一起清掉，让 AI 从零开始。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n?.cancel ?? '取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n?.clear ?? '清除'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) {
      return;
    }
    setState(() {
      _messages.clear();
      _history.clear();
      _lastContext = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return GlassPaperBackdrop(
      child: SizedBox.expand(
        child: Scaffold(
          key: _scaffoldKey,
          backgroundColor: Colors.transparent,
          resizeToAvoidBottomInset: true,
          drawer: const Sidebar(),
          drawerEdgeDragWidth: MediaQuery.sizeOf(context).width * 0.2,
          appBar: _buildAppBar(context, isDarkMode),
          body: Stack(
            children: <Widget>[
              // 列表铺满整屏，悬浮玻璃输入条才采样得到真实滚动内容。
              Positioned.fill(
                child: _messages.isEmpty
                    ? _buildEmptyState(isDarkMode)
                    : ListView.builder(
                        controller: _scrollController,
                        padding: EdgeInsets.fromLTRB(
                          16,
                          8,
                          16,
                          _composerReserve + bottomInset,
                        ),
                        itemCount: _messages.length,
                        itemBuilder: (context, index) => _buildBubble(
                          _messages[index],
                          isDarkMode,
                          isLatest: index == _messages.length - 1,
                        ),
                      ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: _buildComposerBar(isDarkMode),
              ),
            ],
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(BuildContext context, bool isDarkMode) {
    final ink =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final secondary = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    final accent =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final contextLabel =
        _lastContext == null ? null : _contextLabel(_lastContext!);

    return GlassScaffold.buildGlassAppBar(
      context,
      showMenuButton: true,
      onMenuPressed: _openDrawer,
      titleWidget: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            AppLocalizationsSimple.of(context)?.askNotes ?? '问笔记',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: ink,
            ),
          ),
          if (contextLabel != null)
            Text(
              // 有截断时把"装了多少 / 总共多少"说清楚，别让人以为全读了；
              // 检索命中时再补一句"其中多少条和这次问题相关"
              contextLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: secondary),
            ),
        ],
      ),
      actions: <Widget>[
        if (_messages.isNotEmpty)
          IconButton(
            tooltip: '清空对话',
            icon: Icon(
              Icons.delete_outline_rounded,
              color: accent,
              size: 22,
            ),
            onPressed: _isSending ? null : _confirmClear,
          ),
        const SizedBox(width: 4),
      ],
    );
  }

  Widget _buildEmptyState(bool isDarkMode) {
    final ink =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final secondary = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    final accent =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final noteCountText =
        _totalNoteCount > 0 ? '本机 $_totalNoteCount 条' : '本机全部';

    return ListView(
      padding: EdgeInsets.fromLTRB(
        20,
        36,
        20,
        _composerReserve + MediaQuery.paddingOf(context).bottom,
      ),
      children: <Widget>[
        const Center(
          child: GlassIconBadge(
            icon: Icons.forum_outlined,
            size: 72,
            iconSize: 32,
          ),
        ),
        const SizedBox(height: 20),
        Text(
          '就你的笔记问点什么',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w600,
            color: ink,
            letterSpacing: 0.2,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          '会把$noteCountText笔记（不含图片）作为资料交给 AI，'
          '回答只依据这些内容。',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: secondary, height: 1.6),
        ),
        const SizedBox(height: 28),
        const GlassSectionHeader(
          title: '试试这些',
          padding: EdgeInsets.fromLTRB(6, 0, 6, 10),
        ),
        for (final suggestion in _suggestions)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: PaperSurfaceCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              onTap: () => _send(suggestion),
              child: Row(
                children: <Widget>[
                  const GlassIconBadge(
                    icon: Icons.auto_awesome_rounded,
                    size: 26,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      suggestion,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.35,
                        color: ink,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.north_east_rounded,
                    size: 16,
                    color: accent.withValues(alpha: 0.65),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildBubble(
    _ChatMessage message,
    bool isDarkMode, {
    required bool isLatest,
  }) {
    final accent =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final ink =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;

    if (message.isUser) {
      // 青瓷印泥：亮色实色铺底，暗色降到 85% 让深墨底透出一点气孔。
      final start = isDarkMode
          ? AppTheme.primaryColor.withValues(alpha: 0.85)
          : AppTheme.primaryColor;
      final end = isDarkMode
          ? AppTheme.primaryColor.withValues(alpha: 0.70)
          : AppTheme.primaryDarkColor;
      final foreground =
          isDarkMode ? AppTheme.darkTextPrimaryColor : Colors.white;
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(bottom: 14, left: 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[start, end],
            ),
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomLeft: Radius.circular(18),
              bottomRight: Radius.circular(6),
            ),
            boxShadow: isDarkMode
                ? null
                : <BoxShadow>[
                    BoxShadow(
                      color: accent.withValues(alpha: 0.18),
                      blurRadius: 12,
                      offset: const Offset(0, 3),
                    ),
                  ],
          ),
          child: Text(
            message.text,
            style: TextStyle(
              fontSize: 14,
              height: 1.5,
              color: foreground,
            ),
          ),
        ),
      );
    }

    final lastContext = _lastContext;
    final sourcePill = isLatest && !message.isError && lastContext != null
        ? _buildSourcePill(lastContext, isDarkMode)
        : null;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        GlassIconBadge(
          icon: message.isError
              ? Icons.error_outline_rounded
              : Icons.auto_awesome_rounded,
          size: 28,
          iconSize: 15,
          color: message.isError ? AppTheme.errorColor : accent,
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 14, right: 24),
            child: message.isPending
                ? _buildPendingBubble(isDarkMode)
                : message.isError
                    ? _buildErrorBubble(message.text)
                    : PaperSurfaceCard(
                        borderRadius: 18,
                        padding: const EdgeInsets.fromLTRB(14, 12, 10, 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              message.text,
                              style: TextStyle(
                                fontSize: 14,
                                height: 1.65,
                                color: ink,
                              ),
                            ),
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: sourcePill == null
                                      ? const SizedBox.shrink()
                                      : Align(
                                          alignment: Alignment.centerLeft,
                                          child: sourcePill,
                                        ),
                                ),
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    foregroundColor: accent,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                    ),
                                    minimumSize: const Size(0, 32),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: () => _copy(message.text),
                                  icon:
                                      const Icon(Icons.copy_rounded, size: 14),
                                  label: const Text(
                                    '复制',
                                    style: TextStyle(fontSize: 12),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
          ),
        ),
      ],
    );
  }

  /// 思考过程胶囊：青瓷淡底 + 发丝描边，不用高饱和实色抢注意力。
  Widget _buildPendingBubble(bool isDarkMode) {
    final accent =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final secondary = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDarkMode ? 0.14 : 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.fromBorderSide(AppTheme.hairlineBorder(isDarkMode)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: accent,
            ),
          ),
          const SizedBox(width: 10),
          Text(
            '正在翻你的笔记…',
            style: TextStyle(fontSize: 13, color: secondary),
          ),
        ],
      ),
    );
  }

  /// 错误气泡：淡红纸底 + errorColor 描边，替掉刺眼的橙色。
  Widget _buildErrorBubble(String text) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: AppTheme.errorColor.withValues(alpha: 0.12),
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(6),
          topRight: Radius.circular(18),
          bottomLeft: Radius.circular(18),
          bottomRight: Radius.circular(18),
        ),
        border: Border.all(color: AppTheme.errorColor.withValues(alpha: 0.45)),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 14,
          height: 1.6,
          color: AppTheme.errorColor,
        ),
      ),
    );
  }

  /// 引用来源胶囊：青瓷淡底 + 发丝描边，只挂在最新一条回答上。
  Widget _buildSourcePill(NotesContext notesContext, bool isDarkMode) {
    final accent =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final label = notesContext.hasRetrieval
        ? '相关 ${notesContext.relevantCount} 条'
        : '已读入 ${notesContext.noteCount} 条';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDarkMode ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.fromBorderSide(AppTheme.hairlineBorder(isDarkMode)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.menu_book_rounded, size: 12, color: accent),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: accent,
            ),
          ),
        ],
      ),
    );
  }

  /// 底部悬浮液态玻璃输入条：与首页输入条同源的 `r26` 胶囊。
  Widget _buildComposerBar(bool isDarkMode) {
    final ink =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final tertiary = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;
    final accent =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final onAccent = AppTheme.buttonForegroundColor(isDark: isDarkMode);

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: GlassPanel(
          floating: true,
          borderRadius: 26,
          padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
          shadows: isDarkMode
              ? const <BoxShadow>[]
              : <BoxShadow>[
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 132),
                  child: TextField(
                    controller: _inputController,
                    focusNode: _inputFocusNode,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    style: TextStyle(fontSize: 14, height: 1.4, color: ink),
                    cursorColor: accent,
                    decoration: InputDecoration(
                      hintText:
                          AppLocalizationsSimple.of(context)?.askNotesHint ??
                              '问问你的笔记…',
                      hintStyle: TextStyle(fontSize: 14, color: tertiary),
                      // 玻璃内部必须是透明的，否则会继承 AppTheme 的实心填充
                      // 与描边，把胶囊糊成一块矩形输入框。
                      filled: false,
                      fillColor: Colors.transparent,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      errorBorder: InputBorder.none,
                      focusedErrorBorder: InputBorder.none,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Tooltip(
                  message: '发送',
                  child: FilledButton(
                    onPressed: _isSending ? null : _send,
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: onAccent,
                      disabledBackgroundColor: accent.withValues(alpha: 0.32),
                      disabledForegroundColor: onAccent.withValues(alpha: 0.55),
                      fixedSize: const Size(40, 40),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: const CircleBorder(),
                    ),
                    child: Icon(
                      _isSending
                          ? Icons.hourglass_top_rounded
                          : Icons.arrow_upward_rounded,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChatMessage {
  _ChatMessage._({
    required this.text,
    required this.isUser,
    required this.isPending,
    required this.isError,
  });

  factory _ChatMessage.user(String text) => _ChatMessage._(
        text: text,
        isUser: true,
        isPending: false,
        isError: false,
      );

  factory _ChatMessage.ai(String text) => _ChatMessage._(
        text: text,
        isUser: false,
        isPending: false,
        isError: false,
      );

  factory _ChatMessage.error(String text) => _ChatMessage._(
        text: text,
        isUser: false,
        isPending: false,
        isError: true,
      );

  factory _ChatMessage.pending() => _ChatMessage._(
        text: '',
        isUser: false,
        isPending: true,
        isError: false,
      );

  final String text;
  final bool isUser;
  final bool isPending;
  final bool isError;
}
