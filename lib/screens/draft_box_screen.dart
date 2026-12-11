import 'package:flutter/material.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/draft_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/note_editor.dart';
import 'package:provider/provider.dart';

/// 草稿箱：列出编辑器自动暂存的草稿，可继续编辑或删除。
///
/// 草稿默认保留 [DraftService.retention]，过期后打开本页时自动清理。
class DraftBoxScreen extends StatefulWidget {
  const DraftBoxScreen({super.key});

  @override
  State<DraftBoxScreen> createState() => _DraftBoxScreenState();
}

class _DraftBoxScreenState extends State<DraftBoxScreen> {
  final DraftService _draftService = DraftService();
  List<NoteDraft> _drafts = const [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadDrafts();
  }

  Future<void> _loadDrafts() async {
    final drafts = await _draftService.list();
    if (!mounted) {
      return;
    }
    setState(() {
      _drafts = drafts;
      _isLoading = false;
    });
  }

  Future<void> _openDraft(NoteDraft draft) async {
    final appProvider = Provider.of<AppProvider>(context, listen: false);
    Note? linkedNote;
    if (draft.noteId != null) {
      for (final note in appProvider.notes) {
        if (note.id == draft.noteId) {
          linkedNote = note;
          break;
        }
      }
    }
    final note = linkedNote;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => NoteEditor(
        initialContent: draft.content,
        currentNoteId: note?.id,
        preserveDraftOnClose: true,
        onSave: (content) async {
          if (content.trim().isEmpty) {
            return;
          }
          if (note != null) {
            await appProvider.updateNote(note, content);
          } else {
            await appProvider.createNote(content);
          }
        },
      ),
    );

    await _loadDrafts();
  }

  Future<void> _deleteDraft(NoteDraft draft) async {
    await _draftService.clear(draft.draftId);
    await _loadDrafts();
    if (mounted) {
      SnackBarUtils.showInfo(context, '草稿已删除');
    }
  }

  @override
  Widget build(BuildContext context) {
    // 整页铺在同一张素纸上：底纹由 [GlassScaffold] 负责，顶栏透明。
    return GlassScaffold(
      appBar: GlassScaffold.buildGlassAppBar(context, title: '草稿箱'),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _drafts.isEmpty
              ? _buildEmptyState()
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                  itemCount: _drafts.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (context, index) =>
                      _buildDraftCard(_drafts[index]),
                ),
    );
  }

  Widget _buildEmptyState() {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const GlassIconBadge(
              icon: Icons.drafts_outlined,
              size: 64,
              iconSize: 30,
            ),
            const SizedBox(height: 20),
            Text(
              '暂无草稿',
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
                  '编辑笔记时会自动暂存，误关编辑器也能在这里找回',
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

  Widget _buildDraftCard(NoteDraft draft) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final ink = theme.colorScheme.onSurface;
    final muted = theme.colorScheme.onSurfaceVariant;

    return PaperSurfaceCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      onTap: () => _openDraft(draft),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GlassIconBadge(
                icon: draft.isNewNote
                    ? Icons.add_circle_outline
                    : Icons.edit_note,
                size: 20,
                iconSize: 12,
              ),
              const SizedBox(width: 8),
              Text(
                draft.isNewNote ? '新笔记草稿' : '编辑草稿',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: accent,
                ),
              ),
              const Spacer(),
              Text(
                _formatTime(draft.updatedAt),
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 11.5,
                  color: muted.withValues(alpha: 0.72),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            _previewText(draft.content),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: 14,
              height: 1.55,
              color: ink.withValues(alpha: 0.92),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () => _deleteDraft(draft),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: muted,
              ),
              icon: const Icon(Icons.delete_outline, size: 16),
              label: Text(
                '删除',
                style: TextStyle(fontSize: 12, color: muted),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _previewText(String content) {
    final withoutImages = content.replaceAll(
      RegExp(r'!\[[^\]]*\]\([^)]*\)'),
      '[图片]',
    );
    final normalized = withoutImages.replaceAll(RegExp(r'\s+'), ' ').trim();
    return normalized.isEmpty ? '（空白草稿）' : normalized;
  }

  String _formatTime(DateTime time) {
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 1) {
      return '刚刚';
    }
    if (diff.inMinutes < 60) {
      return '${diff.inMinutes} 分钟前';
    }
    if (diff.inHours < 24) {
      return '${diff.inHours} 小时前';
    }
    if (diff.inDays < 7) {
      return '${diff.inDays} 天前';
    }
    return '${time.month}月${time.day}日';
  }
}
