import 'package:flutter/material.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/principle_decision_models.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/note_reference.dart';
import 'package:inkpaper/utils/principle_decision_helper.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:provider/provider.dart';

/// 新建 / 编辑原则的底部表单。
///
/// 只负责收集输入并生成标准 Markdown，落盘统一复用
/// [AppProvider.createNote]，不新增数据库字段。
class PrincipleEditorSheet extends StatefulWidget {
  const PrincipleEditorSheet({
    super.key,
    this.initialTitle = '',
    this.initialCategoryPath,
    this.initialStatus = PrincipleStatus.active,
    this.initialEvidenceRefs = const [],
    this.existingCategories = const [],
  });

  /// 预填标题（从笔记蒸馏原则时会带上原句）。
  final String initialTitle;

  /// 预填分类路径，如 `思维模型/决策`。
  final String? initialCategoryPath;

  /// 预填状态。
  final PrincipleStatus initialStatus;

  /// 预挂的来源证据引用。
  final List<NoteReference> initialEvidenceRefs;

  /// 已有的分类路径快捷项；为空时不展示快捷芯片。
  final List<String> existingCategories;

  /// 弹出表单并返回创建好的笔记（取消时返回 `null`）。
  static Future<Note?> show(
    BuildContext context, {
    String initialTitle = '',
    String? initialCategoryPath,
    PrincipleStatus initialStatus = PrincipleStatus.active,
    List<NoteReference> initialEvidenceRefs = const [],
    List<String>? existingCategories,
  }) async {
    var categories = existingCategories;
    if (categories == null) {
      final appProvider = Provider.of<AppProvider>(context, listen: false);
      try {
        final allNotes = await appProvider.loadAllNotesSnapshot();
        categories = PrincipleDecisionHelper.collectPrincipleCategories(
          allNotes,
        );
      } on Object {
        // 分类只是输入辅助，读全库失败不能挡住「新建原则」本身。
        categories = const <String>[];
      }
    }
    if (!context.mounted) {
      return null;
    }
    return showModalBottomSheet<Note>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => PrincipleEditorSheet(
        initialTitle: initialTitle,
        initialCategoryPath: initialCategoryPath,
        initialStatus: initialStatus,
        initialEvidenceRefs: initialEvidenceRefs,
        existingCategories: categories ?? const <String>[],
      ),
    );
  }

  @override
  State<PrincipleEditorSheet> createState() => _PrincipleEditorSheetState();
}

class _PrincipleEditorSheetState extends State<PrincipleEditorSheet> {
  late final TextEditingController _titleController;
  late final TextEditingController _categoryController;
  late final TextEditingController _scenarioController;
  late final TextEditingController _boundaryController;
  late PrincipleStatus _status;
  late List<NoteReference> _evidenceRefs;
  String? _titleError;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.initialTitle);
    _categoryController = TextEditingController(
      text: widget.initialCategoryPath ?? '',
    );
    _scenarioController = TextEditingController();
    _boundaryController = TextEditingController();
    _status = widget.initialStatus;
    _evidenceRefs = List<NoteReference>.of(widget.initialEvidenceRefs);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _categoryController.dispose();
    _scenarioController.dispose();
    _boundaryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final surfaceColor =
        isDark ? AppTheme.darkCardColor : AppTheme.surfaceColor;
    final borderColor =
        isDark ? AppTheme.darkDividerColor : AppTheme.dividerColor;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: surfaceColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(
          color: borderColor.withValues(alpha: isDark ? 0.6 : 0.8),
        ),
      ),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.9,
          ),
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 8, 20, 20 + bottomInset),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.onSurfaceVariant.withValues(
                        alpha: 0.3,
                      ),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Icon(
                      Icons.lightbulb_outline,
                      size: 20,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l10n.principleCreate,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip:
                          MaterialLocalizations.of(context).closeButtonTooltip,
                      onPressed:
                          _saving ? null : () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('principle-title-field'),
                  controller: _titleController,
                  enabled: !_saving,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: l10n.principleTitleLabel,
                    hintText: l10n.principleTitleHint,
                    errorText: _titleError,
                    border: const OutlineInputBorder(),
                  ),
                  onChanged: (_) {
                    if (_titleError == null) {
                      return;
                    }
                    setState(() => _titleError = null);
                  },
                ),
                const SizedBox(height: 14),
                TextField(
                  key: const Key('principle-category-field'),
                  controller: _categoryController,
                  enabled: !_saving,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: l10n.principleCategoryLabel,
                    hintText: l10n.principleCategoryHint,
                    border: const OutlineInputBorder(),
                  ),
                ),
                if (widget.existingCategories.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (var index = 0;
                          index < widget.existingCategories.length;
                          index++)
                        ActionChip(
                          key: Key('principle-category-chip-$index'),
                          label: Text(widget.existingCategories[index]),
                          onPressed: _saving
                              ? null
                              : () => _applyCategory(
                                    widget.existingCategories[index],
                                  ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 18),
                Text(
                  l10n.principleStatusLabel,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final status in PrincipleStatus.values)
                      ChoiceChip(
                        key: Key('principle-status-${status.name}'),
                        label: Text(_statusLabel(l10n, status)),
                        selected: _status == status,
                        onSelected: _saving
                            ? null
                            : (_) => setState(() => _status = status),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                TextField(
                  key: const Key('principle-scenario-field'),
                  controller: _scenarioController,
                  enabled: !_saving,
                  minLines: 2,
                  maxLines: 4,
                  decoration: InputDecoration(
                    labelText: l10n.principleScenarioLabel,
                    hintText: l10n.principleScenarioHint,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  key: const Key('principle-boundary-field'),
                  controller: _boundaryController,
                  enabled: !_saving,
                  minLines: 2,
                  maxLines: 4,
                  decoration: InputDecoration(
                    labelText: l10n.principleBoundaryLabel,
                    hintText: l10n.principleBoundaryHint,
                    border: const OutlineInputBorder(),
                  ),
                ),
                if (_evidenceRefs.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Text(
                    l10n.principleEvidenceLabel,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final reference in _evidenceRefs)
                        InputChip(
                          key: Key('principle-evidence-${reference.noteId}'),
                          label: Text(reference.displayTitle),
                          onDeleted: _saving
                              ? null
                              : () => setState(
                                    () => _evidenceRefs.remove(reference),
                                  ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 22),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    key: const Key('principle-save-button'),
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check, size: 18),
                    label: Text(l10n.principleCreate),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _applyCategory(String category) {
    _categoryController.value = TextEditingValue(
      text: category,
      selection: TextSelection.collapsed(offset: category.length),
    );
  }

  Future<void> _save() async {
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      setState(() => _titleError = l10n.principleTitleRequired);
      return;
    }

    final appProvider = Provider.of<AppProvider>(context, listen: false);
    final markdown = PrincipleDecisionHelper.buildPrincipleMarkdown(
      title: title,
      categoryPath: _categoryController.text,
      status: _status,
      scenario: _scenarioController.text,
      boundary: _boundaryController.text,
      evidenceRefs: _evidenceRefs,
    );

    setState(() {
      _saving = true;
      _titleError = null;
    });
    try {
      final createdNote = await appProvider.createNote(markdown);
      if (!mounted) {
        return;
      }
      SnackBarUtils.showSuccess(context, l10n.principleCreated);
      Navigator.of(context).pop(createdNote);
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() => _saving = false);
      SnackBarUtils.showError(context, '创建原则失败，请重试');
    }
  }
}

String _statusLabel(AppLocalizationsSimple l10n, PrincipleStatus status) =>
    switch (status) {
      PrincipleStatus.draft => l10n.principleStatusDraft,
      PrincipleStatus.active => l10n.principleStatusActive,
      PrincipleStatus.deprecated => l10n.principleStatusDeprecated,
    };
