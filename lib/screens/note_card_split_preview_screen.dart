// ============================================================
// CARD-03 · 「拆成卡片」工作页
//
// 一条长笔记 → 几张卡片。页面的职责只有四件事：
//   1. 说清楚「从哪条笔记、发多少字出去」，超长时让用户自己挑一段；
//   2. 把生成结果摆成可编辑、可勾选的草稿；
//   3. 勾选的那几张交给 NoteCardSaveService 落库，原笔记一个字不动；
//   4. 出问题时把「到底发生了什么」讲清楚，并给出对得上的下一步。
//
// 生成回调由外部注入（`generateDrafts`），页面不认识 AI 客户端；
// 假回调就能把这个页面单独测干净。
// ============================================================

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/note_card_save_service.dart';
import 'package:inkpaper/services/note_card_split_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

typedef NoteCardDraftData = NoteCardDraft;

/// 一次生成的结局：要么有草稿，要么有一个稳定错误码。
typedef NoteCardSplitOutcome = NoteCardSplitResult;

/// 生成回调：把要发送的正文交出去，换回草稿或错误码。
typedef NoteCardDraftGenerator = Future<NoteCardSplitOutcome> Function(
  String sourceText,
);

/// 生成侧使用的稳定错误码，与 NoteCardSplitService 的常量同值。
abstract final class NoteCardSplitError {
  static const String aiNotConfigured =
      NoteCardSplitService.errorAiNotConfigured;
  static const String emptySource = NoteCardSplitService.errorEmptySource;
  static const String sourceTooLong = NoteCardSplitService.errorSourceTooLong;
  static const String network = NoteCardSplitService.errorNetwork;
  static const String invalidOutput = NoteCardSplitService.errorInvalidOutput;
}

class NoteCardSplitPreviewScreen extends StatefulWidget {
  const NoteCardSplitPreviewScreen({
    required this.source,
    required this.generateDrafts,
    super.key,
    this.saveService,
  });

  /// 来源笔记：卡片会写回指向它的链接，它自己的正文不会被改。
  final Note source;
  final NoteCardDraftGenerator generateDrafts;

  /// 保存逻辑，测试可以换成假实现；不传就用默认的落库实现。
  final NoteCardSaveService? saveService;

  /// 一次最多发送多少 Unicode 码点（与生成侧的上限一致）。
  static const int maxSourceRunes = NoteCardSplitService.defaultMaxSourceRunes;

  @override
  State<NoteCardSplitPreviewScreen> createState() =>
      _NoteCardSplitPreviewScreenState();
}

class _NoteCardSplitPreviewScreenState
    extends State<NoteCardSplitPreviewScreen> {
  static const EdgeInsets _pagePadding = EdgeInsets.fromLTRB(16, 8, 16, 40);
  static const double _rowGap = 8.0;

  late final TextEditingController _sourceController;
  late final NoteCardSaveService _saveService;

  /// 请求序号：离页或重新生成之后，迟到的响应一律丢弃。
  int _requestId = 0;

  bool _generating = false;
  bool _saving = false;

  /// 最近一次生成失败的错误码；成功时为 null。
  String? _errorCode;

  final List<_EditableDraft> _drafts = <_EditableDraft>[];

  /// 最近一次保存的结局，用来把「写了几张、还差什么」讲清楚。
  NoteCardSaveOutcome? _outcome;

  /// 上次保存里回链没建成的卡片。
  ///
  /// 「补建回链」只补这几张：用户之后又勾了别的卡片，也不该把范围带走。
  List<String> _pendingReferenceIds = const <String>[];

  /// 最近一次结局来自「补建回链」而不是「保存选中」。
  ///
  /// 两者都往 [_outcome] 里写，但同一份结局说法不一样：补建没有新写卡片，
  /// 不能说成「已保存 N 张」。
  bool _outcomeFromRepair = false;

  @override
  void initState() {
    super.initState();
    _sourceController = TextEditingController(text: widget.source.content);
    _saveService = widget.saveService ?? NoteCardSaveService();
  }

  @override
  void dispose() {
    _requestId += 1;
    _sourceController.dispose();
    for (final draft in _drafts) {
      draft.dispose();
    }
    super.dispose();
  }

  int get _sourceRunes => _sourceController.text.trim().runes.length;

  bool get _tooLong => _sourceRunes > NoteCardSplitPreviewScreen.maxSourceRunes;

  List<_EditableDraft> get _selected =>
      _drafts.where((draft) => draft.selected).toList(growable: false);

  /// 勾选且非空的卡片才真的会被写进去。
  List<_EditableDraft> get _savable => _drafts
      .where(
        (draft) =>
            draft.selected &&
            NoteCardSaveService.isValid(
              title: draft.titleController.text,
              body: draft.bodyController.text,
            ),
      )
      .toList(growable: false);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context);
    return GlassScaffold(
      appBar: GlassScaffold.buildGlassAppBar(
        context,
        title: l10n?.noteCardSplitTitle ?? '拆成卡片',
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).maybePop(),
            child: Text(l10n?.noteCardSplitCancel ?? '取消'),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: _pagePadding,
        children: [
          _buildSourceCard(),
          if (_tooLong) ...[
            const SizedBox(height: _rowGap),
            _buildTooLongCard(),
          ],
          const SizedBox(height: _rowGap + 4),
          _buildGenerateRow(),
          if (_errorCode != null) ...[
            const SizedBox(height: _rowGap),
            _buildErrorCard(),
          ],
          if (_drafts.isNotEmpty) ...[
            const SizedBox(height: _rowGap + 8),
            _buildDraftHeader(),
            const SizedBox(height: _rowGap),
            for (var i = 0; i < _drafts.length; i++) ...[
              _buildDraftCard(i),
              const SizedBox(height: _rowGap),
            ],
            _buildSaveRow(),
            const SizedBox(height: 8),
            _buildOutcomeHint(),
          ],
        ],
      ),
    );
  }

  // ----------------------------------------------------------
  // 来源与发送范围
  // ----------------------------------------------------------

  Widget _buildSourceCard() {
    final l10n = AppLocalizationsSimple.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final ink = theme.colorScheme.onSurface;
    return PaperSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const GlassIconBadge(
                icon: Icons.description_outlined,
                size: 22,
                iconSize: 13,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n?.noteCardSplitSourceLabel ?? '来源笔记',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
              ),
              Text(
                l10n?.noteCardSplitSendRange(_sourceRunes) ??
                    '将发送 $_sourceRunes 字',
                style: TextStyle(fontSize: 12, color: muted),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _sourceController,
            enabled: !_generating && !_saving,
            minLines: 4,
            maxLines: 10,
            onChanged: (_) => setState(() {
              // 改了要发出去的内容，之前的错误码就不再适用。
              _errorCode = null;
            }),
            style: TextStyle(fontSize: 14, height: 1.5, color: ink),
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              isDense: true,
              // 纸卡本身已经有底色与发丝描边，输入框再叠一层全局实心填充
              // 会在纸面上糊出一块深色短形。
              filled: false,
              hintText: l10n?.noteCardSplitSourceHint ?? '要拆成卡片的正文',
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(Icons.lock_outline, size: 14, color: muted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n?.noteCardSplitKeepSource ?? '原笔记不会被改动，卡片里会写上回链',
                  style: TextStyle(fontSize: 12, height: 1.4, color: muted),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTooLongCard() {
    final l10n = AppLocalizationsSimple.of(context);
    final theme = Theme.of(context);
    return PaperSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 1),
                child: GlassIconBadge(
                  icon: Icons.warning_amber_rounded,
                  size: 20,
                  iconSize: 12,
                  color: AppTheme.warningColor,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n?.noteCardSplitTooLong(
                        NoteCardSplitPreviewScreen.maxSourceRunes,
                      ) ??
                      '正文超过 ${NoteCardSplitPreviewScreen.maxSourceRunes} 字，'
                          '请先选一段再生成',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonalIcon(
              onPressed: _generating ? null : _pickRange,
              icon: const Icon(Icons.content_cut, size: 18),
              label: Text(l10n?.noteCardSplitPickRange ?? '选片段'),
            ),
          ),
        ],
      ),
    );
  }

  // ----------------------------------------------------------
  // 生成
  // ----------------------------------------------------------

  Widget _buildGenerateRow() {
    final l10n = AppLocalizationsSimple.of(context);
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          onPressed: _generating || _saving ? null : _generate,
          icon: _generating
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.view_agenda_outlined, size: 18),
          label: Text(
            _generating
                ? (l10n?.noteCardSplitGenerating ?? '正在生成…')
                : (l10n?.noteCardSplitGenerate ?? '生成卡片草稿'),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          l10n?.noteCardSplitSendNotice ?? '点击后会把上面这段正文发给已配置的 AI 服务',
          style: TextStyle(
            fontSize: 12,
            height: 1.5,
            color: isDarkMode
                ? AppTheme.darkTextSecondaryColor
                : AppTheme.textSecondaryColor,
          ),
        ),
      ],
    );
  }

  Widget _buildErrorCard() {
    final l10n = AppLocalizationsSimple.of(context);
    final theme = Theme.of(context);
    final message = _errorMessage(l10n, _errorCode!);
    final action = _errorAction(l10n, _errorCode!);
    return PaperSurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 1),
                child: GlassIconBadge(
                  icon: Icons.error_outline_rounded,
                  size: 20,
                  iconSize: 12,
                  color: AppTheme.errorColor,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
          if (action != null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonal(
                onPressed: _generating ? null : action.onPressed,
                child: Text(action.label),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _errorMessage(AppLocalizationsSimple? l10n, String code) {
    switch (code) {
      case NoteCardSplitError.aiNotConfigured:
        return l10n?.noteCardSplitErrorAiNotConfigured ??
            '还没有配置 AI 服务，去设置里填好之后再回来';
      case NoteCardSplitError.emptySource:
        return l10n?.noteCardSplitErrorEmptySource ?? '先写点内容再生成';
      case NoteCardSplitError.sourceTooLong:
        return l10n?.noteCardSplitErrorSourceTooLong ?? '正文太长了，请先选一段再生成';
      case NoteCardSplitError.network:
        return l10n?.noteCardSplitErrorNetwork ?? '网络不通，稍后重试';
      case NoteCardSplitError.invalidOutput:
        return l10n?.noteCardSplitErrorInvalidOutput ?? 'AI 返回的内容读不出来，可以重试一次';
      default:
        return l10n?.noteCardSplitErrorInvalidOutput ?? '生成失败，可以重试一次';
    }
  }

  ({String label, VoidCallback onPressed})? _errorAction(
    AppLocalizationsSimple? l10n,
    String code,
  ) {
    switch (code) {
      case NoteCardSplitError.aiNotConfigured:
        return (
          label: l10n?.noteCardSplitGoSettings ?? '去设置',
          onPressed: () => context.push('/ai-settings'),
        );
      case NoteCardSplitError.sourceTooLong:
        return (
          label: l10n?.noteCardSplitPickRange ?? '选片段',
          onPressed: _pickRange,
        );
      case NoteCardSplitError.emptySource:
        return null;
      default:
        return (
          label: l10n?.noteCardSplitRetry ?? '重试',
          onPressed: _generate,
        );
    }
  }

  Future<void> _generate() async {
    final text = _sourceController.text.trim();
    if (text.isEmpty) {
      setState(() => _errorCode = NoteCardSplitError.emptySource);
      return;
    }
    if (text.runes.length > NoteCardSplitPreviewScreen.maxSourceRunes) {
      setState(() => _errorCode = NoteCardSplitError.sourceTooLong);
      return;
    }

    final requestId = ++_requestId;
    setState(() {
      _generating = true;
      _errorCode = null;
    });

    NoteCardSplitOutcome result;
    try {
      result = await widget.generateDrafts(text);
    } on Object {
      result = (
        drafts: const <NoteCardDraftData>[],
        error: NoteCardSplitError.network
      );
    }

    // 迟到的响应：页面已经走了，或者用户又点了一次生成。
    if (!mounted || requestId != _requestId) {
      return;
    }

    final error = result.error;
    if (error != null) {
      // 失败只报错：输入和已有草稿都原样留着，用户可以直接重试。
      setState(() {
        _generating = false;
        _errorCode = error;
      });
      return;
    }

    if (result.drafts.isEmpty) {
      setState(() {
        _generating = false;
        _errorCode = NoteCardSplitError.invalidOutput;
      });
      return;
    }

    setState(() {
      _generating = false;
      _errorCode = null;
      _replaceDrafts(result.drafts);
    });
  }

  /// 换一批草稿：旧草稿连同控制器一起丢掉，新草稿各拿一个稳定的 ID。
  ///
  /// ID 只在草稿诞生时定一次，之后无论保存失败重试多少次都用同一个，
  /// 落库那边据此判断「这张已经写过了」，不会出副本。
  void _replaceDrafts(List<NoteCardDraftData> drafts) {
    for (final draft in _drafts) {
      draft.dispose();
    }
    _drafts.clear();
    _outcome = null;
    const uuid = Uuid();
    for (final draft in drafts) {
      _drafts.add(
        _EditableDraft(
          id: uuid.v4(),
          title: draft.title,
          body: draft.body,
          excerpt: draft.excerpt,
        ),
      );
    }
  }

  Future<void> _pickRange() async {
    final l10n = AppLocalizationsSimple.of(context);
    final picked = await showGlassDialog<String>(
      context: context,
      builder: (dialogContext) => _RangePickerDialog(
        initialText: _sourceController.text,
        maxRunes: NoteCardSplitPreviewScreen.maxSourceRunes,
        title: l10n?.noteCardSplitPickRange ?? '选片段',
        confirmLabel: l10n?.noteCardSplitUseRange ?? '用这一段',
        cancelLabel: l10n?.noteCardSplitCancel ?? '取消',
      ),
    );
    if (!mounted || picked == null) {
      return;
    }
    setState(() {
      _sourceController.text = picked;
      _errorCode = null;
    });
  }

  // ----------------------------------------------------------
  // 草稿
  // ----------------------------------------------------------

  Widget _buildDraftHeader() {
    final l10n = AppLocalizationsSimple.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            l10n?.noteCardSplitDraftsTitle ?? '卡片草稿（勾选要保存的）',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ),
        Text(
          '${_selected.length}/${_drafts.length}',
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).brightness == Brightness.dark
                ? AppTheme.darkTextTertiaryColor
                : AppTheme.textTertiaryColor,
          ),
        ),
      ],
    );
  }

  Widget _buildDraftCard(int index) {
    final l10n = AppLocalizationsSimple.of(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final draft = _drafts[index];
    final ink = theme.colorScheme.onSurface;
    final muted = theme.colorScheme.onSurfaceVariant;

    final card = PaperSurfaceCard(
      key: ValueKey<String>('card-draft-${draft.id}'),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Checkbox(
                value: draft.selected,
                onChanged: _saving
                    ? null
                    : (value) =>
                        setState(() => draft.selected = value ?? false),
              ),
              Expanded(
                child: Text(
                  l10n?.noteCardSplitDraftIndex(index + 1) ?? '卡片 ${index + 1}',
                  style: TextStyle(
                    fontSize: 12,
                    color: muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          TextField(
            controller: draft.titleController,
            enabled: !_saving,
            maxLines: 2,
            minLines: 1,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: ink,
            ),
            decoration: InputDecoration(
              isDense: true,
              filled: false,
              hintText: l10n?.noteCardSplitTitleHint ?? '标题',
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
            ),
          ),
          const SizedBox(height: 4),
          TextField(
            controller: draft.bodyController,
            enabled: !_saving,
            maxLines: null,
            minLines: 3,
            style: TextStyle(fontSize: 14, height: 1.5, color: ink),
            decoration: InputDecoration(
              isDense: true,
              filled: false,
              hintText: l10n?.noteCardSplitBodyHint ?? '正文',
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
            ),
          ),
          if (draft.excerpt.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: isDark ? 0.14 : 0.06),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n?.noteCardSplitExcerptLabel ?? '原文摘录',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: muted,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    draft.excerpt.trim(),
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );

    // 勾选的卡片用青瓷发丝描边标出来，未勾选保持素纸。
    // 外层容器类型、圆角与 1.5px 间隙在勾选前后保持不变，只切换描边与底色：
    // 换根 Widget 类型会让整棵子树重建，勾选复选框时标题/正文输入框会丢焦点。
    return Container(
      padding: const EdgeInsets.all(1.5),
      decoration: BoxDecoration(
        color: draft.selected
            ? accent.withValues(alpha: isDark ? 0.1 : 0.05)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: draft.selected
              ? accent.withValues(alpha: 0.55)
              : Colors.transparent,
          width: 1.25,
        ),
      ),
      child: card,
    );
  }

  Widget _buildSaveRow() {
    final l10n = AppLocalizationsSimple.of(context);
    final label = l10n?.noteCardSplitSave(_savable.length) ??
        '保存选中的 ${_savable.length} 张';
    return PaperSurfaceCard(
      padding: const EdgeInsets.all(12),
      child: SizedBox(
        width: double.infinity,
        child: _saving
            ? FilledButton(
                onPressed: null,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  shape: const StadiumBorder(),
                ),
                child: const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            : GlassPrimaryButton(
                label: label,
                minimumSize: const Size(0, 40),
                onPressed: _save,
              ),
      ),
    );
  }

  Widget _buildOutcomeHint() {
    final l10n = AppLocalizationsSimple.of(context);
    final outcome = _outcome;
    if (outcome == null) {
      return const SizedBox.shrink();
    }
    final lines = <String>[];
    if (outcome.savedCount > 0) {
      lines.add(
        _outcomeFromRepair
            ? (l10n?.noteCardSplitReferencesRepaired(outcome.savedCount) ??
                '已补好 ${outcome.savedCount} 张卡片的回链')
            : (l10n?.noteCardSplitSavedCount(outcome.savedCount) ??
                '已保存 ${outcome.savedCount} 张卡片'),
      );
    }
    if (outcome.invalidCount > 0) {
      lines.add(
        l10n?.noteCardSplitInvalidSkipped(outcome.invalidCount) ??
            '${outcome.invalidCount} 张空白卡片没有保存',
      );
    }
    if (outcome.hasReferenceFailure) {
      lines.add(
        l10n?.noteCardSplitReferenceFailed(outcome.referenceFailedCount) ??
            '${outcome.referenceFailedCount} 张卡片的回链还没建好',
      );
    }
    if (lines.isEmpty) {
      return const SizedBox.shrink();
    }
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              line,
              style: TextStyle(fontSize: 12, height: 1.5, color: color),
            ),
          ),
        if (outcome.hasReferenceFailure)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _saving ? null : _repairReferences,
              child: Text(l10n?.noteCardSplitRetryReferences ?? '补建回链'),
            ),
          ),
      ],
    );
  }

  // ----------------------------------------------------------
  // 保存
  // ----------------------------------------------------------

  Future<void> _save() async {
    // 连点保护：上一次还没回来就再来一次，会在库里写出两批。
    if (_saving) {
      return;
    }
    final l10n = AppLocalizationsSimple.of(context);
    final targets = _savable;
    if (targets.isEmpty) {
      SnackBarUtils.showWarning(
        context,
        l10n?.noteCardSplitNothingSelected ?? '还没有勾选要保存的卡片',
      );
      return;
    }

    setState(() => _saving = true);

    final cards = <NoteCardPayload>[
      for (final draft in targets)
        (
          id: draft.id,
          title: draft.titleController.text,
          body: draft.bodyController.text,
        ),
    ];

    NoteCardSaveOutcome outcome;
    try {
      outcome = await _saveService.save(
        sourceNoteId: widget.source.id,
        cards: cards,
      );
    } on Object catch (e) {
      outcome = NoteCardSaveOutcome(error: e.toString());
    }

    if (!mounted) {
      return;
    }
    setState(() {
      _saving = false;
      _outcome = outcome;
      _outcomeFromRepair = false;
      // 记下这次没补上的那几张，「补建回链」只认这份名单。
      _pendingReferenceIds = outcome.hasReferenceFailure
          ? List<String>.unmodifiable(outcome.referenceFailedIds)
          : const <String>[];
    });

    if (outcome.sourceMissing) {
      SnackBarUtils.showError(
        context,
        l10n?.noteCardSplitSourceMissing ?? '来源笔记已经不在了，没有写入任何卡片',
      );
      return;
    }

    if (outcome.error != null) {
      SnackBarUtils.showError(
        context,
        l10n?.noteCardSplitWriteFailed(outcome.writtenCount) ??
            '保存失败，已写入 ${outcome.writtenCount} 张',
        onRetry: _save,
      );
      return;
    }

    // 首页统一刷新一次：新卡片要能马上出现在列表里。
    if (outcome.writtenCount > 0) {
      try {
        await Provider.of<AppProvider>(context, listen: false)
            .refreshLoadedNotesWindow();
      } on Object {
        // 刷新失败不影响「已经写进去了」这个事实。
      }
      if (!mounted) {
        return;
      }
    }

    if (outcome.hasReferenceFailure) {
      SnackBarUtils.showError(
        context,
        l10n?.noteCardSplitReferenceFailed(outcome.referenceFailedCount) ??
            '${outcome.referenceFailedCount} 张卡片的回链还没建好',
        onRetry: _repairReferences,
      );
      return;
    }

    SnackBarUtils.showSuccess(
      context,
      l10n?.noteCardSplitSavedCount(outcome.savedCount) ??
          '已保存 ${outcome.savedCount} 张卡片',
    );
  }

  /// 补建回链：只处理上次没补上的那几张已保存卡片。
  ///
  /// 不读当前勾选，也不写新卡片——用户后来勾了别的，不该被卷进这次补建。
  Future<void> _repairReferences() async {
    if (_saving) {
      return;
    }
    final targets = _pendingReferenceIds;
    if (targets.isEmpty) {
      return;
    }
    final l10n = AppLocalizationsSimple.of(context);
    setState(() => _saving = true);

    NoteCardSaveOutcome outcome;
    try {
      outcome = await _saveService.repairReferences(
        sourceNoteId: widget.source.id,
        cardIds: targets,
      );
    } on Object catch (e) {
      outcome = NoteCardSaveOutcome(error: e.toString());
    }

    if (!mounted) {
      return;
    }
    setState(() {
      _saving = false;
      if (outcome.error != null) {
        return;
      }
      _outcome = outcome;
      _outcomeFromRepair = true;
      _pendingReferenceIds = outcome.hasReferenceFailure
          ? List<String>.unmodifiable(outcome.referenceFailedIds)
          : const <String>[];
    });

    if (outcome.sourceMissing) {
      SnackBarUtils.showError(
        context,
        l10n?.noteCardSplitSourceMissing ?? '来源笔记已经不在了，没有写入任何卡片',
      );
      return;
    }

    if (outcome.error != null) {
      SnackBarUtils.showError(
        context,
        l10n?.noteCardSplitReferenceRepairFailed ?? '回链还没补上，可以再试一次',
        onRetry: _repairReferences,
      );
      return;
    }

    if (outcome.hasReferenceFailure) {
      SnackBarUtils.showError(
        context,
        l10n?.noteCardSplitReferenceFailed(outcome.referenceFailedCount) ??
            '${outcome.referenceFailedCount} 张卡片的回链还没建好',
        onRetry: _repairReferences,
      );
      return;
    }

    if (outcome.keptCount > 0) {
      SnackBarUtils.showSuccess(
        context,
        l10n?.noteCardSplitReferencesRepaired(outcome.keptCount) ??
            '已补好 ${outcome.keptCount} 张卡片的回链',
      );
    }
  }
}

/// 一张可编辑的草稿：ID 稳定，标题/正文各有一个控制器。
class _EditableDraft {
  _EditableDraft({
    required this.id,
    required String title,
    required String body,
    required this.excerpt,
  })  : titleController = TextEditingController(text: title),
        bodyController = TextEditingController(text: body);

  final String id;
  final String excerpt;
  final TextEditingController titleController;
  final TextEditingController bodyController;
  bool selected = true;

  void dispose() {
    titleController.dispose();
    bodyController.dispose();
  }
}

/// 挑一段再发：直接把文本框里的内容改短，比「拖选范围」好操作。
class _RangePickerDialog extends StatefulWidget {
  const _RangePickerDialog({
    required this.initialText,
    required this.maxRunes,
    required this.title,
    required this.confirmLabel,
    required this.cancelLabel,
  });

  final String initialText;
  final int maxRunes;
  final String title;
  final String confirmLabel;
  final String cancelLabel;

  @override
  State<_RangePickerDialog> createState() => _RangePickerDialogState();
}

class _RangePickerDialogState extends State<_RangePickerDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialText);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _takeFromStart() {
    final runes = _controller.text.runes;
    setState(() {
      _controller.text = String.fromCharCodes(
        runes.take(widget.maxRunes),
      );
    });
  }

  void _takeFromEnd() {
    final runes = _controller.text.runes.toList(growable: false);
    setState(() {
      _controller.text = String.fromCharCodes(
        runes.skip(
          runes.length > widget.maxRunes ? runes.length - widget.maxRunes : 0,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context);
    final count = _controller.text.trim().runes.length;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n?.noteCardSplitRangeHint(widget.maxRunes) ??
                  '只把这一段发出去，最多 ${widget.maxRunes} 字',
              style: const TextStyle(fontSize: 12, height: 1.5),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _controller,
              minLines: 6,
              maxLines: 10,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(fontSize: 13, height: 1.5),
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Text(
                  l10n?.noteCardSplitSendRange(count) ?? '将发送 $count 字',
                  style: const TextStyle(fontSize: 12),
                ),
                const Spacer(),
                TextButton(
                  onPressed: _takeFromStart,
                  child: Text(l10n?.noteCardSplitTakeStart ?? '取开头'),
                ),
                TextButton(
                  onPressed: _takeFromEnd,
                  child: Text(l10n?.noteCardSplitTakeEnd ?? '取结尾'),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.cancelLabel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
