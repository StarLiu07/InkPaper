import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;

import 'package:http/http.dart' as http;
import 'package:inkpaper/config/app_config.dart';
import 'package:inkpaper/services/app_info_service.dart';
import 'package:inkpaper/utils/logger.dart';

/// 一个更新检查数据源。
///
/// 个人二开默认直连 GitHub Releases（`StarLiu07/InkPaper`）。Gitee 镜像仍作为
/// 可选数据源保留：显式传入时才会被请求，用来覆盖国内网的兜底场景。两家的
/// Release JSON 结构基本一致（`tag_name` / `name` / `body` /
/// `assets[].browser_download_url`），差别只在 Gitee 没有 `html_url`、
/// `published_at` 和资产里的 `size`，缺的字段用本类的模板补出来。
class UpdateSource {
  const UpdateSource({
    required this.id,
    required this.label,
    required this.apiUrl,
    required this.releasePageTemplate,
    required this.apkUrlTemplate,
  });

  /// 数据源标识（写日志用）
  final String id;

  /// 展示给用户的名字
  final String label;

  /// `releases/latest` 接口
  final String apiUrl;

  /// Release 页面模板，`{tag}` 会替换成 `v1.1.75`
  final String releasePageTemplate;

  /// APK 直链模板，`{tag}` 会替换成 `v1.1.75`
  ///
  /// Gitee 的 Release JSON 里不一定带附件直链，所以按 CI 的固定命名规则
  /// （`InkPaper-<tag>-android.apk`）拼出来兜底。
  final String apkUrlTemplate;

  Uri? releasePageFor(String tag) =>
      Uri.tryParse(releasePageTemplate.replaceAll('{tag}', tag));

  Uri? apkUrlFor(String tag) =>
      Uri.tryParse(apkUrlTemplate.replaceAll('{tag}', tag));

  /// 默认数据源：直连个人 Fork 的 GitHub Releases。
  ///
  /// 个人二开只维护 `StarLiu07/InkPaper` 这一个发布渠道，上游的 Gitee 镜像里
  /// 是上游自己的版本号，混进来只会提示一个与二开包无关的更新。Gitee 常量
  /// 仍然保留，供显式传入的测试和关于页解锁后的备用下载源使用。
  ///
  /// 请求是开屏后台发起的，失败最多等一个 [AppConfig.updateCheckTimeout]，
  /// 不会拖慢启动；API 被限流时会改走同一仓库的公开 Release 页，不会换成
  /// 别的仓库。
  static const List<UpdateSource> all = [github];

  static const UpdateSource gitee = UpdateSource(
    id: 'gitee',
    label: 'Gitee 镜像（国内加速）',
    apiUrl: AppConfig.giteeLatestReleaseApi,
    releasePageTemplate: '${AppConfig.giteeRepo}/releases/tag/{tag}',
    apkUrlTemplate:
        '${AppConfig.giteeRepo}/releases/download/{tag}/InkPaper-{tag}-android.apk',
  );

  static const UpdateSource github = UpdateSource(
    id: 'github',
    label: 'GitHub',
    apiUrl: AppConfig.githubLatestReleaseApi,
    releasePageTemplate: '${AppConfig.githubRepo}/releases/tag/{tag}',
    apkUrlTemplate:
        '${AppConfig.githubRepo}/releases/download/{tag}/InkPaper-{tag}-android.apk',
  );
}

/// 一次更新检查的结果。
class UpdateCheckResult {
  const UpdateCheckResult({
    required this.currentVersion,
    required this.latestVersion,
    required this.releasePageUrl,
    this.releaseName = '',
    this.releaseNotes = '',
    this.apkDownloadUrl,
    this.apkSizeBytes,
    this.publishedAt,
    this.sourceId = '',
    this.sourceLabel = '',
  });

  /// 本机版本（来自打包元数据，形如 `1.1.68`）
  final String currentVersion;

  /// 远端最新版本（已去掉 `v` 前缀，形如 `1.1.69`）
  final String latestVersion;

  /// Release 页面
  final Uri releasePageUrl;

  /// Release 标题
  final String releaseName;

  /// Release 说明（markdown，来自 CHANGELOG）
  final String releaseNotes;

  /// APK 直链，Release 里找不到时为 null
  final Uri? apkDownloadUrl;

  /// APK 字节数（Gitee 不返回该字段，可能为 null）
  final int? apkSizeBytes;

  /// 发布时间
  final DateTime? publishedAt;

  /// 命中哪个数据源（`gitee` / `github`）
  final String sourceId;

  /// 数据源展示名
  final String sourceLabel;

  /// 远端版本是否比本机新
  bool get hasUpdate => compareVersions(latestVersion, currentVersion) > 0;

  /// 下载链接：优先 APK 直链，没有就回落到 Release 页面
  Uri get downloadUrl => apkDownloadUrl ?? releasePageUrl;

  /// 主地址上确实没有安装包时的退路：同 tag 的 GitHub 直链。
  ///
  /// 只对 Gitee 源给出 —— Gitee 的附件走的是独立上传通道，历史上失败过好几次
  /// （1.1.83 那次 Release 建出来了、APK 却没传上去），这时 Gitee 直链恒返回
  /// 404，而 GitHub 上的同名资产是好的。GitHub 在国内很慢，所以只在下载明确
  /// 回 403/404/410 时才用，正常情况完全走不到这里。
  List<Uri> get fallbackApkUrls {
    if (sourceId != UpdateSource.gitee.id) {
      return const <Uri>[];
    }
    // CI 的 tag 一定带 `v` 前缀（release.yml 的 prepare 步骤会校验），而
    // [latestVersion] 已经把 `v` 剥掉了，这里补回去。
    final url = UpdateSource.github.apkUrlFor('v$latestVersion');
    return url == null ? const <Uri>[] : <Uri>[url];
  }
}

/// 检查更新失败，[message] 可直接展示给用户。
class UpdateCheckException implements Exception {
  const UpdateCheckException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() => 'UpdateCheckException: $message (${cause ?? '-'})';
}

/// 比较两个版本号：返回 `> 0` 表示 [a] 更新，`0` 表示相同。
///
/// 只比较 `x.y.z` 数字段：忽略 `v` 前缀、`+build` 构建号和 `-beta` 之类的
/// 预发布后缀；段数不齐时缺失段按 0 补齐（`1.2` == `1.2.0`）。
int compareVersions(String a, String b) {
  final left = _versionSegments(a);
  final right = _versionSegments(b);
  final length = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < length; i++) {
    final l = i < left.length ? left[i] : 0;
    final r = i < right.length ? right[i] : 0;
    if (l != r) {
      return l > r ? 1 : -1;
    }
  }
  return 0;
}

List<int> _versionSegments(String raw) {
  var value = raw.trim();
  if (value.startsWith('v') || value.startsWith('V')) {
    value = value.substring(1);
  }
  value = value.split('+').first.split('-').first;
  if (value.isEmpty) {
    return const [];
  }
  return value
      .split('.')
      .map((part) => int.tryParse(part.trim()) ?? 0)
      .toList(growable: false);
}

/// 把 `releases/latest` 的 JSON 解析成 [UpdateCheckResult]。
///
/// 抽成顶层函数便于单测：不碰网络也能覆盖各种资产组合。[source] 用来补
/// JSON 里缺的字段（Gitee 没有 `html_url` / `published_at` / `size`）。
UpdateCheckResult parseLatestRelease(
  Map<String, dynamic> json, {
  required String currentVersion,
  UpdateSource? source,
}) {
  final tag = (json['tag_name'] as String?)?.trim() ?? '';
  final latestVersion =
      tag.startsWith('v') || tag.startsWith('V') ? tag.substring(1) : tag;
  if (latestVersion.isEmpty) {
    throw const UpdateCheckException('返回数据缺少版本号');
  }

  // 注意 `Uri.tryParse('')` 返回的是空 Uri 而不是 null，不能直接用 ?? 兜底。
  final htmlUrl = (json['html_url'] as String?)?.trim() ?? '';
  final parsedHtmlUrl = htmlUrl.isEmpty ? null : Uri.tryParse(htmlUrl);
  final releasePageUrl = parsedHtmlUrl ??
      source?.releasePageFor(tag) ??
      Uri.parse(AppConfig.githubRepo);

  Uri? apkUrl;
  int? apkSize;
  final assets = json['assets'];
  if (assets is List) {
    for (final asset in assets) {
      if (asset is! Map) {
        continue;
      }
      final name = asset['name'];
      final url = asset['browser_download_url'];
      if (name is! String || url is! String) {
        continue;
      }
      if (!name.toLowerCase().endsWith('.apk')) {
        continue;
      }
      apkUrl = url.isEmpty ? null : Uri.tryParse(url);
      final size = asset['size'];
      if (size is int) {
        apkSize = size;
      }
      break;
    }
  }
  // Gitee 的附件不一定会出现在 assets 里，按固定命名规则拼直链兜底。
  apkUrl ??= source?.apkUrlFor(tag);

  final rawName = (json['name'] as String?)?.trim() ?? '';
  final publishedRaw = (json['published_at'] as String?) ??
      (json['created_at'] as String?) ??
      '';

  return UpdateCheckResult(
    currentVersion: currentVersion,
    latestVersion: latestVersion,
    releaseName: rawName.isEmpty ? 'v$latestVersion' : rawName,
    releaseNotes: (json['body'] as String?)?.trim() ?? '',
    releasePageUrl: releasePageUrl,
    apkDownloadUrl: apkUrl,
    apkSizeBytes: apkSize,
    publishedAt: DateTime.tryParse(publishedRaw),
    sourceId: source?.id ?? '',
    sourceLabel: source?.label ?? '',
  );
}

/// 依次尝试各个数据源拉最新 Release 并与本机版本比对。
///
/// 顺序由构造参数决定，默认只走 GitHub Releases（见 [UpdateSource.all]）：任一
/// 源拿到数据就立即返回，只有全部失败才抛 [UpdateCheckException]（用最后一个
/// 错误）。
class UpdateCheckService {
  UpdateCheckService({
    http.Client? client,
    List<UpdateSource>? sources,
  })  : _client = client ?? http.Client(),
        _sources = sources ?? UpdateSource.all,
        // 只有默认实例共享冷却：开屏自动检查与关于页手动检查各建一个 service，
        // 不共享的话连点会把同一个 REST 限流窗口再撞一遍。注入 client 的调用
        // （测试）各自持有冷却表，互不影响。
        _restBackoff =
            client == null ? _sharedRestBackoff : <String, _RestBackoff>{};

  static const Logger _log = Logger('UpdateCheck');

  /// 确认限流后的 REST 冷却，键是 API 地址。
  static final Map<String, _RestBackoff> _sharedRestBackoff =
      <String, _RestBackoff>{};

  /// 响应没有给出可用截止时间时的短暂退避。
  static const Duration _defaultRateLimitBackoff = Duration(minutes: 1);

  /// CI 发布的 tag 固定为 `vX.Y.Z`（release.yml 会校验与 pubspec 一致）。
  static final RegExp _releaseTagPattern = RegExp(r'^v\d+\.\d+\.\d+$');

  /// `releases/latest` 正常会用其中一种状态码跳转。
  static const Set<int> _redirectStatusCodes = {
    301,
    302,
    303,
    307,
    308,
  };

  /// 公开 Release 页的最新版地址；不经过 API，所以不受 API 限流影响。
  static final Uri _publicLatestReleaseUri =
      Uri.parse('${AppConfig.githubRepo}/releases/latest');

  final http.Client _client;
  final List<UpdateSource> _sources;
  final Map<String, _RestBackoff> _restBackoff;

  /// 检查更新；所有数据源都失败时抛 [UpdateCheckException]。
  Future<UpdateCheckResult> check() async {
    UpdateCheckException? lastError;
    for (final source in _sources) {
      try {
        return await _checkFrom(source);
      } on UpdateCheckException catch (e) {
        lastError = e;
        _log.warning(
          'Update source failed',
          data: {'source': source.id, 'error': e.message},
        );
      }
    }
    throw lastError ?? const UpdateCheckException('网络请求失败，请检查网络后重试');
  }

  Future<UpdateCheckResult> _checkFrom(UpdateSource source) async {
    final isPersonalForkGitHub = source.apiUrl == UpdateSource.github.apiUrl;

    if (isPersonalForkGitHub) {
      final blocked = _restBackoff[source.apiUrl];
      if (blocked != null) {
        if (blocked.until.isAfter(DateTime.now())) {
          _log.info(
            'GitHub REST is cooling down, checking public release page',
            data: {'until': blocked.until.toIso8601String()},
          );
          return _checkPublicReleasePage(source, restError: blocked.error);
        }
        _restBackoff.remove(source.apiUrl);
      }
    }

    final uri = Uri.parse(source.apiUrl);
    http.Response response;
    try {
      response = await _client.get(
        uri,
        headers: {
          'Accept': 'application/json',
          'User-Agent': AppInfoService.userAgent,
        },
      ).timeout(AppConfig.updateCheckTimeout);
    } on TimeoutException catch (e) {
      throw UpdateCheckException('请求超时，请稍后重试', cause: e);
    } on Object catch (e) {
      throw UpdateCheckException('网络请求失败，请检查网络后重试', cause: e);
    }

    // 未认证的 GitHub API 按 IP 限流（60 次/小时），触发时是 403 / 429。
    // 只有确认限流才显示「频繁」：GitHub 的普通 403 更可能是访问受限。
    if (response.statusCode == 403 || response.statusCode == 429) {
      if (!isPersonalForkGitHub) {
        throw const UpdateCheckException('请求过于频繁，请稍后再试');
      }
      final rateLimited =
          response.statusCode == 429 || _hasRateLimitEvidence(response);
      final error = rateLimited
          ? const UpdateCheckException('请求过于频繁，请稍后再试')
          : const UpdateCheckException('访问受限（HTTP 403），请稍后再试');
      if (rateLimited) {
        final deadline = _rateLimitDeadline(response);
        _restBackoff.update(
          source.apiUrl,
          (current) => deadline.isAfter(current.until)
              ? _RestBackoff(deadline, error)
              : current,
          ifAbsent: () => _RestBackoff(deadline, error),
        );
      }
      return _checkPublicReleasePage(source, restError: error);
    }
    if (response.statusCode == 404) {
      throw const UpdateCheckException('仓库还没有已发布的正式版本');
    }
    if (response.statusCode != 200) {
      throw UpdateCheckException('服务返回异常（HTTP ${response.statusCode}）');
    }

    final Object? decoded;
    try {
      // 说明里含中文，按 UTF-8 解码避免乱码。
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } on Object catch (e) {
      throw UpdateCheckException('返回数据格式异常', cause: e);
    }
    if (decoded is! Map<String, dynamic>) {
      throw const UpdateCheckException('返回数据格式异常');
    }

    final result = parseLatestRelease(
      decoded,
      currentVersion: AppInfoService.version,
      source: source,
    );
    _log.info(
      'Checked latest release',
      data: {
        'source': source.id,
        'current': result.currentVersion,
        'latest': result.latestVersion,
        'hasUpdate': result.hasUpdate,
        'hasApk': result.apkDownloadUrl != null,
      },
    );
    return result;
  }

  /// 公开 Release 页兜底：REST 被限流时仍能拿到最新版本。
  ///
  /// 只认同仓库 `https://github.com/StarLiu07/InkPaper/releases/tag/vX.Y.Z`
  /// 的跳转，既防跨站/跨仓库跳转，也保证 tag 符合发布工作流的命名约定。
  /// 兜底失败时抛出 [restError]，保留原始 API 错误作为面向用户的诊断。
  Future<UpdateCheckResult> _checkPublicReleasePage(
    UpdateSource source, {
    required UpdateCheckException restError,
  }) async {
    try {
      final response = await _sendHead(_publicLatestReleaseUri);
      final location = response.headers['location'];
      // 不依赖 isRedirect：MockClient 构造的 3xx 响应默认不会带上该标记。
      final tag =
          _redirectStatusCodes.contains(response.statusCode) && location != null
              ? _releaseTagFromRedirect(_publicLatestReleaseUri, location)
              : null;
      if (tag == null) {
        throw UpdateCheckException(
          '公开更新页返回异常（HTTP ${response.statusCode}）',
        );
      }

      final result = parseLatestRelease(
        {'tag_name': tag},
        currentVersion: AppInfoService.version,
        source: source,
      );
      _log.info(
        'Checked latest release from public page',
        data: {
          'source': source.id,
          'latest': result.latestVersion,
          'hasUpdate': result.hasUpdate,
        },
      );
      return result;
    } on UpdateCheckException catch (e) {
      _log.warning(
        'Public release page fallback failed',
        data: {'source': source.id, 'error': e.message},
      );
      throw restError;
    }
  }

  /// HEAD 公开页拿跳转地址，超时/网络错误统一转成 [UpdateCheckException]。
  Future<http.Response> _sendHead(Uri uri) async {
    try {
      final request = http.Request('HEAD', uri)
        ..followRedirects = false
        ..headers['User-Agent'] = AppInfoService.userAgent;
      return await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(AppConfig.updateCheckTimeout);
    } on TimeoutException catch (e) {
      throw UpdateCheckException('请求超时，请稍后重试', cause: e);
    } on Object catch (e) {
      throw UpdateCheckException('网络请求失败，请检查网络后重试', cause: e);
    }
  }

  /// 从相对/绝对 Location 中提取合法 tag；不合法返回 null。
  static String? _releaseTagFromRedirect(Uri base, String location) {
    final Uri target;
    try {
      target = base.resolve(location.trim());
    } on FormatException {
      return null;
    }
    if (target.scheme != 'https' || target.host != 'github.com') {
      return null;
    }
    if (target.hasQuery || target.hasFragment) {
      return null;
    }

    final repo = Uri.parse(AppConfig.githubRepo).pathSegments;
    final segments = target.pathSegments;
    if (segments.length != repo.length + 3) {
      return null;
    }
    for (var i = 0; i < repo.length; i++) {
      if (segments[i] != repo[i]) {
        return null;
      }
    }
    if (segments[repo.length] != 'releases' ||
        segments[repo.length + 1] != 'tag') {
      return null;
    }

    final tag = segments.last;
    return _releaseTagPattern.hasMatch(tag) ? tag : null;
  }

  /// 429 / 403 是否真的带限流证据；普通 403 不算。
  static bool _hasRateLimitEvidence(http.Response response) {
    if (response.headers['x-ratelimit-remaining']?.trim() == '0') {
      return true;
    }
    if ((response.headers['retry-after']?.trim() ?? '').isNotEmpty) {
      return true;
    }
    final body =
        utf8.decode(response.bodyBytes, allowMalformed: true).toLowerCase();
    return body.contains('rate limit') || body.contains('too many requests');
  }

  /// 取 Retry-After 与 x-ratelimit-reset 中较晚的有效截止时间。
  static DateTime _rateLimitDeadline(http.Response response) {
    final now = DateTime.now().toUtc();
    DateTime? deadline;

    final retryAfter = response.headers['retry-after']?.trim() ?? '';
    if (retryAfter.isNotEmpty) {
      final seconds = int.tryParse(retryAfter);
      if (seconds != null) {
        deadline = now.add(Duration(seconds: seconds));
      } else {
        try {
          deadline = HttpDate.parse(retryAfter);
        } on Object {
          // 解析不了就当没有这个头，走下面的短暂退避。
        }
      }
    }

    final reset = int.tryParse(
      response.headers['x-ratelimit-reset']?.trim() ?? '',
    );
    if (reset != null) {
      final resetAt =
          DateTime.fromMillisecondsSinceEpoch(reset * 1000, isUtc: true);
      if (deadline == null || resetAt.isAfter(deadline)) {
        deadline = resetAt;
      }
    }

    if (deadline != null && deadline.isAfter(now)) {
      return deadline;
    }
    return now.add(_defaultRateLimitBackoff);
  }

  void dispose() => _client.close();
}

/// 一次确认限流的冷却记录。
class _RestBackoff {
  const _RestBackoff(this.until, this.error);

  final DateTime until;
  final UpdateCheckException error;
}
