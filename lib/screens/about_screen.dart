import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/config/app_config.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/services/app_info_service.dart';
import 'package:inkpaper/services/update_check_diagnostics.dart';
import 'package:inkpaper/services/update_check_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/responsive_utils.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/menu_list.dart';
import 'package:inkpaper/widgets/update_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  Future<void> _launchURL(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDarkMode = theme.brightness == Brightness.dark;
    final secondaryTextColor = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    final l10n = AppLocalizationsSimple.of(context);
    final bodyStyle = TextStyle(
      fontSize: 15,
      height: 1.6,
      color: secondaryTextColor,
    );
    return GlassScaffold(
      appBar: GlassScaffold.buildGlassAppBar(
        context,
        title: l10n?.aboutUs ?? '关于 InkPaper',
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          children: [
            _buildHero(context),

            // 应用介绍
            _buildSection(
              context,
              icon: Icons.info_outline,
              title: l10n?.aboutInkPaper ?? '关于InkPaper',
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n?.appIntroduction ??
                        'InkPaper 是一款本地优先的 Android 笔记应用。笔记、标签和附件都保存在你自己的手机上，不需要账号，也不会自己联网；需要备份或换设备时，可以导出加密 ZIP 或同步到 WebDAV。',
                    style: bodyStyle,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    l10n?.technicalDetails ??
                        '当前只发布 Android 版本。应用提供富文本式编辑、Markdown 渲染、图片、标签、搜索、提醒、随机回顾、WebDAV 备份、导入导出和可选 AI 功能。',
                    style: bodyStyle,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    l10n?.securityCommitment ??
                        '笔记、标签和附件都保存在这台手机上，卸载或清除数据会一并删除；WebDAV 备份与 AI 相关配置由你主动设置，只有你自己打开的联网功能才会发请求。',
                    style: bodyStyle,
                  ),
                ],
              ),
            ),

            // 核心功能
            _buildSection(
              context,
              icon: Icons.star_outline,
              title: l10n?.coreFeaturesTitle ?? '核心功能',
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n?.appTechDescription ??
                        '这些是当前版本已经开放的主要能力。全部数据都在本机数据库里，备份与恢复通过本地 ZIP 或 WebDAV 完成。',
                    style: bodyStyle,
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      _buildFeatureTag(
                        context,
                        '本地优先存储',
                        Icons.verified_outlined,
                      ),
                      _buildFeatureTag(
                        context,
                        'WebDAV 备份',
                        Icons.cloud_queue_outlined,
                      ),
                      _buildFeatureTag(
                        context,
                        l10n?.markdownSupport ?? 'Markdown支持',
                        Icons.code,
                      ),
                      _buildFeatureTag(
                        context,
                        l10n?.intelligentTagSystem ?? '层级标签',
                        Icons.local_offer_outlined,
                      ),
                      _buildFeatureTag(
                        context,
                        l10n?.fullTextSearch ?? '全文搜索',
                        Icons.search_outlined,
                      ),
                      _buildFeatureTag(
                        context,
                        l10n?.randomReviewFeature ?? '随机回顾',
                        Icons.shuffle_outlined,
                      ),
                      _buildFeatureTag(
                        context,
                        l10n?.dataStatistics ?? '数据统计',
                        Icons.analytics_outlined,
                      ),
                      _buildFeatureTag(
                        context,
                        l10n?.realtimeSync ?? '本地优先',
                        Icons.sync_outlined,
                      ),
                      _buildFeatureTag(
                        context,
                        l10n?.localEncryption ?? '本地加密',
                        Icons.security_outlined,
                      ),
                      _buildFeatureTag(
                        context,
                        l10n?.multiTheme ?? '多主题切换',
                        Icons.palette_outlined,
                      ),
                      _buildFeatureTag(
                        context,
                        l10n?.offlineUse ?? '离线使用',
                        Icons.cloud_off_outlined,
                      ),
                      _buildFeatureTag(
                        context,
                        l10n?.dataExport ?? '数据导出',
                        Icons.download_outlined,
                      ),
                      _buildFeatureTag(
                        context,
                        l10n?.imageManagement ?? '图片管理',
                        Icons.image_outlined,
                      ),
                      _buildFeatureTag(
                        context,
                        l10n?.privateDeployment ?? '私有化部署',
                        Icons.cloud_outlined,
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // 联系方式
            _buildSection(
              context,
              icon: Icons.phone_outlined,
              title: l10n?.contactUs ?? '联系我们',
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n?.contactMessage ??
                        '我们非常重视用户的反馈和建议。如果您有任何问题、意见或合作意向，请随时与我们联系。',
                    style: bodyStyle,
                  ),
                  const SizedBox(height: 14),
                  PaperGroupContainer(
                    dividerInset: 56,
                    children: [
                      _buildContactItem(
                        icon: Icons.email_outlined,
                        label: l10n?.emailAddress ?? '电子邮件',
                        value: AppConfig.supportEmail,
                        onTap: () => context.push('/feedback'),
                      ),
                      _buildContactItem(
                        icon: Icons.code_outlined,
                        label: l10n?.openSourceRepo ?? '开源仓库',
                        value: AppConfig.githubRepo,
                        onTap: () => _launchURL(AppConfig.githubRepo),
                      ),
                      _buildContactItem(
                        icon: Icons.feedback_outlined,
                        label: l10n?.feedback ?? '意见反馈',
                        value: '问题和建议直达',
                        onTap: () => context.push('/feedback'),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // 底部：版本号 + 检查更新（数据源是 GitHub Release）
            const _UpdateCheckFooter(),
          ],
        ),
      ),
    );
  }

  /// 应用英雄区：素纸卡。页面本体在 [SingleChildScrollView] 里滚动，真玻璃
  /// 会随滚动位移后把底面留在组原点，这里只留纸面 + 发丝描边。
  Widget _buildHero(BuildContext context) {
    final theme = Theme.of(context);
    final isDarkMode = theme.brightness == Brightness.dark;
    final secondaryTextColor = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    final logoSize = ResponsiveUtils.responsiveIconSize(context, 56);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      child: PaperSurfaceCard(
        borderRadius: 20,
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.asset(
                'assets/images/logo.png',
                width: logoSize,
                height: logoSize,
                cacheWidth:
                    (logoSize * 2 * MediaQuery.devicePixelRatioOf(context))
                        .round(),
                fit: BoxFit.contain,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppConfig.appName,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    AppConfig.getFullVersionInfo(),
                    style: TextStyle(fontSize: 12.5, color: secondaryTextColor),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 轻量纸卡分区：整页都在滚动流里，分区卡与英雄卡统一用素纸面，不读回
  /// 整屏背景。
  Widget _buildSection(
    BuildContext context, {
    required IconData icon,
    required String title,
    required EdgeInsets margin,
    required Widget child,
  }) {
    final titleColor = Theme.of(context).colorScheme.onSurface;
    return Padding(
      padding: margin,
      child: PaperSurfaceCard(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                GlassIconBadge(icon: icon, size: 28, iconSize: 16),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: titleColor,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            child,
          ],
        ),
      ),
    );
  }

  Widget _buildFeatureTag(BuildContext context, String label, IconData icon) {
    final theme = Theme.of(context);
    final isDarkMode = theme.brightness == Brightness.dark;
    final textColor = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    final accent =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: isDarkMode
            ? AppTheme.darkSurfaceRaisedColor.withValues(alpha: 0.7)
            : AppTheme.surfaceSubtleColor.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(12),
        border: Border.fromBorderSide(AppTheme.hairlineBorder(isDarkMode)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 14,
            color: accent,
          ),
          const SizedBox(width: 7),
          Text(
            label,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              color: textColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContactItem({
    required IconData icon,
    required String label,
    required String value,
    required VoidCallback onTap,
  }) =>
      MenuRow(
        icon: icon,
        title: label,
        subtitle: value,
        trailingIcon: Icons.open_in_new_rounded,
        onTap: onTap,
      );
}

/// 关于页底部：本地版本号 + 「检查更新」+ 上次检查结论。
///
/// 检查走 Gitee 优先、GitHub 兜底的 `releases/latest`，拿到 tag 与本机版本比
/// 大小；有新版本时弹出统一的更新弹窗 —— 下载进度、取消、重试、拉起系统安装
/// 器都在那个弹窗里完成，不再把用户丢给浏览器。
///
/// 最下面那行是诊断：开屏检查有五道闸（首启、节流、网络失败、版本没变、
/// 点过稍后再说），命中任何一道都静默跳过，用户只会觉得「怎么不提示我」。
/// 把上次结论摆出来，这类问题就不用再靠猜。
class _UpdateCheckFooter extends StatefulWidget {
  const _UpdateCheckFooter();

  @override
  State<_UpdateCheckFooter> createState() => _UpdateCheckFooterState();
}

class _UpdateCheckFooterState extends State<_UpdateCheckFooter> {
  final UpdateCheckService _service = UpdateCheckService();
  bool _checking = false;
  bool _autoDownload = AppConfig.autoDownloadUpdatesDefault;
  int _versionTaps = 0;
  UpdateCheckDiagnostics _diagnostics = const UpdateCheckDiagnostics();

  @override
  void initState() {
    super.initState();
    unawaited(_refreshDiagnostics());
    unawaited(_loadAutoDownload());
  }

  @override
  void dispose() {
    _service.dispose();
    super.dispose();
  }

  Future<void> _refreshDiagnostics() async {
    final snapshot = await UpdateCheckDiagnostics.load();
    if (!mounted) {
      return;
    }
    setState(() => _diagnostics = snapshot);
  }

  Future<void> _loadAutoDownload() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool(AppConfig.prefKeyAutoDownloadUpdates) ??
        AppConfig.autoDownloadUpdatesDefault;
    if (!mounted || enabled == _autoDownload) {
      return;
    }
    setState(() => _autoDownload = enabled);
  }

  Future<void> _setAutoDownload(bool enabled) async {
    setState(() => _autoDownload = enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(AppConfig.prefKeyAutoDownloadUpdates, enabled);
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _tapVersion() async {
    if (++_versionTaps != 5) {
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(AppConfig.prefKeyGiteeDownloads) != true) {
        await prefs.setBool(AppConfig.prefKeyGiteeDownloads, true);
      }
      if (mounted) {
        _showMessage('已启用 Gitee 下载源');
      }
    } finally {
      _versionTaps = 0;
    }
  }

  Future<void> _checkForUpdates() async {
    if (_checking) {
      return;
    }
    setState(() => _checking = true);
    try {
      final result = await _service.check();
      // 手动点的这一轮也要留痕，否则诊断里会一直显示上一条旧结论。
      await UpdateCheckDiagnostics.recordSuccess(result, auto: false);
      await _refreshDiagnostics();
      if (!mounted) {
        return;
      }
      if (result.hasUpdate) {
        Future<void>? postpone;
        await showUpdateDialog(
          context,
          result,
          onPostpone: () {
            postpone =
                UpdateCheckDiagnostics.recordSkipped(result.latestVersion);
          },
        );
        if (postpone != null) {
          await postpone;
          await _refreshDiagnostics();
        }
      } else {
        _showMessage('已是最新版本 v${result.currentVersion}');
      }
    } on UpdateCheckException catch (e) {
      await UpdateCheckDiagnostics.recordFailure(
        e.message,
        auto: false,
        currentVersion: AppInfoService.version,
      );
      await _refreshDiagnostics();
      if (!mounted) {
        return;
      }
      _showMessage('检查更新失败：${e.message}');
    } finally {
      if (mounted) {
        setState(() => _checking = false);
      }
    }
  }

  Future<void> _clearSkipped() async {
    await UpdateCheckDiagnostics.clearSkipped();
    await _refreshDiagnostics();
    if (!mounted) {
      return;
    }
    _showMessage('已恢复提醒，下次检查会重新提示这个版本');
  }

  @override
  Widget build(BuildContext context) {
    final accentColor = Theme.of(context).brightness == Brightness.dark
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    final hintColor = Theme.of(context).brightness == Brightness.dark
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;
    final skippedHint = _diagnostics.skippedHint;
    return Container(
      margin: const EdgeInsets.only(bottom: 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: _tapVersion,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                '版本 ${AppConfig.getFullVersionInfo()}',
                style: TextStyle(fontSize: 13, color: hintColor),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '自动下载更新',
                  style: TextStyle(fontSize: 13, color: accentColor),
                ),
                Switch(
                  value: _autoDownload,
                  onChanged: (enabled) => unawaited(_setAutoDownload(enabled)),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              '开启后，开屏发现新版本会自动下载安装包；下载完成后仍需要你点「安装更新」确认。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: hintColor),
            ),
          ),
          TextButton.icon(
            onPressed: _checking ? null : _checkForUpdates,
            style: TextButton.styleFrom(foregroundColor: accentColor),
            icon: _checking
                ? SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: accentColor,
                    ),
                  )
                : const Icon(Icons.system_update_alt, size: 16),
            label: Text(
              _checking ? '检查中…' : '检查更新',
              style: TextStyle(fontSize: 13, color: accentColor),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              _diagnostics.describe(currentVersion: AppInfoService.version),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: hintColor),
            ),
          ),
          if (skippedHint != null)
            TextButton(
              onPressed: _clearSkipped,
              style: TextButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                '$skippedHint · 恢复提醒',
                style: TextStyle(fontSize: 11, color: hintColor),
              ),
            ),
        ],
      ),
    );
  }
}
