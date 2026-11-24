// ============================================================
// MI-01 · 拆掉 Memos 双向同步之后的实际运行路径
//
// 两套样本，都跑在真 SQLite（sqflite_common_ffi，内存库）上：
//   A. 新装：空库 + 空配置 —— 启动 → 首页刷新 → 增改删 → 置顶 → 引用 → 回收站
//   B. 老库：命中过 Memos 的本地库（remote_id / is_synced / PUBLIC /
//      服务端附件路径 / 双向引用 / 回收站里还有一条）+ 完整旧账号配置
//
// 关键断言：
//   1. 老库的笔记 ID、remote_id、引用、已有本地附件在整套操作后仍然可用；
//   2. 这些操作对样本里的旧 Memos 地址「零请求」——探针会先自检能记账。
// ============================================================

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:inkpaper/config/app_config.dart' as Config;
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/unified_reference_manager.dart';
import 'package:inkpaper/utils/attachment_cache.dart';
import 'package:inkpaper/utils/attachment_maintenance.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// ─── 网络探针 ────────────────────────────────────────────────────────────────
//
// 每次真正要建连接时记一笔，然后按「网络不可达」失败：既证明流程没有发请求，
// 也保证万一发了也不会真的打到线上。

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
    throw const SocketException('MI-01 验证：样本内网络被拦截');
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);

  @override
  void close({bool force = false}) {}

  // 其余成员（超时、UA、鉴权回调…）都不该在「只记录不发送」的实现里被读到。
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

// ─── 样本数据 ────────────────────────────────────────────────────────────────

/// 旧库里写死过的服务器地址：只用来当「请求不该出现在这里」的哨兵。
const String legacyBaseUrl = 'https://memos.legacy-sample.invalid';

/// 旧版正文里的服务端附件路径（本机缓存过一份副本）。
const String legacyAttachmentPath = '/file/attachments/image_123.jpg';

/// 老库的三条笔记：一条正常置顶+带引用，一条被引用，一条已在回收站。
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

  await db.insert('notes', <String, Object?>{
    'id': 'legacy-note-2',
    'content': '被引用的那条旧笔记 #复盘',
    'createdAt': created.subtract(const Duration(days: 1)).toIso8601String(),
    'updatedAt': created.subtract(const Duration(days: 1)).toIso8601String(),
    'displayTime': created.subtract(const Duration(days: 1)).toIso8601String(),
    'tags': '复盘',
    'creator': 'starstorm',
    'is_synced': 1,
    'isPinned': 0,
    'visibility': 'PRIVATE',
    'rowStatus': 'NORMAL',
    'resourceList': '[]',
    'relations': jsonEncode(<Map<String, Object?>>[
      <String, Object?>{
        'memoId': 'legacy-note-1',
        'relatedMemoId': 'legacy-note-2',
        'type': 'REFERENCED_BY',
        'synced': true,
        'createdAt': created.toIso8601String(),
      },
    ]),
    'last_sync_time': created.toIso8601String(),
    'remote_id': 'memos/202',
  });

  final deletedAt = DateTime(2026, 8, 20, 10);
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
    'deleted_at': deletedAt.toIso8601String(),
    'remote_id': 'memos/303',
  });
}

/// 旧版本写进 SharedPreferences 的账号配置。
Future<void> _seedLegacyConfig() async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    Config.AppConfig.prefKeyAppConfig: jsonEncode(<String, dynamic>{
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

/// 旧版本离线缓存下来的服务端附件副本（`images/memos_*` 命名）。
Future<Directory> _seedLegacyAttachment() async {
  final root = await Directory.systemTemp.createTemp('mi01_runtime_');
  final images = Directory('${root.path}/images')..createSync(recursive: true);
  final file = File(
    '${images.path}/${localFileNameForAttachment(legacyAttachmentPath)}',
  );
  await file.writeAsBytes(<int>[0xFF, 0xD8, 0xFF, 0xE0, 0x0A, 0x0B]);
  return images;
}

// ─── 环境 ────────────────────────────────────────────────────────────────────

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
      .setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'readAll') {
      return <String, String>{};
    }
    return null;
  });
}

/// 在当前 zone 里装上探针：之后任何 `HttpClient` 都会记账并失败。
Future<T> _withBlockedNetwork<T>(
  List<_HttpCall> calls,
  Future<T> Function() body,
) =>
    HttpOverrides.runZoned<Future<T>>(
      body,
      createHttpClient: (context) => _BlockedHttpClient(calls),
    );

/// 探针自检：先证明它真的能记账，后面「零请求」才有意义。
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

List<String> _idsOf(Iterable<Note> notes) =>
    notes.map((note) => note.id).toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database db;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    _mockSecureStorage();
    db = await _openMemoryDb();
    DatabaseService.debugOverrideDatabase(db);
  });

  tearDown(() async {
    DatabaseService.debugOverrideDatabase(null);
    AttachmentCache.instance.debugSetImagesDir(null);
    await db.close();
  });

  group('MI-01 新装样本', () {
    test('启动 → 刷新 → 增改删 → 置顶 → 引用 → 回收站，全程不发 Memos 请求', () async {
      final calls = <_HttpCall>[];

      await _withBlockedNetwork(calls, () async {
        await _expectProbeRecords(calls);

        final provider = AppProvider();
        await provider.initializeApp();

        // 空库启动：没有笔记也不该报错，更不该写出任何账号字段
        expect(provider.notes, isEmpty);
        expect(provider.totalNotesCount, 0);

        // 首页下拉刷新走的是同一条本地路径
        await provider.loadNotesFromLocal(reset: true);
        expect(provider.notes, isEmpty);

        // ── 新建 ────────────────────────────────────────────────
        final first = await provider.createNote('第一条本地笔记 #本地');
        expect(_idsOf(provider.notes), contains(first.id));
        expect(first.remoteId, isNull, reason: '本地新笔记不该带服务端 id');

        final second = await provider.createNote('第二条 #本地');
        expect(provider.notes, hasLength(2));

        // ── 修改 ────────────────────────────────────────────────
        expect(await provider.updateNote(second, '第二条改过了 #本地'), isTrue);
        final secondRow = (await db.query(
          'notes',
          where: 'id = ?',
          whereArgs: <Object?>[second.id],
        ))
            .single;
        expect(secondRow['content'], '第二条改过了 #本地');
        expect(secondRow['remote_id'], isNull);

        // ── 置顶 ────────────────────────────────────────────────
        final refreshedSecond = provider.notes.firstWhere(
          (note) => note.id == second.id,
        );
        expect(await provider.togglePinStatus(refreshedSecond), isTrue);
        expect(provider.notes.first.id, second.id, reason: '置顶后排在最前');
        final pinnedRow = (await db.query(
          'notes',
          where: 'id = ?',
          whereArgs: <Object?>[second.id],
        ))
            .single;
        expect(pinnedRow['isPinned'], 1);

        // ── 引用 ────────────────────────────────────────────────
        expect(
          await UnifiedReferenceManager().createReference(first.id, second.id),
          isTrue,
        );
        final sourceRow = (await db.query(
          'notes',
          where: 'id = ?',
          whereArgs: <Object?>[first.id],
        ))
            .single;
        final targetRow = (await db.query(
          'notes',
          where: 'id = ?',
          whereArgs: <Object?>[second.id],
        ))
            .single;
        expect(sourceRow['relations'], contains('REFERENCE'));
        expect(targetRow['relations'], contains('REFERENCED_BY'));

        // ── 删除 + 回收站 ───────────────────────────────────────
        expect(await provider.deleteNote(first.id), isTrue);
        expect(_idsOf(provider.notes), isNot(contains(first.id)));
        expect(
          _idsOf(await provider.loadRecentlyDeletedNotes()),
          contains(first.id),
        );
        expect(await provider.restoreRecentlyDeletedNote(first.id), isTrue);
        expect(_idsOf(provider.notes), contains(first.id));

        // 彻底删除：行没了，历史版本也清掉
        expect(await provider.deleteNote(first.id), isTrue);
        expect(await provider.purgeRecentlyDeletedNote(first.id), isTrue);
        expect(
          await db.query(
            'notes',
            where: 'id = ?',
            whereArgs: <Object?>[first.id],
          ),
          isEmpty,
        );

        // 删除时清掉了对端关系，剩下的笔记仍然可读
        expect(_idsOf(provider.notes), <String>[second.id]);

        expect(
          calls.where(
            (call) => call.url.contains('memos.legacy-sample.invalid'),
          ),
          isEmpty,
        );
        expect(
          calls.where((call) => call.url.contains('/api/v1/memos')),
          isEmpty,
          reason: 'Memos 协议只读适配不该被运行路径触发',
        );
      });
    });
  });

  group('MI-01 旧账号配置', () {
    test('启动不会把账号字段写回配置', () async {
      await _seedLegacyConfig();

      await _withBlockedNetwork(<_HttpCall>[], () async {
        final provider = AppProvider();
        await provider.initializeApp();
      });

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(Config.AppConfig.prefKeyAppConfig) ?? '';
      expect(raw, isNotEmpty);
      for (final key in <String>[
        'memosApiUrl',
        'lastToken',
        'lastServerUrl',
        'autoSyncEnabled',
        'isLocalMode',
      ]) {
        expect(raw.contains('"$key"'), isFalse, reason: '配置里又长回了 $key');
      }
      expect(raw.contains('legacy-plain-token'), isFalse);
    });
  });

  group('MI-01 老库样本', () {
    test('旧笔记 ID / remote_id / 引用 / 本地附件在整套操作后仍然可用', () async {
      await _seedLegacyConfig();
      await _seedLegacyLibrary(db);
      final imagesDir = await _seedLegacyAttachment();
      AttachmentCache.instance.debugSetImagesDir(imagesDir.path);
      addTearDown(() async {
        if (await imagesDir.parent.exists()) {
          await imagesDir.parent.delete(recursive: true);
        }
      });

      final calls = <_HttpCall>[];

      await _withBlockedNetwork(calls, () async {
        await _expectProbeRecords(calls);

        // ── 启动 ────────────────────────────────────────────────
        final provider = AppProvider();
        await provider.initializeApp();

        expect(
          _idsOf(provider.notes),
          containsAll(<String>['legacy-note-1', 'legacy-note-2']),
        );
        expect(_idsOf(provider.notes), isNot(contains('legacy-note-deleted')));
        expect(provider.totalNotesCount, 2);

        final first = provider.notes.firstWhere(
          (note) => note.id == 'legacy-note-1',
        );
        expect(first.remoteId, 'memos/101', reason: '旧 id 不该被拆同步改写');
        expect(first.isSynced, isTrue);
        expect(first.isPinned, isTrue);
        expect(first.visibility, 'PUBLIC');
        expect(first.tags, contains('工作/复盘'));
        expect(
          first.relations.any(
            (relation) =>
                relation['type'] == 'REFERENCE' &&
                relation['relatedMemoId'] == 'legacy-note-2',
          ),
          isTrue,
          reason: '旧引用关系要原样读出来',
        );

        // 旧附件本机有副本 → 直接可读（不再回源服务器）
        final cached = AttachmentCache.instance.fileFor(legacyAttachmentPath);
        expect(cached, isNotNull, reason: '已有本地附件不能失效');
        expect(cached!.existsSync(), isTrue);

        // ── 首页刷新 ────────────────────────────────────────────
        await provider.loadNotesFromLocal(reset: true);
        expect(provider.notes, hasLength(2));
        expect(
          provider.notes.map((note) => note.remoteId),
          containsAll(<String>['memos/101', 'memos/202']),
        );

        // ── 修改旧笔记 ──────────────────────────────────────────
        final second = provider.notes.firstWhere(
          (note) => note.id == 'legacy-note-2',
        );
        final originalCreatedAt = second.createdAt;
        expect(
          await provider.updateNote(
            second,
            '旧笔记改过的正文 #复盘\n\n![图]($legacyAttachmentPath)',
          ),
          isTrue,
        );
        final updatedRow = (await db.query(
          'notes',
          where: 'id = ?',
          whereArgs: <Object?>['legacy-note-2'],
        ))
            .single;
        expect(updatedRow['id'], 'legacy-note-2');
        expect(updatedRow['remote_id'], 'memos/202');
        expect(
          DateTime.parse(updatedRow['createdAt']! as String),
          originalCreatedAt,
          reason: '改正文不能动 createdAt',
        );
        expect(updatedRow['content'], contains('改过的正文'));

        // ── 置顶旧笔记 ──────────────────────────────────────────
        final pinnedTarget = provider.notes.firstWhere(
          (note) => note.id == 'legacy-note-2',
        );
        expect(await provider.togglePinStatus(pinnedTarget), isTrue);
        final pinnedRow = (await db.query(
          'notes',
          where: 'id = ?',
          whereArgs: <Object?>['legacy-note-2'],
        ))
            .single;
        expect(pinnedRow['isPinned'], 1);
        expect(pinnedRow['remote_id'], 'memos/202');
        expect(pinnedRow['relations'], contains('REFERENCED_BY'));

        // ── 新建本地引用 ────────────────────────────────────────
        expect(
          await UnifiedReferenceManager()
              .createReference('legacy-note-2', 'legacy-note-1'),
          isTrue,
        );
        final backReferenceRow = (await db.query(
          'notes',
          where: 'id = ?',
          whereArgs: <Object?>['legacy-note-2'],
        ))
            .single;
        expect(backReferenceRow['relations'], contains('REFERENCE'));
        expect(backReferenceRow['remote_id'], 'memos/202');

        // ── 删除 + 从回收站恢复 ─────────────────────────────────
        expect(await provider.deleteNote('legacy-note-2'), isTrue);
        expect(_idsOf(provider.notes), isNot(contains('legacy-note-2')));

        final trash = await provider.loadRecentlyDeletedNotes();
        expect(
          _idsOf(trash),
          containsAll(<String>['legacy-note-2', 'legacy-note-deleted']),
        );

        expect(
          await provider.restoreRecentlyDeletedNote('legacy-note-2'),
          isTrue,
        );
        expect(_idsOf(provider.notes), contains('legacy-note-2'));

        final restored = provider.notes.firstWhere(
          (note) => note.id == 'legacy-note-2',
        );
        expect(restored.remoteId, 'memos/202');

        // 恢复旧回收站里那条也还能用
        expect(
          await provider.restoreRecentlyDeletedNote('legacy-note-deleted'),
          isTrue,
        );
        expect(_idsOf(provider.notes), contains('legacy-note-deleted'));

        // ── 彻底删除（只影响被删的那条） ────────────────────────
        expect(await provider.deleteNote('legacy-note-deleted'), isTrue);
        expect(
          await provider.purgeRecentlyDeletedNote('legacy-note-deleted'),
          isTrue,
        );
        expect(
          await db.query(
            'notes',
            where: 'id = ?',
            whereArgs: <Object?>['legacy-note-deleted'],
          ),
          isEmpty,
        );

        // 附件在整套操作之后仍然可读
        AttachmentCache.instance.invalidate();
        final cachedAgain = AttachmentCache.instance.fileFor(
          legacyAttachmentPath,
        );
        expect(cachedAgain, isNotNull);
        expect(await cachedAgain!.readAsBytes(), isNotEmpty);

        // ── 网络断言 ────────────────────────────────────────────
        expect(
          calls.where(
            (call) => call.url.contains('memos.legacy-sample.invalid'),
          ),
          isEmpty,
          reason: '启动/刷新/增改删/置顶/引用/回收站都不该再打旧 Memos 地址',
        );
        expect(
          calls.where((call) => call.url.contains('/api/v1/memos')),
          isEmpty,
        );
      });
    });
  });
}
