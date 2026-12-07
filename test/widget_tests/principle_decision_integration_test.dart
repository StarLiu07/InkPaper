import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/note_detail_screen.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/note_reference.dart';
import 'package:inkpaper/utils/principle_decision_helper.dart';
import 'package:inkpaper/widgets/decision_review_sheet.dart';
import 'package:inkpaper/widgets/note_editor.dart';
import 'package:inkpaper/widgets/note_preview_text.dart';
import 'package:inkpaper/widgets/principle_decision_banners.dart';
import 'package:inkpaper/widgets/principle_editor_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

/// 详情页横幅 + 笔记菜单「提炼为原则」的端到端集成。
///
/// 锁的是几件容易重新踩回去的事：
/// - 横幅里的状态切换 / 反向引用 / 立即复盘不能穿透成「进入编辑态」；
/// - 正文（以及正文下方的空白）单击仍要进编辑；
/// - 普通笔记不挂横幅，也不为横幅白跑一次全库查询；
/// - 菜单里的「提炼为原则」只在非原则笔记上出现，且自动预挂来源证据。
Note _note({
  required String id,
  required String content,
  List<String> tags = const [],
  DateTime? reminderTime,
}) {
  final date = DateTime(2026);
  return Note(
    id: id,
    content: content,
    tags: tags,
    createdAt: date,
    updatedAt: date,
    reminderTime: reminderTime,
  );
}

/// 只读内存副本的数据库替身：真正被点开的那条笔记由 `getNoteById` 命中，
/// 引用标题查询走 [getNotesByIds]，其余方法一律不碰真实平台通道。
class _IntegrationDatabase implements DatabaseService {
  _IntegrationDatabase(this._provider);

  final _IntegrationAppProvider _provider;

  @override
  Future<Note?> getNoteById(String id) async => _provider.getNoteById(id);

  @override
  Future<List<Note>> getNotesByIds(
    Iterable<String> ids, {
    DatabaseExecutor? executor,
  }) async =>
      [
        for (final id in ids)
          if (_provider.getNoteById(id) case final note?) note,
      ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _IntegrationAppProvider extends AppProvider {
  _IntegrationAppProvider(Iterable<Note> notes)
      : _notes = {for (final note in notes) note.id: note};

  final Map<String, Note> _notes;
  final List<String> createdContents = <String>[];
  final List<({String noteId, String content})> updates =
      <({String noteId, String content})>[];
  final List<String> cancelledReminderIds = <String>[];

  /// 全库快照被请求的次数：普通笔记不该为横幅跑这条查询。
  int snapshotLoads = 0;

  late final DatabaseService _database = _IntegrationDatabase(this);

  @override
  DatabaseService get databaseService => _database;

  @override
  Note? getNoteById(String noteId) => _notes[noteId];

  @override
  Future<List<Note>> loadAllNotesSnapshot() async {
    snapshotLoads++;
    return _notes.values.toList(growable: false);
  }

  @override
  Future<Note> createNote(
    String content, {
    DateTime? createdAt,
    DateTime? updatedAt,
  }) async {
    createdContents.add(content);
    final now = DateTime(2026, 12, 7, 12);
    final note = Note(
      id: 'created-${createdContents.length}',
      content: content.trimRight(),
      tags: Note.extractTagsFromContent(content),
      createdAt: createdAt ?? now,
      updatedAt: updatedAt ?? now,
    );
    _notes[note.id] = note;
    return note;
  }

  @override
  Future<bool> updateNote(Note note, String newContent) async {
    updates.add((noteId: note.id, content: newContent));
    _notes[note.id] = note.copyWith(
      content: newContent,
      tags: Note.extractTagsFromContent(newContent),
      updatedAt: DateTime(2026, 12, 7, 13),
    );
    return true;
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

/// 点正文第一行：刻意避开正文里的标签片段（标签自带跳转手势）。
Future<void> _tapBodyText(WidgetTester tester) async {
  final body = tester.getRect(find.byType(NotePreviewText));
  await tester.tapAt(Offset(body.left + 6, body.top + 6));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('原则笔记详情：挂载横幅、横幅交互不串台、正文仍可进编辑', (tester) async {
    _useTallSurface(tester);
    final principle = _note(
      id: 'principle-1',
      content: '## 先想清楚再承诺\n\n#原则/投资',
    );
    final evidence = _note(
      id: 'evidence-1',
      content: '上次投资的复盘 [[principle-1]]',
    );
    final provider = _IntegrationAppProvider([principle, evidence]);
    addTearDown(provider.dispose);

    await tester.pumpWidget(
      _app(provider, NoteDetailScreen(noteId: principle.id)),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PrincipleDetailBanner), findsOneWidget);
    expect(find.byType(DecisionDetailBanner), findsNothing);
    // 反向引用计数来自全库快照（分页切片里没有这条证据）
    expect(provider.snapshotLoads, greaterThan(0));
    expect(find.text('1 条证据'), findsOneWidget);
    expect(find.text('未分类'), findsNothing);

    // 点横幅空白处：不打开编辑器
    await tester.tap(find.text('1 条证据'));
    await tester.pumpAndSettle();
    expect(find.byType(NoteEditor), findsNothing);

    // 点状态切换芯片：落库且保留 #原则/投资，同样不打开编辑器
    await tester.tap(
      find.byKey(const Key('principle-banner-status-deprecated')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NoteEditor), findsNothing);
    expect(provider.updates, hasLength(1));
    final updated = provider.updates.single;
    expect(updated.noteId, 'principle-1');
    expect(updated.content, contains('#原则/投资'));
    expect(updated.content, contains('#原则状态/已废弃'));

    // 点正文：正常进编辑态
    await _tapBodyText(tester);
    expect(find.byType(NoteEditor), findsOneWidget);
  });

  testWidgets('决策笔记详情：挂载复盘横幅，立即复盘弹出复盘表单且不误开编辑器', (tester) async {
    _useTallSurface(tester);
    final decision = _note(
      id: 'decision-1',
      content: PrincipleDecisionHelper.buildDecisionMarkdown(
        title: '要不要换工作',
        dilemma: '现岗位成长空间有限',
        choice: '接受新 offer',
      ),
      reminderTime: DateTime(2026, 12, 20, 9),
    );
    final provider = _IntegrationAppProvider([decision]);
    addTearDown(provider.dispose);

    await tester.pumpWidget(
      _app(provider, NoteDetailScreen(noteId: decision.id)),
    );
    await tester.pumpAndSettle();

    expect(find.byType(DecisionDetailBanner), findsOneWidget);
    expect(find.byType(PrincipleDetailBanner), findsNothing);
    expect(find.text('立即复盘'), findsOneWidget);

    await tester.tap(find.text('立即复盘'));
    await tester.pumpAndSettle();

    expect(find.byType(DecisionReviewSheet), findsOneWidget);
    expect(find.byType(NoteEditor), findsNothing);
    expect(provider.updates, isEmpty);

    // 关掉复盘表单：横幅仍在，仍然没有进过编辑器
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.byType(DecisionReviewSheet), findsNothing);
    expect(find.byType(DecisionDetailBanner), findsOneWidget);
    expect(find.byType(NoteEditor), findsNothing);
  });

  testWidgets('普通笔记详情：不挂任何横幅，也不查全库快照', (tester) async {
    _useTallSurface(tester);
    final plain = _note(id: 'plain-1', content: '今天把接口层的坑记下来。');
    final provider = _IntegrationAppProvider([plain]);
    addTearDown(provider.dispose);

    await tester.pumpWidget(
      _app(provider, NoteDetailScreen(noteId: plain.id)),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PrincipleDetailBanner), findsNothing);
    expect(find.byType(DecisionDetailBanner), findsNothing);
    expect(provider.snapshotLoads, 0);

    // 零回归：正文单击照旧进编辑态
    await _tapBodyText(tester);
    expect(find.byType(NoteEditor), findsOneWidget);
  });

  testWidgets('普通笔记菜单：提炼为原则预挂来源证据，提交后生成 #原则 正文', (tester) async {
    _useTallSurface(tester);
    final source = _note(id: 'source-1', content: '开会时总想先答应下来。');
    final provider = _IntegrationAppProvider([source]);
    addTearDown(provider.dispose);

    await tester.pumpWidget(
      _app(provider, NoteDetailScreen(noteId: source.id)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    expect(find.text('从笔记提炼原则'), findsOneWidget);

    await tester.tap(find.text('从笔记提炼原则'));
    await tester.pumpAndSettle();

    expect(find.byType(PrincipleEditorSheet), findsOneWidget);
    expect(find.byType(NoteEditor), findsNothing);
    // 来源证据已预挂，芯片显示原笔记标题。
    // 弹层盖在详情页上方，底层正文里也有同一条标题，所以必须限定在弹层内查找。
    expect(
      find.descendant(
        of: find.byType(PrincipleEditorSheet),
        matching: find.text('开会时总想先答应下来。'),
      ),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const Key('principle-title-field')),
      '先想清楚再承诺',
    );
    final saveButton = find.byKey(const Key('principle-save-button'));
    await tester.ensureVisible(saveButton);
    await tester.tap(saveButton);
    await tester.pumpAndSettle();

    expect(provider.createdContents, hasLength(1));
    final markdown = provider.createdContents.single;
    final payload = NoteReference(
      source.id,
      title: '开会时总想先答应下来。',
    ).payload;
    expect(markdown, contains('## 先想清楚再承诺'));
    expect(markdown, contains('### 来源证据'));
    expect(markdown, contains('[[$payload]]'));
    expect(markdown, contains('[[source-1?text='));
    expect(markdown, contains('#原则'));
    expect(find.byType(PrincipleEditorSheet), findsNothing);
  });

  testWidgets('原则笔记菜单：不显示「提炼为原则」', (tester) async {
    _useTallSurface(tester);
    final principle = _note(
      id: 'principle-1',
      content: '## 先想清楚再承诺\n\n#原则/投资',
    );
    final provider = _IntegrationAppProvider([principle]);
    addTearDown(provider.dispose);

    await tester.pumpWidget(
      _app(provider, NoteDetailScreen(noteId: principle.id)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();

    expect(find.text('引用详情'), findsOneWidget);
    expect(find.text('从笔记提炼原则'), findsNothing);
  });

  testWidgets('决策复盘提交后用蒙层关闭，详情页横幅自动刷成已复盘', (tester) async {
    _useTallSurface(tester);
    final decision = _note(
      id: 'decision-review-flow',
      content: PrincipleDecisionHelper.buildDecisionMarkdown(
        title: '要不要换工作',
        dilemma: '现岗位成长空间有限',
        choice: '接受新 offer',
        expectation: '三个月内独立带项目',
      ),
      reminderTime: DateTime(2026, 12, 20, 9),
    );
    final provider = _IntegrationAppProvider([decision]);
    addTearDown(provider.dispose);

    await tester.pumpWidget(
      _app(provider, NoteDetailScreen(noteId: decision.id)),
    );
    await tester.pumpAndSettle();

    expect(find.text('立即复盘'), findsOneWidget);
    expect(find.text('已复盘'), findsNothing);

    await tester.tap(find.text('立即复盘'));
    await tester.pumpAndSettle();
    expect(find.byType(DecisionReviewSheet), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('decision-actual-outcome-field')),
      '拿到了 offer，团队与预期一致',
    );
    await tester.pump();
    final attribution = find.byKey(
      const Key('decision-attribution-badDecisionBadOutcome'),
    );
    await tester.ensureVisible(attribution);
    await tester.pumpAndSettle();
    await tester.tap(attribution);
    await tester.pump();
    final submit = find.byKey(const Key('decision-submit-button'));
    await tester.ensureVisible(submit);
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();

    expect(provider.updates, hasLength(1));
    expect(provider.cancelledReminderIds, ['decision-review-flow']);
    expect(find.text('接下来可以'), findsOneWidget);

    // 不点「完成」，直接点蒙层：旧实现 pop 出 null，详情页不会刷新。
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();

    expect(find.byType(DecisionReviewSheet), findsNothing);
    expect(find.byType(DecisionDetailBanner), findsOneWidget);
    expect(find.text('已复盘'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(DecisionDetailBanner),
        matching: find.textContaining('坏决策 × 坏结果'),
      ),
      findsOneWidget,
    );
    expect(find.text('立即复盘'), findsNothing);
    expect(find.byType(NoteEditor), findsNothing);
  });
}
