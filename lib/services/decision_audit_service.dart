import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:inkpaper/models/app_config_model.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/principle_decision_models.dart';
import 'package:inkpaper/services/deepseek_api_service.dart';
import 'package:inkpaper/utils/memos_content_helper.dart';
import 'package:inkpaper/utils/notes_context_builder.dart';
import 'package:inkpaper/utils/principle_decision_helper.dart';

/// 一轮审视对话（多轮追问时按顺序回放）。
class DecisionAuditTurn {
  const DecisionAuditTurn({
    required this.role,
    required this.content,
    this.reasoning = '',
  });

  /// `user` 或 `assistant`。
  final String role;

  final String content;

  /// 该轮回复的思考过程（没有就是空串）。
  final String reasoning;
}

/// 编号 `[P#]` → 生效原则笔记的对照表。
///
/// 模型只被允许引用这里真实存在的编号，解析回复时也拿它过滤幻觉编号。
class DecisionAuditPrincipleSource {
  const DecisionAuditPrincipleSource({
    required this.code,
    required this.noteId,
    required this.title,
    this.categoryPath,
  });

  /// 注入提示词时使用的编号，如 `P1`。
  final String code;

  final String noteId;
  final String title;

  /// 原则分类路径（`#原则/分类/子分类`），未分类时为 null。
  final String? categoryPath;
}

/// 编号 `[N#]` → 历史笔记的对照表。
class DecisionAuditNoteSource {
  const DecisionAuditNoteSource({
    required this.code,
    required this.noteId,
    required this.title,
    required this.createdAt,
  });

  /// 注入提示词时使用的编号，如 `N1`。
  final String code;

  final String noteId;
  final String title;
  final DateTime createdAt;
}

/// 一次审视的上下文快照。
///
/// 追问复用同一个快照：原则与历史记录的编号、正文、截断状态都不会漂移，
/// 用户追问「为什么说会违背 P2」时模型仍然找得到 P2。
class DecisionAuditContextSnapshot {
  const DecisionAuditContextSnapshot({
    required this.systemPrompt,
    required this.contextPrompt,
    required this.principleSources,
    required this.noteSources,
    this.principlesTruncated = false,
    this.notesTruncated = false,
    this.totalActivePrinciples = 0,
  });

  final String systemPrompt;
  final String contextPrompt;
  final List<DecisionAuditPrincipleSource> principleSources;
  final List<DecisionAuditNoteSource> noteSources;

  /// 生效原则是否因字数预算被截断。
  final bool principlesTruncated;

  /// 历史记录是否因字数预算 / 条数上限被截断。
  final bool notesTruncated;

  /// 截断前的生效原则总数。
  final int totalActivePrinciples;

  /// 按编号取原则来源（大小写不敏感）。
  DecisionAuditPrincipleSource? principleForCode(String code) {
    final normalized = code.trim().toUpperCase();
    for (final source in principleSources) {
      if (source.code.trim().toUpperCase() == normalized) {
        return source;
      }
    }
    return null;
  }
}

/// 模型回复拆出的三段结构。
///
/// 模型偶尔漏写标题，这时三段都为空、完整正文仍保留在
/// [DecisionAuditResult.rawText] 里，界面照常展示原始回复。
class DecisionAuditSections {
  const DecisionAuditSections({
    this.matchedPrinciples = '',
    this.potentialViolations = '',
    this.blindSpotQuestions = '',
  });

  /// 【命中的生效原则】
  final String matchedPrinciples;

  /// 【潜在违背与历史老坑】
  final String potentialViolations;

  /// 【盲区反问】
  final String blindSpotQuestions;

  bool get hasStructuredSections =>
      matchedPrinciples.isNotEmpty ||
      potentialViolations.isNotEmpty ||
      blindSpotQuestions.isNotEmpty;
}

/// 一次审视 / 追问的结果。
class DecisionAuditResult {
  const DecisionAuditResult({
    required this.rawText,
    required this.sections,
    this.contextSnapshot,
    this.reasoning = '',
    this.matchedPrincipleIds = const [],
    this.violatedPrincipleIds = const [],
    this.error,
    this.isAiNotConfigured = false,
  });

  factory DecisionAuditResult.error(
    String message, {
    bool isAiNotConfigured = false,
    DecisionAuditContextSnapshot? contextSnapshot,
  }) =>
      DecisionAuditResult(
        rawText: '',
        sections: const DecisionAuditSections(),
        contextSnapshot: contextSnapshot,
        error: message,
        isAiNotConfigured: isAiNotConfigured,
      );

  final String rawText;
  final DecisionAuditSections sections;
  final DecisionAuditContextSnapshot? contextSnapshot;

  /// 模型的思考过程（推理型模型才有，可能为空）。
  final String reasoning;

  /// 回复里真实存在、且被判定为「遵循」的原则 noteId。
  final List<String> matchedPrincipleIds;

  /// 回复里真实存在、且被判定为「可能违背」的原则 noteId。
  final List<String> violatedPrincipleIds;

  final String? error;

  /// AI 未配置（区别于网络 / 服务端错误，界面可以引导去设置页）。
  final bool isAiNotConfigured;

  bool get isError => error != null;

  bool get principlesTruncated => contextSnapshot?.principlesTruncated ?? false;

  /// 转成决策笔记「关联原则」区块可直接使用的链接。
  ///
  /// 违背优先：同一原则既被列为命中又被列为潜在违背时，只保留违背一条。
  List<PrincipleLinkItem> toRecommendedLinks() {
    final links = <PrincipleLinkItem>[];
    final used = <String>{};
    for (final rawId in violatedPrincipleIds) {
      final id = rawId.trim();
      if (id.isEmpty || !used.add(id)) {
        continue;
      }
      links.add(
        PrincipleLinkItem(
          principleId: id,
          title: _titleFor(id),
          kind: PrincipleRelationKind.violated,
        ),
      );
    }
    for (final rawId in matchedPrincipleIds) {
      final id = rawId.trim();
      if (id.isEmpty || !used.add(id)) {
        continue;
      }
      links.add(
        PrincipleLinkItem(
          principleId: id,
          title: _titleFor(id),
        ),
      );
    }
    return links;
  }

  /// 适合写进决策笔记 `### AI 原则审视摘要` 的精简文本。
  ///
  /// 结构化三段都在时保留三段（空段省略）；模型没按标题输出时退回原始回复。
  String buildSummaryForNote() {
    if (!sections.hasStructuredSections) {
      return rawText.trim();
    }
    final blocks = <String>[];
    void append(String title, String body) {
      final text = body.trim();
      if (text.isEmpty) {
        return;
      }
      blocks.add('$title\n$text');
    }

    append('【命中的生效原则】', sections.matchedPrinciples);
    append('【潜在违背与历史老坑】', sections.potentialViolations);
    append('【盲区反问】', sections.blindSpotQuestions);
    return blocks.join('\n\n').trim();
  }

  String _titleFor(String id) {
    final principleSources = contextSnapshot?.principleSources ??
        const <DecisionAuditPrincipleSource>[];
    final normalized = id.toUpperCase();
    for (final source in principleSources) {
      if (source.noteId == id ||
          source.code.trim().toUpperCase() == normalized) {
        return source.title;
      }
    }
    return '';
  }
}

/// 决策前 AI 原则审视引擎。
///
/// 站在「魔鬼代言人」的位置上，用用户自己写下的生效原则与历史记录（踩坑、
/// 旧决策）去审视一个还没做出的决定。实现完全复用 [DeepSeekApiService] 与
/// [NotesContextBuilder]，不引入网络或存储新依赖，也不碰任何界面。
class DecisionAuditService {
  const DecisionAuditService({http.Client? client}) : _client = client;

  /// 单次输出上限（思考 + 正文合计，官方 chat 接口上限）。
  static const int maxOutputTokens = 8192;

  /// 生效原则的正文预算。超过时按关键词相关度 + 置顶优先截断。
  static const int maxPrincipleChars = 14000;

  /// 历史记录的正文预算。
  static const int maxRelatedNotesChars = 12000;

  /// 追问时最多带回的对话轮数（一轮 = user + assistant）。
  static const int maxHistoryTurns = 5;

  static const double _temperature = 0.5;

  static const int _maxRelatedNotes = 30;

  /// 测试注入点：为 null 时由 [DeepSeekApiService] 每次请求自建 client。
  final http.Client? _client;

  /// 审视用的系统提示词：达利欧式的极度求真 + 魔鬼代言人。
  ///
  /// 强证据约束是硬要求：模型只能引用本次真实注入的 `[P#]` / `[N#]`，
  /// 三段标题也必须逐字使用，界面才能稳定拆段。
  static const String systemPrompt = '''
你是 InkPaper 的决策审视顾问，扮演达利欧式的「魔鬼代言人」：极度求真、极度透明，只站在证据一边，不负责让用户舒服。

用户正面临一个还没做出的决定，会把两类材料交给你：
- 【生效原则】：用户自己写下、当前生效的原则，编号 [P1]、[P2]……
- 【历史记录】：与本次困境相关的踩坑、旧决策与旧笔记，编号 [N1]、[N2]……

你的任务不是替用户把决定合理化，而是抢先找出他可能不愿面对的事实：哪条原则会被违背、历史上同样的坑踩过几次、这一次他忽略了什么。

一、证据规则（最重要）
1. 只能引用本次材料里真实存在的 [P#] 与 [N#]。禁止编造编号、事件、人物、数字、时间与动机；材料里没有的内容，直接写「材料里没有记录」。
2. 每条判断后面必须紧跟证据编号，例如「[P1]」「[N3]」。没有证据支撑的句子不要写。
3. 引用必须真的支持该判断，不能因为出现了同一个词就引用。
4. 只有一条记录支持时，要说明这是单次记录，不能称为「一直如此」。
5. 不要从用户没提到某件事，推断这件事从未发生；材料可能因字数上限被截断，截断状态会在材料里写明，不要假设没看到的内容不存在。
6. 用户的原则之间可能互相冲突。冲突时指出冲突本身，不要替用户排序，也不要把某条原则说成绝对的。

二、输出结构（必须逐字使用以下三个标题，不增删、不改名、不加序号）
【命中的生效原则】
列出与本次困境直接相关的生效原则，逐条说明它为什么适用于当前情境，并标注 [P#]。没有相关原则时写「没有命中的生效原则」。

【潜在违背与历史老坑】
这是本次输出的重点。逐条指出这个决定最可能违背哪条原则（标注 [P#]），以及历史上出现过、与当前情境同构的踩坑或旧决策（标注 [N#]）。每条尽量写清「当时的做法 → 结果 → 对当下意味着什么」。宁可尖锐，但必须落在具体行为、选择和结果上，不给用户的人格下判决。

【盲区反问】
用 2 至 4 个问题逼用户面对盲区：他回避了什么、哪个假设还没有验证、最坏情况能否承受、如果一年后回看会怎么评价这个决定。问题必须针对本次困境，不要写通用格言，也不要自问自答。

三、表达规则
1. 中文，第二人称「你」，纯文本分段；不要 Markdown 标题或代码块，不要复述材料。
2. 不说安慰话，不写「加油」「相信自己」，不刻意制造金句。
3. 不确定时直接说不确定，不要用漂亮话填空；证据不足就少说一条。
4. 全文控制在 700 字以内，最后一句必须完整，并以句号结束。''';

  /// 校验 AI 配置；已配置返回 null。
  ///
  /// 与 AiInsightService 保持同一套语义，但密钥走
  /// [AppConfig.sanitizeApiKey]：只粘了零宽字符或 Bearer 前缀的密钥不应被
  /// 判成「没填」。
  static String? validateConfig(AppConfig config) {
    if (!config.aiEnabled) {
      return 'AI 功能还没开启：请到「设置 → AI 设置」打开开关并填写 API 地址和密钥。';
    }
    if (config.aiApiUrl?.trim().isEmpty ?? true) {
      return '还没有配置 AI 接口地址，请到「设置 → AI 设置」填写。';
    }
    if (AppConfig.sanitizeApiKey(config.aiApiKey ?? '').isEmpty) {
      return '还没有配置 AI 密钥，请到「设置 → AI 设置」填写。';
    }
    return null;
  }

  /// 拼出一次审视要用的上下文快照。
  ///
  /// 只注入「全库未删除 + 生效中」的原则：草案和已废弃原则参与审视会把
  /// 还没想清楚或已经推翻的判断当成标准，比不审视更糟。
  static DecisionAuditContextSnapshot buildContext({
    required String dilemma,
    required List<Note> allNotes,
    String? options,
    String? choice,
  }) {
    final query = '$dilemma ${options ?? ''} ${choice ?? ''}'.trim();
    final liveNotes = allNotes
        .where((note) => !note.isDeleted && note.deletedAt == null)
        .toList(growable: false);
    final principleNotes = liveNotes
        .where(
          (note) =>
              PrincipleDecisionHelper.isPrincipleNote(note) &&
              PrincipleDecisionHelper.getPrincipleStatus(note) ==
                  PrincipleStatus.active,
        )
        .toList(growable: false);
    // 决策笔记也属于「非原则笔记」：复盘过的旧决策正是最该召回的老坑。
    final historyNotes = liveNotes
        .where((note) => !PrincipleDecisionHelper.isPrincipleNote(note))
        .toList(growable: false);

    final orderedPrinciples = List<Note>.of(principleNotes)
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

    final entries = <_PrincipleEntry>[
      for (final note in orderedPrinciples) _PrincipleEntry.fromNote(note),
    ];
    final queryTerms = NotesContextBuilder.extractQueryTerms(query);
    var totalChars = 0;
    for (var index = 0; index < entries.length; index++) {
      totalChars += entries[index].renderBlock('P${index + 1}').length + 1;
    }

    var selected = entries;
    var principlesTruncated = false;
    if (totalChars > maxPrincipleChars) {
      final scores = <String, double>{
        for (final entry in entries)
          entry.note.id: _scorePrinciple(
            entry,
            queryTerms,
          ),
      };
      final ranked = List<_PrincipleEntry>.of(entries)
        ..sort((a, b) {
          final byScore = scores[b.note.id]!.compareTo(scores[a.note.id]!);
          if (byScore != 0) {
            return byScore;
          }
          // List.sort 不保证稳定，同分时显式保持「置顶 → 更新时间」顺序。
          if (a.note.isPinned != b.note.isPinned) {
            return a.note.isPinned ? -1 : 1;
          }
          final byTime = b.note.updatedAt.compareTo(a.note.updatedAt);
          if (byTime != 0) {
            return byTime;
          }
          return a.note.id.compareTo(b.note.id);
        });

      final picked = <_PrincipleEntry>[];
      var used = 0;
      for (final entry in ranked) {
        final cost = entry.renderBlock('P${picked.length + 1}').length + 1;
        // 预算再紧也至少保留一条：一条可引用的原则也好过空手审视。
        if (picked.isEmpty || used + cost <= maxPrincipleChars) {
          picked.add(entry);
          used += cost;
        }
      }
      selected = picked;
      principlesTruncated = selected.length < entries.length;
    }

    final principleSources = <DecisionAuditPrincipleSource>[];
    final principleBlocks = <String>[];
    for (var index = 0; index < selected.length; index++) {
      final entry = selected[index];
      final code = 'P${index + 1}';
      principleSources.add(
        DecisionAuditPrincipleSource(
          code: code,
          noteId: entry.note.id,
          title: entry.title,
          categoryPath: entry.categoryPath,
        ),
      );
      principleBlocks.add(entry.renderBlock(code));
    }

    final notesContext = NotesContextBuilder.buildForQuestion(
      historyNotes,
      query,
      maxCharacters: maxRelatedNotesChars,
      maxNotes: _maxRelatedNotes,
    );
    final titlesByNoteId = <String, String>{
      for (final note in historyNotes)
        note.id: PrincipleDecisionHelper.extractNoteTitle(note),
    };
    final noteSources = <DecisionAuditNoteSource>[];
    final noteBlocks = <String>[];
    for (final source in notesContext.sources) {
      final code = 'N${source.index}';
      noteSources.add(
        DecisionAuditNoteSource(
          code: code,
          noteId: source.noteId,
          title: titlesByNoteId[source.noteId] ?? '',
          createdAt: source.createdAt,
        ),
      );
      final tags = source.tags.isEmpty
          ? ''
          : ' ${source.tags.take(4).map((tag) => '#$tag').join(' ')}';
      noteBlocks.add(
        '[$code] ${_formatDate(source.createdAt)}$tags\n${source.text}',
      );
    }

    return DecisionAuditContextSnapshot(
      systemPrompt: systemPrompt,
      contextPrompt: _buildContextPrompt(
        dilemma: dilemma,
        options: options,
        choice: choice,
        principleBlocks: principleBlocks,
        noteBlocks: noteBlocks,
        principlesTruncated: principlesTruncated,
        totalActivePrinciples: entries.length,
        notesTruncated: notesContext.truncated,
      ),
      principleSources: principleSources,
      noteSources: noteSources,
      principlesTruncated: principlesTruncated,
      notesTruncated: notesContext.truncated,
      totalActivePrinciples: entries.length,
    );
  }

  /// 容错拆分三段。
  ///
  /// 兼容全角 / 半角标点、可选冒号、Markdown 粗体与标题符号。缺哪个标记
  /// 哪段就是空串，完整内容仍由调用方从 `rawText` 保留。
  static DecisionAuditSections parseSections(String rawText) {
    if (rawText.trim().isEmpty) {
      return const DecisionAuditSections();
    }
    final markers = <_SectionMarker>[];
    void collect(RegExp pattern, String key) {
      final match = pattern.firstMatch(rawText);
      if (match != null) {
        markers.add(
          _SectionMarker(start: match.start, contentStart: match.end, key: key),
        );
      }
    }

    collect(_matchedHeader, _matchedKey);
    collect(_violationHeader, _violationKey);
    collect(_blindSpotHeader, _blindSpotKey);
    if (markers.isEmpty) {
      return const DecisionAuditSections();
    }
    markers.sort((a, b) => a.start.compareTo(b.start));

    var matched = '';
    var violations = '';
    var blindSpot = '';
    final seen = <String>{};
    for (var index = 0; index < markers.length; index++) {
      final marker = markers[index];
      if (!seen.add(marker.key)) {
        continue;
      }
      final end = index + 1 < markers.length
          ? markers[index + 1].start
          : rawText.length;
      final body = rawText.substring(marker.contentStart, end).trim();
      switch (marker.key) {
        case _matchedKey:
          matched = body;
        case _violationKey:
          violations = body;
        case _blindSpotKey:
          blindSpot = body;
      }
    }
    return DecisionAuditSections(
      matchedPrinciples: matched,
      potentialViolations: violations,
      blindSpotQuestions: blindSpot,
    );
  }

  /// 从回复中提取「命中的」与「可能违背的」原则（真实 noteId）。
  ///
  /// 只保留 [sources] 里真实存在的编号：模型编造 `[P99]` 必须被丢掉，
  /// 否则会生成指向不存在笔记的关联链接。违背优先于遵循。
  static ({List<String> matchedIds, List<String> violatedIds})
      extractReferencedPrinciples(
    String rawText,
    DecisionAuditSections sections,
    List<DecisionAuditPrincipleSource> sources,
  ) {
    final noteIdByCode = <String, String>{
      for (final source in sources)
        source.code.trim().toUpperCase(): source.noteId,
    };
    List<String> idsIn(String text) {
      final ids = <String>[];
      final seen = <String>{};
      for (final group in _referenceGroup.allMatches(text)) {
        final body = group.group(1) ?? '';
        for (final token in _principleCode.allMatches(body)) {
          final id = noteIdByCode['P${token.group(1)}'];
          if (id == null || !seen.add(id)) {
            continue;
          }
          ids.add(id);
        }
      }
      return ids;
    }

    // 调用方传进来的 sections 若是旧版本拆不出来，兜底按原始文本再拆一次。
    final parsed =
        sections.hasStructuredSections ? sections : parseSections(rawText);
    final violated = idsIn(parsed.potentialViolations);
    final violatedSet = violated.toSet();
    final matched = idsIn(
      parsed.matchedPrinciples,
    ).where((id) => !violatedSet.contains(id)).toList(growable: false);
    return (matchedIds: matched, violatedIds: violated);
  }

  /// 审视一个还没做出的决定。
  Future<DecisionAuditResult> audit({
    required AppConfig config,
    required String dilemma,
    required List<Note> allNotes,
    String? options,
    String? choice,
    void Function(String delta, {required bool reasoning})? onProgress,
  }) async {
    final configError = validateConfig(config);
    if (configError != null) {
      return DecisionAuditResult.error(
        configError,
        isAiNotConfigured: true,
      );
    }
    final trimmedDilemma = dilemma.trim();
    if (trimmedDilemma.isEmpty) {
      return DecisionAuditResult.error('请先描述你要做的决定，再开始审视。');
    }

    final snapshot = buildContext(
      dilemma: trimmedDilemma,
      allNotes: allNotes,
      options: options,
      choice: choice,
    );
    try {
      final messages = <Map<String, String>>[
        DeepSeekApiService.buildSystemMessage(snapshot.systemPrompt),
        DeepSeekApiService.buildUserMessage(snapshot.contextPrompt),
      ];
      final reply = await _complete(
        config: config,
        messages: messages,
        onProgress: onProgress,
      );
      final content = (reply.content ?? '').trim();
      if (content.isEmpty) {
        return DecisionAuditResult.error(
          reply.error ?? 'AI 没有返回内容，请稍后重试',
          contextSnapshot: snapshot,
        );
      }
      return _buildResult(content, reply.reasoning, snapshot);
    } on Object catch (error) {
      return DecisionAuditResult.error(
        'AI 原则审视失败：$error',
        contextSnapshot: snapshot,
      );
    }
  }

  /// 基于同一份快照追问，原则与历史编号不漂移。
  Future<DecisionAuditResult> followUp({
    required AppConfig config,
    required DecisionAuditContextSnapshot contextSnapshot,
    required List<DecisionAuditTurn> history,
    required String question,
    void Function(String delta, {required bool reasoning})? onProgress,
  }) async {
    final configError = validateConfig(config);
    if (configError != null) {
      return DecisionAuditResult.error(
        configError,
        isAiNotConfigured: true,
        contextSnapshot: contextSnapshot,
      );
    }
    final trimmedQuestion = question.trim();
    if (trimmedQuestion.isEmpty) {
      return DecisionAuditResult.error(
        '请输入你想追问的问题。',
        contextSnapshot: contextSnapshot,
      );
    }

    try {
      final messages = <Map<String, String>>[
        DeepSeekApiService.buildSystemMessage(contextSnapshot.systemPrompt),
        DeepSeekApiService.buildUserMessage(contextSnapshot.contextPrompt),
        for (final turn in _recentTurns(history))
          if (turn.role == 'assistant')
            DeepSeekApiService.buildAssistantMessage(turn.content.trim())
          else
            DeepSeekApiService.buildUserMessage(turn.content.trim()),
        DeepSeekApiService.buildUserMessage(trimmedQuestion),
      ];
      final reply = await _complete(
        config: config,
        messages: messages,
        onProgress: onProgress,
      );
      final content = (reply.content ?? '').trim();
      if (content.isEmpty) {
        return DecisionAuditResult.error(
          reply.error ?? 'AI 没有返回内容，请稍后重试',
          contextSnapshot: contextSnapshot,
        );
      }
      return _buildResult(content, reply.reasoning, contextSnapshot);
    } on Object catch (error) {
      return DecisionAuditResult.error(
        'AI 原则审视失败：$error',
        contextSnapshot: contextSnapshot,
      );
    }
  }

  static DecisionAuditResult _buildResult(
    String content,
    String reasoning,
    DecisionAuditContextSnapshot snapshot,
  ) {
    final sections = parseSections(content);
    final references = extractReferencedPrinciples(
      content,
      sections,
      snapshot.principleSources,
    );
    return DecisionAuditResult(
      rawText: content,
      sections: sections,
      contextSnapshot: snapshot,
      reasoning: reasoning.trim(),
      matchedPrincipleIds: references.matchedIds,
      violatedPrincipleIds: references.violatedIds,
    );
  }

  /// 流式优先，失败时按 AiInsightService 的套路降级补救。
  ///
  /// 三种失败各走一条路：网关不支持 SSE 退回普通请求；思考把额度吃光
  /// （`finish_reason=length`）关掉思考重来；密钥 / 网络错误重试也没用，
  /// 直接把错误带回去。思考链在降级时也保留下来。
  Future<AiChatReply> _complete({
    required AppConfig config,
    required List<Map<String, String>> messages,
    void Function(String delta, {required bool reasoning})? onProgress,
  }) async {
    final service = DeepSeekApiService(
      apiUrl: (config.aiApiUrl ?? '').trim(),
      apiKey: (config.aiApiKey ?? '').trim(),
      model: config.aiModel,
      client: _client,
    );

    final streamed = await service.chatStreamed(
      messages: messages,
      temperature: _temperature,
      maxTokens: maxOutputTokens,
      onDelta: onProgress,
    );
    if (_isUsable(streamed)) {
      return streamed;
    }

    final plain = await service.chatDetailed(
      messages: messages,
      temperature: _temperature,
      maxTokens: maxOutputTokens,
    );
    if (_isUsable(plain)) {
      return _withReasoning(plain, fallback: streamed.reasoning);
    }

    final noThinking = await service.chatDetailed(
      messages: messages,
      temperature: _temperature,
      maxTokens: maxOutputTokens,
      thinking: false,
    );
    if (noThinking.hasContent) {
      final fallback =
          streamed.reasoning.isNotEmpty ? streamed.reasoning : plain.reasoning;
      return _withReasoning(noThinking, fallback: fallback);
    }
    if (plain.hasContent) {
      return _withReasoning(plain, fallback: streamed.reasoning);
    }
    if (streamed.hasContent) {
      return _withReasoning(streamed, fallback: plain.reasoning);
    }
    return AiChatReply(
      reasoning: streamed.reasoning.isNotEmpty
          ? streamed.reasoning
          : (plain.reasoning.isNotEmpty
              ? plain.reasoning
              : noThinking.reasoning),
      finishReason: noThinking.finishReason ??
          plain.finishReason ??
          streamed.finishReason,
      error: noThinking.error ?? plain.error ?? streamed.error,
    );
  }

  static bool _isUsable(AiChatReply reply) =>
      reply.hasContent && reply.finishReason != 'length' && !reply.incomplete;

  static AiChatReply _withReasoning(
    AiChatReply reply, {
    required String fallback,
  }) =>
      AiChatReply(
        content: reply.content,
        reasoning: reply.reasoning.trim().isEmpty ? fallback : reply.reasoning,
        finishReason: reply.finishReason,
        error: reply.error,
      );

  static List<DecisionAuditTurn> _recentTurns(List<DecisionAuditTurn> history) {
    final valid = history
        .where(
          (turn) =>
              (turn.role == 'user' || turn.role == 'assistant') &&
              turn.content.trim().isNotEmpty,
        )
        .toList(growable: false);
    const limit = maxHistoryTurns * 2;
    return valid.length > limit ? valid.sublist(valid.length - limit) : valid;
  }

  /// 关键词命中分（收益递减）+ 置顶加分。
  static double _scorePrinciple(
    _PrincipleEntry entry,
    List<String> terms,
  ) {
    var score = entry.note.isPinned ? 2.0 : 0.0;
    for (final term in terms) {
      final hits = _countOccurrences(entry.searchText, term);
      if (hits == 0) {
        continue;
      }
      score += 1 + (math.min(hits, 3) - 1) * 0.4;
    }
    return score;
  }

  static int _countOccurrences(String haystack, String needle) {
    if (needle.isEmpty) {
      return 0;
    }
    var count = 0;
    var index = haystack.indexOf(needle);
    while (index != -1 && count < 3) {
      count++;
      index = haystack.indexOf(needle, index + needle.length);
    }
    return count;
  }

  static String _buildContextPrompt({
    required String dilemma,
    required String? options,
    required String? choice,
    required List<String> principleBlocks,
    required List<String> noteBlocks,
    required bool principlesTruncated,
    required int totalActivePrinciples,
    required bool notesTruncated,
  }) {
    final buffer = StringBuffer()
      ..writeln('【决策困境】')
      ..writeln(dilemma.trim())
      ..writeln();

    final trimmedOptions = options?.trim() ?? '';
    if (trimmedOptions.isNotEmpty) {
      buffer
        ..writeln('【备选方案】')
        ..writeln(trimmedOptions)
        ..writeln();
    }
    final trimmedChoice = choice?.trim() ?? '';
    if (trimmedChoice.isNotEmpty) {
      buffer
        ..writeln('【当前倾向】')
        ..writeln(trimmedChoice)
        ..writeln();
    }

    if (principleBlocks.isEmpty) {
      buffer
        ..writeln('【生效原则】')
        ..writeln('（当前没有生效中的原则笔记）')
        ..writeln();
    } else {
      final coverage = principlesTruncated
          ? '（共 $totalActivePrinciples 条生效原则，因字数上限只注入置顶与最相关的 '
              '${principleBlocks.length} 条）'
          : '（共 ${principleBlocks.length} 条生效原则，全部列出）';
      buffer
        ..writeln('【生效原则】$coverage')
        ..writeln(principleBlocks.join('\n\n'))
        ..writeln();
    }

    if (noteBlocks.isEmpty) {
      buffer
        ..writeln('【历史记录】')
        ..writeln('（没有召回到相关的历史笔记）');
    } else {
      final coverage =
          notesTruncated ? '（按与本次困境的相关度召回，达到字数或条数上限后省略了其余记录）' : '（全部相关历史记录）';
      buffer
        ..writeln('【历史记录】$coverage')
        ..writeln(noteBlocks.join('\n\n'));
    }
    return buffer.toString().trim();
  }

  static String _formatDate(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)}';
  }

  static const String _matchedKey = 'matched';
  static const String _violationKey = 'violation';
  static const String _blindSpotKey = 'blindSpot';

  static final RegExp _matchedHeader = _headerPattern('命中的生效原则');
  static final RegExp _violationHeader = _headerPattern('潜在违背与历史老坑');
  static final RegExp _blindSpotHeader = _headerPattern('盲区反问');

  static RegExp _headerPattern(String title) => RegExp(
        r'(?:^|\n)[ \t]*(?:#{1,6}[ \t]*)?(?:\*\*)?[ \t]*[【\[]?[ \t]*'
        '$title'
        r'[ \t]*[】\]]?[ \t]*(?:\*\*)?[ \t]*[:：]?[ \t]*',
      );

  /// `[P1]` / `[P1, P2]` / `[P1][P2]` / `【P1】` 里的整组编号。
  static final RegExp _referenceGroup = RegExp(r'[\[【]([^\[\]【】]*)[\]】]');

  /// 组内单个编号。
  static final RegExp _principleCode = RegExp(r'[Pp]\s*(\d+)');
}

/// 一条待注入的生效原则（预渲染，便于估预算与排序）。
class _PrincipleEntry {
  _PrincipleEntry({
    required this.note,
    required this.title,
    required this.categoryPath,
    required this.body,
  }) : searchText = '$title\n$body\n${categoryPath ?? ''}'.toLowerCase();

  factory _PrincipleEntry.fromNote(Note note) {
    final body = MemosContentHelper.removeMarkdownImages(note.content)
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    return _PrincipleEntry(
      note: note,
      title: PrincipleDecisionHelper.extractNoteTitle(note),
      categoryPath: PrincipleDecisionHelper.extractPrincipleCategoryPath(note),
      body: body,
    );
  }

  final Note note;
  final String title;
  final String? categoryPath;
  final String body;
  final String searchText;

  String renderBlock(String code) {
    final category = categoryPath?.trim() ?? '';
    final suffix = category.isEmpty ? '' : '（分类：$category）';
    return '[$code] $title$suffix\n$body';
  }
}

/// 三段标题在原文中的位置。
class _SectionMarker {
  const _SectionMarker({
    required this.start,
    required this.contentStart,
    required this.key,
  });

  final int start;
  final int contentStart;
  final String key;
}
