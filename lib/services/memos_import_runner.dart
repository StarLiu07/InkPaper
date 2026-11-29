import 'package:inkpaper/services/memos_local_importer.dart';
import 'package:inkpaper/services/memos_read_session.dart';

/// 一次导入最多读多少。用户能自己选，所以「读一部分就写库」不能悄悄发生：
/// 只有读满 [maxPages] 页且还有下一页时才算清单不完整，导入器会拒绝写库。
enum MemosImportScopePreset {
  /// 只读第 1 页，够看清「先导 100 条试试」。
  recent(pageSize: 100, maxPages: 1),

  /// 常见规模（约 500 条笔记）。
  extended(pageSize: 100, maxPages: 5),

  /// 默认上限：200 页、约 2 万条，覆盖绝大多数自建实例。
  everything(pageSize: 100, maxPages: 200);

  const MemosImportScopePreset({
    required this.pageSize,
    required this.maxPages,
  });

  final int pageSize;
  final int maxPages;

  /// 这次最多读到的条数（给界面显示用）。
  int get maxNotes => pageSize * maxPages;
}

/// 一次导入的结局。前三种都是「一条都没写」，区别只在上层怎么提示、能不能重试。
enum MemosImportOutcome {
  /// 清单完整读取且已写库。清单为空、或全部都导入过时也是这个结局
  /// （`stats.inserted == 0`）。
  completed,

  /// 清单只读到一部分（重复分页令牌、页数上限、中途失败）。
  incompleteList,

  /// 清单读取本身失败（401、超时、响应畸形）。
  failedList,

  /// 写库失败，事务已回滚。
  writeFailed,

  /// 连不上服务器 / 令牌无效 / 不是 Memos 服务。
  connectionFailed,
}

/// 一次导入的人可读结果。**不拼中文句子**：只给结构化计数与结局，
/// 文案由界面按当前语言渲染，测试也能直接断言数字。
class MemosImportSummary {
  const MemosImportSummary({
    required this.outcome,
    required this.stats,
    required this.scope,
    required this.serverLabel,
    required this.accountLabel,
    this.errorDetail,
  });

  final MemosImportOutcome outcome;
  final MemosImportStats stats;
  final MemosImportScopePreset scope;

  /// 规范化后的服务器地址（会话自己算的，不是用户原样输入）。
  final String serverLabel;

  /// 已验证的账号标识；连接失败时为空串。
  final String accountLabel;

  /// 失败原因（已是人可读文本）。成功时为 null。
  final String? errorDetail;

  bool get isSuccess => outcome == MemosImportOutcome.completed;

  /// 成功但没有新写入：全部导入过、或源端就是空的。
  bool get isNoop =>
      isSuccess && !stats.hasChanges && failedAttachmentNotes == 0;

  /// 跳过/失败的总条数，用来决定结果区要不要显示「其余去哪了」。
  int get skippedTotal =>
      stats.skippedExisting + stats.skippedDuplicate + stats.skippedDeleted;

  /// 附件不齐而整条跳过的条数。
  int get failedAttachmentNotes => stats.failedAttachmentNotes;

  /// 只有成功写库才算真成功；附件失败的条目仍然可以重试（下次只会补这些）。
  bool get needsRetry =>
      outcome != MemosImportOutcome.completed ||
      stats.failedAttachmentNotes > 0;
}

/// 「从 Memos 导入」的编排：开一个只读会话 → 读清单并写库 → 收摊。
///
/// 两条硬约束：
/// * **凭据只活在会话里**。令牌只作为参数传进 [MemosReadSession.connect]，
///   本类不缓存、不落盘、不进日志；用完 `close()` 让 client 释放。
/// * **可独立测试**。连接与导入器都能注入，测试不依赖真实服务器与网络。
class MemosImportRunner {
  MemosImportRunner({
    Future<MemosReadSession> Function({
      required String serverUrl,
      required String accessToken,
    })? connect,
    MemosLocalImporter Function(MemosReadSession session)? importerFor,
  })  : _connect = connect ?? _defaultConnect,
        _importerFor = importerFor ?? _defaultImporterFor;

  final Future<MemosReadSession> Function({
    required String serverUrl,
    required String accessToken,
  }) _connect;

  final MemosLocalImporter Function(MemosReadSession session) _importerFor;

  static Future<MemosReadSession> _defaultConnect({
    required String serverUrl,
    required String accessToken,
  }) =>
      MemosReadSession.connect(serverUrl: serverUrl, accessToken: accessToken);

  static MemosLocalImporter _defaultImporterFor(MemosReadSession session) =>
      MemosLocalImporter();

  /// 跑一次导入。**任何失败都转成 [MemosImportSummary]**，不向上抛：
  /// 界面只需要看结局决定提示与「重试」，不需要区分异常类型。
  Future<MemosImportSummary> run({
    required String serverUrl,
    required String accessToken,
    required MemosImportScopePreset scope,
  }) async {
    final trimmedServer = serverUrl.trim();
    final trimmedToken = accessToken.trim();

    MemosReadSession? session;
    try {
      session = await _connect(
        serverUrl: trimmedServer,
        accessToken: trimmedToken,
      );
      final result = await _importerFor(session).importFromSession(
        session,
        pageSize: scope.pageSize,
        maxPages: scope.maxPages,
      );
      return _summarize(
        result,
        scope: scope,
        serverLabel: session.baseUrl,
        accountLabel: session.accountId,
      );
    } on MemosReadException catch (e) {
      return MemosImportSummary(
        outcome: MemosImportOutcome.connectionFailed,
        stats: const MemosImportStats(),
        scope: scope,
        serverLabel: trimmedServer,
        accountLabel: '',
        errorDetail: e.error.message,
      );
    } on Object catch (e) {
      return MemosImportSummary(
        outcome: MemosImportOutcome.connectionFailed,
        stats: const MemosImportStats(),
        scope: scope,
        serverLabel: trimmedServer,
        accountLabel: '',
        errorDetail: '$e',
      );
    } finally {
      // 令牌随会话一起丢弃：这里之后没有任何对象还握着它。
      session?.close();
    }
  }

  MemosImportSummary _summarize(
    MemosImportResult result, {
    required MemosImportScopePreset scope,
    required String serverLabel,
    required String accountLabel,
  }) {
    switch (result) {
      case MemosImportCompleted(:final stats):
        return MemosImportSummary(
          outcome: MemosImportOutcome.completed,
          stats: stats,
          scope: scope,
          serverLabel: serverLabel,
          accountLabel: accountLabel,
        );
      case MemosImportRejected(:final reason, :final detail):
        return MemosImportSummary(
          outcome: reason == MemosImportRejectReason.incompleteList
              ? MemosImportOutcome.incompleteList
              : MemosImportOutcome.failedList,
          stats: const MemosImportStats(),
          scope: scope,
          serverLabel: serverLabel,
          accountLabel: accountLabel,
          errorDetail: detail,
        );
      case MemosImportWriteFailed(:final error):
        return MemosImportSummary(
          outcome: MemosImportOutcome.writeFailed,
          stats: const MemosImportStats(),
          scope: scope,
          serverLabel: serverLabel,
          accountLabel: accountLabel,
          errorDetail: '$error',
        );
    }
  }
}
