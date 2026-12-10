import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/app_config_model.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/principle_decision_models.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/principles_decisions_screen.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/principle_decision_helper.dart';
import 'package:inkpaper/widgets/decision_review_sheet.dart';
import 'package:inkpaper/widgets/principle_editor_sheet.dart';
import 'package:provider/provider.dart';

Note _note({
  required String id,
  required String content,
  List<String> tags = const [],
  DateTime? updatedAt,
  DateTime? reminderTime,
  bool isPinned = false,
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
    reminderTime: reminderTime,
    isPinned: isPinned,
    deletedAt: deletedAt,
    rowStatus: rowStatus,
  );
}

/// 工作台替身：`notes` 故意抛错且返回空列表，只有全库快照里才有数据。
///
/// 只要工作台碰一下首页分页切片，这里就会立刻报错 —— 比“断言列表内容”
/// 更能钉死「严禁读 `appProvider.notes`」这条约束。
class _WorkbenchAppProvider extends AppProvider {
  _WorkbenchAppProvider({
    this.snapshot = const [],
    AppConfig? appConfig,
  }) : _appConfig = appConfig ?? AppConfig();

  final List<Note> snapshot;
  final AppConfig _appConfig;
  int snapshotCalls = 0;

  @override
  AppConfig get appConfig => _appConfig;

  @override
  List<Note> get notes => throw StateError(
        '工作台不应读取首页分页切片 appProvider.notes',
      );

  @override
  Future<List<Note>> loadAllNotesSnapshot() async {
    snapshotCalls++;
    return snapshot;
  }
}

/// 首次加载失败、重试后成功的替身。
class _FlakyWorkbenchAppProvider extends AppProvider {
  _FlakyWorkbenchAppProvider({required this.snapshot});

  final List<Note> snapshot;
  int failuresRemaining = 1;

  @override
  List<Note> get notes => throw StateError(
        '工作台不应读取首页分页切片 appProvider.notes',
      );

  @override
  Future<List<Note>> loadAllNotesSnapshot() async {
    if (failuresRemaining > 0) {
      failuresRemaining--;
      throw StateError('snapshot failed');
    }
    return snapshot;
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
  tester.view.physicalSize = const Size(1000, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _pumpScreen(
  WidgetTester tester,
  AppProvider provider, {
  DateTime? now,
}) async {
  await tester.pumpWidget(
    _app(
      provider,
      PrinciplesDecisionsScreen(nowProvider: now == null ? null : () => now),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _card(String id) => find.byKey(Key('principle-card-$id'));
Finder _decisionCard(String id) => find.byKey(Key('decision-card-$id'));

/// 切到「决策日志」Tab（工作台默认停在原则库）。
Future<void> _openDecisionsTab(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('decisions-tab')));
  await tester.pumpAndSettle();
}

/// 点 AppBar 右侧放大镜，展开当前 Tab 的内联搜索栏。
Future<void> _expandSearch(WidgetTester tester) async {
  await tester.tap(
    find.byKey(const Key('principles-decisions-search-toggle')),
  );
  await tester.pumpAndSettle();
}

/// 再点一次放大镜，收起搜索栏并清空搜索词。
Future<void> _collapseSearch(WidgetTester tester) async {
  await tester.tap(
    find.byKey(const Key('principles-decisions-search-toggle')),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('原则库：只用全库快照，默认只列生效原则且统计准确', (tester) async {
    _useTallSurface(tester);
    final principle = _note(
      id: 'p-1',
      content: '## 先想清楚再承诺\n\n### 适用场景\n\n签约前留一晚冷静期\n\n'
          '#原则/职业',
      updatedAt: DateTime(2026, 1, 3),
      isPinned: true,
    );
    final newer = _note(
      id: 'p-2',
      content: '## 每周留半天复盘\n\n#原则/职业',
      updatedAt: DateTime(2026, 1, 5),
    );
    final draft = _note(
      id: 'p-draft',
      content: '## 草案：先验证再投入\n\n#原则/职业 #原则状态/草案',
    );
    final deprecated = _note(
      id: 'p-deprecated',
      content: '## 废弃：凡事都要加班\n\n#原则/职业 #原则状态/已废弃',
    );
    final deleted = _note(
      id: 'p-deleted',
      content: '## 已删原则\n\n#原则/职业',
      deletedAt: DateTime(2025, 12),
    );
    final followed = _note(
      id: 'd-followed',
      content: PrincipleDecisionHelper.buildDecisionMarkdown(
        title: '拒绝一次匆忙承诺',
        dilemma: '对方催得急',
        choice: '先留一晚冷静期',
        status: DecisionStatus.reviewed,
        principleLinks: const [
          PrincipleLinkItem(principleId: 'p-1', title: '先想清楚再承诺'),
        ],
      ),
    );
    final violated = _note(
      id: 'd-violated',
      content: PrincipleDecisionHelper.buildDecisionMarkdown(
        title: '临时答应上线',
        dilemma: '客户催得急',
        choice: '先上线再补方案',
        status: DecisionStatus.reviewed,
        principleLinks: const [
          PrincipleLinkItem(
            principleId: 'p-1',
            title: '先想清楚再承诺',
            kind: PrincipleRelationKind.violated,
            exceptionReason: '临时救火',
          ),
        ],
      ),
    );
    final evidence = _note(
      id: 'e-1',
      content: '上次的复盘 [[p-1?text=先想清楚再承诺]]',
    );
    final plain = _note(id: 'plain', content: '一条普通笔记');
    final provider = _WorkbenchAppProvider(
      snapshot: [
        principle,
        newer,
        draft,
        deprecated,
        deleted,
        followed,
        violated,
        evidence,
        plain,
      ],
    );
    addTearDown(provider.dispose);

    await _pumpScreen(tester, provider);

    // 数据来自全库快照，而不是空的分页切片。
    expect(provider.snapshotCalls, greaterThanOrEqualTo(1));
    expect(_card('p-1'), findsOneWidget);
    expect(_card('p-2'), findsOneWidget);
    expect(_card('p-draft'), findsNothing);
    expect(_card('p-deprecated'), findsNothing);
    expect(_card('p-deleted'), findsNothing);
    expect(find.text('一条普通笔记'), findsNothing);
    // 分类头只露可读路径，不带 `#原则/` 前缀。
    expect(find.text('职业'), findsOneWidget);
    expect(find.text('#原则/职业'), findsNothing);

    // 置顶优先：pinned 的 p-1 排在同分类更晚更新的 p-2 前面。
    expect(
      tester.getTopLeft(_card('p-1')).dy,
      lessThan(tester.getTopLeft(_card('p-2')).dy),
    );

    // 遵循 / 破例 / 证据计数都由全库快照算出。
    expect(find.text('遵循 1 次'), findsOneWidget);
    expect(find.text('破例 1 次'), findsOneWidget);
    expect(find.text('1 条证据'), findsOneWidget);

    // 分类树折叠 / 展开。
    await tester.tap(
      find.byKey(const Key('principle-tree-toggle-职业')),
    );
    await tester.pumpAndSettle();
    expect(_card('p-1'), findsNothing);
    expect(_card('p-2'), findsNothing);

    await tester.tap(
      find.byKey(const Key('principle-tree-toggle-职业')),
    );
    await tester.pumpAndSettle();
    expect(_card('p-1'), findsOneWidget);

    // 状态筛选。
    await tester.tap(find.byKey(const Key('principle-filter-draft')));
    await tester.pumpAndSettle();
    expect(_card('p-draft'), findsOneWidget);
    expect(_card('p-1'), findsNothing);

    await tester.tap(find.byKey(const Key('principle-filter-deprecated')));
    await tester.pumpAndSettle();
    expect(_card('p-deprecated'), findsOneWidget);
    expect(_card('p-draft'), findsNothing);

    await tester.tap(find.byKey(const Key('principle-filter-all')));
    await tester.pumpAndSettle();
    expect(_card('p-1'), findsOneWidget);
    expect(_card('p-draft'), findsOneWidget);
    expect(_card('p-deprecated'), findsOneWidget);

    // 关键词搜索命中标题（搜索框默认收起，需先点 AppBar 放大镜）。
    await _expandSearch(tester);
    await tester.enterText(
      find.byKey(const Key('principle-search-field')),
      '草案',
    );
    await tester.pumpAndSettle();
    expect(_card('p-draft'), findsOneWidget);
    expect(_card('p-1'), findsNothing);
    expect(_card('p-deprecated'), findsNothing);

    // 搜索命不中时走空态。
    await tester.enterText(
      find.byKey(const Key('principle-search-field')),
      '搜不到的原则',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('principle-empty-state')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('principle-search-field')),
      '',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('principle-filter-active')));
    await tester.pumpAndSettle();

    // FAB 打开新建原则表单。
    await tester.tap(find.byKey(const Key('principle-create-fab')));
    await tester.pumpAndSettle();
    expect(find.byType(PrincipleEditorSheet), findsOneWidget);
  });

  testWidgets('决策日志：逾期置顶红标、关联原则胶囊与快捷复盘', (tester) async {
    _useTallSurface(tester);
    final now = DateTime(2026, 12, 10, 12);
    final principle = _note(
      id: 'p-1',
      content: '## 先想清楚再承诺\n\n#原则/职业',
    );
    final overdue = _note(
      id: 'd-overdue',
      content: PrincipleDecisionHelper.buildDecisionMarkdown(
        title: '逾期决策',
        dilemma: '对方催得急',
        choice: '先留一晚冷静期',
        principleLinks: const [
          PrincipleLinkItem(principleId: 'p-1', title: '先想清楚再承诺'),
        ],
      ),
      reminderTime: DateTime(2026, 12, 7, 9, 30),
    );
    final upcoming = _note(
      id: 'd-upcoming',
      content: PrincipleDecisionHelper.buildDecisionMarkdown(
        title: '未逾期决策',
        dilemma: '时间还充足',
        choice: '先做小规模验证',
        principleLinks: const [
          PrincipleLinkItem(
            principleId: 'p-1',
            title: '先想清楚再承诺',
            kind: PrincipleRelationKind.violated,
            exceptionReason: '这次是阶段性例外',
          ),
        ],
      ),
      reminderTime: DateTime(2026, 12, 20, 9),
      updatedAt: DateTime(2026, 12, 2),
    );
    final noReminder = _note(
      id: 'd-none',
      content: PrincipleDecisionHelper.buildDecisionMarkdown(
        title: '没排提醒的决策',
        dilemma: '随手记一下',
        choice: '先观望',
      ),
      updatedAt: DateTime(2026, 12, 3),
    );
    final reviewed = _note(
      id: 'd-reviewed',
      content: PrincipleDecisionHelper.appendDecisionReview(
        PrincipleDecisionHelper.buildDecisionMarkdown(
          title: '已复盘的决策',
          dilemma: '生活成本高',
          choice: '搬去杭州',
        ),
        actualOutcome: '生活节奏更舒服',
        attribution: DecisionAttribution.goodDecisionGoodOutcome,
      ),
      updatedAt: DateTime(2026, 12, 4),
    );
    final provider = _WorkbenchAppProvider(
      snapshot: [principle, overdue, upcoming, noReminder, reviewed],
    );
    addTearDown(provider.dispose);

    await _pumpScreen(tester, provider, now: now);
    await _openDecisionsTab(tester);

    // Tab 标题带待复盘数量（3 条：逾期 / 未逾期 / 无提醒）。
    expect(find.text('决策 3'), findsOneWidget);

    // 逾期永远排在最前，未逾期待复盘次之，无提醒再次之。
    expect(_decisionCard('d-overdue'), findsOneWidget);
    expect(
      tester.getTopLeft(_decisionCard('d-overdue')).dy,
      lessThan(tester.getTopLeft(_decisionCard('d-upcoming')).dy),
    );
    expect(
      tester.getTopLeft(_decisionCard('d-upcoming')).dy,
      lessThan(tester.getTopLeft(_decisionCard('d-none')).dy),
    );

    // 逾期红标 + 逾期天数。
    expect(find.textContaining('该复盘了 · 已逾期 3 天'), findsOneWidget);
    expect(find.byKey(const Key('decision-status-d-upcoming')), findsOneWidget);
    expect(find.byKey(const Key('decision-status-d-none')), findsOneWidget);
    expect(find.byKey(const Key('decision-overdue-d-overdue')), findsOneWidget);
    // 已复盘决策默认不展示。
    expect(_decisionCard('d-reviewed'), findsNothing);
    // 关联原则胶囊区分遵循 / 破例。
    expect(find.text('遵循 · 先想清楚再承诺'), findsOneWidget);
    expect(find.text('破例 · 先想清楚再承诺'), findsOneWidget);

    // 搜索过滤：关键词只出现在逾期决策正文里。
    // 不能搜「逾期」——“未逾期决策”含该子串，会把未逾期的也命中。
    await _expandSearch(tester);
    await tester.enterText(
      find.byKey(const Key('decision-search-field')),
      '冷静期',
    );
    await tester.pumpAndSettle();
    expect(_decisionCard('d-overdue'), findsOneWidget);
    expect(_decisionCard('d-upcoming'), findsNothing);
    await tester.enterText(
      find.byKey(const Key('decision-search-field')),
      '',
    );
    await tester.pumpAndSettle();

    // 快捷「立即复盘」弹出复盘表单，表单里带着这条决策的标题。
    // 卡片在路由下层仍然存在，标题要限定在表单内找，否则会命中两处。
    await tester.tap(find.byKey(const Key('decision-review-d-upcoming')));
    await tester.pumpAndSettle();
    expect(find.byType(DecisionReviewSheet), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(DecisionReviewSheet),
        matching: find.text('未逾期决策'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('决策日志：已复盘筛选展示四象限归因徽章与 FAB 记一笔决策', (tester) async {
    _useTallSurface(tester);
    final now = DateTime(2026, 12, 10, 12);
    final reviewedGoodGood = _note(
      id: 'd-good-good',
      content: PrincipleDecisionHelper.appendDecisionReview(
        PrincipleDecisionHelper.buildDecisionMarkdown(
          title: '好决策好结果',
          dilemma: '要不要换城市',
          choice: '搬去杭州',
        ),
        actualOutcome: '生活节奏更舒服',
        attribution: DecisionAttribution.goodDecisionGoodOutcome,
      ),
    );
    final reviewedBadBad = _note(
      id: 'd-bad-bad',
      content: PrincipleDecisionHelper.appendDecisionReview(
        PrincipleDecisionHelper.buildDecisionMarkdown(
          title: '坏决策坏结果',
          dilemma: '要不要接这个项目',
          choice: '全都接下',
        ),
        actualOutcome: '三个项目全线延期',
        attribution: DecisionAttribution.badDecisionBadOutcome,
      ),
    );
    final pending = _note(
      id: 'd-pending',
      content: PrincipleDecisionHelper.buildDecisionMarkdown(
        title: '还在纠结',
        dilemma: '机会难得但精力不够',
        choice: '先做两周验证',
      ),
    );
    final provider = _WorkbenchAppProvider(
      snapshot: [reviewedGoodGood, reviewedBadBad, pending],
      // 离线直达改动后，FAB 需要已配置 AI 才直接进入对话页。
      appConfig: AppConfig(
        aiEnabled: true,
        aiApiUrl: 'https://api.deepseek.com',
        aiApiKey: 'sk-test',
      ),
    );
    addTearDown(provider.dispose);

    await _pumpScreen(tester, provider, now: now);
    await _openDecisionsTab(tester);

    expect(find.text('决策 1'), findsOneWidget);
    expect(_decisionCard('d-good-good'), findsNothing);

    await tester.tap(find.byKey(const Key('decision-filter-reviewed')));
    await tester.pumpAndSettle();
    expect(_decisionCard('d-good-good'), findsOneWidget);
    expect(_decisionCard('d-bad-bad'), findsOneWidget);
    expect(_decisionCard('d-pending'), findsNothing);
    expect(find.text('好决策 × 好结果'), findsOneWidget);
    expect(find.text('坏决策 × 坏结果（需修订原则）'), findsOneWidget);
    // 已复盘卡片不再提供「立即复盘」。
    expect(
      find.byKey(const Key('decision-review-d-good-good')),
      findsNothing,
    );

    await tester.tap(find.byKey(const Key('decision-filter-all')));
    await tester.pumpAndSettle();
    expect(_decisionCard('d-pending'), findsOneWidget);
    expect(_decisionCard('d-good-good'), findsOneWidget);

    // FAB 直接进入 AI 决策对话，而不是先落在手动表单上：
    // 输入框与发送键必须在首屏可见，旧表单字段则不应出现。
    await tester.tap(find.byKey(const Key('decision-create-fab')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('decision-chat-input')), findsOneWidget);
    expect(find.byKey(const Key('decision-chat-send')), findsOneWidget);
    expect(find.byKey(const Key('decision-title-field')), findsNothing);
    // 手动记录仍需保留为次级入口。
    expect(
      find.byKey(const Key('decision-chat-manual-entry')),
      findsOneWidget,
    );
  });

  testWidgets('原则库：顶栏抽屉按钮与空态可交互', (tester) async {
    _useTallSurface(tester);
    final provider = _WorkbenchAppProvider();
    addTearDown(provider.dispose);

    await _pumpScreen(tester, provider);

    expect(
      find.byKey(const Key('principles-decisions-drawer-button')),
      findsOneWidget,
    );
    expect(find.byTooltip('打开侧边栏'), findsOneWidget);
    expect(find.byKey(const Key('principle-empty-state')), findsOneWidget);

    await tester.tap(find.byKey(const Key('decisions-tab')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('decision-empty-state')), findsOneWidget);
    expect(find.text('决策'), findsOneWidget);
  });

  testWidgets('原则库：加载失败展示错误态与重试按钮，重试后恢复', (tester) async {
    _useTallSurface(tester);
    final provider = _FlakyWorkbenchAppProvider(
      snapshot: [
        _note(id: 'p-1', content: '## 先想清楚再承诺\n\n#原则/职业'),
      ],
    );
    addTearDown(provider.dispose);

    await _pumpScreen(tester, provider);

    expect(find.text('加载原则与决策失败'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.byKey(const Key('principles-decisions-retry')), findsOneWidget);
    // 错误态不能被误渲染成「还没有原则」。
    expect(find.text('还没有原则'), findsNothing);
    expect(find.byKey(const Key('principle-empty-state')), findsNothing);

    await tester.tap(find.byKey(const Key('principles-decisions-retry')));
    await tester.pumpAndSettle();

    expect(find.text('加载原则与决策失败'), findsNothing);
    expect(_card('p-1'), findsOneWidget);
  });

  testWidgets('原则卡：隐藏零值统计并展示适用场景摘录', (tester) async {
    _useTallSurface(tester);
    final withScenario = _note(
      id: 'p-1',
      content: '## 先想清楚再承诺\n\n### 适用场景\n\n签约前留一晚冷静期\n\n'
          '#原则/职业',
    );
    final quiet = _note(
      id: 'p-2',
      content: '## 每周留半天复盘\n\n#原则/职业',
    );
    final provider = _WorkbenchAppProvider(snapshot: [withScenario, quiet]);
    addTearDown(provider.dispose);

    await _pumpScreen(tester, provider);

    // 卡片外已有分类树头，卡内不再重复「#分类」胶囊。
    expect(find.text('#职业'), findsNothing);
    expect(find.text('职业'), findsOneWidget);
    expect(find.text('签约前留一晚冷静期'), findsOneWidget);
    // 零值统计不再制造噪声。
    expect(find.text('破例 0 次'), findsNothing);
    expect(find.text('遵循 0 次'), findsNothing);
    expect(find.text('0 条证据'), findsNothing);
    // 单状态筛选下不再重复状态胶囊。
    expect(find.byKey(const Key('principle-status-p-1')), findsNothing);

    await tester.tap(find.byKey(const Key('principle-filter-all')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('principle-status-p-1')), findsOneWidget);
  });

  testWidgets('原则卡：单行原则不再把标题当场景复读', (tester) async {
    _useTallSurface(tester);
    final provider = _WorkbenchAppProvider(
      snapshot: [
        _note(id: 'p-1', content: '睡前不刷短视频\n#原则'),
      ],
    );
    addTearDown(provider.dispose);

    await _pumpScreen(tester, provider);

    expect(_card('p-1'), findsOneWidget);
    // 标题只出现一次：没有 `##` 小节的纯单行原则不再被当作适用场景重复渲染。
    expect(find.text('睡前不刷短视频'), findsOneWidget);
  });

  testWidgets('原则库：筛选与搜索无匹配时可一键清空', (tester) async {
    _useTallSurface(tester);
    final active = _note(id: 'p-1', content: '## 生效原则\n\n#原则/职业');
    final draft = _note(
      id: 'p-draft',
      content: '## 草案原则\n\n#原则/职业 #原则状态/草案',
    );
    final provider = _WorkbenchAppProvider(snapshot: [active, draft]);
    addTearDown(provider.dispose);

    await _pumpScreen(tester, provider);

    await _expandSearch(tester);
    await tester.enterText(
      find.byKey(const Key('principle-search-field')),
      '搜不到的原则',
    );
    await tester.tap(find.byKey(const Key('principle-filter-deprecated')));
    await tester.pumpAndSettle();

    expect(find.text('当前筛选下没有匹配内容'), findsOneWidget);
    expect(find.byKey(const Key('principle-empty-state')), findsOneWidget);
    expect(find.text('清空筛选与搜索'), findsOneWidget);

    await tester.tap(find.text('清空筛选与搜索'));
    await tester.pumpAndSettle();

    expect(find.text('当前筛选下没有匹配内容'), findsNothing);
    // 一键清空同时收起搜索栏，不留看不见的筛选词。
    expect(find.byKey(const Key('principle-search-field')), findsNothing);
    expect(_card('p-1'), findsOneWidget);
    expect(_card('p-draft'), findsOneWidget);
  });

  testWidgets('原则库：AppBar 搜索展开、筛选、收起恢复列表', (tester) async {
    _useTallSurface(tester);
    final career = _note(
      id: 'p-1',
      content: '## 先想清楚再承诺\n\n#原则/职业',
    );
    final life = _note(
      id: 'p-2',
      content: '## 每周留半天复盘\n\n#原则/生活',
    );
    final provider = _WorkbenchAppProvider(snapshot: [career, life]);
    addTearDown(provider.dispose);

    await _pumpScreen(tester, provider);

    // 默认收起：列表无搜索框，两条原则都在。
    expect(find.byKey(const Key('principle-search-field')), findsNothing);
    expect(_card('p-1'), findsOneWidget);
    expect(_card('p-2'), findsOneWidget);

    // 点 AppBar 放大镜展开内联搜索栏并过滤。
    await _expandSearch(tester);
    expect(find.byKey(const Key('principle-search-field')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('principle-search-field')),
      '复盘',
    );
    await tester.pumpAndSettle();
    expect(_card('p-2'), findsOneWidget);
    expect(_card('p-1'), findsNothing);

    // 再点一次收起：搜索框消失且列表恢复全量。
    await _collapseSearch(tester);
    expect(find.byKey(const Key('principle-search-field')), findsNothing);
    expect(_card('p-1'), findsOneWidget);
    expect(_card('p-2'), findsOneWidget);

    // 收起时已清空搜索词，重新展开不会残留隐形筛选。
    await _expandSearch(tester);
    expect(_card('p-1'), findsOneWidget);
    expect(_card('p-2'), findsOneWidget);
  });

  testWidgets('原则库：逾期横幅可直达决策 Tab', (tester) async {
    _useTallSurface(tester);
    final now = DateTime(2026, 12, 10, 12);
    final principle = _note(
      id: 'p-1',
      content: '## 先想清楚再承诺\n\n#原则/职业',
    );
    final overdue = _note(
      id: 'd-overdue',
      content: PrincipleDecisionHelper.buildDecisionMarkdown(
        title: '逾期决策',
        dilemma: '对方催得急',
        choice: '先留一晚冷静期',
      ),
      reminderTime: DateTime(2026, 12, 7, 9),
    );
    final provider = _WorkbenchAppProvider(snapshot: [principle, overdue]);
    addTearDown(provider.dispose);

    await _pumpScreen(tester, provider, now: now);

    expect(find.byKey(const Key('principles-overdue-banner')), findsOneWidget);
    expect(find.text('1 条决策已到期复盘'), findsOneWidget);
    expect(find.byKey(const Key('decisions-tab-overdue-dot')), findsOneWidget);

    await tester.tap(find.byKey(const Key('principles-overdue-go-review')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('decision-create-fab')), findsOneWidget);
    expect(find.text('决策 1'), findsOneWidget);
    expect(_decisionCard('d-overdue'), findsOneWidget);
  });

  testWidgets('决策卡：逾期用高强调按钮，未到期降级为描边按钮', (tester) async {
    _useTallSurface(tester);
    final now = DateTime(2026, 12, 10, 12);
    final overdue = _note(
      id: 'd-overdue',
      content: PrincipleDecisionHelper.buildDecisionMarkdown(
        title: '逾期决策',
        dilemma: '对方催得急',
        choice: '先留一晚冷静期',
      ),
      reminderTime: DateTime(2026, 12, 7, 9),
    );
    final upcoming = _note(
      id: 'd-upcoming',
      content: PrincipleDecisionHelper.buildDecisionMarkdown(
        title: '未逾期决策',
        dilemma: '时间还充足',
        choice: '先做小规模验证',
      ),
      reminderTime: DateTime(2026, 12, 20, 9),
    );
    final provider = _WorkbenchAppProvider(snapshot: [overdue, upcoming]);
    addTearDown(provider.dispose);

    await _pumpScreen(tester, provider, now: now);
    await _openDecisionsTab(tester);

    expect(
      find.descendant(
        of: _decisionCard('d-overdue'),
        matching: find.byType(FilledButton),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _decisionCard('d-overdue'),
        matching: find.byType(OutlinedButton),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: _decisionCard('d-upcoming'),
        matching: find.byType(OutlinedButton),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _decisionCard('d-upcoming'),
        matching: find.byType(FilledButton),
      ),
      findsNothing,
    );
    // 按钮触控热区不小于 48dp。
    expect(
      tester.getSize(find.byKey(const Key('decision-review-d-overdue'))).height,
      greaterThanOrEqualTo(48),
    );
    expect(
      tester
          .getSize(find.byKey(const Key('decision-review-d-upcoming')))
          .height,
      greaterThanOrEqualTo(48),
    );
  });

  testWidgets('原则树：点击分类头整行即可折叠与展开', (tester) async {
    _useTallSurface(tester);
    final principle = _note(
      id: 'p-1',
      content: '## 先想清楚再承诺\n\n#原则/职业',
    );
    final provider = _WorkbenchAppProvider(snapshot: [principle]);
    addTearDown(provider.dispose);

    await _pumpScreen(tester, provider);

    expect(_card('p-1'), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('principle-tree-toggle-职业'))).height,
      greaterThanOrEqualTo(48),
    );

    // 点击文字区域（整行 InkWell）即可折叠。
    await tester.tap(find.text('职业'));
    await tester.pumpAndSettle();
    expect(_card('p-1'), findsNothing);

    await tester.tap(find.text('职业'));
    await tester.pumpAndSettle();
    expect(_card('p-1'), findsOneWidget);
  });

  testWidgets('原则树：分组头计数跟随筛选后的可见条数', (tester) async {
    _useTallSurface(tester);
    final active = _note(
      id: 'p-1',
      content: '## 先想清楚再承诺\n\n#原则/职业',
    );
    final deprecated = _note(
      id: 'p-deprecated',
      content: '## 废弃：凡事都要加班\n\n#原则/职业 #原则状态/已废弃',
    );
    final provider = _WorkbenchAppProvider(snapshot: [active, deprecated]);
    addTearDown(provider.dispose);

    final header = find.byKey(const Key('principle-tree-toggle-职业'));
    Finder headerCount(String value) =>
        find.descendant(of: header, matching: find.text(value));

    await _pumpScreen(tester, provider);

    // 默认「生效中」筛选：同分类另有已废弃原则，但分组头只数可见的 1 条。
    expect(_card('p-1'), findsOneWidget);
    expect(_card('p-deprecated'), findsNothing);
    expect(headerCount('1'), findsOneWidget);
    expect(headerCount('2'), findsNothing);

    await tester.tap(find.byKey(const Key('principle-filter-all')));
    await tester.pumpAndSettle();

    // 换到「全部」后同分类可见 2 条，分组头同步更新。
    expect(_card('p-deprecated'), findsOneWidget);
    expect(headerCount('2'), findsOneWidget);
    expect(headerCount('1'), findsNothing);
  });
}
