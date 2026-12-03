import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:inkpaper/models/cognitive_map_models.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/services/cognitive_map_snapshot.dart';
import 'package:inkpaper/services/database_service.dart';

/// 建图函数：给一批轻量笔记和上一张地图，返回新地图。
///
/// 抽成参数是为了让本窗口用假算法测调度与缓存，真实算法（含 isolate 接线）
/// 由集成时注入。返回值里不含原文，坐标与主题都在 0–1 归一化空间。
typedef CognitiveMapBuild = Future<CognitiveMapData> Function(
  List<CognitiveMapNote> notes,
  CognitiveMapData? previous,
);

/// 认知地图的本地数据源：读库、调度构建、读写快照。
///
/// 分工刻意收窄 —— 这里不做聚类，也不画图：
/// - 读库用窄列 + `(createdAt, id)` 游标，只取可见笔记（归档、回收站、正在
///   删除的条目都不进地图）；
/// - 构建交给注入的 [build]，本类只负责「什么时候建、建完算不算数」；
/// - 结果落一份快照到应用私有目录，冷启动直接复用，语料变了再重建。
///
/// 失效口径：编辑、导入、恢复、清空、并发刷新都会让在飞的构建作废 —— 靠
/// [_generation] 计数，迟到的结果既不发布也不覆盖新状态。
class CognitiveMapRepository implements CognitiveMapSource {
  CognitiveMapRepository({
    required this.build,
    DatabaseService? databaseService,
    CognitiveMapSnapshotStore? snapshotStore,
    this.algorithmVersion = defaultAlgorithmVersion,
    this.previousLayoutVersion,
    this.pageSize = 200,
    Set<String> Function()? pendingDeleteIds,
    int Function()? revision,
  })  : assert(pageSize > 0, 'pageSize 至少为 1'),
        _db = databaseService ?? DatabaseService(),
        _store = snapshotStore ?? const CognitiveMapSnapshotStore(),
        _pendingDeleteIds = pendingDeleteIds ?? (() => const <String>{}),
        _revision = revision ?? (() => DatabaseService.notesRevision);

  /// 落盘格式与算法版本不符时快照直接作废。算法参数一改就该重建。
  static const String defaultAlgorithmVersion = 'map-2';

  /// 单次修订号追平的次数上限。连续写入时不能无限重建，追不上就先用手上这份。
  static const int _maxChaseRounds = 3;

  /// 建图函数。真实算法（含 isolate 接线）在集成时注入；测试用假算法。
  final CognitiveMapBuild build;

  final DatabaseService _db;
  final CognitiveMapSnapshotStore _store;
  final Set<String> Function() _pendingDeleteIds;
  final int Function() _revision;

  final String algorithmVersion;
  final String? previousLayoutVersion;

  /// 每批读多少条。批次大小只影响进度粒度与单次查询耗时，不影响顺序。
  final int pageSize;

  final StreamController<CognitiveMapState> _changes =
      StreamController<CognitiveMapState>.broadcast();

  /// 最近一次完整地图。保留未过滤的原始版本，删除与撤销才能只改展示口径、
  /// 不必每次重建：删掉的点立刻隐藏，撤销后原样回来。
  CognitiveMapData? _baseData;
  CognitiveMapData? _previousLayout;

  /// 库里当前可见的 id；null 表示读不出来，此时不按可见性过滤。
  Set<String>? _visibleIds;

  CognitiveMapState _state = const CognitiveMapState(
    status: CognitiveMapStatus.building,
    stage: CognitiveMapStage.collecting,
  );

  bool _loaded = false;
  bool _disposed = false;

  /// 每次「要求重来」自增。构建开始与结束时各比一次，对不上就丢弃结果。
  int _generation = 0;

  bool _rerunRequested = false;
  Future<void>? _runner;

  /// 「库变了，下次打开地图要重建」。
  ///
  /// 默认 [invalidate] 不排构建 —— 删除、撤销这类变化靠可见集合就能立刻反映，
  /// 没必要把整张图重算一遍。但这个标记必须留下来：用户关掉地图、改了几条笔记
  /// 再打开，看到的不该还是旧图。由下一次 [watch] 或 [refresh] 消费。
  bool _rebuildPending = false;

  /// 当前状态。测试与诊断用。
  CognitiveMapState get state => _state;

  /// 是否正在跑构建（含排队中的重来）。
  bool get isBuilding => _runner != null;

  /// 测试用：原文读完之后、按待删除集合过滤之前插一段等待。
  ///
  /// 「查询还挂着的时候笔记进了待删除集合」在真机上只有几毫秒，靠调度踩不准；
  /// 给一个明确的挂起点，这个时序才能稳定复现。默认 null，不影响生产路径。
  @visibleForTesting
  Future<void> Function()? debugOriginalNotesGate;

  @override
  Stream<CognitiveMapState> watch() {
    late final StreamController<CognitiveMapState> controller;
    // 订阅在本控制器的 onCancel 里释放，分析器看不到这条路径。
    // ignore: cancel_subscriptions
    StreamSubscription<CognitiveMapState>? subscription;
    controller = StreamController<CognitiveMapState>(
      onListen: () async {
        // 先接上广播流再加载：加载过程中发布的「快照可用」要能立刻送到订阅者，
        // 不能等整份指纹校验跑完才出第一帧。
        subscription = _changes.stream.listen(
          controller.add,
          onError: controller.addError,
          onDone: controller.close,
        );
        if (!_loaded) {
          await _ensureLoaded();
        } else if (!controller.isClosed) {
          controller.add(_state);
        }
        // 上次关掉地图之后库变过（默认 invalidate 只记标记）：重新订阅时就该
        // 按最新语料建图，而不是等用户手动刷新。
        //
        // 已经有构建在跑就不再排 —— 它读的就是当前库，`_requestRebuild` 会白白
        // 让这一轮作废、多跑一次。
        if (_rebuildPending && !_disposed && _runner == null) {
          unawaited(_requestRebuild());
        }
      },
      onCancel: () {
        final current = subscription;
        subscription = null;
        return current?.cancel();
      },
    );
    return controller.stream;
  }

  /// 请求重建。已有地图时以「刷新」语义进行，期间旧图仍可展示；失败也保留旧图。
  ///
  /// 已经有一轮在跑时不再排第二轮：那一轮读的就是当前库，数据没变（修订号会
  /// 兜住）结果就是刷新要的结果，同一版本共用同一次构建。
  @override
  Future<void> refresh() {
    final running = _runner;
    if (running != null) {
      return running;
    }
    return _requestRebuild();
  }

  /// 库内容变了（编辑、导入、恢复、清空、删除与撤销）。
  ///
  /// 先把「删除/归档」立刻反映到手上这张图上（不必等重建），再让在飞的构建
  /// 作废。作废之后必须有人接手，否则会停在永远「正在整理」的状态上 —— 所以
  /// 只要有构建在跑就顺手排下一轮；没有在跑的，就让下一次 [watch] 或
  /// [refresh] 去重建。
  ///
  /// [rebuild] 为 true 时立刻排一次重建（导入、恢复这类真正改变了语料的场景）。
  void invalidate({bool rebuild = false}) {
    _generation++;
    // 无论是否立刻重建，都记下「这份图已经不是最新的」：下一次 watch/refresh
    // 必须重建，否则关掉地图期间的编辑永远补不上。
    _rebuildPending = true;
    if (_baseData != null) {
      // 先用内存里的删除标记把点隐掉（撤销窗口内立刻生效），再回库核对一次
      // 可见集合：软删落库后 pendingDeleteIds 会被清空，那时只有库知道真相。
      _emit(_compose());
      unawaited(_refreshVisibility());
    }
    if (rebuild || _runner != null) {
      _rerunRequested = true;
      unawaited(_ensureRunner());
    }
  }

  /// 回库核对可见集合，把已归档/已删除的点从当前图上摘掉。
  Future<void> _refreshVisibility() async {
    final generation = _generation;
    final visible = await _visibleNoteIds();
    if (_disposed || visible == null || generation != _generation) {
      return;
    }
    _visibleIds = visible;
    if (_baseData != null) {
      _emit(_compose());
    }
  }

  /// 按传入顺序分批读取原笔记，供主题列表与预览使用。
  ///
  /// 只读一次完整的行（原文、附件、关系都在里面）；已被删除或归档的 id 会从
  /// 结果里消失，顺序按 [noteIds] 保持不变。
  Future<List<Note>> loadOriginalNotes(Iterable<String> noteIds) async {
    final ordered = <String>[];
    final seen = <String>{};
    for (final id in noteIds) {
      if (id.isNotEmpty && seen.add(id)) {
        ordered.add(id);
      }
    }
    if (ordered.isEmpty) {
      return const <Note>[];
    }

    final byId = <String, Note>{};
    const batch = 200;
    for (var start = 0; start < ordered.length; start += batch) {
      final slice = ordered.sublist(
        start,
        math.min(start + batch, ordered.length),
      );
      final notes = await _db.getNotesByIds(slice);
      for (final note in notes) {
        // `active_notes` 只排除了回收站，归档的还在视图里；地图上不该有归档笔记，
        // 这里再挡一道，保证「点得到就一定打得开」。
        if (note.isNormal) {
          byId[note.id] = note;
        }
      }
    }

    final pause = debugOriginalNotesGate;
    if (pause != null) {
      await pause();
    }

    // 删除是两段式的：`pendingDeleteIds` 先记上（撤销窗口内点已经隐掉），
    // 软删落库要稍后一步。查询可能就落在这一段的中间 —— 库里还是 NORMAL，
    // 图上却已经没有这个点了。这里按**读完之后**的最新集合再挡一次，避免把
    // 一条已经从图上摘掉的笔记交给详情页。集合是同步读的，撤销后该 id 会被
    // 移出，下次调用自然又能读到。
    final pending = _pendingDeleteIds();

    return <Note>[
      for (final id in ordered)
        if (byId[id] case final note?)
          if (!pending.contains(note.id)) note,
    ];
  }

  /// 释放订阅。之后不再发布任何状态。
  Future<void> dispose() async {
    _disposed = true;
    _generation++;
    await _changes.close();
  }

  // ── 状态组装 ────────────────────────────────────────────────────────

  /// 按当前删除标记与可见集合过滤 [CognitiveMapData]。
  ///
  /// 返回 null 表示一张图都没有（空库，或全被摘掉了）。
  CognitiveMapData? _visibleData() {
    final base = _baseData;
    if (base == null) {
      return null;
    }
    final pending = _pendingDeleteIds();
    final visible = _visibleIds;
    if (pending.isEmpty && visible == null) {
      return base;
    }

    bool keep(String id) =>
        !pending.contains(id) && (visible == null || visible.contains(id));

    final points = base.points
        .where((point) => keep(point.noteId))
        .toList(growable: false);
    if (points.length == base.points.length) {
      return base;
    }
    if (points.isEmpty) {
      return null;
    }

    // 成员数跟着变，代表笔记也要把摘掉的剔出去；没人了的主题整条丢掉。
    final remaining = <String>{for (final point in points) point.noteId};
    final themes = <CognitiveMapTheme>[
      for (final theme in base.themes)
        if (points.any((point) => point.themeId == theme.id))
          theme.copyWith(
            representativeNoteIds: theme.representativeNoteIds
                .where(remaining.contains)
                .toList(growable: false),
          ),
    ];

    return CognitiveMapData(points: points, themes: themes);
  }

  CognitiveMapState _compose({
    CognitiveMapStatus? status,
    CognitiveMapStage? stage,
    double? progress,
    String? message,
  }) {
    final data = _visibleData();
    return CognitiveMapState(
      status: status ?? _state.status,
      data: data,
      stage: stage,
      progress: progress,
      message: message,
    );
  }

  void _emit(CognitiveMapState next) {
    _state = next;
    if (!_disposed && _changes.hasListener) {
      _changes.add(next);
    }
  }

  // ── 加载与构建 ──────────────────────────────────────────────────────

  Future<void> _ensureLoaded() async {
    if (_loaded) {
      return;
    }
    _loaded = true;
    await _loadFromSnapshot();
  }

  /// 冷启动：先看快照。能直接用就先用，再异步核对；不能用就重建。
  Future<void> _loadFromSnapshot() async {
    CognitiveMapSnapshot? snapshot;
    try {
      snapshot = await _store.load(algorithmVersion: algorithmVersion);
    } on Object catch (e) {
      // 读不出来就当没有；缓存坏了不该让功能不可用。
      debugPrint('CognitiveMapRepository: 读取快照失败，按无快照处理: $e');
      snapshot = null;
    }

    if (snapshot == null) {
      if (previousLayoutVersion case final String version) {
        // Read the old map only as a coordinate seed. Its old names must
        // never reach the screen while the current map is being built.
        try {
          _previousLayout =
              (await _store.load(algorithmVersion: version))?.data;
        } on Object catch (e) {
          debugPrint('CognitiveMapRepository: 读取旧布局失败: $e');
        }
      }
      if (_disposed) {
        return;
      }
      await _requestRebuild();
      return;
    }

    final visible = await _visibleNoteIds();
    if (visible != null) {
      _visibleIds = visible;
      if (visible.isEmpty) {
        // 库里一条可见笔记都没有：快照整体作废，按空库处理。
        _baseData = null;
        _emit(const CognitiveMapState.emptyLibrary());
        await _clearSnapshotQuietly();
        return;
      }
    }

    _baseData = snapshot.data;
    if (_visibleData() == null) {
      // 快照里的笔记全被删或归档了：先报空库，再按当前库重建（库里可能有新笔记）。
      _baseData = null;
      _emit(const CognitiveMapState.emptyLibrary());
      await _requestRebuild();
      return;
    }

    _emit(_compose(status: CognitiveMapStatus.ready));

    if (_visibleData()!.noteCount != snapshot.data.noteCount) {
      // 有笔记被删或归档：旧图已经不全，后台补一次。
      unawaited(_requestRebuild());
      return;
    }

    final matches = await _snapshotMatchesLibrary(snapshot);
    if (!matches) {
      unawaited(_requestRebuild());
    }
  }

  /// 当前可见（可进地图）的笔记 id。读失败返回 null（不是空集合）——
  /// 「读不出来」与「一条都没有」是两回事：前者宁可先把旧图整份留着，
  /// 后者才是真该清空。
  Future<Set<String>?> _visibleNoteIds() async {
    try {
      return await _db.getCognitiveMapVisibleNoteIds();
    } on Object catch (e) {
      debugPrint('CognitiveMapRepository: 读取可见笔记 id 失败: $e');
      return null;
    }
  }

  /// 按快照里的读取顺序重算一遍摘要，逐条比对。任何一处不同就判定语料变了。
  ///
  /// 比的是「id + 创建时间 + 标签 + 正文」的摘要，不是整份正文：读一遍库就够，
  /// 不必把上万条原文留在内存里做 diff。
  Future<bool> _snapshotMatchesLibrary(CognitiveMapSnapshot snapshot) async {
    final pending = _pendingDeleteIds();
    final expected = snapshot.entries;
    var index = 0;
    String? cursorCreatedAt;
    String? cursorId;

    try {
      while (true) {
        final page = await _db.cognitiveMapNotesAfter(
          limit: pageSize,
          afterCreatedAt: cursorCreatedAt,
          afterId: cursorId,
        );
        if (page.isEmpty) {
          break;
        }
        for (final note in page) {
          if (pending.contains(note.id)) {
            continue;
          }
          if (index >= expected.length) {
            return false;
          }
          if (expected[index] != _entryFor(note)) {
            return false;
          }
          index++;
        }
        final last = page.last;
        cursorCreatedAt = last.createdAtIso;
        cursorId = last.id;
        if (page.length < pageSize) {
          break;
        }
      }
    } on Object catch (e) {
      debugPrint('CognitiveMapRepository: 核对快照失败，按需要重建处理: $e');
      return false;
    }

    return index == expected.length;
  }

  Future<void> _requestRebuild() {
    _generation++;
    _rerunRequested = true;
    return _ensureRunner();
  }

  Future<void> _ensureRunner() {
    final existing = _runner;
    if (existing != null) {
      return existing;
    }
    late final Future<void> runner;
    runner = _runLoop().whenComplete(() {
      if (identical(_runner, runner)) {
        _runner = null;
      }
    });
    _runner = runner;
    return runner;
  }

  Future<void> _runLoop() async {
    var rounds = 0;
    while (_rerunRequested && !_disposed) {
      _rerunRequested = false;
      final generation = _generation;
      final revisionBefore = _revision();
      await _buildOnce(
        generation: generation,
        revisionBefore: revisionBefore,
        chaseExhausted: rounds >= _maxChaseRounds,
      );
      rounds++;
      if (generation != _generation) {
        // 构建期间又被要求重来（用户刷新或库变了），按新请求再跑一轮。
        _rerunRequested = true;
        rounds = 0;
      }
    }
  }

  Future<void> _buildOnce({
    required int generation,
    required int revisionBefore,
    required bool chaseExhausted,
  }) async {
    // 这一轮读的就是当前库，待重建标记到此为止。
    _rebuildPending = false;
    final hasPrevious = _baseData != null;
    _emit(
      _compose(
        status: hasPrevious
            ? CognitiveMapStatus.refreshing
            : CognitiveMapStatus.building,
        stage: CognitiveMapStage.collecting,
        progress: 0,
      ),
    );

    final List<CognitiveMapNote> notes;
    final List<String> entries;
    final Set<String> visibleIds;
    try {
      final total = await _safeCount();
      final pending = _pendingDeleteIds();
      final collected = <CognitiveMapNote>[];
      final digests = <String>[];
      final ids = <String>{};
      String? cursorCreatedAt;
      String? cursorId;

      while (true) {
        final page = await _db.cognitiveMapNotesAfter(
          limit: pageSize,
          afterCreatedAt: cursorCreatedAt,
          afterId: cursorId,
        );
        if (page.isEmpty) {
          break;
        }
        for (final note in page) {
          if (pending.contains(note.id)) {
            continue;
          }
          collected.add(note);
          digests.add(_entryFor(note));
          ids.add(note.id);
        }
        final last = page.last;
        cursorCreatedAt = last.createdAtIso;
        cursorId = last.id;

        if (generation != _generation || _disposed) {
          return;
        }
        _emit(
          _compose(
            status: hasPrevious
                ? CognitiveMapStatus.refreshing
                : CognitiveMapStatus.building,
            stage: CognitiveMapStage.collecting,
            progress: total > 0
                ? math.min(1, collected.length / total).toDouble()
                : null,
          ),
        );
        if (page.length < pageSize) {
          break;
        }
      }

      notes = collected;
      entries = digests;
      visibleIds = ids;
    } on Object catch (e) {
      _publishFailure('读取笔记失败：$e');
      return;
    }

    if (generation != _generation || _disposed) {
      return;
    }

    if (notes.isEmpty) {
      if (_revision() != revisionBefore) {
        await _keepPreviousOnStale(
          generation: generation,
          exhausted: chaseExhausted,
        );
        return;
      }
      _visibleIds = visibleIds;
      _baseData = null;
      _previousLayout = null;
      _emit(const CognitiveMapState.emptyLibrary());
      await _clearSnapshotQuietly();
      return;
    }

    _emit(
      _compose(
        status: hasPrevious
            ? CognitiveMapStatus.refreshing
            : CognitiveMapStatus.building,
        stage: CognitiveMapStage.comparing,
      ),
    );

    final CognitiveMapData data;
    try {
      data = await build(notes, _baseData ?? _previousLayout);
    } on Object catch (e) {
      _publishFailure('整理笔记失败：$e');
      return;
    }

    if (generation != _generation || _disposed) {
      // 迟到的结果：不发布，也不覆盖新一轮的游标与状态。
      return;
    }

    if (_revision() != revisionBefore) {
      // 建图期间库又变了：这份结果已经过期。追平次数用尽也不能拿它当有效结果。
      await _keepPreviousOnStale(
        generation: generation,
        exhausted: chaseExhausted,
      );
      return;
    }

    final snapshot = CognitiveMapSnapshot(
      algorithmVersion: algorithmVersion,
      generatedAt: DateTime.now(),
      fingerprint: _fingerprintOf(entries),
      entries: entries,
      data: data,
    );
    // 落盘也要过失效检查：写暂存文件、替换正式快照都可能在磁盘上等一会儿，
    // 这期间用户完全可能删掉几条笔记。已经作废的结果既不能覆盖可用快照
    // （下次启动会拿它当有效缓存），也不能作为 ready 发出去。
    var committed = false;
    var writeFailed = false;
    try {
      committed = await _store.save(
        snapshot,
        // 同步检查，紧贴着 rename：中间没有 await，检查通过就一定按这份写。
        isStillCurrent: () =>
            !_disposed &&
            generation == _generation &&
            _revision() == revisionBefore,
      );
    } on Object catch (e) {
      // 写不进去不影响这次展示：旧快照仍在（写入是「临时文件 + 改名」），
      // 下次启动发现指纹不符会再重建。
      writeFailed = true;
      debugPrint('CognitiveMapRepository: 保存快照失败，沿用旧快照: $e');
    }

    if (_disposed || generation != _generation) {
      // 允许磁盘保留在变更前已经完成替换的快照。内存丢弃本轮结果，
      // 由 [_runLoop] 检测世代变化后重跑。
      return;
    }
    if (_revision() != revisionBefore) {
      // 库可能刚在文件替换完成后变化。按最新语料重跑，跳过本轮发布。
      await _keepPreviousOnStale(
        generation: generation,
        exhausted: chaseExhausted,
      );
      return;
    }
    if (!committed && !writeFailed) {
      // 闸门拦下了提交（只可能来自注入的存储实现），但本轮结果本身有效：
      // 图照常展示，磁盘上留着上一份快照，下次启动重新核对后会自己修正。
      debugPrint('CognitiveMapRepository: 快照提交被拦下，本轮结果仅用于展示');
    }

    _visibleIds = visibleIds;
    _baseData = data;
    _previousLayout = null;
    _emit(_compose(status: CognitiveMapStatus.ready));
  }

  /// 结果过期时的收尾：保住上一份有效快照，绝不放行过期数据。
  ///
  /// [exhausted] 为 true 表示连续写入已经追了 [_maxChaseRounds] 轮。这时不再排
  /// 下一轮（否则永远追不完），但**也不因此放行过期结果** —— 手上留着的仍是
  /// 上一份完整的、和磁盘一致的图，下一次 [watch] 或 [refresh] 再来。
  Future<void> _keepPreviousOnStale({
    required int generation,
    required bool exhausted,
  }) async {
    if (_disposed) {
      return;
    }
    // 无论是否继续追，都要留下「还欠一次重建」的标记：下次打开地图补上。
    _rebuildPending = true;
    if (!exhausted) {
      _rerunRequested = true;
      unawaited(_ensureRunner());
      return;
    }
    _rerunRequested = false;
    if (_baseData != null) {
      // 沿用上一次有效的布局，用库里当前的可见集合隐藏已删或归档的点。
      final visible = await _visibleNoteIds();
      if (_disposed || generation != _generation) {
        return;
      }
      if (visible != null) {
        _visibleIds = visible;
      }
      _emit(_compose(status: CognitiveMapStatus.ready));
    } else {
      _publishFailure('笔记变动太频繁，稍后再试');
    }
  }

  Future<int> _safeCount() async {
    try {
      return await _db.getCognitiveMapNoteCount();
    } on Object catch (e) {
      debugPrint('CognitiveMapRepository: 读取笔记总数失败: $e');
      return 0;
    }
  }

  Future<void> _clearSnapshotQuietly() async {
    try {
      await _store.clear();
    } on Object catch (e) {
      debugPrint('CognitiveMapRepository: 清理快照失败: $e');
    }
  }

  void _publishFailure(String message) {
    if (_disposed) {
      return;
    }
    // 这次没建成：留着待重建标记，下次打开地图再试一次，别停在失败态上不动。
    _rebuildPending = true;
    _emit(
      _compose(status: CognitiveMapStatus.failed, message: message),
    );
  }

  // ── 指纹 ────────────────────────────────────────────────────────────

  /// 一条笔记的摘要行：`id:摘要`。只用于比对，不参与展示。
  static String _entryFor(CognitiveMapNote note) {
    final payload =
        '${note.createdAtIso}\u0000${note.tags.join('\u0001')}\u0000'
        '${note.content}';
    return '${note.id}:${stableHash(payload)}';
  }

  static String _fingerprintOf(List<String> entries) =>
      stableHash(entries.join('\n'));

  /// 两路 32 位滚动哈希拼成 64 位，跨进程稳定。
  ///
  /// 不能用 `Object.hash`：它带进程内随机种子，重启后同一份语料会算出不同的值，
  /// 快照就永远对不上了。
  @visibleForTesting
  static String stableHash(String value) {
    var fnv = 0x811c9dc5;
    var djb = 0x1505;
    for (final unit in value.codeUnits) {
      fnv = ((fnv ^ unit) * 0x01000193) & 0xffffffff;
      djb = ((djb * 33) + unit) & 0xffffffff;
    }
    final left = fnv.toRadixString(16).padLeft(8, '0');
    final right = djb.toRadixString(16).padLeft(8, '0');
    return '$left$right';
  }
}
