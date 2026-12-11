import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/principle_decision_models.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/note_detail_screen.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/principle_decision_helper.dart';
import 'package:inkpaper/widgets/decision_composer_screen.dart';
import 'package:inkpaper/widgets/decision_review_sheet.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/principle_decision_ui.dart';
import 'package:inkpaper/widgets/principle_editor_sheet.dart';
import 'package:inkpaper/widgets/sidebar.dart';
import 'package:provider/provider.dart';

/// 原则库的状态筛选。
enum _PrincipleFilter { active, draft, deprecated, all }

/// 决策日志的状态筛选。
enum _DecisionFilter { pendingReview, reviewed, all }

/// 「原则 / 决策」工作台主页。
///
/// 数据只从 [AppProvider.loadAllNotesSnapshot] 取全库快照：首页 `notes` 是
/// 分页切片，用它筛原则会漏掉没滑到过的笔记，计数也会错。快照用
/// [DatabaseService.notesRevision] 做轻缓存，只有真的写库了才静默重读。
///
/// 每次快照都会把标题、场景摘录、状态、统计与关联原则一次性算成
/// [_PrincipleCardData] / [_DecisionCardData]，`build()` 里只做筛选、排序与
/// 渲染，不再重复跑正则解析。
class PrinciplesDecisionsScreen extends StatefulWidget {
  const PrinciplesDecisionsScreen({super.key, this.nowProvider});

  /// 当前时间来源，便于测试锁定逾期天数。
  final DateTime Function()? nowProvider;

  @override
  State<PrinciplesDecisionsScreen> createState() =>
      _PrinciplesDecisionsScreenState();
}

class _PrinciplesDecisionsScreenState extends State<PrinciplesDecisionsScreen>
    with SingleTickerProviderStateMixin {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final TextEditingController _principleSearchController =
      TextEditingController();
  final TextEditingController _decisionSearchController =
      TextEditingController();
  final FocusNode _principleSearchFocus = FocusNode();
  final FocusNode _decisionSearchFocus = FocusNode();
  final Set<String> _collapsedPaths = <String>{};

  late final AppProvider _provider;
  late final TabController _tabController;

  List<Note> _allNotes = const <Note>[];
  List<_PrincipleCardData> _principles = const <_PrincipleCardData>[];
  List<_DecisionCardData> _decisions = const <_DecisionCardData>[];
  Map<String, _PrincipleCardData> _principleCards =
      const <String, _PrincipleCardData>{};
  List<PrincipleTreeNode> _principleTree = const <PrincipleTreeNode>[];
  int _pendingDecisionCount = 0;

  _PrincipleFilter _principleFilter = _PrincipleFilter.active;
  _DecisionFilter _decisionFilter = _DecisionFilter.pendingReview;
  String _principleQuery = '';
  String _decisionQuery = '';

  /// 内联搜索栏是否展开（由 AppBar 右侧放大镜控制）。
  bool _searchExpanded = false;
  int _lastTabIndex = 0;

  int _loadedRevision = -1;
  bool _loading = false;
  bool _refreshQueued = false;
  bool _loadedOnce = false;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _provider = context.read<AppProvider>();
    _provider.addListener(_onProviderChanged);
    _loadedRevision = DatabaseService.notesRevision;
    _tabController = TabController(length: 2, vsync: this)
      ..addListener(_onTabChanged);
    unawaited(_loadSnapshot());
  }

  @override
  void dispose() {
    _provider.removeListener(_onProviderChanged);
    _tabController
      ..removeListener(_onTabChanged)
      ..dispose();
    _principleSearchController.dispose();
    _decisionSearchController.dispose();
    _principleSearchFocus.dispose();
    _decisionSearchFocus.dispose();
    super.dispose();
  }

  DateTime get _now => (widget.nowProvider ?? DateTime.now)();

  bool get _isPrincipleTab => _tabController.index == 0;

  FocusNode get _activeSearchFocus =>
      _isPrincipleTab ? _principleSearchFocus : _decisionSearchFocus;

  void _onTabChanged() {
    if (!mounted) {
      return;
    }
    final index = _tabController.index;
    if (index != _lastTabIndex) {
      _lastTabIndex = index;
      // 切 Tab 后看目标 Tab 有没有搜索词：有词保持展开，没词收起。
      _searchExpanded =
          index == 0 ? _principleQuery.isNotEmpty : _decisionQuery.isNotEmpty;
    }
    setState(() {});
  }

  void _toggleSearch() {
    if (_searchExpanded) {
      _collapseSearch();
      return;
    }
    setState(() => _searchExpanded = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _activeSearchFocus.requestFocus();
      }
    });
  }

  /// 收起搜索栏并清空当前 Tab 的搜索词，避免看不见的筛选残留。
  void _collapseSearch() {
    final focus = _activeSearchFocus;
    setState(() {
      _searchExpanded = false;
      if (_isPrincipleTab) {
        _principleSearchController.clear();
        _principleQuery = '';
      } else {
        _decisionSearchController.clear();
        _decisionQuery = '';
      }
    });
    focus.unfocus();
  }

  /// 任何 Provider 通知都可能与写库无关（翻页、切筛选），只认版本号。
  void _onProviderChanged() {
    if (!mounted) {
      return;
    }
    if (_loadedRevision == DatabaseService.notesRevision) {
      return;
    }
    if (_loading) {
      _refreshQueued = true;
      return;
    }
    unawaited(_loadSnapshot());
  }

  Future<void> _loadSnapshot({bool showLoading = false}) async {
    if (_loading) {
      _refreshQueued = true;
      return;
    }
    final revision = DatabaseService.notesRevision;
    _loading = true;
    if (showLoading && mounted) {
      setState(() {});
    }
    try {
      final notes = await _provider.loadAllNotesSnapshot();
      final sorted = List<Note>.of(notes)..sort((a, b) => a.id.compareTo(b.id));
      final titles = <String, String>{};
      final principleIds = <String>{};
      final principleNotes = <Note>[];
      for (final note in sorted) {
        titles[note.id] = PrincipleDecisionHelper.extractNoteTitle(note);
        if (_isDeleted(note)) {
          continue;
        }
        if (PrincipleDecisionHelper.isPrincipleNote(note)) {
          principleIds.add(note.id);
          principleNotes.add(note);
        }
      }

      final principles = <_PrincipleCardData>[];
      final principleCards = <String, _PrincipleCardData>{};
      for (final note in principleNotes) {
        final stats = PrincipleDecisionHelper.computePrincipleStats(
          note,
          sorted,
        );
        final category =
            PrincipleDecisionHelper.extractPrincipleCategoryPath(note);
        final title = titles[note.id] ?? note.id;
        final data = _PrincipleCardData(
          note: note,
          title: title,
          scenario: PrincipleDecisionHelper.extractPrincipleScenario(
            note.content,
          ),
          status: PrincipleDecisionHelper.getPrincipleStatus(note),
          followedCount: stats.followedCount,
          violatedCount: stats.violatedCount,
          evidenceCount: stats.evidenceCount,
          searchText:
              '$title\n${category ?? ''}\n${note.content}'.toLowerCase(),
        );
        principles.add(data);
        principleCards[note.id] = data;
      }

      final decisions = <_DecisionCardData>[];
      for (final note in sorted) {
        if (_isDeleted(note) || !PrincipleDecisionHelper.isDecisionNote(note)) {
          continue;
        }
        final title = titles[note.id] ?? note.id;
        final links = <_DecisionLinkView>[
          for (final link in PrincipleDecisionHelper.parseDecisionLinks(
            note.content,
            knownPrincipleIds: principleIds,
          ))
            _DecisionLinkView(
              principleId: link.principleId,
              title: link.title.isNotEmpty
                  ? link.title
                  : (titles[link.principleId] ?? link.principleId),
              violated: link.kind == PrincipleRelationKind.violated,
            ),
        ];
        decisions.add(
          _DecisionCardData(
            note: note,
            title: title,
            status: PrincipleDecisionHelper.getDecisionStatus(note),
            attribution: PrincipleDecisionHelper.parseDecisionAttribution(
              note.content,
            ),
            links: links,
            searchText: '$title\n${note.content}'.toLowerCase(),
          ),
        );
      }

      if (!mounted) {
        return;
      }
      setState(() {
        _allNotes = sorted;
        _principles = List<_PrincipleCardData>.unmodifiable(principles);
        _decisions = List<_DecisionCardData>.unmodifiable(decisions);
        _principleCards =
            Map<String, _PrincipleCardData>.unmodifiable(principleCards);
        _principleTree =
            PrincipleDecisionHelper.buildPrincipleCategoryTree(principleNotes);
        _pendingDecisionCount = decisions.where((data) => data.pending).length;
        _loadedRevision = revision;
        _loadedOnce = true;
        _loadFailed = false;
      });
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _loadedOnce = true;
        _loadFailed = true;
      });
    } finally {
      _loading = false;
      if (mounted) {
        setState(() {});
      }
      if (_refreshQueued && mounted) {
        _refreshQueued = false;
        unawaited(_loadSnapshot());
      }
    }
  }

  Future<void> _refreshIfRevisionChanged() async {
    if (_loadedRevision != DatabaseService.notesRevision) {
      await _loadSnapshot();
    }
  }

  Future<void> _refreshAfterMutation() async {
    await _loadSnapshot();
  }

  Future<void> _openNote(String noteId) async {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      await router.push<void>('/note/$noteId');
    } else {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => NoteDetailScreen(noteId: noteId),
        ),
      );
    }
    await _refreshIfRevisionChanged();
  }

  Future<void> _createPrinciple() async {
    final note = await PrincipleEditorSheet.show(
      context,
      existingCategories: PrincipleDecisionHelper.collectPrincipleCategories(
        _allNotes,
      ),
    );
    if (note == null) {
      return;
    }
    await _refreshAfterMutation();
  }

  Future<void> _createDecision() async {
    final note = await DecisionComposerScreen.push(
      context,
      allNotes: _allNotes,
    );
    if (note == null) {
      return;
    }
    await _refreshAfterMutation();
  }

  Future<void> _reviewDecision(Note note) async {
    final reviewed = await DecisionReviewSheet.show(
      context,
      decisionNote: note,
      allNotes: _allNotes,
    );
    if (reviewed != true) {
      return;
    }
    await _refreshAfterMutation();
  }

  void _togglePath(String path) {
    setState(() {
      if (_collapsedPaths.contains(path)) {
        _collapsedPaths.remove(path);
      } else {
        _collapsedPaths.add(path);
      }
    });
  }

  void _resetPrincipleFilters() {
    _principleSearchController.clear();
    _principleSearchFocus.unfocus();
    setState(() {
      _principleFilter = _PrincipleFilter.all;
      _principleQuery = '';
      _searchExpanded = false;
    });
  }

  void _resetDecisionFilters() {
    _decisionSearchController.clear();
    _decisionSearchFocus.unfocus();
    setState(() {
      _decisionFilter = _DecisionFilter.all;
      _decisionQuery = '';
      _searchExpanded = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    final now = _now;
    final pendingCount = _pendingDecisionCount;
    final overdueCount = _decisions.where((data) => data.isOverdue(now)).length;
    final decisionsLabel = pendingCount > 0
        ? l10n.decisionsTabWithCount(pendingCount)
        : l10n.decisionsTab;

    return GlassPaperBackdrop(
      child: SizedBox.expand(
        child: Scaffold(
          key: _scaffoldKey,
          backgroundColor: Colors.transparent,
          drawer: const Sidebar(),
          appBar: _buildGlassAppBar(l10n, decisionsLabel, overdueCount),
          body: _buildBody(l10n, now, overdueCount),
          floatingActionButton: _buildCreateFab(l10n),
        ),
      ),
    );
  }

  /// 透明顶栏：零阴影、零 surfaceTint，底纹从状态栏一直透到导航栏。
  PreferredSizeWidget _buildGlassAppBar(
    AppLocalizationsSimple l10n,
    String decisionsLabel,
    int overdueCount,
  ) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    return GlassScaffold.buildGlassAppBar(
      context,
      title: l10n.principlesDecisions,
      leading: IconButton(
        key: const Key('principles-decisions-drawer-button'),
        icon: Icon(Icons.menu_rounded, size: 22, color: accent),
        tooltip: l10n.drawerOpenTooltip,
        onPressed: () => _scaffoldKey.currentState?.openDrawer(),
      ),
      actions: [
        IconButton(
          key: const Key('principles-decisions-search-toggle'),
          onPressed: _toggleSearch,
          tooltip: _searchExpanded ? l10n.close : l10n.search,
          color: theme.colorScheme.onSurfaceVariant,
          icon: Icon(
            _searchExpanded ? Icons.search_off_rounded : Icons.search_rounded,
          ),
        ),
        const SizedBox(width: 8),
      ],
      bottom: _buildTabSwitcher(l10n, decisionsLabel, overdueCount),
    );
  }

  /// 顶部分栏：两枚青瓷玻璃胶囊，取代带底线指示器的 `TabBar`。
  PreferredSizeWidget _buildTabSwitcher(
    AppLocalizationsSimple l10n,
    String decisionsLabel,
    int overdueCount,
  ) {
    final theme = Theme.of(context);
    final index = _tabController.index;
    return PreferredSize(
      preferredSize: const Size.fromHeight(52),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Align(
          alignment: Alignment.centerLeft,
          child: GlassLayerScope(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                GlassPill(
                  key: const Key('principles-tab'),
                  inExistingLayer: true,
                  minHeight: 36,
                  label: l10n.principlesTab,
                  selected: index == 0,
                  onTap: () => _tabController.animateTo(0),
                ),
                const SizedBox(width: 8),
                GlassPill(
                  key: const Key('decisions-tab'),
                  inExistingLayer: true,
                  minHeight: 36,
                  label: decisionsLabel,
                  selected: index == 1,
                  onTap: () => _tabController.animateTo(1),
                  trailing: overdueCount > 0
                      ? Semantics(
                          label: l10n.decisionStatusOverdue,
                          child: Icon(
                            Icons.circle,
                            key: const Key('decisions-tab-overdue-dot'),
                            size: 8,
                            color: PrincipleDecisionPalette.resolve(
                              theme,
                              PrincipleDecisionSemanticTone.error,
                            ).foreground,
                          ),
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 青瓷印泥胶囊主按钮：青瓷底 + 胶囊形 + 青瓷淡投影，读作一枚盖在纸上的印。
  Widget _buildCreateFab(AppLocalizationsSimple l10n) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = AppTheme.buttonBackgroundColor(isDark: isDark);
    final foreground = AppTheme.buttonForegroundColor(isDark: isDark);
    final isPrinciple = _tabController.index == 0;
    return Padding(
      padding: const EdgeInsets.only(right: 4, bottom: 4),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          boxShadow: [
            BoxShadow(
              color: accent.withValues(alpha: isDark ? 0.32 : 0.26),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: FilledButton.icon(
          key: Key(
            isPrinciple ? 'principle-create-fab' : 'decision-create-fab',
          ),
          onPressed: isPrinciple
              ? () => unawaited(_createPrinciple())
              : () => unawaited(_createDecision()),
          style: FilledButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: foreground,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            minimumSize: const Size(0, 52),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            elevation: 0,
            shape: const StadiumBorder(),
            textStyle: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.1,
            ),
          ),
          icon: const Icon(Icons.add_rounded, size: 20),
          label: Text(
            isPrinciple ? l10n.principleCreate : l10n.decisionCreate,
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    AppLocalizationsSimple l10n,
    DateTime now,
    int overdueCount,
  ) {
    if (_loading && !_loadedOnce) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadFailed && _allNotes.isEmpty) {
      return _buildLoadFailedState(l10n);
    }
    return TabBarView(
      controller: _tabController,
      children: [
        _buildPrinciplesTab(l10n, overdueCount),
        _buildDecisionsTab(l10n, now),
      ],
    );
  }

  Widget _buildLoadFailedState(AppLocalizationsSimple l10n) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.cloud_off_outlined,
              size: 36,
              color: theme.colorScheme.error,
            ),
            const SizedBox(height: 12),
            Text(
              l10n.principlesDecisionsLoadFailed,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.tonal(
              key: const Key('principles-decisions-retry'),
              onPressed: () => unawaited(_loadSnapshot(showLoading: true)),
              child: Text(l10n.retry),
            ),
          ],
        ),
      ),
    );
  }

  // ── 原则库 ──────────────────────────────────────────────────────────────

  Widget _buildPrinciplesTab(
    AppLocalizationsSimple l10n,
    int overdueCount,
  ) {
    final items = _buildPrincipleItems(l10n, overdueCount);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildFilterStrip(
          children: [
            _filterPill(
              key: const Key('principle-filter-active'),
              label: l10n.principleStatusActive,
              count: _principleCount(PrincipleStatus.active),
              selected: _principleFilter == _PrincipleFilter.active,
              onTap: () =>
                  setState(() => _principleFilter = _PrincipleFilter.active),
            ),
            _filterPill(
              key: const Key('principle-filter-draft'),
              label: l10n.principleStatusDraft,
              count: _principleCount(PrincipleStatus.draft),
              selected: _principleFilter == _PrincipleFilter.draft,
              onTap: () =>
                  setState(() => _principleFilter = _PrincipleFilter.draft),
            ),
            _filterPill(
              key: const Key('principle-filter-deprecated'),
              label: l10n.principleStatusDeprecated,
              count: _principleCount(PrincipleStatus.deprecated),
              selected: _principleFilter == _PrincipleFilter.deprecated,
              onTap: () => setState(
                () => _principleFilter = _PrincipleFilter.deprecated,
              ),
            ),
            _filterPill(
              key: const Key('principle-filter-all'),
              label: l10n.filterAll,
              count: _principles.length,
              selected: _principleFilter == _PrincipleFilter.all,
              onTap: () =>
                  setState(() => _principleFilter = _PrincipleFilter.all),
            ),
          ],
        ),
        _buildCollapsibleSearch(
          controller: _principleSearchController,
          focusNode: _principleSearchFocus,
          fieldKey: const Key('principle-search-field'),
          hintText: l10n.principleSearchHint,
          clearTooltip: l10n.clearSearchTooltip,
          onChanged: (value) => setState(() => _principleQuery = value),
        ),
        _buildVirtualizedList(
          storageKey: const PageStorageKey<String>('principles-workbench-list'),
          items: items,
          l10n: l10n,
          now: _now,
        ),
      ],
    );
  }

  /// 单行横向可滚的状态筛选条，避免 Wrap 折出孤儿行。
  ///
  /// 整条只有一层 [GlassLayerScope]：多枚胶囊共用一次背景采样，滑动时不再
  /// 每颗胶囊各读一遍屏幕。
  Widget _buildFilterStrip({required List<Widget> children}) {
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: GlassLayerScope(
          child: Row(
            children: [
              for (var index = 0; index < children.length; index++) ...[
                if (index > 0) const SizedBox(width: 8),
                children[index],
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// 从 AppBar 展开的内联搜索栏：收起时高度归零，不占列表空间。
  Widget _buildCollapsibleSearch({
    required TextEditingController controller,
    required FocusNode focusNode,
    required Key fieldKey,
    required String hintText,
    required String clearTooltip,
    required ValueChanged<String> onChanged,
  }) {
    return AnimatedSize(
      duration: AppTheme.motionFast,
      curve: AppTheme.motionCurve,
      alignment: Alignment.topCenter,
      child: !_searchExpanded
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: PdSearchField(
                fieldKey: fieldKey,
                controller: controller,
                focusNode: focusNode,
                hintText: hintText,
                clearTooltip: clearTooltip,
                onChanged: onChanged,
              ),
            ),
    );
  }

  int _principleCount(PrincipleStatus status) =>
      _principles.where((data) => data.status == status).length;

  List<_WorkbenchListItem> _buildPrincipleItems(
    AppLocalizationsSimple l10n,
    int overdueCount,
  ) {
    final items = <_WorkbenchListItem>[
      if (overdueCount > 0) _OverdueBannerItem(overdueCount: overdueCount),
    ];
    if (_principles.isEmpty) {
      items.add(
        _EmptyItem(
          emptyKey: const Key('principle-empty-state'),
          title: l10n.principleEmpty,
          hint: l10n.principleEmptyHint,
        ),
      );
      return items;
    }
    final visible = _visiblePrinciples();
    if (visible.isEmpty) {
      items.add(
        _EmptyItem(
          emptyKey: const Key('principle-empty-state'),
          title: l10n.filterNoMatches,
          icon: Icons.filter_alt_off_outlined,
          actionLabel: l10n.clearFilterAndSearch,
          onAction: _resetPrincipleFilters,
        ),
      );
      return items;
    }
    final visibleIds = <String>{
      for (final data in visible) data.note.id,
    };
    items.addAll(_flattenTree(_principleTree, 0, visibleIds).items);
    return items;
  }

  List<_PrincipleCardData> _visiblePrinciples() {
    final query = _principleQuery.trim().toLowerCase();
    return _principles.where((data) {
      final matchesStatus = switch (_principleFilter) {
        _PrincipleFilter.active => data.status == PrincipleStatus.active,
        _PrincipleFilter.draft => data.status == PrincipleStatus.draft,
        _PrincipleFilter.deprecated =>
          data.status == PrincipleStatus.deprecated,
        _PrincipleFilter.all => true,
      };
      if (!matchesStatus) {
        return false;
      }
      if (query.isEmpty) {
        return true;
      }
      return data.searchText.contains(query);
    }).toList(growable: false);
  }

  /// 把分类树按当前筛选展平成强类型列表项，交给 `ListView.builder` 按需构建。
  ({List<_WorkbenchListItem> items, int visibleCount}) _flattenTree(
    List<PrincipleTreeNode> nodes,
    int depth,
    Set<String> visibleIds,
  ) {
    final items = <_WorkbenchListItem>[];
    var visibleCount = 0;
    for (final node in nodes) {
      final direct = <_PrincipleCardData>[
        for (final note in node.directPrinciples)
          if (visibleIds.contains(note.id)) _principleCards[note.id]!,
      ];
      final subtree = _flattenTree(node.children, depth + 1, visibleIds);
      final nodeCount = direct.length + subtree.visibleCount;
      if (nodeCount == 0) {
        continue;
      }
      visibleCount += nodeCount;
      items.add(
        _TreeHeaderItem(
          node: node,
          depth: depth,
          visibleCount: nodeCount,
        ),
      );
      if (_collapsedPaths.contains(node.fullPath)) {
        continue;
      }
      for (final data in direct) {
        items.add(_PrincipleCardItem(data: data, depth: depth));
      }
      items.addAll(subtree.items);
    }
    return (items: items, visibleCount: visibleCount);
  }

  Widget _buildTreeHeader(
    PrincipleTreeNode node,
    int depth,
    int visibleCount,
    AppLocalizationsSimple l10n,
  ) {
    final theme = Theme.of(context);
    final isUncategorized = node.fullPath.isEmpty;
    final toggleKey = Key(
      'principle-tree-toggle-'
      '${isUncategorized ? 'uncategorized' : node.fullPath}',
    );
    // 分类头只露可读路径，不把 `#原则/` 前缀带给读者。
    final categoryPath = node.fullPath
        .split('/')
        .map((segment) => segment.trim())
        .where((segment) => segment.isNotEmpty)
        .join(' / ');
    final label = isUncategorized
        ? l10n.principleUncategorized
        : (categoryPath.isEmpty ? node.fullPath : categoryPath);
    final collapsed = _collapsedPaths.contains(node.fullPath);
    final tooltip = collapsed
        ? l10n.treeToggleExpandTooltip
        : l10n.treeToggleCollapseTooltip;
    return Padding(
      padding: EdgeInsets.only(
        left: math.min(depth, 3) * 12.0,
        top: depth == 0 ? 8 : 4,
      ),
      child: Semantics(
        button: true,
        expanded: !collapsed,
        label: label,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: toggleKey,
            borderRadius: BorderRadius.circular(10),
            onTap: () => _togglePath(node.fullPath),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
                child: Row(
                  children: [
                    Tooltip(
                      message: tooltip,
                      child: Icon(
                        collapsed ? Icons.chevron_right : Icons.expand_more,
                        size: 20,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '$visibleCount',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPrincipleCard(
    _PrincipleCardData data,
    AppLocalizationsSimple l10n,
  ) {
    final theme = Theme.of(context);
    final note = data.note;
    final showStatus = _principleFilter == _PrincipleFilter.all;
    final quietColor = theme.colorScheme.onSurfaceVariant;
    final violatedColor = PrincipleDecisionPalette.resolve(
      theme,
      PrincipleDecisionSemanticTone.error,
    ).foreground;

    return PdSurfaceCard(
      inkKey: Key('principle-card-${note.id}'),
      onTap: () => unawaited(_openNote(note.id)),
      padding: const EdgeInsets.fromLTRB(14, 15, 16, 15),
      accentBarColor:
          _toneAccentColor(theme, _principleStatusTone(data.status)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (note.isPinned) ...[
                Icon(
                  Icons.push_pin,
                  key: Key('principle-pin-${note.id}'),
                  size: 15,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  data.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.onSurface,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    height: 1.48,
                  ),
                ),
              ),
              if (showStatus) ...[
                const SizedBox(width: 8),
                PdStatusBadge(
                  key: Key('principle-status-${note.id}'),
                  label: _principleStatusLabel(l10n, data.status),
                  tone: _principleStatusTone(data.status),
                  icon: _principleStatusIcon(data.status),
                  bordered: true,
                ),
              ],
            ],
          ),
          if (data.scenario.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              data.scenario,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: quietColor,
                fontSize: 13,
                height: 1.55,
              ),
            ),
          ],
          if (data.hasStats) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                if (data.followedCount > 0)
                  _buildQuietStat(
                    icon: Icons.check_circle_outline,
                    label: l10n.principleFollowedCount(data.followedCount),
                    color: quietColor,
                  ),
                if (data.violatedCount > 0)
                  _buildQuietStat(
                    icon: Icons.warning_amber_outlined,
                    label: l10n.principleViolatedCount(data.violatedCount),
                    color: violatedColor,
                  ),
                if (data.evidenceCount > 0)
                  _buildQuietStat(
                    icon: Icons.link,
                    label: l10n.principleEvidenceCount(data.evidenceCount),
                    color: quietColor,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// 语义色调在纸底上的高对比前景色，用作手帐书签竖标。
  Color _toneAccentColor(
    ThemeData theme,
    PrincipleDecisionSemanticTone tone,
  ) =>
      PrincipleDecisionPalette.resolve(theme, tone).foreground;

  Widget _buildQuietStat({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 4),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(color: color),
        ),
      ],
    );
  }

  // ── 决策日志 ────────────────────────────────────────────────────────────

  Widget _buildDecisionsTab(
    AppLocalizationsSimple l10n,
    DateTime now,
  ) {
    final items = _buildDecisionItems(l10n, now);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildFilterStrip(
          children: [
            _filterPill(
              key: const Key('decision-filter-pending'),
              label: l10n.decisionStatusPending,
              count: _decisionCount(DecisionStatus.pendingReview),
              selected: _decisionFilter == _DecisionFilter.pendingReview,
              onTap: () => setState(
                () => _decisionFilter = _DecisionFilter.pendingReview,
              ),
            ),
            _filterPill(
              key: const Key('decision-filter-reviewed'),
              label: l10n.decisionStatusReviewed,
              count: _decisionCount(DecisionStatus.reviewed),
              selected: _decisionFilter == _DecisionFilter.reviewed,
              onTap: () =>
                  setState(() => _decisionFilter = _DecisionFilter.reviewed),
            ),
            _filterPill(
              key: const Key('decision-filter-all'),
              label: l10n.filterAll,
              count: _decisions.length,
              selected: _decisionFilter == _DecisionFilter.all,
              onTap: () =>
                  setState(() => _decisionFilter = _DecisionFilter.all),
            ),
          ],
        ),
        _buildCollapsibleSearch(
          controller: _decisionSearchController,
          focusNode: _decisionSearchFocus,
          fieldKey: const Key('decision-search-field'),
          hintText: l10n.decisionSearchHint,
          clearTooltip: l10n.clearSearchTooltip,
          onChanged: (value) => setState(() => _decisionQuery = value),
        ),
        _buildVirtualizedList(
          storageKey: const PageStorageKey<String>('decisions-workbench-list'),
          items: items,
          l10n: l10n,
          now: now,
        ),
      ],
    );
  }

  int _decisionCount(DecisionStatus status) =>
      _decisions.where((data) => data.status == status).length;

  List<_WorkbenchListItem> _buildDecisionItems(
    AppLocalizationsSimple l10n,
    DateTime now,
  ) {
    final decisions = _visibleDecisions(now);
    if (_decisions.isEmpty) {
      return [
        _EmptyItem(
          emptyKey: const Key('decision-empty-state'),
          title: l10n.decisionEmpty,
          hint: l10n.decisionEmptyHint,
        ),
      ];
    }
    if (decisions.isEmpty) {
      return [
        _EmptyItem(
          emptyKey: const Key('decision-empty-state'),
          title: l10n.filterNoMatches,
          icon: Icons.filter_alt_off_outlined,
          actionLabel: l10n.clearFilterAndSearch,
          onAction: _resetDecisionFilters,
        ),
      ];
    }
    return [
      for (final data in decisions) _DecisionCardItem(data: data),
    ];
  }

  List<_DecisionCardData> _visibleDecisions(DateTime now) {
    final query = _decisionQuery.trim().toLowerCase();
    final decisions = _decisions.where((data) {
      final matchesStatus = switch (_decisionFilter) {
        _DecisionFilter.pendingReview =>
          data.status == DecisionStatus.pendingReview,
        _DecisionFilter.reviewed => data.status == DecisionStatus.reviewed,
        _DecisionFilter.all => true,
      };
      if (!matchesStatus) {
        return false;
      }
      if (query.isEmpty) {
        return true;
      }
      return data.searchText.contains(query);
    }).toList();

    decisions.sort((a, b) {
      final aOverdue = a.isOverdue(now);
      final bOverdue = b.isOverdue(now);
      if (aOverdue != bOverdue) {
        return aOverdue ? -1 : 1;
      }
      if (aOverdue && bOverdue) {
        final aReminder = a.note.reminderTime;
        final bReminder = b.note.reminderTime;
        if (aReminder != null && bReminder != null) {
          final byReminder = aReminder.compareTo(bReminder);
          if (byReminder != 0) {
            return byReminder;
          }
        }
        return b.note.updatedAt.compareTo(a.note.updatedAt);
      }
      final aPending = a.pending;
      final bPending = b.pending;
      if (aPending != bPending) {
        return aPending ? -1 : 1;
      }
      if (aPending) {
        final aReminder = a.note.reminderTime;
        final bReminder = b.note.reminderTime;
        if (aReminder != null && bReminder != null) {
          final byReminder = aReminder.compareTo(bReminder);
          if (byReminder != 0) {
            return byReminder;
          }
        } else if (aReminder != null) {
          return -1;
        } else if (bReminder != null) {
          return 1;
        }
      }
      return b.note.updatedAt.compareTo(a.note.updatedAt);
    });
    return decisions;
  }

  Widget _buildDecisionCard(
    _DecisionCardData data,
    AppLocalizationsSimple l10n,
    DateTime now,
  ) {
    final theme = Theme.of(context);
    final note = data.note;
    final overdue = data.isOverdue(now);
    final overdueDays = data.overdueDays(now);
    final reminder = note.reminderTime;

    final (statusLabel, statusTone, statusIcon) = switch (data.status) {
      DecisionStatus.reviewed => (
          l10n.decisionStatusReviewed,
          PrincipleDecisionSemanticTone.success,
          Icons.check_circle_outline,
        ),
      DecisionStatus.pendingReview when overdue => (
          '${l10n.decisionStatusOverdue} · '
              '${l10n.decisionOverdueDays(overdueDays)}',
          PrincipleDecisionSemanticTone.error,
          Icons.notification_important_outlined,
        ),
      DecisionStatus.pendingReview => (
          l10n.decisionStatusPending,
          PrincipleDecisionSemanticTone.warning,
          Icons.schedule,
        ),
    };
    final attribution = data.attribution;
    final accentTone = switch (data.status) {
      DecisionStatus.reviewed => PrincipleDecisionSemanticTone.primary,
      DecisionStatus.pendingReview when overdue =>
        PrincipleDecisionSemanticTone.error,
      DecisionStatus.pendingReview => PrincipleDecisionSemanticTone.warning,
    };

    return PdSurfaceCard(
      inkKey: Key('decision-card-${note.id}'),
      onTap: () => unawaited(_openNote(note.id)),
      padding: const EdgeInsets.fromLTRB(14, 15, 16, 15),
      accentBarColor: _toneAccentColor(theme, accentTone),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              PdStatusBadge(
                key: Key(
                  overdue
                      ? 'decision-overdue-${note.id}'
                      : 'decision-status-${note.id}',
                ),
                label: statusLabel,
                tone: statusTone,
                icon: statusIcon,
                bordered: true,
              ),
              if (attribution != null)
                PdStatusBadge(
                  key: Key('decision-attribution-${note.id}'),
                  label: _attributionLabel(l10n, attribution),
                  tone: _attributionTone(attribution),
                  icon: Icons.insights_outlined,
                  bordered: true,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            data.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.onSurface,
              fontSize: 15.5,
              fontWeight: FontWeight.w600,
              height: 1.48,
            ),
          ),
          if (data.pending && reminder != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  Icons.alarm,
                  size: 14,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    '${l10n.decisionReminderTimePrefix} '
                    '${_formatReminderTime(reminder)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (data.links.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final link in data.links)
                  _buildDecisionLinkBadge(data, link, l10n),
              ],
            ),
          ],
          if (data.pending) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: overdue
                  ? FilledButton.icon(
                      key: Key('decision-review-${note.id}'),
                      onPressed: () => unawaited(_reviewDecision(note)),
                      icon: const Icon(Icons.fact_check_outlined, size: 17),
                      label: Text(l10n.decisionReviewNow),
                    )
                  : OutlinedButton.icon(
                      key: Key('decision-review-${note.id}'),
                      onPressed: () => unawaited(_reviewDecision(note)),
                      icon: const Icon(Icons.fact_check_outlined, size: 17),
                      label: Text(l10n.decisionReviewNow),
                    ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDecisionLinkBadge(
    _DecisionCardData data,
    _DecisionLinkView link,
    AppLocalizationsSimple l10n,
  ) {
    final relation = link.violated
        ? l10n.decisionRelationViolated
        : l10n.decisionRelationFollowed;
    return PdStatusBadge(
      key: Key('decision-link-${data.note.id}-${link.principleId}'),
      label: '$relation · ${link.title}',
      tone: link.violated
          ? PrincipleDecisionSemanticTone.error
          : PrincipleDecisionSemanticTone.success,
      icon: link.violated ? Icons.link_off : Icons.link,
      bordered: true,
    );
  }

  // ── 公共小部件 ──────────────────────────────────────────────────────────

  Widget _buildVirtualizedList({
    required Key storageKey,
    required List<_WorkbenchListItem> items,
    required AppLocalizationsSimple l10n,
    required DateTime now,
  }) {
    return Expanded(
      child: RefreshIndicator(
        onRefresh: _loadSnapshot,
        child: ListView.builder(
          key: storageKey,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
          itemCount: items.length,
          itemBuilder: (context, index) =>
              _buildListItem(items[index], l10n, now),
        ),
      ),
    );
  }

  Widget _buildListItem(
    _WorkbenchListItem item,
    AppLocalizationsSimple l10n,
    DateTime now,
  ) {
    switch (item) {
      case _OverdueBannerItem(:final overdueCount):
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: PdNoticeBanner(
            key: const Key('principles-overdue-banner'),
            text: l10n.decisionOverdueBanner(overdueCount),
            tone: PrincipleDecisionSemanticTone.error,
            icon: Icons.notification_important_outlined,
            actionLabel: l10n.decisionOverdueGoReview,
            actionKey: const Key('principles-overdue-go-review'),
            onAction: () => _tabController.animateTo(1),
          ),
        );
      case _TreeHeaderItem(:final node, :final depth, :final visibleCount):
        return _buildTreeHeader(node, depth, visibleCount, l10n);
      case _PrincipleCardItem(:final data, :final depth):
        return Padding(
          padding: EdgeInsets.only(
            left: math.min(depth, 3) * 12.0,
            bottom: 12,
          ),
          child: _buildPrincipleCard(data, l10n),
        );
      case _DecisionCardItem(:final data):
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _buildDecisionCard(data, l10n, now),
        );
      case final _EmptyItem emptyItem:
        return _EmptyState(
          key: emptyItem.emptyKey,
          title: emptyItem.title,
          hint: emptyItem.hint,
          icon: emptyItem.icon,
          actionLabel: emptyItem.actionLabel,
          onAction: emptyItem.onAction,
        );
    }
  }

  /// 轻盈筛选胶囊：选中用青瓷玻璃高光与青瓷字，不抢主 CTA。
  Widget _filterPill({
    required Key key,
    required String label,
    required int count,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final idle =
        isDark ? AppTheme.darkTextSecondaryColor : AppTheme.textSecondaryColor;
    final countColor =
        (selected ? accent : idle).withValues(alpha: selected ? 0.85 : 0.62);

    return GlassPill(
      key: key,
      inExistingLayer: true,
      minHeight: 34,
      borderRadius: 999,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      label: label,
      selected: selected,
      onTap: onTap,
      trailing: count > 0
          ? Text(
              '$count',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: countColor,
                letterSpacing: 0,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            )
          : null,
    );
  }
}

/// 工作台列表里的一个强类型条目。
sealed class _WorkbenchListItem {
  const _WorkbenchListItem();
}

/// 原则 Tab 顶部的逾期直达横幅。
class _OverdueBannerItem extends _WorkbenchListItem {
  const _OverdueBannerItem({required this.overdueCount});

  final int overdueCount;
}

/// 分类树头。
class _TreeHeaderItem extends _WorkbenchListItem {
  const _TreeHeaderItem({
    required this.node,
    required this.depth,
    required this.visibleCount,
  });

  final PrincipleTreeNode node;
  final int depth;

  /// 当前筛选下本分类（含子树）可见的条数。
  final int visibleCount;
}

/// 原则卡。
class _PrincipleCardItem extends _WorkbenchListItem {
  const _PrincipleCardItem({required this.data, required this.depth});

  final _PrincipleCardData data;
  final int depth;
}

/// 决策卡。
class _DecisionCardItem extends _WorkbenchListItem {
  const _DecisionCardItem({required this.data});

  final _DecisionCardData data;
}

/// 首次空态 / 筛选无匹配空态。
class _EmptyItem extends _WorkbenchListItem {
  const _EmptyItem({
    required this.emptyKey,
    required this.title,
    this.hint,
    this.icon = Icons.inbox_outlined,
    this.actionLabel,
    this.onAction,
  });

  final Key emptyKey;
  final String title;
  final String? hint;
  final IconData icon;
  final String? actionLabel;
  final VoidCallback? onAction;
}

/// 原则卡的预计算视图数据（快照加载时一次性算好）。
class _PrincipleCardData {
  const _PrincipleCardData({
    required this.note,
    required this.title,
    required this.scenario,
    required this.status,
    required this.followedCount,
    required this.violatedCount,
    required this.evidenceCount,
    required this.searchText,
  });

  final Note note;
  final String title;
  final String scenario;
  final PrincipleStatus status;
  final int followedCount;
  final int violatedCount;
  final int evidenceCount;

  /// 已小写化的标题 + 分类 + 正文，供搜索直接 `contains`。
  final String searchText;

  bool get hasStats =>
      followedCount > 0 || violatedCount > 0 || evidenceCount > 0;
}

/// 决策卡里「关联原则」的预计算视图数据。
class _DecisionLinkView {
  const _DecisionLinkView({
    required this.principleId,
    required this.title,
    required this.violated,
  });

  final String principleId;
  final String title;
  final bool violated;
}

/// 决策卡的预计算视图数据（快照加载时一次性算好）。
class _DecisionCardData {
  const _DecisionCardData({
    required this.note,
    required this.title,
    required this.status,
    required this.attribution,
    required this.links,
    required this.searchText,
  });

  final Note note;
  final String title;
  final DecisionStatus status;
  final DecisionAttribution? attribution;
  final List<_DecisionLinkView> links;

  /// 已小写化的标题 + 正文，供搜索直接 `contains`。
  final String searchText;

  bool get pending => status == DecisionStatus.pendingReview;

  bool isOverdue(DateTime now) {
    if (!pending) {
      return false;
    }
    final reminder = note.reminderTime;
    return reminder != null && reminder.isBefore(now);
  }

  int overdueDays(DateTime now) {
    final reminder = note.reminderTime;
    if (reminder == null || !isOverdue(now)) {
      return 0;
    }
    final difference = now.difference(reminder);
    return difference.inHours < 24 ? 1 : math.max(difference.inDays, 1);
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.title,
    this.hint,
    this.icon = Icons.inbox_outlined,
    this.actionLabel,
    this.onAction,
    super.key,
  });

  final String title;
  final String? hint;
  final IconData icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hintText = hint;
    final label = actionLabel;
    final handler = onAction;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 64, 24, 24),
      child: Column(
        children: [
          Icon(
            icon,
            size: 36,
            color: theme.colorScheme.primary.withValues(alpha: 0.6),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          if (hintText != null) ...[
            const SizedBox(height: 8),
            Text(
              hintText,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (label != null && handler != null) ...[
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: handler,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 48),
              ),
              child: Text(label),
            ),
          ],
        ],
      ),
    );
  }
}

bool _isDeleted(Note note) => note.isDeleted || note.deletedAt != null;

String _principleStatusLabel(
  AppLocalizationsSimple l10n,
  PrincipleStatus status,
) {
  return switch (status) {
    PrincipleStatus.active => l10n.principleStatusActive,
    PrincipleStatus.draft => l10n.principleStatusDraft,
    PrincipleStatus.deprecated => l10n.principleStatusDeprecated,
  };
}

PrincipleDecisionSemanticTone _principleStatusTone(PrincipleStatus status) {
  return switch (status) {
    PrincipleStatus.active => PrincipleDecisionSemanticTone.success,
    PrincipleStatus.draft => PrincipleDecisionSemanticTone.warning,
    PrincipleStatus.deprecated => PrincipleDecisionSemanticTone.neutral,
  };
}

IconData _principleStatusIcon(PrincipleStatus status) {
  return switch (status) {
    PrincipleStatus.active => Icons.verified_outlined,
    PrincipleStatus.draft => Icons.edit_note_outlined,
    PrincipleStatus.deprecated => Icons.archive_outlined,
  };
}

String _attributionLabel(
  AppLocalizationsSimple l10n,
  DecisionAttribution attribution,
) {
  return switch (attribution) {
    DecisionAttribution.goodDecisionGoodOutcome =>
      l10n.decisionAttributionGoodGood,
    DecisionAttribution.goodDecisionBadOutcome =>
      l10n.decisionAttributionGoodBad,
    DecisionAttribution.badDecisionGoodOutcome =>
      l10n.decisionAttributionBadGood,
    DecisionAttribution.badDecisionBadOutcome => l10n.decisionAttributionBadBad,
  };
}

PrincipleDecisionSemanticTone _attributionTone(
  DecisionAttribution attribution,
) {
  return switch (attribution) {
    DecisionAttribution.goodDecisionGoodOutcome =>
      PrincipleDecisionSemanticTone.success,
    DecisionAttribution.goodDecisionBadOutcome =>
      PrincipleDecisionSemanticTone.warning,
    DecisionAttribution.badDecisionGoodOutcome =>
      PrincipleDecisionSemanticTone.info,
    DecisionAttribution.badDecisionBadOutcome =>
      PrincipleDecisionSemanticTone.error,
  };
}

String _formatReminderTime(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}';
}
