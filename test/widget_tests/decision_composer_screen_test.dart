import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/app_config_model.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/decision_audit_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/note_reference.dart';
import 'package:inkpaper/widgets/decision_composer_screen.dart';
import 'package:provider/provider.dart';

Note _note({
  required String id,
  required String content,
  List<String> tags = const [],
  DateTime? updatedAt,
  DateTime? deletedAt,
  String rowStatus = 'NORMAL',
}) {
  final date = updatedAt ?? DateTime(2026);
  return Note(
    id: id,
    content: content,
    tags: tags,
    createdAt: date,
    updatedAt: date,
    deletedAt: deletedAt,
    rowStatus: rowStatus,
  );
}

class _FakeAppProvider extends AppProvider {
  _FakeAppProvider({
    required this.config,
    this.snapshot = const [],
  });

  final AppConfig config;
  final List<Note> snapshot;
  final List<String> createdContents = [];
  final List<({String noteId, DateTime reminderTime})> reminders = [];

  @override
  AppConfig get appConfig => config;

  @override
  Future<List<Note>> loadAllNotesSnapshot() async => snapshot;

  @override
  Future<Note> createNote(
    String content, {
    DateTime? createdAt,
    DateTime? updatedAt,
  }) async {
    createdContents.add(content);
    final now = createdAt ?? DateTime(2026, 1, 1, 9);
    return Note(
      id: 'created-${createdContents.length}',
      content: content.trimRight(),
      createdAt: now,
      updatedAt: updatedAt ?? now,
    );
  }

  @override
  Future<bool> setNoteReminder(String noteId, DateTime reminderTime) async {
    reminders.add((noteId: noteId, reminderTime: reminderTime));
    return true;
  }
}

/// 全库快照“还在读”的替身：只有测试手动 complete 后才会拿到笔记。
class _PendingSnapshotProvider extends _FakeAppProvider {
  _PendingSnapshotProvider({required super.config});

  final Completer<List<Note>> pending = Completer<List<Note>>();

  @override
  Future<List<Note>> loadAllNotesSnapshot() => pending.future;
}

/// 第一次读全库快照直接报错的替身，用来验证失败态与重试。
class _FlakySnapshotProvider extends _FakeAppProvider {
  _FlakySnapshotProvider({
    required super.config,
    required this.snapshotNotes,
  });

  final List<Note> snapshotNotes;
  int snapshotCalls = 0;

  @override
  Future<List<Note>> loadAllNotesSnapshot() async {
    snapshotCalls++;
    if (snapshotCalls == 1) {
      throw StateError('全库快照读取失败');
    }
    return snapshotNotes;
  }
}

class _FakeDecisionAuditService extends DecisionAuditService {
  _FakeDecisionAuditService({required this.onAudit, this.onFollowUp});

  final DecisionAuditResult Function(String dilemma) onAudit;
  final DecisionAuditResult Function(String question)? onFollowUp;

  int auditCalls = 0;
  final List<String> followUpQuestions = [];
  final List<List<DecisionAuditTurn>> followUpHistories = [];

  @override
  Future<DecisionAuditResult> audit({
    required AppConfig config,
    required String dilemma,
    required List<Note> allNotes,
    String? options,
    String? choice,
    void Function(String delta, {required bool reasoning})? onProgress,
  }) async {
    auditCalls++;
    onProgress?.call('先翻一遍历史老坑。', reasoning: true);
    onProgress?.call('正在核对生效原则。', reasoning: false);
    return onAudit(dilemma);
  }

  @override
  Future<DecisionAuditResult> followUp({
    required AppConfig config,
    required DecisionAuditContextSnapshot contextSnapshot,
    required List<DecisionAuditTurn> history,
    required String question,
    void Function(String delta, {required bool reasoning})? onProgress,
  }) async {
    followUpQuestions.add(question);
    followUpHistories.add(List<DecisionAuditTurn>.unmodifiable(history));
    onProgress?.call('再追一层。', reasoning: true);
    final builder = onFollowUp;
    if (builder == null) {
      return DecisionAuditResult.error(
        '没有配置追问',
        contextSnapshot: contextSnapshot,
      );
    }
    return builder(question);
  }
}

/// 追问一直挂着不回包的替身，用来检查追问进行中的按钮状态。
class _GatedFollowUpService extends _FakeDecisionAuditService {
  _GatedFollowUpService({required super.onAudit});

  final Completer<DecisionAuditResult> pendingFollowUp =
      Completer<DecisionAuditResult>();

  @override
  Future<DecisionAuditResult> followUp({
    required AppConfig config,
    required DecisionAuditContextSnapshot contextSnapshot,
    required List<DecisionAuditTurn> history,
    required String question,
    void Function(String delta, {required bool reasoning})? onProgress,
  }) {
    followUpQuestions.add(question);
    followUpHistories.add(List<DecisionAuditTurn>.unmodifiable(history));
    return pendingFollowUp.future;
  }
}

AppConfig _aiConfig() => AppConfig(
      aiEnabled: true,
      aiApiUrl: 'https://api.example.com/v1/chat/completions',
      aiApiKey: 'sk-test',
    );

DecisionAuditResult _result({
  required String rawText,
  required DecisionAuditContextSnapshot snapshot,
  String reasoning = '',
  List<String> matched = const [],
  List<String> violated = const [],
}) {
  return DecisionAuditResult(
    rawText: rawText,
    sections: DecisionAuditService.parseSections(rawText),
    contextSnapshot: snapshot,
    reasoning: reasoning,
    matchedPrincipleIds: matched,
    violatedPrincipleIds: violated,
  );
}

Widget _app(AppProvider provider, Widget home) {
  return ChangeNotifierProvider<AppProvider>.value(
    value: provider,
    child: MaterialApp(
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: const [
        AppLocalizationsSimple.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.lightTheme(),
      home: home,
    ),
  );
}

void _useTallSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1000, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _openComposer(
  WidgetTester tester,
  _FakeAppProvider provider, {
  required List<Note>? allNotes,
  DecisionAuditService? auditService,
  DateTime? now,
  bool settleAfterPush = true,
  DecisionChatSummary? initialDraft,
}) async {
  await tester.pumpWidget(
    _app(
      provider,
      Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              key: const Key('open-decision-composer'),
              onPressed: () => Navigator.of(context).push<Note>(
                MaterialPageRoute<Note>(
                  builder: (_) => DecisionComposerScreen(
                    allNotes: allNotes,
                    auditService: auditService,
                    nowProvider: now == null ? null : () => now,
                    initialDraft: initialDraft,
                  ),
                ),
              ),
              child: const Text('打开决策单'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('open-decision-composer')));
  if (settleAfterPush) {
    await tester.pumpAndSettle();
  } else {
    // 加载态里有常驻的进度圈，pumpAndSettle 永远等不到静止。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// 加载态里不能 pumpAndSettle，只能推固定帧。
Future<void> _tapVisibleWithoutSettle(
  WidgetTester tester,
  Finder finder,
) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _fillRequiredFields(WidgetTester tester) async {
  await tester.enterText(
    find.byKey(const Key('decision-title-field')),
    '要不要接这个新项目',
  );
  await tester.enterText(
    find.byKey(const Key('decision-dilemma-field')),
    '手上的项目已经很满，但机会难得',
  );
  await tester.enterText(
    find.byKey(const Key('decision-choice-field')),
    '先做两周小规模验证再决定',
  );
}

void main() {
  testWidgets('决策单：只列生效原则，破例原因与 7 天提醒正确落盘', (tester) async {
    _useTallSurface(tester);
    final now = DateTime(2026, 1, 1, 9);
    final notes = [
      _note(id: 'p-active', content: '## 长期主义\n\n#原则/职业'),
      _note(id: 'p-draft', content: '## 草案原则\n\n#原则/职业 #原则状态/草案'),
      _note(
        id: 'p-deprecated',
        content: '## 废弃原则\n\n#原则/职业 #原则状态/已废弃',
      ),
      _note(
        id: 'p-deleted',
        content: '## 已删原则\n\n#原则/职业',
        deletedAt: DateTime(2025, 12),
      ),
      _note(id: 'plain-note', content: '一条普通笔记'),
      _note(id: 'p-other', content: '## 未分类原则\n\n#原则'),
    ];
    final provider = _FakeAppProvider(config: AppConfig(), snapshot: notes);
    addTearDown(provider.dispose);

    await _openComposer(
      tester,
      provider,
      allNotes: notes,
      now: now,
    );

    expect(
      find.byKey(const Key('decision-principle-select-p-active')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('decision-principle-select-p-other')),
      findsOneWidget,
    );

    // 关键词搜索：只留下命中的生效原则。
    await tester.enterText(
      find.byKey(const Key('decision-principle-search')),
      '长期',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('decision-principle-select-p-active')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('decision-principle-select-p-other')),
      findsNothing,
    );
    await tester.enterText(
      find.byKey(const Key('decision-principle-search')),
      '搜不到的关键词',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('decision-principle-select-p-active')),
      findsNothing,
    );
    await tester.enterText(
      find.byKey(const Key('decision-principle-search')),
      '',
    );
    await tester.pumpAndSettle();

    // 分类快捷芯片：切到「职业」后只剩该分类下的原则。
    await _tapVisible(
      tester,
      find.byKey(const Key('decision-principle-category-0')),
    );
    expect(
      find.byKey(const Key('decision-principle-select-p-active')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('decision-principle-select-p-other')),
      findsNothing,
    );
    await _tapVisible(
      tester,
      find.byKey(const Key('decision-principle-category-all')),
    );
    expect(
      find.byKey(const Key('decision-principle-select-p-other')),
      findsOneWidget,
    );
    expect(find.text('草案原则'), findsNothing);
    expect(find.text('废弃原则'), findsNothing);
    expect(find.text('已删原则'), findsNothing);
    expect(find.text('一条普通笔记'), findsNothing);

    await _fillRequiredFields(tester);

    await _tapVisible(
      tester,
      find.byKey(const Key('decision-principle-select-p-active')),
    );
    expect(
      find.byKey(const Key('decision-principle-selected-p-active')),
      findsOneWidget,
    );

    await _tapVisible(
      tester,
      find.byKey(const Key('decision-principle-violated-p-active')),
    );
    await tester.enterText(
      find.byKey(const Key('decision-principle-reason-p-active')),
      '这次是阶段性例外，验证窗口只有两周',
    );
    await tester.pump();

    await _tapVisible(tester, find.byKey(const Key('decision-reminder-7d')));
    await tester.tap(find.byKey(const Key('decision-save-button')));
    await tester.pumpAndSettle();

    expect(provider.createdContents, hasLength(1));
    final markdown = provider.createdContents.single;
    final payload = const NoteReference('p-active', title: '长期主义').payload;
    expect(markdown, contains('## 要不要接这个新项目'));
    expect(markdown, contains('### 关联原则'));
    expect(
      markdown,
      contains('- 破例：[[$payload]] — 这次是阶段性例外，验证窗口只有两周'),
    );
    expect(markdown, contains('#决策'));
    expect(markdown, contains('#决策状态/待复盘'));
    expect(provider.reminders, hasLength(1));
    expect(provider.reminders.single.noteId, 'created-1');
    expect(
      provider.reminders.single.reminderTime,
      now.add(const Duration(days: 7)),
    );
  });

  testWidgets('决策单：选择暂不提醒时保存成功且不排提醒', (tester) async {
    _useTallSurface(tester);
    final notes = [_note(id: 'p-active', content: '## 长期主义\n\n#原则')];
    final provider = _FakeAppProvider(config: AppConfig(), snapshot: notes);
    addTearDown(provider.dispose);

    await _openComposer(
      tester,
      provider,
      allNotes: notes,
      now: DateTime(2026, 1, 1, 9),
    );
    await _fillRequiredFields(tester);

    await _tapVisible(tester, find.byKey(const Key('decision-reminder-none')));
    expect(find.byKey(const Key('decision-reminder-preview')), findsNothing);

    await tester.tap(find.byKey(const Key('decision-save-button')));
    await tester.pumpAndSettle();

    expect(provider.createdContents, hasLength(1));
    expect(provider.createdContents.single, contains('#决策状态/待复盘'));
    expect(provider.reminders, isEmpty);
  });

  testWidgets('决策单：未传全量笔记时异步读取全库快照筛选原则', (tester) async {
    _useTallSurface(tester);
    final notes = [
      _note(id: 'p-active', content: '## 快照原则\n\n#原则/职业'),
      _note(
        id: 'p-draft',
        content: '## 快照草案\n\n#原则/职业 #原则状态/草案',
      ),
    ];
    final provider = _FakeAppProvider(config: AppConfig(), snapshot: notes);
    addTearDown(provider.dispose);

    await _openComposer(
      tester,
      provider,
      allNotes: null,
      now: DateTime(2026, 1, 1, 9),
    );

    expect(find.text('快照原则'), findsOneWidget);
    expect(find.text('快照草案'), findsNothing);
  });

  testWidgets('决策单：未配置 AI 时温和降级，仍可离线记录决策', (tester) async {
    _useTallSurface(tester);
    final notes = [_note(id: 'p-active', content: '## 长期主义\n\n#原则')];
    final provider = _FakeAppProvider(config: AppConfig(), snapshot: notes);
    addTearDown(provider.dispose);

    await _openComposer(
      tester,
      provider,
      allNotes: notes,
      now: DateTime(2026, 1, 1, 9),
    );
    await _fillRequiredFields(tester);

    await _tapVisible(
      tester,
      find.byKey(const Key('decision-audit-start-button')),
    );

    expect(
      find.byKey(const Key('decision-audit-not-configured')),
      findsOneWidget,
    );
    expect(find.text('还没有配置 AI 服务'), findsOneWidget);

    await tester.tap(find.byKey(const Key('decision-save-button')));
    await tester.pumpAndSettle();

    expect(provider.createdContents, hasLength(1));
    expect(
      provider.createdContents.single,
      isNot(contains('### AI 原则审视摘要')),
    );
  });

  testWidgets('决策单：多轮审视、可折叠思考链与一键采纳回填摘要', (tester) async {
    _useTallSurface(tester);
    final now = DateTime(2026, 1, 1, 9);
    final notes = [
      _note(id: 'p-1', content: '## 先验证再投入\n\n#原则/职业/投资'),
      _note(id: 'p-2', content: '## 不透支注意力\n\n#原则/精力'),
      _note(id: 'p-3', content: '## 写下最坏结果\n\n#原则/思维模型'),
    ];
    const dilemma = '手上的项目已经很满，但机会难得';
    final snapshot = DecisionAuditService.buildContext(
      dilemma: dilemma,
      allNotes: notes,
    );
    const initialRaw = '''
【命中的生效原则】
[P1] 先验证再投入：这次机会需要先做小规模验证再承诺。
【潜在违背与历史老坑】
[P2] 不透支注意力：上一次同时开三个项目导致全线延期。
【盲区反问】
如果三个月后项目失败，你能接受吗？''';
    const followUpRaw = '''
【命中的生效原则】
[P3] 写下最坏结果：先把最坏结果写下来，再决定是否投入。
【潜在违背与历史老坑】
[P1] 先验证再投入：两周验证窗口本身就是对这条原则的沿用与违背并存。''';
    final service = _FakeDecisionAuditService(
      onAudit: (_) => _result(
        rawText: initialRaw,
        snapshot: snapshot,
        reasoning: '我在对照生效原则与历史踩坑。',
        matched: const ['p-1'],
        violated: const ['p-2'],
      ),
      onFollowUp: (_) => _result(
        rawText: followUpRaw,
        snapshot: snapshot,
        reasoning: '追问需要重新检查 P1 的边界。',
        matched: const ['p-3'],
        violated: const ['p-1'],
      ),
    );
    final provider = _FakeAppProvider(
      config: AppConfig(
        aiEnabled: true,
        aiApiUrl: 'https://api.example.com/v1/chat/completions',
        aiApiKey: 'sk-test',
      ),
      snapshot: notes,
    );
    addTearDown(provider.dispose);

    await _openComposer(
      tester,
      provider,
      allNotes: notes,
      auditService: service,
      now: now,
    );
    await _fillRequiredFields(tester);

    await _tapVisible(
      tester,
      find.byKey(const Key('decision-audit-start-button')),
    );

    expect(service.auditCalls, 1);
    expect(find.text('【命中的生效原则】'), findsOneWidget);
    expect(find.text('【潜在违背与历史老坑】'), findsOneWidget);
    expect(find.text('【盲区反问】'), findsOneWidget);
    expect(
      find.byKey(const Key('decision-audit-thinking-initial')),
      findsOneWidget,
    );
    expect(find.text('我在对照生效原则与历史踩坑。'), findsNothing);

    await tester.tap(
      find.byKey(const Key('decision-audit-thinking-initial')),
    );
    await tester.pumpAndSettle();
    expect(find.text('我在对照生效原则与历史踩坑。'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('decision-audit-follow-up-field')),
      '那 P1 到底算不算被违背了？',
    );
    await _tapVisible(
      tester,
      find.byKey(const Key('decision-audit-follow-up-send')),
    );

    expect(service.followUpQuestions, ['那 P1 到底算不算被违背了？']);
    // 追问历史第一条必须是首轮审视回复，否则模型看不到自己上一轮说了什么。
    expect(service.followUpHistories, hasLength(1));
    final followUpHistory = service.followUpHistories.single;
    expect(followUpHistory, hasLength(1));
    expect(followUpHistory.single.role, 'assistant');
    expect(followUpHistory.single.content, initialRaw);
    expect(followUpHistory.single.reasoning, '我在对照生效原则与历史踩坑。');
    expect(find.byKey(const Key('decision-audit-round-0')), findsOneWidget);

    await _tapVisible(
      tester,
      find.byKey(const Key('decision-audit-adopt-button')),
    );

    expect(
      find.byKey(const Key('decision-principle-selected-p-1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('decision-principle-selected-p-2')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('decision-principle-selected-p-3')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('decision-audit-summary')), findsOneWidget);

    final p1 = const NoteReference('p-1', title: '先验证再投入').payload;
    final p2 = const NoteReference('p-2', title: '不透支注意力').payload;
    final p3 = const NoteReference('p-3', title: '写下最坏结果').payload;

    await tester.tap(find.byKey(const Key('decision-save-button')));
    await tester.pumpAndSettle();

    expect(provider.createdContents, hasLength(1));
    final markdown = provider.createdContents.single;
    // 同一原则任一轮被判破例，采纳结果必须是破例（违背优先）。
    expect(markdown, contains('- 破例：[[$p1]]'));
    expect(markdown, contains('- 破例：[[$p2]]'));
    expect(markdown, contains('- 遵循：[[$p3]]'));
    expect(markdown, contains('### AI 原则审视摘要'));
    expect(markdown, contains('【盲区反问】'));
    expect(provider.reminders, hasLength(1));
    expect(
      provider.reminders.single.reminderTime,
      now.add(const Duration(days: 30)),
    );
  });

  testWidgets('决策单：困境为空时点击审视只提示，不调用 AI', (tester) async {
    _useTallSurface(tester);
    final notes = [_note(id: 'p-active', content: '## 长期主义\n\n#原则')];
    final provider = _FakeAppProvider(config: AppConfig(), snapshot: notes);
    addTearDown(provider.dispose);
    final service = _FakeDecisionAuditService(
      onAudit: (_) => throw StateError('困境为空时不应该调用 AI'),
    );

    await _openComposer(
      tester,
      provider,
      allNotes: notes,
      auditService: service,
      now: DateTime(2026, 1, 1, 9),
    );

    await _tapVisible(
      tester,
      find.byKey(const Key('decision-audit-start-button')),
    );

    expect(service.auditCalls, 0);
    expect(
      find.byKey(const Key('decision-audit-dilemma-hint')),
      findsOneWidget,
    );
    expect(find.text('先写下背景与困境再开始审视'), findsOneWidget);
  });

  testWidgets('决策单：采纳 AI 推荐不覆盖手写破例原因', (tester) async {
    _useTallSurface(tester);
    final notes = [
      _note(id: 'p-1', content: '## 先验证再投入\n\n#原则/职业'),
      _note(id: 'p-2', content: '## 不透支注意力\n\n#原则/精力'),
    ];
    final snapshot = DecisionAuditService.buildContext(
      dilemma: '手上的项目已经很满，但机会难得',
      allNotes: notes,
    );
    // AI 把 P1 判为「遵循」，而用户已手写为破例：采纳必须保留用户的判断。
    final service = _FakeDecisionAuditService(
      onAudit: (_) => _result(
        rawText: '【命中的生效原则】\n[P1] 先验证再投入：先做两周验证就不违背。',
        snapshot: snapshot,
        matched: const ['p-1', 'p-2'],
      ),
    );
    final provider = _FakeAppProvider(
      config: AppConfig(
        aiEnabled: true,
        aiApiUrl: 'https://api.example.com/v1/chat/completions',
        aiApiKey: 'sk-test',
      ),
      snapshot: notes,
    );
    addTearDown(provider.dispose);

    await _openComposer(
      tester,
      provider,
      allNotes: notes,
      auditService: service,
      now: DateTime(2026, 1, 1, 9),
    );
    await _fillRequiredFields(tester);

    const manualReason = '这次是阶段性例外：客户只给两周验证窗口';
    await _tapVisible(
      tester,
      find.byKey(const Key('decision-principle-select-p-1')),
    );
    await _tapVisible(
      tester,
      find.byKey(const Key('decision-principle-violated-p-1')),
    );
    await tester.enterText(
      find.byKey(const Key('decision-principle-reason-p-1')),
      manualReason,
    );
    await tester.pump();

    await _tapVisible(
      tester,
      find.byKey(const Key('decision-audit-start-button')),
    );
    expect(service.auditCalls, 1);

    await _tapVisible(
      tester,
      find.byKey(const Key('decision-audit-adopt-button')),
    );

    final reasonField = tester.widget<TextField>(
      find.byKey(const Key('decision-principle-reason-p-1')),
    );
    expect(reasonField.controller?.text, manualReason);
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const Key('decision-principle-violated-p-1')),
          )
          .selected,
      isTrue,
    );

    await tester.tap(find.byKey(const Key('decision-save-button')));
    await tester.pumpAndSettle();

    expect(provider.createdContents, hasLength(1));
    final p1 = const NoteReference('p-1', title: '先验证再投入').payload;
    expect(
      provider.createdContents.single,
      contains('- 破例：[[$p1]] — $manualReason'),
    );
  });

  testWidgets('决策单：全库快照未就绪时不允许拿空列表开始审视', (tester) async {
    _useTallSurface(tester);
    const dilemma = '手上的项目已经很满，但机会难得';
    final notes = [_note(id: 'p-1', content: '## 先验证再投入\n\n#原则/职业')];
    final snapshot = DecisionAuditService.buildContext(
      dilemma: dilemma,
      allNotes: notes,
    );
    final service = _FakeDecisionAuditService(
      onAudit: (_) => _result(
        rawText: '【盲区反问】先把最坏结果写下来。',
        snapshot: snapshot,
      ),
    );
    final provider = _PendingSnapshotProvider(
      config: AppConfig(
        aiEnabled: true,
        aiApiUrl: 'https://api.example.com/v1/chat/completions',
        aiApiKey: 'sk-test',
      ),
    );
    addTearDown(provider.dispose);

    await _openComposer(
      tester,
      provider,
      allNotes: null,
      auditService: service,
      now: DateTime(2026, 1, 1, 9),
      settleAfterPush: false,
    );
    await tester.enterText(
      find.byKey(const Key('decision-dilemma-field')),
      dilemma,
    );
    await tester.pump();

    await _tapVisibleWithoutSettle(
      tester,
      find.byKey(const Key('decision-audit-start-button')),
    );

    expect(service.auditCalls, 0);
    expect(find.text('原则还在读取，请稍候再开始审视'), findsOneWidget);

    provider.pending.complete(notes);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('decision-principle-select-p-1')),
      findsOneWidget,
    );

    await _tapVisible(
      tester,
      find.byKey(const Key('decision-audit-start-button')),
    );
    expect(service.auditCalls, 1);
  });

  testWidgets('决策单：全库快照读取失败时显示失败态并可重试', (tester) async {
    _useTallSurface(tester);
    const dilemma = '手上的项目已经很满，但机会难得';
    final notes = [_note(id: 'p-1', content: '## 先验证再投入\n\n#原则/职业')];
    final snapshot = DecisionAuditService.buildContext(
      dilemma: dilemma,
      allNotes: notes,
    );
    final service = _FakeDecisionAuditService(
      onAudit: (_) => _result(
        rawText: '【盲区反问】先把最坏结果写下来。',
        snapshot: snapshot,
      ),
    );
    final provider = _FlakySnapshotProvider(
      config: AppConfig(
        aiEnabled: true,
        aiApiUrl: 'https://api.example.com/v1/chat/completions',
        aiApiKey: 'sk-test',
      ),
      snapshotNotes: notes,
    );
    addTearDown(provider.dispose);

    await _openComposer(
      tester,
      provider,
      allNotes: null,
      auditService: service,
      now: DateTime(2026, 1, 1, 9),
    );

    // 读取失败必须显式提示，不能伪装成「还没有生效中的原则」。
    expect(find.byKey(const Key('decision-notes-load-failed')), findsOneWidget);
    expect(
      find.byKey(const Key('decision-no-active-principles')),
      findsNothing,
    );

    await tester.enterText(
      find.byKey(const Key('decision-dilemma-field')),
      dilemma,
    );
    await tester.pump();
    await _tapVisible(
      tester,
      find.byKey(const Key('decision-audit-start-button')),
    );
    expect(service.auditCalls, 0);
    expect(find.text('原则列表加载失败，请先重新加载再审视'), findsOneWidget);

    await _tapVisible(
      tester,
      find.byKey(const Key('decision-notes-reload-button')),
    );
    expect(find.byKey(const Key('decision-notes-load-failed')), findsNothing);
    expect(
      find.byKey(const Key('decision-principle-select-p-1')),
      findsOneWidget,
    );

    await _tapVisible(
      tester,
      find.byKey(const Key('decision-audit-start-button')),
    );
    expect(service.auditCalls, 1);
  });

  testWidgets('决策单：追问未回包时禁用重新审视，避免旧回包串台', (tester) async {
    _useTallSurface(tester);
    const dilemma = '手上的项目已经很满，但机会难得';
    final notes = [
      _note(id: 'p-1', content: '## 先验证再投入\n\n#原则/职业'),
      _note(id: 'p-2', content: '## 不透支注意力\n\n#原则/精力'),
    ];
    final snapshot = DecisionAuditService.buildContext(
      dilemma: dilemma,
      allNotes: notes,
    );
    const initialRaw = '【命中的生效原则】\n[P1] 先验证再投入：两周验证就是遵循。';
    final service = _GatedFollowUpService(
      onAudit: (_) => _result(
        rawText: initialRaw,
        snapshot: snapshot,
        matched: const ['p-1'],
      ),
    );
    final provider = _FakeAppProvider(
      config: AppConfig(
        aiEnabled: true,
        aiApiUrl: 'https://api.example.com/v1/chat/completions',
        aiApiKey: 'sk-test',
      ),
      snapshot: notes,
    );
    addTearDown(provider.dispose);

    await _openComposer(
      tester,
      provider,
      allNotes: notes,
      auditService: service,
      now: DateTime(2026, 1, 1, 9),
    );
    await _fillRequiredFields(tester);

    await _tapVisible(
      tester,
      find.byKey(const Key('decision-audit-start-button')),
    );
    await tester.enterText(
      find.byKey(const Key('decision-audit-follow-up-field')),
      '那 P1 的边界在哪里？',
    );
    // 追问进行中有常驻进度圈，不能 pumpAndSettle。
    await _tapVisibleWithoutSettle(
      tester,
      find.byKey(const Key('decision-audit-follow-up-send')),
    );
    await tester.pump();

    expect(
      find.byKey(const Key('decision-audit-follow-up-running')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextButton>(
            find.byKey(const Key('decision-audit-start-button')),
          )
          .onPressed,
      isNull,
    );
    // 追问历史里必须带着首轮审视回复。
    expect(service.followUpHistories.single.first.role, 'assistant');
    expect(service.followUpHistories.single.first.content, initialRaw);

    service.pendingFollowUp.complete(
      _result(
        rawText: '【盲区反问】两周验证的失败成本是多少？',
        snapshot: snapshot,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('decision-audit-round-0')), findsOneWidget);
    expect(service.auditCalls, 1);
    expect(
      tester
          .widget<TextButton>(
            find.byKey(const Key('decision-audit-start-button')),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('决策单：只在底部保留唯一保存按钮，空表单报错不落盘', (tester) async {
    _useTallSurface(tester);
    final notes = [_note(id: 'p-active', content: '## 长期主义\n\n#原则')];
    final provider = _FakeAppProvider(config: AppConfig(), snapshot: notes);
    addTearDown(provider.dispose);

    await _openComposer(tester, provider, allNotes: notes);

    expect(find.byKey(const Key('decision-save-appbar')), findsNothing);
    expect(find.byKey(const Key('decision-save-button')), findsOneWidget);

    await tester.tap(find.byKey(const Key('decision-save-button')));
    await tester.pumpAndSettle();

    expect(provider.createdContents, isEmpty);
    expect(find.text('请填写决策标题'), findsOneWidget);
    expect(find.text('请写下背景与困境'), findsOneWidget);
    expect(find.text('请写下最终选择'), findsOneWidget);

    // 补上标题后，对应错误提示随输入消失。
    await tester.enterText(
      find.byKey(const Key('decision-title-field')),
      '补上标题',
    );
    await tester.pumpAndSettle();
    expect(find.text('请填写决策标题'), findsNothing);
    expect(find.text('请写下背景与困境'), findsOneWidget);
  });

  testWidgets('审视面板：引用来源芯片可点击查看标题与分类', (tester) async {
    _useTallSurface(tester);
    final notes = [
      _note(id: 'p-1', content: '## 先验证再投入\n\n#原则/职业'),
    ];
    const dilemma = '手上的项目已经很满，但机会难得';
    final snapshot = DecisionAuditService.buildContext(
      dilemma: dilemma,
      allNotes: notes,
    );
    final service = _FakeDecisionAuditService(
      onAudit: (_) => _result(
        rawText: '【命中的生效原则】\n[P1] 先验证再投入：先验证再承诺。',
        snapshot: snapshot,
        matched: const ['p-1'],
      ),
    );
    final provider = _FakeAppProvider(config: _aiConfig(), snapshot: notes);
    addTearDown(provider.dispose);

    await _openComposer(
      tester,
      provider,
      allNotes: notes,
      auditService: service,
      now: DateTime(2026, 1, 1, 9),
    );
    await _fillRequiredFields(tester);
    await _tapVisible(
      tester,
      find.byKey(const Key('decision-audit-start-button')),
    );

    expect(find.text('引用来源'), findsOneWidget);
    final chip = find.byKey(const Key('decision-audit-source-P1'));
    expect(chip, findsOneWidget);
    expect(
      find.descendant(
        of: chip,
        matching: find.text('[P1] 先验证再投入'),
      ),
      findsOneWidget,
    );

    await _tapVisible(tester, chip);

    final dialog = find.byKey(const Key('decision-audit-source-detail'));
    expect(dialog, findsOneWidget);
    expect(
      find.descendant(
        of: dialog,
        matching: find.text('[P1] 先验证再投入'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.text('#原则/职业')),
      findsOneWidget,
    );

    await tester.tap(find.descendant(of: dialog, matching: find.text('关闭')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('decision-audit-source-detail')), findsNothing);
  });

  testWidgets('决策单：有未保存输入时返回要先确认放弃', (tester) async {
    _useTallSurface(tester);
    final notes = [_note(id: 'p-active', content: '## 长期主义\n\n#原则')];
    final provider = _FakeAppProvider(config: AppConfig(), snapshot: notes);
    addTearDown(provider.dispose);

    await _openComposer(tester, provider, allNotes: notes);
    await tester.enterText(
      find.byKey(const Key('decision-title-field')),
      '半截草稿',
    );
    await tester.pump();

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存内容？'), findsOneWidget);
    expect(find.byType(DecisionComposerScreen), findsOneWidget);

    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.byType(DecisionComposerScreen), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃离开'));
    await tester.pumpAndSettle();
    expect(find.byType(DecisionComposerScreen), findsNothing);
  });

  testWidgets('决策单：initialDraft 预填字段与审视摘要并保存', (tester) async {
    _useTallSurface(tester);
    final notes = [
      _note(id: 'p-1', content: '## 先验证再投入\n\n#原则/职业'),
    ];
    final provider = _FakeAppProvider(config: AppConfig(), snapshot: notes);
    addTearDown(provider.dispose);
    const draft = DecisionChatSummary(
      title: '接不接这个新项目',
      background: '手上的事已经很满，但机会难得。',
      options: '- 先做两周小规模验证\n- 直接接下来',
      choice: '先做两周小规模验证再决定',
      reasoning: '担心一次性投入太多精力。',
      expectation: '两周后能看清真实投入。',
      topic: '职业',
      decided: true,
    );

    await _openComposer(
      tester,
      provider,
      allNotes: notes,
      now: DateTime(2026, 1, 1, 9),
      initialDraft: draft,
    );

    expect(
      tester
          .widget<TextField>(find.byKey(const Key('decision-title-field')))
          .controller
          ?.text,
      '接不接这个新项目',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('decision-dilemma-field')))
          .controller
          ?.text,
      '手上的事已经很满，但机会难得。',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('decision-topic-field')))
          .controller
          ?.text,
      '职业',
    );
    expect(find.byKey(const Key('decision-audit-summary')), findsOneWidget);
    expect(
      find.textContaining('整理自本次对话的取舍理由', findRichText: true),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('decision-save-button')));
    await tester.pumpAndSettle();

    expect(provider.createdContents, hasLength(1));
    final markdown = provider.createdContents.single;
    expect(markdown, contains('## 接不接这个新项目'));
    expect(markdown, contains('### 背景与困境'));
    expect(markdown, contains('先做两周小规模验证再决定'));
    expect(markdown, contains('整理自本次对话的取舍理由'));
    expect(markdown, contains('#决策/职业'));
    expect(provider.reminders, hasLength(1));
    expect(
      provider.reminders.single.reminderTime,
      DateTime(2026, 1, 31, 9),
    );
  });
}
