import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/services/memos_resource_service.dart';

/// 一条远端 Memos 笔记的只读快照。
///
/// 只给「从 Memos 导入」用：不含任何本地库字段（本地 id、引用映射、同步状态
/// 都由导入任务自己决定），也不带写回服务器的能力。跨版本字段差异
/// （v0.21 的 `id` / `createdTs` / `resourceList`，v0.22+ 的 `name` /
/// `createTime` / `attachments`，v0.27+ 的 `state`）已经在 [Note.fromJson]
/// 里归一化过一遍，这里直接复用那套解析，避免导入链路再维护第二套字段名映射。
class MemosRemoteNote {
  const MemosRemoteNote({
    required this.id,
    required this.resourceName,
    required this.content,
    required this.createdAt,
    required this.updatedAt,
    required this.attachments,
    this.visibility = 'PRIVATE',
    this.pinned = false,
    this.creator = '',
    this.tags = const <String>[],
    this.rowStatus = 'NORMAL',
    this.relations = const <Map<String, dynamic>>[],
    this.raw = const <String, dynamic>{},
  });

  factory MemosRemoteNote.fromJson(Map<String, dynamic> json) {
    final note = Note.fromJson(json);
    final rawName = json['name']?.toString() ?? '';
    final id = usableId(json);
    final resolvedId = id.isNotEmpty ? id : note.id;
    return MemosRemoteNote(
      id: resolvedId,
      // 老版本没有 `name` 字段，按 memos/<id> 归一，导入侧拿它当稳定键用。
      resourceName: rawName.isNotEmpty ? rawName : 'memos/$resolvedId',
      content: note.content,
      createdAt: note.createdAt,
      updatedAt: note.updatedAt,
      visibility: note.visibility,
      pinned: note.isPinned,
      creator: note.creator,
      tags: List<String>.unmodifiable(note.tags),
      rowStatus: note.rowStatus,
      attachments: MemosRemoteAttachment.fromList(note.resourceList),
      relations: List<Map<String, dynamic>>.unmodifiable(note.relations),
      // 原始 JSON 留一份：导入后续可能要取这里没展开的字段（如 location、
      // property），重新拼一遍等于把协议再写一次。
      raw: Map<String, dynamic>.unmodifiable(json),
    );
  }

  /// 与 `fromJson` 同样的解析，但**拿不到可用的服务端 id 时返回 null**。
  ///
  /// 导入侧必须能区分「这条读不出来」和「这条读出来是空的」：没有服务端 id
  /// 的条目没法做去重、引用映射、附件归属，收下只会变成一条永远对不上的孤儿。
  /// 所以判定放在这里，会话只负责数「坏了几条」。
  static MemosRemoteNote? tryFromJson(Map<String, dynamic> json) {
    if (usableId(json).isEmpty) {
      return null;
    }
    return MemosRemoteNote.fromJson(json);
  }

  /// 优先取 `id`，它不可用再退回 `name`（极少数实现会把 `id` 填成空串）。
  static String usableId(Map<String, dynamic> json) {
    final fromId = normalizeId(json['id']);
    return fromId.isNotEmpty ? fromId : normalizeId(json['name']);
  }

  /// 把 `id` / `name` 归一成纯 uid；拿不到可用值时返回空串。
  ///
  /// v0.21 用数字 `id`，v0.22+ 用 `name: memos/<uid>`。`memos` 这种只有前缀、
  /// 没有主题的名字同样算不可用——按它去重会把所有坏条目并成一条。
  static String normalizeId(Object? raw) {
    final String text;
    if (raw is String) {
      text = raw.trim();
    } else if (raw is num) {
      text = raw.toString();
    } else {
      return '';
    }
    if (text.isEmpty) {
      return '';
    }
    final withoutPrefix =
        text.contains('/') ? text.split('/').last.trim() : text;
    if (withoutPrefix.isEmpty || withoutPrefix == 'memos') {
      return '';
    }
    return withoutPrefix;
  }

  /// 去掉资源名前缀的服务端 id（`memos/abc` → `abc`）。
  final String id;

  /// 服务端资源名，形如 `memos/abc`；老版本按 `memos/<id>` 归一。
  final String resourceName;

  final String content;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String visibility;
  final bool pinned;
  final String creator;
  final List<String> tags;

  /// `NORMAL` / `ARCHIVED`（v0.27 起字段名从 `rowStatus` 改成 `state`）。
  final String rowStatus;

  final List<MemosRemoteAttachment> attachments;
  final List<Map<String, dynamic>> relations;
  final Map<String, dynamic> raw;

  /// 归档笔记在服务端仍然可读，导入时一般跳过，但要看得到。
  bool get isArchived => rowStatus == 'ARCHIVED';

  bool get isPublic => visibility == 'PUBLIC';

  bool get hasAttachments => attachments.isNotEmpty;

  @override
  String toString() =>
      'MemosRemoteNote($resourceName, ${content.length} chars)';
}

/// 远端笔记上挂的一个资源（图片 / 视频 / 附件）。
///
/// [path] 是**服务器侧原样路径**：可能是 `/file/attachments/…`、`/o/r/<uid>`，
/// 也可能是资源本身带的外链。真正下载走
/// `MemosReadSession.readAttachment`，由会话负责同源判断。
class MemosRemoteAttachment {
  const MemosRemoteAttachment({
    required this.path,
    this.filename,
    this.mimeType,
    this.size,
    this.externalLink,
  });

  factory MemosRemoteAttachment.fromMap(Map<String, dynamic> map) {
    String path;
    try {
      path = MemosResourceService.buildResourcePath(map);
    } on Object {
      // name / uid / id 全缺的条目在建 URL 这一步就会失败。单条坏资源不该
      // 让整份笔记清单读不出来，这里留空由调用方按「不可解析」处理。
      path = '';
    }

    final filename = map['filename']?.toString();
    final mimeType = map['type']?.toString();
    final externalLink = map['externalLink']?.toString();
    return MemosRemoteAttachment(
      path: path,
      filename: (filename == null || filename.isEmpty) ? null : filename,
      mimeType: (mimeType == null || mimeType.isEmpty) ? null : mimeType,
      size: _parseSize(map['size']),
      externalLink:
          (externalLink == null || externalLink.isEmpty) ? null : externalLink,
    );
  }

  static List<MemosRemoteAttachment> fromList(
    List<Map<String, dynamic>> rawList,
  ) =>
      List<MemosRemoteAttachment>.unmodifiable(
        rawList.map(MemosRemoteAttachment.fromMap),
      );

  final String path;
  final String? filename;
  final String? mimeType;
  final int? size;
  final String? externalLink;

  bool get isResolvable => path.isNotEmpty;

  bool get isExternalLink =>
      path.startsWith('http://') || path.startsWith('https://');

  /// 资源大小在 protobuf JSON 里是 int64，通常序列化成字符串。
  static int? _parseSize(Object? value) {
    if (value == null) {
      return null;
    }
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    return int.tryParse(value.toString());
  }

  @override
  String toString() => 'MemosRemoteAttachment($path)';
}
