import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inkpaper/models/app_config_model.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/principle_decision_models.dart';
import 'package:inkpaper/services/decision_audit_service.dart';

Note _note(
  String id,
  String content, {
  List<String> tags = const [],
  DateTime? createdAt,
  DateTime? updatedAt,
  bool isPinned = false,
  String rowStatus = 'NORMAL',
  DateTime? deletedAt,
}) =>
    Note(
      id: id,
      content: content,
      createdAt: createdAt ?? DateTime(2026),
      updatedAt: updatedAt ?? createdAt ?? DateTime(2026),
      tags: tags,
      isPinned: isPinned,
      rowStatus: rowStatus,
      deletedAt: deletedAt,
    );

AppConfig _config({
  bool enabled = true,
  String? url = 'https://api.deepseek.com',
  String? key = 'sk-test',
}) =>
    AppConfig(aiEnabled: enabled, aiApiUrl: url, aiApiKey: key);

String _ssePayload(Map<String, dynamic> payload) =>
    'data: ${jsonEncode(payload)}';

http.Response _sseReply({
  String content = '',
  String reasoning = '',
  String? finishReason = 'stop',
}) {
  final lines = <String>[];
  if (reasoning.isNotEmpty) {
    lines.add(
      _ssePayload({
        'choices': [
          {
            'delta': {'reasoning_content': reasoning},
            'finish_reason': null,
          },
        ],
      }),
    );
  }
  final delta = <String, dynamic>{};
  if (content.isNotEmpty) {
    delta['content'] = content;
  }
  lines.add(
    _ssePayload({
      'choices': [
        {'delta': delta, 'finish_reason': finishReason},
      ],
    }),
  );
  lines.add('data: [DONE]');
  return http.Response(
    '${lines.join('\n\n')}\n\n',
    200,
    headers: {'content-type': 'text/event-stream; charset=utf-8'},
  );
}

http.Response _jsonReply(
  String content, {
  String reasoning = '',
  String? finishReason = 'stop',
}) {
  final message = <String, dynamic>{'content': content};
  if (reasoning.isNotEmpty) {
    message['reasoning_content'] = reasoning;
  }
  return http.Response(
    jsonEncode({
      'choices': [
        {'message': message, 'finish_reason': finishReason},
      ],
    }),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

Map<String, dynamic> _decodeBody(http.Request request) =>
    jsonDecode(utf8.decode(request.bodyBytes)) as Map<String, dynamic>;

void main() {
  group('AI 配置校验', () {
    test('已配置返回 null，缺失项各有可读提示', () {
      expect(DecisionAuditService.validateConfig(_config()), isNull);
      expect(
        DecisionAuditService.validateConfig(_config(enabled: false)),
        contains('AI 功能还没开启'),
      );
      expect(
        DecisionAuditService.validateConfig(_config(url: '  ')),
        contains('接口地址'),
      );
      expect(
        DecisionAuditService.validateConfig(_config(key: '  ')),
        contains('密钥'),
      );
    });

    test('未配置 AI 时立即返回 isAiNotConfigured，且零网络请求', () async {
      var calls = 0;
      final service = DecisionAuditService(
        client: MockClient((request) async {
          calls++;
          return _jsonReply('不应被调用');
        }),
      );
      final notes = [
        _note(
          'p-1',
          '## 长期主义\n\n#原则/价值观\n\n以十年为尺度。',
          createdAt: DateTime(2025),
        ),
      ];

      final configs = [
        _config(enabled: false),
        _config(url: ''),
        _config(key: '   '),
      ];
      for (final config in configs) {
        final result = await service.audit(
          config: config,
          dilemma: '要不要换城市',
          allNotes: notes,
        );
        expect(result.isError, isTrue);
        expect(result.isAiNotConfigured, isTrue);
        expect(result.error, isNotEmpty);
      }
      expect(calls, 0);
    });
  });

  group('上下文构建', () {
    test('只注入生效原则，草案 / 已废弃 / 软删全部排除', () {
      final notes = [
        _note(
          'p-active-2',
          '## 先算最坏结果\n\n#原则/风险\n\n先确认最坏结果能承受。',
          createdAt: DateTime(2025, 1, 2),
        ),
        _note(
          'p-active-1',
          '## 长期主义\n\n#原则/价值观\n\n[![图](https://x/y.png)]\n\n以十年为尺度。',
          createdAt: DateTime(2025, 3),
        ),
        _note(
          'p-draft',
          '## 还没想清楚\n\n#原则/价值观 #原则状态/草案\n\n草案正文不应出现。',
          createdAt: DateTime(2025, 4),
        ),
        _note(
          'p-deprecated',
          '## 已经推翻\n\n#原则/价值观 #原则状态/已废弃\n\n废弃正文不应出现。',
          createdAt: DateTime(2025, 5),
        ),
        _note(
          'p-deleted',
          '## 删掉的原则\n\n#原则/价值观\n\n软删正文不应出现。',
          createdAt: DateTime(2025, 6),
          rowStatus: 'DELETED',
        ),
        _note(
          'p-trash',
          '## 回收站原则\n\n#原则/价值观\n\n回收站正文不应出现。',
          createdAt: DateTime(2025, 7),
          deletedAt: DateTime(2025, 8),
        ),
        _note(
          'n-1',
          '去年换城市时低估了通勤，后来每天多花两小时。',
          createdAt: DateTime(2024, 9),
        ),
      ];

      final snapshot = DecisionAuditService.buildContext(
        dilemma: '要不要换城市工作',
        allNotes: notes,
      );

      expect(
        snapshot.principleSources.map((source) => source.code),
        ['P1', 'P2'],
      );
      expect(
        snapshot.principleSources.map((source) => source.noteId),
        ['p-active-1', 'p-active-2'],
      );
      expect(snapshot.principleSources.first.title, '长期主义');
      expect(snapshot.principleSources.first.categoryPath, '价值观');
      expect(snapshot.totalActivePrinciples, 2);
      expect(snapshot.principlesTruncated, isFalse);
      expect(snapshot.principleForCode('p2')?.noteId, 'p-active-2');
      expect(snapshot.principleForCode('P99'), isNull);

      expect(snapshot.noteSources.map((source) => source.code), ['N1']);
      expect(snapshot.noteSources.single.noteId, 'n-1');
      expect(snapshot.noteSources.single.title, contains('换城市'));

      final prompt = snapshot.contextPrompt;
      expect(prompt, contains('[P1] 长期主义'));
      expect(prompt, contains('分类：价值观'));
      expect(prompt, contains('[N1]'));
      expect(prompt, contains('通勤'));
      for (final absent in ['草案正文', '废弃正文', '软删正文', '回收站正文']) {
        expect(prompt, isNot(contains(absent)), reason: absent);
      }
      expect(prompt, isNot(contains('y.png')));
    });

    test('生效原则超过 14000 字时按相关度 + 置顶截断并标记', () {
      final filler = '反复验证过的做法和边界说明。' * 60;
      final notes = [
        for (var index = 0; index < 18; index++)
          _note(
            'p-$index',
            '## 普通原则 $index\n\n#原则/通用\n\n$filler',
            createdAt: DateTime(2025).add(Duration(days: index)),
          ),
        _note(
          'p-pinned',
          '## 置顶的底线\n\n#原则/风险\n\n$filler',
          createdAt: DateTime(2024),
          isPinned: true,
        ),
        _note(
          'p-relevant',
          '## 换城市的经验\n\n#原则/生活\n\n换城市之前先算通勤和房租。'
              '换城市不是换工作。$filler',
          createdAt: DateTime(2024, 6),
        ),
        _note(
          'p-irrelevant',
          '## 与本次无关的旧原则\n\n#原则/通用\n\n$filler',
          createdAt: DateTime(2023),
        ),
      ];

      final snapshot = DecisionAuditService.buildContext(
        dilemma: '要不要换城市',
        allNotes: notes,
      );

      expect(snapshot.totalActivePrinciples, 21);
      expect(snapshot.principlesTruncated, isTrue);
      expect(snapshot.principleSources.length, lessThan(21));

      final ids =
          snapshot.principleSources.map((source) => source.noteId).toList();
      // 高相关与置顶必须优先入选，且排在最前面。
      expect(ids.first, 'p-relevant');
      expect(ids.take(2), containsAll(['p-relevant', 'p-pinned']));
      expect(ids, isNot(contains('p-irrelevant')));
      expect(
        snapshot.principleSources.map((source) => source.code),
        List<String>.generate(
          snapshot.principleSources.length,
          (index) => 'P${index + 1}',
        ),
      );

      expect(snapshot.contextPrompt, contains('因字数上限'));
      expect(
        snapshot.contextPrompt.length,
        lessThan(DecisionAuditService.maxPrincipleChars + 600),
      );
    });

    test('没有可用笔记时也能得到合法快照', () {
      final snapshot = DecisionAuditService.buildContext(
        dilemma: '要不要接受这份 offer',
        allNotes: const [],
      );
      expect(snapshot.principleSources, isEmpty);
      expect(snapshot.noteSources, isEmpty);
      expect(snapshot.contextPrompt, contains('当前没有生效中的原则笔记'));
      expect(snapshot.contextPrompt, contains('没有召回到相关的历史笔记'));
    });
  });

  group('audit：流式解析', () {
    test('解析三段、保留思考链、过滤幻觉编号、违背优先于遵循', () async {
      final notes = [
        _note(
          'p-1',
          '## 长期主义\n\n#原则/价值观\n\n以十年为尺度。',
          createdAt: DateTime(2025, 3),
        ),
        _note(
          'p-2',
          '## 不做无法回退的事\n\n#原则/风险\n\n先留后路。',
          createdAt: DateTime(2025, 2),
        ),
        _note(
          'n-1',
          '上次裸辞后三个月没找到工作，很焦虑。',
          createdAt: DateTime(2024, 5),
        ),
      ];
      const reply = '''
【命中的生效原则】
[P1] 这条原则直接对应长期收益；[P2] 也适用于回退成本。
[P1] 重复引用不重复计数。

【潜在违背与历史老坑】
[P2] 裸辞属于无法回退的决定。
[N1] 上次裸辞后三个月没找到工作。
[P99] 不存在的编号必须被丢弃。

【盲区反问】
如果半年没有收入，你能撑多久？
''';
      final requests = <Map<String, dynamic>>[];
      final service = DecisionAuditService(
        client: MockClient((request) async {
          requests.add(_decodeBody(request));
          return _sseReply(content: reply, reasoning: '先核对原则与历史记录。');
        }),
      );

      final result = await service.audit(
        config: _config(),
        dilemma: '要不要裸辞换方向',
        allNotes: notes,
      );

      expect(result.isError, isFalse);
      expect(result.reasoning, '先核对原则与历史记录。');
      expect(result.sections.hasStructuredSections, isTrue);
      expect(result.sections.matchedPrinciples, contains('[P1]'));
      expect(result.sections.potentialViolations, contains('[N1]'));
      expect(result.sections.blindSpotQuestions, contains('半年没有收入'));
      expect(result.matchedPrincipleIds, ['p-1']);
      expect(result.violatedPrincipleIds, ['p-2']);
      expect(result.rawText, reply.trim());
      expect(result.principlesTruncated, isFalse);

      final links = result.toRecommendedLinks();
      expect(links, hasLength(2));
      expect(links.first.principleId, 'p-2');
      expect(links.first.kind, PrincipleRelationKind.violated);
      expect(links.first.title, '不做无法回退的事');
      expect(links.last.principleId, 'p-1');
      expect(links.last.kind, PrincipleRelationKind.followed);
      expect(links.last.title, '长期主义');

      final summary = result.buildSummaryForNote();
      expect(summary, contains('【命中的生效原则】'));
      expect(summary, contains('【潜在违背与历史老坑】'));
      expect(summary, contains('【盲区反问】'));

      expect(requests, hasLength(1));
      final body = requests.single;
      expect(body['stream'], isTrue);
      expect(body['temperature'], 0.5);
      expect(body['max_tokens'], DecisionAuditService.maxOutputTokens);
      final messages = (body['messages'] as List).cast<Map<String, dynamic>>();
      expect(messages.first['role'], 'system');
      expect(messages.first['content'], DecisionAuditService.systemPrompt);
      expect(messages.last['content'], contains('要不要裸辞换方向'));
      expect(messages.last['content'], contains('[P1] 长期主义'));
      expect(messages.last['content'], contains('[N1]'));
    });

    test('模型没按标题输出时保留原始正文作为摘要', () async {
      const reply = '先说结论：这个决定在回避真正的问题。';
      final service = DecisionAuditService(
        client: MockClient((request) async => _sseReply(content: reply)),
      );

      final result = await service.audit(
        config: _config(),
        dilemma: '要不要继续这段合作',
        allNotes: [_note('n-1', '上次合作拖了半年才结束。', createdAt: DateTime(2024))],
      );

      expect(result.isError, isFalse);
      expect(result.sections.hasStructuredSections, isFalse);
      expect(result.rawText, reply);
      expect(result.buildSummaryForNote(), reply);
      expect(result.matchedPrincipleIds, isEmpty);
      expect(result.violatedPrincipleIds, isEmpty);
      expect(result.toRecommendedLinks(), isEmpty);
    });
  });

  group('audit：流式降级', () {
    test('流式只有思考没有正文时降级普通请求并保留思考链', () async {
      final requests = <Map<String, dynamic>>[];
      final service = DecisionAuditService(
        client: MockClient((request) async {
          final body = _decodeBody(request);
          requests.add(body);
          if (body['stream'] == true) {
            return _sseReply(reasoning: '我先想一想。');
          }
          return _jsonReply('【盲区反问】\n你怕的到底是失败还是别人的评价？');
        }),
      );

      final result = await service.audit(
        config: _config(),
        dilemma: '要不要拒绝这次晋升',
        allNotes: [
          _note('n-1', '上次升职后连续加班两个月，身体吃不消。', createdAt: DateTime(2024)),
        ],
      );

      expect(result.isError, isFalse);
      expect(result.reasoning, '我先想一想。');
      expect(result.rawText, contains('你怕的到底是失败'));
      expect(requests, hasLength(2));
      expect(requests.first['stream'], isTrue);
      expect(requests.last['stream'], isFalse);
      expect(requests.last['thinking'], isNull);
    });

    test('流式被 max_tokens 截断时关掉思考再补一次', () async {
      final requests = <Map<String, dynamic>>[];
      const fullReply = '''
【命中的生效原则】
[P1] 不透支身体。

【潜在违背与历史老坑】
[P1] 晋升后连续加班会直接违背它。
[N1] 上次熬夜赶工后病了两周。

【盲区反问】
你愿意为这次晋升付出的上限是什么？
''';
      final service = DecisionAuditService(
        client: MockClient((request) async {
          final body = _decodeBody(request);
          requests.add(body);
          if (body['stream'] == true) {
            return _sseReply(
              content: '【命中的生效原则】\n写到一半',
              reasoning: '先想。',
              finishReason: 'length',
            );
          }
          final thinking = body['thinking'];
          if (thinking is Map && thinking['type'] == 'disabled') {
            return _jsonReply(fullReply);
          }
          return _jsonReply(
            '【命中的生效原则】\n还是被截断',
            finishReason: 'length',
          );
        }),
      );

      final result = await service.audit(
        config: _config(),
        dilemma: '要不要接这次晋升',
        allNotes: [
          _note(
            'p-1',
            '## 不透支身体\n\n#原则/健康\n\n连续熬夜超过一周就停下。',
            createdAt: DateTime(2025),
          ),
          _note('n-1', '上次熬夜赶工后病了两周。', createdAt: DateTime(2024)),
        ],
      );

      expect(result.isError, isFalse);
      expect(result.rawText, fullReply.trim());
      expect(result.reasoning, '先想。');
      expect(result.violatedPrincipleIds, ['p-1']);
      expect(requests, hasLength(3));
      expect(requests[1]['thinking'], isNull);
      expect(requests[2]['thinking'], {'type': 'disabled'});
    });
  });

  group('followUp', () {
    test('沿用同一快照，历史超过 5 轮只发最近 5 轮', () async {
      final notes = [
        _note(
          'p-1',
          '## 长期主义\n\n#原则/价值观\n\n以十年为尺度。',
          createdAt: DateTime(2025),
        ),
        _note('n-1', '换工作时低估了通勤成本。', createdAt: DateTime(2024, 3)),
      ];
      final snapshot = DecisionAuditService.buildContext(
        dilemma: '要不要换城市工作',
        allNotes: notes,
      );
      final history = <DecisionAuditTurn>[
        const DecisionAuditTurn(role: 'assistant', content: '   '),
        for (var round = 1; round <= 6; round++) ...[
          DecisionAuditTurn(role: 'user', content: '问题 $round'),
          DecisionAuditTurn(role: 'assistant', content: '回答 $round'),
        ],
      ];
      final requests = <Map<String, dynamic>>[];
      final service = DecisionAuditService(
        client: MockClient((request) async {
          requests.add(_decodeBody(request));
          return _sseReply(
            content: '【潜在违背与历史老坑】\n[P1] 与长期目标冲突。',
          );
        }),
      );

      final result = await service.followUp(
        config: _config(),
        contextSnapshot: snapshot,
        history: history,
        question: '那具体怎么验证？',
      );

      expect(result.isError, isFalse);
      expect(result.contextSnapshot, same(snapshot));
      expect(result.violatedPrincipleIds, ['p-1']);
      expect(requests, hasLength(1));

      final messages =
          (requests.single['messages'] as List).cast<Map<String, dynamic>>();
      // 2 条固定上下文 + 最近 5 轮（10 条） + 本轮追问
      expect(messages, hasLength(13));
      expect(messages[0]['role'], 'system');
      expect(messages[0]['content'], snapshot.systemPrompt);
      expect(messages[1]['content'], snapshot.contextPrompt);
      expect(messages[2]['content'], '问题 2');
      expect(messages[3]['content'], '回答 2');
      for (var index = 2; index < 12; index++) {
        expect(messages[index]['role'], index.isEven ? 'user' : 'assistant');
      }
      expect(messages[11]['content'], '回答 6');
      expect(messages[12]['role'], 'user');
      expect(messages[12]['content'], '那具体怎么验证？');
    });

    test('追问同样受未配置 AI 保护，且快照原样带回', () async {
      final snapshot = DecisionAuditService.buildContext(
        dilemma: '要不要换工作',
        allNotes: const [],
      );
      var calls = 0;
      final service = DecisionAuditService(
        client: MockClient((request) async {
          calls++;
          return _jsonReply('不应被调用');
        }),
      );

      final result = await service.followUp(
        config: _config(enabled: false),
        contextSnapshot: snapshot,
        history: const [],
        question: '还有别的角度吗？',
      );

      expect(result.isError, isTrue);
      expect(result.isAiNotConfigured, isTrue);
      expect(result.contextSnapshot, same(snapshot));
      expect(calls, 0);
    });
  });

  group('容错解析', () {
    test('三段标题兼容粗体、全角冒号与 Markdown 标题', () {
      final sections = DecisionAuditService.parseSections(
        '**【命中的生效原则】**：\n[P1] 甲。\n\n'
        '### 潜在违背与历史老坑：\n[P2] 乙。\n\n'
        '[盲区反问]\n丙。',
      );
      expect(sections.matchedPrinciples, '[P1] 甲。');
      expect(sections.potentialViolations, '[P2] 乙。');
      expect(sections.blindSpotQuestions, '丙。');
      expect(sections.hasStructuredSections, isTrue);
    });

    test('提取支持 [P1, P2] / [P1][P2]，违背优先并过滤幻觉编号', () {
      const sources = [
        DecisionAuditPrincipleSource(code: 'P1', noteId: 'p1', title: '甲'),
        DecisionAuditPrincipleSource(code: 'P2', noteId: 'p2', title: '乙'),
        DecisionAuditPrincipleSource(code: 'P3', noteId: 'p3', title: '丙'),
      ];
      final sections = DecisionAuditService.parseSections(
        '【命中的生效原则】\n[P1, P3][P1]\n\n'
        '【潜在违背与历史老坑】\n[P2][P3] [P99]\n\n'
        '【盲区反问】\n然后呢？',
      );
      final references = DecisionAuditService.extractReferencedPrinciples(
        '',
        sections,
        sources,
      );
      expect(references.violatedIds, ['p2', 'p3']);
      expect(references.matchedIds, ['p1']);
    });

    test('大小写不敏感，P 与数字之间允许空格', () {
      const sources = [
        DecisionAuditPrincipleSource(code: 'P1', noteId: 'p1', title: '甲'),
      ];
      final sections = DecisionAuditService.parseSections(
        '【命中的生效原则】\n[p 1] 甲。',
      );
      final references = DecisionAuditService.extractReferencedPrinciples(
        '',
        sections,
        sources,
      );
      expect(references.matchedIds, ['p1']);
    });
  });

  group('异常兜底', () {
    test('MockClient 抛异常不向上冒泡，返回错误结果', () async {
      final service = DecisionAuditService(
        client: MockClient((request) async {
          throw Exception('boom');
        }),
      );

      final result = await service.audit(
        config: _config(),
        dilemma: '要不要换工作',
        allNotes: [
          _note('n-1', '换工作之前先算清楚现金流。', createdAt: DateTime(2024)),
        ],
      );

      expect(result.isError, isTrue);
      expect(result.error, contains('网络请求失败'));
      expect(result.contextSnapshot, isNotNull);
    });

    test('HTTP 500 优雅返回错误，不抛未捕获异常', () async {
      final service = DecisionAuditService(
        client: MockClient(
          (request) async => http.Response(
            jsonEncode({
              'error': {'message': '上游网关炸了'},
            }),
            500,
            headers: {'content-type': 'application/json; charset=utf-8'},
          ),
        ),
      );

      final result = await service.audit(
        config: _config(),
        dilemma: '要不要换工作',
        allNotes: [
          _note('n-1', '换工作之前先算清楚现金流。', createdAt: DateTime(2024)),
        ],
      );

      expect(result.isError, isTrue);
      expect(result.error, contains('上游网关炸了'));
    });

    test('空困境直接报错，不做网络请求', () async {
      var calls = 0;
      final service = DecisionAuditService(
        client: MockClient((request) async {
          calls++;
          return _sseReply(content: '不应被调用');
        }),
      );

      final result = await service.audit(
        config: _config(),
        dilemma: '   ',
        allNotes: const [],
      );

      expect(result.isError, isTrue);
      expect(result.error, contains('请先描述'));
      expect(calls, 0);
    });
  });
}
