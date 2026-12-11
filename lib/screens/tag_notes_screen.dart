import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/themes/app_typography.dart';
import 'package:inkpaper/utils/note_sorting_helper.dart';
import 'package:inkpaper/utils/responsive_utils.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/utils/tag_path_utils.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/note_actions_ui.dart';
import 'package:inkpaper/widgets/note_card.dart';
import 'package:inkpaper/widgets/note_editor.dart';
import 'package:inkpaper/widgets/note_editor_page.dart';
import 'package:provider/provider.dart';

/// 标签笔记详情页 - 显示某个标签下的所有笔记
/// 采用与主页相同的布局和交互
class TagNotesScreen extends StatefulWidget {
  const TagNotesScreen({
    required this.tagName,
    super.key,
  });

  final String tagName;

  @override
  State<TagNotesScreen> createState() => _TagNotesScreenState();
}

class _TagNotesScreenState extends State<TagNotesScreen> {
  // 全量查库，而不是过滤内存里的分页列表：
  // 首页只加载了前几页（getNotesPaged 每页 50 条），没滑到的笔记
  // 不在 appProvider.notes 里，过滤内存列表会漏掉它们。
  List<Note>? _allNotes;
  Timer? _reloadDebounce;
  bool _reloading = false;
  bool _dirty = false;
  AppProvider? _listenedProvider;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final provider = context.read<AppProvider>();
    if (!identical(provider, _listenedProvider)) {
      _listenedProvider?.removeListener(_onProviderChanged);
      _listenedProvider = provider..addListener(_onProviderChanged);
    }
  }

  @override
  void dispose() {
    _reloadDebounce?.cancel();
    _listenedProvider?.removeListener(_onProviderChanged);
    super.dispose();
  }

  void _onProviderChanged() {
    // 防抖合并通知风暴（同步/分页加载时会连发通知），
    // 全量查库本身很快（<10ms），卡顿来自整页重建。
    _reloadDebounce ??= Timer(const Duration(milliseconds: 250), () {
      _reloadDebounce = null;
      _reload();
    });
  }

  Future<void> _reload() async {
    if (_reloading) {
      _dirty = true;
      return;
    }
    _reloading = true;
    try {
      final all = await context.read<AppProvider>().getAllVisibleNotes();
      if (!mounted) {
        return;
      }
      setState(() => _allNotes = all);
    } finally {
      _reloading = false;
      if (_dirty && mounted) {
        _dirty = false;
        unawaited(_reload());
      }
    }
  }

  void _switchTag(String tagName) {
    final nextTag = normalizeIncomingTagPath(tagName);
    final currentTag = _normalizedTagName;
    if (nextTag == null || nextTag == currentTag) {
      return;
    }
    context.pushNamed(
      'tag-notes',
      queryParameters: {'tag': nextTag},
    );
  }

  void _handleBack() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/tags');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context);
    // 🛡️ 防御性检查：标签名不能为空
    final tagName = _normalizedTagName;
    if (tagName.isEmpty) {
      return GlassScaffold(
        appBar: GlassScaffold.buildGlassAppBar(
          context,
          title: l10n?.routeErrorTitle ?? '错误',
        ),
        body: Center(
          child: Text(l10n?.invalidTagName ?? '标签名称无效'),
        ),
      );
    }

    final appProvider = context.watch<AppProvider>();
    final allVisibleNotes = _allNotes;
    if (allVisibleNotes == null) {
      // 首次全量查询（SQLite <10ms），转圈代替闪空态
      return GlassScaffold(
        appBar: _buildAppBar(context, title: '#$tagName'),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final currentNotes = _notesForCurrentTag(appProvider, allVisibleNotes);
    final childCount = currentNotes
        .where(
          (note) => note.tags.any(
            (tag) {
              final normalizedTag = normalizeIncomingTagPath(tag);
              return normalizedTag != null &&
                  normalizedTag.startsWith('$tagName/');
            },
          ),
        )
        .length;
    final notesCount = currentNotes.length;
    final notesLabel = l10n?.notes ?? '条笔记';

    return GlassScaffold(
      appBar: _buildAppBar(
        context,
        title: '#$tagName',
        subtitle: childCount > 0
            ? '$notesCount $notesLabel · 含子标签'
            : '$notesCount $notesLabel',
      ),
      body: currentNotes.isEmpty
          ? _buildEmptyState(context)
          : ResponsiveLayout(
              mobile: _buildNotesList(
                context,
                currentNotes,
              ),
              tablet: _buildNotesGrid(
                context,
                currentNotes,
                crossAxisCount: 2,
              ),
              desktop: _buildNotesGrid(
                context,
                currentNotes,
                crossAxisCount: 3,
              ),
            ),
      // 🎯 右下角胶囊操作钮（青瓷玻璃），默认带当前标签
      floatingActionButton: GlassPill(
        floating: true,
        icon: Icons.add_rounded,
        label: l10n?.createNote ?? '创建笔记',
        onTap: _showAddNoteSheet,
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(
    BuildContext context, {
    required String title,
    String? subtitle,
  }) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final ink =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final secondary = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    final titleStyle = AppTypography.getTitleStyle(
      context,
      fontSize: 18,
      fontWeight: FontWeight.w600,
      color: ink,
    );

    return GlassScaffold.buildGlassAppBar(
      context,
      leading: IconButton(
        icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        onPressed: _handleBack,
      ),
      titleWidget: subtitle == null
          ? Text(
              title,
              style: titleStyle,
              overflow: TextOverflow.ellipsis,
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: titleStyle,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  subtitle,
                  style: AppTypography.getCaptionStyle(
                    context,
                    color: secondary,
                  ).copyWith(fontSize: 12),
                ),
              ],
            ),
    );
  }

  String get _normalizedTagName =>
      normalizeIncomingTagPath(widget.tagName) ?? '';

  List<Note> _notesForCurrentTag(
    AppProvider appProvider,
    List<Note> allVisibleNotes,
  ) =>
      allVisibleNotes.where((note) {
        return note.tags.any(
          (tag) => tagPathMatches(tag, _normalizedTagName),
        );
      }).toList()
        ..sort(noteComparator(appProvider.sortOrder));

  /// 底部唤起编辑器：与首页同一条路径——模糊遮罩 + 透明圆角玻璃表单。
  Future<void> _showAddNoteSheet() {
    final tagName = _normalizedTagName;
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'tag-note-composer',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (dialogContext, _, __) {
        final isDark = Theme.of(dialogContext).brightness == Brightness.dark;
        return Stack(
          children: [
            Positioned.fill(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: ColoredBox(
                  color: isDark
                      ? Colors.black.withValues(alpha: 0.28)
                      : Colors.white.withValues(alpha: 0.18),
                ),
              ),
            ),
            NoteEditor(
              initialContent: '#$tagName ', // 🎯 预填充当前标签
              onSave: (content) async {
                if (content.trim().isEmpty) {
                  return;
                }
                try {
                  final appProvider =
                      Provider.of<AppProvider>(context, listen: false);
                  await appProvider.createNote(content);

                  if (!mounted || !context.mounted) {
                    return;
                  }
                  SnackBarUtils.showSuccess(
                    context,
                    AppLocalizationsSimple.of(context)?.noteCreatedSuccess ??
                        '笔记已创建',
                  );
                } on Object catch (e) {
                  if (!mounted || !context.mounted) {
                    return;
                  }
                  SnackBarUtils.showError(
                    context,
                    '${AppLocalizationsSimple.of(context)?.createFailed ?? '创建失败'}: $e',
                  );
                }
              },
            ),
          ],
        );
      },
      transitionBuilder: (context, animation, _, child) => FadeTransition(
        opacity: animation,
        child: child,
      ),
    );
  }

  // 🎯 编辑已有笔记：走全屏编辑器，卡片只留给新建
  void _showEditNoteForm(Note note) {
    NoteEditorPage.open(
      context,
      noteId: note.id,
      initialContent: note.content,
      onSave: (content) async {
        if (content.trim().isEmpty) {
          return;
        }
        try {
          final appProvider = Provider.of<AppProvider>(context, listen: false);
          await appProvider.updateNote(note, content);
        } on Object catch (e) {
          if (mounted && context.mounted) {
            SnackBarUtils.showError(
              context,
              '更新失败: $e',
            );
          }
        }
      },
    );
  }

  // 空状态（轻引导：墨色文字 + 暖纸说明卡 + 青瓷胶囊）
  Widget _buildEmptyState(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final ink =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final secondary = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    final tagName = _normalizedTagName;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const GlassIconBadge(
              icon: Icons.edit_note_rounded,
              size: 64,
              iconSize: 30,
            ),
            SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 24)),
            Text(
              '还没有带 #$tagName 的笔记',
              style: AppTypography.getBodyStyle(
                context,
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: ink,
              ),
              textAlign: TextAlign.center,
            ),
            SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 12)),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: PaperSurfaceCard(
                padding: const EdgeInsets.all(14),
                child: Text(
                  '创建一条笔记会自动带上 #$tagName',
                  textAlign: TextAlign.center,
                  style: AppTypography.getCaptionStyle(
                    context,
                    color: secondary,
                  ).copyWith(fontSize: 13.5, height: 1.5),
                ),
              ),
            ),
            SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 24)),
            // CTA按钮
            GlassPrimaryButton(
              label: '创建带 #$tagName 的笔记',
              icon: Icons.add_rounded,
              minimumSize: const Size(0, 42),
              onPressed: _showAddNoteSheet,
            ),
          ],
        ),
      ),
    );
  }

  // 移动端列表布局（与主页完全一致）
  Widget _buildNotesList(
    BuildContext context,
    List<Note> notes,
  ) =>
      SlidableAutoCloseBehavior(
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.zero, // 🎯 与主页一致：零padding
          itemCount: notes.length,
          itemBuilder: (context, index) {
            final note = notes[index];
            return RepaintBoundary(
              key: ValueKey(note.id), // 🚀 性能优化：避免不必要的重建
              child: NoteCard(
                key: ValueKey('card_${note.id}'), // 🚀 与主页一致
                note: note,
                onTagTap: _switchTag,
                onEdit: () {
                  // 🎯 与主页完全一致：弹出底部编辑器
                  _showEditNoteForm(note);
                },
                onDelete: () {
                  // 与首页、回顾页同一条删除路径：二次确认 + 原生提示条。
                  // 这一页的列表由 provider 通知触发全量重查（防抖 250ms），
                  // 行退出动效会跟重查抢，所以这里不播。
                  NoteActionsUi.deleteNote(
                    context: context,
                    note: note,
                    onDeleted: () {},
                  );
                },
                onPin: () async {
                  final appProvider =
                      Provider.of<AppProvider>(context, listen: false);
                  await appProvider.togglePinStatus(note);
                  // Consumer 会自动监听 Provider 变化并更新UI
                },
              ),
            );
          },
        ),
      );

  // 平板/桌面端列表布局（与主页完全一致）
  Widget _buildNotesGrid(
    BuildContext context,
    List<Note> notes, {
    required int crossAxisCount,
  }) =>
      SlidableAutoCloseBehavior(
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: ResponsiveUtils.responsivePadding(
            context,
            all: 16,
          ),
          itemCount: notes.length,
          itemBuilder: (context, index) {
            final note = notes[index];
            return Padding(
              // 与 NoteCard 自带 margin 叠加后，桌面端总间距 16dp（原 28dp）
              padding: EdgeInsets.only(
                bottom: ResponsiveUtils.responsiveSpacing(context, 8),
              ),
              child: RepaintBoundary(
                key: ValueKey(note.id), // 🚀 性能优化：避免不必要的重建
                child: NoteCard(
                  key: ValueKey('card_${note.id}'), // 🚀 与主页一致
                  note: note,
                  onTagTap: _switchTag,
                  onEdit: () {
                    // 🎯 与主页完全一致：弹出底部编辑器
                    _showEditNoteForm(note);
                  },
                  onDelete: () {
                    NoteActionsUi.deleteNote(
                      context: context,
                      note: note,
                      onDeleted: () {},
                    );
                  },
                  onPin: () async {
                    final appProvider =
                        Provider.of<AppProvider>(context, listen: false);
                    await appProvider.togglePinStatus(note);
                    // Consumer 会自动监听 Provider 变化并更新UI
                  },
                ),
              ),
            );
          },
        ),
      );
}
