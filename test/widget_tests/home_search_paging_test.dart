// OPT-05 首页搜索分页：首批、自动补页、换词防串台、结果被删后的状态。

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

class _SearchCall {
  const _SearchCall(this.query, this.offset, this.limit);

  final String query;
  final int offset;
  final int limit;
}

/// 只接管 `searchNotesPage` 的 provider：首页其余数据都按空信息流处理。
class _SearchProvider extends AppProvider {
  _SearchProvider(this.handler);

  final Future<NoteSearchPage> Function(String query, int offset, int limit)
      handler;

  final List<_SearchCall> calls = <_SearchCall>[];

  @override
  bool get isInitialized => true;

  @override
  List<Note> get notes => <Note>[];

  @override
  int get loadedNotesCount => 0;

  @override
  int get totalNotesCount => 0;

  @override
  bool get hasMoreData => false;

  @override
  Future<NoteSearchPage> searchNotesPage(
    String query, {
    int offset = 0,
    int limit = AppProvider.searchPageSize,
  }) {
    calls.add(_SearchCall(query, offset, limit));
    return handler(query, offset, limit);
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

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      AppConfig.prefKeyFirstLaunch: false,
    });
  });

  testWidgets('首批结果撑不满一屏时自动补页，结果不重复', (tester) async {
    final provider = _SearchProvider((query, offset, limit) async {
      if (offset == 0) {
        return NoteSearchPage(
          notes: <Note>[_note('a', '工作 第一条'), _note('b', '工作 第二条')],
          hasMore: true,
          nextOffset: 2,
        );
      }
      return NoteSearchPage(
        notes: <Note>[_note('c', '工作 第三条')],
        hasMore: false,
        nextOffset: 3,
      );
    });
    addTearDown(provider.dispose);

    await _pumpHome(tester, provider);
    await _search(tester, '工作');

    expect(provider.calls.map((call) => call.offset), <int>[0, 2]);
    expect(find.text('工作 第一条', findRichText: true), findsOneWidget);
    expect(find.text('工作 第三条', findRichText: true), findsOneWidget);
    // 已加载全部：结果多于 10 条才挂尾巴，这里 3 条不显示
    expect(find.textContaining('已加载全部'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('换词后旧请求晚到也不会覆盖新结果', (tester) async {
    final pending = <String, Completer<NoteSearchPage>>{};
    final provider = _SearchProvider((query, offset, limit) {
      final completer = Completer<NoteSearchPage>();
      pending[query] = completer;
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
    pending['新']!.complete(
      NoteSearchPage(
        notes: <Note>[_note('new', '新词结果')],
        hasMore: false,
        nextOffset: 1,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('新词结果', findRichText: true), findsOneWidget);

    // 旧词晚到，必须被丢弃
    pending['旧']!.complete(
      NoteSearchPage(
        notes: <Note>[_note('old', '旧词结果')],
        hasMore: false,
        nextOffset: 1,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('旧词结果', findRichText: true), findsNothing);
    expect(find.text('新词结果', findRichText: true), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('零命中时显示空态，也不会去续页', (tester) async {
    final provider = _SearchProvider(
      (query, offset, limit) async => NoteSearchPage.empty,
    );
    addTearDown(provider.dispose);

    await _pumpHome(tester, provider);
    await _search(tester, '找不到的词');

    expect(provider.calls.map((call) => call.offset), <int>[0]);
    expect(find.textContaining('没有找到相关笔记'), findsWidgets);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('清空搜索框后不再保留旧结果，也不会继续续页', (tester) async {
    final provider = _SearchProvider(
      (query, offset, limit) async => NoteSearchPage(
        notes: <Note>[_note('only', '工作 唯一结果')],
        hasMore: true,
        nextOffset: 1,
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

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  });
}
