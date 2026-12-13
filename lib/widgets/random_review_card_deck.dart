// ============================================================
// 🃏 随机回顾 · 堆叠卡片
//
// 把「一批笔记」摊成一副纸牌：当前张在最上面，后两张依次下沉缩小；左滑翻到
// 下一张，右滑撤销回上一张（与「上一张」按钮共用同一条滑入动画）。牌堆只
// 负责几何与手势，卡片内容全部复用现有组件：NotePreviewText /
// NoteImageGrid / NoteVideoCard / NoteMoreOptionsMenu。
// ============================================================

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/memos_content_helper.dart';
import 'package:inkpaper/utils/note_reference.dart';
import 'package:inkpaper/utils/note_timestamp_format.dart';
import 'package:inkpaper/utils/tag_utils.dart';
import 'package:inkpaper/utils/text_style_helper.dart';
import 'package:inkpaper/utils/todo_parser.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/note_image_grid.dart';
import 'package:inkpaper/widgets/note_more_options_menu.dart';
import 'package:inkpaper/widgets/note_preview_text.dart';
import 'package:inkpaper/widgets/note_tag_pill.dart';
import 'package:inkpaper/widgets/note_video_card.dart';

/// 牌堆最多同时可见的层数：当前张 + 后两张。
const int _kVisibleLayers = 3;

/// 牌堆内三层的错落几何（方案 C）：横向错位 / 纵向下沉 / 缩放 / 微倾角。
/// 缩放与微倾都绕底边中点，后两张才能稳定露出底边与左右侧角。
const List<double> _kStackDx = <double>[0, 6, -7];
const List<double> _kStackDy = <double>[0, 12, 23];
const List<double> _kStackScales = <double>[1, 0.95, 0.90];
const List<double> _kStackAngles = <double>[0, 1.85, -2.2];

/// 牌堆统一的布局内边距：左右留给微倾，底部留给后两张露边。
const EdgeInsets _kDeckPadding = EdgeInsets.fromLTRB(7, 4, 7, 26);

/// 牌面圆角。
const double _kCardRadius = 20;

/// 松手判定：位移超过卡宽 25% 或水平速度绝对值超过 550px/s。
const double _kDismissDistanceRatio = 0.25;
const double _kDismissVelocity = 550;

/// 拖拽时卡片绕底部偏下轴心的最大旋转角。
const double _kMaxRotationDegrees = 8;

/// 亮色纸堆色阶（当前张 → 后两张）。
const List<Color> _kPaperColorsLight = <Color>[
  Color(0xFFFCFBF7),
  Color(0xFFF2EFE6),
  Color(0xFFE6E2D5),
];

/// 深色炭纸色阶（当前张 → 后两张），层级靠表面色 + 发丝边，不用阴影。
const List<Color> _kPaperColorsDark = <Color>[
  Color(0xFF252B29),
  Color(0xFF1D2321),
  Color(0xFF171B1A),
];

/// 亮色投影随层深逐层变轻，避免底边叠成脏阴影。
const List<double> _kLightShadowAlphas = <double>[0.12, 0.08, 0.05];
const List<double> _kLightShadowBlur = <double>[18, 12, 8];
const List<Offset> _kLightShadowOffsets = <Offset>[
  Offset(0, 8),
  Offset(0, 5),
  Offset(0, 3),
];

/// 暗色发丝描边随层深渐淡，让三层纸边在炭纸色阶上依然可辨。
const List<double> _kDarkBorderAlphas = <double>[0.11, 0.09, 0.08];

/// 纸片卡片的描边与投影：亮色靠投影表达层次，暗色靠发丝边。
BoxDecoration _paperDecoration({
  required Color color,
  required bool isDark,
  required int depth,
}) {
  final layer = depth < _kVisibleLayers ? depth : _kVisibleLayers - 1;
  return BoxDecoration(
    color: color,
    borderRadius: BorderRadius.circular(_kCardRadius),
    border: isDark
        ? Border.fromBorderSide(
            BorderSide(
              color: AppTheme.darkTextPrimaryColor.withValues(
                alpha: _kDarkBorderAlphas[layer],
              ),
              width: 0.75,
            ),
          )
        : Border.fromBorderSide(AppTheme.hairlineBorder(false)),
    boxShadow: isDark
        ? const <BoxShadow>[]
        : <BoxShadow>[
            BoxShadow(
              color: const Color(0xFF6B5B3E).withValues(
                alpha: _kLightShadowAlphas[layer],
              ),
              blurRadius: _kLightShadowBlur[layer],
              offset: _kLightShadowOffsets[layer],
            ),
          ],
  );
}

/// 卡片顶部的「多久以前」小胶囊。
///
/// 与 [formatNoteTimestamp] 同口径：只读 [createdAt] 的字段值，不做
/// `toLocal()` 偏移（Memos 的伪 UTC 数据按字段值才是发布者的挂钟时间）。
String formatReviewAgeLabel(DateTime createdAt, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final day = DateTime(createdAt.year, createdAt.month, createdAt.day);
  final today = DateTime(current.year, current.month, current.day);
  final days = today.difference(day).inDays;
  if (days <= 0) {
    // 伪 UTC 的历史数据可能落在「未来」，负值一并按今天处理。
    return '今天';
  }
  if (days < 30) {
    return '$days 天前';
  }
  if (days < 365) {
    final months = (current.year - createdAt.year) * 12 +
        current.month -
        createdAt.month -
        (current.day < createdAt.day ? 1 : 0);
    return '${math.max(1, months)} 个月前';
  }
  return '${days ~/ 365} 年前';
}

/// 牌堆的外部控制器：底部按钮与手势共用同一条飞出 / 回退动画。
///
/// 控制器只持有「当前是第几张」，具体的飞出动画由牌堆播放，动画播完才
/// 递增下标——这样按钮触发的切卡与手势切卡在视觉上完全一致。
class RandomReviewDeckController extends ChangeNotifier {
  int _index = 0;
  int _length = 0;
  _RandomReviewCardDeckState? _deck;

  /// 当前顶层的卡片下标；等于本批条数时表示已翻完。
  int get index => _index;

  /// 本批条数。
  int get length => _length;

  /// 是否已翻完本批（完成态）。
  bool get isFinished => _index >= _length;

  /// 是否还有上一张可回退。
  bool get canGoPrevious => _index > 0;

  /// 翻到下一张（向左飞出）。
  Future<void> swipeNext() async {
    final deck = _deck;
    if (deck == null) {
      _setIndex(_index + 1);
      return;
    }
    await deck.playNext();
  }

  /// 回到上一张（反向滑入）。
  Future<void> previous() async {
    final deck = _deck;
    if (deck == null) {
      _setIndex(_index - 1);
      return;
    }
    await deck.playPrevious();
  }

  /// 回到本批第一张，并清掉未播完的动画。
  void reset() {
    _deck?.resetDeck();
    _setIndex(0);
  }

  /// 页面换了新一批（重新抽签 / 删除掉一张）之后同步条数与下标。
  ///
  /// 由页面的 `setState` 内调用：页面自身马上会重建，这里不
  /// `notifyListeners()`——构建期间通知会触发「setState during build」。下标
  /// 会被夹到 `0..length`，删掉最后一张时正好等于新条数，即完成态。
  void syncBatch({required int length, int? index}) {
    _length = length;
    if (index != null) {
      _index = index;
    }
    _clampIndex();
  }

  void _attach(_RandomReviewCardDeckState deck) {
    _deck = deck;
    _length = deck.widget.notes.length;
    _clampIndex();
  }

  void _detach(_RandomReviewCardDeckState deck) {
    if (identical(_deck, deck)) {
      _deck = null;
    }
  }

  void _updateLength(int length) {
    if (_length == length) {
      return;
    }
    _length = length;
    _clampIndex();
  }

  void _clampIndex() {
    if (_index < 0) {
      _index = 0;
    } else if (_index > _length) {
      _index = _length;
    }
  }

  void _setIndex(int value) {
    final next = value < 0 ? 0 : (value > _length ? _length : value);
    if (next == _index) {
      return;
    }
    _index = next;
    notifyListeners();
  }
}

/// 堆叠卡片牌堆。
///
/// 只渲染 [notes] 里从 [RandomReviewDeckController.index] 开始的 3 张，
/// 翻完本批后切换成完成态卡片。
class RandomReviewCardDeck extends StatefulWidget {
  const RandomReviewCardDeck({
    required this.notes,
    required this.controller,
    required this.onOpenNote,
    required this.onDeleteNote,
    required this.onNoteUpdated,
    required this.onRestart,
    required this.onShuffle,
    this.onToggleTodo,
    this.onTagTap,
    super.key,
  });

  /// 本批笔记（抽签顺序）。
  final List<Note> notes;

  /// 当前下标与切卡动画的控制器。
  final RandomReviewDeckController controller;

  /// 轻触正文 / 「详情 ›」打开笔记详情。
  final ValueChanged<Note> onOpenNote;

  /// 更多菜单里的删除（由页面负责二次确认与落库）。
  final ValueChanged<Note> onDeleteNote;

  /// 菜单里改完笔记后的回调，参数是笔记 id。
  final ValueChanged<String> onNoteUpdated;

  /// 完成态的「重看本批」。
  final VoidCallback onRestart;

  /// 完成态的「换一批」。
  final VoidCallback onShuffle;

  /// 勾选待办：参数是原始笔记与勾选后的新正文。
  final void Function(Note note, String newContent)? onToggleTodo;

  /// 点标签；为空时走 `tag-notes` 路由。
  final ValueChanged<String>? onTagTap;

  @override
  State<RandomReviewCardDeck> createState() => _RandomReviewCardDeckState();
}

class _RandomReviewCardDeckState extends State<RandomReviewCardDeck>
    with TickerProviderStateMixin {
  late final AnimationController _swipeController = AnimationController(
    vsync: this,
    duration: AppTheme.motionNormal,
  )..addListener(_handleSwipeTick);

  late final AnimationController _enterController = AnimationController(
    vsync: this,
    duration: AppTheme.motionNormal,
    value: 1,
  )..addListener(_handleEnterTick);

  /// 当前卡片相对原位的水平位移（拖拽 + 上一张滑入）；拖拽与动画都写这一个值。
  double _dragDx = 0;
  double _animationFromDx = 0;
  double _animationToDx = 0;
  double _enterFromDx = 0;
  double _cardWidth = 320;
  bool _busy = false;

  /// 逐帧变化的外壳开关：位移与「正在拖」都走 ValueNotifier，好在不重建
  /// 牌面的前提下让外壳跟手。
  final ValueNotifier<double> _offset = ValueNotifier<double>(0);
  final ValueNotifier<bool> _dragging = ValueNotifier<bool>(false);

  double get _effectiveWidth => _cardWidth > 0 ? _cardWidth : 320;

  /// 上一张滑入时的位移（从侧边回到原位）。
  double get _enterOffset {
    if (_enterFromDx == 0 || _enterController.value >= 1) {
      return 0;
    }
    final progress = AppTheme.motionCurve.transform(_enterController.value);
    return _enterFromDx * (1 - progress);
  }

  @override
  void initState() {
    super.initState();
    widget.controller
      .._attach(this)
      ..addListener(_handleControllerChanged);
  }

  @override
  void didUpdateWidget(covariant RandomReviewCardDeck oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller
        ..removeListener(_handleControllerChanged)
        .._detach(this);
      widget.controller
        .._attach(this)
        ..addListener(_handleControllerChanged);
    } else {
      widget.controller._updateLength(widget.notes.length);
    }
  }

  @override
  void dispose() {
    widget.controller
      ..removeListener(_handleControllerChanged)
      .._detach(this);
    _swipeController.dispose();
    _enterController.dispose();
    _offset.dispose();
    _dragging.dispose();
    super.dispose();
  }

  void _handleControllerChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _handleSwipeTick() {
    if (!mounted) {
      return;
    }
    final progress = AppTheme.motionCurve.transform(_swipeController.value);
    _dragDx = _animationFromDx + (_animationToDx - _animationFromDx) * progress;
    _publishOffset();
  }

  void _handleEnterTick() {
    if (mounted) {
      _publishOffset();
    }
  }

  /// 把位移写进外壳唯一的输入源；只有几何外壳重建，牌面实例原样复用。
  void _publishOffset() {
    _offset.value = _dragDx + _enterOffset;
  }

  Future<bool> _runAnimation(AnimationController controller) async {
    try {
      await controller.forward().orCancel;
      return true;
    } on TickerCanceled {
      return false;
    }
  }

  /// 把当前位移平滑推到 [to]，并返回是否播完（销毁时返回 `false`）。
  Future<bool> _animateOffset(double to) {
    _animationFromDx = _dragDx;
    _animationToDx = to;
    _swipeController.value = 0;
    return _runAnimation(_swipeController);
  }

  /// 翻到下一张：向左飞出 → 下标 +1 → 归位。动画期间防重入。
  Future<void> playNext() async {
    if (_busy || widget.notes.isEmpty) {
      return;
    }
    if (widget.controller.index >= widget.notes.length) {
      return;
    }
    _busy = true;
    unawaited(HapticFeedback.lightImpact());
    final completed = await _animateOffset(-_effectiveWidth * 1.25);
    if (!mounted || !completed) {
      return;
    }
    widget.controller._setIndex(widget.controller.index + 1);
    _animationFromDx = 0;
    _animationToDx = 0;
    _swipeController.value = 0;
    _dragDx = 0;
    _busy = false;
    _publishOffset();
  }

  /// 回到上一张：下标先退，再让新顶层从侧边滑回原位。
  Future<void> playPrevious() async {
    if (_busy) {
      return;
    }
    final index = widget.controller.index;
    if (index <= 0) {
      return;
    }
    _busy = true;
    widget.controller._setIndex(index - 1);
    _dragDx = 0;
    _enterFromDx = -_effectiveWidth * 0.6;
    _enterController.value = 0;
    final completed = await _runAnimation(_enterController);
    if (!mounted || !completed) {
      return;
    }
    _enterFromDx = 0;
    _busy = false;
    _publishOffset();
  }

  /// 清空所有中间态（换批 / 重看本批）。
  void resetDeck() {
    _swipeController.stop();
    _enterController.stop();
    _animationFromDx = 0;
    _animationToDx = 0;
    _enterFromDx = 0;
    _dragDx = 0;
    _busy = false;
    _dragging.value = false;
    _swipeController.value = 0;
    _enterController.value = 1;
    _publishOffset();
  }

  void _handleDragStart(DragStartDetails details) {
    if (_busy) {
      return;
    }
    _dragDx = 0;
    _dragging.value = true;
    _publishOffset();
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (_busy || !_dragging.value) {
      return;
    }
    _dragDx += details.delta.dx;
    _publishOffset();
  }

  void _handleDragEnd(DragEndDetails details) {
    if (_busy || !_dragging.value) {
      return;
    }
    _dragging.value = false;
    final velocity = details.velocity.pixelsPerSecond.dx;
    final passedDistance =
        _dragDx.abs() >= _effectiveWidth * _kDismissDistanceRatio;
    final passedVelocity = velocity.abs() > _kDismissVelocity;
    if (!passedDistance && !passedVelocity) {
      unawaited(_snapBack());
      return;
    }
    final toRight = passedVelocity ? velocity > 0 : _dragDx > 0;
    if (toRight) {
      // 右滑撤销上一页；首张没有历史，只归位。
      if (widget.controller.canGoPrevious) {
        unawaited(playPrevious());
      } else {
        unawaited(_snapBack());
      }
      return;
    }
    // 左滑翻到下一张；完成页没有下一张，只归位。
    if (widget.controller.isFinished) {
      unawaited(_snapBack());
      return;
    }
    unawaited(playNext());
  }

  void _handleDragCancel() {
    if (_busy || !_dragging.value) {
      return;
    }
    _dragging.value = false;
    unawaited(_snapBack());
  }

  Future<void> _snapBack() async {
    if (_busy) {
      return;
    }
    _busy = true;
    final completed = await _animateOffset(0);
    if (!mounted || !completed) {
      return;
    }
    _animationFromDx = 0;
    _animationToDx = 0;
    _swipeController.value = 0;
    _dragDx = 0;
    _busy = false;
    _publishOffset();
  }

  @override
  Widget build(BuildContext context) {
    final notes = widget.notes;
    final index = widget.controller.index;
    if (notes.isEmpty || index >= notes.length) {
      // 完成页也接手势：右滑撤销回最后一张，左滑无事发生。
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: _handleDragStart,
        onHorizontalDragUpdate: _handleDragUpdate,
        onHorizontalDragEnd: _handleDragEnd,
        onHorizontalDragCancel: _handleDragCancel,
        child: _buildFinishedCard(context),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        _cardWidth = math.max(
          0.0,
          constraints.maxWidth - _kDeckPadding.horizontal,
        );
        final layers = <Widget>[];
        for (var depth = _kVisibleLayers - 1; depth >= 0; depth--) {
          final noteIndex = index + depth;
          if (noteIndex >= notes.length) {
            continue;
          }
          layers.add(
            _buildLayer(
              context: context,
              note: notes[noteIndex],
              depth: depth,
            ),
          );
        }
        return Stack(
          clipBehavior: Clip.none,
          fit: StackFit.expand,
          children: layers,
        );
      },
    );
  }

  Widget _buildLayer({
    required BuildContext context,
    required Note note,
    required int depth,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? _kPaperColorsDark : _kPaperColorsLight;
    final color = palette[depth < palette.length ? depth : palette.length - 1];

    final card = _ReviewCard(
      key: ValueKey<String>('random_review_card_${note.id}'),
      note: note,
      paperColor: color,
      depth: depth,
      offset: _offset,
      cardWidth: _effectiveWidth,
      onOpen: widget.onOpenNote,
      onDelete: widget.onDeleteNote,
      onNoteUpdated: widget.onNoteUpdated,
      onToggleTodo: widget.onToggleTodo,
      onTagTap: widget.onTagTap,
    );

    if (depth > 0) {
      // 顶层卡片被拖走时，下层按有效深度平滑扶正、抬升到上一层位姿。
      return Positioned(
        left: _kDeckPadding.left,
        right: _kDeckPadding.right,
        top: _kDeckPadding.top,
        bottom: _kDeckPadding.bottom,
        child: IgnorePointer(
          child: ExcludeSemantics(
            child: _StackedCardMotion(
              offset: _offset,
              cardWidth: _effectiveWidth,
              depth: depth,
              child: card,
            ),
          ),
        ),
      );
    }

    return Positioned(
      left: _kDeckPadding.left,
      right: _kDeckPadding.right,
      top: _kDeckPadding.top,
      bottom: _kDeckPadding.bottom,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: _handleDragStart,
        onHorizontalDragUpdate: _handleDragUpdate,
        onHorizontalDragEnd: _handleDragEnd,
        onHorizontalDragCancel: _handleDragCancel,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: _TopCardMotion(
                offset: _offset,
                cardWidth: _effectiveWidth,
                child: card,
              ),
            ),
            Positioned(
              left: 18,
              bottom: 30,
              child: _SwipeHintMotion(
                offset: _offset,
                dragging: _dragging,
                cardWidth: _effectiveWidth,
                hintBuilder: (toRight) => _buildSwipeHint(
                  context,
                  toRight: toRight,
                  canUndo: widget.controller.canGoPrevious,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSwipeHint(
    BuildContext context, {
    required bool toRight,
    required bool canUndo,
  }) {
    // 首张没有上一张：右拖不浮出撤销胶囊，避免误导。
    if (toRight && !canUndo) {
      return const SizedBox.shrink();
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.22 : 0.13),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Text(
          toRight ? '松手回到上一张 →' : '← 松手切下一张',
          style: TextStyle(
            fontSize: 11.5,
            height: 1.2,
            fontWeight: FontWeight.w600,
            color: accent,
          ),
        ),
      ),
    );
  }

  Widget _buildFinishedCard(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    // 最后一张飞走后，收官卡自己走进场：减弱动态下只留 100ms 纯淡入。
    return TweenAnimationBuilder<double>(
      key: const ValueKey<String>('random_review_finished_card_enter'),
      tween: Tween<double>(begin: 0, end: 1),
      duration: reduceMotion
          ? const Duration(milliseconds: 100)
          : AppTheme.motionSlow,
      curve: AppTheme.motionCurve,
      child: _buildFinishedCardBody(context),
      builder: (context, value, child) => Opacity(
        key: const ValueKey<String>('random_review_finished_card_opacity'),
        opacity: value,
        child: Transform.translate(
          key: const ValueKey<String>('random_review_finished_card_translate'),
          offset: Offset(0, reduceMotion ? 0 : 10 * (1 - value)),
          child: Transform.scale(
            key: const ValueKey<String>('random_review_finished_card_scale'),
            scale: reduceMotion ? 1 : 0.95 + 0.05 * value,
            child: child,
          ),
        ),
      ),
    );
  }

  Widget _buildFinishedCardBody(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final paper = isDark ? _kPaperColorsDark[0] : _kPaperColorsLight[0];
    return Padding(
      padding: _kDeckPadding,
      child: DecoratedBox(
        decoration: _paperDecoration(color: paper, isDark: isDark, depth: 0),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const GlassIconBadge(
                    icon: Icons.auto_awesome_rounded,
                    size: 44,
                    iconSize: 22,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    '这 ${widget.notes.length} 张卡片都翻完啦',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '右滑回到最后一张，或者换一批继续翻。',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 12.5,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      OutlinedButton(
                        onPressed: widget.onRestart,
                        child: const Text('重看本批'),
                      ),
                      const SizedBox(width: 10),
                      GlassPrimaryButton(
                        label: '换一批',
                        icon: Icons.shuffle_rounded,
                        onPressed: widget.onShuffle,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶层卡片的变化外壳：只根据传进来的位移算平移与旋转。
///
/// 牌面作为 `child` 直接透传，动画 tick 不会重建它；只有牌堆本身重建
/// （换牌、笔记被编辑、主题变化）时牌面才会跟着更新。不加 RepaintBoundary：
/// 旋转后的缓存位图会被重采样，反而会把正文拉模糊，这里要的是“不重建”
/// 而不是“不重绘”。
class _TopCardMotion extends StatelessWidget {
  const _TopCardMotion({
    required this.offset,
    required this.cardWidth,
    required this.child,
  });

  final ValueListenable<double> offset;
  final double cardWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: offset,
      child: child,
      builder: (context, value, child) {
        final ratio = (value / cardWidth).clamp(-1.0, 1.0);
        final angle = ratio * _kMaxRotationDegrees * math.pi / 180;
        return Transform.translate(
          offset: Offset(value, 0),
          child: Transform.rotate(
            angle: angle,
            alignment: const Alignment(0, 1.35),
            child: child,
          ),
        );
      },
    );
  }
}

/// 下层卡片的变化外壳：顶层被拖走时，把有效深度从 2 → 1 → 0 连续插值，
/// 让后一张平滑扶正到顶层位姿。牌面作为 `child` 透传，tick 不重建它。
class _StackedCardMotion extends StatelessWidget {
  const _StackedCardMotion({
    required this.offset,
    required this.cardWidth,
    required this.depth,
    required this.child,
  });

  final ValueListenable<double> offset;
  final double cardWidth;
  final int depth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: offset,
      child: child,
      builder: (context, value, child) {
        final progress =
            cardWidth > 0 ? math.min(value.abs() / cardWidth, 1.0) : 0.0;
        final effectiveDepth = (depth - progress).clamp(0.0, 2.0);
        final dx = _stackFrameValue(_kStackDx, effectiveDepth);
        final dy = _stackFrameValue(_kStackDy, effectiveDepth);
        final scale = _stackFrameValue(_kStackScales, effectiveDepth);
        final angle =
            _stackFrameValue(_kStackAngles, effectiveDepth) * math.pi / 180;
        return Transform.translate(
          offset: Offset(dx, dy),
          child: Transform.rotate(
            angle: angle,
            alignment: Alignment.bottomCenter,
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.bottomCenter,
              child: child,
            ),
          ),
        );
      },
    );
  }
}

/// 在方案 C 的三个关键帧之间线性插值；[depth] 可以是拖拽中的小数。
double _stackFrameValue(List<double> frames, double depth) {
  final clamped = depth.clamp(0.0, (frames.length - 1).toDouble());
  final lower = clamped.floor();
  final upper = clamped.ceil();
  if (lower == upper) {
    return frames[lower];
  }
  final fraction = clamped - lower;
  return frames[lower] + (frames[upper] - frames[lower]) * fraction;
}

/// 手势提示胶囊：拖动刚过 [0.12] 卡宽就随跟手位移连续渐现，到
/// [0.28] 卡宽完全显形；不再在松手阈值处硬闪。
class _SwipeHintMotion extends StatelessWidget {
  const _SwipeHintMotion({
    required this.offset,
    required this.dragging,
    required this.cardWidth,
    required this.hintBuilder,
  });

  /// 胶囊开始浮现与完全显形的进度（相对卡宽）。
  static const double _hintFadeStart = 0.12;
  static const double _hintFadeEnd = 0.28;

  final ValueListenable<double> offset;
  final ValueListenable<bool> dragging;
  final double cardWidth;
  final Widget Function(bool toRight) hintBuilder;

  @override
  Widget build(BuildContext context) {
    // 减弱动态只省缩放，透明度渐变照旧。
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[offset, dragging]),
      builder: (context, _) {
        final value = offset.value;
        final progress =
            cardWidth > 0 ? (value.abs() / cardWidth).clamp(0.0, 1.0) : 0.0;
        final t =
            ((progress - _hintFadeStart) / (_hintFadeEnd - _hintFadeStart))
                .clamp(0.0, 1.0);
        if (!dragging.value || t <= 0) {
          return const SizedBox.shrink();
        }
        return Opacity(
          key: const ValueKey<String>('random_review_swipe_hint_opacity'),
          opacity: t,
          child: Transform.scale(
            key: const ValueKey<String>('random_review_swipe_hint_scale'),
            scale: reduceMotion ? 1 : 0.94 + 0.06 * t,
            alignment: Alignment.centerLeft,
            child: hintBuilder(value >= 0),
          ),
        );
      },
    );
  }
}

/// 单张回顾卡片：顶栏元信息 + 可滚动正文 + 底栏标签。
class _ReviewCard extends StatefulWidget {
  const _ReviewCard({
    required this.note,
    required this.paperColor,
    required this.depth,
    required this.offset,
    required this.cardWidth,
    required this.onOpen,
    required this.onDelete,
    required this.onNoteUpdated,
    required this.onTagTap,
    this.onToggleTodo,
    super.key,
  });

  final Note note;
  final Color paperColor;

  /// 在本批中的层深：0 为顶层，1 / 2 为后两张。
  final int depth;

  /// 当前位移，用于后两张正文随拖拽淡入。
  final ValueListenable<double> offset;
  final double cardWidth;
  final ValueChanged<Note> onOpen;
  final ValueChanged<Note> onDelete;
  final ValueChanged<String> onNoteUpdated;
  final ValueChanged<String>? onTagTap;
  final void Function(Note note, String newContent)? onToggleTodo;

  @override
  State<_ReviewCard> createState() => _ReviewCardState();
}

class _ReviewCardState extends State<_ReviewCard> {
  /// 勾选待办后的乐观副本：等 provider 落库回来之前先让复选框动起来。
  Note? _optimisticNote;

  Note get _note => _optimisticNote ?? widget.note;

  @override
  void didUpdateWidget(covariant _ReviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final optimistic = _optimisticNote;
    if (optimistic == null) {
      return;
    }
    // 父级已经把新正文传回来，或换成了另一条笔记：丢掉乐观副本。
    if (widget.note.id != oldWidget.note.id ||
        widget.note.content == optimistic.content) {
      _optimisticNote = null;
    }
  }

  void _toggleTodo(int index) {
    final note = _note;
    final todos = TodoParser.parseTodos(note.content);
    if (index < 0 || index >= todos.length) {
      return;
    }
    final newContent = TodoParser.toggleTodoAtLine(
      note.content,
      todos[index].lineNumber,
    );
    setState(() {
      _optimisticNote = note.copyWith(
        content: newContent,
        updatedAt: DateTime.now(),
        tags: extractTagsFromContent(newContent),
        isSynced: false,
      );
    });
    widget.onToggleTodo?.call(widget.note, newContent);
  }

  void _openTag(String tag) {
    final handler = widget.onTagTap;
    if (handler != null) {
      handler(tag);
      return;
    }
    context.pushNamed(
      'tag-notes',
      queryParameters: <String, String>{'tag': tag},
    );
  }

  void _openLink(String href) {
    final id = NoteReference.targetFromHref(href);
    if (id != null && id.isNotEmpty) {
      context.push('/note/${Uri.encodeComponent(id)}');
      return;
    }
    widget.onOpen(_note);
  }

  void _showMoreOptions(BuildContext buttonContext) {
    NoteMoreOptionsMenu.show(
      context: buttonContext,
      note: _note,
      onNoteUpdated: () => widget.onNoteUpdated(widget.note.id),
      onDeleteOverride: () => widget.onDelete(widget.note),
    );
  }

  List<String> _collectTags(Note note) {
    final tags = <String>[];
    void add(String tag) {
      if (tag.isEmpty || tags.contains(tag)) {
        return;
      }
      tags.add(tag);
    }

    for (final tag in note.tags) {
      add(tag);
    }
    for (final tag in extractTagsFromContent(note.content)) {
      add(tag);
    }
    return tags;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final note = _note;
    final media = MemosContentHelper.extractNoteMediaPaths(note);
    // 末尾纯标签行抽成胶囊行；底标不再重复展示同一批标签
    final split = extractTrailingTags(note.content);
    final bodyContent = split.bodyContent;
    final trailingTags = split.trailingTags;
    final tags =
        _collectTags(note).where((tag) => !trailingTags.contains(tag)).toList();
    final hasBody = bodyContent.trim().isNotEmpty;
    final hasMedia = media.images.isNotEmpty || media.videos.isNotEmpty;
    final radius = BorderRadius.circular(_kCardRadius);

    final content = Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(context, note, isDark: isDark),
          const SizedBox(height: 8),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => widget.onOpen(note),
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                padding: const EdgeInsets.only(bottom: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    NotePreviewText(
                      content: bodyContent,
                      style: AppTextStyles.bodyLarge(
                        context,
                        height: 1.65,
                        color: isDark
                            ? AppTheme.darkTextPrimaryColor
                            : AppTheme.textPrimaryColor,
                      ),
                      parseLimit: bodyContent.length,
                      accentColor: accent,
                      trimTrailingWhitespace: hasMedia,
                      onCheckboxTap: _toggleTodo,
                      onTagTap: _openTag,
                      onLinkTap: _openLink,
                    ),
                    if (media.videos.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: NoteVideoCard(
                          videoPath: media.videos.first,
                          height: 180,
                        ),
                      )
                    else if (media.images.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: NoteImageGrid(imagePaths: media.images),
                      ),
                    if (trailingTags.isNotEmpty)
                      Padding(
                        // 纯标签笔记既无正文也无媒体：胶囊从顶端开始
                        padding:
                            EdgeInsets.only(top: hasBody || hasMedia ? 8 : 0),
                        child: NoteTagWrap(
                          tags: trailingTags,
                          onTagTap: _openTag,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          _buildFooter(context, note, tags, isDark: isDark),
        ],
      ),
    );

    return DecoratedBox(
      decoration: _paperDecoration(
        color: widget.paperColor,
        isDark: isDark,
        depth: widget.depth,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Material(
          color: Colors.transparent,
          child: widget.depth > 0
              // 后两张静止时只露干净的纸边；一拖动顶卡，下一张正文才淡入。
              ? _BackCardContentFade(
                  offset: widget.offset,
                  cardWidth: widget.cardWidth,
                  depth: widget.depth,
                  noteId: note.id,
                  child: content,
                )
              : content,
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, Note note, {required bool isDark}) {
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    return Row(
      children: [
        Text(
          formatNoteTimestamp(note.createdAt),
          style: AppTextStyles.tabular(
            TextStyle(
              fontSize: 11.5,
              height: 1.1,
              fontWeight: FontWeight.w400,
              letterSpacing: 0,
              color: isDark
                  ? AppTheme.darkTimestampColor
                  : AppTheme.timestampColor,
            ),
          ),
        ),
        const SizedBox(width: 8),
        _buildAgeChip(isDark: isDark),
        if (note.isPinned) ...[
          const SizedBox(width: 6),
          _buildPinnedBadge(accent),
        ],
        const Spacer(),
        Builder(
          builder: (buttonContext) => SizedBox(
            width: 30,
            height: 30,
            child: IconButton(
              tooltip: '更多',
              icon: Icon(
                Icons.more_horiz_rounded,
                size: 17,
                color: isDark
                    ? AppTheme.darkTextSecondaryColor
                    : AppTheme.textSecondaryColor,
              ),
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(),
              onPressed: () => _showMoreOptions(buttonContext),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAgeChip({required bool isDark}) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isDark
            ? AppTheme.darkSurfaceRaisedColor
            : AppTheme.surfaceSubtleColor,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
        child: Text(
          formatReviewAgeLabel(_note.createdAt),
          style: TextStyle(
            fontSize: 10.5,
            height: 1.2,
            fontWeight: FontWeight.w500,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  Widget _buildPinnedBadge(Color accent) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.push_pin_rounded, size: 10, color: accent),
            const SizedBox(width: 3),
            Text(
              '置顶',
              style: TextStyle(
                fontSize: 10.5,
                height: 1.2,
                fontWeight: FontWeight.w600,
                color: accent,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFooter(
    BuildContext context,
    Note note,
    List<String> tags, {
    required bool isDark,
  }) {
    final theme = Theme.of(context);
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final visibleTags = tags.take(3).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 0.75,
          child: ColoredBox(color: AppTheme.hairlineColor(isDark)),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final tag in visibleTags)
                    _TagPill(tag: tag, onTap: () => _openTag(tag)),
                  if (tags.length > visibleTags.length)
                    Text(
                      '+${tags.length - visibleTags.length}',
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.2,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () => widget.onOpen(note),
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                child: Text(
                  '详情 ›',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.2,
                    fontWeight: FontWeight.w500,
                    color: accent,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 背卡正文的淡入层：牌面作为 `child` 透传，拖拽 tick 只重绘 [Opacity]。
class _BackCardContentFade extends StatelessWidget {
  const _BackCardContentFade({
    required this.offset,
    required this.cardWidth,
    required this.depth,
    required this.noteId,
    required this.child,
  });

  final ValueListenable<double> offset;
  final double cardWidth;
  final int depth;
  final String noteId;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: offset,
      child: child,
      builder: (context, value, child) {
        final progress =
            cardWidth > 0 ? math.min(value.abs() / cardWidth, 1.0) : 0.0;
        final opacity = depth == 1 ? math.min(progress * 2.4, 1.0) : 0.0;
        return Opacity(
          key: ValueKey<String>('random_review_card_content_fade_$noteId'),
          opacity: opacity,
          child: child,
        );
      },
    );
  }
}

/// 底栏的 `#标签` 小胶囊。
class _TagPill extends StatelessWidget {
  const _TagPill({required this.tag, required this.onTap});

  final String tag;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: accent.withValues(alpha: isDark ? 0.14 : 0.09),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          child: Text(
            '#$tag',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.25,
              fontWeight: FontWeight.w500,
              color: accent,
            ),
          ),
        ),
      ),
    );
  }
}
