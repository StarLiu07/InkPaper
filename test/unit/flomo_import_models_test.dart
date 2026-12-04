import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/flomo_import_models.dart';

/// FLOMO-01 共享契约的可编译用例。
///
/// 这里只验证「结构语义」——默认值、不可变、相等性、sourceKey 的稳定性。
/// 解析行为本身在 flomo_html_parser_test.dart 里验证。
void main() {
  group('FlomoImportOptions', () {
    test('默认三个开关都打开', () {
      const options = FlomoImportOptions();
      expect(options.preserveTags, isTrue);
      expect(options.preserveTime, isTrue);
      expect(options.importImages, isTrue);
    });

    test('copyWith 只改传入的字段且值相等', () {
      const options = FlomoImportOptions();
      final changed = options.copyWith(importImages: false);
      expect(changed.importImages, isFalse);
      expect(changed.preserveTags, isTrue);
      expect(changed.preserveTime, isTrue);
      expect(changed, const FlomoImportOptions(importImages: false));
      expect(
        changed.hashCode,
        const FlomoImportOptions(importImages: false).hashCode,
      );
      expect(changed == options, isFalse);
    });
  });

  group('FlomoImportDraft', () {
    test('列表字段不可变', () {
      final draft = FlomoImportDraft(
        sourceKey: 'k1',
        content: '正文',
        tags: <String>['读书'],
        imagePaths: <String>['file/a.jpg'],
      );
      expect(() => draft.tags.add('x'), throwsUnsupportedError);
      expect(() => draft.imagePaths.add('y'), throwsUnsupportedError);
    });

    test('hasImportableContent 与 isImageOnly 的口径', () {
      final textOnly = FlomoImportDraft(sourceKey: 'k1', content: '有正文');
      expect(textOnly.hasImportableContent, isTrue);
      expect(textOnly.isImageOnly, isFalse);

      final imageOnly = FlomoImportDraft(
        sourceKey: 'k2',
        content: '   ',
        imagePaths: const <String>['file/a.jpg'],
      );
      expect(imageOnly.hasImportableContent, isTrue);
      expect(imageOnly.isImageOnly, isTrue);

      final empty = FlomoImportDraft(sourceKey: 'k3', content: '  ');
      expect(empty.hasImportableContent, isFalse);
      expect(empty.isImageOnly, isFalse);
    });

    test('相等性按全部字段比较', () {
      final a = FlomoImportDraft(
        sourceKey: 'k1',
        content: '正文',
        tags: const <String>['读书'],
        createdAt: DateTime(2025, 10, 27, 11, 22, 9),
        imagePaths: const <String>['file/a.jpg'],
      );
      final b = FlomoImportDraft(
        sourceKey: 'k1',
        content: '正文',
        tags: const <String>['读书'],
        createdAt: DateTime(2025, 10, 27, 11, 22, 9),
        imagePaths: const <String>['file/a.jpg'],
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a == b.copyWithContentForTest('另一段'), isFalse);
    });
  });

  group('FlomoImportDraft.buildSourceKey', () {
    test('相同原始输入产生相同 key', () {
      final first = FlomoImportDraft.buildSourceKey(
        rawContent: '今天读完了一本书',
        rawTime: '2025-10-27 11:22:09',
        attachments: const <String>['file/a.jpg', 'file/b.jpg'],
      );
      final second = FlomoImportDraft.buildSourceKey(
        rawContent: '今天读完了一本书',
        rawTime: '2025-10-27 11:22:09',
        attachments: const <String>['file/a.jpg', 'file/b.jpg'],
      );
      expect(first, second);
      expect(first, hasLength(64));
    });

    test('正文、时间或附件任一不同都会换 key', () {
      final base = FlomoImportDraft.buildSourceKey(
        rawContent: '正文',
        rawTime: '2025-10-27 11:22:09',
        attachments: const <String>['file/a.jpg'],
      );
      expect(
        FlomoImportDraft.buildSourceKey(
          rawContent: '正文改',
          rawTime: '2025-10-27 11:22:09',
          attachments: const <String>['file/a.jpg'],
        ),
        isNot(base),
      );
      expect(
        FlomoImportDraft.buildSourceKey(
          rawContent: '正文',
          rawTime: '2025-10-28 11:22:09',
          attachments: const <String>['file/a.jpg'],
        ),
        isNot(base),
      );
      expect(
        FlomoImportDraft.buildSourceKey(
          rawContent: '正文',
          rawTime: '2025-10-27 11:22:09',
          attachments: const <String>['file/b.jpg'],
        ),
        isNot(base),
      );
    });

    test('分隔符不会被正文内容伪造出同 key', () {
      final joined = FlomoImportDraft.buildSourceKey(
        rawContent: 'A\u0001B',
        rawTime: '',
      );
      final split = FlomoImportDraft.buildSourceKey(
        rawContent: 'A',
        rawTime: 'B',
      );
      expect(joined, isNot(split));
    });
  });

  group('FlomoParseResult', () {
    test('默认空结果且列表不可变', () {
      final result = FlomoParseResult();
      expect(result.isEmpty, isTrue);
      expect(result.drafts, isEmpty);
      expect(result.warnings, isEmpty);
      expect(
        () => result.warnings.add(const FlomoImportIssue('x')),
        throwsUnsupportedError,
      );
    });

    test('警告可以挂到具体 sourceKey', () {
      const issue = FlomoImportIssue('图片缺失', sourceKey: 'k1');
      expect(issue.sourceKey, 'k1');
      expect(const FlomoImportIssue('无法识别'), isNot(issue));
    });
  });

  group('FlomoImportPlan', () {
    test('duplicateFor 按 sourceKey 取候选', () {
      final plan = FlomoImportPlan(
        planId: 'p1',
        drafts: <FlomoImportDraft>[
          FlomoImportDraft(sourceKey: 'k1', content: '正文'),
        ],
        duplicates: const <FlomoDuplicateCandidate>[
          FlomoDuplicateCandidate(
            sourceKey: 'k1',
            existingNoteId: 'n1',
            kind: FlomoDuplicateKind.exact,
          ),
        ],
        htmlPath: '/tmp/flomo/export.html',
      );
      expect(plan.duplicateFor('k1')?.existingNoteId, 'n1');
      expect(plan.duplicateFor('k2'), isNull);
      expect(plan.isEmpty, isFalse);
      expect(plan.htmlPath, '/tmp/flomo/export.html');
      expect(plan.options, const FlomoImportOptions());
    });

    test('相等性包含 planId、选项与源路径', () {
      final a = FlomoImportPlan(planId: 'p1', htmlPath: '/tmp/a.html');
      final b = FlomoImportPlan(planId: 'p1', htmlPath: '/tmp/a.html');
      expect(a, b);
      expect(
        a == FlomoImportPlan(planId: 'p2', htmlPath: '/tmp/a.html'),
        isFalse,
      );
      expect(
        a ==
            FlomoImportPlan(
              planId: 'p1',
              htmlPath: '/tmp/a.html',
              options: const FlomoImportOptions(importImages: false),
            ),
        isFalse,
      );
    });
  });

  group('FlomoImportSummary', () {
    test('hasNoChanges 只认导入与失败', () {
      expect(
        FlomoImportSummary(
          outcome: FlomoImportOutcome.completed,
          skippedDuplicates: 3,
        ).hasNoChanges,
        isTrue,
      );
      expect(
        FlomoImportSummary(
          outcome: FlomoImportOutcome.completed,
          importedNotes: 1,
        ).hasNoChanges,
        isFalse,
      );
      expect(
        FlomoImportSummary.failed(
          warnings: const <FlomoImportIssue>[
            FlomoImportIssue('写入失败', sourceKey: 'k1'),
          ],
        ).outcome,
        FlomoImportOutcome.failed,
      );
    });

    test('计数与警告都参与相等性', () {
      final a = FlomoImportSummary(
        outcome: FlomoImportOutcome.partial,
        importedNotes: 2,
        failedNotes: 1,
        missingImages: 1,
      );
      final b = FlomoImportSummary(
        outcome: FlomoImportOutcome.partial,
        importedNotes: 2,
        failedNotes: 1,
        missingImages: 1,
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a == (b.copyWithMissingImagesForTest(2)), isFalse);
    });
  });
}

/// 只用于相等性断言的辅助扩展，避免在主模型里暴露测试专用构造。
extension on FlomoImportDraft {
  FlomoImportDraft copyWithContentForTest(String next) => FlomoImportDraft(
        sourceKey: sourceKey,
        content: next,
        tags: tags,
        createdAt: createdAt,
        imagePaths: imagePaths,
      );
}

extension on FlomoImportSummary {
  FlomoImportSummary copyWithMissingImagesForTest(int next) =>
      FlomoImportSummary(
        outcome: outcome,
        importedNotes: importedNotes,
        skippedDuplicates: skippedDuplicates,
        failedNotes: failedNotes,
        savedImages: savedImages,
        missingImages: next,
        warnings: warnings,
      );
}
