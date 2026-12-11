// ============================================================
// 🧊 Liquid Glass 手风琴
//
// 「AI 洞察视角」（pills：胶囊长成卡片）与「帮助中心 FAQ」（tiles：玻璃砖
// 上下裂开）共用一套折叠契约：状态、节奏、无障碍与材质全在这里，业务页只
// 提供 items。
//
// 材质分两路：
// - tiles（帮助中心 FAQ）沿用 `liquid_glass_renderer` 的 iOS 27 regular 预
//   设，把倒角折射收窄到小控件尺度，再叠一层极轻的主色 tint。
// - pills（AI 洞察视角）用胶囊自己的盒模型绘制半透明玻璃。整组捕获折射在
//   窄屏 / 滚动 / 位移祖先下会把底面画到组原点，出现脱离内容位置的深灰底，
//   所以这一路不引入捕获式 shader。
// ============================================================

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';

/// 手风琴形态。
enum GlassAccordionVariant {
  /// 胶囊：闭合项贴合标签宽度，展开后长成卡片（AI 洞察视角）。
  pills,

  /// 砖块：闭合项拼成一整块玻璃砖，展开项上下裂开缝隙（帮助中心 FAQ）。
  tiles,
}

/// 手风琴节奏。
enum GlassAccordionTempo {
  /// 温润：pills 展开 450ms / 收起 320ms，tiles 460ms。
  standard,

  /// 利落：pills 展开 300ms / 收起 250ms，tiles 310ms。
  quick;

  /// 展开时长。
  Duration expansionDuration(GlassAccordionVariant variant) =>
      switch (variant) {
        GlassAccordionVariant.pills => this == GlassAccordionTempo.standard
            ? const Duration(milliseconds: 450)
            : const Duration(milliseconds: 300),
        GlassAccordionVariant.tiles => this == GlassAccordionTempo.standard
            ? const Duration(milliseconds: 460)
            : const Duration(milliseconds: 310),
      };

  /// 收起时长。tiles 与展开同长，靠同一条弹簧曲线回弹。
  Duration collapseDuration(GlassAccordionVariant variant) => switch (variant) {
        GlassAccordionVariant.pills => this == GlassAccordionTempo.standard
            ? const Duration(milliseconds: 320)
            : const Duration(milliseconds: 250),
        GlassAccordionVariant.tiles => expansionDuration(variant),
      };
}

/// 一条可折叠内容。
@immutable
class GlassAccordionItem<V extends Object> {
  /// [content] 与 [contentBuilder] 二选一。
  const GlassAccordionItem({
    required this.value,
    required this.title,
    this.content,
    this.contentBuilder,
    this.leading,
    this.onLongPress,
    this.disabled = false,
    this.keepMounted = false,
  }) : assert(
          content != null || contentBuilder != null,
          'GlassAccordionItem 需要 content 或 contentBuilder 之一',
        );

  /// 稳定标识，也是受控值与 [GlassAccordionController] 的寻址键。
  final V value;

  /// 标题（胶囊文字 / 砖块标题）。
  final String title;

  /// 答案内容。与 [contentBuilder] 二选一。
  final Widget? content;

  /// 答案内容的惰性构造器，展开时才调用。与 [content] 二选一。
  final WidgetBuilder? contentBuilder;

  /// 标题前的图标 / 徽章，建议 18×18 以内，超出按比例缩放。
  final Widget? leading;

  /// 长按回调，供业务页透传“长按菜单”。
  final VoidCallback? onLongPress;

  /// 单项禁用：不可展开，也会被上 / 下步进跳过。
  final bool disabled;

  /// 闭合时是否仍留在控件树里。默认 `false`，闭合即离开焦点树。
  final bool keepMounted;
}

/// 外部遥控器：[open] / [close] / [toggle] / [closeAll]。
///
/// 同一时刻只认最后一次 [GlassAccordion] 挂载；换挂时旧的自动解绑。
class GlassAccordionController<V extends Object> {
  _GlassAccordionState<V>? _state;

  /// 是否已挂到某个 [GlassAccordion] 上。
  bool get isAttached => _state != null;

  /// 展开 [value]（多项模式下追加，单项模式下切换为唯一展开项）。
  void open(V value) => _state?._openValue(value);

  /// 收起 [value]；`collapsible: false` 时保留最后一项。
  void close(V value) => _state?._closeValue(value);

  /// 展开 / 收起 [value]。
  void toggle(V value) => _state?._toggleValue(value);

  /// 收起全部（忽略 `collapsible` 限制）。
  void closeAll() => _state?._closeAll();

  void _attach(_GlassAccordionState<V> state) {
    _state = state;
  }

  void _detach(_GlassAccordionState<V> state) {
    if (identical(_state, state)) {
      _state = null;
    }
  }
}

/// 可复用的液态玻璃手风琴。
///
/// 状态支持非受控（[initialValues]）与受控（[values] + [onValuesChanged]）
/// 两种模式；受控时以父组件传入的 [values] 为准。
class GlassAccordion<V extends Object> extends StatefulWidget {
  /// 创建手风琴。
  const GlassAccordion({
    required this.items,
    super.key,
    this.values,
    this.initialValues,
    this.onValuesChanged,
    this.controller,
    this.variant = GlassAccordionVariant.tiles,
    this.tempo = GlassAccordionTempo.standard,
    this.multiple = false,
    this.collapsible = true,
    this.bounce = true,
    this.disabled = false,
    this.showControls = true,
    this.maxWidth = 400,
    this.padding = EdgeInsets.zero,
    this.previousLabel = '上一项',
    this.nextLabel = '下一项',
    this.closeLabel = '关闭',
  });

  /// 折叠项列表，顺序即展示顺序。
  final List<GlassAccordionItem<V>> items;

  /// 受控的展开值集合。非 `null` 即进入受控模式。
  final Set<V>? values;

  /// 非受控模式的初始展开值。
  final Set<V>? initialValues;

  /// 展开值变化回调（受控 / 非受控都会触发）。
  final ValueChanged<Set<V>>? onValuesChanged;

  /// 外部遥控器。
  final GlassAccordionController<V>? controller;

  /// 形态，默认 [GlassAccordionVariant.tiles]。
  final GlassAccordionVariant variant;

  /// 节奏，默认 [GlassAccordionTempo.standard]。
  final GlassAccordionTempo tempo;

  /// 是否允许同时展开多项。
  final bool multiple;

  /// 再次点击已展开项是否收起；`false` 时至少保持一项展开。
  final bool collapsible;

  /// tiles 展开高度是否带轻微过冲回弹。
  final bool bounce;

  /// 整组禁用。
  final bool disabled;

  /// 是否显示 pills 的圆形玻璃控制钮（↑ / ↓ / ×）。
  final bool showControls;

  /// pills 展开卡片的最大宽度（不超过可用区宽度）。
  final double maxWidth;

  /// 外边距，默认无内边距，由业务页决定落地位置。
  final EdgeInsetsGeometry padding;

  /// 上一步控制钮的无障碍标签。
  final String previousLabel;

  /// 下一步控制钮的无障碍标签。
  final String nextLabel;

  /// 关闭控制钮的无障碍标签。
  final String closeLabel;

  @override
  State<GlassAccordion<V>> createState() => _GlassAccordionState<V>();
}

const double _tileGap = 10;
const double _tileRadius = 18;
const double _tileMinHeaderHeight = 56;
const double _pillClosedRadius = 24;
const double _pillOpenRadius = 20;
const double _pillMinHeight = 44;
const double _pillPadding = 16;
const double _pillLeadingExtent = 24;

class _GlassAccordionState<V extends Object> extends State<GlassAccordion<V>>
    with TickerProviderStateMixin {
  final Map<V, AnimationController> _controllers = <V, AnimationController>{};
  final FocusNode _escapeFocusNode = FocusNode(debugLabel: 'GlassAccordion');

  Set<V> _uncontrolledValues = <V>{};
  bool _reduceMotion = false;
  Listenable _animation = Listenable.merge(const <Listenable>[]);

  Set<V> get _openValues => widget.values ?? _uncontrolledValues;

  @override
  void initState() {
    super.initState();
    _uncontrolledValues = <V>{
      ...?widget.values,
      ...?widget.initialValues,
    };
    widget.controller?._attach(this);
    _syncControllers(animate: false);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion != _reduceMotion) {
      _reduceMotion = reduceMotion;
      _syncControllers();
    }
  }

  @override
  void didUpdateWidget(GlassAccordion<V> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?._detach(this);
      widget.controller?._attach(this);
    }
    _syncControllers();
  }

  @override
  void dispose() {
    widget.controller?._detach(this);
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    _controllers.clear();
    _escapeFocusNode.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- 状态

  /// 让每个 item 的动画控制器对齐当前的展开集合。
  void _syncControllers({bool animate = true}) {
    final items = widget.items;
    final values = <V>{for (final item in items) item.value};
    final removed = <V>[];
    _controllers.forEach((key, controller) {
      if (values.contains(key)) {
        return;
      }
      removed.add(key);
      controller.dispose();
    });
    var registryChanged = removed.isNotEmpty;
    for (final key in removed) {
      _controllers.remove(key);
    }

    final open = _openValues;
    for (final item in items) {
      final target = open.contains(item.value) ? 1.0 : 0.0;
      final existing = _controllers[item.value];
      if (existing == null) {
        _controllers[item.value] = AnimationController(
          vsync: this,
          duration: _durationFor(opening: target == 1),
          value: target,
        );
        registryChanged = true;
        continue;
      }
      existing.duration = _durationFor(opening: target == 1);
      if (!animate) {
        existing.value = target;
        continue;
      }
      if (existing.value == target) {
        continue;
      }
      if (existing.isAnimating &&
          (existing.status == AnimationStatus.forward) == (target == 1)) {
        // 已经在朝同一目标动，不要用整段时长重新起跑。
        continue;
      }
      if (target == 1) {
        existing.forward();
      } else {
        existing.reverse();
      }
    }

    if (registryChanged) {
      _animation = Listenable.merge(_controllers.values.toList());
    }
  }

  Duration _durationFor({required bool opening}) {
    if (_reduceMotion) {
      return Duration.zero;
    }
    return opening
        ? widget.tempo.expansionDuration(widget.variant)
        : widget.tempo.collapseDuration(widget.variant);
  }

  bool _isEnabled(GlassAccordionItem<V> item) =>
      !widget.disabled && !item.disabled;

  void _commit(Set<V> next) {
    if (next.length == _openValues.length && next.containsAll(_openValues)) {
      return;
    }
    if (widget.values == null) {
      setState(() {
        _uncontrolledValues = next;
      });
      // 受控模式等父组件把新的 values 推回来，在 didUpdateWidget 里再对齐。
      _syncControllers();
    }
    widget.onValuesChanged?.call(next);
  }

  void _toggleIndex(int index) {
    final item = widget.items[index];
    if (!_isEnabled(item)) {
      return;
    }
    if (_openValues.contains(item.value)) {
      _closeValue(item.value);
      return;
    }
    _openValue(item.value);
    _escapeFocusNode.requestFocus();
  }

  void _toggleValue(V value) {
    final item = _itemFor(value);
    if (item == null || !_isEnabled(item)) {
      return;
    }
    if (_openValues.contains(value)) {
      _closeValue(value);
      return;
    }
    _openValue(value);
  }

  void _openValue(V value) {
    final item = _itemFor(value);
    if (item == null || !_isEnabled(item)) {
      return;
    }
    if (_openValues.contains(value)) {
      return;
    }
    _commit(widget.multiple ? <V>{..._openValues, value} : <V>{value});
  }

  void _closeValue(V value) {
    final open = _openValues;
    if (!open.contains(value)) {
      return;
    }
    if (!widget.collapsible && open.length <= 1) {
      return;
    }
    _commit(<V>{...open}..remove(value));
  }

  void _closeAll() {
    if (_openValues.isEmpty) {
      return;
    }
    _commit(<V>{});
  }

  void _openNeighbour(int index, {required bool forward}) {
    final target =
        forward ? _nextEnabledIndex(index) : _previousEnabledIndex(index);
    if (target == null) {
      return;
    }
    _openValue(widget.items[target].value);
  }

  GlassAccordionItem<V>? _itemFor(V value) {
    for (final item in widget.items) {
      if (item.value == value) {
        return item;
      }
    }
    return null;
  }

  /// 跳过 `disabled: true` 的项，找 index 之前最近的可展开项。
  int? _previousEnabledIndex(int index) {
    for (var i = index - 1; i >= 0; i--) {
      if (_isEnabled(widget.items[i])) {
        return i;
      }
    }
    return null;
  }

  /// 跳过 `disabled: true` 的项，找 index 之后最近的可展开项。
  int? _nextEnabledIndex(int index) {
    for (var i = index + 1; i < widget.items.length; i++) {
      if (_isEnabled(widget.items[i])) {
        return i;
      }
    }
    return null;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    if (_openValues.isEmpty) {
      return KeyEventResult.ignored;
    }
    _commit(<V>{});
    return KeyEventResult.handled;
  }

  // ---------------------------------------------------------------- 构建

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Focus(
      focusNode: _escapeFocusNode,
      onKeyEvent: _handleKeyEvent,
      skipTraversal: true,
      child: AnimatedBuilder(
        animation: _animation,
        builder: (context, _) {
          return Padding(
            padding: widget.padding,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final available = constraints.maxWidth.isFinite
                    ? constraints.maxWidth
                    : widget.maxWidth;
                return switch (widget.variant) {
                  GlassAccordionVariant.pills => _buildPills(
                      context,
                      math.min(widget.maxWidth, available),
                    ),
                  GlassAccordionVariant.tiles => _buildTileGlassLayer(
                      isDark: isDark,
                      child: _buildTiles(context, available),
                    ),
                };
              },
            ),
          );
        },
      ),
    );
  }

  /// tiles 的整组折射层。
  ///
  /// 与首页底部输入条同源的 iOS 27 regular 预设；小控件把折射倒角收窄到
  /// 14/40，避免 44dp 的胶囊边缘糊成放大镜。
  Widget _buildTileGlassLayer({required bool isDark, required Widget child}) {
    final brightness = isDark ? Brightness.dark : Brightness.light;
    final settings = LiquidGlassSettings.ios27Regular(
      brightness: brightness,
      tintAmount: isDark ? 0.30 : 0.20,
    ).copyWith(refractionHeight: 14, refractionAmount: 40);
    final appearance = LiquidGlassAppearance.ios27Regular(
      brightness: brightness,
      tint: (isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor)
          .withValues(alpha: isDark ? 0.16 : 0.10),
    );
    return LiquidGlassLayer(
      settings: settings,
      defaultAppearance: appearance,
      child: child,
    );
  }

  // ---------------------------------------------------------------- pills

  Widget _buildPills(BuildContext context, double cardWidth) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        for (var i = 0; i < widget.items.length; i++)
          _buildPillItem(context, i, cardWidth),
      ],
    );
  }

  Widget _buildPillItem(
    BuildContext context,
    int index,
    double cardWidth,
  ) {
    final item = widget.items[index];
    final t = _controllers[item.value]?.value ?? 0;
    final enabled = _isEnabled(item);
    final pillWidth = math.min(_measurePillWidth(context, item), cardWidth);
    // 宽度与高度同步生长；内容要等空间撑开后才上浮。
    final grow =
        const Interval(0.08, 1, curve: Curves.easeOutCubic).transform(t);
    final width = ui.lerpDouble(pillWidth, cardWidth, grow) ?? pillWidth;
    final radius = ui.lerpDouble(_pillClosedRadius, _pillOpenRadius, grow) ??
        _pillClosedRadius;
    final contentReveal = const Interval(
      0.32,
      1,
      curve: Curves.easeOutCubic,
    ).transform(t);

    return SizedBox(
      key: ValueKey<String>('glassAccordionItem_${item.value}'),
      width: width,
      child: _GlassPillSurface(
        key: ValueKey<String>('glassAccordionSurface_${item.value}'),
        radius: radius,
        progress: grow,
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _buildPillHeader(context, index, item, t, enabled),
              ClipRect(
                child: Align(
                  alignment: Alignment.topCenter,
                  heightFactor: contentReveal.clamp(0.0, 1.0),
                  child: (t > 0 || item.keepMounted)
                      ? _buildContent(context, item, contentReveal, 8)
                      : const SizedBox.shrink(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPillHeader(
    BuildContext context,
    int index,
    GlassAccordionItem<V> item,
    double t,
    bool enabled,
  ) {
    final controlsReveal = const Interval(
      0.40,
      1,
      curve: Curves.easeOutCubic,
    ).transform(t);
    // 胶囊标题先快速淡出，卡片标题再随之落定；同一条文案只占一个节点。
    final titleOpacity = _pillTitleOpacity(t) * (enabled ? 1 : 0.45);
    final hasLeading = item.leading != null;

    return SizedBox(
      height: _pillMinHeight,
      child: Semantics(
        button: true,
        expanded: t > 0.5,
        enabled: enabled,
        child: GestureDetector(
          key: ValueKey<String>('glassAccordionHeader_${item.value}'),
          behavior: HitTestBehavior.opaque,
          onTap: () => _toggleIndex(index),
          onLongPress: item.onLongPress,
          child: Padding(
            padding: EdgeInsets.only(
              left: hasLeading ? 12 : _pillPadding,
              right: _pillPadding,
            ),
            child: Row(
              children: <Widget>[
                if (hasLeading) ...<Widget>[
                  Opacity(
                    opacity: titleOpacity,
                    child: SizedBox.square(
                      dimension: 18,
                      child: FittedBox(child: item.leading),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Opacity(
                    opacity: titleOpacity,
                    child: Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _pillTitleStyle(context),
                    ),
                  ),
                ),
                if (t > 0 && widget.showControls)
                  ClipRect(
                    child: Align(
                      widthFactor: controlsReveal,
                      alignment: Alignment.centerLeft,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const SizedBox(width: 4),
                          _buildControls(context, index),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  double _pillTitleOpacity(double t) {
    if (t <= 0.3) {
      return 1 - 0.65 * (t / 0.3);
    }
    return 0.35 + 0.65 * ((t - 0.3) / 0.7);
  }

  Widget _buildControls(BuildContext context, int index) {
    final item = widget.items[index];
    final previous = _previousEnabledIndex(index);
    final next = _nextEnabledIndex(index);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _GlassCircleButton(
          semanticsKey: ValueKey<String>(
            'glassAccordionPrev_${item.value}',
          ),
          icon: Icons.keyboard_arrow_up_rounded,
          label: widget.previousLabel,
          onTap: previous == null
              ? null
              : () => _openNeighbour(index, forward: false),
        ),
        _GlassCircleButton(
          semanticsKey: ValueKey<String>(
            'glassAccordionNext_${item.value}',
          ),
          icon: Icons.keyboard_arrow_down_rounded,
          label: widget.nextLabel,
          onTap:
              next == null ? null : () => _openNeighbour(index, forward: true),
        ),
        _GlassCircleButton(
          semanticsKey: ValueKey<String>(
            'glassAccordionClose_${item.value}',
          ),
          icon: Icons.close_rounded,
          label: widget.closeLabel,
          onTap: () => _closeValue(item.value),
        ),
      ],
    );
  }

  double _measurePillWidth(BuildContext context, GlassAccordionItem<V> item) {
    final painter = TextPainter(
      text: TextSpan(text: item.title, style: _pillTitleStyle(context)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    );
    painter.layout();
    final textWidth = painter.width;
    painter.dispose();
    return textWidth +
        _pillPadding * 2 +
        (item.leading == null ? 0 : _pillLeadingExtent);
  }

  TextStyle _pillTitleStyle(BuildContext context) {
    final base = Theme.of(context).textTheme.labelLarge ?? const TextStyle();
    return base.copyWith(
      fontSize: 14,
      fontWeight: FontWeight.w500,
      height: 1.2,
    );
  }

  // ---------------------------------------------------------------- tiles

  Widget _buildTiles(BuildContext context, double width) {
    final items = widget.items;
    final amounts = <double>[
      for (final item in items) _controllers[item.value]?.value ?? 0,
    ];
    return SizedBox(
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (var i = 0; i < items.length; i++) ...<Widget>[
            _buildTileGap(context, i, amounts, width),
            _buildTile(context, i, amounts, width),
          ],
        ],
      ),
    );
  }

  /// 展开项上下各撑开 10px；首项顶边与末项底边不额外留白。
  ///
  /// 缝隙高度由相邻两项的展开进度共同决定，所以“上家刚开”和“自己刚开”
  /// 都会同步把这条缝撑开。
  Widget _buildTileGap(
    BuildContext context,
    int index,
    List<double> amounts,
    double width,
  ) {
    final item = widget.items[index];
    final split =
        index == 0 ? 0.0 : _splitBetween(amounts[index - 1], amounts[index]);
    return SizedBox(
      key: ValueKey<String>('glassAccordionGap_${item.value}'),
      width: width,
      height: _tileGap * split,
    );
  }

  double _splitBetween(double a, double b) => math.max(a, b).clamp(0.0, 1.0);

  Widget _buildTile(
    BuildContext context,
    int index,
    List<double> amounts,
    double width,
  ) {
    final item = widget.items[index];
    final enabled = _isEnabled(item);
    final t = amounts[index];
    final previous = index == 0 ? 0.0 : amounts[index - 1];
    final following = index == amounts.length - 1 ? 0.0 : amounts[index + 1];
    // 闭合的中段保持 0 圆角，才能和邻居平接成一整块砖；展开时自己、上家的
    // 底角与下家的顶角一起圆化。
    final topRadius =
        index == 0 ? _tileRadius : _tileRadius * math.max(t, previous);
    final bottomRadius = index == amounts.length - 1
        ? _tileRadius
        : _tileRadius * math.max(t, following);
    final bounce = widget.bounce && !_reduceMotion;
    final spring = bounce
        ? Curves.easeOutBack.transform(t)
        : Curves.easeOutCubic.transform(t);
    final heightFactor = spring.clamp(0.0, 1.08);
    final contentReveal = const Interval(
      0.35,
      1,
      curve: Curves.easeOutCubic,
    ).transform(t);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final shadowAlpha = (isDark ? 0.34 : 0.06) * t;

    return ClipRRect(
      key: ValueKey<String>('glassAccordionClip_${item.value}'),
      borderRadius: BorderRadius.only(
        topLeft: Radius.circular(topRadius),
        topRight: Radius.circular(topRadius),
        bottomLeft: Radius.circular(bottomRadius),
        bottomRight: Radius.circular(bottomRadius),
      ),
      child: Stack(
        children: <Widget>[
          LiquidGlass(
            shape: LiquidRoundedSuperellipse(
              borderRadius: math.max(topRadius, bottomRadius),
            ),
            shadows: shadowAlpha < 0.004
                ? const <BoxShadow>[]
                : <BoxShadow>[
                    BoxShadow(
                      color: const Color(0xFF000000).withValues(
                        alpha: shadowAlpha,
                      ),
                      blurRadius: 18 * t,
                      offset: Offset(0, 6 * t),
                    ),
                  ],
            child: Material(
              color: Colors.transparent,
              child: SizedBox(
                width: width,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _buildTileHeader(context, index, item, enabled, t),
                    ClipRect(
                      child: Align(
                        alignment: Alignment.topCenter,
                        heightFactor: heightFactor,
                        child: (t > 0 || item.keepMounted)
                            ? _buildContent(context, item, contentReveal, 6)
                            : const SizedBox.shrink(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // 发丝线分隔：缝隙撑开时随之淡出，闭合时正好落在两块砖的接缝上。
          if (index > 0)
            Positioned(
              top: 0,
              left: 16,
              right: 16,
              child: IgnorePointer(
                child: Opacity(
                  opacity: 1 - _splitBetween(previous, t),
                  child: Container(
                    height: 0.75,
                    color: AppTheme.hairlineColor(isDark),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTileHeader(
    BuildContext context,
    int index,
    GlassAccordionItem<V> item,
    bool enabled,
    double t,
  ) {
    return Semantics(
      button: true,
      expanded: t > 0.5,
      enabled: enabled,
      child: GestureDetector(
        key: ValueKey<String>('glassAccordionHeader_${item.value}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _toggleIndex(index),
        onLongPress: item.onLongPress,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _tileMinHeaderHeight),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Row(
              children: <Widget>[
                if (item.leading != null) ...<Widget>[
                  SizedBox.square(
                    dimension: 20,
                    child: FittedBox(child: item.leading),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: _tileTitleStyle(context, enabled: enabled),
                  ),
                ),
                Transform.rotate(
                  angle: math.pi * t,
                  child: Icon(
                    Icons.expand_more_rounded,
                    size: 20,
                    color: (Theme.of(context).brightness == Brightness.dark
                            ? AppTheme.darkTextTertiaryColor
                            : AppTheme.textTertiaryColor)
                        .withValues(alpha: 0.9 * (enabled ? 1 : 0.5)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  TextStyle _tileTitleStyle(BuildContext context, {required bool enabled}) {
    final theme = Theme.of(context);
    final base = theme.textTheme.bodyLarge ?? const TextStyle();
    final color = base.color ??
        (theme.brightness == Brightness.dark
            ? AppTheme.darkTextPrimaryColor
            : AppTheme.textPrimaryColor);
    return base.copyWith(
      fontSize: 15,
      fontWeight: FontWeight.w500,
      height: 1.35,
      color: color.withValues(alpha: enabled ? 1 : 0.45),
    );
  }

  // ---------------------------------------------------------------- 共用

  Widget _buildContent(
    BuildContext context,
    GlassAccordionItem<V> item,
    double reveal,
    double rise,
  ) {
    final child = item.contentBuilder?.call(context) ?? item.content!;
    final offset = _reduceMotion ? 0.0 : rise * (1 - reveal);
    return Opacity(
      opacity: reveal.clamp(0.0, 1.0),
      child: Transform.translate(
        key: ValueKey<String>('glassAccordionContent_${item.value}'),
        offset: Offset(0, offset),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: child,
        ),
      ),
    );
  }
}

/// 胶囊自身的半透明玻璃底面。
///
/// 只用自身盒模型与主题色绘制：圆角随展开进度形变时，填充、描边、顶部
/// 高光与投影都跟着贴边，不依赖任何整屏 / 整组背景捕获，所以滚动、位移
/// 祖先与窄屏下都不会跑位。半透明填充仍让 [GlassPaperBackdrop] 的纸纹透出。
class _GlassPillSurface extends StatelessWidget {
  const _GlassPillSurface({
    required this.radius,
    required this.progress,
    required this.child,
    super.key,
  });

  /// 当前圆角（闭合 24 → 展开 20，随进度形变）。
  final double radius;

  /// 展开进度 0..1，只驱动投影强度，不参与布局。
  final double progress;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tint = (isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor)
        .withValues(alpha: isDark ? 0.16 : 0.10);
    Color glass(double whiteAlpha) => Color.alphaBlend(
          tint,
          const Color(0xFFFFFFFF).withValues(alpha: whiteAlpha),
        );
    final shadowAlpha = (isDark ? 0.34 : 0.06) * progress;

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        // 顶沿高光 → 主色淡染的半透填充，读作一片玻璃而不是实心卡片。
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const <double>[0, 0.32, 1],
          colors: <Color>[
            glass(isDark ? 0.16 : 0.82),
            glass(isDark ? 0.11 : 0.68),
            glass(isDark ? 0.05 : 0.52),
          ],
        ),
        border: Border.all(
          color: isDark
              ? const Color(0xFFFFFFFF).withValues(alpha: 0.16)
              : AppTheme.hairlineColor(isDark),
          width: 0.75,
        ),
        boxShadow: shadowAlpha < 0.004
            ? const <BoxShadow>[]
            : <BoxShadow>[
                BoxShadow(
                  color: const Color(0xFF000000).withValues(alpha: shadowAlpha),
                  blurRadius: 20 * progress,
                  offset: Offset(0, 6 * progress),
                ),
              ],
      ),
      child: child,
    );
  }
}

/// 圆形玻璃控制钮。
///
/// 30dp 的小圆片上倒角折射几乎不可见，却要为 `liquid_glass_renderer` 多付
/// 一次整屏背景采样，所以这里用同一套光学语言（半透底 + 发丝描边 + 内高光）
/// 手绘，视觉上仍读作一颗玻璃钮。
class _GlassCircleButton extends StatelessWidget {
  const _GlassCircleButton({
    required this.semanticsKey,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final Key semanticsKey;
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final enabled = onTap != null;
    final foreground = enabled
        ? (isDark ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor)
        : (isDark
            ? AppTheme.darkTextTertiaryColor
            : AppTheme.textTertiaryColor);
    final fillTop = isDark
        ? const Color(0xFFFFFFFF).withValues(alpha: 0.14)
        : const Color(0xFFFFFFFF).withValues(alpha: 0.66);
    final fillBottom = isDark
        ? const Color(0xFFFFFFFF).withValues(alpha: 0.05)
        : const Color(0xFFFFFFFF).withValues(alpha: 0.30);
    final borderColor = isDark
        ? const Color(0xFFFFFFFF).withValues(alpha: 0.16)
        : AppTheme.hairlineColor(isDark);

    return Semantics(
      key: semanticsKey,
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: 30,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[fillTop, fillBottom],
            ),
            border: Border.all(
              color:
                  enabled ? borderColor : borderColor.withValues(alpha: 0.35),
              width: 0.75,
            ),
          ),
          child: Material(
            color: Colors.transparent,
            // 置灰按钮仍要吃掉这次点击：InkWell 没有 onTap 时不会进入手势竞技
            // 场，指针会穿透到卡片头部，把当前卡片的展开状态误切换掉。
            child: enabled
                ? _buildTapTarget(foreground)
                : GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _swallowTap,
                    child: _buildTapTarget(foreground),
                  ),
          ),
        ),
      ),
    );
  }

  static void _swallowTap() {}

  Widget _buildTapTarget(Color foreground) {
    return InkWell(
      customBorder: const CircleBorder(),
      onTap: onTap,
      child: Icon(icon, size: 18, color: foreground),
    );
  }
}

/// 手风琴背后的折射底纹。
///
/// 纯色底上的毛玻璃会发灰，这里铺三层极轻的纸面信息：中心径向渐隐的细方格，
/// 左上青瓷 / 右下暖石两团水墨晕染，以及几条轻等高线。业务页把它放在
/// [GlassAccordion] 背后即可。
class GlassPaperBackdrop extends StatelessWidget {
  /// 创建纸面底纹。
  const GlassPaperBackdrop({
    super.key,
    this.gridExtent = 26,
    this.showAccents = true,
    this.child,
  });

  /// 细方格边长，单位逻辑像素。
  final double gridExtent;

  /// 是否渲染青瓷 / 暖石水墨晕染。
  final bool showAccents;

  /// 底纹之上的内容。
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? <Color>[
                  AppTheme.darkBackgroundColor,
                  AppTheme.darkCardColor,
                ]
              : <Color>[AppTheme.surfaceColor, AppTheme.backgroundColor],
        ),
      ),
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _PaperBackdropPainter(
                    isDark: isDark,
                    gridExtent: gridExtent,
                    showAccents: showAccents,
                  ),
                ),
              ),
            ),
          ),
          if (child != null) child!,
        ],
      ),
    );
  }
}

class _PaperBackdropPainter extends CustomPainter {
  const _PaperBackdropPainter({
    required this.isDark,
    required this.gridExtent,
    required this.showAccents,
  });

  final bool isDark;
  final double gridExtent;
  final bool showAccents;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      return;
    }
    final rect = Offset.zero & size;
    _paintGrid(canvas, rect);
    if (showAccents) {
      _paintWashes(canvas, rect);
    }
    _paintContours(canvas, rect);
  }

  void _paintGrid(Canvas canvas, Rect rect) {
    final ink =
        isDark ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final line = ink.withValues(alpha: isDark ? 0.055 : 0.045);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..shader = ui.Gradient.radial(
        rect.center,
        rect.longestSide * 0.55,
        <Color>[line, line.withValues(alpha: 0)],
      );
    final extent = math.max(gridExtent, 8);
    var x = rect.left + extent;
    while (x < rect.right) {
      canvas.drawLine(Offset(x, rect.top), Offset(x, rect.bottom), paint);
      x += extent;
    }
    var y = rect.top + extent;
    while (y < rect.bottom) {
      canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), paint);
      y += extent;
    }
  }

  void _paintWashes(Canvas canvas, Rect rect) {
    final celadon = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    const warmStone = Color(0xFFD8B98C);
    _paintWash(
      canvas,
      rect,
      Offset(
        rect.left + rect.width * 0.18,
        rect.top + rect.height * 0.12,
      ),
      rect.longestSide * 0.52,
      celadon,
      isDark ? 0.10 : 0.07,
    );
    _paintWash(
      canvas,
      rect,
      Offset(
        rect.right - rect.width * 0.12,
        rect.bottom - rect.height * 0.18,
      ),
      rect.longestSide * 0.42,
      warmStone,
      isDark ? 0.07 : 0.06,
    );
  }

  void _paintWash(
    Canvas canvas,
    Rect rect,
    Offset center,
    double radius,
    Color color,
    double alpha,
  ) {
    final paint = Paint()
      ..shader = ui.Gradient.radial(center, radius, <Color>[
        color.withValues(alpha: alpha),
        color.withValues(alpha: 0),
      ]);
    canvas.drawRect(rect, paint);
  }

  void _paintContours(Canvas canvas, Rect rect) {
    final ink =
        isDark ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = ink.withValues(alpha: isDark ? 0.05 : 0.04);
    for (var row = 0; row < 3; row++) {
      final baseline = rect.top + rect.height * (0.56 + row * 0.13);
      final amplitude = 8.0 + row * 3;
      final path = Path()..moveTo(rect.left, baseline);
      final step = rect.width / 4;
      for (var segment = 0; segment < 4; segment++) {
        final startX = rect.left + step * segment;
        final endX = startX + step;
        final controlY = baseline + (segment.isEven ? -amplitude : amplitude);
        path.quadraticBezierTo(
          (startX + endX) / 2,
          controlY,
          endX,
          baseline,
        );
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_PaperBackdropPainter oldDelegate) =>
      isDark != oldDelegate.isDark ||
      gridExtent != oldDelegate.gridExtent ||
      showAccents != oldDelegate.showAccents;
}
