// OPT-05 首页搜索分页：首批、自动补页、换词防串台、续页失败重试。

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/config/app_config.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/home_screen.dart';
import 'package:inkpaper/services/note_search_pager.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Note _note(String id, String content) {
  final date = DateTime(2026, 11, 1, 10);
  return Note(
    id: id,
    content: content,
    createdAt: date,
    updatedAt: date,
  );
}

/// 一页结果的简写：游标按 id 递增编，测试只关心「有没有拿到新一页」。
NoteSearchPage _page(
  List<Note> notes, {
  required bool hasMore,
  String? cursor,
}) =>
    NoteSearchPage(
      notes: notes,
      hasMore: hasMore,
      nextCreatedAt: hasMore ? '2026-11-01T10:00:00.000' : null,
      nextId: hasMore ? cursor : null,
    );

class _SearchCall {
  const _SearchCall(this.query, this.afterId, this.limit);

  final String query;
  final String? afterId;
  final int limit;
}

/// 只接管 `searchNotesPage` 的 provider：首页其余数据按传入的首屏快照处理。
class _SearchProvider extends AppProvider {
  _SearchProvider(this.handler, {super.initialFeed});

  final Future<NoteSearchPage> Function(
    String query,
    String? afterCreatedAt,
    String? afterId,
    int limit,
  ) handler;

  final List<_SearchCall> calls = <_SearchCall>[];

  @override
  bool get isInitialized => true;

  @override
  int get loadedNotesCount => 0;

  @override
  int get totalNotesCount => 0;

  @override
  bool get hasMoreData => false;

  @override
  Future<NoteSearchPage> searchNotesPage(
    String query, {
    String? afterCreatedAt,
    String? afterId,
    int limit = AppProvider.searchPageSize,
  }) {
    calls.add(_SearchCall(query, afterId, limit));
    return handler(query, afterCreatedAt, afterId, limit);
  }

  @override
  Future<void> loadMoreNotes() async {}

  @override
  Future<List<Note>> loadNotesOnThisDay({
    DateTime? today,
    bool forceRefresh = false,
  }) async =>
      <Note>[];
}

Future<void> _pumpHome(WidgetTester tester, AppProvider provider) async {
  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>.value(
      value: provider,
      child: const MaterialApp(home: HomeScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

/// 有「还有下一页」时列表尾部挂的是无限转圈，pumpAndSettle 会一直等不到静止，
/// 所以这里按帧推进：防抖 → 首批落地 → 自动补页那一帧。
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _search(WidgetTester tester, String text) async {
  await tester.tap(find.byTooltip('搜索').first);
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField).first, text);
  // 跳过 240ms 防抖
  await tester.pump(const Duration(milliseconds: 300));
  await _settle(tester);
}

Future<void> _tearDown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 10));
}

/// 信息流列表自身及祖先上的透明度乘积。
///
/// 搜索结果摘要的 FadeTransition 是列表的后代，属于列表内部内容；
/// 这里只沿 ListView 往上找，专门盯「整列被压暗」这一层。
double _feedOpacity(WidgetTester tester) {
  var opacity = 1.0;
  tester.element(find.byType(ListView).first).visitAncestorElements((element) {
    final widget = element.widget;
    if (widget is FadeTransition) {
      opacity *= widget.opacity.value;
    }
    return true;
  });
  return opacity;
}

const String _searchFieldKey = 'home_search_field';
const String _titleKey = 'home_title';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      AppConfig.prefKeyFirstLaunch: false,
    });
  });

  testWidgets('首批结果撑不满一屏时自动补页，结果不重复', (tester) async {
    final provider =
        _SearchProvider((query, afterCreatedAt, afterId, limit) async {
      if (afterId == null) {
        return _page(
          <Note>[_note('a', '工作 第一条'), _note('b', '工作 第二条')],
          hasMore: true,
          cursor: 'b',
        );
      }
      return _page(<Note>[_note('c', '工作 第三条')], hasMore: false);
    });
    addTearDown(provider.dispose);

    await _pumpHome(tester, provider);
    await _search(tester, '工作');

    // 第二次续页要接着首批最后一条已消费的行
    expect(provider.calls.map((call) => call.afterId), <String?>[null, 'b']);
    expect(find.text('工作 第一条', findRichText: true), findsOneWidget);
    expect(find.text('工作 第三条', findRichText: true), findsOneWidget);
    // 已加载全部：结果多于 10 条才挂尾巴，这里 3 条不显示
    expect(find.textContaining('已加载全部'), findsNothing);

    await _tearDown(tester);
  });

  testWidgets('换词后旧请求晚到也不会覆盖新结果', (tester) async {
    final pending = <String, Completer<NoteSearchPage>>{};
    final provider = _SearchProvider((query, afterCreatedAt, afterId, limit) {
      final completer = Completer<NoteSearchPage>();
      pending['$query|$afterId'] = completer;
      return completer.future;
    });
    addTearDown(provider.dispose);

    await _pumpHome(tester, provider);

    await tester.tap(find.byTooltip('搜索').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '旧');
    await tester.pump(const Duration(milliseconds: 300));

    await tester.enterText(find.byType(TextField).first, '新');
    await tester.pump(const Duration(milliseconds: 300));

    // 新词先回来
    pending['新|null']!.complete(
      _page(<Note>[_note('new', '新词结果')], hasMore: false),
    );
    await tester.pumpAndSettle();
    expect(find.text('新词结果', findRichText: true), findsOneWidget);

    // 旧词晚到，必须被丢弃
    pending['旧|null']!.complete(
      _page(<Note>[_note('old', '旧词结果')], hasMore: false),
    );
    await tester.pumpAndSettle();
    expect(find.text('旧词结果', findRichText: true), findsNothing);
    expect(find.text('新词结果', findRichText: true), findsOneWidget);

    await _tearDown(tester);
  });

  testWidgets('零命中时显示空态，也不会去续页', (tester) async {
    final provider = _SearchProvider(
      (query, afterCreatedAt, afterId, limit) async => NoteSearchPage.empty,
    );
    addTearDown(provider.dispose);

    await _pumpHome(tester, provider);
    await _search(tester, '找不到的词');

    expect(provider.calls.map((call) => call.afterId), <String?>[null]);
    expect(find.textContaining('没有找到相关笔记'), findsWidgets);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await _tearDown(tester);
  });

  testWidgets('清空搜索框后不再保留旧结果，也不会继续续页', (tester) async {
    final provider = _SearchProvider(
      (query, afterCreatedAt, afterId, limit) async => _page(
        <Note>[_note('only', '工作 唯一结果')],
        hasMore: true,
        cursor: 'only',
      ),
    );
    addTearDown(provider.dispose);

    await _pumpHome(tester, provider);
    await _search(tester, '工作');

    expect(find.text('工作 唯一结果', findRichText: true), findsOneWidget);
    final callsBeforeClear = provider.calls.length;

    await tester.enterText(find.byType(TextField).first, '');
    await tester.pump(const Duration(milliseconds: 300));
    await _settle(tester);

    expect(find.text('工作 唯一结果', findRichText: true), findsNothing);
    expect(provider.calls.length, callsBeforeClear);

    await _tearDown(tester);
  });

  testWidgets('续页失败时保留已加载结果并给出重试，重试成功后接着加载', (tester) async {
    var failNext = true;
    final provider =
        _SearchProvider((query, afterCreatedAt, afterId, limit) async {
      if (afterId == null) {
        return _page(
          <Note>[_note('a', '工作 第一条'), _note('b', '工作 第二条')],
          hasMore: true,
          cursor: 'b',
        );
      }
      if (failNext) {
        failNext = false;
        throw StateError('模拟续页失败');
      }
      return _page(<Note>[_note('c', '工作 第三条')], hasMore: false);
    });
    addTearDown(provider.dispose);

    await _pumpHome(tester, provider);
    await _search(tester, '工作');

    // 失败后不清结果、也不显示「已加载全部」，而是给重试入口
    expect(find.text('工作 第一条', findRichText: true), findsOneWidget);
    expect(find.text('工作 第二条', findRichText: true), findsOneWidget);
    expect(find.textContaining('已加载全部'), findsNothing);
    final retryButton = find.widgetWithText(TextButton, '重试');
    expect(retryButton, findsOneWidget);
    // 失败态不会自己反复重试
    final callsAfterFailure = provider.calls.length;

    await tester.tap(retryButton);
    await _settle(tester);

    expect(provider.calls.length, callsAfterFailure + 1);
    expect(find.text('工作 第三条', findRichText: true), findsOneWidget);
    expect(find.widgetWithText(TextButton, '重试'), findsNothing);

    await _tearDown(tester);
  });

  testWidgets('进入搜索时笔记列表保持不透明，不播整列淡入', (tester) async {
    final provider = _SearchProvider(
      (query, afterCreatedAt, afterId, limit) async => NoteSearchPage.empty,
      initialFeed: <Note>[_note('n1', '背景笔记一'), _note('n2', '背景笔记二')],
    );
    addTearDown(provider.dispose);

    await _pumpHome(tester, provider);
    expect(_feedOpacity(tester), 1.0, reason: '静止态信息流本来就该不透明');
    expect(find.text('背景笔记一', findRichText: true), findsOneWidget);

    await tester.tap(find.byTooltip('搜索').first);
    await tester.pump();

    expect(
      _feedOpacity(tester),
      1.0,
      reason: '进入搜索只切换头部，不该把整列压到 35% 再淡回',
    );
    expect(find.byKey(const ValueKey(_searchFieldKey)), findsOneWidget);
    expect(find.byKey(const ValueKey(_titleKey)), findsNothing);

    await tester.tap(find.byKey(const ValueKey('home_search_cancel')));
    await tester.pump();

    expect(_feedOpacity(tester), 1.0, reason: '取消搜索也不该让整列闪一下');
    expect(find.byKey(const ValueKey(_titleKey)), findsOneWidget);
    expect(find.byKey(const ValueKey(_searchFieldKey)), findsNothing);

    await _tearDown(tester);
  });

  testWidgets('快速进出搜索时只有当前模式的标题或输入框', (tester) async {
    final provider = _SearchProvider(
      (query, afterCreatedAt, afterId, limit) async => NoteSearchPage.empty,
    );
    addTearDown(provider.dispose);

    await _pumpHome(tester, provider);

    // 进入后只推一帧，紧接着在 220ms 过渡期里取消。
    await tester.tap(find.byTooltip('搜索').first);
    await tester.pump();
    expect(find.byKey(const ValueKey(_searchFieldKey)), findsOneWidget);
    expect(find.byKey(const ValueKey(_titleKey)), findsNothing);

    await tester.tap(find.byKey(const ValueKey('home_search_cancel')));
    await tester.pump();
    expect(find.byKey(const ValueKey(_titleKey)), findsOneWidget);
    expect(find.byKey(const ValueKey(_searchFieldKey)), findsNothing);
    expect(tester.takeException(), isNull);

    // 立即反向切回搜索，再取消一次。
    await tester.tap(find.byTooltip('搜索').first);
    await tester.pump();
    expect(find.byKey(const ValueKey(_searchFieldKey)), findsOneWidget);
    expect(find.byKey(const ValueKey(_titleKey)), findsNothing);

    await tester.tap(find.byKey(const ValueKey('home_search_cancel')));
    await tester.pump();
    expect(find.byKey(const ValueKey(_titleKey)), findsOneWidget);
    expect(find.byKey(const ValueKey(_searchFieldKey)), findsNothing);
    expect(tester.takeException(), isNull);

    // 恢复后的标题仍可点，排序菜单照旧从标题锚点展开。
    await tester.tap(find.byKey(const ValueKey(_titleKey)));
    await tester.pumpAndSettle();
    expect(find.text('排序方式'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('排序方式'), findsNothing);

    await _tearDown(tester);
  });

  testWidgets('取消发生在首帧延迟请求焦点之前时，退出后不再抢回键盘', (tester) async {
    final provider = _SearchProvider(
      (query, afterCreatedAt, afterId, limit) async => NoteSearchPage.empty,
    );
    addTearDown(provider.dispose);

    await _pumpHome(tester, provider);

    FocusNode? searchFocusNode;
    // 这个回调先于 `_enterSearch` 的 postFrame 回调注册：搜索框建好后
    // 立刻取消，模拟「用户在同一帧里点了搜索又点了取消」。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      searchFocusNode =
          tester.widget<TextField>(find.byType(TextField).first).focusNode;
      tester
          .widget<TextButton>(
            find.byKey(const ValueKey('home_search_cancel')),
          )
          .onPressed!();
    });

    await tester.tap(find.byTooltip('搜索').first);
    await tester.pump();
    expect(searchFocusNode, isNotNull);

    await tester.pump();
    expect(find.byKey(const ValueKey(_titleKey)), findsOneWidget);
    expect(find.byKey(const ValueKey(_searchFieldKey)), findsNothing);
    expect(
      searchFocusNode!.hasFocus,
      isFalse,
      reason: '取消之后，排队的焦点请求必须看到 _isSearchActive 已为 false',
    );
    expect(tester.takeException(), isNull);

    await _tearDown(tester);
  });

  testWidgets('清空、结果落地与退出搜索都不会让笔记列表变淡', (tester) async {
    final pending = <String, Completer<NoteSearchPage>>{};
    final provider = _SearchProvider((query, afterCreatedAt, afterId, limit) {
      final completer = Completer<NoteSearchPage>();
      pending['$query|$afterId'] = completer;
      return completer.future;
    });
    addTearDown(provider.dispose);

    await _pumpHome(tester, provider);

    await tester.tap(find.byTooltip('搜索').first);
    await tester.pumpAndSettle();
    expect(_feedOpacity(tester), 1.0, reason: '进入搜索后整列保持可读');

    // 结果从无到有。
    await tester.enterText(find.byType(TextField).first, '工作');
    await tester.pump(const Duration(milliseconds: 300));
    pending['工作|null']!.complete(
      _page(<Note>[_note('a', '工作 结果')], hasMore: false),
    );
    await tester.pump();
    expect(find.text('工作 结果', findRichText: true), findsOneWidget);
    expect(_feedOpacity(tester), 1.0, reason: '首批结果落地不该压暗整列');

    // 清空：结果从有到无。
    await tester.tap(find.byTooltip('清除'));
    await tester.pump();
    expect(find.text('工作 结果', findRichText: true), findsNothing);
    expect(_feedOpacity(tester), 1.0, reason: '清空搜索不该压暗整列');

    // 再次有结果，然后换成零命中：结果从有到无的另一条路径。
    await tester.enterText(find.byType(TextField).first, '工作');
    await tester.pump(const Duration(milliseconds: 300));
    pending['工作|null']!.complete(
      _page(<Note>[_note('b', '工作 另一条')], hasMore: false),
    );
    await tester.pump();
    expect(_feedOpacity(tester), 1.0);

    await tester.enterText(find.byType(TextField).first, '无结果');
    await tester.pump(const Duration(milliseconds: 300));
    pending['无结果|null']!.complete(NoteSearchPage.empty);
    await _settle(tester);
    expect(find.textContaining('没有找到相关笔记'), findsWidgets);
    expect(_feedOpacity(tester), 1.0, reason: '结果清零不该压暗整列');

    // 请求还在路上就退出：列表立即回全部笔记，随后结果才回来。
    await tester.enterText(find.byType(TextField).first, '迟到');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('home_search_cancel')));
    await tester.pump();
    expect(_feedOpacity(tester), 1.0, reason: '退出搜索不该压暗整列');

    pending['迟到|null']!.complete(
      _page(<Note>[_note('late', '迟到的结果')], hasMore: false),
    );
    await tester.pump();
    expect(_feedOpacity(tester), 1.0, reason: '退出后晚到的结果也不该压暗整列');
    expect(find.text('迟到的结果', findRichText: true), findsNothing);
    expect(tester.takeException(), isNull);

    await _tearDown(tester);
  });

  testWidgets('换词之后旧的续页晚到，不会把旧结果追到新结果后面', (tester) async {
    final pending = <String, Completer<NoteSearchPage>>{};
    final provider = _SearchProvider((query, afterCreatedAt, afterId, limit) {
      final key = '$query|$afterId';
      final completer = Completer<NoteSearchPage>();
      pending[key] = completer;
      return completer.future;
    });
    addTearDown(provider.dispose);

    await _pumpHome(tester, provider);

    await tester.tap(find.byTooltip('搜索').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '工作');
    await tester.pump(const Duration(milliseconds: 300));

    // 首批还挂着「还有下一页」，页面会自己发起补页请求
    pending['工作|null']!.complete(
      _page(<Note>[_note('a', '工作 第一条')], hasMore: true, cursor: 'a'),
    );
    await _settle(tester);
    expect(pending.containsKey('工作|a'), isTrue);
    expect(find.text('已显示 1 条结果'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, '灵感');
    await tester.pump(const Duration(milliseconds: 300));
    pending['灵感|null']!.complete(
      _page(<Note>[_note('x', '灵感 结果')], hasMore: false),
    );
    await _settle(tester);
    expect(find.text('灵感 结果', findRichText: true), findsOneWidget);
    expect(find.text('找到 1 条结果'), findsOneWidget);

    // 旧续页这时候才回来
    pending['工作|a']!.complete(
      _page(<Note>[_note('b', '工作 第二条')], hasMore: false),
    );
    await _settle(tester);

    expect(find.text('工作 第二条', findRichText: true), findsNothing);
    expect(find.text('灵感 结果', findRichText: true), findsOneWidget);

    await _tearDown(tester);
  });
}
