// ============================================================
// 导入落库 → 现有 `/note/:id` 详情导航 的回归
//
// 卡点在编码：本地 ID 一旦带 `%`，GoRouter 会把 `%20` / `%E6%96%87` 这类转义
// **解码**后再交给详情页，`state.pathParameters['id']` 于是变成另一串字符，
// 按 ID 查库自然查不到那条记录。
//
// 这里直接用应用自己的路由表（`AppRouter`）解析路径，断言 pathParameters 与
// 库内主键逐字一致——没有另建一套路由，也没有改导航入口。
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/models/memos_import_source.dart';
import 'package:inkpaper/models/memos_remote_note.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/routes/app_router.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/memos_local_importer.dart';
import 'package:inkpaper/services/memos_read_session.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const String _baseUrl = 'https://memos.example.com';
const String _accountId = 'u1';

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

MemosRemoteNote _remote(String id, String content) => MemosRemoteNote(
      id: id,
      resourceName: 'memos/$id',
      content: content,
      createdAt: DateTime(2026, 3, 1, 9),
      updatedAt: DateTime(2026, 3, 2, 10),
      attachments: const <MemosRemoteAttachment>[],
    );

void main() {
  late Database db;

  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

  setUp(() async {
    db = await _openMemoryDb();
    DatabaseService.debugOverrideDatabase(db);
  });

  tearDown(() async {
    DatabaseService.debugOverrideDatabase(null);
    await db.close();
  });

  testWidgets(r'MR-01 特殊 UID 入库后，/note/$id 的 pathParameters 与主键逐字一致',
      (tester) async {
    final source = MemosImportSource(baseUrl: _baseUrl, accountId: _accountId);
    const uid = 'note 文';

    await tester.runAsync(() async {
      final result = await MemosLocalImporter().importNotes(
        source: source,
        result: MemosNotesComplete(<MemosRemoteNote>[
          _remote(uid, '特殊 uid 的正文'),
        ]),
      );
      expect((result as MemosImportCompleted).stats.inserted, 1);
    });

    final id = source.localIdFor(uid);

    await tester.pumpWidget(
      const MaterialApp(home: SizedBox.shrink()),
    );
    final context = tester.element(find.byType(SizedBox).first);

    // 走应用自己的路由表：GoRouter.go 也只是「解析 + 建页」，这里只取解析结果，
    // 免得把首页和详情页真的建出来（那是 widget 测试的活，不是这条回归的重点）。
    final appRouter = AppRouter(AppProvider());
    final matchList = await appRouter.router.routeInformationParser
        .parseRouteInformationWithDependencies(
      // 与现有导航入口同一写法：'/note/$id'。
      RouteInformation(
        uri: Uri.parse('/note/$id'),
        state: RouteInformationState<void>(type: NavigatingType.go),
      ),
      context,
    );

    expect(matchList.fullPath, '/note/:id');
    expect(matchList.uri.toString(), '/note/$id');
    // 详情页拿到的就是这个字符串：必须与库内主键一字不差。
    expect(matchList.pathParameters['id'], id);

    final note = await tester.runAsync(
      () => DatabaseService().getNoteById(matchList.pathParameters['id']!),
    );
    expect(note, isNotNull);
    expect(note!.id, id);
    expect(note.content, '特殊 uid 的正文');
  });

  test('MR-02 对照：带百分号转义的 ID 会被路由解码，正是这次要避开的写法', () {
    final appRouter = AppRouter(AppProvider());
    // 上一版编码（percent-encoding）算出来的 ID 长这样。
    const legacyId = 'local_memos_0123456789_note%20%E6%96%87';

    final matchList =
        appRouter.router.configuration.findMatch('/note/$legacyId');

    expect(matchList.fullPath, '/note/:id');
    // GoRouter 把 `%XX` 解回原字符再交给页面 —— 按这个字符串查库必然查不到。
    expect(matchList.pathParameters['id'], 'local_memos_0123456789_note 文');
    expect(matchList.pathParameters['id'], isNot(legacyId));
  });
}
