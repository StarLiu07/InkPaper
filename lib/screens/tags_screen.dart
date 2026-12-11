import 'dart:async';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/themes/app_typography.dart';
import 'package:inkpaper/utils/logger.dart';
import 'package:inkpaper/utils/responsive_utils.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/utils/tag_path_utils.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/sidebar.dart';
import 'package:inkpaper/widgets/tag_tree_item.dart';
import 'package:provider/provider.dart';

class TagsScreen extends StatefulWidget {
  const TagsScreen({super.key});

  @override
  State<TagsScreen> createState() => _TagsScreenState();
}

class _TagsScreenState extends State<TagsScreen>
    with SingleTickerProviderStateMixin {
  final TextEditingController _searchController =
      TextEditingController(); // 搜索控制器
  String _searchQuery = ''; // 搜索关键词
  late AnimationController _animationController;
  bool _expandAll = false; // 🌳 是否展开所有子分类
  bool _isSearching = false; // 🔍 是否正在搜索
  bool _didRequestTagRefresh = false;

  // 全量查库：标签树/计数不能只看内存里的分页列表，
  // 没滑到的笔记不在 appProvider.notes 里。
  List<Note>? _allNotes;
  Timer? _reloadDebounce;
  bool _reloading = false;
  bool _dirty = false;
  AppProvider? _listenedProvider;

  // 同一份笔记数据 + 搜索词只归一化、建树一次；纯翻页/加载通知不重算。
  List<Note>? _snapshotNotes;
  String _snapshotQuery = '';
  _TagTreeSnapshot? _treeSnapshot;

  // 根行由 ListView 惰性挂载，展开状态必须留在页面上，滚出视口再回来才不会丢。
  final Map<String, bool> _rootExpansion = <String, bool>{};

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );
    // 🚀 初始化（静默）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_reloadAllNotes());

      // 只在首次进入时触发一次标签刷新，避免每次切换到标签页都做全量扫描导致卡顿。
      // 刷新后的可见性由 provider 通知 -> 防抖重查兜底，这里不再额外 setState。
      if (!_didRequestTagRefresh) {
        _didRequestTagRefresh = true;
        final appProvider = Provider.of<AppProvider>(context, listen: false);
        unawaited(appProvider.refreshAllNoteTagsWithDatabase());
      }
    });
  }

  @override
  void dispose() {
    _reloadDebounce?.cancel();
    _listenedProvider?.removeListener(_onProviderChanged);
    _animationController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final provider = context.read<AppProvider>();
    if (!identical(provider, _listenedProvider)) {
      _listenedProvider?.removeListener(_onProviderChanged);
      _listenedProvider = provider..addListener(_onProviderChanged);
    }
    // 不要在这里跟随 AppProvider 全量变化去 setState；会导致路由切换/同步时频繁重建，体感卡顿
  }

  void _onProviderChanged() {
    // 防抖合并通知风暴（同步/分页加载时会连发通知），
    // 全量查库本身很快（<10ms），卡顿来自整棵标签树重建。
    _reloadDebounce ??= Timer(const Duration(milliseconds: 250), () {
      _reloadDebounce = null;
      _reloadAllNotes();
    });
  }

  Future<void> _reloadAllNotes() async {
    if (_reloading) {
      _dirty = true;
      return;
    }
    _reloading = true;
    try {
      final all = await context.read<AppProvider>().getAllVisibleNotes();
      if (!mounted || _sameTagData(_allNotes, all)) {
        return;
      }
      setState(() => _allNotes = all);
    } finally {
      _reloading = false;
      if (_dirty && mounted) {
        _dirty = false;
        unawaited(_reloadAllNotes());
      }
    }
  }

  /// 标签页只消费 id + tags；翻页/加载指示触发的重查若标签没变，不重建整树。
  bool _sameTagData(List<Note>? current, List<Note> next) {
    if (current == null || current.length != next.length) {
      return false;
    }
    for (var i = 0; i < next.length; i++) {
      final before = current[i];
      final after = next[i];
      if (before.id != after.id || before.tags.length != after.tags.length) {
        return false;
      }
      for (var j = 0; j < after.tags.length; j++) {
        if (before.tags[j] != after.tags[j]) {
          return false;
        }
      }
    }
    return true;
  }

  // 导航到标签详情页（使用 pushNamed 避免URL特殊字符问题）
  void _navigateToTagNotes(String tag) {
    final tagPath = normalizeIncomingTagPath(tag);
    Log.ui.debug(
      'Navigate to tag notes',
      data: {'tag': tag, 'normalizedTag': tagPath, 'tagLength': tag.length},
    );

    // 🛡️ 确保标签不为空
    if (tagPath == null) {
      Log.ui.warning('Ignored empty tag navigation');
      return;
    }

    // 🎯 使用 pushNamed + queryParameters，GoRouter 会自动处理参数编码
    try {
      context.pushNamed(
        'tag-notes',
        queryParameters: {'tag': tagPath}, // GoRouter 会自动编码
      );
    } on Object catch (e, stackTrace) {
      Log.ui.error(
        'Failed to navigate to tag notes',
        error: e,
        stackTrace: stackTrace,
        data: {'tag': tag, 'normalizedTag': tagPath},
      );
      // 显示错误提示
      if (mounted) {
        SnackBarUtils.showError(context, '无法打开标签页面: $e');
      }
    }
  }

  void _clearSearch() {
    setState(() {
      _searchQuery = '';
      _searchController.clear();
    });
  }

  void _exitSearch() {
    setState(() {
      _isSearching = false;
      _searchQuery = '';
      _searchController.clear();
    });
  }

  void _toggleSearch() {
    if (_isSearching) {
      _exitSearch();
      return;
    }
    setState(() => _isSearching = true);
  }

  @override
  Widget build(BuildContext context) {
    // 🚀 构建UI（静默）
    final appProvider = context.read<AppProvider>();
    // 全量查完用库里的；首帧还没查完先用内存分页列表，避免闪空
    final tree = _resolveTagTree(_allNotes ?? appProvider.notes);

    return GlassPaperBackdrop(
      child: SizedBox.expand(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          drawer: const Sidebar(),
          // 🎯 大厂标准：侧滑区域设为屏幕20%（参考微信/支付宝）
          drawerEdgeDragWidth: MediaQuery.of(context).size.width * 0.2,
          appBar: _buildGlassAppBar(context),
          // 只构建当前宽度分支；三份 body 同时建会把整棵标签树建三遍。
          body: LayoutBuilder(
            builder: (context, constraints) {
              final maxContentWidth =
                  ResponsiveUtils.getMaxContentWidth(context);
              if (constraints.maxWidth < ResponsiveUtils.mobileBreakpoint) {
                return _buildBody(context, tree);
              }
              if (constraints.maxWidth < ResponsiveUtils.tabletBreakpoint) {
                return _buildBody(
                  context,
                  tree,
                  maxContentWidth: maxContentWidth,
                );
              }
              return _buildBody(
                context,
                tree,
                maxContentWidth: maxContentWidth,
                closeSearchOnBlankTap: true,
              );
            },
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _buildGlassAppBar(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final accent = AppTheme.buttonBackgroundColor(isDark: isDarkMode);
    final ink =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final tertiary = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;
    final l10n = AppLocalizationsSimple.of(context);

    return GlassScaffold.buildGlassAppBar(
      context,
      title: l10n?.allTags ?? '全部标签',
      showMenuButton: true,
      actions: [
        // 🌳 展开/收起所有子分类
        PopupMenuButton<String>(
          icon: Icon(
            _expandAll ? Icons.unfold_less_rounded : Icons.unfold_more_rounded,
            size: 20,
            color: _expandAll ? accent : accent.withValues(alpha: 0.72),
          ),
          tooltip: l10n?.expandOptions ?? '展开选项',
          onSelected: (value) {
            final expandAll = value == 'expand';
            if (expandAll == _expandAll) {
              return;
            }
            setState(() {
              _expandAll = expandAll;
              _rootExpansion.clear();
            });
          },
          itemBuilder: (context) => [
            PopupMenuItem<String>(
              value: 'expand',
              child: _buildExpandMenuItem(
                icon: Icons.unfold_more_rounded,
                label: l10n?.expandAll ?? '展开所有',
                active: _expandAll,
                ink: ink,
                tertiary: tertiary,
                accent: accent,
              ),
            ),
            PopupMenuItem<String>(
              value: 'collapse',
              child: _buildExpandMenuItem(
                icon: Icons.unfold_less_rounded,
                label: l10n?.collapseAll ?? '收起所有',
                active: !_expandAll,
                ink: ink,
                tertiary: tertiary,
                accent: accent,
              ),
            ),
          ],
        ),
        // 🔍 搜索按钮
        IconButton(
          icon: Icon(
            _isSearching ? Icons.close_rounded : Icons.search_rounded,
            size: 20,
          ),
          tooltip: l10n?.searchTags ?? '搜索标签',
          onPressed: _toggleSearch,
        ),
        const SizedBox(width: 4),
      ],
    );
  }

  Widget _buildExpandMenuItem({
    required IconData icon,
    required String label,
    required bool active,
    required Color ink,
    required Color tertiary,
    required Color accent,
  }) {
    return Row(
      children: [
        Icon(
          icon,
          size: 20,
          color: active ? accent : tertiary,
        ),
        const SizedBox(width: 12),
        Text(
          label,
          style: TextStyle(
            color: active ? accent : ink,
            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
        if (active) ...[
          const Spacer(),
          Icon(
            Icons.check,
            size: 18,
            color: accent,
          ),
        ],
      ],
    );
  }

  Widget _buildBody(
    BuildContext context,
    _TagTreeSnapshot tree, {
    double? maxContentWidth,
    bool closeSearchOnBlankTap = false,
  }) {
    final content = _buildTagsContent(context, tree);
    return Column(
      children: [
        // 🔍 搜索框：落在暖纸卡上，不再用整条实色页头
        if (_isSearching) _buildSearchBar(context),
        // 标签内容（点击空白处仅收起键盘，不清空搜索）
        Expanded(
          child: GestureDetector(
            onTap: () {
              if (!_isSearching) {
                return;
              }
              if (closeSearchOnBlankTap) {
                _exitSearch();
                return;
              }
              FocusScope.of(context).unfocus();
            },
            behavior: HitTestBehavior.translucent,
            child: maxContentWidth == null
                ? content
                : Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxContentWidth),
                      child: content,
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildSearchBar(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final textColor =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final tertiary = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;
    final accent = AppTheme.buttonBackgroundColor(isDark: isDarkMode);
    final l10n = AppLocalizationsSimple.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
      child: Row(
        children: [
          Expanded(
            child: PaperSurfaceCard(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: TextField(
                controller: _searchController,
                autofocus: true,
                style: TextStyle(fontSize: 15, color: textColor),
                onChanged: (value) => setState(() => _searchQuery = value),
                decoration: InputDecoration(
                  hintText: l10n?.searchTags ?? '搜索标签',
                  hintStyle: TextStyle(fontSize: 15, color: tertiary),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 18,
                    color: tertiary,
                  ),
                  prefixIconConstraints: const BoxConstraints(minWidth: 28),
                  suffixIcon: _searchQuery.isEmpty
                      ? null
                      : GestureDetector(
                          onTap: _clearSearch,
                          child: Icon(
                            Icons.cancel,
                            size: 17,
                            color: tertiary,
                          ),
                        ),
                  suffixIconConstraints: const BoxConstraints(minWidth: 28),
                  filled: false,
                  fillColor: Colors.transparent,
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 6),
                ),
              ),
            ),
          ),
          TextButton(
            onPressed: _exitSearch,
            style: TextButton.styleFrom(
              foregroundColor: accent,
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              l10n?.cancel ?? '取消',
              style: const TextStyle(fontSize: 15),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTagsContent(BuildContext context, _TagTreeSnapshot tree) {
    if (tree.filteredTags.isEmpty) {
      return _buildEmptyState(context);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: PaperSurfaceCard(
        borderRadius: 18,
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: _buildTreeView(context, tree),
      ),
    );
  }

  /// 同一份笔记数据和搜索词只归一化、建树一次。
  _TagTreeSnapshot _resolveTagTree(List<Note> notes) {
    final query = _searchQuery.trim().toLowerCase();
    final cached = _treeSnapshot;
    if (cached != null &&
        identical(notes, _snapshotNotes) &&
        query == _snapshotQuery) {
      return cached;
    }

    final visibleTags = _visibleNormalizedTags(notes);
    final filteredTags = query.isEmpty
        ? visibleTags
        : visibleTags
            .where((tag) => tag.toLowerCase().contains(query))
            .toList(growable: false);

    final List<TagNode> tagNodes;
    if (filteredTags.isEmpty) {
      tagNodes = const <TagNode>[];
    } else if (query.isEmpty) {
      tagNodes = TagNode.buildTreeFromNoteTags(
        notes.map((note) => note.tags),
      );
    } else {
      final filteredTagSet = filteredTags.toSet();
      tagNodes = TagNode.buildTreeFromNoteTags(
        notes.map(
          (note) => note.tags.where((tag) {
            final normalized = normalizeIncomingTagPath(tag);
            return normalized != null && filteredTagSet.contains(normalized);
          }),
        ),
      );
    }

    final snapshot = _TagTreeSnapshot(
      filteredTags: filteredTags,
      nodes: tagNodes,
    );
    _snapshotNotes = notes;
    _snapshotQuery = query;
    _treeSnapshot = snapshot;
    return snapshot;
  }

  List<String> _visibleNormalizedTags(List<Note> notes) {
    final tags = <String>{};
    for (final note in notes) {
      for (final tag in note.tags) {
        final normalized = normalizeIncomingTagPath(tag);
        if (normalized != null) {
          tags.add(normalized);
        }
      }
    }
    return tags.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  Widget _buildEmptyState(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final ink =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final secondary = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    final muted = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;
    final l10n = AppLocalizationsSimple.of(context);
    final isSearchEmpty = _searchQuery.isNotEmpty;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // 安静的纸墨表面 + 青瓷淡底圆徽章
            GlassIconBadge(
              icon: isSearchEmpty
                  ? Icons.search_off_rounded
                  : Icons.label_outline_rounded,
              color: muted,
              size: 64,
              iconSize: 28,
            ),
            SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 20)),
            Text(
              isSearchEmpty
                  ? (l10n?.noMatchingTags ?? '未找到匹配的标签')
                  : (l10n?.noTagsYet ?? '还没有任何标签'),
              style: AppTypography.getBodyStyle(
                context,
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: ink,
              ),
              textAlign: TextAlign.center,
            ),
            SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 8)),
            Text(
              isSearchEmpty
                  ? (l10n?.tryOtherKeywords ?? '尝试使用其他关键词搜索')
                  : (l10n?.tagsHelp ?? '标签可以帮助你更好地组织和查找笔记'),
              style: AppTypography.getCaptionStyle(
                context,
                color: secondary,
              ).copyWith(fontSize: 14, height: 1.5),
              textAlign: TextAlign.center,
            ),
            if (!isSearchEmpty) ...[
              SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 24)),
              _buildTagsGuideCard(context),
              SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 24)),
              GlassPrimaryButton(
                label: l10n?.startWriting ?? '开始写笔记',
                icon: Icons.edit_outlined,
                minimumSize: const Size(0, 42),
                onPressed: () => context.go('/'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTagsGuideCard(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final ink =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final l10n = AppLocalizationsSimple.of(context);

    return PaperSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const GlassIconBadge(
                icon: Icons.lightbulb_outline_rounded,
                size: 26,
              ),
              const SizedBox(width: 10),
              Text(
                l10n?.howToUseTags ?? '如何使用标签',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: ink,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _buildTipItem(
            Icons.tag_rounded,
            l10n?.createTagByTyping ?? '在笔记中输入 #标签名 创建标签',
          ),
          const SizedBox(height: 12),
          _buildTipItem(
            Icons.account_tree_rounded,
            l10n?.hierarchicalTags ?? '使用 / 创建层级标签，如 #工作/项目A',
          ),
          const SizedBox(height: 12),
          _buildTipItem(
            Icons.touch_app_rounded,
            l10n?.clickTagToView ?? '点击标签查看所有相关笔记',
          ),
        ],
      ),
    );
  }

  Widget _buildTipItem(IconData icon, String text) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final secondary = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;

    return Row(
      children: [
        GlassIconBadge(icon: icon, size: 22, iconSize: 12),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 13.5,
              color: secondary,
              height: 1.5,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTreeView(BuildContext context, _TagTreeSnapshot tree) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final accent = AppTheme.buttonBackgroundColor(isDark: isDarkMode);
    final tertiary = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;
    final tagNodes = tree.nodes;

    if (tagNodes.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '暂无标签',
            style: TextStyle(
              color: tertiary,
              fontSize: 14,
            ),
          ),
        ),
      );
    }

    // 💡 紧凑提示（仅在有层级标签时显示）占列表第一行，同样随视口惰性挂载。
    final showHierarchyHint = tree.filteredTags.any((tag) => tag.contains('/'));

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      physics: const BouncingScrollPhysics(),
      itemCount: tagNodes.length + (showHierarchyHint ? 1 : 0),
      itemBuilder: (context, index) {
        if (showHierarchyHint && index == 0) {
          return _buildHierarchyHint(context, accent);
        }
        final node = tagNodes[showHierarchyHint ? index - 1 : index];
        return TagTreeItem(
          key: ValueKey('${node.fullPath}_$_expandAll'), // 🔑 强制重建以应用展开状态
          node: node,
          onTagSelect: (tag) {
            // 用于其他场景（保留但不使用）
            if (kDebugMode) {
              debugPrint('🏷️ [标签页] onTagSelect: $tag');
            }
          },
          onTagTap: (tag) {
            // 🎯 大厂标准：单击标签名 → 跳转到标签笔记页
            if (kDebugMode) {
              debugPrint('🏷️ [标签页] 单击标签: $tag（跳转）');
            }
            _navigateToTagNotes(tag);
          },
          expandAll: _expandAll, // 🌳 传递展开状态
          // 根行滚出视口会被回收，展开状态提在页面上，回来时仍生效。
          expanded: _rootExpansion[node.fullPath] ?? _expandAll,
          onExpandedChanged: (expanded) =>
              _onRootExpansionChanged(node.fullPath, expanded),
        );
      },
    );
  }

  Widget _buildHierarchyHint(BuildContext context, Color accent) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 10, 8),
      child: Row(
        children: [
          const GlassIconBadge(
            icon: Icons.info_outline_rounded,
            size: 20,
            iconSize: 11,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              AppLocalizationsSimple.of(context)?.hierarchicalTagsShort ??
                  '使用 / 创建层级标签（如 #工作/项目A）',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.4,
                color: accent,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _onRootExpansionChanged(String path, bool expanded) {
    if (expanded == (_rootExpansion[path] ?? _expandAll)) {
      return;
    }
    setState(() {
      if (expanded == _expandAll) {
        _rootExpansion.remove(path);
      } else {
        _rootExpansion[path] = expanded;
      }
    });
  }
}

class _TagTreeSnapshot {
  const _TagTreeSnapshot({
    required this.filteredTags,
    required this.nodes,
  });

  final List<String> filteredTags;
  final List<TagNode> nodes;
}
