import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/periodic_review_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/press_scale.dart';
import 'package:inkpaper/widgets/sidebar.dart';
import 'package:provider/provider.dart';

/// 周回顾 / 月回顾：统计当前周期，并让 AI 写一段回顾。
class PeriodicReviewScreen extends StatefulWidget {
  const PeriodicReviewScreen({super.key});

  @override
  State<PeriodicReviewScreen> createState() => _PeriodicReviewScreenState();
}

class _PeriodicReviewScreenState extends State<PeriodicReviewScreen> {
  final PeriodicReviewService _service = PeriodicReviewService();

  ReviewPeriod _period = ReviewPeriod.week;
  PeriodicReviewResult? _result;
  bool _isLoading = false;
  String? _error;

  /// 生成时笔记集合的指纹（条数 + 最新时间）：
  /// 首页数据是分页加载的，进页面时笔记可能还没读完，之前会直接判定
  /// "这个周期还没有笔记"；数据到位后要能自动重算。
  String? _notesFingerprint;
  Timer? _refreshDebounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _generate();
      }
    });
  }

  @override
  void dispose() {
    _refreshDebounce?.cancel();
    super.dispose();
  }

  String _fingerprintOf(List<Note> notes) {
    var latest = 0;
    for (final note in notes) {
      final millis = note.displayTime.millisecondsSinceEpoch;
      if (millis > latest) {
        latest = millis;
      }
    }
    return '${notes.length}_$latest';
  }

  /// 笔记集合变了（首次加载完成 / 刚写了新笔记）就重算，防抖避免连续触发
  void _syncNotesFingerprint(String fingerprint) {
    if (_isLoading) {
      return;
    }
    if (_notesFingerprint == null) {
      _notesFingerprint = fingerprint;
      return;
    }
    if (_notesFingerprint == fingerprint) {
      return;
    }
    _refreshDebounce?.cancel();
    _refreshDebounce = Timer(const Duration(milliseconds: 400), () {
      if (mounted) {
        _generate();
      }
    });
  }

  Future<void> _generate({bool force = false}) async {
    if (_isLoading) {
      return;
    }
    final provider = Provider.of<AppProvider>(context, listen: false);
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final result = await _service.generate(
        config: provider.appConfig,
        allNotes: provider.notes,
        period: _period,
        forceRefresh: force,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _result = result;
        _isLoading = false;
        _notesFingerprint = _fingerprintOf(provider.notes);
      });
    } on Object catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = '生成失败：$e';
        _isLoading = false;
      });
    }
  }

  void _switchPeriod(ReviewPeriod period) {
    if (period == _period) {
      return;
    }
    setState(() {
      _period = period;
      _result = null;
    });
    _generate();
  }

  Future<void> _copySummary(String content) async {
    if (content.trim().isEmpty) {
      return;
    }
    await Clipboard.setData(ClipboardData(text: content));
    if (!mounted) {
      return;
    }
    SnackBarUtils.showSuccess(
      context,
      AppLocalizationsSimple.of(context)?.periodicReviewCopied ?? '已复制',
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context);

    return GlassScaffold(
      drawer: const Sidebar(),
      appBar: GlassScaffold.buildGlassAppBar(
        context,
        showMenuButton: true,
        title: l10n?.periodicReview ?? '周期回顾',
        actions: [
          IconButton(
            tooltip: l10n?.reviewRegenerate ?? '重新生成',
            icon: const Icon(Icons.refresh_rounded, size: 22),
            onPressed: _isLoading ? null : () => _generate(force: true),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Consumer<AppProvider>(
        builder: (context, appProvider, _) {
          if (appProvider.isLoading) {
            return const Center(child: CircularProgressIndicator());
          }
          _syncNotesFingerprint(_fingerprintOf(appProvider.notes));
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              _buildPeriodSwitcher(),
              const SizedBox(height: 12),
              if (_error != null) _buildError(_error!),
              if (_result == null)
                _buildLoading()
              else if (_result!.stats.isEmpty)
                _buildEmpty(_result!)
              else ...[
                _buildStatsCard(_result!),
                const SizedBox(height: 12),
                if (_result!.stats.tagCounts.isNotEmpty) ...[
                  _buildTagCard(_result!),
                  const SizedBox(height: 12),
                ],
                _buildSummaryCard(_result!),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildPeriodSwitcher() {
    final l10n = AppLocalizationsSimple.of(context);
    final items = <(ReviewPeriod, String)>[
      (ReviewPeriod.week, l10n?.last7Days ?? '近7天'),
      (ReviewPeriod.month, l10n?.last30Days ?? '近30天'),
    ];

    // 素纸青瓷胶囊：滚动容器里的 LiquidGlassLayer 会在位移 / 滚动后把底面
    // 画到组原点，所以这里用纯盒模型自绘。
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (final item in items) ...[
          _buildPeriodPill(period: item.$1, label: item.$2),
          if (item.$1 != items.last.$1) const SizedBox(width: 8),
        ],
      ],
    );
  }

  Widget _buildPeriodPill({
    required ReviewPeriod period,
    required String label,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final selected = _period == period;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final radius = BorderRadius.circular(18);
    final paper = isDark ? AppTheme.darkCardColor : AppTheme.surfaceColor;
    final fill = selected
        ? Color.alphaBlend(
            accent.withValues(alpha: isDark ? 0.18 : 0.12),
            paper.withValues(alpha: isDark ? 0.82 : 0.88),
          )
        : paper.withValues(alpha: isDark ? 0.72 : 0.78);
    final border = selected
        ? BorderSide(
            color: accent.withValues(alpha: isDark ? 0.36 : 0.28),
            width: 0.75,
          )
        : AppTheme.hairlineBorder(isDark);

    return Semantics(
      key: ValueKey<String>('periodicReviewPeriodPill_${period.name}'),
      button: true,
      selected: selected,
      child: AnimatedContainer(
        key: ValueKey<String>(
          'periodicReviewPeriodPillSurface_${period.name}',
        ),
        duration: AppTheme.motionFast,
        curve: AppTheme.motionCurve,
        decoration: BoxDecoration(
          color: fill,
          borderRadius: radius,
          border: Border.fromBorderSide(border),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            borderRadius: radius,
            onTap: () => _switchPeriod(period),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 9,
                ),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Text(
                    label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: 13.5,
                      height: 1.2,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? accent : theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 英雄统计卡：轻量纸卡，随自身盒模型落在滚动容器里。
  ///
  /// 这里曾用 [GlassPanel]，`LiquidGlassLayer` 在 ListView 中会把玻璃底面
  /// 画到捕获时的原点，真机上下移裁切后剩一块深灰半截框。
  Widget _buildStatsCard(PeriodicReviewResult result) {
    final theme = Theme.of(context);
    final stats = result.stats;

    return PaperSurfaceCard(
      key: const ValueKey<String>('periodicReviewStatsCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${result.range.shortLabel} · ${stats.noteCount} 条',
            style: theme.textTheme.titleSmall?.copyWith(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _metric('笔记', '${stats.noteCount}', _deltaText(stats.noteDelta)),
              _metric(
                '活跃天数',
                '${stats.activeDays}',
                _deltaText(stats.activeDayDelta),
              ),
              _metric('字数', _formatCount(stats.charCount), null),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '日均 ${(stats.noteCount / result.range.days).toStringAsFixed(1)} 条',
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 12,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  String? _deltaText(int delta) {
    if (delta == 0) {
      return '持平';
    }
    return delta > 0 ? '+$delta' : '$delta';
  }

  String _formatCount(int count) {
    if (count >= 10000) {
      return '${(count / 10000).toStringAsFixed(1)}w';
    }
    if (count >= 1000) {
      return '${(count / 1000).toStringAsFixed(1)}k';
    }
    return '$count';
  }

  Widget _metric(String label, String value, String? delta) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                value,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  color: colors.onSurface,
                  height: 1.1,
                ),
              ),
              if (delta != null) ...[
                const SizedBox(width: 4),
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    delta,
                    style: TextStyle(
                      fontSize: 11,
                      color: delta.startsWith('+')
                          ? colors.primary
                          : (delta.startsWith('-')
                              ? AppTheme.errorColor
                              : colors.onSurfaceVariant),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  /// 关注点分布：轻量纸卡，长滚动不付背景读回的代价。
  Widget _buildTagCard(PeriodicReviewResult result) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;

    return PaperSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const GlassIconBadge(icon: Icons.local_offer_outlined),
              const SizedBox(width: 8),
              Text(
                '关注点',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in result.stats.tagCounts)
                // 胶囊自己不会动：套一层轻按微缩 + 水波纹，点下去有手感。
                PressScale(
                  pressedScale: 0.96,
                  child: Material(
                    color: accent.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(10),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      splashColor: accent.withValues(alpha: 0.14),
                      highlightColor: accent.withValues(alpha: 0.06),
                      onTap: () => context.pushNamed(
                        'tag-notes',
                        queryParameters: {'tag': entry.key},
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        child: Text(
                          '#${entry.key} ${entry.value}',
                          style: TextStyle(
                            fontSize: 12,
                            color: accent,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// 回顾正文：纸卡承载长文本，复制 / 重新生成收在卡底。
  Widget _buildSummaryCard(PeriodicReviewResult result) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = colors.primary;
    final secondary = colors.onSurfaceVariant;

    final paragraphs = result.content
        .split(RegExp(r'\n\s*\n'))
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();

    return PaperSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const GlassIconBadge(icon: Icons.insights_outlined),
              const SizedBox(width: 8),
              Text(
                '回顾',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: colors.onSurface,
                ),
              ),
              const Spacer(),
              Text(
                result.usedRemote ? 'AI 生成' : '本地统计',
                style: TextStyle(fontSize: 11, color: secondary),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (paragraphs.isEmpty)
            Text(
              '暂无内容',
              style: TextStyle(fontSize: 13, color: secondary),
            )
          else
            for (var i = 0; i < paragraphs.length; i++)
              Padding(
                padding: EdgeInsets.only(
                  bottom: i == paragraphs.length - 1 ? 0 : 12,
                ),
                child: Text(
                  paragraphs[i],
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.7,
                    color: colors.onSurface,
                  ),
                ),
              ),
          if (result.remoteError != null) ...[
            const SizedBox(height: 12),
            Text(
              'AI 调用失败，已降级为本地统计：${result.remoteError}',
              style: const TextStyle(fontSize: 11, color: AppTheme.errorColor),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              TextButton.icon(
                onPressed: _isLoading ? null : () => _generate(force: true),
                icon: Icon(Icons.refresh_rounded, size: 16, color: accent),
                label: Text(
                  AppLocalizationsSimple.of(context)?.reviewRegenerate ??
                      '重新生成',
                  style: TextStyle(fontSize: 13, color: accent),
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: () => _copySummary(result.content),
                icon: Icon(
                  Icons.copy_rounded,
                  size: 16,
                  color: secondary,
                ),
                label: Text(
                  AppLocalizationsSimple.of(context)?.reviewCopy ?? '复制',
                  style: TextStyle(fontSize: 13, color: secondary),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty(PeriodicReviewResult result) {
    final theme = Theme.of(context);
    final secondary = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(top: 80),
      child: Column(
        children: [
          const GlassIconBadge(
            icon: Icons.auto_stories_outlined,
            size: 64,
            iconSize: 30,
          ),
          const SizedBox(height: 16),
          Text(
            AppLocalizationsSimple.of(context)?.reviewNoNotes ?? '这个周期还没有笔记',
            style: TextStyle(fontSize: 14, color: secondary),
          ),
          const SizedBox(height: 8),
          // 把实际统计区间写出来，避免"我明明写了"和系统口径对不上
          Text(
            '统计范围：${result.range.shortLabel}',
            style: TextStyle(fontSize: 12, color: secondary),
          ),
        ],
      ),
    );
  }

  Widget _buildLoading() {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 80),
      child: Column(
        children: [
          const SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(height: 16),
          Text(
            AppLocalizationsSimple.of(context)?.reviewGenerating ?? '正在生成回顾…',
            style: TextStyle(
              fontSize: 13,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildError(String message) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        message,
        style: const TextStyle(fontSize: 13, color: AppTheme.errorColor),
      ),
    );
  }
}
