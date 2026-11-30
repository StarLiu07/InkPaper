import 'package:flutter/material.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/memos_import_runner.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:provider/provider.dart';

/// 「从 Memos 导入」页面。
///
/// 只做三件事：收地址与令牌、选读取范围、把结果说清楚。
/// * **凭据只用于这一次导入**：令牌只进 [MemosImportRunner.run]，用完随会话
///   丢弃，不写偏好、不进日志、页面销毁也不留副本。
/// * **一条都没写时不假装成功**：清单不完整、读取失败、写库失败都各自提示，
///   并且都能直接「重试」。
/// * **附件不齐的条目单独计数**：那些笔记整条没写进库，重试时只会补它们。
class MemosImportScreen extends StatefulWidget {
  const MemosImportScreen({super.key, this.runner});

  /// 测试注入用；不传时用生产编排（真实会话 + 真实导入器）。
  final MemosImportRunner? runner;

  @override
  State<MemosImportScreen> createState() => _MemosImportScreenState();
}

class _MemosImportScreenState extends State<MemosImportScreen> {
  final TextEditingController _serverController = TextEditingController();
  final TextEditingController _tokenController = TextEditingController();

  MemosImportScopePreset _scope = MemosImportScopePreset.extended;
  bool _isRunning = false;
  MemosImportSummary? _summary;

  @override
  void dispose() {
    _serverController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  MemosImportRunner get _runner => widget.runner ?? MemosImportRunner();

  void _clearFailedResult() {
    if (_summary?.isSuccess == false) {
      setState(() => _summary = null);
    }
  }

  Future<void> _runImport() async {
    if (_isRunning) {
      return;
    }
    final server = _serverController.text.trim();
    final token = _tokenController.text.trim();
    final l10n = AppLocalizationsSimple.of(context);

    if (server.isEmpty) {
      SnackBarUtils.showError(
        context,
        l10n?.memosServerRequired ?? '请填写服务器地址',
      );
      return;
    }
    if (token.isEmpty) {
      SnackBarUtils.showError(
        context,
        l10n?.memosTokenRequired ?? '请填写访问令牌',
      );
      return;
    }

    setState(() {
      _isRunning = true;
      _summary = null;
    });

    MemosImportSummary? summary;
    try {
      summary = await _runner.run(
        serverUrl: server,
        accessToken: token,
        scope: _scope,
      );
    } on Object catch (e) {
      // 编排层已把已知失败转成结局，走到这里是意料之外的问题，同样只提示不炸。
      if (!mounted) {
        return;
      }
      setState(() => _isRunning = false);
      SnackBarUtils.showError(context, '$e', maxLines: 3);
      return;
    }

    if (!mounted) {
      return;
    }
    setState(() {
      _isRunning = false;
      _summary = summary;
    });

    final result = summary;
    if (result.isSuccess && result.stats.hasChanges) {
      // 刷新首页，否则新笔记要等下次启动才出现。
      // 只重读已浏览的窗口：整库回填会把分页状态归零，之后滑到底
      // 又会按第 1 页把已经加载过的笔记再追加一遍。
      final appProvider = Provider.of<AppProvider>(context, listen: false);
      await appProvider.refreshLoadedNotesWindow();
    }

    if (!mounted) {
      return;
    }
    if (result.isSuccess) {
      SnackBarUtils.showSuccess(
        context,
        result.isNoop
            ? (l10n?.memosImportNoop ?? '没有需要导入的新笔记')
            : (l10n?.memosImportFinished ?? '导入完成'),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          AppLocalizationsSimple.of(context)?.memosImport ?? '从 Memos 导入',
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildIntroCard(isDarkMode),
          const SizedBox(height: 16),
          _buildFormCard(isDarkMode),
          const SizedBox(height: 20),
          _buildRunButton(),
          if (_summary != null) ...[
            const SizedBox(height: 20),
            _buildResultCard(isDarkMode, _summary!),
          ],
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  /// 一句「这东西只读、凭据不留」的说明。放在最前面，省得用户去猜。
  Widget _buildIntroCard(bool isDarkMode) {
    final l10n = AppLocalizationsSimple.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color:
            AppTheme.primaryColor.withValues(alpha: isDarkMode ? 0.16 : 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.info_outline_rounded,
            color: AppTheme.primaryColor,
            size: 20,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              l10n?.memosImportIntro ??
                  '导入是只读的：只会读取笔记，不会修改服务器上的任何内容。'
                      '访问令牌只用于这一次导入，不会被保存。',
              style: TextStyle(
                fontSize: 14,
                height: 1.5,
                color: isDarkMode
                    ? AppTheme.darkTextSecondaryColor
                    : AppTheme.textSecondaryColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFormCard(bool isDarkMode) {
    final l10n = AppLocalizationsSimple.of(context);
    return Card(
      elevation: 0,
      color: isDarkMode ? AppTheme.darkCardColor : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _serverController,
              enabled: !_isRunning,
              onChanged: (_) => _clearFailedResult(),
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: l10n?.memosServerAddress ?? '服务器地址',
                hintText: 'https://memos.example.com',
                prefixIcon: const Icon(Icons.dns_outlined),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _tokenController,
              enabled: !_isRunning,
              onChanged: (_) => _clearFailedResult(),
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: l10n?.memosAccessToken ?? '访问令牌',
                hintText:
                    l10n?.memosAccessTokenHint ?? '在 Memos 的「设置 → 访问令牌」里生成',
                prefixIcon: const Icon(Icons.key_outlined),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              l10n?.memosReadScope ?? '读取上限',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              l10n?.memosReadScopeHint ??
                  '这是本次要读取的完整清单上限。清单没读全就整次不写库，可以调大上限后重试。',
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: isDarkMode
                    ? AppTheme.darkTextTertiaryColor
                    : AppTheme.textTertiaryColor,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: MemosImportScopePreset.values.map((preset) {
                final selected = _scope == preset;
                return ChoiceChip(
                  label: Text(_scopeLabel(l10n, preset)),
                  selected: selected,
                  onSelected: _isRunning
                      ? null
                      : (value) {
                          if (value) {
                            setState(() => _scope = preset);
                          }
                        },
                  selectedColor: AppTheme.primaryColor.withValues(alpha: 0.2),
                  labelStyle: TextStyle(
                    color: selected
                        ? AppTheme.primaryColor
                        : Theme.of(context).colorScheme.onSurface,
                    fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  String _scopeLabel(
    AppLocalizationsSimple? l10n,
    MemosImportScopePreset preset,
  ) {
    switch (preset) {
      case MemosImportScopePreset.recent:
        return l10n?.memosScopeRecent ?? '最多 100 条';
      case MemosImportScopePreset.extended:
        return l10n?.memosScopeExtended ?? '最多 500 条';
      case MemosImportScopePreset.everything:
        return l10n?.memosScopeEverything ?? '最多 2 万条';
    }
  }

  Widget _buildRunButton() {
    final l10n = AppLocalizationsSimple.of(context);
    return SizedBox(
      height: 50,
      child: FilledButton.icon(
        onPressed: _isRunning ? null : _runImport,
        icon: _isRunning
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.download_rounded),
        label: Text(
          _isRunning
              ? (l10n?.memosImportRunning ?? '正在导入…')
              : (l10n?.memosImportStart ?? '开始导入'),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  Widget _buildResultCard(bool isDarkMode, MemosImportSummary summary) {
    final l10n = AppLocalizationsSimple.of(context);
    final stats = summary.stats;
    final textColor =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final secondaryColor = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;

    return Card(
      elevation: 0,
      color: isDarkMode ? AppTheme.darkCardColor : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  summary.isSuccess
                      ? Icons.check_circle_outline_rounded
                      : Icons.error_outline_rounded,
                  color: summary.isSuccess
                      ? AppTheme.successColor
                      : AppTheme.errorColor,
                  size: 22,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    summary.isSuccess
                        ? (l10n?.memosImportResultTitle ?? '导入结果')
                        : (l10n?.memosImportFailedTitle ?? '导入未完成'),
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: textColor,
                    ),
                  ),
                ),
                if (!summary.isSuccess)
                  IconButton(
                    tooltip:
                        MaterialLocalizations.of(context).closeButtonTooltip,
                    onPressed: _clearFailedResult,
                    icon: const Icon(Icons.close_rounded),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _headline(l10n, summary),
              style:
                  TextStyle(fontSize: 14, height: 1.5, color: secondaryColor),
            ),
            if (summary.isSuccess) ...[
              const SizedBox(height: 16),
              _buildStatRow(
                l10n?.memosStatInserted ?? '新增',
                '${stats.inserted}',
                textColor: textColor,
                secondaryColor: secondaryColor,
              ),
              if (stats.repairedAttachmentNotes > 0)
                _buildStatRow(
                  l10n?.memosStatRepairedAttachments ?? '已补回附件的笔记',
                  '${stats.repairedAttachmentNotes}',
                  textColor: textColor,
                  secondaryColor: secondaryColor,
                ),
              if (summary.skippedTotal > 0)
                _buildStatRow(
                  l10n?.memosStatSkipped ?? '跳过（已导入或已在回收站）',
                  '${summary.skippedTotal}',
                  textColor: textColor,
                  secondaryColor: secondaryColor,
                ),
              if (stats.savedAttachments > 0)
                _buildStatRow(
                  l10n?.memosStatAttachments ?? '已保存附件',
                  '${stats.savedAttachments}',
                  textColor: textColor,
                  secondaryColor: secondaryColor,
                ),
              if (stats.rewrittenReferences > 0)
                _buildStatRow(
                  l10n?.memosStatReferences ?? '已改写引用',
                  '${stats.rewrittenReferences}',
                  textColor: textColor,
                  secondaryColor: secondaryColor,
                ),
              if (stats.unresolvedReferences > 0)
                _buildStatRow(
                  l10n?.memosStatUnresolvedRefs ?? '未找到目标的引用',
                  '${stats.unresolvedReferences}',
                  textColor: textColor,
                  secondaryColor: secondaryColor,
                ),
              if (summary.failedAttachmentNotes > 0)
                _buildStatRow(
                  l10n?.memosStatFailedAttachments ?? '附件不齐而整条跳过',
                  '${summary.failedAttachmentNotes}',
                  textColor: textColor,
                  secondaryColor: secondaryColor,
                ),
            ],
            if (summary.errorDetail != null) ...[
              const SizedBox(height: 12),
              Text(
                summary.errorDetail!,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: isDarkMode
                      ? AppTheme.darkTextTertiaryColor
                      : AppTheme.textTertiaryColor,
                ),
              ),
            ],
            if (stats.attachmentFailures.isNotEmpty) ...[
              const SizedBox(height: 12),
              ...stats.attachmentFailures.take(5).map(
                    (failure) => Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '· $failure',
                        style: TextStyle(
                          fontSize: 13,
                          color: isDarkMode
                              ? AppTheme.darkTextTertiaryColor
                              : AppTheme.textTertiaryColor,
                        ),
                      ),
                    ),
                  ),
            ],
            if (summary.needsRetry) ...[
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  key: const ValueKey<String>('memosImportRetryButton'),
                  onPressed: _isRunning ? null : _runImport,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(l10n?.retry ?? '重试'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _headline(AppLocalizationsSimple? l10n, MemosImportSummary summary) {
    final scope = _scopeLabel(l10n, summary.scope);
    switch (summary.outcome) {
      case MemosImportOutcome.completed:
        if (summary.isNoop) {
          return l10n?.memosHeadlineNoop ?? '服务器上没有需要导入的新笔记。';
        }
        return (l10n?.memosHeadlineCompleted ?? '已从 {server} 读取并导入。')
            .replaceAll('{server}', summary.serverLabel);
      case MemosImportOutcome.incompleteList:
        return (l10n?.memosHeadlineIncomplete ??
                '笔记清单没有读完（{scope}），为避免导入残缺数据，这次一条都没有写入。')
            .replaceAll('{scope}', scope);
      case MemosImportOutcome.failedList:
        return l10n?.memosHeadlineFailedList ?? '读取笔记清单失败，这次一条都没有写入。';
      case MemosImportOutcome.writeFailed:
        return l10n?.memosHeadlineWriteFailed ?? '写入本地数据库失败，改动已回滚，可以直接重试。';
      case MemosImportOutcome.connectionFailed:
        return l10n?.memosHeadlineConnectFailed ?? '无法连接到服务器，请检查地址与访问令牌。';
    }
  }

  Widget _buildStatRow(
    String label,
    String value, {
    required Color textColor,
    required Color secondaryColor,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: 14, color: secondaryColor),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: textColor,
            ),
          ),
        ],
      ),
    );
  }
}
