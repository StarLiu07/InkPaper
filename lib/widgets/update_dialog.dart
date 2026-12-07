import 'dart:async';
import 'dart:io' show File;

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:inkpaper/config/app_config.dart';
import 'package:inkpaper/services/apk_install_service.dart';
import 'package:inkpaper/services/update_check_service.dart';
import 'package:inkpaper/services/update_download_service.dart';
import 'package:inkpaper/services/update_installer.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/release_notes_formatter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

/// 同一时间只允许一个更新弹窗在跑。
///
/// 开屏自动检查和关于页手动检查可能几乎同时拿到同一个版本的结果，各开一个
/// 弹窗就会各自拉一份安装包、抢写同一个 APK 文件。按版本号上锁：后到的入口
/// 直接放弃，保证只有一条下载链路。
final Map<String, _UpdateDialogLock> _updateDialogLocks =
    <String, _UpdateDialogLock>{};

/// 占锁凭证。弹窗一般不经过 pop 就直接被拆掉（Navigator 整棵树被替换），
/// 靠这个对象才能在 dispose 时安全释放，同时不会误删之后新开的同名弹窗的锁。
class _UpdateDialogLock {
  _UpdateDialogLock();
}

@visibleForTesting
void resetUpdateDialogGuards() => _updateDialogLocks.clear();

bool _claimUpdateDialogLock(String version, _UpdateDialogLock lock) {
  if (_updateDialogLocks.containsKey(version)) {
    return false;
  }
  _updateDialogLocks[version] = lock;
  return true;
}

void _releaseUpdateDialogLock(String version, _UpdateDialogLock lock) {
  if (identical(_updateDialogLocks[version], lock)) {
    _updateDialogLocks.remove(version);
  }
}

/// 弹出版本更新提示，下载进度直接在弹窗里滚动。
///
/// 开屏自动检查与关于页手动检查都走这一个弹窗。默认从 GitHub Release 直接
/// 下载安装包；网盘入口只在配置了分享页时才出现。
///
/// [autoDownload] 只给开屏自动检查用：发现新版本后直接开始下载，下完停在
/// 「已下载」等用户点「安装更新」。关于页手动检查始终走原流程（点按钮才下载，
/// 下载完直接拉起系统安装器），不受自动下载开关影响。
///
/// [installer] 用来在测试里隔离下载与系统安装通道。
///
/// [onPostpone] 在用户点「稍后再说」「稍后安装」或直接返回时调用，用来记住
/// 「这个版本先静默 72 小时」。
Future<void> showUpdateDialog(
  BuildContext context,
  UpdateCheckResult result, {
  VoidCallback? onPostpone,
  bool autoDownload = false,
  UpdateInstaller? installer,
}) async {
  final lock = _UpdateDialogLock();
  if (!_claimUpdateDialogLock(result.latestVersion, lock)) {
    return;
  }
  try {
    final prefs = await SharedPreferences.getInstance();
    final giteeEnabled =
        prefs.getBool(AppConfig.prefKeyGiteeDownloads) ?? false;
    if (!context.mounted) {
      return;
    }
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _UpdateDialog(
        result: result,
        giteeEnabled: giteeEnabled,
        autoDownload: autoDownload,
        onPostpone: onPostpone,
        installer: installer,
        lock: lock,
      ),
    );
  } finally {
    _releaseUpdateDialogLock(result.latestVersion, lock);
  }
}

/// 弹窗当前处在哪一步。
enum _UpdatePhase {
  /// 还没开始：展示版本说明与「立即更新」
  prompt,

  /// 正在下载安装包
  downloading,

  /// 安装包已经下好，等用户点「安装更新」确认（只用于自动下载流程）
  downloaded,

  /// 下载好了，正在拉起系统安装器
  installing,

  /// 系统安装界面已经弹出来了，后面归用户
  launched,

  /// 下载失败、缺少「安装未知应用」授权、或者安装器拉不起来
  blocked,
}

/// 安装包从哪个源下载。
///
/// 默认是 GitHub 直链；夸克网盘只在 `AppConfig.quarkUpdateShare` 非空时可选，
/// Gitee 直链要在关于页解锁后才可选。
enum _DownloadSource { quark, gitee, github }

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({
    required this.result,
    required this.giteeEnabled,
    required this.autoDownload,
    this.onPostpone,
    this.installer,
    this.lock,
  });

  final UpdateCheckResult result;
  final bool giteeEnabled;

  /// 开屏自动检查入口：有直链时直接开始下载，下完等用户确认安装。
  final bool autoDownload;
  final VoidCallback? onPostpone;
  final UpdateInstaller? installer;
  final _UpdateDialogLock? lock;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog>
    with WidgetsBindingObserver {
  late final UpdateInstaller _installer;

  _UpdatePhase _phase = _UpdatePhase.prompt;

  /// 每次开始下载递增，取消或重新开始时旧回调全部作废。
  ///
  /// 取消后下载器可能还会以「成功」或「已取消下载」的异常返回；没有这个序号，
  /// 迟到的结果会把界面从提示态拽去安装或错误态。
  int _attempt = 0;
  UpdateDownloadProgress? _progress;
  String? _error;
  File? _apk;

  _DownloadSource _source = _DownloadSource.github;

  /// 刚才是因为缺「安装未知应用」授权被打断的：用户从设置页回来后自动续上。
  bool _awaitingPermission = false;
  bool _postponeNotified = false;

  /// 下载速度（字节/秒），用相邻两次采样的增量平滑出来。
  double? _speed;
  DateTime? _lastSampleAt;
  int _lastSampleBytes = 0;
  DateTime _lastPaintAt = DateTime.fromMillisecondsSinceEpoch(0);

  static const Duration _sampleInterval = Duration(milliseconds: 500);
  static const Duration _paintInterval = Duration(milliseconds: 100);

  @override
  void initState() {
    super.initState();
    _installer = widget.installer ?? UpdateInstaller();
    WidgetsBinding.instance.addObserver(this);
    if (widget.autoDownload) {
      // 等第一帧画完再动：这里要在下载态里 setState，不能同步改到本帧。
      WidgetsBinding.instance.addPostFrameCallback((_) => _autoStartDownload());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // 弹窗关掉时不该留一个后台下载继续烧流量，也不能让它在关闭后再安装。
    _attempt++;
    _installer.cancel();
    final lock = widget.lock;
    if (lock != null) {
      _releaseUpdateDialogLock(widget.result.latestVersion, lock);
    }
    super.dispose();
  }

  /// 自动下载只在「选中的下载源有直链」时开始；没有直链就退回原有的提示态，
  /// 主按钮仍是「前往发布页」，不会暗中改调默认源。
  void _autoStartDownload() {
    if (!mounted || _phase != _UpdatePhase.prompt || _selectedUrl == null) {
      return;
    }
    unawaited(_startDownload());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !_awaitingPermission) {
      return;
    }
    // 从「安装未知应用」设置页回来了，直接用已下好的包装一遍，不用重新下载。
    _awaitingPermission = false;
    final apk = _apk;
    if (apk != null && apk.existsSync()) {
      _installPackage(apk);
    }
  }

  /// 国内镜像（Gitee）直链；命中 GitHub 源等取不到时返回 null。
  Uri? get _giteeUrl {
    final url = widget.result.apkDownloadUrl;
    if (url != null && _isGitee(url)) {
      return url;
    }
    for (final candidate in widget.result.fallbackApkUrls) {
      if (_isGitee(candidate)) {
        return candidate;
      }
    }
    return null;
  }

  /// GitHub 直链；检查更新命中 Gitee 时它是 fallbackApkUrls 里的那一个。
  Uri? get _githubUrl {
    final url = widget.result.apkDownloadUrl;
    if (url != null && !_isGitee(url)) {
      return url;
    }
    for (final candidate in widget.result.fallbackApkUrls) {
      if (!_isGitee(candidate)) {
        return candidate;
      }
    }
    return null;
  }

  static bool _isGitee(Uri url) => url.host == 'gitee.com';

  Uri? get _selectedUrl => switch (_source) {
        _DownloadSource.quark => null,
        _DownloadSource.gitee => _giteeUrl,
        _DownloadSource.github => _githubUrl,
      };

  List<Uri> get _selectedFallbacks {
    if (!widget.giteeEnabled) {
      return const <Uri>[];
    }
    final other = _source == _DownloadSource.gitee ? _githubUrl : _giteeUrl;
    return other == null ? const <Uri>[] : <Uri>[other];
  }

  void _notifyPostpone() {
    if (_postponeNotified) {
      return;
    }
    _postponeNotified = true;
    widget.onPostpone?.call();
  }

  void _close() {
    // 「稍后再说」和「稍后安装」都算推迟：已下好的包留在缓存里，下次还能直接用。
    if (_phase == _UpdatePhase.prompt || _phase == _UpdatePhase.downloaded) {
      _notifyPostpone();
    }
    Navigator.of(context).pop();
  }

  // ==================== 下载 ====================

  void _estimateSpeed(UpdateDownloadProgress progress) {
    final now = DateTime.now();
    final lastAt = _lastSampleAt;
    if (lastAt != null) {
      final elapsed = now.difference(lastAt).inMilliseconds / 1000.0;
      final delta = progress.received - _lastSampleBytes;
      if (elapsed >= _sampleInterval.inMilliseconds / 1000.0 && delta > 0) {
        final instant = delta / elapsed;
        final previous = _speed;
        _speed = previous == null ? instant : previous * 0.6 + instant * 0.4;
        _lastSampleAt = now;
        _lastSampleBytes = progress.received;
      }
      return;
    }
    _lastSampleAt = now;
    _lastSampleBytes = progress.received;
  }

  void _onProgress(UpdateDownloadProgress progress, int attempt) {
    if (attempt != _attempt) {
      return;
    }
    _estimateSpeed(progress);
    final now = DateTime.now();
    final finished =
        progress.total != null && progress.received >= progress.total!;
    if (!finished && now.difference(_lastPaintAt) < _paintInterval) {
      return;
    }
    _lastPaintAt = now;
    if (!mounted) {
      return;
    }
    setState(() => _progress = progress);
  }

  Future<void> _startDownload() async {
    final attempt = ++_attempt;
    setState(() {
      _phase = _UpdatePhase.downloading;
      _error = null;
      _speed = null;
      _lastSampleAt = null;
      _lastSampleBytes = 0;
      _progress = UpdateDownloadProgress(
        received: 0,
        total: widget.result.apkSizeBytes,
      );
    });
    try {
      final file = await _installer.download(
        widget.result,
        sourceUrl: _selectedUrl,
        fallbackUrls: _selectedFallbacks,
        onProgress: (progress) => _onProgress(progress, attempt),
      );
      // 取消后下载器可能还会「成功」返回，不能再接着装。
      if (!mounted || attempt != _attempt) {
        return;
      }
      _apk = file;
      if (widget.autoDownload) {
        setState(() {
          _phase = _UpdatePhase.downloaded;
          _progress = null;
          _speed = null;
        });
      } else {
        await _installPackage(file);
      }
    } on UpdateDownloadException catch (e) {
      // 取消后下载器多半会回「已取消下载」，不能把提示态盖成错误态。
      if (!mounted || attempt != _attempt) {
        return;
      }
      setState(() {
        _phase = _UpdatePhase.blocked;
        _error = e.message;
      });
    }
  }

  // ==================== 安装 ====================

  Future<void> _installPackage(File file) async {
    setState(() {
      _phase = _UpdatePhase.installing;
      _error = null;
    });
    final status = await _installer.install(file);
    if (!mounted) {
      return;
    }
    switch (status) {
      case ApkInstallStatus.started:
        setState(() => _phase = _UpdatePhase.launched);
      case ApkInstallStatus.permissionRequired:
        setState(() {
          _phase = _UpdatePhase.blocked;
          _awaitingPermission = true;
          _error = '需要先允许「安装未知应用」。在打开的设置页里把开关打开，'
              '返回后会自动继续安装，不用重新下载。';
        });
      case ApkInstallStatus.missingFile:
        UpdateInstaller.forgetCache();
        setState(() {
          _phase = _UpdatePhase.blocked;
          _apk = null;
          _error = '安装包被系统清理掉了，重新下载一次即可。';
        });
      case ApkInstallStatus.unsupported:
        setState(() {
          _phase = _UpdatePhase.blocked;
          _error = '当前平台不支持应用内安装，请到发布页下载安装包。';
        });
      case ApkInstallStatus.noInstaller:
        setState(() {
          _phase = _UpdatePhase.blocked;
          _error = '系统里找不到能安装 APK 的应用，请点「浏览器下载」手动安装。';
        });
      case ApkInstallStatus.failed:
        setState(() {
          _phase = _UpdatePhase.blocked;
          _error = '系统安装器没有响应。可以点「重新唤起」，或改用浏览器下载。';
        });
    }
  }

  Future<void> _openInBrowser({Uri? url}) async {
    final destination = url ?? _selectedUrl ?? widget.result.downloadUrl;
    final launched = await launchUrl(
      destination,
      mode: LaunchMode.externalApplication,
    );
    if (!mounted) {
      return;
    }
    if (!launched) {
      setState(() {
        _phase = _UpdatePhase.blocked;
        _error = '没找到能打开链接的浏览器，请手动访问 $destination';
      });
    } else if (_phase == _UpdatePhase.prompt) {
      _close();
    }
  }

  Future<void> _openQuarkDownload() async {
    var opened = false;
    try {
      opened = await launchUrl(
        Uri.parse(AppConfig.quarkUpdateShare),
        mode: LaunchMode.externalApplication,
      );
    } on Exception {
      // 浏览器不可用时，用户仍可在当前弹窗切换备用下载源。
    }
    if (mounted) {
      setState(() {
        _error = opened ? null : '无法打开夸克网盘，请重试或选择其他下载源。';
      });
    }
  }

  void _cancelDownload() {
    // 先作废这一轮的序号，再断连接：之后无论下载器回什么都不会再动界面。
    _attempt++;
    _installer.cancel();
    if (!mounted) {
      return;
    }
    setState(() {
      _phase = _UpdatePhase.prompt;
      _progress = null;
      _speed = null;
    });
  }

  // ==================== 文案 ====================

  String get _version => widget.result.latestVersion;

  String get _headerTitle => switch (_phase) {
        _UpdatePhase.prompt || _UpdatePhase.downloading => '发现新版本 v$_version',
        _UpdatePhase.downloaded => '已下载 v$_version',
        _UpdatePhase.installing => '正在安装 v$_version',
        _UpdatePhase.launched => '已交给系统安装',
        _UpdatePhase.blocked => '更新没能完成',
      };

  String get _headerSubtitle {
    final result = widget.result;
    switch (_phase) {
      case _UpdatePhase.prompt:
        final parts = <String>['当前 v${result.currentVersion}'];
        final size = _formatSize(result.apkSizeBytes);
        if (size != null) {
          parts.add('安装包 $size');
        }
        return parts.join(' · ');
      case _UpdatePhase.downloading:
        return '下载完成后会自动打开系统安装界面';
      case _UpdatePhase.downloaded:
        return '安装包已存到本机 · 点「安装更新」才会打开系统安装器';
      case _UpdatePhase.installing:
        return '正在打开系统安装界面…';
      case _UpdatePhase.launched:
        return '没看到安装界面的话，点下面的「重新唤起安装器」';
      case _UpdatePhase.blocked:
        return '当前 v${result.currentVersion} → v$_version';
    }
  }

  IconData get _headerIcon => switch (_phase) {
        _UpdatePhase.prompt => Icons.system_update_alt,
        _UpdatePhase.downloading => Icons.downloading,
        _UpdatePhase.downloaded => Icons.download_done_rounded,
        _UpdatePhase.installing ||
        _UpdatePhase.launched =>
          Icons.install_mobile,
        _UpdatePhase.blocked => Icons.error_outline,
      };

  String _progressDetail() {
    final progress = _progress;
    if (progress == null) {
      return '正在准备下载…';
    }
    final received = _formatMb(progress.received);
    final total = progress.total;
    final buffer = StringBuffer();
    if (total == null || total <= 0) {
      buffer.write('已下载 $received MB');
    } else {
      buffer.write('$received / ${_formatMb(total)} MB');
    }
    final speed = _speed;
    if (speed != null && speed > 1024) {
      buffer.write(' · ${_formatSpeed(speed)}');
    }
    return buffer.toString();
  }

  static String _formatMb(int bytes) =>
      (bytes / (1024 * 1024)).toStringAsFixed(1);

  static String _formatSpeed(double bytesPerSecond) {
    if (bytesPerSecond < 1024 * 1024) {
      return '${(bytesPerSecond / 1024).toStringAsFixed(0)} KB/s';
    }
    return '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  }

  static String? _formatSize(int? bytes) {
    if (bytes == null || bytes <= 0) {
      return null;
    }
    return '${_formatMb(bytes)} MB';
  }

  // ==================== UI ====================

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subtle = theme.textTheme.bodySmall?.color?.withValues(alpha: 0.62) ??
        const Color(0xFF888888);
    return PopScope(
      canPop: _phase != _UpdatePhase.downloading &&
          _phase != _UpdatePhase.installing,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop &&
            (_phase == _UpdatePhase.prompt ||
                _phase == _UpdatePhase.downloaded)) {
          _notifyPostpone();
        }
      },
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildHeader(subtle),
                const SizedBox(height: 16),
                ..._buildBody(theme, subtle),
                const SizedBox(height: 16),
                _buildActions(theme),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 弹窗主色：跟随首页浅灰风格，不再使用品牌绿。
  Color get _accentColor {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return isDark
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
  }

  /// 主色的浅底：深浅色模式分别用白 6% / 黑 4%。
  Color get _accentFill {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return isDark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.black.withValues(alpha: 0.04);
  }

  /// 主色上的文字：浅色模式白字，深色模式深底字保证对比。
  Color get _onAccentColor => Theme.of(context).brightness == Brightness.dark
      ? const Color(0xFF1C1C1E)
      : Colors.white;

  Widget _buildHeader(Color subtle) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: _accentFill,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(_headerIcon, color: _accentColor, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _headerTitle,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _headerSubtitle,
                  style: TextStyle(fontSize: 12.5, height: 1.4, color: subtle),
                ),
              ],
            ),
          ),
        ],
      );

  Widget _buildSourcePicker(Color subtle) {
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          '下载源',
          style: TextStyle(fontSize: 12, height: 1.2, color: subtle),
        ),
        PopupMenuButton<_DownloadSource>(
          tooltip: '选择下载源',
          position: PopupMenuPosition.under,
          onSelected: (source) => setState(() {
            _source = source;
            _error = null;
          }),
          itemBuilder: (context) => [
            for (final option in _DownloadSource.values)
              if (option != _DownloadSource.gitee || widget.giteeEnabled)
                // 个人二开把夸克网盘置空了（AppConfig.quarkUpdateShare == ''），
                // 这时不给用户留一个只能跳到上游作者网盘的入口。
                if (option != _DownloadSource.quark ||
                    AppConfig.quarkUpdateShare.isNotEmpty)
                  CheckedPopupMenuItem(
                    value: option,
                    checked: option == _source,
                    child: Text(_sourceLabel(option)),
                  ),
          ],
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _sourceLabel(_source),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _accentColor,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.expand_more_rounded,
                  size: 18,
                  color: _accentColor,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  String _sourceLabel(_DownloadSource source) => switch (source) {
        _DownloadSource.quark => '夸克网盘',
        _DownloadSource.gitee => 'Gitee',
        _DownloadSource.github => 'GitHub',
      };

  /// 弹窗里的 Markdown 走紧凑样式：标题不放大，读起来像一段正文。
  MarkdownStyleSheet _notesStyle(Color subtle) {
    const body = TextStyle(fontSize: 13, height: 1.55);
    final heading = body.copyWith(fontWeight: FontWeight.w600, height: 1.4);
    return MarkdownStyleSheet(
      p: body,
      h1: heading,
      h2: heading,
      h3: heading,
      h4: heading,
      h5: heading,
      h6: heading,
      strong: body.copyWith(fontWeight: FontWeight.w600),
      em: body.copyWith(fontStyle: FontStyle.italic),
      listBullet: body,
      listIndent: 16,
      blockSpacing: 6,
      pPadding: const EdgeInsets.only(bottom: 2),
      code: body.copyWith(
        fontFamily: 'SF Mono',
        fontSize: 12,
        backgroundColor: subtle.withValues(alpha: 0.12),
      ),
      codeblockDecoration: BoxDecoration(
        color: subtle.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      codeblockPadding: const EdgeInsets.all(8),
      blockquote: body.copyWith(color: subtle),
      blockquotePadding: const EdgeInsets.fromLTRB(10, 2, 0, 2),
      blockquoteDecoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: subtle.withValues(alpha: 0.3), width: 2),
        ),
      ),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: subtle.withValues(alpha: 0.2))),
      ),
    );
  }

  List<Widget> _buildBody(ThemeData theme, Color subtle) {
    switch (_phase) {
      case _UpdatePhase.prompt:
        final notes = compactReleaseNotes(widget.result.releaseNotes);
        return [
          if (notes.isNotEmpty) ...[
            Text(
              '更新内容',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: subtle,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: BoxDecoration(
                color: _accentFill,
                borderRadius: BorderRadius.circular(12),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 200),
                child: SingleChildScrollView(
                  child: MarkdownBody(
                    data: notes,
                    styleSheet: _notesStyle(subtle),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          _buildSourcePicker(subtle),
          if (_source == _DownloadSource.quark) ...[
            const SizedBox(height: 8),
            Text(
              _error ?? '在网盘下载对应版本的 APK 后手动安装。',
              style: TextStyle(
                fontSize: 12,
                color: _error == null ? subtle : theme.colorScheme.error,
              ),
            ),
          ],
        ];
      case _UpdatePhase.downloading:
        return [_buildProgress(subtle)];
      case _UpdatePhase.downloaded:
        return [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _accentFill,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '安装包已经下好了，不会自己安装。确定要更新就点「安装更新」，'
              '安装器里还要再确认一次。',
              style: TextStyle(fontSize: 13, height: 1.5, color: subtle),
            ),
          ),
        ];
      case _UpdatePhase.installing:
        return const [
          Row(
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: 10),
              Text('正在唤出系统安装器…', style: TextStyle(fontSize: 13)),
            ],
          ),
        ];
      case _UpdatePhase.launched:
        return [
          Text(
            '在系统安装界面点「安装」就完成了，装完新版本会自动打开。',
            style: TextStyle(fontSize: 13, height: 1.5, color: subtle),
          ),
        ];
      case _UpdatePhase.blocked:
        return [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.error.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _error ?? '更新没能完成，请重试。',
              style: TextStyle(
                fontSize: 13,
                height: 1.5,
                color: theme.colorScheme.error,
              ),
            ),
          ),
        ];
    }
  }

  Widget _buildProgress(Color subtle) {
    final fraction = _progress?.fraction;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: fraction,
            minHeight: 8,
            backgroundColor: _accentFill,
            valueColor: AlwaysStoppedAnimation<Color>(_accentColor),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Text(
                _progressDetail(),
                style: TextStyle(fontSize: 12.5, color: subtle),
              ),
            ),
            if (fraction != null)
              Text(
                '${(fraction * 100).round()}%',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: _accentColor,
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildActions(ThemeData theme) {
    switch (_phase) {
      case _UpdatePhase.prompt:
        final isQuark = _source == _DownloadSource.quark;
        final hasApk = _selectedUrl != null;
        return Wrap(
          alignment: WrapAlignment.end,
          spacing: 4,
          children: [
            TextButton(
              onPressed: _close,
              style: TextButton.styleFrom(
                foregroundColor: theme.brightness == Brightness.dark
                    ? AppTheme.darkTextSecondaryColor
                    : AppTheme.textSecondaryColor,
              ),
              child: const Text('稍后再说', style: TextStyle(fontSize: 14)),
            ),
            FilledButton(
              onPressed: isQuark
                  ? _openQuarkDownload
                  : hasApk
                      ? _startDownload
                      : () => _openInBrowser(
                            url: (_source == _DownloadSource.gitee
                                    ? UpdateSource.gitee
                                    : UpdateSource.github)
                                .releasePageFor('v$_version'),
                          ),
              style: FilledButton.styleFrom(
                backgroundColor: isQuark ? AppTheme.primaryColor : _accentColor,
                foregroundColor: isQuark ? Colors.white : _onAccentColor,
              ),
              child: Text(
                isQuark ? '打开网盘下载' : (hasApk ? '立即更新' : '前往发布页'),
                style: const TextStyle(fontSize: 14),
              ),
            ),
          ],
        );
      case _UpdatePhase.downloading:
        return SizedBox(
          width: double.infinity,
          child: TextButton(
            onPressed: _cancelDownload,
            child: const Text('取消下载', style: TextStyle(fontSize: 14)),
          ),
        );
      case _UpdatePhase.installing:
        return const SizedBox.shrink();
      case _UpdatePhase.downloaded:
        final apk = _apk;
        return Wrap(
          alignment: WrapAlignment.end,
          spacing: 4,
          runSpacing: 4,
          children: [
            TextButton(
              onPressed: _close,
              child: const Text('稍后安装', style: TextStyle(fontSize: 14)),
            ),
            FilledButton(
              onPressed:
                  apk != null ? () => _installPackage(apk) : _startDownload,
              style: FilledButton.styleFrom(
                backgroundColor: _accentColor,
                foregroundColor: _onAccentColor,
              ),
              child: const Text('安装更新', style: TextStyle(fontSize: 14)),
            ),
          ],
        );
      case _UpdatePhase.launched:
        return Wrap(
          alignment: WrapAlignment.end,
          spacing: 4,
          runSpacing: 4,
          children: [
            TextButton(
              onPressed: _close,
              child: const Text('完成', style: TextStyle(fontSize: 14)),
            ),
            TextButton(
              onPressed: _openInBrowser,
              child: const Text('改用浏览器', style: TextStyle(fontSize: 14)),
            ),
            FilledButton(
              onPressed: () {
                final apk = _apk;
                if (apk != null) {
                  _installPackage(apk);
                } else {
                  _startDownload();
                }
              },
              style: FilledButton.styleFrom(
                backgroundColor: _accentColor,
                foregroundColor: _onAccentColor,
              ),
              child: const Text('重新唤起安装器', style: TextStyle(fontSize: 14)),
            ),
          ],
        );
      case _UpdatePhase.blocked:
        final apk = _apk;
        return Wrap(
          alignment: WrapAlignment.end,
          spacing: 4,
          runSpacing: 4,
          children: [
            TextButton(
              onPressed: _close,
              child: const Text('关闭', style: TextStyle(fontSize: 14)),
            ),
            TextButton(
              onPressed: _openInBrowser,
              child: const Text('浏览器下载', style: TextStyle(fontSize: 14)),
            ),
            FilledButton(
              onPressed:
                  apk != null ? () => _installPackage(apk) : _startDownload,
              style: FilledButton.styleFrom(
                backgroundColor: _accentColor,
                foregroundColor: _onAccentColor,
              ),
              child: Text(
                apk != null ? '再试一次' : '重新下载',
                style: const TextStyle(fontSize: 14),
              ),
            ),
          ],
        );
    }
  }
}
