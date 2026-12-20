import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/note_edit_history_screen.dart';
import 'package:inkpaper/services/ai_enhanced_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/image_utils.dart';
import 'package:inkpaper/utils/logger.dart';
import 'package:inkpaper/utils/memos_content_helper.dart';
import 'package:inkpaper/utils/note_reference.dart';
import 'package:inkpaper/utils/note_timestamp_format.dart';
import 'package:inkpaper/utils/principle_decision_helper.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/utils/tag_path_utils.dart';
import 'package:inkpaper/utils/tag_utils.dart' as tag_utils;
import 'package:inkpaper/utils/text_style_helper.dart';
import 'package:inkpaper/utils/todo_parser.dart';
import 'package:inkpaper/widgets/decision_review_sheet.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/note_actions_ui.dart';
import 'package:inkpaper/widgets/note_editor_page.dart';
import 'package:inkpaper/widgets/note_image_grid.dart';
import 'package:inkpaper/widgets/note_more_options_menu.dart';
import 'package:inkpaper/widgets/note_preview_text.dart';
import 'package:inkpaper/widgets/note_tag_pill.dart';
import 'package:inkpaper/widgets/note_video_card.dart';
import 'package:inkpaper/widgets/principle_decision_banners.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

class NoteDetailScreen extends StatefulWidget {
  const NoteDetailScreen({required this.noteId, super.key});
  final String noteId;

  @override
  State<NoteDetailScreen> createState() => _NoteDetailScreenState();
}

class _NoteDetailScreenState extends State<NoteDetailScreen> {
  Note? _note;
  bool _loadingNote = true;
  bool _noteLoadFailed = false;

  // AI 摘要
  final AIEnhancedService _aiEnhancedService = AIEnhancedService();
  String? _aiSummary;
  bool _isGeneratingSummary = false;
  bool _showSummary = false;

  /// 图片路径只在笔记数据变化时算一次。放在 build 里的话，
  /// 每次 setState 都要重跑一遍全文正则。
  List<String> _renderImagePaths = const <String>[];

  /// 视频路径同理，一条笔记最多一段。
  List<String> _renderVideoPaths = const <String>[];

  /// 正文字数：只数看得见的字，图片/视频/链接的 Markdown 语法不算。
  int _wordCount = 0;

  /// 全库笔记快照，只给原则横幅算反向引用（遵循 / 破例 / 证据）。
  ///
  /// 不能用 `appProvider.notes`：那是首屏分页切片，只含已加载的那几十条，
  /// 用它算引用次数会随滚动条位置变化。非原则笔记不额外查库，保持空列表。
  List<Note> _allNotesSnapshot = const <Note>[];

  AppProvider? _listenedProvider;

  @override
  void initState() {
    super.initState();
    _loadNote();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final provider = Provider.of<AppProvider>(context, listen: false);
    if (!identical(provider, _listenedProvider)) {
      _listenedProvider?.removeListener(_onProviderChanged);
      _listenedProvider = provider..addListener(_onProviderChanged);
    }
  }

  @override
  void dispose() {
    _listenedProvider?.removeListener(_onProviderChanged);
    super.dispose();
  }

  void _onProviderChanged() {
    if (!mounted) {
      return;
    }
    final updated = _listenedProvider?.getNoteById(widget.noteId);
    if (updated == null) {
      return;
    }
    final current = _note;
    if (current != null &&
        current.content == updated.content &&
        current.updatedAt == updated.updatedAt) {
      return;
    }
    setState(() => _setNote(updated));
  }

  /// 统一更新笔记，并同步图片路径缓存。只能在 setState 内调用。
  void _setNote(Note? note) {
    _note = note;
    if (note == null) {
      _renderImagePaths = const <String>[];
      _renderVideoPaths = const <String>[];
      return;
    }
    // 图片与视频一次扫出，避免对同一篇正文跑两遍媒体正则
    final mediaPaths = MemosContentHelper.extractNoteMediaPaths(note);
    _renderImagePaths = mediaPaths.images;
    _renderVideoPaths = mediaPaths.videos;
    _wordCount = _countVisibleChars(note.content);
  }

  /// 字数口径：只数「看得见的字」，空白不算，Markdown 语法也不算。
  ///
  /// 原来直接用 `note.content.length`：一张图写成 `![](https://.../a.jpg)`
  /// 就凭空多出 90 多个字，用户明明只写了几句却显示几百字。
  int _countVisibleChars(String content) {
    final visible = MemosContentHelper.previewVisibleText(content);
    return visible.replaceAll(RegExp(r'\s+'), '').length;
  }

  Future<void> _loadNote() async {
    final appProvider = Provider.of<AppProvider>(context, listen: false);
    final noteId = widget.noteId;
    Note? note;
    var failed = false;
    try {
      note = appProvider.getNoteById(noteId) ??
          await appProvider.databaseService.getNoteById(noteId);
    } on Object catch (error) {
      debugPrint('NoteDetailScreen: 加载笔记失败: $error');
      failed = true;
    }
    if (!mounted) {
      return;
    }
    // 只有原则横幅需要全库快照（算反向引用），普通笔记不白跑一次全表查询。
    // 精简 mock Provider 没实现数据库时这里会抛错，兜底成空列表即可——
    // 横幅少显示几条引用，不能连正文都打不开。
    var snapshot = const <Note>[];
    if (note != null && PrincipleDecisionHelper.isPrincipleNote(note)) {
      try {
        snapshot = await appProvider.loadAllNotesSnapshot();
      } on Object catch (error) {
        debugPrint('NoteDetailScreen: 加载全量笔记快照失败: $error');
        snapshot = const <Note>[];
      }
      if (!mounted) {
        return;
      }
    }
    final removed = !failed && note == null && _note != null;
    setState(() {
      _loadingNote = false;
      _noteLoadFailed = failed;
      _allNotesSnapshot = snapshot;
      _setNote(note);
    });
    if (removed) {
      unawaited(Navigator.of(context).maybePop());
    }
  }

  /// 九宫格长按：保存本地图片文件（旧服务器资源只剩本地缓存副本可存）。
  void _showGridImageSaveDialog(String path) {
    ImageUtils.showImageSaveDialog(context, path);
  }

  // 🔥 处理链接点击
  Future<void> _handleLinkTap(String? href) async {
    if (href == null || href.isEmpty) {
      return;
    }

    try {
      // 处理笔记内部引用：NotePreviewText 传来的 ref:<encodedId>，
      // 兼容旧的 [[noteId]] 形式
      final noteId = NoteReference.targetFromHref(href);
      if (noteId != null) {
        if (noteId.isNotEmpty) {
          unawaited(
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (context) => NoteDetailScreen(noteId: noteId),
              ),
            ),
          );
        }
        return;
      }

      // 处理外部链接
      final uri = Uri.parse(href);
      if (await canLaunchUrl(uri)) {
        await launchUrl(
          uri,
          mode: LaunchMode.externalApplication,
        );
      } else {
        if (mounted) {
          SnackBarUtils.showWarning(
            context,
            '${AppLocalizationsSimple.of(context)?.unableToOpenLink ?? '无法打开链接'}: $href',
          );
        }
      }
    } on Object catch (e) {
      if (mounted) {
        SnackBarUtils.showError(
          context,
          '${AppLocalizationsSimple.of(context)?.linkError ?? '链接错误'}: $e',
        );
      }
    }
  }

  /// 长按正文：复制笔记内容（正文不再可选中，复制走这里）。
  Future<void> _copyNoteContent() async {
    final note = _note;
    if (note == null) {
      return;
    }
    final text = MemosContentHelper.previewVisibleText(note.content).trim();
    final copyText = text.isEmpty ? note.content.trim() : text;
    if (copyText.isEmpty) {
      return;
    }
    await Clipboard.setData(ClipboardData(text: copyText));
    if (!mounted) {
      return;
    }
    unawaited(HapticFeedback.selectionClick());
    SnackBarUtils.showSuccess(context, '已复制笔记内容');
  }

  /// 打开全屏编辑器。
  ///
  /// 原来这里是「双击正文 → 弹底部小卡片」。编辑已有笔记是重活：正文可能有
  /// 几十行、还要调图片顺序、加标签，220px 高的小卡片撑不住。现在统一走全屏
  /// 编辑器，保存后 pop 回本页再刷新——阅读与编辑仍是同一个入口，只是多了一个
  /// 「编辑」状态，不再需要用户先猜「双击可以编辑」。
  Future<void> _openEditor(Note note) async {
    if (_note == null) {
      return;
    }
    final appProvider = Provider.of<AppProvider>(context, listen: false);
    await NoteEditorPage.open(
      context,
      noteId: note.id,
      initialContent: note.content,
      onSave: (content) async {
        await appProvider.updateNote(note, content);
      },
    );
    if (!mounted) {
      return;
    }
    await _loadNote();
  }

  /// 单击正文 / 正文下方的空白＝进编辑态（阅读态唯一的点击入口）。
  void _enterEditor() {
    final note = _note;
    if (note == null) {
      return;
    }
    unawaited(_openEditor(note));
  }

  /// 点标签（正文里的行内 `#标签` 与末尾标签胶囊共用）：跳标签列表。
  ///
  /// 胶囊的 `InkWell` 会拿到手势竞技场的胜利，不会把这次点击交给正文的
  /// `_enterEditor`。
  void _openTagNotes(String tagName) {
    try {
      final tagPath = normalizeIncomingTagPath(tagName);
      if (tagPath == null) {
        return;
      }
      context.pushNamed(
        'tag-notes',
        queryParameters: <String, String>{'tag': tagPath},
      );
    } on Object catch (e, stackTrace) {
      Log.ui.error(
        'Failed to navigate from note detail tag',
        error: e,
        stackTrace: stackTrace,
        data: {'tagName': tagName},
      );
    }
  }

  /// 原则横幅的「查看演进史」：有路由表走命名路由，没有就退回本页路由。
  ///
  /// 详情页会被挂到不带 GoRouter 的宿主里（测试、二次开发嵌入），
  /// 直接 `context.push` 在那里只会抛 “No GoRouter found in context”。
  Future<void> _openHistory() async {
    final note = _note;
    if (note == null) {
      return;
    }
    if (GoRouter.maybeOf(context) != null) {
      await context.push('/note-history/${note.id}');
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => NoteEditHistoryScreen(noteId: note.id),
        ),
      );
    }
    if (!mounted) {
      return;
    }
    await _loadNote();
  }

  /// 原则横幅里的反向引用：与正文引用同一套跳转。
  void _openReferencedNote(String noteId) {
    if (noteId.isEmpty) {
      return;
    }
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => NoteDetailScreen(noteId: noteId),
        ),
      ),
    );
  }

  /// 元信息卡里的引用入口：与三点菜单「引用详情」走同一个弹层。
  void _openReferences() {
    final note = _note;
    if (note == null) {
      return;
    }
    unawaited(NoteActionsUi.showReferences(context: context, note: note));
  }

  /// 决策横幅的「立即复盘」：拉起复盘表单，保存后刷新正文与状态徽标。
  Future<void> _startDecisionReview() async {
    final note = _note;
    if (note == null) {
      return;
    }
    final navigator = Navigator.of(context);
    final reviewed = await DecisionReviewSheet.show(
      context,
      decisionNote: note,
      // 复盘收尾要跳到关联原则：这里固定走 Navigator，详情页可能被挂在
      // 没有 GoRouter 的宿主里（测试 / 二次开发嵌入），不能依赖路由表。
      onOpenPrinciple: (principleId) => unawaited(
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => NoteDetailScreen(noteId: principleId),
          ),
        ),
      ),
    );
    if (!mounted || reviewed != true) {
      return;
    }
    await _loadNote();
  }

  // 显示更多选项菜单（统一使用 NoteMoreOptionsMenu）；
  // 顶栏三点按钮与 AI 摘要开关都从这里走。
  void _showMoreOptions(BuildContext btnContext) {
    if (_note == null) {
      return;
    }

    NoteMoreOptionsMenu.show(
      context: btnContext,
      note: _note!,
      onNoteUpdated: _loadNote,
      onAiSummary: _toggleAiSummary,
    );
  }

  /// AI 摘要开关：已展示完整摘要时收起，否则（重新）生成。
  void _toggleAiSummary() {
    if (_showSummary && _aiSummary != null) {
      setState(() => _showSummary = false);
    } else {
      _generateAISummary();
    }
  }

  // 🎯 切换笔记中指定索引的待办事项
  void _toggleTodoInNote(int todoIndex) {
    if (_note == null) {
      return;
    }

    final previousNote = _note!;
    final todos = TodoParser.parseTodos(previousNote.content);
    if (todoIndex < 0 || todoIndex >= todos.length) {
      if (kDebugMode) {
        debugPrint('NoteDetailScreen: 待办事项索引越界 $todoIndex/${todos.length}');
      }
      return;
    }

    final todo = todos[todoIndex];
    final newContent =
        TodoParser.toggleTodoAtLine(previousNote.content, todo.lineNumber);
    if (kDebugMode) {
      debugPrint(
        'NoteDetailScreen: 切换待办事项 #$todoIndex 行${todo.lineNumber}: "${todo.text}"',
      );
    }

    setState(() {
      _setNote(
        previousNote.copyWith(
          content: newContent,
          updatedAt: DateTime.now(),
          tags: tag_utils.extractTagsFromContent(newContent),
          isSynced: false,
        ),
      );
    });

    final appProvider = Provider.of<AppProvider>(context, listen: false);
    appProvider.updateNote(previousNote, newContent).then((success) {
      if (kDebugMode) {
        debugPrint('NoteDetailScreen: 待办事项状态已更新 success=$success');
      }
      if (!mounted) {
        return;
      }
      if (success) {
        _loadNote(); // 刷新笔记数据
      } else {
        setState(() => _setNote(previousNote));
        SnackBarUtils.showError(
          context,
          AppLocalizationsSimple.of(context)?.updateFailed ?? '更新失败',
        );
      }
    }).catchError((error) {
      if (kDebugMode) {
        debugPrint('NoteDetailScreen: 更新待办事项失败: $error');
      }
      if (!mounted) {
        return;
      }
      setState(() => _setNote(previousNote));
      SnackBarUtils.showError(
        context,
        AppLocalizationsSimple.of(context)?.updateFailed ?? '更新失败',
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_note == null) {
      final l10n = AppLocalizationsSimple.of(context);
      return GlassScaffold(
        appBar: GlassScaffold.buildGlassAppBar(
          context,
          title: l10n?.noteDetail ?? '笔记详情',
        ),
        body: Center(
          child: _loadingNote
              ? const CircularProgressIndicator()
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _noteLoadFailed
                          ? l10n?.loadFailed ?? '加载失败'
                          : l10n?.noteUnavailable ?? '笔记不存在或已删除',
                    ),
                    if (_noteLoadFailed)
                      TextButton(
                        onPressed: () {
                          setState(() => _loadingNote = true);
                          unawaited(_loadNote());
                        },
                        child: Text(l10n?.retry ?? '重试'),
                      ),
                  ],
                ),
        ),
      );
    }

    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    // 整页铺在同一张素纸上：底色由 GlassScaffold 的纸纹底纹负责，正文直接
    // 落在纸面上，不再有「灰底 + 白色圆角卡」的容器层级。
    final textColor =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final secondaryTextColor = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    // 底部时间条与首页卡片同一档灰，避免同一段时间在列表和详情里两种深浅。
    final timestampColor =
        isDarkMode ? AppTheme.darkTimestampColor : AppTheme.timestampColor;
    final dividerColor =
        isDarkMode ? AppTheme.darkDividerColor : AppTheme.dividerColor;
    final iconColor =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final aiSummaryLabel =
        AppLocalizationsSimple.of(context)?.aiSummary ?? 'AI Summary';
    final hasMedia =
        _renderImagePaths.isNotEmpty || _renderVideoPaths.isNotEmpty;
    final isPrinciple = PrincipleDecisionHelper.isPrincipleNote(_note!);
    // 原则与决策互斥：#原则/决策… 也是原则笔记，不能再挂决策横幅。
    final isDecision =
        !isPrinciple && PrincipleDecisionHelper.isDecisionNote(_note!);

    return GlassScaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 顶栏与全屏编辑器同构（返回 / 标题 / 更多），不走 AppBar：
          // 状态栏高度要像全屏编辑器那样手动让开
          SizedBox(height: MediaQuery.of(context).padding.top),
          _buildDetailHeader(
            textColor: textColor,
            secondaryTextColor: secondaryTextColor,
            timestampColor: timestampColor,
            accentColor: iconColor,
          ),

          // 中间：笔记内容（单击进编辑态，长按复制全文）
          Expanded(
            child: Padding(
              // 顶边距 8 与编辑页正文输入框的 top:8 对齐：两边切换时正文起点不跳；
              // 底边距同样取 8，对齐输入框的 bottom:8
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Stack(
                children: [
                  // 背景手势层：短笔记正文下方的空白也属于「点一下进编辑」。
                  // 滚动区只占内容高度（SingleChildScrollView 本身就会收缩），
                  // 正文下方的空白才落得到这一层；横幅与正文各自带手势，
                  // 永远不会串到这里。
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _enterEditor,
                      onLongPress: _copyNoteContent,
                    ),
                  ),
                  SizedBox(
                    width: double.infinity,
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 原则 / 决策横幅挂在滚动区最上面、且在正文手势之外：
                          // 横幅里的状态切换、反向引用、立即复盘都不会穿透成
                          // 详情页的「进入编辑态」。
                          if (isPrinciple) ...[
                            PrincipleDetailBanner(
                              note: _note!,
                              allNotes: _allNotesSnapshot,
                              onStatusChanged: (_) => unawaited(_loadNote()),
                              onOpenHistory: () => unawaited(_openHistory()),
                              onOpenNote: _openReferencedNote,
                            ),
                            const SizedBox(height: 12),
                          ] else if (isDecision) ...[
                            DecisionDetailBanner(
                              note: _note!,
                              onStartReview: () =>
                                  unawaited(_startDecisionReview()),
                            ),
                            const SizedBox(height: 12),
                          ],
                          GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            // 单击正文＝编辑。原来要双击，等于把「能改」藏起来了：
                            // 点一下没反应，绝大多数人就不会再点第二下。
                            // 长按仍是复制全文（与首页卡片同一套手势）
                            onTap: _enterEditor,
                            onLongPress: _copyNoteContent,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                // AI 摘要卡片：纯中性纸卡 + 发丝描边，不引入玻璃层
                                _buildSummarySection(
                                  label: aiSummaryLabel,
                                  iconColor: iconColor,
                                  textColor: textColor,
                                  secondaryTextColor: secondaryTextColor,
                                ),

                                // 正文阅读卡：与首页同一档 AppRadius.xl 纸面，
                                // 内部留白舒展，正文、媒体与末尾标签同落一张卡
                                PaperSurfaceCard(
                                  padding: const EdgeInsets.all(AppSpacing.xl),
                                  child: Builder(
                                    builder: (context) {
                                      // 末尾纯标签行抽成胶囊行，正文只留要读的内容
                                      final split =
                                          tag_utils.extractTrailingTags(
                                        _note!.content,
                                      );
                                      final bodyContent = split.bodyContent;
                                      final trailingTags = split.trailingTags;
                                      final hasBody =
                                          bodyContent.trim().isNotEmpty;
                                      return Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          // 这里刻意不用 SelectableText /
                                          // SelectionArea：两者都会把单击吞进选区逻辑，
                                          // 正文就再也点不进编辑态了（实测 SelectionArea
                                          // 同样吃单击）。想复制片段就点进编辑态复制
                                          NotePreviewText(
                                            content: bodyContent,
                                            trimTrailingWhitespace: hasMedia,
                                            style: AppTextStyles.bodyLarge(
                                              context,
                                              height: 1.66,
                                              color: textColor,
                                            ),
                                            // 空行按完整行高走：编辑页是普通 TextField，
                                            // 空行占满一行，这里压成 8px 会显得比编辑态紧
                                            compactBlankLines: false,
                                            // 详情页要看全文：卡片预览的 2400 字上限会把
                                            // 长笔记从中间截断，而编辑页是完整内容
                                            parseLimit: bodyContent.length,
                                            accentColor: isDarkMode
                                                ? AppTheme.primaryLightColor
                                                : AppTheme.primaryColor,
                                            onCheckboxTap: _toggleTodoInNote,
                                            onTagTap: _openTagNotes,
                                            onLinkTap: _handleLinkTap,
                                          ),
                                          if (hasMedia)
                                            const SizedBox(height: 10),
                                          // 视频与图片互斥：有视频就只显示视频卡片，
                                          // 点开走全屏播放器
                                          if (_renderVideoPaths.isNotEmpty)
                                            NoteVideoCard(
                                              videoPath:
                                                  _renderVideoPaths.first,
                                              borderRadius: AppRadius.md,
                                            )
                                          // 图片统一走九宫格，长按弹保存菜单
                                          else if (_renderImagePaths.isNotEmpty)
                                            NoteImageGrid(
                                              imagePaths: _renderImagePaths,
                                              borderRadius: AppRadius.md,
                                              onLongPress:
                                                  _showGridImageSaveDialog,
                                            ),
                                          if (trailingTags.isNotEmpty)
                                            Padding(
                                              // 纯标签笔记既无正文也无媒体：
                                              // 胶囊从顶端开始
                                              padding: EdgeInsets.only(
                                                top: hasBody || hasMedia
                                                    ? AppSpacing.md
                                                    : 0,
                                              ),
                                              child: NoteTagWrap(
                                                tags: trailingTags,
                                                onTagTap: _openTagNotes,
                                              ),
                                            ),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // 底部信息区：时间 | 字数，位置对齐编辑页底部工具栏
          _buildBottomInfo(
            timestampColor: timestampColor,
            iconColor: iconColor,
            dividerColor: dividerColor,
          ),
        ],
      ),
    );
  }

  /// AI 摘要区：显隐与「生成中 → 摘要正文」的切换都做过渡。
  ///
  /// 摘要短则两三行、长则十几行，直接显隐会让下面的正文整块上下跳；这里把
  /// 空间交给 `AnimatedSize`（顶对齐，卡片从标题处往下展开），内容再淡入微缩
  /// 0.97 → 1.0，视觉上像纸卡被轻轻抽出来。
  Widget _buildSummarySection({
    required String label,
    required Color iconColor,
    required Color textColor,
    required Color secondaryTextColor,
  }) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reduceMotion ? Duration.zero : AppTheme.motionNormal;
    final contentKey = _isGeneratingSummary
        ? const ValueKey<String>('noteDetailSummaryGenerating')
        : const ValueKey<String>('noteDetailSummaryText');

    final content = _isGeneratingSummary
        ? Center(
            child: Column(
              children: [
                SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(iconColor),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '正在生成摘要...',
                  style: TextStyle(
                    fontSize: 13,
                    color: secondaryTextColor,
                    letterSpacing: 0,
                  ),
                ),
              ],
            ),
          )
        : _aiSummary != null
            ? Text(
                _aiSummary!,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.6,
                  letterSpacing: 0,
                  color: textColor,
                ),
              )
            : const SizedBox.shrink();

    final card = Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: PaperSurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.summarize_outlined, size: 18, color: iconColor),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0,
                    color: textColor,
                  ),
                ),
                const Spacer(),
                IconButton(
                  icon: Icon(
                    Icons.close,
                    size: 18,
                    color: secondaryTextColor,
                  ),
                  onPressed: () => setState(() => _showSummary = false),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
            ),
            const SizedBox(height: 12),
            AnimatedSwitcher(
              duration: duration,
              switchInCurve: AppTheme.motionCurve,
              switchOutCurve: AppTheme.motionCurve,
              child: KeyedSubtree(key: contentKey, child: content),
            ),
          ],
        ),
      ),
    );

    return ClipRect(
      child: AnimatedSize(
        duration: duration,
        curve: AppTheme.motionCurve,
        alignment: Alignment.topCenter,
        child: AnimatedSwitcher(
          duration: duration,
          switchInCurve: AppTheme.motionCurve,
          switchOutCurve: AppTheme.motionCurve,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.97, end: 1).animate(animation),
              child: child,
            ),
          ),
          child: _showSummary
              ? KeyedSubtree(
                  key: const ValueKey<String>('noteDetailSummaryCard'),
                  child: card,
                )
              : const SizedBox(
                  key: ValueKey<String>('noteDetailSummaryCollapsed'),
                  width: double.infinity,
                ),
        ),
      ),
    );
  }

  /// 顶栏：透明融进素纸画布。左「返回」、右「更多」，中间标题下方用
  /// tabular 数位展示创建 / 更新时间，与首页时间戳同一档口径。
  Widget _buildDetailHeader({
    required Color textColor,
    required Color secondaryTextColor,
    required Color timestampColor,
    required Color accentColor,
  }) {
    final l10n = AppLocalizationsSimple.of(context);
    final note = _note!;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final created = DateFormat('MM-dd HH:mm').format(note.createdAt);
    final updated = DateFormat('MM-dd HH:mm').format(note.updatedAt);
    final timeLabel = isZh
        ? '创建 $created · 更新 $updated'
        : 'Created $created · Updated $updated';
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          SizedBox(
            width: 48,
            height: 48,
            child: IconButton(
              onPressed: () => Navigator.of(context).maybePop(),
              tooltip: l10n?.back ?? '返回',
              icon: Icon(
                Icons.arrow_back_ios_new_rounded,
                size: 18,
                color: accentColor,
              ),
              padding: EdgeInsets.zero,
            ),
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  l10n?.noteDetail ?? '笔记详情',
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                    color: textColor,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  timeLabel,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.tabular(
                    TextStyle(
                      fontSize: 11,
                      height: 1.3,
                      color: timestampColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 48,
            height: 48,
            child: Builder(
              builder: (btnContext) => IconButton(
                onPressed: () => _showMoreOptions(btnContext),
                tooltip: AppLocalizationsSimple.of(context)?.more ?? '更多',
                icon: Icon(
                  Icons.more_vert,
                  size: 22,
                  color: secondaryTextColor,
                ),
                padding: EdgeInsets.zero,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 底部元信息卡：创建时间与字数沿用首页口径，下方给出「编辑历史 / 引用」
  /// 两个轻量入口。整块走纯中性纸卡（AppRadius.lg），滚动正文里不出现玻璃。
  Widget _buildBottomInfo({
    required Color timestampColor,
    required Color iconColor,
    required Color dividerColor,
  }) {
    final note = _note!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final infoStyle = AppTextStyles.tabular(
      TextStyle(fontSize: 12, height: 1.4, color: timestampColor),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: PaperSurfaceCard(
            borderRadius: AppRadius.lg,
            padding: EdgeInsets.zero,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: Row(
                    children: [
                      Expanded(
                        // 详情页展示创建时间：最后编辑时间会随待办等操作不断变化，
                        // 不便于定位这条笔记是什么时候记下的。显示口径与首页卡片一致。
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: formatNoteTimestamp(note.createdAt),
                                style: infoStyle,
                              ),
                              TextSpan(
                                text: ' | ',
                                style: infoStyle.copyWith(
                                  color: dividerColor,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              TextSpan(
                                text: '$_wordCount 字',
                                style: infoStyle,
                              ),
                              if (_renderImagePaths.isNotEmpty)
                                TextSpan(
                                  text: ' · ${_renderImagePaths.length} 张图',
                                  style: infoStyle,
                                ),
                              if (_renderVideoPaths.isNotEmpty)
                                TextSpan(
                                  text: ' · 1 段视频',
                                  style: infoStyle,
                                ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (note.reminderTime != null) ...[
                        const SizedBox(width: 12),
                        Icon(Icons.alarm, size: 14, color: iconColor),
                        const SizedBox(width: 4),
                        Text(
                          DateFormat('MM-dd HH:mm').format(note.reminderTime!),
                          style: AppTextStyles.tabular(
                            TextStyle(
                              fontSize: 12,
                              height: 1.4,
                              color: iconColor,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: SizedBox(
                    height: 0.75,
                    child: ColoredBox(color: AppTheme.hairlineColor(isDark)),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.xs),
                  child: Row(
                    children: [
                      Expanded(
                        child: _buildMetaAction(
                          icon: Icons.history_rounded,
                          label: isZh ? '编辑历史' : 'History',
                          color: iconColor,
                          onPressed: _openHistory,
                        ),
                      ),
                      Expanded(
                        child: _buildMetaAction(
                          icon: Icons.account_tree_outlined,
                          label: isZh ? '引用' : 'References',
                          color: iconColor,
                          onPressed: _openReferences,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        // 手势条高度自己让开：外层是自绘 Column，没有 Scaffold/SafeArea 帮垫
        SizedBox(height: MediaQuery.of(context).padding.bottom),
      ],
    );
  }

  /// 元信息卡里的轻量入口：中性纸面 + AppRadius.md 圆角，不抢正文视觉。
  Widget _buildMetaAction({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onPressed,
  }) {
    return TextButton.icon(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: color,
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.sm,
        ),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        textStyle: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
        ),
      ),
      icon: Icon(icon, size: 16),
      label: Text(label),
    );
  }

  /// 生成 AI 摘要
  Future<void> _generateAISummary() async {
    if (_note == null || _isGeneratingSummary) {
      return;
    }

    setState(() {
      _isGeneratingSummary = true;
      _showSummary = true;
    });

    try {
      final appProvider = Provider.of<AppProvider>(context, listen: false);

      // 获取 AI 配置
      final apiKey = appProvider.appConfig.aiApiKey;
      final apiUrl = appProvider.appConfig.aiApiUrl;
      final model = appProvider.appConfig.aiModel;

      // 检查配置
      if (apiKey == null ||
          apiKey.isEmpty ||
          apiUrl == null ||
          apiUrl.isEmpty) {
        SnackBarUtils.showError(
          context,
          AppLocalizationsSimple.of(context)?.aiApiConfigRequired ??
              'Please configure AI API in settings first',
        );
        setState(() {
          _isGeneratingSummary = false;
          _showSummary = false;
        });
        return;
      }

      // 生成摘要
      final (summary, error) = await _aiEnhancedService.generateSummary(
        content: _note!.content,
        apiKey: apiKey,
        apiUrl: apiUrl,
        model: model,
      );

      if (error != null) {
        SnackBarUtils.showError(context, error);
        setState(() {
          _isGeneratingSummary = false;
          _showSummary = false;
        });
        return;
      }

      setState(() {
        _aiSummary = summary;
        _isGeneratingSummary = false;
      });
    } on Object catch (e) {
      debugPrint('❌ 生成摘要失败: $e');
      setState(() {
        _isGeneratingSummary = false;
        _showSummary = false;
      });
      SnackBarUtils.showError(
        context,
        AppLocalizationsSimple.of(context)?.aiGenerateSummaryFailed ??
            'Failed to generate summary, please try again later',
      );
    }
  }
}
