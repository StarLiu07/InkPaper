// 性能监控看板
// 用于查看应用性能指标

import 'package:flutter/material.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/services/observability_service.dart';
import 'package:inkpaper/services/performance_monitor_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/text_style_helper.dart';

class PerformanceDashboardScreen extends StatefulWidget {
  const PerformanceDashboardScreen({super.key});

  @override
  State<PerformanceDashboardScreen> createState() =>
      _PerformanceDashboardScreenState();
}

class _PerformanceDashboardScreenState
    extends State<PerformanceDashboardScreen> {
  Map<String, dynamic> _performanceReport = {};
  List<Map<String, dynamic>> _logs = [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  void _loadData() {
    setState(() {
      _performanceReport = PerformanceMonitorService().getPerformanceReport();
      _logs = StructuredLogger().getLogs();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context);
    final theme = Theme.of(context);
    final isDarkMode = theme.brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n?.performanceMonitoring ?? '性能监控'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadData,
            tooltip: l10n?.refreshData ?? '刷新',
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildPerformanceSection(isDarkMode),
          const SizedBox(height: 24),
          _buildLogsSection(isDarkMode),
          const SizedBox(height: 24),
          _buildTracingSection(isDarkMode),
        ],
      ),
    );
  }

  ShapeBorder _cardShape(bool isDarkMode) => RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: AppTheme.hairlineColor(isDarkMode)),
      );

  Widget _buildPerformanceSection(bool isDarkMode) {
    final accent =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    return Card(
      elevation: 0,
      shape: _cardShape(isDarkMode),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.speed_outlined, color: accent),
                const SizedBox(width: 8),
                Text(
                  AppLocalizationsSimple.of(context)?.performanceMetrics ??
                      '性能指标',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ],
            ),
            const Divider(height: 24),

            // FPS
            _buildMetricRow(
              AppLocalizationsSimple.of(context)?.currentFps ?? '当前FPS',
              (_performanceReport['current_fps'] as num?)?.toStringAsFixed(1) ??
                  '--',
              _getFpsColor(_performanceReport['current_fps'] as num?),
            ),

            // 各类操作平均耗时
            ..._buildMetricsList(),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildMetricsList() {
    final metrics = <Widget>[];

    _performanceReport.forEach((key, value) {
      if (key == 'current_fps') {
        return;
      }
      if (value is! Map) {
        return;
      }

      final avgMs = value['avg_ms'] as num?;
      if (avgMs == null) {
        return;
      }

      final label = _formatMetricName(key);
      metrics.add(
        _buildMetricRow(
          label,
          '${avgMs.toStringAsFixed(0)}ms',
          _getDurationColor(avgMs.toInt()),
        ),
      );
    });

    return metrics;
  }

  Widget _buildMetricRow(String label, String value, Color color) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: color.withValues(alpha: 0.45)),
              ),
              child: Text(
                value,
                style: AppTextStyles.tabular(
                  TextStyle(
                    color: color,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      );

  Widget _buildLogsSection(bool isDarkMode) {
    final accent =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final errorLogs = _logs.where((log) => log['level'] == 'ERROR').toList();
    final warningLogs =
        _logs.where((log) => log['level'] == 'WARNING').toList();

    return Card(
      elevation: 0,
      shape: _cardShape(isDarkMode),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.article_outlined, color: accent),
                const SizedBox(width: 8),
                Text(
                  AppLocalizationsSimple.of(context)?.logStats ?? '日志统计',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ],
            ),
            const Divider(height: 24),

            _buildLogStatRow(
              AppLocalizationsSimple.of(context)?.errorCount ?? '错误',
              errorLogs.length,
              AppTheme.errorColor,
            ),
            _buildLogStatRow(
              AppLocalizationsSimple.of(context)?.warningCount ?? '警告',
              warningLogs.length,
              AppTheme.warningColor,
            ),
            _buildLogStatRow(
              AppLocalizationsSimple.of(context)?.totalCount ?? '总计',
              _logs.length,
              isDarkMode
                  ? AppTheme.darkTextSecondaryColor
                  : AppTheme.textSecondaryColor,
            ),

            const SizedBox(height: 16),

            // 最近的错误
            if (errorLogs.isNotEmpty) ...[
              Text(
                AppLocalizationsSimple.of(context)?.recentErrors ?? '最近错误：',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              ...errorLogs.take(3).map(
                    (log) => _buildLogItem(log, isDarkMode),
                  ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildLogStatRow(String label, int count, Color color) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label),
            Text(
              '$count',
              style: AppTextStyles.tabular(
                TextStyle(
                  color: color,
                  fontWeight: FontWeight.w600,
                  fontSize: 18,
                ),
              ),
            ),
          ],
        ),
      );

  Widget _buildLogItem(Map<String, dynamic> log, bool isDarkMode) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppTheme.errorColor.withValues(
            alpha: isDarkMode ? 0.16 : 0.1,
          ),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: AppTheme.errorColor.withValues(alpha: 0.35),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              log['message'] as String,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              log['timestamp'] as String,
              style: TextStyle(
                fontSize: 12,
                color: isDarkMode
                    ? AppTheme.darkTextTertiaryColor
                    : AppTheme.textTertiaryColor,
              ),
            ),
          ],
        ),
      );

  Widget _buildTracingSection(bool isDarkMode) {
    final accent =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final spans = TracingService().getCompletedSpans();

    return Card(
      elevation: 0,
      shape: _cardShape(isDarkMode),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.timeline_outlined, color: accent),
                const SizedBox(width: 8),
                Text(
                  AppLocalizationsSimple.of(context)?.tracing ?? '链路追踪',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ],
            ),
            const Divider(height: 24),
            Text(
              AppLocalizationsSimple.of(context)
                      ?.recentOperationCount(spans.length) ??
                  '最近操作：${spans.length} 个',
            ),
            const SizedBox(height: 16),
            ...spans.take(10).map(
                  (span) => _buildSpanItem(span, isDarkMode),
                ),
          ],
        ),
      ),
    );
  }

  Widget _buildSpanItem(Span span, bool isDarkMode) {
    final duration = span.duration?.inMilliseconds ?? 0;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDarkMode
            ? AppTheme.darkSurfaceRaisedColor
            : AppTheme.surfaceSubtleColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.hairlineColor(isDarkMode)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              span.operationName,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ),
          Text(
            '${duration}ms',
            style: AppTextStyles.tabular(
              TextStyle(
                color: _getDurationColor(duration),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Color _getFpsColor(num? fps) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    if (fps == null) {
      return isDarkMode
          ? AppTheme.darkTextTertiaryColor
          : AppTheme.textTertiaryColor;
    }
    final fpsValue = fps.toDouble();

    if (fpsValue >= 55) {
      return AppTheme.successColor;
    }
    if (fpsValue >= 30) {
      return AppTheme.warningColor;
    }
    return AppTheme.errorColor;
  }

  Color _getDurationColor(int ms) {
    if (ms < 100) {
      return AppTheme.successColor;
    }
    if (ms < 500) {
      return AppTheme.warningColor;
    }
    return AppTheme.errorColor;
  }

  String _formatMetricName(String key) {
    final nameMap = {
      'MetricType.appLaunch':
          AppLocalizationsSimple.of(context)?.metricAppLaunch ?? '应用启动',
      'MetricType.pageLoad':
          AppLocalizationsSimple.of(context)?.metricPageLoad ?? '页面加载',
      'MetricType.networkRequest':
          AppLocalizationsSimple.of(context)?.metricNetworkRequest ?? '网络请求',
      'MetricType.databaseQuery':
          AppLocalizationsSimple.of(context)?.metricDatabaseQuery ?? '数据库查询',
      'MetricType.imageLoad':
          AppLocalizationsSimple.of(context)?.metricImageLoad ?? '图片加载',
    };

    return nameMap[key] ?? key.split('.').last;
  }
}
