// ============================================================
// CARD-03 · 把卡片草稿写进库里
//
// 页面只管「勾了哪几张、标题正文改成了什么」，落库这件事全在这里：
//   · 标题和正文都为空的卡片不算有效，直接跳过（不会写出一条空笔记）；
//   · 卡片正文末尾写回 `[[来源笔记 ID]]`，来源笔记因此拿到一条反向引用，
//     而它自己的正文一个字符都不动；
//   · 动手前再确认一次来源笔记还活着——用户可能在预览页停留期间把它删了；
//   · 草稿 ID 由页面在生成时定下，同一次保存的重试沿用同一批 ID，
//     已经写进去的卡片不会再写第二遍，所以连点、重试都不会出副本；
//   · 正文写成功但引用没建成的卡片单独记账，重试时只补这一段工作。
// ============================================================

import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/unified_reference_manager.dart';
import 'package:inkpaper/utils/note_tags_helper.dart';

/// 一张待落库的卡片：ID 由页面给出并保持稳定。
typedef NoteCardPayload = ({String id, String title, String body});

/// 一次保存的实际结果。
///
/// 界面要按它说清「到底发生了什么」：写了几张、跳过了几张、
/// 哪几张的引用还没建好、来源笔记是不是已经没了。
class NoteCardSaveOutcome {
  const NoteCardSaveOutcome({
    this.writtenIds = const <String>[],
    this.keptIds = const <String>[],
    this.invalidIds = const <String>[],
    this.referenceFailedIds = const <String>[],
    this.sourceMissing = false,
    this.error,
  });

  /// 这次真正写进去的卡片。
  final List<String> writtenIds;

  /// 之前已经写过、这次没有重复写的卡片。
  final List<String> keptIds;

  /// 标题和正文都为空、被跳过的卡片。
  final List<String> invalidIds;

  /// 正文在库里、但引用关系没建成的卡片。
  final List<String> referenceFailedIds;

  /// 来源笔记已经不存在（被删或从未落地）。
  final bool sourceMissing;

  /// 写库时抛出的意外错误，原样带给界面。
  final String? error;

  int get writtenCount => writtenIds.length;
  int get keptCount => keptIds.length;
  int get invalidCount => invalidIds.length;
  int get referenceFailedCount => referenceFailedIds.length;

  /// 这次算作「已保存」的张数（新写的 + 早就写过的）。
  int get savedCount => writtenCount + keptCount;

  bool get hasReferenceFailure => referenceFailedIds.isNotEmpty;

  /// 全部做完：没有来源缺失、没有写库异常、引用也都建好了。
  bool get isComplete =>
      !sourceMissing && error == null && !hasReferenceFailure;

  @override
  String toString() =>
      'NoteCardSaveOutcome(written: $writtenCount, kept: $keptCount, '
      'invalid: $invalidCount, refFailed: $referenceFailedCount, '
      'sourceMissing: $sourceMissing, error: $error)';
}

class NoteCardSaveService {
  NoteCardSaveService({
    DatabaseService? databaseService,
    DateTime Function()? clock,
  })  : _databaseService = databaseService ?? DatabaseService(),
        _clock = clock ?? DateTime.now;

  final DatabaseService _databaseService;
  final DateTime Function() _clock;

  /// 卡片正文里写回来源笔记的链接，格式与编辑器插入的一致（`[[id]]`）。
  static String backLinkFor(String sourceNoteId) => '[[$sourceNoteId]]';

  /// 一张卡片的正文：标题当首行（首页按首行取标题），空行分隔，末尾回链。
  static String buildContent({
    required String title,
    required String body,
    required String sourceNoteId,
  }) {
    final head = title.trim();
    final text = body.trim();
    final buffer = StringBuffer();
    if (head.isNotEmpty) {
      buffer.write(head);
    }
    if (head.isNotEmpty && text.isNotEmpty) {
      buffer.write('\n\n');
    }
    if (text.isNotEmpty) {
      buffer.write(text);
    }
    if (buffer.isNotEmpty) {
      buffer.write('\n\n');
    }
    buffer.write(backLinkFor(sourceNoteId));
    return buffer.toString();
  }

  /// 有效卡片：至少标题或正文里有一个字。
  static bool isValid({required String title, required String body}) =>
      title.trim().isNotEmpty || body.trim().isNotEmpty;

  /// 落库。可以安全地重复调用：同一批 ID 再来一次只会补没做完的部分。
  Future<NoteCardSaveOutcome> save({
    required String sourceNoteId,
    required List<NoteCardPayload> cards,
  }) async {
    // 1. 来源还在不在。删掉了就一个字都不写，让界面说清楚。
    final source = await _databaseService.getNoteById(sourceNoteId);
    if (source == null) {
      return const NoteCardSaveOutcome(sourceMissing: true);
    }

    // 2. 分拣有效 / 无效。
    final valid = <NoteCardPayload>[];
    final invalidIds = <String>[];
    for (final card in cards) {
      if (isValid(title: card.title, body: card.body)) {
        valid.add(card);
      } else {
        invalidIds.add(card.id);
      }
    }
    if (valid.isEmpty) {
      return NoteCardSaveOutcome(invalidIds: invalidIds);
    }

    // 3. 已经在库里的跳过正文写入（同一次保存的重试走这里）。
    final existing = await _databaseService.getNotesByIds(
      valid.map((card) => card.id),
    );
    final contentById = <String, String>{
      for (final note in existing) note.id: note.content,
    };
    final keptIds = <String>[];

    final now = _clock();
    final fresh = <Note>[];
    for (final card in valid) {
      if (contentById.containsKey(card.id)) {
        keptIds.add(card.id);
        continue;
      }
      final content = buildContent(
        title: card.title,
        body: card.body,
        sourceNoteId: sourceNoteId,
      );
      contentById[card.id] = content;
      fresh.add(
        Note(
          id: card.id,
          content: content,
          createdAt: now,
          updatedAt: now,
          tags: extractTags(content),
        ),
      );
    }

    if (fresh.isNotEmpty) {
      try {
        await _databaseService.saveNotes(fresh);
      } on Object catch (e) {
        // 整批要么都进去了要么都没进去（saveNotes 自己是一个事务），
        // 已经存在的那些仍在 keptIds 里，界面据此说清实际结果。
        return NoteCardSaveOutcome(
          keptIds: keptIds,
          invalidIds: invalidIds,
          error: e.toString(),
        );
      }
    }

    // 4. 逐张把正文里的 `[[来源 ID]]` 变成双向引用。
    final referenceFailedIds = <String>[];
    for (final card in valid) {
      final content = contentById[card.id];
      if (content == null || !content.contains('[[')) {
        continue;
      }
      var ok = false;
      try {
        ok = await UnifiedReferenceManager().updateReferencesFromContent(
          card.id,
          content,
        );
      } on Object {
        ok = false;
      }
      if (!ok) {
        referenceFailedIds.add(card.id);
      }
    }

    return NoteCardSaveOutcome(
      writtenIds: fresh.map((note) => note.id).toList(),
      keptIds: keptIds,
      invalidIds: invalidIds,
      referenceFailedIds: referenceFailedIds,
    );
  }
}
