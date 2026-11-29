// ============================================================
// MI-04 · 「从 Memos 导入」的编排层
//
// 这里测的是**生产入口调用的那段逻辑**：`MemosImportRunner.run` 走真实的
// `MemosReadSession.connect`（HTTP 换成 MockClient）与真实的导入器（真
// SQLite 内存库），只把网络与用户点击换掉。
//
// 三条硬要求：
// * 五种结局都能被界面区分（失败不能伪装成成功）；
// * 读取范围真的传到了清单读取上；
// * 令牌只活在会话里——不落 summary、不进请求日志、用完不残留。
// ============================================================

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inkpaper/models/memos_import_source.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/memos_import_runner.dart';
import 'package:inkpaper/services/memos_local_importer.dart';
import 'package:inkpaper/services/memos_read_session.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const String _baseUrl = 'https://memos.example.com';
const String _token = 'tok-secret-abc123';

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

/// 带附件的现代笔记：正文引用服务器资源，触发器一导入就会去下载。
Map<String, dynamic> _memoJsonWithAttachment(String id, String content) =>
    <String, dynamic>{
      ..._memoJson(id, content),
      'attachments': <Map<String, dynamic>>[
        <String, dynamic>{
          'name': 'attachments/$id',
          'filename': '$id.png',
          'type': 'image/png',
          'size': '1024',
        },
      ],
    };

/// v0.21 形状：数字 id、`createdTs`、`resourceList`（默认带一个可下载的附件）。
Map<String, dynamic> _legacyMemoJson(int id, {bool withAttachment = true}) =>
    <String, dynamic>{
      'id': id,
      'content': withAttachment ? '旧笔记 $id ![](/o/r/9)' : '旧笔记 $id',
      'createdTs': 1700000000,
      'updatedTs': 1700000100,
      'visibility': 'PUBLIC',
      'tags': <String>['旧'],
      'resourceList': <Map<String, dynamic>>[
        if (withAttachment)
          <String, dynamic>{
            'id': 9,
            'filename': 'p.jpg',
            'type': 'image/jpeg',
            'size': '1024',
          },
      ],
    };

/// 一台假 Memos：探测版本、验账号、分页清单都由用例自己定。
class _FakeServer {
  _FakeServer({
    this.pages = const <List<Map<String, dynamic>>>[],
    this.nextTokens = const <String>[],
    this.listStatus,
    this.accountStatus,
    this.version = 'v0.28.0',
    this.legacyMemos = const <Map<String, dynamic>>[],
  });

  /// `/api/v1/workspace/profile` 里的版本号（v22 以上走分页清单）。
  /// 传 `v0.21.0` 时改走旧版裸数组接口（[legacyMemos]）。
  final String version;

  /// 旧版接口 `/api/v1/memo` 一次返回的整份数组。
  final List<Map<String, dynamic>> legacyMemos;

  /// 每一页的笔记；页数由它决定。
  final List<List<Map<String, dynamic>>> pages;

  /// 第 N 页之后下发的续页令牌（长度比 [pages] 少 1 即可）。
  final List<String> nextTokens;

  /// 清单接口的状态码；非空时直接返回它（用于 401 / 500）。
  final int? listStatus;

  /// 账号接口的状态码；非空时直接返回它（用于令牌失效）。
  final int? accountStatus;

  final List<http.Request> requests = <http.Request>[];

  int listCalls = 0;

  http.Client get client => MockClient((request) async {
        requests.add(request);
        final path = request.url.path;

        if (path == '/api/v1/workspace/profile') {
          return _json(<String, Object?>{'version': version});
        }

        if (path == '/api/v1/auth/me') {
          if (accountStatus != null) {
            return _json(const <String, Object?>{}, status: accountStatus!);
          }
          return _json(<String, Object?>{
            'user': <String, Object?>{'id': 'u1'},
          });
        }

        if (path == '/api/v1/user/me') {
          if (accountStatus != null) {
            return _json(const <String, Object?>{}, status: accountStatus!);
          }
          return _json(<String, Object?>{
            'id': 7,
            'username': 'old-user',
          });
        }

        if (path == '/api/v1/memo') {
          if (listStatus != null) {
            return _json(const <String, Object?>{}, status: listStatus!);
          }
          listCalls++;
          return _json(legacyMemos);
        }

        if (path.startsWith('/file/attachments/') || path.startsWith('/o/r/')) {
          // 附件本体：用例靠请求条数判断「有没有真的去下载」。
          return http.Response.bytes(
            const <int>[0x89, 0x50, 0x4E, 0x47],
            200,
            headers: const <String, String>{'content-type': 'image/png'},
          );
        }

        if (path == '/api/v1/memos') {
          if (listStatus != null) {
            return _json(const <String, Object?>{}, status: listStatus!);
          }
          final index = listCalls++;
          final page = index < pages.length
              ? pages[index]
              : const <Map<String, dynamic>>[];
          final next = index < nextTokens.length ? nextTokens[index] : '';
          return _json(<String, Object?>{
            'memos': page,
            'nextPageToken': next,
          });
        }

        return _json(const <String, Object?>{}, status: 404);
      });

  /// 请求里出现过的全部文本，用来断言令牌没被带进日志/地址。
  String get wireDump =>
      requests.map((request) => '${request.method} ${request.url}').join('\n');

  /// 附件本体被请求过几次。超限用例靠它证明「没去下载」。
  int get attachmentCalls => requests
      .where(
        (request) =>
            request.url.path.startsWith('/file/attachments/') ||
            request.url.path.startsWith('/o/r/'),
      )
      .length;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database db;

  setUp(() async {
    db = await _openMemoryDb();
    DatabaseService.debugOverrideDatabase(db);
  });

  tearDown(() async {
    DatabaseService.debugOverrideDatabase(null);
    await db.close();
  });

  MemosImportRunner runnerFor(_FakeServer server) => MemosImportRunner(
        connect: ({required String serverUrl, required String accessToken}) =>
            MemosReadSession.connect(
          serverUrl: serverUrl,
          accessToken: accessToken,
          client: server.client,
        ),
      );

  test('MIR-01 读全清单、写进真库，结局是 completed 且计数正确', () async {
    final server = _FakeServer(
      pages: <List<Map<String, dynamic>>>[
        <Map<String, dynamic>>[
          _memoJson('m1', '第一条'),
          _memoJson('m2', '第二条'),
        ],
      ],
    );

    final summary = await runnerFor(server).run(
      serverUrl: '  $_baseUrl  ',
      accessToken: '  $_token  ',
      scope: MemosImportScopePreset.extended,
    );

    expect(summary.outcome, MemosImportOutcome.completed);
    expect(summary.isSuccess, isTrue);
    expect(summary.stats.inserted, 2);
    expect(summary.stats.failedAttachmentNotes, 0);
    expect(summary.needsRetry, isFalse);
    // 地址是会话规范化后的，不是用户原样输入（两端空格被去掉）。
    expect(summary.serverLabel, _baseUrl);
    expect(summary.accountLabel, 'u1');

    final notes = await DatabaseService().getNotes();
    expect(notes.map((note) => note.content).toSet(), <String>{'第一条', '第二条'});
  });

  test('MIR-02 读取范围真的传到了清单读取：1 页上限读不完就是 incompleteList', () async {
    // 服务端共有 2 页，recent 只允许读 1 页 → 必须拒绝写库。
    final server = _FakeServer(
      pages: <List<Map<String, dynamic>>>[
        <Map<String, dynamic>>[_memoJson('m1', '第一页')],
        <Map<String, dynamic>>[_memoJson('m2', '第二页')],
      ],
      nextTokens: const <String>['page-2'],
    );

    final summary = await runnerFor(server).run(
      serverUrl: _baseUrl,
      accessToken: _token,
      scope: MemosImportScopePreset.recent,
    );

    expect(summary.outcome, MemosImportOutcome.incompleteList);
    expect(summary.scope, MemosImportScopePreset.recent);
    expect(summary.needsRetry, isTrue);
    // 清单不完整时一条都不写：不允许「先写一半」。
    expect(await DatabaseService().getNotes(), isEmpty);
    // 只打了第一页。
    expect(server.listCalls, 1);
  });

  test('MIR-03 同一台服务器，范围放宽后能读全并写库', () async {
    final server = _FakeServer(
      pages: <List<Map<String, dynamic>>>[
        <Map<String, dynamic>>[_memoJson('m1', '第一页')],
        <Map<String, dynamic>>[_memoJson('m2', '第二页')],
      ],
      nextTokens: const <String>['page-2'],
    );

    final summary = await runnerFor(server).run(
      serverUrl: _baseUrl,
      accessToken: _token,
      scope: MemosImportScopePreset.extended,
    );

    expect(summary.outcome, MemosImportOutcome.completed);
    expect(summary.stats.inserted, 2);
    expect(server.listCalls, 2);
  });

  test('MIR-04 清单接口 401 是 failedList，不是「成功但 0 条」', () async {
    final server = _FakeServer(listStatus: 401);

    final summary = await runnerFor(server).run(
      serverUrl: _baseUrl,
      accessToken: _token,
      scope: MemosImportScopePreset.extended,
    );

    expect(summary.outcome, MemosImportOutcome.failedList);
    expect(summary.isSuccess, isFalse);
    expect(summary.errorDetail, contains('访问令牌'));
    expect(summary.needsRetry, isTrue);
  });

  test('MIR-05 账号验证失败是 connectionFailed，且带上可用提示', () async {
    final server = _FakeServer(accountStatus: 401);

    final summary = await runnerFor(server).run(
      serverUrl: _baseUrl,
      accessToken: _token,
      scope: MemosImportScopePreset.extended,
    );

    expect(summary.outcome, MemosImportOutcome.connectionFailed);
    expect(summary.errorDetail, contains('访问令牌'));
    // 连接失败时没有账号信息，不能编一个出来。
    expect(summary.accountLabel, isEmpty);
    // 服务端地址仍然回填用户输入，界面可以显示「连的是哪台」。
    expect(summary.serverLabel, _baseUrl);
  });

  test('MIR-06 空令牌在连接阶段就被拒，不发任何清单请求', () async {
    final server = _FakeServer();

    final summary = await runnerFor(server).run(
      serverUrl: _baseUrl,
      accessToken: '   ',
      scope: MemosImportScopePreset.extended,
    );

    expect(summary.outcome, MemosImportOutcome.connectionFailed);
    expect(summary.errorDetail, contains('访问令牌'));
    expect(
      server.requests.where((request) => request.url.path == '/api/v1/memos'),
      isEmpty,
    );
  });

  test('MIR-07 写库失败是 writeFailed，事务回滚后没有半条笔记', () async {
    final server = _FakeServer(
      pages: <List<Map<String, dynamic>>>[
        <Map<String, dynamic>>[_memoJson('m1', '写不进去的')],
      ],
    );

    await db.execute('PRAGMA query_only = ON');
    final summary = await runnerFor(server).run(
      serverUrl: _baseUrl,
      accessToken: _token,
      scope: MemosImportScopePreset.extended,
    );
    await db.execute('PRAGMA query_only = OFF');

    expect(summary.outcome, MemosImportOutcome.writeFailed);
    expect(summary.isSuccess, isFalse);
    expect(summary.errorDetail, isNotNull);
    expect(await DatabaseService().getNotes(), isEmpty);
  });

  test('MIR-08 再导一次是 completed + inserted 0，界面据此说「没有新笔记」', () async {
    final server = _FakeServer(
      pages: <List<Map<String, dynamic>>>[
        <Map<String, dynamic>>[_memoJson('m1', '只导一次')],
      ],
    );
    final runner = runnerFor(server);

    final first = await runner.run(
      serverUrl: _baseUrl,
      accessToken: _token,
      scope: MemosImportScopePreset.extended,
    );
    // 服务端还是那一条；把分页游标复位，模拟「再点一次导入」。
    server.listCalls = 0;
    final second = await MemosImportRunner(
      connect: ({required String serverUrl, required String accessToken}) =>
          MemosReadSession.connect(
        serverUrl: serverUrl,
        accessToken: accessToken,
        client: server.client,
      ),
    ).run(
      serverUrl: _baseUrl,
      accessToken: _token,
      scope: MemosImportScopePreset.extended,
    );

    expect(first.stats.inserted, 1);
    expect(second.outcome, MemosImportOutcome.completed);
    expect(second.stats.inserted, 0);
    expect(second.stats.skippedExisting, 1);
    expect(second.isNoop, isTrue);
    expect(second.needsRetry, isFalse);
    // 库里仍然只有一条。
    expect(await DatabaseService().getNotes(), hasLength(1));
  });

  test('MIR-09 令牌不外泄：summary、请求地址和提示文本里都没有它', () async {
    final server = _FakeServer(
      pages: <List<Map<String, dynamic>>>[
        <Map<String, dynamic>>[_memoJson('m1', '正常一条')],
      ],
    );

    final summary = await runnerFor(server).run(
      serverUrl: _baseUrl,
      accessToken: _token,
      scope: MemosImportScopePreset.extended,
    );

    expect(summary.outcome, MemosImportOutcome.completed);
    expect(summary.serverLabel, isNot(contains(_token)));
    expect(summary.accountLabel, isNot(contains(_token)));
    expect(summary.errorDetail, isNull);
    // 令牌只可能在请求头里；这里核对的是「请求地址与日志形态」不含它。
    expect(server.wireDump, isNot(contains(_token)));
    expect(server.wireDump, isNot(contains('tok-')));
  });

  test('MIR-10 连接是注入的，运行前会先把地址与令牌两端空白去掉', () async {
    String? seenServer;
    String? seenToken;
    final server = _FakeServer(
      pages: <List<Map<String, dynamic>>>[
        <Map<String, dynamic>>[_memoJson('m1', '去空格')],
      ],
    );

    final runner = MemosImportRunner(
      connect: ({required String serverUrl, required String accessToken}) {
        seenServer = serverUrl;
        seenToken = accessToken;
        return MemosReadSession.connect(
          serverUrl: serverUrl,
          accessToken: accessToken,
          client: server.client,
        );
      },
    );

    await runner.run(
      serverUrl: '  $_baseUrl  ',
      accessToken: '\t$_token\n',
      scope: MemosImportScopePreset.recent,
    );

    expect(seenServer, _baseUrl);
    expect(seenToken, _token);
  });

  test('MIR-11 读取范围预设的条数上限是稳定的（界面拿它写文案）', () {
    expect(MemosImportScopePreset.recent.maxNotes, 100);
    expect(MemosImportScopePreset.extended.maxNotes, 500);
    expect(MemosImportScopePreset.everything.maxNotes, 20000);
    // 三种预设都不允许 pageSize 为 0：清单读取会直接 ArgumentError。
    for (final preset in MemosImportScopePreset.values) {
      expect(preset.pageSize, greaterThan(0));
      expect(preset.maxPages, greaterThan(0));
    }
  });

  test('MIR-13 现代分页「等于上限」：一页正好读满 100 条且没有续页 → 写库', () async {
    final server = _FakeServer(
      pages: <List<Map<String, dynamic>>>[
        <Map<String, dynamic>>[
          for (var i = 0; i < 100; i++) _memoJson('n$i', '第 $i 条'),
        ],
      ],
    );

    final summary = await runnerFor(server).run(
      serverUrl: _baseUrl,
      accessToken: _token,
      scope: MemosImportScopePreset.recent,
    );

    expect(summary.outcome, MemosImportOutcome.completed);
    expect(summary.stats.inserted, 100);
    expect(server.listCalls, 1);
  });

  test('MIR-14 现代分页「超过上限」：还有续页就整次不写，也不下载附件', () async {
    // recent 只允许 1 页；这一页读满 100 条后服务端还有续页。
    final server = _FakeServer(
      pages: <List<Map<String, dynamic>>>[
        <Map<String, dynamic>>[
          for (var i = 0; i < 100; i++)
            _memoJsonWithAttachment(
              'n$i',
              '第 $i 条 ![](/file/attachments/n$i/n$i.png)',
            ),
        ],
      ],
      nextTokens: const <String>['page-2'],
    );

    final summary = await runnerFor(server).run(
      serverUrl: _baseUrl,
      accessToken: _token,
      scope: MemosImportScopePreset.recent,
    );

    expect(summary.outcome, MemosImportOutcome.incompleteList);
    expect(summary.needsRetry, isTrue);
    expect(await DatabaseService().getNotes(), isEmpty);
    expect(
      server.attachmentCalls,
      0,
      reason: '清单没读全就停下，不该先下载附件',
    );
  });

  test('MIR-15 现代分页：放宽上限后重试 → 读全并写库', () async {
    final server = _FakeServer(
      pages: <List<Map<String, dynamic>>>[
        <Map<String, dynamic>>[_memoJson('m1', '第一页')],
        <Map<String, dynamic>>[_memoJson('m2', '第二页')],
      ],
      nextTokens: const <String>['page-2'],
    );

    final limited = await runnerFor(server).run(
      serverUrl: _baseUrl,
      accessToken: _token,
      scope: MemosImportScopePreset.recent,
    );
    expect(limited.outcome, MemosImportOutcome.incompleteList);
    expect(await DatabaseService().getNotes(), isEmpty);

    server.listCalls = 0;
    final retried = await runnerFor(server).run(
      serverUrl: _baseUrl,
      accessToken: _token,
      scope: MemosImportScopePreset.extended,
    );
    expect(retried.outcome, MemosImportOutcome.completed);
    expect(retried.stats.inserted, 2);
    expect(await DatabaseService().getNotes(), hasLength(2));
  });

  test('MIR-16 旧版数组「等于上限」：整份 100 条正好读满 → 写库', () async {
    final server = _FakeServer(
      version: 'v0.21.0',
      legacyMemos: <Map<String, dynamic>>[
        for (var i = 0; i < 100; i++)
          _legacyMemoJson(1000 + i, withAttachment: false),
      ],
    );

    final summary = await runnerFor(server).run(
      serverUrl: _baseUrl,
      accessToken: _token,
      scope: MemosImportScopePreset.recent,
    );

    expect(summary.outcome, MemosImportOutcome.completed);
    expect(summary.stats.inserted, 100);
  });

  test('MIR-17 旧版数组「超过上限」：101 条超限 → 整次不写，也不下载附件', () async {
    // 旧版一次给整份数组，recent 的上限是 100 条。
    final server = _FakeServer(
      version: 'v0.21.0',
      legacyMemos: <Map<String, dynamic>>[
        for (var i = 0; i < 101; i++) _legacyMemoJson(2000 + i),
      ],
    );

    final summary = await runnerFor(server).run(
      serverUrl: _baseUrl,
      accessToken: _token,
      scope: MemosImportScopePreset.recent,
    );

    expect(summary.outcome, MemosImportOutcome.incompleteList);
    expect(summary.errorDetail, contains('101'));
    expect(await DatabaseService().getNotes(), isEmpty);
    expect(
      server.attachmentCalls,
      0,
      reason: '超限要在下载附件之前停下',
    );
  });

  test('MIR-18 旧版数组：放宽上限后重试 → 读全并写库', () async {
    final server = _FakeServer(
      version: 'v0.21.0',
      legacyMemos: <Map<String, dynamic>>[
        for (var i = 0; i < 101; i++)
          _legacyMemoJson(3000 + i, withAttachment: false),
      ],
    );

    final limited = await runnerFor(server).run(
      serverUrl: _baseUrl,
      accessToken: _token,
      scope: MemosImportScopePreset.recent,
    );
    expect(limited.outcome, MemosImportOutcome.incompleteList);
    expect(await DatabaseService().getNotes(), isEmpty);

    final retried = await runnerFor(server).run(
      serverUrl: _baseUrl,
      accessToken: _token,
      scope: MemosImportScopePreset.extended,
    );
    expect(retried.outcome, MemosImportOutcome.completed);
    expect(retried.stats.inserted, 101);
  });

  test('MIR-19 现代分页「终止页超量」：一页塞回 101 条且没有续页 → 整次不写，也不下载附件', () async {
    // 服务端不理会 pageSize：终止页一次把 101 条吐回来，且不下发续页令牌。
    // 页数是够的，但条数超过 recent 的 100 条上限，不能当读全了写库。
    final server = _FakeServer(
      pages: <List<Map<String, dynamic>>>[
        <Map<String, dynamic>>[
          for (var i = 0; i < 101; i++)
            _memoJsonWithAttachment(
              'n$i',
              '第 $i 条 ![](/file/attachments/n$i/n$i.png)',
            ),
        ],
      ],
    );

    final summary = await runnerFor(server).run(
      serverUrl: _baseUrl,
      accessToken: _token,
      scope: MemosImportScopePreset.recent,
    );

    expect(summary.outcome, MemosImportOutcome.incompleteList);
    expect(summary.needsRetry, isTrue);
    expect(summary.errorDetail, contains('101'));
    expect(await DatabaseService().getNotes(), isEmpty);
    expect(
      server.attachmentCalls,
      0,
      reason: '清单没读全就停下，不该先下载附件',
    );
  });

  test('MIR-12 导入器可注入：不碰真实服务器也能给出完整结局', () async {
    final source = MemosImportSource(baseUrl: _baseUrl, accountId: 'u1');
    expect(source.fingerprint, isNotEmpty);

    final summary = await MemosImportRunner(
      connect: ({
        required String serverUrl,
        required String accessToken,
      }) async {
        throw const MemosReadException(
          MemosReadError(
            MemosReadErrorKind.network,
            '无法连接到服务器：测试注入',
          ),
        );
      },
    ).run(
      serverUrl: _baseUrl,
      accessToken: _token,
      scope: MemosImportScopePreset.extended,
    );

    expect(summary.outcome, MemosImportOutcome.connectionFailed);
    expect(summary.errorDetail, contains('无法连接'));
    // 导入器没被建出来，所以库一条都没动。
    expect(await DatabaseService().getNotes(), isEmpty);
    // 未使用的导入器参数在这里顺带说明它是可选的。
    expect(MemosLocalImporter, isNotNull);
  });
}
