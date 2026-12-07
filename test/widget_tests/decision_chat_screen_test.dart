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
import 'package:inkpaper/widgets/decision_chat_screen.dart';
import 'package:inkpaper/widgets/decision_composer_screen.dart';
import 'package:provider/provider.dart';

Note _note({
  required String id,
  required String content,
  List<String> tags = const [],
  DateTime? updatedAt,
}) {
  final date = updatedAt ?? DateTime(2026);
  return Note(
    id: id,
    content: content,
    tags: tags,
    createdAt: date,
    updatedAt: date,
  );
}

AppConfig _aiConfig() => AppConfig(
      aiEnabled: true,
      aiApiUrl: 'https://api.deepseek.com',
      aiApiKey: 'sk-test',
    );

class _FakeAppProvider extends AppProvider {
  _FakeAppProvider({required this.config, this.snapshot = const []});

  final AppConfig config;
  final List<Note> snapshot;
  final List<String> createdContents = [];
  final List<({String noteId, DateTime reminderTime})> reminders = [];
  Completer<void>? createGate;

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
    await createGate?.future;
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

/// 讨论 / 整理服务的替身：按预设顺序回包，并记录收到的历史。
class _FakeChatService extends DecisionAuditService {
  _FakeChatService({
    this.discussReplies = const [],
    this.summaryResults = const [],
  });

  final List<DecisionChatReply> discussReplies;
  final List<DecisionSummaryResult> summaryResults;

  final List<List<DecisionAuditTurn>> discussHistories = [];
  final List<String> discussMessages = [];
  final List<List<DecisionAuditTurn>> summaryHistories = [];
  int discussCalls = 0;
  int summaryCalls = 0;

  @override
  Future<DecisionChatReply> discuss({
    required AppConfig config,
    required List<DecisionAuditTurn> history,
    required String message,
    void Function(String delta, {required bool reasoning})? onProgress,
  }) async {
    discussHistories.add(List<DecisionAuditTurn>.unmodifiable(history));
    discussMessages.add(message);
    onProgress?.call('先看看你在权衡什么。', reasoning: true);
    final index = discussCalls++;
    if (discussReplies.isEmpty) {
      return const DecisionChatReply(content: '你更担心错过机会，还是更担心精力不够？');
    }
    return discussReplies[index.clamp(0, discussReplies.length - 1)];
  }

  @override
  Future<DecisionSummaryResult> summarizeDecision({
    required AppConfig config,
    required List<DecisionAuditTurn> history,
    void Function(String delta, {required bool reasoning})? onProgress,
  }) async {
    summaryHistories.add(List<DecisionAuditTurn>.unmodifiable(history));
    final index = summaryCalls++;
    if (summaryResults.isEmpty) {
      return const DecisionSummaryResult.error('没有配置整理结果');
    }
    return summaryResults[index.clamp(0, summaryResults.length - 1)];
  }
}

DecisionChatSummary _summary({bool decided = true}) => DecisionChatSummary(
      title: '接不接这个新项目',
      background: '手上的事已经很满，但机会难得，担心错过窗口期。',
      options: '- 先做两周小规模验证\n- 直接接下来\n- 这次先拒绝',
      choice: decided ? '先做两周小规模验证再决定' : '',
      reasoning: '担心一次性投入太多精力，验证成本更低。',
      expectation: '两周后能看清真实投入与产出。',
      topic: '职业',
      decided: decided,
    );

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
  tester.view.physicalSize = const Size(1000, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// 打开对话页，并把页面最终的返回值写进 [captured]。
Future<void> _pumpChat(
  WidgetTester tester,
  _FakeAppProvider provider,
  _FakeChatService service, {
  List<Note>? allNotes,
  DateTime? now,
  void Function(Note? note)? captured,
  bool useComposerPush = false,
}) async {
  await tester.pumpWidget(
    _app(
      provider,
      Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              key: const Key('open-decision-chat'),
              onPressed: () async {
                final note = useComposerPush
                    ? await DecisionComposerScreen.push(
                        context,
                        allNotes: allNotes,
                        auditService: service,
                      )
                    : await DecisionChatScreen.push(
                        context,
                        auditService: service,
                        nowProvider: now == null ? null : () => now,
                        openManualForm: (formContext) =>
                            Navigator.of(formContext).push<Note>(
                          MaterialPageRoute<Note>(
                            builder: (_) => DecisionComposerScreen(
                              allNotes: allNotes,
                              auditService: service,
                              nowProvider: now == null ? null : () => now,
                            ),
                          ),
                        ),
                        openDraftInForm: (formContext, draft) =>
                            Navigator.of(formContext).push<Note>(
                          MaterialPageRoute<Note>(
                            builder: (_) => DecisionComposerScreen(
                              allNotes: allNotes,
                              auditService: service,
                              nowProvider: now == null ? null : () => now,
                              initialDraft: draft,
                            ),
                          ),
                        ),
                      );
                captured?.call(note);
              },
              child: const Text('打开决策对话'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('open-decision-chat')));
  await tester.pumpAndSettle();
}

Future<void> _send(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const Key('decision-chat-input')), text);
  await tester.pump();
  await tester.tap(find.byKey(const Key('decision-chat-send')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('入口：从决策工作台进入的是对话，先聊一轮才能整理', (tester) async {
    _useTallSurface(tester);
    final provider = _FakeAppProvider(config: _aiConfig());
    final service = _FakeChatService();
    addTearDown(provider.dispose);

    await _pumpChat(tester, provider, service, useComposerPush: true);

    // 顶栏标题、开场提问、单输入框 + 发送键。
    expect(find.text('决策对话'), findsOneWidget);
    expect(find.byKey(const Key('decision-chat-intro')), findsOneWidget);
    expect(find.byKey(const Key('decision-chat-input')), findsOneWidget);
    expect(find.byKey(const Key('decision-chat-send')), findsOneWidget);
    // 旧表单不再是首屏。
    expect(find.byKey(const Key('decision-title-field')), findsNothing);

    // 还没完成一轮时「整理为决策」不可点。
    final summarize = tester.widget<TextButton>(
      find.byKey(const Key('decision-chat-summarize')),
    );
    expect(summarize.onPressed, isNull);

    await _send(tester, '在纠结要不要接一个更大的项目');
    expect(find.text('在纠结要不要接一个更大的项目'), findsOneWidget);
    expect(service.discussMessages, ['在纠结要不要接一个更大的项目']);
    expect(service.discussHistories.single, isEmpty);
    expect(
      tester
          .widget<TextButton>(find.byKey(const Key('decision-chat-summarize')))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('多轮对话：每次只带用户自己说过的历史', (tester) async {
    _useTallSurface(tester);
    final provider = _FakeAppProvider(config: _aiConfig());
    final service = _FakeChatService(
      discussReplies: const [
        DecisionChatReply(content: '机会和精力，你更怕哪一头被透支？'),
        DecisionChatReply(content: '那先做个两周的小验证，成本最低。'),
      ],
    );
    addTearDown(provider.dispose);

    await _pumpChat(tester, provider, service);

    await _send(tester, '有个新项目找上门，接不接');
    await _send(tester, '主要担心精力不够');

    expect(service.discussMessages, ['有个新项目找上门，接不接', '主要担心精力不够']);
    // 第二轮带上了完整的第一轮，且没有任何笔记内容混进来。
    final second = service.discussHistories.last;
    expect(second, hasLength(2));
    expect(second.first.role, 'user');
    expect(second.first.content, '有个新项目找上门，接不接');
    expect(second.last.role, 'assistant');
    expect(second.last.content, contains('更怕哪一头'));

    expect(
      find.textContaining('那先做个两周的小验证，成本最低。', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('发送失败：保留内容并可重试，成功后历史只记一次', (tester) async {
    _useTallSurface(tester);
    final provider = _FakeAppProvider(config: _aiConfig());
    final service = _FakeChatService(
      discussReplies: const [
        DecisionChatReply.error('网络不通，请重试'),
        DecisionChatReply(content: '那我们把选项拆开看看。'),
      ],
    );
    addTearDown(provider.dispose);

    await _pumpChat(tester, provider, service);

    await _send(tester, '要不要换城市');
    // 失败：内容还在，错误可见且可重试。
    expect(find.text('要不要换城市'), findsOneWidget);
    expect(find.text('网络不通，请重试'), findsOneWidget);
    expect(
      find.byKey(const Key('decision-chat-message-error-0')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('decision-chat-retry-0')));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('那我们把选项拆开看看。', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('decision-chat-message-error-0')),
      findsNothing,
    );
    expect(service.discussMessages, ['要不要换城市', '要不要换城市']);
    // 重试基于同一份历史（失败那轮没有写进历史）。
    expect(service.discussHistories, [isEmpty, isEmpty]);

    // 发送一条后进入第二轮，历史里只有成功的那一轮。
    await _send(tester, '主要纠结通勤');
    expect(service.discussHistories.last, hasLength(2));
    expect(service.discussHistories.last.first.content, '要不要换城市');
  });

  testWidgets('整理为决策：未确认不落盘，确认后保存并带默认 30 天提醒', (tester) async {
    _useTallSurface(tester);
    final now = DateTime(2026, 1, 1, 9);
    final provider = _FakeAppProvider(config: _aiConfig());
    final service = _FakeChatService(
      summaryResults: [DecisionSummaryResult(summary: _summary())],
    );
    addTearDown(provider.dispose);
    Note? captured;

    await _pumpChat(
      tester,
      provider,
      service,
      now: now,
      captured: (note) => captured = note,
    );
    await _send(tester, '有个新项目找上门，接不接');
    await tester.tap(find.byKey(const Key('decision-chat-summarize')));
    await tester.pumpAndSettle();

    // 预览出现，但一条都还没写库。
    expect(find.byKey(const Key('decision-preview-sheet')), findsOneWidget);
    expect(provider.createdContents, isEmpty);
    expect(provider.reminders, isEmpty);
    expect(
      service.summaryHistories.single.map((turn) => turn.role),
      ['user', 'assistant'],
    );
    expect(
      find.text('先做两周小规模验证再决定'),
      findsOneWidget,
    );
    // 默认 30 天提醒在确认处明确展示。
    expect(
      find.textContaining('2026-01-31 09:00'),
      findsOneWidget,
    );
    expect(find.textContaining('30 天后提醒我复盘'), findsOneWidget);

    // 返回讨论：不落盘，历史仍在。
    await tester.tap(find.byKey(const Key('decision-preview-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('decision-preview-sheet')), findsNothing);
    expect(provider.createdContents, isEmpty);
    expect(find.text('有个新项目找上门，接不接'), findsOneWidget);

    // 再整理一次并确认保存。
    await tester.tap(find.byKey(const Key('decision-chat-summarize')));
    await tester.pumpAndSettle();
    final createGate = Completer<void>();
    provider.createGate = createGate;
    await tester.tap(find.byKey(const Key('decision-preview-save')));
    await tester.pump();
    await Navigator.of(
      tester.element(find.byKey(const Key('decision-preview-sheet'))),
    ).maybePop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('decision-preview-sheet')), findsOneWidget);
    expect(provider.createdContents, hasLength(1));
    createGate.complete();
    await tester.pumpAndSettle();

    expect(provider.createdContents, hasLength(1));
    final content = provider.createdContents.single;
    expect(content, contains('## 接不接这个新项目'));
    expect(content, contains('### 背景与困境'));
    expect(content, contains('先做两周小规模验证再决定'));
    expect(content, contains('### 备选方案'));
    expect(content, contains('取舍理由'));
    expect(content, contains('#决策/职业'));
    expect(content, contains('#决策状态/待复盘'));
    expect(provider.reminders.single.reminderTime, DateTime(2026, 1, 31, 9));

    // 保存后回到工作台，结果交给外层刷新。
    expect(find.byKey(const Key('decision-preview-sheet')), findsNothing);
    expect(find.byType(DecisionChatScreen), findsNothing);
    expect(captured?.id, 'created-1');
  });

  testWidgets('未决：不生成预览，提示继续交流且不落盘', (tester) async {
    _useTallSurface(tester);
    final provider = _FakeAppProvider(config: _aiConfig());
    final service = _FakeChatService(
      summaryResults: [
        DecisionSummaryResult.undecided(_summary(decided: false)),
      ],
    );
    addTearDown(provider.dispose);

    await _pumpChat(tester, provider, service);
    await _send(tester, '还没想好要不要接');
    await tester.tap(find.byKey(const Key('decision-chat-summarize')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('decision-preview-sheet')), findsNothing);
    expect(find.byKey(const Key('decision-chat-undecided')), findsOneWidget);
    expect(provider.createdContents, isEmpty);

    // 提示可关掉，对话继续。
    await tester.tap(find.byKey(const Key('decision-chat-dismiss-notice')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('decision-chat-undecided')), findsNothing);
    expect(find.text('还没想好要不要接'), findsOneWidget);
  });

  testWidgets('整理失败：局部报错可重试，失败不丢讨论内容', (tester) async {
    _useTallSurface(tester);
    final provider = _FakeAppProvider(config: _aiConfig());
    final service = _FakeChatService(
      summaryResults: [
        const DecisionSummaryResult.error('AI 返回的整理结果读不出来，请重试'),
        DecisionSummaryResult(summary: _summary()),
      ],
    );
    addTearDown(provider.dispose);

    await _pumpChat(tester, provider, service);
    await _send(tester, '要不要接下这个新项目');
    await tester.tap(find.byKey(const Key('decision-chat-summarize')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('decision-preview-sheet')), findsNothing);
    expect(
      find.byKey(const Key('decision-chat-summarize-error')),
      findsOneWidget,
    );
    expect(provider.createdContents, isEmpty);

    await tester.tap(find.byKey(const Key('decision-chat-summarize-retry')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('decision-preview-sheet')), findsOneWidget);
    expect(service.summaryCalls, 2);
    expect(service.summaryHistories.last, hasLength(2));
  });

  testWidgets('未配置 AI：手动记录仍可离线保存并回传外层', (tester) async {
    _useTallSurface(tester);
    final now = DateTime(2026, 2, 1, 10);
    final notes = [
      _note(id: 'p-1', content: '## 先算最坏结果\n\n#原则/风险'),
    ];
    final provider = _FakeAppProvider(config: AppConfig(), snapshot: notes);
    final service = _FakeChatService();
    addTearDown(provider.dispose);
    Note? captured;

    await _pumpChat(
      tester,
      provider,
      service,
      allNotes: notes,
      now: now,
      captured: (note) => captured = note,
    );

    // 明确的未配置提示 + 现有 AI 设置入口。
    expect(
      find.byKey(const Key('decision-chat-not-configured')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('decision-chat-open-ai-settings')),
      findsOneWidget,
    );
    // 手动记录是次级入口，但一直都在。
    await tester.tap(find.byKey(const Key('decision-chat-manual-entry')));
    await tester.pumpAndSettle();
    expect(find.byType(DecisionComposerScreen), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('decision-title-field')),
      '离线记一笔',
    );
    await tester.enterText(
      find.byKey(const Key('decision-dilemma-field')),
      'AI 没配置，先把纠结记下来',
    );
    await tester.enterText(
      find.byKey(const Key('decision-choice-field')),
      '先按原计划推进两周',
    );
    final saveButton = find.byKey(const Key('decision-save-button'));
    await tester.ensureVisible(saveButton);
    await tester.pumpAndSettle();
    await tester.tap(saveButton);
    await tester.pumpAndSettle();

    expect(find.byType(DecisionComposerScreen), findsNothing);
    expect(find.byType(DecisionChatScreen), findsNothing);
    expect(provider.createdContents.single, contains('## 离线记一笔'));
    expect(provider.createdContents.single, contains('#决策'));
    expect(provider.reminders.single.reminderTime, DateTime(2026, 3, 3, 10));
    expect(captured?.id, 'created-1');
    // 全程没有碰 AI。
    expect(service.discussCalls, 0);
    expect(service.summaryCalls, 0);
  });

  testWidgets('入口：未配置 AI 时直接进入手动决策单，不经过对话页', (tester) async {
    _useTallSurface(tester);
    final provider = _FakeAppProvider(config: AppConfig());
    final service = _FakeChatService();
    addTearDown(provider.dispose);

    await tester.pumpWidget(
      _app(
        provider,
        Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                key: const Key('open-offline-decision'),
                onPressed: () async {
                  await DecisionComposerScreen.push(
                    context,
                    auditService: service,
                  );
                },
                child: const Text('打开决策'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open-offline-decision')));
    await tester.pumpAndSettle();

    // 离线优先：没有 AI 就别拿一个发不出消息的对话框挡路。
    expect(find.byType(DecisionComposerScreen), findsOneWidget);
    expect(find.byType(DecisionChatScreen), findsNothing);
    expect(find.byKey(const Key('decision-save-button')), findsOneWidget);
    expect(service.discussCalls, 0);
  });

  testWidgets('预览：勾选关联原则后写进决策笔记', (tester) async {
    _useTallSurface(tester);
    final notes = [
      _note(id: 'p-1', content: '## 先验证再投入\n\n#原则/职业'),
    ];
    final provider = _FakeAppProvider(config: _aiConfig(), snapshot: notes);
    final service = _FakeChatService(
      summaryResults: [DecisionSummaryResult(summary: _summary())],
    );
    addTearDown(provider.dispose);

    await _pumpChat(tester, provider, service, allNotes: notes);
    await _send(tester, '有个新项目找上门，接不接');
    await tester.tap(find.byKey(const Key('decision-chat-summarize')));
    await tester.pumpAndSettle();

    final chip = find.byKey(const Key('decision-preview-principle-p-1'));
    expect(chip, findsOneWidget);
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('decision-preview-save')));
    await tester.pumpAndSettle();

    expect(provider.createdContents, hasLength(1));
    final payload = const NoteReference('p-1', title: '先验证再投入').payload;
    expect(provider.createdContents.single, contains('### 关联原则'));
    expect(provider.createdContents.single, contains('- 遵循：[[$payload]]'));
  });

  testWidgets('预览：在决策单中微调会预填草稿并在保存后回传', (tester) async {
    _useTallSurface(tester);
    final notes = [
      _note(id: 'p-1', content: '## 先验证再投入\n\n#原则/职业'),
    ];
    final provider = _FakeAppProvider(config: _aiConfig(), snapshot: notes);
    final service = _FakeChatService(
      summaryResults: [DecisionSummaryResult(summary: _summary())],
    );
    addTearDown(provider.dispose);
    Note? captured;

    await _pumpChat(
      tester,
      provider,
      service,
      allNotes: notes,
      now: DateTime(2026, 1, 1, 9),
      captured: (note) => captured = note,
    );
    await _send(tester, '有个新项目找上门，接不接');
    await tester.tap(find.byKey(const Key('decision-chat-summarize')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('decision-preview-edit')));
    await tester.pumpAndSettle();

    expect(find.byType(DecisionComposerScreen), findsOneWidget);
    // 草稿已经预填，不需要重敲一遍。
    final titleField = tester.widget<TextField>(
      find.byKey(const Key('decision-title-field')),
    );
    expect(titleField.controller?.text, '接不接这个新项目');
    final dilemmaField = tester.widget<TextField>(
      find.byKey(const Key('decision-dilemma-field')),
    );
    expect(dilemmaField.controller?.text, contains('机会难得'));

    final saveButton = find.byKey(const Key('decision-save-button'));
    await tester.ensureVisible(saveButton);
    await tester.pumpAndSettle();
    await tester.tap(saveButton);
    await tester.pumpAndSettle();

    expect(provider.createdContents, hasLength(1));
    expect(provider.createdContents.single, contains('## 接不接这个新项目'));
    expect(provider.createdContents.single, contains('整理自本次对话的取舍理由'));
    expect(find.byType(DecisionComposerScreen), findsNothing);
    expect(find.byType(DecisionChatScreen), findsNothing);
    expect(captured?.id, 'created-1');
  });

  testWidgets('预览：关闭提醒时提示未排提醒且不调用 setNoteReminder', (tester) async {
    _useTallSurface(tester);
    final provider = _FakeAppProvider(config: _aiConfig());
    final service = _FakeChatService(
      summaryResults: [DecisionSummaryResult(summary: _summary())],
    );
    addTearDown(provider.dispose);

    await _pumpChat(
      tester,
      provider,
      service,
      now: DateTime(2026, 1, 1, 9),
    );
    await _send(tester, '有个新项目找上门，接不接');
    await tester.tap(find.byKey(const Key('decision-chat-summarize')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('decision-preview-reminder')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('decision-preview-save')));
    await tester.pumpAndSettle();

    expect(provider.createdContents, hasLength(1));
    expect(provider.reminders, isEmpty);
    final l10n = AppLocalizationsSimple(const Locale('zh', 'CN'));
    expect(find.text(l10n.decisionCreatedNoReminder), findsOneWidget);
  });

  testWidgets('离开保护：有未发送草稿时返回要先确认放弃', (tester) async {
    _useTallSurface(tester);
    final provider = _FakeAppProvider(config: _aiConfig());
    final service = _FakeChatService();
    addTearDown(provider.dispose);

    await _pumpChat(tester, provider, service);
    await tester.enterText(
      find.byKey(const Key('decision-chat-input')),
      '还没发出去的纠结',
    );
    await tester.pump();

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(find.text('放弃未保存内容？'), findsOneWidget);
    expect(find.byType(DecisionChatScreen), findsOneWidget);

    // 继续编辑：留在页面且草稿还在。
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.byType(DecisionChatScreen), findsOneWidget);
    expect(find.text('还没发出去的纠结'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃离开'));
    await tester.pumpAndSettle();
    expect(find.byType(DecisionChatScreen), findsNothing);
  });

  testWidgets('整理为决策：0 轮时点击给出先聊一轮的提示', (tester) async {
    _useTallSurface(tester);
    final provider = _FakeAppProvider(config: _aiConfig());
    final service = _FakeChatService();
    addTearDown(provider.dispose);

    await _pumpChat(tester, provider, service);

    // 按钮本身是禁用的，点击落在包裹它的手势层上。
    await tester.tap(
      find.byKey(const Key('decision-chat-summarize')),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();

    expect(find.text('先聊一轮，再整理为决策'), findsOneWidget);
    expect(service.summaryCalls, 0);
    expect(find.byKey(const Key('decision-preview-sheet')), findsNothing);
  });

  testWidgets('未配置 AI：输入框与发送键禁用，手动记录仍可点', (tester) async {
    _useTallSurface(tester);
    final provider = _FakeAppProvider(config: AppConfig());
    final service = _FakeChatService();
    addTearDown(provider.dispose);

    await _pumpChat(tester, provider, service);

    expect(
      find.byKey(const Key('decision-chat-not-configured')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('decision-chat-input')))
          .enabled,
      isFalse,
    );
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('decision-chat-send')))
          .onPressed,
      isNull,
    );
    // 唯一能走通的离线入口必须有足够大的点击区域。
    final manual = find.byKey(const Key('decision-chat-manual-entry'));
    expect(tester.getSize(manual).height, greaterThanOrEqualTo(48));
    expect(tester.widget<ButtonStyleButton>(manual).onPressed, isNotNull);
  });
}
