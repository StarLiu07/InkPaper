import 'dart:async';

import 'package:flutter/material.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/cognitive_map_models.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/utils/text_style_helper.dart';
import 'package:inkpaper/widgets/cognitive_map_canvas.dart';

/// 认知地图（MAP-03）。
///
/// 页面只依赖三样外部输入：地图数据源、按 ID 批量取笔记、打开原文的回调。
/// 读库、聚类、缓存都在 MAP-02 的数据层，正式路由与实验室入口在联调阶段接入，
/// 这里不碰 Provider、也不写死路由。
class CognitiveMapScreen extends StatefulWidget {
  const CognitiveMapScreen({
    required this.source,
    required this.loadNotes,
    required this.onOpenNote,
    this.onClose,
    super.key,
  });

  /// 地图快照与构建状态。
  final CognitiveMapSource source;

  /// 按 ID 批量取笔记，只用于点开主题或笔记之后。
  final Future<List<Note>> Function(List<String> ids) loadNotes;

  /// 打开原文。集成方在这里跳到笔记详情页。
  final ValueChanged<Note> onOpenNote;

  /// 关闭页面。为 null 时走 `Navigator.maybePop`。
  final VoidCallback? onClose;

  @override
  State<CognitiveMapScreen> createState() => _CognitiveMapScreenState();
}

class _CognitiveMapScreenState extends State<CognitiveMapScreen> {
  final _canvas = CognitiveMapController();
  final _notes = <String, Note>{};
  final _hidden = <String>{};

  StreamSubscription<CognitiveMapState>? _subscription;
  CognitiveMapState? _state;
  String? _month;
  String? _tag;
  String? _themeId;
  var _opening = false;

  AppLocalizationsSimple get _l10n =>
      AppLocalizationsSimple.of(context) ??
      AppLocalizationsSimple(Localizations.localeOf(context));

  bool get _isZh => Localizations.localeOf(context).languageCode == 'zh';

  CognitiveMapData? get _data => _state?.data;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(CognitiveMapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.source, widget.source)) {
      _subscription?.cancel();
      _listen();
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  void _listen() {
    _subscription = widget.source.watch().listen(
      (state) {
        if (!mounted) {
          return;
        }
        setState(() {
          _state = state;
          final data = state.data;
          if (data == null) {
            return;
          }
          // 快照换了之后，之前选的月份或标签可能已经不在图里了。
          if (_month != null && !data.months.contains(_month)) {
            _month = null;
          }
          if (_tag != null && !data.tags.contains(_tag)) {
            _tag = null;
          }
          if (_themeId != null && !data.themes.any((t) => t.id == _themeId)) {
            _themeId = null;
          }
        });
      },
      onError: (Object error) {
        debugPrint('CognitiveMap: $error');
        if (mounted) {
          setState(
            () => _state = CognitiveMapState(
              status: CognitiveMapStatus.failed,
              data: _state?.data,
            ),
          );
        }
      },
    );
  }

  Future<void> _refresh() async {
    try {
      await widget.source.refresh();
    } on Object catch (error) {
      debugPrint('CognitiveMap: $error');
      if (mounted) {
        _message(_l10n.cognitiveMapRefreshFailed);
      }
    }
  }

  void _message(String text) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _close() {
    if (widget.onClose case final close?) {
      close();
      return;
    }
    Navigator.of(context).maybePop();
  }

  /// 批量取笔记，顺便记住「快照里有、库里已经没有」的 ID。
  Future<Map<String, Note>> _loadNotes(Iterable<String> ids) async {
    final wanted = <String>[
      for (final id in ids)
        if (!_notes.containsKey(id) && !_hidden.contains(id)) id,
    ];
    if (wanted.isNotEmpty) {
      try {
        final loaded = await widget.loadNotes(wanted);
        for (final note in loaded) {
          _notes[note.id] = note;
        }
      } on Object catch (error) {
        debugPrint('CognitiveMap: $error');
      }
      for (final id in wanted) {
        if (!_notes.containsKey(id)) {
          _hidden.add(id);
        }
      }
    }
    return <String, Note>{
      for (final id in ids)
        if (_notes[id] case final note?) id: note,
    };
  }

  Future<void> _openNote(String id) async {
    if (_opening) {
      return;
    }
    _opening = true;
    try {
      final loaded = await _loadNotes([id]);
      if (!mounted) {
        return;
      }
      final note = loaded[id];
      if (note == null) {
        setState(() => _hidden.add(id));
        _message(_l10n.cognitiveMapNoteMissing);
        return;
      }
      widget.onOpenNote(note);
    } finally {
      _opening = false;
    }
  }

  Future<void> _openTheme(String themeId) async {
    final data = _data;
    if (data == null) {
      return;
    }
    final theme = data.themes.where((item) => item.id == themeId).firstOrNull;
    if (theme == null) {
      return;
    }
    setState(() => _themeId = themeId);
    final points = data
        .pointsIn(monthKey: _month, tag: _tag)
        .where((point) => point.themeId == themeId)
        .toList(growable: false);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (sheetContext) => _ThemeDetailSheet(
        title: theme.title,
        keywords: theme.keywords,
        points: points,
        representativeIds: theme.representativeNoteIds,
        loadNotes: _loadNotes,
        onOpenNote: (note) {
          Navigator.of(sheetContext).pop();
          widget.onOpenNote(note);
        },
      ),
    );
  }

  Future<void> _openThemeList() async {
    final data = _data;
    if (data == null) {
      return;
    }
    final themes = data.themesIn(monthKey: _month, tag: _tag);
    final counts = data.themeCounts(monthKey: _month, tag: _tag);
    final ungrouped = data.ungroupedIn(monthKey: _month, tag: _tag);
    final picked = await showModalBottomSheet<String?>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (sheetContext) => _ThemeListSheet(
        themes: themes,
        counts: counts,
        ungroupedCount: ungrouped.length,
        totalCount: data.countIn(monthKey: _month, tag: _tag),
        scopeLabel: _scopeLabel(data),
      ),
    );
    if (!mounted || picked == null) {
      return;
    }
    if (picked.isEmpty) {
      await _openUngrouped();
      return;
    }
    await _openTheme(picked);
  }

  Future<void> _openUngrouped() async {
    final data = _data;
    if (data == null) {
      return;
    }
    final points = data.ungroupedIn(monthKey: _month, tag: _tag);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (sheetContext) => _ThemeDetailSheet(
        title: _l10n.cognitiveMapUngrouped,
        subtitle: _l10n.cognitiveMapUngroupedHint,
        keywords: const <String>[],
        points: points,
        representativeIds: const <String>[],
        loadNotes: _loadNotes,
        onOpenNote: (note) {
          Navigator.of(sheetContext).pop();
          widget.onOpenNote(note);
        },
      ),
    );
  }

  String _scopeLabel(CognitiveMapData data) {
    final l10n = _l10n;
    final month = _month;
    final parts = <String>[
      if (month != null) _monthLabel(month) else l10n.cognitiveMapAllTime,
      if (_tag case final tag?) '#$tag',
    ];
    return parts.join(' · ');
  }

  String _monthLabel(String key) {
    final parts = key.split('-');
    if (parts.length != 2) {
      return key;
    }
    final year = parts[0];
    final month = int.tryParse(parts[1]);
    if (month == null || month < 1 || month > 12) {
      return key;
    }
    if (_isZh) {
      return '$year年$month月';
    }
    const names = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${names[month - 1]} $year';
  }

  String _dayLabel(DateTime time) {
    final local = time.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '${local.year}-$month-$day';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final paper = CognitiveMapCanvas.paperColor(theme);
    final state = _state;
    final data = state?.data;
    return Scaffold(
      backgroundColor: paper,
      appBar: AppBar(
        backgroundColor: paper,
        scrolledUnderElevation: 0,
        centerTitle: true,
        leading: IconButton(
          tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
          onPressed: _close,
          icon: const Icon(Icons.close_rounded),
        ),
        title: Text(
          _l10n.cognitiveMap,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          if (state?.isBuilding ?? false)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: Center(
                child: SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else
            IconButton(
              tooltip: _l10n.cognitiveMapRefresh,
              onPressed: data == null ? null : _refresh,
              icon: const Icon(Icons.refresh_rounded),
            ),
          IconButton(
            tooltip: _l10n.cognitiveMapThemes,
            onPressed: data == null ? null : _openThemeList,
            icon: const Icon(Icons.format_list_bulleted_rounded),
          ),
        ],
      ),
      body: SafeArea(top: false, child: _body(state)),
    );
  }

  Widget _body(CognitiveMapState? state) {
    if (state == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final data = state.data;
    if (data == null) {
      return switch (state.status) {
        CognitiveMapStatus.emptyLibrary => _emptyLibrary(),
        CognitiveMapStatus.failed => _failed(state),
        _ => _building(state),
      };
    }
    if (data.isEmpty) {
      return _emptyLibrary();
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        CognitiveMapCanvas(
          data: data,
          monthKey: _month,
          tag: _tag,
          selectedThemeId: _themeId,
          hiddenNoteIds: _hidden,
          controller: _canvas,
          semanticsLabel: _l10n.cognitiveMapSemantics(
            data.themesIn(monthKey: _month, tag: _tag).length,
            data.countIn(monthKey: _month, tag: _tag),
          ),
          onSelectTheme: _openTheme,
          onSelectNote: (id) => unawaited(_openNote(id)),
        ),
        Positioned(
          left: 12,
          right: 12,
          top: 8,
          child: _FilterBar(
            monthLabel: _month == null ? null : _monthLabel(_month!),
            tag: _tag,
            count: data.countIn(monthKey: _month, tag: _tag),
            onClearMonth: _month == null
                ? null
                : () => setState(() => _month = null),
            onClearTag: _tag == null ? null : () => setState(() => _tag = null),
            onPickTag: () => _pickTag(data),
          ),
        ),
        if (state.status == CognitiveMapStatus.failed)
          Positioned(
            left: 12,
            right: 12,
            top: 64,
            child: _Notice(
              text: _l10n.cognitiveMapRefreshFailed,
              action: _l10n.cognitiveMapRetry,
              onPressed: _refresh,
            ),
          ),
        Positioned(
          right: 12,
          bottom: 92,
          child: _ZoomControls(
            controller: _canvas,
            onOverview: _canvas.resetViewport,
            zoomInLabel: _l10n.cognitiveMapZoomIn,
            zoomOutLabel: _l10n.cognitiveMapZoomOut,
            overviewLabel: _l10n.cognitiveMapOverview,
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _MonthStrip(
            months: data.months,
            selected: _month,
            allLabel: _l10n.cognitiveMapAllTime,
            labelOf: _monthLabel,
            onSelect: (month) => setState(() => _month = month),
          ),
        ),
        if (_month != null && data.countIn(monthKey: _month, tag: _tag) == 0)
          Positioned(
            left: 12,
            right: 12,
            bottom: 76,
            child: _Notice(
              text: _l10n.cognitiveMapEmptyMonth,
              action: _l10n.cognitiveMapClearFilter,
              onPressed: () => setState(() => _month = null),
            ),
          ),
      ],
    );
  }

  Widget _building(CognitiveMapState state) {
    final stage = switch (state.stage) {
      CognitiveMapStage.collecting => _l10n.cognitiveMapStageCollecting,
      CognitiveMapStage.comparing => _l10n.cognitiveMapStageComparing,
      CognitiveMapStage.grouping => _l10n.cognitiveMapStageGrouping,
      CognitiveMapStage.layout => _l10n.cognitiveMapStageLayout,
      null => null,
    };
    final progress = state.progress;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _l10n.cognitiveMapBuilding,
              textAlign: TextAlign.center,
              style: AppTextStyles.custom(
                context,
                16,
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
            if (stage != null) ...[
              const SizedBox(height: 8),
              Text(
                stage,
                textAlign: TextAlign.center,
                style: AppTextStyles.bodyMedium(
                  context,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 20),
            SizedBox(
              width: 180,
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 3,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            if (progress != null) ...[
              const SizedBox(height: 10),
              Text(
                '${(progress * 100).round()}%',
                style: AppTextStyles.caption(
                  context,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _emptyLibrary() {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.bubble_chart_outlined,
              size: 40,
              color: colors.onSurfaceVariant.withValues(alpha: 0.6),
            ),
            const SizedBox(height: 14),
            Text(
              _l10n.cognitiveMapEmptyLibrary,
              textAlign: TextAlign.center,
              style: AppTextStyles.custom(
                context,
                15,
                fontWeight: FontWeight.w600,
                color: colors.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _l10n.cognitiveMapEmptyLibraryHint,
              textAlign: TextAlign.center,
              style: AppTextStyles.bodyMedium(
                context,
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _failed(CognitiveMapState state) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _l10n.cognitiveMapFailed,
              textAlign: TextAlign.center,
              style: AppTextStyles.custom(
                context,
                15,
                fontWeight: FontWeight.w600,
                color: colors.onSurface,
              ),
            ),
            if (state.message case final message?) ...[
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: AppTextStyles.caption(
                  context,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.tonal(
              onPressed: _refresh,
              child: Text(_l10n.cognitiveMapRetry),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickTag(CognitiveMapData data) async {
    final tags = data.tags;
    if (tags.isEmpty) {
      return;
    }
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (sheetContext) {
        final l10n = AppLocalizationsSimple.of(sheetContext) ??
            AppLocalizationsSimple(Localizations.localeOf(sheetContext));
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.7,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  l10n.cognitiveMapTagFilter,
                  style: AppTextStyles.custom(
                    sheetContext,
                    15,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(sheetContext).colorScheme.onSurface,
                  ),
                ),
              ),
              _TagRow(
                label: l10n.cognitiveMapAllTags,
                selected: _tag == null,
                onTap: () => Navigator.of(sheetContext).pop(''),
              ),
              for (final tag in tags)
                _TagRow(
                  label: '#$tag',
                  selected: _tag == tag,
                  onTap: () => Navigator.of(sheetContext).pop(tag),
                ),
            ],
          ),
        );
      },
    );
    if (!mounted || picked == null) {
      return;
    }
    setState(() => _tag = picked.isEmpty ? null : picked);
  }

  /// 供主题列表与主题详情复用的日期文案。
  String dayLabel(DateTime time) => _dayLabel(time);
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.count,
    required this.onPickTag,
    this.monthLabel,
    this.tag,
    this.onClearMonth,
    this.onClearTag,
  });

  final String? monthLabel;
  final String? tag;
  final int count;
  final VoidCallback onPickTag;
  final VoidCallback? onClearMonth;
  final VoidCallback? onClearTag;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        _Pill(
          label: monthLabel ?? l10n.cognitiveMapAllTime,
          icon: Icons.calendar_today_rounded,
          selected: monthLabel != null,
          onTap: onClearMonth,
        ),
        const SizedBox(width: 8),
        _Pill(
          label: tag == null ? l10n.cognitiveMapTagFilter : '#$tag',
          icon: Icons.sell_outlined,
          selected: tag != null,
          onTap: onPickTag,
        ),
        const Spacer(),
        Text(
          l10n.cognitiveMapNoteCount(count),
          style: AppTextStyles.caption(
            context,
            color: colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    required this.icon,
    required this.selected,
    this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = selected ? colors.primary : colors.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected
            ? colors.primary.withValues(alpha: 0.12)
            : colors.surface.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: foreground),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: AppTextStyles.caption(
                    context,
                    color: foreground,
                  ).copyWith(fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ZoomControls extends StatelessWidget {
  const _ZoomControls({
    required this.controller,
    required this.onOverview,
    required this.zoomInLabel,
    required this.zoomOutLabel,
    required this.overviewLabel,
  });

  final CognitiveMapController controller;
  final VoidCallback onOverview;
  final String zoomInLabel;
  final String zoomOutLabel;
  final String overviewLabel;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface.withValues(alpha: 0.86),
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: zoomInLabel,
              onPressed: () => controller.zoomBy(1.35),
              icon: const Icon(Icons.add_rounded, size: 20),
            ),
            IconButton(
              tooltip: zoomOutLabel,
              onPressed: () => controller.zoomBy(1 / 1.35),
              icon: const Icon(Icons.remove_rounded, size: 20),
            ),
            IconButton(
              tooltip: overviewLabel,
              onPressed: onOverview,
              icon: const Icon(Icons.center_focus_strong_rounded, size: 20),
            ),
          ],
        ),
      ),
    );
  }
}

class _MonthStrip extends StatelessWidget {
  const _MonthStrip({
    required this.months,
    required this.selected,
    required this.allLabel,
    required this.labelOf,
    required this.onSelect,
  });

  final List<String> months;
  final String? selected;
  final String allLabel;
  final String Function(String key) labelOf;
  final ValueChanged<String?> onSelect;

  @override
  Widget build(BuildContext context) {
    final paper = CognitiveMapCanvas.paperColor(Theme.of(context));
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [paper.withValues(alpha: 0), paper],
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 18, 12, 12),
        child: Row(
          children: [
            _MonthChip(
              label: allLabel,
              selected: selected == null,
              onTap: () => onSelect(null),
            ),
            for (final month in months) ...[
              const SizedBox(width: 8),
              _MonthChip(
                label: labelOf(month),
                selected: selected == month,
                onTap: () => onSelect(month),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MonthChip extends StatelessWidget {
  const _MonthChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected
            ? colors.primary
            : colors.surface.withValues(alpha: 0.86),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Text(
              label,
              style: AppTextStyles.caption(
                context,
                color: selected ? colors.onPrimary : colors.onSurfaceVariant,
              ).copyWith(fontWeight: FontWeight.w500),
            ),
          ),
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    required this.text,
    required this.action,
    required this.onPressed,
  });

  final String text;
  final String action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface.withValues(alpha: 0.94),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
        child: Row(
          children: [
            Flexible(
              child: Text(
                text,
                style: AppTextStyles.caption(
                  context,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
            TextButton(onPressed: onPressed, child: Text(action)),
          ],
        ),
      ),
    );
  }
}

class _TagRow extends StatelessWidget {
  const _TagRow({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      title: Text(
        label,
        style: AppTextStyles.bodyMedium(
          context,
          color: selected ? colors.primary : colors.onSurface,
        ),
      ),
      trailing: selected
          ? Icon(Icons.check_rounded, size: 18, color: colors.primary)
          : null,
      onTap: onTap,
    );
  }
}

class _ThemeListSheet extends StatelessWidget {
  const _ThemeListSheet({
    required this.themes,
    required this.counts,
    required this.ungroupedCount,
    required this.totalCount,
    required this.scopeLabel,
  });

  final List<CognitiveMapTheme> themes;
  final Map<String?, int> counts;
  final int ungroupedCount;
  final int totalCount;
  final String scopeLabel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    final colors = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.78,
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Text(
              l10n.cognitiveMapThemes,
              style: AppTextStyles.custom(
                context,
                17,
                fontWeight: FontWeight.w600,
                color: colors.onSurface,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Text(
              '$scopeLabel · ${l10n.cognitiveMapNoteCount(totalCount)}',
              style: AppTextStyles.caption(
                context,
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          if (themes.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              child: Text(
                l10n.cognitiveMapNoNotesInRange,
                style: AppTextStyles.bodyMedium(
                  context,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          for (final theme in themes)
            ListTile(
              title: Text(
                theme.title,
                style: AppTextStyles.bodyMedium(context, color: colors.onSurface),
              ),
              subtitle: theme.keywords.isEmpty
                  ? null
                  : Text(
                      theme.keywords.take(4).join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.caption(
                        context,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
              trailing: Text(
                '${counts[theme.id] ?? 0}',
                style: AppTextStyles.caption(
                  context,
                  color: colors.onSurfaceVariant,
                ),
              ),
              onTap: () => Navigator.of(context).pop(theme.id),
            ),
          if (ungroupedCount > 0) ...[
            Divider(height: 24, color: colors.outlineVariant),
            ListTile(
              leading: Icon(
                Icons.scatter_plot_outlined,
                size: 20,
                color: colors.onSurfaceVariant,
              ),
              title: Text(
                l10n.cognitiveMapUngrouped,
                style: AppTextStyles.bodyMedium(
                  context,
                  color: colors.onSurfaceVariant,
                ),
              ),
              trailing: Text(
                '$ungroupedCount',
                style: AppTextStyles.caption(
                  context,
                  color: colors.onSurfaceVariant,
                ),
              ),
              onTap: () => Navigator.of(context).pop(''),
            ),
          ],
        ],
      ),
    );
  }
}

class _ThemeDetailSheet extends StatefulWidget {
  const _ThemeDetailSheet({
    required this.title,
    required this.keywords,
    required this.points,
    required this.representativeIds,
    required this.loadNotes,
    required this.onOpenNote,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final List<String> keywords;
  final List<CognitiveMapPoint> points;
  final List<String> representativeIds;
  final Future<Map<String, Note>> Function(Iterable<String> ids) loadNotes;
  final ValueChanged<Note> onOpenNote;

  @override
  State<_ThemeDetailSheet> createState() => _ThemeDetailSheetState();
}

class _ThemeDetailSheetState extends State<_ThemeDetailSheet> {
  final _notes = <String, Note>{};
  var _loading = true;
  var _byTime = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final loaded = await widget.loadNotes(
      widget.points.map((point) => point.noteId),
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _notes
        ..clear()
        ..addAll(loaded);
      _loading = false;
    });
  }

  List<Note> get _ordered {
    final notes = _notes.values.toList(growable: false);
    final rank = <String, int>{
      for (var i = 0; i < widget.representativeIds.length; i++)
        widget.representativeIds[i]: i,
    };
    final sorted = notes.toList(growable: false);
    sorted.sort((left, right) {
      if (!_byTime) {
        final byRank =
            (rank[left.id] ?? 1 << 20).compareTo(rank[right.id] ?? 1 << 20);
        if (byRank != 0) {
          return byRank;
        }
      }
      return right.createdAt.compareTo(left.createdAt);
    });
    return sorted;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    final colors = Theme.of(context).colorScheme;
    final notes = _ordered;
    final total = widget.points.length;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.78,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 2),
            child: Text(
              widget.title,
              style: AppTextStyles.custom(
                context,
                18,
                fontWeight: FontWeight.w600,
                color: colors.onSurface,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Text(
              widget.subtitle ?? l10n.cognitiveMapThemeRange(total),
              style: AppTextStyles.caption(
                context,
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          if (widget.keywords.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final keyword in widget.keywords.take(8))
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.primary.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        child: Text(
                          keyword,
                          style: AppTextStyles.caption(
                            context,
                            color: colors.primary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
            child: Row(
              children: [
                _SheetTab(
                  label: l10n.cognitiveMapRepresentative,
                  selected: !_byTime,
                  onTap: () => setState(() => _byTime = false),
                ),
                const SizedBox(width: 4),
                _SheetTab(
                  label: l10n.cognitiveMapBrowseByTime,
                  selected: _byTime,
                  onTap: () => setState(() => _byTime = true),
                ),
              ],
            ),
          ),
          Flexible(
            child: _loading
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(
                      child: SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                : notes.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
                        child: Text(
                          l10n.cognitiveMapNoNotesInRange,
                          style: AppTextStyles.bodyMedium(
                            context,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.only(bottom: 24),
                        itemCount: notes.length,
                        separatorBuilder: (context, index) => Divider(
                          height: 1,
                          indent: 20,
                          endIndent: 20,
                          color: colors.outlineVariant,
                        ),
                        itemBuilder: (context, index) {
                          final note = notes[index];
                          return _NoteRow(
                            note: note,
                            onTap: () => widget.onOpenNote(note),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

class _SheetTab extends StatelessWidget {
  const _SheetTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Text(
            label,
            style: AppTextStyles.caption(
              context,
              color: selected ? colors.primary : colors.onSurfaceVariant,
            ).copyWith(
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }
}

class _NoteRow extends StatelessWidget {
  const _NoteRow({required this.note, required this.onTap});

  final Note note;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = note.content
        .replaceAll(RegExp(r'[#>*`\-\[\]()!]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final preview = text.length > 90 ? '${text.substring(0, 90)}…' : text;
    final local = note.createdAt.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              preview.isEmpty
                  ? AppLocalizationsSimple.of(context)?.cognitiveMapEmptyNote ??
                      '（没有正文）'
                  : preview,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.bodyMedium(
                context,
                color: colors.onSurface,
              ).copyWith(height: 1.45),
            ),
            const SizedBox(height: 6),
            Text(
              '${local.year}-$month-$day',
              style: AppTextStyles.caption(
                context,
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
