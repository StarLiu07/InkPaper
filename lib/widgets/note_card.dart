import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/image_viewer_screen.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/image_cache_manager.dart'; // 🔥 添加长期缓存管理器
import 'package:inkpaper/utils/image_decode_width.dart';
import 'package:inkpaper/utils/memos_content_helper.dart';
import 'package:inkpaper/utils/note_preview_builder.dart';
import 'package:inkpaper/utils/note_reference.dart';
import 'package:inkpaper/utils/note_timestamp_format.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/utils/tag_utils.dart' as tag_utils;
import 'package:inkpaper/utils/text_style_helper.dart';
import 'package:inkpaper/utils/todo_parser.dart';
import 'package:inkpaper/widgets/live_photo_badge.dart';
import 'package:inkpaper/widgets/note_actions_ui.dart';
import 'package:inkpaper/widgets/note_image_grid.dart';
import 'package:inkpaper/widgets/note_more_options_menu.dart';
import 'package:inkpaper/widgets/note_preview_text.dart';
import 'package:inkpaper/widgets/note_tag_pill.dart';
import 'package:inkpaper/widgets/note_thumbnail.dart';
import 'package:inkpaper/widgets/note_video_card.dart';
import 'package:inkpaper/widgets/saveable_image.dart';
import 'package:provider/provider.dart';

/// 卡片时间戳格式。
///
/// 格式化器与缩减规则抽到 `utils/note_timestamp_format.dart`，与详情页共用。

/// 卡片落定后的一次性中性微光。
///
/// [created] 是新建落纸：描边亮起、淡中性底晕扩散，并在时间戳左侧亮起
/// 一枚印点与涟漪；[edited] 是编辑保存：只做一次安静的描边微光。
enum NoteCardHighlightKind { created, edited }

class NoteCard extends StatefulWidget {
  const NoteCard({
    required this.note,
    required this.onEdit,
    required this.onDelete,
    required this.onPin,
    this.onNoteUpdated, // 新增：笔记更新回调（用于统一组件）
    this.disableTagNavigation = false, // 🎯 是否禁用标签点击跳转（避免无限嵌套）
    this.onTagTap,
    this.highlightQuery,
    this.isExample = false, // 示例笔记：更多菜单里的删除也走 onDelete
    this.playDeleteExit,
    this.highlightKind,
    this.highlightToken = 0,
    super.key,
  });
  final Note note; // 🚀 直接传递完整Note对象，避免查找
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onPin;
  final VoidCallback? onNoteUpdated; // 可选的笔记更新回调
  final bool isExample; // 是否为示例笔记（未落库）

  /// 删除时先播放「行从右往左退出」的动效，动效结束再真删。
  /// 卡片自己不知道所在列表长什么样，由列表页注入。
  final Future<void> Function()? playDeleteExit;
  final bool disableTagNavigation; // 是否禁用标签跳转
  final ValueChanged<String>? onTagTap;
  final String? highlightQuery;

  /// 可选的一次性落定微光；默认 null，普通历史卡片不创建任何控制器。
  final NoteCardHighlightKind? highlightKind;

  /// 每次触发递增。同一种微光重复触发时靠它区分，避免同一个值被吞掉。
  final int highlightToken;

  // 🚀 便捷访问属性
  String get content => note.content;

  /// 卡片右上角展示的时间：统一用创建时间，与详情页一致。
  ///
  /// 之前取的是 updatedAt，而详情页展示 createdAt、首页默认又按 createdAt 排序，
  /// 结果同一条笔记在列表里和详情里是两个时间，列表的日期顺序看起来也乱。
  /// 编辑时间本身还会随待办勾选、同步不断变化，不适合当"这条笔记是什么时候写的"。
  DateTime get timestamp => note.createdAt;
  List<String> get tags => note.tags;
  bool get isPinned => note.isPinned;
  String get id => note.id;

  @override
  State<NoteCard> createState() => _NoteCardState();
}

class _CardDoubleTapRecognizer extends DoubleTapGestureRecognizer {
  late bool Function(Offset position) isOnExpansionButton;

  // 让按钮的单击在抬手时完成，避免卡片双击编辑扣住这次手势约 300ms。
  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      !isOnExpansionButton(event.position) && super.isPointerAllowed(event);
}

class _NoteCardState extends State<NoteCard> with TickerProviderStateMixin {
  // Feed cards collapse only the text body. Media is laid out separately.
  static const int _maxLines = 6;

  late AnimationController _controller;
  late Animation<double> _scaleAnimation;
  final ValueNotifier<bool> _expandedNotifier = ValueNotifier<bool>(false);
  final GlobalKey _expansionButtonKey = GlobalKey();
  Note? _optimisticNote;

  /// 落定微光总时长：新建态把印点与涟漪算满 620ms，编辑态只留 480ms。
  static const Duration _createdHighlightDuration = Duration(milliseconds: 620);
  static const Duration _editedHighlightDuration = Duration(milliseconds: 480);

  /// 描边 / 底晕在微光总时长里黯淡掉的最后时刻。
  static const int _glowFadeMilliseconds = 480;

  /// 普通历史卡片不创建它：`late` 取用时才实例化，零额外控制器。
  AnimationController? _highlightController;
  NoteCardHighlightKind? _activeHighlight;

  AnimationController get _highlight {
    final existing = _highlightController;
    if (existing != null) {
      return existing;
    }
    final controller = AnimationController(
      vsync: this,
      duration: _createdHighlightDuration,
    );
    controller.addStatusListener(_handleHighlightStatus);
    _highlightController = controller;
    return controller;
  }

  bool get _highlighting => _activeHighlight != null;

  Color _highlightColor({required bool isDarkMode}) =>
      isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;

  double get _glowRemaining {
    final controller = _highlightController;
    final total = controller?.duration?.inMilliseconds ?? 0;
    if (controller == null || total <= 0) {
      return 0;
    }
    final portion = (_glowFadeMilliseconds / total).clamp(0.0, 1.0);
    final progress = (controller.value / portion).clamp(0.0, 1.0);
    return 1 - Curves.easeOutCubic.transform(progress);
  }

  /// 印点在场程度：快速出现、短暂停留、静默消散。
  double get _dotPresence {
    final controller = _highlightController;
    if (controller == null) {
      return 0;
    }
    final t = controller.value;
    if (t <= 0.12) {
      return Curves.easeOutCubic.transform(t / 0.12);
    }
    if (t >= 0.7) {
      return 1 - Curves.easeInCubic.transform((t - 0.7) / 0.3);
    }
    return 1;
  }

  double get _rippleProgress {
    final controller = _highlightController;
    if (controller == null) {
      return 1;
    }
    return (controller.value / 0.75).clamp(0.0, 1.0);
  }

  void _startHighlight(NoteCardHighlightKind kind) {
    _activeHighlight = kind;
    final controller = _highlight;
    controller.duration = kind == NoteCardHighlightKind.created
        ? _createdHighlightDuration
        : _editedHighlightDuration;
    controller.forward(from: 0);
  }

  void _handleHighlightStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed &&
        mounted &&
        _activeHighlight != null) {
      setState(() => _activeHighlight = null);
    }
  }

  /// 估算「全文」按钮是否必要，不再做 TextPainter 精确测量。
  /// 只扫描前 600 个字符：6 行预览最多用到一两百字，足够判断。

  Note get _effectiveNote => _optimisticNote ?? widget.note;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: AppTheme.motionFast,
    );
    // 0 → 1 表示「按下程度」。旧值 1 → 0.98 会让两端的缩放差只有 0.0006，
    // 实际表现是卡片恒定居中缩小 3%，点按时几乎没有反馈。
    _scaleAnimation = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: _controller, curve: AppTheme.motionCurve),
    );

    final highlightKind = widget.highlightKind;
    if (highlightKind != null) {
      _startHighlight(highlightKind);
    }
  }

  @override
  void didUpdateWidget(NoteCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final highlightKind = widget.highlightKind;
    // token 与 kind 任一变化都要重播：同一张卡片先落纸、紧接着被编辑时，
    // 列表可能先只换 kind 而 token 已在这张卡上用过，只看 token 会漏拍。
    if (highlightKind != null &&
        (widget.highlightToken != oldWidget.highlightToken ||
            highlightKind != oldWidget.highlightKind)) {
      _startHighlight(highlightKind);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _highlightController?.removeStatusListener(_handleHighlightStatus);
    _highlightController?.dispose();
    _expandedNotifier.dispose();
    super.dispose();
  }

  Future<void> _copyNoteContent() async {
    final text = MemosContentHelper.previewVisibleText(widget.content).trim();
    final copyText = text.isEmpty ? widget.content.trim() : text;
    if (copyText.isEmpty) {
      return;
    }

    await Clipboard.setData(ClipboardData(text: copyText));
    if (!mounted) {
      return;
    }
    unawaited(HapticFeedback.selectionClick());
    SnackBarUtils.showSuccess(context, '已复制笔记内容');
  }

  // 处理标签和Markdown内容
  Widget _buildContent() {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final note = _effectiveNote;

    // 一次扫出图片与视频：分两次取会把正文正则跑两遍，而卡片滚动时每次
    // build 都走这里（长笔记正文几千字、二十几张图）
    final mediaPaths = MemosContentHelper.extractNoteMediaPaths(note);
    final imagePaths = mediaPaths.images;
    // 视频与图片互斥，一条笔记最多一段，取第一条即可
    final videoPaths = mediaPaths.videos;

    // 轻量预览：一次解析成纯文本 + 样式区间，渲染侧只产出一个 Text.rich。
    // 末尾的纯标签行抽成胶囊行，正文只留真正要读的内容（不改写原文）。
    final split = tag_utils.extractTrailingTags(note.content);
    final bodyContent = split.bodyContent;
    final trailingTags = split.trailingTags;
    final preview = NotePreviewCache.resolve(bodyContent);
    final hasTextContent = !preview.isEmpty;
    final hasMedia = imagePaths.isNotEmpty || videoPaths.isNotEmpty;

    // 用实际显示的正文估算行数，避免为了「展开」重新解析原文。
    final expansionText =
        MemosContentHelper.previewTextForExpansion(preview.text);

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        final needsExpansion = bodyContent.length > defaultPreviewParseLimit ||
            _shouldOfferExpansion(
              expansionText,
              availableWidth,
              AppTextStyles.bodyLarge(context, height: 1.6).fontSize ?? 15,
            );

        // 计算图片网格尺寸
        const spacing = 4.0;
        final imageWidth = (availableWidth - spacing * 2) / 3;
        final imageCount = imagePaths.length > 9 ? 9 : imagePaths.length;
        final rowsNeeded = ((imageCount - 1) ~/ 3 + 1).clamp(0, 3);
        final gridHeight = rowsNeeded * imageWidth + (rowsNeeded - 1) * spacing;

        // 解码尺寸按格子实际像素宽度定，不要固定 720：
        // 三列网格每格约 110dp，固定 720 宽会多解出 4 倍以上的像素，
        // 十几张图就能把 ImageCache 顶满并触发反复回收。
        final decodeWidth =
            (imageWidth * MediaQuery.devicePixelRatioOf(context)).round();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasTextContent || needsExpansion)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ValueListenableBuilder<bool>(
                    valueListenable: _expandedNotifier,
                    builder: (context, isExpanded, child) => NotePreviewText(
                      content: bodyContent,
                      trimTrailingWhitespace: hasMedia,
                      parseLimit: isExpanded
                          ? bodyContent.length
                          : defaultPreviewParseLimit,
                      style: AppTextStyles.bodyLarge(
                        context,
                        height: 1.6,
                        color: isDarkMode
                            ? AppTheme.darkTextPrimaryColor
                            : AppTheme.textPrimaryColor,
                      ),
                      accentColor: isDarkMode
                          ? AppTheme.primaryLightColor
                          : AppTheme.primaryColor,
                      maxLines:
                          (!isExpanded && needsExpansion) ? _maxLines : null,
                      highlightQuery: widget.highlightQuery,
                      onCheckboxTap: _toggleTodoItem,
                      onLinkTap: (href) {
                        final id = NoteReference.targetFromHref(href);
                        if (id != null && id.isNotEmpty) {
                          context.push('/note/${Uri.encodeComponent(id)}');
                        } else {
                          _openNote(context);
                        }
                      },
                      // 正文里的 #标签 可点击：直接进该标签的笔记列表，
                      // 比先跳详情再找标签少一步（标签页复用现有路由与筛选逻辑）
                      onTagTap: (tagPath) => context.pushNamed(
                        'tag-notes',
                        queryParameters: {'tag': tagPath},
                      ),
                    ),
                  ),
                  if (needsExpansion)
                    ValueListenableBuilder<bool>(
                      valueListenable: _expandedNotifier,
                      builder: (context, isExpanded, _) => GestureDetector(
                        key: _expansionButtonKey,
                        onTap: () {
                          // 🎯 切换展开/收起状态
                          _expandedNotifier.value = !_expandedNotifier.value;
                        },
                        behavior: HitTestBehavior.opaque,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 4, bottom: 4),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                isExpanded
                                    ? (AppLocalizationsSimple.of(context)
                                            ?.collapse ??
                                        '收起')
                                    : (AppLocalizationsSimple.of(context)
                                            ?.fullText ??
                                        '展开'), // flomo 用「展开」，比「全文」更短
                                style: AppTextStyles.bodyMedium(
                                  context,
                                  color: isDarkMode
                                      ? AppTheme.primaryLightColor
                                      : AppTheme.primaryColor,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(width: 2),
                              Icon(
                                isExpanded
                                    ? Icons.keyboard_arrow_up
                                    : Icons.keyboard_arrow_down,
                                size: 16,
                                color: isDarkMode
                                    ? AppTheme.primaryLightColor
                                    : AppTheme.primaryColor,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            if (videoPaths.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(top: hasTextContent ? 10.0 : 0),
                child: NoteVideoCard(
                  videoPath: videoPaths.first,
                  height: 180,
                ),
              )
            else if (imagePaths.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(top: hasTextContent ? 10.0 : 0),
                child: SizedBox(
                  width: availableWidth,
                  height: gridHeight,
                  child: Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: List.generate(imageCount, (index) {
                      final imageItem = SizedBox(
                        width: imageWidth,
                        height: imageWidth,
                        child: _buildUniformImageItem(
                          imagePaths[index],
                          imagePaths: imagePaths,
                          index: index,
                          decodeWidth: decodeWidth,
                        ),
                      );

                      if (index != 8 || imagePaths.length <= 9) {
                        return imageItem;
                      }

                      return SizedBox(
                        width: imageWidth,
                        height: imageWidth,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            imageItem,
                            Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: () => _showAllImages(imagePaths),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.6),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    '+${imagePaths.length - 8}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ),
                ),
              ),
            if (trailingTags.isNotEmpty)
              Padding(
                // 纯标签笔记既无正文也无媒体：胶囊从卡片顶端直接开始
                padding:
                    EdgeInsets.only(top: hasTextContent || hasMedia ? 8 : 0),
                child: NoteTagWrap(
                  tags: trailingTags,
                  highlightQuery: widget.highlightQuery,
                  onTagTap: _openTrailingTag,
                ),
              ),
          ],
        );
      },
    );
  }

  /// 估算文本是否超过 [_maxLines] 行。
  ///
  /// 用字符宽度估算替代 `TextPainter.layout`：后者每张卡片每次 build 都要
  /// 跑一遍完整文本排版，是列表滚动时最贵的一步。这里宽度按字号折算，
  /// 全角字符记 1 个、半角记 0.55 个，误差只影响「全文」按钮是否出现，
  /// 不影响文本本身的截断（`Text.rich` 的 ellipsis 会兜底）。
  bool _shouldOfferExpansion(
    String text,
    double maxWidth,
    double fontSize,
  ) {
    if (maxWidth <= 0 || fontSize <= 0) {
      return false;
    }

    // 只扫前 600 字符，6 行预览用不到更多
    final sample = text.length > 600 ? text.substring(0, 600) : text;
    final charsPerLine = (maxWidth / fontSize).floor();
    if (charsPerLine <= 0) {
      return false;
    }

    var lines = 0;
    for (final segment in sample.split('\n')) {
      final visual = _visualLength(segment);
      lines += visual == 0 ? 1 : (visual / charsPerLine).ceil();
      if (lines > _maxLines) {
        return true;
      }
    }
    return false;
  }

  double _visualLength(String value) {
    var width = 0.0;
    for (var i = 0; i < value.length; i++) {
      final code = value.codeUnitAt(i);
      // 拉丁字符、数字、常见半角标点按 0.55 折算，CJK 与全角按 1
      width += code < 0x2E80 ? 0.55 : 1.0;
    }
    return width;
  }

  /// 解码前的静态占位块。
  ///
  /// 刻意不放转圈动画：N 张图同时等待时，N 个逐帧动画会让整张卡片每帧重绘，
  /// 反而比空占位更卡。
  Widget _buildThumbPlaceholder() {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    return ColoredBox(
      color: isDarkMode
          ? AppTheme.darkSurfaceRaisedColor
          : AppTheme.surfaceSubtleColor,
    );
  }

  // 构建统一大小的单个图片项
  Widget _buildUniformImageItem(
    String imagePath, {
    List<String>? imagePaths,
    int index = 0,
    int? decodeWidth,
  }) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final placeholderColor = isDarkMode
        ? AppTheme.darkSurfaceRaisedColor
        : AppTheme.surfaceSubtleColor;
    final brokenIconColor = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;
    try {
      final source = NoteThumbnail.localSource(imagePath);
      final thumb = NoteThumbnail.peek(source, _memDecodeWidth(decodeWidth));
      final cachedInMemory = thumb != null &&
          PaintingBinding.instance.imageCache.containsKey(FileImage(thumb));
      return GestureDetector(
        onTap: () => _showFullscreenImage(
          imagePath,
          imagePaths: imagePaths,
          initialIndex: index,
        ),
        child: Container(
          width: double.infinity,
          height: 120, // 添加明确的高度
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: placeholderColor,
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: _DeferredThumbnail(
                  key: ValueKey((imagePath, _memDecodeWidth(decodeWidth))),
                  immediate: cachedInMemory,
                  placeholder: _buildThumbPlaceholder(),
                  builder: () => _buildImageWidget(
                    imagePath,
                    context,
                    decodeWidth: decodeWidth,
                    localSource: source,
                    knownThumb: thumb,
                  ),
                ),
              ),
              // Live 图：右下角之外最容易看到的位置，缩略图只有 120 高
              if (LivePhotoBadge.shouldShow(imagePath))
                const Positioned(
                  right: 6,
                  top: 6,
                  child: LivePhotoBadge(),
                ),
            ],
          ),
        ),
      );
    } on Object catch (e) {
      if (kDebugMode) {
        debugPrint('Error building image item: $e for path $imagePath');
      }
      return DecoratedBox(
        decoration: BoxDecoration(
          color: placeholderColor,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Center(child: Icon(Icons.broken_image, color: brokenIconColor)),
      );
    }
  }

  // 显示所有图片
  void _showAllImages(List<String> imagePaths) {
    try {
      ImageViewerScreen.open(context, imagePaths: imagePaths);
    } on Object catch (e) {
      if (kDebugMode) {
        debugPrint('Error showing all images: $e');
      }
      SnackBarUtils.showError(
        context,
        AppLocalizationsSimple.of(context)?.cannotDisplayImage ?? '无法显示图片',
      );
    }
  }

  // 显示全屏图片
  void _showFullscreenImage(
    String imagePath, {
    List<String>? imagePaths,
    int initialIndex = 0,
  }) {
    try {
      final paths = imagePaths ?? [imagePath];
      ImageViewerScreen.open(
        context,
        imagePaths: paths,
        initialIndex: initialIndex,
      );
    } on Object catch (e) {
      if (kDebugMode) {
        debugPrint('Error showing fullscreen image: $e');
      }
      SnackBarUtils.showError(
        context,
        AppLocalizationsSimple.of(context)?.cannotDisplayImage ?? '无法显示图片',
      );
    }
  }

  // 🎯 切换指定索引的待办事项
  void _toggleTodoItem(int todoIndex) {
    final currentNote = _effectiveNote;
    final todos = TodoParser.parseTodos(currentNote.content);
    if (todoIndex < 0 || todoIndex >= todos.length) {
      if (kDebugMode) {
        debugPrint('NoteCard: 待办事项索引越界 $todoIndex/${todos.length}');
      }
      return;
    }

    // 切换待办事项的状态
    final todo = todos[todoIndex];
    final newContent =
        TodoParser.toggleTodoAtLine(currentNote.content, todo.lineNumber);

    if (kDebugMode) {
      debugPrint(
        'NoteCard: 切换待办事项 #$todoIndex 行${todo.lineNumber}: "${todo.text}"',
      );
    }

    setState(() {
      _optimisticNote = currentNote.copyWith(
        content: newContent,
        updatedAt: DateTime.now(),
        tags: tag_utils.extractTagsFromContent(newContent),
        isSynced: false,
      );
    });

    // 更新笔记
    final appProvider = Provider.of<AppProvider>(context, listen: false);
    appProvider.updateNote(currentNote, newContent).then((success) {
      if (kDebugMode) {
        debugPrint('NoteCard: 待办事项状态已更新 success=$success');
      }
      if (!mounted) {
        return;
      }
      if (!success) {
        setState(() {
          _optimisticNote = null;
        });
        SnackBarUtils.showError(
          context,
          AppLocalizationsSimple.of(context)?.updateFailed ?? '更新失败',
        );
      }
    }).catchError((error) {
      if (kDebugMode) {
        debugPrint('NoteCard: 更新待办事项失败: $error');
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _optimisticNote = null;
      });
      SnackBarUtils.showError(
        context,
        AppLocalizationsSimple.of(context)?.updateFailed ?? '更新失败',
      );
    });
  }

  // 构建图片组件，支持不同类型的图片源，支持长按保存
  /// 卡片格子的解码宽度（物理像素），与九宫格、编辑器共用的档位口径一致。
  int _memDecodeWidth(int? decodeWidth) => decodeWidth == null
      ? 720
      : gridTileDecodeWidth(decodeWidth.toDouble(), 1);

  Widget _buildImageWidget(
    String imagePath,
    BuildContext context, {
    int? decodeWidth,
    File? localSource,
    File? knownThumb,
  }) {
    // 缩略图按卡片格子的实际像素宽度解码；全屏查看由 ImageViewerScreen 自己加载原图。
    // 网格缩略图统一收敛到 480/720 两个粗档，与详情页九宫格共用同一份缓存，
    // 进出详情时不必把同一批图重新解码一遍。
    final memWidth = _memDecodeWidth(decodeWidth);
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final placeholderColor = isDarkMode
        ? AppTheme.darkSurfaceRaisedColor
        : AppTheme.surfaceSubtleColor;
    final brokenIconColor = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;
    try {
      if (localSource != null) {
        return NoteThumbnail(
          source: localSource,
          width: memWidth,
          cachedThumbnail: knownThumb,
          placeholder: _buildThumbPlaceholder(),
          errorBuilder: (context, error, stackTrace) => Center(
            child: Icon(Icons.broken_image, color: brokenIconColor),
          ),
        );
      }

      if (imagePath.startsWith('http://') || imagePath.startsWith('https://')) {
        // 🚀 网络图片 - 90天长期缓存，支持长按保存
        return SaveableImage(
          imageUrl: imagePath,
          child: CachedNetworkImage(
            imageUrl: imagePath,
            cacheManager: ImageCacheManager.authImageCache, // 🔥 90天缓存
            fit: BoxFit.cover,
            memCacheWidth: memWidth,
            fadeInDuration: const Duration(milliseconds: 150),
            fadeOutDuration: const Duration(milliseconds: 50),
            placeholder: (context, url) => ColoredBox(
              color: placeholderColor,
              child: const SizedBox(),
            ),
            errorWidget: (context, url, error) {
              // 🔥 离线模式：即使网络失败，也尝试从缓存加载
              return FutureBuilder<File?>(
                future: _getCachedImageFile(url),
                builder: (context, snapshot) {
                  if (snapshot.hasData && snapshot.data != null) {
                    return Image.file(
                      snapshot.data!,
                      fit: BoxFit.cover,
                      cacheWidth: memWidth,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.low,
                    );
                  }
                  return ColoredBox(
                    color: placeholderColor,
                    child: Icon(
                      Icons.broken_image,
                      color: brokenIconColor,
                      size: 20,
                    ),
                  );
                },
              );
            },
          ),
        );
      }

      // 默认情况
      // if (kDebugMode) debugPrint('NoteCard: 未知图片路径格式: $imagePath');
      return Center(child: Icon(Icons.broken_image, color: brokenIconColor));
    } on Object catch (e) {
      if (kDebugMode) {
        debugPrint('Error in _buildImageWidget: $e for $imagePath');
      }
      return Center(child: Icon(Icons.broken_image, color: brokenIconColor));
    }
  }

  // 🔥 从缓存获取图片文件（离线模式）
  Future<File?> _getCachedImageFile(String url) async {
    try {
      final fileInfo =
          await ImageCacheManager.authImageCache.getFileFromCache(url);
      return fileInfo?.file;
    } on Object catch (e) {
      if (kDebugMode) {
        debugPrint('获取缓存图片失败: $e');
      }
      return null;
    }
  }

  // 显示更多选项菜单（使用统一组件，和详情页完全相同的功能）
  void _showMoreOptions(BuildContext context) {
    NoteMoreOptionsMenu.show(
      context: context,
      note: widget.note,
      onNoteUpdated: widget.onNoteUpdated, // 传递回调
      onDeleteOverride: widget.isExample ? widget.onDelete : null,
      playDeleteExit: widget.playDeleteExit,
    );
  }

  /// 进详情前先把图片预取掉：解码/读缓存挤进路由转场，详情首帧不再等图。
  void _precacheDetailImages(BuildContext context) {
    if (widget.isExample) {
      return;
    }
    final imagePaths = MemosContentHelper.extractNoteImagePaths(widget.note);
    if (imagePaths.isEmpty) {
      return;
    }
    NoteImageGrid.precacheNoteImages(context, imagePaths);
  }

  /// 侧滑操作项：圆形小图标 + 文字（flomo 风格）。
  ///
  /// 背景保持透明，露出页面底色，而不是一整条彩色块。
  Widget _buildSlideAction({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onPressed,
  }) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    return CustomSlidableAction(
      onPressed: (actionContext) {
        unawaited(Slidable.of(actionContext)?.close());
        onPressed();
      },
      backgroundColor: Colors.transparent,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: color.withValues(alpha: isDarkMode ? 0.2 : 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 19, color: color),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              height: 1.1,
              color: isDarkMode
                  ? AppTheme.darkTextSecondaryColor
                  : AppTheme.textSecondaryColor,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final pinnedColor =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    // 纸卡圆角对齐新 Token 底座（r20），图片格子仍是 r8
    final cardRadius = BorderRadius.circular(AppRadius.xl);
    // 纯中性纸卡：置顶只用更清晰的中性发丝描边，普通卡片用常规 hairline
    final borderColor = widget.isPinned
        ? pinnedColor.withValues(alpha: isDarkMode ? 0.30 : 0.22)
        : AppTheme.hairlineColor(isDarkMode);

    final card = ClipRRect(
      borderRadius: cardRadius,
      child: Slidable(
        key: ValueKey(widget.id),
        dragStartBehavior: DragStartBehavior.start,
        // flomo 式滑出：小圆图标 + 文字，底色透明，不糊一大块颜色
        endActionPane: ActionPane(
          motion: const DrawerMotion(),
          extentRatio: 0.23,
          children: [
            _buildSlideAction(
              icon: Icons.hub_outlined,
              label: AppLocalizationsSimple.of(context)?.relatedNotes ?? '相关笔记',
              color: AppTheme.primaryColor,
              onPressed: () => NoteActionsUi.showRelatedNotes(
                context: context,
                note: widget.note,
              ),
            ),
          ],
        ),
        child: AnimatedBuilder(
          animation: _controller,
          // 静态子树交给 child。否则按下时的缩放动画会按帧重建整棵卡片
          // 子树：正文预览、待办 span 切分、图片网格全部重跑一遍。
          child: _buildCardBody(
            cardRadius: cardRadius,
            borderColor: borderColor,
            isDarkMode: isDarkMode,
          ),
          builder: (context, child) => Transform.scale(
            scale: 1.0 - (_scaleAnimation.value * 0.03),
            child: child,
          ),
        ),
      ), // 🔥 Slidable 结束
    ); // 🔥 ClipRRect 结束

    // 恒定单一树形：高光起止只增删最后一层画笔，卡片主体的 element 槽位
    // 全程不变。若按 _highlighting 在「只有卡片」与「卡片 + Stack」两套树间
    // 切换，ClipRRect / Slidable / 图片缩略图会被卸载重建，真机上表现为闪一下。
    return Container(
      // 外边距落在 4dp 节奏：左右 12dp、卡片之间 10dp
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: Stack(
        // 把父级约束原样交给卡片，保持与未加高光层时完全一致的布局。
        fit: StackFit.passthrough,
        children: [
          card,
          if (_highlighting)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _highlightController!,
                  builder: (context, _) => CustomPaint(
                    key: ValueKey<String>('note_card_highlight_${widget.id}'),
                    painter: _NoteCardHighlightPainter(
                      radius: AppRadius.xl,
                      color: _highlightColor(isDarkMode: isDarkMode),
                      glow: _glowRemaining,
                      halo: _glowRemaining,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _openNote(BuildContext context) {
    if (widget.isExample) {
      widget.onEdit();
      return;
    }
    _precacheDetailImages(context);
    context.push('/note/${Uri.encodeComponent(widget.id)}');
  }

  /// 末尾标签胶囊：优先交给外部回调，否则与行内 `#标签` 走同一条路由。
  void _openTrailingTag(String tagPath) {
    final handler = widget.onTagTap;
    if (handler != null) {
      handler(tagPath);
      return;
    }
    if (widget.disableTagNavigation) {
      return;
    }
    context.pushNamed(
      'tag-notes',
      queryParameters: <String, String>{'tag': tagPath},
    );
  }

  /// 时间戳行：新建落纸时在左侧长出一枚中性印点，时间戳轻轻右让再回来。
  ///
  /// 只有 `created` 微光期间才多包一层 [AnimatedBuilder]；普通卡片与
  /// 编辑保存态都直接返回原来的 Text，没有额外布局开销。
  Widget _buildTimestamp({required bool isDarkMode}) {
    final timestamp = Text(
      formatNoteTimestamp(widget.timestamp),
      style: AppTextStyles.tabular(
        TextStyle(
          // 对齐 flomo：fontTiny 档，比正文更小更安静
          fontSize: 11,
          height: 1.1,
          fontWeight: FontWeight.w400,
          letterSpacing: 0,
          color: isDarkMode
              ? AppTheme.darkTimestampColor
              : AppTheme.timestampColor,
        ),
      ),
    );

    if (_activeHighlight != NoteCardHighlightKind.created ||
        MediaQuery.disableAnimationsOf(context)) {
      return timestamp;
    }

    final color = _highlightColor(isDarkMode: isDarkMode);
    return AnimatedBuilder(
      animation: _highlightController!,
      child: timestamp,
      builder: (context, child) {
        final presence = _dotPresence;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 6 * presence,
              height: 12,
              child: Opacity(
                opacity: presence.clamp(0.0, 1.0),
                child: CustomPaint(
                  key: ValueKey<String>('note_card_ink_dot_${widget.id}'),
                  painter: _InkDotPainter(
                    color: color,
                    presence: presence,
                    ripple: _rippleProgress,
                  ),
                ),
              ),
            ),
            SizedBox(width: 4 * presence),
            child!,
          ],
        );
      },
    );
  }

  /// 元信息行里的置顶标记：中性浅灰小徽章 + 图钉。
  Widget _buildPinnedBadge({required bool isDarkMode}) {
    final color = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    final background = isDarkMode
        ? AppTheme.darkSurfaceRaisedColor
        : AppTheme.surfaceSubtleColor;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.push_pin_rounded, size: 10, color: color),
          const SizedBox(width: 3),
          Text(
            AppLocalizationsSimple.of(context)?.pinned ?? '置顶',
            style: TextStyle(
              fontSize: 10,
              height: 1.1,
              fontWeight: FontWeight.w500,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  /// 卡片静态内容。
  ///
  /// 从 build 抽出是为了让 `AnimatedBuilder` 通过 `child` 复用：按下缩放的
  /// 每一帧只需要重建一个 `Transform`，不必重跑正文预览、span 切分和图片网格。
  Widget _buildCardBody({
    required BorderRadius cardRadius,
    required Color borderColor,
    required bool isDarkMode,
  }) {
    final body = GestureDetector(
      onTapDown: (_) => _controller.forward(),
      onTapUp: (_) => _controller.reverse(),
      onTapCancel: () => _controller.reverse(),
      onTap: () => _openNote(context),
      onLongPress: _copyNoteContent,
      behavior: HitTestBehavior.translucent,
      child: DecoratedBox(
        decoration: BoxDecoration(
          // 纯白（亮）/ #161618 哑炭灰（暗）+ 发丝描边，无阴影。
          // 注意这里不能用 LiquidGlassLayer / BackdropFilter：长列表滚动
          // 每一行都要读回整屏背景，帧率守不住 120fps。
          color: isDarkMode ? AppTheme.darkCardColor : AppTheme.surfaceColor,
          borderRadius: cardRadius,
          border: Border.all(color: borderColor, width: 0.75),
        ),
        child: ClipRRect(
          borderRadius: cardRadius,
          child: Stack(
            // passthrough：把父级的宽度约束原样交给正文列。
            fit: StackFit.passthrough,
            children: [
              Padding(
                // 内边距落在 4dp 节奏：左右 16、上下 14
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: _buildTimestamp(
                                  isDarkMode: isDarkMode,
                                ),
                              ),
                              if (widget.isPinned) ...[
                                const SizedBox(width: AppSpacing.sm),
                                _buildPinnedBadge(isDarkMode: isDarkMode),
                              ],
                            ],
                          ),
                        ),
                        Builder(
                          builder: (btnContext) => SizedBox(
                            // 头部做薄：32 → 28，按钮不再决定整行高度
                            width: 28,
                            height: 28,
                            child: IconButton(
                              tooltip:
                                  AppLocalizationsSimple.of(context)?.more ??
                                      '更多',
                              icon: Icon(
                                Icons.more_horiz,
                                // 视觉降到次级灰：正文优先，28 的点击区域不变
                                color: isDarkMode
                                    ? AppTheme.darkTextSecondaryColor
                                    : AppTheme.textSecondaryColor,
                                size: 15,
                              ),
                              padding: EdgeInsets.zero,
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints(),
                              onPressed: () => _showMoreOptions(btnContext),
                            ),
                          ),
                        ),
                      ],
                    ),
                    // 头部与正文之间留一点空白：元信息后退，正文先被看到
                    const SizedBox(height: 6),
                    Flexible(
                      child: _buildContent(),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(child: _buildReferences()),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return RawGestureDetector(
      gestures: {
        _CardDoubleTapRecognizer:
            GestureRecognizerFactoryWithHandlers<_CardDoubleTapRecognizer>(
          _CardDoubleTapRecognizer.new,
          (recognizer) {
            recognizer
              ..isOnExpansionButton = _isOnExpansionButton
              ..onDoubleTap = () => widget.onEdit();
          },
        ),
      },
      child: body,
    );
  }

  bool _isOnExpansionButton(Offset position) {
    final box = _expansionButtonKey.currentContext?.findRenderObject();
    return box is RenderBox &&
        box.hasSize &&
        (Offset.zero & box.size).contains(box.globalToLocal(position));
  }

  // 构建引用和被引用的小图标
  Widget _buildReferences() {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final referenceColor =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;

    final currentNote = widget.note;

    // 如果没有引用关系，返回空Widget
    if (currentNote.relations.isEmpty) {
      return const SizedBox.shrink();
    }

    // 分析引用关系
    final outgoingRefs = <Map<String, dynamic>>[]; // 当前笔记引用的其他笔记（↗）
    final incomingRefs = <Map<String, dynamic>>[]; // 其他笔记引用当前笔记（↖）

    final currentId = widget.id;

    // 检查当前笔记的引用关系
    for (final relation in currentNote.relations) {
      final type = relation['type'];
      if (type == 1 || type == 'REFERENCE') {
        final memoId = relation['memoId']?.toString();
        if (memoId == currentId || memoId == null || memoId.isEmpty) {
          outgoingRefs.add(relation);
        }
      }
    }

    // 检查当前笔记的被引用关系
    for (final relation in currentNote.relations) {
      final type = relation['type'];
      if (type == 'REFERENCED_BY') {
        final relatedMemoId = relation['relatedMemoId']?.toString();
        if (relatedMemoId == currentId) {
          incomingRefs.add(relation);
        }
      }
    }

    if (outgoingRefs.isEmpty && incomingRefs.isEmpty) {
      return const SizedBox.shrink();
    }

    // 返回简洁的角标样式（只显示引用图标）
    return Container(
      margin: const EdgeInsets.only(top: 8),
      constraints: const BoxConstraints(), // 防止溢出
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 引用其他笔记的图标（↗）
          if (outgoingRefs.isNotEmpty)
            InkWell(
              onTap: () => _showReferencesSheet(currentNote),
              borderRadius: BorderRadius.circular(4),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                margin: const EdgeInsets.only(right: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.north_east, // 右斜上方箭头
                      size: 12,
                      color: referenceColor,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '${outgoingRefs.length}',
                      style: AppTextStyles.tabular(
                        TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: referenceColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // 被其他笔记引用的图标（↖）
          if (incomingRefs.isNotEmpty)
            InkWell(
              onTap: () => _showReferencesSheet(currentNote),
              borderRadius: BorderRadius.circular(4),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.north_west, // 左斜上方箭头
                      size: 12,
                      color: referenceColor,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '${incomingRefs.length}',
                      style: AppTextStyles.tabular(
                        TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: referenceColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  // 📝 显示引用关系侧边栏
  void _showReferencesSheet(Note note) {
    NoteActionsUi.showReferences(
      context: context,
      note: note,
    );
  }
}

/// 先占位、延迟挂载的缩略图。
/// 冷图片跨卡片共享每帧的加载额度，命中内存图片缓存则直接显示。
class _DeferredThumbnail extends StatefulWidget {
  const _DeferredThumbnail({
    required this.placeholder,
    required this.builder,
    this.immediate = false,
    super.key,
  });

  final Widget placeholder;
  final Widget Function() builder;
  final bool immediate;

  @override
  State<_DeferredThumbnail> createState() => _DeferredThumbnailState();
}

class _DeferredThumbnailState extends State<_DeferredThumbnail> {
  static const int _loadsPerFrame = 2;
  static final _pending = <_DeferredThumbnailState>{};
  static bool _frameScheduled = false;

  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _ready = widget.immediate;
    if (!_ready) {
      _pending.add(this);
      _scheduleFrame();
    }
  }

  @override
  void didUpdateWidget(covariant _DeferredThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.immediate && !_ready) {
      _pending.remove(this);
      _ready = true;
    }
  }

  static void _scheduleFrame() {
    if (_frameScheduled || _pending.isEmpty) {
      return;
    }
    _frameScheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _frameScheduled = false;
      for (var count = 0;
          count < _loadsPerFrame && _pending.isNotEmpty;
          count++) {
        final thumbnail = _pending.first;
        _pending.remove(thumbnail);
        thumbnail.setState(() => thumbnail._ready = true);
      }
      _scheduleFrame();
    });
  }

  @override
  void dispose() {
    _pending.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _ready ? widget.builder() : widget.placeholder;
}

/// 落定时的主色描边 + 极淡中性底晕。
///
/// 只画一层不参与命中的圆角矩形：不叠阴影，暗色模式靠颜色本身表达。
class _NoteCardHighlightPainter extends CustomPainter {
  _NoteCardHighlightPainter({
    required this.radius,
    required this.color,
    required this.glow,
    required this.halo,
  });

  final double radius;
  final Color color;
  final double glow;
  final double halo;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));

    if (halo > 0) {
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = color.withValues(alpha: 0.07 * halo)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
      );
    }

    if (glow > 0) {
      canvas.drawRRect(
        rrect.deflate(0.6),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = color.withValues(alpha: 0.58 * glow),
      );
    }
  }

  @override
  bool shouldRepaint(_NoteCardHighlightPainter oldDelegate) =>
      oldDelegate.radius != radius ||
      oldDelegate.color != color ||
      oldDelegate.glow != glow ||
      oldDelegate.halo != halo;
}

/// 时间戳左侧的 6dp 印点与一圈柔和扩散涟漪。
class _InkDotPainter extends CustomPainter {
  _InkDotPainter({
    required this.color,
    required this.presence,
    required this.ripple,
  });

  final Color color;
  final double presence;
  final double ripple;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    if (ripple < 1 && presence > 0) {
      canvas.drawCircle(
        center,
        3 + 8 * Curves.easeOutCubic.transform(ripple),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = color.withValues(alpha: 0.28 * (1 - ripple) * presence),
      );
    }
    canvas.drawCircle(
      center,
      3,
      Paint()..color = color.withValues(alpha: 0.72 * presence),
    );
  }

  @override
  bool shouldRepaint(_InkDotPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.presence != presence ||
      oldDelegate.ripple != ripple;
}
