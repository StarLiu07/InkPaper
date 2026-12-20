import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/text_style_helper.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:intl/intl.dart' show DateFormat;

// 把日期压成年/月/日的整数键（本地时区），替代逐条 DateFormat 字符串。
int _dayKey(DateTime date) => date.year * 10000 + date.month * 100 + date.day;

bool _isSameDay(DateTime? a, DateTime? b) =>
    a != null &&
    b != null &&
    a.year == b.year &&
    a.month == b.month &&
    a.day == b.day;

// 今日纯文字统计用的正则只需编译一次。
final RegExp _imagePattern = RegExp(r'!\[([^\]]*)\]\([^\)]+\)');
final RegExp _linkPattern = RegExp(r'\[([^\]]+)\]\([^\)]+\)');
final RegExp _codeBlockPattern = RegExp(r'`{3}[\s\S]*?`{3}');
final RegExp _inlineCodePattern = RegExp('`[^`]+`');
final RegExp _symbolPattern = RegExp(r'[*_~#>\-\[\]\(\)]');
final RegExp _punctuationPattern = RegExp('[，。！？；：、""' '《》【】（）,.!?;:"\'s]');

/// 一次遍历得到的统计快照：所有指标共享同一次扫描。
class _HeatmapStats {
  const _HeatmapStats({
    required this.totalWords,
    required this.totalDays,
    required this.todayWords,
    required this.todayNoteCount,
    required this.todayTagCount,
    required this.dailyCounts,
    required this.latestUpdatedMs,
  });

  final int totalWords;
  final int totalDays;
  final int todayWords;
  final int todayNoteCount;
  final int todayTagCount;

  /// 键 = [_dayKey]，值 = 当天笔记数。包含全库所有日期；热力格按 inRange 取值，
  /// 区间外（末周溢出格）一律视为 0，只保留全局指标需要的全量键。
  final Map<int, int> dailyCounts;

  final int latestUpdatedMs;
}

class Heatmap extends StatefulWidget {
  const Heatmap({
    required this.notes,
    super.key,
    this.cellColor,
    this.activeColor = AppTheme.primaryColor,
    this.totalNotes,
  });
  final List<Note> notes;
  final Color? cellColor;
  final Color activeColor;

  /// 全库笔记数（数据库 COUNT）。首页是分页加载的，`notes` 可能只有首屏
  /// 的几十条，直接用 `notes.length` 会把「笔记数」显示成 50。
  final int? totalNotes;

  @override
  State<Heatmap> createState() => _HeatmapState();
}

/// 单项指标：数值在上、标签在下。
///
/// 外层 `Expanded` 是既有契约的一部分（顶部三栏 / 底部三栏都靠它均分），
/// 且 `Column` 的第一个 `Text` 必须是格式化后的数值（widget test 依赖）。
class _StatCardWidget extends StatelessWidget {
  const _StatCardWidget({
    required this.label,
    required this.value,
    required this.valueColor,
    required this.labelColor,
    this.valueFontSize = 16,
  });
  final String label;
  final String value;
  final Color valueColor;
  final Color labelColor;
  final double valueFontSize;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Padding(
          // flomo 风格：统计数字直接排在背景上，不再套浅色底块
          padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                value,
                maxLines: 1,
                style: AppTextStyles.tabular(
                  AppTextStyles.custom(
                    context,
                    valueFontSize,
                    fontWeight: FontWeight.w600,
                    color: valueColor,
                    height: 1.1,
                  ),
                ),
              ),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.custom(
                  context,
                  10,
                  color: labelColor,
                  letterSpacing: 0.1,
                  height: 1.2,
                ),
              ),
            ],
          ),
        ),
      );
}

/// 发丝竖分隔线：只在指标之间切一刀，不做成实心分割块。
class _HairlineDivider extends StatelessWidget {
  const _HairlineDivider({required this.color, this.height = 24});
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 0.75,
        height: height,
        child: ColoredBox(color: color),
      );
}

class _HeatmapState extends State<Heatmap> with SingleTickerProviderStateMixin {
  // 每页展示的自然月数：三个月窗口
  static const int _monthsPerPage = 3;
  static const double _cellGap = 2.0;

  /// 水墨晕染入场 / 翻页波浪：单控制器驱动，列级错峰。
  static const Duration _revealDuration = Duration(milliseconds: 290);
  static const double _revealStagger = 0.55;
  static const double _revealShift = 12;

  // DateFormat 构造有开销，热力图每帧会用到多次，这里复用同一批实例。
  static final DateFormat _zhMonthLabelFormat = DateFormat('yyyy年M月');
  static final DateFormat _enMonthLabelFormat = DateFormat(
    'MMMM yyyy',
    'en_US',
  );
  static final DateFormat _zhMonthShortFormat = DateFormat('M月');
  static final DateFormat _enMonthShortFormat = DateFormat('MMM', 'en_US');
  static final DateFormat _zhFullDateFormat = DateFormat('yyyy年MM月dd日');
  static final DateFormat _enFullDateFormat = DateFormat(
    'MMM dd, yyyy',
    'en_US',
  );

  // 0 = 最近一页，1 = 再往前翻一页
  int _pageOffset = 0;

  // 选中的热力格（点击查看当日详情）；翻页 / 再点同一格 / 关闭时清空。
  DateTime? _selectedDate;

  late final AnimationController _revealController;
  // 向历史翻页时列从右向左晕开，回到最近区间/首显时从左向右。
  bool _revealBackwards = false;
  bool _reduceMotion = false;
  bool _revealStarted = false;

  // 获取本地化的日期格式
  DateFormat _getDateFormat(BuildContext context) {
    final isZh =
        AppLocalizationsSimple.of(context)?.locale.languageCode == 'zh';
    return isZh ? _zhMonthLabelFormat : _enMonthLabelFormat;
  }

  DateFormat _getFullDateFormat(BuildContext context) {
    final isZh =
        AppLocalizationsSimple.of(context)?.locale.languageCode == 'zh';
    return isZh ? _zhFullDateFormat : _enFullDateFormat;
  }

  // 纯净中性灰 → 清透翡翠绿 5 档色阶（0 = 无活动）。
  static const List<Color> lightModeColors = [
    Color(0xFFEBEBEF), // 中性浅灰 - 无活动
    Color(0xFFD3F0E0), // 翡翠绿 1 档
    Color(0xFF95DAB5), // 翡翠绿 2 档
    Color(0xFF56C08A), // 翡翠绿 3 档
    Color(0xFF268E5B), // 翡翠绿 - 最深
  ];

  // 深色模式下的翡翠绿阶（纯黑 OLED 底上逐档提亮）
  static const List<Color> darkModeColors = [
    Color(0xFF1F1F22), // 抬升中性灰 - 无活动
    Color(0xFF123322), // 翡翠绿 1 档
    Color(0xFF195236), // 翡翠绿 2 档
    Color(0xFF24784E), // 翡翠绿 3 档
    Color(0xFF38B274), // 翡翠绿 - 最深
  ];

  // 区间末尾（含）：最近一页是今天，往前翻按整页（3 个自然月）回退
  DateTime get _rangeEnd {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (_pageOffset == 0) {
      return today;
    }
    // 上一页的最后一天 = 当前月往前 (offset*3 - 1) 个月的月末
    return DateTime(
      today.year,
      today.month - _pageOffset * _monthsPerPage + 1,
      0,
    );
  }

  // 区间起始：末尾往前推 3 个自然月，再对齐到周一（列 = 周，行 = 周一…周日）
  DateTime get _rangeStart {
    final end = _rangeEnd;
    final firstOfMonth = DateTime(end.year, end.month - (_monthsPerPage - 1));
    return firstOfMonth.subtract(Duration(days: firstOfMonth.weekday - 1));
  }

  int get _weekCount {
    final days = _rangeEnd.difference(_rangeStart).inDays + 1;
    return (days / 7).ceil();
  }

  // 不能再往未来翻
  bool get _canGoNext => _pageOffset > 0;

  @override
  void initState() {
    super.initState();
    _revealController = AnimationController(
      vsync: this,
      duration: _revealDuration,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) {
      // 减弱动态效果：直接呈终态，不留任何过渡帧。
      _revealController.value = 1;
      return;
    }
    if (!_revealStarted) {
      _revealStarted = true;
      _revealController.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _revealController.dispose();
    super.dispose();
  }

  void _previousPage() {
    HapticFeedback.selectionClick();
    setState(() {
      _pageOffset++;
      _selectedDate = null;
      _revealBackwards = true;
    });
    _playReveal();
  }

  void _nextPage() {
    if (!_canGoNext) {
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _pageOffset--;
      _selectedDate = null;
      _revealBackwards = false;
    });
    _playReveal();
  }

  void _backToLatestPage() {
    if (_pageOffset == 0) {
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _pageOffset = 0;
      _selectedDate = null;
      _revealBackwards = false;
    });
    _playReveal();
  }

  /// 翻页只重放当前这一份网格的晕开动画：不保留旧子树，单帧内即可见新页。
  void _playReveal() {
    if (_reduceMotion) {
      _revealController.value = 1;
      return;
    }
    _revealController.forward(from: 0);
  }

  void _toggleCellSelection(DateTime date) {
    HapticFeedback.selectionClick();
    setState(() {
      _selectedDate = _isSameDay(_selectedDate, date) ? null : date;
    });
  }

  void _clearSelection() {
    if (_selectedDate == null) {
      return;
    }
    setState(() => _selectedDate = null);
  }

  // 计算总字数、记录天数、今日三项与每日热力格：
  // 合成一次遍历，并只用整数日期键，避免逐条 DateFormat 格式化。
  // 不做跨帧缓存：`widget.notes` 可能被原地增删或替换元素，没有可靠版本号，
  // 缓存旧结果会显示陈旧数据；单遍扫描已是最低成本。
  _HeatmapStats _computeStats() {
    final todayKey = _dayKey(DateTime.now());
    final dailyCounts = <int, int>{};
    final todayTags = <String>{};
    var totalWords = 0;
    var todayWords = 0;
    var todayNoteCount = 0;
    var latestUpdatedMs = 0;

    for (final note in widget.notes) {
      totalWords += note.content.length;

      final createdKey = _dayKey(note.createdAt);
      dailyCounts[createdKey] = (dailyCounts[createdKey] ?? 0) + 1;

      final updatedMs = note.updatedAt.millisecondsSinceEpoch;
      if (updatedMs > latestUpdatedMs) {
        latestUpdatedMs = updatedMs;
      }

      if (createdKey == todayKey) {
        todayWords += _getActualWordCount(note.content);
        todayNoteCount++;
        todayTags.addAll(note.tags);
      }
    }

    return _HeatmapStats(
      totalWords: totalWords,
      // dailyCounts 的键即唯一创建日，无需再单独去重一遍
      totalDays: dailyCounts.length,
      todayWords: todayWords,
      todayNoteCount: todayNoteCount,
      todayTagCount: todayTags.length,
      dailyCounts: dailyCounts,
      latestUpdatedMs: latestUpdatedMs,
    );
  }

  // 当前区间内的最大日计数（只影响配色深浅），区间外数据本来就取 0。
  int _maxCountInRange(Map<int, int> dailyCounts) {
    final end = _rangeEnd;
    var day = _rangeStart;
    var max = 0;
    while (!day.isAfter(end)) {
      final count = dailyCounts[_dayKey(day)] ?? 0;
      if (count > max) {
        max = count;
      }
      day = DateTime(day.year, day.month, day.day + 1);
    }
    return max;
  }

  // 🎯 大厂标准：只统计实际文字（去除Markdown语法、标点、空格）
  int _getActualWordCount(String content) {
    if (content.isEmpty) {
      return 0;
    }

    var cleaned = content;

    // 移除Markdown语法
    cleaned = cleaned.replaceAll(_imagePattern, ''); // 图片
    cleaned = cleaned.replaceAll(_linkPattern, r'$1'); // 链接，保留文字
    cleaned = cleaned.replaceAll(_codeBlockPattern, ''); // 代码块
    cleaned = cleaned.replaceAll(_inlineCodePattern, ''); // 行内代码
    cleaned = cleaned.replaceAll(_symbolPattern, ''); // 符号

    // 移除标点符号和空格
    cleaned = cleaned.replaceAll(_punctuationPattern, '');

    // 返回纯文字字符数
    return cleaned.length;
  }

  // 格式化数字（大于1000时显示为k）
  String _formatNumber(int number) {
    if (number >= 1000) {
      return '${(number / 1000).toStringAsFixed(1)}k';
    }
    return number.toString();
  }

  @override
  Widget build(BuildContext context) {
    // 获取当前主题模式
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final textColor =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final secondaryTextColor = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    final primaryColor =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final l10n = AppLocalizationsSimple.of(context);

    // 全部指标共用同一次遍历（原实现每个指标各跑一遍，约 7 遍）。
    final stats = _computeStats();
    // 区间内单日峰值只算一次，配色与详情胶囊共用。
    final maxCount = _maxCountInRange(stats.dailyCounts);
    // 本地化日期格式器每帧只建/取一次，供 98 个热力格的 Tooltip 复用。
    final fullDateFormat = _getFullDateFormat(context);

    // 生成一个更可靠的key，同时考虑笔记数量和最近的更新时间
    // 注意：无笔记时必须用固定值，用 now() 会让 key 每次 build 都变，
    // 导致热力图整棵子树（Tooltip + 统计卡）反复重建。
    // 翻页不进 key：翻页必须在单帧内换页，且动画只作用在当前这份新网格上。
    final uniqueKey = ValueKey(
      'heatmap-${widget.notes.length}-${stats.latestUpdatedMs}',
    );

    return Container(
      key: uniqueKey,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        // 纯中性卡片（亮 #FFFFFF / 暗 #161618）+ 发丝描边
        color: isDarkMode ? AppTheme.darkCardColor : AppTheme.surfaceColor,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(
          color: AppTheme.hairlineColor(isDarkMode),
          width: 0.75,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 第一层：通透编辑式全局指标（大号等宽数字 + 发丝竖线）
          Row(
            children: [
              _StatCardWidget(
                label: l10n?.totalWords ?? '总字数',
                value: _formatNumber(stats.totalWords),
                valueColor: textColor,
                labelColor: secondaryTextColor.withValues(alpha: 0.85),
                valueFontSize: 17,
              ),
              _HairlineDivider(color: AppTheme.hairlineColor(isDarkMode)),
              _StatCardWidget(
                label: l10n?.totalNotes ?? '笔记数',
                value: _formatNumber(widget.totalNotes ?? widget.notes.length),
                valueColor: textColor,
                labelColor: secondaryTextColor.withValues(alpha: 0.85),
                valueFontSize: 17,
              ),
              _HairlineDivider(color: AppTheme.hairlineColor(isDarkMode)),
              _StatCardWidget(
                label: l10n?.totalDays ?? '记录天数',
                value: _formatNumber(stats.totalDays),
                valueColor: textColor,
                labelColor: secondaryTextColor.withValues(alpha: 0.85),
                valueFontSize: 17,
              ),
            ],
          ),
          const SizedBox(height: 10),

          // 区间标题与翻页控件
          Row(
            children: [
              _PressScale(
                child: GlassCircleButton(
                  icon: Icons.chevron_left,
                  size: 26,
                  iconSize: 16,
                  onTap: _previousPage,
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    // 区间标题（三个月窗口，例如「2026年5月 - 2026年10月」）
                    Flexible(
                      child: Text(
                        _rangeLabel(context),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: AppTextStyles.labelSmall(
                          context,
                          fontWeight: FontWeight.w600,
                          color: textColor,
                        ),
                      ),
                    ),
                    if (_pageOffset > 0) ...[
                      const SizedBox(width: 6),
                      _buildTodayCapsule(context, isDarkMode: isDarkMode),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 4),
              _PressScale(
                child: GlassCircleButton(
                  icon: Icons.chevron_right,
                  size: 26,
                  iconSize: 16,
                  onTap: _canGoNext ? _nextPage : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // 第二层：轻透素纸日历面板
          _buildCalendarPanel(
            context,
            dailyCounts: stats.dailyCounts,
            maxCount: maxCount,
            fullDateFormat: fullDateFormat,
            isDarkMode: isDarkMode,
            secondaryTextColor: secondaryTextColor,
          ),
          const SizedBox(height: 8),

          // 图例 / 当日详情胶囊（AnimatedSwitcher 平滑切换）
          _buildFooter(
            context,
            isDarkMode: isDarkMode,
            dailyCounts: stats.dailyCounts,
            maxCount: maxCount,
            fullDateFormat: fullDateFormat,
            secondaryTextColor: secondaryTextColor,
          ),
          const SizedBox(height: 8),

          // 第三层：今日脉搏摘要条
          _buildTodayPulse(
            context,
            stats: stats,
            isDarkMode: isDarkMode,
            primaryColor: primaryColor,
            secondaryTextColor: secondaryTextColor,
          ),
        ],
      ),
    );
  }

  /// 淡化出现的历史页「今 / Today」回今天胶囊。
  Widget _buildTodayCapsule(
    BuildContext context, {
    required bool isDarkMode,
  }) {
    final isZh =
        AppLocalizationsSimple.of(context)?.locale.languageCode == 'zh';
    final accent =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final capsule = Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: const BorderRadius.all(Radius.circular(AppRadius.pill)),
        onTap: _backToLatestPage,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: isDarkMode ? 0.16 : 0.10),
            borderRadius: const BorderRadius.all(
              Radius.circular(AppRadius.pill),
            ),
            border: Border.all(
              color: accent.withValues(alpha: 0.35),
              width: 0.75,
            ),
          ),
          child: Text(
            isZh ? '今' : 'Today',
            maxLines: 1,
            style: AppTextStyles.custom(
              context,
              10,
              fontWeight: FontWeight.w600,
              color: accent,
              height: 1.2,
            ),
          ),
        ),
      ),
    );
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: _reduceMotion ? Duration.zero : AppTheme.motionFast,
      curve: AppTheme.motionCurve,
      builder: (context, value, child) => Opacity(opacity: value, child: child),
      child: capsule,
    );
  }

  /// 轻透素纸面板 + 月标签 + 7 行 × N 列热力网格。
  Widget _buildCalendarPanel(
    BuildContext context, {
    required Map<int, int> dailyCounts,
    required int maxCount,
    required DateFormat fullDateFormat,
    required bool isDarkMode,
    required Color secondaryTextColor,
  }) {
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        // 卡片内的轻量中性内嵌面板，不带阴影。
        color:
            isDarkMode ? AppTheme.darkSurfaceColor : AppTheme.backgroundColor,
        borderRadius: const BorderRadius.all(
          Radius.circular(AppRadius.md),
        ),
        border: Border.all(
          color: AppTheme.hairlineColor(isDarkMode),
          width: 0.75,
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          const weekdayLabelWidth = 16.0;
          final columns = _weekCount;
          final gridWidth = constraints.maxWidth - weekdayLabelWidth;
          // 13 列时格宽约 22dp；上限给到 26 保证仍然铺满，不回到留白状态
          final cell = ((gridWidth - _cellGap * (columns - 1)) / columns).clamp(
            7.0,
            26.0,
          );
          final start = _rangeStart;
          final end = _rangeEnd;
          final todayKey = _dayKey(DateTime.now());

          DateTime dateAt(int week, int weekday) => start.add(
                Duration(days: week * 7 + weekday),
              );

          // 月份标签：某一列的周一跨入新月份时，在这列上方标一次。
          // 标签比格子宽，必须用 Stack 绝对定位 —— 放进 Row 会把行撑爆。
          final monthLabels = <int, String>{};
          var lastMonthKey = 0;
          final startIsMonthStart = start.day == 1;
          for (var week = 0; week < columns; week++) {
            final first = dateAt(week, 0);
            final key = first.year * 100 + first.month;
            if (key == lastMonthKey) {
              continue;
            }
            lastMonthKey = key;
            // 起始月只占了半周时不标，保证顶部只出现 3 个月份
            if (week == 0 && !startIsMonthStart) {
              continue;
            }
            monthLabels[week] = _monthShortLabel(context, first);
          }

          const weekdayLabels = ['一', '二', '三', '四', '五', '六', '日'];

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 月份标签行
              SizedBox(
                height: 12,
                child: Row(
                  children: [
                    const SizedBox(width: weekdayLabelWidth),
                    Expanded(
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          for (final entry in monthLabels.entries)
                            Positioned(
                              left: entry.key * (cell + _cellGap),
                              top: 0,
                              child: Text(
                                entry.value,
                                maxLines: 1,
                                softWrap: false,
                                style: AppTextStyles.custom(
                                  context,
                                  8,
                                  color: secondaryTextColor.withValues(
                                    alpha: 0.7,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),

              // 列 = 周，行 = 周一…周日；列级动画，行级布局交给 Row。
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Column(
                    children: [
                      for (var weekday = 0; weekday < 7; weekday++)
                        SizedBox(
                          width: weekdayLabelWidth,
                          height: cell + (weekday == 6 ? 0 : _cellGap),
                          child: weekday.isEven
                              ? Text(
                                  weekdayLabels[weekday],
                                  style: AppTextStyles.custom(
                                    context,
                                    8,
                                    color: secondaryTextColor.withValues(
                                      alpha: 0.6,
                                    ),
                                  ),
                                )
                              : null,
                        ),
                    ],
                  ),
                  for (var week = 0; week < columns; week++)
                    _buildRevealColumn(
                      index: week,
                      columns: columns,
                      child: Column(
                        children: [
                          for (var weekday = 0; weekday < 7; weekday++)
                            Padding(
                              padding: EdgeInsets.only(
                                right: week == columns - 1 ? 0 : _cellGap,
                                bottom: weekday == 6 ? 0 : _cellGap,
                              ),
                              child: SizedBox(
                                width: cell,
                                height: cell,
                                child: _buildHeatCell(
                                  context: context,
                                  date: dateAt(week, weekday),
                                  cell: cell,
                                  fullDateFormat: fullDateFormat,
                                  dailyCounts: dailyCounts,
                                  maxCount: maxCount,
                                  isDarkMode: isDarkMode,
                                  inRange: !dateAt(week, weekday).isAfter(end),
                                  isToday: _dayKey(dateAt(week, weekday)) ==
                                      todayKey,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  /// 单列的水墨晕开：scale 0.90 → 1、opacity 0.35 → 1、轻微方向位移。
  ///
  /// `AnimatedBuilder` 只重建这一层包装，格子子树作为 `child` 直接复用，
  /// 动画帧既不会触发外层 build，也不会再扫一遍 `widget.notes`。
  Widget _buildRevealColumn({
    required int index,
    required int columns,
    required Widget child,
  }) {
    if (_reduceMotion) {
      return child;
    }
    final begin = (index / columns) * _revealStagger;
    final interval = Interval(
      begin,
      (begin + (1 - _revealStagger)).clamp(0.0, 1.0),
      curve: AppTheme.motionCurve,
    );
    return AnimatedBuilder(
      animation: _revealController,
      child: child,
      builder: (context, child) {
        final t = interval.transform(_revealController.value);
        if (t >= 1) {
          return child!;
        }
        final shift = (_revealBackwards ? 1.0 : -1.0) * _revealShift * (1 - t);
        return Opacity(
          opacity: 0.35 + 0.65 * t,
          child: Transform.translate(
            offset: Offset(shift, 0),
            child: Transform.scale(scale: 0.9 + 0.1 * t, child: child),
          ),
        );
      },
    );
  }

  /// 图例 / 选中格详情：AnimatedSwitcher 平滑切换，不保留旧网格子树。
  Widget _buildFooter(
    BuildContext context, {
    required bool isDarkMode,
    required Map<int, int> dailyCounts,
    required int maxCount,
    required DateFormat fullDateFormat,
    required Color secondaryTextColor,
  }) {
    final selectedDate = _selectedDate;
    return SizedBox(
      height: 24,
      child: AnimatedSwitcher(
        duration: _reduceMotion ? Duration.zero : AppTheme.motionNormal,
        switchInCurve: AppTheme.motionCurve,
        switchOutCurve: AppTheme.motionCurve,
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: Alignment.centerLeft,
          children: <Widget>[
            ...previousChildren,
            if (currentChild != null) currentChild,
          ],
        ),
        child: selectedDate == null
            ? _buildActivityLegend(context, isDarkMode: isDarkMode)
            : _buildSelectedDayCapsule(
                context,
                date: selectedDate,
                count: dailyCounts[_dayKey(selectedDate)] ?? 0,
                maxCount: maxCount,
                isDarkMode: isDarkMode,
                fullDateFormat: fullDateFormat,
              ),
      ),
    );
  }

  Widget _buildActivityLegend(
    BuildContext context, {
    required bool isDarkMode,
  }) {
    final palette = isDarkMode ? darkModeColors : lightModeColors;
    final secondaryTextColor = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    return Row(
      key: const ValueKey('heatmap-activity-legend'),
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Flexible(
          child: Text(
            '${AppLocalizationsSimple.of(context)?.activityLevel ?? '活跃度'}: ',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.custom(
              context,
              8,
              color: secondaryTextColor.withValues(alpha: 0.6),
            ),
          ),
        ),
        for (final color in palette.skip(1))
          Container(
            width: 7,
            height: 7,
            margin: const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
      ],
    );
  }

  Widget _buildSelectedDayCapsule(
    BuildContext context, {
    required DateTime date,
    required int count,
    required int maxCount,
    required bool isDarkMode,
    required DateFormat fullDateFormat,
  }) {
    final l10n = AppLocalizationsSimple.of(context);
    final textColor =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final hairline = AppTheme.hairlineColor(isDarkMode);
    return Row(
      key: ValueKey('heatmap-selected-${_dayKey(date)}'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(8, 3, 4, 3),
          decoration: BoxDecoration(
            color: isDarkMode
                ? AppTheme.darkSurfaceRaisedColor
                : AppTheme.backgroundColor,
            borderRadius: const BorderRadius.all(
              Radius.circular(AppRadius.pill),
            ),
            border: Border.all(color: hairline, width: 0.75),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _getHeatmapColor(count, maxCount, isDarkMode),
                  border: Border.all(
                    color: hairline,
                    width: 0.5,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  fullDateFormat.format(date),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.custom(
                    context,
                    10,
                    fontWeight: FontWeight.w600,
                    color: textColor,
                    height: 1.2,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                l10n?.notesCountFormatted(count) ?? '$count 条笔记',
                maxLines: 1,
                style: AppTextStyles.custom(
                  context,
                  10,
                  color: textColor.withValues(alpha: 0.7),
                  height: 1.2,
                ),
              ),
              const SizedBox(width: 2),
              InkWell(
                borderRadius: const BorderRadius.all(
                  Radius.circular(AppRadius.pill),
                ),
                onTap: _clearSelection,
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: Icon(
                    Icons.close,
                    size: 11,
                    color: textColor.withValues(alpha: 0.6),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 第三层：今日脉搏摘要条（今日有产出 → 主墨，0 → 柔和墨灰）。
  Widget _buildTodayPulse(
    BuildContext context, {
    required _HeatmapStats stats,
    required bool isDarkMode,
    required Color primaryColor,
    required Color secondaryTextColor,
  }) {
    final l10n = AppLocalizationsSimple.of(context);
    final isZh = l10n?.locale.languageCode == 'zh';
    final hasOutput = stats.todayNoteCount > 0;
    final valueColor =
        hasOutput ? primaryColor : secondaryTextColor.withValues(alpha: 0.75);
    final labelColor = secondaryTextColor.withValues(alpha: 0.8);
    final hairline = AppTheme.hairlineColor(isDarkMode);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color:
            isDarkMode ? AppTheme.darkSurfaceColor : AppTheme.backgroundColor,
        borderRadius: const BorderRadius.all(
          Radius.circular(AppRadius.md),
        ),
        border: Border.all(color: hairline, width: 0.75),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 4),
            child: Text(
              isZh == true ? '今日脉搏' : 'Today',
              maxLines: 1,
              style: AppTextStyles.custom(
                context,
                9,
                fontWeight: FontWeight.w600,
                color: labelColor,
                letterSpacing: 0.2,
                height: 1.2,
              ),
            ),
          ),
          Row(
            children: [
              _StatCardWidget(
                label: l10n?.todayWords ?? '今日字数',
                value: _formatNumber(stats.todayWords),
                valueColor: valueColor,
                labelColor: labelColor,
                valueFontSize: 15,
              ),
              _HairlineDivider(color: hairline, height: 22),
              _StatCardWidget(
                label: l10n?.todayNewNotes ?? '新增笔记',
                value: _formatNumber(stats.todayNoteCount),
                valueColor: valueColor,
                labelColor: labelColor,
                valueFontSize: 15,
              ),
              _HairlineDivider(color: hairline, height: 22),
              _StatCardWidget(
                label: l10n?.todayNewTags ?? '新增标签',
                value: _formatNumber(stats.todayTagCount),
                valueColor: valueColor,
                labelColor: labelColor,
                valueFontSize: 15,
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 列上方的短月份标签（"5月" / "May"），避免比格子宽太多而互相压叠。
  String _monthShortLabel(BuildContext context, DateTime date) {
    final isZh =
        AppLocalizationsSimple.of(context)?.locale.languageCode == 'zh';
    return (isZh ? _zhMonthShortFormat : _enMonthShortFormat).format(date);
  }

  /// 区间标题：与顶部月份标签保持一致，起始月残缺时从下一个整月算起。
  String _rangeLabel(BuildContext context) {
    final format = _getDateFormat(context);
    var start = _rangeStart;
    if (start.day != 1) {
      start = DateTime(start.year, start.month + 1);
    }
    final end = _rangeEnd;
    if (start.year == end.year && start.month == end.month) {
      return format.format(end);
    }
    return '${format.format(start)} - ${format.format(end)}';
  }

  /// 单个热力格（A-11：从 GridView.builder 的 itemBuilder 抽出，供 Row/Column 复用）
  Widget _buildHeatCell({
    required BuildContext context,
    required DateTime date,
    required double cell,
    required DateFormat fullDateFormat,
    required Map<int, int> dailyCounts,
    required int maxCount,
    required bool isDarkMode,
    required bool inRange,
    required bool isToday,
  }) {
    // 区间外的末周溢出格不参与统计：dailyCounts 含全库日期，直接用会把
    // 区间外的真实条数泄露到淡格 Tooltip 上。
    final count = inRange ? (dailyCounts[_dayKey(date)] ?? 0) : 0;
    final selected = _isSameDay(_selectedDate, date);
    final palette = isDarkMode ? darkModeColors : lightModeColors;
    final accent =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final radius = (cell * 0.28).clamp(3.0, 5.5);
    final level = _heatLevel(count, maxCount);

    final baseColor = inRange
        ? _getHeatmapColor(count, maxCount, isDarkMode)
        : (widget.cellColor ?? palette[0]).withValues(alpha: 0.28);

    // Level 3–4 只在活跃底色上方叠一层极轻白色柔光；柔光必须落在
    // 不透明的底色渐变里，否则格子会被透明渐变冲成纸白。
    final hasSheen = inRange && level >= 3;
    final sheenColor = hasSheen
        ? Color.alphaBlend(
            Colors.white.withValues(alpha: isDarkMode ? 0.10 : 0.16),
            baseColor,
          )
        : baseColor;

    // 边线层级：选中 > 今日 > 无活动发丝内框 > 无
    Color? borderColor;
    var borderWidth = 0.0;
    if (selected) {
      borderColor = accent.withValues(alpha: 0.9);
      borderWidth = 1.2;
    } else if (isToday && inRange) {
      borderColor = (count > 0 ? AppTheme.warmStoneColor : accent).withValues(
        alpha: count > 0 ? 0.95 : 0.55,
      );
      borderWidth = 1.0;
    } else if (inRange && count == 0) {
      borderColor = AppTheme.hairlineColor(isDarkMode);
      borderWidth = 0.75;
    }

    return Tooltip(
      message:
          '${fullDateFormat.format(date)}: ${AppLocalizationsSimple.of(context)?.notesCountFormatted(count) ?? '$count 条笔记'}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // 越界淡格不可点选；其余格子点击即看当日详情。
        onTap: inRange ? () => _toggleCellSelection(date) : null,
        child: AnimatedScale(
          scale: selected ? 1.16 : 1.0,
          duration:
              _reduceMotion ? Duration.zero : const Duration(milliseconds: 180),
          curve: Curves.easeOutBack,
          child: DecoratedBox(
            decoration: BoxDecoration(
              // 同时设置 `color` 与 `gradient` 时 Flutter 会忽略 `color`：
              // 有渐变就只给渐变，避免透明渐变吃掉活跃底色。
              color: hasSheen ? null : baseColor,
              borderRadius: BorderRadius.all(Radius.circular(radius)),
              border: borderWidth == 0
                  ? null
                  : Border.all(color: borderColor!, width: borderWidth),
              // Level 3–4 只加极轻顶部柔光，不做廉价外发光。
              gradient: hasSheen
                  ? LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [sheenColor, baseColor],
                    )
                  : null,
            ),
            child: SizedBox.expand(
              child: isToday && inRange && count == 0
                  ? Center(
                      child: Container(
                        width: 2.2,
                        height: 2.2,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: accent.withValues(alpha: 0.6),
                        ),
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }

  /// 青瓷印泥色阶档位（0 = 无活动，4 = 最深）。
  int _heatLevel(int count, int maxCount) {
    if (count <= 0) {
      return 0;
    }
    if (maxCount <= 1) {
      return 1;
    }
    if (count == maxCount) {
      return 4;
    }
    final ratio = count / maxCount;
    return ((ratio * 3).round() + 1).clamp(1, 4);
  }

  Color _getHeatmapColor(int count, int maxCount, bool isDarkMode) {
    final colors = isDarkMode ? darkModeColors : lightModeColors;

    // 无活动返回纸墨灰
    if (count == 0) {
      return widget.cellColor ?? colors[0];
    }
    return colors[_heatLevel(count, maxCount)];
  }
}

/// 轻按微缩：`Listener` 只旁听指针，不参与手势竞技场，不会抢走按钮的点击。
class _PressScale extends StatefulWidget {
  const _PressScale({required this.child});
  final Widget child;

  @override
  State<_PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<_PressScale> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) {
      return;
    }
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Listener(
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: _pressed ? 0.92 : 1,
        duration: reduceMotion ? Duration.zero : AppTheme.motionFast,
        curve: AppTheme.motionCurve,
        child: widget.child,
      ),
    );
  }
}
