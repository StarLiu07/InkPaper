import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/preferences_service.dart';
import 'package:inkpaper/services/random_review_selector_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/utils/tag_input_helper.dart';
import 'package:inkpaper/utils/tag_utils.dart' as tag_utils;
import 'package:inkpaper/utils/text_style_helper.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/note_actions_ui.dart';
import 'package:inkpaper/widgets/note_editor_page.dart';
import 'package:inkpaper/widgets/on_this_day_card.dart';
import 'package:inkpaper/widgets/random_review_card_deck.dart';
import 'package:inkpaper/widgets/sidebar.dart';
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

  /// 每次抽签自增。较慢的旧请求回来后发现编号已经变了，就不能再覆盖新
  /// 设置/新批次的结果；页面销毁后同样靠 [mounted] 拦住 setState。
  int _reviewLoadRequestId = 0;

  /// 牌堆的下标与切卡动画由控制器统一管理：底部按钮与手势共用一条路径。
  final RandomReviewDeckController _deckController =
      RandomReviewDeckController();

  /// 往年同月同日的笔记，收在牌堆上方的「那年今日」紧凑横条里。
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

  /// 每批条数。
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

  @override
  void dispose() {
    _deckController.dispose();
    super.dispose();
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
    final requestId = ++_reviewLoadRequestId;

    // 先把这批抽签用的设置快照下来：加载途中用户在设置面板里改了时间范围
    // 或标签，新请求会拿到自己的快照并按 requestId 抢占，旧请求回来时不再
    // 用新设置去解释旧候选。
    final reviewDays = _reviewDays;
    final reviewCount = _reviewCount;
    final selectedTags = Set<String>.of(_selectedTags);
    final customRange = _customRange;
    final customStart = customRange == null
        ? null
        : DateTime(
            customRange.start.year,
            customRange.start.month,
            customRange.start.day,
          );
    // 区间选择器给的是自然日，右边界要挪到次日 0 点，否则最后一天整天被排除
    final customEnd = customRange == null
        ? null
        : DateTime(
            customRange.end.year,
            customRange.end.month,
            customRange.end.day + 1,
          );
    final random = _random;

    // 「那年今日」是独立 I/O，和候选抽签并发跑；它有自己的缓存，失败时
    // 空横条不影响本批。
    final onThisDayFuture = _loadOnThisDayNotes(appProvider);

    // 必须查库拿全量。
    //
    // 首页的 appProvider.notes 是 50 条一页的**分页缓存**，没滑到过的老笔记
    // 根本不在内存里；只从它里面抽，「时间范围 365 天」和「全部」没区别，
    // 抽出来的永远是最近那一批——用户反馈的「怎么看都是最近的」就是这个。
    //
    // 但整库构造 Note 只是为了抽 1~50 张：这里先读窄列候选（id / displayTime，
    // 标签筛选时再加正文与 tags），抽中后按 id 回库还原完整笔记。
    List<Note> selectedNotes;
    try {
      final candidates =
          await appProvider.databaseService.getRandomReviewCandidates(
        includeTagFields: selectedTags.isNotEmpty,
      );
      final picked =
          RandomReviewSelectorService.selectWhere<RandomReviewCandidate>(
        notes: candidates,
        idOf: (candidate) => candidate.id,
        displayTimeOf: (candidate) => candidate.displayTime,
        // 真库候选已把正文 #标签并入 tags（正文不回传）；假库/旧候选
        // 若带 content，选择器仍按原来的「存储标签 ∪ 正文标签」口径补扫。
        contentOf: (candidate) => candidate.content ?? '',
        tagsOf: (candidate) => candidate.tags,
        reviewDays: reviewDays,
        customStart: customStart,
        customEnd: customEnd,
        reviewCount: reviewCount,
        selectedTags: selectedTags,
        excludeIds: excludeIds,
        random: random,
      );
      final hydrated = await appProvider.databaseService.getNotesByIds(
        picked.map((candidate) => candidate.id),
      );
      final byId = <String, Note>{for (final note in hydrated) note.id: note};
      selectedNotes = <Note>[];
      for (final candidate in picked) {
        final note = byId[candidate.id];
        if (note != null) {
          selectedNotes.add(note);
        }
      }
    } on Object catch (e) {
      debugPrint('RandomReview: 候选查询失败，退回已加载的缓存: $e');
      // 库挂了时退回首页缓存；口径与改造前一致（这里不再额外筛归档）。
      selectedNotes = RandomReviewSelectorService.select(
        notes: appProvider.notes,
        reviewDays: reviewDays,
        customStart: customStart,
        customEnd: customEnd,
        reviewCount: reviewCount,
        selectedTags: selectedTags,
        excludeIds: excludeIds,
        random: random,
      );
    }

    final onThisDayNotes = await onThisDayFuture;
    if (!mounted || requestId != _reviewLoadRequestId) {
      return;
    }

    setState(() {
      _reviewNotes = selectedNotes;
      _onThisDayNotes = onThisDayNotes;
      // 新一批从第一张开始：下标与条数在这里一起归位，页面不再事后问
      // 牌堆控制器要长度。
      _deckController.syncBatch(length: selectedNotes.length, index: 0);
    });
    // 清掉上一批没播完的切卡动画。
    _deckController.reset();
  }

  Future<List<Note>> _loadOnThisDayNotes(AppProvider appProvider) async {
    try {
      return await appProvider.loadNotesOnThisDay();
    } on Object catch (e) {
      debugPrint('RandomReview: 加载那年今日失败: $e');
      return const <Note>[];
    }
  }

  /// 换一批：整批换掉（AppBar 的「换一批」、空态与完成态共用同一条路径）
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

  /// 打开详情；回来时同步一次，详情页里改过的内容立即反映到卡片上。
  Future<void> _openNote(Note note) async {
    await context.push('/note/${Uri.encodeComponent(note.id)}');
    if (!mounted) {
      return;
    }
    _syncNoteFromProvider(note.id);
  }

  /// 更多菜单里的删除：与首页、详情页同一条路径（二次确认 + 落库 + 撤销）。
  void _handleDeleteNote(Note note) {
    NoteActionsUi.deleteNote(
      context: context,
      note: note,
      onDeleted: () {
        if (!mounted) {
          return;
        }
        setState(() {
          final removedAt = _reviewNotes.indexWhere(
            (item) => item.id == note.id,
          );
          if (removedAt == -1) {
            return;
          }
          _reviewNotes.removeAt(removedAt);
          // 删的是当前张：下标留在原位；删的是更靠前的张：下标前移，用户
          // 看到的还是同一张。删掉最后一张时下标会等于新条数（完成态），
          // 由 `syncBatch` 统一夹紧——绝不让下标先跑在条数前面。
          final current = _deckController.index;
          _deckController.syncBatch(
            length: _reviewNotes.length,
            index: removedAt < current ? current - 1 : current,
          );
        });
      },
    );
  }

  /// 勾选待办：牌堆负责算新正文，这里只负责落库并把快照换新。
  Future<void> _handleToggleTodo(Note note, String newContent) async {
    final appProvider = Provider.of<AppProvider>(context, listen: false);
    final ok = await appProvider.updateNote(note, newContent);
    if (!mounted) {
      return;
    }
    if (!ok) {
      SnackBarUtils.showError(
        context,
        AppLocalizationsSimple.of(context)?.updateFailed ?? '更新失败',
      );
      return;
    }
    final normalized = newContent.trimRight();
    setState(() {
      final index = _reviewNotes.indexWhere((item) => item.id == note.id);
      if (index != -1) {
        _reviewNotes[index] = _reviewNotes[index].copyWith(
          content: normalized,
          updatedAt: DateTime.now(),
          tags: tag_utils.extractTagsFromContent(normalized),
          isSynced: false,
        );
      }
    });
    _syncNoteFromProvider(note.id);
  }

  /// 切换当前卡的置顶状态。
  Future<void> _togglePin(Note note) async {
    final willPin = !note.isPinned;
    final appProvider = Provider.of<AppProvider>(context, listen: false);
    await appProvider.togglePinStatus(note);
    if (!mounted) {
      return;
    }
    _syncNoteFromProvider(note.id);
    // 分页缓存外的老笔记不在 provider.notes 里，同步不到就就地更新快照。
    final index = _reviewNotes.indexWhere((item) => item.id == note.id);
    if (index != -1 && _reviewNotes[index].isPinned != willPin) {
      setState(() {
        _reviewNotes[index] = _reviewNotes[index].copyWith(
          isPinned: willPin,
          updatedAt: DateTime.now(),
        );
      });
    }
    SnackBarUtils.showSuccess(context, willPin ? '已置顶' : '已取消置顶');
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

  /// 「那年今日」横条：点击弹出底部弹窗，沿用 OnThisDayCard 的横向滑动。
  Future<void> _showOnThisDaySheet() {
    return showGlassBottomSheet<void>(
      context: context,
      builder: (sheetContext) => _sheetMaterial(
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
          child: OnThisDayCard(
            notes: _onThisDayNotes,
            onClose: () {
              Navigator.of(sheetContext).pop();
              _dismissOnThisDay();
            },
            onOpenNote: (note) {
              Navigator.of(sheetContext).pop();
              context.push('/note/${Uri.encodeComponent(note.id)}');
            },
          ),
        ),
      ),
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
                          () => _showTimeRangePicker((days, customRange) {
                            apply(() {
                              _reviewDays = days;
                              _customRange = customRange;
                            });
                          }),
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
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.62,
                              ),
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
                            onChanged: (value) =>
                                setModalState(() => searchText = value),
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

  // ── 牌堆页布局 ───────────────────────────────────────────

  /// 页面侧唯一的「第几张」口径：[_reviewNotes] 才是真相源。
  ///
  /// 牌堆控制器要等子组件 `initState` 才拿得到条数，首帧按它算会把
  /// `0 >= 0` 误判成「已翻完」——进度显示 N/N、主按钮变成「换一批」。
  int get _clampedDeckIndex {
    final total = _reviewNotes.length;
    final index = _deckController.index;
    if (index < 0) {
      return 0;
    }
    return index > total ? total : index;
  }

  bool get _isDeckFinished {
    final total = _reviewNotes.length;
    return total == 0 || _clampedDeckIndex >= total;
  }

  /// 当前顶层卡片；空批或翻完时为 `null`。下标永远先夹紧再访问。
  Note? get _currentReviewNote {
    final index = _clampedDeckIndex;
    if (_reviewNotes.isEmpty || index >= _reviewNotes.length) {
      return null;
    }
    return _reviewNotes[index];
  }

  /// 筛选栏：两枚筛选胶囊 + 右侧进度条与计数。
  Widget _buildFilterBar(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context);
    final theme = Theme.of(context);
    final total = _reviewNotes.length;
    final current = _isDeckFinished ? total : _clampedDeckIndex + 1;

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
            if (total > 0) ...[
              _buildProgressIndicator(total: total, current: current),
              const SizedBox(width: 8),
              Text(
                '$current/$total',
                style: AppTextStyles.tabular(
                  TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 进度指示：≤10 条用分段胶囊，更多条退化成细线性进度条（避免溢出）。
  Widget _buildProgressIndicator({required int total, required int current}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final track = isDark ? AppTheme.darkDividerColor : AppTheme.dividerColor;

    if (total <= 10) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < total; i++) ...[
            if (i > 0) const SizedBox(width: 3),
            SizedBox(
              width: 6,
              height: 3,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: i < current ? accent : track,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ],
        ],
      );
    }

    return SizedBox(
      width: 72,
      height: 3,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: LinearProgressIndicator(
          value: total == 0 ? 0 : current / total,
          minHeight: 3,
          backgroundColor: track,
          valueColor: AlwaysStoppedAnimation<Color>(accent),
        ),
      ),
    );
  }

  /// 「那年今日」紧凑横条：暖石色徽章 + 条数 + 查看入口。
  Widget _buildOnThisDayStrip(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final warm = isDark ? AppTheme.warmStoneColor : AppTheme.primaryDarkColor;
    final stripColor = isDark
        ? AppTheme.darkSurfaceRaisedColor.withValues(alpha: 0.45)
        : AppTheme.warmStoneColor.withValues(alpha: 0.18);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: _showOnThisDaySheet,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: stripColor,
              borderRadius: BorderRadius.circular(14),
              border: Border.fromBorderSide(AppTheme.hairlineBorder(isDark)),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
              child: Row(
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppTheme.warmStoneColor.withValues(alpha: 0.22)
                          : AppTheme.warmStoneColor.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2.5,
                      ),
                      child: Text(
                        '那年今日',
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.2,
                          fontWeight: FontWeight.w600,
                          color: warm,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '往年今日 · ${_onThisDayNotes.length} 条旧笔记',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Text(
                    '查看 ›',
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.2,
                      fontWeight: FontWeight.w500,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  GestureDetector(
                    onTap: _dismissOnThisDay,
                    behavior: HitTestBehavior.opaque,
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(
                        Icons.close_rounded,
                        size: 15,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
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

  Widget _buildEmptyState(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizationsSimple.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.style_outlined,
              size: 64,
              color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.35),
            ),
            const SizedBox(height: 14),
            Text(
              l10n?.noNotesToReview ?? '没有可回顾的笔记',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontSize: 16,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '换个时间范围或标签再试试',
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 12.5,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedButton(
                  onPressed: _showSettingsDialog,
                  child: const Text('调整筛选'),
                ),
                const SizedBox(width: 10),
                GlassPrimaryButton(
                  label: '换一批',
                  icon: Icons.shuffle_rounded,
                  onPressed: () => unawaited(_shuffleBatch()),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 底部悬浮玻璃操作栏：上一张 / 置顶 / 编辑 + 主按钮。
  Widget _buildBottomBar(BuildContext context) {
    final theme = Theme.of(context);
    final isFinished = _isDeckFinished;
    final index = _clampedDeckIndex;
    final note = _currentReviewNote;
    final isFirst = index <= 0;
    final isLast = !isFinished && index == _reviewNotes.length - 1;
    final primaryLabel = isFinished ? '换一批' : (isLast ? '完成本批 →' : '下一张 →');

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      child: GlassLayerScope(
        floating: true,
        child: GlassPanel(
          inExistingLayer: true,
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 7),
          borderRadius: 22,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  GlassCircleButton(
                    icon: Icons.chevron_left_rounded,
                    size: 34,
                    label: '上一张',
                    onTap: isFirst || isFinished
                        ? null
                        : () => unawaited(_deckController.previous()),
                  ),
                  const SizedBox(width: 8),
                  _buildPinButton(context, note),
                  const SizedBox(width: 8),
                  GlassCircleButton(
                    icon: Icons.edit_outlined,
                    size: 34,
                    label: '编辑',
                    onTap: note == null ? null : () => _showEditNoteForm(note),
                  ),
                  const Spacer(),
                  GlassPrimaryButton(
                    label: primaryLabel,
                    icon: isFinished
                        ? Icons.shuffle_rounded
                        : Icons.arrow_forward_rounded,
                    onPressed: isFinished
                        ? () => unawaited(_shuffleBatch())
                        : () => unawaited(_deckController.swipeNext()),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                isFinished ? '右滑回到最后一张' : '左滑下一张 · 右滑上一张 · 点击卡片查看详情',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 10.5,
                  color: theme.colorScheme.onSurfaceVariant.withValues(
                    alpha: 0.72,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 置顶圆钮：已置顶时呈青瓷选中态（GlassCircleButton 本身不带选中态）。
  Widget _buildPinButton(BuildContext context, Note? note) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    if (note == null) {
      return const GlassCircleButton(
        icon: Icons.push_pin_rounded,
        size: 34,
        label: '置顶',
      );
    }
    if (!note.isPinned) {
      return GlassCircleButton(
        icon: Icons.push_pin_rounded,
        size: 34,
        label: '置顶',
        onTap: () => unawaited(_togglePin(note)),
      );
    }
    return Semantics(
      button: true,
      selected: true,
      label: '取消置顶',
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: 34,
        child: Material(
          color: accent.withValues(alpha: 0.16),
          shape: CircleBorder(
            side: BorderSide(
              color: accent.withValues(alpha: 0.45),
              width: 0.75,
            ),
          ),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => unawaited(_togglePin(note)),
            child: Icon(Icons.push_pin_rounded, size: 17, color: accent),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context);

    return GlassScaffold(
      drawer: const Sidebar(),
      appBar: GlassScaffold.buildGlassAppBar(
        context,
        showMenuButton: true,
        title: l10n?.randomReviewTitle ?? '随机回顾',
        actions: [
          IconButton(
            tooltip: '换一批',
            onPressed: () => unawaited(_shuffleBatch()),
            icon: const Icon(Icons.shuffle_rounded, size: 20),
          ),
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
            return const Center(child: CircularProgressIndicator());
          }

          final hasOnThisDay =
              !_onThisDayDismissed && _onThisDayNotes.isNotEmpty;

          return ListenableBuilder(
            listenable: _deckController,
            builder: (context, _) => Column(
              children: [
                _buildFilterBar(context),
                if (hasOnThisDay) _buildOnThisDayStrip(context),
                Expanded(
                  child: _reviewNotes.isEmpty
                      ? _buildEmptyState(context)
                      : Padding(
                          padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
                          child: RandomReviewCardDeck(
                            notes: _reviewNotes,
                            controller: _deckController,
                            onOpenNote: (note) => unawaited(_openNote(note)),
                            onDeleteNote: _handleDeleteNote,
                            onNoteUpdated: _syncNoteFromProvider,
                            onToggleTodo: (note, content) =>
                                unawaited(_handleToggleTodo(note, content)),
                            onRestart: _deckController.reset,
                            onShuffle: () => unawaited(_shuffleBatch()),
                          ),
                        ),
                ),
                if (_reviewNotes.isNotEmpty) _buildBottomBar(context),
              ],
            ),
          );
        },
      ),
    );
  }
}
