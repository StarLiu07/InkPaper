import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/reminder_notification_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/reminder_notification_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/responsive_utils.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:provider/provider.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen>
    with TickerProviderStateMixin {
  bool _isLoading = false;
  final ReminderNotificationService _reminderService =
      ReminderNotificationService();

  // 🔥 通知列表
  List<UnifiedNotification> _unifiedNotifications = [];

  // 动画控制器
  late AnimationController _fadeController;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();

    // 初始化动画
    _fadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _fadeAnimation = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: _fadeController, curve: Curves.easeOut),
    );

    // 页面加载后立即刷新通知
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        Provider.of<AppProvider>(context, listen: false)
            .refreshUnreadAnnouncementsCount();
        _loadAllNotifications();
      }
    });
  }

  @override
  void dispose() {
    _fadeController.dispose();
    super.dispose();
  }

  /// 🔥 加载所有通知（提醒通知）
  Future<void> _loadAllNotifications() async {
    try {
      // 获取提醒通知
      final reminderNotifications =
          await _reminderService.getAllReminderNotifications();
      final reminders =
          reminderNotifications.map(UnifiedNotification.fromReminder).toList();

      // 🔥 市场主流做法：未读优先，然后按时间倒序
      reminders.sort((a, b) {
        if (!a.isRead && b.isRead) {
          return -1;
        }
        if (a.isRead && !b.isRead) {
          return 1;
        }
        return b.publishDate.compareTo(a.publishDate);
      });

      if (mounted) {
        setState(() {
          _unifiedNotifications = reminders;
        });
        unawaited(_fadeController.forward(from: 0));
      }
    } on Object catch (e) {
      debugPrint('❌ [NotificationsScreen] 加载通知失败: $e');
    }
  }

  /// 🎨 获取时间分组标签
  String _getTimeGroupLabel(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final notificationDay = DateTime(date.year, date.month, date.day);

    if (notificationDay == today) {
      return AppLocalizationsSimple.of(context)?.today ?? '今天';
    } else if (notificationDay == yesterday) {
      return AppLocalizationsSimple.of(context)?.yesterday ?? '昨天';
    } else if (now.difference(date).inDays < 7) {
      return AppLocalizationsSimple.of(context)?.thisWeek ?? '本周';
    } else if (now.difference(date).inDays < 30) {
      return AppLocalizationsSimple.of(context)?.thisMonth ?? '本月';
    } else {
      return AppLocalizationsSimple.of(context)?.earlier ?? '更早';
    }
  }

  /// 🎨 构建分组通知列表
  Map<String, List<UnifiedNotification>> _groupNotificationsByTime() {
    final grouped = <String, List<UnifiedNotification>>{};

    for (final notification in _unifiedNotifications) {
      final group = _getTimeGroupLabel(notification.publishDate);
      if (!grouped.containsKey(group)) {
        grouped[group] = [];
      }
      grouped[group]!.add(notification);
    }

    return grouped;
  }

  @override
  Widget build(BuildContext context) {
    final maxWidth = ResponsiveUtils.getMaxContentWidth(context);
    return ResponsiveLayout(
      mobile: _buildLayout(context),
      tablet: _buildLayout(context, maxWidth: maxWidth),
      desktop: _buildLayout(context, maxWidth: maxWidth),
    );
  }

  /// 同一张素纸上的通知页：底纹由 [GlassScaffold] 负责，窄屏满宽、宽屏居中。
  Widget _buildLayout(BuildContext context, {double? maxWidth}) {
    final list = _buildNotificationsList(context);
    return GlassScaffold(
      appBar: _buildResponsiveAppBar(context),
      body: maxWidth == null
          ? list
          : Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: list,
              ),
            ),
    );
  }

  PreferredSizeWidget _buildResponsiveAppBar(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context);

    return GlassScaffold.buildGlassAppBar(
      context,
      title: l10n?.notificationCenter ?? '通知中心',
      actions: [
        // 🎨 应用风格按钮
        if (!_isLoading) ...[
          // 清除已读
          TextButton(
            onPressed: () => _clearReadNotifications(context),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            child: Text(
              l10n?.clear ?? '清除',
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          // 全部已读
          TextButton(
            onPressed: () => _markAllAsRead(context),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            child: Text(
              l10n?.markAllRead ?? '全部已读',
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
        const SizedBox(width: 6),
      ],
    );
  }

  Widget _buildNotificationsList(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context);

    if (_isLoading) {
      return const Center(
        child: SizedBox(
          width: 32,
          height: 32,
          child: CircularProgressIndicator(
            color: AppTheme.primaryColor,
            strokeWidth: 3,
          ),
        ),
      );
    }

    if (_unifiedNotifications.isEmpty) {
      final theme = Theme.of(context);
      return Center(
        child: FadeTransition(
          opacity: _fadeAnimation,
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const GlassIconBadge(
                  icon: Icons.notifications_none_rounded,
                  size: 80,
                  iconSize: 38,
                ),
                const SizedBox(height: 20),
                Text(
                  l10n?.noNotifications ?? '暂无通知',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '您目前没有新的通知消息',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 13,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // 分组通知
    final groupedNotifications = _groupNotificationsByTime();
    final groups = [
      AppLocalizationsSimple.of(context)?.today ?? '今天',
      AppLocalizationsSimple.of(context)?.yesterday ?? '昨天',
      AppLocalizationsSimple.of(context)?.thisWeek ?? '本周',
      AppLocalizationsSimple.of(context)?.thisMonth ?? '本月',
      AppLocalizationsSimple.of(context)?.earlier ?? '更早',
    ];

    final theme = Theme.of(context);
    return RefreshIndicator(
      onRefresh: () => _refreshAllNotifications(context),
      color: AppTheme.primaryColor,
      child: FadeTransition(
        opacity: _fadeAnimation,
        child: ListView.builder(
          padding: EdgeInsets.only(
            top: ResponsiveUtils.responsiveSpacing(context, 12),
            bottom: ResponsiveUtils.responsiveSpacing(context, 24),
          ),
          itemCount: groups.where(groupedNotifications.containsKey).length,
          itemBuilder: (context, index) {
            final group =
                groups.where(groupedNotifications.containsKey).elementAt(index);
            final notifications = groupedNotifications[group]!;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 分组标题
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: ResponsiveUtils.responsiveSpacing(context, 20),
                    vertical: ResponsiveUtils.responsiveSpacing(context, 12),
                  ),
                  child: Text(
                    group,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontSize: ResponsiveUtils.responsiveFontSize(context, 13),
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurfaceVariant,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
                // 该组的通知列表
                ...notifications.asMap().entries.map(
                      (entry) => _buildUnifiedNotificationCard(
                        context,
                        entry.value,
                        index: entry.key,
                      ),
                    ),
                SizedBox(
                  height: ResponsiveUtils.responsiveSpacing(context, 8),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// 🎨 应用风格通知卡片（带滑动操作）
  Widget _buildUnifiedNotificationCard(
    BuildContext context,
    UnifiedNotification notification, {
    int index = 0,
  }) {
    final theme = Theme.of(context);
    final isDarkMode = theme.brightness == Brightness.dark;

    // 🎨 根据通知类型选择颜色
    final Color accentColor;
    if (notification.isReminder) {
      accentColor = AppTheme.accentColor;
    } else {
      accentColor =
          isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    }

    final textColor = theme.colorScheme.onSurface;
    final secondaryTextColor = theme.colorScheme.onSurfaceVariant;
    final margin = EdgeInsets.symmetric(
      horizontal: ResponsiveUtils.responsiveSpacing(context, 16),
      vertical: ResponsiveUtils.responsiveSpacing(context, 6),
    );

    return Dismissible(
      key: Key(notification.id),
      direction: DismissDirection.endToStart,
      background: Container(
        margin: margin,
        decoration: BoxDecoration(
          color: AppTheme.errorColor,
          borderRadius: BorderRadius.circular(
            ResponsiveUtils.responsiveSpacing(context, 16),
          ),
        ),
        alignment: Alignment.centerRight,
        padding: EdgeInsets.only(
          right: ResponsiveUtils.responsiveSpacing(context, 24),
        ),
        child: Icon(
          Icons.delete_outline_rounded,
          color: theme.colorScheme.onError,
          size: ResponsiveUtils.responsiveIconSize(context, 24),
        ),
      ),
      confirmDismiss: (direction) async {
        if (notification.isReminder) {
          // 触觉反馈
          unawaited(HapticFeedback.mediumImpact());
          return true;
        }
        return false; // 非提醒通知不允许滑动删除
      },
      onDismissed: (direction) async {
        if (notification.isReminder) {
          final appProvider = Provider.of<AppProvider>(context, listen: false);
          await _reminderService.deleteReminderNotification(notification.id);
          await appProvider.refreshUnreadAnnouncementsCount();
          unawaited(_loadAllNotifications());
          if (mounted && context.mounted) {
            SnackBarUtils.showSuccess(
              context,
              AppLocalizationsSimple.of(context)?.notificationDeleted ??
                  '已删除通知',
            );
          }
        }
      },
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: Duration(milliseconds: 300 + index * 50),
        curve: Curves.easeOut,
        builder: (context, value, child) => Transform.translate(
          offset: Offset(0, 20 * (1 - value)),
          child: Opacity(
            opacity: value,
            child: child,
          ),
        ),
        child: Padding(
          padding: margin,
          child: PaperSurfaceCard(
            borderRadius: ResponsiveUtils.responsiveSpacing(context, 16),
            padding: EdgeInsets.all(
              ResponsiveUtils.responsiveSpacing(context, 16),
            ),
            onTap: () {
              HapticFeedback.selectionClick();
              _handleNotificationTap(context, notification);
            },
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 🎨 应用风格图标
                GlassIconBadge(
                  icon: _getNotificationIcon(notification),
                  size: ResponsiveUtils.responsiveIconSize(context, 40),
                  iconSize: ResponsiveUtils.responsiveIconSize(context, 20),
                  color: notification.isRead ? secondaryTextColor : accentColor,
                ),

                SizedBox(
                  width: ResponsiveUtils.responsiveSpacing(context, 12),
                ),

                // 内容区域
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 标题和时间
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              notification.title,
                              style: TextStyle(
                                fontSize: ResponsiveUtils.responsiveFontSize(
                                  context,
                                  16,
                                ),
                                fontWeight: notification.isRead
                                    ? FontWeight.w500
                                    : FontWeight.w600,
                                color: notification.isRead
                                    ? secondaryTextColor
                                    : textColor,
                                height: 1.3,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          SizedBox(
                            width:
                                ResponsiveUtils.responsiveSpacing(context, 8),
                          ),
                          Text(
                            _formatTimeAgo(notification.publishDate),
                            style: TextStyle(
                              fontSize: ResponsiveUtils.responsiveFontSize(
                                context,
                                12,
                              ),
                              color: secondaryTextColor,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ],
                      ),

                      SizedBox(
                        height: ResponsiveUtils.responsiveSpacing(context, 6),
                      ),

                      // 内容
                      Text(
                        notification.content,
                        style: TextStyle(
                          fontSize: ResponsiveUtils.responsiveFontSize(
                            context,
                            14,
                          ),
                          color: secondaryTextColor,
                          height: 1.4,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),

                // 未读指示器
                if (!notification.isRead) ...[
                  SizedBox(
                    width: ResponsiveUtils.responsiveSpacing(context, 8),
                  ),
                  Container(
                    width: ResponsiveUtils.responsiveIconSize(context, 10),
                    height: ResponsiveUtils.responsiveIconSize(context, 10),
                    decoration: BoxDecoration(
                      color: accentColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 🎨 格式化相对时间（iOS风格）
  String _formatTimeAgo(DateTime dateTime) {
    final now = DateTime.now();
    final difference = now.difference(dateTime);

    if (difference.inMinutes < 1) {
      return '刚刚';
    } else if (difference.inMinutes < 60) {
      return '${difference.inMinutes}分钟前';
    } else if (difference.inHours < 24) {
      return '${difference.inHours}小时前';
    } else if (difference.inDays < 7) {
      return '${difference.inDays}天前';
    } else {
      return _formatDate(dateTime);
    }
  }

  /// 🔥 获取通知图标（当前仅笔记提醒）
  IconData _getNotificationIcon(UnifiedNotification notification) =>
      notification.isReminder ? Icons.alarm : Icons.notifications_none;

  /// 🔥 处理通知点击（大厂逻辑：点击后标记已读 + 清除提醒）
  Future<void> _handleNotificationTap(
    BuildContext context,
    UnifiedNotification notification,
  ) async {
    if (notification.isReminder) {
      await _reminderService.markAsClicked(notification.id);

      if (notification.noteId != null) {
        if (!mounted || !context.mounted) {
          return;
        }
        final appProvider = Provider.of<AppProvider>(context, listen: false);
        try {
          await appProvider.cancelNoteReminder(notification.noteId!);
          if (!mounted || !context.mounted) {
            return;
          }
          debugPrint('✅ [NotificationsScreen] 已清除笔记提醒: ${notification.noteId}');
        } on Object catch (e) {
          debugPrint('⚠️ [NotificationsScreen] 清除提醒失败: $e');
        }
      }

      if (!mounted || !context.mounted) {
        return;
      }
      final appProvider = Provider.of<AppProvider>(context, listen: false);
      if (mounted && context.mounted) {
        await appProvider.refreshUnreadAnnouncementsCount();
        await _loadAllNotifications();
      }

      if (mounted && context.mounted && notification.noteId != null) {
        unawaited(context.push('/note/${notification.noteId}'));
      }
    }
  }

  /// 🔥 刷新所有通知
  Future<void> _refreshAllNotifications(BuildContext context) async {
    if (_isLoading) {
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      await _loadAllNotifications();
    } on Object {
      if (mounted && context.mounted) {
        SnackBarUtils.showError(
          context,
          AppLocalizationsSimple.of(context)?.refreshNotificationsFailed ??
              '刷新通知失败，请检查网络连接',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  String _formatDate(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  /// 🔥 标记所有通知为已读
  Future<void> _markAllAsRead(BuildContext context) async {
    if (_isLoading) {
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      final appProvider = Provider.of<AppProvider>(context, listen: false);
      await _reminderService.markAllAsRead();
      await appProvider.refreshUnreadAnnouncementsCount();
      await _loadAllNotifications();

      if (mounted && context.mounted) {
        SnackBarUtils.showSuccess(context, '已全部标记为已读');
      }
    } on Object {
      if (mounted && context.mounted) {
        SnackBarUtils.showError(context, '操作失败');
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  /// 🔥 清除已读通知（大厂逻辑：只清除已读，保留未读）
  Future<void> _clearReadNotifications(BuildContext context) async {
    if (_isLoading) {
      return;
    }

    final readCount = _unifiedNotifications.where((n) => n.isRead).length;

    if (readCount == 0) {
      SnackBarUtils.showInfo(
        context,
        AppLocalizationsSimple.of(context)?.noReadNotificationsToDelete ??
            '没有已读通知可清除',
      );
      return;
    }

    final confirmed = await showGlassDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        return AlertDialog(
          title: Text(
            AppLocalizationsSimple.of(context)?.clearReadNotifications ??
                '清除已读通知',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurface,
            ),
          ),
          content: Text(
            AppLocalizationsSimple.of(context)
                    ?.confirmClearReadNotifications(readCount) ??
                '确定要清除 $readCount 条已读通知吗？此操作不可恢复。',
            style: TextStyle(
              fontSize: 14,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                HapticFeedback.selectionClick();
                Navigator.pop(dialogContext, false);
              },
              child: Text(
                '取消',
                style: TextStyle(
                  fontSize: 16,
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            TextButton(
              onPressed: () {
                HapticFeedback.mediumImpact();
                Navigator.pop(dialogContext, true);
              },
              child: const Text(
                '确定',
                style: TextStyle(
                  fontSize: 16,
                  color: AppTheme.errorColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed != true) {
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      final readReminders =
          _unifiedNotifications.where((n) => n.isReminder && n.isRead).toList();

      for (final notification in readReminders) {
        await _reminderService.deleteReminderNotification(notification.id);
      }

      if (!mounted || !context.mounted) {
        return;
      }
      final appProvider = Provider.of<AppProvider>(context, listen: false);
      await appProvider.refreshUnreadAnnouncementsCount();
      await _loadAllNotifications();
      if (!mounted || !context.mounted) {
        return;
      }

      if (mounted && context.mounted) {
        SnackBarUtils.showSuccess(
          context,
          AppLocalizationsSimple.of(context)?.notificationsCleared(readCount) ??
              '已清除 $readCount 条通知',
        );
      }
    } on Object {
      if (mounted && context.mounted) {
        SnackBarUtils.showError(
          context,
          AppLocalizationsSimple.of(context)?.clearFailed ?? '清除失败',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }
}
