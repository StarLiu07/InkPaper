import 'dart:async';

import 'package:flutter/material.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/principle_decision_models.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/decision_audit_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/principle_decision_helper.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/widgets/decision_audit_panel.dart';
import 'package:inkpaper/widgets/decision_chat_screen.dart';
import 'package:provider/provider.dart';

/// 复盘提醒的快捷选项。
enum _ReminderOption {
  sevenDays,
  thirtyDays,
  ninetyDays,
  custom,
  none,
}

/// 引导式决策单全屏页（手动记录入口）。
///
/// 正常入口先进入 [DecisionChatScreen] 的 AI 对话；这里是对话里的次级入口，
/// 也仍然可以独立使用（未配置 AI 时纯离线记录）。
///
/// 只做一件事：把「一次决策」拆成可以照着填的几块——困境、AI 审视、最终
/// 选择、关联生效原则与复盘提醒——然后落成一条标准 Markdown 决策笔记。
/// 不新增数据库字段，落盘全部复用 [AppProvider.createNote] 与
/// [AppProvider.setNoteReminder]。
class DecisionComposerScreen extends StatefulWidget {
  const DecisionComposerScreen({
    super.key,
    this.allNotes,
    this.auditService,
    this.nowProvider,
  });

  /// 全量笔记；为 null 时进入页面后异步读取全库快照。
  ///
  /// 首页 `notes` 只是分页切片，直接用它筛原则会漏掉没加载的那部分。
  final List<Note>? allNotes;

  /// 透传给内嵌审视面板的服务，测试可注入替身。
  final DecisionAuditService? auditService;

  /// 当前时间来源，便于测试锁定 7 / 30 / 90 天提醒。
  final DateTime Function()? nowProvider;

  /// 推入新建决策流程并返回创建好的笔记（取消时返回 `null`）。
  ///
  /// 正常入口先进入 AI 决策对话；手动填表降级为对话里的次级入口，由
  /// [DecisionChatScreen.openManualForm] 打开，保存结果原样回传给外层。
  static Future<Note?> push(
    BuildContext context, {
    List<Note>? allNotes,
    DecisionAuditService? auditService,
    DateTime Function()? nowProvider,
  }) {
    return DecisionChatScreen.push(
      context,
      auditService: auditService,
      nowProvider: nowProvider,
      openManualForm: (formContext) => Navigator.of(formContext).push<Note>(
        MaterialPageRoute<Note>(
          builder: (_) => DecisionComposerScreen(
            allNotes: allNotes,
            auditService: auditService,
            nowProvider: nowProvider,
          ),
        ),
      ),
    );
  }

  @override
  State<DecisionComposerScreen> createState() => _DecisionComposerScreenState();
}

class _DecisionComposerScreenState extends State<DecisionComposerScreen> {
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _topicController = TextEditingController();
  final TextEditingController _dilemmaController = TextEditingController();
  final TextEditingController _optionsController = TextEditingController();
  final TextEditingController _choiceController = TextEditingController();
  final TextEditingController _expectationController = TextEditingController();

  /// 已选原则：id → 引用（顺序即勾选顺序）。
  final Map<String, PrincipleLinkItem> _selections = {};

  /// 破例原因输入框：id → controller（保留文本，切来切去不丢）。
  final Map<String, TextEditingController> _reasonControllers = {};

  List<Note> _allNotes = const [];
  bool _notesLoaded = false;
  bool _notesLoadFailed = false;
  bool _saving = false;

  String? _titleError;
  String? _dilemmaError;
  String? _choiceError;

  String _aiAuditSummary = '';

  String _principleQuery = '';
  String? _selectedCategory;

  _ReminderOption _reminderOption = _ReminderOption.thirtyDays;
  DateTime? _customReminder;

  @override
  void initState() {
    super.initState();
    final provided = widget.allNotes;
    if (provided != null) {
      _allNotes = provided;
      _notesLoaded = true;
    } else {
      unawaited(_loadAllNotes());
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _topicController.dispose();
    _dilemmaController.dispose();
    _optionsController.dispose();
    _choiceController.dispose();
    _expectationController.dispose();
    for (final controller in _reasonControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: Text(l10n.decisionCreate),
        actions: [
          TextButton(
            key: const Key('decision-save-appbar'),
            onPressed: _saving ? null : _save,
            child: Text(l10n.save),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildDecisionBlock(context, l10n),
              const SizedBox(height: 14),
              DecisionAuditPanel(
                allNotes: _allNotes,
                notesReady: _notesLoaded,
                notesLoadFailed: _notesLoadFailed,
                getDilemma: () => _dilemmaController.text,
                getOptions: () => _optionsController.text,
                getChoice: () => _choiceController.text,
                onAdopt: _handleAdopt,
                auditService: widget.auditService,
              ),
              if (_aiAuditSummary.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                _buildAuditSummaryPreview(context, l10n),
              ],
              const SizedBox(height: 14),
              _buildChoiceBlock(context, l10n),
              const SizedBox(height: 14),
              _buildPrincipleBlock(context, l10n),
              const SizedBox(height: 14),
              _buildReminderBlock(context, l10n),
            ],
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton.icon(
              key: const Key('decision-save-button'),
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check, size: 18),
              label: Text(l10n.save),
            ),
          ),
        ),
      ),
    );
  }

  // ── 块 1：决策与困境 ────────────────────────────────────────────────────

  Widget _buildDecisionBlock(
    BuildContext context,
    AppLocalizationsSimple l10n,
  ) {
    return _SectionCard(
      icon: Icons.flag_outlined,
      title: l10n.decisionCreate,
      children: [
        _buildTextField(
          key: const Key('decision-title-field'),
          controller: _titleController,
          label: l10n.decisionTitleLabel,
          hint: l10n.decisionTitleHint,
          errorText: _titleError,
          onChanged: (_) {
            if (_titleError != null) {
              setState(() => _titleError = null);
            }
          },
        ),
        const SizedBox(height: 12),
        _buildTextField(
          key: const Key('decision-topic-field'),
          controller: _topicController,
          label: l10n.decisionTopicLabel,
          hint: l10n.decisionTopicHint,
        ),
        const SizedBox(height: 12),
        _buildTextField(
          key: const Key('decision-dilemma-field'),
          controller: _dilemmaController,
          label: l10n.decisionDilemmaLabel,
          hint: l10n.decisionDilemmaHint,
          errorText: _dilemmaError,
          minLines: 3,
          maxLines: 6,
          textInputAction: TextInputAction.newline,
          onChanged: (_) {
            if (_dilemmaError != null) {
              setState(() => _dilemmaError = null);
            }
          },
        ),
        const SizedBox(height: 12),
        _buildTextField(
          key: const Key('decision-options-field'),
          controller: _optionsController,
          label: l10n.decisionOptionsLabel,
          hint: l10n.decisionOptionsHint,
          minLines: 2,
          maxLines: 5,
          textInputAction: TextInputAction.newline,
        ),
      ],
    );
  }

  // ── 审视摘要回填预览 ────────────────────────────────────────────────────

  Widget _buildAuditSummaryPreview(
    BuildContext context,
    AppLocalizationsSimple l10n,
  ) {
    final theme = Theme.of(context);
    return Container(
      key: const Key('decision-audit-summary'),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.25),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                Icons.fact_check_outlined,
                size: 15,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  l10n.decisionAuditTitle,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
              IconButton(
                key: const Key('decision-audit-summary-clear'),
                tooltip: l10n.cancel,
                onPressed:
                    _saving ? null : () => setState(() => _aiAuditSummary = ''),
                icon: const Icon(Icons.close, size: 16),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            _aiAuditSummary,
            maxLines: 6,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(height: 1.65),
          ),
        ],
      ),
    );
  }

  // ── 块 2：最终选择与预期 ────────────────────────────────────────────────

  Widget _buildChoiceBlock(
    BuildContext context,
    AppLocalizationsSimple l10n,
  ) {
    return _SectionCard(
      icon: Icons.alt_route_outlined,
      title: l10n.decisionChoiceLabel,
      children: [
        _buildTextField(
          key: const Key('decision-choice-field'),
          controller: _choiceController,
          label: l10n.decisionChoiceLabel,
          hint: l10n.decisionChoiceHint,
          errorText: _choiceError,
          minLines: 3,
          maxLines: 6,
          textInputAction: TextInputAction.newline,
          onChanged: (_) {
            if (_choiceError != null) {
              setState(() => _choiceError = null);
            }
          },
        ),
        const SizedBox(height: 12),
        _buildTextField(
          key: const Key('decision-expectation-field'),
          controller: _expectationController,
          label: l10n.decisionExpectationLabel,
          hint: l10n.decisionExpectationHint,
          minLines: 2,
          maxLines: 5,
          textInputAction: TextInputAction.newline,
        ),
      ],
    );
  }

  // ── 块 3：关联生效原则 ──────────────────────────────────────────────────

  Widget _buildPrincipleBlock(
    BuildContext context,
    AppLocalizationsSimple l10n,
  ) {
    final theme = Theme.of(context);
    final activePrinciples = _activePrinciples();
    final categories = PrincipleDecisionHelper.collectPrincipleCategories(
      activePrinciples,
    );
    final filtered = _filteredPrinciples(activePrinciples);

    return _SectionCard(
      icon: Icons.lightbulb_outline,
      title: l10n.decisionLinkedPrinciplesLabel,
      children: [
        if (!_notesLoaded)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          )
        else if (_notesLoadFailed)
          // 读取失败不能伪装成「还没有生效中的原则」，否则用户会以为原则没了。
          Row(
            key: const Key('decision-notes-load-failed'),
            children: [
              Expanded(
                child: Text(
                  l10n.loadFailed,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
              TextButton(
                key: const Key('decision-notes-reload-button'),
                onPressed: _saving ? null : _reloadAllNotes,
                child: Text(l10n.retry),
              ),
            ],
          )
        else if (activePrinciples.isEmpty)
          Text(
            l10n.decisionNoActivePrinciples,
            key: const Key('decision-no-active-principles'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          )
        else ...[
          TextField(
            key: const Key('decision-principle-search'),
            enabled: !_saving,
            onChanged: (value) => setState(() => _principleQuery = value),
            decoration: InputDecoration(
              hintText: l10n.principleSearchHint,
              prefixIcon: const Icon(Icons.search, size: 18),
              isDense: true,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ChoiceChip(
                key: const Key('decision-principle-category-all'),
                label: Text(l10n.filterAll),
                selected: _selectedCategory == null,
                onSelected: _saving
                    ? null
                    : (_) => setState(() => _selectedCategory = null),
              ),
              for (var index = 0; index < categories.length; index++)
                ChoiceChip(
                  key: Key('decision-principle-category-$index'),
                  label: Text(categories[index]),
                  selected: _selectedCategory == categories[index],
                  onSelected: _saving
                      ? null
                      : (_) => setState(
                            () => _selectedCategory = categories[index],
                          ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                l10n.decisionPickPrinciple,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            for (final note in filtered)
              // 区块卡片自带背景色，ListTile 的水波纹必须画在自己的 Material 上。
              Material(
                type: MaterialType.transparency,
                child: CheckboxListTile(
                  key: Key('decision-principle-select-${note.id}'),
                  value: _selections.containsKey(note.id),
                  onChanged: _saving ? null : (_) => _togglePrinciple(note),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(
                    PrincipleDecisionHelper.extractNoteTitle(note),
                    style: theme.textTheme.bodyMedium,
                  ),
                  subtitle: _principleSubtitle(theme, note),
                ),
              ),
          if (_selections.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              l10n.decisionPickPrinciple,
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            for (final link in _selections.values) ...[
              _buildSelectedPrinciple(context, l10n, link),
              const SizedBox(height: 8),
            ],
          ],
        ],
      ],
    );
  }

  Widget _buildSelectedPrinciple(
    BuildContext context,
    AppLocalizationsSimple l10n,
    PrincipleLinkItem link,
  ) {
    final theme = Theme.of(context);
    final isViolated = link.kind == PrincipleRelationKind.violated;
    final title = link.title.isNotEmpty
        ? link.title
        : (_noteById(link.principleId) == null
            ? link.principleId
            : PrincipleDecisionHelper.extractNoteTitle(
                _noteById(link.principleId)!,
              ));

    return Container(
      key: Key('decision-principle-selected-${link.principleId}'),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.onSurface.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isViolated
              ? AppTheme.warningColor.withValues(alpha: 0.5)
              : theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              IconButton(
                key: Key('decision-principle-remove-${link.principleId}'),
                tooltip: l10n.cancel,
                onPressed:
                    _saving ? null : () => _removePrinciple(link.principleId),
                icon: const Icon(Icons.close, size: 16),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              ChoiceChip(
                key: Key('decision-principle-followed-${link.principleId}'),
                label: Text(
                  l10n.decisionRelationFollowed,
                  style: const TextStyle(fontSize: 12),
                ),
                selected: !isViolated,
                onSelected: _saving
                    ? null
                    : (_) => _setRelation(
                          link.principleId,
                          PrincipleRelationKind.followed,
                        ),
              ),
              ChoiceChip(
                key: Key('decision-principle-violated-${link.principleId}'),
                label: Text(
                  l10n.decisionRelationViolated,
                  style: const TextStyle(fontSize: 12),
                ),
                selected: isViolated,
                onSelected: _saving
                    ? null
                    : (_) => _setRelation(
                          link.principleId,
                          PrincipleRelationKind.violated,
                        ),
              ),
            ],
          ),
          if (isViolated) ...[
            const SizedBox(height: 8),
            TextField(
              key: Key('decision-principle-reason-${link.principleId}'),
              controller: _reasonControllerFor(link.principleId),
              enabled: !_saving,
              minLines: 1,
              maxLines: 3,
              textInputAction: TextInputAction.newline,
              decoration: InputDecoration(
                hintText: l10n.decisionExceptionReasonHint,
                isDense: true,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget? _principleSubtitle(ThemeData theme, Note note) {
    final category = PrincipleDecisionHelper.extractPrincipleCategoryPath(note);
    if (category == null || category.isEmpty) {
      return null;
    }
    return Text(
      '#${PrincipleDecisionTags.principleRoot}/$category',
      style: theme.textTheme.labelSmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }

  // ── 块 4：复盘提醒 ──────────────────────────────────────────────────────

  Widget _buildReminderBlock(
    BuildContext context,
    AppLocalizationsSimple l10n,
  ) {
    final theme = Theme.of(context);
    final reminderTime = _reminderTime();
    return _SectionCard(
      icon: Icons.alarm,
      title: l10n.decisionReminderLabel,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _reminderChip(
              key: const Key('decision-reminder-7d'),
              label: l10n.decisionReminder7d,
              option: _ReminderOption.sevenDays,
            ),
            _reminderChip(
              key: const Key('decision-reminder-30d'),
              label: l10n.decisionReminder30d,
              option: _ReminderOption.thirtyDays,
            ),
            _reminderChip(
              key: const Key('decision-reminder-90d'),
              label: l10n.decisionReminder90d,
              option: _ReminderOption.ninetyDays,
            ),
            ChoiceChip(
              key: const Key('decision-reminder-custom'),
              label: Text(l10n.decisionReminderCustom),
              selected: _reminderOption == _ReminderOption.custom,
              onSelected: _saving ? null : (_) => _pickCustomReminder(),
            ),
            ChoiceChip(
              key: const Key('decision-reminder-none'),
              label: Text(l10n.decisionReminderNone),
              selected: _reminderOption == _ReminderOption.none,
              onSelected: _saving
                  ? null
                  : (_) =>
                      setState(() => _reminderOption = _ReminderOption.none),
            ),
          ],
        ),
        if (reminderTime != null) ...[
          const SizedBox(height: 10),
          Row(
            key: const Key('decision-reminder-preview'),
            children: [
              Icon(
                Icons.event_available_outlined,
                size: 14,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${l10n.decisionReminderTimePrefix} '
                  '${_formatDateTime(reminderTime)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _reminderChip({
    required Key key,
    required String label,
    required _ReminderOption option,
  }) {
    return ChoiceChip(
      key: key,
      label: Text(label),
      selected: _reminderOption == option,
      onSelected:
          _saving ? null : (_) => setState(() => _reminderOption = option),
    );
  }

  // ── 表单状态helpers ────────────────────────────────────────────────────

  Widget _buildTextField({
    required Key key,
    required TextEditingController controller,
    required String label,
    String? hint,
    String? errorText,
    int minLines = 1,
    int maxLines = 1,
    TextInputAction textInputAction = TextInputAction.next,
    ValueChanged<String>? onChanged,
  }) {
    return TextField(
      key: key,
      controller: controller,
      enabled: !_saving,
      minLines: minLines,
      maxLines: maxLines,
      textInputAction: textInputAction,
      onChanged: onChanged,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        errorText: errorText,
        border: const OutlineInputBorder(),
      ),
    );
  }

  Future<void> _loadAllNotes() async {
    try {
      final provider = Provider.of<AppProvider>(context, listen: false);
      final notes = await provider.loadAllNotesSnapshot();
      if (!mounted) {
        return;
      }
      setState(() {
        _allNotes = notes;
        _notesLoaded = true;
        _notesLoadFailed = false;
      });
    } on Object {
      if (!mounted) {
        return;
      }
      // 保留失败标记：主界面提示重试，审视面板也不允许拿空列表开审。
      setState(() {
        _notesLoadFailed = true;
        _notesLoaded = true;
      });
    }
  }

  void _reloadAllNotes() {
    if (_notesLoaded && !_notesLoadFailed) {
      return;
    }
    setState(() {
      _notesLoaded = false;
      _notesLoadFailed = false;
    });
    unawaited(_loadAllNotes());
  }

  DateTime _now() => widget.nowProvider?.call() ?? DateTime.now();

  /// 只有「未删除 + 原则笔记 + 生效中」才进选择器：草案还没想清楚，
  /// 已废弃的更是已经被推翻的判断，拿它们当标准比不选还糟。
  List<Note> _activePrinciples() {
    return _allNotes
        .where(
          (note) =>
              !note.isDeleted &&
              note.deletedAt == null &&
              PrincipleDecisionHelper.isPrincipleNote(note) &&
              PrincipleDecisionHelper.getPrincipleStatus(note) ==
                  PrincipleStatus.active,
        )
        .toList(growable: false);
  }

  List<Note> _filteredPrinciples(List<Note> activePrinciples) {
    final query = _principleQuery.trim().toLowerCase();
    final category = _selectedCategory;
    return activePrinciples.where((note) {
      final path =
          PrincipleDecisionHelper.extractPrincipleCategoryPath(note) ?? '';
      if (category != null && path != category) {
        return false;
      }
      if (query.isEmpty) {
        return true;
      }
      final title =
          PrincipleDecisionHelper.extractNoteTitle(note).toLowerCase();
      return title.contains(query) ||
          path.toLowerCase().contains(query) ||
          note.content.toLowerCase().contains(query);
    }).toList(growable: false);
  }

  Note? _noteById(String id) {
    for (final note in _allNotes) {
      if (note.id == id) {
        return note;
      }
    }
    return null;
  }

  void _togglePrinciple(Note note) {
    setState(() {
      if (_selections.containsKey(note.id)) {
        _selections.remove(note.id);
        return;
      }
      _selections[note.id] = PrincipleLinkItem(
        principleId: note.id,
        title: PrincipleDecisionHelper.extractNoteTitle(note),
      );
    });
  }

  void _removePrinciple(String principleId) {
    setState(() => _selections.remove(principleId));
  }

  void _setRelation(String principleId, PrincipleRelationKind kind) {
    final existing = _selections[principleId];
    if (existing == null) {
      return;
    }
    setState(() {
      _selections[principleId] = existing.copyWith(kind: kind);
      if (kind == PrincipleRelationKind.violated) {
        _reasonControllerFor(principleId);
      }
    });
  }

  TextEditingController _reasonControllerFor(String principleId) =>
      _reasonControllers.putIfAbsent(principleId, TextEditingController.new);

  /// 合并 AI 的推荐原则：AI 标破例的自动切破例并展开原因框，
  /// 但绝不覆盖用户已经手写的原因。
  void _handleAdopt(List<PrincipleLinkItem> links, String summary) {
    setState(() {
      for (final link in links) {
        final existing = _selections[link.principleId];
        final aiTitle =
            link.title.isNotEmpty ? link.title : (existing?.title ?? '');
        final aiViolated = link.kind == PrincipleRelationKind.violated;
        final manualReason =
            _reasonControllers[link.principleId]?.text.trim() ?? '';
        final reason = manualReason.isNotEmpty
            ? manualReason
            : link.exceptionReason.trim();
        if (existing == null) {
          _selections[link.principleId] = link.copyWith(
            title: aiTitle,
            exceptionReason: reason,
          );
        } else {
          _selections[link.principleId] = existing.copyWith(
            title: existing.title.isEmpty ? aiTitle : existing.title,
            kind: aiViolated ? PrincipleRelationKind.violated : existing.kind,
            exceptionReason: existing.exceptionReason.isEmpty
                ? reason
                : existing.exceptionReason,
          );
        }
        if (_selections[link.principleId]?.kind ==
            PrincipleRelationKind.violated) {
          final controller = _reasonControllerFor(link.principleId);
          if (controller.text.trim().isEmpty && reason.isNotEmpty) {
            controller.text = reason;
          }
        }
      }
      _aiAuditSummary = summary;
    });
  }

  /// 汇总已选原则；破例原因以输入框里的最新文本为准。
  List<PrincipleLinkItem> _collectPrincipleLinks() {
    return _selections.values.map((link) {
      if (link.kind != PrincipleRelationKind.violated) {
        return link;
      }
      final reason = _reasonControllers[link.principleId]?.text.trim() ?? '';
      return link.copyWith(exceptionReason: reason);
    }).toList(growable: false);
  }

  DateTime? _reminderTime() {
    final now = _now();
    return switch (_reminderOption) {
      _ReminderOption.sevenDays => now.add(const Duration(days: 7)),
      _ReminderOption.thirtyDays => now.add(const Duration(days: 30)),
      _ReminderOption.ninetyDays => now.add(const Duration(days: 90)),
      _ReminderOption.custom => _customReminder,
      _ReminderOption.none => null,
    };
  }

  Future<void> _pickCustomReminder() async {
    final now = _now();
    final initial = _customReminder ?? now.add(const Duration(days: 30));
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 3650)),
    );
    if (!mounted || date == null) {
      return;
    }
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (!mounted) {
      return;
    }
    final picked = DateTime(
      date.year,
      date.month,
      date.day,
      time?.hour ?? initial.hour,
      time?.minute ?? initial.minute,
    );
    setState(() {
      _reminderOption = _ReminderOption.custom;
      _customReminder = picked;
    });
  }

  Future<void> _save() async {
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    final title = _titleController.text.trim();
    final dilemma = _dilemmaController.text.trim();
    final choice = _choiceController.text.trim();
    if (title.isEmpty || dilemma.isEmpty || choice.isEmpty) {
      setState(() {
        _titleError = title.isEmpty ? l10n.decisionTitleRequired : null;
        _dilemmaError = dilemma.isEmpty ? l10n.decisionDilemmaRequired : null;
        _choiceError = choice.isEmpty ? l10n.decisionChoiceRequired : null;
      });
      return;
    }

    final markdown = PrincipleDecisionHelper.buildDecisionMarkdown(
      title: title,
      dilemma: dilemma,
      choice: choice,
      options: _optionsController.text,
      expectation: _expectationController.text,
      topic: _topicController.text,
      principleLinks: _collectPrincipleLinks(),
      aiAuditSummary: _aiAuditSummary,
    );
    final reminderTime = _reminderTime();
    final provider = Provider.of<AppProvider>(context, listen: false);

    setState(() {
      _saving = true;
      _titleError = null;
      _dilemmaError = null;
      _choiceError = null;
    });
    try {
      final created = await provider.createNote(markdown);
      if (reminderTime != null) {
        try {
          await provider.setNoteReminder(created.id, reminderTime);
        } on Object {
          // 提醒只是附加动作：排不上提醒也不能把已经写好的决策弄丢。
        }
      }
      if (!mounted) {
        return;
      }
      SnackBarUtils.showSuccess(context, l10n.decisionCreated);
      Navigator.of(context).pop(created);
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() => _saving = false);
      SnackBarUtils.showError(context, '创建决策失败，请重试');
    }
  }

  String _formatDateTime(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)} '
        '${two(time.hour)}:${two(time.minute)}';
  }
}

/// 带标题的表单区块。
class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.icon,
    required this.title,
    required this.children,
  });

  final IconData icon;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final surfaceColor =
        isDark ? AppTheme.darkCardColor : AppTheme.surfaceColor;
    final borderColor =
        isDark ? AppTheme.darkDividerColor : AppTheme.dividerColor;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: surfaceColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(icon, size: 17, color: theme.colorScheme.primary),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }
}
