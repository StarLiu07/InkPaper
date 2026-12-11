import 'package:flutter/material.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/tag_path_utils.dart';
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

  /// 从标签列表构建树结构
  static List<TagNode> buildTree(List<String> tags) {
    final noteTags = tags.map((tag) => [tag]).toList();
    return buildTreeFromNoteTags(noteTags);
  }

  /// 从每条笔记的标签集合构建树结构，并按笔记数计数。
  static List<TagNode> buildTreeFromNoteTags(Iterable<Iterable<String>> notes) {
    final normalizedNotes = notes
        .map(
          (tags) =>
              tags.map(normalizeIncomingTagPath).whereType<String>().toSet(),
        )
        .where((tags) => tags.isNotEmpty)
        .toList();
    if (normalizedNotes.isEmpty) {
      return [];
    }

    // 构建树结构
    final childrenMap = <String, List<String>>{};
    final allPaths = <String>{};
    final tagCounts = <String, int>{};

    for (final tags in normalizedNotes) {
      final notePaths = <String>{};
      for (final tag in tags) {
        final parts = tag.split('/');
        for (var i = 0; i < parts.length; i++) {
          final path = parts.sublist(0, i + 1).join('/');
          allPaths.add(path);
          notePaths.add(path);

          if (i < parts.length - 1) {
            childrenMap.putIfAbsent(path, () => []);
          }
        }
      }
      for (final path in notePaths) {
        tagCounts[path] = (tagCounts[path] ?? 0) + 1;
      }
    }

    // 创建节点
    final nodeMap = <String, TagNode>{};
    for (final path in allPaths.toList()..sort()) {
      final parts = path.split('/');
      final name = parts.last;
      final children =
          childrenMap[path]?.map((childPath) => nodeMap[childPath]!).toList() ??
              [];

      nodeMap[path] = TagNode(
        name: name,
        fullPath: path,
        children: children,
        noteCount: tagCounts[path] ?? 0,
      );
    }

    // 返回根节点
    final rootNodes = allPaths
        .where((path) => !path.contains('/'))
        .map((path) => nodeMap[path]!)
        .toList();

    // 重新构建子节点关系
    for (final path in allPaths) {
      final parts = path.split('/');
      if (parts.length > 1) {
        final parentPath = parts.sublist(0, parts.length - 1).join('/');
        if (nodeMap.containsKey(parentPath)) {
          final parent = nodeMap[parentPath]!;
          final child = nodeMap[path]!;
          if (!parent.children.contains(child)) {
            parent.children.add(child);
          }
        }
      }
    }

    sortNodes(rootNodes);
    return rootNodes;
  }

  static void sortNodes(List<TagNode> nodes) {
    nodes.sort((a, b) {
      final byCount = b.noteCount.compareTo(a.noteCount);
      if (byCount != 0) {
        return byCount;
      }
      return a.fullPath.compareTo(b.fullPath);
    });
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
  });
  final TagNode node;
  final String? selectedTag;
  final Function(String) onTagSelect;
  final Function(String) onTagTap;
  final bool expandAll;

  @override
  State<TagTreeItem> createState() => _TagTreeItemState();
}

class _TagTreeItemState extends State<TagTreeItem> {
  late bool _isExpanded;

  @override
  void initState() {
    super.initState();
    _isExpanded = widget.expandAll;
  }

  @override
  void didUpdateWidget(TagTreeItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.expandAll != oldWidget.expandAll) {
      setState(() {
        _isExpanded = widget.expandAll;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasChildren = widget.node.children.isNotEmpty;
    final isSelected = widget.node.fullPath == widget.selectedTag;
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final accent = AppTheme.buttonBackgroundColor(isDark: isDarkMode);
    final ink =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final secondary = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    final tertiary = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;
    final radius = BorderRadius.circular(12);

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
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: isSelected
                      ? accent.withValues(alpha: isDarkMode ? 0.16 : 0.08)
                      : Colors.transparent,
                  borderRadius: radius,
                  border: isSelected
                      ? Border.all(
                          color: accent.withValues(
                            alpha: isDarkMode ? 0.34 : 0.20,
                          ),
                          width: 0.75,
                        )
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
                          child: Icon(
                            _isExpanded
                                ? Icons.keyboard_arrow_down_rounded
                                : Icons.keyboard_arrow_right_rounded,
                            size: 22,
                            color: accent,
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
                          color: isSelected ? accent : ink,
                          fontWeight: isSelected || hasChildren
                              ? FontWeight.w600
                              : FontWeight.w500,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: isDarkMode
                            ? AppTheme.darkSurfaceRaisedColor
                            : AppTheme.surfaceSubtleColor,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${widget.node.noteCount}',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: isSelected ? accent : secondary,
                          fontWeight: FontWeight.w600,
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
                            color: isSelected ? accent : tertiary,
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
        // 子节点
        if (hasChildren && _isExpanded)
          Padding(
            padding: const EdgeInsets.only(left: 24),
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
                    ),
                  )
                  .toList(),
            ),
          ),
      ],
    );
  }

  void _toggleExpanded() {
    setState(() {
      _isExpanded = !_isExpanded;
    });
  }

  void _openTag() {
    widget.onTagTap(widget.node.fullPath);
  }
}
