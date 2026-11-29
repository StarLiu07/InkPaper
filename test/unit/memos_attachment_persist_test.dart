import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/memos_import_source.dart';
import 'package:inkpaper/models/memos_remote_note.dart';
import 'package:inkpaper/services/backup_archive_service.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/memos_attachment_persister.dart';
import 'package:inkpaper/services/memos_local_importer.dart';
import 'package:inkpaper/services/memos_read_session.dart';
import 'package:inkpaper/utils/attachment_maintenance.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 1×1 透明 PNG：够当作真实图片字节，也方便按内容区分两张不同的图。
final Uint8List _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmM'
  'IQAAAABJRU5ErkJggg==',
);

const String _baseUrl = 'https://memos.example.com';
const String _accountId = 'u1';

/// 第二张图：换掉末尾几个字节，内容与 [_tinyPng] 不同。
Uint8List get _otherPng => Uint8List.fromList([..._tinyPng, 0x00, 0x01]);

Future<Database> _openMemoryDb() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  return databaseFactory.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: DatabaseService.schemaVersion,
      singleInstance: false,
      onCreate: (db, version) => DatabaseService.createSchema(db),
    ),
  );
}

MemosRemoteAttachment _attachment(
  String path, {
  String? filename,
  String? mimeType,
  int? size,
}) =>
    MemosRemoteAttachment(
      path: path,
      filename: filename,
      mimeType: mimeType,
      size: size,
    );

MemosRemoteNote _remote(
  String id, {
  String content = '',
  List<MemosRemoteAttachment> attachments = const <MemosRemoteAttachment>[],
}) =>
    MemosRemoteNote(
      id: id,
      resourceName: 'memos/$id',
      content: content,
      createdAt: DateTime(2026, 3, 1, 9),
      updatedAt: DateTime(2026, 3, 2, 10),
      attachments: attachments,
    );

MemosNotesResult _complete(List<MemosRemoteNote> notes) =>
    MemosNotesComplete(notes);

MemosImportSource _source({
  String baseUrl = _baseUrl,
  String accountId = _accountId,
}) =>
    MemosImportSource(baseUrl: baseUrl, accountId: accountId);

/// 可编排的下载替身：记下每次请求的路径，按表返回字节或抛错。
class _Downloader {
  _Downloader({Map<String, List<int>>? bytes}) : _bytes = bytes ?? {};

  final Map<String, List<int>> _bytes;
  final List<String> requested = <String>[];
  final Map<String, Exception> failures = <String, Exception>{};

  int get callCount => requested.length;

  Future<MemosAttachmentData> call(String pathOrUrl) async {
    requested.add(pathOrUrl);
    final failure = failures[pathOrUrl];
    if (failure != null) {
      throw failure;
    }
    final payload = _bytes[pathOrUrl];
    if (payload == null) {
      throw Exception('测试没有为 $pathOrUrl 准备字节');
    }
    return MemosAttachmentData(
      bytes: Uint8List.fromList(payload),
      sourceUrl: '$_baseUrl$pathOrUrl',
      isCrossOrigin: false,
      contentType: 'image/png',
    );
  }
}

void main() {
  // 解包还原时会顺手预热缩略图，需要 binding 已就绪。
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database db;
  late Directory imagesDir;

  setUp(() async {
    db = await _openMemoryDb();
    DatabaseService.debugOverrideDatabase(db);
    imagesDir = await Directory.systemTemp.createTemp('inkpaper_mi03b');
  });

  tearDown(() async {
    DatabaseService.debugOverrideDatabase(null);
    await db.close();
    if (await imagesDir.exists()) {
      await imagesDir.delete(recursive: true);
    }
  });

  MemosLocalImporter importer(_Downloader downloader) => MemosLocalImporter(
        attachmentDownload: downloader.call,
        imagesDirectoryProvider: () async => imagesDir,
      );

  List<File> savedFiles() {
    if (!imagesDir.existsSync()) {
      return const <File>[];
    }
    return imagesDir
        .listSync()
        .whereType<File>()
        .where((file) => !file.path.endsWith('.part'))
        .toList();
  }

  group('附件落地与路径改写', () {
    test('同源绝对附件地址和正文里的 Memos 图片一起离线化', () async {
      const path = '/file/attachments/asset/photo.png';
      const inline = '/file/attachments/inline/second.png';
      const external = 'https://cdn.example.net/file/attachments/ext/photo.png';
      final downloader = _Downloader(bytes: {path: _tinyPng, inline: _tinyPng});
      final worker = importer(downloader);
      final source = _source();
      final remote = _remote(
        'absolute',
        content: '![图]($_baseUrl$path)\n![第二张]($inline)\n![外链]($external)',
        attachments: [_attachment('$_baseUrl$path', mimeType: 'image/png')],
      );
      final outcome = await worker.importNotes(
        result: _complete([remote]),
        source: source,
      );
      final stats = (outcome as MemosImportCompleted).stats;
      final note = (await DatabaseService().getNotes()).single;
      expect(stats.savedAttachments, 2);
      expect(downloader.requested, [path, inline]);
      expect(note.content, contains('![图](file://'));
      expect(note.content, contains('![第二张](file://'));
      expect(note.content, contains('![外链]($external)'));
      expect(note.resourceList, hasLength(2));
      expect(savedFiles(), hasLength(2));
    });

    test('同源重导补已有笔记的裂图，保留本地正文与已删除的链接', () async {
      const path = '/file/attachments/asset/photo.png';
      const removed = '/file/attachments/removed/old.png';
      final source = _source();
      final remote = _remote(
        'repair',
        content: '远端正文 ![图]($_baseUrl$path) ![旧图]($removed)',
      );
      final database = DatabaseService();
      final snapshot = _complete([remote]);
      await MemosLocalImporter().importNotes(result: snapshot, source: source);
      final original = (await database.getNotes()).single;
      await database.updateNote(
        original.copyWith(
          content: '本地正文 ![图]($path)',
          isPinned: true,
        ),
      );

      final downloader = _Downloader(bytes: {path: _tinyPng});
      final worker = importer(downloader);
      final outcome =
          await worker.importNotes(result: snapshot, source: source);
      final stats = (outcome as MemosImportCompleted).stats;
      final repaired = (await database.getNotes()).single;
      expect(stats.inserted, 0);
      expect(stats.repairedAttachmentNotes, 1);
      expect(stats.hasChanges, isTrue);
      expect(repaired.id, original.id);
      expect(repaired.content, startsWith('本地正文 ![图](file://'));
      expect(repaired.content, isNot(contains(removed)));
      expect(repaired.isPinned, isTrue);
      expect(repaired.updatedAt, original.updatedAt);
      expect(downloader.requested, [path]);

      final retry = await worker.importNotes(result: snapshot, source: source);
      expect((retry as MemosImportCompleted).stats.skippedExisting, 1);
      expect(downloader.requested, [path]);
    });

    test('附件端点返回网页时不把 HTML 当图片存进笔记库', () async {
      const path = '/o/r/legacy';
      final worker = MemosLocalImporter(
        attachmentDownload: (_) async => MemosAttachmentData(
          bytes: Uint8List.fromList(utf8.encode('<html>Not an image</html>')),
          sourceUrl: '$_baseUrl$path',
          isCrossOrigin: false,
          contentType: 'text/html; charset=utf-8',
        ),
        imagesDirectoryProvider: () async => imagesDir,
      );
      final note = _remote('html', content: '![图]($path)');
      final result = await worker.importNotes(
        result: _complete([note]),
        source: _source(),
      );
      expect((result as MemosImportCompleted).stats.failedAttachmentNotes, 1);
      expect(await DatabaseService().getNotes(), isEmpty);
      expect(savedFiles(), isEmpty);
    });

    test('MB-01 下载成功：正文与资源路径都指向本地文件，字节与远端一致', () async {
      const remotePath = '/file/attachments/memo1/photo.png';
      final downloader = _Downloader(bytes: {remotePath: _tinyPng});
      final note = _remote(
        'memo1',
        content: '看图 ![猫]($remotePath) 说完',
        attachments: [
          _attachment(
            remotePath,
            filename: 'photo.png',
            mimeType: 'image/png',
            size: _tinyPng.length,
          ),
        ],
      );

      final result = await importer(downloader).importNotes(
        source: _source(),
        result: _complete([note]),
      );

      final stats = (result as MemosImportCompleted).stats;
      expect(stats.inserted, 1);
      expect(stats.savedAttachments, 1);
      expect(stats.attachmentNotes, 1);
      expect(stats.failedAttachmentNotes, 0);
      expect(downloader.requested, [remotePath]);

      final stored = (await DatabaseService().getNotes()).single;
      expect(stored.content, isNot(contains(remotePath)));
      expect(stored.content, contains('file://'));
      expect(stored.content, contains('看图 ![猫]('));

      final resource = stored.resourceList.single;
      final localPath = resource['externalLink'] as String;
      expect(localPath, startsWith('file://'));
      expect(resource['localPath'], localPath);
      expect(resource['path'], localPath);
      expect(resource['filename'], 'photo.png');
      expect(resource['type'], 'image/png');

      final file = File(localPath.substring('file://'.length));
      expect(await file.exists(), isTrue);
      expect(await file.readAsBytes(), _tinyPng);
      // 正文里写的就是这个文件的绝对路径，渲染与播放都按 file:// 直读。
      expect(stored.content, contains(localPath));
    });

    test('MB-02 不同服务器 / 账号下的同名资源各自落一份，互不覆盖', () async {
      const remotePath = '/file/attachments/memo1/photo.png';
      final first = _Downloader(bytes: {remotePath: _tinyPng});
      final second = _Downloader(bytes: {remotePath: _otherPng});

      final note = _remote(
        'memo1',
        content: '图 ![]($remotePath)',
        attachments: [_attachment(remotePath, filename: 'photo.png')],
      );

      final firstResult = await importer(first).importNotes(
        source: _source(),
        result: _complete([note]),
      );
      final secondResult = await importer(second).importNotes(
        source: _source(baseUrl: 'https://other.example.com'),
        result: _complete([note]),
      );

      expect((firstResult as MemosImportCompleted).stats.inserted, 1);
      expect((secondResult as MemosImportCompleted).stats.inserted, 1);

      final notes = await DatabaseService().getNotes();
      expect(notes, hasLength(2));
      final paths = notes
          .map((item) => item.resourceList.single['externalLink'] as String)
          .toSet();
      expect(paths, hasLength(2), reason: '同名资源不能落在同一个文件上');

      final contents = <List<int>>[];
      for (final path in paths) {
        final file = File(path.substring('file://'.length));
        expect(await file.exists(), isTrue);
        contents.add(await file.readAsBytes());
      }
      expect(
        contents.any((bytes) => _bytesEqual(bytes, _tinyPng)),
        isTrue,
        reason: '第一个来源的图应原样保留',
      );
      expect(
        contents.any((bytes) => _bytesEqual(bytes, _otherPng)),
        isTrue,
        reason: '第二个来源的同名图不能被覆盖',
      );
    });

    test('MB-03 普通外链不下载、不改写', () async {
      const external = 'https://cdn.example.com/pic/photo.png';
      final downloader = _Downloader();
      final note = _remote(
        'memo1',
        content: '外链 ![图]($external)',
        attachments: [
          const MemosRemoteAttachment(
            path: external,
            filename: 'photo.png',
            externalLink: external,
          ),
        ],
      );

      final result = await importer(downloader).importNotes(
        source: _source(),
        result: _complete([note]),
      );

      final stats = (result as MemosImportCompleted).stats;
      expect(stats.inserted, 1);
      expect(stats.savedAttachments, 0);
      expect(downloader.callCount, 0);

      final stored = (await DatabaseService().getNotes()).single;
      expect(stored.content, contains(external));
      expect(
        stored.resourceList.single['externalLink'],
        external,
        reason: '外链原样保留',
      );
      expect(savedFiles(), isEmpty);
    });
  });

  group('失败、回滚与重试', () {
    test('MB-04 有一个附件下载失败：整条笔记不写库，已下载的文件也清掉', () async {
      const okPath = '/file/attachments/memo1/ok.png';
      const badPath = '/file/attachments/memo1/bad.png';
      final downloader = _Downloader(bytes: {okPath: _tinyPng})
        ..failures[badPath] = Exception('断网');
      final note = _remote(
        'memo1',
        content: '两张 ![a]($okPath) ![b]($badPath)',
        attachments: [
          _attachment(okPath, filename: 'ok.png'),
          _attachment(badPath, filename: 'bad.png'),
        ],
      );

      final result = await importer(downloader).importNotes(
        source: _source(),
        result: _complete([note]),
      );

      final stats = (result as MemosImportCompleted).stats;
      expect(stats.inserted, 0);
      expect(stats.failedAttachmentNotes, 1);
      expect(stats.savedAttachments, 0);
      expect(stats.attachmentFailures.single, contains('memo1'));
      expect(stats.attachmentFailures.single, contains(badPath));
      expect(await DatabaseService().getNotes(), isEmpty);
      expect(
        savedFiles(),
        isEmpty,
        reason: '整条放弃时，先下成功的那个文件也不该留在盘上',
      );
    });

    test('MB-05 下载成功但写库失败：不留没人引用的文件，解除后可原样重试', () async {
      const remotePath = '/file/attachments/memo1/photo.png';
      final downloader = _Downloader(bytes: {remotePath: _tinyPng});
      final note = _remote(
        'memo1',
        content: '图 ![]($remotePath)',
        attachments: [_attachment(remotePath, filename: 'photo.png')],
      );

      await db.execute('PRAGMA query_only = ON');
      final failed = await importer(downloader).importNotes(
        source: _source(),
        result: _complete([note]),
      );
      await db.execute('PRAGMA query_only = OFF');

      expect(failed, isA<MemosImportWriteFailed>());
      expect(await DatabaseService().getNotes(), isEmpty);
      expect(savedFiles(), isEmpty, reason: '事务回滚后这一批文件没有任何行引用');

      final retried = await importer(downloader).importNotes(
        source: _source(),
        result: _complete([note]),
      );
      final stats = (retried as MemosImportCompleted).stats;
      expect(stats.inserted, 1);
      expect(stats.savedAttachments, 1);
      expect(savedFiles(), hasLength(1));

      final stored = (await DatabaseService().getNotes()).single;
      final file = File(
        (stored.resourceList.single['localPath'] as String)
            .substring('file://'.length),
      );
      expect(await file.readAsBytes(), _tinyPng);
    });

    test('MB-06 进程中断留下的 .part 不会变成正式文件，重试后内容完整', () async {
      const remotePath = '/file/attachments/memo1/photo.png';
      final downloader = _Downloader(bytes: {remotePath: _tinyPng});
      final persister = MemosAttachmentPersister(
        source: _source(),
        download: downloader.call,
        imagesDirectoryProvider: () async => imagesDir,
      );
      final target = File(
        '${imagesDir.path}${Platform.pathSeparator}'
        '${persister.fileNameFor(remotePath)}',
      );
      final staging = File('${target.path}.part');
      await staging.writeAsBytes(Uint8List(3), flush: true);

      final note = _remote(
        'memo1',
        content: '图 ![]($remotePath)',
        attachments: [_attachment(remotePath, filename: 'photo.png')],
      );
      final result = await importer(downloader).importNotes(
        source: _source(),
        result: _complete([note]),
      );

      expect((result as MemosImportCompleted).stats.inserted, 1);
      expect(await target.exists(), isTrue);
      expect(await target.readAsBytes(), _tinyPng);
      expect(
        await staging.exists(),
        isFalse,
        reason: '改名后不该再留着 .part',
      );
    });

    test('MB-07 重复导入跳过已存在，不重复下载也不覆盖本地正文', () async {
      const remotePath = '/file/attachments/memo1/photo.png';
      final downloader = _Downloader(bytes: {remotePath: _tinyPng});
      final note = _remote(
        'memo1',
        content: '图 ![]($remotePath)',
        attachments: [_attachment(remotePath, filename: 'photo.png')],
      );

      await importer(downloader).importNotes(
        source: _source(),
        result: _complete([note]),
      );
      expect(downloader.callCount, 1);

      final second = await importer(downloader).importNotes(
        source: _source(),
        result: _complete([note]),
      );

      final stats = (second as MemosImportCompleted).stats;
      expect(stats.inserted, 0);
      expect(stats.skippedExisting, 1);
      expect(stats.savedAttachments, 0);
      expect(
        downloader.callCount,
        1,
        reason: '已导入过的笔记不该再下一遍附件',
      );
      expect(savedFiles(), hasLength(1));
    });

    test('MB-12 上一批笔记引用的图，不会被这一批的失败连带删掉', () async {
      const sharedPath = '/file/attachments/shared/x.png';
      const badPath = '/file/attachments/bad/y.png';

      // 甲：上一批已经提交，正文引用 X。
      final first = _Downloader(
        bytes: <String, List<int>>{sharedPath: _tinyPng},
      );
      final firstResult = await importer(first).importNotes(
        source: _source(),
        result: _complete(<MemosRemoteNote>[
          _remote(
            'memo1',
            content: '图 ![]($sharedPath)',
            attachments: <MemosRemoteAttachment>[
              _attachment(sharedPath, filename: 'x.png'),
            ],
          ),
        ]),
      );
      expect((firstResult as MemosImportCompleted).stats.inserted, 1);
      final firstStored = (await DatabaseService().getNotes()).single;
      final sharedFile = File(
        (firstStored.resourceList.single['localPath'] as String)
            .substring('file://'.length),
      );
      expect(await sharedFile.readAsBytes(), _tinyPng);

      // 乙：这一批引用 X 和 Y，Y 下载失败，整条被跳过。
      //
      // X 这次下回来的是另一份字节（服务端上的图换过了）：文件名是确定性的，
      // 复用它就得连字节一起保住，否则甲那边引用着的图就被悄悄改掉了。
      final second = _Downloader(
        bytes: <String, List<int>>{sharedPath: _otherPng},
      )..failures[badPath] = Exception('断网');
      final secondResult = await importer(second).importNotes(
        source: _source(),
        result: _complete(<MemosRemoteNote>[
          _remote(
            'memo2',
            content: '两张 ![a]($sharedPath) ![b]($badPath)',
            attachments: <MemosRemoteAttachment>[
              _attachment(sharedPath, filename: 'x.png'),
              _attachment(badPath, filename: 'y.png'),
            ],
          ),
        ]),
      );

      final stats = (secondResult as MemosImportCompleted).stats;
      expect(stats.inserted, 0, reason: '乙整条跳过');
      expect(stats.failedAttachmentNotes, 1);
      expect(stats.savedAttachments, 0);

      // 甲仍在库里，它引用的 X 必须还能离线打开，字节还是最初那份。
      final kept = (await DatabaseService().getNotes()).single;
      expect(kept.content, contains('file://'));
      expect(await sharedFile.exists(), isTrue, reason: '甲还在引用它');
      expect(
        await sharedFile.readAsBytes(),
        _tinyPng,
        reason: '复用同名文件不等于可以覆盖它：换了字节就把甲正在用的图改坏了',
      );
      expect(savedFiles(), hasLength(1));
    });

    test('MB-13 同一批里共享的图，乙失败后甲仍能导入并离线打开', () async {
      const sharedPath = '/file/attachments/shared/x.png';
      const badPath = '/file/attachments/bad/y.png';

      final downloader = _Downloader(
        bytes: <String, List<int>>{sharedPath: _tinyPng},
      )..failures[badPath] = Exception('断网');

      // 甲先处理：它会新建 X。乙随后引用 X 和 Y，Y 失败。
      final jia = _remote(
        'memo1',
        content: '图 ![]($sharedPath)',
        attachments: <MemosRemoteAttachment>[
          _attachment(sharedPath, filename: 'x.png'),
        ],
      );
      final yi = _remote(
        'memo2_same_batch',
        content: '两张 ![a]($sharedPath) ![b]($badPath)',
        attachments: <MemosRemoteAttachment>[
          _attachment(sharedPath, filename: 'x.png'),
          _attachment(badPath, filename: 'y.png'),
        ],
      );

      final result = await importer(downloader).importNotes(
        source: _source(),
        result: _complete(<MemosRemoteNote>[jia, yi]),
      );

      final stats = (result as MemosImportCompleted).stats;
      expect(stats.inserted, 1, reason: '甲成功、乙整条跳过');
      expect(stats.failedAttachmentNotes, 1);
      expect(await DatabaseService().getNotes(), hasLength(1));

      final stored = (await DatabaseService().getNotes()).single;
      final localPath = stored.resourceList.single['localPath'] as String;
      expect(stored.content, contains(localPath));
      final file = File(localPath.substring('file://'.length));
      expect(await file.exists(), isTrue, reason: '甲引用了这张图，不能删');
      expect(await file.readAsBytes(), _tinyPng);
    });

    test('MB-14 写库失败只清本次新建的文件，之前批次留下的文件不受影响', () async {
      const keptPath = '/file/attachments/keep/keep.png';
      const freshPath = '/file/attachments/fresh/fresh.png';

      final keptDownloader = _Downloader(
        bytes: <String, List<int>>{keptPath: _tinyPng},
      );
      await importer(keptDownloader).importNotes(
        source: _source(),
        result: _complete(<MemosRemoteNote>[
          _remote(
            'memo_keep',
            content: '旧图 ![]($keptPath)',
            attachments: <MemosRemoteAttachment>[
              _attachment(keptPath, filename: 'keep.png'),
            ],
          ),
        ]),
      );
      final keptStored = (await DatabaseService().getNotes()).single;
      final keptFile = File(
        (keptStored.resourceList.single['localPath'] as String)
            .substring('file://'.length),
      );
      expect(await keptFile.readAsBytes(), _tinyPng);

      // 新笔记同时引用一份旧附件（复用，不该回滚）和一份新附件（本次新建，
      // 写库失败时要回滚）。
      final freshDownloader = _Downloader(
        bytes: <String, List<int>>{keptPath: _tinyPng, freshPath: _otherPng},
      );
      final freshNote = _remote(
        'memo_fresh',
        content: '旧图 ![]($keptPath) 新图 ![]($freshPath)',
        attachments: <MemosRemoteAttachment>[
          _attachment(keptPath, filename: 'keep.png'),
          _attachment(freshPath, filename: 'fresh.png'),
        ],
      );

      await db.execute('PRAGMA query_only = ON');
      final failed = await importer(freshDownloader).importNotes(
        source: _source(),
        result: _complete(<MemosRemoteNote>[freshNote]),
      );
      await db.execute('PRAGMA query_only = OFF');

      expect(failed, isA<MemosImportWriteFailed>());
      expect(
        savedFiles(),
        hasLength(1),
        reason: '本次新建的那个要清掉，早先批次的留下',
      );
      expect(
        await keptFile.exists(),
        isTrue,
        reason: '已有文件不该被回滚删掉',
      );
      expect(await keptFile.readAsBytes(), _tinyPng);

      // 解除失败后重试：两条附件都到位，旧文件字节仍是原样。
      final retried = await importer(freshDownloader).importNotes(
        source: _source(),
        result: _complete(<MemosRemoteNote>[freshNote]),
      );
      final stats = (retried as MemosImportCompleted).stats;
      expect(stats.inserted, 1);
      expect(stats.savedAttachments, 2);
      expect(savedFiles(), hasLength(2));
      expect(await keptFile.readAsBytes(), _tinyPng);

      final freshStored = (await DatabaseService().getNotes()).firstWhere(
        (note) => note.id != keptStored.id,
      );
      for (final entry in freshStored.resourceList) {
        final path = (entry['localPath'] as String).substring(
          'file://'.length,
        );
        expect(await File(path).exists(), isTrue, reason: '两张图都要能离线打开');
      }
    });
  });

  group('备份往返与引用扫描', () {
    test('MB-08 ZIP 往返保留导入的本地媒体，正文仍是可读的本地路径', () async {
      const remotePath = '/file/attachments/memo1/photo.png';
      final downloader = _Downloader(bytes: {remotePath: _tinyPng});
      final note = _remote(
        'memo1',
        content: '图 ![]($remotePath)',
        attachments: [_attachment(remotePath, filename: 'photo.png')],
      );
      await importer(downloader).importNotes(
        source: _source(),
        result: _complete([note]),
      );
      final stored = (await DatabaseService().getNotes()).single;

      final service = BackupArchiveService(
        imagesDirectoryProvider: () async => imagesDir,
        tempDirectoryProvider: () async => Directory.systemTemp,
      );
      final built = await service.buildArchive(
        notes: [stored],
        format: BackupContentFormat.json,
        includeImages: true,
      );
      expect(built.imageCount, 1);
      expect(built.missingImageCount, 0);

      final decoded = await service.decodeArchive(built.bytes);
      expect(decoded.restoredImageCount, 1);
      final body = decoded.entries.first.content;
      final json = jsonDecode(body) as Map<String, dynamic>;
      final notes = json['notes'] as List<dynamic>;
      final restored =
          (notes.first as Map<String, dynamic>)['content'] as String;
      expect(restored, contains('file://'));
      expect(restored, isNot(contains(remotePath)));
      final restoredPath =
          RegExp(r'!\[\]\(([^)]+)\)').firstMatch(restored)!.group(1)!;
      expect(restoredPath, startsWith('file://'));
      final restoredFile = File(restoredPath.substring('file://'.length));
      expect(restoredFile.existsSync(), isTrue);
      expect(await restoredFile.readAsBytes(), _tinyPng);
    });

    test('MB-09 导入的本地文件能被引用扫描认出来（备份与清理同一套命名）', () async {
      const remotePath = '/file/attachments/memo1/photo.png';
      final downloader = _Downloader(bytes: {remotePath: _tinyPng});
      final note = _remote(
        'memo1',
        content: '图 ![]($remotePath)',
        attachments: [_attachment(remotePath, filename: 'photo.png')],
      );
      await importer(downloader).importNotes(
        source: _source(),
        result: _complete([note]),
      );

      final stored = (await DatabaseService().getNotes()).single;
      final referenced = referencedLocalImageFiles([stored]);
      final localName = File(
        (stored.resourceList.single['localPath'] as String)
            .substring('file://'.length),
      ).uri.pathSegments.last;
      expect(referenced, contains(localName));
    });
  });

  group('路径改写只作用于链接地址', () {
    test('MB-10 正文里的同名文字不被替换', () {
      const remotePath = '/file/attachments/memo1/photo.png';
      final rewritten = MemosAttachmentPersister.rewriteContent(
        '这里提到 $remotePath 两次：![]($remotePath)',
        {remotePath: 'file:///local/photo.png'},
      );
      expect(
        rewritten,
        '这里提到 $remotePath 两次：![](file:///local/photo.png)',
      );
    });

    test('MB-11 HTML img 的 src 也会改写，长路径优先', () {
      const longPath = '/file/attachments/memo1/photo@2x.png';
      const shortPath = '/file/attachments/memo1/photo';
      final rewritten = MemosAttachmentPersister.rewriteContent(
        '<img src="$longPath"> <img src=\'$shortPath\'>',
        {
          shortPath: 'file:///local/short.png',
          longPath: 'file:///local/long.png',
        },
      );
      expect(
          rewritten,
          '<img src="file:///local/long.png"> '
          "<img src='file:///local/short.png'>");
    });
  });
}

bool _bytesEqual(List<int> a, List<int> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}
