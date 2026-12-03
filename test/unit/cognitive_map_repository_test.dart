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
  Future<bool> save(
    CognitiveMapSnapshot snapshot, {
    bool Function()? isStillCurrent,
  }) async {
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

      // 旧图里本来就是 `-v1` 的标题，光看标题分不出是新是旧 —— 直接等重建跑完。
      await _waitUntil(
        () =>
            fake.calls == 1 && second.state.status == CognitiveMapStatus.ready,
      );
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

    test('旧取词快照只供布局参考，打开地图自动重算并显示新词', () async {
      final service = DatabaseService();
      final note = _note('a', tags: ['路线']);
      await seed([note]);
      final oldBuilder = _FakeBuild(prefix: 'old');
      final oldRepo = buildRepo(oldBuilder);
      final oldSub = oldRepo.watch().listen((_) {});
      await _waitUntil(() => oldRepo.state.status == CognitiveMapStatus.ready);
      await oldSub.cancel();
      await oldRepo.dispose();

      final newBuilder = _FakeBuild(prefix: 'new');
      CognitiveMapData? layout;
      final repo = CognitiveMapRepository(
        databaseService: service,
        snapshotStore: CognitiveMapSnapshotStore(
          directoryProvider: () async => tempDir,
        ),
        previousLayoutVersion: 'map-1',
        build: (notes, previous) {
          layout = previous;
          return newBuilder.call(notes, previous);
        },
      );
      addTearDown(repo.dispose);
      final states = <CognitiveMapState>[];
      final subscription = repo.watch().listen(states.add);
      addTearDown(subscription.cancel);
      await _waitUntil(
        () => states.any((state) => state.status == CognitiveMapStatus.ready),
      );

      expect(layout?.pointFor('a'), isNotNull);
      expect(newBuilder.calls, 1);
      final themes = states.expand(
        (state) => state.data?.themes ?? const <CognitiveMapTheme>[],
      );
      expect(themes.map((theme) => theme.title), ['路线-new1']);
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

    test('CM-17 快照写入期间被作废：旧结果既不落盘也不发布', () async {
      await seed(<Note>[
        _note('a', tags: <String>['技术']),
        _note('b', tags: <String>['技术']),
      ]);
      final fake = _FakeBuild();
      final repo = buildRepo(fake);
      addTearDown(repo.dispose);

      // 让第一轮停在「暂存文件写完、还没替换正式快照」的那一刻 ——
      // 真机上这个窗口只有几毫秒，不插闸门踩不准。
      final paused = Completer<void>();
      final release = Completer<void>();
      debugSnapshotCommitGate = () async {
        if (!paused.isCompleted) {
          paused.complete();
        }
        await release.future;
      };
      addTearDown(() {
        debugSnapshotCommitGate = null;
      });

      final states = <CognitiveMapState>[];
      final sub = repo.watch().listen(states.add);
      addTearDown(sub.cancel);

      await _waitUntil(() => paused.isCompleted);
      expect(fake.calls, 1);

      // 第二轮也挂住，好在「旧任务已放行、新任务还没落盘」之间检查磁盘。
      final secondGate = Completer<void>();
      fake.gate = secondGate;

      // 暂停期间用户删了一条笔记：这一轮结果立刻作废。
      await DatabaseService().softDeleteNote('a');
      repo.invalidate(rebuild: true);
      final invalidatedAt = states.length;

      debugSnapshotCommitGate = null;
      release.complete();

      await _waitUntil(() => fake.calls == 2);

      // 此刻旧任务已经走完它的保存流程，新任务还没开始写：磁盘上不该出现
      // 那份含已删笔记的数据，否则下次启动会拿它当有效缓存。
      final midFlight = await CognitiveMapSnapshotStore(
        directoryProvider: () async => tempDir,
      ).load(algorithmVersion: 'map-1');
      expect(
        midFlight?.data.pointFor('a'),
        isNull,
        reason: '作废的旧结果不能覆盖可用快照',
      );

      // 作废之后也不能出现「含已删笔记的 ready」。
      final afterInvalidate = states
          .skip(invalidatedAt)
          .where((state) => state.status == CognitiveMapStatus.ready);
      for (final state in afterInvalidate) {
        expect(
          state.data!.pointFor('a'),
          isNull,
          reason: '作废的旧结果不能作为有效结果发布',
        );
      }

      fake.gate = null;
      secondGate.complete();
      await _waitUntil(
        () =>
            repo.state.status == CognitiveMapStatus.ready &&
            repo.state.data!.themes.isNotEmpty &&
            repo.state.data!.themes.first.title.endsWith('-v2'),
      );
      expect(repo.state.data!.noteCount, 1);

      final onDisk = await CognitiveMapSnapshotStore(
        directoryProvider: () async => tempDir,
      ).load(algorithmVersion: 'map-1');
      expect(onDisk, isNotNull);
      expect(onDisk!.data.themes.first.title, contains('-v2'));
      expect(onDisk.data.pointFor('a'), isNull);
    });
  });

  group('落盘期间的失效检查', () {
    test('CM-20 落盘期间库被改（没走 invalidate）：旧数据不覆盖快照、不发布', () async {
      await seed(<Note>[
        _note('a', tags: <String>['技术']),
        _note('b', tags: <String>['技术']),
      ]);
      final fake = _FakeBuild();
      final repo = buildRepo(fake);
      addTearDown(repo.dispose);

      final states = <CognitiveMapState>[];
      final sub = repo.watch().listen(states.add);
      addTearDown(sub.cancel);
      await _waitUntil(
        () =>
            repo.state.status == CognitiveMapStatus.ready &&
            repo.state.data!.noteCount == 2,
      );
      expect(fake.calls, 1);

      // 两段闸门：第一次停住被作废的那一轮，第二次停住接手的那一轮 ——
      // 中间这段就是「旧任务已放弃、新任务还没写」的窗口，正好读磁盘。
      var gateCalls = 0;
      final firstPause = Completer<void>();
      final firstRelease = Completer<void>();
      final secondPause = Completer<void>();
      final secondRelease = Completer<void>();
      debugSnapshotCommitGate = () async {
        gateCalls++;
        if (gateCalls == 1) {
          firstPause.complete();
          await firstRelease.future;
        } else if (gateCalls == 2) {
          secondPause.complete();
          await secondRelease.future;
        }
      };
      addTearDown(() {
        debugSnapshotCommitGate = null;
      });

      unawaited(repo.refresh());
      await _waitUntil(() => firstPause.isCompleted);

      // 注意：只删笔记，**不调用 invalidate()** —— 靠修订号自己发现。
      await DatabaseService().softDeleteNote('a');
      firstRelease.complete();

      await _waitUntil(() => secondPause.isCompleted);
      // 上一轮已经放弃提交，磁盘上留着的仍是那份完整旧快照。
      final midFlight = await CognitiveMapSnapshotStore(
        directoryProvider: () async => tempDir,
      ).load(algorithmVersion: 'map-1');
      expect(midFlight, isNotNull);
      expect(
        midFlight!.data.themes.first.title,
        contains('-v1'),
        reason: '过期结果不能覆盖磁盘快照',
      );
      expect(midFlight.data.pointFor('a'), isNotNull);
      // 除了最初那一帧，没再发过 ready。
      expect(
        states
            .where((state) => state.status == CognitiveMapStatus.ready)
            .length,
        1,
        reason: '过期结果不能作为 ready 发出',
      );

      secondRelease.complete();
      await _waitUntil(
        () =>
            repo.state.status == CognitiveMapStatus.ready &&
            repo.state.data!.themes.isNotEmpty &&
            repo.state.data!.themes.first.title.endsWith('-v3'),
      );
      expect(repo.state.data!.noteCount, 1);
      expect(repo.state.data!.pointFor('a'), isNull);
      expect(fake.calls, 3);

      final onDisk = await CognitiveMapSnapshotStore(
        directoryProvider: () async => tempDir,
      ).load(algorithmVersion: 'map-1');
      expect(onDisk!.data.pointFor('a'), isNull);
      expect(onDisk.data.themes.first.title, contains('-v3'));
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

    test('CM-18 原文查询过滤待删除的笔记，其余顺序不变', () async {
      await seed(<Note>[_note('a'), _note('b'), _note('c'), _note('d')]);
      final pending = <String>{'b'};
      final repo = buildRepo(_FakeBuild(), pendingDeleteIds: () => pending);
      addTearDown(repo.dispose);

      final notes = await repo.loadOriginalNotes(<String>['d', 'b', 'a', 'c']);

      expect(
        notes.map((note) => note.id).toList(),
        <String>['d', 'a', 'c'],
      );
    });

    test('CM-19 查询挂起期间进入待删除集合，返回前也要挡掉；撤销后恢复', () async {
      await seed(<Note>[_note('a'), _note('b'), _note('c')]);
      final pending = <String>{};
      final repo = buildRepo(_FakeBuild(), pendingDeleteIds: () => pending);
      addTearDown(repo.dispose);

      // 库里三条都还是 NORMAL，查询返回之后、过滤之前才把 b 标成待删除。
      repo.debugOriginalNotesGate = () async {
        pending.add('b');
      };
      addTearDown(() {
        repo.debugOriginalNotesGate = null;
      });

      final notes = await repo.loadOriginalNotes(<String>['a', 'b', 'c']);
      expect(notes.map((note) => note.id).toList(), <String>['a', 'c']);

      // 撤销：id 从待删除集合里移出，下一次读取就该拿得到。
      repo.debugOriginalNotesGate = null;
      pending.remove('b');
      final restored = await repo.loadOriginalNotes(<String>['a', 'b', 'c']);
      expect(
        restored.map((note) => note.id).toList(),
        <String>['a', 'b', 'c'],
      );
    });
  });

  test('CM-22 追平用尽后旧图也会隐藏本轮已被删除的笔记', () async {
    await seed(<Note>[
      _note('a', tags: <String>['技术']),
      _note('b', tags: <String>['技术']),
    ]);
    final service = DatabaseService();
    final fake = _FakeBuild();
    final store =
        CognitiveMapSnapshotStore(directoryProvider: () async => tempDir);
    final repo = CognitiveMapRepository(
      databaseService: service,
      snapshotStore: store,
      build: (notes, previous) async {
        final result = await fake.call(notes, previous);
        if (fake.calls >= 2 && fake.calls <= 4) {
          final b = (await service.getNoteById('b'))!;
          await service.updateNote(b.copyWith(content: '第 ${fake.calls} 次编辑'));
        } else if (fake.calls == 5) {
          await service.softDeleteNote('a');
        }
        return result;
      },
    );
    addTearDown(repo.dispose);
    final sub = repo.watch().listen((_) {});
    addTearDown(sub.cancel);
    await _waitUntil(
      () => repo.state.status == CognitiveMapStatus.ready && !repo.isBuilding,
    );
    expect(repo.state.data!.pointFor('a'), isNotNull);

    await repo.refresh();

    expect(fake.calls, 5);
    expect(repo.state.status, CognitiveMapStatus.ready);
    expect(repo.state.data!.pointFor('a'), isNull);
    expect(repo.state.data!.pointFor('b'), isNotNull);
    expect(repo.state.data!.themes.single.title, endsWith('-v1'));
    final previousSnapshot = await store.load(
      algorithmVersion: CognitiveMapRepository.defaultAlgorithmVersion,
    );
    expect(previousSnapshot!.data.themes.single.title, endsWith('-v1'));
  });

  group('待重建状态', () {
    test('CM-21 关掉地图期间新增笔记，重新订阅自己建图', () async {
      await seed(<Note>[
        _note('a', tags: <String>['技术']),
      ]);
      final fake = _FakeBuild();
      final repo = buildRepo(fake);
      addTearDown(repo.dispose);

      final first = <CognitiveMapState>[];
      final sub = repo.watch().listen(first.add);
      await _waitUntil(
        () =>
            repo.state.status == CognitiveMapStatus.ready &&
            repo.state.data!.noteCount == 1,
      );
      expect(fake.calls, 1);

      // 关掉地图。
      await sub.cancel();

      // 期间库变了，只调用默认的 invalidate()（不带 rebuild）。
      await DatabaseService.upsertNote(
        db,
        _note('b', tags: <String>['技术']),
      );
      repo.invalidate();
      expect(fake.calls, 1, reason: '默认 invalidate 不立刻重建');

      // 重新打开：不需要手动 refresh，就该按最新语料建图。
      final second = <CognitiveMapState>[];
      final sub2 = repo.watch().listen(second.add);
      addTearDown(sub2.cancel);

      await _waitUntil(
        () =>
            repo.state.status == CognitiveMapStatus.ready &&
            repo.state.data!.noteCount == 2,
      );
      expect(fake.calls, 2);
      expect(repo.state.data!.pointFor('b'), isNotNull);
    });
  });

  test('原文时间排序跨查询批次，且忽略已不可见的笔记', () async {
    final date = DateTime(2026, 11);
    await seed([
      _note('old', createdAt: date),
      _note('same-a', createdAt: date),
      _note('same-b', createdAt: date),
      _note('new', createdAt: date.add(const Duration(days: 1))),
      _note('archived', createdAt: date, rowStatus: 'ARCHIVED'),
      _note('gone', createdAt: date, rowStatus: 'DELETED'),
    ]);
    final ids = [
      'old',
      'same-a',
      'archived',
      'gone',
      for (var i = 0; i < 900; i++) 'missing-$i',
      'new',
      'same-b',
      'old',
    ];
    expect(
      await DatabaseService().orderCognitiveMapNoteIds(ids),
      ['new', 'same-b', 'same-a', 'old'],
    );
  });
}
