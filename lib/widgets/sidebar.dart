import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_media_filter.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/sidebar_config.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/tag_stats_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/principle_decision_helper.dart';
import 'package:inkpaper/utils/tag_path_utils.dart';
import 'package:inkpaper/utils/text_style_helper.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/heatmap.dart';
import 'package:provider/provider.dart';

/// 侧边栏每一行菜单共用的几何参数。
///
/// 「全部标签」是单独实现的可展开项，早先自己写了一套 16 / 16 / 8 的参数，
/// 结果图标比其它项右移 8dp、圆角只有一半、行间距还大 3dp。两处都从这里取，
/// 不允许再各写一套 —— 加新菜单项时也一样，否则肉眼一看就是错位。
const EdgeInsets _sidebarRowMargin = EdgeInsets.symmetric(
  horizontal: 12,
  vertical: 2,
);
const EdgeInsets _sidebarRowPadding = EdgeInsets.symmetric(
  horizontal: 12,
  vertical: 8,
);
const double _sidebarRowRadius = 8;
const double _sidebarIconSize = 20;
const double _sidebarIconGap = 12;

class _SidebarTagRow {
  const _SidebarTagRow({
    required this.node,
    required this.depth,
  });

  final Map<String, dynamic> node;
  final int depth;

  String get path => node['path']?.toString() ?? '';
}

/// 侧栏点击后待执行的一次导航。
///
/// 抽屉的收起是 fling，`onDrawerChanged(false)` 在动画开头就报出来，只有
/// Sidebar 的内容真正从树里卸载（DrawerController 的 `isDismissed`）才算
/// 收起完成。所以点击时只记下意图与来源，等卸载那一刻再分发。
class _PendingSidebarNavigation {
  const _PendingSidebarNavigation({
    required this.router,
    required this.route,
    required this.scaffold,
    required this.dispatch,
  });

  final GoRouter router;
  final ModalRoute<dynamic>? route;
  final ScaffoldState? scaffold;
  final void Function(GoRouter router) dispatch;
}

class Sidebar extends StatefulWidget {
  const Sidebar({super.key, this.isDrawer = true});
  final bool isDrawer;

  @override
  State<Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<Sidebar> {
  // 🎯 热力图显示状态现在从AppConfig读取（统一管理）
  bool _isLoading = true; // 是否正在加载偏好设置
  bool _tagsExpanded = false;
  // 「有图片 / 有视频」是「全部笔记」的下级菜单，默认收起。抽屉每次重建
  // 都会复位：这两个只是筛选入口，不需要像标签那样记住展开状态。
  bool _mediaFilterExpanded = false;
  _PendingSidebarNavigation? _pendingNavigation;
  // 待跳期间抽屉是否真的开始收起过：用来区分「刚点了菜单、收起还没动」和
  // 「收起来过又被重新拉开」。
  bool _pendingSawDrawerClosed = false;
  bool _watchingPendingReopen = false;
  final Set<String> _expandedTagPaths = {};
  Future<Map<String, dynamic>>? _tagTreeFuture;
  String? _tagTreeSignature;
  String? _tagTreeNotesSignature;
  List<Map<String, dynamic>> _cachedTagTreeNotesJson = const [];
  int _cachedTagCount = 0;
  String? _lastSelectedTagPath;

  // 「原则与决策」的待复盘角标。
  //
  // 计数只能走 `AppProvider.loadAllNotesSnapshot()`：首页 `notes` 是分页切片，
  // 用它数会把深页的决策漏掉。读库代价不小，所以用 [DatabaseService.notesRevision]
  // 做门禁：翻页、切筛选也会 notifyListeners，但只有真写库了才需要重读。
  late final AppProvider _appProvider;
  int _decisionRevision = -1;
  int _pendingDecisionCount = 0;
  int _overdueDecisionCount = 0;
  bool _decisionCountLoading = false;
  bool _decisionCountRefreshQueued = false;

  static const int _tagPreviewLimit = 12;

  // 置顶标签（路径），显示在标签区顶部、“全部标签”之上
  List<String> _pinnedTagPaths = const [];

  @override
  void initState() {
    super.initState();
    _appProvider = context.read<AppProvider>();
    _appProvider.addListener(_onAppProviderChanged);
    _decisionRevision = DatabaseService.notesRevision;
    // 🎯 不再需要单独加载热力图偏好，直接从AppConfig读取
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
        unawaited(_loadPinnedTags());
        unawaited(_loadDecisionCounts());
      }
    });

    // 侧边栏菜单不再播放入场级联动画：抽屉一开就应该能读，
    // 逐项滑入只会把可用时间往后推。
  }

  @override
  void dispose() {
    final pending = _pendingNavigation;
    _pendingNavigation = null;
    if (pending != null) {
      // dispose 就发生在抽屉 isDismissed 的那一帧（DrawerController 不再
      // 构建抽屉内容）。这一帧先把抽屉收干净，下一帧再切页，不同帧里既
      // 卸载抽屉又装目标页；分发前还要核验来源没变、抽屉没被重新拉开。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _dispatchPendingNavigation(pending);
      });
    }
    _appProvider.removeListener(_onAppProviderChanged);
    super.dispose();
  }

  // 🎯 导航节奏：以抽屉真正收起为准，不再用固定延迟
  //
  // 抽屉收起是 fling（约 246ms），早先固定 120ms 后就开始切页：目标页在
  // 暗幕还盖着、抽屉还在动的时候就挂了上去，而且首页那套位移 / 缩放 /
  // 透明度联动同时开跑。现在等 Sidebar 自己被卸载（= 抽屉收起完成）再
  // 分发，收起一结束就紧接下一帧导航。
  void _navigateWithSmoothTransition({
    required BuildContext context,
    required String path,
  }) {
    // 侧边栏里除了「全部笔记」，进去的都是二级页。判断依据只能是当前
    // location：抽屉还没关，这里读到的一定是上一页。
    final fromHome = GoRouterState.of(context).matchedLocation == '/';

    _navigateFromSidebar(context, (router) {
      if (path == '/') {
        // 回首页：栈清成只剩首页
        router.go(path);
      } else if (fromHome) {
        // 用 push 而不是 go：go 会把栈替换成只有目标页，系统返回键直接
        // 把 App 退到后台。push 之后栈是 [/, 目标页]，返回就回列表。
        router.push(path);
      } else {
        // 已经在二级页之间横跳：替换掉栈顶那一页，不让栈越叠越深
        // （否则连点几个菜单，要按好几次返回才回到首页）。
        router.pushReplacement(path);
      }
    });
  }

  /// 侧栏点击的统一出口：抽屉真正收起之后再导航。
  ///
  /// - 没有可等的抽屉（整页侧栏 / 没有 Scaffold）时直接响应；
  /// - 收起途中重复点击直接丢弃，避免一次手势推进两页；
  /// - 收起被打断、抽屉又被拉开时旧意图作废，按新的点击走。
  void _navigateFromSidebar(
    BuildContext context,
    void Function(GoRouter router) dispatch,
  ) {
    final router = GoRouter.of(context);
    final scaffold = widget.isDrawer ? Scaffold.maybeOf(context) : null;
    if (scaffold == null) {
      dispatch(router);
      return;
    }

    if (_pendingNavigation != null) {
      if (!scaffold.isDrawerOpen) {
        return; // 上一次收起还在路上，这算连点
      }
      _pendingNavigation = null; // 被重新拉开过，旧意图作废
    }

    _pendingNavigation = _PendingSidebarNavigation(
      router: router,
      route: ModalRoute.of(context),
      scaffold: scaffold,
      dispatch: dispatch,
    );
    _startWatchingPendingReopen();
    if (scaffold.isDrawerOpen) {
      // 关抽屉；Sidebar 卸载时才分发，见 dispose。
      Navigator.of(context).pop();
    }
  }

  /// 收起途中把抽屉又拉回来：用户并没有离开这一页，旧意图当场作废。
  ///
  /// 抽屉重新拉开时 Sidebar 不会重建（DrawerController 只驱动位移），除了
  /// 按帧看 [ScaffoldState.isDrawerOpen] 没有别的钩子。回调只登记下一帧、
  /// 不调用 `scheduleFrame`：抽屉动画本来就在产帧，动画一停链条自然断。
  void _watchPendingReopen(Duration _) {
    _watchingPendingReopen = false;
    final pending = _pendingNavigation;
    if (pending == null) {
      return;
    }
    final scaffold = pending.scaffold;
    if (scaffold != null && scaffold.mounted) {
      if (!scaffold.isDrawerOpen) {
        _pendingSawDrawerClosed = true;
      } else if (_pendingSawDrawerClosed) {
        _pendingNavigation = null; // 重新拉开了：旧意图作废
        return;
      }
    }
    _armPendingReopenWatch();
  }

  void _startWatchingPendingReopen() {
    _pendingSawDrawerClosed = false;
    _armPendingReopenWatch();
  }

  void _armPendingReopenWatch() {
    if (_watchingPendingReopen) {
      return;
    }
    _watchingPendingReopen = true;
    WidgetsBinding.instance.addPostFrameCallback(_watchPendingReopen);
  }

  /// 只关抽屉，不碰路由栈。
  ///
  /// 抽屉的「关」是 ModalRoute 上的一个 LocalHistoryEntry，抽屉一旦关上（或
  /// 已经在收）那个 pop 目标就不存在了，这时再 `Navigator.pop()` 弹掉的是整
  /// 页路由。收起途中残留的点击也走这里，一律丢弃。
  void _closeDrawer(BuildContext context) {
    if (!widget.isDrawer || _pendingNavigation != null) {
      return;
    }
    final scaffold = Scaffold.maybeOf(context);
    if (scaffold == null || !scaffold.isDrawerOpen) {
      return;
    }
    Navigator.of(context).pop();
  }

  /// 核验来源仍然有效后分发待执行的导航。
  void _dispatchPendingNavigation(_PendingSidebarNavigation pending) {
    final route = pending.route;
    if (route != null && (!route.isActive || !route.isCurrent)) {
      return; // 来源页已经不是当前页，过期回调不能用
    }
    final scaffold = pending.scaffold;
    if (scaffold == null || !scaffold.mounted || scaffold.isDrawerOpen) {
      return; // Scaffold 已不在，或者抽屉又开了
    }
    pending.dispatch(pending.router);
  }

  BoxDecoration _selectedRowDecoration(
    bool isDarkMode,
    BorderRadius radius,
  ) =>
      BoxDecoration(
        color: _selectedRowColor(isDarkMode),
        borderRadius: radius,
      );

  /// 抽屉的素纸底：亮色 `surface → background`、暗色 `darkSurface → darkBackground`。
  BoxDecoration _paperBackground(bool isDarkMode) => BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDarkMode
              ? <Color>[AppTheme.darkSurfaceColor, AppTheme.darkBackgroundColor]
              : <Color>[AppTheme.surfaceColor, AppTheme.backgroundColor],
        ),
      );

  /// 左上角极淡的青瓷晕染：与主页 [GlassPaperBackdrop] 同一束光，抽屉拉出
  /// 来时两页的纸面气息是连着的。
  ///
  /// 这里**不能**换成 `LiquidGlassLayer`：抽屉拉开时它采到的是抽屉后面的
  /// 暗幕，真机上整片侧栏会发灰（LESSONS §5.5）。
  BoxDecoration _paperWash(bool isDarkMode) {
    final celadon =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    return BoxDecoration(
      gradient: RadialGradient(
        center: const Alignment(-0.85, -0.9),
        radius: 1.2,
        colors: <Color>[
          celadon.withValues(alpha: isDarkMode ? 0.10 : 0.07),
          celadon.withValues(alpha: 0),
        ],
      ),
    );
  }

  // 构建菜单项
  Widget _buildMenuItem({
    required BuildContext context,
    required IconData icon,
    required String title,
    required String path,
    required bool isSelected,
    Widget? trailing,
    VoidCallback? onTapExtra,
  }) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final accentColor =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final itemColor = isSelected
        ? _selectedForeground(isDarkMode)
        : (isDarkMode
            ? AppTheme.darkTextPrimaryColor.withValues(alpha: 0.85)
            : AppTheme.textPrimaryColor.withValues(alpha: 0.85));

    final radius = BorderRadius.circular(_sidebarRowRadius);

    final content = Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: radius,
        onTap: () {
          // 收起途中：上一次点击已经记下了待跳转的意图，这一下直接丢掉，
          // 否则会再 pop 一次把原路由弹掉、或者把筛选切歪。
          if (_pendingNavigation != null) {
            return;
          }
          // 有图片 / 有视频和「全部笔记」共用 `/` 路由，切换筛选只能靠这里
          // 补一次；放在导航之前，进页面时列表已经是筛过的数据。
          onTapExtra?.call();
          // 如果不是当前选中项，才执行导航
          if (!isSelected) {
            // 🎯 使用新的丝滑导航方法
            _navigateWithSmoothTransition(
              context: context,
              path: path,
            );
          } else {
            // 当前页：只关抽屉（桌面常驻侧栏没有可关的抽屉）
            _closeDrawer(context);
          }
        },
        splashColor: accentColor.withValues(alpha: 0.1),
        highlightColor: Colors.transparent,
        child: Container(
          padding: _sidebarRowPadding,
          child: Row(
            children: [
              Icon(icon, color: itemColor, size: _sidebarIconSize),
              const SizedBox(width: _sidebarIconGap),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.titleMedium(
                    context,
                    color: itemColor,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                trailing,
              ],
            ],
          ),
        ),
      ),
    );

    final menuItem = Container(
      key: isSelected ? const ValueKey('sidebarSelectedRow') : null,
      margin: _sidebarRowMargin,
      decoration:
          isSelected ? _selectedRowDecoration(isDarkMode, radius) : null,
      child: content,
    );

    return menuItem;
  }

  /// 「原则与决策」右侧的待复盘角标。
  ///
  /// 只留一档等宽数字：未逾期用中性次级色，有逾期换成告警红并加 6dp 圆点，
  /// 让「有过期未复盘」在扫一眼侧边栏时就能区分出来。读库未完成 / 读
  /// 失败 / 没有待复盘时都不占位。
  Widget _buildDecisionCountBadge(
    BuildContext context, {
    required bool isDarkMode,
  }) {
    if (_pendingDecisionCount <= 0) {
      return const SizedBox.shrink();
    }
    final overdue = _overdueDecisionCount;
    final hasOverdue = overdue > 0;
    final color = hasOverdue
        ? AppTheme.errorColor
        : (isDarkMode
            ? AppTheme.darkTextSecondaryColor
            : AppTheme.textSecondaryColor);
    final label = _pendingDecisionCount > 99 ? '99+' : '$_pendingDecisionCount';
    final message = hasOverdue
        ? _localizedText(
            context,
            zh: '$_pendingDecisionCount 条决策待复盘，其中 $overdue 条已逾期',
            en: '$_pendingDecisionCount pending review, $overdue overdue',
          )
        : _localizedText(
            context,
            zh: '$_pendingDecisionCount 条决策待复盘',
            en: '$_pendingDecisionCount pending review',
          );

    return Tooltip(
      message: message,
      child: Row(
        key: const ValueKey('sidebarDecisionPendingBadge'),
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasOverdue) ...[
            Container(
              width: 6,
              height: 6,
              decoration: const BoxDecoration(
                color: AppTheme.errorColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: AppTextStyles.tabular(
              TextStyle(
                fontSize: 12,
                height: 1.2,
                letterSpacing: 0,
                color: color,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTagTree({
    required BuildContext context,
    required bool isDarkMode,
    required List<Map<String, dynamic>> notesJson,
    required String? selectedTagPath,
  }) =>
      FutureBuilder<Map<String, dynamic>>(
        future: _getTagTreeFuture(notesJson),
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return _buildTagTreeStatus(
              context,
              icon: Icons.hourglass_empty_rounded,
              label: _localizedText(
                context,
                zh: '整理标签中',
                en: 'Organizing tags',
              ),
            );
          }

          if (snap.hasError) {
            return _buildTagTreeStatus(
              context,
              icon: Icons.error_outline_rounded,
              label: _localizedText(
                context,
                zh: '标签加载失败',
                en: 'Failed to load tags',
              ),
            );
          }

          final payload = snap.data;
          if (payload == null) {
            return const SizedBox.shrink();
          }
          final roots = (payload['roots'] as List?)
                  ?.whereType<Map<String, dynamic>>()
                  .toList() ??
              const [];

          if (roots.isEmpty) {
            return _buildTagTreeStatus(
              context,
              icon: Icons.local_offer_outlined,
              label: AppLocalizationsSimple.of(context)?.noTagsYet ?? '还没有任何标签',
            );
          }

          final rows = _buildSidebarTagRows(
            roots,
            selectedTagPath: selectedTagPath,
          );
          final totalNodes =
              (payload['totalUniqueTags'] as int?) ?? rows.length;

          return Column(
            children: [
              for (final row in rows)
                _buildSidebarTagRow(
                  context: context,
                  isDarkMode: isDarkMode,
                  node: row.node,
                  depth: row.depth,
                  selectedTagPath: selectedTagPath,
                ),
              _buildViewAllTagsRow(
                context,
                isDarkMode,
                hiddenCount: (totalNodes - rows.length).clamp(0, totalNodes),
              ),
            ],
          );
        },
      );

  /// 切到某个媒体筛选并进入笔记列表。
  ///
  /// 「全部笔记 / 有图片 / 有视频」本来就是同一条 `/` 路由上的三种筛选，
  /// 只有在已经在首页时才不需要导航，否则先切筛选再走页面切换。
  void _openMediaFilter(BuildContext context, NoteMediaFilter filter) {
    if (_pendingNavigation != null) {
      // 收起途中：这一下丢掉，筛选也不能先切，否则目标页拿到的是错的筛选。
      return;
    }
    final provider = Provider.of<AppProvider>(context, listen: false);
    final onHome = GoRouterState.of(context).matchedLocation == '/';
    unawaited(provider.setMediaFilter(filter));
    if (onHome) {
      _closeDrawer(context);
      return;
    }
    _navigateWithSmoothTransition(
      context: context,
      path: '/',
    );
  }

  /// 「全部笔记」父项 + 下级「有图片 / 有视频」。
  ///
  /// 三项共用 `/` 路由，平铺在侧栏等于用三个同级入口表达同一条路线上的
  /// 三种筛选，读起来像三个独立页面。收成父子后：父项负责进列表，子项
  /// 负责切筛选。展开状态不持久化，抽屉重建即收起。
  Widget _buildNotesExpandableItem({
    required BuildContext context,
    required SidebarMenuItem menuItem,
    required String currentPath,
    required NoteMediaFilter activeFilter,
    required List<SidebarMenuItem> filters,
  }) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final accentColor =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    // 有子筛选时父项不铺底色：否则父项和子项会同时高亮，两层绿块叠在一起。
    // 这时父项只负责「说明我在哪个筛选下」，高亮交给子项。
    final onHome = currentPath == menuItem.path;
    final showSelected = onHome && activeFilter == NoteMediaFilter.all;
    final itemColor = showSelected
        ? _selectedForeground(isDarkMode)
        : (isDarkMode
            ? AppTheme.darkTextPrimaryColor.withValues(alpha: 0.85)
            : AppTheme.textPrimaryColor.withValues(alpha: 0.85));
    final mutedColor = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;
    final radius = BorderRadius.circular(_sidebarRowRadius);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    // 收起时父项右侧标出当前是哪一档，否则用户看不到「自己在有图片里」。
    String? activeFilterLabel;
    for (final filter in filters) {
      if (filter.mediaFilter == activeFilter) {
        activeFilterLabel = filter.getLocalizedLabel(context);
        break;
      }
    }

    final row = Row(
      children: [
        Expanded(
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: radius,
              onTap: () => _openMediaFilter(context, NoteMediaFilter.all),
              splashColor: accentColor.withValues(alpha: 0.1),
              highlightColor: Colors.transparent,
              child: Padding(
                padding: _sidebarRowPadding,
                child: Row(
                  children: [
                    Icon(
                      menuItem.icon as IconData,
                      color: itemColor,
                      size: _sidebarIconSize,
                    ),
                    const SizedBox(width: _sidebarIconGap),
                    Text(
                      _getMenuItemTitle(context, menuItem),
                      style: AppTextStyles.titleMedium(
                        context,
                        color: itemColor,
                        fontWeight:
                            showSelected ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (filters.isNotEmpty)
          Material(
            color: Colors.transparent,
            child: InkWell(
              key: const ValueKey('sidebarMediaFilterToggle'),
              borderRadius: BorderRadius.circular(12),
              onTap: () => setState(
                () => _mediaFilterExpanded = !_mediaFilterExpanded,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 8, 10, 8),
                child: Row(
                  children: [
                    // 展开时原地淡出，标签名占的位置不回收：否则箭头会跟着
                    // 弹一下，点开的瞬间反而抖。
                    if (activeFilterLabel != null)
                      AnimatedOpacity(
                        opacity: _mediaFilterExpanded ? 0 : 1,
                        duration:
                            reduceMotion ? Duration.zero : AppTheme.motionFast,
                        curve: AppTheme.motionCurve,
                        child: ExcludeSemantics(
                          excluding: _mediaFilterExpanded,
                          child: Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: Text(
                              activeFilterLabel,
                              style: AppTextStyles.titleSmall(
                                context,
                                color: accentColor,
                              ),
                            ),
                          ),
                        ),
                      ),
                    AnimatedRotation(
                      turns: _mediaFilterExpanded ? 0.25 : 0,
                      duration:
                          reduceMotion ? Duration.zero : AppTheme.motionFast,
                      curve: AppTheme.motionCurve,
                      child: Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: mutedColor,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );

    final header = Container(
      key: showSelected ? const ValueKey('sidebarSelectedRow') : null,
      margin: _sidebarRowMargin,
      decoration:
          showSelected ? _selectedRowDecoration(isDarkMode, radius) : null,
      child: row,
    );

    // 子项沿用「全部标签」那套层级线索：整体右缩进 + 左侧一条竖线。
    final body = _SidebarFoldBody(
      key: const ValueKey('sidebarMediaFilterBody'),
      expanded: _mediaFilterExpanded,
      child: Container(
        margin: const EdgeInsets.fromLTRB(24, 0, 12, 4),
        padding: const EdgeInsets.only(left: 8),
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: AppTheme.hairlineColor(isDarkMode),
            ),
          ),
        ),
        child: Column(
          children: [
            for (final filter in filters)
              _buildMediaFilterChild(
                context: context,
                isDarkMode: isDarkMode,
                item: filter,
                activeFilter: activeFilter,
              ),
          ],
        ),
      ),
    );

    final combined = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [header, body],
    );
    return combined;
  }

  Widget _buildMediaFilterChild({
    required BuildContext context,
    required bool isDarkMode,
    required SidebarMenuItem item,
    required NoteMediaFilter activeFilter,
  }) {
    final accentColor =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final isSelected = item.mediaFilter == activeFilter;
    final color = isSelected
        ? _selectedForeground(isDarkMode)
        : (isDarkMode
            ? AppTheme.darkTextPrimaryColor.withValues(alpha: 0.8)
            : AppTheme.textPrimaryColor.withValues(alpha: 0.8));

    final radius = BorderRadius.circular(_sidebarRowRadius);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      decoration:
          isSelected ? _selectedRowDecoration(isDarkMode, radius) : null,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: radius,
          onTap: () => _openMediaFilter(context, item.mediaFilter!),
          splashColor: accentColor.withValues(alpha: 0.08),
          highlightColor: Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Icon(item.icon as IconData, size: 16, color: color),
                const SizedBox(width: 12),
                Text(
                  item.getLocalizedLabel(context),
                  style: AppTextStyles.titleSmall(
                    context,
                    color: color,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAllTagsExpandableItem({
    required BuildContext context,
    required bool isDarkMode,
    required List<Note> notes,
    required String currentPath,
    required String? selectedTagPath,
    required SidebarMenuItem menuItem,
  }) {
    final notesJson = _tagTreeNotesJsonFor(notes);

    final isSelected = currentPath == menuItem.path ||
        currentPath.startsWith('${menuItem.path}/');
    final activeColor = _selectedForeground(isDarkMode);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final itemColor = isSelected
        ? activeColor
        : (isDarkMode
            ? AppTheme.darkTextPrimaryColor.withValues(alpha: 0.85)
            : AppTheme.textPrimaryColor.withValues(alpha: 0.85));

    final tagCount = _cachedTagCount;
    // 和上面的普通菜单项共用同一套几何参数（见文件顶部常量）。
    final content = Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(_sidebarRowRadius),
        onTap: () => setState(() => _tagsExpanded = !_tagsExpanded),
        child: Padding(
          padding: _sidebarRowPadding,
          child: Row(
            children: [
              Icon(
                menuItem.icon as IconData,
                color: itemColor,
                size: _sidebarIconSize,
              ),
              const SizedBox(width: _sidebarIconGap),
              Expanded(
                child: Text(
                  _getMenuItemTitle(context, menuItem),
                  style: AppTextStyles.titleMedium(
                    context,
                    color: itemColor,
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              _buildHeaderTagCount(
                context: context,
                count: tagCount,
                selectedColor: activeColor,
                isSelected: isSelected,
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: _tagsExpanded
                    ? _localizedText(context, zh: '收起标签', en: 'Collapse tags')
                    : _localizedText(context, zh: '展开标签', en: 'Expand tags'),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: AnimatedRotation(
                    turns: _tagsExpanded ? 0.25 : 0,
                    duration:
                        reduceMotion ? Duration.zero : AppTheme.motionFast,
                    curve: AppTheme.motionCurve,
                    child: Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: isSelected
                          ? activeColor
                          : (isDarkMode
                              ? AppTheme.darkTextTertiaryColor
                              : AppTheme.textTertiaryColor),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final header = Container(
      key: isSelected ? const ValueKey('sidebarSelectedRow') : null,
      margin: _sidebarRowMargin,
      decoration: isSelected
          ? _selectedRowDecoration(
              isDarkMode,
              BorderRadius.circular(_sidebarRowRadius),
            )
          : null,
      child: content,
    );

    final body = _SidebarFoldBody(
      key: const ValueKey('sidebarTagsBody'),
      expanded: _tagsExpanded,
      child: Container(
        // 层级线对齐父行的图标列，子项文字才和父项文字落在同一条竖线上。
        margin: EdgeInsets.fromLTRB(
          _sidebarRowMargin.left + _sidebarRowPadding.left,
          0,
          16,
          8,
        ),
        padding: const EdgeInsets.fromLTRB(0, 4, 0, 4),
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: AppTheme.hairlineColor(isDarkMode),
            ),
          ),
        ),
        child: Column(
          children: [
            _buildTagTree(
              context: context,
              isDarkMode: isDarkMode,
              notesJson: notesJson,
              selectedTagPath: selectedTagPath,
            ),
          ],
        ),
      ),
    );

    final combined = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [header, body],
    );
    return combined;
  }

  Widget _buildSidebarTagRow({
    required BuildContext context,
    required bool isDarkMode,
    required Map<String, dynamic> node,
    required int depth,
    required String? selectedTagPath,
  }) {
    final path = node['path']?.toString() ?? '';
    final name = node['name']?.toString() ?? path;
    final count = _nodeCount(node);
    final children = _nodeChildren(node);
    final hasChildren = children.isNotEmpty;
    final expanded = _expandedTagPaths.contains(path);
    final isSelected = selectedTagPath == path;
    final activeColor = _selectedForeground(isDarkMode);
    final textColor = isSelected
        ? activeColor
        : (isDarkMode
            ? AppTheme.darkTextPrimaryColor
            : AppTheme.textPrimaryColor);
    final mutedColor = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Padding(
      padding:
          EdgeInsets.only(left: 8 + depth * 14.0, right: 4, top: 2, bottom: 2),
      child: Container(
        height: 34,
        padding: const EdgeInsets.only(left: 4, right: 8),
        decoration: BoxDecoration(
          color:
              isSelected ? _selectedRowColor(isDarkMode) : Colors.transparent,
          borderRadius: BorderRadius.circular(_sidebarRowRadius),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 22,
              child: hasChildren
                  ? Tooltip(
                      message: expanded
                          ? _localizedText(context, zh: '收起', en: 'Collapse')
                          : _localizedText(context, zh: '展开', en: 'Expand'),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(4),
                          onTap: () => _toggleTagPath(path),
                          child: AnimatedRotation(
                            turns: expanded ? 0.25 : 0,
                            duration: reduceMotion
                                ? Duration.zero
                                : AppTheme.motionFast,
                            curve: AppTheme.motionCurve,
                            child: Icon(
                              Icons.chevron_right_rounded,
                              size: 16,
                              color: isSelected ? activeColor : mutedColor,
                            ),
                          ),
                        ),
                      ),
                    )
                  : Icon(
                      depth == 0 ? Icons.tag_rounded : Icons.circle,
                      size: depth == 0 ? 13 : 4,
                      color: isSelected
                          ? activeColor
                          : (isDarkMode
                              ? AppTheme.darkTextTertiaryColor
                              : AppTheme.textTertiaryColor),
                    ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(_sidebarRowRadius),
                  onTap: () => _openTagDetail(context, path),
                  onLongPress: () => _showTagActions(context, path),
                  child: Tooltip(
                    message: '#$path',
                    waitDuration: const Duration(milliseconds: 500),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.1,
                          letterSpacing: 0,
                          color: textColor,
                          fontWeight: isSelected || depth == 0
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            _buildTagCountBadge(
              count: count,
              isDarkMode: isDarkMode,
              isSelected: isSelected,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildViewAllTagsRow(
    BuildContext context,
    bool isDarkMode, {
    required int hiddenCount,
  }) {
    final color = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;
    final label = hiddenCount > 0
        ? _localizedText(
            context,
            zh: '查看全部标签 · 还有 $hiddenCount 个',
            en: 'View all tags · $hiddenCount more',
          )
        : _localizedText(context, zh: '查看全部标签', en: 'View all tags');

    return Padding(
      padding: const EdgeInsets.only(left: 8, right: 4, top: 4),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(_sidebarRowRadius),
          onTap: () => _navigateWithSmoothTransition(
            context: context,
            path: '/tags',
          ),
          child: Container(
            height: 32,
            padding: const EdgeInsets.only(left: 30, right: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.1,
                      letterSpacing: 0,
                      color: color,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Icon(Icons.arrow_forward_rounded, size: 14, color: color),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTagTreeStatus(
    BuildContext context, {
    required IconData icon,
    required String label,
  }) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final color = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                height: 1.1,
                letterSpacing: 0,
                color: color,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 标签计数：安静的等宽次级数字，不再用粗体胶囊底块。
  Widget _buildTagCountBadge({
    required int count,
    required bool isDarkMode,
    required bool isSelected,
  }) {
    final textColor = isSelected
        ? _selectedForeground(isDarkMode)
        : (isDarkMode
            ? AppTheme.darkTextTertiaryColor
            : AppTheme.textTertiaryColor);

    return Text(
      count > 999 ? '999+' : '$count',
      textAlign: TextAlign.center,
      style: AppTextStyles.tabular(
        TextStyle(
          fontSize: 11,
          height: 1.2,
          letterSpacing: 0,
          color: textColor,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  Widget _buildHeaderTagCount({
    required BuildContext context,
    required int count,
    required Color selectedColor,
    required bool isSelected,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isSelected
        ? selectedColor
        : (isDark
            ? AppTheme.darkTextTertiaryColor
            : AppTheme.textTertiaryColor);
    final label = _localizedText(
      context,
      zh: '$count 个',
      en: '$count',
    );

    return Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.fade,
      softWrap: false,
      style: AppTextStyles.tabular(
        TextStyle(
          fontSize: 12,
          height: 1.2,
          letterSpacing: 0,
          color: textColor,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  List<_SidebarTagRow> _buildSidebarTagRows(
    List<Map<String, dynamic>> roots, {
    required String? selectedTagPath,
  }) {
    final rows = <_SidebarTagRow>[];

    void collect(Map<String, dynamic> node, int depth) {
      if (rows.length >= _tagPreviewLimit) {
        return;
      }

      rows.add(_SidebarTagRow(node: node, depth: depth));
      final path = node['path']?.toString() ?? '';
      if (!_expandedTagPaths.contains(path)) {
        return;
      }

      for (final child in _nodeChildren(node)) {
        collect(child, depth + 1);
        if (rows.length >= _tagPreviewLimit) {
          break;
        }
      }
    }

    for (final root in roots) {
      collect(root, 0);
      if (rows.length >= _tagPreviewLimit) {
        break;
      }
    }

    if (selectedTagPath != null &&
        selectedTagPath.isNotEmpty &&
        rows.every((row) => row.path != selectedTagPath)) {
      final selectedNode = _findNodeByPath(roots, selectedTagPath);
      if (selectedNode != null) {
        final depth = selectedTagPath.split('/').length - 1;
        if (rows.length >= _tagPreviewLimit) {
          rows.removeLast();
        }
        rows.add(_SidebarTagRow(node: selectedNode, depth: depth));
      }
    }

    return rows;
  }

  Future<Map<String, dynamic>> _getTagTreeFuture(
    List<Map<String, dynamic>> notesJson,
  ) {
    final signature = _tagTreeSignatureFor(notesJson);
    if (_tagTreeFuture == null || _tagTreeSignature != signature) {
      _tagTreeSignature = signature;
      _tagTreeFuture = compute(buildTagTreePayloadFromNoteJson, notesJson);
    }
    return _tagTreeFuture!;
  }

  List<Map<String, dynamic>> _tagTreeNotesJsonFor(List<Note> notes) {
    final signature = _tagTreeSignatureForNotes(notes);
    if (_tagTreeNotesSignature == signature) {
      return _cachedTagTreeNotesJson;
    }

    _tagTreeNotesSignature = signature;
    final tags = <String>{};
    _cachedTagTreeNotesJson = notes.map((note) {
      final normalizedTags = note.tags
          .map((tag) => tag.trim())
          .where((tag) => tag.isNotEmpty)
          .toList(growable: false);
      for (final tag in normalizedTags) {
        final parts = tag
            .split('/')
            .map((part) => part.trim())
            .where((part) => part.isNotEmpty)
            .toList(growable: false);
        for (var i = 0; i < parts.length; i++) {
          tags.add(parts.sublist(0, i + 1).join('/'));
        }
      }
      return <String, dynamic>{
        'id': note.id,
        'tags': normalizedTags,
      };
    }).toList(growable: false);
    _cachedTagCount = tags.length;
    return _cachedTagTreeNotesJson;
  }

  String _tagTreeSignatureForNotes(List<Note> notes) {
    final parts = <String>[];
    for (final note in notes) {
      final tags = note.tags
          .map((tag) => tag.trim())
          .where((tag) => tag.isNotEmpty)
          .toList()
        ..sort();
      parts.add('${note.id}:${tags.join(',')}');
    }
    parts.sort();
    return parts.join('|');
  }

  String _tagTreeSignatureFor(List<Map<String, dynamic>> notesJson) {
    final parts = <String>[];
    for (final note in notesJson) {
      final id = note['id']?.toString() ?? '';
      final rawTags = note['tags'];
      if (rawTags is! List) {
        parts.add('$id:');
        continue;
      }

      final tags = rawTags
          .whereType<String>()
          .map((tag) => tag.trim())
          .where((tag) => tag.isNotEmpty)
          .toList()
        ..sort();
      parts.add('$id:${tags.join(',')}');
    }
    parts.sort();
    return parts.join('|');
  }

  void _toggleTagPath(String path) {
    setState(() {
      if (_expandedTagPaths.contains(path)) {
        _expandedTagPaths.remove(path);
      } else {
        _expandedTagPaths.add(path);
      }
    });
  }

  void _openTagDetail(BuildContext context, String tagPath) {
    final normalizedTagPath = normalizeIncomingTagPath(tagPath);
    if (normalizedTagPath == null) {
      return;
    }
    // 已经在标签详情里就替换栈顶，否则 push。判断必须在点击时做：抽屉
    // 收起后侧栏已经卸载，分发那一刻读不到 GoRouterState。
    final isSwitchingTag =
        GoRouterState.of(context).matchedLocation == '/tags/detail';
    _navigateFromSidebar(context, (router) {
      if (isSwitchingTag) {
        router.replaceNamed(
          'tag-notes',
          queryParameters: {'tag': normalizedTagPath},
        );
      } else {
        router.pushNamed(
          'tag-notes',
          queryParameters: {'tag': normalizedTagPath},
        );
      }
    });
  }

  void _copyTag(BuildContext context, String tagPath) {
    Clipboard.setData(ClipboardData(text: '#$tagPath'));
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          AppLocalizationsSimple.of(context)?.copySuccess ?? '已复制',
        ),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(milliseconds: 1200),
      ),
    );
  }

  String? _selectedTagPathFromRoute(BuildContext context) {
    final uri = GoRouterState.of(context).uri;
    if (uri.path != '/tags/detail') {
      _lastSelectedTagPath = null;
      return null;
    }

    final tagPath = normalizeIncomingTagPath(uri.queryParameters['tag'] ?? '');
    if (tagPath == null) {
      _lastSelectedTagPath = null;
      return null;
    }

    if (_lastSelectedTagPath != tagPath) {
      _lastSelectedTagPath = tagPath;
      _tagsExpanded = true;
      final parts = tagPath.split('/');
      for (var i = 0; i < parts.length - 1; i++) {
        _expandedTagPaths.add(parts.sublist(0, i + 1).join('/'));
      }
    }

    return tagPath;
  }

  Map<String, dynamic>? _findNodeByPath(
    List<Map<String, dynamic>> nodes,
    String path,
  ) {
    for (final node in nodes) {
      if (node['path']?.toString() == path) {
        return node;
      }
      final child = _findNodeByPath(_nodeChildren(node), path);
      if (child != null) {
        return child;
      }
    }
    return null;
  }

  List<Map<String, dynamic>> _nodeChildren(Map<String, dynamic> node) =>
      (node['children'] as List?)?.whereType<Map<String, dynamic>>().toList() ??
      const [];

  int _nodeCount(Map<String, dynamic> node) {
    final count = node['count'];
    if (count is int) {
      return count;
    }
    if (count is num) {
      return count.toInt();
    }
    return 0;
  }

  Color _selectedForeground(bool isDarkMode) =>
      isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryDarkColor;

  Color _selectedRowColor(bool isDarkMode) => isDarkMode
      ? AppTheme.primaryLightColor.withValues(alpha: 0.14)
      : AppTheme.primaryColor.withValues(alpha: 0.10);

  String _localizedText(
    BuildContext context, {
    required String zh,
    required String en,
  }) =>
      Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

  /// 侧边栏选中态。
  ///
  /// 「全部笔记 / 有图片 / 有视频」共用 `/` 这一条路由，只能靠当前媒体筛选
  /// 区分；其余菜单项还是按路径判断。父项「全部笔记」现在不看筛选，只要
  /// 在首页就算选中，子项自己再按 [NoteMediaFilter] 分。
  bool _isMenuItemSelected(
    SidebarMenuItem item,
    String currentPath,
    NoteMediaFilter active,
  ) {
    if (currentPath != item.path) {
      return false;
    }
    final filter = item.mediaFilter;
    return filter == null || filter == active;
  }

  /// Provider 的通知大多与写库无关（翻页、切筛选），只认语料版本号。
  void _onAppProviderChanged() {
    if (!mounted) {
      return;
    }
    if (_decisionRevision == DatabaseService.notesRevision) {
      return;
    }
    if (_decisionCountLoading) {
      _decisionCountRefreshQueued = true;
      return;
    }
    unawaited(_loadDecisionCounts());
  }

  /// 刷新「原则与决策」的待复盘 / 逾期角标。
  ///
  /// 读失败时保留上一次的角标而不是清零：一次读库失败不能表现成「没有待
  /// 复盘」。快照飞在路上的时候又写库了，就把这份结果丢掉、排队重读，避免
  /// 把旧数字显示出来。抽屉关掉（State 销毁）后回来的结果一律丢弃。
  Future<void> _loadDecisionCounts() async {
    final config = _appProvider.appConfig.sidebarConfig;
    if (!config.isItemVisible(SidebarMenuItem.principlesDecisions.id)) {
      // 菜单项被用户关掉了，算出来也没人看。
      return;
    }
    if (_decisionCountLoading) {
      _decisionCountRefreshQueued = true;
      return;
    }
    _decisionCountLoading = true;
    final revision = DatabaseService.notesRevision;
    try {
      final notes = await _appProvider.loadAllNotesSnapshot();
      if (!mounted) {
        return;
      }
      if (revision != DatabaseService.notesRevision) {
        // 快照已过期，别拿旧数据覆盖角标。
        _decisionCountRefreshQueued = true;
        return;
      }
      final pending = PrincipleDecisionHelper.countPendingDecisions(notes);
      final overdue = PrincipleDecisionHelper.countDueDecisions(notes);
      _decisionRevision = revision;
      if (pending == _pendingDecisionCount &&
          overdue == _overdueDecisionCount) {
        return;
      }
      setState(() {
        _pendingDecisionCount = pending;
        _overdueDecisionCount = overdue;
      });
    } on Object catch (e) {
      debugPrint('Sidebar: 统计待复盘决策失败: $e');
    } finally {
      _decisionCountLoading = false;
      if (_decisionCountRefreshQueued && mounted) {
        _decisionCountRefreshQueued = false;
        unawaited(_loadDecisionCounts());
      }
    }
  }

  // 🎯 动态生成菜单项（基于用户配置）
  List<Widget> _buildDynamicMenuItems(
    BuildContext context,
    String currentPath,
    SidebarConfig config,
    List<Note> notes,
  ) {
    final items = <Widget>[];
    final visibleMenuItems = config.getOrderedVisibleItems();
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final activeMediaFilter =
        Provider.of<AppProvider>(context, listen: false).mediaFilter;

    // 「全部标签」固定排在最后（flomo：标签区收尾就是全部标签入口）
    SidebarMenuItem? allTagsItem;

    // 「有图片 / 有视频」不再是顶层项，收进「全部笔记」的下级菜单。
    // 只认可见的那几个，用户在设置里关掉的就不会出现在子菜单里。
    final mediaFilters = visibleMenuItems
        .where(
          (item) => item.id == 'image_gallery' || item.id == 'video_gallery',
        )
        .toList();

    for (final menuItem in visibleMenuItems) {
      if (menuItem.id == 'all_tags') {
        allTagsItem = menuItem;
        continue;
      }
      if (menuItem.id == 'image_gallery' || menuItem.id == 'video_gallery') {
        continue;
      }

      if (menuItem.id == 'all_notes') {
        items.add(
          _buildNotesExpandableItem(
            context: context,
            menuItem: menuItem,
            currentPath: currentPath,
            activeFilter: activeMediaFilter,
            filters: mediaFilters,
          ),
        );
        continue;
      }

      final isSelected = _isMenuItemSelected(
        menuItem,
        currentPath,
        activeMediaFilter,
      );
      items.add(
        _buildMenuItem(
          context: context,
          icon: menuItem.icon as IconData,
          title: _getMenuItemTitle(context, menuItem),
          path: menuItem.path,
          isSelected: isSelected,
          trailing: menuItem.id == SidebarMenuItem.principlesDecisions.id
              ? _buildDecisionCountBadge(
                  context,
                  isDarkMode: isDarkMode,
                )
              : null,
          onTapExtra: menuItem.mediaFilter == null
              ? null
              : () => unawaited(
                    Provider.of<AppProvider>(context, listen: false)
                        .setMediaFilter(menuItem.mediaFilter!),
                  ),
        ),
      );
    }

    // 置顶标签区（没有置顶时不占位置）
    if (_pinnedTagPaths.isNotEmpty) {
      items.add(_buildPinnedTagsSection(context, _pinnedTagPaths));
    }

    // ✅ 标签树放进「全部标签」，并固定在最后
    if (allTagsItem != null) {
      items.add(
        _buildAllTagsExpandableItem(
          context: context,
          isDarkMode: Theme.of(context).brightness == Brightness.dark,
          notes: notes,
          currentPath: currentPath,
          selectedTagPath: _selectedTagPathFromRoute(context),
          menuItem: allTagsItem,
        ),
      );
    }

    return items;
  }

  Future<void> _loadPinnedTags() async {
    try {
      final prefs =
          Provider.of<AppProvider>(context, listen: false).preferencesService;
      final pinned = await prefs.getPinnedTagPaths();
      if (!mounted) {
        return;
      }
      if (pinned.length == _pinnedTagPaths.length &&
          (pinned.isEmpty || pinned.join('|') == _pinnedTagPaths.join('|'))) {
        return;
      }
      setState(() => _pinnedTagPaths = pinned);
    } on Object catch (e) {
      debugPrint('Sidebar: 加载置顶标签失败: $e');
    }
  }

  Future<void> _togglePinnedTag(String path) async {
    final next = <String>[..._pinnedTagPaths];
    if (next.contains(path)) {
      next.remove(path);
    } else {
      next.add(path);
    }
    setState(() => _pinnedTagPaths = next);
    try {
      final prefs =
          Provider.of<AppProvider>(context, listen: false).preferencesService;
      await prefs.savePinnedTagPaths(next);
    } on Object catch (e) {
      debugPrint('Sidebar: 保存置顶标签失败: $e');
    }
  }

  Future<void> _showTagActions(BuildContext context, String path) async {
    final isPinned = _pinnedTagPaths.contains(path);
    final selected = await showGlassBottomSheet<String>(
      context: context,
      // GlassSheetSurface 的纸面是 DecoratedBox：ListTile 的水波必须在它之上
      // 才能看见，所以这里自带一层透明 Material，别删。
      builder: (sheetContext) => Material(
        color: Colors.transparent,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(
                  isPinned ? Icons.push_pin_outlined : Icons.push_pin,
                ),
                title: Text(
                  isPinned
                      ? _localizedText(
                          sheetContext,
                          zh: '取消置顶标签',
                          en: 'Unpin tag',
                        )
                      : _localizedText(
                          sheetContext,
                          zh: '置顶标签',
                          en: 'Pin tag',
                        ),
                ),
                onTap: () => Navigator.of(sheetContext).pop('pin'),
              ),
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: Text(
                  _localizedText(sheetContext, zh: '复制标签', en: 'Copy tag'),
                ),
                onTap: () => Navigator.of(sheetContext).pop('copy'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || selected == null || !context.mounted) {
      return;
    }
    if (selected == 'copy') {
      _copyTag(context, path);
      return;
    }
    await _togglePinnedTag(path);
  }

  Widget _buildPinnedTagsSection(BuildContext context, List<String> paths) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final mutedColor = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 16, bottom: 4),
            child: Text(
              _localizedText(context, zh: '置顶标签', en: 'Pinned tags'),
              style: TextStyle(
                fontSize: 11,
                letterSpacing: 0,
                color: mutedColor,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          for (final path in paths)
            _buildPinnedTagRow(context, path, isDarkMode),
        ],
      ),
    );
  }

  Widget _buildPinnedTagRow(
    BuildContext context,
    String path,
    bool isDarkMode,
  ) {
    final isSelected = _selectedTagPathFromRoute(context) == path;
    final activeColor = _selectedForeground(isDarkMode);
    final textColor = isSelected
        ? activeColor
        : (isDarkMode
            ? AppTheme.darkTextPrimaryColor
            : AppTheme.textPrimaryColor);
    final segments = path.split('/').where((p) => p.isNotEmpty).toList();
    final label = segments.isEmpty ? path : segments.last;

    return Container(
      height: 36,
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: isSelected ? _selectedRowColor(isDarkMode) : Colors.transparent,
        borderRadius: BorderRadius.circular(_sidebarRowRadius),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 22,
            child: Icon(
              Icons.push_pin,
              size: 16,
              color: isSelected
                  ? activeColor
                  : (isDarkMode
                      ? AppTheme.darkTextTertiaryColor
                      : AppTheme.textTertiaryColor),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(_sidebarRowRadius),
                onTap: () => _openTagDetail(context, path),
                onLongPress: () => _showTagActions(context, path),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.1,
                      color: textColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // 获取菜单项的本地化标题
  String _getMenuItemTitle(BuildContext context, SidebarMenuItem menuItem) {
    final l10n = AppLocalizationsSimple.of(context);

    switch (menuItem.id) {
      case 'all_notes':
        return l10n?.allNotes ?? '全部笔记';
      case 'random_review':
        return l10n?.randomReview ?? '随机回顾';
      case 'random_walk':
        return menuItem.getLocalizedLabel(context);
      case 'all_tags':
        return l10n?.allTags ?? '全部标签';
      case 'periodic_review':
        return l10n?.periodicReview ?? '周期回顾';
      case 'principles_decisions':
        return l10n?.principlesDecisions ?? '原则与决策';
      case 'settings':
        return l10n?.settings ?? '设置';
      default:
        return menuItem.label;
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentPath = GoRouterState.of(context).matchedLocation;
    final sidebarConfig = context
        .select<AppProvider, SidebarConfig>((p) => p.appConfig.sidebarConfig);
    // 统计用全量快照：首页只分页加载首屏 50 条，直接用 p.notes 会把
    // 「笔记数」显示成 50、字数/天数也只算到那 50 条。
    final notes =
        context.select<AppProvider, List<Note>>((p) => p.statisticsNotes);
    final totalNotes =
        context.select<AppProvider, int>((p) => p.totalNotesCount);
    final isStatisticsReady =
        context.select<AppProvider, bool>((p) => p.isStatisticsReady);
    if (!isStatisticsReady) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) {
          return;
        }
        unawaited(context.read<AppProvider>().ensureStatisticsNotesLoaded());
      });
    }
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    // 账号体系已退役，侧边栏不再有个人中心卡片；顶部直接进热力图。

    return Drawer(
      // 🔥 大厂标准：侧边栏宽度
      // - 手机：屏幕宽度的 80%
      // - 最大不超过 360dp（Material Design 3 规范）
      width: min(MediaQuery.of(context).size.width * 0.8, 360),
      // 底色交给下面两层渐变：Drawer 自己那层实色会把素纸水墨盖掉。
      backgroundColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(),
      child: DecoratedBox(
        decoration: _paperBackground(isDarkMode),
        child: DecoratedBox(
          decoration: _paperWash(isDarkMode),
          child: ClipRRect(
            child: SafeArea(
              child: RepaintBoundary(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 热力图 - 极简版（参考GitHub/Notion设计）- 整体控制显示/隐藏
                      if (!_isLoading && sidebarConfig.showHeatmap)
                        Padding(
                          // flomo 风格：热力图不再套卡片方框，直接铺在抽屉背景上
                          // 没有个人中心卡片时顶部留一点呼吸空间，否则贴着状态栏
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const GlassIconBadge(
                                    icon: Icons.insights_rounded,
                                    size: 22,
                                    iconSize: 13,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      AppLocalizationsSimple.of(context)
                                              ?.activityLog ??
                                          '活动记录',
                                      style: AppTextStyles.custom(
                                        context,
                                        13,
                                        fontWeight: FontWeight.w600,
                                        color: isDarkMode
                                            ? AppTheme.darkTextPrimaryColor
                                            : AppTheme.textPrimaryColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              // 热力图
                              const SizedBox(height: 8),
                              RepaintBoundary(
                                child: Heatmap(
                                  notes: notes,
                                  totalNotes: totalNotes,
                                  activeColor: isDarkMode
                                      ? AppTheme.primaryLightColor
                                          .withValues(alpha: 0.9)
                                      : AppTheme.primaryColor
                                          .withValues(alpha: 0.9),
                                ),
                              ),
                            ],
                          ),
                        ),

                      // 分类标题
                      Padding(
                        // 与菜单块内容左对齐（margin 12 + 内边距 12）
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 8,
                        ),
                        child: Text(
                          AppLocalizationsSimple.of(context)?.functionMenu ??
                              '功能菜单',
                          style: AppTextStyles.bodyMedium(
                            context,
                            fontWeight: FontWeight.w600,
                            color: isDarkMode
                                ? AppTheme.darkTextPrimaryColor
                                    .withValues(alpha: 0.8) // 使用更亮的颜色提高对比度
                                : AppTheme.textSecondaryColor,
                            letterSpacing: 0,
                          ),
                        ),
                      ),

                      // 🎯 动态菜单区（根据用户配置生成）
                      // 参考Apple/Notion：允许用户自定义侧边栏显示
                      ..._buildDynamicMenuItems(
                        context,
                        currentPath,
                        sidebarConfig,
                        notes,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 折叠区的高度 / 透明度过渡。
///
/// 不用 [AnimatedSize]：它按子树实际高度收放，收起时必须先把内容换成空盒子，
/// 视觉上内容会硬切消失、只剩一段空白在收。这里让内容跟着高度一起淡出，落位
/// 后才把子树摘出树（不再占高度，也不会再响应点击）。
///
/// 系统开启「减弱动态」时两个时长都是 [Duration.zero]，直接落终态。
class _SidebarFoldBody extends StatefulWidget {
  const _SidebarFoldBody({
    required this.expanded,
    required this.child,
    super.key,
  });

  final bool expanded;
  final Widget child;

  @override
  State<_SidebarFoldBody> createState() => _SidebarFoldBodyState();
}

class _SidebarFoldBodyState extends State<_SidebarFoldBody>
    with TickerProviderStateMixin {
  /// 高度 220ms、透明度 160ms：两条一起起跑，透明度先落位，收尾不会留一
  /// 条半透明的残影。
  late final AnimationController _size = AnimationController(
    vsync: this,
    value: widget.expanded ? 1 : 0,
  );
  late final AnimationController _fade = AnimationController(
    vsync: this,
    value: widget.expanded ? 1 : 0,
  );

  late final Animation<double> _height =
      _size.drive(CurveTween(curve: AppTheme.motionCurve));
  late final Animation<double> _opacity =
      _fade.drive(CurveTween(curve: AppTheme.motionCurve));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    _size.duration = reduceMotion ? Duration.zero : AppTheme.motionNormal;
    _fade.duration = reduceMotion ? Duration.zero : AppTheme.motionFast;
  }

  @override
  void didUpdateWidget(_SidebarFoldBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.expanded == oldWidget.expanded) {
      return;
    }
    if (widget.expanded) {
      _size.forward();
      _fade.forward();
    } else {
      _size.reverse();
      _fade.reverse();
    }
  }

  @override
  void dispose() {
    _size.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: AnimatedBuilder(
        animation: _size,
        child: FadeTransition(opacity: _opacity, child: widget.child),
        builder: (context, child) {
          if (_size.isDismissed) {
            // 收起落位后子树整个摘出：不再占高度，也不会再响应点击。
            return const SizedBox(width: double.infinity);
          }
          return SizeTransition(
            // 顶部对齐：内容从上往下展开，而不是整块从中间撑开。
            alignment: AlignmentDirectional.topStart,
            sizeFactor: _height,
            child: child,
          );
        },
      ),
    );
  }
}
