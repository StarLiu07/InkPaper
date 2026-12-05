// ============================================================
// FLOMO-05 · Android 目录会话下的导入页面
//
// 页面不再假设「用户选的目录能直接 listSync」：目录交给会话服务复制成私有
// 暂存快照，页面等复制完成再预览。这里用假会话服务 + 合成目录验证：
// - 正常树、多 HTML、中文与特殊字符路径；
// - 取消、读取失败、授权失效；
// - 缺图重试前刷新快照、只提交失败记录；HTML 改变时停止自动重试；
// - 连点只选一次、迟到结果销毁后释放、清空来源与离开页面释放会话。
// 真机系统授权与真实导出包由 Codex 验收。
// ============================================================

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/flomo_import_models.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/flomo_import_screen.dart';
import 'package:inkpaper/services/flomo_import_directory_service.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

/// 页面在确有新增时会刷新首页；测试里不读库，只记次数。
class _PassiveProvider extends AppProvider {
  int refreshCount = 0;

  @override
  Future<void> refreshLoadedNotesWindow() async {
    refreshCount += 1;
  }
}

/// 假会话服务：目录来自测试合成树，刷新可以换成另一份快照。
class _FakeDirectoryService implements FlomoDirectorySessionService {
  _FakeDirectoryService(this.root);

  Directory root;
  final String sessionId = 'session-1';

  int pickCalls = 0;
  int refreshCalls = 0;
  final List<String> released = <String>[];

  FlomoDirectoryException? pickFailure;
  FlomoDirectoryException? refreshFailure;

  /// 设置后下一次刷新换成这份快照目录。
  Directory? refreshedRoot;

  /// 设置后 pick 挂起，由测试决定何时完成，用来模拟慢选择/迟到响应。
  Completer<FlomoDirectoryPick?>? pendingPick;

  bool pickReturnsNull = false;

  @override
  Future<FlomoDirectoryPick?> pickDirectory() async {
    pickCalls += 1;
    if (pendingPick != null) {
      return pendingPick!.future;
    }
    if (pickFailure != null) {
      throw pickFailure!;
    }
    if (pickReturnsNull) {
      return null;
    }
    return FlomoDirectoryPick(
      sessionId: sessionId,
      localRootPath: root.path,
    );
  }

  @override
  Future<FlomoDirectoryPick> refreshDirectory(String targetSessionId) async {
    refreshCalls += 1;
    if (refreshFailure != null) {
      throw refreshFailure!;
    }
    final next = refreshedRoot ?? root;
    root = next;
    return FlomoDirectoryPick(
      sessionId: targetSessionId,
      localRootPath: next.path,
    );
  }

  @override
  Future<void> releaseDirectory(String targetSessionId) async {
    released.add(targetSessionId);
  }

  @override
  Future<List<File>> findHtmlFiles(String localRootPath) =>
      FlomoImportDirectoryService().findHtmlFiles(localRootPath);
}

typedef _CommitCall = ({
  String planId,
  String? htmlPath,
  List<String> keys,
  Set<String> skipped,
  bool importAll,
});

typedef _HistoryCall = ({String source, int count, String format});

FlomoImportDraft _draft(int index) => FlomoImportDraft(
      sourceKey: 'key-$index',
      content: '第 $index 条笔记',
    );

FlomoImportPlan _plan({
  required String htmlPath,
  String planId = 'plan-1',
  List<FlomoImportDraft> drafts = const <FlomoImportDraft>[],
  List<FlomoDuplicateCandidate> duplicates = const <FlomoDuplicateCandidate>[],
}) {
  return FlomoImportPlan(
    planId: planId,
    drafts: drafts,
    duplicates: duplicates,
    htmlPath: htmlPath,
  );
}

FlomoImportSummary _summary({
  FlomoImportOutcome outcome = FlomoImportOutcome.completed,
  int imported = 0,
  int skipped = 0,
  int failed = 0,
  List<FlomoImportIssue> warnings = const <FlomoImportIssue>[],
}) {
  return FlomoImportSummary(
    outcome: outcome,
    importedNotes: imported,
    skippedDuplicates: skipped,
    failedNotes: failed,
    warnings: warnings,
  );
}

Future<void> _flush(WidgetTester tester) async {
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 20)),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 60));
}

/// 页面在复制、预览、导入时都有不会自行停止的进度圈，`pumpAndSettle` 会一直
/// 等到超时。这里改成「推进帧 + 放真实 IO 跑一会」的循环，直到状态稳定。
Future<void> _settle(WidgetTester tester, {int rounds = 20}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.pump(const Duration(milliseconds: 10));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
}

/// 按真实时钟轮询，直到 [predicate] 成立。
///
/// 复制、摘要、提交都是真实 IO：整机全量测试时磁盘与 CPU 都在抢，固定次数的
/// pump 循环会不够，所以这里按真实时间等待，而不是猜轮数。
Future<void> _waitUntil(
  WidgetTester tester,
  bool Function() predicate, {
  int seconds = 40,
  String reason = '等待条件超时',
}) async {
  final deadline = DateTime.now().add(Duration(seconds: seconds));
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail(reason);
    }
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
}

/// 等到 [finder] 命中，再给入场动画几帧。
Future<void> _waitFor(
  WidgetTester tester,
  Finder finder, {
  int seconds = 40,
}) async {
  await _waitUntil(
    tester,
    () => finder.evaluate().isNotEmpty,
    seconds: seconds,
    reason: '等待界面出现超时：$finder',
  );
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 30));
  }
}

Future<void> _pumpScreen(
  WidgetTester tester, {
  required _PassiveProvider provider,
  required FlomoDirectorySessionService directoryService,
  required FlomoPrepareCallback prepare,
  required FlomoCommitCallback commit,
  FlomoFilePickerCallback? pickHtmlFile,
  FlomoImportHistoryWriter? saveImportHistory,
}) async {
  tester.view.physicalSize = const Size(1080, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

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
        home: FlomoImportScreen(
          directoryService: directoryService,
          prepare: prepare,
          commit: commit,
          pickHtmlFile: pickHtmlFile,
          saveImportHistory: saveImportHistory,
        ),
      ),
    ),
  );
  await _settle(tester);
}

Future<void> _tapText(WidgetTester tester, String text) async {
  final finder = find.text(text);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _chooseFolder(WidgetTester tester) async {
  await tester.tap(find.text('选择 Flomo 导出文件夹'));
  await _flush(tester);
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('flomo_saf_ui');
  });

  tearDown(() {
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } on Object catch (error) {
      debugPrint('清理临时目录失败: $error');
    }
  });

  /// 合成一棵导出树：HTML + 同级 file 目录。
  Directory exportTree(
    String name, {
    String htmlName = 'flomo.html',
    String html = '<html>flomo</html>',
  }) {
    final root = Directory(p.join(tempDir.path, name));
    Directory(p.join(root.path, 'file')).createSync(recursive: true);
    File(p.join(root.path, htmlName)).writeAsStringSync(html);
    File(p.join(root.path, 'file', 'a.jpg')).writeAsStringSync('jpg-a');
    return root;
  }

  testWidgets('D-01 正常目录：复制完成后按暂存路径预览', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final export = exportTree('export');
    final service = _FakeDirectoryService(export);
    final preparedPaths = <String>[];

    await _pumpScreen(
      tester,
      provider: provider,
      directoryService: service,
      prepare: (File file, FlomoImportOptions options) async {
        preparedPaths.add(file.path);
        return _plan(
          htmlPath: file.path,
          drafts: <FlomoImportDraft>[_draft(0), _draft(1)],
        );
      },
      commit: (
        FlomoImportPlan plan, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async =>
          _summary(imported: 2),
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _chooseFolder(tester);
    await _waitFor(tester, find.text('已准备的导入副本'));

    expect(service.pickCalls, 1);
    expect(preparedPaths.single, p.join(export.path, 'flomo.html'));
    expect(find.text('共 2 条可导入笔记'), findsOneWidget);
    expect(find.text('已准备的导入副本'), findsOneWidget);
    expect(find.textContaining('暂存位置：${export.path}'), findsOneWidget);
    // 文件名在来源卡标题和相对路径两处各出现一次。
    expect(find.text('flomo.html'), findsWidgets);
  });

  testWidgets('D-02 多 HTML：由用户选择后再预览', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final export = exportTree('export');
    File(p.join(export.path, 'sub.html')).writeAsStringSync('<html>sub</html>');
    final service = _FakeDirectoryService(export);
    final preparedPaths = <String>[];

    await _pumpScreen(
      tester,
      provider: provider,
      directoryService: service,
      prepare: (File file, FlomoImportOptions options) async {
        preparedPaths.add(file.path);
        return _plan(
          htmlPath: file.path,
          drafts: <FlomoImportDraft>[_draft(0)],
        );
      },
      commit: (
        FlomoImportPlan plan, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async =>
          _summary(imported: 1),
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _chooseFolder(tester);
    await _waitFor(tester, find.text('选择要导入的 HTML 文件'));

    expect(preparedPaths, isEmpty);

    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.textContaining('sub.html'),
      ),
    );
    await _waitFor(tester, find.text('共 1 条可导入笔记'));

    expect(preparedPaths.single, p.join(export.path, 'sub.html'));
  });

  testWidgets('D-03 中文、空格、百分号与井号路径照常预览', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final export = exportTree(
      '导出 目录 %23 #1',
      htmlName: '清单 1.HTML',
    );
    final service = _FakeDirectoryService(export);
    final preparedPaths = <String>[];

    await _pumpScreen(
      tester,
      provider: provider,
      directoryService: service,
      prepare: (File file, FlomoImportOptions options) async {
        preparedPaths.add(file.path);
        return _plan(
          htmlPath: file.path,
          drafts: <FlomoImportDraft>[_draft(0)],
        );
      },
      commit: (
        FlomoImportPlan plan, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async =>
          _summary(imported: 1),
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _chooseFolder(tester);
    await _waitFor(tester, find.text('已准备的导入副本'));

    expect(preparedPaths.single, p.join(export.path, '清单 1.HTML'));
    expect(find.text('清单 1.HTML'), findsWidgets);
    expect(find.text('共 1 条可导入笔记'), findsOneWidget);
  });

  testWidgets('D-04 读取来源失败：提示原因，页面仍可改用单文件', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final export = exportTree('export');
    final service = _FakeDirectoryService(export)
      ..pickFailure = const FlomoDirectoryException(
        FlomoDirectoryFailure.read,
        '复制中途失败：输入流中断',
      );
    final preparedPaths = <String>[];

    await _pumpScreen(
      tester,
      provider: provider,
      directoryService: service,
      prepare: (File file, FlomoImportOptions options) async {
        preparedPaths.add(file.path);
        return _plan(
          htmlPath: file.path,
          drafts: <FlomoImportDraft>[_draft(0)],
        );
      },
      commit: (
        FlomoImportPlan plan, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async =>
          _summary(imported: 1),
      pickHtmlFile: () async => p.join(export.path, 'flomo.html'),
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _chooseFolder(tester);
    await _waitFor(tester, find.textContaining('读取来源目录失败'));

    expect(find.textContaining('输入流中断'), findsOneWidget);

    // 页面没有卡死：仍能选单个 HTML 文件并预览。
    await tester.tap(find.widgetWithText(TextButton, '选择HTML文件'));
    await _waitFor(tester, find.text('共 1 条可导入笔记'));
    expect(preparedPaths.single, p.join(export.path, 'flomo.html'));
  });

  testWidgets('D-05 取消选择：不提示、不换来源', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final export = exportTree('export');
    final service = _FakeDirectoryService(export)..pickReturnsNull = true;

    await _pumpScreen(
      tester,
      provider: provider,
      directoryService: service,
      prepare: (File file, FlomoImportOptions options) async =>
          _plan(htmlPath: file.path, drafts: <FlomoImportDraft>[_draft(0)]),
      commit: (
        FlomoImportPlan plan, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async =>
          _summary(imported: 1),
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _chooseFolder(tester);
    await _waitUntil(tester, () => service.pickCalls == 1);
    await _settle(tester);

    expect(find.text('选择 Flomo 导出文件夹'), findsOneWidget);
    expect(find.textContaining('失败'), findsNothing);
    expect(service.released, isEmpty);
  });

  testWidgets('D-06 缺图重试：刷新快照后只提交失败记录', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final snapshot = exportTree('snapshot-1');
    final refreshed = exportTree('snapshot-2');
    final service = _FakeDirectoryService(snapshot)..refreshedRoot = refreshed;
    final commits = <_CommitCall>[];
    final history = <_HistoryCall>[];

    await _pumpScreen(
      tester,
      provider: provider,
      directoryService: service,
      prepare: (File file, FlomoImportOptions options) async => _plan(
        planId: 'plan-preview',
        htmlPath: file.path,
        drafts: <FlomoImportDraft>[_draft(0), _draft(1)],
      ),
      commit: (
        FlomoImportPlan plan, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        commits.add(
          (
            planId: plan.planId,
            htmlPath: plan.htmlPath,
            keys: plan.drafts.map((draft) => draft.sourceKey).toList(),
            skipped: Set<String>.of(skippedSourceKeys),
            importAll: importAll,
          ),
        );
        if (commits.length == 1) {
          return _summary(
            outcome: FlomoImportOutcome.partial,
            imported: 1,
            failed: 1,
            warnings: <FlomoImportIssue>[
              const FlomoImportIssue('乙：缺图', sourceKey: 'key-1'),
            ],
          );
        }
        return _summary(imported: 1);
      },
      saveImportHistory: (String source, int count, String format) async {
        history.add((source: source, count: count, format: format));
      },
    );

    await _chooseFolder(tester);
    await _waitFor(tester, find.text('已准备的导入副本'));
    await _tapText(tester, '开始导入');
    await _waitFor(tester, find.text('部分完成'));

    await _tapText(tester, '重试失败的笔记');
    await _waitFor(tester, find.text('导入完成'));

    expect(service.refreshCalls, 1);
    expect(commits, hasLength(2));
    expect(commits.last.keys, <String>['key-1']);
    // 重试计划指向刷新后的快照，附件按新根目录解析。
    expect(commits.last.htmlPath, p.join(refreshed.path, 'flomo.html'));
    // 首轮成功的那条不再进计划，也不会重复记历史。
    expect(history.map((call) => call.count).toList(), <int>[1, 1]);
    expect(find.text('导入完成'), findsOneWidget);
  });

  testWidgets('D-07 刷新后 HTML 内容改变：停止自动重试并提示重新预览', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final snapshot = exportTree('snapshot-1');
    final changed = exportTree(
      'snapshot-2',
      html: '<html>导出内容被改过</html>',
    );
    final service = _FakeDirectoryService(snapshot)..refreshedRoot = changed;
    final commits = <_CommitCall>[];

    await _pumpScreen(
      tester,
      provider: provider,
      directoryService: service,
      prepare: (File file, FlomoImportOptions options) async => _plan(
        htmlPath: file.path,
        drafts: <FlomoImportDraft>[_draft(0), _draft(1)],
      ),
      commit: (
        FlomoImportPlan plan, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        commits.add(
          (
            planId: plan.planId,
            htmlPath: plan.htmlPath,
            keys: plan.drafts.map((draft) => draft.sourceKey).toList(),
            skipped: Set<String>.of(skippedSourceKeys),
            importAll: importAll,
          ),
        );
        return _summary(
          outcome: FlomoImportOutcome.partial,
          imported: 1,
          failed: 1,
          warnings: <FlomoImportIssue>[
            const FlomoImportIssue('乙：缺图', sourceKey: 'key-1'),
          ],
        );
      },
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _chooseFolder(tester);
    await _waitFor(tester, find.text('已准备的导入副本'));
    await _tapText(tester, '开始导入');
    await _waitFor(tester, find.text('部分完成'));

    await _tapText(tester, '重试失败的笔记');
    await _waitFor(tester, find.textContaining('源 HTML 内容已变化'));

    expect(commits, hasLength(1));
    expect(find.text('重试失败的笔记'), findsNothing);
  });

  testWidgets('D-08 刷新失败：保留重试入口，不提交', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final snapshot = exportTree('snapshot-1');
    final service = _FakeDirectoryService(snapshot)
      ..refreshFailure = const FlomoDirectoryException(
        FlomoDirectoryFailure.read,
        '读取被中断',
      );
    final commits = <_CommitCall>[];

    await _pumpScreen(
      tester,
      provider: provider,
      directoryService: service,
      prepare: (File file, FlomoImportOptions options) async => _plan(
        htmlPath: file.path,
        drafts: <FlomoImportDraft>[_draft(0), _draft(1)],
      ),
      commit: (
        FlomoImportPlan plan, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        commits.add(
          (
            planId: plan.planId,
            htmlPath: plan.htmlPath,
            keys: plan.drafts.map((draft) => draft.sourceKey).toList(),
            skipped: Set<String>.of(skippedSourceKeys),
            importAll: importAll,
          ),
        );
        return _summary(
          outcome: FlomoImportOutcome.partial,
          imported: 1,
          failed: 1,
          warnings: <FlomoImportIssue>[
            const FlomoImportIssue('乙：缺图', sourceKey: 'key-1'),
          ],
        );
      },
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _chooseFolder(tester);
    await _waitFor(tester, find.text('已准备的导入副本'));
    await _tapText(tester, '开始导入');
    await _waitFor(tester, find.text('部分完成'));

    await _tapText(tester, '重试失败的笔记');
    await _waitFor(tester, find.textContaining('刷新来源快照失败'));

    expect(commits, hasLength(1));
    // 刷新失败不是「源不可信」：修好目录后还能再试。
    expect(find.text('重试失败的笔记'), findsOneWidget);
  });

  testWidgets('D-09 清空来源与离开页面都会释放会话', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final export = exportTree('export');
    final service = _FakeDirectoryService(export);

    await _pumpScreen(
      tester,
      provider: provider,
      directoryService: service,
      prepare: (File file, FlomoImportOptions options) async =>
          _plan(htmlPath: file.path, drafts: <FlomoImportDraft>[_draft(0)]),
      commit: (
        FlomoImportPlan plan, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async =>
          _summary(imported: 1),
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _chooseFolder(tester);
    await _waitFor(tester, find.text('已准备的导入副本'));

    await tester.tap(find.byIcon(Icons.close));
    await _waitUntil(tester, () => service.released.isNotEmpty);
    await _waitFor(tester, find.text('选择 Flomo 导出文件夹'));

    expect(service.released, <String>['session-1']);

    // 再选一次并直接销毁页面：会话同样要释放，且迟到的预览不报错。
    await _chooseFolder(tester);
    await _waitUntil(tester, () => service.pickCalls == 2);
    await _waitFor(tester, find.text('已准备的导入副本'));
    await tester.pumpWidget(const SizedBox());
    await _waitUntil(tester, () => service.released.length >= 2);

    expect(service.released, <String>['session-1', 'session-1']);
  });

  testWidgets('D-10 连点只发起一次选择；销毁后迟到的选择立即释放', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final export = exportTree('export');
    final service = _FakeDirectoryService(export);
    final completer = Completer<FlomoDirectoryPick?>();
    service.pendingPick = completer;

    await _pumpScreen(
      tester,
      provider: provider,
      directoryService: service,
      prepare: (File file, FlomoImportOptions options) async =>
          _plan(htmlPath: file.path, drafts: <FlomoImportDraft>[_draft(0)]),
      commit: (
        FlomoImportPlan plan, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async =>
          _summary(imported: 1),
      saveImportHistory: (String source, int count, String format) async {},
    );

    // 复制还没结束时按钮仍可点，但入口必须挡住重复请求。
    await tester.tap(find.text('选择 Flomo 导出文件夹'));
    await _waitFor(tester, find.text('正在准备导入副本…'));
    await tester.tap(find.text('选择 Flomo 导出文件夹'));
    await tester.pump();

    expect(service.pickCalls, 1);

    await tester.pumpWidget(const SizedBox());
    completer.complete(
      FlomoDirectoryPick(
        sessionId: 'session-late',
        localRootPath: export.path,
      ),
    );
    await _waitUntil(tester, () => service.released.contains('session-late'));

    expect(service.released, contains('session-late'));
  });

  testWidgets('D-11 导入期间系统返回被阻止，快照不提前释放', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final export = exportTree('lifecycle-pop');
    final service = _FakeDirectoryService(export);
    final pending = Completer<FlomoImportSummary>();
    var commitStarted = false;

    await _pumpScreen(
      tester,
      provider: provider,
      directoryService: service,
      prepare: (File file, FlomoImportOptions options) async =>
          _plan(htmlPath: file.path, drafts: <FlomoImportDraft>[_draft(0)]),
      commit: (
        FlomoImportPlan plan, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) {
        commitStarted = true;
        return pending.future;
      },
      saveImportHistory: (String source, int count, String format) async {},
    );

    // 把页面再压一层路由，这样「返回」能真实触发转场与 dispose。
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    final screen = tester.widget<FlomoImportScreen>(
      find.byType(FlomoImportScreen),
    );
    unawaited(
      navigator.push<void>(
        MaterialPageRoute<void>(builder: (_) => screen),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await _settle(tester);

    await _chooseFolder(tester);
    await _waitFor(tester, find.text('已准备的导入副本'));
    await _tapText(tester, '开始导入');
    await _waitUntil(tester, () => commitStarted);

    // Flutter 的 maybePop 在被 PopScope 拦下时也返回 true（表示「已处理」），
    // 所以判断依据是页面还在、快照没释放，而不是返回值。
    await navigator.maybePop();
    await _settle(tester);

    expect(find.byType(FlomoImportScreen), findsOneWidget);
    final context = tester.element(find.byType(FlomoImportScreen));
    expect(ModalRoute.of(context)!.isCurrent, isTrue, reason: '导入进行中不允许离开页面');
    expect(service.released, isEmpty, reason: 'commit 仍在读快照时不得释放');
    expect(find.textContaining('导入进行中'), findsOneWidget);

    pending.complete(_summary(imported: 1));
    await _waitFor(tester, find.text('导入完成'));
    expect(service.released, isEmpty);

    // 导入结束后返回应该照旧可用，并在离开时释放一次。
    await navigator.maybePop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await _settle(tester);

    // 推入的那层已返回：连离屏计数在内只剩首页这一份。
    expect(
      find.byType(FlomoImportScreen, skipOffstage: false),
      findsOneWidget,
    );
    expect(service.released, <String>['session-1']);
  });

  testWidgets('D-12 页面被强制销毁后，commit 仍能读完来源，结束只释放一次', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final export = exportTree('lifecycle-dispose');
    final service = _FakeDirectoryService(export);
    final gate = Completer<void>();
    final releaseWhileReading = <String>[];
    String? readAttachment;

    await _pumpScreen(
      tester,
      provider: provider,
      directoryService: service,
      prepare: (File file, FlomoImportOptions options) async =>
          _plan(htmlPath: file.path, drafts: <FlomoImportDraft>[_draft(0)]),
      commit: (
        FlomoImportPlan plan, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        await gate.future;
        final htmlPath = plan.htmlPath!;
        readAttachment = await File(
          p.join(p.dirname(htmlPath), 'file', 'a.jpg'),
        ).readAsString();
        releaseWhileReading.addAll(service.released);
        return _summary(imported: 1);
      },
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _chooseFolder(tester);
    await _waitFor(tester, find.text('已准备的导入副本'));
    await _tapText(tester, '开始导入');
    await _settle(tester);

    // 外部导航直接换根：页面销毁，但在途 commit 还没读完附件。
    await tester.pumpWidget(const SizedBox());
    await _settle(tester);
    expect(service.released, isEmpty, reason: '销毁时仍有人在读快照，不能立刻删');

    gate.complete();
    await _waitUntil(tester, () => readAttachment != null);
    await _waitUntil(tester, () => service.released.isNotEmpty);

    expect(readAttachment, 'jpg-a', reason: '附件必须在快照有效期内读完');
    expect(releaseWhileReading, isEmpty);
    expect(service.released, <String>['session-1'], reason: '结束后只释放一次');
  });

  testWidgets('D-13 预览期间清空来源：快照等到预览结束才释放', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final export = exportTree('lifecycle-preview');
    final service = _FakeDirectoryService(export);
    final prepareGate = Completer<FlomoImportPlan>();
    var prepareStarted = false;

    await _pumpScreen(
      tester,
      provider: provider,
      directoryService: service,
      prepare: (File file, FlomoImportOptions options) {
        prepareStarted = true;
        return prepareGate.future;
      },
      commit: (
        FlomoImportPlan plan, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async =>
          _summary(imported: 1),
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _chooseFolder(tester);
    await _waitUntil(tester, () => prepareStarted);

    // 预览还在读 HTML 时清空来源：不能立刻删掉手里的快照。
    await tester.tap(find.byIcon(Icons.close));
    await _settle(tester);

    expect(service.released, isEmpty);

    prepareGate.complete(
      _plan(
        htmlPath: p.join(export.path, 'flomo.html'),
        drafts: <FlomoImportDraft>[_draft(0)],
      ),
    );
    await _waitUntil(tester, () => service.released.isNotEmpty);
    await _settle(tester);

    expect(service.released, <String>['session-1']);
    // 迟到的预览结果不会把来源重新挂回页面。
    expect(find.text('已准备的导入副本'), findsNothing);
  });

  testWidgets('D-14 授权失效：停止自动重试并提示重新授权', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final snapshot = exportTree('permission-snapshot');
    final service = _FakeDirectoryService(snapshot)
      ..refreshFailure = const FlomoDirectoryException(
        FlomoDirectoryFailure.permission,
        '授权已回收',
      );
    final commits = <_CommitCall>[];

    await _pumpScreen(
      tester,
      provider: provider,
      directoryService: service,
      prepare: (File file, FlomoImportOptions options) async => _plan(
        htmlPath: file.path,
        drafts: <FlomoImportDraft>[_draft(0), _draft(1)],
      ),
      commit: (
        FlomoImportPlan plan, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        commits.add(
          (
            planId: plan.planId,
            htmlPath: plan.htmlPath,
            keys: plan.drafts.map((draft) => draft.sourceKey).toList(),
            skipped: Set<String>.of(skippedSourceKeys),
            importAll: importAll,
          ),
        );
        return _summary(
          outcome: FlomoImportOutcome.partial,
          imported: 1,
          failed: 1,
          warnings: <FlomoImportIssue>[
            const FlomoImportIssue('乙：缺图', sourceKey: 'key-1'),
          ],
        );
      },
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _chooseFolder(tester);
    await _waitFor(tester, find.text('已准备的导入副本'));
    await _tapText(tester, '开始导入');
    await _waitFor(tester, find.text('部分完成'));

    await _tapText(tester, '重试失败的笔记');
    await _waitFor(tester, find.textContaining('授权已失效'));

    expect(commits, hasLength(1), reason: '授权失效后不得再提交');
    expect(find.text('重试失败的笔记'), findsNothing);
  });

  testWidgets('D-15 选择目录时授权失效：提示重新授权，不残留来源', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final export = exportTree('pick-permission');
    final service = _FakeDirectoryService(export)
      ..pickFailure = const FlomoDirectoryException(
        FlomoDirectoryFailure.permission,
        'SecurityException: 没有读权限',
      );

    await _pumpScreen(
      tester,
      provider: provider,
      directoryService: service,
      prepare: (File file, FlomoImportOptions options) async =>
          _plan(htmlPath: file.path, drafts: <FlomoImportDraft>[_draft(0)]),
      commit: (
        FlomoImportPlan plan, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async =>
          _summary(imported: 1),
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _chooseFolder(tester);
    await _waitFor(tester, find.textContaining('授权已失效'));

    expect(find.text('选择 Flomo 导出文件夹'), findsOneWidget);
    expect(find.text('已准备的导入副本'), findsNothing);
  });
}
