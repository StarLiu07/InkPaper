import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/note_preview_text.dart';
import 'package:intl/intl.dart';

/// 选择要引用的笔记（「引用笔记」对话框）。
///
/// 从 `note_editor.dart` 独立出来：它只吃 `isDarkMode / allNotes /
/// onReferenceSelected` 三个入参，跟编辑器状态机毫无关系，放在编辑器里
/// 会让那个文件多背 380 行。
class NoteReferenceDialog extends StatefulWidget {
  const NoteReferenceDialog({
    required this.isDarkMode,
    required this.allNotes,
    required this.onReferenceSelected,
    super.key,
  });
  final bool isDarkMode;
  final List<Note> allNotes;
  final ValueChanged<String> onReferenceSelected;

  @override
  State<NoteReferenceDialog> createState() => _NoteReferenceDialogState();
}

class _NoteReferenceDialogState extends State<NoteReferenceDialog> {
  final TextEditingController _searchController = TextEditingController();
  List<Note> _filteredNotes = [];

  @override
  void initState() {
    super.initState();
    _filteredNotes = widget.allNotes;
    _searchController.addListener(_filterNotes);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _filterNotes() {
    final query = _searchController.text.toLowerCase();
    setState(() {
      if (query.isEmpty) {
        _filteredNotes = widget.allNotes;
      } else {
        _filteredNotes = widget.allNotes
            .where((note) => note.content.toLowerCase().contains(query))
            .toList();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = widget.isDarkMode;
    final l10n = AppLocalizationsSimple.of(context);
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final secondary =
        theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.72);
    final borderRadius = BorderRadius.circular(22);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20),
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          boxShadow: isDark
              ? const <BoxShadow>[]
              : <BoxShadow>[
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.10),
                    blurRadius: 24,
                    offset: const Offset(0, 10),
                  ),
                ],
        ),
        child: ClipRRect(
          borderRadius: borderRadius,
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: (isDark ? AppTheme.darkCardColor : AppTheme.surfaceColor)
                    .withValues(alpha: 0.94),
                borderRadius: borderRadius,
                border: Border.fromBorderSide(
                  AppTheme.hairlineBorder(isDark),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 标题区域
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 22, 24, 16),
                    child: Column(
                      children: [
                        GlassIconBadge(
                          icon: Icons.link_rounded,
                          color: accent,
                          size: 44,
                          iconSize: 22,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          l10n?.addNoteReference ?? '添加笔记引用',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontSize: 18,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          l10n?.selectNoteToReference ?? '选择要引用的笔记，建立笔记间的关联关系',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            height: 1.45,
                            color: secondary,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // 搜索框：底纹与描边交给全站 inputDecorationTheme
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                    child: TextField(
                      controller: _searchController,
                      decoration: InputDecoration(
                        hintText: l10n?.searchNoteContent ?? '搜索笔记内容...',
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          color: accent.withValues(alpha: 0.8),
                        ),
                      ),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                  ),

                  // 笔记列表
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 350),
                      child: _filteredNotes.isEmpty
                          ? _buildEmptyState(theme, accent, secondary, l10n)
                          : _buildNoteList(theme, accent, secondary, l10n),
                    ),
                  ),

                  // 底部按钮
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
                    child: SizedBox(
                      width: double.infinity,
                      child: TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: Text(l10n?.cancel ?? '取消'),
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

  /// 没有笔记 / 搜索无结果。
  Widget _buildEmptyState(
    ThemeData theme,
    Color accent,
    Color secondary,
    AppLocalizationsSimple? l10n,
  ) {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        children: [
          GlassIconBadge(
            icon: widget.allNotes.isEmpty
                ? Icons.note_outlined
                : Icons.search_off,
            size: 56,
            iconSize: 24,
            color: accent.withValues(alpha: 0.7),
          ),
          const SizedBox(height: 16),
          Text(
            widget.allNotes.isEmpty
                ? (l10n?.noNotesToReference ?? '暂无笔记可引用')
                : (l10n?.noMatchingNotes ?? '没有找到相关笔记'),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            widget.allNotes.isEmpty
                ? (l10n?.createNotesFirstToReference ?? '先创建一些笔记再来建立引用关系')
                : (l10n?.tryOtherKeywords ?? '试试其他关键词'),
            textAlign: TextAlign.center,
            style: theme.textTheme.labelSmall?.copyWith(color: secondary),
          ),
        ],
      ),
    );
  }

  /// 搜索结果列表。
  Widget _buildNoteList(
    ThemeData theme,
    Color accent,
    Color secondary,
    AppLocalizationsSimple? l10n,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
          child: Row(
            children: [
              GlassIconBadge(
                icon: Icons.notes_rounded,
                color: accent,
                size: 20,
                iconSize: 12,
              ),
              const SizedBox(width: 6),
              Text(
                l10n?.foundNotesCount.replaceAll(
                      '{count}',
                      '${_filteredNotes.length}',
                    ) ??
                    '找到 ${_filteredNotes.length} 个笔记',
                style: theme.textTheme.labelMedium?.copyWith(color: accent),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            itemCount: _filteredNotes.length,
            itemBuilder: (context, index) {
              final note = _filteredNotes[index];
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: PaperSurfaceCard(
                  borderRadius: 14,
                  padding: const EdgeInsets.all(10),
                  onTap: () => widget.onReferenceSelected(note.id),
                  child: Row(
                    children: [
                      const GlassIconBadge(
                        icon: Icons.article_outlined,
                        size: 30,
                        iconSize: 16,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            NotePreviewText(
                              content: note.content,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                color: theme.colorScheme.onSurface,
                              ),
                              maxLines: 2,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              DateFormat('yyyy-MM-dd HH:mm').format(
                                note.createdAt,
                              ),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: secondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        Icons.add_link_rounded,
                        size: 16,
                        color: accent.withValues(alpha: 0.8),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
