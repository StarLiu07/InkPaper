import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:inkpaper/services/memos_read_session.dart';

/// 一次 Memos 导入的「来源身份」。
///
/// 身份由三样东西构成：**规范化服务器地址** + **已验证账号标识** + **远端笔记
/// ID**。前两个决定来源（同一个 uid 出现在两台服务器上就是两条笔记），第三个
/// 决定来源里的哪一条。
///
/// 本地 ID 是**从身份算出来的**，不生成随机 uuid：
/// * `notes.id` 本来就是 TEXT PRIMARY KEY，SQLite 只要求唯一，不需要自增；
/// * 重复导入同一条笔记必然算出同一个 ID，落库直接命中同一行，天然去重；
/// * 换令牌、换网络、换设备都能算出同一个 ID，因为令牌不参与身份。
///
/// 反过来，不能只拿远端 uid 当 ID：两台服务器上的 `abc` 是两条不同的笔记，
/// 会被并成一条。所以 ID 里带一段来源指纹。
class MemosImportSource {
  /// 校验并构造来源身份。
  ///
  /// [baseUrl] 用 [MemosReadSession.baseUrl]（已经补过协议、去掉尾斜杠），
  /// [accountId] 用 [MemosReadSession.accountId]（会话验证过才拿得到）。
  /// 账号标识为空说明调用方没验证过身份，这种「匿名导入」一律拒绝——
  /// 否则所有匿名来源会共用一段指纹，跨来源的笔记就分不开了。
  factory MemosImportSource({
    required String baseUrl,
    required String accountId,
  }) {
    final normalized = _normalizeBaseUrl(baseUrl);
    final account = accountId.trim();
    if (account.isEmpty) {
      throw ArgumentError.value(
        accountId,
        'accountId',
        '来源账号标识不能为空：必须先通过只读会话验证账号',
      );
    }
    return MemosImportSource._resolved(normalized, account);
  }

  /// 与 [MemosReadSession.connect] 配套的构造入口。
  factory MemosImportSource.fromSession(MemosReadSession session) =>
      MemosImportSource(
        baseUrl: session.baseUrl,
        accountId: session.accountId,
      );

  MemosImportSource._resolved(this.baseUrl, this.accountId);

  /// 导入笔记的本地 ID 前缀。
  ///
  /// 刻意用 `local_` 开头（`Note.localIdPrefix` 的约定）：这类笔记完全是本地
  /// 数据，软删除时不该被当成「要往服务端补交删除」的远端笔记。
  static const String localIdPrefix = 'local_memos_';

  /// 规范化后的服务器地址（无尾斜杠）。
  final String baseUrl;

  /// 已验证的账号标识（服务端 id；缺 id 时是 username）。
  final String accountId;

  /// 来源指纹：`<规范化地址>|<账号标识>`。
  ///
  /// 只用于计算本地 ID 与判等，不写进笔记正文。
  String get key => '$baseUrl|$accountId';

  /// 来源指纹的短哈希：10 个十六进制字符。
  ///
  /// 32 位足够把「同 uid 不同来源」分开（用户手上不会有 2^40 台服务器），
  /// 又短到本地 ID 还能看清远端 uid。
  late final String fingerprint =
      sha1.convert(utf8.encode(key)).toString().substring(0, 10);

  /// 远端笔记 ID → 稳定的本地 ID。
  ///
  /// 同来源同 uid 结果永远一样；不同来源（地址或账号不同）必然不同，同一来源
  /// 里两个不同的 uid 也必然不同（见 [_encodeSegment]）。
  /// [remoteId] 是 `MemosRemoteNote.id`（已去掉 `memos/` 前缀的纯 uid）。
  String localIdFor(String remoteId) {
    final uid = remoteId.trim();
    if (uid.isEmpty) {
      throw ArgumentError.value(remoteId, 'remoteId', '远端笔记 ID 不能为空');
    }
    return '$localIdPrefix${fingerprint}_${_encodeSegment(uid)}';
  }

  /// 这个本地 ID 是不是本来源（或任何 Memos 导入来源）生成的。
  static bool isImportedId(String noteId) => noteId.startsWith(localIdPrefix);

  @override
  bool operator ==(Object other) =>
      other is MemosImportSource && other.key == key;

  @override
  int get hashCode => key.hashCode;

  @override
  String toString() => 'MemosImportSource($baseUrl, account: $accountId)';

  /// 地址归一：补协议在会话里做过了，这里只处理尾斜杠与大小写域名。
  static String _normalizeBaseUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(raw, 'baseUrl', '服务器地址不能为空');
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) {
      throw ArgumentError.value(raw, 'baseUrl', '服务器地址格式不正确');
    }
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      throw ArgumentError.value(raw, 'baseUrl', '服务器地址必须是 http(s)');
    }
    final withoutTrailingSlash = uri.path.endsWith('/')
        ? uri.path.substring(0, uri.path.length - 1)
        : uri.path;
    return Uri(
      scheme: scheme,
      userInfo: uri.userInfo.isEmpty ? null : uri.userInfo,
      host: uri.host.toLowerCase(),
      port: uri.hasPort ? uri.port : null,
      path: withoutTrailingSlash,
    ).toString();
  }

  /// 把 uid 编码成 ID 里可读、且**可逆**的一段。
  ///
  /// 只保留 `A-Za-z0-9._-`，其余按 UTF-8 字节写成 `%XX`（`%` 自己也会被转成
  /// `%25`），所以这是一个单射：不同的 uid 一定编出不同的段。
  ///
  /// 早先的写法是「不安全就替换成 `_`，再补 6 位哈希」，那不是单射——`a/b` 会
  /// 编成 `a_b-<哈希>`，而恰好名为 `a_b-<哈希>` 的合法 uid 原样通过，两条笔记
  /// 会算出同一个本地 ID，后导入的那条被当成「已存在」悄悄丢掉。
  ///
  /// 顺带一提：uid 里的 `memos/` 前缀在 `MemosRemoteNote.normalizeId` 就已经
  /// 剥掉了，这里的斜杠只可能来自别处（自定义 uid、手工构造的条目）。
  static String _encodeSegment(String uid) {
    final encoded = StringBuffer();
    for (final byte in utf8.encode(uid)) {
      if (_isSafeByte(byte)) {
        encoded.writeCharCode(byte);
      } else {
        encoded
            .write('%${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}');
      }
    }
    return encoded.toString();
  }

  /// `0-9` / `A-Z` / `a-z` / `.` / `-` / `_`：URL 与常见文件名都认的字符。
  static bool _isSafeByte(int byte) =>
      (byte >= 0x30 && byte <= 0x39) ||
      (byte >= 0x41 && byte <= 0x5A) ||
      (byte >= 0x61 && byte <= 0x7A) ||
      byte == 0x2E ||
      byte == 0x2D ||
      byte == 0x5F;
}
