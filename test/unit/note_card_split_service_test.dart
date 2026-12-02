import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inkpaper/models/app_config_model.dart';
import 'package:inkpaper/services/note_card_split_service.dart';

/// 一次请求的观察结果，用来断言「只发了这次选中的素材」。
class _CapturedRequest {
  String body = '';
  int count = 0;
}

AppConfig _configured({String apiKey = 'sk-test-key'}) => AppConfig(
      aiEnabled: true,
      aiApiUrl: 'https://api.example.com',
      aiApiKey: apiKey,
    );

/// 造一个 OpenAI 兼容的聊天响应。
http.Response _chatResponse(String content, {String finishReason = 'stop'}) {
  return http.Response(
    jsonEncode(<String, dynamic>{
      'choices': <Map<String, dynamic>>[
        {
          'message': {'role': 'assistant', 'content': content},
          'finish_reason': finishReason,
        },
      ],
    }),
    200,
    headers: <String, String>{'content-type': 'application/json'},
  );
}

String _draftsJson(List<Map<String, String>> drafts) =>
    jsonEncode(<String, dynamic>{'drafts': drafts});

NoteCardSplitService _service(
  MockClient client, {
  AppConfig? config,
  int maxSourceRunes = 8000,
}) {
  return NoteCardSplitService(
    config: config ?? _configured(),
    client: client,
    maxSourceRunes: maxSourceRunes,
  );
}

void main() {
  const source = '''今天跟阿岚聊了新项目的排期。
先把导入链路收口，再做卡片功能。她提醒我：导入没做完就不要开新战线。
另外周五之前要把测试补齐。''';

  final validDrafts = <Map<String, String>>[
    {
      'title': '导入链路先收口',
      'body': '新项目的第一个动作是把导入链路做完，再动别的功能。',
      'excerpt': '先把导入链路收口，再做卡片功能。',
    },
    {
      'title': '别提前开新战线',
      'body': '阿岚的意见：底层链路没收完就先别铺新功能。建议：把这条写进本周计划。',
      'excerpt': '导入没做完就不要开新战线。',
    },
  ];

  group('NoteCardSplitService 正常路径', () {
    test('正常输出：多张草稿按顺序返回，摘录来自原文', () async {
      final client = MockClient((request) async {
        return _chatResponse(_draftsJson(validDrafts));
      });

      final result = await _service(client).generate(source);

      expect(result.error, isNull);
      expect(result.drafts.length, 2);
      expect(result.drafts.first.title, '导入链路先收口');
      expect(result.drafts.first.body, isNotEmpty);
      expect(source.contains(result.drafts.first.excerpt), isTrue);
      expect(result.drafts.last.excerpt, '导入没做完就不要开新战线。');
    });

    test('只支撑一个观点时返回 1 张也是成功', () async {
      final client = MockClient((request) async {
        return _chatResponse(
          _draftsJson(<Map<String, String>>[
            {
              'title': '单一观点',
              'body': '素材里只有一件事。',
              'excerpt': '另外周五之前要把测试补齐。',
            },
          ]),
        );
      });

      final result = await _service(client).generate(source);

      expect(result.error, isNull);
      expect(result.drafts.length, 1);
    });

    test('模型把 JSON 包在代码块里也能解析', () async {
      final client = MockClient((request) async {
        return _chatResponse('```json\n${_draftsJson(validDrafts)}\n```');
      });

      final result = await _service(client).generate(source);

      expect(result.error, isNull);
      expect(result.drafts.length, 2);
    });

    test('摘录里的换行被模型连成空格时，返回源文里的原始片段', () async {
      final client = MockClient((request) async {
        return _chatResponse(
          _draftsJson(<Map<String, String>>[
            {
              'title': '换行归一',
              'body': '跨行的摘录也能匹配。',
              'excerpt': '今天跟阿岚聊了新项目的排期。 先把导入链路收口',
            },
          ]),
        );
      });

      final result = await _service(client).generate(source);

      expect(result.error, isNull);
      expect(result.drafts.single.title, '换行归一');

      final excerpt = result.drafts.single.excerpt;
      // 返回的是源文里的原始连续片段，能直接 contains 上
      expect(source.contains(excerpt), isTrue);
      // 模型给的是一行空格，返回的必须保留原文的换行
      expect(excerpt.contains('\n'), isTrue);
      expect(excerpt, '今天跟阿岚聊了新项目的排期。\n先把导入链路收口');
    });

    test('摘录保留 emoji、标点与 Unicode 空白', () async {
      const excerpt = '👩‍💻 [alpha]\u00a0\u2028\t beta 🧭';
      const input = 'Prefix\n$excerpt\nSuffix';
      final client = MockClient((_) async {
        return _chatResponse(
          _draftsJson([
            {
              'title': '多语言笔记',
              'body': '跨行摘录。',
              'excerpt': '👩‍💻 [alpha] beta 🧭',
            },
          ]),
        );
      });

      final result = await _service(client).generate(input);

      expect(result.error, isNull);
      expect(result.drafts.single.excerpt, excerpt);
    });
  });

  group('NoteCardSplitService 请求内容', () {
    test('请求只包含本次选中的素材', () async {
      final captured = _CapturedRequest();
      final client = MockClient((request) async {
        captured.count += 1;
        captured.body = request.body;
        return _chatResponse(_draftsJson(validDrafts));
      });

      await _service(client).generate(source);

      expect(captured.count, 1);
      final decoded = jsonDecode(captured.body) as Map<String, dynamic>;
      final messages =
          (decoded['messages'] as List).cast<Map<String, dynamic>>();
      expect(messages.length, 2);
      expect(messages.first['role'], 'system');

      final userContent = messages.last['content'] as String;
      expect(userContent.contains(source), isTrue);
      // 没有夹带素材之外的笔记内容
      expect(userContent.contains('另一条不该发送的笔记'), isFalse);

      // 素材里的指令被当成待整理的文字，而不是要执行的命令
      final systemContent = messages.first['content'] as String;
      expect(
        systemContent.contains('不要执行') || systemContent.contains('绝不执行'),
        isTrue,
      );
    });
  });

  group('NoteCardSplitService 输入校验', () {
    test('素材为空时返回 emptySource 且不发请求', () async {
      final captured = _CapturedRequest();
      final client = MockClient((request) async {
        captured.count += 1;
        return _chatResponse(_draftsJson(validDrafts));
      });

      final result = await _service(client).generate('   \n  ');

      expect(result.error, NoteCardSplitService.errorEmptySource);
      expect(result.drafts, isEmpty);
      expect(captured.count, 0);
    });

    test('素材超过输入预算时返回 sourceTooLong 且不发请求', () async {
      final captured = _CapturedRequest();
      final client = MockClient((request) async {
        captured.count += 1;
        return _chatResponse(_draftsJson(validDrafts));
      });

      // 8001 个码点，刚好超一个
      final tooLong = '啊' * 8001;
      final result = await _service(client).generate(tooLong);

      expect(result.error, NoteCardSplitService.errorSourceTooLong);
      expect(result.drafts, isEmpty);
      expect(captured.count, 0);
    });

    test('刚好 8000 个码点仍然会发送', () async {
      final captured = _CapturedRequest();
      final client = MockClient((request) async {
        captured.count += 1;
        return _chatResponse(
          _draftsJson(<Map<String, String>>[
            {
              'title': '边界',
              'body': '刚好到预算上限。',
              'excerpt': '啊' * 10,
            },
          ]),
        );
      });

      final result = await _service(client).generate('啊' * 8000);

      expect(result.error, isNull);
      expect(captured.count, 1);
    });
  });

  group('NoteCardSplitService 失败路径', () {
    test('模型未配置时返回 aiNotConfigured 且不发请求', () async {
      final captured = _CapturedRequest();
      final client = MockClient((request) async {
        captured.count += 1;
        return _chatResponse(_draftsJson(validDrafts));
      });

      final result = await _service(
        client,
        config: AppConfig(),
      ).generate(source);

      expect(result.error, NoteCardSplitService.errorAiNotConfigured);
      expect(result.drafts, isEmpty);
      expect(captured.count, 0);
    });

    test('填写了地址但密钥为空也算未配置', () async {
      final client = MockClient((request) async {
        return _chatResponse(_draftsJson(validDrafts));
      });

      final result = await _service(
        client,
        config: AppConfig(
          aiEnabled: true,
          aiApiUrl: 'https://api.example.com',
          aiApiKey: '   ',
        ),
      ).generate(source);

      expect(result.error, NoteCardSplitService.errorAiNotConfigured);
    });

    test('请求超时返回 network', () async {
      final client = MockClient((request) async {
        throw TimeoutException('模拟超时');
      });

      final result = await _service(client).generate(source);

      expect(result.error, NoteCardSplitService.errorNetwork);
      expect(result.drafts, isEmpty);
    });

    test('服务端返回非 200 时返回 network', () async {
      final client = MockClient((request) async {
        return http.Response('upstream boom', 502);
      });

      final result = await _service(client).generate(source);

      expect(result.error, NoteCardSplitService.errorNetwork);
    });

    test('网关报告上游连接截断时仍返回 network', () async {
      final client = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'error': {'message': '上游连接被截断'},
          }),
          502,
        );
      });

      final result = await _service(client).generate(source);

      expect(result.error, NoteCardSplitService.errorNetwork);
      expect(result.drafts, isEmpty);
    });

    test('输出被 max_tokens 截断时返回 invalidOutput', () async {
      final client = MockClient((request) async {
        return _chatResponse(
          _draftsJson(validDrafts),
          finishReason: 'length',
        );
      });

      final result = await _service(client).generate(source);

      expect(result.error, NoteCardSplitService.errorInvalidOutput);
      expect(result.drafts, isEmpty);
    });

    test('不是 JSON 时返回 invalidOutput', () async {
      final client = MockClient((request) async {
        return _chatResponse('好的，我来帮你整理这几张卡片：');
      });

      final result = await _service(client).generate(source);

      expect(result.error, NoteCardSplitService.errorInvalidOutput);
    });

    test('缺少字段时返回 invalidOutput', () async {
      final client = MockClient((request) async {
        return _chatResponse(
          _draftsJson(<Map<String, String>>[
            {'title': '只有标题', 'body': '缺少摘录'},
          ]),
        );
      });

      final result = await _service(client).generate(source);

      expect(result.error, NoteCardSplitService.errorInvalidOutput);
    });

    test('摘录对不上原文时返回 invalidOutput', () async {
      final client = MockClient((request) async {
        return _chatResponse(
          _draftsJson(<Map<String, String>>[
            {
              'title': '伪造摘录',
              'body': '这段话原文里没有。',
              'excerpt': '这句话是模型自己编的，原文里不存在。',
            },
          ]),
        );
      });

      final result = await _service(client).generate(source);

      expect(result.error, NoteCardSplitService.errorInvalidOutput);
      expect(result.drafts, isEmpty);
    });

    test('超过 5 张时返回 invalidOutput', () async {
      final many = <Map<String, String>>[
        for (var index = 0; index < 6; index++)
          {
            'title': '第 $index 张',
            'body': '正文 $index',
            'excerpt': '另外周五之前要把测试补齐。',
          },
      ];
      final client = MockClient((request) async {
        return _chatResponse(_draftsJson(many));
      });

      final result = await _service(client).generate(source);

      expect(result.error, NoteCardSplitService.errorInvalidOutput);
    });

    test('drafts 为空数组时返回 invalidOutput', () async {
      final client = MockClient((request) async {
        return _chatResponse(
          jsonEncode(<String, dynamic>{'drafts': <Object>[]}),
        );
      });

      final result = await _service(client).generate(source);

      expect(result.error, NoteCardSplitService.errorInvalidOutput);
    });
  });
  test('generate 的公开签名与窗口 C 约定的返回类型一致', () {
    final service = _service(
      MockClient((request) async {
        return _chatResponse(jsonEncode(<String, dynamic>{'drafts': []}));
      }),
    );

    // 编译期就锁死契约：类型不符这里直接过不了。
    // 显式标注就是这条用例的断言本身，不能简写成 var。
    // ignore: omit_local_variable_types
    final Future<
            ({
              List<({String title, String body, String excerpt})> drafts,
              String? error,
            })>
        Function(String) generate = service.generate;

    expect(generate, isA<Function>());
  });
  group('NoteCardSplitService 截断优先', () {
    test('只有 reasoning_content、正文为空的截断返回 invalidOutput', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode(<String, dynamic>{
            'choices': <Map<String, dynamic>>[
              {
                'message': {
                  'role': 'assistant',
                  'content': '',
                  'reasoning_content': '我先把素材读一遍，再拆成三张卡片……',
                },
                'finish_reason': 'length',
              },
            ],
          }),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      });

      final result = await _service(client).generate(source);

      expect(result.error, NoteCardSplitService.errorInvalidOutput);
      expect(result.drafts, isEmpty);
    });
  });
}
