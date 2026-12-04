// ============================================================
// FLOMO-02 · FlomoImportService 去重与事务落库
// 真实 SQLite（sqflite_common_ffi 内存库）+ 注入的假解析回调
// ============================================================

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/flomo_import_models.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/flomo_import_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> _openTestDb() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  return databaseFactory.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: DatabaseService.schemaVersion,
      singleInstance: false,
      onCreate: (db, version) async {
        await DatabaseService.createSchema(db);
      },
    ),
  );
}

/// 造一条可解析的 draft。
///
/// [key] 只取前若干位参与附件文件名，因此固定在 12 位以上，保证
/// `sourceKey.substring(0, 12)` 不会越界。
FlomoImportDraft _draft({
  required String key,
  required String content,
  DateTime? createdAt,
  List<String> tags = const <String>[],
  List<String> imagePaths = const <String>[],
}) {
  return FlomoImportDraft(
    sourceKey: key.padRight(64, '0'),
    content: content,
    tags: tags,
    createdAt: createdAt,
    imagePaths: imagePaths,
  );
}

/// 在 [root] 下造一个源附件，返回相对路径。
Future<String> _makeSourceImage(
  Directory root,
  String relative, {
  int size = 32,
}) async {
  final file = File('${root.path}/$relative');
  await file.parent.create(recursive: true);
  await file.writeAsBytes(List<int>.generate(size, (i) => i));
  return relative;
}

/// 本服务给附件起的名字：`flomo_<源指纹前 12 位>_<序号><扩展名>`。
///
/// 测试里别手写这个名字：写错了用例会「空过」——文件根本不存在，断言
/// `exists` 却成立，等于什么都没验证。
String _attachmentName(
  String key,
  int index, {
  String extension = '.jpg',
}) {
  final sourceKey = key.padRight(64, '0');
  return 'flomo_${sourceKey.substring(0, 12)}_$index$extension';
}

void main() {
  late Database db;
  late Directory tempDir;
  late Directory imagesDir;
  late DatabaseService service;

  setUp(() async {
    db = await _openTestDb();
    DatabaseService.debugOverrideDatabase(db);
    service = DatabaseService();
    tempDir = await Directory.systemTemp.createTemp('flomo_import_test');
    imagesDir = Directory('${tempDir.path}/images');
    await imagesDir.create(recursive: true);
  });

  tearDown(() async {
    DatabaseService.debugOverrideDatabase(null);
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  /// 建一个 HTML 文件并返回它 + 服务。
  Future<File> writeHtml(String name) async {
    final file = File('${tempDir.path}/$name');
    await file.writeAsString('<html/>');
    return file;
  }

  FlomoImportService buildService({
    required List<FlomoImportDraft> drafts,
    List<FlomoImportIssue> warnings = const <FlomoImportIssue>[],
    FlomoAttachmentCopy? copyAttachment,
    DateTime Function()? now,
  }) {
    return FlomoImportService(
      database: service,
      parseHtml: (html, options) => FlomoParseResult(
        drafts: drafts,
        warnings: warnings,
      ),
      imagesDirectoryProvider: () async => imagesDir,
      copyAttachment: copyAttachment,
      now: now ?? () => DateTime(2026, 12, 4, 12),
    );
  }

  Future<FlomoImportPlan> prepareWith(
    FlomoImportService importService,
    String fileName, {
    FlomoImportOptions options = const FlomoImportOptions(),
  }) async {
    final file = await writeHtml(fileName);
    return importService.prepare(htmlFile: file, options: options);
  }

  Future<List<Note>> allNotes() => service.getNotes();

  test('same-batch duplicate counts images once for the inserted note',
      () async {
    final relative = await _makeSourceImage(tempDir, 'file/a.jpg');
    final draft =
        _draft(key: 'duplicate-img', content: 'body', imagePaths: [relative]);
    final importer = buildService(drafts: [draft, draft]);
    final result = await importer.commit(
      plan: await prepareWith(importer, 'a.html'),
      skippedSourceKeys: {},
    );
    expect(result.importedNotes, 1);
    expect(result.skippedDuplicates, 1);
    expect(result.savedImages, 1);
  });

  group('prepare 全库查重', () {
    test('首屏窗口之外的笔记也能查到重复', () async {
      // 60 条已有笔记，目标那条排在最末（首页一屏只有 50 条）。
      for (var i = 0; i < 60; i++) {
        await service.saveNote(
          Note(
            id: 'old-$i',
            content: '历史笔记 $i',
            createdAt: DateTime(2026).add(Duration(minutes: i)),
            updatedAt: DateTime(2026).add(Duration(minutes: i)),
          ),
        );
      }

      final importService = buildService(
        drafts: [
          _draft(
            key: 'k-oldest',
            content: '历史笔记 5',
            createdAt: DateTime(2026, 1, 1, 0, 5),
          ),
        ],
      );
      final plan = await prepareWith(importService, 'a.html');

      expect(plan.duplicates, hasLength(1));
      expect(plan.duplicates.single.existingNoteId, 'old-5');
      expect(plan.duplicates.single.kind, FlomoDuplicateKind.exact);
    });

    test('归档笔记也算重复', () async {
      await db.insert('notes', {
        'id': 'archived-1',
        'content': '归档了但还在库里',
        'createdAt': DateTime(2026, 1, 2).toIso8601String(),
        'updatedAt': DateTime(2026, 1, 2).toIso8601String(),
        'displayTime': DateTime(2026, 1, 2).toIso8601String(),
        'tags': '',
        'rowStatus': 'ARCHIVED',
      });

      final importService = buildService(
        drafts: [_draft(key: 'k-arch', content: '归档了但还在库里')],
      );
      final plan = await prepareWith(importService, 'b.html');

      expect(plan.duplicates, hasLength(1));
      expect(plan.duplicates.single.existingNoteId, 'archived-1');
    });

    test('回收站里的笔记不参与查重', () async {
      await db.insert('notes', {
        'id': 'deleted-1',
        'content': '已经删掉的',
        'createdAt': DateTime(2026, 1, 2).toIso8601String(),
        'updatedAt': DateTime(2026, 1, 2).toIso8601String(),
        'displayTime': DateTime(2026, 1, 2).toIso8601String(),
        'tags': '',
        'rowStatus': 'DELETED',
      });

      final importService = buildService(
        drafts: [_draft(key: 'k-del', content: '已经删掉的')],
      );
      final plan = await prepareWith(importService, 'c.html');

      expect(plan.duplicates, isEmpty);
    });

    test('旧版导入追加的图片 Markdown 不影响正文比对', () async {
      // 旧页面把图片追加成 `![图片](images/flomo_…)`，正文因此和原始导出不一致。
      const legacy = '今天看的书很好\n\n![图片](images/flomo_1730000000_0.jpg)';
      await service.saveNote(
        Note(
          id: 'legacy-1',
          content: legacy,
          createdAt: DateTime(2026, 2),
          updatedAt: DateTime(2026, 2),
        ),
      );

      final importService = buildService(
        drafts: [
          _draft(
            key: 'k-legacy',
            content: '今天看的书很好',
            createdAt: DateTime(2026, 2),
          ),
        ],
      );
      final plan = await prepareWith(importService, 'd.html');

      expect(plan.duplicates, hasLength(1));
      expect(plan.duplicates.single.kind, FlomoDuplicateKind.exact);
    });

    test('正文相同但时间差超过一分钟算 contentOnly', () async {
      await service.saveNote(
        Note(
          id: 'time-1',
          content: '同一段话',
          createdAt: DateTime(2025, 12),
          updatedAt: DateTime(2025, 12),
        ),
      );

      final importService = buildService(
        drafts: [
          _draft(
            key: 'k-time',
            content: '同一段话',
            createdAt: DateTime(2026, 2),
          ),
        ],
      );
      final plan = await prepareWith(importService, 'e.html');

      expect(plan.duplicates.single.kind, FlomoDuplicateKind.contentOnly);
    });

    test('planId 随选项变化（同源同结果也要换 ID）', () async {
      final drafts = [_draft(key: 'k-plan', content: '内容')];
      final first = buildService(drafts: drafts);
      final second = buildService(drafts: drafts);

      final a = await prepareWith(first, 'f.html');
      final b = await prepareWith(
        second,
        'f.html',
        options: const FlomoImportOptions(importImages: false),
      );

      expect(a.planId, isNot(b.planId));
    });

    test('默认接线真实解析器：认出 .memo 结构与时间', () async {
      final file = File('${tempDir.path}/g.html');
      await file.writeAsString(
        '<div class="memo">'
        '<div class="time">2025-10-27 11:22:09</div>'
        '<div class="content"><p>真实解析器 **加粗** 与 #标签</p></div>'
        '</div>',
      );
      final importService = FlomoImportService(
        database: service,
        imagesDirectoryProvider: () async => imagesDir,
      );

      final plan = await importService.prepare(htmlFile: file);

      expect(plan.drafts, hasLength(1));
      expect(plan.drafts.single.content, contains('真实解析器'));
      expect(plan.drafts.single.createdAt, DateTime(2025, 10, 27, 11, 22, 9));
    });

    test('结构无法识别时不抛异常，而是带警告返回空计划', () async {
      final file = File('${tempDir.path}/g2.html');
      await file.writeAsString('<html><body><p>不是 flomo 导出</p></body></html>');
      final importService = FlomoImportService(
        database: service,
        imagesDirectoryProvider: () async => imagesDir,
      );

      final plan = await importService.prepare(htmlFile: file);

      expect(plan.drafts, isEmpty);
      expect(plan.warnings, isNotEmpty);
    });

    test('解析警告原样带进计划', () async {
      final importService = buildService(
        drafts: [_draft(key: 'k-warn', content: '有警告')],
        warnings: const [FlomoImportIssue('第 3 条结构损坏')],
      );
      final plan = await prepareWith(importService, 'h.html');

      expect(plan.warnings.map((w) => w.message), ['第 3 条结构损坏']);
    });
  });

  group('commit 落库与稳定 ID', () {
    test('新记录用稳定 ID 写入，重导不再产生副本', () async {
      final drafts = [
        _draft(
          key: 'k-stable',
          content: '一条新记录',
          tags: ['读书'],
          createdAt: DateTime(2026, 3, 1, 9),
        ),
      ];
      final importService = buildService(drafts: drafts);

      final first = await prepareWith(importService, 'i.html');
      final firstSummary = await importService.commit(
        plan: first,
        skippedSourceKeys: const <String>{},
      );

      expect(firstSummary.outcome, FlomoImportOutcome.completed);
      expect(firstSummary.importedNotes, 1);

      final notes = await allNotes();
      expect(notes, hasLength(1));
      expect(
        notes.single.id,
        FlomoImportService.stableNoteId(drafts.single.sourceKey),
      );
      expect(notes.single.content, '一条新记录');
      expect(notes.single.tags, ['读书']);
      expect(notes.single.createdAt, DateTime(2026, 3, 1, 9));

      // 再导一次：同 ID 已存在 → 跳过，库不变。
      final second = await prepareWith(importService, 'i.html');
      final secondSummary = await importService.commit(
        plan: second,
        skippedSourceKeys: const <String>{},
      );

      expect(secondSummary.importedNotes, 0);
      expect(secondSummary.skippedDuplicates, 1);
      expect(await allNotes(), hasLength(1));
    });

    test('本地编辑过的同 ID 记录保留原样', () async {
      final draft = _draft(key: 'k-edit', content: '原始正文');
      await service.saveNote(
        Note(
          id: FlomoImportService.stableNoteId(draft.sourceKey),
          content: '用户改过的正文',
          createdAt: DateTime(2026, 4),
          updatedAt: DateTime(2026, 4, 2),
        ),
      );

      final importService = buildService(drafts: [draft]);
      final plan = await prepareWith(importService, 'j.html');
      final summary = await importService.commit(
        plan: plan,
        skippedSourceKeys: const <String>{},
      );

      expect(summary.importedNotes, 0);
      expect(summary.skippedDuplicates, 1);
      final notes = await allNotes();
      expect(notes.single.content, '用户改过的正文');
    });

    test('软删的同 ID 记录不会被重导复活', () async {
      final draft = _draft(key: 'k-soft', content: '被删掉的记录');
      await db.insert('notes', {
        'id': FlomoImportService.stableNoteId(draft.sourceKey),
        'content': '被删掉的记录',
        'createdAt': DateTime(2026, 5).toIso8601String(),
        'updatedAt': DateTime(2026, 5).toIso8601String(),
        'displayTime': DateTime(2026, 5).toIso8601String(),
        'tags': '',
        'rowStatus': 'DELETED',
      });

      final importService = buildService(drafts: [draft]);
      final plan = await prepareWith(importService, 'k.html');
      final summary = await importService.commit(
        plan: plan,
        skippedSourceKeys: const <String>{},
      );

      expect(summary.importedNotes, 0);
      final rows = await db.query(
        'notes',
        columns: ['rowStatus'],
        where: 'id = ?',
        whereArgs: [FlomoImportService.stableNoteId(draft.sourceKey)],
      );
      expect(rows.single['rowStatus'], 'DELETED');
      expect(await allNotes(), isEmpty);
    });

    test('同批里两条相同 sourceKey 只写一条', () async {
      final drafts = [
        _draft(key: 'k-dup', content: '批内重复'),
        _draft(key: 'k-dup', content: '批内重复'),
      ];
      final importService = buildService(drafts: drafts);
      final plan = await prepareWith(importService, 'l.html');
      final summary = await importService.commit(
        plan: plan,
        skippedSourceKeys: const <String>{},
      );

      expect(summary.importedNotes, 1);
      expect(summary.skippedDuplicates, 1);
      expect(await allNotes(), hasLength(1));
    });

    test('importAll 明确允许副本，每条用新 ID', () async {
      final drafts = [_draft(key: 'k-all', content: '允许副本')];
      final importService = buildService(drafts: drafts);

      final first = await prepareWith(importService, 'm.html');
      await importService.commit(plan: first, skippedSourceKeys: const {});

      final second = await prepareWith(importService, 'm.html');
      final summary = await importService.commit(
        plan: second,
        skippedSourceKeys: const {},
        importAll: true,
      );

      expect(summary.importedNotes, 1);
      final notes = await allNotes();
      expect(notes, hasLength(2));
      expect(notes.map((n) => n.id).toSet(), hasLength(2));
    });

    test('被跳过的记录不写库，且不产生空事务', () async {
      final draft = _draft(key: 'k-skip', content: '用户选择跳过');
      final importService = buildService(drafts: [draft]);
      final plan = await prepareWith(importService, 'n.html');

      final before = DatabaseService.notesRevision;
      final summary = await importService.commit(
        plan: plan,
        skippedSourceKeys: {draft.sourceKey},
      );

      expect(summary.importedNotes, 0);
      expect(summary.skippedDuplicates, 1);
      expect(await allNotes(), isEmpty);
      // 全部跳过时不该走到事务，语料修订号不动。
      expect(DatabaseService.notesRevision, before);
    });

    test('成功写入后语料修订号前进一格', () async {
      final importService = buildService(
        drafts: [_draft(key: 'k-rev', content: '推进修订号')],
      );
      final plan = await prepareWith(importService, 'o.html');

      final before = DatabaseService.notesRevision;
      await importService.commit(plan: plan, skippedSourceKeys: const {});

      expect(DatabaseService.notesRevision, before + 1);
    });
  });

  group('commit 附件', () {
    test('子目录里的附件按 HTML 同级目录定位并改写为本地引用', () async {
      final relative =
          await _makeSourceImage(tempDir, 'file/2025-09-14/photo.jpg');
      final drafts = [
        _draft(
          key: 'k-img',
          content: '看图 ![图片]($relative)',
          imagePaths: [relative],
        ),
      ];
      final importService = buildService(drafts: drafts);
      final plan = await prepareWith(importService, 'p.html');
      final summary = await importService.commit(
        plan: plan,
        skippedSourceKeys: const {},
      );

      expect(summary.importedNotes, 1);
      expect(summary.savedImages, 1);
      expect(summary.missingImages, 0);

      final notes = await allNotes();
      final localName =
          'flomo_${drafts.single.sourceKey.substring(0, 12)}_0.jpg';
      expect(notes.single.content, contains('images/$localName'));
      expect(notes.single.content, isNot(contains('file/2025-09-14')));
      expect(await File('${imagesDir.path}/$localName').exists(), isTrue);
    });

    test('纯图片记录（正文为空）会补上图片引用', () async {
      final relative = await _makeSourceImage(tempDir, 'file/only.png');
      final importService = buildService(
        drafts: [
          _draft(key: 'k-only', content: '', imagePaths: [relative]),
        ],
      );
      final plan = await prepareWith(importService, 'q.html');
      final summary = await importService.commit(
        plan: plan,
        skippedSourceKeys: const {},
      );

      expect(summary.importedNotes, 1);
      final localName =
          'flomo_${'k-only'.padRight(64, '0').substring(0, 12)}_0.png';
      final notes = await allNotes();
      expect(notes.single.content, '![图片](images/$localName)');
    });

    test('部分缺图：缺图那条记为失败，其余照常提交', () async {
      final good = await _makeSourceImage(tempDir, 'file/good.jpg');
      final importService = buildService(
        drafts: [
          _draft(key: 'k-good', content: '有图', imagePaths: [good]),
          _draft(key: 'k-bad', content: '缺图', imagePaths: ['file/missing.jpg']),
        ],
      );
      final plan = await prepareWith(importService, 'r.html');
      final summary = await importService.commit(
        plan: plan,
        skippedSourceKeys: const {},
      );

      expect(summary.outcome, FlomoImportOutcome.partial);
      expect(summary.importedNotes, 1);
      expect(summary.failedNotes, 1);
      expect(summary.missingImages, 1);
      // 失败那条没有附件复制成功，不能把它的图算进已保存数。
      expect(summary.savedImages, 1);
      expect(
        summary.warnings.map((w) => w.sourceKey),
        contains('k-bad'.padRight(64, '0')),
      );
      expect((await allNotes()).single.content, contains('有图'));
    });

    test('同一条里第二张图缺失：整条失败，先前复制成功的图不计入且被清掉', () async {
      final first = await _makeSourceImage(tempDir, 'file/a.jpg');
      final importService = buildService(
        drafts: [
          _draft(
            key: 'k-half',
            content: '两图缺一',
            imagePaths: [first, 'file/b-missing.jpg'],
          ),
        ],
      );
      final plan = await prepareWith(importService, 'r2.html');
      final summary = await importService.commit(
        plan: plan,
        skippedSourceKeys: const {},
      );

      expect(summary.outcome, FlomoImportOutcome.failed);
      expect(summary.importedNotes, 0);
      expect(summary.failedNotes, 1);
      expect(summary.missingImages, 1);
      // 第一张复制成功但整条作废，不能算「已保存」。
      expect(summary.savedImages, 0);
      expect(await allNotes(), isEmpty);
      // 它没有笔记引用，必须清掉，否则下次重试会复用一张不该存在的图。
      final localName =
          'flomo_${'k-half'.padRight(64, '0').substring(0, 12)}_0.jpg';
      expect(await File('${imagesDir.path}/$localName').exists(), isFalse);
    });

    test('含中文与裸 % 的附件名不会让整批导入抛异常', () async {
      final cn = await _makeSourceImage(tempDir, 'file/中文图片.jpg');
      final pct = await _makeSourceImage(tempDir, 'file/100%.jpg');
      final importService = buildService(
        drafts: [
          _draft(key: 'k-cn', content: '中文名', imagePaths: [cn]),
          _draft(key: 'k-pct', content: '百分号名', imagePaths: [pct]),
        ],
      );
      final plan = await prepareWith(importService, 'r3.html');
      final summary = await importService.commit(
        plan: plan,
        skippedSourceKeys: const {},
      );

      expect(summary.outcome, FlomoImportOutcome.completed);
      expect(summary.importedNotes, 2);
      expect(summary.savedImages, 2);
      expect(await allNotes(), hasLength(2));
    });

    test('URL 转义的附件名能在正文里正确替换', () async {
      final relative = await _makeSourceImage(tempDir, 'file/a b.jpg');
      final importService = buildService(
        drafts: [
          _draft(
            key: 'k-esc',
            content: '转义路径 ![图片](file/a%20b.jpg)',
            imagePaths: [relative],
          ),
        ],
      );
      final plan = await prepareWith(importService, 'r4.html');
      await importService.commit(plan: plan, skippedSourceKeys: const {});

      final localName =
          'flomo_${'k-esc'.padRight(64, '0').substring(0, 12)}_0.jpg';
      final notes = await allNotes();
      expect(notes.single.content, contains('images/$localName'));
      expect(notes.single.content, isNot(contains('a%20b.jpg')));
    });

    test('远端 http 图片算缺图，不让整批抛异常', () async {
      final good = await _makeSourceImage(tempDir, 'file/local.jpg');
      final importService = buildService(
        drafts: [
          _draft(
            key: 'k-remote',
            content: '远端图 ![图片](https://cdn.example.com/x.jpg)',
            imagePaths: ['https://cdn.example.com/x.jpg'],
          ),
          _draft(key: 'k-local', content: '本地图', imagePaths: [good]),
        ],
      );
      final plan = await prepareWith(importService, 'r5.html');
      final summary = await importService.commit(
        plan: plan,
        skippedSourceKeys: const {},
      );

      expect(summary.outcome, FlomoImportOutcome.partial);
      expect(summary.importedNotes, 1);
      expect(summary.failedNotes, 1);
      expect(summary.missingImages, 1);
      expect(
        summary.warnings.map((w) => w.message).join(),
        contains('不在本地导出包内'),
      );
    });

    test('复制失败那条跳过，不写半截笔记', () async {
      final relative = await _makeSourceImage(tempDir, 'file/boom.jpg');
      final importService = buildService(
        drafts: [
          _draft(key: 'k-boom', content: '复制会失败', imagePaths: [relative]),
        ],
        copyAttachment: (source, target) async {
          throw const FileSystemException('模拟复制失败');
        },
      );
      final plan = await prepareWith(importService, 's.html');
      final summary = await importService.commit(
        plan: plan,
        skippedSourceKeys: const {},
      );

      expect(summary.outcome, FlomoImportOutcome.failed);
      expect(summary.importedNotes, 0);
      expect(summary.failedNotes, 1);
      expect(await allNotes(), isEmpty);
    });

    test('早先批次已存在的附件只复用、不重写也不清理', () async {
      final relative = await _makeSourceImage(tempDir, 'file/reuse.jpg');
      final target = File('${imagesDir.path}/${_attachmentName('k-reuse', 0)}');
      await target.writeAsBytes([9, 9, 9, 9]);

      final importService = buildService(
        drafts: [
          _draft(key: 'k-reuse', content: '复用旧图', imagePaths: [relative]),
        ],
      );
      final plan = await prepareWith(importService, 't.html');
      await importService.commit(plan: plan, skippedSourceKeys: const {});

      expect(await target.exists(), isTrue);
      // 字节没被覆盖：先前笔记引用的那份不能被改。
      expect(await target.readAsBytes(), [9, 9, 9, 9]);
    });

    test('关闭图片导入时不复制附件，也不改写正文', () async {
      final relative = await _makeSourceImage(tempDir, 'file/noimg.jpg');
      final importService = buildService(
        drafts: [
          _draft(
            key: 'k-noimg',
            content: '带图但不导图 ![图片]($relative)',
            imagePaths: [relative],
          ),
        ],
      );
      final plan = await prepareWith(
        importService,
        'u.html',
        options: const FlomoImportOptions(importImages: false),
      );
      final summary = await importService.commit(
        plan: plan,
        skippedSourceKeys: const {},
      );

      expect(summary.importedNotes, 1);
      expect(summary.savedImages, 0);
      final notes = await allNotes();
      expect(notes.single.content, contains('file/noimg.jpg'));
      expect(await imagesDir.list().toList(), isEmpty);
    });
  });

  group('commit 事务回滚', () {
    test('第二条写库失败时整批回滚，新建附件一并清掉', () async {
      final good = await _makeSourceImage(tempDir, 'file/rollback.jpg');
      final drafts = [
        _draft(key: 'k-rb1', content: '第一条', imagePaths: [good]),
        _draft(key: 'k-rb2', content: '第二条'),
      ];

      // 用触发器制造真实的 INSERT 失败（不是假异常）。
      await db.execute(
        'CREATE TRIGGER flomo_fail_second BEFORE INSERT ON notes '
        "WHEN NEW.id = '${FlomoImportService.stableNoteId('k-rb2'.padRight(64, '0'))}' "
        "BEGIN SELECT RAISE(ABORT, '模拟写库失败'); END",
      );

      final importService = buildService(drafts: drafts);
      final plan = await prepareWith(importService, 'v.html');

      final before = DatabaseService.notesRevision;
      final summary = await importService.commit(
        plan: plan,
        skippedSourceKeys: const {},
      );

      expect(summary.outcome, FlomoImportOutcome.failed);
      expect(summary.importedNotes, 0);
      expect(summary.failedNotes, 2);
      expect(summary.warnings.last.message, contains('写入数据库失败'));

      // 事务整体回滚：第一条也没留下。
      expect(await allNotes(), isEmpty);
      // 失败不进事务提交路径，语料修订号不动。
      expect(DatabaseService.notesRevision, before);
      // 本次新建的附件没人引用，必须清掉。
      expect(
        await File('${imagesDir.path}/${_attachmentName('k-rb1', 0)}').exists(),
        isFalse,
      );

      // 去掉故障后重试能成功，说明失败没有留下污染。
      await db.execute('DROP TRIGGER flomo_fail_second');
      final retrySummary = await importService.commit(
        plan: await prepareWith(importService, 'v.html'),
        skippedSourceKeys: const {},
      );
      expect(retrySummary.importedNotes, 2);
      expect(await allNotes(), hasLength(2));
    });

    test('失败后重试落在同一个附件文件名上，不会越导越多', () async {
      final relative = await _makeSourceImage(tempDir, 'file/stable-name.jpg');
      final draft = _draft(
        key: 'k-name',
        content: '附件命名稳定',
        imagePaths: [relative],
      );
      final importService = buildService(drafts: [draft]);

      await importService.commit(
        plan: await prepareWith(importService, 'w.html'),
        skippedSourceKeys: const {},
      );
      final firstFiles = (await imagesDir.list().toList())
          .map((e) => e.path.split(RegExp(r'[\\/]')).last)
          .toSet();

      await importService.commit(
        plan: await prepareWith(importService, 'w.html'),
        skippedSourceKeys: const {},
      );
      final secondFiles = (await imagesDir.list().toList())
          .map((e) => e.path.split(RegExp(r'[\\/]')).last)
          .toSet();

      expect(secondFiles, firstFiles);
      expect(secondFiles, hasLength(1));
    });
  });

  group('stableNoteId', () {
    test('同一 sourceKey 稳定，不同 sourceKey 不同', () {
      final a1 = FlomoImportService.stableNoteId('abc');
      final a2 = FlomoImportService.stableNoteId('abc');
      final b = FlomoImportService.stableNoteId('abd');

      expect(a1, a2);
      expect(a1, isNot(b));
      expect(a1, startsWith(FlomoImportService.stableIdPrefix));
      // 路由 `note/:id` 只要求单段路径，不能带斜杠。
      expect(a1.contains('/'), isFalse);
    });

    test('comparisonKey 只剥旧版图片引用与首尾空白', () {
      expect(
        FlomoImportService.comparisonKey('正文\n\n![图片](images/flomo_1_0.jpg)'),
        '正文',
      );
      // 换行这类真实差异必须保留。
      expect(
        FlomoImportService.comparisonKey(' 第一行\n第二行 '),
        '第一行\n第二行',
      );
    });
  });

  group('返修回归：review 样本', () {
    test('comparisonKey 只剥 flomo 托管附件，用户自己的图保留差异', () {
      // 旧版导入追加的 `images/flomo_<时间戳>_<序号>.jpg` 要被剥掉。
      expect(
        FlomoImportService.comparisonKey(
          '正文\n\n![图片](images/flomo_1730000000_0.jpg)',
        ),
        '正文',
      );
      // 本服务自己的命名也要能被剥掉（重导时正文已被改写）。
      expect(
        FlomoImportService.comparisonKey(
          '正文\n![图片](images/flomo_k-sha_0.png)',
        ),
        '正文',
      );
      // 用户自己插入的图不是导入自动追加的产物，剥掉会把两条不同的笔记
      // 判成重复，那样的「去重」会吞掉真实内容。
      expect(
        FlomoImportService.comparisonKey(
          '正文\n\n![图片](images/manual.jpg)',
        ),
        isNot('正文'),
      );
      expect(
        FlomoImportService.comparisonKey('![图片](images/manual.jpg)'),
        '![图片](images/manual.jpg)',
      );
    });

    test('写库整批回滚时已保存图片数必须为 0', () async {
      final relative = await _makeSourceImage(tempDir, 'file/rb-shot.jpg');
      await db.execute(
        'CREATE TRIGGER flomo_review_stop BEFORE INSERT ON notes '
        "BEGIN SELECT RAISE(ABORT, '模拟写库失败'); END",
      );

      final importService = buildService(
        drafts: [
          _draft(key: 'k-rbshot', content: '回滚', imagePaths: [relative]),
        ],
      );
      final summary = await importService.commit(
        plan: await prepareWith(importService, 'rb.html'),
        skippedSourceKeys: const {},
      );

      expect(summary.outcome, FlomoImportOutcome.failed);
      // 文件已经被清理掉，再报「保存了 1 张图」就是假账。
      expect(summary.savedImages, 0);
      expect(summary.importedNotes, 0);
      expect(await imagesDir.list().toList(), isEmpty);
      expect(await allNotes(), isEmpty);
    });

    test('稳定 ID 重导全部被事务跳过时语料修订号不动', () async {
      final importService = buildService(
        drafts: [_draft(key: 'k-rev-retry', content: '重导不推进')],
      );
      final plan = await prepareWith(importService, 'rv.html');
      final first = await importService.commit(
        plan: plan,
        skippedSourceKeys: const {},
      );
      expect(first.importedNotes, 1);

      final before = DatabaseService.notesRevision;
      final second = await importService.commit(
        plan: plan,
        skippedSourceKeys: const {},
      );

      expect(second.importedNotes, 0);
      expect(second.skippedDuplicates, 1);
      // 一行都没写进去，语料没变，派生索引不该白重建。
      expect(DatabaseService.notesRevision, before);
      expect(await allNotes(), hasLength(1));
    });

    test('复制写到一半抛错：半截文件被清掉，重试拿到完整文件', () async {
      final relative = await _makeSourceImage(tempDir, 'file/partial.jpg');
      final fileName = _attachmentName('k-partial', 0);
      final target = File('${imagesDir.path}/$fileName');
      var failOnce = true;

      final importService = buildService(
        drafts: [
          _draft(key: 'k-partial', content: '半截文件', imagePaths: [relative]),
        ],
        copyAttachment: (source, targetFile) async {
          if (failOnce) {
            failOnce = false;
            // 真的写进去一部分字节再抛，模拟进程被杀/磁盘满。
            final sink = await targetFile.open(mode: FileMode.write);
            await sink.writeFrom(<int>[7, 7, 7]);
            await sink.flush();
            await sink.close();
            throw const FileSystemException('模拟复制中断');
          }
          await source.copy(targetFile.path);
        },
      );

      final first = await importService.commit(
        plan: await prepareWith(importService, 'pt.html'),
        skippedSourceKeys: const {},
      );

      expect(first.outcome, FlomoImportOutcome.failed);
      expect(first.savedImages, 0);
      // 半截文件不能留在磁盘上，否则重导会因「文件已存在」直接复用它。
      expect(await target.exists(), isFalse);
      expect(await imagesDir.list().toList(), isEmpty);

      final retry = await importService.commit(
        plan: await prepareWith(importService, 'pt.html'),
        skippedSourceKeys: const {},
      );

      expect(retry.importedNotes, 1);
      expect(retry.savedImages, 1);
      expect(await target.exists(), isTrue);
      final bytes = await target.readAsBytes();
      expect(bytes, List<int>.generate(32, (i) => i));
    });

    test('跳过不算失败，但已存在被跳过 + 其余全部失败时报 failed', () async {
      final already = _draft(key: 'k-already', content: 'existing');
      await service.saveNote(
        Note(
          id: FlomoImportService.stableNoteId(already.sourceKey),
          content: 'edited',
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        ),
      );

      final importService = buildService(
        drafts: [
          already,
          _draft(
            key: 'k-missing-img',
            content: 'fail',
            imagePaths: ['file/missing.jpg'],
          ),
        ],
      );
      final summary = await importService.commit(
        plan: await prepareWith(importService, 'sk.html'),
        skippedSourceKeys: const {},
      );

      expect(summary.importedNotes, 0);
      expect(summary.failedNotes, 1);
      // 一条都没写进去而确实有条目失败 → 失败，不能因为 imported 为 0 报完成。
      expect(summary.outcome, FlomoImportOutcome.failed);
      // 跳过的记录不算失败。
      expect(summary.skippedDuplicates, 1);
    });

    test('事务内被跳过的记录，其附件不计入已保存图片且被清掉', () async {
      final relative = await _makeSourceImage(tempDir, 'file/skip-me.jpg');
      final draft = _draft(
        key: 'k-skip-img',
        content: '正文',
        imagePaths: [relative],
      );
      // 库里已有同 ID 记录（本地编辑过），事务内会被跳过。
      await service.saveNote(
        Note(
          id: FlomoImportService.stableNoteId(draft.sourceKey),
          content: '用户改过的正文',
          createdAt: DateTime(2026, 6),
          updatedAt: DateTime(2026, 6),
        ),
      );

      final importService = buildService(drafts: [draft]);
      final summary = await importService.commit(
        plan: await prepareWith(importService, 'sc.html'),
        skippedSourceKeys: const {},
      );

      expect(summary.importedNotes, 0);
      expect(summary.skippedDuplicates, 1);
      expect(summary.savedImages, 0);
      expect(await imagesDir.list().toList(), isEmpty);
      expect(await allNotes(), hasLength(1));
    });

    test('裸百分号与井号的附件名也能正常导入', () async {
      final percent = await _makeSourceImage(tempDir, 'file/100% done.jpg');
      final hash = await _makeSourceImage(tempDir, 'file/a #1.jpg');

      final importService = buildService(
        drafts: [
          _draft(
            key: 'k-odd-name',
            content: '两张怪名字的图',
            imagePaths: [percent, hash],
          ),
        ],
      );
      final summary = await importService.commit(
        plan: await prepareWith(importService, 'odd.html'),
        skippedSourceKeys: const {},
      );

      // 路径处理链路上任何一处再抛异常，这条就会算失败。
      expect(summary.outcome, FlomoImportOutcome.completed);
      expect(summary.importedNotes, 1);
      expect(summary.savedImages, 2);
      expect(summary.missingImages, 0);

      final files = (await imagesDir.list().toList())
          .map((e) => e.path.split(RegExp(r'[\\/]')).last)
          .toSet();
      expect(files, hasLength(2));
      // 扩展名不能因为 `path.fromUri` 截断而丢掉。
      expect(files.every((name) => name.endsWith('.jpg')), isTrue);

      final note = (await allNotes()).single;
      expect(
        note.content,
        contains('images/${_attachmentName('k-odd-name', 0)}'),
      );
      expect(
        note.content,
        contains('images/${_attachmentName('k-odd-name', 1)}'),
      );
    });
  });

  group('真实解析器 × 附件落盘联调', () {
    /// 写一份真实结构的 flomo 导出 HTML，正文与 `.files` 各挂一张图。
    Future<File> writeRealHtml() async {
      final file = File('${tempDir.path}/real.html');
      await file.writeAsString(
        '<html><body>'
        '<div class="memo">'
        '<div class="time">2025-10-27 11:22:09</div>'
        '<div class="content"><p>正文里带图 <img src="file/a.jpg"></p></div>'
        '<div class="files"><img src="file/b.jpg"></div>'
        '</div>'
        '</body></html>',
      );
      return file;
    }

    test('正文不含图片 Markdown，本地引用按复制结果追加到末尾', () async {
      await _makeSourceImage(tempDir, 'file/a.jpg');
      await _makeSourceImage(tempDir, 'file/b.jpg');

      // 不注入解析回调：走默认接线的真实解析器。
      final importService = FlomoImportService(
        database: service,
        imagesDirectoryProvider: () async => imagesDir,
      );

      final plan = await importService.prepare(htmlFile: await writeRealHtml());

      final draft = plan.drafts.single;
      // 契约：解析阶段不知道图片最终落哪，正文一律不带图片 Markdown。
      expect(draft.content, isNot(contains('![')));
      expect(draft.content, isNot(contains('file/a.jpg')));
      expect(draft.imagePaths, ['file/a.jpg', 'file/b.jpg']);

      final summary = await importService.commit(
        plan: plan,
        skippedSourceKeys: const {},
      );

      expect(summary.outcome, FlomoImportOutcome.completed);
      expect(summary.savedImages, 2);
      expect(summary.missingImages, 0);

      final key = draft.sourceKey;
      final names = [
        'flomo_${key.substring(0, 12)}_0.jpg',
        'flomo_${key.substring(0, 12)}_1.jpg',
      ];
      final files = (await imagesDir.list().toList())
          .map((e) => e.path.split(RegExp(r'[\\/]')).last)
          .toSet();
      expect(files, names.toSet());

      final note = (await allNotes()).single;
      expect(note.content, startsWith('正文里带图'));
      // 顺序跟 imagePaths 一致：正文图在前，`.files` 补的在后。
      final lines = note.content.split('\n');
      expect(lines, contains('![图片](images/${names[0]})'));
      expect(lines, contains('![图片](images/${names[1]})'));
      expect(
        note.content.indexOf(names[0]),
        lessThan(note.content.indexOf(names[1])),
      );
    });

    test('关闭图片导入时不复制也不追加引用', () async {
      await _makeSourceImage(tempDir, 'file/a.jpg');
      await _makeSourceImage(tempDir, 'file/b.jpg');

      final importService = FlomoImportService(
        database: service,
        imagesDirectoryProvider: () async => imagesDir,
      );
      const options = FlomoImportOptions(importImages: false);

      final plan = await importService.prepare(
        htmlFile: await writeRealHtml(),
        options: options,
      );
      expect(plan.drafts.single.imagePaths, isEmpty);

      final summary = await importService.commit(
        plan: plan,
        skippedSourceKeys: const {},
      );

      expect(summary.importedNotes, 1);
      expect(summary.savedImages, 0);
      expect(await imagesDir.list().toList(), isEmpty);

      final note = (await allNotes()).single;
      expect(note.content, isNot(contains('![')));
      expect(note.content, contains('正文里带图'));
    });
  });
}
