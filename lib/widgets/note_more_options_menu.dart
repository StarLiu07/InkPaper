import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/config/app_config.dart' as Config;
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/note_reference.dart';
import 'package:inkpaper/utils/principle_decision_helper.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/note_action_card.dart';
import 'package:inkpaper/widgets/note_actions_ui.dart';
import 'package:inkpaper/widgets/principle_editor_sheet.dart';
import 'package:provider/provider.dart';

/// 🎨 笔记更多选项菜单（flomo 式悬浮卡片）
///
/// 锚定在点击的「⋯」按钮旁边弹出，而不是铺满屏幕的底部面板：
/// - 顶部独立一块：分享 / 编辑 / 复制
/// - 中间：其余操作（内容超高时在这一块里滚动）
/// - 底部固定：字数统计 / 创建时间 / 最后编辑
class NoteMoreOptionsMenu {
  /// 卡片宽度上限（逻辑像素）
  static const double _maxWidth = 300;

  /// 卡片高度上限占屏幕比例，避免又变成「铺满整屏」
  static const double _maxHeightRatio = 0.66;

  /// 显示更多选项菜单（在点击位置附近弹出）
  static Future<void> show({
    required BuildContext context,
    required Note note,
    VoidCallback? onNoteUpdated,
    // 覆盖默认删除行为（例如示例笔记只提示、不落库）。
    VoidCallback? onDeleteOverride,
    // 列表页注入的行退场动效，菜单里的删除也要走一遍
    Future<void> Function()? playDeleteExit,
    // 详情页顶栏没有独立 AI 摘要按钮了，由菜单补上这个入口；
    // 其他调用方传 null 就不显示。
    VoidCallback? onAiSummary,
  }) {
    final box = context.findRenderObject() as RenderBox?;
    final anchor = box != null && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : Rect.fromLTWH(
            MediaQuery.sizeOf(context).width - 48,
            MediaQuery.paddingOf(context).top + 56,
            32,
            32,
          );

    return _showAnchoredMenu(
      context: context,
      note: note,
      anchor: anchor,
      onNoteUpdated: onNoteUpdated,
      onDeleteOverride: onDeleteOverride,
      onAiSummary: onAiSummary,
      playDeleteExit: playDeleteExit,
    );
  }

  /// 内部方法：在锚点附近渲染悬浮卡片 + 统一处理选项
  static Future<void> _showAnchoredMenu({
    required BuildContext context,
    required Note note,
    required Rect anchor,
    VoidCallback? onNoteUpdated,
    VoidCallback? onDeleteOverride,
    VoidCallback? onAiSummary,
    Future<void> Function()? playDeleteExit,
  }) {
    final localizations = AppLocalizationsSimple.of(context);
    var currentNote = note;

    // 用于在异步操作后刷新笔记数据
    Future<void> reloadNote() async {
      final appProvider = Provider.of<AppProvider>(context, listen: false);
      final updatedNote = appProvider.notes.firstWhere(
        (n) => n.id == currentNote.id,
        orElse: () => currentNote,
      );
      currentNote = updatedNote;
    }

    return showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'note-more-options',
      // 只留极淡的遮罩，保持「悬浮」观感，不压暗整页
      barrierColor: Colors.black.withValues(alpha: 0.06),
      transitionDuration: const Duration(milliseconds: 140),
      pageBuilder: (dialogContext, _, __) => CustomSingleChildLayout(
        delegate: _AnchoredMenuLayout(
          anchor: anchor,
          gap: 6,
          margin: 12,
          maxWidth: _maxWidth,
          maxHeightRatio: _maxHeightRatio,
        ),
        child: _buildCard(
          dialogContext,
          currentNote,
          localizations,
          showAiSummary: onAiSummary != null,
        ),
      ),
      transitionBuilder: (dialogContext, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.94, end: 1).animate(curved),
            alignment: Alignment.topRight,
            child: child,
          ),
        );
      },
    ).then((value) async {
      if (value == null) {
        return;
      }
      if (!context.mounted) {
        return;
      }

      switch (value) {
        case 'share':
          await NoteActionsUi.showShareOptions(
            context: context,
            note: currentNote,
          );
          break;
        case 'copy':
          await Clipboard.setData(ClipboardData(text: currentNote.content));
          if (context.mounted) {
            SnackBarUtils.showSuccess(
              context,
              localizations?.copiedToClipboard ?? '已复制到剪贴板',
            );
          }
          break;
        case 'edit':
          await NoteActionsUi.editNote(
            context: context,
            note: currentNote,
            onUpdated: () {
              reloadNote();
              onNoteUpdated?.call();
            },
          );
          break;
        case 'pin':
          await NoteActionsUi.togglePin(
            context: context,
            note: currentNote,
            onUpdated: () {
              reloadNote();
              onNoteUpdated?.call();
            },
          );
          break;
        case 'ai_summary':
          onAiSummary?.call();
          break;
        case 'reference':
          await NoteActionsUi.showReferences(
            context: context,
            note: currentNote,
          );
          break;
        case 'distill_principle':
          {
            // 把当前笔记预挂成新原则的「来源证据」，用户不用再手找一遍。
            final evidenceRef = NoteReference(
              currentNote.id,
              title: PrincipleDecisionHelper.extractNoteTitle(currentNote),
            );
            final created = await PrincipleEditorSheet.show(
              context,
              initialEvidenceRefs: [evidenceRef],
            );
            if (created != null) {
              onNoteUpdated?.call();
            }
            break;
          }
        case 'reminder':
          final result = await NoteActionsUi.showReminderSettings(
            context: context,
            note: currentNote,
            onUpdated: () {
              reloadNote();
              onNoteUpdated?.call();
            },
          );
          // 🔥 显示通知
          if (context.mounted) {
            if (result ?? false) {
              SnackBarUtils.showSuccess(context, '设置成功');
            } else if (result == false) {
              SnackBarUtils.showError(context, '设置失败');
            }
          }
          break;
        case 'change_time':
          await _showChangeTimeDialog(
            context: context,
            note: currentNote,
            onUpdated: () {
              reloadNote();
              onNoteUpdated?.call();
            },
          );
          break;
        case 'history':
          await context.push('/note-history/${currentNote.id}');
          unawaited(reloadNote());
          onNoteUpdated?.call();
          break;
        case 'delete':
          {
            // 示例笔记等特殊场景由调用方接管删除行为
            final override = onDeleteOverride;
            if (override != null) {
              override();
              break;
            }
            await NoteActionsUi.deleteNote(
              context: context,
              note: currentNote,
              playExit: playDeleteExit,
              onDeleted: () {
                onNoteUpdated?.call();
              },
            );
            break;
          }
      }
    });
  }

  /// 悬浮卡片本体：快捷操作块 + 操作列表 + 底部元信息。
  static Widget _buildCard(
    BuildContext context,
    Note note,
    AppLocalizationsSimple? localizations, {
    bool showAiSummary = false,
  }) {
    final theme = Theme.of(context);
    final isDarkMode = theme.brightness == Brightness.dark;
    final secondaryText = theme.colorScheme.onSurface.withValues(alpha: 0.62);
    // 原则笔记自己不能再「提炼为原则」（避免自我引用的套娃）。
    final isPrinciple = PrincipleDecisionHelper.isPrincipleNote(note);

    void select(String value) => Navigator.of(context).pop(value);

    return NoteActionCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 顶部独立操作块：分享 / 编辑 / 复制
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.sm,
              AppSpacing.sm,
              AppSpacing.sm,
              AppSpacing.xs,
            ),
            child: Row(
              children: [
                _buildQuickAction(
                  icon: Icons.ios_share_rounded,
                  label: localizations?.share ?? '分享',
                  labelColor: theme.colorScheme.onSurface,
                  isDark: isDarkMode,
                  onTap: () => select('share'),
                ),
                _buildQuickAction(
                  icon: Icons.edit_rounded,
                  label: localizations?.edit ?? '编辑',
                  labelColor: theme.colorScheme.onSurface,
                  isDark: isDarkMode,
                  onTap: () => select('edit'),
                ),
                _buildQuickAction(
                  icon: Icons.copy_rounded,
                  label: localizations?.copyNote ?? '复制',
                  labelColor: theme.colorScheme.onSurface,
                  isDark: isDarkMode,
                  onTap: () => select('copy'),
                ),
              ],
            ),
          ),
          const NoteActionCardDivider(),
          // 其它操作（超高时只让这一块滚动）
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xs,
              ),
              child: Column(
                spacing: AppSpacing.xs,
                children: [
                  _buildSheetAction(
                    icon: note.isPinned
                        ? Icons.push_pin
                        : Icons.push_pin_outlined,
                    label: note.isPinned
                        ? (localizations?.unpinNote ?? '取消置顶')
                        : (localizations?.pinNote ?? '置顶'),
                    onTap: () => select('pin'),
                  ),
                  if (showAiSummary)
                    _buildSheetAction(
                      icon: Icons.article_outlined,
                      label: localizations?.aiSummary ?? 'AI摘要',
                      onTap: () => select('ai_summary'),
                    ),
                  _buildSheetAction(
                    icon: Icons.account_tree_outlined,
                    label: localizations?.referenceDetails ?? '引用详情',
                    onTap: () => select('reference'),
                  ),
                  if (!isPrinciple)
                    _buildSheetAction(
                      icon: Icons.lightbulb_outline_rounded,
                      label: localizations?.principleDistillFromNote ?? '提炼为原则',
                      onTap: () => select('distill_principle'),
                    ),
                  if (Config.AppConfig.enableReminders)
                    _buildSheetAction(
                      icon: Icons.alarm_add,
                      label: localizations?.setReminder ?? '提醒设置',
                      onTap: () => select('reminder'),
                      trailing: note.reminderTime != null
                          ? Text(
                              localizations?.reminderSet ?? '已设置',
                              style: TextStyle(
                                fontSize: 13,
                                color: secondaryText,
                              ),
                            )
                          : null,
                    ),
                  _buildSheetAction(
                    icon: Icons.access_time_rounded,
                    label: localizations?.changeTime ?? '修改时间',
                    onTap: () => select('change_time'),
                  ),
                  _buildSheetAction(
                    icon: Icons.history_rounded,
                    label: localizations?.noteHistory ?? '历史版本',
                    onTap: () => select('history'),
                  ),
                  // 破坏性操作与高频操作之间加发丝线与额外间距，避免单手误触
                  const SizedBox(height: AppSpacing.xs),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xs,
                    ),
                    child: SizedBox(
                      height: 0.75,
                      child: ColoredBox(
                        color: AppTheme.hairlineColor(isDarkMode),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  _buildSheetAction(
                    icon: Icons.delete_rounded,
                    label: localizations?.delete ?? '删除',
                    isDanger: true,
                    onTap: () => select('delete'),
                  ),
                ],
              ),
            ),
          ),
          const NoteActionCardDivider(),
          // 元信息固定在卡片最下面
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildMetaRow(
                  localizations?.characterCount ?? '字数统计',
                  '${note.content.length}',
                  secondaryText,
                ),
                _buildMetaRow(
                  localizations?.createdTime ?? '创建时间',
                  _formatMenuTime(note.createdAt),
                  secondaryText,
                ),
                _buildMetaRow(
                  localizations?.lastEdited ?? '最后编辑',
                  _formatMenuTime(note.updatedAt),
                  secondaryText,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 顶部圆形图标按钮（flomo 快捷操作）。
  static Widget _buildQuickAction({
    required IconData icon,
    required String label,
    required Color labelColor,
    required bool isDark,
    required VoidCallback onTap,
  }) =>
      Expanded(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.md),
          canRequestFocus: false,
          hoverColor: Colors.transparent,
          splashFactory: NoSplash.splashFactory,
          highlightColor: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : AppTheme.textPrimaryColor.withValues(alpha: 0.06),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
            child: Column(
              children: [
                GlassIconBadge(icon: icon, size: 40, iconSize: 19),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  label,
                  style: TextStyle(fontSize: 12, color: labelColor),
                ),
              ],
            ),
          ),
        ),
      );

  /// 元信息行（次要墨色小字，左侧标签右侧值）。
  static Widget _buildMetaRow(String label, String value, Color? color) =>
      Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.xs),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 12, color: color)),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                value,
                style: TextStyle(
                  fontSize: 12,
                  color: color,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      );

  /// 长列表里的操作行。
  static Widget _buildSheetAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool isDanger = false,
    Widget? trailing,
  }) =>
      _MenuActionRow(
        icon: icon,
        label: label,
        onTap: onTap,
        isDanger: isDanger,
        trailing: trailing,
      );

  static String _formatMenuTime(DateTime time) {
    // 不 toLocal：Memos 同步来的时间是「本地挂钟值 + UTC 标记」，
    // 字段值本身就是用户看到的那个时间（见 formatNoteTimestamp 的说明）。
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)} '
        '${two(time.hour)}:${two(time.minute)}';
  }

  /// 显示修改时间对话框
  static Future<void> _showChangeTimeDialog({
    required BuildContext context,
    required Note note,
    required VoidCallback onUpdated,
  }) async {
    final appProvider = Provider.of<AppProvider>(context, listen: false);
    final localizations = AppLocalizationsSimple.of(context);

    debugPrint('🕐 [ChangeTime] 开始修改时间');
    debugPrint('🕐 [ChangeTime] 笔记ID: ${note.id}');
    debugPrint('🕐 [ChangeTime] 当前updatedAt: ${note.updatedAt}');
    debugPrint('🕐 [ChangeTime] 当前createdAt: ${note.createdAt}');

    final selectedDate = note.updatedAt;
    final selectedTime = TimeOfDay.fromDateTime(note.updatedAt);

    // 显示日期选择器
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: selectedDate,
      firstDate: DateTime(1970), // 允许选择很早的时间
      lastDate: DateTime.now().add(const Duration(days: 3650)), // 允许选择未来10年
      locale: Localizations.localeOf(context), // 明确指定locale
      helpText: localizations?.selectDate ?? '选择日期',
      cancelText: localizations?.cancel ?? '取消',
      confirmText: localizations?.confirm ?? '确定',
      builder: (context, child) {
        // 修复宽度溢出问题
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return Theme(
          data: Theme.of(context).copyWith(
            dialogTheme: DialogThemeData(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.xl),
                side: AppTheme.hairlineBorder(isDark),
              ),
            ),
          ),
          child: child!,
        );
      },
    );

    if (pickedDate == null || !context.mounted) {
      debugPrint('🕐 [ChangeTime] 用户取消选择日期或context已销毁');
      return;
    }

    debugPrint('🕐 [ChangeTime] 用户选择的日期: $pickedDate');

    // 显示时间选择器
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: selectedTime,
      helpText: localizations?.selectTime ?? '选择时间',
      cancelText: localizations?.cancel ?? '取消',
      confirmText: localizations?.confirm ?? '确定',
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          dialogTheme: DialogThemeData(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.xl),
              side: AppTheme.hairlineBorder(
                Theme.of(context).brightness == Brightness.dark,
              ),
            ),
          ),
        ),
        child: child!,
      ),
    );

    if (pickedTime == null || !context.mounted) {
      debugPrint('🕐 [ChangeTime] 用户取消选择时间或context已销毁');
      return;
    }

    debugPrint('🕐 [ChangeTime] 用户选择的时间: $pickedTime');

    // 合并日期和时间
    final newDateTime = DateTime(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      pickedTime.hour,
      pickedTime.minute,
    );

    debugPrint('🕐 [ChangeTime] 合并后的新时间: $newDateTime');
    debugPrint('🕐 [ChangeTime] 原始时间: ${note.updatedAt}');

    // 更新笔记时间（仅本地操作，不同步到服务器）
    try {
      final updatedNote = note.copyWith(
        updatedAt: newDateTime,
        // ✅ 保持已同步状态，避免触发服务器同步
        // 因为 Memos API 不支持自定义 updatedAt，修改时间是纯本地功能
        isSynced: note.isSynced,
      );

      debugPrint(
        '🕐 [ChangeTime] 创建updatedNote，新的updatedAt: ${updatedNote.updatedAt}',
      );
      debugPrint('🕐 [ChangeTime] 直接更新本地数据库和内存，不同步到服务器');

      // ✅ 直接更新本地数据库，不触发服务器同步
      await appProvider.updateNoteLocally(updatedNote);

      debugPrint('🕐 [ChangeTime] 本地更新完成');

      if (context.mounted) {
        SnackBarUtils.showSuccess(
          context,
          localizations?.timeUpdated ?? '时间已更新',
        );
        debugPrint('🕐 [ChangeTime] 调用onUpdated回调');
        onUpdated();
      }
    } on Object catch (e, stackTrace) {
      debugPrint('🕐 [ChangeTime] ❌ 更新失败: $e');
      debugPrint('🕐 [ChangeTime] ❌ 堆栈: $stackTrace');
      if (context.mounted) {
        SnackBarUtils.showError(
          context,
          localizations?.timeUpdateFailed ?? '时间更新失败',
        );
      }
    }
  }
}

/// 菜单操作行：AppRadius.md 圆角 + 48dp 触控高度，危险项用语义红淡底隔离。
class _MenuActionRow extends StatelessWidget {
  const _MenuActionRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.isDanger = false,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool isDanger;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final radius = BorderRadius.circular(AppRadius.md);
    final textColor = isDanger ? AppTheme.errorColor : onSurface;
    final iconColor =
        isDanger ? AppTheme.errorColor : onSurface.withValues(alpha: 0.62);
    return InkWell(
      onTap: onTap,
      borderRadius: radius,
      canRequestFocus: false,
      hoverColor: Colors.transparent,
      splashFactory: NoSplash.splashFactory,
      highlightColor: isDark
          ? Colors.white.withValues(alpha: 0.08)
          : AppTheme.textPrimaryColor.withValues(alpha: 0.06),
      child: Ink(
        decoration: BoxDecoration(
          color: isDanger
              ? AppTheme.errorColor.withValues(alpha: isDark ? 0.14 : 0.08)
              : Colors.transparent,
          borderRadius: radius,
          border: isDanger
              ? Border.all(
                  color: AppTheme.errorColor.withValues(alpha: 0.22),
                  width: 0.75,
                )
              : null,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            child: Row(
              children: [
                Icon(icon, size: 20, color: iconColor),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: isDanger ? FontWeight.w600 : FontWeight.w400,
                      color: textColor,
                    ),
                  ),
                ),
                if (trailing != null) trailing!,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 把悬浮卡片摆到锚点（「⋯」按钮）附近：优先向下展开，放不下就向上，
/// 左右方向贴住按钮并夹在屏幕安全边距内。
class _AnchoredMenuLayout extends SingleChildLayoutDelegate {
  const _AnchoredMenuLayout({
    required this.anchor,
    required this.gap,
    required this.margin,
    required this.maxWidth,
    required this.maxHeightRatio,
  });

  final Rect anchor;
  final double gap;
  final double margin;
  final double maxWidth;
  final double maxHeightRatio;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final width = math.min(maxWidth, constraints.maxWidth - margin * 2);
    final maxHeight = math.min(
      constraints.maxHeight * maxHeightRatio,
      constraints.maxHeight - margin * 2,
    );
    return BoxConstraints(
      minWidth: width,
      maxWidth: width,
      maxHeight: maxHeight,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final maxLeft = size.width - margin - childSize.width;
    final left = (anchor.right - childSize.width)
        .clamp(margin, math.max(margin, maxLeft))
        .toDouble();

    final below = anchor.bottom + gap;
    final above = anchor.top - gap - childSize.height;

    double top;
    if (below + childSize.height <= size.height - margin) {
      top = below;
    } else if (above >= margin) {
      top = above;
    } else {
      // 上下都放不下：贴着屏幕底部往上摆
      top = math.max(margin, size.height - margin - childSize.height);
    }

    return Offset(left, top);
  }

  @override
  bool shouldRelayout(_AnchoredMenuLayout oldDelegate) =>
      anchor != oldDelegate.anchor ||
      gap != oldDelegate.gap ||
      margin != oldDelegate.margin ||
      maxWidth != oldDelegate.maxWidth ||
      maxHeightRatio != oldDelegate.maxHeightRatio;
}
