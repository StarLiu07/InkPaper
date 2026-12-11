// ============================================================
// 「有图片 / 有视频」筛选：判定口径 + 数据库粗筛
// 背景：这两个入口是「全部笔记」的筛选参数（参考 flomo），
// 产出必须是全量笔记列表，不能只覆盖首页那 50 条分页缓存。
// ============================================================

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/note_media_filter.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/utils/memos_content_helper.dart';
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

Note _note({
  required String id,
  required String content,
  List<Map<String, dynamic>> resourceList = const [],
  DateTime? createdAt,
}) {
  final time = createdAt ?? DateTime(2026, 11, 20, 10);
  return Note(
    id: id,
    content: content,
    createdAt: time,
    updatedAt: time,
    resourceList: resourceList,
  );
}

void main() {
  group('NoteMediaFilter.matches', () {
    test('all 命中任何笔记', () {
      final note = _note(id: 'n1', content: '纯文字');
      expect(NoteMediaFilter.all.matches(note), isTrue);
    });

    test('images 命中 markdown 图片，且不含纯文字笔记', () {
      final withImage = _note(id: 'n1', content: '正文\n\n![图片](file:///a.jpg)');
      final plain = _note(id: 'n2', content: '正文');

      expect(NoteMediaFilter.images.matches(withImage), isTrue);
      expect(NoteMediaFilter.images.matches(plain), isFalse);
    });

    test('images 不把视频算进来（视频共用 ![]() 写法）', () {
      final withVideo = _note(id: 'n1', content: '![视频](file:///a.mp4)');

      expect(NoteMediaFilter.images.matches(withVideo), isFalse);
      expect(NoteMediaFilter.videos.matches(withVideo), isTrue);
    });

    test('videos 认扩展名，也认 alt 约定（服务端资源没有扩展名）', () {
      final byExt = _note(id: 'n1', content: '![图片](file:///a.mov)');
      final byAlt = _note(id: 'n2', content: '![视频](/o/r/abc123)');

      expect(NoteMediaFilter.videos.matches(byExt), isTrue);
      expect(NoteMediaFilter.videos.matches(byAlt), isTrue);
      expect(NoteMediaFilter.images.matches(byAlt), isFalse);
    });

    test('resourceList 里的图片也算「有图片」', () {
      final note = _note(
        id: 'n1',
        content: '正文没有图片语法',
        resourceList: [
          {'uid': 'res-1', 'type': 'image/png', 'name': 'resources/res-1'},
        ],
      );

      expect(NoteMediaFilter.images.matches(note), isTrue);
    });

    test('fromId 兼容筛选名与侧边栏 id', () {
      expect(NoteMediaFilter.fromId('images'), NoteMediaFilter.images);
      expect(NoteMediaFilter.fromId('image_gallery'), NoteMediaFilter.images);
      expect(NoteMediaFilter.fromId('video_gallery'), NoteMediaFilter.videos);
      expect(NoteMediaFilter.fromId(null), NoteMediaFilter.all);
      expect(NoteMediaFilter.fromId('unknown'), NoteMediaFilter.all);
    });
  });

  group('DatabaseService.getNotesByMedia', () {
    late Database db;

    setUp(() async {
      db = await _openTestDb();
      await DatabaseService.upsertNote(
        db,
        _note(id: 'img-1', content: '带图\n![图片](file:///a.jpg)'),
      );
      await DatabaseService.upsertNote(
        db,
        _note(id: 'vid-1', content: '带视频\n![视频](file:///a.mp4)'),
      );
      await DatabaseService.upsertNote(
        db,
        _note(id: 'plain-1', content: '纯文字笔记'),
      );
      // 服务端资源路径没有扩展名，只有 resourceList 能判出来
      await DatabaseService.upsertNote(
        db,
        _note(
          id: 'res-1',
          content: '服务端图片',
          resourceList: [
            {'uid': 'res-1', 'type': 'image/jpeg', 'name': 'resources/res-1'},
          ],
        ),
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('images 只返回带图笔记（含 resourceList 图片），不含视频与纯文字', () async {
      final notes = await DatabaseService().getNotesByMedia(
        NoteMediaFilter.images,
        executor: db,
      );

      expect(notes.map((n) => n.id).toSet(), {'img-1', 'res-1'});
    });

    test('videos 只返回带视频笔记', () async {
      final notes = await DatabaseService().getNotesByMedia(
        NoteMediaFilter.videos,
        executor: db,
      );

      expect(notes.map((n) => n.id).toList(), ['vid-1']);
    });

    test('all 返回全部笔记', () async {
      final notes = await DatabaseService().getNotesByMedia(
        NoteMediaFilter.all,
        executor: db,
      );

      expect(notes.length, 4);
    });
  });

  group('画册窄列路径', () {
    late Database db;

    Note galleryNote({
      required String id,
      required String content,
      List<Map<String, dynamic>> resourceList = const [],
      DateTime? displayTime,
      DateTime? updatedAt,
      String rowStatus = 'NORMAL',
    }) {
      final created = DateTime(2026, 1, 1, 9);
      return Note(
        id: id,
        content: content,
        createdAt: created,
        updatedAt: updatedAt ?? created,
        displayTime: displayTime,
        resourceList: resourceList,
        rowStatus: rowStatus,
      );
    }

    setUp(() async {
      db = await _openTestDb();
      await DatabaseService.upsertNote(
        db,
        galleryNote(
          id: 'recent-image',
          content: '新图\n![图片](file:///body.jpg)',
          displayTime: DateTime(2026, 2, 1, 10),
        ),
      );
      await DatabaseService.upsertNote(
        db,
        galleryNote(
          id: 'resource-only',
          content: '资源图',
          resourceList: [
            {'uid': 'res-1', 'type': 'image/png', 'name': 'resources/res-1'},
          ],
          displayTime: DateTime(2026, 1, 15, 10),
        ),
      );
      // 归档笔记：getNotesByMedia 走 active_notes 视图，历来不排除归档，
      // 画册要保持同一可见范围。
      await DatabaseService.upsertNote(
        db,
        galleryNote(
          id: 'archived-image',
          content: '![图片](file:///archived.jpg)',
          displayTime: DateTime(2026, 1, 10, 10),
          rowStatus: 'ARCHIVED',
        ),
      );
      await DatabaseService.upsertNote(
        db,
        galleryNote(
          id: 'soft-deleted',
          content: '![图片](file:///deleted.jpg)',
          displayTime: DateTime(2026, 1, 5, 10),
          rowStatus: 'DELETED',
        ),
      );
      await DatabaseService.upsertNote(
        db,
        galleryNote(
          id: 'plain',
          content: '纯文字',
          displayTime: DateTime(2026, 1, 4, 10),
        ),
      );
      await DatabaseService.upsertNote(
        db,
        galleryNote(
          id: 'video',
          content: '![视频](file:///clip.mp4)',
          displayTime: DateTime(2026, 1, 3, 10),
        ),
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('粗筛与 getNotesByMedia 同口径：含资源/归档，排除纯文字/视频/软删', () async {
      final rows = await DatabaseService().getMediaGalleryRows(
        NoteMediaFilter.images,
        executor: db,
      );

      expect(
        rows.map((row) => row['id']).toSet(),
        {'recent-image', 'resource-only', 'archived-image', 'video'},
        reason: '视频行在粗筛里会出现、由后台精确过滤掉；纯文字与软删不应进入',
      );
      expect(
        rows.map((row) => row['id']),
        isNot(contains('plain')),
      );
      expect(
        rows.map((row) => row['id']),
        isNot(contains('soft-deleted')),
      );
    });

    test('后台瓦片构建：按 displayTime 倒序、资源图在前、视频互斥、去重', () {
      final rows = <Map<String, Object?>>[
        <String, Object?>{
          'id': 'old',
          'content': '![](file:///old.jpg)',
          'resourceList': '[]',
          'displayTime': '2025-01-01T09:00:00.000',
          'createdAt': '2025-01-01T09:00:00.000',
          'updatedAt': '2025-01-01T09:00:00.000',
        },
        <String, Object?>{
          'id': 'new',
          'content': '正文\n![图片](file:///body.jpg)\n'
              '![图片](file:///body.jpg)\n![视频](file:///clip.mp4)',
          'resourceList': jsonEncode(<Map<String, Object?>>[
            <String, Object?>{
              'uid': 'res-1',
              'type': 'image/png',
              'name': 'resources/res-1',
            },
            <String, Object?>{
              'uid': 'res-video',
              'type': 'video/mp4',
              'name': 'resources/res-video',
            },
          ]),
          // 显式 displayTime 必须优先于 updatedAt（精确到微秒）。
          'displayTime': '2026-01-01T09:00:00.123456',
          'createdAt': '2025-12-01T09:00:00.000',
          'updatedAt': '2025-12-31T09:00:00.000',
        },
        <String, Object?>{
          'id': 'fallback',
          'content': '![](https://example.com/remote.jpg)',
          'resourceList': '[]',
          'displayTime': null,
          'createdAt': '2024-01-01T09:00:00.000',
          // updatedAt 早于 createdAt 时按 createdAt 兜底（与 Note 一致）。
          'updatedAt': '2023-01-01T09:00:00.000',
        },
      ];

      final tiles = buildGalleryMediaTiles(rows);

      expect(
        tiles.map((tile) => '${tile['noteId']}/${tile['imagePath']}'),
        [
          'new//o/r/res-1',
          'new/file:///body.jpg',
          'old/file:///old.jpg',
          'fallback/https://example.com/remote.jpg',
        ],
      );
    });

    test('窄列构建不构造完整 Note，且只扫一遍媒体', () {
      Note.debugDateTimeParseCount = 0;
      MemosContentHelper.debugMarkdownMediaScanCount = 0;
      final rows = <Map<String, Object?>>[
        for (var i = 0; i < 5; i++)
          <String, Object?>{
            'id': 'n$i',
            'content': '![](file:///$i.jpg)',
            'resourceList': '[]',
            'displayTime': '2026-01-0${i + 1}T09:00:00.000',
            'createdAt': '2026-01-01T09:00:00.000',
            'updatedAt': '2026-01-01T09:00:00.000',
          },
      ];

      final tiles = buildGalleryMediaTiles(rows);

      expect(tiles, hasLength(5));
      expect(
        MemosContentHelper.debugMarkdownMediaScanCount,
        5,
        reason: '每行只扫一次正文媒体（资源列表也在这同一次提取里）',
      );
      expect(
        Note.debugDateTimeParseCount,
        0,
        reason: '窄列构建不经过 Note.fromMap（那会每行解析 3 次时间）',
      );
    });
  });
}
