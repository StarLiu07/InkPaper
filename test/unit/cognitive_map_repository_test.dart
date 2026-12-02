// ============================================================
// MAP-02 · 认知地图的本地数据源
//
// 这里只测「读库 + 调度 + 快照」三件事，算法用假实现替掉：真实的聚类由
// MAP-01 的引擎负责，本窗口关心的是
//   - 冷启动能不能直接拿快照画出来，语料没变就不该重建；
//   - 删除、归档、撤销、导入之后，图上的点跟得上；
//   - 作废的任务迟到不能覆盖新一轮结果；
//   - 快照写坏或写不进去，旧图还能用。
//
// 全部走真实 SQLite（内存库），游标与可见口径不能靠 mock 证明。
// ============================================================

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/cognitive_map_models.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/services/cognitive_map_repository.dart';
import 'package:inkpaper/services/cognitive_map_snapshot.dart';
import 'package:inkpaper/services/database_service.dart';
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

Note _note(
  String id, {
  String? content,
  DateTime? createdAt,
  List<String> tags = const <String>[],
  String rowStatus = 'NORMAL',
}) {
  final created = createdAt ?? DateTime(2026);
  return Note(
    id: id,
    content: content ?? '第 $id 条正文',
    createdAt: created,
    updatedAt: created,
    tags: tags,
    rowStatus: rowStatus,
  );
}

/// 假算法：一条笔记一个点，按第一个标签分组；主题名带上调用次数，
/// 方便断言「图上这份到底是哪一轮算出来的」。
class _FakeBuild {
  _FakeBuild({this.prefix = 'v'});

  /// 主题名前缀。给不同实例不同前缀，就能分辨「图上这份是哪一次跑出来的」。
  final String prefix;

  int calls = 0;
  final List<int> noteCounts = <int>[];

  /// 非空时，构建会挂在这个 Completer 上，用来复现「任务迟到」。
  Completer<void>? gate;

  /// 非空时，构建直接抛这个错。
  Object? error;

  Future<CognitiveMapData> call(
    List<CognitiveMapNote> notes,
    CognitiveMapData? previous,
  ) async {
    calls++;
    noteCounts.add(notes.length);
    final hold = gate;
    if (hold != null) {
      await hold.future;
    }
    final failure = error;
    if (failure is Error) {
      throw failure;
    }
    if (failure is Exception) {
      throw failure;
    }
    return _mapFor(notes, label: '$prefix$calls');
  }

  static CognitiveMapData _mapFor(
    List<CognitiveMapNote> notes, {
    required String label,
  }) {
    final points = <CognitiveMapPoint>[];
    final byTag = <String, List<String>>{};
    for (var i = 0; i < notes.length; i++) {
      final note = notes[i];
      final tag = note.tags.isEmpty ? null : note.tags.first;
      if (tag != null) {
        byTag.putIfAbsent(tag, () => <String>[]).add(note.id);
      }
      points.add(
        CognitiveMapPoint(
          noteId: note.id,
          themeId: tag == null ? null : 'theme-$tag',
          monthKey: note.monthKey,
          tags: note.tags,
          x: (i % 10) / 10,
          y: (i ~/ 10) / 10,
        ),
      );
    }
    final themes = <CognitiveMapTheme>[
      for (final entry in byTag.entries)
        CognitiveMapTheme(
          id: 'theme-${entry.key}',
          title: '${entry.key}-$label',
          keywords: <String>[entry.key],
          representativeNoteIds: entry.value.take(2).toList(),
          x: 0.5,
          y: 0.5,
        ),
    ];
    return CognitiveMapData(points: points, themes: themes);
  }
}

/// 写入必失败的快照存储，用来验证「写不进去也要能看图」。
class _FailingStore extends CognitiveMapSnapshotStore {
  const _FailingStore({super.directoryProvider});

  @override
  Future<void> save(CognitiveMapSnapshot snapshot) async {
    throw const FileSystemException('模拟写入失败');
  }
}

Future<void> _waitUntil(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('等待超时');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late Database db;
  late Directory tempDir;

  setUp(() async {
    db = await _openTestDb();
    DatabaseService.debugOverrideDatabase(db);
    tempDir = await Directory.systemTemp.createTemp('map02_');
  });

  tearDown(() async {
    DatabaseService.debugOverrideDatabase(null);
    await db.close();
    // Windows 上刚写完的文件可能还被短暂持有，删目录要重试几次。
    for (var attempt = 0; attempt < 5; attempt++) {
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
        return;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  });

  Future<void> seed(Iterable<Note> notes) async {
    for (final note in notes) {
      await DatabaseService.upsertNote(db, note);
    }
  }

  CognitiveMapRepository buildRepo(
    _FakeBuild fake, {
    CognitiveMapSnapshotStore? store,
    String algorithmVersion = 'map-1',
    Set<String> Function()? pendingDeleteIds,
  }) {
    return CognitiveMapRepository(
      build: fake.call,
      databaseService: DatabaseService(),
      snapshotStore: store ??
          CognitiveMapSnapshotStore(
            directoryProvider: () async => tempDir,
          ),
      algorithmVersion: algorithmVersion,
      pageSize: 2,
      pendingDeleteIds: pendingDeleteIds,
    );
  }

  group('冷启动与快照', () {
    test('CM-01 无快照时建图并落盘', () async {
      await seed(<Note>[
        _note('a', tags: <String>['技术']),
        _note('b'),
      ]);
      final fake = _FakeBuild();
      final repo = buildRepo(fake);
      addTearDown(repo.dispose);

      final states = <CognitiveMapState>[];
      final sub = repo.watch().listen(states.add);
      addTearDown(sub.cancel);

      await _waitUntil(
        () => states.any((s) => s.status == CognitiveMapStatus.ready),
      );

      expect(fake.calls, 1);
      final ready = states.lastWhere(
        (s) => s.status == CognitiveMapStatus.ready,
      );
      expect(ready.data!.noteCount, 2);
      // 分两批读（pageSize = 2），但每个点都该在。
      expect(ready.data!.pointFor('a'), isNotNull);
      expect(ready.data!.pointFor('b'), isNotNull);

      final file = File('${tempDir.path}/cognitive_map_snapshot.json');
      expect(await file.exists(), isTrue);
      final loaded = await CognitiveMapSnapshotStore(
        directoryProvider: () async => tempDir,
      ).load(algorithmVersion: 'map-1');
      expect(loaded, isNotNull);
      expect(loaded!.entries.length, 2);
      expect(loaded.data.noteCount, 2);
    });

    test('CM-02 重启复用：语料没变就不重建', () async {
      await seed(<Note>[_note('a'), _note('b')]);
      final first = buildRepo(_FakeBuild());
      final sub = first.watch().listen((_) {});
      await _waitUntil(
        () => first.state.status == CognitiveMapStatus.ready,
      );
      await sub.cancel();
      await first.dispose();

      final fake = _FakeBuild();
      final second = buildRepo(fake);
      addTearDown(second.dispose);
      final states = <CognitiveMapState>[];
      final sub2 = second.watch().listen(states.add);
      addTearDown(sub2.cancel);

      await _waitUntil(
        () => states.any((s) => s.status == CognitiveMapStatus.ready),
      );
      // 给后台校验留出时间，确认它没有发起重建。
      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(states.first.status, CognitiveMapStatus.ready);
      expect(fake.calls, 0);
    });

    test('CM-03 重启后正文变了：先出旧图，再异步重建', () async {
      await seed(<Note>[
        _note('a', tags: <String>['技术']),
        _note('b', tags: <String>['技术']),
      ]);
      final first = buildRepo(_FakeBuild());
      final sub = first.watch().listen((_) {});
      await _waitUntil(() => first.state.status == CognitiveMapStatus.ready);
      await sub.cancel();
      await first.dispose();

      // 改一条正文，指纹应当变化。
      await DatabaseService.upsertNote(
        db,
        _note('a', content: '改过的正文'),
      );

      final fake = _FakeBuild();
      final second = buildRepo(fake);
      addTearDown(second.dispose);
      final states = <CognitiveMapState>[];
      final sub2 = second.watch().listen(states.add);
      addTearDown(sub2.cancel);

      // 第一帧就应该是可用的旧图，而不是「正在整理」。
      await _waitUntil(() => states.isNotEmpty);
      expect(states.first.status, CognitiveMapStatus.ready);

      await _waitUntil(
        () => states.any(
          (s) =>
              s.status == CognitiveMapStatus.ready &&
              s.data!.themes.any((t) => t.title.endsWith('-v1')),
        ),
      );
      expect(fake.calls, 1);
    });

    test('CM-04 快照损坏：按无快照处理并重建', () async {
      await seed(<Note>[_note('a')]);
      final file = File('${tempDir.path}/cognitive_map_snapshot.json');
      await file.writeAsString('{ 这不是 JSON');

      final fake = _FakeBuild();
      final repo = buildRepo(fake);
      addTearDown(repo.dispose);
      final sub = repo.watch().listen((_) {});
      addTearDown(sub.cancel);

      await _waitUntil(() => repo.state.status == CognitiveMapStatus.ready);
      expect(fake.calls, 1);
      // 重建后快照被修好。
      final reloaded = await CognitiveMapSnapshotStore(
        directoryProvider: () async => tempDir,
      ).load(algorithmVersion: 'map-1');
      expect(reloaded, isNotNull);
    });

    test('CM-05 算法版本变了：旧快照作废', () async {
      await seed(<Note>[_note('a')]);
      final first = buildRepo(_FakeBuild());
      final sub = first.watch().listen((_) {});
      await _waitUntil(() => first.state.status == CognitiveMapStatus.ready);
      await sub.cancel();
      await first.dispose();

      final fake = _FakeBuild();
      final second = buildRepo(fake, algorithmVersion: 'map-2');
      addTearDown(second.dispose);
      final sub2 = second.watch().listen((_) {});
      addTearDown(sub2.cancel);

      await _waitUntil(() => second.state.status == CognitiveMapStatus.ready);
      expect(fake.calls, 1);
    });

    test('CM-06 空库：报空态并清掉快照', () async {
      final file = File('${tempDir.path}/cognitive_map_snapshot.json');
      await file.writeAsString(
        '{"format":1,"algorithm":"map-1",'
        '"generatedAt":"2026-01-01T00:00:00.000","fingerprint":"x",'
        '"entries":["ghost:1"],"points":[],"themes":[]}',
      );

      final fake = _FakeBuild();
      final repo = buildRepo(fake);
      addTearDown(repo.dispose);
      final sub = repo.watch().listen((_) {});
      addTearDown(sub.cancel);

      await _waitUntil(
        () => repo.state.status == CognitiveMapStatus.emptyLibrary,
      );
      // 清空快照是空态之后才做的，等它落定。
      for (var attempt = 0; attempt < 20 && await file.exists(); attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(await file.exists(), isFalse);
    });
  });

  group('删除、归档与撤销', () {
    test('CM-07 软删后点立刻消失，撤销后回来', () async {
      await seed(<Note>[
        _note('a', tags: <String>['技术']),
        _note('b', tags: <String>['技术']),
      ]);
      final fake = _FakeBuild();
      final repo = buildRepo(fake);
      addTearDown(repo.dispose);
      final sub = repo.watch().listen((_) {});
      addTearDown(sub.cancel);

      await _waitUntil(() => repo.state.status == CognitiveMapStatus.ready);
      expect(repo.state.data!.noteCount, 2);

      await DatabaseService().softDeleteNote('a');
      repo.invalidate();
      await _waitUntil(() => repo.state.data?.pointFor('a') == null);
      expect(repo.state.data!.noteCount, 1);
      // 只摘点，不重建。
      expect(fake.calls, 1);

      await DatabaseService().restoreDeletedNote('a');
      repo.invalidate();
      await _waitUntil(() => repo.state.data?.pointFor('a') != null);
      expect(repo.state.data!.noteCount, 2);
      expect(fake.calls, 1);
    });

    test('CM-08 归档的点不进地图', () async {
      await seed(<Note>[
        _note('a'),
        _note('b', rowStatus: 'ARCHIVED'),
      ]);
      final fake = _FakeBuild();
      final repo = buildRepo(fake);
      addTearDown(repo.dispose);
      final sub = repo.watch().listen((_) {});
      addTearDown(sub.cancel);

      await _waitUntil(() => repo.state.status == CognitiveMapStatus.ready);
      expect(repo.state.data!.pointFor('b'), isNull);
      expect(repo.state.data!.noteCount, 1);
    });

    test('CM-09 正在删除的条目在读库阶段就被跳过', () async {
      await seed(<Note>[_note('a'), _note('b')]);
      final fake = _FakeBuild();
      final repo = buildRepo(
        fake,
        pendingDeleteIds: () => <String>{'b'},
      );
      addTearDown(repo.dispose);
      final sub = repo.watch().listen((_) {});
      addTearDown(sub.cancel);

      await _waitUntil(() => repo.state.status == CognitiveMapStatus.ready);
      expect(repo.state.data!.pointFor('b'), isNull);
      expect(fake.noteCounts.single, 1);
    });
  });

  group('语料变化', () {
    test('CM-10 导入新笔记后重建，图上多出这个点', () async {
      await seed(<Note>[_note('a')]);
      final fake = _FakeBuild();
      final repo = buildRepo(fake);
      addTearDown(repo.dispose);
      final sub = repo.watch().listen((_) {});
      addTearDown(sub.cancel);

      await _waitUntil(() => repo.state.status == CognitiveMapStatus.ready);
      expect(repo.state.data!.noteCount, 1);

      await seed(<Note>[_note('c', createdAt: DateTime(2026, 2))]);
      repo.invalidate(rebuild: true);

      await _waitUntil(
        () =>
            repo.state.status == CognitiveMapStatus.ready &&
            repo.state.data!.pointFor('c') != null,
      );
      expect(fake.calls, 2);
      expect(repo.state.data!.noteCount, 2);
    });

    test('CM-11 作废的构建迟到：结果被丢弃，以新一轮为准', () async {
      await seed(<Note>[
        _note('a', tags: <String>['技术']),
      ]);
      final fake = _FakeBuild();
      final gate = Completer<void>();
      fake.gate = gate;
      final repo = buildRepo(fake);
      addTearDown(repo.dispose);
      final sub = repo.watch().listen((_) {});
      addTearDown(sub.cancel);

      // 第一轮挂在闸门上。
      await _waitUntil(() => fake.calls == 1);
      // 期间库变了：这一轮的结果不再算数。
      repo.invalidate(rebuild: true);
      fake.gate = null;
      gate.complete();

      await _waitUntil(
        () => repo.state.status == CognitiveMapStatus.ready,
      );
      // 第一轮作废后必须有人接手，不能停在「正在整理」。
      expect(fake.calls, 2);
      expect(
        repo.state.data!.themes.single.title.endsWith('-v2'),
        isTrue,
        reason: '应当采用第二轮的结果',
      );
    });

    test('CM-12 构建抛错：保留旧图并给出失败原因', () async {
      await seed(<Note>[_note('a')]);
      final fake = _FakeBuild();
      final repo = buildRepo(fake);
      addTearDown(repo.dispose);
      final sub = repo.watch().listen((_) {});
      addTearDown(sub.cancel);

      await _waitUntil(() => repo.state.status == CognitiveMapStatus.ready);
      final before = repo.state.data!;

      fake.error = const FileSystemException('模拟算法失败');
      await repo.refresh();
      await _waitUntil(
        () => repo.state.status == CognitiveMapStatus.failed,
      );
      expect(repo.state.message, contains('整理笔记失败'));
      expect(repo.state.data!.noteCount, before.noteCount);
    });

    test('CM-13 并发刷新共用同一次构建', () async {
      await seed(<Note>[_note('a')]);
      final fake = _FakeBuild();
      final gate = Completer<void>();
      fake.gate = gate;
      final repo = buildRepo(fake);
      addTearDown(repo.dispose);

      final sub = repo.watch().listen((_) {});
      addTearDown(sub.cancel);
      await _waitUntil(() => fake.calls == 1);

      final a = repo.refresh();
      final b = repo.refresh();
      fake.gate = null;
      gate.complete();
      await Future.wait(<Future<void>>[a, b]);
      await _waitUntil(() => repo.state.status == CognitiveMapStatus.ready);

      expect(fake.calls, 1);
    });
  });

  group('快照写入失败', () {
    test('CM-14 写不进去仍然出图，旧快照保持可读', () async {
      await seed(<Note>[
        _note('a', tags: <String>['技术']),
      ]);
      final first = buildRepo(_FakeBuild(prefix: 'old'));
      final sub = first.watch().listen((_) {});
      await _waitUntil(() => first.state.status == CognitiveMapStatus.ready);
      await sub.cancel();
      await first.dispose();

      // 改一条正文，让第二份结果必然不同。
      await DatabaseService.upsertNote(
        db,
        _note('a', content: '新正文', tags: <String>['技术']),
      );

      final fake = _FakeBuild();
      final failing = buildRepo(
        fake,
        store: _FailingStore(directoryProvider: () async => tempDir),
      );
      addTearDown(failing.dispose);
      final sub2 = failing.watch().listen((_) {});
      addTearDown(sub2.cancel);

      await _waitUntil(
        () =>
            failing.state.status == CognitiveMapStatus.ready &&
            failing.state.data!.themes.isNotEmpty &&
            failing.state.data!.themes.single.title.endsWith('-v1'),
      );
      expect(fake.calls, 1);

      // 旧快照没被写坏：还能读出来，且仍是上一轮那份（前缀 old）。
      final onDisk = await CognitiveMapSnapshotStore(
        directoryProvider: () async => tempDir,
      ).load(algorithmVersion: 'map-1');
      expect(onDisk, isNotNull);
      expect(onDisk!.data.themes.single.title, contains('old'));
    });
  });

  group('订阅与原文读取', () {
    test('CM-15 每次订阅都先收到当前状态', () async {
      await seed(<Note>[_note('a')]);
      final repo = buildRepo(_FakeBuild());
      addTearDown(repo.dispose);

      final first = <CognitiveMapState>[];
      final sub = repo.watch().listen(first.add);
      await _waitUntil(() => repo.state.status == CognitiveMapStatus.ready);
      await sub.cancel();

      final second = <CognitiveMapState>[];
      final sub2 = repo.watch().listen(second.add);
      addTearDown(sub2.cancel);
      await _waitUntil(() => second.isNotEmpty);

      expect(second.first.status, CognitiveMapStatus.ready);
      expect(second.first.data!.noteCount, 1);
    });

    test('CM-16 按传入顺序分批读原文，缺失的 id 跳过', () async {
      await seed(<Note>[
        _note('a'),
        _note('b'),
        _note('c'),
        _note('d', rowStatus: 'ARCHIVED'),
      ]);
      final repo = buildRepo(_FakeBuild());
      addTearDown(repo.dispose);

      final notes = await repo.loadOriginalNotes(<String>[
        'c',
        'a',
        'missing',
        'd',
        'b',
        'a',
      ]);

      expect(
        notes.map((note) => note.id).toList(),
        <String>['c', 'a', 'b'],
      );
    });
  });
}
