import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_media_filter.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/attachment_cache.dart';
import 'package:inkpaper/utils/image_cache_manager.dart';
import 'package:inkpaper/utils/image_decode_width.dart';
import 'package:inkpaper/utils/thumb_cache.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/press_scale.dart';

/// 「有图片」画册：宫格浏览所有带图笔记（参考 flomo 画廊视图）。
///
/// 相册按时间排列，记录的是「拍过什么」；这里的每一张图都连着一条笔记，
/// 记录的是「当时在想什么」——点图直接进笔记详情。
///
/// 数据源必须是**全库查询**：首页是 50 条一页的分页缓存，直接扫
/// `appProvider.notes` 只会覆盖「滑到过的那几页」，后面的图全都不见了。
/// 这正是这个页面以前「看起来只显示最近图片」的原因。
class ImageGalleryScreen extends StatefulWidget {
  const ImageGalleryScreen({super.key});

  @override
  State<ImageGalleryScreen> createState() => _ImageGalleryScreenState();
}

/// 一张瓦片：哪条笔记的哪张图。
///
/// 画册只需要笔记 id（点击进详情）与图片路径，不保留整条 Note。
typedef _GalleryTileEntry = ({String noteId, String imagePath});

class _ImageGalleryScreenState extends State<ImageGalleryScreen> {
  late Future<List<_GalleryTileEntry>> _tilesFuture = _loadTiles();

  Future<List<_GalleryTileEntry>> _loadTiles() async {
    // SQL 只做粗筛并返回窄列；精确的图片/视频分流、图片路径提取和按
    // displayTime 排序都在后台 isolate 一次完成，UI isolate 不再构造整库
    // Note，也不再对同一批笔记重新扫一遍正文。
    final rows = await DatabaseService().getMediaGalleryRows(
      NoteMediaFilter.images,
    );
    final tiles = await compute(buildGalleryMediaTiles, rows);
    return <_GalleryTileEntry>[
      for (final tile in tiles)
        (
          noteId: tile['noteId'] ?? '',
          imagePath: tile['imagePath'] ?? '',
        ),
    ];
  }

  Future<void> _reload() async {
    final future = _loadTiles();
    setState(() {
      _tilesFuture = future;
    });
    await future;
  }

  /// 收集所有带图笔记的（笔记 × 图片）瓦片，按展示时间倒序。
  ///
  /// 已由 `buildGalleryMediaTiles` 在后台 isolate 完成；保留说明是为了让
  /// 后来人不要又把这段搬回 build / UI isolate。
  @override
  Widget build(BuildContext context) {
    // 底纹由 GlassScaffold 负责：顶栏透明，宫格从状态栏下面直接铺在纸面上。
    return GlassScaffold(
      appBar: GlassScaffold.buildGlassAppBar(
        context,
        title: AppLocalizationsSimple.of(context)?.imageGallery ?? '有图片',
      ),
      body: FutureBuilder<List<_GalleryTileEntry>>(
        future: _tilesFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          final tiles = snapshot.data ?? const <_GalleryTileEntry>[];
          if (tiles.isEmpty) {
            return _buildEmptyState();
          }

          return RefreshIndicator(
            onRefresh: _reload,
            color: AppTheme.primaryColor,
            child: GridView.builder(
              padding: const EdgeInsets.all(2),
              physics: const AlwaysScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 2,
                crossAxisSpacing: 2,
              ),
              itemCount: tiles.length,
              itemBuilder: (context, index) {
                final tile = tiles[index];
                return _GalleryTile(
                  key: ValueKey('${tile.noteId}-${tile.imagePath}'),
                  noteId: tile.noteId,
                  imagePath: tile.imagePath,
                  onTap: () => context.push('/note/${tile.noteId}'),
                );
              },
            ),
          );
        },
      ),
    );
  }

  /// 空态：青瓷徽章 + 一张说明纸卡，不做大片留白。
  Widget _buildEmptyState() {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const GlassIconBadge(
              icon: Icons.photo_library_outlined,
              size: 64,
              iconSize: 30,
            ),
            const SizedBox(height: 20),
            Text(
              AppLocalizationsSimple.of(context)?.noImageNotes ?? '还没有带图片的笔记',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontSize: 15,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: PaperSurfaceCard(
                padding: const EdgeInsets.all(14),
                child: Text(
                  '在笔记里插入图片后，这里会按时间把图片铺成画册',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12.5,
                    height: 1.6,
                    color: muted.withValues(alpha: 0.8),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 单张画廊瓦片：缩略图渲染逻辑与卡片九宫格同源（ThumbCache 两档复用）。
class _GalleryTile extends StatelessWidget {
  const _GalleryTile({
    required this.noteId,
    required this.imagePath,
    required this.onTap,
    super.key,
  });

  final String noteId;
  final String imagePath;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    const decodeWidth = kGridTileDecodeWidth;

    // 缩略图是不透明子块，InkWell 的水波纹完全被盖住，点击只剩「什么都没
    // 发生」；按住时整块轻缩一下，InkWell 保留 onTap 与无障碍语义。
    return PressScale(
      child: InkWell(
        onTap: onTap,
        child: _buildImage(context, imagePath, decodeWidth, isDarkMode),
      ),
    );
  }

  Widget _buildImage(
    BuildContext context,
    String path,
    int decodeWidth,
    bool isDarkMode,
  ) {
    // 占位与失败态都退回素纸 / 深墨底色：灰阶硬编码在暖纸上会发脏。
    final placeholderColor = isDarkMode
        ? AppTheme.darkSurfaceRaisedColor
        : AppTheme.surfaceSubtleColor;
    final brokenIconColor = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;

    Widget broken() => ColoredBox(
          color: placeholderColor,
          child: Center(
            child: Icon(Icons.broken_image, color: brokenIconColor),
          ),
        );

    Widget placeholder() => ColoredBox(color: placeholderColor);

    // 数据维护里缓存过的服务端附件：直接读本地副本
    final cachedAttachment = AttachmentCache.instance.fileFor(path);
    if (cachedAttachment != null) {
      final thumb = ThumbCache.instance.lookup(
        cachedAttachment.path,
      );
      return Image.file(
        thumb ?? cachedAttachment,
        fit: BoxFit.cover,
        cacheWidth: thumb == null ? decodeWidth : null,
        gaplessPlayback: true,
        filterQuality: FilterQuality.low,
        errorBuilder: (context, error, stackTrace) => broken(),
      );
    }

    if (path.startsWith('file://')) {
      final filePath = path.replaceFirst('file://', '');
      // 未生成缩略图时挂后台补齐，下次进入直接命中
      final thumb = ThumbCache.instance.lookup(filePath);
      if (thumb == null) {
        unawaited(ThumbCache.instance.ensure(filePath));
      }
      return Image.file(
        thumb ?? File(filePath),
        key: ValueKey(thumb?.path ?? filePath),
        fit: BoxFit.cover,
        cacheWidth: thumb == null ? decodeWidth : null,
        gaplessPlayback: true,
        filterQuality: FilterQuality.low,
        errorBuilder: (context, error, stackTrace) => broken(),
      );
    }

    if (path.startsWith('http://') || path.startsWith('https://')) {
      return CachedNetworkImage(
        imageUrl: path,
        cacheManager: ImageCacheManager.authImageCache,
        fit: BoxFit.cover,
        memCacheWidth: decodeWidth,
        fadeInDuration: const Duration(milliseconds: 150),
        placeholder: (context, url) => placeholder(),
        errorWidget: (context, url, error) => broken(),
      );
    }

    // 旧版正文里的服务器资源路径：上面已经查过附件缓存，走到这里说明
    // 本机没有副本。账号退役后无法再联网取图，只能显示占位。
    return broken();
  }
}
