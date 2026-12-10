import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:inkpaper/config/app_config.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/themes/app_theme.dart';

class PermissionGuideDialog extends StatefulWidget {
  const PermissionGuideDialog({super.key});

  @override
  State<PermissionGuideDialog> createState() => _PermissionGuideDialogState();
}

class _PermissionGuideDialogState extends State<PermissionGuideDialog> {
  static const platform = MethodChannel(AppConfig.channelNativeAlarm);

  Map<String, bool> permissionStatus = {
    'notification': false,
    'alarm': false,
    'battery': false,
  };

  bool isChecking = false;

  String _text(String zh, String en) =>
      Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

  @override
  void initState() {
    super.initState();
    _checkAllPermissions();
  }

  // 检查所有权限状态
  Future<void> _checkAllPermissions() async {
    setState(() {
      isChecking = true;
    });

    try {
      final result = await platform.invokeMethod('checkPermissions');

      if (result is Map) {
        setState(() {
          permissionStatus['notification'] = result['notification'] == true;
          permissionStatus['alarm'] = result['alarm'] == true;
          permissionStatus['battery'] = result['battery'] == true;
        });
      }
    } on Object catch (e) {
      debugPrint('权限检查失败: $e');
    }

    setState(() {
      isChecking = false;
    });
  }

  // 打开应用设置
  Future<void> _openAppSettings() async {
    try {
      await platform.invokeMethod('openAppSettings');
    } on Object catch (e) {
      debugPrint('无法打开设置: $e');
    }
  }

  // 检查是否所有权限都已授予
  bool get allPermissionsGranted =>
      permissionStatus.values.every((granted) => granted);

  // 构建权限项
  Widget _buildPermissionItem({
    required BuildContext context,
    required String title,
    required String description,
    required bool isGranted,
    required IconData icon,
  }) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final textColor =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final secondaryColor = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    final statusColor =
        isGranted ? AppTheme.successColor : AppTheme.warningColor;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: statusColor.withValues(alpha: isDarkMode ? 0.14 : 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: statusColor.withValues(alpha: 0.4),
          width: 0.75,
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: statusColor.withValues(alpha: 0.16),
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              color: statusColor,
              size: 24,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: textColor,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  description,
                  style: TextStyle(
                    fontSize: 13,
                    color: secondaryColor,
                  ),
                ),
              ],
            ),
          ),
          Icon(
            isGranted ? Icons.check_circle_outline : Icons.error_outline,
            color: statusColor,
            size: 28,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final accent =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final textColor =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final secondaryColor = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    final tertiaryColor = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;
    final headerColor = allPermissionsGranted ? AppTheme.successColor : accent;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 标题栏
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: headerColor.withValues(alpha: isDarkMode ? 0.16 : 0.1),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(20),
                  topRight: Radius.circular(20),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    allPermissionsGranted
                        ? Icons.check_circle_outline
                        : Icons.notifications_active_outlined,
                    color: headerColor,
                    size: 32,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          allPermissionsGranted
                              ? _text('权限已就绪', 'Permissions ready')
                              : (AppLocalizationsSimple.of(context)
                                      ?.permissionsRequired ??
                                  '需要权限'),
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                            color: textColor,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          allPermissionsGranted
                              ? (AppLocalizationsSimple.of(context)
                                      ?.allPermissionsGrantedMessage ??
                                  '所有权限已开启，可以正常使用提醒功能')
                              : (AppLocalizationsSimple.of(context)
                                      ?.pleaseEnablePermissionsMessage ??
                                  '为了准时收到笔记提醒，请开启以下权限'),
                          style: TextStyle(
                            fontSize: 13,
                            color: secondaryColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // 权限列表
            Container(
              padding: const EdgeInsets.all(20),
              constraints: const BoxConstraints(maxHeight: 400),
              child: isChecking
                  ? Center(
                      child: CircularProgressIndicator(color: accent),
                    )
                  : SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildPermissionItem(
                            context: context,
                            title: AppLocalizationsSimple.of(context)
                                    ?.notificationPermission ??
                                '通知权限',
                            description: AppLocalizationsSimple.of(context)
                                    ?.allowAppNotifications ??
                                '允许应用显示通知',
                            isGranted:
                                permissionStatus['notification'] ?? false,
                            icon: Icons.notifications_outlined,
                          ),
                          _buildPermissionItem(
                            context: context,
                            title: AppLocalizationsSimple.of(context)
                                    ?.exactAlarm ??
                                '精确闹钟',
                            description: AppLocalizationsSimple.of(context)
                                    ?.allowExactAlarmDescription ??
                                '允许在特定时间触发提醒',
                            isGranted: permissionStatus['alarm'] ?? false,
                            icon: Icons.alarm_outlined,
                          ),
                          _buildPermissionItem(
                            context: context,
                            title: AppLocalizationsSimple.of(context)
                                    ?.backgroundRunning ??
                                '后台运行',
                            description: AppLocalizationsSimple.of(context)
                                    ?.allowBackgroundDescription ??
                                '允许应用在后台保持活跃',
                            isGranted: permissionStatus['battery'] ?? false,
                            icon: Icons.battery_charging_full_outlined,
                          ),
                          if (!allPermissionsGranted) ...[
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: accent.withValues(
                                  alpha: isDarkMode ? 0.12 : 0.06,
                                ),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: accent.withValues(alpha: 0.35),
                                  width: 0.75,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.info_outline,
                                    color: accent,
                                    size: 24,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      _text(
                                        '点击下方“打开设置”按钮，在应用设置中开启权限后，点击“重新检查”',
                                        'Click “Open Settings” below, enable permissions in app settings, then click “Recheck”',
                                      ),
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: secondaryColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
            ),

            // 底部按钮
            Container(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!allPermissionsGranted) ...[
                    ElevatedButton.icon(
                      onPressed: _openAppSettings,
                      icon: const Icon(Icons.settings_outlined, size: 20),
                      label: Text(
                        AppLocalizationsSimple.of(context)?.openSettings ??
                            '打开设置',
                        style: const TextStyle(fontSize: 16),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        elevation: 0,
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _checkAllPermissions,
                      icon: const Icon(Icons.refresh, size: 20),
                      label: Text(
                        AppLocalizationsSimple.of(context)?.recheck ?? '重新检查',
                        style: const TextStyle(fontSize: 16),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: accent,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        side: BorderSide(
                          color: accent,
                          width: 0.75,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Row(
                    children: [
                      if (!allPermissionsGranted)
                        Expanded(
                          child: TextButton(
                            onPressed: () => Navigator.of(context).pop(),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                            child: Text(
                              AppLocalizationsSimple.of(context)
                                      ?.postponeSettings ??
                                  '稍后设置',
                              style: TextStyle(
                                fontSize: 16,
                                color: tertiaryColor,
                              ),
                            ),
                          ),
                        ),
                      if (allPermissionsGranted)
                        Expanded(
                          child: ElevatedButton(
                            onPressed: () => Navigator.of(context).pop(),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: accent,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              elevation: 0,
                            ),
                            child: Text(
                              AppLocalizationsSimple.of(context)?.confirm ??
                                  '确定',
                              style: const TextStyle(fontSize: 16),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
