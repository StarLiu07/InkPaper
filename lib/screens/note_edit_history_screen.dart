import 'package:flutter/material.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/note_edit_history_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/memos_content_helper.dart';
import 'package:inkpaper/utils/principle_decision_helper.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/note_image_grid.dart';
import 'package:inkpaper/widgets/note_preview_text.dart';
import 'package:inkpaper/widgets/note_video_card.dart';
import 'package:provider/provider.dart';

/// 笔记历史版本列表（参考 flomo 编辑历史）。
///
/// 每个条目是一份完整正文快照：点开看全文，满意就一键恢复。
/// 恢复前会把当前内容先存进历史，所以恢复本身是可撤销的（再恢复回去即可）。
class NoteEditHistoryScreen extends StatefulWidget {
  const NoteEditHistoryScreen({required this.noteId, super.key});

  final String noteId;

  @override
  State<NoteEditHistoryScreen> createState() => _NoteEditHistoryScreenState();
}

class _NoteEditHistoryScreenState extends State<NoteEditHistoryScreen> {
  List<NoteEditHistoryEntry>? _entries;

  /// 当前笔记是否是原则笔记（原则演进史永久保留）。
  bool _isPrinciple = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// 定位当前笔记。
  ///
  /// 先查内存里的 Provider（首页分页切片之外的笔记不在 `notes` 里，但不能
  /// 因此判「笔记不存在」）；再回退数据库。测试环境可能既没有 Provider 也
  /// 没有打开过数据库，任何一条链路失败都只当「定位不到」。
  Future<Note?> _resolveNote() async {
    try {
      final note = Provider.of<AppProvider>(
        context,
        listen: false,
      ).getNoteById(widget.noteId);
      if (note != null) {
        return note;
      }
    } on Object catch (e) {
      debugPrint('NoteEditHistoryScreen: 从 Provider 获取笔记失败: $e');
    }
    try {
      return await DatabaseService().getNoteById(widget.noteId);
    } on Object catch (e) {
      debugPrint('NoteEditHistoryScreen: 从数据库获取笔记失败: $e');
      return null;
    }
  }

  Future<void> _load() async {
    final note = await _resolveNote();
    final isPrinciple =
        note != null && PrincipleDecisionHelper.isPrincipleNote(note);
    final entries = await NoteEditHistoryService.instance.listSnapshots(
      widget.noteId,
      permanent: isPrinciple,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _entries = entries;
      _isPrinciple = isPrinciple;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizationsSimple.of(context);
    return GlassScaffold(
      appBar: GlassScaffold.buildGlassAppBar(
        context,
        title: l10n?.noteHistory ?? '历史版本',
      ),
      body: _entries == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : _entries!.isEmpty
              ? _buildEmptyState(theme, l10n)
              : RefreshIndicator(
                  onRefresh: () async {
                    await _load();
                  },
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                    itemCount: _entries!.length + (_isPrinciple ? 1 : 0),
                    separatorBuilder: (context, index) =>
                        const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      if (_isPrinciple && index == 0) {
                        return _PermanentHistoryBanner(
                          text: l10n?.principleHistoryPermanentBanner ??
                              '原则演进史永久保留，不受 20 份 / 30 天清理限制',
                        );
                      }
                      final entry = _entries![index - (_isPrinciple ? 1 : 0)];
                      return _HistoryCard(
                        entry: entry,
                        onTap: () => _showEntryDetail(entry),
                      );
                    },
                  ),
                ),
    );
  }

  Widget _buildEmptyState(ThemeData theme, AppLocalizationsSimple? l10n) {
    final muted = theme.colorScheme.onSurfaceVariant;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const GlassIconBadge(
              icon: Icons.history_rounded,
              size: 64,
              iconSize: 30,
            ),
            const SizedBox(height: 20),
            Text(
              l10n?.noHistory ?? '暂无历史版本',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: PaperSurfaceCard(
                padding: const EdgeInsets.all(14),
                child: Text(
                  _isPrinciple
                      ? (l10n?.principleHistoryPermanentHint ??
                          '原则的演进史会永久保留，不受份数与时间限制')
                      : (l10n?.noHistoryHint ??
                          '每次保存和编辑过程都会自动留档，最多保留 20 份、30 天内的版本'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12.5,
                    height: 1.6,
                    color: muted.withValues(alpha: 0.8),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 查看全文 + 恢复入口。
  void _showEntryDetail(NoteEditHistoryEntry entry) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final ink = theme.colorScheme.onSurface;
    final muted = theme.colorScheme.onSurfaceVariant;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final l10n = AppLocalizationsSimple.of(context);

    showGlassBottomSheet<void>(
      context: context,
      builder: (sheetContext) {
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.78,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Text(
                  _formatTime(entry.createdAt),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: NoteHistorySnapshotView(
                    content: entry.content,
                    textColor: ink,
                    accentColor: accent,
                  ),
                ),
              ),
              SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(sheetContext).pop(),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: muted,
                          side: BorderSide(
                            color: muted.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Text(l10n?.cancel ?? '取消'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: GlassPrimaryButton(
                        label: l10n?.restoreVersion ?? '恢复此版本',
                        minimumSize: const Size(0, 40),
                        onPressed: () {
                          Navigator.of(sheetContext).pop();
                          _restore(entry);
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 恢复版本：先把当前内容存进历史（恢复可撤销），再写回笔记。
  Future<void> _restore(NoteEditHistoryEntry entry) async {
    final appProvider = Provider.of<AppProvider>(context, listen: false);
    final note = await _resolveNote();
    if (!mounted) {
      return;
    }
    final l10n = AppLocalizationsSimple.of(context);
    if (note == null) {
      if (mounted) {
        SnackBarUtils.showError(context, l10n?.restoreFailed ?? '恢复失败');
      }
      return;
    }

    await NoteEditHistoryService.instance.addSnapshot(
      noteId: note.id,
      content: note.content,
      permanent: PrincipleDecisionHelper.isPrincipleNote(note) ||
          PrincipleDecisionHelper.isPrincipleContent(entry.content),
    );
    final ok = await appProvider.updateNote(note, entry.content);
    if (!mounted) {
      return;
    }
    if (ok) {
      SnackBarUtils.showSuccess(context, l10n?.versionRestored ?? '已恢复该版本');
      Navigator.of(context).pop();
    } else {
      SnackBarUtils.showError(context, l10n?.restoreFailed ?? '恢复失败');
    }
  }

  static String _formatTime(DateTime time) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)} '
        '${two(time.hour)}:${two(time.minute)}';
  }
}

/// 「原则演进史永久保留」提示横幅。
class _PermanentHistoryBanner extends StatelessWidget {
  const _PermanentHistoryBanner({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PaperSurfaceCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const GlassIconBadge(icon: Icons.all_inclusive_rounded, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 12,
                height: 1.5,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 单个版本卡片：时间 + 内容预览。
class _HistoryCard extends StatelessWidget {
  const _HistoryCard({
    required this.entry,
    required this.onTap,
  });

  final NoteEditHistoryEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizationsSimple.of(context);
    final preview = _preview(entry.content);
    final ink = theme.colorScheme.onSurface;
    final muted = theme.colorScheme.onSurfaceVariant;

    return PaperSurfaceCard(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const GlassIconBadge(icon: Icons.history_rounded, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _formatTime(entry.createdAt),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
              ),
              Text(
                '${entry.content.length} ${l10n?.characters ?? '字符'}',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 11.5,
                  color: muted.withValues(alpha: 0.72),
                ),
              ),
            ],
          ),
          if (preview.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              preview,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                height: 1.5,
                color: muted.withValues(alpha: 0.92),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 预览：图片行折叠成「[图片]」，空行压掉。
  static String _preview(String content) {
    final lines = <String>[];
    for (final line in content.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.startsWith('![')) {
        lines.add('[图片]');
        continue;
      }
      if (trimmed.isEmpty) {
        continue;
      }
      lines.add(trimmed);
    }
    return lines.join('\n');
  }

  static String _formatTime(DateTime time) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)} '
        '${two(time.hour)}:${two(time.minute)}';
  }
}

/// 历史快照正文视图。
///
/// 快照里只存 markdown：图片、视频都是 `![](path)` 路径引用。之前这里直接
/// 用了 SelectableText，用户只能看到一串 `![](...)` 语法，图片永远出不来。
/// 现在与详情页走同一套口径：正文交给 NotePreviewText（图片语法被剥掉），
/// 图片/视频单独渲染；两者互斥，和详情页一致。
class NoteHistorySnapshotView extends StatelessWidget {
  const NoteHistorySnapshotView({
    required this.content,
    required this.textColor,
    required this.accentColor,
    this.selectable = true,
    super.key,
  });

  final String content;
  final Color textColor;
  final Color accentColor;

  /// 快照正文保留长按选择/复制（这里没有「点进编辑态」的冲突）。
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final imagePaths = MemosContentHelper.extractMarkdownImagePaths(content);
    final videoPaths = MemosContentHelper.extractMarkdownVideoPaths(content);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        NotePreviewText(
          content: content,
          style: TextStyle(fontSize: 14, height: 1.55, color: textColor),
          // 与详情页一致：空行按完整行高走，长快照不截断
          compactBlankLines: false,
          parseLimit: content.length,
          selectable: selectable,
          accentColor: accentColor,
        ),
        if (videoPaths.isNotEmpty) ...[
          const SizedBox(height: 16),
          NoteVideoCard(videoPath: videoPaths.first),
        ] else if (imagePaths.isNotEmpty) ...[
          const SizedBox(height: 16),
          NoteImageGrid(imagePaths: imagePaths),
        ],
      ],
    );
  }
}
