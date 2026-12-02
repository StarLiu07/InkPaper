import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/utils/note_preview_builder.dart';
import 'package:inkpaper/utils/note_reference.dart';
import 'package:inkpaper/widgets/memo_editing_controller.dart';

void main() {
  test('站内引用用可读标签显示，编辑周围文字后仍原样保存链接', () {
    const source = '原文 [[e0ec5c18-4899-4b30-8f1a-78aaf9dac489]]'
        ' [[local-a?text=%E6%9D%A5%E6%BA%90]]';
    final controller = MemoEditingController(markdown: source);
    addTearDown(controller.dispose);
    expect(controller.text, '原文 ↗ 引用笔记 来源');
    expect(controller.toMarkdown(), source);
    controller.insertPlainText(' 已补充');
    expect(controller.toMarkdown(), '$source 已补充');
  });

  test('删除可读的引用标签后，保存结果不含隐藏的引用', () {
    final controller = MemoEditingController(markdown: '正文\n[[note-a]]');
    addTearDown(controller.dispose);
    controller.value = const TextEditingValue(text: '正文\n');
    expect(controller.toMarkdown(), '正文\n');
  });

  test('旧引用沿用生成的默认标题，改名后仍打开同一篇笔记', () {
    const source = '正文 [[memos/local-a]]';
    final controller = MemoEditingController(
      markdown: source,
      referenceTitles: const {'local-a': '旧标题'},
    );
    addTearDown(controller.dispose);
    expect(controller.text, '正文 旧标题');
    expect(controller.toMarkdown(), source);
    controller.value = const TextEditingValue(text: '正文 新标题');
    final preview = buildNotePreview(controller.toMarkdown());
    expect(preview.text, '正文 新标题');
    expect(NoteReference.targetFromHref(preview.links.single.href), 'local-a');
  });

  test('默认取首句且最多二十字，自定义标题保留特殊字符', () {
    expect(NoteReference.defaultTitle('**第一句话**。然后是第二句'), '第一句话');
    final first = '${'字' * 19}👩‍💻';
    expect(NoteReference.defaultTitle('$first 后面不显示。'), first);
    final controller = MemoEditingController();
    addTearDown(controller.dispose);
    const title = '标题 & [替换] 100%';
    controller.insertReference('local-a', title: title);
    expect(controller.text, title);
    final preview = buildNotePreview(controller.toMarkdown());
    expect(preview.text, title);
    expect(NoteReference.targetFromHref(preview.links.single.href), 'local-a');
  });

  test('加粗中的引用仍显示标题，代码中的引用保留原样', () {
    final reference =
        const NoteReference('local-a', title: '标题 ** 和 ~~').payload;
    final source = '**[[$reference]]** `[[local-a]]`';
    final controller = MemoEditingController(markdown: source);
    addTearDown(controller.dispose);
    expect(controller.text, '标题 ** 和 ~~ [[local-a]]');
    expect(controller.toMarkdown(), source);
    final preview = buildNotePreview(source);
    expect(preview.text, controller.text);
    expect(preview.links, hasLength(1));
  });

  test('只包含空白的双标记不触发越界并保留原文', () {
    const source = '**  ** 和 ~~  ~~';
    final result = MemoMarkdownEditingCodec.decode(source);
    expect(result.text, source);
    expect(result.ranges, isEmpty);
    expect(MemoMarkdownEditingCodec.encode(result.text, result.ranges), source);
  });

  test('不同种类和较短的围栏不会提前结束代码块', () {
    const source = '````md\n~~~\n```\n☐ 原文\n**保留符号**\n````\n**正文**';
    final result = MemoMarkdownEditingCodec.decode(source);
    expect(result.text, source.replaceFirst('**正文**', '正文'));
    expect(result.ranges.single.mark, MemoTextMark.bold);
    expect(MemoMarkdownEditingCodec.encode(result.text, result.ranges), source);
  });

  group('MemoEditingController', () {
    test('decodes markdown into visual text and serializes back', () {
      final controller = MemoEditingController(
        markdown: '**GTA5 Mods**\n- [ ] 下载模组\n- 列表项',
      );

      expect(controller.text, contains('GTA5 Mods'));
      expect(controller.text, contains('☐ 下载模组'));
      expect(controller.text, contains('• 列表项'));
      expect(controller.text, isNot(contains('**')));
      expect(controller.text, isNot(contains('- [ ]')));

      expect(
        controller.toMarkdown(),
        '**GTA5 Mods**\n- [ ] 下载模组\n- 列表项',
      );
    });

    test('bold toggle stores style without exposing markdown syntax', () {
      final controller = MemoEditingController(markdown: 'hello world');
      controller.selection =
          const TextSelection(baseOffset: 0, extentOffset: 5);

      controller.toggleMark(MemoTextMark.bold);

      expect(controller.text, 'hello world');
      expect(controller.text, isNot(contains('**')));
      expect(controller.toMarkdown(), '**hello** world');
    });

    test('underline toggle stores style and renders as Memos compatible html',
        () {
      final controller = MemoEditingController(markdown: 'hello world');
      controller.selection =
          const TextSelection(baseOffset: 0, extentOffset: 5);

      controller.toggleMark(MemoTextMark.underline);

      expect(controller.text, 'hello world');
      expect(controller.text, isNot(contains('<u>')));
      expect(controller.toMarkdown(), '<u>hello</u> world');
    });

    test('active underline applies to subsequently typed text', () {
      final controller = MemoEditingController();
      controller.selection = const TextSelection.collapsed(offset: 0);

      controller.toggleMark(MemoTextMark.underline);
      controller.insertPlainText('下划线文字');

      expect(controller.text, '下划线文字');
      expect(controller.toMarkdown(), '<u>下划线文字</u>');
    });

    test('keeps user authored leading, trailing, and blank lines', () {
      final controller = MemoEditingController(
        markdown: '\n  第一行\n\n第二行  \n',
      );

      expect(controller.toMarkdown(), '\n  第一行\n\n第二行  \n');
    });

    test('preserves existing heading levels when saving', () {
      final controller = MemoEditingController(
        markdown: '## 二级标题\n### 三级标题',
      );

      expect(controller.text, '二级标题\n三级标题');
      expect(controller.toMarkdown(), '## 二级标题\n### 三级标题');
    });

    test('active bold applies to subsequently typed text', () {
      final controller = MemoEditingController();
      controller.toggleMark(MemoTextMark.bold);
      controller.insertPlainText('加粗');

      expect(controller.text, '加粗');
      expect(controller.toMarkdown(), '**加粗**');
    });

    test('visual todo and list prefixes serialize to Memos markdown', () {
      final controller = MemoEditingController(
        markdown: '☐ 任务\n☑ 完成\n• 列表\n│ 引用',
      );

      expect(
        controller.toMarkdown(),
        '- [ ] 任务\n- [x] 完成\n- 列表\n> 引用',
      );
    });

    test('links keep visual label and save as markdown link', () {
      final controller = MemoEditingController(markdown: '查看');
      controller.selection =
          const TextSelection(baseOffset: 0, extentOffset: 2);

      controller.insertLink('官网', 'https://example.com');

      expect(controller.text, '官网');
      expect(controller.toMarkdown(), '[官网](https://example.com)');
    });
  });
}
