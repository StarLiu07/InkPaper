import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/flomo_import_models.dart';
import 'package:inkpaper/services/flomo_html_parser.dart';

/// 造一条 flomo 记录。
String _memo({
  required String content,
  String time = '2025-10-27 11:22:09',
  String files = '',
}) {
  return '<div class="memo">'
      '<div class="time">$time</div>'
      '<div class="content">$content</div>'
      '$files'
      '</div>';
}

String _html(List<String> memos) => '<html><body>${memos.join()}</body></html>';

void main() {
  test('含反引号的行内代码不提取标签，正文标签照常保留', () {
    final result = FlomoHtmlParser.parse('<div class="memo">'
        '<div class="content"><p><code>#secret `x`</code> #real</p></div>'
        '</div>');
    expect(result.drafts.single.tags, ['real']);
  });

  test('含围栏的代码块不提取标签，格式标签内的真实标签保留', () {
    final result = FlomoHtmlParser.parse('<div class="memo">'
        '<div class="content"><pre><code>```\n#secret\n```</code></pre>'
        '<p><strong>#real</strong></p></div></div>');
    expect(result.drafts.single.tags, ['real']);
  });

  group('F-01 纯图片笔记', () {
    test('没有文字只有图片时仍然产出草稿', () {
      final html = _html([
        _memo(
          content: '<p><img src="file/a.jpg"></p>',
          files: '<div class="files"><img src="file/a.jpg"></div>',
        ),
      ]);

      final result = FlomoHtmlParser.parse(html);

      expect(result.drafts, hasLength(1));
      final draft = result.drafts.single;
      expect(draft.content, isEmpty);
      expect(draft.imagePaths, ['file/a.jpg']);
      expect(draft.isImageOnly, isTrue);
      expect(draft.hasImportableContent, isTrue);
    });

    test('关闭图片导入时纯图片记录计为无可导入内容并提示', () {
      final html = _html([
        _memo(content: '<p><img src="file/a.jpg"></p>'),
      ]);

      final result = FlomoHtmlParser.parse(
        html,
        options: const FlomoImportOptions(importImages: false),
      );

      expect(result.drafts, isEmpty);
      expect(result.warnings, hasLength(1));
      expect(result.warnings.single.message, contains('只有图片'));
    });

    test('图片与 .files 重复只收集一次', () {
      final html = _html([
        _memo(
          content: '<p>文字</p><p><img src="./file/a.jpg"></p>',
          files: '<div class="files"><img src="file/a.jpg">'
              '<img src="file/b.jpg"></div>',
        ),
      ]);

      final result = FlomoHtmlParser.parse(html);

      expect(result.drafts.single.imagePaths, ['./file/a.jpg', 'file/b.jpg']);
    });
  });

  group('F-02 富文本与换行', () {
    test('加粗、斜体、删除线、链接、换行都保留', () {
      final html = _html([
        _memo(
          content: '<p><strong>加粗</strong>与<em>斜体</em>与'
              '<del>删除</del>与<a href="https://example.com">链接</a></p>'
              '<p>第一行<br>第二行</p>',
        ),
      ]);

      final content = FlomoHtmlParser.parse(html).drafts.single.content;

      expect(content, contains('**加粗**'));
      expect(content, contains('*斜体*'));
      expect(content, contains('~~删除~~'));
      expect(content, contains('[链接](https://example.com)'));
      expect(content, contains('第一行  \n第二行'));
    });

    test('正文不在 p 里也能导出', () {
      final html = _html([
        _memo(
          content: '<div>直接放在 div 里的文字</div>',
        ),
        _memo(
          content: '裸文本节点',
        ),
        _memo(
          content: '<ul><li>第一项</li><li>第二项</li></ul>',
        ),
        _memo(
          content: '<blockquote>引用一句</blockquote>',
        ),
        _memo(
          content: '<pre><code class="language-dart">'
              'final a = 1;\nprint(a);</code></pre>',
        ),
      ]);

      final drafts = FlomoHtmlParser.parse(html).drafts;

      expect(drafts, hasLength(5));
      expect(drafts[0].content, '直接放在 div 里的文字');
      expect(drafts[1].content, '裸文本节点');
      expect(drafts[2].content, '- 第一项\n- 第二项');
      expect(drafts[3].content, '> 引用一句');
      expect(drafts[4].content, '```dart\nfinal a = 1;\nprint(a);\n```');
    });

    test('嵌套列表保留层级', () {
      final html = _html([
        _memo(
          content: '<ul><li>父项<ul><li>子项</li></ul></li>'
              '<li>第二项</li></ul>',
        ),
      ]);

      final content = FlomoHtmlParser.parse(html).drafts.single.content;

      expect(content, '- 父项\n  - 子项\n- 第二项');
    });

    test('HTML 实体还原', () {
      final html = _html([
        _memo(content: '<p>a &amp; b &lt;c&gt; &quot;d&quot;</p>'),
      ]);

      expect(
        FlomoHtmlParser.parse(html).drafts.single.content,
        'a & b <c> "d"',
      );
    });
  });

  group('空白折叠与代码围栏', () {
    test('行内代码里的连续空格不被折叠', () {
      final html = _html([_memo(content: '<p><code>a  b</code></p>')]);

      expect(FlomoHtmlParser.parse(html).drafts.single.content, '`a  b`');
    });

    test('行内代码夹在普通文字中间时同样保留空格', () {
      final html = _html([
        _memo(content: '<p>看这个 <code>x  =  1</code> 就行</p>'),
      ]);

      expect(
        FlomoHtmlParser.parse(html).drafts.single.content,
        '看这个 `x  =  1` 就行',
      );
    });

    test('行内代码含反引号时加长分隔符', () {
      final html = _html([
        _memo(content: '<p><code>a`b</code></p>'),
        _memo(content: '<p><code>`x`</code></p>'),
      ]);

      final drafts = FlomoHtmlParser.parse(html).drafts;

      expect(drafts[0].content, '``a`b``');
      expect(drafts[1].content, '`` `x` ``');
    });

    test('同段落里多个行内代码各自决定分隔符', () {
      final html = _html([
        _memo(content: '<p><code>a  b</code> and <code>c`d</code></p>'),
      ]);

      expect(
        FlomoHtmlParser.parse(html).drafts.single.content,
        '`a  b` and ``c`d``',
      );
    });

    test('代码块内部的连续空行保留', () {
      final html = _html([
        _memo(content: '<pre><code>a\n\n\nb</code></pre>'),
      ]);

      expect(
        FlomoHtmlParser.parse(html).drafts.single.content,
        '```\na\n\n\nb\n```',
      );
    });

    test('代码块自身含围栏时加长围栏', () {
      final html = _html([
        _memo(
          content: '<pre><code>line\n```\nfence\n```\nend</code></pre>',
        ),
      ]);

      expect(
        FlomoHtmlParser.parse(html).drafts.single.content,
        '````\nline\n```\nfence\n```\nend\n````',
      );
    });

    test('格式标记内的边界空格留在标记外', () {
      final html = _html([
        _memo(content: '<p>alpha<strong> beta </strong>gamma</p>'),
        _memo(content: '<p>alpha<em> beta </em>gamma</p>'),
        _memo(content: '<p>alpha<del> beta </del>gamma</p>'),
      ]);

      final drafts = FlomoHtmlParser.parse(html).drafts;

      expect(drafts[0].content, 'alpha **beta** gamma');
      expect(drafts[1].content, 'alpha *beta* gamma');
      expect(drafts[2].content, 'alpha ~~beta~~ gamma');
    });

    test('引用与表格里的代码保持原样', () {
      final html = _html([
        _memo(content: '<blockquote><p>引用 <code>a  b</code></p></blockquote>'),
        _memo(
          content: '<table><tr><th>列</th></tr>'
              '<tr><td><code>a|b</code></td></tr></table>',
        ),
      ]);

      final drafts = FlomoHtmlParser.parse(html).drafts;

      expect(drafts[0].content, '> 引用 `a  b`');
      expect(drafts[1].content, '| 列 |\n| --- |\n| `a\\|b` |');
    });

    test('列表项里的格式标记同样保留边界空格', () {
      final html = _html([
        _memo(content: '<ul><li>第一项 <strong>加粗</strong></li></ul>'),
      ]);

      expect(
        FlomoHtmlParser.parse(html).drafts.single.content,
        '- 第一项 **加粗**',
      );
    });
  });

  group('标签', () {
    test('中文、emoji、层级标签都能提取', () {
      final html = _html([
        _memo(content: '<p>随手记 #读书笔记 #读书/技术 #生活😀</p>'),
      ]);

      final tags = FlomoHtmlParser.parse(html).drafts.single.tags;

      expect(tags, containsAll(['读书笔记', '读书/技术', '生活😀']));
    });

    test('代码里的井号不算标签', () {
      final html = _html([
        _memo(
          content: '<p>示例 #真标签</p>'
              '<pre><code>#include &lt;stdio.h&gt;\n# 注释</code></pre>',
        ),
      ]);

      final tags = FlomoHtmlParser.parse(html).drafts.single.tags;

      expect(tags, ['真标签']);
    });

    test('关闭保留标签时正文完整且不产出标签', () {
      final html = _html([
        _memo(content: '<p>内容 #标签</p>'),
      ]);

      final draft = FlomoHtmlParser.parse(
        html,
        options: const FlomoImportOptions(preserveTags: false),
      ).drafts.single;

      expect(draft.tags, isEmpty);
      expect(draft.content, '内容 #标签');
    });
  });

  group('时间与 sourceKey', () {
    test('无法识别的时间给警告并留空', () {
      final html = _html([
        _memo(content: '<p>正文</p>', time: '昨天下午'),
      ]);

      final result = FlomoHtmlParser.parse(html);

      expect(result.drafts.single.createdAt, isNull);
      expect(
        result.warnings.single.message,
        contains('无法识别时间'),
      );
    });

    test('sourceKey 不随导入选项变化', () {
      final html = _html([
        _memo(
          content: '<p>正文 #标签 <img src="file/a.jpg"></p>',
          files: '<div class="files"><img src="file/a.jpg"></div>',
        ),
      ]);

      final keys = <String>{};
      for (final options in const [
        FlomoImportOptions(),
        FlomoImportOptions(preserveTags: false),
        FlomoImportOptions(preserveTime: false),
        FlomoImportOptions(importImages: false),
        FlomoImportOptions(
          preserveTags: false,
          preserveTime: false,
          importImages: false,
        ),
      ]) {
        final result = FlomoHtmlParser.parse(html, options: options);
        keys.add(result.drafts.single.sourceKey);
      }

      expect(keys, hasLength(1));
    });

    test('相同源记录重导得到相同 sourceKey', () {
      final html = _html([_memo(content: '<p>正文</p>')]);

      final first = FlomoHtmlParser.parse(html).drafts.single.sourceKey;
      final second = FlomoHtmlParser.parse(html).drafts.single.sourceKey;

      expect(first, second);
    });

    test('关闭保留时间不影响 sourceKey', () {
      final html = _html([_memo(content: '<p>正文</p>')]);

      final withTime = FlomoHtmlParser.parse(html).drafts.single;
      final withoutTime = FlomoHtmlParser.parse(
        html,
        options: const FlomoImportOptions(preserveTime: false),
      ).drafts.single;

      expect(withTime.createdAt, isNotNull);
      expect(withoutTime.createdAt, isNull);
      expect(withoutTime.sourceKey, withTime.sourceKey);
    });
  });

  group('异常输入', () {
    test('空 HTML 给出警告且没有草稿', () {
      final result = FlomoHtmlParser.parse('   ');

      expect(result.drafts, isEmpty);
      expect(result.warnings.single.message, contains('HTML 内容为空'));
    });

    test('没有 .memo 结构时给出警告', () {
      final result = FlomoHtmlParser.parse('<html><body>无关内容</body></html>');

      expect(result.drafts, isEmpty);
      expect(result.warnings.single.message, contains('没有找到 flomo 笔记记录'));
    });

    test('空 memo 跳过并给出带 sourceKey 的警告', () {
      final html = _html([
        _memo(content: ''),
        _memo(content: '<p>有效正文</p>'),
      ]);

      final result = FlomoHtmlParser.parse(html);

      expect(result.drafts, hasLength(1));
      expect(result.drafts.single.content, '有效正文');
      expect(result.warnings, hasLength(1));
      expect(result.warnings.single.sourceKey, isNotNull);
    });

    test('多条记录顺序稳定', () {
      final html = _html([
        _memo(content: '<p>第一条</p>'),
        _memo(content: '<p>第二条</p>'),
        _memo(content: '<p>第三条</p>'),
      ]);

      final drafts = FlomoHtmlParser.parse(html).drafts;

      expect(
        drafts.map((draft) => draft.content),
        ['第一条', '第二条', '第三条'],
      );
    });
  });
}
