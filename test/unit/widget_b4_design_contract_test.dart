import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// B4 悬浮双层透 + T3 索引卡片设计契约。
///
/// 这一组测试把 13 款原生桌面小组件的资源约束钉死：
/// - 所有组件资源都是合法 XML，且不出现 RemoteViews 不支持的 `app:tint`；
/// - 布局 / drawable 引用的颜色、drawable、布局都有真实定义；
/// - 深色模式覆盖 B4 核心 Token；
/// - 快捷入口 2×2 使用 T3 索引卡片图标与 4 个带文字的 LinearLayout 热区；
/// - 2×2 组件尺寸声明与 4×1 细条高度符合 HyperOS 比例；
/// - 重构过的 Kotlin Provider 引用的 `R.id` / `R.drawable` / `R.layout` 全部真实存在。
const String _resRoot = 'android/app/src/main/res';
const String _kotlinRoot = 'android/app/src/main/kotlin/com/didichou/inkpaper';

class TestXmlNode {
  TestXmlNode(this.tag, this.attributes);

  final String tag;
  final Map<String, String> attributes;
  final List<TestXmlNode> children = <TestXmlNode>[];
  final StringBuffer text = StringBuffer();

  Iterable<TestXmlNode> descendants() sync* {
    for (final child in children) {
      yield child;
      yield* child.descendants();
    }
  }
}

class TestXmlException implements Exception {
  TestXmlException(this.message);

  final String message;

  @override
  String toString() => 'TestXmlException: $message';
}

String _stripXmlComments(String source) {
  return source.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
}

bool _isXmlWhitespace(String char) {
  return char == ' ' || char == '\n' || char == '\r' || char == '\t';
}

TestXmlNode parseXml(String source) {
  final text = source.startsWith('\uFEFF') ? source.substring(1) : source;
  var index = 0;
  TestXmlNode? root;
  final stack = <TestXmlNode>[];

  void ensureOutsideRootWhitespace(int start, int end) {
    for (var i = start; i < end; i++) {
      if (!_isXmlWhitespace(text[i])) {
        throw TestXmlException('根元素之外出现非法文本: ${text.substring(start, end)}');
      }
    }
  }

  String parseName(int start) {
    var current = start;
    while (current < text.length) {
      final code = text.codeUnitAt(current);
      final isNameChar = (code >= 48 && code <= 57) ||
          (code >= 65 && code <= 90) ||
          (code >= 97 && code <= 122) ||
          text[current] == '_' ||
          text[current] == ':' ||
          text[current] == '-' ||
          text[current] == '.';
      if (!isNameChar) {
        break;
      }
      current++;
    }
    if (current == start) {
      throw TestXmlException('缺少标签名，位置 $start');
    }
    return text.substring(start, current);
  }

  while (index < text.length) {
    final nextTag = text.indexOf('<', index);
    if (nextTag < 0) {
      if (stack.isNotEmpty) {
        stack.last.text.write(text.substring(index));
      } else {
        ensureOutsideRootWhitespace(index, text.length);
      }
      break;
    }
    if (stack.isNotEmpty) {
      stack.last.text.write(text.substring(index, nextTag));
    } else {
      ensureOutsideRootWhitespace(index, nextTag);
    }
    if (text.startsWith('<!--', nextTag)) {
      final end = text.indexOf('-->', nextTag + 4);
      if (end < 0) {
        throw TestXmlException('注释未闭合');
      }
      index = end + 3;
      continue;
    }
    if (text.startsWith('<?', nextTag)) {
      final end = text.indexOf('?>', nextTag + 2);
      if (end < 0) {
        throw TestXmlException('处理指令未闭合');
      }
      index = end + 2;
      continue;
    }
    if (text.startsWith('<![CDATA[', nextTag)) {
      final end = text.indexOf(']]>', nextTag + 9);
      if (end < 0) {
        throw TestXmlException('CDATA 未闭合');
      }
      if (stack.isNotEmpty) {
        stack.last.text.write(text.substring(nextTag + 9, end));
      }
      index = end + 3;
      continue;
    }
    if (text.startsWith('<!', nextTag)) {
      final end = text.indexOf('>', nextTag + 2);
      if (end < 0) {
        throw TestXmlException('声明未闭合');
      }
      index = end + 1;
      continue;
    }
    if (text.startsWith('</', nextTag)) {
      final nameStart = nextTag + 2;
      final name = parseName(nameStart);
      var cursor = nameStart + name.length;
      while (cursor < text.length && _isXmlWhitespace(text[cursor])) {
        cursor++;
      }
      if (cursor >= text.length || text[cursor] != '>') {
        throw TestXmlException('结束标签未闭合: </$name>');
      }
      if (stack.isEmpty || stack.last.tag != name) {
        throw TestXmlException('结束标签不匹配: </$name>');
      }
      stack.removeLast();
      index = cursor + 1;
      continue;
    }

    var cursor = nextTag + 1;
    final name = parseName(cursor);
    cursor += name.length;
    final attributes = <String, String>{};
    var selfClosing = false;
    while (true) {
      while (cursor < text.length && _isXmlWhitespace(text[cursor])) {
        cursor++;
      }
      if (cursor >= text.length) {
        throw TestXmlException('标签未闭合: <$name>');
      }
      if (text.startsWith('/>', cursor)) {
        selfClosing = true;
        cursor += 2;
        break;
      }
      if (text[cursor] == '>') {
        cursor++;
        break;
      }
      final attrName = parseName(cursor);
      cursor += attrName.length;
      while (cursor < text.length && _isXmlWhitespace(text[cursor])) {
        cursor++;
      }
      if (cursor >= text.length || text[cursor] != '=') {
        throw TestXmlException('属性缺少等号: $attrName');
      }
      cursor++;
      while (cursor < text.length && _isXmlWhitespace(text[cursor])) {
        cursor++;
      }
      if (cursor >= text.length ||
          (text[cursor] != '"' && text[cursor] != "'")) {
        throw TestXmlException('属性缺少引号: $attrName');
      }
      final quote = text[cursor];
      cursor++;
      final valueEnd = text.indexOf(quote, cursor);
      if (valueEnd < 0) {
        throw TestXmlException('属性引号未闭合: $attrName');
      }
      attributes[attrName] = text.substring(cursor, valueEnd);
      cursor = valueEnd + 1;
    }

    final node = TestXmlNode(name, attributes);
    if (stack.isEmpty) {
      if (root != null) {
        throw TestXmlException('存在多个根元素: $name');
      }
      root = node;
    } else {
      stack.last.children.add(node);
    }
    if (!selfClosing) {
      stack.add(node);
    }
    index = cursor;
  }

  if (stack.isNotEmpty) {
    throw TestXmlException('标签未闭合: <${stack.last.tag}>');
  }
  if (root == null) {
    throw TestXmlException('没有根元素');
  }
  return root;
}

File _file(String path) => File(path);

List<File> _xmlFilesIn(String directory, String prefix) {
  final dir = Directory('$_resRoot/$directory');
  final files = dir.listSync().whereType<File>().where((file) {
    final name = file.uri.pathSegments.last;
    return name.startsWith(prefix) && name.endsWith('.xml');
  }).toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  return files;
}

Set<String> _resourceNamesIn(String directory) {
  final dir = Directory('$_resRoot/$directory');
  if (!dir.existsSync()) {
    return <String>{};
  }
  return dir.listSync().whereType<File>().map((file) {
    final name = file.uri.pathSegments.last;
    final dot = name.indexOf('.');
    return dot < 0 ? name : name.substring(0, dot);
  }).toSet();
}

Set<String> _colorNames(String relativePath) {
  final root = parseXml(_file('$_resRoot/$relativePath').readAsStringSync());
  return root.children
      .where((node) => node.tag == 'color')
      .map((node) => node.attributes['name'])
      .whereType<String>()
      .toSet();
}

Set<String> _layoutIds() {
  final ids = <String>{};
  for (final file in _xmlFilesIn('layout', 'inkpaper_')) {
    final root = parseXml(file.readAsStringSync());
    for (final node in <TestXmlNode>[root, ...root.descendants()]) {
      final id = node.attributes['android:id'];
      if (id != null && id.startsWith('@+id/')) {
        ids.add(id.substring(5));
      } else if (id != null && id.startsWith('@id/')) {
        ids.add(id.substring(4));
      }
    }
  }
  return ids;
}

void main() {
  test('B4-01 所有组件 XML 合法且不使用 app:tint', () {
    final files = <File>[
      ..._xmlFilesIn('xml', 'inkpaper_'),
      ..._xmlFilesIn('layout', 'inkpaper_'),
      ..._xmlFilesIn('drawable', 'inkpaper_widget_'),
      ..._xmlFilesIn('drawable', 'ic_widget_'),
    ];
    expect(files, isNotEmpty);
    expect(
      files.where((file) {
        final segments = file.uri.pathSegments;
        return segments.length >= 2 &&
            segments[segments.length - 2] == 'xml' &&
            segments.last.startsWith('inkpaper_') &&
            segments.last.endsWith('_info.xml');
      }).length,
      13,
      reason: '应覆盖 13 个桌面组件 info 声明',
    );

    for (final file in files) {
      final source = file.readAsStringSync();
      expect(
        () => parseXml(source),
        returnsNormally,
        reason: '${file.path} 不是合法 XML',
      );
      expect(
        _stripXmlComments(source).contains('app:tint'),
        isFalse,
        reason: '${file.path} 含非法 app:tint，RemoteViews 只认 android:tint',
      );
    }
  });

  test('B4-02 布局与 drawable 的资源引用全部有真实定义', () {
    final colors = _colorNames('values/colors.xml');
    final drawables = _resourceNamesIn('drawable');
    final layouts = _resourceNamesIn('layout');
    final files = <File>[
      ..._xmlFilesIn('layout', 'inkpaper_'),
      ..._xmlFilesIn('drawable', 'inkpaper_widget_'),
      ..._xmlFilesIn('drawable', 'ic_widget_'),
    ];
    final refPattern = RegExp('@(color|drawable|layout)/([A-Za-z0-9_]+)');
    final missing = <String>[];

    for (final file in files) {
      final root = parseXml(file.readAsStringSync());
      for (final node in <TestXmlNode>[root, ...root.descendants()]) {
        for (final value in node.attributes.values) {
          for (final match in refPattern.allMatches(value)) {
            final kind = match.group(1)!;
            final name = match.group(2)!;
            final exists = switch (kind) {
              'color' => colors.contains(name),
              'drawable' => drawables.contains(name),
              'layout' => layouts.contains(name),
              _ => true,
            };
            if (!exists) {
              missing.add('${file.path}: @$kind/$name');
            }
          }
        }
      }
    }
    expect(missing, isEmpty, reason: '存在未定义资源引用:\n${missing.join('\n')}');
  });

  test('B4-03 values-night 完整覆盖 B4 核心 Token', () {
    final nightColors = _colorNames('values-night/colors.xml');
    const requiredTokens = <String>[
      'inkpaper_widget_shell_start',
      'inkpaper_widget_shell_end',
      'inkpaper_widget_border',
      'inkpaper_widget_rim',
      'inkpaper_widget_background',
      'inkpaper_widget_surface',
      'inkpaper_widget_surface_border',
      'inkpaper_widget_panel_bg',
      'inkpaper_widget_pill_bg',
      'inkpaper_widget_circle_bg',
      'inkpaper_widget_primary_start',
      'inkpaper_widget_primary_end',
      'inkpaper_widget_primary_fg',
      'inkpaper_widget_primary_sub',
      'inkpaper_widget_text',
      'inkpaper_widget_muted',
      'inkpaper_widget_brand',
      'inkpaper_widget_accent',
      'inkpaper_widget_checkbox_border',
      'inkpaper_widget_todo_done',
    ];
    for (final token in requiredTokens) {
      expect(
        nightColors.contains(token),
        isTrue,
        reason: 'values-night/colors.xml 缺少深色 Token: $token',
      );
    }

    final lightColors = _colorNames('values/colors.xml');
    for (final token in <String>[
      ...requiredTokens,
      'inkpaper_widget_glass_tint',
      'inkpaper_widget_glass_highlight_start',
      'inkpaper_widget_glass_highlight_end',
      'inkpaper_widget_glass_border',
      'inkpaper_widget_glass_tint_night',
      'inkpaper_widget_glass_highlight_start_night',
      'inkpaper_widget_glass_highlight_end_night',
      'inkpaper_widget_glass_border_night',
    ]) {
      expect(
        lightColors.contains(token),
        isTrue,
        reason: 'values/colors.xml 缺少 Token: $token',
      );
    }
  });

  test('B4-04 快捷入口 2×2 使用 T3 索引卡片与 4 个带文字热区', () {
    final file = _file('$_resRoot/layout/inkpaper_quick_entry_widget.xml');
    final source = file.readAsStringSync();
    expect(source.contains('@drawable/ic_widget_card'), isTrue);
    expect(source.contains('ic_widget_tag'), isFalse);

    final root = parseXml(source);
    final byId = <String, TestXmlNode>{};
    for (final node in root.descendants()) {
      final id = node.attributes['android:id'];
      if (id != null && id.startsWith('@+id/')) {
        byId[id.substring(5)] = node;
      }
    }

    const hotspots = <String>[
      'inkpaper_widget_entry_compose',
      'inkpaper_widget_entry_review',
      'inkpaper_widget_entry_tag_1',
      'inkpaper_widget_entry_tag_2',
    ];
    for (final id in hotspots) {
      final node = byId[id];
      expect(node, isNotNull, reason: '缺少热区 $id');
      expect(node!.tag, 'LinearLayout', reason: '$id 必须是 LinearLayout 热区');
      final textViews =
          node.descendants().where((child) => child.tag == 'TextView').toList();
      expect(textViews, isNotEmpty, reason: '$id 缺少文字标签');
      final imageViews = node
          .descendants()
          .where((child) => child.tag == 'ImageView')
          .toList();
      expect(imageViews, isNotEmpty, reason: '$id 缺少矢量图标');
      for (final icon in imageViews) {
        expect(icon.attributes['android:layout_width'], '18dp');
        expect(icon.attributes['android:layout_height'], '18dp');
      }
    }
    expect(byId.containsKey('inkpaper_widget_entry_tag_1_label'), isTrue);
    expect(byId.containsKey('inkpaper_widget_entry_tag_2_label'), isTrue);
    expect(byId.containsKey('inkpaper_widget_entry_tag_1_icon'), isTrue);
    expect(byId.containsKey('inkpaper_widget_entry_tag_2_icon'), isTrue);
  });

  test('B4-05 2×2 组件尺寸声明与 4×1 细条高度符合 HyperOS 比例', () {
    final infoFiles = _xmlFilesIn('xml', 'inkpaper_').where((file) {
      return file.uri.pathSegments.last.endsWith('_info.xml');
    }).toList();
    var squareCount = 0;
    for (final file in infoFiles) {
      final root = parseXml(file.readAsStringSync());
      final name = file.uri.pathSegments.last;
      final targetWidth = root.attributes['android:targetCellWidth'];
      final targetHeight = root.attributes['android:targetCellHeight'];
      if (targetWidth == '2' && targetHeight == '2') {
        squareCount++;
        expect(root.attributes['android:minWidth'], '110dp', reason: name);
        expect(root.attributes['android:minHeight'], '100dp', reason: name);
        expect(
          root.attributes['android:minResizeWidth'],
          '110dp',
          reason: name,
        );
        expect(
          root.attributes['android:minResizeHeight'],
          '100dp',
          reason: name,
        );
      }
      if (name == 'inkpaper_quick_record_bar_widget_info.xml') {
        expect(targetWidth, '4');
        expect(targetHeight, '1');
        expect(root.attributes['android:minHeight'], '40dp');
      }
    }
    expect(squareCount, greaterThanOrEqualTo(5));
  });

  test('B4-06 Kotlin Provider 引用的资源全部存在', () {
    final layoutIds = _layoutIds();
    final drawables = _resourceNamesIn('drawable');
    final layouts = _resourceNamesIn('layout');
    final providerFiles = <String>[
      'InkPaperQuickEntryWidgetProvider.kt',
      'InkPaperQuickRecordWidgetProvider.kt',
      'InkPaperStatsWidgetProvider.kt',
      'InkPaperPinnedWidgetProvider.kt',
    ];
    final missing = <String>[];
    final refPattern = RegExp(r'R\.(id|drawable|layout)\.([A-Za-z0-9_]+)');
    for (final provider in providerFiles) {
      final source = _file('$_kotlinRoot/$provider').readAsStringSync();
      for (final match in refPattern.allMatches(source)) {
        final kind = match.group(1)!;
        final name = match.group(2)!;
        final exists = switch (kind) {
          'id' => layoutIds.contains(name),
          'drawable' => drawables.contains(name),
          'layout' => layouts.contains(name),
          _ => false,
        };
        if (!exists) {
          missing.add('$provider: R.$kind.$name');
        }
      }
    }
    expect(
      missing,
      isEmpty,
      reason: 'Provider 引用了不存在的资源:\n${missing.join('\n')}',
    );
  });

  test('B4-08 置顶组件两档布局均含可滚动列表与待办标题/进度', () {
    for (final name in <String>[
      'inkpaper_pinned_widget_large.xml',
      'inkpaper_pinned_widget_compact.xml',
    ]) {
      final root = parseXml(_file('$_resRoot/layout/$name').readAsStringSync());
      final nodes = <TestXmlNode>[root, ...root.descendants()].toList();
      final byId = <String, TestXmlNode>{};
      for (final node in nodes) {
        final id = node.attributes['android:id'];
        if (id != null && id.startsWith('@+id/')) {
          byId[id.substring(5)] = node;
        }
      }
      expect(
        byId['inkpaper_widget_pinned_list'],
        isNotNull,
        reason: '$name 缺少置顶列表 ListView',
      );
      expect(
        byId['inkpaper_widget_pinned_list']!.tag,
        'ListView',
        reason: '$name 的置顶列表必须是 ListView',
      );
      expect(
        byId['inkpaper_widget_pinned_title'],
        isNotNull,
        reason: '$name 缺少待办标题视图',
      );
      expect(
        byId['inkpaper_widget_pinned_progress'],
        isNotNull,
        reason: '$name 缺少待办进度视图',
      );
    }
  });

  test('B4-09 AndroidManifest 注册置顶列表的 RemoteViewsService', () {
    final root = parseXml(
      _file('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
    );
    final services =
        root.descendants().where((node) => node.tag == 'service').where((node) {
      final name = node.attributes['android:name'] ?? '';
      return name.endsWith('InkPaperPinnedListService');
    }).toList();
    expect(services, hasLength(1));
    final service = services.single;
    expect(
      service.attributes['android:permission'],
      'android.permission.BIND_REMOTEVIEWS',
    );
    expect(service.attributes['android:exported'], 'false');
  });

  test('B4-10 置顶待办行布局与私有切换广播接收器契约', () {
    final layouts = _resourceNamesIn('layout');
    const rowLayouts = <String, List<String>>{
      'inkpaper_widget_pinned_todo_row_large': <String>[
        '@drawable/ic_widget_checkbox_unchecked',
        '@color/inkpaper_widget_text',
      ],
      'inkpaper_widget_pinned_todo_row_compact': <String>[
        '@drawable/ic_widget_checkbox_unchecked',
        '@color/inkpaper_widget_text',
      ],
      'inkpaper_widget_pinned_todo_done_row_large': <String>[
        '@drawable/ic_widget_checkbox_checked',
        '@color/inkpaper_widget_todo_done',
      ],
      'inkpaper_widget_pinned_todo_done_row_compact': <String>[
        '@drawable/ic_widget_checkbox_checked',
        '@color/inkpaper_widget_todo_done',
      ],
      'inkpaper_widget_pinned_text_row_large': <String>[
        '@color/inkpaper_widget_text',
      ],
      'inkpaper_widget_pinned_text_row_compact': <String>[
        '@color/inkpaper_widget_text',
      ],
    };
    for (final entry in rowLayouts.entries) {
      final name = entry.key;
      expect(layouts.contains(name), isTrue, reason: '缺少行布局 $name');
      final source = _file('$_resRoot/layout/$name.xml').readAsStringSync();
      for (final token in entry.value) {
        expect(
          source.contains(token),
          isTrue,
          reason: '$name.xml 缺少资源引用 $token',
        );
      }
      final root = parseXml(source);
      expect(
        root.attributes['android:id'],
        '@+id/inkpaper_widget_pinned_row',
        reason: '$name.xml 根容器缺少行点击 id',
      );
      final rowText = root
          .descendants()
          .where(
            (node) =>
                node.attributes['android:id'] ==
                '@+id/inkpaper_widget_pinned_row_text',
          )
          .toList();
      expect(rowText, hasLength(1), reason: '$name.xml 缺少行文本视图');
    }

    final manifest = parseXml(
      _file('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
    );
    final toggleReceivers = manifest
        .descendants()
        .where((node) => node.tag == 'receiver')
        .where((node) {
      final name = node.attributes['android:name'] ?? '';
      return name == '.InkPaperPinnedTodoToggleReceiver' ||
          name.endsWith('.InkPaperPinnedTodoToggleReceiver');
    }).toList();
    expect(
      toggleReceivers,
      hasLength(1),
      reason: 'AndroidManifest 缺少私有待办切换广播接收器',
    );
    expect(
      toggleReceivers.single.attributes['android:exported'],
      'false',
      reason: '待办切换广播接收器必须不对外导出',
    );
  });

  test('B4-07 4×1 细条不使用低实度玻璃覆盖高实度胶囊', () {
    final layoutSource =
        _file('$_resRoot/layout/inkpaper_quick_record_bar_widget.xml')
            .readAsStringSync();
    final layoutRoot = parseXml(layoutSource);
    final glassNodes = <TestXmlNode>[
      layoutRoot,
      ...layoutRoot.descendants(),
    ].where((node) {
      final id = node.attributes['android:id'];
      return id == '@+id/inkpaper_widget_glass' ||
          id == '@id/inkpaper_widget_glass';
    }).toList();
    expect(
      glassNodes,
      isEmpty,
      reason: '4×1 细条不应保留 inkpaper_widget_glass 位图层',
    );
    expect(layoutRoot.tag, 'FrameLayout');
    expect(
      layoutRoot.attributes['android:id'],
      '@+id/inkpaper_widget_glass_root',
    );
    expect(
      layoutRoot.attributes['android:background'],
      '@drawable/inkpaper_widget_bar_bg',
    );

    final providerSource =
        _file('$_kotlinRoot/InkPaperQuickEntryWidgetProvider.kt')
            .readAsStringSync();
    final barClassIndex = providerSource.indexOf(
      'class InkPaperQuickRecordBarWidgetProvider',
    );
    expect(
      barClassIndex,
      greaterThanOrEqualTo(0),
      reason: '缺少 InkPaperQuickRecordBarWidgetProvider',
    );
    final barClassSource = providerSource.substring(barClassIndex);
    expect(
      barClassSource.contains('applyGlassBackground'),
      isFalse,
      reason: '4×1 细条不应调用 applyGlassBackground 覆盖高实度背景',
    );
  });
}
