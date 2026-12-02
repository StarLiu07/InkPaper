// ============================================================
// CARD-03 · 「拆成卡片」保存逻辑
//
// 只验落库这一半：卡片怎么拼、跳过什么、写失败时说了什么、
// 来源没了会不会照写、回链建不起来时重试补的是哪一段。
// 页面那一半在 test/widget_tests/note_card_split_preview_test.dart。
// ============================================================

import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/note_card_save_service.dart';
import 'package:inkpaper/services/unified_reference_manager.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> _openTestDb() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  return databaseFactory.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: DatabaseService.schemaVersion,
      singleInstance: false,
      onCreate: (db, version) async {
        await DatabaseService.createSchema(db);
      },
    ),
  );
}

Note _note(String id, String content, DateTime created) => Note(
      id: id,
      content: content,
      createdAt: created,
      updatedAt: created,
    );

/// 取某类关系里「对端」的笔记 ID。
///
/// REFERENCE 存在引用方的 relations 里，对端是 `relatedMemoId`；
/// REFERENCED_BY 存在被引用方的 relations 里，对端是 `memoId`（谁引用了我）。
Set<String> _targets(Note note, String type) => note.relations
    .where((rel) => rel['type'] == type)
    .map(
      (rel) =>
          (type == 'REFERENCED_BY' ? rel['memoId'] : rel['relatedMemoId'])
              ?.toString() ??
          '',
    )
    .toSet();

void main() {
  late Database db;
  late DatabaseService service;
  late NoteCardSaveService cards;

  final fixedNow = DateTime(2026, 12, 1, 10, 30);

  setUp(() async {
    db = await _openTestDb();
    DatabaseService.debugOverrideDatabase(db);
    service = DatabaseService();
    await service.saveNote(
      _note('src-1', '一条很长的来源笔记，正文保持原样', DateTime(2026, 12, 1, 9)),
    );
    UnifiedReferenceManager().initialize(databaseService: service);
    cards = NoteCardSaveService(clock: () => fixedNow);
  });

  tearDown(() async {
    UnifiedReferenceManager().initialize(databaseService: service);
    DatabaseService.debugOverrideDatabase(null);
    await db.close();
  });

  // ----------------------------------------------------------
  // 拼装
  // ----------------------------------------------------------

  test('SAVE-01 卡片正文首行是标题，末尾是回链', () {
    final content = NoteCardSaveService.buildContent(
      title: '第一张',
      body: '正文内容',
      sourceNoteId: 'src-1',
    );

    expect(content, '第一张\n\n正文内容\n\n#拆分笔记\n\n[[src-1]]');
  });

  test('SAVE-02 只填标题或只填正文时不留多余空行', () {
    expect(
      NoteCardSaveService.buildContent(
        title: '只有标题',
        body: '   ',
        sourceNoteId: 'src-1',
      ),
      '只有标题\n\n#拆分笔记\n\n[[src-1]]',
    );
    expect(
      NoteCardSaveService.buildContent(
        title: '',
        body: '只有正文',
        sourceNoteId: 'src-1',
      ),
      '只有正文\n\n#拆分笔记\n\n[[src-1]]',
    );
  });

  test('SAVE-03 空白卡片不算有效', () {
    expect(NoteCardSaveService.isValid(title: '', body: ''), isFalse);
    expect(NoteCardSaveService.isValid(title: '  ', body: '\n'), isFalse);
    expect(NoteCardSaveService.isValid(title: '标题', body: ''), isTrue);
    expect(NoteCardSaveService.isValid(title: '', body: '正文'), isTrue);
  });

  // ----------------------------------------------------------
  // 落库
  // ----------------------------------------------------------

  test('SAVE-04 写入勾选的卡片，来源笔记正文一个字都不动', () async {
    final before = await service.getNoteById('src-1');

    final outcome = await cards.save(
      sourceNoteId: 'src-1',
      cards: const [
        (id: 'card-a', title: '第一张', body: '甲的正文'),
        (id: 'card-b', title: '第二张', body: '乙的正文'),
      ],
    );

    expect(outcome.isComplete, isTrue);
    expect(outcome.writtenIds, <String>['card-a', 'card-b']);
    expect(outcome.savedCount, 2);

    final first = await service.getNoteById('card-a');
    expect(first!.content, '第一张\n\n甲的正文\n\n#拆分笔记\n\n[[src-1]]');
    expect(first.createdAt, fixedNow);
    expect(first.updatedAt, fixedNow);

    final after = await service.getNoteById('src-1');
    expect(after!.content, before!.content, reason: '来源笔记正文必须原样保留');
    expect(after.updatedAt, before.updatedAt, reason: '来源笔记不该被改写');
  });

  test('SAVE-05 标签按卡片正文重新提取', () async {
    await cards.save(
      sourceNoteId: 'src-1',
      cards: const [(id: 'card-a', title: '带标签', body: '正文 #读书 #笔记')],
    );

    final card = await service.getNoteById('card-a');
    expect(card!.tags, containsAll(<String>['读书', '笔记', '拆分笔记']));
  });

  test('SAVE-06 空白卡片被跳过，不写进库里', () async {
    final outcome = await cards.save(
      sourceNoteId: 'src-1',
      cards: const [
        (id: 'card-blank', title: '   ', body: '\n\n'),
        (id: 'card-ok', title: '有效', body: '有正文'),
      ],
    );

    expect(outcome.invalidIds, <String>['card-blank']);
    expect(outcome.writtenIds, <String>['card-ok']);
    expect(await service.getNoteById('card-blank'), isNull);
  });

  test('SAVE-07 全是空白卡片时一张都不写', () async {
    final outcome = await cards.save(
      sourceNoteId: 'src-1',
      cards: const [(id: 'card-blank', title: '', body: '')],
    );

    expect(outcome.writtenCount, 0);
    expect(outcome.invalidIds, <String>['card-blank']);
    expect(outcome.error, isNull);
  });

  // ----------------------------------------------------------
  // 双向引用
  // ----------------------------------------------------------

  test('SAVE-08 卡片引用来源，来源笔记拿到反向引用', () async {
    await cards.save(
      sourceNoteId: 'src-1',
      cards: const [(id: 'card-a', title: '第一张', body: '甲的正文')],
    );

    final card = await service.getNoteById('card-a');
    expect(_targets(card!, 'REFERENCE'), <String>{'src-1'});

    final source = await service.getNoteById('src-1');
    expect(
      _targets(source!, 'REFERENCED_BY'),
      <String>{'card-a'},
      reason: '来源笔记要能显示「被谁引用」',
    );
  });

  test('SAVE-09 两张卡片各自与来源双向关联', () async {
    await cards.save(
      sourceNoteId: 'src-1',
      cards: const [
        (id: 'card-a', title: '第一张', body: '甲'),
        (id: 'card-b', title: '第二张', body: '乙'),
      ],
    );

    final source = await service.getNoteById('src-1');
    expect(_targets(source!, 'REFERENCED_BY'), <String>{'card-a', 'card-b'});
  });

  // ----------------------------------------------------------
  // 重复保存
  // ----------------------------------------------------------

  test('SAVE-10 同一批 ID 再存一次不出副本，只补没做完的', () async {
    const batch = [
      (id: 'card-a', title: '第一张', body: '甲'),
      (id: 'card-b', title: '第二张', body: '乙'),
    ];

    final first = await cards.save(sourceNoteId: 'src-1', cards: batch);
    expect(first.writtenIds, <String>['card-a', 'card-b']);

    final second = await cards.save(sourceNoteId: 'src-1', cards: batch);
    expect(second.writtenIds, isEmpty, reason: '已经写过的不再写一遍');
    expect(second.keptIds, <String>['card-a', 'card-b']);
    expect(second.savedCount, 2, reason: '对界面来说两张都算保存好了');

    final all = await service.getNotesByIds(const ['card-a', 'card-b']);
    expect(all.length, 2, reason: '库里就该只有两张');
  });

  test('SAVE-11 重试时沿用同一 ID，正文不会被改成第二版', () async {
    await cards.save(
      sourceNoteId: 'src-1',
      cards: const [(id: 'card-a', title: '原标题', body: '原正文')],
    );

    await cards.save(
      sourceNoteId: 'src-1',
      cards: const [(id: 'card-a', title: '改过的标题', body: '改过的正文')],
    );

    final card = await service.getNoteById('card-a');
    expect(
      card!.content,
      '原标题\n\n原正文\n\n#拆分笔记\n\n[[src-1]]',
      reason: '已经落库的卡片不会被重试覆盖',
    );
  });

  // ----------------------------------------------------------
  // 来源消失
  // ----------------------------------------------------------

  test('SAVE-12 来源笔记已删时一个字都不写', () async {
    await service.softDeleteNote('src-1');

    final outcome = await cards.save(
      sourceNoteId: 'src-1',
      cards: const [(id: 'card-a', title: '第一张', body: '甲')],
    );

    expect(outcome.sourceMissing, isTrue);
    expect(outcome.writtenCount, 0);
    expect(outcome.savedCount, 0);
    expect(await service.getNoteById('card-a'), isNull);
  });

  test('SAVE-13 来源笔记不存在（从未落地）时同样不写', () async {
    final outcome = await cards.save(
      sourceNoteId: 'src-never',
      cards: const [(id: 'card-a', title: '第一张', body: '甲')],
    );

    expect(outcome.sourceMissing, isTrue);
    expect(await service.getNoteById('card-a'), isNull);
  });

  // ----------------------------------------------------------
  // 写库失败与引用失败
  // ----------------------------------------------------------

  test('SAVE-14 写库抛错时带回错误，界面据此说清写了几张', () async {
    await db.execute('''
      CREATE TRIGGER block_card_insert
      BEFORE INSERT ON notes
      WHEN NEW.id = 'card-blocked'
      BEGIN
        SELECT RAISE(ABORT, 'simulated disk full');
      END;
    ''');

    final outcome = await cards.save(
      sourceNoteId: 'src-1',
      cards: const [(id: 'card-blocked', title: '第一张', body: '甲')],
    );

    expect(outcome.error, isNotNull);
    expect(outcome.writtenCount, 0);
    expect(await service.getNoteById('card-blocked'), isNull);
  });

  test('SAVE-15 正文写进去了但引用没建成，单独记账', () async {
    // 让写 relations 的那一步炸掉：触发器只拦 notes 表的 UPDATE。
    await db.execute('''
      CREATE TRIGGER block_card_relation
      BEFORE UPDATE ON notes
      WHEN NEW.id = 'card-a'
      BEGIN
        SELECT RAISE(ABORT, 'simulated relation failure');
      END;
    ''');

    final outcome = await cards.save(
      sourceNoteId: 'src-1',
      cards: const [(id: 'card-a', title: '第一张', body: '甲')],
    );

    expect(outcome.writtenIds, <String>['card-a'], reason: '正文这一笔已经成功');
    expect(outcome.referenceFailedIds, <String>['card-a']);
    expect(outcome.hasReferenceFailure, isTrue);
    expect(outcome.isComplete, isFalse);

    final card = await service.getNoteById('card-a');
    expect(card!.content, contains('[[src-1]]'), reason: '正文里的回链照写');
    expect(card.relations, isEmpty, reason: '关系确实没建成');
  });

  test('SAVE-16 引用失败后重试只补引用，不重写正文', () async {
    await db.execute('''
      CREATE TRIGGER block_card_relation
      BEFORE UPDATE ON notes
      WHEN NEW.id = 'card-a'
      BEGIN
        SELECT RAISE(ABORT, 'simulated relation failure');
      END;
    ''');

    final first = await cards.save(
      sourceNoteId: 'src-1',
      cards: const [(id: 'card-a', title: '第一张', body: '甲')],
    );
    expect(first.referenceFailedIds, <String>['card-a']);

    // 磁盘「恢复」了，再点一次保存。
    await db.execute('DROP TRIGGER block_card_relation');

    final second = await cards.save(
      sourceNoteId: 'src-1',
      cards: const [(id: 'card-a', title: '第一张', body: '甲')],
    );

    expect(second.keptIds, <String>['card-a'], reason: '正文不重写');
    expect(second.writtenIds, isEmpty);
    expect(second.referenceFailedIds, isEmpty, reason: '这次引用补上了');

    final card = await service.getNoteById('card-a');
    expect(_targets(card!, 'REFERENCE'), <String>{'src-1'});
  });

  test('SAVE-17 已经建好引用的卡片，重试时不会被清掉', () async {
    const batch = [(id: 'card-a', title: '第一张', body: '甲')];
    await cards.save(sourceNoteId: 'src-1', cards: batch);

    final again = await cards.save(sourceNoteId: 'src-1', cards: batch);

    expect(again.hasReferenceFailure, isFalse);
    final card = await service.getNoteById('card-a');
    expect(_targets(card!, 'REFERENCE'), <String>{'src-1'});
  });

  test('SAVE-18 回链格式与编辑器一致', () {
    expect(NoteCardSaveService.backLinkFor('abc'), '[[abc]]');
  });

  // ----------------------------------------------------------
  // 半成功：正向写了、反向没写
  // ----------------------------------------------------------

  test('SAVE-19 只写进正向引用时算没做完，补建后两侧都在', () async {
    // 只拦来源笔记（被引用方）的写入：卡片的 REFERENCE 会成功，
    // 来源笔记的 REFERENCED_BY 写不进去，正好造出「半成功」。
    await db.execute('''
      CREATE TRIGGER block_source_backlink
      BEFORE UPDATE ON notes
      WHEN NEW.id = 'src-1'
      BEGIN
        SELECT RAISE(ABORT, 'simulated backlink failure');
      END;
    ''');

    final first = await cards.save(
      sourceNoteId: 'src-1',
      cards: const [(id: 'card-a', title: '第一张', body: '甲的正文')],
    );

    expect(first.writtenIds, <String>['card-a'], reason: '正文已经写进去了');
    expect(
      first.referenceFailedIds,
      <String>['card-a'],
      reason: '只有一侧成立不能算做完了',
    );
    expect(first.isComplete, isFalse);

    // 库里确实是「一半」：卡片有正向引用，来源没有反向引用。
    final halfCard = await service.getNoteById('card-a');
    expect(_targets(halfCard!, 'REFERENCE'), <String>{'src-1'});
    final halfSource = await service.getNoteById('src-1');
    expect(
      _targets(halfSource!, 'REFERENCED_BY'),
      isEmpty,
      reason: '反向引用这一侧确实没写进去',
    );

    final contentBefore = halfCard.content.replaceFirst(
      '[[src-1]]',
      '[[src-1?text=Edited%20title]]',
    );
    await service.updateNote(halfCard.copyWith(content: contentBefore));
    final idBefore = halfCard.id;

    // 磁盘「恢复」了，补建回链。
    await db.execute('DROP TRIGGER block_source_backlink');

    final repair = await cards.repairReferences(
      sourceNoteId: 'src-1',
      cardIds: const ['card-a'],
    );

    expect(repair.referenceFailedIds, isEmpty, reason: '这次补齐了');
    expect(repair.sourceMissing, isFalse);

    final card = await service.getNoteById('card-a');
    final source = await service.getNoteById('src-1');
    expect(_targets(card!, 'REFERENCE'), <String>{'src-1'});
    expect(_targets(source!, 'REFERENCED_BY'), <String>{'card-a'});

    expect(card.id, idBefore, reason: '卡片 ID 不能变');
    expect(card.content, contentBefore, reason: '卡片正文不能变');
  });

  test('SAVE-20 半成功的那张，普通保存重试也认得出还没做完', () async {
    await db.execute('''
      CREATE TRIGGER block_source_backlink
      BEFORE UPDATE ON notes
      WHEN NEW.id = 'src-1'
      BEGIN
        SELECT RAISE(ABORT, 'simulated backlink failure');
      END;
    ''');

    const batch = [(id: 'card-a', title: '第一张', body: '甲')];
    final first = await cards.save(sourceNoteId: 'src-1', cards: batch);
    expect(first.hasReferenceFailure, isTrue);

    // 还没解除故障就再存一次：仍然要说「没做完」，不能报成功。
    final second = await cards.save(sourceNoteId: 'src-1', cards: batch);
    expect(second.writtenIds, isEmpty, reason: '正文不重写');
    expect(
      second.referenceFailedIds,
      <String>['card-a'],
      reason: '反向引用还缺着，重试不能误报完成',
    );

    await db.execute('DROP TRIGGER block_source_backlink');

    final third = await cards.save(sourceNoteId: 'src-1', cards: batch);
    expect(third.referenceFailedIds, isEmpty);
    final source = await service.getNoteById('src-1');
    expect(_targets(source!, 'REFERENCED_BY'), <String>{'card-a'});
  });

  // ----------------------------------------------------------
  // 补建只按给定名单
  // ----------------------------------------------------------

  test('SAVE-21 补建只碰名单里的卡片，不新建也不动别的', () async {
    await db.execute('''
      CREATE TRIGGER block_source_backlink
      BEFORE UPDATE ON notes
      WHEN NEW.id = 'src-1'
      BEGIN
        SELECT RAISE(ABORT, 'simulated backlink failure');
      END;
    ''');

    await cards.save(
      sourceNoteId: 'src-1',
      cards: const [(id: 'card-a', title: '第一张', body: '甲')],
    );
    await db.execute('DROP TRIGGER block_source_backlink');

    final repair = await cards.repairReferences(
      sourceNoteId: 'src-1',
      cardIds: const ['card-a'],
    );

    expect(repair.writtenIds, isEmpty, reason: '补建不写新卡片');
    expect(repair.referenceFailedIds, isEmpty);

    // 名单外的 ID 即便库里没有，也不会被建成一张新笔记。
    final ghost = await cards.repairReferences(
      sourceNoteId: 'src-1',
      cardIds: const ['card-not-in-db'],
    );
    expect(ghost.writtenIds, isEmpty);
    expect(await service.getNoteById('card-not-in-db'), isNull);
  });

  test('SAVE-22 补建时来源笔记没了就不动，且如实说', () async {
    await cards.save(
      sourceNoteId: 'src-1',
      cards: const [(id: 'card-a', title: '第一张', body: '甲')],
    );
    await service.softDeleteNote('src-1');

    final repair = await cards.repairReferences(
      sourceNoteId: 'src-1',
      cardIds: const ['card-a'],
    );

    expect(repair.sourceMissing, isTrue);
    expect(repair.writtenIds, isEmpty);
  });

  test('SAVE-23 普通引用已建成时仍须验证指定的来源回链', () async {
    await service.saveNote(_note('other-1', '另一个引用', fixedNow));
    await db.execute('''
      CREATE TRIGGER block_primary_card_reference
      BEFORE UPDATE ON notes
      WHEN NEW.id = 'card-a' AND NEW.relations LIKE '%src-1%'
      BEGIN SELECT RAISE(ABORT, 'source reference failed'); END;
    ''');
    final first = await cards.save(
      sourceNoteId: 'src-1',
      cards: const [(id: 'card-a', title: '一张卡', body: '参见 [[other-1]]')],
    );
    final saved = (await service.getNoteById('card-a'))!;
    expect(first.writtenIds, ['card-a']);
    expect(_targets(saved, 'REFERENCE'), {'other-1'});
    expect(first.referenceFailedIds, ['card-a']);

    await db.execute('DROP TRIGGER block_primary_card_reference');
    final repair = await cards.repairReferences(
      sourceNoteId: 'src-1',
      cardIds: const ['card-a'],
    );
    final repaired = (await service.getNoteById('card-a'))!;
    final source = (await service.getNoteById('src-1'))!;
    expect(repair.keptIds, ['card-a']);
    expect(repair.writtenIds, isEmpty);
    expect(repair.referenceFailedIds, isEmpty);
    expect(repaired.content, saved.content);
    expect(_targets(repaired, 'REFERENCE'), {'other-1', 'src-1'});
    expect(_targets(source, 'REFERENCED_BY'), {'card-a'});
  });
}
