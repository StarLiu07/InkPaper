import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:inkpaper/models/memos_remote_note.dart';
import 'package:inkpaper/services/api_service_factory.dart';
import 'package:inkpaper/services/memos_resource_service.dart';

/// 只读会话的失败分类。
///
/// 导入界面要能分别给出「地址错了 / 令牌过期 / 不是 Memos / 账号取不到 /
/// 网络不通」这几种提示，所以错误必须是可判别的枚举，而不是一段文案。
enum MemosReadErrorKind {
  invalidServerUrl,
  missingAccessToken,
  network,
  timeout,
  unauthorized,
  notMemosServer,
  httpError,
  malformedResponse,
  missingAccountIdentity,
  invalidResourcePath,
  attachmentTooLarge,
}

/// 一次只读请求失败的描述。[statusCode] 只在 HTTP 层失败时存在。
class MemosReadError {
  const MemosReadError(this.kind, this.message, {this.statusCode});

  final MemosReadErrorKind kind;
  final String message;
  final int? statusCode;

  @override
  String toString() =>
      statusCode == null ? message : '$message (HTTP $statusCode)';
}

class MemosReadException implements Exception {
  const MemosReadException(this.error);

  final MemosReadError error;

  MemosReadErrorKind get kind => error.kind;

  @override
  String toString() =>
      'MemosReadException(${error.kind.name}): ${error.message}';
}

/// 拉不完的原因。无论如何都不等于「服务端就这些」。
enum MemosNotesPartialReason {
  /// 服务端把同一个续页令牌发了两次，分页不会前进。
  duplicatePageToken,

  /// 到了调用方的页数上限，服务端还有续页。
  pageLimitReached,

  /// 中途某一页 HTTP 失败 / 超时 / 断网。
  requestFailed,

  /// 某一页的 JSON 结构不是预期形状。
  malformedPage,

  /// 清单里有条目读不出来：不是对象，或者没有可用的服务端 ID。
  ///
  /// 跳过这些条目后剩下的笔记是可用的，但**不能**当完整清单交付：导入侧要
  /// 知道「有一部分没进来」，否则会以为服务端就这么多。
  invalidEntry,
}

/// 笔记清单的四种结果。
///
/// 「完整空清单」单独成一态，是因为导入必须能区分「这台服务器真的没笔记」
/// 和「一条都没读到（可能分页/权限出问题）」——前者可以直接结束，后者要报错。
sealed class MemosNotesResult {
  const MemosNotesResult();

  /// 已经读到的笔记；[MemosNotesFailed] 恒为空。
  List<MemosRemoteNote> get notes;
}

/// 读到了终止页（服务端明确没有下一页），且清单里每一条都能用。
class MemosNotesComplete extends MemosNotesResult {
  const MemosNotesComplete(this.notes);

  @override
  final List<MemosRemoteNote> notes;
}

/// 读到了终止页，服务端确实返回了空数组。
///
/// 只有在「本来就没有条目」时才成立：如果条目存在但全都没有可用的服务端
/// ID，那是 [MemosNotesFailed]，不是空清单。
class MemosNotesEmpty extends MemosNotesResult {
  const MemosNotesEmpty();

  @override
  List<MemosRemoteNote> get notes => const <MemosRemoteNote>[];
}

/// 读到了 [notes]，但明确知道还有没读到的部分。
class MemosNotesPartial extends MemosNotesResult {
  const MemosNotesPartial({
    required this.notes,
    required this.reason,
    required this.detail,
  });

  @override
  final List<MemosRemoteNote> notes;
  final MemosNotesPartialReason reason;

  /// 给人看的说明，例如「第 3 页返回 HTTP 500」。
  final String detail;
}

/// 一条都没读到就失败了（第一页就失败），或身份在使用中失效。
class MemosNotesFailed extends MemosNotesResult {
  const MemosNotesFailed(this.error);

  final MemosReadError error;

  @override
  List<MemosRemoteNote> get notes => const <MemosRemoteNote>[];
}

/// 会话发出去的一条请求，用于核对「只调只读接口」和「跨域不带凭据」。
///
/// 只记方法与完整 URL（含查询串，便于确认分页参数），不记任何请求头，
/// 所以日志本身不含令牌。
class MemosRequestRecord {
  const MemosRequestRecord({
    required this.method,
    required this.url,
    required this.sentCredentials,
  });

  final String method;
  final String url;

  /// 这次请求是否带上了 `Authorization` / `Cookie`。
  final bool sentCredentials;

  @override
  String toString() => '$method $url (credentials: $sentCredentials)';
}

/// 一次附件下载的结果。
class MemosAttachmentData {
  const MemosAttachmentData({
    required this.bytes,
    required this.sourceUrl,
    required this.isCrossOrigin,
    this.contentType,
  });

  final Uint8List bytes;
  final String sourceUrl;

  /// 资源不在会话服务器同源上：这种情况下**没有**携带任何 Memos 凭据。
  final bool isCrossOrigin;
  final String? contentType;
}

/// 供「从 Memos 导入」使用的独立只读会话。
///
/// 设计约束（MI-02）：
/// * 只读。会话里没有任何写接口：方法白名单只放 `GET` 与本会话 baseUrl 下的
///   `POST /api/v1/auth/status`（老版本用它代替 `auth/me` 读当前账号）。非
///   `GET` 请求碰到重定向直接停止，不会被 302 带到别的路径上。
/// * 凭据只留在会话里。访问令牌是私有字段，且只在 [_openStream] 里、且仅当
///   目标与创建会话时验证过的 origin 同源时才写进请求头；跨域资源一律不带。
/// * 附件大小上限在缓冲之前生效：先看 `content-length`，没有（或不实）就按流
///   累计，越限立刻取消读取。
/// * 必须验证过才能用。[connect] 是唯一的构造入口，它在返回前完成服务器与
///   账号身份验证；取不到账号标识时直接抛 [MemosReadErrorKind
///   .missingAccountIdentity]，不会退化成「匿名成功」。
/// * 本类不碰本地库：笔记落库、去重、引用映射、附件持久化都由后续导入任务做。
class MemosReadSession {
  MemosReadSession._({
    required http.Client client,
    required bool ownsClient,
    required String serverBaseUrl,
    required String serverOrigin,
    required String accessToken,
    required Duration timeout,
  })  : _client = client,
        _ownsClient = ownsClient,
        baseUrl = serverBaseUrl,
        _origin = serverOrigin,
        _accessToken = accessToken,
        _timeout = timeout,
        _resources = MemosResourceService(baseUrl: serverBaseUrl);

  /// 打开一个只读会话：校验地址、探版本、验账号，全部通过才返回。
  ///
  /// [client] 只给测试注入；不传时由会话自己建并在 [close] 里关掉。
  static Future<MemosReadSession> connect({
    required String serverUrl,
    required String accessToken,
    http.Client? client,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final normalized = _normalizeServerUrl(serverUrl);
    final token = accessToken.trim();
    if (token.isEmpty) {
      throw const MemosReadException(
        MemosReadError(
          MemosReadErrorKind.missingAccessToken,
          '访问令牌不能为空，请先在 Memos 里生成一个访问令牌',
        ),
      );
    }

    final session = MemosReadSession._(
      client: client ?? http.Client(),
      ownsClient: client == null,
      serverBaseUrl: normalized,
      serverOrigin: Uri.parse(normalized).origin,
      accessToken: token,
      timeout: timeout,
    );

    try {
      await session._initialize();
      return session;
    } on Object {
      session.close();
      rethrow;
    }
  }

  /// 单次附件下载的默认上限。整块进内存，超过就明确报错而不是赌 OOM。
  static const int defaultMaxAttachmentBytes = 32 * 1024 * 1024;

  /// 请求日志上限。导入一份清单也就几百次请求，留这个量够排查了。
  static const int _maxRequestLogEntries = 512;

  static const Map<String, String> _jsonHeaders = <String, String>{
    'Accept': 'application/json',
  };

  /// 规范化后的服务器地址（无尾斜杠），所有请求都以它为前缀。
  final String baseUrl;

  final String _origin;
  final http.Client _client;
  final bool _ownsClient;
  final String _accessToken;
  final Duration _timeout;
  final MemosResourceService _resources;

  final List<MemosRequestRecord> _requestLog = <MemosRequestRecord>[];

  /// 老版本唯一允许的 `POST`：`auth/status` 的语义是「读当前账号」，不是写入。
  ///
  /// 路径由本会话的 [baseUrl] 精确算出，反代加了路径前缀也对得上；反过来，
  /// 指向别处的 `POST` 一眼就能被拒。
  late final Set<String> _readOnlyPostPaths = <String>{
    Uri.parse('$baseUrl/api/v1/auth/status').path,
  };

  int _serverVersion = 0;
  String _accountId = '';
  String? _accountName;

  /// 服务端小版本号（26 表示 v0.26.x）。分页与端点形态由它决定。
  int get serverVersion => _serverVersion;

  /// 已验证账号的标识（服务端 id；id 缺失时退化成 username）。
  String get accountId => _accountId;

  /// 账号名（username / nickname），只用于展示。
  String? get accountName => _accountName;

  /// 到目前为止发出的请求，按时间顺序。用于核对只读性与凭据范围。
  List<MemosRequestRecord> get requestLog =>
      List<MemosRequestRecord>.unmodifiable(_requestLog);

  void close() {
    if (_ownsClient) {
      _client.close();
    }
  }

  // ── 会话建立 ─────────────────────────────────────────────────────────────

  Future<void> _initialize() async {
    final detected = await _detectServerVersion();
    final account = await _verifyAccount(detected);
    _serverVersion = account.version;
    _accountId = account.accountId;
    _accountName = account.accountName;
  }

  /// 版本探测只是「少走弯路」，失败不算错：自建实例常把
  /// `/workspace/profile` 藏在反代后面，那就按账号接口的返回形态判断。
  Future<int?> _detectServerVersion() async {
    try {
      final response = await _send(
        'GET',
        Uri.parse('$baseUrl/api/v1/workspace/profile'),
        headers: _jsonHeaders,
        // 公开端点，不需要令牌：少一次令牌出门的机会。
        withCredentials: false,
      );
      if (response.statusCode != 200) {
        return null;
      }
      final decoded = _decodeJsonBody(response);
      if (decoded is! Map) {
        return null;
      }
      final rawVersion = Map<String, dynamic>.from(decoded)['version'];
      if (rawVersion is! String) {
        return null;
      }
      return _minorVersion(rawVersion);
    } on MemosReadException {
      return null;
    }
  }

  Future<({int version, String accountId, String? accountName})> _verifyAccount(
    int? detected,
  ) async {
    // 端点形态只有三套（v0.26+ / v0.22–25 / v0.21），按「探测到的版本优先」
    // 排序试一遍。同一台服务器通常只有一套能通，所以 404/405 时换下一套，
    // 其它错误（超时、断网、令牌失效）换端点也是白试，直接抛。
    final attempts = <int>[];
    if (detected != null) {
      attempts.add(_endpointVersionFor(detected));
    }
    for (final candidate in const <int>[26, 22, 21]) {
      if (!attempts.contains(candidate)) {
        attempts.add(candidate);
      }
    }

    for (final endpointVersion in attempts) {
      try {
        final account = await _fetchAccount(endpointVersion);
        return (
          version: _resolvedVersion(endpointVersion, detected),
          accountId: account.id,
          accountName: account.name,
        );
      } on MemosReadException catch (error) {
        if (error.kind != MemosReadErrorKind.httpError) {
          rethrow;
        }
        final statusCode = error.error.statusCode;
        if (statusCode != 404 && statusCode != 405) {
          rethrow;
        }
      }
    }

    // 三套端点全是 404/405：这不是「读不到数据」，而是根本不认这个地址。
    throw const MemosReadException(
      MemosReadError(
        MemosReadErrorKind.notMemosServer,
        '没认出这是 Memos 服务器：账号接口都返回 404，请确认地址是否少了路径前缀',
      ),
    );
  }

  Future<({String id, String? name})> _fetchAccount(
    int endpointVersion,
  ) async {
    final http.Response response;
    if (endpointVersion >= 26) {
      response = await _send(
        'GET',
        Uri.parse('$baseUrl/api/v1/auth/me'),
        headers: _jsonHeaders,
      );
    } else if (endpointVersion >= 22) {
      // 老版本只有这个接口能取当前账号；语义是读取状态，不是写入。
      response = await _send(
        'POST',
        Uri.parse('$baseUrl/api/v1/auth/status'),
        headers: _jsonHeaders,
      );
    } else {
      response = await _send(
        'GET',
        Uri.parse('$baseUrl/api/v1/user/me'),
        headers: _jsonHeaders,
      );
    }

    if (response.statusCode == 401 || response.statusCode == 403) {
      throw MemosReadException(
        MemosReadError(
          MemosReadErrorKind.unauthorized,
          '访问令牌无效或已过期',
          statusCode: response.statusCode,
        ),
      );
    }
    if (response.statusCode != 200) {
      throw MemosReadException(
        MemosReadError(
          MemosReadErrorKind.httpError,
          '账号身份验证失败',
          statusCode: response.statusCode,
        ),
      );
    }

    final decoded = _decodeJsonBody(response);
    if (decoded is! Map) {
      throw const MemosReadException(
        MemosReadError(
          MemosReadErrorKind.malformedResponse,
          '账号接口返回的不是对象',
        ),
      );
    }
    final payload = Map<String, dynamic>.from(decoded);

    final rawUser = payload['user'];
    final user = rawUser is Map ? Map<String, dynamic>.from(rawUser) : payload;

    // v0.21 用数字 `id`，v0.22+ 用 `name: users/<id>`，两代都可能还有 username。
    var id = user['id']?.toString().trim() ?? '';
    if (id.contains('/')) {
      id = id.split('/').last;
    }
    if (id.isEmpty) {
      final name = user['name']?.toString().trim() ?? '';
      if (name.isNotEmpty) {
        id = name.contains('/') ? name.split('/').last : name;
      }
    }

    final username = user['username']?.toString().trim() ?? '';
    if (id.isEmpty && username.isEmpty) {
      throw const MemosReadException(
        MemosReadError(
          MemosReadErrorKind.missingAccountIdentity,
          '服务器没有返回账号标识（缺 id / name / username），无法确认导入来源',
        ),
      );
    }

    final nickname = user['nickname']?.toString().trim() ?? '';
    final displayName = username.isNotEmpty
        ? username
        : (nickname.isNotEmpty ? nickname : (id.isNotEmpty ? id : null));
    return (id: id.isNotEmpty ? id : username, name: displayName);
  }

  // ── 笔记清单 ─────────────────────────────────────────────────────────────

  /// 读取服务器上的笔记清单。
  ///
  /// 结果区分四种：完整、完整空、部分、失败。**只有拿到终止页**（服务端不再
  /// 下发续页令牌）才是完整；重复令牌、页数上限、中途失败一律是「部分」，
  /// 调用方据此决定要不要提示「只导入了前 N 条」。
  ///
  /// [pageSize] 与 [maxPages] 共同定出这次读清单的**条数上限**
  /// （`pageSize * maxPages`，即调用方选的范围）。两代接口都必须执行它：新版
  /// 按页拉，页数到上限就停；旧版一次返回整份数组，条数超了同样判为超限。
  /// 超限一律返回 [MemosNotesPartial]（`pageLimitReached`），导入器据此整次
  /// 不写库——半份清单比没有更难收拾。
  Future<MemosNotesResult> listNotes({
    int pageSize = 100,
    int maxPages = 200,
  }) async {
    if (pageSize <= 0) {
      throw ArgumentError.value(pageSize, 'pageSize', '必须为正数');
    }
    if (maxPages <= 0) {
      throw ArgumentError.value(maxPages, 'maxPages', '必须为正数');
    }
    final maxNotes = pageSize * maxPages;
    if (_serverVersion >= 22) {
      return _listPaged(
        pageSize: pageSize,
        maxPages: maxPages,
        maxNotes: maxNotes,
      );
    }
    return _listLegacy(maxNotes: maxNotes);
  }

  /// v0.21：一次返回裸数组，没有分页也没有续页令牌。
  ///
  /// 拿到的总数超过 [maxNotes] 时不得装作读全了：这里返回 `pageLimitReached`
  /// 的部分结果，导入器会在下载附件和写库之前停下。
  Future<MemosNotesResult> _listLegacy({required int maxNotes}) async {
    final http.Response response;
    try {
      response = await _send(
        'GET',
        Uri.parse('$baseUrl/api/v1/memo'),
        headers: _jsonHeaders,
      );
    } on MemosReadException catch (error) {
      return MemosNotesFailed(error.error);
    }

    if (response.statusCode == 401 || response.statusCode == 403) {
      return MemosNotesFailed(
        MemosReadError(
          MemosReadErrorKind.unauthorized,
          '访问令牌无效或已过期',
          statusCode: response.statusCode,
        ),
      );
    }
    if (response.statusCode != 200) {
      return MemosNotesFailed(
        MemosReadError(
          MemosReadErrorKind.httpError,
          '获取笔记清单失败',
          statusCode: response.statusCode,
        ),
      );
    }

    final Object? decoded;
    try {
      decoded = _decodeJsonBody(response);
    } on MemosReadException catch (error) {
      return MemosNotesFailed(error.error);
    }
    if (decoded is! List) {
      return const MemosNotesFailed(
        MemosReadError(
          MemosReadErrorKind.malformedResponse,
          '旧版笔记接口返回的不是数组',
        ),
      );
    }

    if (decoded.length > maxNotes) {
      // 旧版没有分页，只能整份拿回来再比条数。超限时连「前 N 条」都不给：
      // 截断的清单会让引用改写指向不存在的目标，不如整次不写。
      return MemosNotesPartial(
        reason: MemosNotesPartialReason.pageLimitReached,
        detail: '服务器上共 ${decoded.length} 条，超出本次上限 $maxNotes 条',
        notes: const <MemosRemoteNote>[],
      );
    }

    final parsed = _parseNotes(decoded);
    return _finishList(parsed.notes, parsed.invalidEntries);
  }

  /// v0.22+：`pageToken` 续拉，直到服务端不再给令牌。
  ///
  /// [maxPages] 管页数、[maxNotes]（`pageSize * maxPages`）管条数。两个都要管：
  /// 服务端可能不理会 `pageSize`，一页就把整份清单吐回来，这时页数没超而条数
  /// 早超了。判超限时不返回任何笔记，交由上层整次不写库。
  Future<MemosNotesResult> _listPaged({
    required int pageSize,
    required int maxPages,
    required int maxNotes,
  }) async {
    final endpoint = Uri.parse('$baseUrl/api/v1/memos');
    final notes = <MemosRemoteNote>[];
    final usedTokens = <String>{};
    String? pageToken;
    var fetchedPages = 0;
    // 读不出来的条目要跨页累计：最后一页干净也不代表整份清单干净。
    var invalidEntries = 0;

    while (true) {
      final tokenForQuery = pageToken;
      final uri = endpoint.replace(
        queryParameters: <String, String>{
          'pageSize': '$pageSize',
          if (tokenForQuery != null) 'pageToken': tokenForQuery,
        },
      );

      final http.Response response;
      try {
        response = await _send('GET', uri, headers: _jsonHeaders);
      } on MemosReadException catch (error) {
        return _stopMidway(
          error.error,
          notes,
          MemosNotesPartialReason.requestFailed,
          '第 ${fetchedPages + 1} 页请求失败：${error.error.message}',
        );
      }

      // 令牌失效是「这次导入不能继续」，不是「只读到一部分」：中途还没读的
      // 页也没法再读，按失败上报，避免上层把半份清单当结果收下。
      if (response.statusCode == 401 || response.statusCode == 403) {
        return MemosNotesFailed(
          MemosReadError(
            MemosReadErrorKind.unauthorized,
            '访问令牌在读取过程中失效',
            statusCode: response.statusCode,
          ),
        );
      }
      if (response.statusCode != 200) {
        return _stopMidway(
          MemosReadError(
            MemosReadErrorKind.httpError,
            '获取笔记清单失败',
            statusCode: response.statusCode,
          ),
          notes,
          MemosNotesPartialReason.requestFailed,
          '第 ${fetchedPages + 1} 页返回 HTTP ${response.statusCode}',
        );
      }

      final Object? decoded;
      try {
        decoded = _decodeJsonBody(response);
      } on MemosReadException catch (error) {
        return _stopMidway(
          error.error,
          notes,
          MemosNotesPartialReason.malformedPage,
          '第 ${fetchedPages + 1} 页响应无法解析',
        );
      }
      if (decoded is! Map) {
        return _stopMidway(
          const MemosReadError(
            MemosReadErrorKind.malformedResponse,
            '笔记清单响应不是对象',
          ),
          notes,
          MemosNotesPartialReason.malformedPage,
          '第 ${fetchedPages + 1} 页响应不是对象',
        );
      }

      final page = Map<String, dynamic>.from(decoded);
      final pageMemos = page['memos'];
      if (pageMemos is! List) {
        return _stopMidway(
          const MemosReadError(
            MemosReadErrorKind.malformedResponse,
            '笔记清单响应缺少 memos 数组',
          ),
          notes,
          MemosNotesPartialReason.malformedPage,
          '第 ${fetchedPages + 1} 页没有 memos 数组',
        );
      }

      final parsed = _parseNotes(pageMemos);
      notes.addAll(parsed.notes);
      invalidEntries += parsed.invalidEntries;
      fetchedPages++;

      final nextToken = page['nextPageToken']?.toString() ?? '';
      if (nextToken.isEmpty) {
        // 唯一的完整出口：服务端明确表示没有下一页。
        //
        // 终止页不等于「读全了」：服务端可能一页就塞回超出上限的条目，也会
        // 无视 pageSize。累计条数超了按超限上报，交由上层整次不写库。
        if (notes.length > maxNotes) {
          return MemosNotesPartial(
            notes: const <MemosRemoteNote>[],
            reason: MemosNotesPartialReason.pageLimitReached,
            detail: '服务器上共 ${notes.length} 条，超出本次上限 $maxNotes 条',
          );
        }
        return _finishList(notes, invalidEntries);
      }

      if (usedTokens.contains(nextToken)) {
        return MemosNotesPartial(
          notes: List<MemosRemoteNote>.unmodifiable(notes),
          reason: MemosNotesPartialReason.duplicatePageToken,
          detail: '服务端在第 $fetchedPages 页后重复下发续页令牌，后续内容未读取',
        );
      }
      usedTokens.add(nextToken);

      if (fetchedPages >= maxPages) {
        return MemosNotesPartial(
          notes: List<MemosRemoteNote>.unmodifiable(notes),
          reason: MemosNotesPartialReason.pageLimitReached,
          detail: '已读 $fetchedPages 页（上限），服务端仍有续页',
        );
      }

      pageToken = nextToken;
    }
  }

  /// 中途停下的统一出口：一条都没读到算失败，读到了就算部分。
  MemosNotesResult _stopMidway(
    MemosReadError error,
    List<MemosRemoteNote> notes,
    MemosNotesPartialReason reason,
    String detail,
  ) {
    if (notes.isEmpty) {
      return MemosNotesFailed(error);
    }
    return MemosNotesPartial(
      notes: List<MemosRemoteNote>.unmodifiable(notes),
      reason: reason,
      detail: detail,
    );
  }

  /// 把一页原始条目拆成「能用的笔记」和「坏条目计数」。
  ///
  /// 坏条目不进清单，但要计数：一条缺 ID 的笔记没法做去重和引用映射，
  /// 静默丢掉会让上层以为读全了。
  ({List<MemosRemoteNote> notes, int invalidEntries}) _parseNotes(
    List<dynamic> rawList,
  ) {
    final parsed = <MemosRemoteNote>[];
    var invalid = 0;
    for (final entry in rawList) {
      if (entry is! Map) {
        invalid++;
        continue;
      }
      try {
        final note = MemosRemoteNote.tryFromJson(
          Map<String, dynamic>.from(entry),
        );
        if (note == null) {
          invalid++;
        } else {
          parsed.add(note);
        }
      } on Object {
        // 单个条目字段畸形（时间戳、附件表形状等）不该让整份清单读不出来。
        invalid++;
      }
    }
    return (notes: parsed, invalidEntries: invalid);
  }

  /// 清单收尾的统一判定，终态只有四种里的一种。
  ///
  /// 「完整空清单」的门槛刻意收紧：必须是服务端真的返回空数组。有坏条目时
  /// 就算一条都没剩下也只能报失败——「全部读不出来」和「本来就没有」对导入
  /// 是完全不同的两件事。
  MemosNotesResult _finishList(
    List<MemosRemoteNote> notes,
    int invalidEntries,
  ) {
    if (invalidEntries == 0) {
      return notes.isEmpty
          ? const MemosNotesEmpty()
          : MemosNotesComplete(List<MemosRemoteNote>.unmodifiable(notes));
    }

    if (notes.isEmpty) {
      return MemosNotesFailed(
        MemosReadError(
          MemosReadErrorKind.malformedResponse,
          '清单里的 $invalidEntries 条笔记都缺少可用的服务端 ID（或不是对象），一条都没能读出来',
        ),
      );
    }

    return MemosNotesPartial(
      notes: List<MemosRemoteNote>.unmodifiable(notes),
      reason: MemosNotesPartialReason.invalidEntry,
      detail: '有 $invalidEntries 条笔记缺少可用的服务端 ID（或不是对象），已跳过',
    );
  }

  // ── 附件 ─────────────────────────────────────────────────────────────────

  /// 把笔记里的资源路径解析成可下载的绝对地址。
  ///
  /// 只接受服务器资源路径（`/file/…`、`/o/r/…`、`attachments/…`）或完整
  /// http(s) 链接；本地相对路径一律拒绝，免得把 `images/x.jpg` 这种本地命中
  /// 拼到服务器域名下拼出一个假地址。
  Uri resolve(String pathOrUrl) {
    final trimmed = pathOrUrl.trim();
    if (trimmed.isEmpty) {
      throw const MemosReadException(
        MemosReadError(MemosReadErrorKind.invalidResourcePath, '资源路径为空'),
      );
    }
    final isAbsolute =
        trimmed.startsWith('http://') || trimmed.startsWith('https://');
    if (!isAbsolute && !MemosResourceService.isServerResourcePath(trimmed)) {
      throw MemosReadException(
        MemosReadError(
          MemosReadErrorKind.invalidResourcePath,
          '不是服务器资源路径：$trimmed',
        ),
      );
    }

    final resolved = Uri.tryParse(_resources.buildImageUrl(trimmed));
    if (resolved == null || !resolved.hasScheme || resolved.host.isEmpty) {
      throw MemosReadException(
        MemosReadError(
          MemosReadErrorKind.invalidResourcePath,
          '无法解析资源地址：$trimmed',
        ),
      );
    }
    return resolved;
  }

  /// 下载一个附件。
  ///
  /// 同源请求带令牌；跨域（资源外链到图床 / CDN）不带任何 Memos 凭据，
  /// 结果里用 [MemosAttachmentData.isCrossOrigin] 标出来。
  ///
  /// 大小上限在**缓冲之前**生效：响应头声明超限就直接放掉连接、一个字节都不
  /// 读；没有 `content-length`（或它撒谎）时按流累计，越限立刻中断下载。
  Future<MemosAttachmentData> readAttachment(
    String pathOrUrl, {
    int maxBytes = defaultMaxAttachmentBytes,
  }) async {
    if (maxBytes <= 0) {
      throw ArgumentError.value(maxBytes, 'maxBytes', '必须为正数');
    }
    final uri = resolve(pathOrUrl);
    final isCrossOrigin = !_isSameOrigin(uri);

    final http.StreamedResponse response;
    try {
      response = await _openStream(
        'GET',
        uri,
        headers: const <String, String>{'Accept': '*/*'},
      );
    } on MemosReadException catch (error) {
      throw MemosReadException(
        MemosReadError(
          error.kind,
          '下载附件失败：${error.error.message}',
          statusCode: error.error.statusCode,
        ),
      );
    }

    if (response.statusCode == 401 || response.statusCode == 403) {
      unawaited(_releaseStream(response.stream));
      throw MemosReadException(
        MemosReadError(
          MemosReadErrorKind.unauthorized,
          '下载附件时访问令牌无效或已过期',
          statusCode: response.statusCode,
        ),
      );
    }
    if (response.statusCode != 200) {
      unawaited(_releaseStream(response.stream));
      throw MemosReadException(
        MemosReadError(
          MemosReadErrorKind.httpError,
          '下载附件失败',
          statusCode: response.statusCode,
        ),
      );
    }

    // 第一道闸：只看响应头。声明超限时连一个数据分块都不读。
    final declaredLength = int.tryParse(
      response.headers['content-length'] ?? '',
    );
    if (declaredLength != null && declaredLength > maxBytes) {
      unawaited(_releaseStream(response.stream));
      throw MemosReadException(
        MemosReadError(
          MemosReadErrorKind.attachmentTooLarge,
          '附件声明 $declaredLength 字节，超过单次下载上限（$maxBytes 字节），未下载：$uri',
        ),
      );
    }

    // 第二道闸：没有长度或长度不实，按流累计，越限即断。
    final bytes = await _readBodyLimited(response, maxBytes, uri);

    return MemosAttachmentData(
      bytes: bytes,
      sourceUrl: uri.toString(),
      isCrossOrigin: isCrossOrigin,
      contentType: response.headers['content-type'],
    );
  }

  /// 边读边计数，越限立刻取消订阅。
  ///
  /// 不能先 `Response.fromStream` 再比长度：那等于先把整块读进内存，上限就只
  /// 剩「事后报个错」的作用。这里在收到第一个越限分块时就取消，服务端连接随
  /// 之中断，后面的字节一个都不读。
  Future<Uint8List> _readBodyLimited(
    http.StreamedResponse response,
    int maxBytes,
    Uri uri,
  ) async {
    final builder = BytesBuilder(copy: false);
    final completer = Completer<Uint8List>();
    var received = 0;
    var finished = false;
    StreamSubscription<List<int>>? subscription;

    void finish(MemosReadError? error) {
      if (finished) {
        return;
      }
      finished = true;
      _cancelQuietly(subscription);
      if (completer.isCompleted) {
        return;
      }
      if (error != null) {
        completer.completeError(MemosReadException(error));
      } else {
        completer.complete(builder.takeBytes());
      }
    }

    subscription = response.stream.listen(
      (chunk) {
        if (finished) {
          return;
        }
        received += chunk.length;
        if (received > maxBytes) {
          finish(
            MemosReadError(
              MemosReadErrorKind.attachmentTooLarge,
              '附件已读到 $received 字节，超过单次下载上限（$maxBytes 字节），已中断：$uri',
            ),
          );
          return;
        }
        builder.add(chunk);
      },
      onError: (Object error) {
        finish(
          MemosReadError(
            MemosReadErrorKind.network,
            '下载附件时连接中断：$error',
          ),
        );
      },
      onDone: () {
        finish(null);
      },
      cancelOnError: false,
    );

    return completer.future.timeout(
      _timeout,
      onTimeout: () {
        // 这里是已经超时的那条路：只收尾，不再回填 completer，避免给一个
        // 已完成（且已带错误）的 future 再补一次结果。
        if (!finished) {
          finished = true;
          _cancelQuietly(subscription);
        }
        throw MemosReadException(
          MemosReadError(
            MemosReadErrorKind.timeout,
            '下载附件超时（${uri.path}）',
          ),
        );
      },
    );
  }

  /// 不读正文就把响应放掉：订阅后立刻取消，别留一个半开的连接。
  Future<void> _releaseStream(Stream<List<int>> stream) async {
    try {
      await stream.listen(null).cancel();
    } on Object {
      // 放连接失败不影响「已经决定不读」这个结论。
    }
  }

  void _cancelQuietly(StreamSubscription<List<int>>? subscription) {
    if (subscription == null) {
      return;
    }
    unawaited(subscription.cancel().catchError((Object _) {}));
  }

  // ── 传输 ─────────────────────────────────────────────────────────────────

  /// 所有请求的唯一出口：只读约束与凭据都在这里落地。
  ///
  /// 三件事按顺序发生：
  /// 1. 方法白名单：只允许 `GET`，以及老版本读当前账号用的
  ///    `POST /api/v1/auth/status`（路径按本会话 baseUrl 精确匹配）。别的
  ///    方法/路径在发出去之前就被拒掉，不会「先打出去再解释」。
  /// 2. 凭据只在同源时才加：跨域资源一律裸奔。
  /// 3. 不自动跟随重定向（`followRedirects = false`），改为自己跟一跳：同源
  ///    GET 才继续，跨源直接报错——否则一个 302 就能把 `Authorization` 带去
  ///    别的域名；非 GET 更是连跟都不跟，避免「读状态」被重定向成「写别的」。
  Future<http.StreamedResponse> _openStream(
    String method,
    Uri uri, {
    Map<String, String>? headers,
    String? body,
    bool withCredentials = true,
    int maxRedirects = 3,
  }) async {
    if (!_isReadOnlyRequest(method, uri)) {
      throw MemosReadException(
        MemosReadError(
          MemosReadErrorKind.httpError,
          '只读会话拒绝发出 $method ${uri.path}',
        ),
      );
    }

    var target = uri;
    var hops = 0;

    while (true) {
      final attachCredentials = withCredentials && _isSameOrigin(target);
      final request = http.Request(method, target)..followRedirects = false;
      if (headers != null) {
        request.headers.addAll(headers);
      }
      if (attachCredentials) {
        request.headers.addAll(_authHeaders());
      }
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = body;
      }

      _record(method, target, attachCredentials);
      final response = await _sendRequest(request);

      final location = response.headers['location'];
      final isRedirect =
          response.statusCode >= 300 && response.statusCode < 400;
      if (!isRedirect || location == null || location.isEmpty) {
        return response;
      }

      if (method != 'GET') {
        unawaited(_releaseStream(response.stream));
        throw MemosReadException(
          MemosReadError(
            MemosReadErrorKind.httpError,
            '只读会话不跟随 $method 重定向（HTTP ${response.statusCode}）',
            statusCode: response.statusCode,
          ),
        );
      }

      final next = target.resolve(location);
      if (!_isSameOrigin(next)) {
        unawaited(_releaseStream(response.stream));
        throw MemosReadException(
          MemosReadError(
            MemosReadErrorKind.httpError,
            '服务器把请求重定向到其他来源（${next.host}），为保护访问令牌已停止跟随',
            statusCode: response.statusCode,
          ),
        );
      }
      // 中间响应不读正文也要放掉，否则连接一直挂着。
      await _releaseStream(response.stream);
      hops++;
      if (hops > maxRedirects) {
        throw MemosReadException(
          MemosReadError(
            MemosReadErrorKind.httpError,
            '重定向次数过多（超过 $maxRedirects 次）',
            statusCode: response.statusCode,
          ),
        );
      }
      target = next;
    }
  }

  /// 把流读完再返回整块响应（清单类请求用；附件走 [_readBodyLimited]）。
  Future<http.Response> _send(
    String method,
    Uri uri, {
    Map<String, String>? headers,
    String? body,
    bool withCredentials = true,
    int maxRedirects = 3,
  }) async {
    final streamed = await _openStream(
      method,
      uri,
      headers: headers,
      body: body,
      withCredentials: withCredentials,
      maxRedirects: maxRedirects,
    );
    try {
      return await http.Response.fromStream(streamed).timeout(_timeout);
    } on TimeoutException {
      throw MemosReadException(
        MemosReadError(
          MemosReadErrorKind.timeout,
          '读取响应超时（${uri.path}）',
        ),
      );
    } on HandshakeException catch (error) {
      throw MemosReadException(
        MemosReadError(MemosReadErrorKind.network, 'TLS 握手失败：${error.message}'),
      );
    } on SocketException catch (error) {
      throw MemosReadException(
        MemosReadError(MemosReadErrorKind.network, '无法连接到服务器：${error.message}'),
      );
    } on http.ClientException catch (error) {
      throw MemosReadException(
        MemosReadError(MemosReadErrorKind.network, '网络请求失败：${error.message}'),
      );
    }
  }

  Future<http.StreamedResponse> _sendRequest(http.Request request) async {
    try {
      return await _client.send(request).timeout(_timeout);
    } on TimeoutException {
      throw MemosReadException(
        MemosReadError(
          MemosReadErrorKind.timeout,
          '请求超时（${request.url.path}）',
        ),
      );
    } on HandshakeException catch (error) {
      throw MemosReadException(
        MemosReadError(MemosReadErrorKind.network, 'TLS 握手失败：${error.message}'),
      );
    } on SocketException catch (error) {
      throw MemosReadException(
        MemosReadError(MemosReadErrorKind.network, '无法连接到服务器：${error.message}'),
      );
    } on http.ClientException catch (error) {
      throw MemosReadException(
        MemosReadError(MemosReadErrorKind.network, '网络请求失败：${error.message}'),
      );
    }
  }

  Map<String, String> _authHeaders() => <String, String>{
        'Authorization': 'Bearer $_accessToken',
        // v0.22–v0.25 的服务器只认 Cookie 里的令牌，两个都带着才都通。
        'Cookie': 'memos.access-token=$_accessToken',
      };

  /// 只读约束的最后一层：允许发出的方法与路径。
  ///
  /// `GET` 全部放行（读取），`POST` 只认老版本的状态查询路径，其余方法一律
  /// 拒绝。这条规则放在唯一的发送出口上，所以不存在「某个调用点漏了检查」。
  bool _isReadOnlyRequest(String method, Uri uri) {
    if (method == 'GET') {
      return true;
    }
    if (method != 'POST') {
      return false;
    }
    // 非 GET 一律要求同源：路径对上但域名不是这台服务器，同样是越界。
    return _isSameOrigin(uri) && _readOnlyPostPaths.contains(uri.path);
  }

  bool _isSameOrigin(Uri uri) {
    if (!uri.hasScheme || uri.host.isEmpty) {
      return false;
    }
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      return false;
    }
    return uri.origin == _origin;
  }

  void _record(String method, Uri uri, bool sentCredentials) {
    if (_requestLog.length >= _maxRequestLogEntries) {
      _requestLog.removeAt(0);
    }
    _requestLog.add(
      MemosRequestRecord(
        method: method,
        url: uri.toString(),
        sentCredentials: sentCredentials,
      ),
    );
  }

  /// 统一按 UTF-8 解码。
  ///
  /// `http.Response.body` 在没有 charset 时按 latin1 解，中文笔记会变成乱码
  /// 甚至直接抛异常；服务器给的 JSON 实际都是 UTF-8。
  Object? _decodeJsonBody(http.Response response) {
    final text = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (text.trim().isEmpty) {
      throw const MemosReadException(
        MemosReadError(MemosReadErrorKind.malformedResponse, '服务器返回空响应'),
      );
    }
    try {
      return jsonDecode(text);
    } on FormatException {
      throw const MemosReadException(
        MemosReadError(
          MemosReadErrorKind.malformedResponse,
          '服务器返回的内容不是合法 JSON',
        ),
      );
    }
  }

  static String _normalizeServerUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw const MemosReadException(
        MemosReadError(MemosReadErrorKind.invalidServerUrl, '服务器地址不能为空'),
      );
    }

    final String normalized;
    try {
      normalized = ApiServiceFactory.normalizeApiUrl(trimmed);
    } on Object {
      throw const MemosReadException(
        MemosReadError(MemosReadErrorKind.invalidServerUrl, '服务器地址格式不正确'),
      );
    }

    final uri = Uri.tryParse(normalized);
    final scheme = uri?.scheme.toLowerCase() ?? '';
    if (uri == null ||
        uri.host.isEmpty ||
        !(uri.hasScheme && (scheme == 'http' || scheme == 'https'))) {
      throw MemosReadException(
        MemosReadError(
          MemosReadErrorKind.invalidServerUrl,
          '服务器地址格式不正确：$raw',
        ),
      );
    }
    return normalized;
  }

  static int? _minorVersion(String rawVersion) {
    final cleaned = rawVersion.trim().replaceFirst(RegExp('^[vV]'), '');
    final parts = cleaned.split('.');
    if (parts.length < 2) {
      return int.tryParse(cleaned);
    }
    return int.tryParse(parts[1]);
  }

  /// 把具体版本折成「端点形态」：>=26 / 22–25 / <=21。
  static int _endpointVersionFor(int minor) {
    if (minor >= 26) {
      return 26;
    }
    if (minor >= 22) {
      return 22;
    }
    return 21;
  }

  /// 探测到的版本和实际通的那套端点对得上时用真实版本号，对不上就用端点版本。
  static int _resolvedVersion(int endpointVersion, int? detected) {
    if (detected == null) {
      return endpointVersion;
    }
    return _endpointVersionFor(detected) == endpointVersion
        ? detected
        : endpointVersion;
  }
}
