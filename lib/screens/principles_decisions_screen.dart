import 'dart:async';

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
  final Set<String> _collapsedPaths = <String>{};

  late final AppProvider _provider;
  late final TabController _tabController;

  List<Note> _allNotes = const <Note>[];
  Map<String, PrincipleUsageStats> _principleStats =
      const <String, PrincipleUsageStats>{};
  Map<String, String> _noteTitles = const <String, String>{};
  Set<String> _principleIds = const <String>{};

  _PrincipleFilter _principleFilter = _PrincipleFilter.active;
  _DecisionFilter _decisionFilter = _DecisionFilter.pendingReview;
  String _principleQuery = '';
  String _decisionQuery = '';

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
    super.dispose();
  }

  DateTime get _now => (widget.nowProvider ?? DateTime.now)();

  void _onTabChanged() {
    if (!mounted) {
      return;
    }
    setState(() {});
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
      final ids = <String>{};
      final titles = <String, String>{};
      final stats = <String, PrincipleUsageStats>{};
      for (final note in sorted) {
        titles[note.id] = PrincipleDecisionHelper.extractNoteTitle(note);
        if (PrincipleDecisionHelper.isPrincipleNote(note)) {
          ids.add(note.id);
          stats[note.id] = PrincipleDecisionHelper.computePrincipleStats(
            note,
            sorted,
          );
        }
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _allNotes = sorted;
        _principleIds = ids;
        _noteTitles = titles;
        _principleStats = stats;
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final backgroundColor =
        isDark ? AppTheme.darkBackgroundColor : AppTheme.backgroundColor;
    final pendingCount = PrincipleDecisionHelper.countPendingDecisions(
      _allNotes,
    );
    final decisionsLabel = pendingCount > 0
        ? (l10n.decisionsTabWithCount(pendingCount))
        : l10n.decisionsTab;

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: backgroundColor,
      drawer: const Sidebar(),
      appBar: AppBar(
        backgroundColor: backgroundColor,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        automaticallyImplyLeading: false,
        leading: IconButton(
          key: const Key('principles-decisions-drawer-button'),
          icon: const Icon(Icons.menu),
          onPressed: () => _scaffoldKey.currentState?.openDrawer(),
        ),
        title: Text(
          l10n.principlesDecisions,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: isDark
                ? AppTheme.darkTextPrimaryColor
                : AppTheme.textPrimaryColor,
          ),
        ),
        bottom: TabBar(
          controller: _tabController,
          labelColor: theme.colorScheme.primary,
          unselectedLabelColor:
              isDark ? AppTheme.darkTextSecondaryColor : Colors.grey,
          indicatorColor: theme.colorScheme.primary,
          tabs: [
            Tab(key: const Key('principles-tab'), text: l10n.principlesTab),
            Tab(key: const Key('decisions-tab'), text: decisionsLabel),
          ],
        ),
      ),
      body: _buildBody(l10n, isDark),
      floatingActionButton: FloatingActionButton.extended(
        key: Key(
          _tabController.index == 0
              ? 'principle-create-fab'
              : 'decision-create-fab',
        ),
        onPressed: _tabController.index == 0
            ? () => unawaited(_createPrinciple())
            : () => unawaited(_createDecision()),
        icon: const Icon(Icons.add),
        label: Text(
          _tabController.index == 0
              ? l10n.principleCreate
              : l10n.decisionCreate,
        ),
      ),
    );
  }

  Widget _buildBody(AppLocalizationsSimple l10n, bool isDark) {
    if (_loading && !_loadedOnce) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadFailed && _allNotes.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n.principleEmpty, style: const TextStyle(fontSize: 15)),
            const SizedBox(height: 8),
            TextButton(
              key: const Key('principles-decisions-retry'),
              onPressed: () => unawaited(_loadSnapshot(showLoading: true)),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    return TabBarView(
      controller: _tabController,
      children: [
        _buildPrinciplesTab(l10n, isDark),
        _buildDecisionsTab(l10n, isDark),
      ],
    );
  }

  // ── 原则库 ──────────────────────────────────────────────────────────────

  Widget _buildPrinciplesTab(AppLocalizationsSimple l10n, bool isDark) {
    final principles = _visiblePrinciples();
    final tree = PrincipleDecisionHelper.buildPrincipleCategoryTree(principles);
    final children = tree.isEmpty
        ? <Widget>[
            _EmptyState(
              key: const Key('principle-empty-state'),
              title: l10n.principleEmpty,
              hint: l10n.principleEmptyHint,
            ),
          ]
        : _buildTreeNodes(tree, l10n, isDark);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              _filterChip(
                key: const Key('principle-filter-active'),
                label: l10n.principleStatusActive,
                selected: _principleFilter == _PrincipleFilter.active,
                onSelected: () =>
                    setState(() => _principleFilter = _PrincipleFilter.active),
              ),
              _filterChip(
                key: const Key('principle-filter-draft'),
                label: l10n.principleStatusDraft,
                selected: _principleFilter == _PrincipleFilter.draft,
                onSelected: () =>
                    setState(() => _principleFilter = _PrincipleFilter.draft),
              ),
              _filterChip(
                key: const Key('principle-filter-deprecated'),
                label: l10n.principleStatusDeprecated,
                selected: _principleFilter == _PrincipleFilter.deprecated,
                onSelected: () => setState(
                  () => _principleFilter = _PrincipleFilter.deprecated,
                ),
              ),
              _filterChip(
                key: const Key('principle-filter-all'),
                label: l10n.filterAll,
                selected: _principleFilter == _PrincipleFilter.all,
                onSelected: () =>
                    setState(() => _principleFilter = _PrincipleFilter.all),
              ),
            ],
          ),
        ),
        _buildSearchField(
          key: const Key('principle-search-field'),
          controller: _principleSearchController,
          hintText: l10n.principleSearchHint,
          onChanged: (value) => setState(() => _principleQuery = value),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _loadSnapshot,
            child: ListView(
              key: const PageStorageKey<String>('principles-workbench-list'),
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
              children: children,
            ),
          ),
        ),
      ],
    );
  }

  List<Note> _visiblePrinciples() {
    final query = _principleQuery.trim().toLowerCase();
    return _allNotes.where((note) {
      if (!PrincipleDecisionHelper.isPrincipleNote(note)) {
        return false;
      }
      final status = PrincipleDecisionHelper.getPrincipleStatus(note);
      final matchesStatus = switch (_principleFilter) {
        _PrincipleFilter.active => status == PrincipleStatus.active,
        _PrincipleFilter.draft => status == PrincipleStatus.draft,
        _PrincipleFilter.deprecated => status == PrincipleStatus.deprecated,
        _PrincipleFilter.all => true,
      };
      if (!matchesStatus) {
        return false;
      }
      if (query.isEmpty) {
        return true;
      }
      final category =
          PrincipleDecisionHelper.extractPrincipleCategoryPath(note)
                  ?.toLowerCase() ??
              '';
      return PrincipleDecisionHelper.extractNoteTitle(note)
              .toLowerCase()
              .contains(query) ||
          note.content.toLowerCase().contains(query) ||
          category.contains(query);
    }).toList(growable: false);
  }

  List<Widget> _buildTreeNodes(
    List<PrincipleTreeNode> nodes,
    AppLocalizationsSimple l10n,
    bool isDark, {
    int depth = 0,
  }) {
    final widgets = <Widget>[];
    for (final node in nodes) {
      final isUncategorized = node.fullPath.isEmpty;
      final toggleKey = Key(
        'principle-tree-toggle-'
        '${isUncategorized ? 'uncategorized' : node.fullPath}',
      );
      final label = isUncategorized
          ? l10n.principleUncategorized
          : '#原则/${node.fullPath}';
      final collapsed = _collapsedPaths.contains(node.fullPath);
      widgets.add(
        Padding(
          padding: EdgeInsets.only(
            left: depth * 12.0,
            top: depth == 0 ? 10 : 4,
            bottom: 2,
          ),
          child: Row(
            children: [
              IconButton(
                key: toggleKey,
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  collapsed ? Icons.chevron_right : Icons.expand_more,
                  size: 20,
                  color: isDark
                      ? AppTheme.darkTextSecondaryColor
                      : AppTheme.textSecondaryColor,
                ),
                onPressed: () => _togglePath(node.fullPath),
              ),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: isDark
                        ? AppTheme.darkTextPrimaryColor
                        : AppTheme.textPrimaryColor,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '${node.totalCount}',
                style: TextStyle(
                  fontSize: 12,
                  color: isDark
                      ? AppTheme.darkTextSecondaryColor
                      : AppTheme.textSecondaryColor,
                ),
              ),
            ],
          ),
        ),
      );
      if (collapsed) {
        continue;
      }
      for (final principle in node.directPrinciples) {
        widgets.add(
          Padding(
            padding: EdgeInsets.only(left: depth * 12.0),
            child: _buildPrincipleCard(principle, l10n, isDark),
          ),
        );
      }
      widgets.addAll(
        _buildTreeNodes(node.children, l10n, isDark, depth: depth + 1),
      );
    }
    return widgets;
  }

  Widget _buildPrincipleCard(
    Note note,
    AppLocalizationsSimple l10n,
    bool isDark,
  ) {
    final theme = Theme.of(context);
    final surfaceColor =
        isDark ? AppTheme.darkCardColor : AppTheme.surfaceColor;
    final borderColor =
        isDark ? AppTheme.darkDividerColor : AppTheme.dividerColor;
    final textColor =
        isDark ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final status = PrincipleDecisionHelper.getPrincipleStatus(note);
    final category = PrincipleDecisionHelper.extractPrincipleCategoryPath(note);
    final stats = _principleStats[note.id];

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: surfaceColor,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          key: Key('principle-card-${note.id}'),
          borderRadius: BorderRadius.circular(14),
          onTap: () => unawaited(_openNote(note.id)),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: borderColor),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (note.isPinned) ...[
                      Icon(
                        Icons.push_pin,
                        key: Key('principle-pin-${note.id}'),
                        size: 15,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 6),
                    ],
                    Expanded(
                      child: Text(
                        PrincipleDecisionHelper.extractNoteTitle(note),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: textColor,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _CapsuleBadge(
                      key: Key('principle-status-${note.id}'),
                      label: _principleStatusLabel(l10n, status),
                      color: _principleStatusColor(status),
                      icon: _principleStatusIcon(status),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _CapsuleBadge(
                      label: category == null
                          ? l10n.principleUncategorized
                          : '#$category',
                      color: theme.colorScheme.primary,
                      icon: Icons.sell_outlined,
                    ),
                    _CountPill(
                      label: l10n.principleFollowedCount(
                        stats?.followedCount ?? 0,
                      ),
                      color: AppTheme.successColor,
                      icon: Icons.check_circle_outline,
                    ),
                    _CountPill(
                      label: l10n.principleViolatedCount(
                        stats?.violatedCount ?? 0,
                      ),
                      color: AppTheme.errorColor,
                      icon: Icons.warning_amber_outlined,
                    ),
                    _CountPill(
                      label: l10n.principleEvidenceCount(
                        stats?.evidenceCount ?? 0,
                      ),
                      color: AppTheme.primaryLightColor,
                      icon: Icons.link,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── 决策日志 ────────────────────────────────────────────────────────────

  Widget _buildDecisionsTab(AppLocalizationsSimple l10n, bool isDark) {
    final now = _now;
    final decisions = _visibleDecisions(now);
    final children = decisions.isEmpty
        ? <Widget>[
            _EmptyState(
              key: const Key('decision-empty-state'),
              title: l10n.decisionEmpty,
              hint: l10n.decisionEmptyHint,
            ),
          ]
        : [
            for (final note in decisions)
              _buildDecisionCard(note, l10n, isDark, now),
          ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              _filterChip(
                key: const Key('decision-filter-pending'),
                label: l10n.decisionStatusPending,
                selected: _decisionFilter == _DecisionFilter.pendingReview,
                onSelected: () => setState(
                  () => _decisionFilter = _DecisionFilter.pendingReview,
                ),
              ),
              _filterChip(
                key: const Key('decision-filter-reviewed'),
                label: l10n.decisionStatusReviewed,
                selected: _decisionFilter == _DecisionFilter.reviewed,
                onSelected: () =>
                    setState(() => _decisionFilter = _DecisionFilter.reviewed),
              ),
              _filterChip(
                key: const Key('decision-filter-all'),
                label: l10n.filterAll,
                selected: _decisionFilter == _DecisionFilter.all,
                onSelected: () =>
                    setState(() => _decisionFilter = _DecisionFilter.all),
              ),
            ],
          ),
        ),
        _buildSearchField(
          key: const Key('decision-search-field'),
          controller: _decisionSearchController,
          hintText: l10n.decisionSearchHint,
          onChanged: (value) => setState(() => _decisionQuery = value),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _loadSnapshot,
            child: ListView(
              key: const PageStorageKey<String>('decisions-workbench-list'),
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
              children: children,
            ),
          ),
        ),
      ],
    );
  }

  List<Note> _visibleDecisions(DateTime now) {
    final query = _decisionQuery.trim().toLowerCase();
    final decisions = _allNotes.where((note) {
      if (!PrincipleDecisionHelper.isDecisionNote(note)) {
        return false;
      }
      final status = PrincipleDecisionHelper.getDecisionStatus(note);
      final matchesStatus = switch (_decisionFilter) {
        _DecisionFilter.pendingReview => status == DecisionStatus.pendingReview,
        _DecisionFilter.reviewed => status == DecisionStatus.reviewed,
        _DecisionFilter.all => true,
      };
      if (!matchesStatus) {
        return false;
      }
      if (query.isEmpty) {
        return true;
      }
      return PrincipleDecisionHelper.extractNoteTitle(note)
              .toLowerCase()
              .contains(query) ||
          note.content.toLowerCase().contains(query);
    }).toList();

    decisions.sort((a, b) {
      final aOverdue = PrincipleDecisionHelper.isDecisionOverdue(a, now: now);
      final bOverdue = PrincipleDecisionHelper.isDecisionOverdue(b, now: now);
      if (aOverdue != bOverdue) {
        return aOverdue ? -1 : 1;
      }
      if (aOverdue && bOverdue) {
        final aReminder = a.reminderTime;
        final bReminder = b.reminderTime;
        if (aReminder != null && bReminder != null) {
          final byReminder = aReminder.compareTo(bReminder);
          if (byReminder != 0) {
            return byReminder;
          }
        }
        return b.updatedAt.compareTo(a.updatedAt);
      }
      final aPending = PrincipleDecisionHelper.getDecisionStatus(a) ==
          DecisionStatus.pendingReview;
      final bPending = PrincipleDecisionHelper.getDecisionStatus(b) ==
          DecisionStatus.pendingReview;
      if (aPending != bPending) {
        return aPending ? -1 : 1;
      }
      if (aPending) {
        final aReminder = a.reminderTime;
        final bReminder = b.reminderTime;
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
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return decisions;
  }

  Widget _buildDecisionCard(
    Note note,
    AppLocalizationsSimple l10n,
    bool isDark,
    DateTime now,
  ) {
    final theme = Theme.of(context);
    final surfaceColor =
        isDark ? AppTheme.darkCardColor : AppTheme.surfaceColor;
    final borderColor =
        isDark ? AppTheme.darkDividerColor : AppTheme.dividerColor;
    final textColor =
        isDark ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final status = PrincipleDecisionHelper.getDecisionStatus(note);
    final overdue = PrincipleDecisionHelper.isDecisionOverdue(note, now: now);
    final overdueDays = PrincipleDecisionHelper.overdueDays(note, now: now);
    final attribution = PrincipleDecisionHelper.parseDecisionAttribution(
      note.content,
    );
    final links = PrincipleDecisionHelper.parseDecisionLinks(
      note.content,
      knownPrincipleIds: _principleIds,
    );
    final reminder = note.reminderTime;
    final pending = status == DecisionStatus.pendingReview;

    final (statusLabel, statusColor, statusIcon) = switch (status) {
      DecisionStatus.reviewed => (
          l10n.decisionStatusReviewed,
          AppTheme.successColor,
          Icons.check_circle_outline,
        ),
      DecisionStatus.pendingReview when overdue => (
          '${l10n.decisionStatusOverdue} · ${l10n.decisionOverdueDays(overdueDays)}',
          AppTheme.errorColor,
          Icons.notification_important_outlined,
        ),
      DecisionStatus.pendingReview => (
          l10n.decisionStatusPending,
          AppTheme.warningColor,
          Icons.schedule,
        ),
    };

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: surfaceColor,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          key: Key('decision-card-${note.id}'),
          borderRadius: BorderRadius.circular(14),
          onTap: () => unawaited(_openNote(note.id)),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: overdue
                    ? AppTheme.errorColor.withValues(alpha: 0.5)
                    : borderColor,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: _CapsuleBadge(
                        key: Key(
                          overdue
                              ? 'decision-overdue-${note.id}'
                              : 'decision-status-${note.id}',
                        ),
                        label: statusLabel,
                        color: statusColor,
                        icon: statusIcon,
                      ),
                    ),
                    if (attribution != null) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: _CapsuleBadge(
                          key: Key('decision-attribution-${note.id}'),
                          label: _attributionLabel(l10n, attribution),
                          color: _attributionColor(attribution),
                          icon: Icons.insights_outlined,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  PrincipleDecisionHelper.extractNoteTitle(note),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: textColor,
                  ),
                ),
                if (pending && reminder != null) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Icon(
                        Icons.alarm,
                        size: 14,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 5),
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
                if (links.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final link in links)
                        _buildDecisionLinkCapsule(note, link, l10n),
                    ],
                  ),
                ],
                if (pending) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      key: Key('decision-review-${note.id}'),
                      onPressed: () => unawaited(_reviewDecision(note)),
                      icon: const Icon(Icons.fact_check_outlined, size: 17),
                      label: Text(l10n.decisionReviewNow),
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

  Widget _buildDecisionLinkCapsule(
    Note note,
    PrincipleLinkItem link,
    AppLocalizationsSimple l10n,
  ) {
    final violated = link.kind == PrincipleRelationKind.violated;
    final title = link.title.isNotEmpty
        ? link.title
        : (_noteTitles[link.principleId] ?? link.principleId);
    final relation = violated
        ? l10n.decisionRelationViolated
        : l10n.decisionRelationFollowed;
    return _CapsuleBadge(
      key: Key('decision-link-${note.id}-${link.principleId}'),
      label: '$relation · $title',
      color: violated ? AppTheme.errorColor : AppTheme.successColor,
      icon: violated ? Icons.link_off : Icons.link,
    );
  }

  // ── 公共小部件 ──────────────────────────────────────────────────────────

  Widget _filterChip({
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback onSelected,
  }) {
    return ChoiceChip(
      key: key,
      label: Text(label),
      selected: selected,
      onSelected: (_) => onSelected(),
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _buildSearchField({
    required Key key,
    required TextEditingController controller,
    required String hintText,
    required ValueChanged<String> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: TextField(
        key: key,
        controller: controller,
        onChanged: onChanged,
        decoration: InputDecoration(
          hintText: hintText,
          isDense: true,
          prefixIcon: const Icon(Icons.search, size: 20),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
    );
  }
}

class _CapsuleBadge extends StatelessWidget {
  const _CapsuleBadge({
    required this.label,
    required this.color,
    required this.icon,
    super.key,
  });

  final String label;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CountPill extends StatelessWidget {
  const _CountPill({
    required this.label,
    required this.color,
    required this.icon,
  });

  final String label;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.title, required this.hint, super.key});

  final String title;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 64, 24, 24),
      child: Column(
        children: [
          Icon(
            Icons.auto_awesome_outlined,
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
          const SizedBox(height: 6),
          Text(
            hint,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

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

Color _principleStatusColor(PrincipleStatus status) {
  return switch (status) {
    PrincipleStatus.active => AppTheme.successColor,
    PrincipleStatus.draft => AppTheme.warningColor,
    PrincipleStatus.deprecated => AppTheme.textSecondaryColor,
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

Color _attributionColor(DecisionAttribution attribution) {
  return switch (attribution) {
    DecisionAttribution.goodDecisionGoodOutcome => AppTheme.successColor,
    DecisionAttribution.goodDecisionBadOutcome => AppTheme.warningColor,
    DecisionAttribution.badDecisionGoodOutcome => AppTheme.primaryLightColor,
    DecisionAttribution.badDecisionBadOutcome => AppTheme.errorColor,
  };
}

String _formatReminderTime(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}';
}
