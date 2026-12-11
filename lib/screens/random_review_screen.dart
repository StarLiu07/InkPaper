import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/preferences_service.dart';
import 'package:inkpaper/services/random_review_selector_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/pull_refresh_physics.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/utils/tag_input_helper.dart';
import 'package:inkpaper/utils/tag_utils.dart' as tag_utils;
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/note_actions_ui.dart';
import 'package:inkpaper/widgets/note_card.dart';
import 'package:inkpaper/widgets/note_editor_page.dart';
import 'package:inkpaper/widgets/on_this_day_card.dart';
import 'package:inkpaper/widgets/sidebar.dart';
import 'package:inkpaper/widgets/slide_out_row.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

/// 玻璃弹窗外壳自带带底色的 DecoratedBox：内部的 ListTile / InkWell 需要
/// 一个更近的 Material 才能绘制水波纹，所以在内容根上铺一层透明 Material。
Widget _sheetMaterial(Widget child) =>
    Material(type: MaterialType.transparency, child: child);

class RandomReviewScreen extends StatefulWidget {
  const RandomReviewScreen({super.key});

  @override
  State<RandomReviewScreen> createState() => _RandomReviewScreenState();
}

class _RandomReviewScreenState extends State<RandomReviewScreen> {
  final Random _random = Random();

  List<Note> _reviewNotes = [];

  /// 正在播放退场动效的行：确认删除后先滑出去，播完再真删。
  final Set<String> _leavingNoteIds = <String>{};
  final Map<String, Completer<void>> _noteExitCompleters =
      <String, Completer<void>>{};

  /// 往年同月同日的笔记，作为信息流顶部的「那年今日」卡片（与首页同款）。
  List<Note> _onThisDayNotes = const <Note>[];
  bool _onThisDayDismissed = false;

  // 回顾设置
  //
  // 时间范围只有 7 / 30 / 180 / 365 四档加自定义（自定义走日期区间选择器）。
  // 默认 365 天：早先默认 30 天，一个月里能抽的就那么几十条，翻两批之后
  // 用户看到的全是最近写的，会觉得「随机根本没随机」。选过的值会持久化，
  // 下次进来不再退回默认。
  int _reviewDays = 365;

  /// 自定义区间（含首尾两天）；非空时优先于 [_reviewDays]。
  DateTimeRange? _customRange;

  /// 每批条数。随机回顾现在是信息流：一屏一批 N 条，下拉换下一批。
  int _reviewCount = 5;

  final Set<String> _selectedTags = <String>{}; // 选中的标签集合

  @override
  void initState() {
    super.initState();

    // 先把上次的回顾设置读回来，再抽第一批——顺序反了会先按默认 30 天
    // 抽一批，紧接着又换掉，用户会看到内容闪一下。
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _loadReviewSettings();
      if (!mounted) {
        return;
      }
      await _loadReviewNotes();
    });
  }

  /// 读回上次保存的回顾设置（时间范围 / 条数 / 标签 / 自定义区间）。
  Future<void> _loadReviewSettings() async {
    final settings = await PreferencesService().getRandomReviewSettings();
    if (!mounted) {
      return;
    }
    final start = settings.customStart;
    final end = settings.customEnd;
    setState(() {
      _reviewDays = settings.days;
      _reviewCount = settings.count;
      _selectedTags
        ..clear()
        ..addAll(settings.tags);
      _customRange = (start != null && end != null)
          ? DateTimeRange(start: start, end: end)
          : null;
    });
  }

  /// 选择即保存。
  ///
  /// 写盘只是副作用，失败不该拦住面板交互，所以不 await；下一批抽取用的
  /// 是内存里的当前值，不受写盘快慢影响。
  void _persistReviewSettings() {
    unawaited(
      PreferencesService().saveRandomReviewSettings(
        days: _reviewDays,
        count: _reviewCount,
        tags: _selectedTags.toList(),
        customStart: _customRange?.start,
        customEnd: _customRange?.end,
      ),
    );
  }

  // 加载回顾笔记
  //
  // [excludeIds] 非空时是「换一批」：这批刚看过的先排掉再抽。
  Future<void> _loadReviewNotes({
    Set<String> excludeIds = const <String>{},
  }) async {
    final appProvider = Provider.of<AppProvider>(context, listen: false);

    // 必须查库拿全量。
    //
    // 首页的 appProvider.notes 是 50 条一页的**分页缓存**，没滑到过的老笔记
    // 根本不在内存里；只从它里面抽，「时间范围 365 天」和「全部」没区别，
    // 抽出来的永远是最近那一批——用户反馈的「怎么看都是最近的」就是这个。
    // active_notes 视图已排除软删，这里再按 isNormal 去掉归档。
    List<Note> allNotes;
    try {
      allNotes = (await appProvider.databaseService.getNotes())
          .where((note) => note.isNormal)
          .toList();
    } on Object catch (e) {
      debugPrint('RandomReview: 全量查询失败，退回已加载的缓存: $e');
      allNotes = appProvider.notes;
    }

    // 🕰️ 往年同月同日的笔记：独立成顶部的「那年今日」卡片，不占用本批名额
    var onThisDayNotes = const <Note>[];
    try {
      onThisDayNotes = await appProvider.loadNotesOnThisDay();
    } on Object catch (e) {
      debugPrint('RandomReview: 加载那年今日失败: $e');
    }
    if (!mounted) {
      return;
    }

    final customRange = _customRange;
    final selectedNotes = RandomReviewSelectorService.select(
      notes: allNotes,
      reviewDays: _reviewDays,
      // 区间选择器给的是自然日，右边界要挪到次日 0 点，否则最后一天整天被排除
      customStart: customRange == null
          ? null
          : DateTime(
              customRange.start.year,
              customRange.start.month,
              customRange.start.day,
            ),
      customEnd: customRange == null
          ? null
          : DateTime(
              customRange.end.year,
              customRange.end.month,
              customRange.end.day + 1,
            ),
      reviewCount: _reviewCount,
      selectedTags: _selectedTags,
      excludeIds: excludeIds,
      random: _random,
    );

    setState(() {
      _reviewNotes = selectedNotes;
      _onThisDayNotes = onThisDayNotes;
    });
  }

  /// 换一批：整批换掉（下拉刷新与 AppBar 的「换一批」共用同一条路径）
  Future<void> _shuffleBatch() {
    return _loadReviewNotes(
      excludeIds: _reviewNotes.map((note) => note.id).toSet(),
    );
  }

  void _dismissOnThisDay() {
    setState(() {
      _onThisDayDismissed = true;
    });
  }

  /// 播放一行的退场动效，等播完（或 400ms 兜底）再返回。
  Future<void> _playNoteExit(String noteId) {
    if (!mounted) {
      return Future<void>.value();
    }
    final completer = Completer<void>();
    setState(() {
      _leavingNoteIds.add(noteId);
      _noteExitCompleters[noteId] = completer;
    });
    return completer.future.timeout(
      const Duration(milliseconds: 400),
      onTimeout: () {},
    );
  }

  void _handleNoteExitFinished(String noteId) {
    _noteExitCompleters.remove(noteId)?.complete();
  }

  /// 把某条笔记在 provider 里的最新对象换回本批。
  ///
  /// 本批存的是抽签那一刻的 Note 快照，编辑、置顶、勾待办之后 provider 里
  /// 已经是新对象了，不换回来卡片会一直显示旧内容。
  void _syncNoteFromProvider(String id) {
    if (!mounted) {
      return;
    }
    final batchIndex = _reviewNotes.indexWhere((note) => note.id == id);
    if (batchIndex == -1) {
      return;
    }
    final provider = Provider.of<AppProvider>(context, listen: false);
    final freshIndex = provider.notes.indexWhere((note) => note.id == id);
    if (freshIndex == -1) {
      return;
    }
    final fresh = provider.notes[freshIndex];
    setState(() {
      _reviewNotes[batchIndex] = fresh;
    });
  }

  /// 批次操作条：时间范围、标签两个筛选胶囊 + 「换一批」主按钮。
  ///
  /// 三件共用同一层 [GlassLayerScope]：一次背景采样，悬停 / 按下时不会各自
  /// 重读整屏。换一批与下拉刷新走同一条 `_shuffleBatch`。
  Widget _buildBatchHeader(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
      child: GlassLayerScope(
        floating: true,
        child: Row(
          children: [
            GlassPill(
              inExistingLayer: true,
              icon: Icons.calendar_today_rounded,
              label: _timeRangeLabel(),
              onTap: _showSettingsDialog,
            ),
            const SizedBox(width: 8),
            GlassPill(
              inExistingLayer: true,
              icon: Icons.sell_outlined,
              label: _selectedTags.isEmpty
                  ? (l10n?.all ?? '全部')
                  : (l10n?.tagsCountFormatted(_selectedTags.length) ?? ''),
              selected: _selectedTags.isNotEmpty,
              onTap: _showSettingsDialog,
            ),
            const Spacer(),
            GlassPrimaryButton(
              label: '换一批',
              icon: Icons.shuffle_rounded,
              onPressed: () => unawaited(_shuffleBatch()),
            ),
          ],
        ),
      ),
    );
  }

  /// 设置页的标签清单。
  ///
  /// 两个来源取并集：库里的 `tags` 字段（Memos 同步过来的标签常常只存在
  /// 这里）和正文里的 `#标签`。只看正文会少一大截，用户会以为标签丢了。
  ///
  /// 排序直接用编辑器那套「最近 + 最常用」加权分（utils/tag_input_helper），
  /// 不另立一套字典序。
  List<String> _getRankedTags() {
    final notes = Provider.of<AppProvider>(context, listen: false).notes;
    final entries = <TagUsageEntry>[];
    for (final note in notes) {
      final tags = <String>{
        ...note.tags,
        ...tag_utils.extractTagsFromContent(note.content),
      };
      if (tags.isEmpty) {
        continue;
      }
      entries.add((tags: tags.toList(), updatedAt: note.updatedAt));
    }
    return rankTagsByUsage(notes: entries);
  }

  // 编辑已有笔记：走全屏编辑器，卡片只留给新建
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
          if (!mounted || !context.mounted) {
            return;
          }
          // 改完原地换掉这一条，不重新抽签：整批换掉会让用户刚写的
          // 那一段从眼前消失
          _syncNoteFromProvider(note.id);
        } on Object catch (e) {
          if (mounted && context.mounted) {
            SnackBarUtils.showError(
              context,
              '${AppLocalizationsSimple.of(context)?.updatingFailed ?? '更新失败'}: $e',
            );
          }
        }
      },
    );
  }

  // ── 回顾设置 ─────────────────────────────────────────────
  //
  // 选择即保存：没有「完成」按钮，改哪一项立刻生效，关掉面板时统一重算
  // 一批。这样用户不必猜「我改了到底存没存」。
  Future<void> _showSettingsDialog() async {
    final rankedTags = _getRankedTags();
    final searchController = TextEditingController();
    var searchText = '';

    await showGlassBottomSheet<void>(
      context: context,
      builder: (sheetContext) => _sheetMaterial(
        StatefulBuilder(
          builder: (context, setModalState) {
            final theme = Theme.of(context);
            final query = searchText.trim().toLowerCase();
            final visibleTags = query.isEmpty
                ? rankedTags
                : rankedTags
                    .where((tag) => tag.toLowerCase().contains(query))
                    .toList();

            // 立刻写回页面状态 + 刷新面板上的当前值
            void apply(VoidCallback change) {
              setState(change);
              setModalState(() {});
              _persistReviewSettings();
            }

            // 高度按内容走，最多占屏幕 82%：内容少的时候不要留一大片空白，
            // 标签一多再自己长到上限内滚动。键盘弹起时按 viewInsets 再收一收。
            return ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.82 -
                    MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          AppLocalizationsSimple.of(context)?.reviewSettings ??
                              '回顾设置',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: Text(
                            '选择即保存',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 12,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  PaperGroupContainer(
                    children: [
                      _buildSettingItem(
                        title: '时间范围',
                        trailing: _buildOptionPill(
                          _timeRangeLabel(),
                          () => _showTimeRangePicker(
                            (days, customRange) {
                              apply(() {
                                _reviewDays = days;
                                _customRange = customRange;
                              });
                            },
                          ),
                        ),
                      ),
                      _buildSettingItem(
                        title: '笔记数量',
                        trailing: _buildOptionPill(
                          '$_reviewCount '
                          '${AppLocalizationsSimple.of(context)?.noteUnit ?? '条'}',
                          () => _showCountPicker(
                            context,
                            _reviewCount,
                            (value) => apply(() => _reviewCount = value),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (rankedTags.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _selectedTags.isEmpty
                                ? '标签筛选 · 全部'
                                : '标签筛选 · 已选 ${_selectedTags.length} 个',
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.onSurface
                                  .withValues(alpha: 0.62),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        // 搜索框放在标签区右上角：标签一多就得靠它，
                        // 放在整页顶部会和「时间范围」抢注意力。
                        SizedBox(
                          width: 148,
                          height: 34,
                          child: TextField(
                            controller: searchController,
                            onChanged: (value) => setModalState(
                              () => searchText = value,
                            ),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontSize: 13,
                            ),
                            cursorColor: theme.colorScheme.primary,
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: '搜索标签',
                              hintStyle: theme.textTheme.bodySmall?.copyWith(
                                fontSize: 12.5,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                              prefixIcon: Icon(
                                Icons.search_rounded,
                                size: 16,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                              prefixIconConstraints: const BoxConstraints(
                                minWidth: 30,
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                vertical: 8,
                                horizontal: 8,
                              ),
                              filled: true,
                              fillColor: _searchFieldColor(theme),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(9),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    PaperSurfaceCard(
                      padding: const EdgeInsets.all(14),
                      child: visibleTags.isEmpty
                          ? Text(
                              '没有匹配的标签',
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: 13,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            )
                          : GlassLayerScope(
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final tag in visibleTags)
                                    _buildTagPill(
                                      tag: tag,
                                      selected: _selectedTags.contains(tag),
                                      onTap: () => apply(() {
                                        if (_selectedTags.contains(tag)) {
                                          _selectedTags.remove(tag);
                                        } else {
                                          _selectedTags.add(tag);
                                        }
                                      }),
                                    ),
                                ],
                              ),
                            ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );

    searchController.dispose();
    if (mounted) {
      await _loadReviewNotes();
    }
  }

  /// 搜索框的底色：纸面上的浅凹槽，不与纸卡抢层级。
  Color _searchFieldColor(ThemeData theme) {
    return theme.brightness == Brightness.dark
        ? AppTheme.darkSurfaceRaisedColor.withValues(alpha: 0.55)
        : AppTheme.surfaceSubtleColor;
  }

  /// 标签筛选胶囊：选中态走青瓷 tint + 对勾前置图标。
  Widget _buildTagPill({
    required String tag,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final accent = Theme.of(context).colorScheme.primary;
    return GlassPill(
      inExistingLayer: true,
      label: '#$tag',
      selected: selected,
      minHeight: 30,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      leading:
          selected ? Icon(Icons.check_rounded, size: 14, color: accent) : null,
      onTap: onTap,
    );
  }

  // 🔥 构建设置项
  Widget _buildSettingItem({
    required String title,
    required Widget trailing,
    String? subtitle,
    VoidCallback? onTap,
  }) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 13,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            trailing,
          ],
        ),
      ),
    );
  }

  // 🔥 构建选项胶囊
  Widget _buildOptionPill(String text, VoidCallback onTap) {
    final accent = Theme.of(context).colorScheme.primary;
    return GlassPill(
      label: text,
      minHeight: 32,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      onTap: onTap,
      trailing: Icon(Icons.chevron_right_rounded, size: 16, color: accent),
    );
  }

  /// 当前时间范围的展示文案：档位写「30 天」，自定义写「10.1 - 10.20」。
  String _timeRangeLabel() {
    final range = _customRange;
    if (range == null) {
      return '$_reviewDays 天';
    }
    final format = DateFormat('M.d');
    return '${format.format(range.start)} - ${format.format(range.end)}';
  }

  /// 时间范围选择：7 / 30 / 180 / 365 天 + 自定义（日期区间选择器）。
  Future<void> _showTimeRangePicker(
    void Function(int days, DateTimeRange? customRange) onSelect,
  ) async {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    const presets = <int>[7, 30, 180, 365];
    final currentIsCustom = _customRange != null;

    final choice = await showGlassBottomSheet<String>(
      context: context,
      builder: (sheetContext) => _sheetMaterial(
        SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                child: SizedBox(
                  width: double.infinity,
                  child: Text(
                    '时间范围',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: PaperGroupContainer(
                  children: [
                    for (final days in presets)
                      ListTile(
                        title: Text(
                          '$days 天',
                          style: TextStyle(
                            color: !currentIsCustom && days == _reviewDays
                                ? accent
                                : null,
                            fontWeight: !currentIsCustom && days == _reviewDays
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                        trailing: !currentIsCustom && days == _reviewDays
                            ? Icon(Icons.check_rounded, color: accent)
                            : null,
                        onTap: () => Navigator.pop(sheetContext, '$days'),
                      ),
                    ListTile(
                      title: Text(
                        '自定义',
                        style: TextStyle(
                          color: currentIsCustom ? accent : null,
                          fontWeight: currentIsCustom
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                      ),
                      subtitle: currentIsCustom
                          ? Text(
                              _timeRangeLabel(),
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: 12,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            )
                          : null,
                      trailing: currentIsCustom
                          ? Icon(Icons.check_rounded, color: accent)
                          : Icon(
                              Icons.chevron_right_rounded,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                      onTap: () => Navigator.pop(sheetContext, 'custom'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (!mounted || choice == null) {
      return;
    }

    if (choice == 'custom') {
      final now = DateTime.now();
      final picked = await showDateRangePicker(
        context: context,
        firstDate: DateTime(now.year - 5),
        lastDate: now,
        initialDateRange: _customRange ??
            DateTimeRange(
              start: now.subtract(const Duration(days: 30)),
              end: now,
            ),
        helpText: '选择回顾的时间范围',
        saveText: '确定',
        cancelText: '取消',
      );
      if (picked == null) {
        return;
      }
      onSelect(_reviewDays, picked);
      return;
    }

    onSelect(int.parse(choice), null);
  }

  // 🔥 显示数量选择器
  void _showCountPicker(
    BuildContext context,
    int currentValue,
    Function(int) onSelect,
  ) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final options = [1, 5, 10, 20, 30, 50, 100];

    showGlassBottomSheet<void>(
      context: context,
      builder: (sheetContext) => _sheetMaterial(
        SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * 0.6,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                child: Text(
                  AppLocalizationsSimple.of(sheetContext)?.reviewNotesCount ??
                      '选择笔记数量',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
              PaperGroupContainer(
                children: [
                  for (final count in options)
                    ListTile(
                      title: Text(
                        '$count '
                        '${AppLocalizationsSimple.of(sheetContext)?.noteUnit ?? '条'}',
                        style: TextStyle(
                          color: count == currentValue ? accent : null,
                          fontWeight: count == currentValue
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                      ),
                      trailing: count == currentValue
                          ? Icon(Icons.check_rounded, color: accent)
                          : null,
                      onTap: () {
                        onSelect(count);
                        Navigator.pop(sheetContext);
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context);
    final theme = Theme.of(context);

    return GlassScaffold(
      drawer: const Sidebar(),
      appBar: GlassScaffold.buildGlassAppBar(
        context,
        showMenuButton: true,
        title: l10n?.randomReviewTitle ?? '随机回顾',
        actions: [
          IconButton(
            tooltip: l10n?.reviewSettings ?? '回顾设置',
            onPressed: _showSettingsDialog,
            icon: const Icon(Icons.settings_outlined, size: 20),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Consumer<AppProvider>(
        builder: (context, appProvider, _) {
          if (appProvider.isLoading) {
            return const Center(
              child: CircularProgressIndicator(),
            );
          }

          final hasOnThisDay =
              !_onThisDayDismissed && _onThisDayNotes.isNotEmpty;

          if (_reviewNotes.isEmpty && !hasOnThisDay) {
            // 空态也要能下拉重试，所以不能直接给一个 Center
            return RefreshIndicator(
              onRefresh: _loadReviewNotes,
              color: theme.colorScheme.primary,
              child: LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  physics: const PullRefreshPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.event_note,
                            size: 80,
                            color: theme.colorScheme.onSurfaceVariant
                                .withValues(alpha: 0.35),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            l10n?.noNotesToReview ?? '没有可回顾的笔记',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontSize: 16,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          }

          // 信息流：和首页同一套卡片（NoteCard，12dp 圆角、左右 12、间距 8），
          // 一屏一批，下拉整批换。
          return RefreshIndicator(
            onRefresh: _shuffleBatch,
            color: theme.colorScheme.primary,
            child: ListView(
              physics: const PullRefreshPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              padding: const EdgeInsets.only(top: 4, bottom: 96),
              children: [
                if (_reviewNotes.isNotEmpty) _buildBatchHeader(context),
                if (hasOnThisDay)
                  OnThisDayCard(
                    notes: _onThisDayNotes,
                    onClose: _dismissOnThisDay,
                    onOpenNote: (note) => context.push('/note/${note.id}'),
                  ),
                for (final note in _reviewNotes)
                  SlideOutRow(
                    key: ValueKey('review_exit_${note.id}'),
                    leaving: _leavingNoteIds.contains(note.id),
                    onExited: () => _handleNoteExitFinished(note.id),
                    child: NoteCard(
                      key: ValueKey('review_${note.id}'),
                      note: note,
                      playDeleteExit: () => _playNoteExit(note.id),
                      onEdit: () => _showEditNoteForm(note),
                      // 卡片内的编辑/置顶不重新抽签，只把这一个对象换成新的，
                      // 否则刚改完的内容会被下一批顶掉
                      onNoteUpdated: () => _syncNoteFromProvider(note.id),
                      onDelete: () {
                        // 与首页、详情页同一条删除路径：二次确认 + 行退出
                        NoteActionsUi.deleteNote(
                          context: context,
                          note: note,
                          playExit: () => _playNoteExit(note.id),
                          onDeleted: () {
                            setState(() {
                              _reviewNotes.removeWhere((n) => n.id == note.id);
                              _leavingNoteIds.remove(note.id);
                              _noteExitCompleters.remove(note.id)?.complete();
                            });
                          },
                        );
                      },
                      onPin: () async {
                        final willPin = !note.isPinned;
                        await appProvider.togglePinStatus(note);
                        _syncNoteFromProvider(note.id);
                        if (!context.mounted) {
                          return;
                        }
                        SnackBarUtils.showSuccess(
                          context,
                          willPin
                              ? (AppLocalizationsSimple.of(context)?.pinned ??
                                  '已置顶')
                              : (AppLocalizationsSimple.of(context)?.unpinned ??
                                  '已取消置顶'),
                        );
                      },
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
