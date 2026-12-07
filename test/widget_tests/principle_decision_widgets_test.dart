import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/principle_decision_models.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/note_reference.dart';
import 'package:inkpaper/utils/principle_decision_helper.dart';
import 'package:inkpaper/widgets/decision_review_sheet.dart';
import 'package:inkpaper/widgets/principle_decision_banners.dart';
import 'package:inkpaper/widgets/principle_editor_sheet.dart';
import 'package:provider/provider.dart';

Note _note({
  required String id,
  required String content,
  List<String> tags = const [],
  DateTime? updatedAt,
  DateTime? reminderTime,
}) {
  final date = updatedAt ?? DateTime(2026);
  return Note(
    id: id,
    content: content,
    tags: tags,
    createdAt: date,
    updatedAt: date,
    reminderTime: reminderTime,
  );
}

class _FakeAppProvider extends AppProvider {
  _FakeAppProvider({this.snapshot = const []});

  final List<Note> snapshot;
  final List<String> createdContents = [];
  final List<({String noteId, String content})> updates = [];
  final List<String> cancelledReminderIds = [];
  bool updateSucceeds = true;

  @override
  Future<List<Note>> loadAllNotesSnapshot() async => snapshot;

  @override
  Future<Note> createNote(
    String content, {
    DateTime? createdAt,
    DateTime? updatedAt,
  }) async {
    createdContents.add(content);
    final now = DateTime.now();
    return Note(
      id: 'created-${createdContents.length}',
      content: content.trimRight(),
      createdAt: createdAt ?? now,
      updatedAt: updatedAt ?? now,
    );
  }

  @override
  Future<bool> updateNote(Note note, String newContent) async {
    updates.add((noteId: note.id, content: newContent));
    return updateSucceeds;
  }

  @override
  Future<void> cancelNoteReminder(String noteId) async {
    cancelledReminderIds.add(noteId);
  }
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
  tester.view.physicalSize = const Size(1000, 2200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _openPrincipleEditor(
  WidgetTester tester,
  _FakeAppProvider provider, {
  List<NoteReference> evidenceRefs = const [],
}) async {
  await tester.pumpWidget(
    _app(
      provider,
      Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              key: const Key('open-principle-editor'),
              onPressed: () => PrincipleEditorSheet.show(
                context,
                initialEvidenceRefs: evidenceRefs,
              ),
              child: const Text('打开原则表单'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('open-principle-editor')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('原则表单：空标题拦截，分类/状态/证据写入标准 Markdown', (tester) async {
    _useTallSurface(tester);
    final provider = _FakeAppProvider(
      snapshot: [
        _note(id: 'existing-principle', content: '## 已有原则\n\n#原则/思维模型/决策'),
      ],
    );
    addTearDown(provider.dispose);

    const evidence = NoteReference('evidence-1', title: '证据笔记');
    await _openPrincipleEditor(
      tester,
      provider,
      evidenceRefs: const [evidence],
    );

    final saveButton = find.byKey(const Key('principle-save-button'));
    await tester.ensureVisible(saveButton);
    await tester.tap(saveButton);
    await tester.pumpAndSettle();

    expect(find.text('请填写原则标题'), findsOneWidget);
    expect(provider.createdContents, isEmpty);

    await tester.enterText(
      find.byKey(const Key('principle-title-field')),
      '先想清楚再承诺',
    );
    await tester.tap(find.text('思维模型/决策'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('principle-status-draft')));
    await tester.pump();

    await tester.ensureVisible(saveButton);
    await tester.tap(saveButton);
    await tester.pumpAndSettle();

    expect(provider.createdContents, hasLength(1));
    final markdown = provider.createdContents.single;
    expect(markdown, contains('## 先想清楚再承诺'));
    expect(markdown, contains('#原则/思维模型/决策'));
    expect(markdown, contains('#原则状态/草案'));
    expect(markdown, contains('[[${evidence.payload}]]'));
    expect(find.byType(PrincipleEditorSheet), findsNothing);
  });

  testWidgets('决策复盘：校验必填项，落盘后进入收尾动作', (tester) async {
    _useTallSurface(tester);
    final principle = _note(id: 'principle-1', content: '## 先想清楚再承诺\n\n#原则/职业');
    final decision = _note(
      id: 'decision-1',
      content: PrincipleDecisionHelper.buildDecisionMarkdown(
        title: '要不要换工作',
        dilemma: '现岗位成长空间有限',
        choice: '接受新 offer',
        principleLinks: const [
          PrincipleLinkItem(principleId: 'principle-1', title: '先想清楚再承诺'),
        ],
      ),
      reminderTime: DateTime(2026, 12, 20, 9),
    );
    final provider = _FakeAppProvider(snapshot: [decision, principle]);
    addTearDown(provider.dispose);

    final openedPrinciples = <String>[];
    Note? draftedFrom;
    await tester.pumpWidget(
      _app(
        provider,
        Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                key: const Key('open-decision-review'),
                onPressed: () => DecisionReviewSheet.show(
                  context,
                  decisionNote: decision,
                  allNotes: [decision, principle],
                  onOpenPrinciple: openedPrinciples.add,
                  onDraftNewPrinciple: (note) async {
                    draftedFrom = note;
                  },
                ),
                child: const Text('打开复盘表单'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open-decision-review')));
    await tester.pumpAndSettle();

    final submitButton = find.byKey(const Key('decision-submit-button'));
    await tester.ensureVisible(submitButton);
    await tester.tap(submitButton);
    await tester.pumpAndSettle();

    expect(find.text('请写下实际结果'), findsOneWidget);
    expect(find.text('请选择归因'), findsOneWidget);
    expect(provider.updates, isEmpty);

    await tester.enterText(
      find.byKey(const Key('decision-actual-outcome-field')),
      '拿到了 offer，团队与预期一致',
    );
    await tester.ensureVisible(submitButton);
    await tester.tap(submitButton);
    await tester.pumpAndSettle();
    expect(provider.updates, isEmpty);

    await tester.ensureVisible(
      find.byKey(const Key('decision-attribution-goodDecisionGoodOutcome')),
    );
    await tester.tap(
      find.byKey(const Key('decision-attribution-goodDecisionGoodOutcome')),
    );
    await tester.pump();

    await tester.ensureVisible(submitButton);
    await tester.tap(submitButton);
    await tester.pumpAndSettle();

    expect(provider.updates, hasLength(1));
    final updated = provider.updates.single;
    expect(updated.noteId, 'decision-1');
    expect(updated.content, contains('### 事后复盘'));
    expect(updated.content, contains('归因：好决策 × 好结果'));
    expect(updated.content, contains('实际结果：拿到了 offer，团队与预期一致'));
    expect(updated.content, contains('#决策状态/已复盘'));
    expect(provider.cancelledReminderIds, ['decision-1']);

    expect(find.text('接下来可以'), findsOneWidget);
    await tester.tap(find.text('修订相关原则'));
    await tester.pump();
    expect(openedPrinciples, ['principle-1']);

    await tester.tap(find.text('沉淀一条新原则'));
    await tester.pumpAndSettle();
    expect(draftedFrom?.id, 'decision-1');
  });

  testWidgets('原则横幅：状态切换、演进史与三组反向引用可点击且不穿透', (tester) async {
    _useTallSurface(tester);
    final principle = _note(
      id: 'principle-1',
      content: '## 先想清楚再承诺\n\n#原则/思维模型/决策',
    );
    final followed = _note(
      id: 'decision-followed',
      content: PrincipleDecisionHelper.buildDecisionMarkdown(
        title: '先做调研再承诺',
        dilemma: '时间紧',
        choice: '先调研',
        status: DecisionStatus.reviewed,
        principleLinks: const [
          PrincipleLinkItem(principleId: 'principle-1', title: '先想清楚再承诺'),
        ],
      ),
    );
    final violated = _note(
      id: 'decision-violated',
      content: PrincipleDecisionHelper.buildDecisionMarkdown(
        title: '临时答应上线',
        dilemma: '客户催得急',
        choice: '先上线再补方案',
        status: DecisionStatus.reviewed,
        principleLinks: const [
          PrincipleLinkItem(
            principleId: 'principle-1',
            title: '先想清楚再承诺',
            kind: PrincipleRelationKind.violated,
            exceptionReason: '临时救火',
          ),
        ],
      ),
    );
    final evidence = _note(id: 'evidence-1', content: '补充案例 [[principle-1]]');
    final allNotes = [principle, followed, violated, evidence];
    final provider = _FakeAppProvider();
    addTearDown(provider.dispose);

    var outerTaps = 0;
    var historyTaps = 0;
    final openedNotes = <String>[];
    String? updatedContent;

    await tester.pumpWidget(
      _app(
        provider,
        Scaffold(
          body: SingleChildScrollView(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => outerTaps++,
              child: PrincipleDetailBanner(
                note: principle,
                allNotes: allNotes,
                onStatusChanged: (content) => updatedContent = content,
                onOpenHistory: () => historyTaps++,
                onOpenNote: openedNotes.add,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('遵循 1 次'), findsOneWidget);
    expect(find.text('破例 1 次'), findsOneWidget);
    expect(find.text('1 条证据'), findsOneWidget);
    expect(find.textContaining('破例原因：临时救火'), findsOneWidget);

    await tester.tap(
      find.byKey(const Key('principle-followed-decision-followed')),
    );
    await tester.pump();
    expect(openedNotes, ['decision-followed']);

    await tester.tap(
      find.byKey(const Key('principle-violated-decision-violated')),
    );
    await tester.pump();
    expect(openedNotes, ['decision-followed', 'decision-violated']);

    await tester.tap(find.byKey(const Key('principle-evidence-evidence-1')));
    await tester.pump();
    expect(openedNotes, [
      'decision-followed',
      'decision-violated',
      'evidence-1',
    ]);

    await tester.tap(find.byKey(const Key('principle-history-button')));
    await tester.pump();
    expect(historyTaps, 1);

    await tester.tap(
      find.byKey(const Key('principle-banner-status-deprecated')),
    );
    await tester.pumpAndSettle();
    expect(provider.updates, hasLength(1));
    expect(provider.updates.single.content, contains('#原则状态/已废弃'));
    expect(provider.updates.single.content, contains('#原则/思维模型/决策'));
    expect(updatedContent, provider.updates.single.content);
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const Key('principle-banner-status-deprecated')),
          )
          .selected,
      isTrue,
    );

    final beforeBlankTap = outerTaps;
    await tester.tap(find.text('遵循 1 次'));
    await tester.pump();
    expect(outerTaps, beforeBlankTap);

    await tester.tap(find.text('已废弃'));
    await tester.pumpAndSettle();
    expect(outerTaps, beforeBlankTap);
    expect(provider.updates, hasLength(1));
  });

  testWidgets('决策横幅：逾期红标/提醒时间/四象限归因与点击隔离', (tester) async {
    _useTallSurface(tester);
    final pending = _note(
      id: 'decision-pending',
      content: PrincipleDecisionHelper.buildDecisionMarkdown(
        title: '要不要换工作',
        dilemma: '成长空间有限',
        choice: '接受新 offer',
      ),
      reminderTime: DateTime(2026, 12, 7, 9, 30),
    );
    final reviewed = _note(
      id: 'decision-reviewed',
      content: PrincipleDecisionHelper.appendDecisionReview(
        PrincipleDecisionHelper.buildDecisionMarkdown(
          title: '要不要换城市',
          dilemma: '生活成本高',
          choice: '搬去杭州',
        ),
        actualOutcome: '生活节奏更舒服',
        reflection: '下一次先看通勤',
        attribution: DecisionAttribution.goodDecisionGoodOutcome,
      ),
    );
    final provider = _FakeAppProvider();
    addTearDown(provider.dispose);

    var reviewTaps = 0;
    var outerTaps = 0;
    final now = DateTime(2026, 12, 10, 12);

    await tester.pumpWidget(
      _app(
        provider,
        Scaffold(
          body: SingleChildScrollView(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => outerTaps++,
              child: Column(
                children: [
                  DecisionDetailBanner(
                    note: pending,
                    now: now,
                    onStartReview: () => reviewTaps++,
                  ),
                  DecisionDetailBanner(note: reviewed, now: now),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('已逾期 3 天'), findsOneWidget);
    expect(find.textContaining('2026-12-07 09:30'), findsOneWidget);
    expect(find.text('立即复盘'), findsOneWidget);
    expect(find.text('好决策 × 好结果'), findsOneWidget);
    expect(find.text('已复盘'), findsOneWidget);

    final beforeReviewTap = outerTaps;
    await tester.tap(find.text('立即复盘'));
    await tester.pump();
    expect(reviewTaps, 1);
    expect(outerTaps, beforeReviewTap);

    await tester.tap(find.textContaining('2026-12-07 09:30'));
    await tester.pump();
    expect(outerTaps, beforeReviewTap);

    await tester.tap(find.text('好决策 × 好结果'));
    await tester.pump();
    expect(outerTaps, beforeReviewTap);
  });
}
