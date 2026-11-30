// ============================================================
// MI-03A · Memos 清单写进本地库
//
// 全部跑在真 SQLite（sqflite_common_ffi，内存库）上：要验的正是
// 「主键能不能复用」「事务失败会不会留半截」「软删会不会被复活」这类
// 只有真库才说得清的事。
//
// 清单本身用内存里构造的 MemosRemoteNote，不碰网络（HTTP 层在 MI-02 验过）。
// ============================================================

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inkpaper/models/memos_import_source.dart';
import 'package:inkpaper/models/memos_remote_note.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/memos_local_importer.dart';
import 'package:inkpaper/services/memos_read_session.dart';
import 'package:inkpaper/services/unified_reference_manager.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const String _baseUrl = 'https://memos.example.com';
const String _accountId = 'u1';

Future<Database> _openMemoryDb() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  return databaseFactory.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: DatabaseService.schemaVersion,
      singleInstance: false,
      onCreate: (db, version) => DatabaseService.createSchema(db),
    ),
  );
}

MemosRemoteNote _remote(
  String id, {
  String content = '',
  DateTime? createdAt,
  DateTime? updatedAt,
  bool pinned = false,
  String visibility = 'PRIVATE',
  String rowStatus = 'NORMAL',
  List<String> tags = const <String>[],
}) =>
    MemosRemoteNote(
      id: id,
      resourceName: 'memos/$id',
      content: content,
      createdAt: createdAt ?? DateTime(2026, 3, 1, 9),
      updatedAt: updatedAt ?? DateTime(2026, 3, 2, 10),
      attachments: const <MemosRemoteAttachment>[],
      pinned: pinned,
      visibility: visibility,
      rowStatus: rowStatus,
      tags: tags,
    );

MemosNotesResult _complete(List<MemosRemoteNote> notes) =>
    MemosNotesComplete(notes);

http.Response _json(Object body, {int status = 200}) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: const <String, String>{
        'content-type': 'application/json; charset=utf-8',
      },
    );

Map<String, dynamic> _memoJson(String id, String content) => <String, dynamic>{
      'name': 'memos/$id',
      'content': content,
      'createTime': '2026-03-01T09:00:00Z',
      'updateTime': '2026-03-02T10:00:00Z',
    };

/// 旧实现（`_safeSegment`）对 [uid] 算出的那一段。
///
/// 留在这里是为了造一个**恰好等于旧清洗结果**的合法 uid：旧实现不是单射，
/// 这种 uid 会和原始 uid 撞成同一个本地 ID。回归用例拿它当靶子。
String _legacySanitizedUid(String uid) {
  final safe = uid.replaceAll(RegExp('[^A-Za-z0-9._-]'), '_');
  final digest = sha1.convert(utf8.encode(uid)).toString().substring(0, 6);
  return '$safe-$digest';
}

void main() {
  late Database db;

  setUp(() async {
    db = await _openMemoryDb();
    DatabaseService.debugOverrideDatabase(db);
  });

  tearDown(() async {
    DatabaseService.debugOverrideDatabase(null);
    await db.close();
  });

  MemosLocalImporter importer() => MemosLocalImporter();

  MemosImportSource source({
    String baseUrl = _baseUrl,
    String accountId = _accountId,
  }) =>
      MemosImportSource(baseUrl: baseUrl, accountId: accountId);

  group('导入身份 — 稳定本地 ID', () {
    test('MIA-01 同来源同 uid 的 ID 稳定，不同来源必然不同', () {
      final a = source();
      final sameAgain = source(baseUrl: '$_baseUrl/', accountId: ' u1 ');
      final otherServer = source(baseUrl: 'https://other.example.com');
      final otherAccount = source(accountId: 'u2');

      expect(a.localIdFor('abc'), sameAgain.localIdFor('abc'));
      expect(a.localIdFor('abc'), isNot(otherServer.localIdFor('abc')));
      expect(a.localIdFor('abc'), isNot(otherAccount.localIdFor('abc')));
      expect(a.localIdFor('abc'), isNot(a.localIdFor('abd')));
    });

    test('MIA-02 本地 ID 带 local_ 前缀，软删不会进远端补交队列', () async {
      final s = source();
      final id = s.localIdFor('abc');

      expect(id.startsWith(MemosImportSource.localIdPrefix), isTrue);
      expect(Note.isLocalId(id), isTrue);
      expect(MemosImportSource.isImportedId(id), isTrue);
      expect(MemosImportSource.isImportedId('local_wr_bm_1'), isFalse);
    });

    test('MIA-03 空账号标识直接拒绝，不产生「匿名来源」指纹', () {
      expect(
        () => MemosImportSource(baseUrl: _baseUrl, accountId: '   '),
        throwsArgumentError,
      );
    });

    test('MIA-27 特殊字符 uid 与「恰好等于旧清洗结果」的合法 uid 不撞 ID', () async {
      final s = source();
      const specialUid = 'a/b';
      // 旧实现把 `a/b` 洗成 `a_b-<6 位哈希>`；这个 uid 本身全是合法字符，
      // 旧实现下原样通过 → 两条不同的远端笔记算出同一个本地 ID。
      final lookalikeUid = _legacySanitizedUid(specialUid);
      expect(lookalikeUid, matches(RegExp(r'^[A-Za-z0-9._-]+$')));
      expect(lookalikeUid, isNot(specialUid));

      expect(s.localIdFor(specialUid), isNot(s.localIdFor(lookalikeUid)));

      final list = _complete(<MemosRemoteNote>[
        _remote(specialUid, content: '带斜杠的 uid'),
        _remote(lookalikeUid, content: '长得像清洗结果的 uid'),
      ]);
      final first = await importer().importNotes(source: s, result: list);
      expect((first as MemosImportCompleted).stats.inserted, 2);

      final notes = await DatabaseService().getNotes();
      expect(notes, hasLength(2));
      expect(
        notes.map((note) => note.content).toSet(),
        <String>{'带斜杠的 uid', '长得像清洗结果的 uid'},
      );

      // 同源重导：两条都被认出来，不会再落一份。
      final again = await importer().importNotes(source: s, result: list);
      final stats = (again as MemosImportCompleted).stats;
      expect(stats.inserted, 0);
      expect(stats.skippedExisting, 2);
      expect(await DatabaseService().getNotes(), hasLength(2));
    });

    test('MIA-28 特殊字符 uid 跨来源仍各自独立', () async {
      final first = source();
      final mirror = source(baseUrl: 'https://mirror.example.com');
      expect(first.localIdFor('a/b'), isNot(mirror.localIdFor('a/b')));

      await importer().importNotes(
        source: first,
        result: _complete(<MemosRemoteNote>[_remote('a/b', content: '第一台')]),
      );
      await importer().importNotes(
        source: mirror,
        result: _complete(<MemosRemoteNote>[_remote('a/b', content: '镜像台')]),
      );

      final notes = await DatabaseService().getNotes();
      expect(notes, hasLength(2));
      expect(
        notes.map((note) => note.content).toSet(),
        <String>{'第一台', '镜像台'},
      );
    });

    test('MIA-29 本地 ID 只含 URL 安全字符，能原样拼进 /note 路径', () {
      final s = source();
      const uid = 'note 文';
      final id = s.localIdFor(uid);

      expect(id, startsWith(MemosImportSource.localIdPrefix));
      // URL 路径里不需要转义的字符：进了路由就不会被 percent 解码改写。
      expect(RegExp(r'^[A-Za-z0-9._~-]+$').hasMatch(id), isTrue);
      expect(id, isNot(contains('%')));
      expect(id, isNot(contains('/')));
      expect(id, isNot(contains(' ')));

      // 原样通过：`Uri` 不改写它，路由也就解不出别的字符串。
      expect(Uri.parse('/note/$id').toString(), '/note/$id');
      expect(Uri.parse('/note/$id').pathSegments.last, id);

      // 同源同 uid 稳定，不同 uid 各自独立（base64url 是单射）。
      expect(source().localIdFor(uid), id);
      expect(s.localIdFor('note 文'), isNot(s.localIdFor('note-文')));
      expect(s.localIdFor(uid), isNot(s.localIdFor(_legacySanitizedUid(uid))));
    });

    test('MIA-30 特殊 UID 的引用映射与双向关系照常', () async {
      final s = source();
      const uidA = 'note 文';
      const uidB = '引用 目标';
      final list = _complete(<MemosRemoteNote>[
        _remote(uidA, content: '看这条 [[memos/$uidB]]'),
        _remote(uidB, content: '被引用的一条'),
      ]);

      final result = await importer().importNotes(source: s, result: list);
      final stats = (result as MemosImportCompleted).stats;
      expect(stats.inserted, 2);
      expect(stats.rewrittenReferences, 1);
      expect(stats.unresolvedReferences, 0);

      final idA = s.localIdFor(uidA);
      final idB = s.localIdFor(uidB);
      final a = await DatabaseService().getNoteById(idA);
      final b = await DatabaseService().getNoteById(idB);
      expect(a!.content, '看这条 [[$idB]]');
      expect(a.relations.single['type'], 'REFERENCE');
      expect(a.relations.single['relatedMemoId'], idB);
      expect(b!.relations.single['type'], 'REFERENCED_BY');
      expect(b.relations.single['memoId'], idA);

      // 同源重导：两条都认得出，引用也不会再被重写一遍。
      final again = await importer().importNotes(source: s, result: list);
      final againStats = (again as MemosImportCompleted).stats;
      expect(againStats.inserted, 0);
      expect(againStats.skippedExisting, 2);
      expect(
        (await DatabaseService().getNoteById(idA))!.content,
        '看这条 [[$idB]]',
      );
    });
  });

  group('重复导入 — 跳过已存在、保留本地状态', () {
    test('MIA-04 第二次导入全部跳过，库里仍是原来那几条', () async {
      final s = source();
      final list = _complete(<MemosRemoteNote>[
        _remote('a', content: '甲'),
        _remote('b', content: '乙'),
      ]);

      final first = await importer().importNotes(source: s, result: list);
      expect(first, isA<MemosImportCompleted>());
      expect((first as MemosImportCompleted).stats.inserted, 2);

      final second = await importer().importNotes(source: s, result: list);
      final stats = (second as MemosImportCompleted).stats;
      expect(stats.inserted, 0);
      expect(stats.skippedExisting, 2);
      expect(stats.hasChanges, isFalse);

      final notes = await DatabaseService().getNotes();
      expect(notes, hasLength(2));
      // ID 是算出来的，所以两轮落在同一行上（复用 notes.id 主键，不靠随机 uuid）。
      expect(
        notes.map((note) => note.id).toSet(),
        <String>{s.localIdFor('a'), s.localIdFor('b')},
      );
    });

    test('MIA-05 本地改过正文、置过顶，再导入不被远端旧内容覆盖', () async {
      final s = source();
      final list = _complete(<MemosRemoteNote>[
        _remote('a', content: '远端原文'),
      ]);
      await importer().importNotes(source: s, result: list);

      final id = s.localIdFor('a');
      final local = await DatabaseService().getNoteById(id);
      await DatabaseService().updateNote(
        local!.copyWith(content: '本地改过', isPinned: true),
      );

      final again = await importer().importNotes(source: s, result: list);
      expect((again as MemosImportCompleted).stats.skippedExisting, 1);

      final after = await DatabaseService().getNoteById(id);
      expect(after!.content, '本地改过');
      expect(after.isPinned, isTrue);
    });

    test('MIA-06 软删过的笔记重复导入仍然是删除状态', () async {
      final s = source();
      final list = _complete(<MemosRemoteNote>[
        _remote('a', content: '会被删掉'),
        _remote('b', content: '留着'),
      ]);
      await importer().importNotes(source: s, result: list);

      final deletedId = s.localIdFor('a');
      await DatabaseService().softDeleteNote(deletedId);
      expect(await DatabaseService().getDeletedNotesCount(), 1);

      await importer().importNotes(source: s, result: list);

      // 软删的行不在 active_notes 视图里，要从「最近删除」那边读。
      final deleted = await DatabaseService().getDeletedNotes();
      expect(deleted.single.id, deletedId);
      expect(deleted.single.rowStatus, 'DELETED');
      expect(deleted.single.deletedAt, isNotNull);
      // 内容也没有被远端原文覆盖（它本来就是原文，但重点是没被"复活"）。
      expect(deleted.single.content, '会被删掉');
      expect(await DatabaseService().getDeletedNotesCount(), 1);
      // 只导入了「留在外面」的那条，回收站里那条没被复制成第二份。
      expect(await DatabaseService().getNotes(), hasLength(1));
      // 本地 ID 带 local_ 前缀，软删不会往远端补交队列里塞东西。
      final pending = await db.query(DatabaseService.tablePendingOperations);
      expect(pending, isEmpty);
    });

    test('MIA-23 本地删掉引用后重导，正文与双向关系都保持本地状态', () async {
      final s = source();
      final list = _complete(<MemosRemoteNote>[
        _remote('a', content: '看这条 [[memos/b]]'),
        _remote('b', content: '被引用的一条'),
      ]);
      await importer().importNotes(source: s, result: list);

      final idA = s.localIdFor('a');
      final idB = s.localIdFor('b');
      final a = await DatabaseService().getNoteById(idA);
      expect(a!.relations, hasLength(1));

      // 模拟用户在本机删掉正文里的引用。走生产路径：编辑保存后由
      // AppProvider._processNoteReferences 调 updateReferencesFromContent，
      // 按正文差异移除双向关系。重建只是维护/修复路径，且保守保留来源不明的
      // 历史关系，不用它来表达「用户删掉了引用」。
      const edited = '看这条（引用已删）';
      await DatabaseService().updateNote(a.copyWith(content: edited));
      UnifiedReferenceManager().initialize(databaseService: DatabaseService());
      await UnifiedReferenceManager().updateReferencesFromContent(idA, edited);

      expect((await DatabaseService().getNoteById(idA))!.relations, isEmpty);
      expect((await DatabaseService().getNoteById(idB))!.relations, isEmpty);

      final again = await importer().importNotes(source: s, result: list);
      final stats = (again as MemosImportCompleted).stats;
      expect(stats.inserted, 0);
      expect(stats.skippedExisting, 2);

      final aAfter = await DatabaseService().getNoteById(idA);
      final bAfter = await DatabaseService().getNoteById(idB);
      expect(aAfter!.content, '看这条（引用已删）');
      expect(aAfter.relations, isEmpty);
      // 关键：目标的入边不能被补回来——否则界面上 B 会显示「被 A 引用」，
      // 而 A 的正文里已经没有这条引用了。
      expect(bAfter!.relations, isEmpty);
    });

    test('MIA-24 已存在的目标仍会收下新笔记的入边，只补不删', () async {
      final s = source();
      // B 先单独导入一次，之后它已经是「本地有、且被用户碰过」的行。
      await importer().importNotes(
        source: s,
        result: _complete(<MemosRemoteNote>[_remote('b', content: '先来的目标')]),
      );
      final idB = s.localIdFor('b');

      final result = await importer().importNotes(
        source: s,
        result: _complete(<MemosRemoteNote>[
          _remote('a', content: '后到的新笔记 [[memos/b]]'),
          _remote('b', content: '先来的目标'),
        ]),
      );
      final stats = (result as MemosImportCompleted).stats;
      expect(stats.inserted, 1);
      expect(stats.skippedExisting, 1);

      final b = await DatabaseService().getNoteById(idB);
      expect(b!.relations, hasLength(1));
      expect(b.relations.single['type'], 'REFERENCED_BY');
      expect(b.relations.single['memoId'], s.localIdFor('a'));
    });
  });

  group('跨来源与同正文', () {
    test('MIA-07 同 UID 的不同来源各存一条', () async {
      final first = source();
      final second = source(baseUrl: 'https://mirror.example.com');

      await importer().importNotes(
        source: first,
        result: _complete(<MemosRemoteNote>[_remote('a', content: '第一台的 a')]),
      );
      await importer().importNotes(
        source: second,
        result: _complete(<MemosRemoteNote>[
          _remote(
            'a',
            content: '第二台的 a',
            createdAt: DateTime(2026, 4, 1, 8),
            updatedAt: DateTime(2026, 4, 1, 8),
          ),
        ]),
      );

      final notes = await DatabaseService().getNotes();
      expect(notes, hasLength(2));
      expect(
        notes.map((note) => note.content).toSet(),
        <String>{'第一台的 a', '第二台的 a'},
      );
      // 两条各自带自己的来源指纹。
      expect(first.localIdFor('a'), isNot(second.localIdFor('a')));
    });

    test('MIA-08 同正文不同 UID 各自保留，不按正文去重', () async {
      final s = source();
      await importer().importNotes(
        source: s,
        result: _complete(<MemosRemoteNote>[
          _remote('a', content: '一模一样的正文'),
          _remote('b', content: '一模一样的正文'),
        ]),
      );

      final notes = await DatabaseService().getNotes();
      expect(notes, hasLength(2));
      expect(notes.every((note) => note.content == '一模一样的正文'), isTrue);
    });
  });

  group('源端回收站', () {
    test('MIA-25 已删记录不入库，指向它的引用保留原文并计为未解析', () async {
      final s = source();
      final result = await importer().importNotes(
        source: s,
        result: _complete(<MemosRemoteNote>[
          _remote('a', content: '指向回收站的 [[memos/gone]]，正常的 [[memos/b]]'),
          _remote('gone', content: '服务端已删', rowStatus: 'DELETED'),
          // 有些网关会把枚举前缀一起下发，按后缀同样认成已删。
          _remote(
            'gone2',
            content: '服务端已删（带前缀）',
            rowStatus: 'ROW_STATUS_DELETED',
          ),
          _remote('b', content: '归档的一条', rowStatus: 'ARCHIVED'),
        ]),
      );

      final stats = (result as MemosImportCompleted).stats;
      expect(stats.inserted, 2);
      expect(stats.skippedDeleted, 2);
      // 已删记录在映射之前就被剔掉了，不算「清单里重复的 uid」。
      expect(stats.skippedDuplicate, 0);

      // 两条已删记录都不在库里——连回收站也没有，用户在本机从没删过它们。
      expect(await DatabaseService().getNoteById(s.localIdFor('gone')), isNull);
      expect(
        await DatabaseService().getNoteById(s.localIdFor('gone2')),
        isNull,
      );
      expect(await DatabaseService().getDeletedNotes(), isEmpty);

      final a = await DatabaseService().getNoteById(s.localIdFor('a'));
      expect(
        a!.content,
        '指向回收站的 [[memos/gone]]，正常的 [[${s.localIdFor('b')}]]',
      );
      // 只有能确认的目标建了关系。
      expect(a.relations, hasLength(1));
      expect(a.relations.single['relatedMemoId'], s.localIdFor('b'));
      expect(stats.unresolvedTargets, contains('memos/gone'));
      expect(stats.unresolvedReferences, 1);

      // 归档语义不变：ARCHIVED 照常导入并保持归档状态。
      expect(
        (await DatabaseService().getNoteById(s.localIdFor('b')))!.rowStatus,
        'ARCHIVED',
      );
    });

    test('MIA-26 清单全是已删记录 → 完成但一条没写', () async {
      final result = await importer().importNotes(
        source: source(),
        result: _complete(<MemosRemoteNote>[
          _remote('gone', content: '已删', rowStatus: 'DELETED'),
          _remote('gone2', content: '也删了', rowStatus: 'DELETED'),
        ]),
      );

      final stats = (result as MemosImportCompleted).stats;
      expect(stats.inserted, 0);
      expect(stats.skippedDeleted, 2);
      expect(stats.hasChanges, isFalse);
      expect(await DatabaseService().getNotes(), isEmpty);
      expect(await DatabaseService().getDeletedNotes(), isEmpty);
    });
  });

  group('批次内引用映射', () {
    test('MIA-09 引用重写成目标笔记的本地 ID，并建立双向关系', () async {
      final s = source();
      await importer().importNotes(
        source: s,
        result: _complete(<MemosRemoteNote>[
          _remote('a', content: '看这条 [[memos/b]]'),
          _remote('b', content: '被引用的一条'),
        ]),
      );

      final idA = s.localIdFor('a');
      final idB = s.localIdFor('b');
      final a = await DatabaseService().getNoteById(idA);
      final b = await DatabaseService().getNoteById(idB);

      expect(a!.content, '看这条 [[$idB]]');
      expect(b!.content, '被引用的一条');

      final aRef = a.relations.single;
      expect(aRef['type'], 'REFERENCE');
      expect(aRef['memoId'], idA);
      expect(aRef['relatedMemoId'], idB);

      final bRef = b.relations.single;
      expect(bRef['type'], 'REFERENCED_BY');
      expect(bRef['memoId'], idA);
      expect(bRef['relatedMemoId'], idB);
    });

    test('MIA-10 映射不到目标的引用原样保留并计数', () async {
      final s = source();
      final result = await importer().importNotes(
        source: s,
        result: _complete(<MemosRemoteNote>[
          _remote('a', content: '在的 [[memos/b]]，不在的 [[memos/zzz]]'),
          _remote('b', content: '目标'),
        ]),
      );

      final stats = (result as MemosImportCompleted).stats;
      expect(stats.rewrittenReferences, 1);
      expect(stats.unresolvedReferences, 1);
      expect(stats.unresolvedTargets, contains('memos/zzz'));

      final a = await DatabaseService().getNoteById(s.localIdFor('a'));
      expect(a!.content, '在的 [[${s.localIdFor('b')}]]，不在的 [[memos/zzz]]');
      // 只有能确认的那条建了关系。
      expect(a.relations, hasLength(1));
    });

    test('MIA-11 二次导入时，目标已存在也补上入边且不重复', () async {
      final s = source();
      await importer().importNotes(
        source: s,
        result: _complete(<MemosRemoteNote>[_remote('b', content: '先来的目标')]),
      );

      final list = _complete(<MemosRemoteNote>[
        _remote('a', content: '后到的引用 [[memos/b]]'),
        _remote('b', content: '先来的目标'),
      ]);
      final firstRun = await importer().importNotes(source: s, result: list);
      final stats = (firstRun as MemosImportCompleted).stats;
      expect(stats.inserted, 1); // 只插了 a
      expect(stats.skippedExisting, 1); // b 之前就有

      final idA = s.localIdFor('a');
      final idB = s.localIdFor('b');
      final b = await DatabaseService().getNoteById(idB);
      expect(b!.relations, hasLength(1));
      expect(b.relations.single['type'], 'REFERENCED_BY');
      expect(b.relations.single['memoId'], idA);

      // 再导一次：入边不该越加越多。
      await importer().importNotes(source: s, result: list);
      final bAgain = await DatabaseService().getNoteById(idB);
      expect(bAgain!.relations, hasLength(1));
    });

    test('MIA-12 自引用不建关系，正文照常重写', () async {
      final s = source();
      final id = s.localIdFor('a');
      await importer().importNotes(
        source: s,
        result: _complete(<MemosRemoteNote>[
          _remote('a', content: '指自己 [[memos/a]]'),
        ]),
      );

      final note = await DatabaseService().getNoteById(id);
      expect(note!.content, '指自己 [[$id]]');
      expect(note.relations, isEmpty);
    });

    test('MIA-13 重写器：前缀、裸 uid、别名、跨行与未命中', () {
      final map = <String, String>{'b': 'local_b', 'c': 'local_c'};

      final withPrefix = MemosReferenceRewriter.rewrite(
        '[[memos/b]] 和 [[c]]',
        map,
      );
      expect(withPrefix.content, '[[local_b]] 和 [[local_c]]');
      expect(withPrefix.rewrittenCount, 2);
      expect(
        withPrefix.resolvedLocalIds.toSet(),
        <String>{'local_b', 'local_c'},
      );

      final withAlias = MemosReferenceRewriter.rewrite(
        '[[memos/b?text=别名]]',
        map,
      );
      expect(withAlias.content, '[[local_b?text=别名]]');

      final missing = MemosReferenceRewriter.rewrite('[[memos/zzz]]', map);
      expect(missing.content, '[[memos/zzz]]');
      expect(missing.unresolvedCount, 1);
      expect(missing.resolvedLocalIds, isEmpty);

      // 不跨行：没闭合的 `[[` 原样留着，不会被吞掉后面的正文。
      final broken = MemosReferenceRewriter.rewrite('断链 [[memos/b\n下一行', map);
      expect(broken.content, '断链 [[memos/b\n下一行');
      expect(broken.rewrittenCount, 0);
    });
  });

  group('清单门禁 — 只有完整清单才写库', () {
    test('MIA-14 部分清单被拒绝，一条都不写', () async {
      final s = source();
      final result = await importer().importNotes(
        source: s,
        result: MemosNotesPartial(
          notes: <MemosRemoteNote>[_remote('a', content: '只有一半')],
          reason: MemosNotesPartialReason.duplicatePageToken,
          detail: '续页令牌重复',
        ),
      );

      expect(result, isA<MemosImportRejected>());
      expect(
        (result as MemosImportRejected).reason,
        MemosImportRejectReason.incompleteList,
      );
      expect(result.detail, contains('duplicatePageToken'));
      expect(await DatabaseService().getNotes(), isEmpty);
    });

    test('MIA-15 清单读取失败被拒绝，一条都不写', () async {
      final result = await importer().importNotes(
        source: source(),
        result: const MemosNotesFailed(
          MemosReadError(MemosReadErrorKind.unauthorized, '令牌失效'),
        ),
      );

      expect(result, isA<MemosImportRejected>());
      expect(
        (result as MemosImportRejected).reason,
        MemosImportRejectReason.failedList,
      );
      expect(await DatabaseService().getNotes(), isEmpty);
    });

    test('MIA-16 确认过的空清单算完成，不算失败', () async {
      final result = await importer().importNotes(
        source: source(),
        result: const MemosNotesEmpty(),
      );

      expect(result, isA<MemosImportCompleted>());
      expect((result as MemosImportCompleted).stats.inserted, 0);
      expect(await DatabaseService().getNotes(), isEmpty);
    });

    test('MIA-17 同一份清单里远端 ID 重复只写一次', () async {
      final s = source();
      final result = await importer().importNotes(
        source: s,
        result: _complete(<MemosRemoteNote>[
          _remote('a', content: '第一次出现'),
          _remote('a', content: '分页边界上又出现一次'),
        ]),
      );

      final stats = (result as MemosImportCompleted).stats;
      expect(stats.inserted, 1);
      expect(stats.skippedDuplicate, 1);

      final notes = await DatabaseService().getNotes();
      expect(notes, hasLength(1));
      expect(notes.single.content, '第一次出现');
    });
  });

  group('写入失败与重试', () {
    test('MIA-18 写库失败不留半截数据，解除后可原样重试', () async {
      final s = source();
      final list = _complete(<MemosRemoteNote>[
        _remote('a', content: '甲'),
        _remote('b', content: '乙'),
      ]);

      // 把连接切成只读：事务里的第一条 INSERT 就会失败。
      await db.execute('PRAGMA query_only = ON');
      final failed = await importer().importNotes(source: s, result: list);
      expect(failed, isA<MemosImportWriteFailed>());
      await db.execute('PRAGMA query_only = OFF');

      // 事务已回滚，库里没有半截数据。
      expect(await DatabaseService().getNotes(), isEmpty);

      final retried = await importer().importNotes(source: s, result: list);
      expect(retried, isA<MemosImportCompleted>());
      expect((retried as MemosImportCompleted).stats.inserted, 2);
      expect(await DatabaseService().getNotes(), hasLength(2));

      // 重试成功之后，引用关系也是完整的（失败那次没有留下残留）。
      final rows = await db.query('notes', columns: <String>['relations']);
      for (final row in rows) {
        expect(jsonDecode(row['relations']! as String), isA<List<dynamic>>());
      }
    });
  });

  group('从只读会话导入', () {
    test('MIA-20 完整清单经会话导入，来源身份取自会话', () async {
      final server = MockClient((request) async {
        switch (request.url.path) {
          case '/api/v1/workspace/profile':
            return _json(<String, dynamic>{'version': 'v0.28.0'});
          case '/api/v1/auth/me':
            return _json(<String, dynamic>{
              'user': <String, dynamic>{'id': 'u1'},
            });
          case '/api/v1/memos':
            return _json(<String, dynamic>{
              'memos': <Map<String, dynamic>>[_memoJson('a', '来自会话')],
            });
        }
        return _json(<String, dynamic>{'error': 'not found'}, status: 404);
      });

      // 地址故意不带协议、带尾斜杠：会话归一后身份才对得上。
      final session = await MemosReadSession.connect(
        serverUrl: 'memos.example.com/',
        accessToken: 'tok-abc',
        client: server,
      );
      addTearDown(session.close);

      final result = await importer().importFromSession(session);
      expect(result, isA<MemosImportCompleted>());
      expect((result as MemosImportCompleted).stats.inserted, 1);

      final expectedId =
          MemosImportSource(baseUrl: _baseUrl, accountId: _accountId)
              .localIdFor('a');
      final note = await DatabaseService().getNoteById(expectedId);
      expect(note, isNotNull);
      expect(note!.content, '来自会话');
    });

    test('MIA-21 会话读到半份清单时不写库', () async {
      final server = MockClient((request) async {
        switch (request.url.path) {
          case '/api/v1/workspace/profile':
            return _json(<String, dynamic>{'version': 'v0.28.0'});
          case '/api/v1/auth/me':
            return _json(<String, dynamic>{
              'user': <String, dynamic>{'id': 'u1'},
            });
          case '/api/v1/memos':
            // 每一页都下发同一个续页令牌：分页不会前进，只能算部分读取。
            return _json(<String, dynamic>{
              'memos': <Map<String, dynamic>>[_memoJson('a', '甲')],
              'nextPageToken': 'p2',
            });
        }
        return _json(<String, dynamic>{'error': 'not found'}, status: 404);
      });

      final session = await MemosReadSession.connect(
        serverUrl: _baseUrl,
        accessToken: 'tok-abc',
        client: server,
      );
      addTearDown(session.close);

      final result = await importer().importFromSession(session);
      expect(result, isA<MemosImportRejected>());
      expect(
        (result as MemosImportRejected).reason,
        MemosImportRejectReason.incompleteList,
      );
      expect(await DatabaseService().getNotes(), isEmpty);
    });
  });

  group('语料版本号', () {
    test('MIA-22 成功写库后自增，失败回滚后不动', () async {
      final s = source();
      final list = _complete(<MemosRemoteNote>[_remote('a', content: '甲')]);

      final beforeFailure = DatabaseService.notesRevision;
      await db.execute('PRAGMA query_only = ON');
      final failed = await importer().importNotes(source: s, result: list);
      expect(failed, isA<MemosImportWriteFailed>());
      await db.execute('PRAGMA query_only = OFF');
      // 回滚了就不该让探索索引失效。
      expect(DatabaseService.notesRevision, beforeFailure);

      final beforeSuccess = DatabaseService.notesRevision;
      await importer().importNotes(source: s, result: list);
      // 导入确实改了 notes 行，随机漫步 / 相关笔记的派生索引必须重建。
      expect(DatabaseService.notesRevision, greaterThan(beforeSuccess));
    });
  });

  group('落库字段', () {
    test('MIA-19 时间、置顶、可见性、归档状态沿用远端值', () async {
      final s = source();
      final createdAt = DateTime(2026, 2, 1, 7, 30);
      final updatedAt = DateTime(2026, 2, 2, 8, 45);
      await importer().importNotes(
        source: s,
        result: _complete(<MemosRemoteNote>[
          _remote(
            'a',
            content: '字段检查 #标签',
            createdAt: createdAt,
            updatedAt: updatedAt,
            pinned: true,
            visibility: 'PUBLIC',
            rowStatus: 'ARCHIVED',
          ),
        ]),
      );

      final note = await DatabaseService().getNoteById(s.localIdFor('a'));
      expect(note!.createdAt, createdAt);
      expect(note.updatedAt, updatedAt);
      expect(note.isPinned, isTrue);
      expect(note.visibility, 'PUBLIC');
      expect(note.rowStatus, 'ARCHIVED');
      expect(note.tags, contains('标签'));
      // 不写 remote_id：同 uid 的两个来源会抢同一列。
      expect(note.remoteId, isNull);
    });
  });
}
