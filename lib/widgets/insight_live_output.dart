import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent, ScrollDirection;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/utils/typewriter_text.dart';
import 'package:inkpaper/widgets/glass_surface.dart';

class InsightLiveOutputController extends ChangeNotifier {
  // 16ms 与 60Hz 屏幕节拍对齐：每帧吐一批，不再出现 2~3 帧不均匀的顿挫；
  // 尾部滞留也从 3×44ms 降到 3×16ms。
  static const _interval = Duration(milliseconds: 16);

  final reasoning = TypewriterText();
  final content = TypewriterText();
  String status = '';
  Timer? _timer;
  int _idleTicks = 0;

  void append(String delta, {required bool reasoning}) {
    if (delta.isEmpty) {
      return;
    }
    (reasoning ? this.reasoning : content).append(delta);
    _idleTicks = 0;
    _timer ??= Timer.periodic(_interval, _tick);
  }

  void updateStatus(String message) {
    status = message;
    notifyListeners();
  }

  void _tick(Timer _) {
    final allowTail = ++_idleTicks >= 3;
    final reasoningChanged = reasoning.advance(allowTail: allowTail);
    final contentChanged = content.advance(allowTail: allowTail);
    if (reasoningChanged || contentChanged) {
      notifyListeners();
    }
    if ((!reasoning.hasPending && !content.hasPending) ||
        (allowTail && !reasoningChanged && !contentChanged)) {
      stop();
    }
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}

class InsightLiveOutput extends StatefulWidget {
  const InsightLiveOutput({required this.controller, super.key});

  final InsightLiveOutputController controller;

  @override
  State<InsightLiveOutput> createState() => _InsightLiveOutputState();
}

class _InsightLiveOutputState extends State<InsightLiveOutput>
    with SingleTickerProviderStateMixin {
  /// 跟随的时间常数。每帧向目标收敛 `1 - e^(-dt / tau)`，与帧率无关。
  static const double _followTau = 0.075;

  /// 单帧最小步进，避免指数平滑在末尾收敛成无限小步。
  static const double _followMinimumStep = 0.5;

  /// 连续到顶帧数。内容追加先于布局，单帧到顶不代表内容不再增长。
  static const int _settleFrameCount = 2;

  /// 行高与字号显式钉死：空行、光标行、ASCII / CJK 行必须同高。
  static const double _reasoningFontSize = 12;
  static const double _bodyFontSize = 14;
  static const double _lineHeight = 1.65;
  static const TextHeightBehavior _textHeightBehavior = TextHeightBehavior(
    leadingDistribution: TextLeadingDistribution.even,
  );

  /// 流式追加会让 `maxScrollExtent` 抖动；大缓存把已布局范围铺开，
  /// 新块进入布局时不再触发变高估算。
  static const double _cacheExtent = 800;

  final _scroll = ScrollController();
  late final Ticker _followTicker;
  bool _following = true;
  bool _dragging = false;
  bool _programmaticScroll = false;
  bool _disableAnimations = false;
  Duration? _lastTick;
  int _settledFrames = 0;

  @override
  void initState() {
    super.initState();
    _followTicker = createTicker(_onFollowTick);
    widget.controller.addListener(_scheduleFollow);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scheduleFollow());
  }

  @override
  void didUpdateWidget(covariant InsightLiveOutput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_scheduleFollow);
      widget.controller.addListener(_scheduleFollow);
      _scheduleFollow();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disableAnimations = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_scheduleFollow);
    _followTicker.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// 内容变化（流式追加 / 状态更新）后启动跟随表，不要在 `build` 里做副作用。
  void _scheduleFollow() {
    if (!mounted || !_following || _dragging) {
      return;
    }
    _settledFrames = 0;
    if (_followTicker.isActive) {
      return;
    }
    _lastTick = null;
    _followTicker.start();
  }

  void _stopTicker() {
    _settledFrames = 0;
    _lastTick = null;
    if (_followTicker.isActive) {
      _followTicker.stop();
    }
  }

  double _frameDelta(Duration elapsed) {
    final last = _lastTick;
    _lastTick = elapsed;
    if (last == null) {
      return 1 / 60;
    }
    final seconds =
        (elapsed - last).inMicroseconds / Duration.microsecondsPerSecond;
    return seconds <= 0 ? 1 / 60 : seconds;
  }

  void _onFollowTick(Duration elapsed) {
    final frameDelta = _frameDelta(elapsed);
    if (!mounted || !_following || _dragging || !_scroll.hasClients) {
      _stopTicker();
      return;
    }
    final position = _scroll.position;
    final target = position.maxScrollExtent;
    final current = position.pixels;
    final remaining = target - current;
    if (remaining.abs() <= _followMinimumStep) {
      if (remaining.abs() > 0.01) {
        _jumpTo(target);
      }
      _settledFrames++;
      if (_settledFrames >= _settleFrameCount) {
        _stopTicker();
      }
      return;
    }
    if (remaining < 0) {
      // 内容变短只可能来自估算修正：直接对齐，不做反向动画。
      _jumpTo(target);
      _settledFrames++;
      return;
    }
    final double step;
    if (_disableAnimations) {
      step = remaining;
    } else {
      step = math.min(
        remaining,
        math.max(
          remaining * (1 - math.exp(-frameDelta / _followTau)),
          _followMinimumStep,
        ),
      );
    }
    _jumpTo(current + step);
    _settledFrames = 0;
  }

  void _jumpTo(double value) {
    _programmaticScroll = true;
    try {
      _scroll.jumpTo(value);
    } finally {
      _programmaticScroll = false;
    }
  }

  bool _handleScroll(ScrollNotification notification) {
    if (notification.depth != 0 || _programmaticScroll) {
      return false;
    }
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      // 用户接管滚动：立刻停表，别和手指抢位置。
      _dragging = true;
      _stopTicker();
    }
    if (notification is UserScrollNotification &&
        notification.direction == ScrollDirection.forward) {
      _setFollowing(false);
    }
    if (notification is ScrollEndNotification) {
      _dragging = false;
      if (notification.metrics.extentAfter <= 12) {
        _setFollowing(true);
      }
    }
    return false;
  }

  void _setFollowing(bool value) {
    if (_following != value) {
      setState(() => _following = value);
    }
    if (value) {
      _scheduleFollow();
    } else {
      _stopTicker();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final l10n = AppLocalizationsSimple.of(context) ??
        AppLocalizationsSimple(Localizations.localeOf(context));

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final reasoning = controller.reasoning;
        final body = controller.content;
        final reasoningCount = reasoning.hasText ? reasoning.blockCount + 1 : 0;
        final bodyCount = body.hasText ? body.blockCount + 1 : 0;
        final paused = !_following && reasoningCount + bodyCount > 0;
        // 思考以空行收尾、正文已接手光标时，末尾那一行必须保留占位：
        // 折叠成 0px 会让整段内容瞬间回缩一行。
        final keepsTrailingLine = reasoningCount > 0 &&
            body.hasText &&
            reasoning.blockAt(reasoning.blockCount - 1).isEmpty;

        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConstrainedBox(
                // 固定顶栏高度：「跳到最新」显隐不推挤下方卡片。
                constraints: const BoxConstraints(minHeight: 32),
                child: Row(
                  children: [
                    SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.primary,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        controller.status.isNotEmpty
                            ? controller.status
                            : body.hasText
                                ? l10n.aiInsightWriting
                                : reasoning.hasText
                                    ? l10n.aiInsightThinking
                                    : l10n.aiInsightGenerating,
                        style: theme.textTheme.titleSmall,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (paused)
                      TextButton.icon(
                        onPressed: () => _setFollowing(true),
                        style: TextButton.styleFrom(
                          minimumSize: Size.zero,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                          foregroundColor: colors.primary,
                          textStyle: const TextStyle(
                            fontSize: 12,
                            height: 1.2,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        icon: const Icon(
                          Icons.arrow_downward_rounded,
                          size: 14,
                        ),
                        label: Text(l10n.aiInsightLatest),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              // 长流式输出用纸卡：每帧都在重排文本，玻璃的背景读回会把
              // 打字机动画拖成掉帧。
              Expanded(
                child: PaperSurfaceCard(
                  padding: EdgeInsets.zero,
                  child: reasoningCount + bodyCount == 0
                      ? _placeholder(colors)
                      : NotificationListener<ScrollNotification>(
                          onNotification: _handleScroll,
                          child: ListView.builder(
                            controller: _scroll,
                            scrollCacheExtent:
                                const ScrollCacheExtent.pixels(_cacheExtent),
                            padding: const EdgeInsets.all(16),
                            itemCount: reasoningCount + bodyCount,
                            itemBuilder: (context, index) {
                              final isReasoning = index < reasoningCount;
                              final textIndex =
                                  isReasoning ? index : index - reasoningCount;
                              if (textIndex == 0) {
                                return Padding(
                                  padding: EdgeInsets.only(
                                    top: isReasoning ||
                                            reasoningCount == 0 ||
                                            keepsTrailingLine
                                        ? 0
                                        : 18,
                                    bottom: 8,
                                  ),
                                  child: Text(
                                    isReasoning
                                        ? l10n.aiInsightReasoningHeading
                                        : l10n.aiInsightReportHeading,
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      color: isReasoning
                                          ? colors.onSurfaceVariant
                                          : colors.primary,
                                    ),
                                  ),
                                );
                              }
                              final text = isReasoning ? reasoning : body;
                              final block = text.blockAt(textIndex - 1);
                              final caret = textIndex == text.blockCount &&
                                  (!isReasoning || !body.hasText);
                              return _textBlock(
                                block,
                                theme,
                                isReasoning: isReasoning,
                                caret: caret,
                                reserveLine: isReasoning && block.isEmpty,
                              );
                            },
                          ),
                        ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _textBlock(
    String text,
    ThemeData theme, {
    required bool isReasoning,
    required bool caret,
    bool reserveLine = false,
  }) {
    if (text.isEmpty && !caret && !reserveLine) {
      return const SizedBox.shrink();
    }
    final newlineLength =
        text.endsWith('\r\n') ? 2 : (text.endsWith('\n') ? 1 : 0);
    final line = newlineLength == 0
        ? text
        : text.substring(0, text.length - newlineLength);
    final colors = theme.colorScheme;
    final fontSize = isReasoning ? _reasoningFontSize : _bodyFontSize;
    final style =
        (isReasoning ? theme.textTheme.bodySmall : theme.textTheme.bodyMedium)
            ?.copyWith(
      fontSize: fontSize,
      height: _lineHeight,
      color: isReasoning ? colors.onSurfaceVariant : colors.onSurface,
    );
    final strutStyle = StrutStyle(
      fontSize: fontSize,
      height: _lineHeight,
      forceStrutHeight: true,
      leadingDistribution: TextLeadingDistribution.even,
    );
    if (!caret) {
      return Text(
        line.isEmpty ? ' ' : line,
        style: style,
        strutStyle: strutStyle,
        textHeightBehavior: _textHeightBehavior,
      );
    }
    final caretHeight = fontSize * 1.1;
    return Text.rich(
      TextSpan(
        text: line,
        children: [
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: ExcludeSemantics(
              child: SizedBox(
                key: const ValueKey('insight-live-caret'),
                // 排版占宽 0：行尾光标只能往卡片内边距里溢出，绝不占出一列
                // 新行，否则光标移走时会整行回弹。
                width: 0,
                height: caretHeight,
                child: OverflowBox(
                  alignment: AlignmentDirectional.centerStart,
                  minWidth: 0,
                  maxWidth: 4,
                  child: Container(
                    width: 2,
                    height: caretHeight,
                    margin: const EdgeInsetsDirectional.only(start: 2),
                    decoration: BoxDecoration(
                      color: colors.primary,
                      borderRadius: BorderRadius.circular(1),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      style: style,
      strutStyle: strutStyle,
      textHeightBehavior: _textHeightBehavior,
    );
  }

  Widget _placeholder(ColorScheme colors) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            for (final width in const [1.0, 0.84, 0.62])
              FractionallySizedBox(
                alignment: AlignmentDirectional.centerStart,
                widthFactor: width,
                child: Container(
                  height: 9,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: colors.onSurface.withValues(alpha: 0.07),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
          ],
        ),
      );
}
