import 'package:flutter/material.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/home_tag_filter.dart';
import 'package:inkpaper/utils/tag_input_helper.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:provider/provider.dart';

/// 首页标签屏蔽的选择页。
///
/// 交互对齐随机回顾那套：**选择即保存**，没有「完成」按钮。屏蔽是个反复
/// 微调的动作，让人先勾一堆再点保存，中途退出还会怀疑到底存没存。
class HomeTagFilterScreen extends StatefulWidget {
  const HomeTagFilterScreen({super.key});

  @override
  State<HomeTagFilterScreen> createState() => _HomeTagFilterScreenState();
}

/// 一个标签在列表里的样子：名字、用了多少条笔记。
typedef _TagEntry = ({String tag, int count});

class _HomeTagFilterScreenState extends State<HomeTagFilterScreen> {
  /// 一个纸面分组最多容纳的行数。列表仍按组懒加载，标签很多时也不会
  /// 一次性建出几百行。
  static const int _groupSize = 12;

  final TextEditingController _searchController = TextEditingController();
  bool _loading = true;
  List<_TagEntry> _tags = const <_TagEntry>[];
  String _query = '';

  @override
  void initState() {
    super.initState();
    _loadTags();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// 标签清单必须查全库。
  ///
  /// 首页的 `appProvider.notes` 只是 50 条一页的缓存，用它统计出来的标签
  /// 只覆盖最近那批，用户想屏蔽一个去年的标签会发现列表里根本没有。
  Future<void> _loadTags() async {
    final provider = Provider.of<AppProvider>(context, listen: false);
    var notes = const <Note>[];
    try {
      notes = await provider.databaseService.getNotes();
    } on Object catch (error) {
      debugPrint('HomeTagFilterScreen: 读取笔记失败: $error');
    }

    final counts = <String, int>{};
    final usage = <TagUsageEntry>[];
    for (final note in notes) {
      final tags = collectNoteTags(note);
      if (tags.isEmpty) {
        continue;
      }
      usage.add((tags: tags.toList(), updatedAt: note.updatedAt));
      for (final tag in tags) {
        counts[tag] = (counts[tag] ?? 0) + 1;
      }
    }

    final ranked = <_TagEntry>[
      for (final tag in rankTagsByUsage(notes: usage))
        (tag: tag, count: counts[tag] ?? 0),
    ];

    if (!mounted) {
      return;
    }
    setState(() {
      _tags = ranked;
      _loading = false;
    });
  }

  String? _blockingParent(String tag, Set<String> hidden) =>
      hidden.where((blocked) => tag.startsWith('$blocked/')).firstOrNull;

  Future<void> _toggleTag(String tag) async {
    final provider = Provider.of<AppProvider>(context, listen: false);
    if (_blockingParent(tag, provider.hiddenHomeTags) != null) {
      return;
    }
    final next = Set<String>.from(provider.hiddenHomeTags);
    if (!next.remove(tag)) {
      next.add(tag);
    }
    await provider.setHomeHiddenTags(next);
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _clearAll() async {
    final provider = Provider.of<AppProvider>(context, listen: false);
    if (!provider.hasHiddenHomeTags) {
      return;
    }
    await provider.setHomeHiddenTags(const <String>[]);
    if (mounted) {
      setState(() {});
    }
  }

  /// 按固定行数切成纸面分组，保持原有排序。
  List<List<_TagEntry>> _chunk(List<_TagEntry> entries) {
    final groups = <List<_TagEntry>>[];
    for (var start = 0; start < entries.length; start += _groupSize) {
      final end = start + _groupSize < entries.length
          ? start + _groupSize
          : entries.length;
      groups.add(entries.sublist(start, end));
    }
    return groups;
  }

  @override
  Widget build(BuildContext context) {
    final provider = Provider.of<AppProvider>(context);

    // 已屏蔽但库里已经删干净的标签也要留在列表里，否则用户永远取消不掉。
    final hidden = provider.hiddenHomeTags;
    final hiddenNotListed = hidden
        .where((tag) => !_tags.any((entry) => entry.tag == tag))
        .toList()
      ..sort();
    final all = <_TagEntry>[
      ..._tags,
      for (final tag in hiddenNotListed) (tag: tag, count: 0),
    ];
    final query = _query.trim().toLowerCase();
    final visible = query.isEmpty
        ? all
        : all
            .where((entry) => entry.tag.toLowerCase().contains(query))
            .toList();
    final groups = _chunk(visible);

    return GlassScaffold(
      appBar: GlassScaffold.buildGlassAppBar(context, title: '首页标签屏蔽'),
      body: SafeArea(
        child: Column(
          children: [
            _buildIntro(context),
            _buildSearchField(context),
            _buildSummary(context, hiddenCount: hidden.length),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : visible.isEmpty
                      ? _buildEmptyState(context)
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                          itemCount: groups.length,
                          itemBuilder: (context, index) => Padding(
                            padding: EdgeInsets.only(
                              bottom: index == groups.length - 1 ? 0 : 10,
                            ),
                            child: PaperGroupContainer(
                              children: [
                                for (final entry in groups[index])
                                  _buildTagRow(
                                    context,
                                    entry: entry,
                                    selected: hidden.contains(entry.tag),
                                    blockingParent: _blockingParent(
                                      entry.tag,
                                      hidden,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildIntro(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final secondary = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: PaperSurfaceCard(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            const GlassIconBadge(
              icon: Icons.visibility_off_outlined,
              size: 26,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '被屏蔽标签的笔记不会出现在首页信息流。搜索、标签页、AI 洞察和随机回顾不受影响。',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.55,
                  color: secondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchField(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final textColor =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final tertiary = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: PaperSurfaceCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: TextField(
          controller: _searchController,
          style: TextStyle(fontSize: 15, color: textColor),
          onChanged: (value) => setState(() => _query = value),
          decoration: InputDecoration(
            hintText: '搜索标签',
            hintStyle: TextStyle(fontSize: 15, color: tertiary),
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 18,
              color: tertiary,
            ),
            prefixIconConstraints: const BoxConstraints(minWidth: 28),
            suffixIcon: _query.isEmpty
                ? null
                : GestureDetector(
                    onTap: () {
                      _searchController.clear();
                      setState(() => _query = '');
                    },
                    child: Icon(Icons.cancel, size: 17, color: tertiary),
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
    );
  }

  Widget _buildSummary(BuildContext context, {required int hiddenCount}) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final secondary = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    final accent = AppTheme.buttonBackgroundColor(isDark: isDarkMode);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 12, 6),
      child: Row(
        children: [
          Text(
            hiddenCount == 0 ? '未屏蔽任何标签' : '已屏蔽 $hiddenCount 个标签',
            style: TextStyle(fontSize: 13, color: secondary),
          ),
          const Spacer(),
          if (hiddenCount > 0)
            TextButton(
              onPressed: _clearAll,
              style: TextButton.styleFrom(
                foregroundColor: accent,
                minimumSize: Size.zero,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('全部取消', style: TextStyle(fontSize: 13)),
            ),
        ],
      ),
    );
  }

  Widget _buildTagRow(
    BuildContext context, {
    required _TagEntry entry,
    required bool selected,
    required String? blockingParent,
  }) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final accent = AppTheme.buttonBackgroundColor(isDark: isDarkMode);
    final ink =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final secondary = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    final muted = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;
    final blocked = blockingParent != null;
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));

    return InkWell(
      onTap: blocked ? null : () => _toggleTag(entry.tag),
      child: ColoredBox(
        color: selected
            ? accent.withValues(alpha: isDarkMode ? 0.14 : 0.08)
            : Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              GlassIconBadge(
                icon: blocked
                    ? Icons.lock_outline_rounded
                    : selected
                        ? Icons.check_rounded
                        : Icons.label_outline_rounded,
                color: selected && !blocked ? accent : muted,
                size: 26,
                iconSize: 15,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '#${entry.tag}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w400,
                        color: selected ? accent : ink,
                      ),
                    ),
                    if (blockingParent != null)
                      Text(
                        l10n.homeTagFilterInherited(blockingParent),
                        style: TextStyle(
                          fontSize: 12,
                          color: secondary,
                        ),
                      ),
                  ],
                ),
              ),
              Text(
                '${entry.count} 条',
                style: TextStyle(fontSize: 12.5, color: secondary),
              ),
            ],
          ),
        ),
      ),
    );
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
    final searching = _query.trim().isNotEmpty;

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GlassIconBadge(
            icon: Icons.label_off_outlined,
            color: muted,
            size: 56,
            iconSize: 26,
          ),
          const SizedBox(height: 14),
          Text(
            searching ? '没有匹配的标签' : '还没有任何标签',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: ink,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            searching ? '换个关键词试试' : '笔记里带上 #标签 之后会出现在这里',
            style: TextStyle(fontSize: 13, color: secondary),
          ),
        ],
      ),
    );
  }
}
