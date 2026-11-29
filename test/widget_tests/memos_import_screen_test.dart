// ============================================================
// MI-04 · 「从 Memos 导入」页面
//
// 只注入 runner（编排层已被 `memos_import_runner_test.dart` 覆盖），
// 这里验证的是界面：三种读取范围可选、五种结局都说得清楚、失败能重试、
// 令牌输入框是遮挡的。
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/memos_import_screen.dart';
import 'package:inkpaper/services/memos_import_runner.dart';
import 'package:inkpaper/services/memos_local_importer.dart';
import 'package:provider/provider.dart';

/// 记录调用参数、按用例返回预设结局。
class _RecordingRunner extends MemosImportRunner {
  _RecordingRunner(this.summary);

  final MemosImportSummary summary;
  final List<({String serverUrl, String accessToken, Object scope})> calls =
      <({String serverUrl, String accessToken, Object scope})>[];
  int runCount = 0;

  @override
  Future<MemosImportSummary> run({
    required String serverUrl,
    required String accessToken,
    required MemosImportScopePreset scope,
  }) async {
    runCount += 1;
    calls.add((serverUrl: serverUrl, accessToken: accessToken, scope: scope));
    return summary;
  }
}

/// 界面在成功且确有新增时会刷新首页；测试里不该真读库。
class _PassiveProvider extends AppProvider {
  int refreshCount = 0;

  @override
  Future<void> loadNotesFromLocal({bool reset = false}) async {
    refreshCount += 1;
  }
}

MemosImportSummary _summary({
  MemosImportOutcome outcome = MemosImportOutcome.completed,
  int inserted = 0,
  int skippedExisting = 0,
  int savedAttachments = 0,
  int failedAttachmentNotes = 0,
  List<String> attachmentFailures = const <String>[],
  String? errorDetail,
  MemosImportScopePreset scope = MemosImportScopePreset.extended,
}) =>
    MemosImportSummary(
      outcome: outcome,
      stats: MemosImportStats(
        inserted: inserted,
        skippedExisting: skippedExisting,
        savedAttachments: savedAttachments,
        failedAttachmentNotes: failedAttachmentNotes,
        attachmentFailures: attachmentFailures,
      ),
      scope: scope,
      serverLabel: 'https://memos.example.com',
      accountLabel: 'u1',
      errorDetail: errorDetail,
    );

Future<void> _pump(
  WidgetTester tester,
  MemosImportRunner runner,
  _PassiveProvider provider,
) async {
  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>.value(
      value: provider,
      child: MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: const <Locale>[Locale('zh'), Locale('en')],
        // 展开的 delegates 不是编译期常量，这个列表没法写成 const。
        // ignore: prefer_const_literals_to_create_immutables
        localizationsDelegates: <LocalizationsDelegate<dynamic>>[
          AppLocalizationsSimple.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: MemosImportScreen(runner: runner),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _fillForm(WidgetTester tester) async {
  await tester.enterText(
    find.byType(TextField).first,
    'https://memos.example.com',
  );
  await tester.enterText(find.byType(TextField).last, 'tok-secret-abc123');
}

void main() {
  testWidgets('MIU-01 三种读取上限都摆出来，默认是「最多 500 条」', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    await _pump(tester, _RecordingRunner(_summary(inserted: 1)), provider);

    expect(find.text('最多 100 条'), findsOneWidget);
    expect(find.text('最多 500 条'), findsOneWidget);
    expect(find.text('最多 2 万条'), findsOneWidget);

    final chips = tester
        .widgetList<ChoiceChip>(find.byType(ChoiceChip))
        .toList(growable: false);
    expect(chips[1].selected, isTrue);
    expect(chips[0].selected, isFalse);
  });

  testWidgets('MIU-02 选中的范围会传给 runner，且成功后刷新首页', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final runner = _RecordingRunner(_summary(inserted: 3));
    await _pump(tester, runner, provider);

    await _fillForm(tester);
    await tester.tap(find.text('最多 2 万条'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始导入'));
    await tester.pumpAndSettle();

    expect(runner.runCount, 1);
    expect(runner.calls.single.serverUrl, 'https://memos.example.com');
    expect(runner.calls.single.accessToken, 'tok-secret-abc123');
    expect(runner.calls.single.scope, MemosImportScopePreset.everything);
    // 导入确实新增了笔记 → 首页要重读。
    expect(provider.refreshCount, 1);
    // 结果卡里有「新增」这一行。
    expect(find.text('3'), findsWidgets);
    expect(find.textContaining('https://memos.example.com'), findsWidgets);
  });

  testWidgets('MIU-03 没有新笔记时说「没有新笔记」，也算成功', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    await _pump(
      tester,
      _RecordingRunner(_summary(skippedExisting: 5)),
      provider,
    );

    await _fillForm(tester);
    await tester.tap(find.text('开始导入'));
    await tester.pumpAndSettle();

    expect(find.text('导入结果'), findsOneWidget);
    expect(find.textContaining('没有需要导入的新笔记'), findsWidgets);
    // 没有新增就不刷新首页。
    expect(provider.refreshCount, 0);
    // 失败用的重试按钮不该出现。
    expect(find.text('重试'), findsNothing);
  });

  testWidgets('MIU-04 清单只读到一部分：明确说不完整，并给出重试', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final runner = _RecordingRunner(
      _summary(
        outcome: MemosImportOutcome.incompleteList,
        scope: MemosImportScopePreset.recent,
        errorDetail: '清单只读到一部分（pageLimitReached）：已经读了 1 页还有更多',
      ),
    );
    await _pump(tester, runner, provider);

    await _fillForm(tester);
    await tester.tap(find.text('开始导入'));
    await tester.pumpAndSettle();

    expect(find.text('导入未完成'), findsOneWidget);
    expect(find.textContaining('没有写入'), findsWidgets);
    expect(provider.refreshCount, 0);

    // 点结果卡上的重试会真的再跑一次。
    // 结果卡在测试视口外，先滚到可见位置再点。
    final retryButton =
        find.byKey(const ValueKey<String>('memosImportRetryButton'));
    await tester.ensureVisible(retryButton);
    await tester.pumpAndSettle();
    await tester.tap(retryButton);
    await tester.pumpAndSettle();
    expect(runner.runCount, 2);
  });

  testWidgets('MIU-05 连接失败：显示服务端返回的原因，且能重试', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final runner = _RecordingRunner(
      _summary(
        outcome: MemosImportOutcome.connectionFailed,
        errorDetail: '访问令牌无效或已过期',
      ),
    );
    await _pump(tester, runner, provider);

    await _fillForm(tester);
    await tester.tap(find.text('开始导入'));
    await tester.pumpAndSettle();

    expect(find.text('导入未完成'), findsOneWidget);
    expect(find.text('访问令牌无效或已过期'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    await tester.enterText(
      find.byType(TextField).first,
      'http://192.168.0.2:5230/',
    );
    await tester.pumpAndSettle();
    expect(find.text('导入未完成'), findsNothing);
    expect(find.text('访问令牌无效或已过期'), findsNothing);
    expect(runner.runCount, 1);
  });

  testWidgets('MIU-06 地址或令牌没填就不发请求，只提示', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final runner = _RecordingRunner(_summary(inserted: 1));
    await _pump(tester, runner, provider);

    await tester.tap(find.text('开始导入'));
    await tester.pumpAndSettle();

    expect(runner.runCount, 0);
    expect(find.text('请填写服务器地址'), findsWidgets);
  });

  testWidgets('MIU-07 令牌输入框是遮挡的，且不开启输入建议', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    await _pump(tester, _RecordingRunner(_summary()), provider);

    final tokenField = tester.widget<TextField>(find.byType(TextField).last);
    expect(tokenField.obscureText, isTrue);
    expect(tokenField.enableSuggestions, isFalse);
    expect(tokenField.autocorrect, isFalse);
  });

  testWidgets('MIU-08 附件不齐而跳过的条数会显示出来，并提示需要重试', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    await _pump(
      tester,
      _RecordingRunner(
        _summary(
          inserted: 2,
          savedAttachments: 4,
          failedAttachmentNotes: 1,
          attachmentFailures: <String>['/file/abc.png 下载失败'],
        ),
      ),
      provider,
    );

    await _fillForm(tester);
    await tester.tap(find.text('开始导入'));
    await tester.pumpAndSettle();

    expect(find.text('附件不齐而整条跳过'), findsOneWidget);
    expect(find.textContaining('/file/abc.png'), findsWidgets);
    // 有整条跳过就值得再试一次。
    expect(find.text('重试'), findsOneWidget);
  });
}
