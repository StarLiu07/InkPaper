// ============================================================
// 第一档测试 · TagUtils（tag_utils.dart）
// ============================================================

import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/utils/tag_utils.dart';

void main() {
  group('extractTagsFromContent', () {
    test('TAG-01 基础标签提取', () {
      final tags = extractTagsFromContent('今天学 #Flutter 真好玩');
      expect(tags, contains('Flutter'));
    });

    test('TAG-02 多个标签全部提取', () {
      final tags = extractTagsFromContent('笔记 #工作 #生活 #2024');
      expect(tags.length, 3);
      expect(tags, containsAll(['工作', '生活', '2024']));
    });

    test('TAG-03 URL 中的 # 不被提取', () {
      final tags =
          extractTagsFromContent('https://example.com/page#anchor 是一个链接');
      expect(tags, isEmpty);
    });

    test('TAG-04 URL 内 # 和文本标签共存时正确区分', () {
      final tags =
          extractTagsFromContent('看链接 https://example.com#section 和标签 #笔记');
      expect(tags, contains('笔记'));
      expect(tags, isNot(contains('section')));
    });

    test('TAG-05 ## Markdown 标题不被提取', () {
      final tags = extractTagsFromContent('## 这是标题\n#这是标签');
      expect(tags, contains('这是标签'));
      // 不应包含 "这是标题" 或空字符串
      expect(tags, isNot(contains('这是标题')));
    });

    test('TAG-06 标签紧跟换行符也能识别', () {
      final tags = extractTagsFromContent('#Flutter\n#Dart');
      expect(tags, containsAll(['Flutter', 'Dart']));
    });

    test('TAG-07 空内容返回空列表', () {
      expect(extractTagsFromContent(''), isEmpty);
    });

    test('TAG-08 标签以字母开头正确提取', () {
      final tags = extractTagsFromContent('记录 #work #life');
      expect(tags, containsAll(['work', 'life']));
    });
  });

  group('isTagInUrl', () {
    test('TAG-09 标签在 URL 内返回 true', () {
      const line = 'https://example.com/page#anchor';
      // anchor 的 # 在 url 范围内
      final hashIdx = line.indexOf('#');
      final result = isTagInUrl(line, hashIdx, line.length);
      expect(result, isTrue);
    });

    test('TAG-10 标签不在 URL 内返回 false', () {
      const line = '查看 https://example.com 和标签 #笔记';
      final tagIdx = line.indexOf('#笔记');
      final result = isTagInUrl(line, tagIdx, tagIdx + 3);
      expect(result, isFalse);
    });
  });

  group('extractTrailingTags', () {
    test('TRL-01 单行单标签：行被抽走，正文保留', () {
      final split = extractTrailingTags('今天读到一段好文字\n#读书');
      expect(split.bodyContent, '今天读到一段好文字');
      expect(split.trailingTags, ['读书']);
    });

    test('TRL-02 单行多标签：按从左到右收集', () {
      final split = extractTrailingTags('读完了\n#读书 #Flutter #2024');
      expect(split.bodyContent, '读完了');
      expect(split.trailingTags, ['读书', 'Flutter', '2024']);
    });

    test('TRL-03 多行末尾标签：从上到下收集，并收掉上方空行', () {
      final split = extractTrailingTags('正文\n\n#工作\n#产品');
      expect(split.bodyContent, '正文');
      expect(split.trailingTags, ['工作', '产品']);
    });

    test('TRL-04 层级标签整条保留（含 /）', () {
      final split = extractTrailingTags('记一笔\n#AI/产品');
      expect(split.bodyContent, '记一笔');
      expect(split.trailingTags, ['AI/产品']);
    });

    test('TRL-05 重复标签按首次出现去重保序', () {
      final split = extractTrailingTags('#读书\n#读书 #生活\n#生活');
      expect(split.bodyContent, '');
      expect(split.trailingTags, ['读书', '生活']);
    });

    test('TRL-06 标签行下方有纯图片行：图片行留在正文里', () {
      final split = extractTrailingTags('正文\n#读书\n![图](file:///a.png)');
      expect(split.trailingTags, ['读书']);
      expect(split.bodyContent, '正文\n![图](file:///a.png)');
    });

    test('TRL-07 标签行上方有图片行：只抽标签行', () {
      final split = extractTrailingTags('正文\n![图](file:///a.png)\n#读书');
      expect(split.trailingTags, ['读书']);
      expect(split.bodyContent, '正文\n![图](file:///a.png)');
    });

    test('TRL-08 混合行不提取，原位保留', () {
      const content = '今天在 #读书 记笔记';
      final split = extractTrailingTags(content);
      expect(split.bodyContent, content);
      expect(split.trailingTags, isEmpty);
    });

    test('TRL-09 标签后面还接着文字时不提取', () {
      const content = '#微信读书 #权力巅峰 1+2全本';
      final split = extractTrailingTags(content);
      expect(split.bodyContent, content);
      expect(split.trailingTags, isEmpty);
    });

    test('TRL-10 整条笔记都是纯标签行', () {
      final split = extractTrailingTags('#闪念 #待整理');
      expect(split.bodyContent, '');
      expect(split.trailingTags, ['闪念', '待整理']);
    });

    test('TRL-11 URL 里的 #anchor 不当标签', () {
      const content = '看这个 https://example.com/page#anchor';
      final split = extractTrailingTags(content);
      expect(split.bodyContent, content);
      expect(split.trailingTags, isEmpty);
    });

    test('TRL-12 Markdown 标题行不提取', () {
      const content = '正文\n\n## 标题';
      final split = extractTrailingTags(content);
      expect(split.bodyContent, content);
      expect(split.trailingTags, isEmpty);
    });

    test('TRL-13 未闭合代码围栏内不提取', () {
      const content = '示例：\n```dart\n# 这是注释';
      final split = extractTrailingTags(content);
      expect(split.bodyContent, content);
      expect(split.trailingTags, isEmpty);
    });

    test('TRL-14 已闭合代码围栏之后的标签照常提取', () {
      final split = extractTrailingTags('```dart\ncode\n```\n#标签');
      expect(split.bodyContent, '```dart\ncode\n```');
      expect(split.trailingTags, ['标签']);
    });

    test('TRL-15 空内容与纯正文不改动', () {
      final empty = extractTrailingTags('');
      expect(empty.bodyContent, '');
      expect(empty.trailingTags, isEmpty);

      const plain = '只有正文';
      final unchanged = extractTrailingTags(plain);
      expect(unchanged.bodyContent, plain);
      expect(unchanged.trailingTags, isEmpty);
    });

    test('TRL-16 末尾只有空行时照常提取标签', () {
      final split = extractTrailingTags('正文\n#读书\n\n');
      expect(split.trailingTags, ['读书']);
      expect(split.bodyContent.trim(), '正文');
    });
  });
}
