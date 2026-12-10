import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/principle_decision_models.dart';
import 'package:inkpaper/utils/note_reference.dart';
import 'package:inkpaper/utils/principle_decision_helper.dart';

Note _note(
  String id,
  String content, {
  List<String> tags = const [],
  DateTime? updatedAt,
  DateTime? createdAt,
  bool isPinned = false,
  DateTime? reminderTime,
  String rowStatus = 'NORMAL',
  DateTime? deletedAt,
}) =>
    Note(
      id: id,
      content: content,
      createdAt: createdAt ?? DateTime(2026),
      updatedAt: updatedAt ?? DateTime(2026),
      tags: tags,
      isPinned: isPinned,
      reminderTime: reminderTime,
      rowStatus: rowStatus,
      deletedAt: deletedAt,
    );

String _payload(String id, {String title = ''}) =>
    NoteReference(id, title: title).payload;

void main() {
  group('判定：原则 / 决策', () {
    test('正文标签：根标签与层级标签算，状态标签不算', () {
      expect(PrincipleDecisionHelper.isPrincipleContent('#原则'), isTrue);
      expect(
        PrincipleDecisionHelper.isPrincipleContent('## 标题\n\n#原则/工作方法'),
        isTrue,
      );
      expect(
        PrincipleDecisionHelper.isPrincipleContent('#原则状态/草案'),
        isFalse,
      );
      expect(PrincipleDecisionHelper.isPrincipleContent('#决策/招聘'), isFalse);
      expect(PrincipleDecisionHelper.isPrincipleContent('普通笔记'), isFalse);

      expect(PrincipleDecisionHelper.isDecisionContent('#决策'), isTrue);
      expect(
        PrincipleDecisionHelper.isDecisionContent('#决策/技术选型'),
        isTrue,
      );
      expect(
        PrincipleDecisionHelper.isDecisionContent('#决策状态/待复盘'),
        isFalse,
      );
      expect(PrincipleDecisionHelper.isDecisionContent('#原则'), isFalse);
    });

    test('结构化 tags 带不带 # 都能识别', () {
      final fromTags = _note(
        'p1',
        '正文里没有标签',
        tags: const ['#原则', '同步来的'],
      );
      expect(PrincipleDecisionHelper.isPrincipleNote(fromTags), isTrue);

      final fromBody = _note('p2', '#原则/沟通');
      expect(PrincipleDecisionHelper.isPrincipleNote(fromBody), isTrue);

      final decision = _note('d1', '正文没标签', tags: const ['决策']);
      expect(PrincipleDecisionHelper.isDecisionNote(decision), isTrue);

      final plain = _note('n1', '普通笔记');
      expect(PrincipleDecisionHelper.isPrincipleNote(plain), isFalse);
      expect(PrincipleDecisionHelper.isDecisionNote(plain), isFalse);
    });
  });

  group('状态读取', () {
    test('原则状态：无标签即生效中，已废弃优先于草案', () {
      expect(
        PrincipleDecisionHelper.getPrincipleStatusFromContent('#原则'),
        PrincipleStatus.active,
      );
      expect(
        PrincipleDecisionHelper.getPrincipleStatusFromContent(
          '#原则/工作\n#原则状态/草案',
        ),
        PrincipleStatus.draft,
      );
      expect(
        PrincipleDecisionHelper.getPrincipleStatusFromContent(
          '#原则/工作 #原则状态/草案 #原则状态/已废弃',
        ),
        PrincipleStatus.deprecated,
      );
      expect(
        PrincipleDecisionHelper.getPrincipleStatus(
          _note('p', '正文', tags: const ['#原则状态/草案']),
        ),
        PrincipleStatus.draft,
      );
    });

    test('决策状态：只有已复盘算复盘', () {
      expect(
        PrincipleDecisionHelper.getDecisionStatusFromContent('#决策/招聘'),
        DecisionStatus.pendingReview,
      );
      expect(
        PrincipleDecisionHelper.getDecisionStatus(
          _note('d', '正文', tags: const ['#决策状态/已复盘']),
        ),
        DecisionStatus.reviewed,
      );
      expect(
        PrincipleDecisionHelper.countPendingDecisions([
          _note('a', '#决策/招聘'),
          _note('b', '#决策/招聘 #决策状态/已复盘'),
          _note('c', '普通笔记'),
        ]),
        1,
      );
    });

    test('分类路径提取：归一化重复斜杠，只有根标签时为空', () {
      expect(
        PrincipleDecisionHelper.extractPrincipleCategoryPathFromContent(
          '#原则/工作//沟通/',
        ),
        '工作/沟通',
      );
      expect(
        PrincipleDecisionHelper.extractPrincipleCategoryPathFromContent('#原则'),
        isNull,
      );
      expect(
        PrincipleDecisionHelper.extractPrincipleCategoryPath(
          _note('p', '正文', tags: const ['原则/工作']),
        ),
        '工作',
      );
    });

    test('collectPrincipleCategories：去重、跳过软删与非原则笔记', () {
      final categories = PrincipleDecisionHelper.collectPrincipleCategories([
        _note('p1', '#原则/工作/沟通'),
        _note('p2', '#原则/工作'),
        _note('p3', '#原则'),
        _note('p4', '#原则/生活'),
        _note('p5', '#原则/工作', rowStatus: 'DELETED'),
        _note('p6', '#决策/招聘'),
      ]);
      expect(categories, ['工作', '工作/沟通', '生活']);
    });
  });

  group('标题提取', () {
    test('去掉 Markdown 标题符号与行尾标签', () {
      expect(
        PrincipleDecisionHelper.extractTitleFromContent(
          '## 先写下来再判断\n\n正文',
        ),
        '先写下来再判断',
      );
      expect(
        PrincipleDecisionHelper.extractTitleFromContent(
          '正文第一行 #标签\n第二行',
        ),
        '正文第一行',
      );
      expect(
        PrincipleDecisionHelper.extractTitleFromContent(
          '#标签\n\n真正的第一句\n\n#原则',
        ),
        '真正的第一句',
      );
      expect(
        PrincipleDecisionHelper.extractNoteTitle(_note('p', '## 标题\n内容')),
        '标题',
      );
    });

    test('纯标签正文回退到 NoteReference.defaultTitle', () {
      const content = '#原则 #原则状态/草案';
      expect(
        PrincipleDecisionHelper.extractTitleFromContent(content),
        NoteReference.defaultTitle(content),
      );
    });
  });

  group('原则状态切换：严格保留分类与正文', () {
    const body = '## 先写下来再判断\n\n信息不完整时先记下来。\n\n#原则/决策/取舍';

    test('草案 / 已废弃 / 生效中 来回切换不留垃圾', () {
      final draft = PrincipleDecisionHelper.withPrincipleStatus(
        body,
        PrincipleStatus.draft,
      );
      expect(draft, '$body #原则状态/草案');
      expect(
        PrincipleDecisionHelper.extractPrincipleCategoryPathFromContent(draft),
        '决策/取舍',
      );
      expect(
        PrincipleDecisionHelper.getPrincipleStatusFromContent(draft),
        PrincipleStatus.draft,
      );

      final deprecated = PrincipleDecisionHelper.withPrincipleStatus(
        draft,
        PrincipleStatus.deprecated,
      );
      expect(deprecated, '$body #原则状态/已废弃');
      expect(deprecated.contains('草案'), isFalse);

      final active = PrincipleDecisionHelper.withPrincipleStatus(
        deprecated,
        PrincipleStatus.active,
      );
      expect(active, body);
    });

    test('状态标签独占一行时合并到根标签行，且不留多余空行', () {
      const messy = '正文\n\n#原则状态/草案\n\n#原则/工作';
      expect(
        PrincipleDecisionHelper.withPrincipleStatus(
          messy,
          PrincipleStatus.draft,
        ),
        '正文\n\n#原则/工作 #原则状态/草案',
      );
      expect(
        PrincipleDecisionHelper.withPrincipleStatus(
          '正文\n\n#原则/工作 #原则状态/草案',
          PrincipleStatus.active,
        ),
        '正文\n\n#原则/工作',
      );
    });

    test('没有根标签时新起一行追加状态标签', () {
      expect(
        PrincipleDecisionHelper.withPrincipleStatus(
          '正文',
          PrincipleStatus.draft,
        ),
        '正文\n#原则状态/草案',
      );
    });

    test('只清理状态标签行：正文行尾双空格与首尾空行原样保留', () {
      const hardBreaks = '\n\n第一行  \n第二行  \n\n';
      const withRoot = '$hardBreaks#原则/工作';

      final draft = PrincipleDecisionHelper.withPrincipleStatus(
        withRoot,
        PrincipleStatus.draft,
      );
      expect(draft, '$hardBreaks#原则/工作 #原则状态/草案');
      expect(draft.startsWith('\n\n'), isTrue);
      expect(draft.contains('第一行  \n第二行  \n'), isTrue);

      final active = PrincipleDecisionHelper.withPrincipleStatus(
        draft,
        PrincipleStatus.active,
      );
      expect(active, withRoot);
    });

    test('状态标签独占一行被移除时，正文硬换行与空行不变', () {
      const messy = '第一行  \n第二行\n\n#原则状态/草案\n\n#原则/工作';
      expect(
        PrincipleDecisionHelper.withPrincipleStatus(
          messy,
          PrincipleStatus.draft,
        ),
        '第一行  \n第二行\n\n#原则/工作 #原则状态/草案',
      );
    });
  });

  group('决策状态切换：保留 #决策/<主题>', () {
    const decision = '## 要不要重写\n\n### 最终选择\n\n重写。\n\n#决策/技术选型 #决策状态/待复盘';

    test('待复盘 <-> 已复盘', () {
      final reviewed = PrincipleDecisionHelper.withDecisionStatus(
        decision,
        DecisionStatus.reviewed,
      );
      expect(
        reviewed,
        '## 要不要重写\n\n### 最终选择\n\n重写。\n\n'
        '#决策/技术选型 #决策状态/已复盘',
      );
      expect(
        PrincipleDecisionHelper.getDecisionStatusFromContent(reviewed),
        DecisionStatus.reviewed,
      );
      expect(
        PrincipleDecisionHelper.withDecisionStatus(
          reviewed,
          DecisionStatus.pendingReview,
        ),
        decision,
      );
    });
  });

  group('buildPrincipleMarkdown', () {
    test('标题在最前，末行是归一化分类与状态标签，引用走 payload', () {
      final markdown = PrincipleDecisionHelper.buildPrincipleMarkdown(
        title: '先写下来再判断',
        categoryPath: '#原则/决策/取舍/',
        status: PrincipleStatus.draft,
        scenario: '信息不完整时',
        boundary: '不可逆的承诺除外',
        evidenceRefs: [const NoteReference('n1', title: '昨天的笔记')],
      );
      final payload = _payload('n1', title: '昨天的笔记');

      expect(
        markdown,
        '## 先写下来再判断\n\n'
        '### 适用场景\n信息不完整时\n\n'
        '### 边界与例外\n不可逆的承诺除外\n\n'
        '### 来源证据\n- [[$payload]]\n\n'
        '#原则/决策/取舍 #原则状态/草案',
      );
      expect(markdown.contains('?text='), isTrue);
      expect(
        PrincipleDecisionHelper.extractPrincipleCategoryPathFromContent(
          markdown,
        ),
        '决策/取舍',
      );
    });

    test('缺省参数：只写标题时为生效中且无分类', () {
      final markdown =
          PrincipleDecisionHelper.buildPrincipleMarkdown(title: '只写标题');
      expect(markdown, '## 只写标题\n\n#原则');
      expect(
        PrincipleDecisionHelper.getPrincipleStatusFromContent(markdown),
        PrincipleStatus.active,
      );
      expect(
        PrincipleDecisionHelper.extractPrincipleCategoryPathFromContent(
          markdown,
        ),
        isNull,
      );
    });
  });

  group('buildDecisionMarkdown', () {
    final markdown = PrincipleDecisionHelper.buildDecisionMarkdown(
      title: '要不要重写编辑器',
      dilemma: '旧编辑器每加一个功能都要改三个文件。',
      options: 'A. 局部重构\nB. 整体重写',
      choice: '整体重写。',
      expectation: '两周内功能不再互相牵制。',
      topic: '决策/技术选型',
      principleLinks: [
        const PrincipleLinkItem(principleId: 'p1', title: '小步前进'),
        const PrincipleLinkItem(
          principleId: 'p2',
          title: '不做无法回滚的改动',
          kind: PrincipleRelationKind.violated,
          exceptionReason: '这次是最后一次',
        ),
        const PrincipleLinkItem(principleId: 'p3'),
      ],
      aiAuditSummary: '与「小步前进」存在张力。',
    );

    test('小节顺序、关联原则前缀与 payload 引用', () {
      expect(
        markdown,
        '## 要不要重写编辑器\n\n'
        '### 背景与困境\n旧编辑器每加一个功能都要改三个文件。\n\n'
        '### 备选方案\nA. 局部重构\nB. 整体重写\n\n'
        '### 最终选择\n整体重写。\n\n'
        '### 预期结果\n两周内功能不再互相牵制。\n\n'
        '### 关联原则\n'
        '- 遵循：[[${_payload('p1', title: '小步前进')}]]\n'
        '- 破例：[[${_payload('p2', title: '不做无法回滚的改动')}]] — 这次是最后一次\n'
        '- 遵循：[[p3]]\n\n'
        '### AI 原则审视摘要\n与「小步前进」存在张力。\n\n'
        '#决策/技术选型 #决策状态/待复盘',
      );
    });

    test('状态标签随参数变化，主题归一化', () {
      final reviewed = PrincipleDecisionHelper.buildDecisionMarkdown(
        title: 'T',
        dilemma: 'D',
        choice: 'C',
        topic: '#决策/招聘/',
        status: DecisionStatus.reviewed,
      );
      expect(reviewed.contains('#决策/招聘 #决策状态/已复盘'), isTrue);
      expect(
        PrincipleDecisionHelper.getDecisionStatusFromContent(reviewed),
        DecisionStatus.reviewed,
      );
    });
  });

  group('parseDecisionLinks', () {
    test('与 buildDecisionMarkdown 往返一致', () {
      final markdown = PrincipleDecisionHelper.buildDecisionMarkdown(
        title: '要不要重写编辑器',
        dilemma: '困境',
        choice: '重写',
        principleLinks: [
          const PrincipleLinkItem(principleId: 'p1', title: '小步前进'),
          const PrincipleLinkItem(
            principleId: 'p2',
            title: '不做无法回滚的改动',
            kind: PrincipleRelationKind.violated,
            exceptionReason: '这次是最后一次',
          ),
        ],
      );

      final links = PrincipleDecisionHelper.parseDecisionLinks(markdown);
      expect(links.map((link) => link.principleId), ['p1', 'p2']);
      expect(links.first.kind, PrincipleRelationKind.followed);
      expect(links.first.title, '小步前进');
      expect(links.last.kind, PrincipleRelationKind.violated);
      expect(links.last.title, '不做无法回滚的改动');
      expect(links.last.exceptionReason, '这次是最后一次');
    });

    test('兼容 * 与 + 项目符号、中英文冒号与不同破例分隔符', () {
      final links = PrincipleDecisionHelper.parseDecisionLinks(
        '- 遵循：[[p1?text=甲]]\n'
        '* 破例:[[p2?text=乙]] -- 预算不够\n'
        '+ 破例: [[p3]]：时间不够\n'
        '遵循：[[p4]]',
      );
      expect(links.map((link) => link.principleId), ['p1', 'p2', 'p3', 'p4']);
      expect(links[1].exceptionReason, '预算不够');
      expect(links[2].exceptionReason, '时间不够');
      expect(links[3].kind, PrincipleRelationKind.followed);
    });

    test('裸引用只在 knownPrincipleIds 命中时降级为遵循', () {
      const content = '结论：选 A，参考 [[p1]] 与 [[p2?text=定价原则]]，还有 [[x9]]。';
      expect(
        PrincipleDecisionHelper.parseDecisionLinks(content),
        isEmpty,
      );
      final links = PrincipleDecisionHelper.parseDecisionLinks(
        content,
        knownPrincipleIds: const {'p1', 'p2'},
      );
      expect(links.map((link) => link.principleId), ['p1', 'p2']);
      expect(links.last.title, '定价原则');
      expect(
        links.every((link) => link.kind == PrincipleRelationKind.followed),
        isTrue,
      );
    });

    test('畸形输入不崩溃', () {
      expect(PrincipleDecisionHelper.parseDecisionLinks(''), isEmpty);
      expect(
        PrincipleDecisionHelper.parseDecisionLinks('遵循：\n破例：\n[[p1]'),
        isEmpty,
      );
      final dangling = PrincipleDecisionHelper.parseDecisionLinks(
        '破例：[[p1]] —',
      );
      expect(dangling, hasLength(1));
      expect(dangling.single.kind, PrincipleRelationKind.violated);
      expect(dangling.single.exceptionReason, isEmpty);
    });

    test('同一原则同时遵循与破例时破例优先，且标题不丢', () {
      final followedFirst = PrincipleDecisionHelper.parseDecisionLinks(
        '- 遵循：[[p1?text=甲]]\n- 破例：[[p1]] — 预算不够',
      );
      expect(followedFirst, hasLength(1));
      expect(followedFirst.single.kind, PrincipleRelationKind.violated);
      expect(followedFirst.single.exceptionReason, '预算不够');
      expect(followedFirst.single.title, '甲');

      final violatedFirst = PrincipleDecisionHelper.parseDecisionLinks(
        '- 破例：[[p1]] — 预算不够\n- 遵循：[[p1?text=甲]]',
      );
      expect(violatedFirst.single.kind, PrincipleRelationKind.violated);
      expect(violatedFirst.single.exceptionReason, '预算不够');
    });
  });

  group('appendDecisionReview / parseDecisionAttribution', () {
    final base = PrincipleDecisionHelper.buildDecisionMarkdown(
      title: '要不要重写',
      dilemma: '困境',
      choice: '重写',
    );

    test('追加复盘区块并切换为已复盘', () {
      final reviewed = PrincipleDecisionHelper.appendDecisionReview(
        base,
        actualOutcome: '一个月后功能迭代变快',
        attribution: DecisionAttribution.goodDecisionBadOutcome,
        reflection: '下次先量一下基线',
        reviewedAt: DateTime(2026, 12, 7),
      );
      expect(reviewed.contains('### 事后复盘（2026-12-07）'), isTrue);
      expect(reviewed.contains('- 归因：好决策 × 坏结果（运气/外部噪音）'), isTrue);
      expect(reviewed.contains('- 实际结果：一个月后功能迭代变快'), isTrue);
      expect(reviewed.contains('- 反思与迭代：下次先量一下基线'), isTrue);
      expect(reviewed.contains('#决策 #决策状态/已复盘'), isTrue);
      expect(
        PrincipleDecisionHelper.getDecisionStatusFromContent(reviewed),
        DecisionStatus.reviewed,
      );
      expect(
        PrincipleDecisionHelper.parseDecisionAttribution(reviewed),
        DecisionAttribution.goodDecisionBadOutcome,
      );
    });

    test('四象限往返：label -> parse', () {
      for (final attribution in DecisionAttribution.values) {
        expect(
          DecisionAttribution.tryParse(attribution.markdownLabel),
          attribution,
        );
        final reviewed = PrincipleDecisionHelper.appendDecisionReview(
          base,
          actualOutcome: '结果',
          attribution: attribution,
          reviewedAt: DateTime(2026, 1, 2),
        );
        expect(
          PrincipleDecisionHelper.parseDecisionAttribution(reviewed),
          attribution,
        );
      }
    });

    test('简写与英文归因也能解析', () {
      expect(
        DecisionAttribution.tryParse('好决策/好结果'),
        DecisionAttribution.goodDecisionGoodOutcome,
      );
      expect(
        DecisionAttribution.tryParse('好决策 x 坏结果'),
        DecisionAttribution.goodDecisionBadOutcome,
      );
      expect(
        DecisionAttribution.tryParse('Bad decision × Good outcome'),
        DecisionAttribution.badDecisionGoodOutcome,
      );
      expect(
        DecisionAttribution.tryParse('坏决策 × 坏结果'),
        DecisionAttribution.badDecisionBadOutcome,
      );
      expect(DecisionAttribution.tryParse('随便写点什么'), isNull);
      expect(DecisionAttribution.tryParse(''), isNull);
    });

    test('多次复盘取最后一次', () {
      final once = PrincipleDecisionHelper.appendDecisionReview(
        base,
        actualOutcome: '第一次',
        attribution: DecisionAttribution.goodDecisionGoodOutcome,
        reviewedAt: DateTime(2026, 2),
      );
      final twice = PrincipleDecisionHelper.appendDecisionReview(
        once,
        actualOutcome: '第二次',
        attribution: DecisionAttribution.badDecisionGoodOutcome,
        reviewedAt: DateTime(2026, 3),
      );
      expect(twice.contains('### 事后复盘（2026-02-01）'), isTrue);
      expect(twice.contains('### 事后复盘（2026-03-01）'), isTrue);
      expect(
        PrincipleDecisionHelper.parseDecisionAttribution(twice),
        DecisionAttribution.badDecisionGoodOutcome,
      );
    });

    test('归因行被自由编辑后降级扫描全文关键词', () {
      final reviewed = PrincipleDecisionHelper.appendDecisionReview(
        base,
        actualOutcome: '结果',
        attribution: DecisionAttribution.badDecisionBadOutcome,
        reviewedAt: DateTime(2026, 4),
      );
      final edited = reviewed.replaceAll('- 归因：', '- 我的判断：');
      expect(
        PrincipleDecisionHelper.parseDecisionAttribution(edited),
        DecisionAttribution.badDecisionBadOutcome,
      );
      expect(
        PrincipleDecisionHelper.parseDecisionAttribution('完全没有归因的正文'),
        isNull,
      );
    });

    test('归因行优先于后文关键词：实际结果里出现「坏决策」也不改判定', () {
      final reviewed = PrincipleDecisionHelper.appendDecisionReview(
        base,
        actualOutcome: '事后看这像是一次坏决策，但外部环境突然变了',
        attribution: DecisionAttribution.goodDecisionBadOutcome,
        reviewedAt: DateTime(2026, 12, 7),
      );
      expect(reviewed.contains('- 归因：好决策 × 坏结果（运气/外部噪音）'), isTrue);
      expect(reviewed.contains('- 实际结果：事后看这像是一次坏决策'), isTrue);
      expect(
        PrincipleDecisionHelper.parseDecisionAttribution(reviewed),
        DecisionAttribution.goodDecisionBadOutcome,
      );

      // 对照：删掉归因行后只能全文扫描，才轮到后文的「坏决策」说话。
      expect(
        PrincipleDecisionHelper.parseDecisionAttribution(
          reviewed.replaceAll('- 归因：', '- 我的判断：'),
        ),
        DecisionAttribution.badDecisionBadOutcome,
      );
    });
  });

  group('逾期与计数', () {
    final now = DateTime(2026, 12, 7, 12);
    final overduePending = _note(
      'd1',
      '#决策/招聘',
      reminderTime: now.subtract(const Duration(hours: 25)),
    );
    final threeDaysLate = _note(
      'd2',
      '#决策/招聘',
      reminderTime: now.subtract(const Duration(days: 3)),
    );
    final reviewedOverdue = _note(
      'd3',
      '#决策/招聘 #决策状态/已复盘',
      reminderTime: now.subtract(const Duration(days: 5)),
    );
    final deletedOverdue = _note(
      'd4',
      '#决策/招聘',
      reminderTime: now.subtract(const Duration(days: 5)),
      rowStatus: 'DELETED',
    );
    final futurePending = _note(
      'd5',
      '#决策/招聘',
      reminderTime: now.add(const Duration(days: 1)),
    );
    final noReminder = _note('d6', '#决策/招聘');

    test('isDecisionOverdue 只认未删除 + 待复盘 + 已过期', () {
      expect(
        PrincipleDecisionHelper.isDecisionOverdue(overduePending, now: now),
        isTrue,
      );
      expect(
        PrincipleDecisionHelper.isDecisionOverdue(reviewedOverdue, now: now),
        isFalse,
      );
      expect(
        PrincipleDecisionHelper.isDecisionOverdue(deletedOverdue, now: now),
        isFalse,
      );
      expect(
        PrincipleDecisionHelper.isDecisionOverdue(futurePending, now: now),
        isFalse,
      );
      expect(
        PrincipleDecisionHelper.isDecisionOverdue(noReminder, now: now),
        isFalse,
      );
      expect(
        PrincipleDecisionHelper.isDecisionOverdue(
          _note(
            'n',
            '普通笔记',
            reminderTime: now.subtract(const Duration(days: 2)),
          ),
          now: now,
        ),
        isFalse,
      );
    });

    test('overdueDays：未逾期为 0，不足 24h 算 1 天', () {
      expect(PrincipleDecisionHelper.overdueDays(overduePending, now: now), 1);
      expect(PrincipleDecisionHelper.overdueDays(threeDaysLate, now: now), 3);
      expect(PrincipleDecisionHelper.overdueDays(reviewedOverdue, now: now), 0);
      expect(PrincipleDecisionHelper.overdueDays(futurePending, now: now), 0);
      expect(PrincipleDecisionHelper.overdueDays(noReminder, now: now), 0);
    });

    test('countPendingDecisions / countDueDecisions 忽略软删与已复盘', () {
      final notes = [
        overduePending,
        threeDaysLate,
        reviewedOverdue,
        deletedOverdue,
        futurePending,
        noReminder,
      ];
      expect(PrincipleDecisionHelper.countPendingDecisions(notes), 4);
      expect(PrincipleDecisionHelper.countDueDecisions(notes, now: now), 2);
    });
  });

  group('computePrincipleStats', () {
    final principle = _note(
      'p1',
      '## 小步前进\n\n每次只改一件事。参考 [[e2?text=旧笔记]]',
      tags: const ['原则'],
      updatedAt: DateTime(2026),
    );
    final followed = _note(
      'd1',
      '#决策/技术选型\n\n- 遵循：[[p1?text=小步前进]]',
      updatedAt: DateTime(2026, 3),
    );
    final violated = _note(
      'd2',
      '#决策/技术选型\n\n- 破例：[[p1]] — 上线窗口只剩一周',
      updatedAt: DateTime(2026, 4),
    );
    final violatedAgain = _note(
      'd3',
      '#决策/技术选型\n\n- 破例：[[p1]] — 又说了一次',
      updatedAt: DateTime(2026, 2),
    );
    final both = _note(
      'd6',
      '#决策/技术选型\n\n- 遵循：[[p1]]\n- 破例：[[p1]] — 不得不快',
      updatedAt: DateTime(2026, 5, 15),
    );
    final unrelatedDecision = _note(
      'd4',
      '#决策/技术选型\n\n- 遵循：[[p2]]',
      updatedAt: DateTime(2026, 1, 5),
    );
    final evidenceByNote = _note(
      'e1',
      '顺手记下的想法，参考 [[p1]]',
      updatedAt: DateTime(2026, 5),
    );
    final evidenceByPrinciple = _note(
      'e2',
      '普通笔记',
      updatedAt: DateTime(2026, 6),
    );
    final deletedEvidence = _note(
      'e3',
      '片段 [[p1]]',
      rowStatus: 'DELETED',
      updatedAt: DateTime(2026, 6),
    );
    final deletedDecision = _note(
      'd5',
      '#决策/技术选型\n\n- 遵循：[[p1]]',
      rowStatus: 'DELETED',
      updatedAt: DateTime(2026, 6, 2),
    );
    final selfReferencing = _note(
      'p1',
      principle.content,
      updatedAt: DateTime(2026),
    );

    test('遵循 / 破例 / 证据分桶，软删与自身被忽略', () {
      final stats = PrincipleDecisionHelper.computePrincipleStats(principle, [
        principle,
        followed,
        violated,
        violatedAgain,
        both,
        unrelatedDecision,
        evidenceByNote,
        evidenceByPrinciple,
        deletedEvidence,
        deletedDecision,
        selfReferencing,
      ]);

      expect(stats.principleId, 'p1');
      expect(stats.followedCount, 1);
      expect(stats.followedDecisions.single.id, 'd1');
      expect(
        stats.violatedDecisions.map((note) => note.id),
        ['d6', 'd2', 'd3'],
      );
      expect(stats.violatedCount, 3);
      expect(stats.violationReasonsByDecisionId, {
        'd6': '不得不快',
        'd2': '上线窗口只剩一周',
        'd3': '又说了一次',
      });
      expect(stats.evidenceNotes.map((note) => note.id), ['e2', 'e1']);
      expect(stats.evidenceCount, 2);
    });
  });

  group('buildPrincipleCategoryTree', () {
    test('多级分类、未分类节点最后、置顶优先', () {
      final principles = [
        _note('p1', '#原则/工作/沟通', updatedAt: DateTime(2026)),
        _note('p2', '#原则/工作', updatedAt: DateTime(2026, 1, 2)),
        _note('p3', '#原则', updatedAt: DateTime(2026, 1, 3)),
        _note(
          'p4',
          '#原则/工作',
          updatedAt: DateTime(2025, 1, 4),
          isPinned: true,
        ),
        _note('p5', '#原则状态/草案'),
        _note('p6', '#原则/工作/沟通', rowStatus: 'DELETED'),
        _note('p7', '#原则/工作/沟通/会议', updatedAt: DateTime(2026, 2)),
      ];

      final tree = PrincipleDecisionHelper.buildPrincipleCategoryTree(
        principles,
      );

      expect(tree.map((node) => node.segment), ['工作', '']);
      expect(tree.first.fullPath, '工作');
      expect(
        tree.first.directPrinciples.map((note) => note.id),
        ['p4', 'p2'],
      );
      expect(tree.first.children.map((node) => node.segment), ['沟通']);
      expect(
        tree.first.children.first.directPrinciples.map((note) => note.id),
        ['p1'],
      );
      expect(
        tree.first.children.first.children.map((node) => node.segment),
        ['会议'],
      );
      expect(tree.first.totalCount, 4);
      expect(tree.last.totalCount, 1);
      expect(tree.last.directPrinciples.single.id, 'p3');
    });

    test('同级分类按字典序排列', () {
      final tree = PrincipleDecisionHelper.buildPrincipleCategoryTree([
        _note('a', '#原则/生活'),
        _note('b', '#原则/工作'),
      ]);
      expect(tree.map((node) => node.segment), ['工作', '生活']);
    });

    test('没有原则时返回空树', () {
      expect(
        PrincipleDecisionHelper.buildPrincipleCategoryTree(const <Note>[]),
        isEmpty,
      );
      expect(
        PrincipleDecisionHelper.buildPrincipleCategoryTree([
          _note('n', '普通笔记'),
        ]),
        isEmpty,
      );
    });
  });

  group('软删（deletedAt != null）在聚合口径里一律忽略', () {
    final deletedAt = DateTime(2026, 12);
    final deletedDecision = _note(
      'd1',
      '#决策/招聘',
      reminderTime: DateTime(2026, 11),
      deletedAt: deletedAt,
    );
    final aliveDecision = _note(
      'd2',
      '#决策/招聘',
      reminderTime: DateTime(2026, 11),
    );

    test('countPendingDecisions / countDueDecisions 跳过 deletedAt', () {
      final notes = [deletedDecision, aliveDecision];
      expect(PrincipleDecisionHelper.countPendingDecisions(notes), 1);
      expect(
        PrincipleDecisionHelper.countDueDecisions(
          notes,
          now: DateTime(2026, 12, 7),
        ),
        1,
      );
    });

    test('collectPrincipleCategories / buildPrincipleCategoryTree 跳过 deletedAt',
        () {
      final principles = [
        _note('p1', '#原则/工作'),
        _note('p2', '#原则/生活', deletedAt: deletedAt),
      ];
      expect(
        PrincipleDecisionHelper.collectPrincipleCategories(principles),
        ['工作'],
      );
      final tree = PrincipleDecisionHelper.buildPrincipleCategoryTree(
        principles,
      );
      expect(tree.map((node) => node.segment), ['工作']);
      expect(tree.single.directPrinciples.map((note) => note.id), ['p1']);
      expect(tree.single.totalCount, 1);
    });

    test('computePrincipleStats 跳过 deletedAt 的决策与证据', () {
      final principle = _note('p1', '#原则/工作');
      final softDeletedFollowed = _note(
        'd3',
        '#决策/技术选型\n\n- 遵循：[[p1]]',
        deletedAt: deletedAt,
      );
      final softDeletedEvidence = _note(
        'e1',
        '引用 [[p1]]',
        deletedAt: deletedAt,
      );
      final aliveViolated = _note(
        'd4',
        '#决策/技术选型\n\n- 破例：[[p1]] — 时间不够',
      );

      final stats = PrincipleDecisionHelper.computePrincipleStats(
        principle,
        [
          principle,
          softDeletedFollowed,
          softDeletedEvidence,
          aliveViolated,
        ],
      );
      expect(stats.followedDecisions, isEmpty);
      expect(stats.evidenceNotes, isEmpty);
      expect(stats.violatedDecisions.map((note) => note.id), ['d4']);
      expect(stats.violationReasonsByDecisionId, {'d4': '时间不够'});
    });
  });

  group('extractDecisionSections', () {
    const fullDecision = '''
## 要不要接新项目

### 背景与困境
精力已经排满，但机会难得。

### 备选方案
- 直接接
- 先做两周验证

### 最终选择
先做两周小规模验证。

### 预期结果
两周后能看清真实投入。

### 关联原则
- 遵循：[[p1]]

### AI 原则审视摘要
取舍理由：验证成本更低。

### 事后复盘（2026-03-01）
- 归因：好决策坏结果
- 实际结果：拖了两周。''';

    test('完整决策正文：各小节互不串味，事后复盘不算原上下文', () {
      final sections =
          PrincipleDecisionHelper.extractDecisionSections(fullDecision);

      expect(sections.dilemma, '精力已经排满，但机会难得。');
      expect(sections.options, '- 直接接\n- 先做两周验证');
      expect(sections.choice, '先做两周小规模验证。');
      expect(sections.expectation, '两周后能看清真实投入。');
      expect(sections.aiAuditSummary, '取舍理由：验证成本更低。');
      expect(sections.hasOriginalContext, isTrue);
    });

    test('部分缺失返回空串，尾部纯标签行被剔除', () {
      final sections = PrincipleDecisionHelper.extractDecisionSections(
        '### 最终选择：\n先不搬家。\n\n'
        '#决策 #决策状态/待复盘\n'
        '### 事后复盘（2026-02-01）\n'
        '- 实际结果：拖了两周。',
      );

      expect(sections.dilemma, '');
      expect(sections.options, '');
      expect(sections.choice, '先不搬家。');
      expect(sections.expectation, '');
      expect(sections.aiAuditSummary, '');
      expect(sections.hasOriginalContext, isTrue);
    });

    test('空串、只剩标签与乱序内容都不抛异常', () {
      final empty = PrincipleDecisionHelper.extractDecisionSections('');
      expect(empty.dilemma, '');
      expect(empty.choice, '');
      expect(empty.hasOriginalContext, isFalse);

      final onlyTags = PrincipleDecisionHelper.extractDecisionSections(
        '## 标题\n\n#决策 #决策状态/待复盘',
      );
      expect(onlyTags.hasOriginalContext, isFalse);

      final outOfOrder = PrincipleDecisionHelper.extractDecisionSections(
        '### 预期结果\n\n### 背景与困境\n背景。',
      );
      expect(outOfOrder.expectation, '');
      expect(outOfOrder.dilemma, '背景。');
      expect(outOfOrder.choice, '');
    });

    test('能读回 buildDecisionMarkdown 生成的正文', () {
      final markdown = PrincipleDecisionHelper.buildDecisionMarkdown(
        title: '接不接新项目',
        dilemma: '精力已满。',
        choice: '先做两周验证。',
        options: '- 直接接\n- 先验证',
        expectation: '两周后看清投入。',
        aiAuditSummary: '取舍理由：验证成本低。',
        principleLinks: const [
          PrincipleLinkItem(principleId: 'p1', title: '小步快跑'),
        ],
      );

      final sections =
          PrincipleDecisionHelper.extractDecisionSections(markdown);
      expect(sections.dilemma, '精力已满。');
      expect(sections.options, '- 直接接\n- 先验证');
      expect(sections.choice, '先做两周验证。');
      expect(sections.expectation, '两周后看清投入。');
      expect(sections.aiAuditSummary, '取舍理由：验证成本低。');
    });
  });

  group('extractPrincipleScenario', () {
    test('优先取「适用场景」小节并折叠为一行', () {
      final markdown = PrincipleDecisionHelper.buildPrincipleMarkdown(
        title: '小步快跑',
        scenario: '不确定方向时，\n先做最小可逆验证。\n\n再决定要不要加码。',
        boundary: '不可逆的高风险决定不适用。',
      );

      expect(
        PrincipleDecisionHelper.extractPrincipleScenario(markdown),
        '不确定方向时， 先做最小可逆验证。 再决定要不要加码。',
      );
    });

    test('小节内遇到下一个标题或纯标签行即停止', () {
      expect(
        PrincipleDecisionHelper.extractPrincipleScenario(
          '### 适用场景：\n先算现金流。\n\n### 边界与例外\n不适用。',
        ),
        '先算现金流。',
      );
      expect(
        PrincipleDecisionHelper.extractPrincipleScenario(
          '### 适用场景\n先算现金流。\n#原则 #原则状态/草案\n',
        ),
        '先算现金流。',
      );
    });

    test('没有「适用场景」时回退第一段正文并去掉标签', () {
      expect(
        PrincipleDecisionHelper.extractPrincipleScenario(
          '## 小步快跑\n\n#原则/方法论 #原则状态/草案\n\n'
          '不确定方向时先做最小验证， #踩坑\n再决定要不要加码。\n\n第二段不算。',
        ),
        '不确定方向时先做最小验证， 再决定要不要加码。',
      );
    });

    test('只有标题和标签（或空串）时返回空串', () {
      expect(
        PrincipleDecisionHelper.extractPrincipleScenario(
          '## 小步快跑\n\n#原则 #原则状态/草案',
        ),
        '',
      );
      expect(PrincipleDecisionHelper.extractPrincipleScenario(''), '');
      expect(
        PrincipleDecisionHelper.extractPrincipleScenario('### 适用场景'),
        '',
      );
    });

    test('单行原则（无 ## 标题）不会把标题当场景复读', () {
      expect(
        PrincipleDecisionHelper.extractPrincipleScenario(
          '睡前不刷短视频\n#原则',
        ),
        '',
      );
      expect(
        PrincipleDecisionHelper.extractPrincipleScenario(
          '睡前不刷短视频 #原则',
        ),
        '',
      );
    });
  });
}
