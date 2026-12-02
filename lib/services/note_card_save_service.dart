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
//   · 正文写成功但引用没建成的卡片单独记账，重试时只补这一段工作；
//   · 「补建回链」按上次失败的那几张卡片补，与当前勾选无关，也不会写出新卡片。
// ============================================================

import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/unified_reference_manager.dart';
import 'package:inkpaper/utils/note_reference.dart';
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
  static const splitTag = '拆分笔记';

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
    if (!extractTags(buffer.toString()).contains(splitTag)) {
      buffer.write('#$splitTag\n\n');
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
      final ok = await _syncReferences(card.id, sourceNoteId, content);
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

  /// 只补引用，不写任何卡片。
  ///
  /// 「补建回链」走这里：范围由调用方给定（上次失败的那几张），
  /// 与界面当前勾选无关；库里没有的卡片跳过，绝不新建。
  /// 返回里 [NoteCardSaveOutcome.keptIds] 是这次补好的卡片，
  /// [NoteCardSaveOutcome.referenceFailedIds] 是还没补上的。
  Future<NoteCardSaveOutcome> repairReferences({
    required String sourceNoteId,
    required List<String> cardIds,
  }) async {
    if (cardIds.isEmpty) {
      return const NoteCardSaveOutcome();
    }
    final source = await _databaseService.getNoteById(sourceNoteId);
    if (source == null) {
      return const NoteCardSaveOutcome(sourceMissing: true);
    }

    final notes = await _databaseService.getNotesByIds(cardIds);
    final contentById = <String, String>{
      for (final note in notes) note.id: note.content,
    };

    final repairedIds = <String>[];
    final failedIds = <String>[];
    for (final id in cardIds) {
      final content = contentById[id];
      if (content == null) {
        // 卡片不在了（被删或从未落地）：没有可补的东西，也不新建。
        continue;
      }
      final ok = await _syncReferences(id, sourceNoteId, content);
      if (ok) {
        repairedIds.add(id);
      } else {
        failedIds.add(id);
      }
    }

    return NoteCardSaveOutcome(
      keptIds: repairedIds,
      referenceFailedIds: failedIds,
    );
  }

  // ----------------------------------------------------------
  // 引用：两侧都要确认
  // ----------------------------------------------------------

  /// 把正文里的 `[[id]]` 变成双向引用，并且**两侧都确认落库**。
  ///
  /// [UnifiedReferenceManager.updateReferencesFromContent] 只拿源侧已有的
  /// REFERENCE 算差集：目标侧那条 REFERENCED_BY 写失败时，源侧已经落库，
  /// 它下一次会认为「没什么要加的」直接返回成功——半成功就被当成做完了。
  /// 所以这里不看它的返回值，而是跟一步核对：按源侧的正向引用逐条查目标侧，
  /// 缺哪条补哪条，最后以「两侧是否都在库里」为准。
  Future<bool> _syncReferences(
    String cardId,
    String sourceNoteId,
    String content,
  ) async {
    if (!NoteReference.containsTarget(content, sourceNoteId)) {
      return false;
    }
    try {
      await UnifiedReferenceManager().updateReferencesFromContent(
        cardId,
        content,
      );
      return await _ensureBothSides(cardId, sourceNoteId);
    } on Object {
      // 正文可能已经保存，保留失败 ID 供补建。
      return false;
    }
  }

  /// 补齐缺失的那一侧。两轮足够：一轮发现缺口并补，一轮复核。
  Future<bool> _ensureBothSides(String cardId, String sourceNoteId) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final card = await _databaseService.getNoteById(cardId);
      if (card == null) {
        return false;
      }
      final targets = _outgoingTargets(card, cardId);
      final missing = await _missingBackLinks(cardId, targets);
      if (!targets.contains(sourceNoteId)) {
        missing.add(sourceNoteId);
      }
      if (missing.isEmpty) {
        return true;
      }
      // createReference 按两侧各自的现状决定写哪边，只会补缺的那一侧。
      for (final targetId in missing) {
        try {
          await UnifiedReferenceManager().createReference(cardId, targetId);
        } on Object {
          // 补不上就交给下一轮复核判定。
        }
      }
    }

    final card = await _databaseService.getNoteById(cardId);
    if (card == null) {
      return false;
    }
    final targets = _outgoingTargets(card, cardId);
    if (!targets.contains(sourceNoteId)) {
      return false;
    }
    return (await _missingBackLinks(cardId, targets)).isEmpty;
  }

  /// 卡片这侧已有的正向引用指向谁。
  Set<String> _outgoingTargets(Note card, String cardId) => card.relations
      .where(
        (rel) =>
            rel['type'] == 'REFERENCE' && rel['memoId']?.toString() == cardId,
      )
      .map((rel) => rel['relatedMemoId']?.toString() ?? '')
      .where((id) => id.isNotEmpty)
      .toSet();

  /// [targets] 里还没有写回 `REFERENCED_BY` 的那些笔记。
  Future<Set<String>> _missingBackLinks(
    String cardId,
    Set<String> targets,
  ) async {
    final notes = await _databaseService.getNotesByIds(targets);
    final backLinked = <String>{
      for (final note in notes)
        if (note.relations.any(
          (rel) =>
              rel['type'] == 'REFERENCED_BY' &&
              rel['memoId']?.toString() == cardId &&
              rel['relatedMemoId']?.toString() == note.id,
        ))
          note.id,
    };
    return targets.difference(backLinked);
  }
}
