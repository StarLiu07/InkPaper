import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/principle_decision_models.dart';
import 'package:inkpaper/utils/home_tag_filter.dart';
import 'package:inkpaper/utils/note_reference.dart';

/// 「原则 / 决策」系统的纯函数领域逻辑。
///
/// 这里 100% 无副作用、不碰 Provider / 数据库 / BuildContext：判定、标签
/// 切换、Markdown 生成与容错解析、统计与分类树全在一个文件里，方便单测，
/// 也方便 Wave 2~4 的弹层与工作台直接复用。
abstract final class PrincipleDecisionHelper {
  // ── 正则 ────────────────────────────────────────────────────────────────

  /// `#原则状态/xxx`（含前导空白一起吃掉，避免留下行尾空格）。
  static final RegExp _principleStatusTag = RegExp(r'[ \t]*#原则状态/[^\s#]+');

  /// `#决策状态/xxx`。
  static final RegExp _decisionStatusTag = RegExp(r'[ \t]*#决策状态/[^\s#]+');

  /// 原则根标签：`#原则` 后面必须是 `/`、空白或行尾（不能是「状态」二字）。
  static final RegExp _principleRootTag = RegExp(r'#原则(?=[/\s]|$)');

  /// 决策根标签。
  static final RegExp _decisionRootTag = RegExp(r'#决策(?=[/\s]|$)');

  /// `[[noteId?text=title]]` 引用。
  static final RegExp _referencePattern = RegExp(r'\[\[([^\]\n]+)\]\]');

  /// Markdown 标题前导符号（`# ` / `## ` …），只认后面真的跟了空白的。
  static final RegExp _headingMarker = RegExp(r'^#{1,6}[ \t]+');

  /// 行尾连续的标签。
  static final RegExp _trailingTags = RegExp(r'(?:\s+#[^\s#]+)+\s*$');

  /// 任意位置的标签（前面必须是空白或行首，避免误伤 URL 片段）。
  static final RegExp _anyTag = RegExp(r'(?<!\S)#[^\s#]+');

  /// 连续空白折叠。
  static final RegExp _whitespaceRun = RegExp(r'[ \t]+');

  /// 任意空白（含换行）折叠，用于把多行正文压成一句。
  static final RegExp _anyWhitespaceRun = RegExp(r'\s+');

  /// 纯标签行（一个或多个 `#标签`，允许前后空白）。
  static final RegExp _tagOnlyLine = RegExp(r'^(?:#[^\s#]+[ \t]*)+$');

  /// 标题尾部的可选冒号。
  static final RegExp _trailingColon = RegExp(r'[:：]+$');

  /// 复盘区块里 `- 归因：...` 行。
  ///
  /// 必须开 `RegExp.multiLine`：复盘正文是多行的，`$` 只匹配整段文本末尾
  /// 时这条正则永远命中不了 `归因：` 行，只能退化去扫全文关键词。
  static final RegExp _attributionLine = RegExp(
    r'归因\s*[:：][ \t]*(.*)$',
    multiLine: true,
  );

  /// `- 遵循：` / `* 破例:` 这类前缀行。
  static final RegExp _prefixedLinkLine =
      RegExp(r'^(?:[-*+][ \t]*)?(遵循|破例)[ \t]*[:：][ \t]*(.*)$');

  /// 破例原因前的分隔符。
  static final RegExp _reasonSeparator =
      RegExp(r'^[ \t]*(?:—|–|--|-|:|：)+[ \t]*');

  // ── 判定与提取 ──────────────────────────────────────────────────────────

  /// 正文是否带原则根标签（`#原则` 或 `#原则/...`）。
  static bool isPrincipleContent(String content) => _hasRootTag(
        Note.extractTagsFromContent(content),
        PrincipleDecisionTags.principleRoot,
      );

  /// 这条笔记是否是原则笔记（结构化 tags 与正文标签都算）。
  static bool isPrincipleNote(Note note) =>
      _hasRootTag(collectNoteTags(note), PrincipleDecisionTags.principleRoot);

  /// 正文是否带决策根标签（`#决策` 或 `#决策/...`）。
  static bool isDecisionContent(String content) => _hasRootTag(
        Note.extractTagsFromContent(content),
        PrincipleDecisionTags.decisionRoot,
      );

  /// 这条笔记是否是决策笔记。
  static bool isDecisionNote(Note note) =>
      _hasRootTag(collectNoteTags(note), PrincipleDecisionTags.decisionRoot);

  /// 原则状态（无状态标签即生效中）。
  static PrincipleStatus getPrincipleStatus(Note note) =>
      _principleStatusFromTags(collectNoteTags(note));

  /// 从正文推断原则状态。
  static PrincipleStatus getPrincipleStatusFromContent(String content) =>
      _principleStatusFromTags(Note.extractTagsFromContent(content));

  /// 决策状态（无「已复盘」标签即待复盘）。
  static DecisionStatus getDecisionStatus(Note note) =>
      _decisionStatusFromTags(collectNoteTags(note));

  /// 从正文推断决策状态。
  static DecisionStatus getDecisionStatusFromContent(String content) =>
      _decisionStatusFromTags(Note.extractTagsFromContent(content));

  /// 原则的分类路径（`分类/子分类`）；只有 `#原则` 时为 `null`。
  static String? extractPrincipleCategoryPath(Note note) =>
      _categoryPathFromTags(collectNoteTags(note));

  /// 从正文提取原则分类路径。
  static String? extractPrincipleCategoryPathFromContent(String content) =>
      _categoryPathFromTags(Note.extractTagsFromContent(content));

  /// 全库原则里出现过的分类路径（去重、字典序）。
  static List<String> collectPrincipleCategories(Iterable<Note> notes) {
    final categories = <String>{};
    for (final note in notes) {
      if (_isDeleted(note) || !isPrincipleNote(note)) {
        continue;
      }
      final path = extractPrincipleCategoryPath(note);
      if (path != null && path.isNotEmpty) {
        categories.add(path);
      }
    }
    final sorted = categories.toList()..sort();
    return sorted;
  }

  /// 从正文里挑出一句当标题。
  ///
  /// 跳过空行与纯标签行，去掉前导 `# ` 标题符号和行尾标签；整篇都没有
  /// 可用文本时回退 [NoteReference.defaultTitle]。
  static String extractTitleFromContent(String content) {
    for (final line in content.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      final withoutHeading = trimmed.replaceFirst(_headingMarker, '');
      final withoutTrailingTags =
          withoutHeading.replaceFirst(_trailingTags, '').trim();
      final strippedTags = withoutHeading
          .replaceAll(_anyTag, ' ')
          .replaceAll(_whitespaceRun, ' ')
          .trim();
      if (strippedTags.isEmpty) {
        // 纯标签行（含 `#原则 #原则状态/草案`）不能当标题。
        continue;
      }
      if (withoutTrailingTags.isNotEmpty &&
          !_anyTag.hasMatch(withoutTrailingTags)) {
        return withoutTrailingTags;
      }
      return strippedTags;
    }
    return NoteReference.defaultTitle(content);
  }

  /// 笔记标题：优先正文首句。
  static String extractNoteTitle(Note note) =>
      extractTitleFromContent(note.content);

  /// 决策是否已经过了复盘时间（只认未删除 + 决策笔记 + 待复盘 + 有提醒时间）。
  ///
  /// 提醒时间是笔记级字段，普通笔记也能设；不校验 `#决策` 标签的话，一条
  /// 设了提醒的普通笔记会被算成「该复盘了」。
  static bool isDecisionOverdue(Note note, {DateTime? now}) {
    if (_isDeleted(note) ||
        !isDecisionNote(note) ||
        getDecisionStatus(note) != DecisionStatus.pendingReview) {
      return false;
    }
    final reminder = note.reminderTime;
    if (reminder == null) {
      return false;
    }
    return reminder.isBefore(now ?? DateTime.now());
  }

  /// 逾期天数：未逾期返回 `0`；逾期不足 24h 也算 `1` 天。
  static int overdueDays(Note note, {DateTime? now}) {
    final reminder = note.reminderTime;
    if (reminder == null || !isDecisionOverdue(note, now: now)) {
      return 0;
    }
    final reference = now ?? DateTime.now();
    final difference = reference.difference(reminder);
    if (difference.inHours < 24) {
      return 1;
    }
    final days = difference.inDays;
    return days < 1 ? 1 : days;
  }

  /// 待复盘决策条数（忽略软删与已复盘）。
  static int countPendingDecisions(Iterable<Note> notes) {
    final pending = notes.where(
      (note) =>
          !_isDeleted(note) &&
          isDecisionNote(note) &&
          getDecisionStatus(note) == DecisionStatus.pendingReview,
    );
    return pending.length;
  }

  /// 已到复盘时间但还没复盘的决策条数。
  static int countDueDecisions(Iterable<Note> notes, {DateTime? now}) =>
      notes.where((note) => isDecisionOverdue(note, now: now)).length;

  // ── 状态切换（保留分类路径与正文） ──────────────────────────────────────

  /// 切换原则状态，`#原则` / `#原则/<分类>` 原样保留。
  static String withPrincipleStatus(String content, PrincipleStatus status) =>
      _replaceStatusTag(
        content: content,
        removePattern: _principleStatusTag,
        rootPattern: _principleRootTag,
        statusTag: switch (status) {
          PrincipleStatus.draft => PrincipleDecisionTags.principleStatusDraft,
          PrincipleStatus.deprecated =>
            PrincipleDecisionTags.principleStatusDeprecated,
          PrincipleStatus.active => null,
        },
      );

  /// 切换决策状态，`#决策` / `#决策/<主题>` 原样保留。
  static String withDecisionStatus(String content, DecisionStatus status) =>
      _replaceStatusTag(
        content: content,
        removePattern: _decisionStatusTag,
        rootPattern: _decisionRootTag,
        statusTag: switch (status) {
          DecisionStatus.pendingReview =>
            PrincipleDecisionTags.decisionStatusPending,
          DecisionStatus.reviewed =>
            PrincipleDecisionTags.decisionStatusReviewed,
        },
      );

  // ── Markdown 生成 ───────────────────────────────────────────────────────

  /// 生成原则笔记的 Markdown 正文。
  static String buildPrincipleMarkdown({
    required String title,
    String? categoryPath,
    PrincipleStatus status = PrincipleStatus.active,
    String? scenario,
    String? boundary,
    List<NoteReference> evidenceRefs = const [],
  }) {
    final blocks = <String>['## ${title.trim()}'];
    _appendOptionalSection(blocks, '### 适用场景', scenario);
    _appendOptionalSection(blocks, '### 边界与例外', boundary);
    if (evidenceRefs.isNotEmpty) {
      final lines = evidenceRefs
          .map((ref) => '- [[${ref.payload}]]')
          .toList(growable: false);
      blocks.add('### 来源证据\n${lines.join('\n')}');
    }

    final category = _normalizeCategory(categoryPath);
    final tags = <String>[
      if (category.isEmpty)
        '#${PrincipleDecisionTags.principleRoot}'
      else
        '#${PrincipleDecisionTags.principleRoot}/$category',
      if (status == PrincipleStatus.draft)
        '#${PrincipleDecisionTags.principleStatusDraft}',
      if (status == PrincipleStatus.deprecated)
        '#${PrincipleDecisionTags.principleStatusDeprecated}',
    ];
    blocks.add(tags.join(' '));
    return blocks.join('\n\n');
  }

  /// 生成决策笔记的 Markdown 正文。
  static String buildDecisionMarkdown({
    required String title,
    required String dilemma,
    required String choice,
    String? options,
    String? expectation,
    String? topic,
    DecisionStatus status = DecisionStatus.pendingReview,
    List<PrincipleLinkItem> principleLinks = const [],
    String? aiAuditSummary,
  }) {
    final blocks = <String>[
      '## ${title.trim()}',
      '### 背景与困境\n${dilemma.trim()}',
    ];
    _appendOptionalSection(blocks, '### 备选方案', options);
    blocks.add('### 最终选择\n${choice.trim()}');
    _appendOptionalSection(blocks, '### 预期结果', expectation);
    if (principleLinks.isNotEmpty) {
      final lines = principleLinks.map((item) {
        final payload = NoteReference(
          item.principleId,
          title: item.title,
        ).payload;
        if (item.kind == PrincipleRelationKind.violated) {
          final reason = item.exceptionReason.trim();
          return reason.isEmpty
              ? '- 破例：[[$payload]]'
              : '- 破例：[[$payload]] — $reason';
        }
        return '- 遵循：[[$payload]]';
      }).toList(growable: false);
      blocks.add('### 关联原则\n${lines.join('\n')}');
    }
    _appendOptionalSection(blocks, '### AI 原则审视摘要', aiAuditSummary);

    final normalizedTopic = _normalizeTopic(topic);
    final tags = <String>[
      if (normalizedTopic.isEmpty)
        '#${PrincipleDecisionTags.decisionRoot}'
      else
        '#${PrincipleDecisionTags.decisionRoot}/$normalizedTopic',
      if (status == DecisionStatus.reviewed)
        '#${PrincipleDecisionTags.decisionStatusReviewed}'
      else
        '#${PrincipleDecisionTags.decisionStatusPending}',
    ];
    blocks.add(tags.join(' '));
    return blocks.join('\n\n');
  }

  // ── Markdown 容错解析 ───────────────────────────────────────────────────

  /// 从决策正文里解析关联原则（容错，绝不抛异常）。
  ///
  /// 支持 `- 遵循：` / `* 破例:` / `遵循:` 等写法；提供
  /// [knownPrincipleIds] 时，正文里裸写的 `[[id]]` 也降级当作遵循。
  /// 同一 id 去重时破例优先。
  static List<PrincipleLinkItem> parseDecisionLinks(
    String content, {
    Set<String>? knownPrincipleIds,
  }) {
    final links = <String, PrincipleLinkItem>{};
    for (final rawLine in content.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }
      final parsed = _parsePrefixedLinkLine(line);
      if (parsed != null) {
        _mergeLink(links, parsed);
        continue;
      }
      final known = knownPrincipleIds;
      if (known == null || known.isEmpty) {
        continue;
      }
      for (final match in _referencePattern.allMatches(line)) {
        final reference = NoteReference.parse(match.group(1)!);
        if (reference.noteId.isEmpty || !known.contains(reference.noteId)) {
          continue;
        }
        _mergeLink(
          links,
          PrincipleLinkItem(
            principleId: reference.noteId,
            title: reference.title,
          ),
        );
      }
    }
    return links.values.toList(growable: false);
  }

  /// 解析决策正文里的原上下文小节（背景与困境 / 备选方案 / 最终选择 /
  /// 预期结果 / AI 原则审视摘要）。
  ///
  /// 容错优先：未知标题只终止当前小节，后续仍能识别已知小节；
  /// `### 事后复盘（…）` 里的复盘内容永远不算原上下文。小节末尾连续的
  /// 纯标签行（`#决策 #决策状态/待复盘`）会被剔除，缺失小节返回 `''`，
  /// 空输入或乱序内容都不会抛异常。
  static DecisionParsedSections extractDecisionSections(String content) {
    if (content.trim().isEmpty) {
      return const DecisionParsedSections();
    }
    final collected = <_DecisionSection, List<String>>{};
    _DecisionSection? current;
    for (final rawLine in content.split('\n')) {
      final heading = _headingText(rawLine);
      if (heading != null) {
        current = _decisionSectionOf(heading);
        if (current != null) {
          collected.putIfAbsent(current, () => <String>[]);
        }
        continue;
      }
      if (current != null) {
        collected[current]!.add(rawLine);
      }
    }

    String take(_DecisionSection section) {
      final lines = collected[section];
      if (lines == null) {
        return '';
      }
      var end = lines.length;
      while (end > 0 && _isTagOnlyLine(lines[end - 1])) {
        end--;
      }
      return lines.sublist(0, end).join('\n').trim();
    }

    return DecisionParsedSections(
      dilemma: take(_DecisionSection.dilemma),
      options: take(_DecisionSection.options),
      choice: take(_DecisionSection.choice),
      expectation: take(_DecisionSection.expectation),
      aiAuditSummary: take(_DecisionSection.aiAuditSummary),
    );
  }

  /// 提取原则的适用场景摘录（容错，绝不抛异常）。
  ///
  /// 优先取 `### 适用场景` 小节，收集到下一个标题行或纯标签行为止，
  /// 多行折叠成一句；没有该小节时回退正文第一段（跳过标题与标签行，
  /// 去掉行内标签）。回退段落与标题等价（归一化空白后相同）说明正文没有
  /// 额外信息，返回 `''`，卡片才不会把标题原样复读两遍。仍无可用文本时
  /// 返回 `''`。
  static String extractPrincipleScenario(String content) {
    if (content.trim().isEmpty) {
      return '';
    }
    final lines = content.split('\n');
    final scenarioLines = <String>[];
    var foundSection = false;
    for (final rawLine in lines) {
      final heading = _headingText(rawLine);
      if (heading != null) {
        if (heading == _scenarioHeading) {
          foundSection = true;
          continue;
        }
        if (foundSection) {
          break;
        }
        continue;
      }
      if (!foundSection) {
        continue;
      }
      if (_isTagOnlyLine(rawLine)) {
        break;
      }
      scenarioLines.add(rawLine.trim());
    }
    if (foundSection) {
      return _collapseWhitespace(scenarioLines.join('\n'));
    }
    final fallback = _firstParagraphScenario(lines);
    if (fallback.isEmpty) {
      return '';
    }
    if (_collapseWhitespace(fallback) ==
        _collapseWhitespace(extractTitleFromContent(content))) {
      return '';
    }
    return fallback;
  }

  /// 追加事后复盘区块，并把状态切换为「已复盘」。
  static String appendDecisionReview(
    String content, {
    required String actualOutcome,
    required DecisionAttribution attribution,
    String? reflection,
    DateTime? reviewedAt,
  }) {
    final stamp = _formatDate(reviewedAt ?? DateTime.now());
    final trimmedReflection = reflection?.trim() ?? '';
    final reviewLines = <String>[
      '- 归因：${attribution.markdownLabel}',
      '- 实际结果：${actualOutcome.trim()}',
      if (trimmedReflection.isNotEmpty) '- 反思与迭代：$trimmedReflection',
    ];
    final existing = content.trim();
    final blocks = <String>[
      if (existing.isNotEmpty) existing,
      '### 事后复盘（$stamp）\n${reviewLines.join('\n')}',
    ];
    return withDecisionStatus(
      blocks.join('\n\n'),
      DecisionStatus.reviewed,
    );
  }

  /// 解析复盘归因：先认最后一条 `- 归因：` 行，认不出再全文扫关键词。
  static DecisionAttribution? parseDecisionAttribution(String content) {
    final matches = _attributionLine.allMatches(content).toList();
    if (matches.isNotEmpty) {
      final raw = matches.last.group(1)?.trim() ?? '';
      final parsed = DecisionAttribution.tryParse(raw);
      if (parsed != null) {
        return parsed;
      }
    }
    return _scanAttributionKeywords(content);
  }

  // ── 聚合统计与分类树 ───────────────────────────────────────────────────

  /// 汇总一条原则的使用情况（遵循 / 破例 / 证据引用）。
  static PrincipleUsageStats computePrincipleStats(
    Note principle,
    Iterable<Note> allNotes,
  ) {
    final followed = <Note>[];
    final violated = <Note>[];
    final reasons = <String, String>{};
    final evidence = <Note>[];
    final knownIds = <String>{principle.id};

    for (final note in allNotes) {
      if (note.id == principle.id || _isDeleted(note)) {
        continue;
      }
      var classified = false;
      if (isDecisionNote(note)) {
        final links = parseDecisionLinks(
          note.content,
          knownPrincipleIds: knownIds,
        );
        for (final link in links) {
          if (link.principleId != principle.id) {
            continue;
          }
          classified = true;
          if (link.kind == PrincipleRelationKind.violated) {
            violated.add(note);
            final reason = link.exceptionReason.trim();
            if (reason.isNotEmpty) {
              reasons[note.id] = reason;
            }
          } else {
            followed.add(note);
          }
        }
      }
      if (classified) {
        continue;
      }
      final referencesPrinciple =
          NoteReference.containsTarget(principle.content, note.id) ||
              NoteReference.containsTarget(note.content, principle.id);
      if (referencesPrinciple) {
        evidence.add(note);
      }
    }

    // 同一决策同时被解析成遵循与破例时只算破例。
    if (violated.isNotEmpty) {
      final violatedIds = violated.map((note) => note.id).toSet();
      followed.removeWhere((note) => violatedIds.contains(note.id));
    }

    return PrincipleUsageStats(
      principleId: principle.id,
      followedDecisions: _sortedByUpdatedAt(followed),
      violatedDecisions: _sortedByUpdatedAt(violated),
      violationReasonsByDecisionId: reasons,
      evidenceNotes: _sortedByUpdatedAt(evidence),
    );
  }

  /// 按 `#原则/<分类>/<子分类>` 构建多级分类树。
  ///
  /// 未分类原则收进 `segment: ''` 的节点，只有真的存在未分类原则时才出现，
  /// 且永远排在最后。
  static List<PrincipleTreeNode> buildPrincipleCategoryTree(
    Iterable<Note> principles,
  ) {
    final root = _TreeBuilder(segment: '', fullPath: '');
    for (final note in principles) {
      if (_isDeleted(note) || !isPrincipleNote(note)) {
        continue;
      }
      final category = extractPrincipleCategoryPath(note);
      if (category == null || category.isEmpty) {
        root.principles.add(note);
        continue;
      }
      var node = root;
      final segments = category.split('/');
      for (var index = 0; index < segments.length; index++) {
        final segment = segments[index];
        final fullPath = segments.sublist(0, index + 1).join('/');
        node = node.children.putIfAbsent(
          segment,
          () => _TreeBuilder(segment: segment, fullPath: fullPath),
        );
      }
      node.principles.add(note);
    }

    final roots = <PrincipleTreeNode>[
      for (final child in root.children.values) _toTreeNode(child),
    ]..sort((a, b) => a.segment.compareTo(b.segment));
    if (root.principles.isNotEmpty) {
      // 未分类节点不能带 children：root 里同时也挂着全部子分类。
      roots.add(
        PrincipleTreeNode(
          segment: '',
          fullPath: '',
          directPrinciples: _sortedForTree(root.principles),
        ),
      );
    }
    return roots;
  }

  // ── 内部实现 ────────────────────────────────────────────────────────────

  static bool _hasRootTag(Iterable<String> tags, String root) {
    for (final tag in tags) {
      if (tag == root || tag.startsWith('$root/')) {
        return true;
      }
    }
    return false;
  }

  static bool _isDeleted(Note note) => note.isDeleted || note.deletedAt != null;

  static const String _scenarioHeading = '适用场景';

  /// 标题行去掉 `#{1,6}` 与可选尾部冒号后的文字；不是标题行返回 null。
  static String? _headingText(String line) {
    final left = line.trimLeft();
    if (!_headingMarker.hasMatch(left)) {
      return null;
    }
    return left
        .replaceFirst(_headingMarker, '')
        .trim()
        .replaceFirst(
          _trailingColon,
          '',
        )
        .trim();
  }

  static _DecisionSection? _decisionSectionOf(String heading) =>
      switch (heading) {
        '背景与困境' => _DecisionSection.dilemma,
        '备选方案' => _DecisionSection.options,
        '最终选择' => _DecisionSection.choice,
        '预期结果' => _DecisionSection.expectation,
        'AI 原则审视摘要' => _DecisionSection.aiAuditSummary,
        _ => null,
      };

  /// 纯标签行（复用给决策小节尾行过滤与场景收集的截断判断）。
  static bool _isTagOnlyLine(String line) {
    final trimmed = line.trim();
    return trimmed.isNotEmpty && _tagOnlyLine.hasMatch(trimmed);
  }

  static String _collapseWhitespace(String text) =>
      text.replaceAll(_anyWhitespaceRun, ' ').trim();

  /// 回退：跳过开头标题 / 标签行，取第一段正文并去掉行内标签。
  static String _firstParagraphScenario(List<String> lines) {
    final buffer = <String>[];
    for (final rawLine in lines) {
      final trimmed = rawLine.trim();
      if (_headingText(rawLine) != null || _isTagOnlyLine(trimmed)) {
        if (buffer.isEmpty) {
          continue;
        }
        break;
      }
      if (trimmed.isEmpty) {
        if (buffer.isEmpty) {
          continue;
        }
        break;
      }
      buffer.add(trimmed);
    }
    return _collapseWhitespace(
      buffer.join(' ').replaceAll(_anyTag, ' '),
    );
  }

  static PrincipleStatus _principleStatusFromTags(Iterable<String> tags) {
    if (tags.contains(PrincipleDecisionTags.principleStatusDeprecated)) {
      return PrincipleStatus.deprecated;
    }
    if (tags.contains(PrincipleDecisionTags.principleStatusDraft)) {
      return PrincipleStatus.draft;
    }
    return PrincipleStatus.active;
  }

  static DecisionStatus _decisionStatusFromTags(Iterable<String> tags) =>
      tags.contains(PrincipleDecisionTags.decisionStatusReviewed)
          ? DecisionStatus.reviewed
          : DecisionStatus.pendingReview;

  static String? _categoryPathFromTags(Iterable<String> tags) {
    const prefix = '${PrincipleDecisionTags.principleRoot}/';
    for (final tag in tags) {
      if (!tag.startsWith(prefix)) {
        continue;
      }
      final path = _normalizePath(tag.substring(prefix.length));
      if (path.isNotEmpty) {
        return path;
      }
    }
    return null;
  }

  static String _normalizePath(String raw) {
    var value = raw.trim();
    value = value.replaceAll(RegExp('/+'), '/');
    if (value.startsWith('/')) {
      value = value.substring(1);
    }
    if (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }

  static String _normalizeCategory(String? raw) {
    if (raw == null) {
      return '';
    }
    var value = raw.trim();
    if (value.startsWith('#')) {
      value = value.substring(1);
    }
    const prefix = '${PrincipleDecisionTags.principleRoot}/';
    if (value.startsWith(prefix)) {
      value = value.substring(prefix.length);
    } else if (value == PrincipleDecisionTags.principleRoot) {
      value = '';
    }
    return _normalizePath(value);
  }

  static String _normalizeTopic(String? raw) {
    if (raw == null) {
      return '';
    }
    var value = raw.trim();
    if (value.startsWith('#')) {
      value = value.substring(1);
    }
    const prefix = '${PrincipleDecisionTags.decisionRoot}/';
    if (value.startsWith(prefix)) {
      value = value.substring(prefix.length);
    } else if (value == PrincipleDecisionTags.decisionRoot) {
      value = '';
    }
    return _normalizePath(value);
  }

  static void _appendOptionalSection(
    List<String> blocks,
    String heading,
    String? body,
  ) {
    final trimmed = body?.trim() ?? '';
    if (trimmed.isEmpty) {
      return;
    }
    blocks.add('$heading\n$trimmed');
  }

  /// 去掉状态标签 -> 追加到根标签所在行；没有根标签就新起一行。
  ///
  /// 只清理「真的包含状态标签」的那一行：正文其余行必须逐字符保留。之前
  /// 对每一行都 `trimRight` 再 `_trimBlankEdges`，会把 Markdown 硬换行需要
  /// 的行尾双空格和正文首尾空行一起吃掉——切一次状态就悄悄改了排版。
  static String _replaceStatusTag({
    required String content,
    required RegExp removePattern,
    required RegExp rootPattern,
    required String? statusTag,
  }) {
    final rawLines = content.split('\n');
    final lines = <String>[];
    final removedLines = <bool>[];
    for (final raw in rawLines) {
      if (!removePattern.hasMatch(raw)) {
        lines.add(raw);
        removedLines.add(false);
        continue;
      }
      // 这一行确实带状态标签：只清理它自己（标签 + 标签留下的行尾空白）。
      final cleaned = raw.replaceAll(removePattern, '').trimRight();
      lines.add(cleaned);
      removedLines.add(cleaned.trim().isEmpty);
    }

    // 被整行丢掉的状态标签行夹在两条空行之间时，只留一条空行。
    final output = <String>[];
    var lastRemoved = -2;
    for (var index = 0; index < lines.length; index++) {
      if (removedLines[index]) {
        lastRemoved = index;
        continue;
      }
      final line = lines[index];
      if (line.isEmpty &&
          lastRemoved == index - 1 &&
          output.isNotEmpty &&
          output.last.isEmpty) {
        continue;
      }
      output.add(line);
    }

    if (statusTag == null) {
      return output.join('\n');
    }
    final tag = '#$statusTag';
    var anchor = -1;
    for (var index = 0; index < output.length; index++) {
      if (rootPattern.hasMatch(output[index])) {
        anchor = index;
      }
    }
    if (anchor >= 0) {
      output[anchor] = '${output[anchor].trimRight()} $tag';
    } else {
      output.add(tag);
    }
    return output.join('\n');
  }

  static PrincipleLinkItem? _parsePrefixedLinkLine(String line) {
    final match = _prefixedLinkLine.firstMatch(line);
    if (match == null) {
      return null;
    }
    final kind = match.group(1) == '破例'
        ? PrincipleRelationKind.violated
        : PrincipleRelationKind.followed;
    final rest = match.group(2) ?? '';
    final referenceMatch = _referencePattern.firstMatch(rest);
    if (referenceMatch == null) {
      return null;
    }
    final reference = NoteReference.parse(referenceMatch.group(1)!);
    if (reference.noteId.isEmpty) {
      return null;
    }
    var reason = '';
    if (kind == PrincipleRelationKind.violated) {
      reason = rest
          .substring(referenceMatch.end)
          .replaceFirst(_reasonSeparator, '')
          .trim();
    }
    return PrincipleLinkItem(
      principleId: reference.noteId,
      title: reference.title,
      kind: kind,
      exceptionReason: reason,
    );
  }

  static void _mergeLink(
    Map<String, PrincipleLinkItem> links,
    PrincipleLinkItem link,
  ) {
    final existing = links[link.principleId];
    if (existing == null) {
      links[link.principleId] = link;
      return;
    }
    if (existing.kind == PrincipleRelationKind.violated) {
      links[link.principleId] = existing.copyWith(
        title: existing.title.isEmpty ? link.title : existing.title,
        exceptionReason: existing.exceptionReason.isEmpty
            ? link.exceptionReason
            : existing.exceptionReason,
      );
      return;
    }
    if (link.kind == PrincipleRelationKind.violated) {
      links[link.principleId] = link.copyWith(
        title: link.title.isEmpty ? existing.title : link.title,
      );
      return;
    }
    if (existing.title.isEmpty && link.title.isNotEmpty) {
      links[link.principleId] = existing.copyWith(title: link.title);
    }
  }

  static DecisionAttribution? _scanAttributionKeywords(String content) {
    if (content.trim().isEmpty) {
      return null;
    }
    bool? decisionIsGood;
    bool? outcomeIsGood;
    for (final match in RegExp(
      '好决策|坏决策|好结果|坏结果|good decision|bad decision|'
      'good outcome|bad outcome|good result|bad result',
      caseSensitive: false,
    ).allMatches(content)) {
      final text = match.group(0)!.toLowerCase();
      if (text.contains('决策') || text.contains('decision')) {
        decisionIsGood = text.contains('好') || text.contains('good');
      } else {
        outcomeIsGood = text.contains('好') || text.contains('good');
      }
    }
    if (decisionIsGood == null || outcomeIsGood == null) {
      return null;
    }
    if (decisionIsGood && outcomeIsGood) {
      return DecisionAttribution.goodDecisionGoodOutcome;
    }
    if (decisionIsGood) {
      return DecisionAttribution.goodDecisionBadOutcome;
    }
    if (outcomeIsGood) {
      return DecisionAttribution.badDecisionGoodOutcome;
    }
    return DecisionAttribution.badDecisionBadOutcome;
  }

  static List<Note> _sortedForTree(List<Note> notes) {
    final sorted = List<Note>.of(notes)
      ..sort((a, b) {
        if (a.isPinned != b.isPinned) {
          return a.isPinned ? -1 : 1;
        }
        final byTime = b.updatedAt.compareTo(a.updatedAt);
        if (byTime != 0) {
          return byTime;
        }
        return a.id.compareTo(b.id);
      });
    return sorted;
  }

  static List<Note> _sortedByUpdatedAt(List<Note> notes) {
    final sorted = List<Note>.of(notes)
      ..sort((a, b) {
        final byTime = b.updatedAt.compareTo(a.updatedAt);
        if (byTime != 0) {
          return byTime;
        }
        return a.id.compareTo(b.id);
      });
    return sorted;
  }

  static PrincipleTreeNode _toTreeNode(_TreeBuilder builder) {
    final principles = _sortedForTree(builder.principles);
    final children = <PrincipleTreeNode>[
      for (final child in builder.children.values) _toTreeNode(child),
    ]..sort((a, b) => a.segment.compareTo(b.segment));
    return PrincipleTreeNode(
      segment: builder.segment,
      fullPath: builder.fullPath,
      directPrinciples: principles,
      children: children,
    );
  }

  static String _formatDate(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)}';
  }
}

/// 决策笔记里可以直接复用的原上下文小节。
///
/// 复盘对照原决定、原则卡片展示场景时都用它；缺失小节统一为空串，
/// 调用方不必再做 null 判断。
class DecisionParsedSections {
  const DecisionParsedSections({
    this.dilemma = '',
    this.options = '',
    this.choice = '',
    this.expectation = '',
    this.aiAuditSummary = '',
  });

  /// 背景与困境。
  final String dilemma;

  /// 备选方案。
  final String options;

  /// 最终选择。
  final String choice;

  /// 预期结果。
  final String expectation;

  /// AI 原则审视摘要。
  final String aiAuditSummary;

  /// 是否还能还原做出决定时的上下文。
  bool get hasOriginalContext =>
      choice.isNotEmpty || expectation.isNotEmpty || dilemma.isNotEmpty;
}

/// 决策原上下文的小节枚举（解析中间态，不对外暴露）。
enum _DecisionSection {
  dilemma,
  options,
  choice,
  expectation,
  aiAuditSummary,
}

/// 构建分类树时的可变中间节点（只在函数内部活一次）。
class _TreeBuilder {
  _TreeBuilder({required this.segment, required this.fullPath});

  final String segment;
  final String fullPath;
  final List<Note> principles = [];
  final Map<String, _TreeBuilder> children = {};
}
