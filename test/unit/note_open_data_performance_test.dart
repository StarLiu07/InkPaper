// ============================================================
// 打开即整库的页面：随机回顾 / 「有图片」画册
//
// 这两个页面以前都在打开时把整个库构造成完整 Note（3 个本地 DateTime +
// resourceList / relations 两段 JSON），随机回顾只为抽 5 张、画册随后还要
// 再扫一遍图片路径。这里用一份大合成库给两条窄列路径上闸：
//
// - 候选查询不得回退到 getNotes()（debugFullTableReadCount 必须为 0）；
// - 候选解码每行只解析选择需要的 displayTime，且不经过 Note.fromMap；
//   只有抽中的少数几个才允许完整 Note.fromMap（debugDateTimeParseCount
//   只随这 3 × 抽取数增长）。
//
// 计数是确定性的，耗时只打印不设阈值，避免 CI 上因机器抖动变红。
//
// 侧边栏一打开就同时要「全量快照」和「统计数据」：`loadAllNotesSnapshot()`
// 与 `ensureStatisticsNotesLoaded()` 以前各读一次整库。这里用真 SQLite 数
// `debugFullTableReadCount`，锁住「同一语料版本下两条入口合并成一次读取、
// 热打开零额外读取、写库后重新读」。
// ============================================================

import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/note_media_filter.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/random_review_selector_service.dart';
import 'package:inkpaper/utils/memos_content_helper.dart';
import 'package:inkpaper/utils/tag_utils.dart' as tag_utils;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const int _noteCount = 600;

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

/// 侧边栏统计/决策角标用的小合成库：1 条归档、1 条软删、其余正常。
Note _sidebarNote(
  String id, {
  String rowStatus = 'NORMAL',
  DateTime? createdAt,
}) {
  final created = createdAt ?? DateTime(2026, 12, 1, 9);
  return Note(
    id: id,
    content: '正文 $id',
    createdAt: created,
    updatedAt: created,
    rowStatus: rowStatus,
  );
}

/// 可编排的整库读取替身：只实现 `getNotes`，其余方法一旦被调用就报错。
class _ScriptedNotesDatabase implements DatabaseService {
  _ScriptedNotesDatabase(this._responses);

  final List<Future<List<Note>> Function()> _responses;
  int getNotesCalls = 0;

  @override
  Future<List<Note>> getNotes() {
    final index = getNotesCalls++;
    final slot = index < _responses.length ? index : _responses.length - 1;
    return _responses[slot]();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Note _syntheticNote(int index) {
  final created = DateTime(2026, 12, 31, 23, 59)
      .subtract(Duration(hours: index, minutes: index % 60));
  final isImage = index % 5 == 0;
  final isVideo = index % 7 == 0;
  final resource = index % 6 == 0
      ? <Map<String, dynamic>>[
          {
            'uid': 'res-$index',
            'type': index % 12 == 0 ? 'video/mp4' : 'image/png',
            'name': 'resources/res-$index',
          },
        ]
      : const <Map<String, dynamic>>[];
  final buffer = StringBuffer('第 $index 条笔记 #tag${index % 9}');
  if (isImage) {
    buffer.write('\n\n![图片](file:///cache/$index.jpg)');
  }
  if (isVideo) {
    buffer.write('\n\n![视频](file:///cache/$index.mp4)');
  }
  // 显式 displayTime（带微秒）覆盖一部分行：回顾的窗口比较必须用它而不是
  // createdAt，候选路径不能把两者混掉。
  final displayTime = index % 4 == 0
      ? created.add(Duration(minutes: index % 30, microseconds: 123456))
      : null;
  final rowStatus = index % 10 == 0
      ? 'ARCHIVED'
      : index % 13 == 0
          ? 'DELETED'
          : 'NORMAL';
  return Note(
    id: 'n$index',
    content: buffer.toString(),
    createdAt: created,
    updatedAt: created.add(const Duration(minutes: 1)),
    displayTime: displayTime,
    // 每条笔记都带存储标签，且与正文 # 标签相互独立：这样选中的
    // `tag5` + `stored1` 在 NORMAL 行里仍留有 30+ 条真实候选，
    // 抽签不会因为「双标签交集为空」合法退回全池。
    tags: ['stored${index % 2}'],
    resourceList: resource,
    rowStatus: rowStatus,
  );
}

void main() {
  late Database db;
  late DatabaseService service;

  setUp(() async {
    db = await _openTestDb();
    DatabaseService.debugOverrideDatabase(db);
    service = DatabaseService();
    await db.transaction((txn) async {
      for (var i = 0; i < _noteCount; i++) {
        await DatabaseService.upsertNote(txn, _syntheticNote(i));
      }
    });
  });

  tearDown(() async {
    DatabaseService.debugOverrideDatabase(null);
    await db.close();
  });

  group('随机回顾窄列候选', () {
    test('只返回未归档、未软删的笔记，并保留显式 displayTime 的时区/微秒', () async {
      final candidates = await service.getRandomReviewCandidates(
        includeTagFields: true,
      );

      final expectedIds = <String>{
        for (var i = 0; i < _noteCount; i++)
          if (i % 10 != 0 && i % 13 != 0) 'n$i',
      };
      expect(candidates.map((candidate) => candidate.id).toSet(), expectedIds);
      expect(
        candidates.where((candidate) => candidate.id == 'n10'),
        isEmpty,
        reason: '归档笔记不能进入回顾',
      );
      expect(
        candidates.where((candidate) => candidate.id == 'n13'),
        isEmpty,
        reason: '软删笔记不能进入回顾',
      );

      final explicit = candidates.firstWhere(
        (candidate) => candidate.id == 'n4',
      );
      final stored = await db.query(
        'notes',
        columns: ['displayTime'],
        where: 'id = ?',
        whereArgs: ['n4'],
      );
      expect(
        explicit.displayTime.microsecondsSinceEpoch,
        DateTime.parse(stored.single['displayTime']! as String)
            .microsecondsSinceEpoch,
        reason: '显式 displayTime 必须原样进入候选，不能退回 createdAt',
      );
    });

    test('未开标签筛选时不装载正文与 tags', () async {
      final candidates = await service.getRandomReviewCandidates();
      expect(candidates, isNotEmpty);
      expect(
        candidates.every((candidate) => candidate.content == null),
        isTrue,
        reason: '整库正文只在标签筛选时才需要搬出来',
      );
      expect(
        candidates.every((candidate) => candidate.tags.isEmpty),
        isTrue,
      );
    });

    test('标签筛选按存储标签 ∪ 正文标签抽签', () async {
      const selectedTags = <String>{'tag5', 'stored1'};
      final candidates = await service.getRandomReviewCandidates(
        includeTagFields: true,
      );

      // fixture 必须留下足够多的**真实**双标签候选：若这里不足一批，
      // 选择器会合法退回全池，下面的包含断言就分不清「命中」与「回退」。
      final eligibleIds = <String>{};
      for (var i = 0; i < _noteCount; i++) {
        final note = _syntheticNote(i);
        if (note.rowStatus != 'NORMAL') {
          continue;
        }
        final tags = <String>{
          ...note.tags,
          ...tag_utils.extractTagsFromContent(note.content),
        };
        if (tags.containsAll(selectedTags)) {
          eligibleIds.add(note.id);
        }
      }
      expect(eligibleIds.length, greaterThanOrEqualTo(25));

      final picked =
          RandomReviewSelectorService.selectWhere<RandomReviewCandidate>(
        notes: candidates,
        idOf: (candidate) => candidate.id,
        displayTimeOf: (candidate) => candidate.displayTime,
        contentOf: (candidate) => candidate.content ?? '',
        tagsOf: (candidate) => candidate.tags,
        hasTagsOf: (candidate) => candidate.hasTags,
        reviewCount: 25,
        selectedTags: selectedTags,
        random: Random(1),
      );

      expect(picked, hasLength(25));
      expect(
        picked.map((candidate) => candidate.id).toSet().difference(eligibleIds),
        isEmpty,
        reason: '抽中的每条都必须来自真实候选，不能是回退全池的任意笔记',
      );

      final both = candidates.firstWhere(
        (candidate) => candidate.id == 'n5',
      );
      expect(both.tags, containsAll(selectedTags));
      expect(
        both.content,
        isNull,
        reason: '正文标签已在候选解码时并入 tags，正文不再跨 isolate 回传',
      );
    });

    test('换批排除与小池回退', () async {
      final candidates = await service.getRandomReviewCandidates();
      final first =
          RandomReviewSelectorService.selectWhere<RandomReviewCandidate>(
        notes: candidates,
        idOf: (candidate) => candidate.id,
        displayTimeOf: (candidate) => candidate.displayTime,
        contentOf: (candidate) => candidate.content ?? '',
        tagsOf: (candidate) => candidate.tags,
        hasTagsOf: (candidate) => candidate.hasTags,
        reviewCount: 5,
        random: Random(10),
      );
      final firstIds = first.map((candidate) => candidate.id).toSet();

      final second =
          RandomReviewSelectorService.selectWhere<RandomReviewCandidate>(
        notes: candidates,
        idOf: (candidate) => candidate.id,
        displayTimeOf: (candidate) => candidate.displayTime,
        contentOf: (candidate) => candidate.content ?? '',
        tagsOf: (candidate) => candidate.tags,
        hasTagsOf: (candidate) => candidate.hasTags,
        reviewCount: 5,
        excludeIds: firstIds,
        random: Random(11),
      );
      expect(
        second.map((candidate) => candidate.id).toSet().intersection(firstIds),
        isEmpty,
        reason: '换一批不能和上一批重复',
      );

      final allIds = candidates.map((candidate) => candidate.id).toSet();
      final fallback =
          RandomReviewSelectorService.selectWhere<RandomReviewCandidate>(
        notes: candidates,
        idOf: (candidate) => candidate.id,
        displayTimeOf: (candidate) => candidate.displayTime,
        contentOf: (candidate) => candidate.content ?? '',
        tagsOf: (candidate) => candidate.tags,
        hasTagsOf: (candidate) => candidate.hasTags,
        reviewCount: 5,
        excludeIds: allIds,
        random: Random(12),
      );
      expect(fallback, hasLength(5), reason: '全部排除后要退回原池');
    });

    test('整库完整对象解码回归门禁：0 次全表读取，解析数只随抽取数增长', () async {
      DatabaseService.debugRandomReviewCandidateQueryCount = 0;
      DatabaseService.debugRandomReviewCandidateRowDecodeCount = 0;
      DatabaseService.debugFullTableReadCount = 0;
      Note.debugDateTimeParseCount = 0;

      final candidates = await service.getRandomReviewCandidates();
      final picked =
          RandomReviewSelectorService.selectWhere<RandomReviewCandidate>(
        notes: candidates,
        idOf: (candidate) => candidate.id,
        displayTimeOf: (candidate) => candidate.displayTime,
        contentOf: (candidate) => candidate.content ?? '',
        tagsOf: (candidate) => candidate.tags,
        hasTagsOf: (candidate) => candidate.hasTags,
        reviewCount: 5,
        random: Random(21),
      );
      final hydrated = await service.getNotesByIds(
        picked.map((candidate) => candidate.id),
      );

      expect(DatabaseService.debugRandomReviewCandidateQueryCount, 1);
      expect(
        DatabaseService.debugRandomReviewCandidateRowDecodeCount,
        candidates.length,
        reason: '每行只解码一次窄列候选',
      );
      expect(
        DatabaseService.debugFullTableReadCount,
        0,
        reason: '回顾不得再走 getNotes() 整库构造 Note',
      );
      expect(hydrated, hasLength(5));
      expect(
        Note.debugDateTimeParseCount,
        hydrated.length * 3,
        reason: '只有抽中的 5 条走完整 Note.fromMap（createdAt/updatedAt/'
            'displayTime 共 3 次）；整库解码会变成 3 × 行数',
      );
      expect(
        Note.debugDateTimeParseCount,
        lessThan(_noteCount * 3),
        reason: '整库完整解码会是 3 × 行数，这条上限能抓住回退',
      );
    });

    test('无标签行在 SQL 预筛与解码两层都被排除', () async {
      final tagDb = await _openTestDb();
      addTearDown(() async {
        DatabaseService.debugOverrideDatabase(null);
        await tagDb.close();
      });
      DatabaseService.debugOverrideDatabase(tagDb);
      final taggedService = DatabaseService();

      final now = DateTime(2026, 12, 10, 9);
      Future<void> insertRow(String id, String content, String? tags) =>
          tagDb.insert('notes', <String, Object?>{
            'id': id,
            'content': content,
            'createdAt': now.toIso8601String(),
            'updatedAt': now.toIso8601String(),
            'tags': tags,
          });

      await insertRow('plain', '纯文本没有标签', null);
      await insertRow('heading', '## 二级标题', '');
      await insertRow('url', 'https://example.com/#section', null);
      await insertRow('blank-tags', '标签只有空白或逗号', ' , , ');
      await insertRow('stored-tag', '只有存储标签', '读书');
      await insertRow('content-tag', '只有正文 #随笔', null);

      final narrow = await taggedService.getRandomReviewCandidates();
      expect(
        narrow.map((candidate) => candidate.id).toSet(),
        <String>{'stored-tag', 'content-tag'},
        reason: '纯文本 / ## 标题 / URL # / 空白 tags 都不能进入回顾候选',
      );
      expect(
        narrow.every(
          (candidate) =>
              candidate.content == null &&
              candidate.tags.isEmpty &&
              candidate.hasTags,
        ),
        isTrue,
        reason: '未开标签筛选时不搬运正文与 tags，但要带上 hasTags',
      );

      final tagged = await taggedService.getRandomReviewCandidates(
        includeTagFields: true,
      );
      expect(
        tagged.map((candidate) => candidate.id).toSet(),
        <String>{'stored-tag', 'content-tag'},
      );
      final stored = tagged.firstWhere(
        (candidate) => candidate.id == 'stored-tag',
      );
      expect(stored.tags, <String>['读书']);
      expect(stored.content, isNull);
      expect(stored.hasTags, isTrue);
      final contentTag = tagged.firstWhere(
        (candidate) => candidate.id == 'content-tag',
      );
      expect(contentTag.tags, <String>['随笔']);
      expect(contentTag.content, isNull);
      expect(contentTag.hasTags, isTrue);
    });
  });

  group('侧边栏：统计与全量快照共用一次整库读取', () {
    late Database sidebarDb;
    late AppProvider provider;

    setUp(() async {
      sidebarDb = await _openTestDb();
      DatabaseService.debugOverrideDatabase(sidebarDb);
      await DatabaseService.upsertNote(
        sidebarDb,
        _sidebarNote('n-new', createdAt: DateTime(2026, 12, 3, 9)),
      );
      await DatabaseService.upsertNote(
        sidebarDb,
        _sidebarNote('n-mid', createdAt: DateTime(2026, 12, 2, 9)),
      );
      await DatabaseService.upsertNote(
        sidebarDb,
        _sidebarNote(
          'n-archived',
          createdAt: DateTime(2026, 12, 1, 9),
          rowStatus: 'ARCHIVED',
        ),
      );
      await DatabaseService.upsertNote(
        sidebarDb,
        _sidebarNote('n-old', createdAt: DateTime(2026, 11, 30, 9)),
      );
      await DatabaseService.upsertNote(
        sidebarDb,
        _sidebarNote('n-deleted', rowStatus: 'DELETED'),
      );
      provider = AppProvider(
        databaseService: DatabaseService(),
        initialFeed: [
          _sidebarNote('home-1', createdAt: DateTime(2026, 12, 5, 9)),
          _sidebarNote('home-2', createdAt: DateTime(2026, 12, 4, 9)),
        ],
      );
      DatabaseService.debugFullTableReadCount = 0;
    });

    tearDown(() async {
      provider.dispose();
      DatabaseService.debugOverrideDatabase(null);
      await sidebarDb.close();
    });

    test('同一版本下并发触发只读一次整库，口径各自独立', () async {
      final stats = provider.ensureStatisticsNotesLoaded();
      final snapshotFuture = provider.loadAllNotesSnapshot();
      await Future.wait(<Future<Object?>>[stats, snapshotFuture]);
      final snapshot = await snapshotFuture;

      expect(
        DatabaseService.debugFullTableReadCount,
        1,
        reason: '同一语料版本的两条入口必须合并成一次 getNotes',
      );
      expect(provider.isStatisticsReady, isTrue);
      expect(
        provider.statisticsNotes.map((note) => note.id),
        ['n-new', 'n-mid', 'n-archived', 'n-old'],
        reason: '统计含归档、不含软删，顺序与库一致（createdAt DESC）',
      );
      expect(
        snapshot.map((note) => note.id),
        ['n-new', 'n-mid', 'n-old'],
        reason: '全量快照还要滤掉归档与待删',
      );
    });

    test('统计就绪后热打开零额外读取，且不重排首页', () async {
      await provider.ensureStatisticsNotesLoaded();
      final homeBefore = provider.notes;
      final homeIdsBefore =
          homeBefore.map((note) => note.id).toList(growable: false);
      DatabaseService.debugFullTableReadCount = 0;

      final snapshot = await provider.loadAllNotesSnapshot();

      expect(
        DatabaseService.debugFullTableReadCount,
        0,
        reason: '版本一致时复用统计快照，不再读库',
      );
      expect(snapshot.map((note) => note.id), ['n-new', 'n-mid', 'n-old']);
      expect(
        identical(provider.notes, homeBefore),
        isTrue,
        reason: '统计完成只通知 UI 状态，不能清掉首页列表缓存',
      );
      expect(provider.notes.map((note) => note.id), homeIdsBefore);
    });

    test('写库后旧快照当场作废，重新读库看到新内容', () async {
      await provider.ensureStatisticsNotesLoaded();
      DatabaseService.debugFullTableReadCount = 0;

      await DatabaseService.upsertNote(
        sidebarDb,
        _sidebarNote('n-write', createdAt: DateTime(2026, 12, 4, 9)),
      );

      expect(
        provider.isStatisticsReady,
        isFalse,
        reason: '语料版本变了，旧统计快照不再可信',
      );

      final snapshot = await provider.loadAllNotesSnapshot();
      expect(
        DatabaseService.debugFullTableReadCount,
        1,
        reason: '写库后必须重读，不能复用旧快照',
      );
      expect(snapshot.first.id, 'n-write');

      await provider.ensureStatisticsNotesLoaded();
      expect(provider.statisticsNotes.first.id, 'n-write');
    });

    test('待删与归档各按各的口径，且仍只读一次库', () async {
      provider.debugMarkPendingDelete('n-mid');

      await provider.ensureStatisticsNotesLoaded();
      final snapshot = await provider.loadAllNotesSnapshot();

      expect(
        provider.statisticsNotes.map((note) => note.id),
        ['n-new', 'n-archived', 'n-old'],
        reason: '统计也要藏掉撤销窗口里的笔记',
      );
      expect(
        snapshot.map((note) => note.id),
        ['n-new', 'n-old'],
        reason: '全量快照在统计口径上再滤一层归档',
      );
      expect(DatabaseService.debugFullTableReadCount, 1);
    });

    test('读库失败不落缓存，下一次仍可重试', () async {
      final fake = _ScriptedNotesDatabase(<Future<List<Note>> Function()>[
        () async => throw StateError('库挂了'),
        () async => [_sidebarNote('n-recovered')],
      ]);
      final retryProvider = AppProvider(databaseService: fake);
      addTearDown(retryProvider.dispose);

      await retryProvider.ensureStatisticsNotesLoaded();
      expect(retryProvider.isStatisticsReady, isFalse);
      expect(fake.getNotesCalls, 1);

      await retryProvider.ensureStatisticsNotesLoaded();
      expect(retryProvider.isStatisticsReady, isTrue);
      expect(retryProvider.statisticsNotes.single.id, 'n-recovered');
      expect(fake.getNotesCalls, 2, reason: '失败不能把空结果钉成快照');
    });

    test('读库途中又写库：过期结果丢弃并按新版本重读', () async {
      final gate = Completer<void>();
      final fake = _ScriptedNotesDatabase(<Future<List<Note>> Function()>[
        () async {
          await gate.future;
          return [_sidebarNote('n-stale')];
        },
        () async => [_sidebarNote('n-stale'), _sidebarNote('n-fresh')],
      ]);
      final staleProvider = AppProvider(databaseService: fake);
      addTearDown(staleProvider.dispose);

      final loading = staleProvider.ensureStatisticsNotesLoaded();
      await Future<void>.delayed(Duration.zero);
      await DatabaseService.upsertNote(
        sidebarDb,
        _sidebarNote('n-bump', createdAt: DateTime(2026, 12, 6, 9)),
      );
      gate.complete();
      await loading;

      expect(fake.getNotesCalls, 2, reason: '读的途中版本变了，这份结果不能用');
      expect(
        staleProvider.statisticsNotes.map((note) => note.id),
        ['n-stale', 'n-fresh'],
      );
    });
  });

  group('整库读取的批量解码', () {
    test('大批量在后台 isolate 解码：顺序与字段不变，主 isolate 不解析时间', () async {
      final expectedIds = <String>[
        for (var i = 0; i < _noteCount; i++)
          if (i % 13 != 0 || i % 10 == 0) 'n$i',
      ];

      Note.debugDateTimeParseCount = 0;
      final notes = await DatabaseService().getNotes();

      expect(
        notes.map((note) => note.id).toList(growable: false),
        expectedIds,
        reason: 'createdAt DESC，顺序与改造前一致',
      );
      expect(
        Note.debugDateTimeParseCount,
        0,
        reason: '$_noteCount 行整体在后台 isolate 解码，主 isolate 一次都不解析',
      );

      final first = notes.first;
      expect(first.content, startsWith('第 0 条笔记'));
      expect(first.tags, ['stored0']);
      expect(first.updatedAt, first.createdAt.add(const Duration(minutes: 1)));
      expect(first.resourceList, hasLength(1));
      expect(first.resourceList.single['uid'], 'res-0');
      expect(first.relations, isEmpty);
      expect(
        first.displayTime.microsecondsSinceEpoch % 1000000,
        123456,
        reason: '显式 displayTime 的微秒不能被挤掉',
      );
    });

    test('小批量仍在当前 isolate 内联解码', () async {
      final smallDb = await _openTestDb();
      addTearDown(() async {
        DatabaseService.debugOverrideDatabase(null);
        await smallDb.close();
      });
      DatabaseService.debugOverrideDatabase(smallDb);
      for (var i = 0; i < 5; i++) {
        await DatabaseService.upsertNote(smallDb, _syntheticNote(i));
      }

      Note.debugDateTimeParseCount = 0;
      final notes = await DatabaseService().getNotes();

      expect(notes, hasLength(5));
      expect(
        Note.debugDateTimeParseCount,
        5 * 3,
        reason: '小批量不值得付 isolate 启动与消息拷贝',
      );
    });
  });

  group('画册窄列路径', () {
    test('粗筛行只解析一次时间、只扫一次媒体，并排除视频/纯文字', () async {
      final rows = await service.getMediaGalleryRows(NoteMediaFilter.images);
      expect(rows, isNotEmpty);
      expect(
        rows.every((row) => (row['content']! as String).isNotEmpty),
        isTrue,
      );

      Note.debugDateTimeParseCount = 0;
      MemosContentHelper.debugMarkdownMediaScanCount = 0;
      final tiles = buildGalleryMediaTiles(rows);

      expect(
        MemosContentHelper.debugMarkdownMediaScanCount,
        rows.length,
        reason: '每行只允许一次媒体提取（与卡片九宫格同一入口）',
      );
      expect(
        Note.debugDateTimeParseCount,
        0,
        reason: '每行都不构造整库 Note；displayTime 由窄列解析，不走 '
            'Note.fromMap 的 3 次时间解析',
      );
      expect(tiles, isNotEmpty);
      expect(
        tiles.every((tile) => !(tile['imagePath'] ?? '').endsWith('.mp4')),
        isTrue,
        reason: '视频与图片互斥，画册只出图片',
      );
      expect(
        tiles.every((tile) => (tile['noteId'] ?? '').isNotEmpty),
        isTrue,
      );
    });
  });
}
