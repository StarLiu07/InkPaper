// ============================================================
// OPT-10 · 笔记引用优先按 ID 查找
//
// 背景：保存一条正文里带 `[[引用]]` 的笔记时，`updateReferencesFromContent`
// 一进来就 `getNotes()` 全表加载，接着对每个引用再各调一次
// `createReference` / `removeReference` —— 那两个内部又是 `getNotes()`。
// 于是一条引用三个笔记的正文，保存一次要把整库读四遍。
//
// 编辑器插入的引用就是 `[[<id>]]`（`note_editor.dart` 的
// `[[${referencedNote.id}]]`），所以这里验证：明确的 ID 走一次批量查，
// 只有按 ID 解析不到的旧式 `[[正文 / 正文前缀]]` 才回落到读全库的兼容路径。
// ============================================================

import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/services/database_service.dart';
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

/// 四个现代笔记（正文里存的是 id 引用）+ 两条旧式正文引用的老笔记。
final List<Note> _samples = [
  _note('n-1', '主笔记，稍后写入 [[n-2]]', DateTime(2026, 11, 1, 9)),
  _note('n-2', '目标 A', DateTime(2026, 11, 2, 9)),
  _note('n-3', '目标 B', DateTime(2026, 11, 3, 9)),
  _note('n-4', '目标 C', DateTime(2026, 11, 4, 9)),
  // 两条同前缀的老笔记：旧式 `[[今天读书笔记]]` 必须落到「按 createdAt 倒序
  // 的第一条」，与改造前的 getNotes() 顺序一致。
  _note('old-1', '今天读书笔记：读了《人类简史》第一章', DateTime(2024, 1, 1, 9)),
  _note('old-2', '今天读书笔记：换一本书接着读', DateTime(2023, 1, 1, 9)),
];

Set<String> _referenceTargets(Note note) => note.relations
    .where((rel) => rel['type'] == 'REFERENCE')
    .map((rel) => rel['relatedMemoId']?.toString() ?? '')
    .toSet();

void main() {
  late Database db;
  late DatabaseService service;
  late List<Note> notified;

  setUp(() async {
    db = await _openTestDb();
    DatabaseService.debugOverrideDatabase(db);
    service = DatabaseService();
    for (final note in _samples) {
      await service.saveNote(note);
    }
    notified = <Note>[];
    UnifiedReferenceManager().initialize(
      databaseService: service,
      onNotesChanged: (notes) => notified.addAll(notes),
    );
    // 播种结束后归零，后面只统计「保存引用」这条路径读了什么。
    DatabaseService.debugFullTableReadCount = 0;
  });

  tearDown(() async {
    UnifiedReferenceManager().initialize(databaseService: service);
    DatabaseService.debugOverrideDatabase(null);
    await db.close();
  });

  /// 把正文写回库（模拟编辑器保存），再跑引用更新。
  Future<bool> saveContent(String noteId, String content) async {
    final note = await service.getNoteById(noteId);
    await service.updateNote(note!.copyWith(content: content));
    return UnifiedReferenceManager().updateReferencesFromContent(
      noteId,
      content,
    );
  }

  test('REF-01 明确的 ID：建立双向关系且不读全库', () async {
    final ok = await saveContent('n-1', '主笔记，引用 [[n-2]]');

    expect(ok, isTrue);
    final source = await service.getNoteById('n-1');
    final target = await service.getNoteById('n-2');
    expect(_referenceTargets(source!), {'n-2'});
    expect(
      target!.relations.any(
        (rel) =>
            rel['type'] == 'REFERENCED_BY' &&
            rel['memoId'] == 'n-1' &&
            rel['relatedMemoId'] == 'n-2',
      ),
      isTrue,
      reason: '反向关系必须一起建好',
    );
    expect(
      DatabaseService.debugFullTableReadCount,
      0,
      reason: 'ID 引用不该触发任何全表读取（改造前是 1 次解析 + 1 次 createReference）',
    );
  });

  test('保存带标题的引用和重命名都保留双向关系', () async {
    expect(await saveContent('n-1', '[[n-2?text=First%20title]]'), isTrue);
    expect(
      await saveContent('n-1', '[[n-2?text=Renamed%20%26%20edited]]'),
      isTrue,
    );
    final source = (await service.getNoteById('n-1'))!;
    final target = (await service.getNoteById('n-2'))!;
    expect(_referenceTargets(source), {'n-2'});
    expect(
      target.relations
          .where((relation) => relation['type'] == 'REFERENCED_BY')
          .single['memoId'],
      'n-1',
    );
    expect(DatabaseService.debugFullTableReadCount, 0);
  });

  test('REF-02 三个 ID 引用：一次批量查解决，仍然不读全库', () async {
    final ok = await saveContent('n-1', '引用 [[n-2]] [[n-3]] [[n-4]]');

    expect(ok, isTrue);
    final source = await service.getNoteById('n-1');
    expect(_referenceTargets(source!), {'n-2', 'n-3', 'n-4'});
    expect(
      DatabaseService.debugFullTableReadCount,
      0,
      reason: '改造前这里是 4 次 getNotes()（解析 1 次 + 每个引用 1 次）',
    );
  });

  test('REF-03 getNotesByIds 按 900 分批，超过 SQLite 变量上限也不炸', () async {
    final ids = <String>[
      'n-2',
      'n-4',
      for (var i = 0; i < 1200; i++) 'missing-$i',
    ];
    final notes = await service.getNotesByIds(ids);
    expect(notes.map((note) => note.id).toSet(), {'n-2', 'n-4'});
  });

  test('REF-04 移除最后一个引用：双向关系一起清掉', () async {
    await saveContent('n-1', '主笔记，引用 [[n-2]]');
    expect(_referenceTargets((await service.getNoteById('n-1'))!), {'n-2'});

    final ok = await saveContent('n-1', '主笔记，引用改成了纯文字');

    expect(ok, isTrue);
    final source = await service.getNoteById('n-1');
    final target = await service.getNoteById('n-2');
    expect(_referenceTargets(source!), isEmpty);
    expect(
      target!.relations.where((rel) => rel['type'] == 'REFERENCED_BY'),
      isEmpty,
    );
    expect(DatabaseService.debugFullTableReadCount, 0);
  });

  test('REF-05 历史正文前缀：解析不到 ID 才读一次全库', () async {
    final ok = await saveContent('n-1', '看到 [[今天读书笔记]] 想起了旧文');

    expect(ok, isTrue);
    final source = await service.getNoteById('n-1');
    expect(
      _referenceTargets(source!),
      {'old-1'},
      reason: '同前缀取 getNotes() 顺序（createdAt DESC）的第一条，与改造前一致',
    );
    expect(
      DatabaseService.debugFullTableReadCount,
      1,
      reason: '兼容路径只读一次全库，不是每个引用读一次',
    );
  });

  test('REF-06 ID 与历史引用混合：ID 走批量，剩下一条回落兼容路径', () async {
    final ok = await saveContent(
      'n-1',
      '引用 [[n-3]] 和旧文 [[今天读书笔记：换一本书接着读]]',
    );

    expect(ok, isTrue);
    final source = await service.getNoteById('n-1');
    expect(_referenceTargets(source!), {'n-3', 'old-2'});
    expect(DatabaseService.debugFullTableReadCount, 1);
  });

  test('REF-07 目标被软删：引用不建立，也不留半条关系', () async {
    await service.softDeleteNote('n-2');

    final ok = await saveContent('n-1', '引用一下 [[n-2]]');

    expect(ok, isTrue);
    final source = await service.getNoteById('n-1');
    expect(_referenceTargets(source!), isEmpty);
  });

  test('REF-08 回调只带受影响的笔记，不是整库', () async {
    await saveContent('n-1', '引用 [[n-2]] [[n-3]]');

    final ids = notified.map((note) => note.id).toSet();
    expect(ids, {'n-1', 'n-2', 'n-3'});
    expect(
      ids.length,
      lessThan(_samples.length),
      reason: '回调语义是「改了哪条给哪条」，传整表会让分页列表被整体替换',
    );
  });

  /// 造一批「分页之后根本不在首页缓存里」的笔记。
  Future<void> seedBulk(int count) async {
    for (var i = 0; i < count; i++) {
      final created = DateTime(2025, 6).add(Duration(minutes: i));
      final content = i == 5 ? '最老的一条，引用 [[n-2]]' : '批量笔记 $i';
      await service.saveNote(_note('bulk-$i', content, created));
    }
  }

  test('REF-09 按库重建：首页缓存之外的老笔记也能建起引用', () async {
    await seedBulk(120);

    final rebuilt = await UnifiedReferenceManager().rebuildAllFromDatabase();

    // n-1 的样本正文本来就带 [[n-2]]，加上 bulk-115。
    expect(rebuilt, 2);
    final deep = await service.getNoteById('bulk-5');
    expect(_referenceTargets(deep!), {'n-2'});
    final target = await service.getNoteById('n-2');
    expect(
      target!.relations.any(
        (rel) =>
            rel['type'] == 'REFERENCED_BY' &&
            rel['memoId'] == 'bulk-5' &&
            rel['relatedMemoId'] == 'n-2',
      ),
      isTrue,
      reason: 'bulk-5 是最老的一条，首页 50 条缓存里根本没有它（旧实现只遍历缓存）',
    );
  });

  test('REF-10 端点已不存在的旧关系被清掉（双向）', () async {
    // 明确的无效样本：关系指向的笔记根本不在活动笔记里。
    await service.saveNote(
      Note(
        id: 'stale-1',
        content: '这条正文没有任何引用',
        createdAt: DateTime(2025, 2),
        updatedAt: DateTime(2025, 2),
        relations: [
          {
            'type': 'REFERENCE',
            'memoId': 'stale-1',
            'relatedMemoId': 'gone-1',
          },
          {
            'type': 'REFERENCED_BY',
            'memoId': 'gone-2',
            'relatedMemoId': 'stale-1',
          },
          // 两端都还在的那条要留着，只清掉上面两条。
          {
            'type': 'REFERENCE',
            'memoId': 'stale-1',
            'relatedMemoId': 'n-2',
          },
        ],
      ),
    );

    await UnifiedReferenceManager().rebuildAllFromDatabase();

    final stale = await service.getNoteById('stale-1');
    expect(
      stale!.relations
          .where(
            (rel) =>
                rel['relatedMemoId'] == 'gone-1' || rel['memoId'] == 'gone-2',
          )
          .toList(),
      isEmpty,
      reason: '端点已不存在的关系统一清掉',
    );
    expect(
      _referenceTargets(stale),
      {'n-2'},
      reason: '两端都还在的历史关系不该被顺手删掉',
    );
  });

  test('REF-11 重建后双向一致，没有孤儿关系', () async {
    await service.saveNote(_note('cyc-a', '甲 [[cyc-b]]', DateTime(2025, 3)));
    await service.saveNote(_note('cyc-b', '乙 [[cyc-c]]', DateTime(2025, 3, 2)));
    await service.saveNote(_note('cyc-c', '丙 [[cyc-a]]', DateTime(2025, 3, 3)));

    await UnifiedReferenceManager().rebuildAllFromDatabase();

    final all = await service.getNotes();
    final references = <String>{};
    final backlinks = <String>{};
    for (final note in all) {
      for (final rel in note.relations) {
        final key = '${rel['memoId']}->${rel['relatedMemoId']}';
        if (rel['type'] == 'REFERENCE') {
          references.add(key);
        } else if (rel['type'] == 'REFERENCED_BY') {
          backlinks.add(key);
        }
      }
    }
    expect(references, containsAll(['cyc-a->cyc-b', 'cyc-b->cyc-c']));
    expect(backlinks, references, reason: '每条引用都要有对应的反向关系');

    final a = await service.getNoteById('cyc-a');
    expect(
      a!.relations.where((rel) => rel['type'] == 'REFERENCE').length,
      1,
    );
    expect(
      a.relations.where((rel) => rel['type'] == 'REFERENCED_BY').length,
      1,
    );
  });

  test('REF-12 重建是幂等的：第二次不再写库', () async {
    await UnifiedReferenceManager().rebuildAllFromDatabase();
    final firstPass = (await service.getNotes())
        .map((note) => '${note.id}:${note.relations.length}')
        .toList();
    final revision = DatabaseService.notesRevision;

    await UnifiedReferenceManager().rebuildAllFromDatabase();

    expect(
      (await service.getNotes())
          .map((note) => '${note.id}:${note.relations.length}')
          .toList(),
      firstPass,
    );
    expect(
      DatabaseService.notesRevision,
      revision,
      reason: '结果没变就不该再批量写一遍（写库会自增 notesRevision）',
    );
  });

  test('REF-13 有效单侧历史关系保守保留，元数据原样不动', () async {
    // 正文里没有引用、镜像也不存在，但两端笔记都还在：来源不明，保守保留。
    const createdAt = '2024-05-06T07:08:09.000';
    await service.saveNote(
      Note(
        id: 'legacy-1',
        content: '正文里早就没有引用了',
        createdAt: DateTime(2025, 4),
        updatedAt: DateTime(2025, 4),
        relations: [
          {
            'type': 'REFERENCE',
            'memoId': 'legacy-1',
            'relatedMemoId': 'n-3',
            'synced': true,
            'createdAt': createdAt,
          },
        ],
      ),
    );

    await UnifiedReferenceManager().rebuildAllFromDatabase();

    final legacy = await service.getNoteById('legacy-1');
    final relation = legacy!.relations
        .where((rel) => rel['relatedMemoId'] == 'n-3')
        .toList();
    expect(relation, hasLength(1), reason: '来源不明的有效关系不能被正文重建清掉');
    expect(relation.single['synced'], isTrue, reason: '同步标记要保留原值');
    expect(
      relation.single['createdAt'],
      createdAt,
      reason: '已有关系的时间戳不该被重写成重建时刻',
    );
  });

  test('REF-14 重建期间改正文：只写 relations，正文与其它字段保持库里当前值', () async {
    await service.saveNote(_note('busy-1', '初始正文 [[n-2]]', DateTime(2025, 5)));
    await service.saveNote(_note('busy-2', '初始正文', DateTime(2025, 5, 2)));

    // 模拟扫描之后、提交之前用户又改了一次正文与标签。
    UnifiedReferenceManager.debugAfterScanBeforeCommit = () async {
      await service.updateNote(
        (await service.getNoteById('busy-1'))!.copyWith(
          content: '用户刚改过的正文 [[n-3]]',
          tags: ['刚打的标签'],
          isPinned: true,
        ),
      );
    };
    addTearDown(
      () => UnifiedReferenceManager.debugAfterScanBeforeCommit = null,
    );

    await UnifiedReferenceManager().rebuildAllFromDatabase();

    final busy = await service.getNoteById('busy-1');
    expect(busy!.content, '用户刚改过的正文 [[n-3]]', reason: '正文不能被扫描时的快照覆盖');
    expect(busy.tags, ['刚打的标签'], reason: '标签不能被扫描时的快照覆盖');
    expect(busy.isPinned, isTrue, reason: '置顶不能被扫描时的快照覆盖');
    expect(
      _referenceTargets(busy),
      {'n-3'},
      reason: '关系按提交时的正文重算，不能补出已经删掉的 [[n-2]]',
    );
  });

  test('REF-15 扫描看到 A→B，提交前删掉正文引用：不补出过期关系', () async {
    await service.saveNote(_note('a-1', '甲的正文 [[b-1]]', DateTime(2025, 6)));
    await service.saveNote(_note('b-1', '乙的正文', DateTime(2025, 6, 2)));

    UnifiedReferenceManager.debugAfterScanBeforeCommit = () async {
      await service.updateNote(
        (await service.getNoteById('a-1'))!.copyWith(content: '甲的正文，引用已删'),
      );
    };
    addTearDown(
      () => UnifiedReferenceManager.debugAfterScanBeforeCommit = null,
    );

    await UnifiedReferenceManager().rebuildAllFromDatabase();

    final a = await service.getNoteById('a-1');
    final b = await service.getNoteById('b-1');
    expect(_referenceTargets(a!), isEmpty, reason: '过期引用不能补出来');
    expect(
      b!.relations.where((rel) => rel['memoId'] == 'a-1').toList(),
      isEmpty,
      reason: '目标侧也不能留反向关系',
    );
  });

  test('REF-16 关系集合变化时，未变的那几条保留原时间戳与同步标记', () async {
    const keptAt = '2023-09-09T09:09:09.000';
    await service.saveNote(
      Note(
        id: 'mix-1',
        content: '正文只引用了 [[n-3]]',
        createdAt: DateTime(2025, 7),
        updatedAt: DateTime(2025, 7),
        relations: [
          {
            'type': 'REFERENCE',
            'memoId': 'mix-1',
            'relatedMemoId': 'n-3',
            'synced': true,
            'createdAt': keptAt,
          },
        ],
      ),
    );

    await UnifiedReferenceManager().rebuildAllFromDatabase();

    final mixed = await service.getNoteById('mix-1');
    final kept =
        mixed!.relations.where((rel) => rel['relatedMemoId'] == 'n-3').toList();
    expect(kept, hasLength(1));
    expect(kept.single['synced'], isTrue, reason: '仍然有效的关系不该被标回未同步');
    expect(kept.single['createdAt'], keptAt, reason: '仍然有效的关系不该换时间戳');
  });

  test('REF-17 只有结构化关系、正文没有引用的笔记，重建后关系保留', () async {
    await service.saveNote(
      Note(
        id: 'struct-1',
        content: '导入进来的笔记，正文没有双链',
        createdAt: DateTime(2025, 8),
        updatedAt: DateTime(2025, 8),
        relations: [
          {
            'type': 'REFERENCE',
            'memoId': 'struct-1',
            'relatedMemoId': 'n-4',
            'synced': false,
            'createdAt': '2024-02-02T02:02:02.000',
          },
        ],
      ),
    );

    await UnifiedReferenceManager().rebuildAllFromDatabase();

    final structured = await service.getNoteById('struct-1');
    expect(
      _referenceTargets(structured!),
      {'n-4'},
      reason: '同步/导入写入的结构化关系不能被正文重建抹掉',
    );
  });

  test('REF-18 已有关系全部有效时，第二次重建不写库也不动修订号', () async {
    await service.saveNote(_note('idem-1', '引用 [[n-2]]', DateTime(2025, 9)));
    await UnifiedReferenceManager().rebuildAllFromDatabase();
    final snapshot = (await service.getNotes())
        .map((note) => '${note.id}:${note.relations.length}')
        .toList();
    final revision = DatabaseService.notesRevision;

    await UnifiedReferenceManager().rebuildAllFromDatabase();

    expect(
      (await service.getNotes())
          .map((note) => '${note.id}:${note.relations.length}')
          .toList(),
      snapshot,
    );
    expect(DatabaseService.notesRevision, revision, reason: '没有实际变化就不该写库');
  });

  test('REF-19 成对的结构化引用两侧与全部元数据都原样保留', () async {
    // 导入器写入的一对镜像：两端都在活动笔记里，正文却都没有双链。
    // 以前「镜像成对 + 正文没引用」会被当成过期关系成对删掉；现在单侧和成对
    // 一视同仁，来源不明但两端有效就保留。
    const createdAt = '2024-03-04T05:06:07.000';
    await service.saveNote(
      Note(
        id: 'pair-a',
        content: '导入进来的笔记 A，正文没有双链',
        createdAt: DateTime(2025, 10),
        updatedAt: DateTime(2025, 10),
        relations: [
          {
            'type': 'REFERENCE',
            'memoId': 'pair-a',
            'relatedMemoId': 'pair-b',
            'synced': true,
            'createdAt': createdAt,
          },
        ],
      ),
    );
    await service.saveNote(
      Note(
        id: 'pair-b',
        content: '导入进来的笔记 B，正文没有双链',
        createdAt: DateTime(2025, 10, 2),
        updatedAt: DateTime(2025, 10, 2),
        relations: [
          {
            'type': 'REFERENCED_BY',
            'memoId': 'pair-a',
            'relatedMemoId': 'pair-b',
            'synced': true,
            'createdAt': createdAt,
          },
        ],
      ),
    );

    await UnifiedReferenceManager().rebuildAllFromDatabase();

    final a = await service.getNoteById('pair-a');
    final b = await service.getNoteById('pair-b');
    expect(
      a!.relations,
      [
        {
          'type': 'REFERENCE',
          'memoId': 'pair-a',
          'relatedMemoId': 'pair-b',
          'synced': true,
          'createdAt': createdAt,
        },
      ],
      reason: '成对关系的出边侧连同时间戳与同步标记一起保留',
    );
    expect(
      b!.relations,
      [
        {
          'type': 'REFERENCED_BY',
          'memoId': 'pair-a',
          'relatedMemoId': 'pair-b',
          'synced': true,
          'createdAt': createdAt,
        },
      ],
      reason: '成对关系的入边侧同样原样保留',
    );
  });

  test('REF-20 事务里第二条更新抛错时整批回滚，关系与修订号都不变', () async {
    // 两条都需要补关系。getActiveNotesInExecutor 按 createdAt 倒序，
    // 所以 boom-2（较新）先写成功，boom-1 第二笔被触发器打断。
    await service.saveNote(
      Note(
        id: 'boom-1',
        content: '正文引用 [[n-2]]',
        createdAt: DateTime(2025, 12),
        updatedAt: DateTime(2025, 12),
      ),
    );
    await service.saveNote(
      Note(
        id: 'boom-2',
        content: '正文引用 [[n-3]]',
        createdAt: DateTime(2025, 12, 2),
        updatedAt: DateTime(2025, 12, 2),
      ),
    );
    final revision = DatabaseService.notesRevision;

    // 让 SQLite 在写 boom-1 时抛错，验证整批一起回滚。
    await db.execute('''
      CREATE TRIGGER boom_on_second_update
      BEFORE UPDATE ON notes
      WHEN NEW.id = 'boom-1'
      BEGIN
        SELECT RAISE(ABORT, 'simulated disk full');
      END;
    ''');

    await expectLater(
      UnifiedReferenceManager().rebuildAllFromDatabase(),
      throwsA(anything),
      reason: '第二条更新抛错时异常要往上抛，不能悄悄吞掉',
    );

    expect(
      (await service.getNoteById('boom-1'))!.relations,
      isEmpty,
      reason: '抛错那条的关系不能半改',
    );
    expect(
      (await service.getNoteById('boom-2'))!.relations,
      isEmpty,
      reason: '同批先写成功的那条也要跟着回滚',
    );
    expect(
      DatabaseService.notesRevision,
      revision,
      reason: '事务没提交成功就不该让语料版本号前进',
    );
  });
}
