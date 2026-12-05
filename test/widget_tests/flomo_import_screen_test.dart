// ============================================================
// FLOMO-03 · 「Flomo 笔记导入」页面
//
// 页面只负责来源、选项、重复决策和结果展示；解析/查重/落库由注入的
// prepare/commit 回调承担。这里用假回调验证界面契约，真实服务在
// FLOMO-04 联调时接入（见 build/flomo-03-progress.md）。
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
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/flomo_import_service.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 页面在确有新增时会刷新首页；测试里不读库，只记次数。
class _PassiveProvider extends AppProvider {
  int refreshCount = 0;

  @override
  Future<void> refreshLoadedNotesWindow() async {
    refreshCount += 1;
  }
}

typedef _PrepareCall = ({String path, FlomoImportOptions options});
typedef _CommitCall = ({String planId, Set<String> skipped, bool importAll});
typedef _HistoryCall = ({String source, int count, String format});

void _recordCommit(
  List<_CommitCall> log,
  FlomoImportPlan plan,
  Set<String> skipped,
  bool importAll,
) {
  final call = (
    planId: plan.planId,
    skipped: Set<String>.of(skipped),
    importAll: importAll,
  );
  log.add(call);
}

FlomoImportDraft _draft(
  int index, {
  String? content,
  List<String> tags = const <String>[],
  List<String> images = const <String>[],
  DateTime? createdAt,
}) {
  return FlomoImportDraft(
    sourceKey: 'key-$index',
    content: content ?? '第 $index 条笔记',
    tags: tags,
    createdAt: createdAt,
    imagePaths: images,
  );
}

FlomoImportPlan _plan({
  String planId = 'plan-1',
  List<FlomoImportDraft> drafts = const <FlomoImportDraft>[],
  List<FlomoDuplicateCandidate> duplicates = const <FlomoDuplicateCandidate>[],
  List<FlomoImportIssue> warnings = const <FlomoImportIssue>[],
  FlomoImportOptions options = const FlomoImportOptions(),
}) {
  return FlomoImportPlan(
    planId: planId,
    drafts: drafts,
    duplicates: duplicates,
    warnings: warnings,
    options: options,
    htmlPath: '/tmp/flomo.html',
  );
}

FlomoImportSummary _summary({
  FlomoImportOutcome outcome = FlomoImportOutcome.completed,
  int imported = 0,
  int skipped = 0,
  int failed = 0,
  int savedImages = 0,
  int missingImages = 0,
  List<FlomoImportIssue> warnings = const <FlomoImportIssue>[],
}) {
  return FlomoImportSummary(
    outcome: outcome,
    importedNotes: imported,
    skippedDuplicates: skipped,
    failedNotes: failed,
    savedImages: savedImages,
    missingImages: missingImages,
    warnings: warnings,
  );
}

/// 让真实文件 IO 与界面异步链都有推进机会，同时避免等待持续动画。
Future<void> _flush(WidgetTester tester) async {
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 20)),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 60));
}

Future<void> _pumpScreen(
  WidgetTester tester, {
  required _PassiveProvider provider,
  FlomoImportService? service,
  FlomoPrepareCallback? prepare,
  FlomoCommitCallback? commit,
  FlomoFilePickerCallback? pickHtmlFile,
  FlomoDirectoryPickerCallback? pickExportDirectory,
  FlomoImportHistoryWriter? saveImportHistory,
  FlomoCacheRootResolver? resolveCacheRoot,
  Locale locale = const Locale('zh'),
}) async {
  tester.view.physicalSize = const Size(1080, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>.value(
      value: provider,
      child: MaterialApp(
        locale: locale,
        supportedLocales: const <Locale>[Locale('zh'), Locale('en')],
        // 展开的 delegates 不是编译期常量，这个列表没法写成 const。
        // ignore: prefer_const_literals_to_create_immutables
        localizationsDelegates: <LocalizationsDelegate<dynamic>>[
          AppLocalizationsSimple.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: FlomoImportScreen(
          service: service,
          prepare: prepare,
          commit: commit,
          pickHtmlFile: pickHtmlFile,
          pickExportDirectory: pickExportDirectory,
          saveImportHistory: saveImportHistory,
          // 默认不碰 path_provider 平台通道：测试里的真实通道在满负载时会拖慢
          // 「选完文件→出预览」的时序。需要缓存副本场景的用例自己传 resolver。
          resolveCacheRoot: resolveCacheRoot ?? () async => null,
        ),
      ),
    ),
  );
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  // 真实服务的文件/数据库 IO 会拖慢「操作 → 出结果」的时序，而 pumpAndSettle
  // 用的是假时钟，先跑满超时就会误判。这里按真实时间推进，直到连续三拍既没有
  // 待处理帧、也没有在跑的动画。
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  var idleRounds = 0;
  while (idleRounds < 3 && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    final busy = tester.binding.hasScheduledFrame ||
        tester.binding.transientCallbackCount > 0;
    idleRounds = busy ? 0 : idleRounds + 1;
  }
}

Future<void> _tapText(WidgetTester tester, String text) async {
  final finder = find.text(text);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _pickHtmlFile(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(TextButton, '选择HTML文件'));
  await _flush(tester);
  await _settle(tester);
}

void main() {
  late Directory tempDir;
  late String htmlPath;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('flomo_screen_ui');
    htmlPath = p.join(tempDir.path, 'flomo.html');
    await File(htmlPath).writeAsString('<html><body></body></html>');
  });

  tearDown(() async {
    try {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    } on Object catch (error) {
      debugPrint('清理临时目录失败: $error');
    }
  });

  testWidgets('真实服务：全部导入部分缺图后只重试失败记录', (tester) async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final db = (await tester.runAsync(
      () => databaseFactory.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          singleInstance: false,
          onCreate: (db, version) => DatabaseService.createSchema(db),
          version: DatabaseService.schemaVersion,
        ),
      ),
    ))!;
    DatabaseService.debugOverrideDatabase(db);
    addTearDown(() async {
      DatabaseService.debugOverrideDatabase(null);
      await db.close();
    });
    final images = Directory(p.join(tempDir.path, 'images'))..createSync();
    final sourceImages = Directory(p.join(tempDir.path, 'file'))..createSync();
    File(p.join(sourceImages.path, 'a.jpg')).writeAsBytesSync([1, 2, 3]);
    File(htmlPath).writeAsStringSync(
      '<div class="memo"><div class="time">2026-12-04 10:00:00</div>'
      '<div class="content"><p>甲 <strong>正文</strong></p></div>'
      '<div class="files"><img src="file/a.jpg"></div></div>'
      '<div class="memo"><div class="time">2026-12-04 11:00:00</div>'
      '<div class="content"><p>乙正文</p></div>'
      '<div class="files"><img src="file/b.jpg"></div></div>',
    );
    final database = DatabaseService();
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);
    final history = <int>[];
    await _pumpScreen(
      tester,
      provider: provider,
      service: FlomoImportService(
        database: database,
        imagesDirectoryProvider: () async => images,
      ),
      pickHtmlFile: () async => htmlPath,
      saveImportHistory: (source, count, format) async {
        history.add(count);
      },
    );
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(TextButton, '选择HTML文件'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await _settle(tester);
    await _tapText(tester, '全部导入');
    await tester.runAsync(() async {
      await _tapText(tester, '开始导入');
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    for (var i = 0; i < 20; i++) {
      await _flush(tester);
    }
    await _settle(tester);
    final first = (await tester.runAsync(database.getNotes))!;
    expect(first, hasLength(1));
    expect(first.single.content, contains('甲 **正文**'));
    expect(find.text('重试失败的笔记'), findsOneWidget);
    File(p.join(sourceImages.path, 'b.jpg')).writeAsBytesSync([4, 5, 6]);
    await tester.runAsync(() async {
      await _tapText(tester, '重试失败的笔记');
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    for (var i = 0; i < 20; i++) {
      await _flush(tester);
    }
    await _settle(tester);
    final notes = (await tester.runAsync(database.getNotes))!;
    expect(notes, hasLength(2));
    expect(notes.where((note) => note.id == first.single.id), hasLength(1));
    expect(
      notes.every((note) => note.content.contains('images/flomo_')),
      isTrue,
    );
    expect(images.listSync(), hasLength(2));
    expect(history, [1, 1]);
    expect(provider.refreshCount, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('C-01 自动跳过：按 sourceKey 提交整组重复决策', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final plan = _plan(
      drafts: <FlomoImportDraft>[_draft(0), _draft(1), _draft(2)],
      duplicates: <FlomoDuplicateCandidate>[
        const FlomoDuplicateCandidate(
          sourceKey: 'key-0',
          existingNoteId: 'note-0',
          kind: FlomoDuplicateKind.exact,
        ),
        const FlomoDuplicateCandidate(
          sourceKey: 'key-1',
          existingNoteId: 'note-1',
          kind: FlomoDuplicateKind.contentOnly,
        ),
      ],
    );
    final prepares = <_PrepareCall>[];
    final commits = <_CommitCall>[];
    final history = <_HistoryCall>[];

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) async {
        prepares.add((path: file.path, options: options));
        return plan;
      },
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        _recordCommit(commits, committed, skippedSourceKeys, importAll);
        return _summary(imported: 1, skipped: 2);
      },
      pickHtmlFile: () async => htmlPath,
      saveImportHistory: (String source, int count, String format) async {
        history.add((source: source, count: count, format: format));
      },
    );

    await _pickHtmlFile(tester);
    expect(prepares.single.path, htmlPath);
    expect(find.text('共 3 条可导入笔记'), findsOneWidget);

    await _tapText(tester, '自动跳过');
    await _tapText(tester, '开始导入');
    await _settle(tester);

    expect(commits.single.skipped, <String>{'key-0', 'key-1'});
    expect(commits.single.importAll, isFalse);
    expect(find.text('导入完成'), findsOneWidget);
    expect(history.single.count, 1);
    expect(provider.refreshCount, 1);
  });

  testWidgets('C-02 询问我：取消勾选的按 sourceKey 跳过', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final plan = _plan(
      drafts: <FlomoImportDraft>[
        _draft(0, content: '笔记甲'),
        _draft(1, content: '笔记乙'),
      ],
      duplicates: <FlomoDuplicateCandidate>[
        const FlomoDuplicateCandidate(
          sourceKey: 'key-0',
          existingNoteId: 'note-0',
          kind: FlomoDuplicateKind.exact,
        ),
        const FlomoDuplicateCandidate(
          sourceKey: 'key-1',
          existingNoteId: 'note-1',
          kind: FlomoDuplicateKind.contentOnly,
        ),
      ],
    );
    final commits = <_CommitCall>[];

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) async => plan,
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        _recordCommit(commits, committed, skippedSourceKeys, importAll);
        return _summary(imported: 1, skipped: 1);
      },
      pickHtmlFile: () async => htmlPath,
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _pickHtmlFile(tester);
    await _tapText(tester, '开始导入');
    expect(find.text('发现重复笔记'), findsOneWidget);

    // 取消第二条的勾选，它应作为跳过项传回给服务。
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text('笔记乙'),
      ),
    );
    await tester.pump();
    await _tapText(tester, '导入选中（1）');
    await _settle(tester);

    expect(commits.single.skipped, <String>{'key-1'});
    expect(commits.single.importAll, isFalse);
  });

  testWidgets('C-03 全部导入：不跳过并显式 importAll', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final plan = _plan(
      drafts: <FlomoImportDraft>[_draft(0)],
      duplicates: <FlomoDuplicateCandidate>[
        const FlomoDuplicateCandidate(
          sourceKey: 'key-0',
          existingNoteId: 'note-0',
          kind: FlomoDuplicateKind.exact,
        ),
      ],
    );
    final commits = <_CommitCall>[];

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) async => plan,
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        _recordCommit(commits, committed, skippedSourceKeys, importAll);
        return _summary(imported: 1);
      },
      pickHtmlFile: () async => htmlPath,
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _pickHtmlFile(tester);
    await _tapText(tester, '全部导入');
    await _tapText(tester, '开始导入');
    await _settle(tester);

    expect(commits.single.skipped, isEmpty);
    expect(commits.single.importAll, isTrue);
    expect(provider.refreshCount, 1);
  });

  testWidgets('C-04 部分失败：分别显示新增、跳过、失败与缺图，并保留重试', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final plan = _plan(
      drafts: <FlomoImportDraft>[
        _draft(0),
        _draft(1),
        _draft(2),
        _draft(3),
      ],
      duplicates: <FlomoDuplicateCandidate>[
        const FlomoDuplicateCandidate(
          sourceKey: 'key-0',
          existingNoteId: 'note-0',
          kind: FlomoDuplicateKind.exact,
        ),
      ],
    );
    final history = <_HistoryCall>[];

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) async => plan,
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        return _summary(
          outcome: FlomoImportOutcome.partial,
          imported: 2,
          skipped: 1,
          failed: 1,
          savedImages: 3,
          missingImages: 2,
          warnings: <FlomoImportIssue>[
            const FlomoImportIssue('第 4 条：附件缺失，整条跳过', sourceKey: 'key-3'),
          ],
        );
      },
      pickHtmlFile: () async => htmlPath,
      saveImportHistory: (String source, int count, String format) async {
        history.add((source: source, count: count, format: format));
      },
    );

    await _pickHtmlFile(tester);
    await _tapText(tester, '自动跳过');
    await _tapText(tester, '开始导入');
    await _settle(tester);

    expect(find.text('部分完成'), findsOneWidget);
    expect(find.text('新增 2 条'), findsOneWidget);
    expect(find.text('跳过重复 1 条'), findsOneWidget);
    expect(find.text('失败 1 条'), findsOneWidget);
    expect(find.text('保存图片 3 张'), findsOneWidget);
    expect(find.text('缺图 2 张'), findsOneWidget);
    expect(find.text('失败详情'), findsOneWidget);
    expect(find.textContaining('第 4 条：附件缺失'), findsOneWidget);
    expect(find.text('重试失败的笔记'), findsOneWidget);
    expect(history.single.count, 2);
    expect(provider.refreshCount, 1);
  });

  testWidgets('C-05 完全失败：抛出异常时显示失败与重试，不刷新不记历史', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final plan = _plan(drafts: <FlomoImportDraft>[_draft(0)]);
    final history = <_HistoryCall>[];

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) async => plan,
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        throw Exception('数据库写入失败：磁盘空间不足');
      },
      pickHtmlFile: () async => htmlPath,
      saveImportHistory: (String source, int count, String format) async {
        history.add((source: source, count: count, format: format));
      },
    );

    await _pickHtmlFile(tester);
    await _tapText(tester, '开始导入');
    await _settle(tester);

    expect(find.text('导入失败'), findsOneWidget);
    expect(find.textContaining('数据库写入失败'), findsOneWidget);
    expect(find.text('重试失败的笔记'), findsOneWidget);
    expect(history, isEmpty);
    expect(provider.refreshCount, 0);
  });

  testWidgets('C-06 全部重复：显示无新增，不刷新也不记历史', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final plan = _plan(
      drafts: <FlomoImportDraft>[_draft(0)],
      duplicates: <FlomoDuplicateCandidate>[
        const FlomoDuplicateCandidate(
          sourceKey: 'key-0',
          existingNoteId: 'note-0',
          kind: FlomoDuplicateKind.exact,
        ),
      ],
    );
    final history = <_HistoryCall>[];

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) async => plan,
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        return _summary(skipped: 1);
      },
      pickHtmlFile: () async => htmlPath,
      saveImportHistory: (String source, int count, String format) async {
        history.add((source: source, count: count, format: format));
      },
    );

    await _pickHtmlFile(tester);
    await _tapText(tester, '自动跳过');
    await _tapText(tester, '开始导入');
    await _settle(tester);

    expect(find.text('没有新增笔记'), findsOneWidget);
    expect(find.textContaining('已跳过 1 条'), findsOneWidget);
    expect(find.text('重试失败的笔记'), findsNothing);
    expect(history, isEmpty);
    expect(provider.refreshCount, 0);
  });

  testWidgets('C-07 缺图只统计本次尝试导入的记录', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final plan = _plan(
      drafts: <FlomoImportDraft>[
        _draft(0, images: const <String>['file/a.jpg']),
        _draft(1),
        _draft(2),
        _draft(3),
      ],
      duplicates: <FlomoDuplicateCandidate>[
        const FlomoDuplicateCandidate(
          sourceKey: 'key-1',
          existingNoteId: 'note-1',
          kind: FlomoDuplicateKind.exact,
        ),
        const FlomoDuplicateCandidate(
          sourceKey: 'key-2',
          existingNoteId: 'note-2',
          kind: FlomoDuplicateKind.exact,
        ),
        const FlomoDuplicateCandidate(
          sourceKey: 'key-3',
          existingNoteId: 'note-3',
          kind: FlomoDuplicateKind.exact,
        ),
      ],
    );
    final history = <_HistoryCall>[];

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) async => plan,
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        return _summary(imported: 1, skipped: 3, missingImages: 2);
      },
      pickHtmlFile: () async => htmlPath,
      saveImportHistory: (String source, int count, String format) async {
        history.add((source: source, count: count, format: format));
      },
    );

    await _pickHtmlFile(tester);
    await _tapText(tester, '自动跳过');
    await _tapText(tester, '开始导入');
    await _settle(tester);

    expect(find.text('缺图 2 张'), findsOneWidget);
    expect(find.textContaining('缺图只统计本次实际导入的笔记'), findsOneWidget);
    expect(history.single.count, 1);
    expect(provider.refreshCount, 1);
  });

  testWidgets('C-08 换文件迟到：旧预览不覆盖新选择', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final oldPath = p.join(tempDir.path, 'old.html');
    final newPath = p.join(tempDir.path, 'new.html');
    File(oldPath).writeAsStringSync('<html>old</html>');
    File(newPath).writeAsStringSync('<html>new</html>');

    final oldCompleter = Completer<FlomoImportPlan>();
    final prepares = <_PrepareCall>[];
    final commits = <_CommitCall>[];
    var nextPick = oldPath;

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) {
        prepares.add((path: file.path, options: options));
        if (file.path.endsWith('old.html')) {
          return oldCompleter.future;
        }
        return Future<FlomoImportPlan>.value(
          _plan(
            planId: 'plan-new',
            drafts: <FlomoImportDraft>[_draft(0, content: '新文件内容')],
          ),
        );
      },
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        _recordCommit(commits, committed, skippedSourceKeys, importAll);
        return _summary(imported: 1);
      },
      pickHtmlFile: () async => nextPick,
      saveImportHistory: (String source, int count, String format) async {},
    );

    await tester.tap(find.widgetWithText(TextButton, '选择HTML文件'));
    await _flush(tester);
    expect(find.text('正在解析并检查重复…'), findsOneWidget);

    nextPick = newPath;
    await tester.tap(find.widgetWithText(TextButton, '更换文件'));
    await _flush(tester);
    await _settle(tester);
    expect(find.textContaining('新文件内容'), findsOneWidget);

    // 迟到的旧结果不得覆盖新预览。
    oldCompleter.complete(
      _plan(
        planId: 'plan-old',
        drafts: <FlomoImportDraft>[_draft(9, content: '旧预览内容')],
      ),
    );
    await tester.pump();
    await _settle(tester);

    expect(find.textContaining('旧预览内容'), findsNothing);
    expect(find.textContaining('新文件内容'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await _tapText(tester, '开始导入');
    await _settle(tester);
    expect(commits.single.planId, 'plan-new');
  });

  testWidgets('C-09 修改选项重新预览，并带上新选项', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final prepares = <_PrepareCall>[];

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) async {
        prepares.add((path: file.path, options: options));
        return _plan(
          planId: 'plan-images-${options.importImages}',
          drafts: options.importImages
              ? <FlomoImportDraft>[_draft(0), _draft(1)]
              : <FlomoImportDraft>[],
        );
      },
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        return _summary();
      },
      pickHtmlFile: () async => htmlPath,
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _pickHtmlFile(tester);
    expect(prepares.length, 1);
    expect(find.text('共 2 条可导入笔记'), findsOneWidget);

    final imageSwitch = find.byType(Switch).at(2);
    await tester.ensureVisible(imageSwitch);
    await tester.tap(imageSwitch);
    await _settle(tester);

    expect(prepares.length, 2);
    expect(prepares.last.options.importImages, isFalse);
    expect(find.text('共 0 条可导入笔记'), findsOneWidget);
    expect(find.text('文件中没有找到有效的笔记内容'), findsWidgets);
  });

  testWidgets('C-10 连续点击只提交一次', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final commitCompleter = Completer<FlomoImportSummary>();
    var commitCount = 0;

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) async =>
          _plan(drafts: <FlomoImportDraft>[_draft(0)]),
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) {
        commitCount += 1;
        return commitCompleter.future;
      },
      pickHtmlFile: () async => htmlPath,
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _pickHtmlFile(tester);
    final button = find.byType(ElevatedButton).first;
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
    // 第二次点击落在仍在处理的按钮上，必须被吞掉。
    await tester.tap(button, warnIfMissed: false);
    await tester.pump();

    expect(commitCount, 1);
    commitCompleter.complete(_summary(imported: 1));
    await _settle(tester);
    expect(commitCount, 1);
  });

  testWidgets('C-11 询问中取消：不提交，回到可再次导入的状态', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final plan = _plan(
      drafts: <FlomoImportDraft>[_draft(0)],
      duplicates: <FlomoDuplicateCandidate>[
        const FlomoDuplicateCandidate(
          sourceKey: 'key-0',
          existingNoteId: 'note-0',
          kind: FlomoDuplicateKind.exact,
        ),
      ],
    );
    var commitCount = 0;

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) async => plan,
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        commitCount += 1;
        return _summary(imported: 1);
      },
      pickHtmlFile: () async => htmlPath,
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _pickHtmlFile(tester);
    await _tapText(tester, '开始导入');
    expect(find.text('发现重复笔记'), findsOneWidget);

    // 点击遮罩关闭对话框 = 取消本次导入。
    await tester.tapAt(const Offset(6, 6));
    await _settle(tester);

    expect(commitCount, 0);
    expect(find.text('发现重复笔记'), findsNothing);
    expect(find.text('已取消导入'), findsOneWidget);
    expect(find.byType(ElevatedButton), findsWidgets);
  });

  testWidgets('C-12 页面销毁后迟到的预览响应不报错', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final completer = Completer<FlomoImportPlan>();

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) => completer.future,
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        return _summary(imported: 1);
      },
      pickHtmlFile: () async => htmlPath,
      saveImportHistory: (String source, int count, String format) async {},
    );

    await tester.tap(find.widgetWithText(TextButton, '选择HTML文件'));
    await _flush(tester);
    expect(find.text('正在解析并检查重复…'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    completer.complete(_plan(drafts: <FlomoImportDraft>[_draft(0)]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
  });

  testWidgets('C-13 预览失败：清理旧计划并完整显示长错误', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    var prepareCount = 0;
    final longError = 'HTML 结构无法识别：${'x' * 200}';

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) async {
        prepareCount += 1;
        if (prepareCount == 1) {
          return _plan(drafts: <FlomoImportDraft>[_draft(0, content: '旧计划内容')]);
        }
        throw Exception(longError);
      },
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        return _summary(imported: 1);
      },
      pickHtmlFile: () async => htmlPath,
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _pickHtmlFile(tester);
    expect(find.textContaining('旧计划内容'), findsOneWidget);

    await tester.tap(find.byType(Switch).first);
    await _settle(tester);

    expect(find.textContaining('HTML 结构无法识别'), findsOneWidget);
    expect(find.textContaining('旧计划内容'), findsNothing);
    // 旧计划已清理：按钮仍在原位但不可提交。
    final importButton = tester.widget<ElevatedButton>(
      find.widgetWithText(ElevatedButton, '开始导入'),
    );
    expect(importButton.onPressed, isNull);
    expect(find.text('重新预览'), findsOneWidget);
  });

  testWidgets('C-14 英文界面：结果文案随语言切换', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    await _pumpScreen(
      tester,
      provider: provider,
      locale: const Locale('en'),
      prepare: (File file, FlomoImportOptions options) async =>
          _plan(drafts: <FlomoImportDraft>[_draft(0)]),
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        return _summary(imported: 1, missingImages: 1);
      },
      pickHtmlFile: () async => htmlPath,
      saveImportHistory: (String source, int count, String format) async {},
    );

    await tester.tap(find.widgetWithText(TextButton, 'Select HTML File'));
    await _flush(tester);
    await _settle(tester);
    await _tapText(tester, 'Start Import');
    await _settle(tester);

    expect(find.text('Import completed'), findsOneWidget);
    expect(find.text('1 added'), findsOneWidget);
    expect(find.text('1 images missing'), findsOneWidget);
  });

  testWidgets('C-15 递归目录多个 HTML 时必须显式选择', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final exportDir = p.join(tempDir.path, 'export');
    final subDir = p.join(exportDir, 'sub');
    Directory(subDir).createSync(recursive: true);
    final first = p.join(exportDir, 'a.html');
    final second = p.join(subDir, 'b.html');
    File(first).writeAsStringSync('<html>a</html>');
    File(second).writeAsStringSync('<html>b</html>');

    final prepares = <_PrepareCall>[];

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) async {
        prepares.add((path: file.path, options: options));
        return _plan(drafts: <FlomoImportDraft>[_draft(0)]);
      },
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        return _summary(imported: 1);
      },
      pickExportDirectory: () async => exportDir,
      saveImportHistory: (String source, int count, String format) async {},
    );

    await tester.tap(find.text('选择 Flomo 导出文件夹'));
    await _flush(tester);
    await _settle(tester);

    expect(find.text('选择要导入的 HTML 文件'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.textContaining('b.html'),
      ),
    );
    await _settle(tester);

    expect(prepares.single.path, second);
    expect(find.textContaining('b.html'), findsOneWidget);
  });

  testWidgets('C-16 缓存副本提示，并可按补选来源目录重定附件', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final cacheDir = p.join(tempDir.path, 'cache');
    final exportDir = p.join(tempDir.path, 'export');
    Directory(cacheDir).createSync(recursive: true);
    Directory(exportDir).createSync(recursive: true);
    final cachedHtml = p.join(cacheDir, 'flomo.html');
    final sourceHtml = p.join(exportDir, 'flomo.html');
    File(cachedHtml).writeAsStringSync('<html>cached</html>');
    File(sourceHtml).writeAsStringSync('<html>source</html>');

    final prepares = <_PrepareCall>[];

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) async {
        prepares.add((path: file.path, options: options));
        return _plan(drafts: <FlomoImportDraft>[_draft(0)]);
      },
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        return _summary(imported: 1);
      },
      pickHtmlFile: () async => cachedHtml,
      pickExportDirectory: () async => exportDir,
      resolveCacheRoot: () async => cacheDir,
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _pickHtmlFile(tester);
    expect(find.text('只取得 HTML 缓存副本'), findsOneWidget);
    expect(find.textContaining('缓存副本，可能不可用'), findsOneWidget);

    await _tapText(tester, '补选来源目录');
    await _settle(tester);

    expect(prepares.last.path, sourceHtml);
    expect(find.text('只取得 HTML 缓存副本'), findsNothing);
    expect(find.textContaining('附件目录：$exportDir'), findsOneWidget);
  });

  testWidgets('C-17 全部导入部分成功后，重试只提交失败记录', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final plan = _plan(drafts: <FlomoImportDraft>[_draft(0), _draft(1)]);
    final commits = <_CommitCall>[];
    final submitted = <List<String>>[];
    final history = <_HistoryCall>[];

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) async => plan,
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        _recordCommit(commits, committed, skippedSourceKeys, importAll);
        submitted.add(
          committed.drafts.map((draft) => draft.sourceKey).toList(),
        );
        if (submitted.length == 1) {
          return _summary(
            outcome: FlomoImportOutcome.partial,
            imported: 1,
            failed: 1,
            warnings: <FlomoImportIssue>[
              const FlomoImportIssue('第 2 条：写库失败', sourceKey: 'key-1'),
            ],
          );
        }
        return _summary(imported: 1);
      },
      pickHtmlFile: () async => htmlPath,
      saveImportHistory: (String source, int count, String format) async {
        history.add((source: source, count: count, format: format));
      },
    );

    await _pickHtmlFile(tester);
    await _tapText(tester, '全部导入');
    await _tapText(tester, '开始导入');
    await _settle(tester);

    expect(find.text('部分完成'), findsOneWidget);
    expect(find.text('本次只提交 1 条未成功的笔记'), findsOneWidget);

    await _tapText(tester, '重试失败的笔记');
    await _settle(tester);

    expect(
      submitted,
      <List<String>>[
        <String>['key-0', 'key-1'],
        <String>['key-1'],
      ],
    );
    // 重试仍是「全部导入」，但计划里只剩失败的那一条。
    expect(commits.last.importAll, isTrue);
    expect(commits.last.skipped, isEmpty);
    expect(find.text('导入完成'), findsOneWidget);
    // 历史按本次实际写入数记：首轮 1 条，重试 1 条。
    expect(history.map((call) => call.count).toList(), <int>[1, 1]);
    expect(provider.refreshCount, 2);
  });

  testWidgets('C-18 连续两次部分失败：每次重试继续缩小范围', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final plan = _plan(
      drafts: <FlomoImportDraft>[_draft(0), _draft(1), _draft(2)],
    );
    final submitted = <List<String>>[];

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) async => plan,
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        submitted.add(
          committed.drafts.map((draft) => draft.sourceKey).toList(),
        );
        switch (submitted.length) {
          case 1:
            return _summary(
              outcome: FlomoImportOutcome.partial,
              imported: 1,
              failed: 2,
              warnings: <FlomoImportIssue>[
                const FlomoImportIssue('乙失败', sourceKey: 'key-1'),
                const FlomoImportIssue('丙失败', sourceKey: 'key-2'),
              ],
            );
          case 2:
            return _summary(
              outcome: FlomoImportOutcome.partial,
              imported: 1,
              failed: 1,
              warnings: <FlomoImportIssue>[
                const FlomoImportIssue('丙仍然失败', sourceKey: 'key-2'),
              ],
            );
          default:
            return _summary(imported: 1);
        }
      },
      pickHtmlFile: () async => htmlPath,
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _pickHtmlFile(tester);
    await _tapText(tester, '开始导入');
    await _settle(tester);

    await _tapText(tester, '重试失败的笔记');
    await _settle(tester);
    expect(find.text('本次只提交 1 条未成功的笔记'), findsOneWidget);

    await _tapText(tester, '重试失败的笔记');
    await _settle(tester);

    expect(
      submitted,
      <List<String>>[
        <String>['key-0', 'key-1', 'key-2'],
        <String>['key-1', 'key-2'],
        <String>['key-2'],
      ],
    );
    expect(find.text('导入完成'), findsOneWidget);
    expect(find.text('重试失败的笔记'), findsNothing);
  });

  testWidgets('C-19 完全回滚时，重试仍覆盖本次全部记录', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final plan = _plan(drafts: <FlomoImportDraft>[_draft(0), _draft(1)]);
    final submitted = <List<String>>[];
    final history = <_HistoryCall>[];

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) async => plan,
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        submitted.add(
          committed.drafts.map((draft) => draft.sourceKey).toList(),
        );
        if (submitted.length == 1) {
          throw Exception('事务回滚：一条都没有写入');
        }
        return _summary(imported: 2);
      },
      pickHtmlFile: () async => htmlPath,
      saveImportHistory: (String source, int count, String format) async {
        history.add((source: source, count: count, format: format));
      },
    );

    await _pickHtmlFile(tester);
    await _tapText(tester, '开始导入');
    await _settle(tester);

    expect(find.text('导入失败'), findsOneWidget);
    // 一条都没落地：整批重试是安全的。
    await _tapText(tester, '重试失败的笔记');
    await _settle(tester);

    expect(
      submitted,
      <List<String>>[
        <String>['key-0', 'key-1'],
        <String>['key-0', 'key-1'],
      ],
    );
    expect(find.text('导入完成'), findsOneWidget);
    // 首轮抛错不记历史，重试写入 2 条才记一次。
    expect(history.map((call) => call.count).toList(), <int>[2]);
    expect(provider.refreshCount, 1);
  });

  testWidgets('C-20 用户跳过的重复记录不会在重试时被提交', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final plan = _plan(
      drafts: <FlomoImportDraft>[
        _draft(0, content: '笔记甲'),
        _draft(1, content: '笔记乙'),
        _draft(2, content: '笔记丙'),
      ],
      duplicates: <FlomoDuplicateCandidate>[
        const FlomoDuplicateCandidate(
          sourceKey: 'key-0',
          existingNoteId: 'note-0',
          kind: FlomoDuplicateKind.exact,
        ),
      ],
    );
    final commits = <_CommitCall>[];
    final submitted = <List<String>>[];

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) async => plan,
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        _recordCommit(commits, committed, skippedSourceKeys, importAll);
        submitted.add(
          committed.drafts.map((draft) => draft.sourceKey).toList(),
        );
        if (submitted.length == 1) {
          return _summary(
            outcome: FlomoImportOutcome.partial,
            imported: 1,
            failed: 1,
            warnings: <FlomoImportIssue>[
              const FlomoImportIssue('丙失败', sourceKey: 'key-2'),
            ],
          );
        }
        return _summary(imported: 1);
      },
      pickHtmlFile: () async => htmlPath,
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _pickHtmlFile(tester);
    await _tapText(tester, '开始导入');
    expect(find.text('发现重复笔记'), findsOneWidget);
    // 取消甲的勾选：它应始终被跳过。
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text('笔记甲'),
      ),
    );
    await tester.pump();
    // 对话框只列重复记录，取消甲后选中数为 0，按钮回落到「确认」，其余非重复记录照常导入。
    await _tapText(tester, '确认');
    await _settle(tester);

    expect(commits.single.skipped, <String>{'key-0'});

    await _tapText(tester, '重试失败的笔记');
    await _settle(tester);

    // 首轮把甲放进跳过集合；重试的计划里已经不再包含甲。
    expect(
      submitted,
      <List<String>>[
        <String>['key-0', 'key-1', 'key-2'],
        <String>['key-2'],
      ],
    );
    expect(submitted.last.contains('key-0'), isFalse);
  });

  testWidgets('C-21 目录选择器抛错：提示失败并保持页面可操作', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final prepares = <_PrepareCall>[];

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) async {
        prepares.add((path: file.path, options: options));
        return _plan(drafts: <FlomoImportDraft>[_draft(0)]);
      },
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        return _summary(imported: 1);
      },
      pickHtmlFile: () async => htmlPath,
      pickExportDirectory: () async => throw Exception('SAF 授权通道已断开'),
      saveImportHistory: (String source, int count, String format) async {},
    );

    await tester.tap(find.text('选择 Flomo 导出文件夹'));
    await _flush(tester);
    await tester.pump();

    expect(find.textContaining('选择文件夹失败'), findsOneWidget);
    expect(find.textContaining('SAF 授权通道已断开'), findsOneWidget);

    // 页面没有卡在准备态：仍能选文件并拿到预览。
    await _pickHtmlFile(tester);
    expect(prepares.single.path, htmlPath);
    expect(find.text('共 1 条可导入笔记'), findsOneWidget);
    expect(
      tester
          .widget<ElevatedButton>(
            find.widgetWithText(ElevatedButton, '开始导入'),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('C-22 部分成功但失败范围对不上号：不做整批重试，只提示重新预览', (tester) async {
    final provider = _PassiveProvider();
    addTearDown(provider.dispose);

    final plan = _plan(
      drafts: <FlomoImportDraft>[_draft(0), _draft(1), _draft(2)],
    );
    final commits = <_CommitCall>[];

    await _pumpScreen(
      tester,
      provider: provider,
      prepare: (File file, FlomoImportOptions options) async => plan,
      commit: (
        FlomoImportPlan committed, {
        required Set<String> skippedSourceKeys,
        required bool importAll,
      }) async {
        _recordCommit(commits, committed, skippedSourceKeys, importAll);
        // 写入了 1 条、失败 2 条，但只有一条疑似失败带了 sourceKey：
        // 服务没有把失败范围逐条对齐，页面不能猜。
        return _summary(
          outcome: FlomoImportOutcome.partial,
          imported: 1,
          failed: 2,
          warnings: <FlomoImportIssue>[
            const FlomoImportIssue('乙失败', sourceKey: 'key-1'),
            const FlomoImportIssue('批量写入异常'),
          ],
        );
      },
      pickHtmlFile: () async => htmlPath,
      saveImportHistory: (String source, int count, String format) async {},
    );

    await _pickHtmlFile(tester);
    await _tapText(tester, '开始导入');
    await _settle(tester);

    expect(find.text('部分完成'), findsOneWidget);
    expect(find.text('重试失败的笔记'), findsNothing);
    expect(find.textContaining('失败的是哪几条无法确认'), findsOneWidget);
    expect(commits, hasLength(1));
  });
}
