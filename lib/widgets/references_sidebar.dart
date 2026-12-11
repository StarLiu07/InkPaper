import 'package:flutter/material.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/note_preview_text.dart';
import 'package:provider/provider.dart';

/// 引用关系侧边栏
///
/// 支持响应式布局：手机、平板、桌面端
class ReferencesSidebar extends StatefulWidget {
  const ReferencesSidebar({
    required this.note,
    required this.onNoteTap,
    super.key,
  });
  final Note note;
  final Function(String noteId) onNoteTap;

  @override
  State<ReferencesSidebar> createState() => _ReferencesSidebarState();
}

class _ReferencesSidebarState extends State<ReferencesSidebar> {
  String _filterType = 'all'; // 'all', 'outgoing', 'incoming'

  /// 深页目标的标题。`appProvider.notes` 只有已加载的那几页，被引用的笔记
  /// 很可能还在后面没翻到——早先的做法是把它插进首页列表，但那是分页窗口，
  /// 插进去会和续页返回的同一条撞成两张卡片（OPT-10 复验现象）。
  /// 这里按 id 查库补标题；value 为 null 表示查过了、库里也没有。
  final Map<String, Note?> _deepTargets = <String, Note?>{};
  final Set<String> _resolvingTargets = <String>{};

  @override
  void didUpdateWidget(covariant ReferencesSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 换了一篇笔记就看新的关系集合，旧缓存可能过期
    if (oldWidget.note.id != widget.note.id) {
      _deepTargets.clear();
      _resolvingTargets.clear();
    }
  }

  /// 引用指向的对端 id（正向取 relatedMemoId，反向取 memoId）。
  String _targetIdOf(Map<String, dynamic> ref, {required bool isOutgoing}) =>
      isOutgoing
          ? (ref['relatedMemoId']?.toString() ?? '')
          : (ref['memoId']?.toString() ?? '');

  Note? _targetNote(AppProvider appProvider, String id) {
    if (id.isEmpty) {
      return null;
    }
    for (final note in appProvider.notes) {
      if (note.id == id) {
        return note;
      }
    }
    return _deepTargets[id];
  }

  /// 把当前窗口里找不到的目标 id 交给数据库补上。
  ///
  /// 在 build 里调用，所以真正的 setState 推迟到这一帧画完之后；同一批 id
  /// 只查一次（[_resolvingTargets] 拦住重复调度）。
  void _scheduleResolveTargets(AppProvider appProvider, List<String> ids) {
    final loadedIds = appProvider.notes.map((note) => note.id).toSet();
    final missing = <String>[
      for (final id in ids)
        if (id.isNotEmpty &&
            !loadedIds.contains(id) &&
            !_deepTargets.containsKey(id) &&
            !_resolvingTargets.contains(id))
          id,
    ];
    if (missing.isEmpty) {
      return;
    }
    _resolvingTargets.addAll(missing);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final notes = await appProvider.getNotesByIds(missing);
      if (!mounted) {
        return;
      }
      setState(() {
        for (final id in missing) {
          _deepTargets[id] = null;
        }
        for (final note in notes) {
          _deepTargets[note.id] = note;
        }
        _resolvingTargets.removeAll(missing);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screenWidth = MediaQuery.of(context).size.width;

    return SizedBox(
      width: _getResponsiveWidth(screenWidth),
      // 引用面板本身就是弹窗内容：外壳（纸面 + 发丝描边 + 顶部圆角）由它自带，
      // 调用方只需给一个透明底的 modal，否则会叠两层玻璃把纸面压成实心。
      child: GlassSheetSurface(
        showHandle: false,
        child: Column(
          children: [
            _buildHeader(theme),
            _buildFilterBar(theme),
            Expanded(
              child: _buildReferencesList(theme),
            ),
          ],
        ),
      ),
    );
  }

  /// 响应式宽度
  double _getResponsiveWidth(double screenWidth) {
    if (screenWidth < 600) {
      // 手机：全屏
      return screenWidth;
    } else if (screenWidth < 1024) {
      // 平板：80%
      return screenWidth * 0.8;
    } else {
      // 桌面：固定400px
      return 400;
    }
  }

  /// 构建头部
  Widget _buildHeader(ThemeData theme) {
    final isDark = theme.brightness == Brightness.dark;
    final localizations = AppLocalizationsSimple.of(context);
    final secondary =
        theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.72);
    final appProvider = Provider.of<AppProvider>(context, listen: false);
    final allReferences = _getAllReferences(appProvider);

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: AppTheme.hairlineColor(isDark),
            width: 0.75,
          ),
        ),
      ),
      child: Row(
        children: [
          const GlassIconBadge(
            icon: Icons.account_tree_outlined,
            size: 32,
            iconSize: 17,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  localizations?.referenceRelations ?? '引用关系',
                  style: theme.textTheme.titleMedium?.copyWith(fontSize: 17),
                ),
                Text(
                  '${allReferences.length} ${localizations?.referencesCount ?? '个引用'}',
                  style: theme.textTheme.bodySmall?.copyWith(color: secondary),
                ),
              ],
            ),
          ),
          // 关闭按钮
          IconButton(
            icon: const Icon(Icons.close_rounded),
            color: secondary,
            visualDensity: VisualDensity.compact,
            onPressed: () => Navigator.pop(context),
            tooltip: localizations?.cancel ?? '关闭',
          ),
        ],
      ),
    );
  }

  /// 构建筛选栏
  Widget _buildFilterBar(ThemeData theme) {
    final localizations = AppLocalizationsSimple.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: AppTheme.hairlineColor(isDark),
            width: 0.75,
          ),
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _buildFilterChip(
              theme: theme,
              label: localizations?.all ?? '全部',
              value: 'all',
            ),
            const SizedBox(width: 8),
            _buildFilterChip(
              theme: theme,
              label: localizations?.referencedNotes ?? '引用的笔记',
              value: 'outgoing',
              icon: Icons.arrow_forward_rounded,
            ),
            const SizedBox(width: 8),
            _buildFilterChip(
              theme: theme,
              label: localizations?.referencedByNotes ?? '被引用',
              value: 'incoming',
              icon: Icons.arrow_back_rounded,
            ),
          ],
        ),
      ),
    );
  }

  /// 构建筛选芯片
  Widget _buildFilterChip({
    required ThemeData theme,
    required String label,
    required String value,
    IconData? icon,
  }) {
    final isDark = theme.brightness == Brightness.dark;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final isSelected = _filterType == value;
    final foreground = isSelected
        ? accent
        : theme.colorScheme.onSurface.withValues(alpha: 0.72);

    return ChoiceChip(
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 15, color: foreground),
            const SizedBox(width: 4),
          ],
          Text(label),
        ],
      ),
      selected: isSelected,
      onSelected: (selected) {
        setState(() => _filterType = value);
      },
      selectedColor: accent.withValues(alpha: 0.14),
      backgroundColor: isDark
          ? AppTheme.darkSurfaceRaisedColor.withValues(alpha: 0.7)
          : AppTheme.surfaceSubtleColor,
      side: BorderSide(
        color: isSelected
            ? accent.withValues(alpha: 0.45)
            : AppTheme.hairlineColor(isDark),
        width: 0.75,
      ),
      showCheckmark: false,
      labelStyle: TextStyle(
        color: foreground,
        fontSize: 12.5,
        fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    );
  }

  /// 构建引用列表
  Widget _buildReferencesList(ThemeData theme) {
    final appProvider = Provider.of<AppProvider>(context);

    final outgoingRefs = _getOutgoingReferences(appProvider);
    final incomingRefs = _getIncomingReferences(appProvider);

    var displayRefs = <Map<String, dynamic>>[];
    if (_filterType == 'all') {
      displayRefs = [...outgoingRefs, ...incomingRefs];
    } else if (_filterType == 'outgoing') {
      displayRefs = outgoingRefs;
    } else {
      displayRefs = incomingRefs;
    }

    if (displayRefs.isEmpty) {
      return _buildEmptyState(theme);
    }

    // 关系里记的只是 id：窗口外的对端按 id 补查，补完再让卡片显示真实标题
    _scheduleResolveTargets(appProvider, <String>[
      for (final ref in displayRefs)
        _targetIdOf(ref, isOutgoing: outgoingRefs.contains(ref)),
    ]);

    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: displayRefs.length,
      separatorBuilder: (context, index) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final ref = displayRefs[index];
        final isOutgoing = outgoingRefs.contains(ref);
        return _buildReferenceCard(theme, ref, isOutgoing, appProvider);
      },
    );
  }

  /// 构建空状态
  Widget _buildEmptyState(ThemeData theme) {
    final localizations = AppLocalizationsSimple.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          GlassIconBadge(
            icon: Icons.link_off_rounded,
            size: 64,
            iconSize: 26,
            color: isDark
                ? AppTheme.darkTextTertiaryColor
                : AppTheme.textTertiaryColor,
          ),
          const SizedBox(height: 16),
          Text(
            _filterType == 'all'
                ? (localizations?.noReferencesYet ?? '还没有引用关系')
                : _filterType == 'outgoing'
                    ? (localizations?.noOutgoingReferences ?? '没有引用其他笔记')
                    : (localizations?.noIncomingReferences ?? '没有被其他笔记引用'),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.72),
            ),
          ),
        ],
      ),
    );
  }

  /// 构建引用卡片
  Widget _buildReferenceCard(
    ThemeData theme,
    Map<String, dynamic> ref,
    bool isOutgoing,
    AppProvider appProvider,
  ) {
    final localizations = AppLocalizationsSimple.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final secondary =
        theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.72);

    // 获取关联笔记ID
    final relatedNoteId = _targetIdOf(ref, isOutgoing: isOutgoing);

    // 窗口里没有就先显示占位，补查回来会 setState 换成真实标题
    final resolved = _targetNote(appProvider, relatedNoteId);
    final relatedNote = resolved ??
        Note(
          id: relatedNoteId,
          content: _resolvingTargets.contains(relatedNoteId)
              ? '…'
              : (localizations?.noteNotFound ?? '笔记未找到'),
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );

    return PaperSurfaceCard(
      borderRadius: 14,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      onTap: () => widget.onNoteTap(relatedNoteId),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 类型标签：方向靠箭头区分，强调色统一走青瓷
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: isDark ? 0.16 : 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isOutgoing
                      ? Icons.arrow_forward_rounded
                      : Icons.arrow_back_rounded,
                  size: 13,
                  color: accent,
                ),
                const SizedBox(width: 4),
                Text(
                  isOutgoing
                      ? (localizations?.referenced ?? '引用')
                      : (localizations?.referencedBy ?? '被引用'),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: accent,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),

          // 笔记内容预览
          NotePreviewText(
            content: relatedNote.content,
            style: TextStyle(
              fontSize: 14,
              height: 1.4,
              color: theme.colorScheme.onSurface,
            ),
            maxLines: 3,
          ),

          const SizedBox(height: 8),

          // 底部信息
          Row(
            children: [
              Icon(Icons.schedule_rounded, size: 12, color: secondary),
              const SizedBox(width: 4),
              Text(
                _formatDate(relatedNote.createdAt),
                style: theme.textTheme.labelSmall?.copyWith(color: secondary),
              ),
              const Spacer(),
              Icon(Icons.chevron_right_rounded, size: 16, color: secondary),
            ],
          ),
        ],
      ),
    );
  }

  /// 获取所有引用
  List<Map<String, dynamic>> _getAllReferences(AppProvider appProvider) =>
      widget.note.relations.where((relation) {
        final type = relation['type'];
        return type == 1 || type == 'REFERENCE' || type == 'REFERENCED_BY';
      }).toList();

  /// 获取引用的笔记（正向引用）
  List<Map<String, dynamic>> _getOutgoingReferences(AppProvider appProvider) {
    final outgoingRefs = <Map<String, dynamic>>[];

    for (final relation in widget.note.relations) {
      final type = relation['type'];
      final memoId = relation['memoId']?.toString() ?? '';
      final currentId = widget.note.id;

      if ((type == 'REFERENCE' || type == 1) &&
          (memoId == currentId || memoId.isEmpty)) {
        outgoingRefs.add(relation);
      }
    }

    return outgoingRefs;
  }

  /// 获取被引用（反向引用）
  List<Map<String, dynamic>> _getIncomingReferences(AppProvider appProvider) {
    final incomingRefs = <Map<String, dynamic>>[];

    for (final relation in widget.note.relations) {
      final type = relation['type'];
      final relatedMemoId = relation['relatedMemoId']?.toString() ?? '';
      final currentId = widget.note.id;

      if (type == 'REFERENCED_BY' && relatedMemoId == currentId) {
        incomingRefs.add(relation);
      }
    }

    return incomingRefs;
  }

  /// 格式化日期
  String _formatDate(DateTime date) {
    final now = DateTime.now();
    final difference = now.difference(date);

    if (difference.inDays == 0) {
      return '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    } else if (difference.inDays < 7) {
      return '${difference.inDays}天前';
    } else {
      return '${date.month}-${date.day}';
    }
  }
}
