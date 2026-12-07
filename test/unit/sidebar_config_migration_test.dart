import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/sidebar_config.dart';

/// 「原则与决策」工作台的侧边栏菜单项 id。
///
/// 这里故意写字面量而不是 `SidebarMenuItem.principlesDecisions.id`：迁移测试
/// 要能在菜单项还不存在时先跑出红灯，而不是编译失败。
const String _newItemId = 'principles_decisions';
const String _newItemPath = '/principles-decisions';

/// 上一版（还没有「原则与决策」）落盘的默认配置。
Map<String, dynamic> _legacyJson({
  List<String>? visibleItems,
  List<String>? itemOrder,
  bool showHeatmap = true,
}) {
  const legacyOrder = <String>[
    'all_notes',
    'image_gallery',
    'video_gallery',
    'random_review',
    'random_walk',
    'all_tags',
    'periodic_review',
    'ai_insight',
    'settings',
  ];
  return <String, dynamic>{
    'showHeatmap': showHeatmap,
    'showProfile': true,
    'visibleItems': List<String>.of(visibleItems ?? legacyOrder),
    'itemOrder': List<String>.of(itemOrder ?? legacyOrder),
  };
}

void main() {
  test('新菜单项接在「设置」前面，并且默认可见', () {
    final item = SidebarMenuItem.fromId(_newItemId);

    expect(item, isNotNull, reason: '侧边栏需要「原则与决策」这一项');
    expect(item!.path, _newItemPath);
    expect(item.canHide, isTrue);

    final config = SidebarConfig();
    expect(config.isItemVisible(_newItemId), isTrue);
    expect(
      config.itemOrder.indexOf(_newItemId),
      config.itemOrder.indexOf('settings') - 1,
      reason: '默认排序里它就排在「设置」上面',
    );
    expect(
      config.itemOrder.indexOf(_newItemId),
      config.visibleItems.indexOf(_newItemId),
      reason: '默认配置里两个列表的初始顺序保持一致',
    );
  });

  test('旧配置升级：插到「设置」前面，其余顺序原样保留', () {
    final legacy = _legacyJson(showHeatmap: false);
    final legacyOrder = List<String>.of(legacy['itemOrder']! as List<String>);
    final legacyVisible =
        List<String>.of(legacy['visibleItems']! as List<String>);

    final config = SidebarConfig.fromJson(legacy);

    expect(config.showHeatmap, isFalse, reason: '迁移不能顺手重置其它字段');
    expect(config.isItemVisible(_newItemId), isTrue, reason: '新菜单默认可见');

    // 除了新插入的一项，原有顺序一条都不能动
    expect(
      config.itemOrder.where((id) => id != _newItemId).toList(),
      legacyOrder,
    );
    expect(
      config.visibleItems.where((id) => id != _newItemId).toList(),
      legacyVisible,
    );

    final settingsIndex = config.itemOrder.indexOf('settings');
    expect(
      config.itemOrder[settingsIndex - 1],
      _newItemId,
      reason: '紧接着「设置」上面，而不是追加到末尾',
    );
    expect(
      config.visibleItems.indexOf(_newItemId),
      config.visibleItems.indexOf('settings') - 1,
    );
  });

  test('旧配置升级：自定义顺序与隐藏项都不被复活', () {
    // 用户自己拖出来的顺序：随机回顾提到最前，媒体筛选项拖到最后；
    // 「AI 洞察」和「设置」被隐藏。
    final legacy = _legacyJson(
      itemOrder: const <String>[
        'all_notes',
        'random_review',
        'random_walk',
        'all_tags',
        'periodic_review',
        'image_gallery',
        'video_gallery',
        'ai_insight',
        'settings',
      ],
      visibleItems: const <String>[
        'all_notes',
        'random_review',
        'random_walk',
        'all_tags',
        'periodic_review',
        'image_gallery',
        'video_gallery',
      ],
    );
    final legacyOrder = List<String>.of(legacy['itemOrder']! as List<String>);
    final legacyVisible =
        List<String>.of(legacy['visibleItems']! as List<String>);

    final config = SidebarConfig.fromJson(legacy);

    expect(
      config.itemOrder.where((id) => id != _newItemId).toList(),
      legacyOrder,
      reason: '用户拖出来的顺序要保留',
    );
    expect(
      config.visibleItems.where((id) => id != _newItemId).toList(),
      legacyVisible,
      reason: '可见列表的相对顺序同样要保留',
    );
    expect(
      config.itemOrder.indexOf(_newItemId),
      config.itemOrder.indexOf('settings') - 1,
    );
    expect(config.isItemVisible(_newItemId), isTrue);
    expect(config.isItemVisible('ai_insight'), isFalse, reason: '隐藏项不能复活');
    expect(config.isItemVisible('settings'), isFalse, reason: '隐藏设置不能复活');
  });

  test('已迁移配置：用户显式排序（含放在设置后 / 隐藏）原样往返', () {
    // 已经迁移过的配置：用户把「原则与决策」拖到「设置」后面并隐藏。
    final migrated = <String, dynamic>{
      'showHeatmap': true,
      'showProfile': true,
      'visibleItems': const <String>[
        'all_notes',
        'random_review',
        'settings',
        'all_tags',
      ],
      'itemOrder': const <String>[
        'all_notes',
        'random_review',
        'periodic_review',
        'ai_insight',
        'settings',
        'random_walk',
        'all_tags',
        'image_gallery',
        'video_gallery',
        'principles_decisions',
      ],
    };

    final config = SidebarConfig.fromJson(migrated);

    expect(config.itemOrder, migrated['itemOrder']);
    expect(config.visibleItems, migrated['visibleItems']);
    expect(
      config.isItemVisible(_newItemId),
      isFalse,
      reason: '用户显式隐藏过，就不能再默认打开',
    );

    final roundtrip = SidebarConfig.fromJson(config.toJson());
    expect(roundtrip.itemOrder, config.itemOrder);
    expect(roundtrip.visibleItems, config.visibleItems);
    expect(roundtrip.isItemVisible(_newItemId), isFalse);
    expect(
      roundtrip.itemOrder.indexOf(_newItemId),
      greaterThan(roundtrip.itemOrder.indexOf('settings')),
      reason: '已经迁移过的配置不再强制插回「设置」前面',
    );
  });

  test('缺失列表的旧配置也能补全新菜单项', () {
    final config = SidebarConfig.fromJson(
      const <String, dynamic>{
        'showHeatmap': true,
        'visibleItems': <String>['all_notes', 'settings'],
        'itemOrder': <String>['all_notes', 'settings'],
      },
    );

    expect(config.isItemVisible(_newItemId), isTrue);
    expect(
      config.itemOrder.indexOf(_newItemId),
      config.itemOrder.indexOf('settings') - 1,
    );
    expect(
      config.visibleItems.indexOf(_newItemId),
      config.visibleItems.indexOf('settings') - 1,
    );
  });
}
