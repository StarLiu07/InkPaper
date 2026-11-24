import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/services/widget_snapshot_service.dart';
import 'package:inkpaper/widgets/note_image_grid.dart';

/// MI-01：账号体系退役后，「本地优先」必须能被观测到，而不只是代码里删干净。
///
/// 这里用 `http.runWithClient` 把所有 `package:http` 请求换成一个记账用的
/// MockClient：跑完整个渲染 / 快照构建流程后，只要记录到任何一条请求就说明
/// 还有人偷偷联网。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 旧版 Memos 资源路径的几种写法，账号退役后都不该再被解析成 URL。
  const legacyPaths = <String>[
    '/o/r/abc123def456',
    '/file/attachments/2024/01/photo.jpg',
    'attachments/2024/01/photo.jpg',
    '/resource/xyz789',
  ];

  testWidgets('MI-01 旧服务器资源路径只显示占位，不发任何网络请求', (tester) async {
    final requested = <String>[];
    final client = MockClient((request) async {
      requested.add('${request.method} ${request.url}');
      return http.Response('', 500);
    });

    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 360,
                child: NoteImageGrid(imagePaths: legacyPaths),
              ),
            ),
          ),
        );
        // 九宫格首帧是静态占位，90ms 后才挂真正的图片
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
      },
      () => client,
    );

    expect(requested, isEmpty, reason: requested.join('\n'));
    // 每条路径都没有本地副本 → 一格占位，一个都不联网
    expect(
      find.byIcon(Icons.broken_image_outlined),
      findsNWidgets(legacyPaths.length),
    );
  });

  test('MI-01 小组件快照构建不联网，sync 块固定为本地空闲', () {
    final requested = <String>[];
    final client = MockClient((request) async {
      requested.add('${request.method} ${request.url}');
      return http.Response('', 500);
    });

    final snapshot = http.runWithClient(
      () => WidgetSnapshotService.debugBuildSnapshot(
        notes: <Note>[
          Note(
            id: 'n1',
            content: '本地笔记 #标签',
            createdAt: DateTime(2026, 11, 20, 9),
            updatedAt: DateTime(2026, 11, 20, 9),
          ),
        ],
      ),
      () => client,
    );

    expect(requested, isEmpty, reason: requested.join('\n'));
    expect(snapshot['sync'], <String, Object?>{
      'mode': 'local',
      'status': 'idle',
      'message': null,
      'unsyncedCount': 0,
    });
  });
}
