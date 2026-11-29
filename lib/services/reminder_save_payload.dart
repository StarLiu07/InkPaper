/// 一次「提醒已经触发」的原生载荷。
///
/// 闹钟响的时候 `AlarmReceiver` 既发通知，也发一条「把这次触发记进提醒记录」
/// 的 Intent。以前这条载荷只带数字 ID，Dart 侧靠内存映射反查字符串笔记 ID，
/// 而映射在进程重启后是空的——提醒记录于是整条丢掉。
///
/// 现在载荷自己带上字符串笔记 ID（老版本排下的闹钟没有），并带一个标识
/// 「这一次触发」的 [saveToken]：同一次触发被重投时令牌不变，靠它和数据库
/// 主键做幂等；同一笔记的两次独立触发令牌不同，各自留一条记录。
class ReminderSave {
  const ReminderSave({
    required this.title,
    required this.body,
    required this.triggerTime,
    required this.saveToken,
    this.noteId,
    this.noteIdString,
  });

  /// 提醒时的笔记标题（原生侧从笔记正文截的摘要）。
  final String title;

  /// 提醒时的笔记正文预览。
  final String body;

  /// 闹钟实际响的时刻。
  final DateTime triggerTime;

  /// 标识「这一次触发」的稳定令牌，同一次触发重投时不变。
  final String saveToken;

  /// 数字笔记 ID，老版本闹钟只有这一项。
  final int? noteId;

  /// 字符串笔记 ID，新版本闹钟随调度一路带过来。
  final String? noteIdString;
}

/// 把原生载荷解析成 [ReminderSave]；认不出来返回 null，调用方安全跳过。
///
/// 令牌优先取载荷里的 `saveToken`；老版本没有它，就用「数字 ID + 触发时刻」
/// 现算一个——同一份 Intent 被重复处理时算出来的值一致，仍然是稳定的。
ReminderSave? parseReminderSave(Object? raw) {
  if (raw is! Map) {
    return null;
  }

  final rawNoteId = raw['noteId'];
  final noteId = rawNoteId is int
      ? rawNoteId
      : (rawNoteId is num ? rawNoteId.toInt() : null);

  final rawTriggerTime = raw['triggerTime'];
  final triggerTimeMillis = rawTriggerTime is int
      ? rawTriggerTime
      : (rawTriggerTime is num ? rawTriggerTime.toInt() : null);
  if (triggerTimeMillis == null || triggerTimeMillis <= 0) {
    return null;
  }

  final rawToken = raw['saveToken'];
  final explicitToken =
      rawToken is String && rawToken.isNotEmpty ? rawToken : null;
  final saveToken =
      explicitToken ?? (noteId == null ? null : '$noteId-$triggerTimeMillis');
  if (saveToken == null) {
    return null;
  }

  final rawNoteIdString = raw['noteIdString'];
  final noteIdString = rawNoteIdString is String && rawNoteIdString.isNotEmpty
      ? rawNoteIdString
      : null;

  final rawTitle = raw['title'];
  final rawBody = raw['body'];

  return ReminderSave(
    title: rawTitle is String ? rawTitle : '',
    body: rawBody is String ? rawBody : '',
    triggerTime: DateTime.fromMillisecondsSinceEpoch(triggerTimeMillis),
    saveToken: saveToken,
    noteId: noteId,
    noteIdString: noteIdString,
  );
}
