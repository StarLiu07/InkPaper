// ============================================================
// MI-05 · 发版就绪复验
//
// 这里用脱敏样本走一遍「真实发版用户会遇到的路」：
// * 干净安装：空库、空配置，起得来、写得进、不自己联网；
// * 1.1.149 旧库升级：旧笔记、旧附件、旧引用读得到、改得动，
//   启动与日常操作都不再打旧 Memos 地址；
// * 往返：本地 ZIP 与 WebDAV 两趟都要把旧附件带过去；
// * 重复导入：第二次导入必须跳过已有条目，不覆盖本地编辑；
// * 主动导入：用户点「从 Memos 导入」时只发读语义请求，令牌不落在
//   地址或日志里。
//
// 用模拟服务而不是真机，是为了让断言落在「请求了什么」而不是「界面看起来
// 对不对」；真机与真实服务器的情况单独记录在交付说明里。
// ============================================================

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inkpaper/config/app_config.dart' as Config;
import 'package:inkpaper/models/memos_import_source.dart';
import 'package:inkpaper/models/memos_remote_note.dart';
import 'package:inkpaper/models/webdav_config.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/backup_archive_service.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/memos_import_runner.dart';
import 'package:inkpaper/services/memos_local_importer.dart';
import 'package:inkpaper/services/memos_read_session.dart';
import 'package:inkpaper/services/unified_reference_manager.dart';
import 'package:inkpaper/services/webdav_service.dart';
import 'package:inkpaper/services/webdav_sync_engine.dart';
import 'package:inkpaper/utils/attachment_cache.dart';
import 'package:inkpaper/utils/attachment_maintenance.dart';
import 'package:inkpaper/utils/thumb_cache.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:webdav_client/webdav_client.dart' as webdav;

const String _importBaseUrl = 'https://memos.example.com';
const String _importToken = 'tok-secret-abc123';

const String legacyBaseUrl = 'https://memos.legacy-sample.invalid';
const String legacyAttachmentPath = '/file/attachments/image_123.jpg';

/// 旧库里那张图的字节。故意不用合法图片：这里只验字节有没有原样带过去。
const List<int> legacyAttachmentBytes = <int>[
  0xFF,
  0xD8,
  0xFF,
  0xE0,
  0x0A,
  0x0B,
];

/// 一台假 Memos：探测版本、验账号、分页清单都由用例自己定。
class _FakeServer {
  _FakeServer({
    this.pages = const <List<Map<String, dynamic>>>[],
  });

  final List<List<Map<String, dynamic>>> pages;

  final List<http.Request> requests = <http.Request>[];
  int listCalls = 0;

  http.Client get client => MockClient((request) async {
        requests.add(request);
        final path = request.url.path;

        if (path == '/api/v1/workspace/profile') {
          return _json(const <String, Object?>{'version': 'v0.28.0'});
        }

        if (path == '/api/v1/auth/me') {
          return _json(<String, Object?>{
            'user': <String, Object?>{'id': 'u1'},
          });
        }

        if (path.startsWith('/file/attachments/') || path.startsWith('/o/r/')) {
          return http.Response.bytes(
            const <int>[0x89, 0x50, 0x4E, 0x47],
            200,
            headers: const <String, String>{'content-type': 'image/png'},
          );
        }

        if (path == '/api/v1/memos') {
          final index = listCalls++;
          final page = index < pages.length
              ? pages[index]
              : const <Map<String, dynamic>>[];
          return _json(<String, Object?>{
            'memos': page,
            'nextPageToken': '',
          });
        }

        return _json(const <String, Object?>{}, status: 404);
      });

  String get wireDump =>
      requests.map((request) => '${request.method} ${request.url}').join('\n');
}

http.Response _json(Object body, {int status = 200}) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: const <String, String>{
        'content-type': 'application/json; charset=utf-8',
      },
    );

Map<String, dynamic> _memoJson(String id, String content) => <String, dynamic>{
      'name': 'memos/$id',
      'content': content,
      'createTime': '2026-03-01T09:00:00Z',
      'updateTime': '2026-03-02T10:00:00Z',
    };

MemosRemoteNote _remoteNote(String id, String content) => MemosRemoteNote(
      id: id,
      resourceName: 'memos/$id',
      content: content,
      createdAt: DateTime(2026, 3, 1, 9),
      updatedAt: DateTime(2026, 3, 2, 10),
      attachments: const <MemosRemoteAttachment>[],
    );

// ---------------------------------------------------------------------------
// 网络探针：把「启动时有没有偷偷联网」变成可断言的事实
// ---------------------------------------------------------------------------

class _HttpCall {
  const _HttpCall(this.method, this.url);

  final String method;
  final String url;

  @override
  String toString() => '$method $url';
}

class _BlockedHttpClient implements HttpClient {
  _BlockedHttpClient(this.calls);

  final List<_HttpCall> calls;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    calls.add(_HttpCall(method, url.toString()));
    throw const SocketException('MI-05 验证：样本内网络被拦截');
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Future<T> _withBlockedNetwork<T>(
  List<_HttpCall> calls,
  Future<T> Function() body,
) =>
    HttpOverrides.runZoned<Future<T>>(
      body,
      createHttpClient: (context) => _BlockedHttpClient(calls),
    );

/// 先证明探针真的记得到账，否则后面的「零请求」断言毫无意义。
Future<void> _expectProbeRecords(List<_HttpCall> calls) async {
  final before = calls.length;
  await expectLater(
    http.get(Uri.parse('$legacyBaseUrl/api/v1/memos')),
    throwsA(anything),
  );
  expect(
    calls.length,
    before + 1,
    reason: '网络探针没有记账，后面的「零请求」断言不可信',
  );
  expect(calls.last.url, contains('memos.legacy-sample.invalid'));
  calls.removeLast();
}

// ---------------------------------------------------------------------------
// 脱敏老库样本（与 `mi01_local_runtime_test` 同形，便于交叉比对）
// ---------------------------------------------------------------------------

Future<void> _seedLegacyLibrary(Database db) async {
  final created = DateTime(2026, 8, 12, 21, 5);

  await db.insert('notes', <String, Object?>{
    'id': 'legacy-note-1',
    'content': '旧库里的第一条笔记 #工作/复盘\n\n![图]($legacyAttachmentPath)',
    'createdAt': created.toIso8601String(),
    'updatedAt': created.toIso8601String(),
    'displayTime': created.toIso8601String(),
    'tags': '工作/复盘',
    'creator': 'starstorm',
    'is_synced': 1,
    'isPinned': 1,
    'visibility': 'PUBLIC',
    'rowStatus': 'NORMAL',
    'resourceList': jsonEncode(<Map<String, Object?>>[
      <String, Object?>{
        'id': '1',
        'name': 'attachments/image_123.jpg',
        'filename': 'image_123.jpg',
        'type': 'image/jpeg',
      },
    ]),
    'relations': jsonEncode(<Map<String, Object?>>[
      <String, Object?>{
        'memoId': 'legacy-note-1',
        'relatedMemoId': 'legacy-note-2',
        'type': 'REFERENCE',
        'synced': true,
        'createdAt': created.toIso8601String(),
      },
    ]),
    'last_sync_time': created.toIso8601String(),
    'remote_id': 'memos/101',
  });

  final older = created.subtract(const Duration(days: 1));
  await db.insert('notes', <String, Object?>{
    'id': 'legacy-note-2',
    'content': '被引用的那条旧笔记 #复盘',
    'createdAt': older.toIso8601String(),
    'updatedAt': older.toIso8601String(),
    'displayTime': older.toIso8601String(),
    'tags': '复盘',
    'creator': 'starstorm',
    'is_synced': 1,
    'isPinned': 0,
    'visibility': 'PRIVATE',
    'rowStatus': 'NORMAL',
    'resourceList': '[]',
    'relations': jsonEncode(<Map<String, Object?>>[
      <String, Object?>{
        'memoId': 'legacy-note-2',
        'relatedMemoId': 'legacy-note-1',
        'type': 'REFERENCED_BY',
        'synced': true,
        'createdAt': created.toIso8601String(),
      },
    ]),
    'remote_id': 'memos/202',
  });

  await db.insert('notes', <String, Object?>{
    'id': 'legacy-note-deleted',
    'content': '早就删掉的旧笔记',
    'createdAt': DateTime(2026, 7).toIso8601String(),
    'updatedAt': DateTime(2026, 7).toIso8601String(),
    'displayTime': DateTime(2026, 7).toIso8601String(),
    'tags': '',
    'creator': 'starstorm',
    'is_synced': 1,
    'isPinned': 0,
    'visibility': 'PRIVATE',
    'rowStatus': 'DELETED',
    'resourceList': '[]',
    'relations': '[]',
    'deleted_at': DateTime(2026, 8, 20, 10).toIso8601String(),
    'remote_id': 'memos/303',
  });
}

/// 旧版 AppConfig：带服务器地址、明文令牌、自动同步开关。
void _seedLegacyConfig() {
  SharedPreferences.setMockInitialValues(<String, Object>{
    Config.AppConfig.prefKeyAppConfig: jsonEncode(<String, Object?>{
      'isDarkMode': false,
      'themeMode': 'default',
      'fontScale': 1.0,
      'isLocalMode': false,
      'memosApiUrl': legacyBaseUrl,
      'lastToken': 'legacy-plain-token',
      'lastUsername': 'starstorm',
      'lastServerUrl': legacyBaseUrl,
      'rememberLogin': true,
      'autoLogin': true,
      'autoSyncEnabled': true,
      'syncInterval': 5,
      'defaultNoteVisibility': 'PUBLIC',
    }),
  });
}

/// 旧库那张图在附件缓存里的落点（`images/<localFileNameForAttachment>`）。
Future<Directory> _seedLegacyAttachment() async {
  final root = await Directory.systemTemp.createTemp('mi05_runtime_');
  final images = Directory('${root.path}/images')..createSync(recursive: true);
  final file = File(
    '${images.path}/${localFileNameForAttachment(legacyAttachmentPath)}',
  );
  await file.writeAsBytes(legacyAttachmentBytes);
  return images;
}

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

void _mockSecureStorage() {
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (MethodCall call) async {
    if (call.method == 'readAll') {
      return <String, String>{};
    }
    return null;
  });
}

// ---------------------------------------------------------------------------
// WebDAV：内存实现，只覆盖引擎真正会调用的方法
// ---------------------------------------------------------------------------

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this.root);

  final String root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;

  @override
  Future<String?> getTemporaryPath() async => root;

  @override
  Future<String?> getApplicationSupportPath() async => root;
}

class _FakeWebDavService implements WebDavService {
  _FakeWebDavService(this._config);

  final WebDavConfig? _config;

  final Map<String, List<int>> files = <String, List<int>>{};
  final Set<String> directories = <String>{};
  final List<String> uploads = <String>[];

  @override
  WebDavConfig? get config => _config;

  @override
  Future<void> initialize(WebDavConfig config) async {}

  @override
  Future<bool> testConnection() async => true;

  @override
  Future<void> createFolder(String path) async {
    directories.add(path);
  }

  @override
  Future<bool> exists(String path) async {
    if (files.containsKey(path)) {
      return true;
    }
    return directories.contains(path) || directories.contains('$path/');
  }

  @override
  Future<void> uploadFile(String remotePath, String content) async {
    files[remotePath] = utf8.encode(content);
    uploads.add(remotePath);
  }

  @override
  Future<void> uploadBinaryFile(String remotePath, List<int> bytes) async {
    files[remotePath] = List<int>.from(bytes);
    uploads.add(remotePath);
  }

  @override
  Future<void> uploadFileFromPath(String remotePath, String localPath) async {
    files[remotePath] = await File(localPath).readAsBytes();
    uploads.add(remotePath);
  }

  @override
  Future<String> downloadFile(String remotePath) async {
    final bytes = files[remotePath];
    if (bytes == null) {
      throw Exception('远程文件不存在：$remotePath');
    }
    return utf8.decode(bytes);
  }

  @override
  Future<List<int>> downloadBinaryFile(String remotePath) async {
    final bytes = files[remotePath];
    if (bytes == null) {
      throw Exception('远程文件不存在：$remotePath');
    }
    return List<int>.from(bytes);
  }

  @override
  Future<void> downloadFileToPath(String remotePath, String localPath) async {
    final bytes = files[remotePath];
    if (bytes == null) {
      throw Exception('远程文件不存在：$remotePath');
    }
    final target = File(localPath);
    await target.parent.create(recursive: true);
    await target.writeAsBytes(bytes);
  }

  @override
  Future<void> deleteFile(String remotePath) async {
    files.remove(remotePath);
  }

  @override
  Future<List<webdav.File>> listFiles(String path) async {
    final prefix = path.endsWith('/') ? path : '$path/';
    return files.keys
        .where((key) => key.startsWith(prefix))
        .map((key) => webdav.File(name: p.basename(key), path: key))
        .toList();
  }

  @override
  Future<webdav.File?> getFileInfo(String path) async {
    if (!files.containsKey(path)) {
      return null;
    }
    return webdav.File(name: p.basename(path), path: path);
  }

  @override
  Future<void> moveFile(String fromPath, String toPath) async {
    final bytes = files.remove(fromPath);
    if (bytes != null) {
      files[toPath] = bytes;
    }
  }

  @override
  Future<void> copyFile(
    String fromPath,
    String toPath, {
    bool overwrite = false,
  }) async {
    final bytes = files[fromPath];
    if (bytes == null) {
      throw Exception('远程文件不存在：$fromPath');
    }
    if (overwrite || !files.containsKey(toPath)) {
      files[toPath] = List<int>.from(bytes);
    }
  }

  @override
  void dispose() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database db;
  late Directory imagesDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    _mockSecureStorage();
    db = await _openMemoryDb();
    DatabaseService.debugOverrideDatabase(db);
    imagesDir = await Directory.systemTemp.createTemp('mi05_images_');
    AttachmentCache.instance.debugSetImagesDir(imagesDir.path);
  });

  tearDown(() async {
    await ThumbCache.instance.debugSettle();
    DatabaseService.debugOverrideDatabase(null);
    AttachmentCache.instance.debugSetImagesDir(null);
    await db.close();
    if (await imagesDir.exists()) {
      await imagesDir.delete(recursive: true);
    }
  });

  group('干净安装', () {
    test('MI5-01 空库空配置起得来，第一条笔记是纯本地的，全程不联网', () async {
      final calls = <_HttpCall>[];
      await _withBlockedNetwork(calls, () async {
        await _expectProbeRecords(calls);

        final provider = AppProvider();
        await provider.initializeApp();

        expect(provider.notes, isEmpty);
        expect(provider.totalNotesCount, 0);

        await provider.loadNotesFromLocal(reset: true);
        expect(provider.notes, isEmpty);

        final first = await provider.createNote('第一条本地笔记 #本地');
        expect(first.remoteId, isNull);
        expect(first.content, '第一条本地笔记 #本地');
        expect(first.tags, contains('本地'));

        final stored = await DatabaseService().getNotes();
        expect(stored, hasLength(1));
        expect(stored.single.remoteId, isNull);
        expect(stored.single.rowStatus, 'NORMAL');
      });

      expect(
        calls.where((call) => call.url.contains('memos.legacy-sample.invalid')),
        isEmpty,
        reason: '干净安装不该摸任何旧 Memos 地址',
      );
    });
  });

  group('1.1.149 旧库升级', () {
    test('MI5-02 旧笔记、旧附件、旧引用都还在，日常操作也不打旧地址', () async {
      _seedLegacyConfig();
      await _seedLegacyLibrary(db);
      final legacyImages = await _seedLegacyAttachment();
      AttachmentCache.instance.debugSetImagesDir(legacyImages.path);
      addTearDown(() async {
        if (await legacyImages.parent.exists()) {
          await legacyImages.parent.delete(recursive: true);
        }
      });

      final calls = <_HttpCall>[];
      await _withBlockedNetwork(calls, () async {
        await _expectProbeRecords(calls);

        final provider = AppProvider();
        await provider.initializeApp();

        final ids = provider.notes.map((note) => note.id).toList();
        expect(ids, containsAll(<String>['legacy-note-1', 'legacy-note-2']));
        expect(ids, isNot(contains('legacy-note-deleted')));
        expect(provider.totalNotesCount, 2);

        final first = provider.notes.firstWhere((n) => n.id == 'legacy-note-1');
        expect(first.remoteId, 'memos/101');
        expect(first.isSynced, isTrue);
        expect(first.isPinned, isTrue);
        expect(first.visibility, 'PUBLIC');
        expect(first.tags, contains('工作/复盘'));
        expect(
          first.relations.any(
            (rel) =>
                rel['type'] == 'REFERENCE' &&
                rel['relatedMemoId'] == 'legacy-note-2',
          ),
          isTrue,
        );

        // 旧附件还读得到：正文里的服务器路径能落到本地缓存文件上。
        final cached = AttachmentCache.instance.fileFor(legacyAttachmentPath);
        expect(cached, isNotNull);
        expect(cached!.existsSync(), isTrue);
        expect(await cached.readAsBytes(), legacyAttachmentBytes);

        // 改动只碰内容，来源身份与创建时间保留。
        final second =
            provider.notes.firstWhere((n) => n.id == 'legacy-note-2');
        final originalCreatedAt = second.createdAt;
        final ok = await provider.updateNote(
          second,
          '旧笔记改过的正文 #复盘\n\n![图]($legacyAttachmentPath)',
        );
        expect(ok, isTrue);
        final row = (await db.query(
          'notes',
          where: 'id = ?',
          whereArgs: <Object?>['legacy-note-2'],
        ))
            .single;
        expect(row['remote_id'], 'memos/202');
        expect(DateTime.parse(row['createdAt']! as String), originalCreatedAt);
        expect(row['content']! as String, contains('改过的正文'));

        // 引用还能建：旧库里的双向引用图没有坏掉。
        UnifiedReferenceManager().initialize(
          databaseService: DatabaseService(),
        );
        final created = await UnifiedReferenceManager()
            .createReference('legacy-note-2', 'legacy-note-1');
        expect(created, isTrue);
        final refreshed = await DatabaseService().getNoteById('legacy-note-2');
        expect(
          refreshed!.relations.any((rel) => rel['type'] == 'REFERENCE'),
          isTrue,
        );

        // 缓存失效后仍能从磁盘读回旧图（离线可用）。
        AttachmentCache.instance.invalidate();
        final afterInvalidate =
            AttachmentCache.instance.fileFor(legacyAttachmentPath);
        expect(afterInvalidate, isNotNull);
        expect(afterInvalidate!.readAsBytesSync(), legacyAttachmentBytes);
      });

      expect(
        calls.where((call) => call.url.contains('memos.legacy-sample.invalid')),
        isEmpty,
        reason: '旧配置里的地址一次都不该被请求',
      );
      expect(
        calls.where((call) => call.url.contains('/api/v1/memos')),
        isEmpty,
        reason: '启动与日常操作不该拉旧服务端清单',
      );
    });

    test('MI5-03 旧库能打进 ZIP 再解出来，图片字节原样', () async {
      await _seedLegacyLibrary(db);
      final legacyImages = await _seedLegacyAttachment();
      AttachmentCache.instance.debugSetImagesDir(legacyImages.path);
      addTearDown(() async {
        if (await legacyImages.parent.exists()) {
          await legacyImages.parent.delete(recursive: true);
        }
      });

      final service = BackupArchiveService(
        imagesDirectoryProvider: () async => legacyImages,
        tempDirectoryProvider: () async => Directory.systemTemp,
      );
      final notes = await DatabaseService().getNotes();
      expect(notes, hasLength(2));

      final built = await service.buildArchive(
        notes: notes,
        format: BackupContentFormat.json,
        includeImages: true,
      );
      expect(built.noteCount, 2);
      expect(built.imageCount, 1);
      expect(built.missingImageCount, 0);
      expect(built.bytes, isNotEmpty);

      final restored = await service.decodeArchive(built.bytes);
      expect(restored.format, BackupContentFormat.json);
      // JSON 格式把全部笔记装在一个 notes.json 条目里。
      expect(restored.entries, hasLength(1));
      expect(restored.restoredImageCount, 1);
      expect(restored.restoredLocalPaths, hasLength(1));
      final restoredFile = File(restored.restoredLocalPaths.single);
      expect(restoredFile.existsSync(), isTrue);
      expect(await restoredFile.readAsBytes(), legacyAttachmentBytes);

      final firstEntry = restored.entries.single;
      expect(firstEntry.name, endsWith('.json'));
      expect(firstEntry.content, contains('file://'));
      expect(firstEntry.content, isNot(contains(legacyAttachmentPath)));
      expect(firstEntry.content, contains('legacy-note-1'));
      expect(firstEntry.content, contains('legacy-note-2'));
    });

    test('MI5-04 旧库的附件能备份到 WebDAV 再恢复出新副本', () async {
      await _seedLegacyLibrary(db);
      final legacyImages = await _seedLegacyAttachment();
      AttachmentCache.instance.debugSetImagesDir(legacyImages.path);
      addTearDown(() async {
        if (await legacyImages.parent.exists()) {
          await legacyImages.parent.delete(recursive: true);
        }
      });

      const config = WebDavConfig(
        serverUrl: 'https://dav.example.com',
        username: 'u',
        password: 'p',
      );
      final dav = _FakeWebDavService(config);

      final backupStats =
          await WebDavSyncEngine(dav, DatabaseService()).backup();
      expect(backupStats.uploaded, 2);
      expect(backupStats.resourceUploaded, 1);
      expect(dav.files.containsKey('/InkPaper/notes.json'), isTrue);
      expect(
        dav.files.keys.where((key) => key.startsWith('/InkPaper/resources/')),
        hasLength(1),
      );

      // 换一台机器：文档目录与附件缓存都指向新根。
      final rootB = await Directory.systemTemp.createTemp('mi05_dav_b_');
      final dbB = await _openMemoryDb();
      addTearDown(() async {
        PathProviderPlatform.instance = _FakePathProvider(imagesDir.path);
        await dbB.close();
        if (await rootB.exists()) {
          await rootB.delete(recursive: true);
        }
      });
      PathProviderPlatform.instance = _FakePathProvider(rootB.path);
      AttachmentCache.instance.debugSetImagesDir(p.join(rootB.path, 'images'));
      DatabaseService.debugOverrideDatabase(dbB);

      final restoreStats =
          await WebDavSyncEngine(dav, DatabaseService()).restore();
      expect(restoreStats.resourceRestored, 1);
      expect(restoreStats.errors, 0);
      expect(restoreStats.downloaded, 2);

      final restoredNotes = await DatabaseService().getNotes();
      expect(restoredNotes, hasLength(2));
      final first = restoredNotes.firstWhere((n) => n.id == 'legacy-note-1');
      expect(first.remoteId, 'memos/101');
      expect(first.content, contains(legacyAttachmentPath));

      final cached = AttachmentCache.instance.fileFor(legacyAttachmentPath);
      expect(cached, isNotNull, reason: '恢复后应能在本机附件缓存里读到这张图');
      expect(cached!.existsSync(), isTrue);
      expect(await cached.readAsBytes(), legacyAttachmentBytes);
    });
  });

  group('重复导入', () {
    test('MI5-05 再导一次同一份清单，跳过已有条目且不覆盖本地编辑', () async {
      final importer = MemosLocalImporter(
        imagesDirectoryProvider: () async => imagesDir,
      );
      final source = MemosImportSource(
        baseUrl: _importBaseUrl,
        accountId: 'u1',
      );
      final notes = <MemosRemoteNote>[
        _remoteNote('a', '导入进来的第一条'),
        _remoteNote('b', '导入进来的第二条'),
      ];

      final first = await importer.importNotes(
        source: source,
        result: MemosNotesComplete(notes),
      );
      expect(first, isA<MemosImportCompleted>());
      expect(
        (first as MemosImportCompleted).stats.inserted,
        2,
      );

      // 本地改一条：正文与置顶都动过，第二次导入不能把它们抹掉。
      final localId = source.localIdFor('a');
      final stored = await DatabaseService().getNoteById(localId);
      expect(stored, isNotNull);
      await DatabaseService().updateNote(
        stored!.copyWith(
          content: '本地改过的正文',
          isPinned: true,
        ),
      );

      final second = await importer.importNotes(
        source: source,
        result: MemosNotesComplete(notes),
      );
      expect(second, isA<MemosImportCompleted>());
      final secondStats = (second as MemosImportCompleted).stats;
      expect(secondStats.inserted, 0);
      expect(secondStats.skippedExisting, 2);

      final after = await DatabaseService().getNoteById(localId);
      expect(after!.content, '本地改过的正文');
      expect(after.isPinned, isTrue);
      expect(await DatabaseService().getNotes(), hasLength(2));
    });
  });

  group('用户主动导入', () {
    test('MI5-06 只发读语义请求，令牌不进地址也不进日志', () async {
      final server = _FakeServer(
        pages: <List<Map<String, dynamic>>>[
          <Map<String, dynamic>>[
            _memoJson('m1', '第一条'),
            _memoJson('m2', '第二条'),
          ],
        ],
      );

      MemosReadSession? captured;
      final runner = MemosImportRunner(
        connect: ({
          required String serverUrl,
          required String accessToken,
        }) async {
          final session = await MemosReadSession.connect(
            serverUrl: serverUrl,
            accessToken: accessToken,
            client: server.client,
          );
          captured = session;
          return session;
        },
        importerFor: (session) => MemosLocalImporter(
          imagesDirectoryProvider: () async => imagesDir,
        ),
      );

      final summary = await runner.run(
        serverUrl: _importBaseUrl,
        accessToken: _importToken,
        scope: MemosImportScopePreset.recent,
      );

      expect(summary.outcome, MemosImportOutcome.completed);
      expect(summary.isSuccess, isTrue);
      expect(summary.stats.inserted, 2);
      expect(await DatabaseService().getNotes(), hasLength(2));

      final records = captured!.requestLog;
      expect(records, isNotEmpty);
      for (final record in records) {
        final readOnly = record.method == 'GET' ||
            (record.method == 'POST' &&
                record.url.endsWith('/api/v1/auth/status'));
        expect(
          readOnly,
          isTrue,
          reason: '只读会话发了非读语义请求：${record.method} ${record.url}',
        );
        expect(record.url.contains(_importToken), isFalse);
      }

      // 版本探测是公开端点，不该带令牌。
      final profile = records.firstWhere(
        (record) => record.url.contains('/api/v1/workspace/profile'),
      );
      expect(profile.sentCredentials, isFalse);

      // 清单接口是 GET，令牌只在请求头里，URL 文本里看不到。
      expect(server.wireDump.contains(_importToken), isFalse);
      expect(summary.accountLabel, 'u1');
      expect(summary.serverLabel, _importBaseUrl);
    });
  });
}
