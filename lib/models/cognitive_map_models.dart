import 'dart:async';

/// 认知地图的共享数据契约（MAP-01 / MAP-02 / MAP-03 三方共用）。
///
/// 这个文件刻意保持纯 Dart：不 import Flutter，也不碰数据库。地图属于可重建的
/// 派生数据，构建过程只读笔记库，所以这里只描述「输入什么、产出什么、界面看到
/// 什么状态」，具体怎么读库、怎么算、怎么画都在各自的层里。
///
/// 三份契约对应设计文档里约定的三件事：
/// - 轻量笔记输入：[CognitiveMapNote]
/// - 地图快照：[CognitiveMapData]（点 + 主题，计数由点集合算）
/// - 构建状态：[CognitiveMapState]

/// 建图输入的轻量笔记。
///
/// 只带建图真正需要的字段：正文、创建时间、标签。附件文件、资源列表、引用关系
/// 都不进这里 —— 附件不参与比较，引用只在主题详情里当解释线索。
class CognitiveMapNote {
  const CognitiveMapNote({
    required this.id,
    required this.content,
    required this.createdAtIso,
    this.tags = const <String>[],
  });

  final String id;

  /// Markdown 原文。引擎自己负责剥掉图片、视频、链接目标这些不参与比较的部分。
  final String content;

  /// 原始创建时间的 ISO-8601 字符串。
  ///
  /// 用字符串而不是 `DateTime` 是为了让 isolate 之间传递的载荷保持简单可比较，
  /// 也让「输入指纹」可以直接按原文比对。解析失败时按「没有创建时间」处理，
  /// 该笔记不参与月份分桶，但仍参与主题聚类。
  final String createdAtIso;

  /// 笔记标签。只用于筛选和展示，不参与正文聚类。
  final List<String> tags;

  /// 归月用的 `yyyy-MM`；创建时间不可解析时返回 null。
  String? get monthKey {
    final parsed = DateTime.tryParse(createdAtIso);
    if (parsed == null) {
      return null;
    }
    final local = parsed.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    return '${local.year}-$month';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is CognitiveMapNote &&
        other.id == id &&
        other.content == content &&
        other.createdAtIso == createdAtIso &&
        _sameStrings(other.tags, tags);
  }

  @override
  int get hashCode =>
      Object.hash(id, content, createdAtIso, Object.hashAll(tags));

  @override
  String toString() => 'CognitiveMapNote($id, ${content.length} 字)';
}

/// 地图上的一个笔记点。
class CognitiveMapPoint {
  const CognitiveMapPoint({
    required this.noteId,
    required this.x,
    required this.y,
    this.themeId,
    this.monthKey,
    this.tags = const <String>[],
  })  : assert(x >= 0 && x <= 1, 'x 必须归一化到 0–1'),
        assert(y >= 0 && y <= 1, 'y 必须归一化到 0–1');

  final String noteId;

  /// 所属主题。null 表示未归组 —— 弱关联、孤立笔记会留在这里，不强行并入。
  final String? themeId;

  /// 归月用的 `yyyy-MM`；创建时间不可解析时为 null。
  final String? monthKey;

  final List<String> tags;

  /// 归一化坐标，0–1。切月、切标签和缩放共用同一组坐标，所以坐标不随筛选变化。
  final double x;
  final double y;

  bool get isGrouped => themeId != null;

  CognitiveMapPoint copyWith({
    String? noteId,
    String? themeId,
    bool clearTheme = false,
    String? monthKey,
    List<String>? tags,
    double? x,
    double? y,
  }) {
    return CognitiveMapPoint(
      noteId: noteId ?? this.noteId,
      themeId: clearTheme ? null : (themeId ?? this.themeId),
      monthKey: monthKey ?? this.monthKey,
      tags: tags ?? this.tags,
      x: x ?? this.x,
      y: y ?? this.y,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is CognitiveMapPoint &&
        other.noteId == noteId &&
        other.themeId == themeId &&
        other.monthKey == monthKey &&
        other.x == x &&
        other.y == y &&
        _sameStrings(other.tags, tags);
  }

  @override
  int get hashCode =>
      Object.hash(noteId, themeId, monthKey, x, y, Object.hashAll(tags));

  @override
  String toString() => 'CognitiveMapPoint($noteId, theme=$themeId, $x/$y)';
}

/// 一个主题。
class CognitiveMapTheme {
  const CognitiveMapTheme({
    required this.id,
    required this.title,
    required this.x,
    required this.y,
    this.keywords = const <String>[],
    this.representativeNoteIds = const <String>[],
  })  : assert(x >= 0 && x <= 1, 'x 必须归一化到 0–1'),
        assert(y >= 0 && y <= 1, 'y 必须归一化到 0–1');

  final String id;

  /// 主题名。取原文里的完整短语，不做二字、三字截断；缺可信短语时退化成关键词
  /// 或「未命名主题」。
  final String title;

  /// 支撑这个主题名的词项，按区分度从高到低。
  final List<String> keywords;

  /// 代表笔记，按「能解释主题名」的程度排序。
  final List<String> representativeNoteIds;

  /// 主题中心，归一化坐标。
  final double x;
  final double y;

  CognitiveMapTheme copyWith({
    String? id,
    String? title,
    List<String>? keywords,
    List<String>? representativeNoteIds,
    double? x,
    double? y,
  }) {
    return CognitiveMapTheme(
      id: id ?? this.id,
      title: title ?? this.title,
      keywords: keywords ?? this.keywords,
      representativeNoteIds:
          representativeNoteIds ?? this.representativeNoteIds,
      x: x ?? this.x,
      y: y ?? this.y,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is CognitiveMapTheme &&
        other.id == id &&
        other.title == title &&
        other.x == x &&
        other.y == y &&
        _sameStrings(other.keywords, keywords) &&
        _sameStrings(other.representativeNoteIds, representativeNoteIds);
  }

  @override
  int get hashCode => Object.hash(
        id,
        title,
        x,
        y,
        Object.hashAll(keywords),
        Object.hashAll(representativeNoteIds),
      );

  @override
  String toString() => 'CognitiveMapTheme($id, $title)';
}

/// 一张地图快照：点集合 + 主题。
///
/// 计数不单独存 —— 全览、按主题、按月份、按标签的计数全部由 [points] 现算，
/// 这样切月、切标签时不会出现「地图和列表对不上」的两套数。
class CognitiveMapData {
  CognitiveMapData({
    required List<CognitiveMapPoint> points,
    required List<CognitiveMapTheme> themes,
  })  : points = List<CognitiveMapPoint>.unmodifiable(points),
        themes = List<CognitiveMapTheme>.unmodifiable(themes);

  final List<CognitiveMapPoint> points;
  final List<CognitiveMapTheme> themes;

  /// 参与建图的笔记总数。
  int get noteCount => points.length;

  /// 归到主题里的笔记数。
  int get groupedCount => points.where((point) => point.isGrouped).length;

  /// 未归组的笔记数。
  int get ungroupedCount => noteCount - groupedCount;

  bool get isEmpty => points.isEmpty;

  /// 出现过笔记的月份，从最近到最早。切换月份条的选项来源。
  List<String> get months {
    final keys = <String>{
      for (final point in points)
        if (point.monthKey case final key?) key,
    }.toList()
      ..sort((a, b) => b.compareTo(a));
    return keys;
  }

  /// 出现过笔记的标签，按字典序。标签筛选的选项来源。
  List<String> get tags {
    final keys = <String>{for (final point in points) ...point.tags}.toList()
      ..sort();
    return keys;
  }

  /// 按月份 + 标签取交集后的点。两个条件都可为 null，表示不筛。
  List<CognitiveMapPoint> pointsIn({String? monthKey, String? tag}) {
    if (monthKey == null && tag == null) {
      return points;
    }
    return points
        .where(
          (point) =>
              (monthKey == null || point.monthKey == monthKey) &&
              (tag == null || point.tags.contains(tag)),
        )
        .toList(growable: false);
  }

  /// 按月份 + 标签取交集后的条数。地图上的数字与主题列表都用它。
  int countIn({String? monthKey, String? tag}) =>
      pointsIn(monthKey: monthKey, tag: tag).length;

  /// 每个主题在当前范围内的条数，未归组记在 key `null` 下。
  Map<String?, int> themeCounts({String? monthKey, String? tag}) {
    final counts = <String?, int>{for (final theme in themes) theme.id: 0};
    for (final point in pointsIn(monthKey: monthKey, tag: tag)) {
      counts.update(point.themeId, (count) => count + 1, ifAbsent: () => 1);
    }
    return counts;
  }

  /// 当前范围内的主题，按条数从多到少；条数相同按标题排，保证顺序稳定。
  List<CognitiveMapTheme> themesIn({String? monthKey, String? tag}) {
    final counts = themeCounts(monthKey: monthKey, tag: tag);
    final visible = themes
        .where((theme) => (counts[theme.id] ?? 0) > 0)
        .toList(growable: false);
    return visible
      ..sort((left, right) {
        final byCount = (counts[right.id] ?? 0).compareTo(counts[left.id] ?? 0);
        return byCount != 0 ? byCount : left.title.compareTo(right.title);
      });
  }

  /// 当前范围内的未归组笔记。
  List<CognitiveMapPoint> ungroupedIn({String? monthKey, String? tag}) {
    return pointsIn(
      monthKey: monthKey,
      tag: tag,
    ).where((point) => !point.isGrouped).toList(growable: false);
  }

  CognitiveMapPoint? pointFor(String noteId) {
    for (final point in points) {
      if (point.noteId == noteId) {
        return point;
      }
    }
    return null;
  }

  @override
  String toString() =>
      'CognitiveMapData(${points.length} 点, ${themes.length} 主题)';
}

/// 建图状态。
enum CognitiveMapStatus {
  /// 库里没有可参与建图的笔记（空库，或只有图片视频）。
  emptyLibrary,

  /// 正在生成。带阶段与进度，期间可以离开页面。
  building,

  /// 有可用的地图。
  ready,

  /// 有旧图，正在按新数据重建。
  refreshing,

  /// 构建失败。若此前有图，[CognitiveMapState.data] 仍带着那张旧图。
  failed,
}

/// 构建阶段，用于「正在整理笔记」的文案。
enum CognitiveMapStage {
  /// 分批读库。
  collecting,

  /// 正文比较与近邻召回。
  comparing,

  /// 社群发现与主题命名。
  grouping,

  /// 主题中心与笔记坐标。
  layout,
}

/// 界面看到的建图状态。
class CognitiveMapState {
  const CognitiveMapState({
    required this.status,
    this.data,
    this.stage,
    this.progress,
    this.message,
  });

  /// 空库。
  const CognitiveMapState.emptyLibrary()
      : status = CognitiveMapStatus.emptyLibrary,
        data = null,
        stage = null,
        progress = null,
        message = null;

  final CognitiveMapStatus status;

  /// 可展示的地图。刷新中和失败时可能是上一张仍可用的旧图。
  final CognitiveMapData? data;

  /// 生成中的阶段；非生成态为 null。
  final CognitiveMapStage? stage;

  /// 生成进度，0–1；算不出总条数时为 null。
  final double? progress;

  /// 失败原因等补充说明，供界面显示，不做解析。
  final String? message;

  bool get hasData => data != null;

  bool get isBuilding =>
      status == CognitiveMapStatus.building ||
      status == CognitiveMapStatus.refreshing;

  /// 可以画出来的地图；没有就返回 null。
  CognitiveMapData? get displayData => data;

  CognitiveMapState copyWith({
    CognitiveMapStatus? status,
    CognitiveMapData? data,
    bool clearData = false,
    CognitiveMapStage? stage,
    bool clearStage = false,
    double? progress,
    bool clearProgress = false,
    String? message,
    bool clearMessage = false,
  }) {
    return CognitiveMapState(
      status: status ?? this.status,
      data: clearData ? null : (data ?? this.data),
      stage: clearStage ? null : (stage ?? this.stage),
      progress: clearProgress ? null : (progress ?? this.progress),
      message: clearMessage ? null : (message ?? this.message),
    );
  }

  @override
  String toString() =>
      'CognitiveMapState($status, stage=$stage, progress=$progress, '
      'data=${data == null ? 'null' : data!.noteCount})';
}

/// 地图数据源。
///
/// [watch] 每次订阅先收到当前状态，再收到后续变化；[refresh] 触发一次重建。
/// MAP-02 实现真正的读库、缓存与后台调度，MAP-03 只依赖这两个方法。
abstract class CognitiveMapSource {
  const CognitiveMapSource();

  /// 订阅状态。每次订阅先推一次当前状态。
  Stream<CognitiveMapState> watch();

  /// 请求重建。已有快照时以「刷新」语义进行，失败不清空旧图。
  Future<void> refresh();
}

bool _sameStrings(List<String> left, List<String> right) {
  if (identical(left, right)) {
    return true;
  }
  if (left.length != right.length) {
    return false;
  }
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) {
      return false;
    }
  }
  return true;
}
