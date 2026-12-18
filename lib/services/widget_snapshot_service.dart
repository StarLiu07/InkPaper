import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:inkpaper/config/app_config.dart' as Config;
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/widget_stat_note.dart';
import 'package:inkpaper/services/random_review_selector_service.dart';
import 'package:inkpaper/utils/markdown_fence.dart';
import 'package:inkpaper/utils/memos_content_helper.dart';
import 'package:inkpaper/utils/tag_input_helper.dart';
import 'package:inkpaper/utils/tag_utils.dart';
import 'package:inkpaper/utils/todo_parser.dart';

abstract final class WidgetSnapshotService {
  static const String _snapshotPrefsKey = 'inkpaper_widget_snapshot';
  static const String _channelName = Config.AppConfig.channelNativeAlarm;
  static const MethodChannel _channel = MethodChannel(_channelName);
  static Timer? _debounceTimer;
  static String? _lastSnapshotJson;

  /// 原生侧直接改写了库里的笔记后，清掉内存里的快照去重缓存。
  ///
  /// 否则下一次构建出来的 JSON 若碰巧和 [_lastSnapshotJson] 相同（例如
  /// Dart 内存还没同步完，先按旧内容算了一次），原生已经改过的快照会被
  /// 直接跳过、停在旧状态。
  static void invalidateCache() {
    _lastSnapshotJson = null;
  }

  static void scheduleUpdate({
    required List<WidgetStatNote> notes,
    int reviewRefreshIntervalMinutes = 60,
    int reviewRangeDays = 0,
    Duration delay = const Duration(milliseconds: 350),
  }) {
    _debounceTimer?.cancel();
    final snapshotNotes = List<WidgetStatNote>.from(notes);
    _debounceTimer = Timer(delay, () {
      unawaited(
        update(
          notes: snapshotNotes,
          reviewRefreshIntervalMinutes: reviewRefreshIntervalMinutes,
          reviewRangeDays: reviewRangeDays,
        ),
      );
    });
  }

  static Future<void> update({
    required List<WidgetStatNote> notes,
    int reviewRefreshIntervalMinutes = 60,
    int reviewRangeDays = 0,
  }) async {
    try {
      final json = jsonEncode(
        _buildSnapshot(
          notes: notes,
          reviewRefreshIntervalMinutes: reviewRefreshIntervalMinutes,
          reviewRangeDays: reviewRangeDays,
        ),
      );

      if (json == _lastSnapshotJson) {
        return;
      }
      _lastSnapshotJson = json;

      await _channel.invokeMethod<void>(
        'saveWidgetSnapshot',
        <String, Object?>{
          'key': _snapshotPrefsKey,
          'snapshot': json,
        },
      );
    } on Object catch (e) {
      if (kDebugMode) {
        debugPrint('WidgetSnapshotService: 更新桌面小组件快照失败: $e');
      }
    }
  }

  /// [random] 只给测试用：回顾候选是随机抽的，要逐字段对比两份快照
  /// 就得让两边用同一个种子。
  ///
  /// 生产路径传进来的是 [WidgetStatNote]（`getWidgetStatNotes()`），这里留一个
  /// 收 `List<Note>` 的入口，方便用「完整笔记」当对照基准。
  @visibleForTesting
  static Map<String, Object?> debugBuildSnapshot({
    required List<Note> notes,
    int reviewRefreshIntervalMinutes = 60,
    int reviewRangeDays = 0,
    Random? random,
  }) =>
      _buildSnapshot(
        notes: notes.map(WidgetStatNote.fromNote).toList(),
        reviewRefreshIntervalMinutes: reviewRefreshIntervalMinutes,
        reviewRangeDays: reviewRangeDays,
        random: random,
      );

  @visibleForTesting
  static Map<String, Object?> debugBuildSnapshotFromRows({
    required List<WidgetStatNote> notes,
    int reviewRefreshIntervalMinutes = 60,
    int reviewRangeDays = 0,
    Random? random,
  }) =>
      _buildSnapshot(
        notes: notes,
        reviewRefreshIntervalMinutes: reviewRefreshIntervalMinutes,
        reviewRangeDays: reviewRangeDays,
        random: random,
      );

  static Map<String, Object?> _buildSnapshot({
    required List<WidgetStatNote> notes,
    required int reviewRefreshIntervalMinutes,
    required int reviewRangeDays,
    Random? random,
  }) {
    final visibleNotes = notes.where(_isWidgetVisibleNote).toList()
      ..sort((a, b) => b.displaySortKey.compareTo(a.displaySortKey));

    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final todayKey = _dayKey(todayStart);
    final todayNotes = visibleNotes
        .where((note) => note.displayDayKey.compareTo(todayKey) >= 0)
        .toList();
    var pendingTodos = 0;
    var todayWords = 0;

    for (final note in visibleNotes) {
      pendingTodos += TodoParser.countTodos(note.content)['pending'] ?? 0;
    }

    for (final note in todayNotes) {
      todayWords +=
          _wordCount(MemosContentHelper.previewVisibleText(note.content));
    }

    // 快速记录小部件的标签排序与编辑器「#标签」补全同源：
    // rankTagsByUsage（频次 × 新鲜度加权），用户常用标签浮到前面。
    // 早先这里只按出现次数降序，和新打笔记的建议栏顺序对不上。
    // 注意这里喂的是全部笔记（含归档）：与改造前一致，编辑器「#标签」补全
    // 也是按全库统计的，别顺手收窄成 visibleNotes。
    final quickTags = _rankQuickTags(notes, now);

    final reviewNotes = _pickReviewNotes(
      visibleNotes,
      reviewRangeDays: reviewRangeDays,
      random: random,
    );
    // 统计小组件（周/月）要的是「每天各记了几条」。按 displayTime 的字段值
    // 取日期，和首页热力图、时间标签同一口径——不 toLocal。
    final dayCounts = <String, int>{};
    for (final note in visibleNotes) {
      final key = note.displayDayKey;
      dayCounts[key] = (dayCounts[key] ?? 0) + 1;
    }

    // 一周按周一起算，todayIndex 让原生那边给今天描个边。
    final weekStart =
        todayStart.subtract(Duration(days: todayStart.weekday - 1));
    final weekDays = List<int>.generate(
      7,
      (index) => dayCounts[_dayKey(weekStart.add(Duration(days: index)))] ?? 0,
    );
    // 月份格子墙要按周对齐，所以带上这个月 1 号是周几（1=周一…7=周日）。
    final monthStart = DateTime(now.year, now.month);
    final monthLength = DateTime(now.year, now.month + 1, 0).day;
    final monthDays = List<int>.generate(
      monthLength,
      (index) =>
          dayCounts[_dayKey(DateTime(now.year, now.month, index + 1))] ?? 0,
    );
    final pinnedNote = _firstPinnedNote(visibleNotes);

    return <String, Object?>{
      'schemaVersion': 2,
      'generatedAt': now.toIso8601String(),
      'today': <String, Object?>{
        'notes': todayNotes.length,
        'words': todayWords,
        'tags': todayNotes.expand((note) => note.tags).toSet().length,
        'pendingTodos': pendingTodos,
      },
      // 账号与同步退役后不再有「待同步」概念；这个块保留为固定值，
      // 老版本原生代码读到的仍是「本地、空闲、无待同步」。
      'sync': <String, Object?>{
        'mode': 'local',
        'status': 'idle',
        'message': null,
        'unsyncedCount': 0,
      },
      'quickTags': quickTags.take(5).toList(),
      'reviewConfig': <String, Object?>{
        'refreshIntervalMinutes': reviewRefreshIntervalMinutes.clamp(15, 1440),
        'rangeDays': reviewRangeDays < 0 ? 0 : reviewRangeDays,
      },
      'reviewNotes': reviewNotes.map(_noteSnapshot).toList(),
      'stats': <String, Object?>{
        'week': <String, Object?>{
          'days': weekDays,
          'total': weekDays.fold<int>(0, (sum, count) => sum + count),
          'todayIndex': todayStart.weekday - 1,
        },
        'month': <String, Object?>{
          'days': monthDays,
          'total': monthDays.fold<int>(0, (sum, count) => sum + count),
          // 月格子墙是顺序铺的，今天的格子就是「几号 - 1」，原生那边直接描边。
          'todayIndex': now.day - 1,
          'firstWeekday': monthStart.weekday,
        },
      },
      'pinnedNote': pinnedNote == null ? null : _pinnedNoteSnapshot(pinnedNote),
      'privacyMode': false,
    };
  }

  static List<WidgetStatNote> _pickReviewNotes(
    List<WidgetStatNote> notes, {
    required int reviewRangeDays,
    Random? random,
  }) {
    return RandomReviewSelectorService.selectWidgetCandidatesFrom<
        WidgetStatNote>(
      notes: notes,
      reviewDays: reviewRangeDays == 0
          ? RandomReviewSelectorService.allDays
          : reviewRangeDays,
      random: random ?? Random(),
      displayTimeKey: (note) => note.displayTimeKey,
      contentOf: (note) => note.content,
      tagsOf: (note) => note.tags,
    );
  }

  /// 快速记录小部件的标签排序。
  ///
  /// 与编辑器「#标签」补全同源（`rankTagsByUsage`：频次 × 新鲜度加权），但这里
  /// 先按标签累计频次并记下最晚更新时间，只为每个标签解析一次日期。
  static List<String> _rankQuickTags(List<WidgetStatNote> notes, DateTime now) {
    final usageByTag = <String, ({int count, String lastUsedIso})>{};
    for (final note in notes) {
      for (final tag in note.tags) {
        final previous = usageByTag[tag];
        usageByTag[tag] = (
          count: (previous?.count ?? 0) + 1,
          lastUsedIso: previous == null ||
                  note.updatedAtIso.compareTo(previous.lastUsedIso) > 0
              ? note.updatedAtIso
              : previous.lastUsedIso,
        );
      }
    }
    final usage = <String, ({int count, DateTime lastUsed})>{};
    for (final entry in usageByTag.entries) {
      final lastUsed = DateTime.tryParse(entry.value.lastUsedIso);
      if (lastUsed != null) {
        usage[entry.key] = (count: entry.value.count, lastUsed: lastUsed);
      }
    }
    return rankTagUsageStats(usage, now: now);
  }

  static WidgetStatNote? _firstPinnedNote(List<WidgetStatNote> notes) {
    for (final note in notes) {
      if (note.isPinned) {
        return note;
      }
    }
    return null;
  }

  /// 统计格子的分组键（yyyy-MM-dd）。
  static String _dayKey(DateTime day) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${day.year}-${two(day.month)}-${two(day.day)}';
  }

  static bool _isWidgetVisibleNote(WidgetStatNote note) {
    final status = note.rowStatus.trim().toUpperCase();
    return status.isEmpty ||
        status == 'NORMAL' ||
        status == 'ROW_STATUS_UNSPECIFIED' ||
        status == 'STATE_UNSPECIFIED';
  }

  static Map<String, Object?> _noteSnapshot(WidgetStatNote note) {
    final visibleText =
        MemosContentHelper.previewVisibleText(note.content).trim();
    final preview = visibleText.isNotEmpty
        ? _trimPreview(visibleText, 120)
        : _attachmentPreview(note);
    return _noteSnapshotWithPreview(
      note,
      preview: preview,
      // 4×4 大尺寸（置顶 / 回顾）用更长的一段，120 字在 4×4 里只够铺两行。
      previewLong:
          visibleText.isNotEmpty ? _trimPreview(visibleText, 400) : preview,
    );
  }

  static Map<String, Object?> _noteSnapshotWithPreview(
    WidgetStatNote note, {
    required String preview,
    required String previewLong,
  }) {
    // 坏掉的时间串只让「时间标签」留空，不该把整份快照构建打断
    final createdAt = DateTime.tryParse(note.createdAtIso);
    return <String, Object?>{
      'id': note.id,
      'preview': preview,
      'previewLong': previewLong,
      'tags': note.tags.take(3).toList(),
      // 这三个字段是原样透传数据库里的 ISO 串：`Note` 那条路是
      // `DateTime.parse(串).toIso8601String()`，格式化再解析回来是恒等变换，
      // 所以直接给串既省一次时区查询，也不改快照内容。
      'createdAt': note.createdAtIso,
      // 桌面小部件直接展示这个本地时间文案。格式化放在 Dart 侧做：
      // 原生只裁剪 ISO 字符串，一旦序列化成 UTC 就会显示错时区。
      'createdAtLabel': createdAt == null ? '' : formatWidgetTime(createdAt),
      // 回顾小组件顶部的「时间语境」标签（今天 / 昨天 / 去年今日…）。
      // 说清「多久以前」比裸时间戳更能唤起回忆，对应 flomo 桌面组件的
      // 「去年今日」那一层标注。
      'ageLabel': createdAt == null ? '' : formatReviewAgeLabel(createdAt),
      'updatedAt': note.updatedAtIso,
      'displayTime': note.displayTimeIso,
    };
  }

  /// 置顶卡片的专用快照：在原有字段基础上补充结构化待办、统计与标题。
  static Map<String, Object?> _pinnedNoteSnapshot(WidgetStatNote note) {
    final parsedTodos = TodoParser.parseTodos(note.content);
    final completedCount = parsedTodos.where((todo) => todo.checked).length;
    final todoStats = <String, int>{
      'total': parsedTodos.length,
      'completed': completedCount,
      'pending': parsedTodos.length - completedCount,
    };
    final orderedTodos = <TodoItem>[
      ...parsedTodos.where((todo) => !todo.checked),
      ...parsedTodos.where((todo) => todo.checked),
    ];
    final todos = <Map<String, Object?>>[
      for (final todo in orderedTodos.take(50))
        <String, Object?>{
          'line': todo.lineNumber,
          'checked': todo.checked,
          'text': _cleanTodoText(todo.text),
        },
    ];
    final title = parsedTodos.isEmpty
        ? ''
        : _extractPinnedTitle(note.content, parsedTodos.first.lineNumber);
    final previewBody = _formatPinnedBody(note.content, 240);
    final previewLongBody = _formatPinnedBody(note.content, 800);
    final fallbackPreview = _attachmentPreview(note);
    final preview = previewBody.isNotEmpty ? previewBody : fallbackPreview;
    final previewLong =
        previewLongBody.isNotEmpty ? previewLongBody : fallbackPreview;
    return <String, Object?>{
      ..._noteSnapshotWithPreview(
        note,
        preview: preview,
        previewLong: previewLong,
      ),
      'title': title,
      'todos': todos,
      'todoStats': todoStats,
    };
  }

  static final RegExp _pinnedTodoLine = RegExp(
    r'^(?:[-*+]|\d{1,9}[.)])\s+\[([ xX])\]\s+(.*)$',
  );
  static final RegExp _pinnedBulletLine = RegExp(r'^[-*+]\s+(.+)$');
  static final RegExp _headingPrefix = RegExp(r'^#{1,6}\s+');
  static final RegExp _quotePrefix = RegExp(r'^>\s*');
  static final RegExp _horizontalSpace = RegExp(r'[ \t]+');
  static final RegExp _threeNewlines = RegExp(r'\n{3,}');
  static final RegExp _whitespace = RegExp(r'\s+');
  static final RegExp _markdownLink = RegExp(r'(?<!!)\[([^\]]*)\]\([^)]*\)');
  static final RegExp _boldStar = RegExp(r'\*\*(.+?)\*\*');
  static final RegExp _boldUnderscore = RegExp('__(.+?)__');
  static final RegExp _strikethrough = RegExp('~~(.+?)~~');
  static final RegExp _inlineCode = RegExp('`([^`]+)`');

  /// 置顶正文的纯文本预览：保留真实换行，不再把多行压成一行。
  static String _formatPinnedBody(String content, int maxLength) {
    final withoutImages = MemosContentHelper.removeMarkdownImages(content);
    final outLines = <String>[];
    for (final rawLine in withoutImages.split('\n')) {
      var line = rawLine.trim();
      if (line.isEmpty) {
        outLines.add('');
        continue;
      }
      final todoMatch = _pinnedTodoLine.firstMatch(line);
      if (todoMatch != null) {
        final checked = todoMatch.group(1)!.toLowerCase() == 'x';
        final text = _stripInlineMarkdown(todoMatch.group(2)!)
            .replaceAll(_horizontalSpace, ' ')
            .trim();
        final mark = checked ? '☑' : '☐';
        outLines.add(text.isEmpty ? mark : '$mark $text');
        continue;
      }
      line = line.replaceFirst(_headingPrefix, '').trim();
      if (line.isEmpty) {
        outLines.add('');
        continue;
      }
      final bulletMatch = _pinnedBulletLine.firstMatch(line);
      if (bulletMatch != null) {
        final text = _stripInlineMarkdown(bulletMatch.group(1)!)
            .replaceAll(_horizontalSpace, ' ')
            .trim();
        outLines.add(text.isEmpty ? '•' : '• $text');
        continue;
      }
      outLines.add(
        _stripInlineMarkdown(line).replaceAll(_horizontalSpace, ' ').trim(),
      );
    }
    var text = outLines.join('\n');
    text = text.replaceAll(_horizontalSpace, ' ');
    text = text.replaceAll(_threeNewlines, '\n\n');
    text = text.trim();
    if (text.isEmpty) {
      return '';
    }
    if (text.length <= maxLength) {
      return text;
    }
    return '${text.substring(0, maxLength).trimRight()}...';
  }

  static String _cleanTodoText(String text) {
    final cleaned =
        _stripInlineMarkdown(text).replaceAll(_whitespace, ' ').trim();
    return cleaned.isEmpty ? text.trim() : cleaned;
  }

  static String _extractPinnedTitle(String content, int firstTodoLine) {
    final lines = content.split('\n');
    final fence = MarkdownFence();
    final limit = firstTodoLine < lines.length ? firstTodoLine : lines.length;
    for (var i = 0; i < limit; i++) {
      final line = lines[i];
      if (fence.consume(line)) {
        continue;
      }
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      final withoutImages =
          MemosContentHelper.removeMarkdownImages(trimmed).trim();
      if (withoutImages.isEmpty) {
        continue;
      }
      if (_isPureTagLine(withoutImages)) {
        continue;
      }
      final title = _cleanTitleLine(withoutImages);
      if (title.isNotEmpty) {
        return title;
      }
    }
    return '';
  }

  static String _cleanTitleLine(String line) {
    var result = line.trim();
    for (var i = 0; i < 4; i++) {
      final next = result
          .replaceFirst(_quotePrefix, '')
          .replaceFirst(_headingPrefix, '')
          .trimLeft();
      if (next == result) {
        break;
      }
      result = next;
    }
    result = _stripInlineMarkdown(result);
    result = _stripTrailingTags(result);
    result = result.replaceAll(_whitespace, ' ').trim();
    if (result.isEmpty) {
      return '';
    }
    return _trimPreview(result, 24);
  }

  static String _stripTrailingTags(String text) {
    if (!text.contains('#')) {
      return text;
    }
    final matches = tagMatchesOutsideUrls(text).toList();
    if (matches.isEmpty) {
      return text;
    }
    var end = text.length;
    for (var i = matches.length - 1; i >= 0; i--) {
      final match = matches[i];
      if (text.substring(match.end, end).trim().isNotEmpty) {
        break;
      }
      end = match.start;
    }
    if (end == text.length) {
      return text;
    }
    return text.substring(0, end).trimRight();
  }

  static bool _isPureTagLine(String line) {
    if (!line.contains('#')) {
      return false;
    }
    final matches = tagMatchesOutsideUrls(line).toList();
    if (matches.isEmpty) {
      return false;
    }
    final rest = StringBuffer();
    var cursor = 0;
    for (final match in matches) {
      rest.write(line.substring(cursor, match.start));
      cursor = match.end;
    }
    rest.write(line.substring(cursor));
    return rest.toString().trim().isEmpty;
  }

  static String _stripInlineMarkdown(String text) {
    var result = text;
    for (var i = 0; i < 3; i++) {
      final next = result
          .replaceAllMapped(_markdownLink, (match) => match.group(1) ?? '')
          .replaceAllMapped(_boldStar, (match) => match.group(1) ?? '')
          .replaceAllMapped(_boldUnderscore, (match) => match.group(1) ?? '')
          .replaceAllMapped(_strikethrough, (match) => match.group(1) ?? '')
          .replaceAllMapped(_inlineCode, (match) => match.group(1) ?? '');
      if (next == result) {
        return result;
      }
      result = next;
    }
    return result;
  }

  static String _attachmentPreview(WidgetStatNote note) {
    final hasImage =
        MemosContentHelper.extractResourceImagePaths(note.resourceList)
                .isNotEmpty ||
            MemosContentHelper.extractMarkdownImagePaths(note.content)
                .isNotEmpty;
    if (hasImage) {
      return '这是一条含图片的笔记';
    }
    if (note.resourceList.isNotEmpty) {
      return '这是一条含附件的笔记';
    }
    return _trimPreview(note.content.trim(), 120);
  }

  static int _wordCount(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return 0;
    }
    final cjkCount = RegExp('[\u4e00-\u9fff]').allMatches(trimmed).length;
    final latinCount = RegExp('[A-Za-z0-9]+').allMatches(trimmed).length;
    return cjkCount + latinCount;
  }

  /// 小部件展示用的本地时间文案（yyyy-MM-dd HH:mm）。
  static String formatWidgetTime(DateTime time) {
    // 按字段值直接格式化，不 toLocal —— Memos 的 createdAt 是「本地挂钟时间
    // 被标成 UTC」，字段值等于发布者的本地时间，再转一次时区只会多 8 小时。
    // 口径与首页卡片、详情页的 formatNoteTimestamp 保持一致。
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)} '
        '${two(time.hour)}:${two(time.minute)}';
  }

  static String _trimPreview(String text, int maxLength) {
    final normalized = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.length <= maxLength) {
      return normalized;
    }
    return '${normalized.substring(0, maxLength).trimRight()}...';
  }

  /// 回顾小组件顶部的「时间语境」标签。
  ///
  /// 回顾类组件最关键的一层信息不是精确时间，而是「这条来自多久以前」：
  /// 今天 / 昨天 / 3 天前 / 上周 / 去年今日 / 2 年前的今天 / 3 个月前 / 2025 年 6 月。
  /// 周年是最有触动的一类，单独给说法。
  ///
  /// [now] 只给测试用；生产走当前时间。和 [formatWidgetTime] 一样按字段值
  /// 比较，不做时区换算。
  static String formatReviewAgeLabel(DateTime time, {DateTime? now}) {
    final current = now ?? DateTime.now();
    // 只比日期不看时分：同一天写的都算「今天」。
    final day = DateTime(time.year, time.month, time.day);
    final today = DateTime(current.year, current.month, current.day);
    final days = today.difference(day).inDays;

    if (days <= 0) {
      // 伪 UTC 的历史数据可能落在「未来」，负值一并按今天处理。
      final minutes = current.difference(time).inMinutes;
      if (minutes >= 0 && minutes < 60) {
        return '刚刚';
      }
      if (minutes >= 60 && minutes < 24 * 60) {
        return '${minutes ~/ 60} 小时前';
      }
      return '今天';
    }
    if (days == 1) {
      return '昨天';
    }
    // 周年优先于「N 天前」：去年今日 ≈ 365 天，不会被前面的分支吃掉，
    // 但这里放在日期分支之前，语义更直白。
    if (time.month == current.month && time.day == current.day) {
      final years = current.year - time.year;
      return years <= 1 ? '去年今日' : '$years 年前的今天';
    }
    if (days < 7) {
      return '$days 天前';
    }
    if (days < 14) {
      return '上周';
    }
    if (days < 30) {
      return '${days ~/ 7} 周前';
    }
    if (days < 365) {
      final months = days ~/ 30;
      return months <= 1 ? '上个月' : '$months 个月前';
    }
    final years = current.year - time.year;
    if (years <= 1) {
      return '去年';
    }
    // 跨年太久的不再说「N 年前」，直接给年月更有信息量。
    return years >= 3 ? '${time.year} 年 ${time.month} 月' : '$years 年前';
  }
}
