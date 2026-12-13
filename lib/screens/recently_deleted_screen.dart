import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/utils/time_utils.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/slide_out_row.dart';
import 'package:provider/provider.dart';

/// 「最近删除」：软删笔记的回收站，支持恢复与彻底删除。
class RecentlyDeletedScreen extends StatefulWidget {
  const RecentlyDeletedScreen({super.key});

  /// 回收站保留期，超过后访问本页时自动清理。
  static const Duration retention = Duration(days: 30);

  @override
  State<RecentlyDeletedScreen> createState() => _RecentlyDeletedScreenState();
}

class _RecentlyDeletedScreenState extends State<RecentlyDeletedScreen> {
  bool _isLoading = true;
  List<Note> _notes = const [];

  /// 正在播放退场的条目：仍在 [_notes] 里，但已经从列表可见内容中摘掉。
  final Set<String> _leavingIds = <String>{};

  bool get _reduceMotion => MediaQuery.disableAnimationsOf(context);

  /// 真正还留在回收站里的条目（退场中的不算）。
  Iterable<Note> get _liveNotes =>
      _notes.where((note) => !_leavingIds.contains(note.id));

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// 重新读库。
  ///
  /// [showSpinner] 只在「整页数据都要换掉」时用（进入页面、清空回收站）；
  /// 下拉刷新自己已经在转圈，再切成全屏加载会把列表闪成一片白。
  Future<void> _load({bool showSpinner = true}) async {
    final provider = context.read<AppProvider>();
    if (showSpinner) {
      setState(() => _isLoading = true);
    }

    // 过期回收站数据在进入本页时惰性清理，避免启动路径多一次写库
    try {
      await DatabaseService()
          .purgeDeletedNotesOlderThan(RecentlyDeletedScreen.retention);
    } on Object catch (e) {
      debugPrint('最近删除: 过期清理失败: $e');
    }

    final notes = await provider.loadRecentlyDeletedNotes();

    if (!mounted) {
      return;
    }
    setState(() {
      _notes = notes;
      _leavingIds.retainWhere((id) => notes.any((note) => note.id == id));
      _isLoading = false;
    });
  }

  Future<void> _restore(Note note) async {
    final l10n = AppLocalizationsSimple.of(context);
    final provider = context.read<AppProvider>();
    final restored = await provider.restoreRecentlyDeletedNote(note.id);
    if (!mounted) {
      return;
    }
    if (!restored) {
      SnackBarUtils.showError(
        context,
        l10n?.restoreFailedRetry ?? '恢复失败，请重试',
      );
      return;
    }
    SnackBarUtils.showSuccess(context, l10n?.noteRestored ?? '笔记已恢复');
    _startExit(note.id);
  }

  Future<void> _purge(Note note) async {
    final l10n = AppLocalizationsSimple.of(context);
    final confirmed = await _confirm(
      title: l10n?.purgeForever ?? '彻底删除',
      content: l10n?.purgeForeverMessage ?? '这条笔记将被永久删除，无法恢复。',
      confirmText: l10n?.purgeForever ?? '彻底删除',
    );
    if (confirmed != true || !mounted) {
      return;
    }

    final purged =
        await context.read<AppProvider>().purgeRecentlyDeletedNote(note.id);
    if (!mounted) {
      return;
    }
    if (!purged) {
      SnackBarUtils.showError(
        context,
        l10n?.deleteFailedRetry ?? '删除失败，请重试',
      );
      return;
    }
    SnackBarUtils.showSuccess(context, l10n?.notePurged ?? '已彻底删除');
    _startExit(note.id);
  }

  Future<void> _purgeAll() async {
    final l10n = AppLocalizationsSimple.of(context);
    final count = _liveNotes.length;
    final confirmed = await _confirm(
      title: l10n?.purgeAllTitle ?? '清空最近删除',
      content: l10n?.purgeAllMessage(count) ?? '最近删除中的 $count 条笔记将被永久删除，无法恢复。',
      confirmText: l10n?.purgeAllAction ?? '全部删除',
    );
    if (confirmed != true || !mounted) {
      return;
    }

    final removed =
        await context.read<AppProvider>().purgeAllRecentlyDeletedNotes();
    if (!mounted) {
      return;
    }
    SnackBarUtils.showSuccess(
      context,
      l10n?.purgeAllSuccess(removed) ?? '已彻底删除 $removed 条笔记',
    );
    await _load();
  }

  /// 播放单行退场，动画结束才把条目从数据里摘掉。
  ///
  /// 减弱动态下直接摘：`SlideOutRow` 拿到零时长会在构建期同步回调
  /// `onExited`，等于在 build 里 `setState`，所以这条分支绕开它。
  void _startExit(String noteId) {
    if (!mounted) {
      return;
    }
    if (_reduceMotion) {
      _finishExit(noteId);
      return;
    }
    setState(() => _leavingIds.add(noteId));
  }

  void _finishExit(String noteId) {
    if (!mounted || !_notes.any((note) => note.id == noteId)) {
      return;
    }
    setState(() {
      _leavingIds.remove(noteId);
      _notes =
          _notes.where((note) => note.id != noteId).toList(growable: false);
    });
  }

  Future<bool?> _confirm({
    required String title,
    required String content,
    required String confirmText,
  }) =>
      showGlassDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(title),
          content: Text(content),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(AppLocalizationsSimple.of(context)?.cancel ?? '取消'),
            ),
            _HoldToConfirmButton(
              key: const ValueKey('hold_to_confirm'),
              label: confirmText,
              onConfirmed: () => Navigator.of(dialogContext).pop(true),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context);
    final theme = Theme.of(context);

    return GlassScaffold(
      appBar: GlassScaffold.buildGlassAppBar(
        context,
        title: l10n?.recentlyDeleted ?? '最近删除',
        actions: [
          if (_liveNotes.isNotEmpty)
            IconButton(
              tooltip: l10n?.emptyTrashAction ?? '清空',
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: _purgeAll,
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: AnimatedSwitcher(
        // 最后一条退场后列表会整块换成空态，淡入淡出比硬切自然。
        duration: _reduceMotion ? Duration.zero : AppTheme.motionNormal,
        switchInCurve: AppTheme.motionCurve,
        switchOutCurve: AppTheme.motionCurve,
        transitionBuilder: (child, animation) =>
            FadeTransition(opacity: animation, child: child),
        child: _buildBody(theme),
      ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    if (_isLoading) {
      return const Center(
        key: ValueKey('recently_deleted_loading'),
        child: CircularProgressIndicator(),
      );
    }

    if (_notes.isEmpty) {
      return KeyedSubtree(
        key: const ValueKey('recently_deleted_empty'),
        child: _buildEmptyState(theme),
      );
    }

    // 本帧快照：AnimatedSwitcher 的旧列表在淡出期间还可能被要求重建，
    // 直接读 `_notes` 会在条目刚被摘掉时越界。
    final notes = _notes;
    final leavingIds = Set<String>.unmodifiable(_leavingIds);

    return RefreshIndicator(
      key: const ValueKey('recently_deleted_list'),
      onRefresh: () => _load(showSpinner: false),
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        itemCount: notes.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          final note = notes[index];
          return SlideOutRow(
            key: ValueKey('exit_${note.id}'),
            leaving: leavingIds.contains(note.id),
            onExited: () => _finishExit(note.id),
            child: _buildNoteItem(note, theme),
          );
        },
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme) {
    final l10n = AppLocalizationsSimple.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const GlassIconBadge(
              icon: Icons.delete_outline_rounded,
              size: 64,
              iconSize: 30,
            ),
            const SizedBox(height: 20),
            Text(
              l10n?.recentlyDeletedEmpty ?? '最近删除是空的',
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
                  l10n?.recentlyDeletedRetention(
                        RecentlyDeletedScreen.retention.inDays,
                      ) ??
                      '删除的笔记会在这里保留 '
                          '${RecentlyDeletedScreen.retention.inDays} 天',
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

  Widget _buildNoteItem(Note note, ThemeData theme) {
    final l10n = AppLocalizationsSimple.of(context);
    final preview = _previewText(note.content);
    final ink = theme.colorScheme.onSurface;
    final muted = theme.colorScheme.onSurfaceVariant;
    final deletedAt = note.deletedAt;
    final String subtitle;
    if (deletedAt == null) {
      subtitle = l10n?.deletedAtUnknown ?? '删除时间未知';
    } else {
      final formatted = TimeUtils.formatDateTime(deletedAt);
      final label = l10n?.deletedAtLabel(formatted) ?? '删除于 $formatted';
      final relative =
          l10n?.relativeTime(deletedAt) ?? TimeUtils.getRelativeTime(deletedAt);
      final wrapped = l10n?.relativeTimeInParens(relative) ?? '（$relative）';
      subtitle = '$label$wrapped';
    }

    return PaperSurfaceCard(
      key: ValueKey('card_${note.id}'),
      padding: const EdgeInsets.fromLTRB(16, 12, 6, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 3),
            child: GlassIconBadge(
              icon: Icons.restore_from_trash_outlined,
              size: 22,
              iconSize: 13,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  preview.isEmpty ? (l10n?.untitledNote ?? '无标题笔记') : preview,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                    color: ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11.5,
                    height: 1.4,
                    color: muted.withValues(alpha: 0.72),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  l10n?.noteCharCount(note.content.length) ??
                      '共 ${note.content.length} 字',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11.5,
                    color: muted.withValues(alpha: 0.55),
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: l10n?.restoreAction ?? '恢复',
            icon: const Icon(Icons.restore, size: 20),
            onPressed: () => _restore(note),
          ),
          IconButton(
            tooltip: l10n?.purgeForever ?? '彻底删除',
            icon: Icon(
              Icons.delete_forever_outlined,
              size: 20,
              color: theme.colorScheme.error,
            ),
            onPressed: () => _purge(note),
          ),
        ],
      ),
    );
  }

  String _previewText(String content) {
    for (final line in content.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      return trimmed.replaceFirst(RegExp(r'^#{1,6}\s*'), '');
    }
    return '';
  }
}

/// 按住充能确认：不可逆操作不该被一次误触完成。
///
/// 按住 1.5s 期间警示红从左往右铺满，满格才回调；中途松手 160ms 回弹归零。
/// 充能进度本身就是防误触反馈，减弱动态下也保留，只是不再做额外缓动。
class _HoldToConfirmButton extends StatefulWidget {
  const _HoldToConfirmButton({
    required this.label,
    required this.onConfirmed,
    super.key,
  });

  /// 充能满格所需时长：够长到拦下误触，又不至于让人以为按钮没反应。
  static const Duration holdDuration = Duration(milliseconds: 1500);

  /// 中途松手的回弹时长，与全局快速动效同档。
  static const Duration releaseDuration = AppTheme.motionFast;

  /// 按钮文案（复用「彻底删除」/「全部删除」这类动词短语）。
  final String label;

  /// 充能满格后回调，由调用方关闭对话框。
  final VoidCallback onConfirmed;

  @override
  State<_HoldToConfirmButton> createState() => _HoldToConfirmButtonState();
}

class _HoldToConfirmButtonState extends State<_HoldToConfirmButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _charge = AnimationController(
    vsync: this,
    duration: _HoldToConfirmButton.holdDuration,
    reverseDuration: _HoldToConfirmButton.releaseDuration,
  )..addStatusListener(_handleStatus);

  /// 只给视觉用的进度：充能走线性，松手回弹用快出缓动。
  late final Animation<double> _progress = CurvedAnimation(
    parent: _charge,
    curve: Curves.linear,
    reverseCurve: AppTheme.motionCurve,
  );

  bool _confirmed = false;

  @override
  void dispose() {
    _charge.dispose();
    super.dispose();
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _confirm();
    }
  }

  void _confirm() {
    if (_confirmed) {
      return;
    }
    _confirmed = true;
    unawaited(HapticFeedback.mediumImpact());
    widget.onConfirmed();
  }

  void _beginCharge() {
    if (!_confirmed) {
      _charge.forward();
    }
  }

  void _cancelCharge() {
    if (!_confirmed) {
      _charge.reverse();
    }
  }

  /// 无障碍降级：读屏双击拿不到长按手势，直接充能到底。
  void _confirmWithoutHold() {
    if (_confirmed) {
      return;
    }
    _charge
      ..stop()
      ..value = 1;
    _confirm();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = theme.colorScheme.error;
    final onError = theme.colorScheme.onError;
    final labelStyle =
        theme.textTheme.labelLarge ?? const TextStyle(fontSize: 14);
    final radius = BorderRadius.circular(20);

    return Semantics(
      button: true,
      label: widget.label,
      onTap: _confirmWithoutHold,
      onLongPress: _confirmWithoutHold,
      excludeSemantics: true,
      child: Listener(
        onPointerDown: (_) => _beginCharge(),
        onPointerUp: (_) => _cancelCharge(),
        onPointerCancel: (_) => _cancelCharge(),
        // 描边走前景层：盖在铺开的红层上，按钮轮廓始终清晰。
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(color: error.withValues(alpha: 0.45)),
          ),
          child: ClipRRect(
            borderRadius: radius,
            // 宽度跟随文案（英文 “Delete Permanently” 比中文长得多）。
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 112, minHeight: 40),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: ColoredBox(color: error.withValues(alpha: 0.12)),
                  ),
                  Positioned.fill(
                    child: AnimatedBuilder(
                      animation: _progress,
                      builder: (context, child) => Align(
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: _progress.value,
                          heightFactor: 1,
                          child: child,
                        ),
                      ),
                      child: ColoredBox(color: error),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 10,
                    ),
                    child: AnimatedBuilder(
                      animation: _progress,
                      builder: (context, _) => Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: labelStyle.copyWith(
                          color: Color.lerp(
                            error,
                            onError,
                            Curves.easeIn.transform(_progress.value),
                          ),
                          fontWeight: FontWeight.w600,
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
    );
  }
}
