// ============================================================
// 第二档测试 · MemosReadSession（MI-02 只读导入会话）
//
// 全部走 MockClient：不碰真网络，也不碰本地库。这里要证明的是
// 「读回来的东西分得清是哪一态」和「凭据只在同源请求上」。
// ============================================================

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inkpaper/models/memos_remote_note.dart';
import 'package:inkpaper/services/memos_read_session.dart';

const String _base = 'https://memos.example.com';
const String _token = 'tok-abc123';

/// JSON 回包一律按 UTF-8 字节写，避免 `http.Response(String)` 的 latin1 默认。
http.Response _jsonResponse(Object body, {int status = 200}) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

/// 冒烟用的小图片字节。
const List<int> _pngBytes = <int>[0x89, 0x50, 0x4E, 0x47];

http.Response _notFound() => _jsonResponse(
      <String, dynamic>{'error': 'not found'},
      status: 404,
    );

http.Response _bytesResponse(List<int> bytes, {String? contentType}) =>
    http.Response.bytes(
      bytes,
      200,
      headers: <String, String>{
        if (contentType != null) 'content-type': contentType,
      },
    );

/// 一个记账用的假服务器：把每个请求原样留下，供断言请求形状。
class _Server {
  _Server(this._handler);

  final Future<http.Response> Function(http.Request request) _handler;
  final List<http.Request> requests = <http.Request>[];

  http.Client get client => MockClient((request) async {
        requests.add(request);
        return _handler(request);
      });

  List<String> get paths => requests.map((r) => r.url.path).toList();

  http.Request requestTo(String path) =>
      requests.firstWhere((r) => r.url.path == path);

  int countTo(String path) => paths.where((p) => p == path).length;
}

Map<String, dynamic> _modernMemo(
  String id, {
  String content = '正文',
  List<Map<String, dynamic>> attachments = const <Map<String, dynamic>>[],
}) =>
    <String, dynamic>{
      'name': 'memos/$id',
      'content': content,
      'createTime': '2026-03-01T09:00:00Z',
      'updateTime': '2026-03-02T10:00:00Z',
      'visibility': 'PRIVATE',
      'pinned': false,
      'attachments': attachments,
    };

/// v0.21 的形状：数字 id、`createdTs` 秒级时间戳、`resourceList`。
Map<String, dynamic> _legacyMemo(int id) => <String, dynamic>{
      'id': id,
      'content': '旧笔记 $id',
      'createdTs': 1700000000,
      'updatedTs': 1700000100,
      'visibility': 'PUBLIC',
      'tags': <String>['旧'],
      'resourceList': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 9,
          'filename': 'p.jpg',
          'type': 'image/jpeg',
          'size': '1024',
        },
      ],
    };

Map<String, dynamic> _profile(String version) =>
    <String, dynamic>{'version': version};

Matcher _throwsKind(MemosReadErrorKind kind) => throwsA(
      isA<MemosReadException>().having((error) => error.kind, 'kind', kind),
    );

void main() {
  group('MemosReadSession — 会话建立', () {
    test('MS-01 现代服务器：验证版本与账号身份', () async {
      final server = _Server((request) async {
        switch (request.url.path) {
          case '/api/v1/workspace/profile':
            return _jsonResponse(_profile('v0.28.0'));
          case '/api/v1/auth/me':
            return _jsonResponse(<String, dynamic>{
              'user': <String, dynamic>{'id': 'u1', 'username': 'star'},
            });
        }
        return _notFound();
      });

      final session = await MemosReadSession.connect(
        serverUrl: _base,
        accessToken: _token,
        client: server.client,
      );
      addTearDown(session.close);

      expect(session.baseUrl, _base);
      expect(session.serverVersion, 28);
      expect(session.accountId, 'u1');
      expect(session.accountName, 'star');
      // 身份接口带上了令牌，版本探测没有（公开端点）。
      expect(
        server.requestTo('/api/v1/auth/me').headers['authorization'],
        'Bearer $_token',
      );
      expect(
        server.requestTo('/api/v1/workspace/profile').headers.containsKey(
              'authorization',
            ),
        isFalse,
      );
    });

    test('MS-02 地址归一：补协议、去尾斜杠', () async {
      final server = _Server((request) async {
        if (request.url.path == '/api/v1/workspace/profile') {
          return _jsonResponse(_profile('v0.26.1'));
        }
        return _jsonResponse(<String, dynamic>{
          'user': <String, dynamic>{'name': 'users/42', 'username': 'x'},
        });
      });

      final session = await MemosReadSession.connect(
        serverUrl: 'memos.example.com/',
        accessToken: _token,
        client: server.client,
      );
      addTearDown(session.close);

      expect(session.baseUrl, _base);
      expect(session.accountId, '42');
      expect(session.serverVersion, 26);
    });

    test('MS-03 空令牌不发请求，直接报缺令牌', () async {
      final server = _Server(
        (request) async => _jsonResponse(<String, dynamic>{}),
      );

      await expectLater(
        MemosReadSession.connect(
          serverUrl: _base,
          accessToken: '   ',
          client: server.client,
        ),
        _throwsKind(MemosReadErrorKind.missingAccessToken),
      );
      expect(server.requests, isEmpty);
    });

    test('MS-04 账号标识取不到 → missingAccountIdentity', () async {
      final server = _Server((request) async {
        if (request.url.path == '/api/v1/workspace/profile') {
          return _jsonResponse(_profile('v0.28.0'));
        }
        // 只有昵称、没有任何 id / name / username。
        return _jsonResponse(<String, dynamic>{
          'user': <String, dynamic>{'nickname': '无名'},
        });
      });

      await expectLater(
        MemosReadSession.connect(
          serverUrl: _base,
          accessToken: _token,
          client: server.client,
        ),
        _throwsKind(MemosReadErrorKind.missingAccountIdentity),
      );
    });

    test('MS-05 令牌失效 → unauthorized，且不换端点重试', () async {
      final server = _Server((request) async {
        if (request.url.path == '/api/v1/workspace/profile') {
          return _jsonResponse(_profile('v0.28.0'));
        }
        return _jsonResponse(
          <String, dynamic>{'error': 'unauthorized'},
          status: 401,
        );
      });

      await expectLater(
        MemosReadSession.connect(
          serverUrl: _base,
          accessToken: _token,
          client: server.client,
        ),
        _throwsKind(MemosReadErrorKind.unauthorized),
      );
      // 只打了探测到的第一套端点，401 就停。
      expect(server.countTo('/api/v1/auth/status'), 0);
      expect(server.countTo('/api/v1/user/me'), 0);
    });

    test('MS-06 版本探测失败时按端点形态识别老服务器', () async {
      final server = _Server((request) async {
        if (request.url.path == '/api/v1/workspace/profile') {
          return _jsonResponse(
            <String, dynamic>{'error': 'hidden'},
            status: 404,
          );
        }
        if (request.url.path == '/api/v1/auth/me') {
          return _jsonResponse(
            <String, dynamic>{'error': 'nope'},
            status: 404,
          );
        }
        if (request.url.path == '/api/v1/auth/status') {
          return _jsonResponse(
            <String, dynamic>{'error': 'nope'},
            status: 404,
          );
        }
        return _jsonResponse(<String, dynamic>{
          'id': 7,
          'username': 'old-user',
        });
      });

      final session = await MemosReadSession.connect(
        serverUrl: _base,
        accessToken: _token,
        client: server.client,
      );
      addTearDown(session.close);

      expect(session.serverVersion, 21);
      expect(session.accountId, '7');
      expect(session.accountName, 'old-user');
    });

    test('MS-07 所有账号接口都 404 → notMemosServer', () async {
      final server = _Server(
        (request) async => _notFound(),
      );

      await expectLater(
        MemosReadSession.connect(
          serverUrl: _base,
          accessToken: _token,
          client: server.client,
        ),
        _throwsKind(MemosReadErrorKind.notMemosServer),
      );
    });

    test('MS-08 服务器不响应 → timeout', () async {
      final server = _Server((request) async {
        if (request.url.path == '/api/v1/workspace/profile') {
          return _jsonResponse(_profile('v0.28.0'));
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return _jsonResponse(<String, dynamic>{
          'user': <String, dynamic>{'id': 'u1'},
        });
      });

      await expectLater(
        MemosReadSession.connect(
          serverUrl: _base,
          accessToken: _token,
          client: server.client,
          timeout: const Duration(milliseconds: 50),
        ),
        _throwsKind(MemosReadErrorKind.timeout),
      );
    });
  });

  group('MemosReadSession — 笔记清单四态', () {
    test('MS-09 旧版裸数组 → 完整清单', () async {
      final server = _Server((request) async {
        switch (request.url.path) {
          case '/api/v1/workspace/profile':
            return _jsonResponse(_profile('v0.21.0'));
          case '/api/v1/user/me':
            return _jsonResponse(<String, dynamic>{
              'id': 7,
              'username': 'old-user',
            });
          case '/api/v1/memo':
            return _jsonResponse(<Map<String, dynamic>>[
              _legacyMemo(101),
              _legacyMemo(102),
            ]);
        }
        return _notFound();
      });

      final session = await MemosReadSession.connect(
        serverUrl: _base,
        accessToken: _token,
        client: server.client,
      );
      addTearDown(session.close);

      final result = await session.listNotes();
      expect(result, isA<MemosNotesComplete>());
      expect(result.notes.map((note) => note.id).toList(), <String>[
        '101',
        '102',
      ]);
      // 老版本走单数路径，而且只请求一次。
      expect(server.countTo('/api/v1/memo'), 1);
      expect(server.countTo('/api/v1/memos'), 0);

      final note = result.notes.first;
      expect(note.content, '旧笔记 101');
      expect(note.isPublic, isTrue);
      expect(note.tags, <String>['旧']);
      expect(note.createdAt.millisecondsSinceEpoch, 1700000000000);
      expect(note.attachments.single.path, '/o/r/9');
      expect(note.attachments.single.size, 1024);
    });

    test('MS-10 现代分页：读到终止页 → 完整清单', () async {
      final server = _Server((request) async {
        switch (request.url.path) {
          case '/api/v1/workspace/profile':
            return _jsonResponse(_profile('v0.28.0'));
          case '/api/v1/auth/me':
            return _jsonResponse(<String, dynamic>{
              'user': <String, dynamic>{'id': 'u1', 'username': 'star'},
            });
          case '/api/v1/memos':
            if (request.url.queryParameters['pageToken'] == null) {
              return _jsonResponse(<String, dynamic>{
                'memos': <Map<String, dynamic>>[_modernMemo('a')],
                'nextPageToken': 'p2',
              });
            }
            return _jsonResponse(<String, dynamic>{
              'memos': <Map<String, dynamic>>[
                _modernMemo('b'),
                _modernMemo('c'),
              ],
            });
        }
        return _notFound();
      });

      final session = await MemosReadSession.connect(
        serverUrl: _base,
        accessToken: _token,
        client: server.client,
      );
      addTearDown(session.close);

      final result = await session.listNotes(pageSize: 50);
      expect(result, isA<MemosNotesComplete>());
      expect(result.notes.map((note) => note.id).toList(), <String>[
        'a',
        'b',
        'c',
      ]);
      expect(server.countTo('/api/v1/memos'), 2);
      // 第一页带 pageSize，第二页带续页令牌。
      final firstPage =
          server.requests.firstWhere((r) => r.url.path == '/api/v1/memos').url;
      expect(firstPage.queryParameters['pageSize'], '50');
      expect(firstPage.queryParameters.containsKey('pageToken'), isFalse);
      final secondPage =
          server.requests.where((r) => r.url.path == '/api/v1/memos').last.url;
      expect(secondPage.queryParameters['pageToken'], 'p2');
    });

    test('MS-11 服务端确实没有笔记 → 完整空清单', () async {
      final server = _Server((request) async {
        switch (request.url.path) {
          case '/api/v1/workspace/profile':
            return _jsonResponse(_profile('v0.28.0'));
          case '/api/v1/auth/me':
            return _jsonResponse(<String, dynamic>{
              'user': <String, dynamic>{'id': 'u1'},
            });
          case '/api/v1/memos':
            return _jsonResponse(<String, dynamic>{
              'memos': <Map<String, dynamic>>[],
            });
        }
        return _notFound();
      });

      final session = await MemosReadSession.connect(
        serverUrl: _base,
        accessToken: _token,
        client: server.client,
      );
      addTearDown(session.close);

      final result = await session.listNotes();
      expect(result, isA<MemosNotesEmpty>());
      expect(result.notes, isEmpty);
    });

    test('MS-12 空页仍带续页令牌 → 继续拉，后续页有内容仍是完整', () async {
      final server = _Server((request) async {
        switch (request.url.path) {
          case '/api/v1/workspace/profile':
            return _jsonResponse(_profile('v0.28.0'));
          case '/api/v1/auth/me':
            return _jsonResponse(<String, dynamic>{
              'user': <String, dynamic>{'id': 'u1'},
            });
          case '/api/v1/memos':
            if (request.url.queryParameters['pageToken'] == null) {
              return _jsonResponse(<String, dynamic>{
                'memos': <Map<String, dynamic>>[],
                'nextPageToken': 'p2',
              });
            }
            return _jsonResponse(<String, dynamic>{
              'memos': <Map<String, dynamic>>[_modernMemo('a')],
            });
        }
        return _notFound();
      });

      final session = await MemosReadSession.connect(
        serverUrl: _base,
        accessToken: _token,
        client: server.client,
      );
      addTearDown(session.close);

      final result = await session.listNotes();
      expect(result, isA<MemosNotesComplete>());
      expect(result.notes.single.id, 'a');
      expect(server.countTo('/api/v1/memos'), 2);
    });

    test('MS-13 重复续页令牌 → 部分清单，不能当完整', () async {
      final server = _Server((request) async {
        switch (request.url.path) {
          case '/api/v1/workspace/profile':
            return _jsonResponse(_profile('v0.28.0'));
          case '/api/v1/auth/me':
            return _jsonResponse(<String, dynamic>{
              'user': <String, dynamic>{'id': 'u1'},
            });
          case '/api/v1/memos':
            if (request.url.queryParameters['pageToken'] == null) {
              return _jsonResponse(<String, dynamic>{
                'memos': <Map<String, dynamic>>[_modernMemo('a')],
                'nextPageToken': 'p2',
              });
            }
            return _jsonResponse(<String, dynamic>{
              'memos': <Map<String, dynamic>>[_modernMemo('b')],
              'nextPageToken': 'p2',
            });
        }
        return _notFound();
      });

      final session = await MemosReadSession.connect(
        serverUrl: _base,
        accessToken: _token,
        client: server.client,
      );
      addTearDown(session.close);

      final result = await session.listNotes();
      expect(result, isA<MemosNotesPartial>());
      final partial = result as MemosNotesPartial;
      expect(partial.reason, MemosNotesPartialReason.duplicatePageToken);
      expect(partial.notes.map((note) => note.id).toList(), <String>['a', 'b']);
      expect(server.countTo('/api/v1/memos'), 2);
    });

    test('MS-14 第二页 500 → 部分清单，保住第一页', () async {
      final server = _Server((request) async {
        switch (request.url.path) {
          case '/api/v1/workspace/profile':
            return _jsonResponse(_profile('v0.28.0'));
          case '/api/v1/auth/me':
            return _jsonResponse(<String, dynamic>{
              'user': <String, dynamic>{'id': 'u1'},
            });
          case '/api/v1/memos':
            if (request.url.queryParameters['pageToken'] == null) {
              return _jsonResponse(<String, dynamic>{
                'memos': <Map<String, dynamic>>[_modernMemo('a')],
                'nextPageToken': 'p2',
              });
            }
            return _jsonResponse(
              <String, dynamic>{'error': 'boom'},
              status: 500,
            );
        }
        return _notFound();
      });

      final session = await MemosReadSession.connect(
        serverUrl: _base,
        accessToken: _token,
        client: server.client,
      );
      addTearDown(session.close);

      final result = await session.listNotes();
      expect(result, isA<MemosNotesPartial>());
      final partial = result as MemosNotesPartial;
      expect(partial.reason, MemosNotesPartialReason.requestFailed);
      expect(partial.notes.single.id, 'a');
      expect(partial.detail, contains('500'));
    });

    test('MS-15 第一页就失败 → 失败态（不是空清单）', () async {
      final server = _Server((request) async {
        switch (request.url.path) {
          case '/api/v1/workspace/profile':
            return _jsonResponse(_profile('v0.28.0'));
          case '/api/v1/auth/me':
            return _jsonResponse(<String, dynamic>{
              'user': <String, dynamic>{'id': 'u1'},
            });
          case '/api/v1/memos':
            return _jsonResponse(
              <String, dynamic>{'error': 'boom'},
              status: 500,
            );
        }
        return _notFound();
      });

      final session = await MemosReadSession.connect(
        serverUrl: _base,
        accessToken: _token,
        client: server.client,
      );
      addTearDown(session.close);

      final result = await session.listNotes();
      expect(result, isA<MemosNotesFailed>());
      expect(
        (result as MemosNotesFailed).error.kind,
        MemosReadErrorKind.httpError,
      );
      expect(result.notes, isEmpty);
    });

    test('MS-16 读清单时令牌失效 → 失败态', () async {
      final server = _Server((request) async {
        switch (request.url.path) {
          case '/api/v1/workspace/profile':
            return _jsonResponse(_profile('v0.28.0'));
          case '/api/v1/auth/me':
            return _jsonResponse(<String, dynamic>{
              'user': <String, dynamic>{'id': 'u1'},
            });
        }
        return _jsonResponse(
          <String, dynamic>{'error': 'unauthorized'},
          status: 401,
        );
      });

      final session = await MemosReadSession.connect(
        serverUrl: _base,
        accessToken: _token,
        client: server.client,
      );
      addTearDown(session.close);

      final result = await session.listNotes();
      expect(result, isA<MemosNotesFailed>());
      expect(
        (result as MemosNotesFailed).error.kind,
        MemosReadErrorKind.unauthorized,
      );
    });

    test('MS-17 页数上限 → 部分清单', () async {
      var pageIndex = 0;
      final server = _Server((request) async {
        switch (request.url.path) {
          case '/api/v1/workspace/profile':
            return _jsonResponse(_profile('v0.28.0'));
          case '/api/v1/auth/me':
            return _jsonResponse(<String, dynamic>{
              'user': <String, dynamic>{'id': 'u1'},
            });
          case '/api/v1/memos':
            pageIndex++;
            return _jsonResponse(<String, dynamic>{
              'memos': <Map<String, dynamic>>[_modernMemo('a$pageIndex')],
              'nextPageToken': 'p$pageIndex',
            });
        }
        return _notFound();
      });

      final session = await MemosReadSession.connect(
        serverUrl: _base,
        accessToken: _token,
        client: server.client,
      );
      addTearDown(session.close);

      final result = await session.listNotes(maxPages: 2);
      expect(result, isA<MemosNotesPartial>());
      expect(
        (result as MemosNotesPartial).reason,
        MemosNotesPartialReason.pageLimitReached,
      );
      expect(result.notes, hasLength(2));
    });

    test('MS-18 清单页不是 JSON 对象 → 失败态', () async {
      final server = _Server((request) async {
        switch (request.url.path) {
          case '/api/v1/workspace/profile':
            return _jsonResponse(_profile('v0.28.0'));
          case '/api/v1/auth/me':
            return _jsonResponse(<String, dynamic>{
              'user': <String, dynamic>{'id': 'u1'},
            });
        }
        return _jsonResponse(<int>[1, 2, 3]);
      });

      final session = await MemosReadSession.connect(
        serverUrl: _base,
        accessToken: _token,
        client: server.client,
      );
      addTearDown(session.close);

      final result = await session.listNotes();
      expect(result, isA<MemosNotesFailed>());
      expect(
        (result as MemosNotesFailed).error.kind,
        MemosReadErrorKind.malformedResponse,
      );
    });
  });

  group('MemosReadSession — 附件', () {
    test('MS-19 同源附件带令牌，跨域附件不带', () async {
      final server = _Server((request) async {
        switch (request.url.path) {
          case '/api/v1/workspace/profile':
            return _jsonResponse(_profile('v0.28.0'));
          case '/api/v1/auth/me':
            return _jsonResponse(<String, dynamic>{
              'user': <String, dynamic>{'id': 'u1'},
            });
          case '/api/v1/memos':
            return _jsonResponse(<String, dynamic>{
              'memos': <Map<String, dynamic>>[
                _modernMemo(
                  'c',
                  attachments: <Map<String, dynamic>>[
                    <String, dynamic>{
                      'name': 'attachments/x',
                      'filename': 'pic.png',
                      'type': 'image/png',
                      'size': '2048',
                    },
                    <String, dynamic>{
                      'externalLink': 'https://cdn.other.net/pic.png',
                      'filename': 'external.png',
                    },
                  ],
                ),
              ],
            });
        }
        if (request.url.host == 'cdn.other.net') {
          return _bytesResponse(_pngBytes, contentType: 'image/png');
        }
        return _bytesResponse(_pngBytes, contentType: 'image/png');
      });

      final session = await MemosReadSession.connect(
        serverUrl: _base,
        accessToken: _token,
        client: server.client,
      );
      addTearDown(session.close);

      final list = await session.listNotes();
      final note = list.notes.single;
      expect(note.attachments, hasLength(2));
      expect(note.attachments.first.path, '/file/attachments/x/pic.png');
      expect(note.attachments.first.mimeType, 'image/png');

      final sameOrigin = await session.readAttachment(
        note.attachments.first.path,
      );
      expect(sameOrigin.isCrossOrigin, isFalse);
      expect(sameOrigin.contentType, 'image/png');
      expect(sameOrigin.bytes, _pngBytes);
      expect(sameOrigin.sourceUrl, '$_base/file/attachments/x/pic.png');

      final crossOrigin = await session.readAttachment(
        note.attachments.last.path,
      );
      expect(crossOrigin.isCrossOrigin, isTrue);
      expect(crossOrigin.bytes, _pngBytes);

      final sameRequest = server.requestTo('/file/attachments/x/pic.png');
      expect(sameRequest.headers['authorization'], 'Bearer $_token');
      expect(sameRequest.headers['cookie'], contains('memos.access-token='));

      final crossRequest =
          server.requests.firstWhere((r) => r.url.host == 'cdn.other.net');
      expect(crossRequest.headers.containsKey('authorization'), isFalse);
      expect(crossRequest.headers.containsKey('cookie'), isFalse);
    });

    test('MS-20 跨域重定向不跟随，避免令牌被带走', () async {
      final server = _Server((request) async {
        switch (request.url.path) {
          case '/api/v1/workspace/profile':
            return _jsonResponse(_profile('v0.28.0'));
          case '/api/v1/auth/me':
            return _jsonResponse(<String, dynamic>{
              'user': <String, dynamic>{'id': 'u1'},
            });
          case '/file/attachments/x/pic.png':
            return http.Response(
              '',
              302,
              headers: <String, String>{
                'location': 'https://evil.example.org/pic.png',
              },
            );
        }
        return _notFound();
      });

      final session = await MemosReadSession.connect(
        serverUrl: _base,
        accessToken: _token,
        client: server.client,
      );
      addTearDown(session.close);

      await expectLater(
        session.readAttachment('/file/attachments/x/pic.png'),
        _throwsKind(MemosReadErrorKind.httpError),
      );
      expect(
        server.requests.where((r) => r.url.host == 'evil.example.org'),
        isEmpty,
      );
    });

    test('MS-21 附件超过上限 → attachmentTooLarge', () async {
      final server = _Server((request) async {
        switch (request.url.path) {
          case '/api/v1/workspace/profile':
            return _jsonResponse(_profile('v0.28.0'));
          case '/api/v1/auth/me':
            return _jsonResponse(<String, dynamic>{
              'user': <String, dynamic>{'id': 'u1'},
            });
          case '/file/attachments/x/pic.png':
            return http.Response.bytes(
              List<int>.filled(64, 7),
              200,
              headers: const <String, String>{
                'content-length': '64',
                'content-type': 'image/png',
              },
            );
        }
        return _notFound();
      });

      final session = await MemosReadSession.connect(
        serverUrl: _base,
        accessToken: _token,
        client: server.client,
      );
      addTearDown(session.close);

      await expectLater(
        session.readAttachment('/file/attachments/x/pic.png', maxBytes: 16),
        _throwsKind(MemosReadErrorKind.attachmentTooLarge),
      );
    });

    test('MS-22 本地相对路径不算服务器资源', () async {
      final server = _Server((request) async {
        if (request.url.path == '/api/v1/workspace/profile') {
          return _jsonResponse(_profile('v0.28.0'));
        }
        return _jsonResponse(<String, dynamic>{
          'user': <String, dynamic>{'id': 'u1'},
        });
      });

      final session = await MemosReadSession.connect(
        serverUrl: _base,
        accessToken: _token,
        client: server.client,
      );
      addTearDown(session.close);

      expect(
        () => session.resolve('images/local.jpg'),
        _throwsKind(MemosReadErrorKind.invalidResourcePath),
      );
      expect(
        session.resolve('/o/r/abc').toString(),
        '$_base/o/r/abc',
      );
    });
  });

  group('MemosReadSession — 只读与凭据范围', () {
    test('MS-23 整个会话只发读取语义的请求，日志里没有令牌', () async {
      final server = _Server((request) async {
        switch (request.url.path) {
          case '/api/v1/workspace/profile':
            return _jsonResponse(_profile('v0.28.0'));
          case '/api/v1/auth/me':
            return _jsonResponse(<String, dynamic>{
              'user': <String, dynamic>{'id': 'u1'},
            });
          case '/api/v1/memos':
            return _jsonResponse(<String, dynamic>{
              'memos': <Map<String, dynamic>>[_modernMemo('a')],
            });
          case '/file/attachments/x/pic.png':
            return _bytesResponse(_pngBytes, contentType: 'image/png');
        }
        return _notFound();
      });

      final session = await MemosReadSession.connect(
        serverUrl: _base,
        accessToken: _token,
        client: server.client,
      );
      addTearDown(session.close);

      await session.listNotes();
      await session.readAttachment('/file/attachments/x/pic.png');

      final records = session.requestLog;
      expect(records, isNotEmpty);
      for (final record in records) {
        expect(<String>['GET', 'POST'], contains(record.method));
        if (record.method == 'POST') {
          // 唯一的 POST 是老版本的「读当前账号状态」。
          expect(record.url, endsWith('/api/v1/auth/status'));
        }
        expect(record.url, isNot(contains(_token)));
        expect(record.toString(), isNot(contains(_token)));
        // 版本探测是公开端点，不带令牌；其余同源请求（含附件）都带。
        if (record.url.endsWith('/api/v1/workspace/profile')) {
          expect(record.sentCredentials, isFalse);
        } else {
          expect(record.sentCredentials, isTrue);
        }
      }

      // 假服务器侧独立核对：没有任何写方法、没有单条笔记路径。
      for (final request in server.requests) {
        expect(<String>['GET', 'POST'], contains(request.method));
        expect(request.url.path, isNot(startsWith('/api/v1/memos/')));
        expect(
          request.url.queryParameters.containsKey('access_token'),
          isFalse,
        );
      }
    });

    test('MS-24 跨域附件在日志里标为未带凭据', () async {
      final server = _Server((request) async {
        switch (request.url.path) {
          case '/api/v1/workspace/profile':
            return _jsonResponse(_profile('v0.28.0'));
          case '/api/v1/auth/me':
            return _jsonResponse(<String, dynamic>{
              'user': <String, dynamic>{'id': 'u1'},
            });
        }
        return _bytesResponse(_pngBytes);
      });

      final session = await MemosReadSession.connect(
        serverUrl: _base,
        accessToken: _token,
        client: server.client,
      );
      addTearDown(session.close);

      await session.readAttachment('https://cdn.other.net/pic.png');

      final crossRecord = session.requestLog.last;
      expect(crossRecord.url, 'https://cdn.other.net/pic.png');
      expect(crossRecord.sentCredentials, isFalse);
    });
  });

  group('MemosRemoteNote — 跨版本解析', () {
    test('MS-25 新版本 attachments / state / pinned', () {
      final note = MemosRemoteNote.fromJson(<String, dynamic>{
        'name': 'memos/xyz',
        'content': '带图',
        'createTime': '2026-03-01T09:00:00Z',
        'updateTime': '2026-03-02T10:00:00Z',
        'visibility': 'PUBLIC',
        'pinned': true,
        'state': 'ARCHIVED',
        'attachments': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': 'attachments/abc',
            'filename': 'a.png',
            'type': 'image/png',
            'size': '4096',
          },
        ],
      });

      expect(note.id, 'xyz');
      expect(note.resourceName, 'memos/xyz');
      expect(note.isArchived, isTrue);
      expect(note.isPublic, isTrue);
      expect(note.pinned, isTrue);
      expect(note.hasAttachments, isTrue);
      expect(note.attachments.single.path, '/file/attachments/abc/a.png');
      expect(note.attachments.single.size, 4096);
      expect(note.raw['name'], 'memos/xyz');
    });

    test('MS-26 老版本 resourceList / createdTs / 缺 name', () {
      final note = MemosRemoteNote.fromJson(_legacyMemo(88));

      expect(note.id, '88');
      expect(note.resourceName, 'memos/88');
      expect(note.attachments.single.path, '/o/r/9');
      expect(note.attachments.single.filename, 'p.jpg');
      expect(note.createdAt.year, 2023);
    });

    test('MS-27 资源条目缺 name/uid/id 时不炸，标为不可解析', () {
      final attachment = MemosRemoteAttachment.fromMap(
        <String, dynamic>{'filename': 'orphan.bin'},
      );

      expect(attachment.isResolvable, isFalse);
      expect(attachment.path, isEmpty);
    });
  });
}
