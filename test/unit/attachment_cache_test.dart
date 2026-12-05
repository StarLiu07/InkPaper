import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:inkpaper/screens/image_viewer_screen.dart';
import 'package:inkpaper/utils/attachment_cache.dart';
import 'package:inkpaper/utils/attachment_maintenance.dart';
import 'package:inkpaper/widgets/note_thumbnail.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempDir;
  final cache = AttachmentCache.instance;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('inkpaper_attachment_');
    cache.debugSetImagesDir(tempDir.path);
  });

  tearDown(() async {
    cache.debugSetImagesDir(null);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('本地有同名 sha1 文件时命中缓存', () async {
    const remote = '/file/attachments/AAA111/image_1.jpg';
    final file = File('${tempDir.path}/${localFileNameForAttachment(remote)}');
    await file.writeAsBytes([1, 2, 3]);

    expect(cache.fileFor(remote)?.path, file.path);
    expect(cache.pathFor(remote), file.path);
  });

  test('本机没有副本时返回 null，下载后重新查盘命中', () async {
    const remote = '/file/attachments/BBB222/image_2.png';
    expect(cache.fileFor(remote), isNull);

    final file = File('${tempDir.path}/${localFileNameForAttachment(remote)}');
    await file.writeAsBytes([4, 5, 6]);

    // 命中结果被记忆，必须 invalidate 后才会重新查盘
    expect(cache.fileFor(remote), isNull);
    cache.invalidate();
    expect(cache.fileFor(remote)?.path, file.path);
  });

  test('普通网络路径不参与附件缓存', () async {
    const local = 'images/a.jpg';
    await File('${tempDir.path}/a.jpg').writeAsBytes([7]);

    expect(
      cache.fileFor(local)?.path,
      p.normalize(File('${tempDir.path}/a.jpg').path),
    );
    expect(cache.fileFor('https://example.com/a.jpg'), isNull);
  });
  test('flomo 相对图片路径命中正式图片目录，新增后无需刷新远程缓存', () async {
    const local = 'images/flomo_test_0.png';
    expect(cache.fileFor(local), isNull);
    final file = File('${tempDir.path}/flomo_test_0.png');
    await file.writeAsBytes([1, 2, 3]);
    expect(cache.fileFor(local)?.path, p.normalize(file.path));
    expect(cache.pathFor(local), p.normalize(file.path));
    expect(cache.fileFor('images/../outside.png'), isNull);
  });

  testWidgets('flomo 图片在缩略图与全屏查看器使用同一正式文件', (tester) async {
    final file = File('${tempDir.path}/flomo_view_0.png');
    file.writeAsBytesSync([1, 2, 3]);
    const relative = 'images/flomo_view_0.png';
    expect(NoteThumbnail.localSource(relative)?.path, p.normalize(file.path));
    file.writeAsBytesSync(img.encodePng(img.Image(width: 2, height: 2)));
    await tester.pumpWidget(
      const MaterialApp(
        home: ImageViewerScreen(
          imagePaths: [relative],
          initialIndex: 0,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
    final providers = tester.widgetList<Image>(find.byType(Image)).map((image) {
      final provider = image.image;
      return provider is ResizeImage ? provider.imageProvider : provider;
    });
    expect(
      providers
          .whereType<FileImage>()
          .any((image) => p.equals(image.file.path, file.path)),
      isTrue,
    );
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pumpWidget(const SizedBox());
  });
}
