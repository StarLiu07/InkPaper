import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/tag_path_utils.dart';
import 'package:inkpaper/utils/text_style_helper.dart';
import 'package:inkpaper/widgets/glass_surface.dart';

/// 标签树节点
class TagNode {
  // 笔记数量

  TagNode({
    required this.name,
    required this.fullPath,
    this.children = const [],
    this.noteCount = 0,
  });
  final String name; // 当前层级的名称
  final String fullPath; // 完整路径
  final List<TagNode> children; // 子节点
  final int noteCount;

  /// 仅测试用：累计建树次数，用来验证同一份数据/搜索词只建一次树。
  @visibleForTesting
  static int debugBuildCount = 0;

  /// 从标签列表构建树结构
  static List<TagNode> buildTree(List<String> tags) {
    final noteTags = tags.map((tag) => [tag]).toList();
    return buildTreeFromNoteTags(noteTags);
  }

  /// 从每条笔记的标签集合构建树结构，并按笔记数计数。
  static List<TagNode> buildTreeFromNoteTags(Iterable<Iterable<String>> notes) {
    if (kDebugMode) {
      debugBuildCount++;
    }
    final paths = <String>{};
    final childrenByParent = <String, Set<String>>{};
    final tagCounts = <String, int>{};

    for (final rawTags in notes) {
      final notePaths = <String>{};
      for (final rawTag in rawTags) {
        final tag = normalizeIncomingTagPath(rawTag);
        if (tag == null) {
          continue;
        }
        // 每个标签只 split 一次，路径逐段累加，避免反复 sublist/join。
        final parts = tag.split('/');
        var path = parts.first;
        paths.add(path);
        notePaths.add(path);
        for (var i = 1; i < parts.length; i++) {
          final parentPath = path;
          path = '$path/${parts[i]}';
          paths.add(path);
          notePaths.add(path);
          childrenByParent.putIfAbsent(parentPath, () => <String>{}).add(path);
        }
      }
      // 同一条笔记里重复出现的层级只计一次。
      for (final path in notePaths) {
        tagCounts.update(path, (count) => count + 1, ifAbsent: () => 1);
      }
    }

    if (paths.isEmpty) {
      return [];
    }

    // 子路径按字典序一定大于父路径，倒序创建可保证子节点先于父节点就绪。
    final sortedPaths = paths.toList()..sort((a, b) => b.compareTo(a));
    final nodeMap = <String, TagNode>{};
    for (final path in sortedPaths) {
      final separator = path.lastIndexOf('/');
      final childPaths = childrenByParent[path];
      nodeMap[path] = TagNode(
        name: separator == -1 ? path : path.substring(separator + 1),
        fullPath: path,
        children: childPaths == null
            ? <TagNode>[]
            : [for (final childPath in childPaths) nodeMap[childPath]!],
        noteCount: tagCounts[path] ?? 0,
      );
    }

    final rootNodes = <TagNode>[];
    for (final path in sortedPaths) {
      if (!path.contains('/')) {
        rootNodes.add(nodeMap[path]!);
      }
    }

    sortNodes(rootNodes);
    return rootNodes;
  }

  static void sortNodes(List<TagNode> nodes) {
    if (nodes.length > 1) {
      nodes.sort((a, b) {
        final byCount = b.noteCount.compareTo(a.noteCount);
        if (byCount != 0) {
          return byCount;
        }
        return a.fullPath.compareTo(b.fullPath);
      });
    }
    for (final node in nodes) {
      sortNodes(node.children);
    }
  }
}

/// 标签树项目 Widget
class TagTreeItem extends StatefulWidget {
  const TagTreeItem({
    required this.node,
    required this.onTagSelect,
    required this.onTagTap,
    super.key,
    this.selectedTag,
    this.expandAll = false,
    this.expanded,
    this.onExpandedChanged,
    this.expandedPaths,
    this.onExpansionChanged,
  });
  final TagNode node;
  final String? selectedTag;
  final Function(String) onTagSelect;
  final Function(String) onTagTap;
  final bool expandAll;

  /// 非空时由父级控制该节点的展开状态。
  final bool? expanded;
  final ValueChanged<bool>? onExpandedChanged;

  /// 按完整路径记录的展开状态；提供时整棵子树都由它控制，
  /// 行被惰性回收后展开状态仍保留在页面层。
  final Map<String, bool>? expandedPaths;
  final void Function(String fullPath, bool expanded)? onExpansionChanged;

  @override
  State<TagTreeItem> createState() => _TagTreeItemState();
}

class _TagTreeItemState extends State<TagTreeItem> {
  late bool _localExpanded;

  bool get _isExpanded {
    final expandedPaths = widget.expandedPaths;
    if (expandedPaths != null) {
      return expandedPaths[widget.node.fullPath] ?? widget.expandAll;
    }
    return widget.expanded ?? _localExpanded;
  }

  @override
  void initState() {
    super.initState();
    _localExpanded = widget.expandAll;
  }

  @override
  void didUpdateWidget(TagTreeItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.expanded == null && widget.expandAll != oldWidget.expandAll) {
      _localExpanded = widget.expandAll;
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasChildren = widget.node.children.isNotEmpty;
    final isSelected = widget.node.fullPath == widget.selectedTag;
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final ink =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final secondary = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    final tertiary = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;
    final radius = BorderRadius.circular(AppRadius.md);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final selectedFill =
        isDarkMode ? AppTheme.darkSurfaceRaisedColor : AppTheme.surfaceColor;
    final selectedBorder = AppTheme.hairlineColor(isDarkMode);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Material(
            color: Colors.transparent,
            borderRadius: radius,
            child: InkWell(
              onTap: _openTag,
              borderRadius: radius,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.sm,
                ),
                decoration: BoxDecoration(
                  color: isSelected ? selectedFill : Colors.transparent,
                  borderRadius: radius,
                  border: isSelected
                      ? Border.all(color: selectedBorder, width: 0.75)
                      : null,
                ),
                child: Row(
                  children: [
                    if (hasChildren)
                      InkResponse(
                        onTap: _toggleExpanded,
                        radius: 18,
                        child: SizedBox(
                          width: 28,
                          height: 28,
                          child: AnimatedRotation(
                            turns: _isExpanded ? 0.25 : 0,
                            duration: reduceMotion
                                ? Duration.zero
                                : AppTheme.motionFast,
                            curve: AppTheme.motionCurve,
                            child: Icon(
                              Icons.keyboard_arrow_right_rounded,
                              size: 22,
                              color: isSelected ? ink : tertiary,
                            ),
                          ),
                        ),
                      )
                    else
                      const SizedBox(
                        width: 28,
                        height: 28,
                        child: Center(
                          child: GlassIconBadge(
                            icon: Icons.tag_rounded,
                            iconSize: 13,
                          ),
                        ),
                      ),
                    const SizedBox(width: 8),
                    // 标签名称
                    Expanded(
                      child: Text(
                        widget.node.name,
                        style: TextStyle(
                          fontSize: 15,
                          color: isSelected ? ink : ink.withValues(alpha: 0.88),
                          fontWeight: isSelected || hasChildren
                              ? FontWeight.w600
                              : FontWeight.w500,
                          letterSpacing: 0,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: isDarkMode
                            ? AppTheme.darkSurfaceRaisedColor
                            : AppTheme.surfaceSubtleColor,
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                      child: Text(
                        '${widget.node.noteCount}',
                        style: AppTextStyles.tabular(
                          TextStyle(
                            fontSize: 11.5,
                            color: isSelected ? ink : secondary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    Tooltip(
                      message: '查看标签笔记',
                      child: InkResponse(
                        onTap: _openTag,
                        radius: 18,
                        child: SizedBox(
                          width: 26,
                          height: 26,
                          child: Icon(
                            Icons.chevron_right_rounded,
                            size: 17,
                            color: isSelected ? ink : tertiary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        // 子节点：收起后子树整个摘出，不再占高度也不参与命中测试。
        if (hasChildren)
          _TagTreeFoldBody(
            expanded: _isExpanded,
            child: Padding(
              // 与侧边栏标签树一致的 14dp 层级缩进
              padding: const EdgeInsets.only(left: 14),
              child: Column(
                children: widget.node.children
                    .map(
                      (child) => TagTreeItem(
                        key: ValueKey(child.fullPath),
                        node: child,
                        selectedTag: widget.selectedTag,
                        onTagSelect: widget.onTagSelect,
                        onTagTap: widget.onTagTap,
                        expandAll: widget.expandAll,
                        expandedPaths: widget.expandedPaths,
                        onExpansionChanged: widget.onExpansionChanged,
                      ),
                    )
                    .toList(),
              ),
            ),
          ),
      ],
    );
  }

  void _toggleExpanded() {
    final next = !_isExpanded;
    final onExpansionChanged = widget.onExpansionChanged;
    if (onExpansionChanged != null) {
      onExpansionChanged(widget.node.fullPath, next);
      return;
    }
    final onExpandedChanged = widget.onExpandedChanged;
    if (onExpandedChanged != null) {
      onExpandedChanged(next);
      return;
    }
    setState(() {
      _localExpanded = next;
    });
  }

  void _openTag() {
    widget.onTagTap(widget.node.fullPath);
  }
}

/// 子节点容器的高度 / 透明度过渡。
///
/// 直接 `if (expanded)` 挂载子节点是硬切；[AnimatedSize] 又必须先把内容换成
/// 空盒子才能收高度，内容会先消失、只剩空白在收。这里让子树跟着高度一起淡出，
/// 动画落位后才摘出树（不再占高度，也不会再响应点击）。
///
/// 系统开启「减弱动态」时时长为 [Duration.zero]，直接落终态。
class _TagTreeFoldBody extends StatefulWidget {
  const _TagTreeFoldBody({
    required this.expanded,
    required this.child,
  });

  final bool expanded;
  final Widget child;

  @override
  State<_TagTreeFoldBody> createState() => _TagTreeFoldBodyState();
}

class _TagTreeFoldBodyState extends State<_TagTreeFoldBody>
    with TickerProviderStateMixin {
  /// 高度 220ms、透明度 160ms：两条一起起跑，透明度先落位，收尾不会留一
  /// 条半透明的残影。
  late final AnimationController _size = AnimationController(
    vsync: this,
    value: widget.expanded ? 1 : 0,
  );
  late final AnimationController _fade = AnimationController(
    vsync: this,
    value: widget.expanded ? 1 : 0,
  );

  late final Animation<double> _height =
      _size.drive(CurveTween(curve: AppTheme.motionCurve));
  late final Animation<double> _opacity =
      _fade.drive(CurveTween(curve: AppTheme.motionCurve));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    _size.duration = reduceMotion ? Duration.zero : AppTheme.motionNormal;
    _fade.duration = reduceMotion ? Duration.zero : AppTheme.motionFast;
  }

  @override
  void didUpdateWidget(_TagTreeFoldBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.expanded == oldWidget.expanded) {
      return;
    }
    if (widget.expanded) {
      _size.forward();
      _fade.forward();
    } else {
      _size.reverse();
      _fade.reverse();
    }
  }

  @override
  void dispose() {
    _size.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: AnimatedBuilder(
        animation: _size,
        child: FadeTransition(opacity: _opacity, child: widget.child),
        builder: (context, child) {
          if (_size.isDismissed) {
            // 收起落位后子节点整个摘出：不再占高度，也不会再响应点击。
            return const SizedBox(width: double.infinity);
          }
          return SizeTransition(
            // 顶部对齐：子节点从上往下展开，而不是整块从中间撑开。
            alignment: AlignmentDirectional.topStart,
            sizeFactor: _height,
            child: child,
          );
        },
      ),
    );
  }
}
