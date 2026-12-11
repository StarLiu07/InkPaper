import 'package:flutter/material.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/sidebar_config.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:inkpaper/widgets/menu_list.dart';
import 'package:provider/provider.dart';

/// 侧边栏自定义设置页面
///
/// 设计理念：
/// - 简洁优雅：遵循Apple/Notion设计规范
/// - 直观操作：拖拽排序+开关切换
/// - 实时预览：修改立即生效
class SidebarCustomizationScreen extends StatefulWidget {
  const SidebarCustomizationScreen({super.key});

  @override
  State<SidebarCustomizationScreen> createState() =>
      _SidebarCustomizationScreenState();
}

class _SidebarCustomizationScreenState
    extends State<SidebarCustomizationScreen> {
  late List<SidebarMenuItem> _items;
  late Set<String> _visibleIds;
  late bool _showHeatmap;
  bool _hasChanges = false;

  @override
  void initState() {
    super.initState();
    final appProvider = Provider.of<AppProvider>(context, listen: false);
    final config = appProvider.appConfig.sidebarConfig;

    // 初始化状态
    _showHeatmap = config.showHeatmap;
    _visibleIds = Set<String>.from(config.visibleItems);
    _items = config.getOrderedVisibleItems();

    // 确保所有菜单项都在列表中（包括隐藏的）
    for (final menuItem in SidebarMenuItem.values) {
      if (!_items.any((item) => item.id == menuItem.id)) {
        _items.add(menuItem);
      }
    }
  }

  /// 保存配置
  Future<void> _saveConfig() async {
    // 设置是回到这个页面（以及备份、AI 等入口）的唯一入口，不能全部隐藏
    if (!_visibleIds.contains('settings')) {
      SnackBarUtils.showWarning(
        context,
        AppLocalizationsSimple.of(context)?.profileOrSettingsRequired ??
            '设置菜单需要保留，否则无法再进入设置页',
      );
      return;
    }

    final appProvider = Provider.of<AppProvider>(context, listen: false);

    final newConfig = appProvider.appConfig.sidebarConfig.copyWith(
      showHeatmap: _showHeatmap,
      visibleItems: _visibleIds.toList(),
      itemOrder: _items.map((item) => item.id).toList(),
    );

    // 更新配置
    await appProvider.updateConfig(
      appProvider.appConfig.copyWith(sidebarConfig: newConfig),
    );

    setState(() {
      _hasChanges = false;
    });

    if (mounted) {
      SnackBarUtils.showSuccess(
        context,
        AppLocalizationsSimple.of(context)?.sidebarConfigSaved ?? '侧边栏配置已保存',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final l10n = AppLocalizationsSimple.of(context);

    return GlassScaffold(
      appBar: GlassScaffold.buildGlassAppBar(
        context,
        title: l10n?.customizeSidebar ?? '自定义侧边栏',
        actions: [
          if (_hasChanges)
            TextButton(
              onPressed: _saveConfig,
              child: Text(
                '保存',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: accent,
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: CustomScrollView(
              slivers: [
                // 头部组件 + 其余设置项（A-11：页面主体改 sliver 结构，
                // 菜单项排序列表用 SliverReorderableList，不再嵌套 shrinkWrap 列表）
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  sliver: SliverList.list(
                    children: [
                      MenuSection(
                        title: l10n?.headerComponents ?? '头部组件',
                        children: [
                          MenuSwitch(
                            icon: Icons.calendar_today_rounded,
                            title: l10n?.showActivityLog ?? '显示活动记录',
                            subtitle:
                                l10n?.showNoteCreationCalendar ?? '展示笔记创建活动日历',
                            value: _showHeatmap,
                            onChanged: (value) {
                              setState(() {
                                _showHeatmap = value;
                                _hasChanges = true;
                              });
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                // 菜单项自定义：标题 + sliver 版可排序列表
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverToBoxAdapter(
                    child: _buildSectionHeader(
                      title: l10n?.menuItems ?? '菜单项',
                      subtitle: l10n?.longPressDragToReorder ?? '长按拖动可调整顺序',
                    ),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 10)),
                _buildReorderableSliver(),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 32),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildFootnote(),
                        const SizedBox(height: 28),
                        _buildResetButton(),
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

  /// 恢复默认按钮：一张中性纸片，不做成主按钮，避免误触。
  Widget _buildResetButton() {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;
    final secondary = ink.withValues(alpha: 0.62);
    return PaperSurfaceCard(
      borderRadius: 14,
      padding: EdgeInsets.zero,
      onTap: _showResetConfirmDialog,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.restore_rounded, size: 18, color: secondary),
            const SizedBox(width: 8),
            Text(
              AppLocalizationsSimple.of(context)?.restoreDefaultSettings ??
                  '恢复默认设置',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: ink.withValues(alpha: 0.82),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 显示恢复默认确认对话框
  Future<void> _showResetConfirmDialog() async {
    final l10n = AppLocalizationsSimple.of(context);
    final result = await showGlassDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n?.restoreDefaultSettings ?? '恢复默认设置'),
        content: Text(
          l10n?.confirmResetSidebar ?? '确定要恢复侧边栏的默认设置吗？\n\n这将重置所有菜单项的显示状态和排序。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n?.cancel ?? '取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('恢复默认'),
          ),
        ],
      ),
    );

    if ((result ?? false) && mounted) {
      await _resetToDefault();
    }
  }

  /// 恢复默认设置
  Future<void> _resetToDefault() async {
    final appProvider = Provider.of<AppProvider>(context, listen: false);

    // 创建默认配置
    final defaultConfig = SidebarConfig();

    // 保存配置
    await appProvider.updateConfig(
      appProvider.appConfig.copyWith(sidebarConfig: defaultConfig),
    );

    // 更新本地状态
    setState(() {
      _showHeatmap = defaultConfig.showHeatmap;
      _visibleIds = Set<String>.from(defaultConfig.visibleItems);
      _items = defaultConfig.getOrderedVisibleItems();

      // 确保所有菜单项都在列表中
      for (final menuItem in SidebarMenuItem.values) {
        if (!_items.any((item) => item.id == menuItem.id)) {
          _items.add(menuItem);
        }
      }

      _hasChanges = false;
    });

    // 显示成功提示
    if (mounted) {
      SnackBarUtils.showSuccess(
        context,
        AppLocalizationsSimple.of(context)?.defaultSettingsRestored ??
            '已恢复默认设置',
      );
    }
  }

  /// 分组标题（A-11：`_buildSection` 与 sliver 版菜单项分组共用）
  Widget _buildSectionHeader({required String title, String? subtitle}) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassSectionHeader(
          title: title,
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
        ),
        if (subtitle != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
            child: Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 12,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
          ),
      ],
    );
  }

  /// 底部脚注：说明「全部笔记」不可隐藏，别让用户白找半天开关。
  Widget _buildFootnote() {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.48);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.info_outline_rounded, size: 14, color: muted),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            AppLocalizationsSimple.of(context)?.allNotesIsDefaultHome ??
                '“全部笔记”是默认首页，无法隐藏或移动',
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 12.5,
              height: 1.45,
              color: muted,
            ),
          ),
        ),
      ],
    );
  }

  /// 构建可排序列表（A-11：sliver 版，替掉嵌套 `ReorderableListView` + `shrinkWrap`）
  Widget _buildReorderableSliver() => SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverReorderableList(
          itemCount: _items.length,
          // 拖动中的代理项被插入到 Overlay，脱离 Scaffold 的 Material 祖先，
          // 项内 ListTile 会触发 "No Material widget found"；这里补一层 Material。
          // 抬升感交给纸卡自带的投影与轻微放大，不再额外叠一层黑影。
          proxyDecorator: (child, index, animation) => Transform.scale(
            scale: 1.02,
            child: Material(color: Colors.transparent, child: child),
          ),
          onReorderItem: (oldIndex, newIndex) {
            setState(() {
              final item = _items.removeAt(oldIndex);
              _items.insert(newIndex, item);
              _hasChanges = true;
            });
          },
          itemBuilder: (context, index) {
            final item = _items[index];
            return _buildMenuItem(
              key: ValueKey(item.id),
              item: item,
              isVisible: _visibleIds.contains(item.id),
              canHide: item.canHide,
              index: index,
            );
          },
        ),
      );

  /// 构建菜单项
  Widget _buildMenuItem({
    required Key key,
    required SidebarMenuItem item,
    required bool isVisible,
    required bool canHide,
    required int index,
  }) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;
    final muted = ink.withValues(alpha: 0.42);
    final label = item.getLocalizedLabel(context);
    return Padding(
      key: key,
      padding: const EdgeInsets.only(bottom: 8),
      child: PaperSurfaceCard(
        padding: EdgeInsets.zero,
        child: ListTile(
          visualDensity: menuListDensity,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          leading: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 拖动手柄
              if (item.id != 'all_notes') // 全部笔记不可移动
                ReorderableDragStartListener(
                  index: index,
                  child: SizedBox(
                    width: 30,
                    height: 32,
                    child: Center(
                      child: Icon(
                        Icons.drag_handle_rounded,
                        size: 20,
                        color: muted,
                      ),
                    ),
                  ),
                )
              else
                const SizedBox(width: 30),
              const SizedBox(width: 6),
              GlassIconBadge(
                icon: item.icon as IconData,
                color: isVisible ? null : muted,
                size: 26,
                iconSize: 15,
              ),
            ],
          ),
          title: Text(
            label,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w500,
              color: isVisible ? ink : ink.withValues(alpha: 0.42),
            ),
          ),
          subtitle: item.id == 'all_notes'
              ? Text(
                  AppLocalizationsSimple.of(context)?.defaultHome ?? '默认首页',
                  style: TextStyle(
                    fontSize: 12,
                    color: ink.withValues(alpha: 0.52),
                  ),
                )
              : null,
          trailing: canHide
              ? CompactMenuSwitch(
                  value: isVisible,
                  onChanged: (value) {
                    // 设置菜单必须保留：挡掉后就没有别的入口能回到设置页
                    if (item.id == 'settings' && !value) {
                      SnackBarUtils.showWarning(
                        context,
                        AppLocalizationsSimple.of(context)
                                ?.profileOrSettingsRequired ??
                            '设置菜单需要保留，否则无法再进入设置页',
                      );
                      return;
                    }

                    setState(() {
                      if (value) {
                        _visibleIds.add(item.id);
                      } else {
                        _visibleIds.remove(item.id);
                      }
                      _hasChanges = true;
                    });
                  },
                )
              : Icon(Icons.lock_outline, size: 20, color: muted),
        ),
      ),
    );
  }
}
