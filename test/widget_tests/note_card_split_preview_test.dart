// ============================================================
// CARD-03 · 「拆成卡片」工作页
//
// 生成回调与保存逻辑都换成假的，只验界面这一层：
// 说清楚发多少字、超长怎么挑一段、草稿能编辑能勾选、失败留得住输入、
// 离开页面之后的迟到响应不能回来改界面。
// 落库细节在 test/unit/note_card_save_service_test.dart。
// ============================================================

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/note_card_split_preview_screen.dart';
import 'package:inkpaper/services/note_card_save_service.dart';
import 'package:provider/provider.dart';

/// 首页刷新在测试里不该真读库，只数次数。
class _PassiveProvider extends AppProvider {
  int refreshCount = 0;

  @override
  Future<void> refreshLoadedNotesWindow() async {
    refreshCount += 1;
  }
}

/// 按用例排队返回结局的生成器。
class _FakeGenerator {
  _FakeGenerator(this._queue);

  final List<NoteCardSplitOutcome> _queue;
  final List<String> sent = <String>[];

  Future<NoteCardSplitOutcome> call(String sourceText) async {
    sent.add(sourceText);
    return _queue.removeAt(0);
  }
}

/// 可以卡住不返回的生成器，用来验证迟到响应。
class _DeferredGenerator {
  final Completer<NoteCardSplitOutcome> completer =
      Completer<NoteCardSplitOutcome>();
  int callCount = 0;

  Future<NoteCardSplitOutcome> call(String sourceText) {
    callCount += 1;
    return completer.future;
  }
}

/// 记录每次保存的入参，按顺序返回预设结局。
class _FakeSaveService extends NoteCardSaveService {
  _FakeSaveService(
    this._queue, {
    List<NoteCardSaveOutcome>? repairQueue,
    NoteCardSaveOutcome Function(List<NoteCardPayload> cards)? respond,
  })  : _repairQueue = repairQueue ?? <NoteCardSaveOutcome>[],
        _respond = respond;

  final List<NoteCardSaveOutcome> _queue;
  final List<NoteCardSaveOutcome> _repairQueue;

  /// 结局要按真实草稿 ID 现算时用它（ID 是页面生成的 uuid）。
  final NoteCardSaveOutcome Function(List<NoteCardPayload> cards)? _respond;

  final List<({String sourceNoteId, List<NoteCardPayload> cards})> calls =
      <({String sourceNoteId, List<NoteCardPayload> cards})>[];

  final List<({String sourceNoteId, List<String> cardIds})> repairCalls =
      <({String sourceNoteId, List<String> cardIds})>[];

  @override
  Future<NoteCardSaveOutcome> save({
    required String sourceNoteId,
    required List<NoteCardPayload> cards,
  }) async {
    calls.add((sourceNoteId: sourceNoteId, cards: cards));
    if (_queue.isNotEmpty) {
      return _queue.removeAt(0);
    }
    final respond = _respond;
    if (respond != null) {
      return respond(cards);
    }
    return NoteCardSaveOutcome(
      writtenIds: cards.map((card) => card.id).toList(),
    );
  }

  @override
  Future<NoteCardSaveOutcome> repairReferences({
    required String sourceNoteId,
    required List<String> cardIds,
  }) async {
    repairCalls.add((sourceNoteId: sourceNoteId, cardIds: cardIds));
    if (_repairQueue.isEmpty) {
      return NoteCardSaveOutcome(keptIds: cardIds);
    }
    return _repairQueue.removeAt(0);
  }
}

Note _sourceNote({String id = 'src-1', String content = '一条要拆开的来源笔记'}) => Note(
      id: id,
      content: content,
      createdAt: DateTime(2026, 12, 1, 9),
      updatedAt: DateTime(2026, 12, 1, 9),
    );

NoteCardDraftData _draft(String title, String body, {String excerpt = ''}) =>
    (title: title, body: body, excerpt: excerpt);

NoteCardSplitOutcome _ok(List<NoteCardDraftData> drafts) =>
    (drafts: drafts, error: null);

NoteCardSplitOutcome _fail(String code) =>
    (drafts: const <NoteCardDraftData>[], error: code);

Future<void> _pump(
  WidgetTester tester, {
  required NoteCardDraftGenerator generator,
  NoteCardSaveService? saveService,
  Note? source,
  _PassiveProvider? provider,
}) async {
  final appProvider = provider ?? _PassiveProvider();
  addTearDown(appProvider.dispose);
  // 草稿卡一张就有一两百像素，默认 800 高的测试窗口装不下几张，
  // ListView 会把下面的卡片和保存按钮整个省掉。这里给足高度。
  tester.view.physicalSize = const Size(1080, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>.value(
      value: appProvider,
      child: MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: const <Locale>[Locale('zh'), Locale('en')],
        // 展开的 delegates 不是编译期常量，这个列表没法写成 const。
        // ignore: prefer_const_literals_to_create_immutables
        localizationsDelegates: <LocalizationsDelegate<dynamic>>[
          AppLocalizationsSimple.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: NoteCardSplitPreviewScreen(
          source: source ?? _sourceNote(),
          generateDrafts: generator,
          saveService: saveService,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 生成一批草稿并等界面稳定。
Future<void> _generate(WidgetTester tester) async {
  await tester.tap(find.text('生成卡片草稿'));
  await tester.pumpAndSettle();
}

void main() {
  // ----------------------------------------------------------
  // 来源与发送范围
  // ----------------------------------------------------------

  testWidgets('C3U-01 页面上说清楚来源、要发多少字、原笔记不动', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[]);
    await _pump(
      tester,
      generator: generator.call,
      source: _sourceNote(content: '十二个字的正文内容在这里'),
    );

    expect(find.text('拆成卡片'), findsOneWidget);
    expect(find.text('来源笔记'), findsOneWidget);
    expect(find.text('将发送 12 字'), findsOneWidget);
    expect(find.text('原笔记不会被改动，卡片里会写上回链'), findsOneWidget);
    expect(find.text('生成卡片草稿'), findsOneWidget);
  });

  testWidgets('C3U-01b 生成按钮旁说明会把正文发给已配置的 AI 服务', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[]);
    await _pump(tester, generator: generator.call);

    expect(
      find.text('点击后会把上面这段正文（或你选的那一段）发给已配置的 AI 服务'),
      findsOneWidget,
      reason: '点之前就要知道内容会离开本机',
    );
  });

  testWidgets('C3U-02 改动正文后发送字数跟着变', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[]);
    await _pump(tester, generator: generator.call);

    await tester.enterText(find.byType(TextField).first, '三个字');
    await tester.pumpAndSettle();

    expect(find.text('将发送 3 字'), findsOneWidget);
  });

  // ----------------------------------------------------------
  // 超长闸门
  // ----------------------------------------------------------

  testWidgets('C3U-03 超过 8000 字时给出提示和「选片段」入口', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[]);
    await _pump(
      tester,
      generator: generator.call,
      source: _sourceNote(content: 'a' * 8001),
    );

    expect(find.text('正文超过 8000 字，请先选一段再生成'), findsOneWidget);
    expect(find.text('选片段'), findsOneWidget);
  });

  testWidgets('C3U-04 正好 8000 字不触发闸门', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[]);
    await _pump(
      tester,
      generator: generator.call,
      source: _sourceNote(content: 'a' * 8000),
    );

    expect(find.text('正文超过 8000 字，请先选一段再生成'), findsNothing);
    expect(find.text('将发送 8000 字'), findsOneWidget);
  });

  testWidgets('C3U-05 选片段：取开头把正文截到上限内', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[]);
    await _pump(
      tester,
      generator: generator.call,
      source: _sourceNote(content: 'a' * 9000),
    );

    await tester.tap(find.text('选片段'));
    await tester.pumpAndSettle();
    expect(find.text('用这一段'), findsOneWidget);

    await tester.tap(find.text('取开头'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('用这一段'));
    await tester.pumpAndSettle();

    expect(find.text('将发送 8000 字'), findsOneWidget);
    expect(find.text('正文超过 8000 字，请先选一段再生成'), findsNothing);
  });

  // ----------------------------------------------------------
  // 生成与草稿
  // ----------------------------------------------------------

  testWidgets('C3U-06 生成后摆出草稿，带原文摘录', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[
      _ok(<NoteCardDraftData>[
        _draft('第一张', '甲的正文', excerpt: '来源里的一段话'),
        _draft('第二张', '乙的正文'),
      ]),
    ]);
    await _pump(tester, generator: generator.call);

    await _generate(tester);

    expect(generator.sent.single, '一条要拆开的来源笔记');
    expect(find.text('卡片草稿（勾选要保存的）'), findsOneWidget);
    expect(find.text('卡片 1'), findsOneWidget);
    expect(find.text('卡片 2'), findsOneWidget);
    expect(find.text('原文摘录'), findsOneWidget);
    expect(find.text('来源里的一段话'), findsOneWidget);
    expect(find.text('保存选中的 2 张'), findsOneWidget);
  });

  testWidgets('C3U-07 默认全部勾选，取消一张后保存张数跟着变', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[
      _ok(<NoteCardDraftData>[_draft('甲', 'a'), _draft('乙', 'b')]),
    ]);
    await _pump(tester, generator: generator.call);
    await _generate(tester);

    expect(find.text('2/2'), findsOneWidget);

    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();

    expect(find.text('1/2'), findsOneWidget);
    expect(find.text('保存选中的 1 张'), findsOneWidget);
  });

  testWidgets('C3U-08 标题和正文可以改，改完的文本交给保存', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[
      _ok(<NoteCardDraftData>[_draft('原标题', '原正文')]),
    ]);
    final saver = _FakeSaveService(<NoteCardSaveOutcome>[]);
    await _pump(
      tester,
      generator: generator.call,
      saveService: saver,
    );
    await _generate(tester);

    // 页面上三个输入框：来源正文、草稿标题、草稿正文。后两个是这张草稿的。
    final fields = tester
        .widgetList<TextField>(find.byType(TextField))
        .toList(growable: false);
    expect(fields.length, 3, reason: '来源 + 标题 + 正文');
    final titleField = fields[1];
    final bodyField = fields[2];

    await tester.enterText(find.byWidget(titleField), '改后的标题');
    await tester.pumpAndSettle();
    await tester.enterText(find.byWidget(bodyField), '改后的正文');
    await tester.pumpAndSettle();

    await tester.tap(find.text('保存选中的 1 张'));
    await tester.pumpAndSettle();

    final sent = saver.calls.single.cards.single;
    expect(sent.title, '改后的标题');
    expect(sent.body, '改后的正文');
  });

  // ----------------------------------------------------------
  // 生成失败
  // ----------------------------------------------------------

  testWidgets('C3U-09 未配置 AI：提示 + 去设置入口', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[
      _fail(NoteCardSplitError.aiNotConfigured),
    ]);
    await _pump(tester, generator: generator.call);

    await _generate(tester);

    expect(find.text('还没有配置 AI 服务，去设置里填好之后再回来'), findsOneWidget);
    expect(find.text('去设置'), findsOneWidget);
  });

  testWidgets('C3U-10 网络失败：保留输入、给出重试', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[
      _fail(NoteCardSplitError.network),
      _ok(<NoteCardDraftData>[_draft('重试后', '成功')]),
    ]);
    await _pump(tester, generator: generator.call);

    await _generate(tester);
    expect(find.text('网络不通，稍后重试'), findsOneWidget);
    // 输入还在。
    expect(find.text('一条要拆开的来源笔记'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(generator.sent.length, 2, reason: '重试要真的再发一次');
    expect(find.text('卡片草稿（勾选要保存的）'), findsOneWidget);
  });

  testWidgets('C3U-11 输出读不出来：提示可重试', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[
      _fail(NoteCardSplitError.invalidOutput),
    ]);
    await _pump(tester, generator: generator.call);

    await _generate(tester);

    expect(find.text('AI 返回的内容读不出来，可以重试一次'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets('C3U-12 生成器抛异常也当成网络失败处理', (tester) async {
    Future<NoteCardSplitOutcome> boom(String text) async {
      throw StateError('boom');
    }

    await _pump(tester, generator: boom);
    await _generate(tester);

    expect(find.text('网络不通，稍后重试'), findsOneWidget);
  });

  testWidgets('C3U-13 失败后已有草稿不会被清掉', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[
      _ok(<NoteCardDraftData>[_draft('第一批', '甲')]),
      _fail(NoteCardSplitError.network),
    ]);
    await _pump(tester, generator: generator.call);

    await _generate(tester);
    expect(find.text('保存选中的 1 张'), findsOneWidget);

    await tester.tap(find.text('生成卡片草稿'));
    await tester.pumpAndSettle();

    expect(find.text('网络不通，稍后重试'), findsOneWidget);
    expect(find.text('保存选中的 1 张'), findsOneWidget, reason: '旧草稿要留着');
  });

  testWidgets('C3U-14 空正文不发请求', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[]);
    await _pump(tester, generator: generator.call);

    await tester.enterText(find.byType(TextField).first, '   ');
    await tester.pumpAndSettle();
    await _generate(tester);

    expect(generator.sent, isEmpty);
    expect(find.text('先写点内容再生成'), findsOneWidget);
  });

  // ----------------------------------------------------------
  // 迟到响应
  // ----------------------------------------------------------

  testWidgets('C3U-15 页面走了以后迟到的响应不改界面', (tester) async {
    final generator = _DeferredGenerator();
    await _pump(tester, generator: generator.call);

    await tester.tap(find.text('生成卡片草稿'));
    await tester.pump();

    // 把页面换掉，模拟用户返回。
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: _PassiveProvider(),
        child: const MaterialApp(home: Scaffold(body: Text('别处'))),
      ),
    );
    await tester.pumpAndSettle();

    generator.completer.complete(
      _ok(<NoteCardDraftData>[_draft('迟到的', '草稿')]),
    );
    await tester.pumpAndSettle();

    expect(find.text('别处'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: '迟到的响应不该炸');
  });

  // ----------------------------------------------------------
  // 保存
  // ----------------------------------------------------------

  testWidgets('C3U-16 保存成功后提示张数，并刷新首页一次', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[
      _ok(<NoteCardDraftData>[_draft('甲', 'a'), _draft('乙', 'b')]),
    ]);
    final saver = _FakeSaveService(<NoteCardSaveOutcome>[]);
    final provider = _PassiveProvider();
    await _pump(
      tester,
      generator: generator.call,
      saveService: saver,
      provider: provider,
    );
    await _generate(tester);

    await tester.tap(find.text('保存选中的 2 张'));
    await tester.pumpAndSettle();

    expect(saver.calls.single.sourceNoteId, 'src-1');
    expect(saver.calls.single.cards.length, 2);
    expect(provider.refreshCount, 1, reason: '首页只刷新一次');
    // 结果既写在页面上，也弹一条提示条。
    expect(find.text('已保存 2 张卡片'), findsWidgets);
  });

  testWidgets('C3U-17 没勾选任何卡片时不保存', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[
      _ok(<NoteCardDraftData>[_draft('甲', 'a')]),
    ]);
    final saver = _FakeSaveService(<NoteCardSaveOutcome>[]);
    await _pump(tester, generator: generator.call, saveService: saver);
    await _generate(tester);

    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存选中的 0 张'));
    await tester.pumpAndSettle();

    expect(saver.calls, isEmpty);
    expect(find.text('还没有勾选要保存的卡片'), findsOneWidget);
  });

  testWidgets('C3U-18 保存还没回来时再点一次不会写第二批', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[
      _ok(<NoteCardDraftData>[_draft('甲', 'a')]),
    ]);
    final gate = Completer<NoteCardSaveOutcome>();
    final saver = _GatedSaveService(gate);
    await _pump(tester, generator: generator.call, saveService: saver);
    await _generate(tester);

    final saveButton = find.text('保存选中的 1 张');
    await tester.tap(saveButton);
    await tester.pump();
    // 这一次点击落在「保存中」的按钮上，必须被挡住。
    await tester.tap(find.byType(FilledButton).last, warnIfMissed: false);
    await tester.pump();

    gate.complete(const NoteCardSaveOutcome(writtenIds: <String>['card-a']));
    await tester.pumpAndSettle();

    expect(saver.callCount, 1, reason: '第二次点击被连点保护挡住');
  });

  testWidgets('C3U-18b 同一批草稿存两次用的是同一组 ID', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[
      _ok(<NoteCardDraftData>[_draft('甲', 'a')]),
    ]);
    final saver = _FakeSaveService(<NoteCardSaveOutcome>[
      const NoteCardSaveOutcome(error: 'disk full'),
      const NoteCardSaveOutcome(writtenIds: <String>['card-a']),
    ]);
    await _pump(tester, generator: generator.call, saveService: saver);
    await _generate(tester);

    await tester.tap(find.text('保存选中的 1 张'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存选中的 1 张'));
    await tester.pumpAndSettle();

    expect(saver.calls.length, 2);
    expect(
      saver.calls.last.cards.single.id,
      saver.calls.first.cards.single.id,
      reason: '重试要沿用同一张草稿的 ID，库里才不会多出一张',
    );
  });

  testWidgets('C3U-19 来源笔记已删：说明没写任何卡片', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[
      _ok(<NoteCardDraftData>[_draft('甲', 'a')]),
    ]);
    final saver = _FakeSaveService(<NoteCardSaveOutcome>[
      const NoteCardSaveOutcome(sourceMissing: true),
    ]);
    final provider = _PassiveProvider();
    await _pump(
      tester,
      generator: generator.call,
      saveService: saver,
      provider: provider,
    );
    await _generate(tester);

    await tester.tap(find.text('保存选中的 1 张'));
    await tester.pumpAndSettle();

    expect(find.text('来源笔记已经不在了，没有写入任何卡片'), findsOneWidget);
    expect(provider.refreshCount, 0, reason: '没写进去就不用刷首页');
  });

  testWidgets('C3U-20 写库失败：说清写了几张并给重试', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[
      _ok(<NoteCardDraftData>[_draft('甲', 'a')]),
    ]);
    final saver = _FakeSaveService(<NoteCardSaveOutcome>[
      const NoteCardSaveOutcome(error: 'disk full'),
      const NoteCardSaveOutcome(writtenIds: <String>['card-a']),
    ]);
    await _pump(tester, generator: generator.call, saveService: saver);
    await _generate(tester);

    await tester.tap(find.text('保存选中的 1 张'));
    await tester.pumpAndSettle();

    expect(find.text('保存失败，已写入 0 张'), findsOneWidget);

    // 走提示条上的「重试」，只补没写进去的那部分。
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(saver.calls.length, 2);
    expect(find.text('已保存 1 张卡片'), findsWidgets);
  });

  testWidgets('C3U-21 正文写了但回链没建好：如实说，并给补建入口', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[
      _ok(<NoteCardDraftData>[_draft('甲', 'a')]),
    ]);
    final saver = _FakeSaveService(<NoteCardSaveOutcome>[
      const NoteCardSaveOutcome(
        writtenIds: <String>['card-a'],
        referenceFailedIds: <String>['card-a'],
      ),
      const NoteCardSaveOutcome(keptIds: <String>['card-a']),
    ]);
    await _pump(tester, generator: generator.call, saveService: saver);
    await _generate(tester);

    await tester.tap(find.text('保存选中的 1 张'));
    await tester.pumpAndSettle();

    expect(find.text('1 张卡片的回链还没建好'), findsWidgets);
    expect(find.text('补建回链'), findsOneWidget);

    await tester.tap(find.text('补建回链'));
    await tester.pumpAndSettle();

    expect(saver.repairCalls.length, 1, reason: '补建走的是补建这条路');
    expect(saver.repairCalls.single.cardIds, <String>['card-a']);
    expect(saver.calls.length, 1, reason: '补建不该再走一遍保存');
  });

  testWidgets('C3U-21b 补建只处理上次失败的那张，勾选后来改了也不带走', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[
      _ok(<NoteCardDraftData>[_draft('甲', 'a'), _draft('乙', 'b')]),
    ]);
    // 草稿 ID 是页面现生成的 uuid，结局得按真实入参算。
    final saver = _FakeSaveService(
      <NoteCardSaveOutcome>[],
      repairQueue: [const NoteCardSaveOutcome(error: '临时读取失败')],
      respond: (cards) => NoteCardSaveOutcome(
        writtenIds: cards.map((card) => card.id).toList(),
        referenceFailedIds: cards.map((card) => card.id).toList(),
      ),
    );
    await _pump(tester, generator: generator.call, saveService: saver);
    await _generate(tester);

    // 1. 先取消乙，只存甲。
    await tester.tap(find.byType(Checkbox).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存选中的 1 张'));
    await tester.pumpAndSettle();

    final savedA = saver.calls.single.cards.single.id;
    expect(find.text('1 张卡片的回链还没建好'), findsWidgets);

    // 2. 用户又把乙勾上，勾选状态变了。
    await tester.tap(find.byType(Checkbox).at(1));
    await tester.pumpAndSettle();
    expect(find.text('保存选中的 2 张'), findsOneWidget);

    // 3. 提示条的重试与页内补建都只处理上次失败的卡片。
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(saver.repairCalls.single.cardIds, <String>[savedA]);
    await tester.tap(find.text('补建回链'));
    await tester.pumpAndSettle();

    expect(
      saver.repairCalls.map((call) => call.cardIds),
      <List<String>>[
        [savedA],
        [savedA],
      ],
      reason: '补建按上次失败的名单走，不看当前勾选',
    );
    expect(
      saver.calls.length,
      1,
      reason: '补建不走保存，不会把刚勾上的乙也写进去',
    );
  });

  testWidgets('C3U-22 保存时勾选卡片之外的不进库', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[
      _ok(<NoteCardDraftData>[
        _draft('甲', 'a'),
        _draft('乙', 'b'),
        _draft('丙', 'c'),
      ]),
    ]);
    final saver = _FakeSaveService(<NoteCardSaveOutcome>[]);
    await _pump(tester, generator: generator.call, saveService: saver);
    await _generate(tester);

    // 取消第 2、3 张。
    await tester.tap(find.byType(Checkbox).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox).at(2));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存选中的 1 张'));
    await tester.pumpAndSettle();

    expect(saver.calls.single.cards.length, 1);
    expect(saver.calls.single.cards.single.title, '甲');
  });

  testWidgets('C3U-23 保存中草稿不可编辑、勾选框不可点', (tester) async {
    final generator = _FakeGenerator(<NoteCardSplitOutcome>[
      _ok(<NoteCardDraftData>[_draft('甲', 'a')]),
    ]);
    final gate = Completer<NoteCardSaveOutcome>();
    final saver = _GatedSaveService(gate);
    await _pump(tester, generator: generator.call, saveService: saver);
    await _generate(tester);

    await tester.tap(find.text('保存选中的 1 张'));
    await tester.pump();

    final checkbox = tester.widget<Checkbox>(find.byType(Checkbox).first);
    expect(checkbox.onChanged, isNull, reason: '保存中不该还能改勾选');

    gate.complete(const NoteCardSaveOutcome(writtenIds: <String>['card-a']));
    await tester.pumpAndSettle();
  });
}

/// 卡住保存直到外部放行，用来看「保存中」那一瞬间的界面状态。
class _GatedSaveService extends NoteCardSaveService {
  _GatedSaveService(this._gate);

  final Completer<NoteCardSaveOutcome> _gate;
  int callCount = 0;

  @override
  Future<NoteCardSaveOutcome> save({
    required String sourceNoteId,
    required List<NoteCardPayload> cards,
  }) {
    callCount += 1;
    return _gate.future;
  }
}
