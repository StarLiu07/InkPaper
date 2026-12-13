import 'dart:math';

import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/utils/memos_content_helper.dart';
import 'package:inkpaper/utils/note_sorting_helper.dart';
import 'package:inkpaper/utils/tag_utils.dart' as tag_utils;

abstract final class RandomReviewSelectorService {
  static const int allDays = 999999;

  /// [customStart] / [customEnd] 非空时优先用自定义区间（左闭右开），
  /// 忽略 [reviewDays]——设置页的「自定义」走这条。
  ///
  /// [requireTags] 默认为 true：随机回顾只回顾带标签的笔记，任何回退路径
  /// 都不会把无标签笔记重新放进结果。
  static List<Note> select({
    required List<Note> notes,
    int reviewDays = allDays,
    DateTime? customStart,
    DateTime? customEnd,
    int reviewCount = 1,
    Set<String> selectedTags = const {},
    Set<String> excludeIds = const {},
    Random? random,
    bool requireVisibleText = false,
    bool requireTags = true,
  }) =>
      selectWhere<Note>(
        notes: notes,
        idOf: (note) => note.id,
        displayTimeOf: (note) => note.displayTime,
        contentOf: (note) => note.content,
        tagsOf: (note) => note.tags,
        reviewDays: reviewDays,
        customStart: customStart,
        customEnd: customEnd,
        reviewCount: reviewCount,
        selectedTags: selectedTags,
        excludeIds: excludeIds,
        random: random,
        requireVisibleText: requireVisibleText,
        requireTags: requireTags,
      );

  /// [select] 的窄列版本：候选不必是完整 [Note]。
  ///
  /// 随机回顾从库里只读「id / displayTime（+ 标签筛选时的正文与 tags）」，
  /// 抽中后再回库还原完整笔记。[contentOf] 与 [tagsOf] 只在
  /// 有标签判定、[requireVisibleText] 或 [selectedTags] 生效时被调用——没开
  /// 标签筛选时调用方传的候选可以没有正文。
  ///
  /// [requireTags] 为 true 时先筛出「有标签」的候选，时间窗、标签筛选、
  /// [excludeIds] 与空筛选回退都只在它们之间进行。有标签的口径由
  /// [hasTagsOf] 决定（调用方已经算好时传它），否则按 [tagsOf] 与
  /// [contentOf] 现算，见 [_hasAnyTag]。
  static List<T> selectWhere<T>({
    required List<T> notes,
    required String Function(T note) idOf,
    required DateTime Function(T note) displayTimeOf,
    required String Function(T note) contentOf,
    required Iterable<String> Function(T note) tagsOf,
    int reviewDays = allDays,
    DateTime? customStart,
    DateTime? customEnd,
    int reviewCount = 1,
    Set<String> selectedTags = const {},
    Set<String> excludeIds = const {},
    Random? random,
    bool requireVisibleText = false,
    bool requireTags = true,
    bool Function(T note)? hasTagsOf,
  }) {
    if (notes.isEmpty || reviewCount <= 0) {
      return <T>[];
    }

    final tagEligibleNotes = requireTags
        ? notes
            .where(
              (note) =>
                  hasTagsOf?.call(note) ??
                  _hasAnyTag(tagsOf(note), contentOf(note)),
            )
            .toList()
        : notes;
    if (tagEligibleNotes.isEmpty) {
      return <T>[];
    }

    final sourceNotes = requireVisibleText
        ? tagEligibleNotes
            .where(
              (note) => MemosContentHelper.previewVisibleText(contentOf(note))
                  .trim()
                  .isNotEmpty,
            )
            .toList()
        : tagEligibleNotes;
    if (sourceNotes.isEmpty) {
      return <T>[];
    }

    final normalizedDays = reviewDays <= 0 ? allDays : reviewDays;
    final cutoffDate = DateTime.now().subtract(Duration(days: normalizedDays));
    final hasCustomWindow = customStart != null && customEnd != null;
    var filteredNotes = sourceNotes.where((note) {
      final displayTime = displayTimeOf(note);
      if (hasCustomWindow) {
        return !displayTime.isBefore(customStart) &&
            displayTime.isBefore(customEnd);
      }
      return displayTime.isAfter(cutoffDate);
    }).toList();

    if (selectedTags.isNotEmpty) {
      filteredNotes = filteredNotes.where((note) {
        // 标签既可能在库里的 tags 字段，也可能只写在正文的 # 后面，
        // 只看正文的话，靠 tags 字段存标签的笔记会被整批筛掉。
        final noteTags = <String>{
          ...tagsOf(note)
              .map((tag) => tag.trim())
              .where((tag) => tag.isNotEmpty),
          ...tag_utils.extractTagsFromContent(contentOf(note)),
        };
        return selectedTags.every(noteTags.contains);
      }).toList();
    }

    final availableNotes = filteredNotes.isEmpty ? sourceNotes : filteredNotes;

    // 「换一批」：先把上一批排掉再抽，抽完一条不剩（库比一批还小）才退回
    // 全集，否则小库会越刷越空，看着像坏了。
    var pool = availableNotes;
    if (excludeIds.isNotEmpty) {
      final remaining = availableNotes
          .where((note) => !excludeIds.contains(idOf(note)))
          .toList();
      if (remaining.isNotEmpty) {
        pool = remaining;
      }
    }

    final shuffled = List<T>.from(pool)..shuffle(random ?? Random());
    return shuffled.take(reviewCount).toList();
  }

  /// 小组件回顾候选：优先挑有可见文字的笔记，挑不到再退回任意笔记。
  ///
  /// 口径与 [select] 的 `requireVisibleText` 一致：先按可见文字过滤、再按
  /// 时间范围取，范围内一条都没有时退回全库。区别只在判定顺序——这里先
  /// 洗牌、再边取边判，取满 [reviewCount] 就停。
  ///
  /// 以前是先对全库每条跑一次 `previewVisibleText`（完整 Markdown 解析）再
  /// 洗牌，1500 条的库上一次快照构建就是 600ms 级的开销。而「洗牌后取前 N 个
  /// 满足条件的」和「先筛出满足条件的再洗牌取前 N 个」分布相同，所以只要
  /// 抽到的前几条带文字，解析量就从整库降到十几条。
  ///
  /// 与 [select] 同一口径：只回顾带标签的笔记（[requireTags] 默认 true）。
  static List<Note> selectWidgetCandidates({
    required List<Note> notes,
    int reviewDays = allDays,
    int reviewCount = 8,
    Random? random,
    DateTime? now,
    bool requireTags = true,
  }) =>
      selectWidgetCandidatesFrom<Note>(
        notes: notes,
        reviewDays: reviewDays,
        reviewCount: reviewCount,
        random: random,
        now: now,
        displayTimeKey: (note) => noteWallClockKey(note.displayTime),
        contentOf: (note) => note.content,
        tagsOf: (note) => note.tags,
        requireTags: requireTags,
      );

  /// [selectWidgetCandidates] 的通用版本：不关心调用方拿的是完整 [Note] 还是
  /// 只带 ISO 字符串的统计行（`WidgetStatNote`），日期比较与可见文字判定都
  /// 由回调提供。
  ///
  /// 时间范围按**精确时刻**比较（`reviewDays = 7` = 此刻往前 168 小时），
  /// 但比较的是挂钟时间键而不是 `DateTime`：18:00 请求「最近 7 天」时，
  /// 7 天前 09:00 必须在范围外。
  ///
  /// 早先这里退化成「按自然日比较」（只比 `yyyy-MM-dd`），窗口最多宽出
  /// 一整天，会把昨天同一时刻之前、但仍在 7 个日历日内的笔记收进来。
  /// 让统计行不必为了过滤去解析 1500 个本地 `DateTime`（每次都要查时区，
  /// 约 45µs）的代价，靠 ISO 串前 23 位比较就能拿到——见
  /// [noteWallClockKey]，与列表排序 `noteTimeKeySql` 同一口径。
  /// [now] 只给测试固定「此刻」用，生产不传。
  ///
  /// [requireTags] 为 true 时先按 [tagsOf]（缺省视为没有存储标签）与
  /// [contentOf] 里的 `#标签` 筛出带标签的候选，之后的时间窗、可见文字
  /// 兜底与「退回任意笔记」全部只在它们之间回退。全库都没有带标签的
  /// 笔记时返回空列表，绝不拿无标签笔记凑数。
  static List<T> selectWidgetCandidatesFrom<T>({
    required List<T> notes,
    required String Function(T note) displayTimeKey,
    required String Function(T note) contentOf,
    Iterable<String> Function(T note)? tagsOf,
    int reviewDays = allDays,
    int reviewCount = 8,
    Random? random,
    DateTime? now,
    bool requireTags = true,
  }) {
    if (notes.isEmpty || reviewCount <= 0) {
      return <T>[];
    }

    final eligibleNotes = requireTags
        ? notes
            .where(
              (note) => _hasAnyTag(
                tagsOf?.call(note) ?? const <String>[],
                contentOf(note),
              ),
            )
            .toList()
        : notes;
    if (eligibleNotes.isEmpty) {
      return <T>[];
    }

    final rng = random ?? Random();
    final inRange = _withinDays<T>(
      eligibleNotes,
      reviewDays,
      displayTimeKey,
      now ?? DateTime.now(),
    );
    final primary = inRange.isEmpty ? eligibleNotes : inRange;

    final picked = _takeWithVisibleText<T>(
      primary,
      reviewCount,
      rng,
      contentOf,
    );
    if (picked.isNotEmpty) {
      return picked;
    }

    // 范围内的笔记全是没有可见文字的（图片型日记）：回到带标签的候选里找
    // 带文字的，和旧口径「范围内筛不到就退回全库文本笔记」一致。
    if (primary.length < eligibleNotes.length) {
      final wider = _takeWithVisibleText<T>(
        eligibleNotes,
        reviewCount,
        rng,
        contentOf,
      );
      if (wider.isNotEmpty) {
        return wider;
      }
    }

    // 带标签的候选都没有可见文字：退回任意带标签笔记，别让回顾卡片空着。
    return (List<T>.from(primary)..shuffle(rng)).take(reviewCount).toList();
  }

  /// 随机回顾的「有标签」统一口径：存储 `tags` 里至少一个非空白，或正文
  /// 里有至少一个有效 `#标签`（自动排除 URL 里的 `#anchor` 与 `##` 标题）。
  static bool _hasAnyTag(Iterable<String> storedTags, String content) =>
      storedTags.any((tag) => tag.trim().isNotEmpty) ||
      tag_utils.tagMatchesOutsideUrls(content).isNotEmpty;

  static List<T> _withinDays<T>(
    List<T> notes,
    int reviewDays,
    String Function(T note) displayTimeKey,
    DateTime now,
  ) {
    final normalizedDays = reviewDays <= 0 ? allDays : reviewDays;
    // 999999 天 ≈ 2738 年，等于「不限」；顺带避开把 cutoff 算到公元前之后
    // 时间键比较失效的问题。
    if (normalizedDays >= allDays) {
      return notes;
    }
    // 区间下界取到毫秒，和排序键同精度：只比较 `yyyy-MM-dd` 会让窗口宽出
    // 将近一天（18:00 请求时，7 天前 09:00 也会被算进「最近 7 天」）。
    final cutoff = noteWallClockKey(
      now.subtract(Duration(days: normalizedDays)),
    );
    return notes
        .where((note) => displayTimeKey(note).compareTo(cutoff) >= 0)
        .toList();
  }

  static List<T> _takeWithVisibleText<T>(
    List<T> notes,
    int reviewCount,
    Random random,
    String Function(T note) contentOf,
  ) {
    final order = List<T>.from(notes)..shuffle(random);
    final picked = <T>[];
    for (final note in order) {
      if (MemosContentHelper.previewVisibleText(contentOf(note))
          .trim()
          .isEmpty) {
        continue;
      }
      picked.add(note);
      if (picked.length >= reviewCount) {
        break;
      }
    }
    return picked;
  }
}
