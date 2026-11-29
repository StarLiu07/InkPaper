import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:inkpaper/models/memos_import_source.dart';
import 'package:inkpaper/models/memos_remote_note.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/memos_attachment_persister.dart';
import 'package:inkpaper/services/memos_read_session.dart';
import 'package:sqflite/sqflite.dart';

/// 拒绝导入的原因。两种都是「一条都没写」，区别只在上层怎么提示。
enum MemosImportRejectReason {
  /// 清单只读到一部分（重复令牌、页数上限、中途失败…）。
  incompleteList,

  /// 清单读取本身失败（401、超时、响应畸形）。
  failedList,
}

/// 一次导入的统计。全部是「发生了多少次」，不是条数估算。
class MemosImportStats {
  const MemosImportStats({
    this.inserted = 0,
    this.repairedAttachmentNotes = 0,
    this.skippedExisting = 0,
    this.skippedDuplicate = 0,
    this.skippedDeleted = 0,
    this.rewrittenReferences = 0,
    this.unresolvedReferences = 0,
    this.unresolvedTargets = const <String>[],
    this.attachmentNotes = 0,
    this.savedAttachments = 0,
    this.failedAttachmentNotes = 0,
    this.attachmentFailures = const <String>[],
  });

  /// 真正新写进本地库的条数。
  final int inserted;

  /// 重导时只修复了本地附件链接的笔记数。
  final int repairedAttachmentNotes;

  /// 本地已经有同一个本地 ID（之前导入过）而跳过的条数。
  final int skippedExisting;

  /// 同一份清单里远端 ID 重复，只取第一条而跳过的条数。
  final int skippedDuplicate;

  /// 源端已经进了回收站（`DELETED`）而整条丢弃的条数。
  ///
  /// 这类记录不入库、也不参与引用映射：用户在本机从没删过它，凭空多出一条
  /// 「回收站笔记」只会让人困惑。
  final int skippedDeleted;

  /// 重写成功的 `[[引用]]` 出现次数。
  final int rewrittenReferences;

  /// 找不到目标、原样保留的 `[[引用]]` 出现次数。
  final int unresolvedReferences;

  /// 没找到目标的引用写法（去重，便于界面提示「这些引用指向了没导入的笔记」）。
  final List<String> unresolvedTargets;

  /// 正文里带服务器附件的笔记条数（只有一个都没有时才不计）。
  final int attachmentNotes;

  /// 本次真正落盘并改写了路径的附件个数。
  final int savedAttachments;

  /// 因为附件下载失败而整条跳过的笔记条数。
  final int failedAttachmentNotes;

  /// 附件失败原因（`远端 ID: 原因`），供界面显示「这几条可以重试」。
  final List<String> attachmentFailures;

  bool get hasChanges => inserted > 0 || repairedAttachmentNotes > 0;

  @override
  String toString() =>
      'MemosImportStats(inserted: $inserted, skippedExisting: $skippedExisting, '
      'skippedDuplicate: $skippedDuplicate, skippedDeleted: $skippedDeleted, '
      'refs: $rewrittenReferences, '
      'unresolvedRefs: $unresolvedReferences, '
      'attachments: $savedAttachments, '
      'failedAttachmentNotes: $failedAttachmentNotes)';
}

/// 导入结果。
sealed class MemosImportResult {
  const MemosImportResult();
}

/// 写库完成。清单确认是空的、或全部都导入过时也是这个结果（`inserted == 0`）。
class MemosImportCompleted extends MemosImportResult {
  const MemosImportCompleted(this.stats);

  final MemosImportStats stats;
}

/// 清单不完整或读取失败，**一条都没写**。
class MemosImportRejected extends MemosImportResult {
  const MemosImportRejected({required this.reason, required this.detail});

  final MemosImportRejectReason reason;
  final String detail;
}

/// 写库失败。事务已回滚，可以直接重试。
class MemosImportWriteFailed extends MemosImportResult {
  const MemosImportWriteFailed(this.error);

  final Object error;
}

/// 引用重写的结果。
class MemosReferenceRewrite {
  const MemosReferenceRewrite({
    required this.content,
    required this.resolvedLocalIds,
    required this.rewrittenCount,
    required this.unresolvedCount,
    required this.unresolvedTargets,
  });

  final String content;

  /// 命中的本地 ID（去重）：关系的两端就从这里来。
  final List<String> resolvedLocalIds;

  final int rewrittenCount;
  final int unresolvedCount;
  final List<String> unresolvedTargets;
}

/// 把 Memos 正文里的 `[[引用]]` 改成本地笔记 ID。
///
/// Memos 的引用写法是 `[[memos/<uid>]]`，老版本是裸 `[[<uid>]]`，两种都可以带
/// `?text=别名`。本地笔记之间用的是 `[[<本地 id>]]`（编辑器的插入逻辑与
/// `UnifiedReferenceManager` 的解析都只认这个），所以导入时必须换掉。
///
/// 只改**能确认目标**的引用：目标不在本次清单里就原样保留并计数。猜目标
/// 比留着一条断链更糟——正文是用户的原文，改错了没法恢复。
class MemosReferenceRewriter {
  const MemosReferenceRewriter._();

  /// 与 `UnifiedReferenceManager` / 预览渲染同一套写法：`[[…]]`，不跨行。
  static final RegExp pattern = RegExp(r'\[\[([^\]\n]+)\]\]');

  static const String _remotePrefix = 'memos/';
  static const String _aliasMarker = '?text=';

  /// 把 [content] 里的引用重写成 [localIdByRemoteId] 里的本地 ID。
  static MemosReferenceRewrite rewrite(
    String content,
    Map<String, String> localIdByRemoteId,
  ) {
    if (!content.contains('[[')) {
      return MemosReferenceRewrite(
        content: content,
        resolvedLocalIds: const <String>[],
        rewrittenCount: 0,
        unresolvedCount: 0,
        unresolvedTargets: const <String>[],
      );
    }

    final resolved = <String>{};
    final unresolvedTargets = <String>[];
    var rewritten = 0;
    var unresolved = 0;

    final rewrittenContent = content.replaceAllMapped(pattern, (match) {
      final inner = (match.group(1) ?? '').trim();
      final aliasIndex = inner.indexOf(_aliasMarker);
      final rawTarget =
          aliasIndex >= 0 ? inner.substring(0, aliasIndex) : inner;
      final alias = aliasIndex >= 0 ? inner.substring(aliasIndex) : '';

      var target = rawTarget.trim();
      if (target.startsWith(_remotePrefix)) {
        target = target.substring(_remotePrefix.length).trim();
      }

      final localId = localIdByRemoteId[target];
      if (localId == null) {
        unresolved++;
        if (!unresolvedTargets.contains(rawTarget.trim())) {
          unresolvedTargets.add(rawTarget.trim());
        }
        // 原样返回匹配到的整段，包括别名参数。
        return match.group(0) ?? '';
      }

      rewritten++;
      resolved.add(localId);
      return '[[$localId$alias]]';
    });

    return MemosReferenceRewrite(
      content: rewrittenContent,
      resolvedLocalIds: resolved.toList(),
      rewrittenCount: rewritten,
      unresolvedCount: unresolved,
      unresolvedTargets: unresolvedTargets,
    );
  }
}

/// 把一份 Memos 清单写进本地库。
///
/// 职责边界（MI-03A）：
/// * 只接收**确认完整**的清单（`MemosNotesComplete` / `MemosNotesEmpty`）。
///   读到一半的清单一条都不写——半份数据比没有更难收拾。
/// * 源端已经在回收站里的记录（`DELETED`）整条丢弃，不入库、也不进 ID 映射。
/// * 先建整批「远端 ID → 本地 ID」映射，再重写引用；引用目标只在批次内找。
/// * 重复导入按「已存在就跳过」处理，**不覆盖**本地行：用户改过的正文、
///   打过的置顶、删进回收站的状态都保持原样。关系只由本批真正插入的来源
///   笔记建立，本地删掉的引用不会在重导时被补回来。
/// * 附件按笔记处理（MI-03B）：先下载落地、再改写正文与资源路径，然后与该条
///   笔记行一起提交。任何附件没拿到，这条笔记整条不计入本次导入（用户下次
///   重试即可），不会写进一条图片全是远端的半成品。
class MemosLocalImporter {
  MemosLocalImporter({
    DatabaseService? database,
    MemosAttachmentDownload? attachmentDownload,
    Future<Directory> Function()? imagesDirectoryProvider,
  })  : _database = database ?? DatabaseService(),
        _attachmentDownload = attachmentDownload,
        _imagesDirectoryProvider = imagesDirectoryProvider;

  final DatabaseService _database;

  /// 下载附件的实现。为空表示本次导入一个附件都不落盘——调用方没给会话时
  /// 就是这种情况，此时笔记按远端路径原样写入，与 MI-03A 的行为一致。
  final MemosAttachmentDownload? _attachmentDownload;

  final Future<Directory> Function()? _imagesDirectoryProvider;

  /// 给一条来源建附件处理器；没有下载实现时返回 null（跳过附件阶段）。
  MemosAttachmentPersister? _persisterFor(
    MemosImportSource source,
    MemosAttachmentDownload? download,
  ) {
    if (download == null) {
      return null;
    }
    return MemosAttachmentPersister(
      source: source,
      download: download,
      imagesDirectoryProvider: _imagesDirectoryProvider,
    );
  }

  /// 从只读会话拉一份清单并导入。
  Future<MemosImportResult> importFromSession(
    MemosReadSession session, {
    int pageSize = 100,
    int maxPages = 200,
  }) async {
    final source = MemosImportSource.fromSession(session);
    final list = await session.listNotes(
      pageSize: pageSize,
      maxPages: maxPages,
    );
    // 会话自己就是附件下载通道：只有它能按「已验证的同源 URL」带凭据。
    return importNotes(
      source: source,
      result: list,
      attachmentDownload: _attachmentDownload ?? session.readAttachment,
    );
  }

  /// 导入一份已经拿到的清单。
  ///
  /// [attachmentDownload] 只为测试/自定义通道预留；生产路径由
  /// [importFromSession] 传会话自己的 [MemosReadSession.readAttachment]。
  Future<MemosImportResult> importNotes({
    required MemosImportSource source,
    required MemosNotesResult result,
    MemosAttachmentDownload? attachmentDownload,
  }) async {
    final List<MemosRemoteNote> remoteNotes;
    switch (result) {
      case MemosNotesPartial(:final reason, :final detail):
        return MemosImportRejected(
          reason: MemosImportRejectReason.incompleteList,
          detail: '清单只读到一部分（${reason.name}）：$detail',
        );
      case MemosNotesFailed(:final error):
        return MemosImportRejected(
          reason: MemosImportRejectReason.failedList,
          detail: error.toString(),
        );
      case MemosNotesEmpty():
        // 确认过的空清单：没有东西要写，但也不是失败。
        return const MemosImportCompleted(MemosImportStats());
      case MemosNotesComplete(:final notes):
        remoteNotes = notes;
    }

    final plan = _buildPlan(source, remoteNotes);
    if (plan.entries.isEmpty) {
      return MemosImportCompleted(
        MemosImportStats(
          skippedDuplicate: plan.skippedDuplicate,
          skippedDeleted: plan.skippedDeleted,
        ),
      );
    }

    // 附件阶段：先按笔记下载落地、改写正文与资源路径，再进事务写库。
    //
    // 顺序刻意放在事务外：下载是几百毫秒到几秒的网络操作，放进 SQLite 事务里
    // 会把整个库锁住。落盘的文件在事务失败时统一清理，见下面的 catch。
    final persister = _persisterFor(
      source,
      attachmentDownload ?? _attachmentDownload,
    );
    final prepared = <Note>[];
    final repairSnapshots = <String, Note>{};
    // 附件文件名是确定性的：同一远端资源在多次导入里落到同一个文件上。早先
    // 批次已提交的笔记可能正引用着那个文件，所以**回滚只能清本次新建的文件**
    // （`createdFiles`）；`savedAttachments` 统计的是本次写成功的全部文件，
    // 含复用旧文件的那些，两者不能混用。
    final savedFiles = <String>[];
    final createdFiles = <String>[];
    final attachmentFailures = <String>[];
    var failedAttachmentNotes = 0;
    var skippedExisting = 0;
    for (final entry in plan.entries) {
      Note? existing;
      if (await _noteExistsInDatabase(entry.localId)) {
        existing = persister == null
            ? null
            : await _database.getNoteById(entry.localId);
        if (existing == null) {
          skippedExisting++;
          continue;
        }
      }

      var content = entry.content;
      var resourceList = const <Map<String, dynamic>>[];
      if (persister != null) {
        final persisted = await persister.persist(
          entry.remote,
          content: entry.content,
          existing: existing,
        );
        savedFiles.addAll(persisted.savedFiles);
        createdFiles.addAll(persisted.createdFiles);
        if (!persisted.isComplete) {
          // 附件不齐就整条不写：宁可少一条，也不留下图片全是远端的半成品。
          // 只清本次新建的文件——复用到的旧文件还归早先那批笔记所有，删了
          // 就会把别人正文里的图弄丢。清之前再让已备好的笔记过一遍，万一
          // 同一批里有别的笔记引用了它，同样留着。
          final orphaned = persisted.createdFiles
              .where((path) => !_isReferencedByPrepared(path, prepared))
              .toList();
          await persister.discard(orphaned);
          createdFiles.removeWhere(orphaned.contains);
          savedFiles.removeWhere(persisted.savedFiles.contains);
          attachmentFailures.addAll(
            persisted.failures.map((failure) => '${entry.remote.id}: $failure'),
          );
          failedAttachmentNotes++;
          continue;
        }
        if (existing != null) {
          if (persisted.savedFiles.isEmpty) {
            skippedExisting++;
            continue;
          }
          repairSnapshots[existing.id] = existing;
          prepared.add(
            existing.copyWith(
              content: persisted.content,
              resourceList: persisted.resourceList,
            ),
          );
          continue;
        }
        content = persisted.content;
        resourceList = persisted.resourceList;
      }

      prepared.add(
        _buildNote(
          entry.remote,
          entry.localId,
          content,
          resourceList: resourceList,
        ),
      );
    }

    if (prepared.isEmpty) {
      return MemosImportCompleted(
        MemosImportStats(
          skippedExisting: skippedExisting,
          skippedDuplicate: plan.skippedDuplicate,
          skippedDeleted: plan.skippedDeleted,
          failedAttachmentNotes: failedAttachmentNotes,
          attachmentFailures: List<String>.unmodifiable(attachmentFailures),
        ),
      );
    }

    try {
      final stats = await _database.runNoteWriteTransaction((txn) async {
        final insertedIds = <String>{};
        var repairedAttachmentNotes = 0;

        // 新笔记插入。老笔记只改写快照中还存在的附件链接，保留本地修改。
        for (final note in prepared) {
          final snapshot = repairSnapshots[note.id];
          if (snapshot != null) {
            final current = await txn.query(
              'notes',
              columns: ['content', 'resourceList'],
              where: "id = ? AND IFNULL(rowStatus, 'NORMAL') <> 'DELETED'",
              whereArgs: [note.id],
              limit: 1,
            );
            if (current.isEmpty ||
                current.single['content'] != snapshot.content ||
                current.single['resourceList'] !=
                    jsonEncode(snapshot.resourceList)) {
              skippedExisting++;
              continue;
            }
            await txn.update(
              'notes',
              {
                'content': note.content,
                'resourceList': jsonEncode(note.resourceList),
              },
              where: 'id = ?',
              whereArgs: [note.id],
            );
            repairedAttachmentNotes++;
            continue;
          }
          if (await _noteExists(txn, note.id)) {
            skippedExisting++;
            continue;
          }
          await txn.insert('notes', note.toMap());
          insertedIds.add(note.id);
        }

        // 第二遍：关系。只认「本批真正插进去的来源笔记」发出的关系——关系是
        // 由来源那一侧的正文决定的，本地正文才说了算。已存在的行（包括之前
        // 导入过、被用户改过的笔记）自己那侧一律不碰：重复导入不能把用户删掉
        // 的引用又补回来。新插入的笔记引用已有目标时，目标的入边照常补上。
        for (final relation in plan.relations.entries) {
          final ownerId = relation.key;
          final effective = relation.value
              .where((item) => insertedIds.contains(item['memoId']))
              .toList();
          if (effective.isEmpty) {
            continue;
          }
          if (insertedIds.contains(ownerId)) {
            await txn.update(
              'notes',
              {'relations': jsonEncode(effective)},
              where: 'id = ?',
              whereArgs: <Object?>[ownerId],
            );
            continue;
          }
          final incoming = effective
              .where((item) => item['type'] == _relationReferencedBy)
              .toList();
          if (incoming.isEmpty) {
            continue;
          }
          await _appendIncomingRelations(txn, ownerId, incoming);
        }

        return MemosImportStats(
          inserted: insertedIds.length,
          repairedAttachmentNotes: repairedAttachmentNotes,
          skippedExisting: skippedExisting,
          skippedDuplicate: plan.skippedDuplicate,
          skippedDeleted: plan.skippedDeleted,
          rewrittenReferences: plan.rewrittenReferences,
          unresolvedReferences: plan.unresolvedReferences,
          unresolvedTargets: List<String>.unmodifiable(plan.unresolvedTargets),
          attachmentNotes:
              prepared.where((note) => note.resourceList.isNotEmpty).length,
          savedAttachments: savedFiles.length,
          failedAttachmentNotes: failedAttachmentNotes,
          attachmentFailures: List<String>.unmodifiable(attachmentFailures),
        );
      });
      return MemosImportCompleted(stats);
    } on Object catch (error) {
      // 事务已经回滚，库还是导入前的样子；本次新建的文件没有任何一行引用
      // 它们，留着只会占空间。清掉之后重试会重新下载，结果与首次一致。
      // 只清 `createdFiles`：复用到的旧文件归早先那批笔记所有，删了会把它们
      // 正文里的图一起弄丢。
      if (persister != null && createdFiles.isNotEmpty) {
        await persister.discard(createdFiles);
      }
      // 调用方可以直接重试。
      return MemosImportWriteFailed(error);
    }
  }

  static const String _relationReference = 'REFERENCE';
  static const String _relationReferencedBy = 'REFERENCED_BY';

  /// 建计划：剔除源端已删 → ID 映射 → 重写引用 → 组装待写入的笔记与关系。
  _ImportPlan _buildPlan(
    MemosImportSource source,
    List<MemosRemoteNote> remoteNotes,
  ) {
    // 源端回收站里的记录先剔掉：它们既不入库，也不进 ID 映射。映射里留着它们
    // 会把指向它们（以及它们自己正文里）的引用重写成一条永远打不开的本地 ID；
    // 剔掉之后这些引用按「映射不到」处理，原样保留并计数。
    final liveNotes = <MemosRemoteNote>[];
    var skippedDeleted = 0;
    for (final remote in remoteNotes) {
      if (_isRemoteDeleted(remote.rowStatus)) {
        skippedDeleted++;
        continue;
      }
      liveNotes.add(remote);
    }

    // 整批映射先建全，再谈重写：引用可能指向清单里排在后面的笔记。
    final localIdByRemoteId = <String, String>{};
    final uniqueNotes = <MemosRemoteNote>[];
    var skippedDuplicate = 0;
    for (final remote in liveNotes) {
      if (localIdByRemoteId.containsKey(remote.id)) {
        // 分页边界上服务端偶尔会把同一条吐两次，按第一次的算。
        skippedDuplicate++;
        continue;
      }
      localIdByRemoteId[remote.id] = source.localIdFor(remote.id);
      uniqueNotes.add(remote);
    }

    final timestamp = DateTime.now().toIso8601String();
    final entries = <_PlannedNote>[];
    final relations = <String, List<Map<String, dynamic>>>{};
    final unresolvedTargets = <String>[];
    var rewrittenReferences = 0;
    var unresolvedReferences = 0;

    for (final remote in uniqueNotes) {
      final localId = localIdByRemoteId[remote.id]!;
      final rewrite = MemosReferenceRewriter.rewrite(
        remote.content,
        localIdByRemoteId,
      );
      rewrittenReferences += rewrite.rewrittenCount;
      unresolvedReferences += rewrite.unresolvedCount;
      for (final target in rewrite.unresolvedTargets) {
        if (!unresolvedTargets.contains(target)) {
          unresolvedTargets.add(target);
        }
      }

      for (final targetId in rewrite.resolvedLocalIds) {
        if (targetId == localId) {
          // 自己引自己不是关系（与 UnifiedReferenceManager 的重建口径一致）。
          continue;
        }
        (relations[localId] ??= <Map<String, dynamic>>[]).add(
          _relation(
            memoId: localId,
            relatedMemoId: targetId,
            type: _relationReference,
            createdAt: timestamp,
          ),
        );
        (relations[targetId] ??= <Map<String, dynamic>>[]).add(
          _relation(
            memoId: localId,
            relatedMemoId: targetId,
            type: _relationReferencedBy,
            createdAt: timestamp,
          ),
        );
      }

      entries.add(
        _PlannedNote(
          localId: localId,
          remote: remote,
          content: rewrite.content,
        ),
      );
    }

    return _ImportPlan(
      entries: entries,
      relations: relations,
      skippedDuplicate: skippedDuplicate,
      skippedDeleted: skippedDeleted,
      rewrittenReferences: rewrittenReferences,
      unresolvedReferences: unresolvedReferences,
      unresolvedTargets: unresolvedTargets,
    );
  }

  /// 这条远端记录是不是已经进了源端回收站。
  ///
  /// v0.22–v0.26 用 `rowStatus`、v0.27+ 用 `state`，值一般是 `DELETED`；有些
  /// 代理/网关会连枚举前缀一起下发（`ROW_STATUS_DELETED`），所以按后缀认。
  static bool _isRemoteDeleted(String rowStatus) {
    final normalized = rowStatus.trim().toUpperCase();
    return normalized == 'DELETED' || normalized.endsWith('_DELETED');
  }

  /// 远端笔记 → 本地笔记。
  ///
  /// 时间直接沿用远端值，不做时区换算：本项目全链路按「字段值即挂钟时间」
  /// 处理 Memos 的时间串（见 `note_timestamp_format.dart`），换算反而会偏 8 小时。
  ///
  /// `remoteId` 刻意留空：`remote_id` 的唯一性假设只对单一来源成立，同 uid 的
  /// 两个来源各存一条，写进去会互相抢。来源可追溯性由本地 ID 里的来源指纹 +
  /// uid 提供。
  Note _buildNote(
    MemosRemoteNote remote,
    String localId,
    String content, {
    List<Map<String, dynamic>> resourceList = const <Map<String, dynamic>>[],
  }) {
    // 远端没带标签就从正文里提：老版本没有 `tags` 字段，全靠正文的 `#标签`。
    final tags = remote.tags.isNotEmpty
        ? List<String>.from(remote.tags)
        : Note.extractTagsFromContent(content);
    return Note(
      id: localId,
      content: content,
      createdAt: remote.createdAt,
      updatedAt: remote.updatedAt,
      tags: tags,
      creator: remote.creator.isEmpty ? null : remote.creator,
      isPinned: remote.pinned,
      visibility: remote.visibility,
      rowStatus: _normalizeRowStatus(remote.rowStatus),
      resourceList: resourceList.isEmpty ? null : resourceList,
    );
  }

  /// 只认 `NORMAL` / `ARCHIVED`，其它（老版本的 UNSPECIFIED）一律按正常处理。
  ///
  /// `DELETED` 在 [importNotes] 之前就被剔除了（见 [_isRemoteDeleted]），走不到
  /// 这里；万一将来有别的入口漏掉过滤，落到正常状态也比在本地凭空变出一条
  /// 「回收站笔记」强。
  static String _normalizeRowStatus(String raw) =>
      raw == 'ARCHIVED' ? 'ARCHIVED' : 'NORMAL';

  static Map<String, dynamic> _relation({
    required String memoId,
    required String relatedMemoId,
    required String type,
    required String createdAt,
  }) =>
      <String, dynamic>{
        'memoId': memoId,
        'relatedMemoId': relatedMemoId,
        'type': type,
        'synced': false,
        'createdAt': createdAt,
      };

  Future<bool> _noteExists(DatabaseExecutor txn, String id) async {
    final rows = await txn.query(
      'notes',
      columns: <String>['id'],
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// 事务外的同一条判断，口径与 [_noteExists] 保持一致：查裸表、软删也算已存在。
  ///
  /// 附件阶段在事务开始前跑（下载太慢，不能占着事务），它需要先排除「已经导入
  /// 过」的行，否则会为一条根本不会写入的笔记白下载一遍。
  Future<bool> _noteExistsInDatabase(String id) async {
    final db = await _database.database;
    final rows = await db.query(
      'notes',
      columns: <String>['id'],
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// 同一个文件是否已被本批已备好的笔记引用。
  ///
  /// 附件文件名是确定性的，两条远端笔记可以指向同一张图：先处理的那条已经成功
  /// 并排进了 [prepared]，后处理的那条失败时，这个文件就不再是「没人引用」的
  /// 孤儿，必须留着。正文与 `resourceList` 都要看——`file://` 路径在两处都会
  /// 出现，以哪一处为准取决于笔记有没有结构化资源。
  bool _isReferencedByPrepared(String path, List<Note> prepared) {
    final marker = 'file://$path';
    for (final note in prepared) {
      if (note.content.contains(marker)) {
        return true;
      }
      if (note.resourceList.any((entry) {
        final localPath = entry['localPath'];
        final entryPath = entry['path'];
        return localPath == marker || entryPath == marker;
      })) {
        return true;
      }
    }
    return false;
  }

  /// 给已经存在的行补「被引用」关系。
  ///
  /// 只在缺失时追加，不动它原有的关系；已软删的行不补——它在回收站里，
  /// 补上去也看不见，反而会在恢复后带着一堆过期入边。
  Future<void> _appendIncomingRelations(
    DatabaseExecutor txn,
    String ownerId,
    List<Map<String, dynamic>> incoming,
  ) async {
    final rows = await txn.query(
      'notes',
      columns: <String>['relations', 'rowStatus'],
      where: 'id = ?',
      whereArgs: <Object?>[ownerId],
      limit: 1,
    );
    if (rows.isEmpty) {
      return;
    }
    if (rows.first['rowStatus']?.toString() == 'DELETED') {
      return;
    }

    final existing = _decodeRelations(rows.first['relations']);
    final existingKeys = existing.map(_relationKey).toSet();
    final additions = incoming
        .where((item) => !existingKeys.contains(_relationKey(item)))
        .toList();
    if (additions.isEmpty) {
      return;
    }

    await txn.update(
      'notes',
      <String, Object?>{
        'relations': jsonEncode(<Map<String, dynamic>>[
          ...existing,
          ...additions,
        ]),
      },
      where: 'id = ?',
      whereArgs: <Object?>[ownerId],
    );
  }

  static List<Map<String, dynamic>> _decodeRelations(Object? raw) {
    if (raw is! String || raw.isEmpty) {
      return <Map<String, dynamic>>[];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return <Map<String, dynamic>>[];
      }
      return decoded.whereType<Map>().map(Map<String, dynamic>.from).toList();
    } on FormatException {
      if (kDebugMode) {
        debugPrint('MemosLocalImporter: relations 解析失败，按空关系处理');
      }
      return <Map<String, dynamic>>[];
    }
  }

  static String _relationKey(Map<String, dynamic> relation) =>
      '${relation['type']}|${relation['memoId']}|${relation['relatedMemoId']}';
}

/// 计划里的一条：本地 ID + 远端原始记录 + 已重写引用的正文。
///
/// 附件要等计划定稿之后才下载（见 [MemosLocalImporter.importNotes]），所以这里
/// 存远端记录和正文、不存已经组装好的 [Note]——落盘结果会再改一次正文和资源。
class _PlannedNote {
  const _PlannedNote({
    required this.localId,
    required this.remote,
    required this.content,
  });

  final String localId;
  final MemosRemoteNote remote;

  /// 已经做过 `[[引用]]` 重写、但还没有改写附件路径的正文。
  final String content;
}

class _ImportPlan {
  const _ImportPlan({
    required this.entries,
    required this.relations,
    required this.skippedDuplicate,
    required this.skippedDeleted,
    required this.rewrittenReferences,
    required this.unresolvedReferences,
    required this.unresolvedTargets,
  });

  final List<_PlannedNote> entries;

  /// 本地 ID → 该行要写的关系（出边 + 入边都在这里）。
  final Map<String, List<Map<String, dynamic>>> relations;

  final int skippedDuplicate;
  final int skippedDeleted;
  final int rewrittenReferences;
  final int unresolvedReferences;
  final List<String> unresolvedTargets;
}
