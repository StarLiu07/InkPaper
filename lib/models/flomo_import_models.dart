import 'dart:convert';

import 'package:crypto/crypto.dart';

/// flomo 导入的共享数据契约（FLOMO-01 / FLOMO-02 / FLOMO-03 三方共用）。
///
/// 这个文件刻意保持纯 Dart：不 import Flutter，也不碰数据库和文件系统。解析器
/// （A）只负责把 HTML 变成 [FlomoImportDraft]，持久化服务（B）负责查重、附件和
/// 落库，页面（C）负责选项、决策和结果展示。三者之间只通过这里的类型通信，
/// 避免各自再定义一套同名但语义不同的结构。
///
/// 对应计划文档里的契约：
/// - 导入选项：[FlomoImportOptions]
/// - 单条解析结果：[FlomoImportDraft]（正文 Markdown + 标签 + 时间 + 附件引用）
/// - 解析结果与警告：[FlomoParseResult]、[FlomoImportIssue]
/// - 查重：[FlomoDuplicateKind]、[FlomoDuplicateCandidate]
/// - 导入计划与结果：[FlomoImportPlan]、[FlomoImportOutcome]、[FlomoImportSummary]

/// 导入选项。
///
/// 三个开关只影响「产出什么」，不影响 [FlomoImportDraft.sourceKey] —— 同一个
/// 源记录在任意选项组合下都必须算出同一个 key，否则改一下开关再导一次就会被
/// 当成新笔记。
class FlomoImportOptions {
  const FlomoImportOptions({
    this.preserveTags = true,
    this.preserveTime = true,
    this.importImages = true,
  });

  /// 是否从正文提取标签并写入 `tags`。
  ///
  /// 关闭时正文保持完整（包括 `#标签` 原文），只是不再单独提取。
  final bool preserveTags;

  /// 是否沿用 HTML 里的原始创建时间。
  ///
  /// 关闭时 [FlomoImportDraft.createdAt] 为空，由调用方决定落库时间。
  final bool preserveTime;

  /// 是否收集并导入图片。
  ///
  /// 关闭时 [FlomoImportDraft.imagePaths] 为空；纯图片记录会变成「没有可导入
  /// 内容」，解析器据此给出警告，而不是悄悄产出一条空笔记。
  final bool importImages;

  FlomoImportOptions copyWith({
    bool? preserveTags,
    bool? preserveTime,
    bool? importImages,
  }) {
    return FlomoImportOptions(
      preserveTags: preserveTags ?? this.preserveTags,
      preserveTime: preserveTime ?? this.preserveTime,
      importImages: importImages ?? this.importImages,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is FlomoImportOptions &&
        other.preserveTags == preserveTags &&
        other.preserveTime == preserveTime &&
        other.importImages == importImages;
  }

  @override
  int get hashCode => Object.hash(preserveTags, preserveTime, importImages);

  @override
  String toString() => 'FlomoImportOptions(preserveTags: $preserveTags, '
      'preserveTime: $preserveTime, importImages: $importImages)';
}

/// 一条解析出来的待导入笔记。
///
/// [content] 是 Markdown 正文，保留段落、换行、加粗、斜体、删除线、链接、
/// 列表、引用和代码块等表达。
///
/// **图片不在正文里。** 解析器把 HTML 里的 `img` 全部剔除，只把原始引用收集
/// 到 [imagePaths]；正文里不会出现 `![图片](路径)`，也不会出现源 HTML 的
/// 相对路径。原因有两个：解析阶段还不知道图片最终落在哪里（取决于 HTML 所在
/// 目录和导入目录），而且正文内图片与 `.files` 附件可能是同一张，先内联就会
/// 重复插入。
///
/// 持久化层（B/C）必须按下面的顺序处理：
/// 1. 按 [imagePaths] 的原样写法，相对**实际 HTML 文件所在目录**解析真实文件；
/// 2. 复制到笔记图片目录后，用新的相对路径把 `![图片](新路径)` 追加到正文末尾，
///    复制失败或文件缺失的引用跳过并在导入摘要里计为缺失；
/// 3. 同一条记录的 [imagePaths] 已按规范化路径去重，直接遍历即可，不要再按
///    文件名二次判断，否则正文内图片与 `.files` 的重复项会被插两次。
///
/// 关闭图片导入（[FlomoImportOptions.importImages] 为 false）时 [imagePaths]
/// 为空，正文也保持不含图片。
class FlomoImportDraft {
  FlomoImportDraft({
    required this.sourceKey,
    required this.content,
    List<String> tags = const <String>[],
    this.createdAt,
    List<String> imagePaths = const <String>[],
  })  : tags = List<String>.unmodifiable(tags),
        imagePaths = List<String>.unmodifiable(imagePaths);

  /// 源记录指纹，跨选项、跨重导稳定。
  ///
  /// 用原始 HTML 里的正文、原始时间文本和附件引用算出，不用「导入后的正文」，
  /// 也不用「复制后的图片路径」—— 后者会随导入目录和选项变化。
  final String sourceKey;

  /// Markdown 正文，不含任何图片 Markdown。
  ///
  /// 纯图片记录这里是空串，图片引用只看 [imagePaths]；判断能否导入请用
  /// [hasImportableContent]，不要只看正文是否为空。
  final String content;

  /// 从正文提取的标签（不含 `#`）。
  final List<String> tags;

  /// 原始创建时间；选项关闭或时间无效时为 null。
  final DateTime? createdAt;

  /// 相对源 HTML 的附件引用，保持 HTML 里的原始写法（含子目录与 URL 转义）。
  ///
  /// 正文里的 `img` 和 `.files` 里的附件按规范化路径合并去重，顺序是「先正文、
  /// 后附件」，同一条记录不会重复出现同一个文件。
  ///
  /// 解析器不解析真实文件位置，也不复制文件；由持久化层按实际 HTML 所在目录
  /// 解析，避免「递归找到子目录 HTML 却相对根目录找图」。复制成功后如何写回
  /// 正文，见类注释里的三步说明。
  final List<String> imagePaths;

  /// 是否还有可导入的内容。
  ///
  /// 纯图片记录在关闭图片导入后为 false —— 这类记录必须给出警告，不能产出一条
  /// 空笔记。
  bool get hasImportableContent =>
      content.trim().isNotEmpty || imagePaths.isNotEmpty;

  /// 正文为空、只有图片的记录。
  bool get isImageOnly => content.trim().isEmpty && imagePaths.isNotEmpty;

  /// 计算源指纹。
  ///
  /// 输入是「原始」数据：HTML 里的正文文本、原始时间字符串、附件引用。相同源
  /// 记录无论导入选项怎么变、图片被复制到哪里，结果都相同；不同记录即使正文
  /// 一样，只要时间或附件不同也会区分开。
  static String buildSourceKey({
    required String rawContent,
    String? rawTime,
    Iterable<String> attachments = const <String>[],
  }) {
    final parts = <String>[
      rawContent.trim(),
      (rawTime ?? '').trim(),
      ...attachments.map((attachment) => attachment.trim()),
    ];
    // 用不可见分隔符拼接，避免正文里恰好含分隔字符时撞车。
    final payload = parts.join('\u0001');
    return sha256.convert(utf8.encode(payload)).toString();
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is FlomoImportDraft &&
        other.sourceKey == sourceKey &&
        other.content == content &&
        other.createdAt == createdAt &&
        _sameStrings(other.tags, tags) &&
        _sameStrings(other.imagePaths, imagePaths);
  }

  @override
  int get hashCode => Object.hash(
        sourceKey,
        content,
        createdAt,
        Object.hashAll(tags),
        Object.hashAll(imagePaths),
      );

  @override
  String toString() => 'FlomoImportDraft(sourceKey: $sourceKey, '
      'contentLength: ${content.length}, tags: $tags, '
      'createdAt: $createdAt, images: ${imagePaths.length})';
}

/// 解析或导入过程中的一条问题记录。
///
/// 单条记录出问题时带上 [sourceKey]，便于持久化层把失败诊断挂回具体笔记；
/// 整体性问题（HTML 无法识别等）没有对应记录，[sourceKey] 为空。
class FlomoImportIssue {
  const FlomoImportIssue(this.message, {this.sourceKey});

  final String message;

  /// 关联的源记录指纹；整体性问题的来源不明时为 null。
  final String? sourceKey;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is FlomoImportIssue &&
        other.message == message &&
        other.sourceKey == sourceKey;
  }

  @override
  int get hashCode => Object.hash(message, sourceKey);

  @override
  String toString() => sourceKey == null
      ? 'FlomoImportIssue($message)'
      : 'FlomoImportIssue($message, sourceKey: $sourceKey)';
}

/// 一次 HTML 解析的结果。
///
/// 解析失败不会抛给调用方，而是通过 [warnings] 表达：无法识别的 HTML 说明
/// 结构变了，单条损坏说明只有那一条有问题。页面必须把非空 [warnings] 显示出
/// 来，禁止把「解析出 0 条」表现成全部成功。
class FlomoParseResult {
  FlomoParseResult({
    List<FlomoImportDraft> drafts = const <FlomoImportDraft>[],
    List<FlomoImportIssue> warnings = const <FlomoImportIssue>[],
  })  : drafts = List<FlomoImportDraft>.unmodifiable(drafts),
        warnings = List<FlomoImportIssue>.unmodifiable(warnings);

  final List<FlomoImportDraft> drafts;

  final List<FlomoImportIssue> warnings;

  bool get isEmpty => drafts.isEmpty;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is FlomoParseResult &&
        _sameItems(other.drafts, drafts) &&
        _sameItems(other.warnings, warnings);
  }

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(drafts), Object.hashAll(warnings));

  @override
  String toString() =>
      'FlomoParseResult(drafts: ${drafts.length}, warnings: ${warnings.length})';
}

/// 重复类型。
enum FlomoDuplicateKind {
  /// 内容与时间都相同。
  exact,

  /// 内容相同但时间不同。
  contentOnly,
}

/// 一条与已有笔记重复的解析记录。
class FlomoDuplicateCandidate {
  const FlomoDuplicateCandidate({
    required this.sourceKey,
    required this.existingNoteId,
    required this.kind,
  });

  /// 本次解析记录的源指纹，用户的跳过决定按它执行。
  final String sourceKey;

  /// 库中已存在的笔记 ID。
  final String existingNoteId;

  final FlomoDuplicateKind kind;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is FlomoDuplicateCandidate &&
        other.sourceKey == sourceKey &&
        other.existingNoteId == existingNoteId &&
        other.kind == kind;
  }

  @override
  int get hashCode => Object.hash(sourceKey, existingNoteId, kind);

  @override
  String toString() => 'FlomoDuplicateCandidate($sourceKey -> '
      '$existingNoteId, $kind)';
}

/// 一份确定的导入计划。
///
/// 计划绑定「这一次解析结果 + 这份实际 HTML 文件 + 这组选项」：换源或改选项
/// 必须重新生成计划，[planId] 也随之变化，避免旧预览被当成新结果提交。
class FlomoImportPlan {
  FlomoImportPlan({
    required this.planId,
    List<FlomoImportDraft> drafts = const <FlomoImportDraft>[],
    List<FlomoDuplicateCandidate> duplicates =
        const <FlomoDuplicateCandidate>[],
    List<FlomoImportIssue> warnings = const <FlomoImportIssue>[],
    this.options = const FlomoImportOptions(),
    this.htmlPath,
  })  : drafts = List<FlomoImportDraft>.unmodifiable(drafts),
        duplicates = List<FlomoDuplicateCandidate>.unmodifiable(duplicates),
        warnings = List<FlomoImportIssue>.unmodifiable(warnings);

  final String planId;

  final List<FlomoImportDraft> drafts;

  final List<FlomoDuplicateCandidate> duplicates;

  final List<FlomoImportIssue> warnings;

  /// 生成这份计划时使用的选项。
  ///
  /// 提交阶段据此决定是否复制附件（[FlomoImportOptions.importImages]），不必
  /// 让调用方再传一遍、也不必担心两边不一致。
  final FlomoImportOptions options;

  /// 这份计划对应的实际 HTML 文件路径。
  ///
  /// 附件按它的父目录解析。测试或「无源文件」场景可以为空，但真实导入必须有值。
  final String? htmlPath;

  /// 是否为空的计划（没有任何可导入记录）。
  bool get isEmpty => drafts.isEmpty;

  /// 按 [sourceKey] 取重复候选。
  FlomoDuplicateCandidate? duplicateFor(String sourceKey) {
    for (final duplicate in duplicates) {
      if (duplicate.sourceKey == sourceKey) {
        return duplicate;
      }
    }
    return null;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is FlomoImportPlan &&
        other.planId == planId &&
        other.options == options &&
        other.htmlPath == htmlPath &&
        _sameItems(other.drafts, drafts) &&
        _sameItems(other.duplicates, duplicates) &&
        _sameItems(other.warnings, warnings);
  }

  @override
  int get hashCode => Object.hash(
        planId,
        options,
        htmlPath,
        Object.hashAll(drafts),
        Object.hashAll(duplicates),
        Object.hashAll(warnings),
      );

  @override
  String toString() => 'FlomoImportPlan($planId, drafts: ${drafts.length}, '
      'duplicates: ${duplicates.length}, warnings: ${warnings.length})';
}

/// 一次提交的整体结果。
enum FlomoImportOutcome {
  /// 全部成功。
  completed,

  /// 部分成功，部分失败。
  partial,

  /// 全部失败。
  failed,
}

/// 一次提交的结果汇总。
///
/// 计数按本次实际决定与提交结果算：跳过重复的不计入导入，也不计入失败；缺图
/// 只统计本次实际尝试导入的记录，被跳过的重复记录里的图片不算缺失。
class FlomoImportSummary {
  FlomoImportSummary({
    required this.outcome,
    this.importedNotes = 0,
    this.skippedDuplicates = 0,
    this.failedNotes = 0,
    this.savedImages = 0,
    this.missingImages = 0,
    List<FlomoImportIssue> warnings = const <FlomoImportIssue>[],
  }) : warnings = List<FlomoImportIssue>.unmodifiable(warnings);

  /// 全部失败且没有写入任何笔记的结果。
  FlomoImportSummary.failed({List<FlomoImportIssue> warnings = const []})
      : this(outcome: FlomoImportOutcome.failed, warnings: warnings);

  final FlomoImportOutcome outcome;

  final int importedNotes;

  final int skippedDuplicates;

  final int failedNotes;

  final int savedImages;

  final int missingImages;

  /// 失败与缺失的诊断，按 [FlomoImportIssue.sourceKey] 挂回具体记录。
  final List<FlomoImportIssue> warnings;

  /// 是否什么都没做（全部被跳过）。
  bool get hasNoChanges => importedNotes == 0 && failedNotes == 0;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is FlomoImportSummary &&
        other.outcome == outcome &&
        other.importedNotes == importedNotes &&
        other.skippedDuplicates == skippedDuplicates &&
        other.failedNotes == failedNotes &&
        other.savedImages == savedImages &&
        other.missingImages == missingImages &&
        _sameItems(other.warnings, warnings);
  }

  @override
  int get hashCode => Object.hash(
        outcome,
        importedNotes,
        skippedDuplicates,
        failedNotes,
        savedImages,
        missingImages,
        Object.hashAll(warnings),
      );

  @override
  String toString() => 'FlomoImportSummary($outcome, imported: $importedNotes, '
      'skipped: $skippedDuplicates, failed: $failedNotes, '
      'savedImages: $savedImages, missingImages: $missingImages, '
      'warnings: ${warnings.length})';
}

bool _sameStrings(List<String> a, List<String> b) {
  if (identical(a, b)) {
    return true;
  }
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

bool _sameItems<T>(List<T> a, List<T> b) {
  if (identical(a, b)) {
    return true;
  }
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}
