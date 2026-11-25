/// 提醒通知点击载荷的解析与去重。
///
/// 原生侧（`MainActivity` / `AlarmReceiver`）把一次点击打包成
///
/// ```json
/// {"noteId": 42, "noteIdString": "uuid-42", "tapToken": "42-1795588542949"}
/// ```
///
/// 其中 `noteId` 是闹钟用的数字 ID（`PendingIntent` requestCode、通知 ID），
/// `noteIdString` 是笔记的真实字符串 ID，`tapToken` 标识「这一次点击」。
///
/// 老版本排下的闹钟没有 `noteIdString` / `tapToken`，原生侧仍按老格式投递裸
/// `Int`；这里保留对裸 `Int`（以及 iOS 风格的裸 `String`）的兼容。
library;

/// 一次通知点击的可解析结果。
class ReminderTap {
  const ReminderTap({
    this.noteId,
    this.noteIdString,
    this.tapToken,
  });

  /// 闹钟用的数字 ID；老格式里它是唯一的线索。
  final int? noteId;

  /// 笔记的真实字符串 ID；新格式一定带，老格式没有。
  final String? noteIdString;

  /// 单次点击的令牌；老格式没有。
  final String? tapToken;

  /// 是否来自新格式载荷（带字符串 ID 或令牌）。
  bool get isStructured => noteIdString != null || tapToken != null;
}

/// 把原生侧投递的原始参数解析成 [ReminderTap]。
///
/// 认不出的输入返回 `null`，调用方据此安全回退（不导航）。
ReminderTap? parseReminderTap(Object? raw) {
  if (raw is Map) {
    final rawNoteId = raw['noteId'];
    final noteId = rawNoteId is int
        ? rawNoteId
        : (rawNoteId is num ? rawNoteId.toInt() : null);
    final noteIdString = _nonEmpty(raw['noteIdString']);
    final tapToken = _nonEmpty(raw['tapToken']);
    if (noteId == null && noteIdString == null) {
      return null;
    }
    return ReminderTap(
      noteId: noteId,
      noteIdString: noteIdString,
      tapToken: tapToken,
    );
  }
  if (raw is int) {
    return ReminderTap(noteId: raw);
  }
  if (raw is String) {
    final noteIdString = _nonEmpty(raw);
    return noteIdString == null
        ? null
        : ReminderTap(noteIdString: noteIdString);
  }
  return null;
}

String? _nonEmpty(Object? value) {
  if (value is! String) {
    return null;
  }
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// 通知点击的统一处理入口。
///
/// 两件事：把载荷解析成可导航的笔记字符串 ID，并按点击令牌去重。
/// 冷启动缓存补投与热启动直推可能把同一次点击送到这里两次，
/// 令牌相同就只导航一次；同一笔记的两次真实点击令牌不同，各导航一次。
class ReminderTapCoordinator {
  ReminderTapCoordinator({
    required this.navigate,
    this.onReminderConsumed,
    this.legacyNoteIdLookup,
  });

  /// 真正执行跳转；参数是笔记的字符串 ID。
  final void Function(String noteIdString) navigate;

  /// 跳转成功后取消该笔记的提醒（通知已被查看）。
  final Future<void> Function(String noteIdString)? onReminderConsumed;

  /// 老格式只有数字 ID 时，用它反查字符串 ID。
  final String? Function(int noteId)? legacyNoteIdLookup;

  /// 已经处理过的点击令牌，用于兜底去重。
  final Set<String> _handledTapTokens = <String>{};

  /// 已处理的令牌数量，供测试断言。
  int get handledTapTokenCount => _handledTapTokens.length;

  /// 解析载荷并决定这次是否真的需要导航。
  ///
  /// 返回需要导航的笔记字符串 ID；重复点击、无法解析、老格式又查不到映射时
  /// 返回 `null`（安全回退，不导航）。
  String? resolve(Object? raw) {
    final tap = parseReminderTap(raw);
    if (tap == null) {
      return null;
    }

    final token = tap.tapToken;
    if (token != null && !_handledTapTokens.add(token)) {
      return null;
    }

    final noteIdString = tap.noteIdString;
    if (noteIdString != null) {
      return noteIdString;
    }

    final noteId = tap.noteId;
    if (noteId == null) {
      return null;
    }
    return legacyNoteIdLookup?.call(noteId);
  }

  /// 处理一次点击：解析、去重、跳转、取消提醒。
  ///
  /// 返回是否发生了跳转。
  Future<bool> handle(Object? raw) async {
    final noteIdString = resolve(raw);
    if (noteIdString == null) {
      return false;
    }
    navigate(noteIdString);
    final consumed = onReminderConsumed;
    if (consumed != null) {
      try {
        await consumed(noteIdString);
      } on Object catch (_) {
        // 笔记可能已被删除；导航已经成功，取消提醒失败不影响本次点击。
      }
    }
    return true;
  }
}
