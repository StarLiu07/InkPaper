import 'package:inkpaper/models/note_model.dart';

/// 「原则 / 决策」两种笔记共用的标签字面量。
///
/// 路线 A 不新增数据库表：原则与决策都是普通笔记，靠标签与 Markdown 小节
/// 结构区分。标签一旦写死在各处，改一个字就得全库搜索，所以统一放这里。
abstract final class PrincipleDecisionTags {
  /// 原则笔记的根标签。
  static const String principleRoot = '原则';

  /// 决策笔记的根标签。
  static const String decisionRoot = '决策';

  /// 原则状态标签前缀，写作 `#原则状态/草案`。
  static const String principleStatusPrefix = '原则状态/';

  /// 原则状态：草案（还没想清楚，不进决策选择列表）。
  static const String principleStatusDraft = '原则状态/草案';

  /// 原则状态：已废弃（保留历史，不再被引用）。
  static const String principleStatusDeprecated = '原则状态/已废弃';

  /// 决策状态标签前缀，写作 `#决策状态/待复盘`。
  static const String decisionStatusPrefix = '决策状态/';

  /// 决策状态：待复盘（默认状态）。
  static const String decisionStatusPending = '决策状态/待复盘';

  /// 决策状态：已复盘。
  static const String decisionStatusReviewed = '决策状态/已复盘';
}

/// 原则状态。[active] 是缺省状态（不写标签）。
enum PrincipleStatus {
  /// 草案。
  draft,

  /// 生效中。
  active,

  /// 已废弃。
  deprecated,
}

/// 决策状态。
enum DecisionStatus {
  /// 待复盘。
  pendingReview,

  /// 已复盘。
  reviewed,
}

/// 决策与某条原则的关系。
enum PrincipleRelationKind {
  /// 遵循（决策符合该原则）。
  followed,

  /// 破例（决策偏离该原则，需要写原因）。
  violated,
}

/// 复盘时的四象限归因：决策质量 × 结果好坏。
///
/// 分开看「决策」与「结果」是整套系统的核心：好决策也可能撞上坏结果，
/// 只有把二者拆开，才不会用运气去改写原则。
enum DecisionAttribution {
  /// 好决策 × 好结果。
  goodDecisionGoodOutcome,

  /// 好决策 × 坏结果（运气/外部噪音）。
  goodDecisionBadOutcome,

  /// 坏决策 × 好结果（幸存者偏差）。
  badDecisionGoodOutcome,

  /// 坏决策 × 坏结果（需修订原则）。
  badDecisionBadOutcome;

  /// 写进 Markdown 的归因文案。
  String get markdownLabel => switch (this) {
        DecisionAttribution.goodDecisionGoodOutcome => '好决策 × 好结果',
        DecisionAttribution.goodDecisionBadOutcome => '好决策 × 坏结果（运气/外部噪音）',
        DecisionAttribution.badDecisionGoodOutcome => '坏决策 × 好结果（幸存者偏差）',
        DecisionAttribution.badDecisionBadOutcome => '坏决策 × 坏结果（需修订原则）',
      };

  /// 容错解析归因文案：兼容中文全称/简称与英文，识别不了返回 `null`。
  ///
  /// 用户随时可能手改正文（把 `好决策 × 好结果` 改成 `好决策/好结果`、
  /// 或者整段重写只剩关键词），这里只做「能找到就认」的语法糖，绝不抛异常。
  static DecisionAttribution? tryParse(String raw) {
    final text = raw.trim().toLowerCase();
    if (text.isEmpty) {
      return null;
    }

    final decisionIsGood = _detectGood(text, const [
      '坏决策',
      'bad decision',
      'bad_decision',
    ], const [
      '好决策',
      'good decision',
      'good_decision',
    ]);
    final outcomeIsGood = _detectGood(text, const [
      '坏结果',
      'bad outcome',
      'bad result',
    ], const [
      '好结果',
      'good outcome',
      'good result',
    ]);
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

  /// 先看坏词再看好词：`坏决策` 里并不包含 `好决策`，但英文 `bad/good`
  /// 与中文混排时先判坏词能保证「两种词同时出现」时按更悲观的算。
  static bool? _detectGood(
    String text,
    List<String> negativeTerms,
    List<String> positiveTerms,
  ) {
    for (final term in negativeTerms) {
      if (text.contains(term)) {
        return false;
      }
    }
    for (final term in positiveTerms) {
      if (text.contains(term)) {
        return true;
      }
    }
    return null;
  }
}

/// 决策正文里一条「关联原则」引用。
class PrincipleLinkItem {
  const PrincipleLinkItem({
    required this.principleId,
    this.title = '',
    this.kind = PrincipleRelationKind.followed,
    this.exceptionReason = '',
  });

  /// 被引用的原则笔记 id。
  final String principleId;

  /// 引用时缓存的标题（原则改名后仍能展示旧标题）。
  final String title;

  /// 遵循还是破例。
  final PrincipleRelationKind kind;

  /// 破例原因（仅 [PrincipleRelationKind.violated] 有意义）。
  final String exceptionReason;

  PrincipleLinkItem copyWith({
    String? principleId,
    String? title,
    PrincipleRelationKind? kind,
    String? exceptionReason,
  }) =>
      PrincipleLinkItem(
        principleId: principleId ?? this.principleId,
        title: title ?? this.title,
        kind: kind ?? this.kind,
        exceptionReason: exceptionReason ?? this.exceptionReason,
      );
}

/// 一条原则的使用情况汇总。
class PrincipleUsageStats {
  const PrincipleUsageStats({
    required this.principleId,
    this.followedDecisions = const [],
    this.violatedDecisions = const [],
    this.violationReasonsByDecisionId = const {},
    this.evidenceNotes = const [],
  });

  /// 被统计的原则 id。
  final String principleId;

  /// 遵循了这条原则的决策（按 updatedAt 降序）。
  final List<Note> followedDecisions;

  /// 破例的决策（按 updatedAt 降序）。
  final List<Note> violatedDecisions;

  /// 决策 id → 破例原因。
  final Map<String, String> violationReasonsByDecisionId;

  /// 引用了这条原则、但本身不是决策的笔记（按 updatedAt 降序）。
  final List<Note> evidenceNotes;

  /// 遵循次数。
  int get followedCount => followedDecisions.length;

  /// 破例次数。
  int get violatedCount => violatedDecisions.length;

  /// 证据（非决策引用）条数。
  int get evidenceCount => evidenceNotes.length;
}

/// 原则分类树上的一个节点。
class PrincipleTreeNode {
  const PrincipleTreeNode({
    required this.segment,
    required this.fullPath,
    this.directPrinciples = const [],
    this.children = const [],
  });

  /// 本层分类名（根节点的未分类节点为 `''`）。
  final String segment;

  /// 从根到本节点的完整路径（未分类节点为 `''`）。
  final String fullPath;

  /// 直接挂在本节点下的原则。
  final List<Note> directPrinciples;

  /// 子分类（按 segment 字典序）。
  final List<PrincipleTreeNode> children;

  /// 本节点及所有子节点下的原则总数。
  int get totalCount =>
      directPrinciples.length +
      children.fold<int>(0, (sum, child) => sum + child.totalCount);
}
