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
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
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

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );
    // 🚀 初始化（静默）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshNotes();
      _reloadAllNotes();

      // 只在首次进入时触发一次标签刷新，避免每次切换到标签页都做全量扫描导致卡顿
      if (!_didRequestTagRefresh) {
        _didRequestTagRefresh = true;
        final appProvider = Provider.of<AppProvider>(context, listen: false);
        appProvider.refreshAllNoteTagsWithDatabase().then((_) {
          if (mounted) {
            setState(() {});
          }
        });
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
      if (!mounted) {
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

  void _refreshNotes() {
    // 🚀 刷新（静默）
    setState(() {});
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

  @override
  Widget build(BuildContext context) {
    // 🚀 构建UI（静默）
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor =
        isDarkMode ? AppTheme.darkBackgroundColor : AppTheme.backgroundColor;
    final cardColor =
        isDarkMode ? AppTheme.darkCardColor : AppTheme.surfaceColor;
    final textColor =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final secondaryTextColor = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    final iconColor =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;

    return Consumer<AppProvider>(
      builder: (context, appProvider, _) {
        final tags = _visibleNormalizedTags(
          // 全量查完用库里的；首帧还没查完先用内存分页列表，避免闪空
          _allNotes ?? appProvider.notes,
        );
        // 🚀 标签统计（静默）

        return ResponsiveLayout(
          mobile: _buildMobileLayout(
            context,
            appProvider,
            backgroundColor,
            cardColor,
            textColor,
            secondaryTextColor,
            iconColor,
            tags,
          ),
          tablet: _buildTabletLayout(
            context,
            appProvider,
            backgroundColor,
            cardColor,
            textColor,
            secondaryTextColor,
            iconColor,
            tags,
          ),
          desktop: _buildDesktopLayout(
            context,
            appProvider,
            backgroundColor,
            cardColor,
            textColor,
            secondaryTextColor,
            iconColor,
            tags,
          ),
        );
      },
    );
  }

  Widget _buildMobileLayout(
    BuildContext context,
    AppProvider appProvider,
    Color backgroundColor,
    Color cardColor,
    Color textColor,
    Color? secondaryTextColor,
    Color iconColor,
    List<String> tags,
  ) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: backgroundColor,
      appBar: _buildResponsiveAppBar(
        context,
        backgroundColor,
        textColor,
        iconColor,
      ),
      drawer: const Sidebar(),
      // 🎯 大厂标准：侧滑区域设为屏幕20%（参考微信/支付宝）
      drawerEdgeDragWidth: MediaQuery.of(context).size.width * 0.2,
      body: Column(
        children: [
          // 🔍 搜索框（参考Apple iOS设计）
          if (_isSearching) ...[
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 8,
              ),
              decoration: BoxDecoration(
                color: cardColor,
                border: Border(
                  bottom: AppTheme.hairlineBorder(isDarkMode),
                ),
              ),
              child: Row(
                children: [
                  // 搜索框
                  Expanded(
                    child: Container(
                      height: 36,
                      decoration: BoxDecoration(
                        color: isDarkMode
                            ? AppTheme.darkSurfaceRaisedColor
                            : AppTheme.surfaceSubtleColor,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: TextField(
                        controller: _searchController,
                        autofocus: true,
                        decoration: InputDecoration(
                          hintText:
                              AppLocalizationsSimple.of(context)?.searchTags ??
                                  '搜索标签',
                          hintStyle: TextStyle(
                            color: isDarkMode
                                ? AppTheme.darkTextTertiaryColor
                                : AppTheme.textTertiaryColor,
                            fontSize: 17,
                            fontWeight: FontWeight.w400,
                          ),
                          prefixIcon: Icon(
                            Icons.search,
                            color: isDarkMode
                                ? AppTheme.darkTextTertiaryColor
                                : AppTheme.textTertiaryColor,
                            size: 20,
                          ),
                          suffixIcon: _searchQuery.isNotEmpty
                              ? GestureDetector(
                                  onTap: () {
                                    setState(() {
                                      _searchQuery = '';
                                      _searchController.clear();
                                    });
                                  },
                                  child: Icon(
                                    Icons.cancel,
                                    size: 18,
                                    color: isDarkMode
                                        ? AppTheme.darkTextTertiaryColor
                                        : AppTheme.textTertiaryColor,
                                  ),
                                )
                              : null,
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 8,
                          ),
                          isDense: true,
                        ),
                        style: TextStyle(
                          color: textColor,
                          fontSize: 17,
                          fontWeight: FontWeight.w400,
                        ),
                        onChanged: (value) {
                          setState(() {
                            _searchQuery = value;
                          });
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  // 取消按钮（iOS风格）
                  GestureDetector(
                    onTap: () {
                      setState(() {
                        _isSearching = false;
                        _searchQuery = '';
                        _searchController.clear();
                      });
                    },
                    child: Text(
                      AppLocalizationsSimple.of(context)?.cancel ?? '取消',
                      style: const TextStyle(
                        color: AppTheme.primaryColor,
                        fontSize: 17,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          // 标签内容（点击空白处仅收起键盘，不清空搜索）
          Expanded(
            child: GestureDetector(
              onTap: () {
                if (_isSearching) {
                  FocusScope.of(context).unfocus();
                }
              },
              behavior: HitTestBehavior.translucent,
              child: _buildTagsContent(
                context,
                cardColor,
                textColor,
                secondaryTextColor,
                iconColor,
                tags,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabletLayout(
    BuildContext context,
    AppProvider appProvider,
    Color backgroundColor,
    Color cardColor,
    Color textColor,
    Color? secondaryTextColor,
    Color iconColor,
    List<String> tags,
  ) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: backgroundColor,
      appBar: _buildResponsiveAppBar(
        context,
        backgroundColor,
        textColor,
        iconColor,
      ),
      drawer: const Sidebar(),
      // 🎯 大厂标准：侧滑区域设为屏幕20%（参考微信/支付宝）
      drawerEdgeDragWidth: MediaQuery.of(context).size.width * 0.2,
      body: Column(
        children: [
          // 🔍 搜索框（参考Apple iOS设计）
          if (_isSearching) ...[
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 8,
              ),
              decoration: BoxDecoration(
                color: cardColor,
                border: Border(
                  bottom: AppTheme.hairlineBorder(isDarkMode),
                ),
              ),
              child: Row(
                children: [
                  // 搜索框
                  Expanded(
                    child: Container(
                      height: 36,
                      decoration: BoxDecoration(
                        color: isDarkMode
                            ? AppTheme.darkSurfaceRaisedColor
                            : AppTheme.surfaceSubtleColor,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: TextField(
                        controller: _searchController,
                        autofocus: true,
                        decoration: InputDecoration(
                          hintText:
                              AppLocalizationsSimple.of(context)?.searchTags ??
                                  '搜索标签',
                          hintStyle: TextStyle(
                            color: isDarkMode
                                ? AppTheme.darkTextTertiaryColor
                                : AppTheme.textTertiaryColor,
                            fontSize: 17,
                            fontWeight: FontWeight.w400,
                          ),
                          prefixIcon: Icon(
                            Icons.search,
                            color: isDarkMode
                                ? AppTheme.darkTextTertiaryColor
                                : AppTheme.textTertiaryColor,
                            size: 20,
                          ),
                          suffixIcon: _searchQuery.isNotEmpty
                              ? GestureDetector(
                                  onTap: () {
                                    setState(() {
                                      _searchQuery = '';
                                      _searchController.clear();
                                    });
                                  },
                                  child: Icon(
                                    Icons.cancel,
                                    size: 18,
                                    color: isDarkMode
                                        ? AppTheme.darkTextTertiaryColor
                                        : AppTheme.textTertiaryColor,
                                  ),
                                )
                              : null,
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 8,
                          ),
                          isDense: true,
                        ),
                        style: TextStyle(
                          color: textColor,
                          fontSize: 17,
                          fontWeight: FontWeight.w400,
                        ),
                        onChanged: (value) {
                          setState(() {
                            _searchQuery = value;
                          });
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  // 取消按钮（iOS风格）
                  GestureDetector(
                    onTap: () {
                      setState(() {
                        _isSearching = false;
                        _searchQuery = '';
                        _searchController.clear();
                      });
                    },
                    child: Text(
                      AppLocalizationsSimple.of(context)?.cancel ?? '取消',
                      style: const TextStyle(
                        color: AppTheme.primaryColor,
                        fontSize: 17,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          // 标签内容（点击空白处仅收起键盘，不清空搜索）
          Expanded(
            child: GestureDetector(
              onTap: () {
                if (_isSearching) {
                  FocusScope.of(context).unfocus();
                }
              },
              behavior: HitTestBehavior.translucent,
              child: Center(
                child: Container(
                  constraints: BoxConstraints(
                    maxWidth: ResponsiveUtils.getMaxContentWidth(context),
                  ),
                  child: _buildTagsContent(
                    context,
                    cardColor,
                    textColor,
                    secondaryTextColor,
                    iconColor,
                    tags,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopLayout(
    BuildContext context,
    AppProvider appProvider,
    Color backgroundColor,
    Color cardColor,
    Color textColor,
    Color? secondaryTextColor,
    Color iconColor,
    List<String> tags,
  ) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: backgroundColor,
      drawer: const Sidebar(),
      drawerEdgeDragWidth: MediaQuery.of(context).size.width * 0.2,
      appBar: _buildResponsiveAppBar(
        context,
        backgroundColor,
        textColor,
        iconColor,
      ),
      body: Column(
        children: [
          // 🔍 搜索框（参考Apple iOS设计）
          if (_isSearching) ...[
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 8,
              ),
              decoration: BoxDecoration(
                color: cardColor,
                border: Border(
                  bottom: AppTheme.hairlineBorder(isDarkMode),
                ),
              ),
              child: Row(
                children: [
                  // 搜索框
                  Expanded(
                    child: Container(
                      height: 36,
                      decoration: BoxDecoration(
                        color: isDarkMode
                            ? AppTheme.darkSurfaceRaisedColor
                            : AppTheme.surfaceSubtleColor,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: TextField(
                        controller: _searchController,
                        autofocus: true,
                        decoration: InputDecoration(
                          hintText:
                              AppLocalizationsSimple.of(context)?.searchTags ??
                                  '搜索标签',
                          hintStyle: TextStyle(
                            color: isDarkMode
                                ? AppTheme.darkTextTertiaryColor
                                : AppTheme.textTertiaryColor,
                            fontSize: 17,
                            fontWeight: FontWeight.w400,
                          ),
                          prefixIcon: Icon(
                            Icons.search,
                            color: isDarkMode
                                ? AppTheme.darkTextTertiaryColor
                                : AppTheme.textTertiaryColor,
                            size: 20,
                          ),
                          suffixIcon: _searchQuery.isNotEmpty
                              ? GestureDetector(
                                  onTap: () {
                                    setState(() {
                                      _searchQuery = '';
                                      _searchController.clear();
                                    });
                                  },
                                  child: Icon(
                                    Icons.cancel,
                                    size: 18,
                                    color: isDarkMode
                                        ? AppTheme.darkTextTertiaryColor
                                        : AppTheme.textTertiaryColor,
                                  ),
                                )
                              : null,
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 8,
                          ),
                          isDense: true,
                        ),
                        style: TextStyle(
                          color: textColor,
                          fontSize: 17,
                          fontWeight: FontWeight.w400,
                        ),
                        onChanged: (value) {
                          setState(() {
                            _searchQuery = value;
                          });
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  // 取消按钮（iOS风格）
                  GestureDetector(
                    onTap: () {
                      setState(() {
                        _isSearching = false;
                        _searchQuery = '';
                        _searchController.clear();
                      });
                    },
                    child: const Text(
                      '取消',
                      style: TextStyle(
                        color: AppTheme.primaryColor,
                        fontSize: 17,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          // 标签内容（点击空白处关闭搜索）
          Expanded(
            child: GestureDetector(
              onTap: () {
                if (_isSearching) {
                  setState(() {
                    _isSearching = false;
                    _searchQuery = '';
                    _searchController.clear();
                  });
                }
              },
              behavior: HitTestBehavior.translucent,
              child: Center(
                child: Container(
                  constraints: BoxConstraints(
                    maxWidth: ResponsiveUtils.getMaxContentWidth(context),
                  ),
                  child: _buildTagsContent(
                    context,
                    cardColor,
                    textColor,
                    secondaryTextColor,
                    iconColor,
                    tags,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  PreferredSizeWidget _buildResponsiveAppBar(
    BuildContext context,
    Color backgroundColor,
    Color textColor,
    Color iconColor, {
    bool showDrawerButton = true,
  }) =>
      AppBar(
        backgroundColor: backgroundColor,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        automaticallyImplyLeading: false,
        centerTitle: true,
        leading: showDrawerButton
            ? IconButton(
                icon: Container(
                  padding: ResponsiveUtils.responsivePadding(context, all: 8),
                  decoration: BoxDecoration(
                    color: backgroundColor,
                    borderRadius: BorderRadius.circular(
                      ResponsiveUtils.responsiveSpacing(context, 8),
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: ResponsiveUtils.responsiveSpacing(context, 16),
                        height: ResponsiveUtils.responsiveSpacing(context, 2),
                        decoration: BoxDecoration(
                          color: iconColor,
                          borderRadius: BorderRadius.circular(1),
                        ),
                      ),
                      SizedBox(
                        height: ResponsiveUtils.responsiveSpacing(context, 4),
                      ),
                      Container(
                        width: ResponsiveUtils.responsiveSpacing(context, 10),
                        height: ResponsiveUtils.responsiveSpacing(context, 2),
                        decoration: BoxDecoration(
                          color: iconColor,
                          borderRadius: BorderRadius.circular(1),
                        ),
                      ),
                    ],
                  ),
                ),
                onPressed: () => _scaffoldKey.currentState?.openDrawer(),
              )
            : null,
        title: Text(
          AppLocalizationsSimple.of(context)?.allTags ?? '全部标签',
          style: AppTypography.getTitleStyle(
            context,
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: textColor,
          ),
        ),
        actions: [
          // 🌳 展开/收起所有子分类
          PopupMenuButton<String>(
            icon: Container(
              padding: ResponsiveUtils.responsivePadding(context, all: 8),
              decoration: BoxDecoration(
                color: backgroundColor,
                borderRadius: BorderRadius.circular(
                  ResponsiveUtils.responsiveSpacing(context, 8),
                ),
              ),
              child: Icon(
                _expandAll ? Icons.unfold_less : Icons.unfold_more,
                size: ResponsiveUtils.responsiveIconSize(context, 20),
                color: iconColor,
              ),
            ),
            tooltip:
                AppLocalizationsSimple.of(context)?.expandOptions ?? '展开选项',
            onSelected: (value) {
              setState(() {
                _expandAll = value == 'expand';
              });
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'expand',
                child: Row(
                  children: [
                    Icon(
                      Icons.unfold_more,
                      size: 20,
                      color: _expandAll
                          ? AppTheme.primaryColor
                          : AppTheme.textTertiaryColor,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      AppLocalizationsSimple.of(context)?.expandAll ?? '展开所有',
                      style: TextStyle(
                        color: _expandAll ? AppTheme.primaryColor : textColor,
                        fontWeight:
                            _expandAll ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                    if (_expandAll) ...[
                      const Spacer(),
                      const Icon(
                        Icons.check,
                        size: 18,
                        color: AppTheme.primaryColor,
                      ),
                    ],
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'collapse',
                child: Row(
                  children: [
                    Icon(
                      Icons.unfold_less,
                      size: 20,
                      color: !_expandAll
                          ? AppTheme.primaryColor
                          : AppTheme.textTertiaryColor,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      AppLocalizationsSimple.of(context)?.collapseAll ?? '收起所有',
                      style: TextStyle(
                        color: !_expandAll ? AppTheme.primaryColor : textColor,
                        fontWeight:
                            !_expandAll ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                    if (!_expandAll) ...[
                      const Spacer(),
                      const Icon(
                        Icons.check,
                        size: 18,
                        color: AppTheme.primaryColor,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          // 🔍 搜索按钮
          IconButton(
            icon: Container(
              padding: ResponsiveUtils.responsivePadding(context, all: 8),
              decoration: BoxDecoration(
                color: _isSearching
                    ? AppTheme.primaryColor.withValues(alpha: 0.15)
                    : backgroundColor,
                borderRadius: BorderRadius.circular(
                  ResponsiveUtils.responsiveSpacing(context, 8),
                ),
              ),
              child: Icon(
                Icons.search,
                size: ResponsiveUtils.responsiveIconSize(context, 20),
                color: _isSearching ? AppTheme.primaryColor : iconColor,
              ),
            ),
            tooltip: AppLocalizationsSimple.of(context)?.searchTags ?? '搜索标签',
            onPressed: () {
              setState(() {
                if (_isSearching) {
                  // 再次点击搜索按钮：关闭搜索
                  _isSearching = false;
                  _searchQuery = '';
                  _searchController.clear();
                } else {
                  // 展开搜索框
                  _isSearching = true;
                }
              });
            },
          ),
          SizedBox(width: ResponsiveUtils.responsiveSpacing(context, 8)),
        ],
      );

  Widget _buildTagsContent(
    BuildContext context,
    Color cardColor,
    Color textColor,
    Color? secondaryTextColor,
    Color iconColor,
    List<String> tags,
  ) {
    final query = _searchQuery.trim().toLowerCase();
    final filteredTags = query.isEmpty
        ? tags
        : tags
            .where(
              (tag) => tag.toLowerCase().contains(query),
            )
            .toList();

    return Column(
      children: [
        // 🏷️ 标签列表区域（占据全部剩余空间）
        Expanded(
          child: filteredTags.isEmpty
              ? _buildEmptyState(
                  context,
                  secondaryTextColor,
                  _searchQuery.isNotEmpty ? '未找到匹配的标签' : '暂无标签',
                  Icons.label_outline,
                )
              : SingleChildScrollView(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  physics: const BouncingScrollPhysics(),
                  child: _buildTreeView(filteredTags),
                ),
        ),
      ],
    );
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

  Widget _buildEmptyState(
    BuildContext context,
    Color? secondaryTextColor,
    String message,
    IconData icon,
  ) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final primaryTextColor =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // 安静的纸墨表面 + 中性图标
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color:
                    isDarkMode ? AppTheme.darkCardColor : AppTheme.surfaceColor,
                borderRadius: BorderRadius.circular(16),
                border: Border.fromBorderSide(
                  AppTheme.hairlineBorder(isDarkMode),
                ),
              ),
              child: Icon(
                icon,
                size: 32,
                color: isDarkMode
                    ? AppTheme.darkTextTertiaryColor
                    : AppTheme.textTertiaryColor,
              ),
            ),
            SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 20)),
            Text(
              _searchQuery.isEmpty
                  ? (AppLocalizationsSimple.of(context)?.noTagsYet ?? '还没有任何标签')
                  : (AppLocalizationsSimple.of(context)?.noMatchingTags ??
                      '未找到匹配的标签'),
              style: AppTypography.getBodyStyle(
                context,
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: primaryTextColor,
              ),
              textAlign: TextAlign.center,
            ),
            SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 8)),
            Text(
              _searchQuery.isEmpty
                  ? (AppLocalizationsSimple.of(context)?.tagsHelp ??
                      '标签可以帮助你更好地组织和查找笔记')
                  : (AppLocalizationsSimple.of(context)?.tryOtherKeywords ??
                      '尝试使用其他关键词搜索'),
              style: AppTypography.getCaptionStyle(
                context,
                color: secondaryTextColor,
              ).copyWith(fontSize: 14, height: 1.5),
              textAlign: TextAlign.center,
            ),
            if (_searchQuery.isEmpty) ...[
              SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 24)),
              _buildTagsGuideCard(isDarkMode),
              SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 24)),
              ElevatedButton.icon(
                onPressed: () => context.go('/'),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(
                  AppLocalizationsSimple.of(context)?.startWriting ?? '开始写笔记',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryColor,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: 0,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTagsGuideCard(bool isDarkMode) {
    final primaryTextColor =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDarkMode ? AppTheme.darkCardColor : AppTheme.surfaceColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.fromBorderSide(AppTheme.hairlineBorder(isDarkMode)),
        boxShadow: AppTheme.paperCardShadow(isDark: isDarkMode),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.lightbulb_outline_rounded,
                size: 18,
                color: isDarkMode
                    ? AppTheme.darkTextSecondaryColor
                    : AppTheme.textSecondaryColor,
              ),
              const SizedBox(width: 8),
              Text(
                AppLocalizationsSimple.of(context)?.howToUseTags ?? '如何使用标签',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: primaryTextColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _buildTipItem(
            isDarkMode,
            Icons.tag_rounded,
            AppLocalizationsSimple.of(context)?.createTagByTyping ??
                '在笔记中输入 #标签名 创建标签',
          ),
          const SizedBox(height: 12),
          _buildTipItem(
            isDarkMode,
            Icons.account_tree_rounded,
            AppLocalizationsSimple.of(context)?.hierarchicalTags ??
                '使用 / 创建层级标签，如 #工作/项目A',
          ),
          const SizedBox(height: 12),
          _buildTipItem(
            isDarkMode,
            Icons.touch_app_rounded,
            AppLocalizationsSimple.of(context)?.clickTagToView ??
                '点击标签查看所有相关笔记',
          ),
        ],
      ),
    );
  }

  Widget _buildTipItem(bool isDarkMode, IconData icon, String text) => Row(
        children: [
          Icon(
            icon,
            size: 16,
            color: isDarkMode
                ? AppTheme.darkTextTertiaryColor
                : AppTheme.textTertiaryColor,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 14,
                color: isDarkMode
                    ? AppTheme.darkTextSecondaryColor
                    : AppTheme.textSecondaryColor,
                height: 1.5,
              ),
            ),
          ),
        ],
      );

  Widget _buildTreeView(List<String> tags) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final tertiaryTextColor = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;
    // 🛡️ 过滤掉空标签
    final validTags =
        tags.where((tag) => tag.isNotEmpty && tag.trim().isNotEmpty).toList();

    if (validTags.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '暂无标签',
            style: TextStyle(
              color: tertiaryTextColor,
              fontSize: 14,
            ),
          ),
        ),
      );
    }

    final appProvider = Provider.of<AppProvider>(context, listen: false);
    // 全量查完用库里的；首帧还没查完先用内存分页列表
    final notes = _allNotes ?? appProvider.notes;
    final validTagSet = validTags.toSet();
    final tagNodes = _searchQuery.trim().isEmpty
        ? TagNode.buildTreeFromNoteTags(notes.map((note) => note.tags))
        : TagNode.buildTreeFromNoteTags(
            notes.map(
              (note) => note.tags.where((tag) {
                final normalized = normalizeIncomingTagPath(tag);
                return normalized != null && validTagSet.contains(normalized);
              }),
            ),
          );

    if (tagNodes.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '暂无标签',
            style: TextStyle(
              color: tertiaryTextColor,
              fontSize: 14,
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 💡 紧凑提示（仅在有层级标签时显示）
        if (tags.any((tag) => tag.contains('/')))
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              color: AppTheme.primaryColor.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.info_outline,
                  size: 14,
                  color: AppTheme.primaryColor,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    AppLocalizationsSimple.of(context)?.hierarchicalTagsShort ??
                        '使用 / 创建层级标签（如 #工作/项目A）',
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppTheme.primaryColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        // 标签树
        ...tagNodes.map(
          (node) => TagTreeItem(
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
          ),
        ),
      ],
    );
  }
}
