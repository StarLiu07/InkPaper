// ============================================================
// 「最近删除」动效回归（RDM）
//
// 真机现象：
// ① 恢复 / 彻底删除一条笔记后整页闪一下转圈 —— 单条操作完成后又走
//    `_load()`，`_isLoading` 被置 true，列表整块换成全屏 CircularProgressIndicator；
// ② 「彻底删除」的红色按钮单击即生效，而这条路径不可逆，误触代价很高。
//
// 修法：单条操作成功后交给 SlideOutRow 本地退场，动画结束才从数据里摘掉；
// 不可逆确认换成按住 1500ms 充能，中途松手 160ms 回弹。
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/recently_deleted_screen.dart';
import 'package:inkpaper/widgets/slide_out_row.dart';
import 'package:provider/provider.dart';

/// 真实 `AppProvider` 只换掉回收站四条读写：页面其余行为（SnackBar、
/// 对话框、退场状态）全部走生产实现。
class _FakeRecentlyDeletedProvider extends AppProvider {
  _FakeRecentlyDeletedProvider(Iterable<Note> notes) {
    _deleted.addAll(notes);
  }

  final List<Note> _deleted = <Note>[];
  final List<String> restoreCalls = <String>[];
  final List<String> purgeCalls = <String>[];
  int purgeAllCalls = 0;

  /// 整页读库次数：单条恢复 / 删除不该再整页重读。
  int loadCalls = 0;

  @override
  Future<List<Note>> loadRecentlyDeletedNotes() async {
    loadCalls++;
    // 真机读库不是零耗时：留一个小延迟，才看得出有没有再插一次全屏 loading。
    await Future<void>.delayed(const Duration(milliseconds: 40));
    return List<Note>.of(_deleted);
  }

  @override
  Future<bool> restoreRecentlyDeletedNote(String id) async {
    restoreCalls.add(id);
    _deleted.removeWhere((note) => note.id == id);
    return true;
  }

  @override
  Future<bool> purgeRecentlyDeletedNote(String id) async {
    purgeCalls.add(id);
    _deleted.removeWhere((note) => note.id == id);
    return true;
  }

  @override
  Future<int> purgeAllRecentlyDeletedNotes() async {
    purgeAllCalls++;
    final count = _deleted.length;
    _deleted.clear();
    return count;
  }
}

Note _deletedNote(String id, String content) {
  final date = DateTime(2026, 11, 20, 9, 30);
  return Note(
    id: id,
    content: content,
    createdAt: date,
    updatedAt: date,
    deletedAt: date.add(const Duration(days: 1)),
  );
}

Future<void> _pumpScreen(
  WidgetTester tester,
  _FakeRecentlyDeletedProvider provider, {
  bool disableAnimations = false,
}) async {
  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>.value(
      value: provider,
      child: MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: disableAnimations,
            ),
            child: const RecentlyDeletedScreen(),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 全屏加载态的标志：`_isLoading` 会把整个 body 换成这个转圈。
void _expectNoPageSpinner() {
  expect(
    find.byType(CircularProgressIndicator, skipOffstage: false),
    findsNothing,
    reason: '单条恢复 / 删除不应再触发全屏 loading',
  );
}

/// 收尾：先把 SnackBar 的计时器跑完，再拆树，避免 pending timer 报错。
Future<void> _tearDown(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 3));
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 3));
  await tester.pumpAndSettle();
}

void main() {
  group('RecentlyDeletedScreen（RDM 动效与防误触）', () {
    testWidgets('RDM-01 恢复单条：SlideOutRow 退场后才摘掉，全程无全屏转圈', (tester) async {
      final provider = _FakeRecentlyDeletedProvider(<Note>[
        _deletedNote('n1', '待恢复的笔记'),
        _deletedNote('n2', '留下的笔记'),
      ]);
      await _pumpScreen(tester, provider);

      expect(find.text('待恢复的笔记'), findsOneWidget);
      _expectNoPageSpinner();

      await tester.tap(find.byTooltip('恢复').first);
      await tester.pump();
      await tester.pump();

      expect(provider.restoreCalls, <String>['n1']);
      _expectNoPageSpinner();
      expect(provider.loadCalls, 1, reason: '单条恢复不应整页重读');
      expect(
        find.byType(SlideOutRow, skipOffstage: false),
        findsNWidgets(2),
        reason: '退场期间两条都还在树上，退出完成后才摘掉',
      );
      final exitRow = tester.widget<SlideOutRow>(
        find.byKey(const ValueKey('exit_n1')),
      );
      expect(exitRow.leaving, isTrue, reason: '恢复成功要立刻开始退场');
      expect(exitRow.duration, const Duration(milliseconds: 260));

      // 退场中段：条目仍在树里，但已经没有全屏转圈
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(SlideOutRow), findsNWidgets(2));
      _expectNoPageSpinner();

      // 退场结束：条目从列表里摘掉，另一条不受影响
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.text('待恢复的笔记'), findsNothing);
      expect(find.text('留下的笔记'), findsOneWidget);
      expect(find.byType(SlideOutRow), findsOneWidget);
      _expectNoPageSpinner();

      await _tearDown(tester);
    });

    testWidgets('RDM-02 彻底删除：短按回弹不确认，按住满 1500ms 才确认并退场', (tester) async {
      final provider = _FakeRecentlyDeletedProvider(<Note>[
        _deletedNote('n1', '要彻底删掉的笔记'),
        _deletedNote('n2', '留下的笔记'),
      ]);
      await _pumpScreen(tester, provider);

      await tester.tap(find.byTooltip('彻底删除').first);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      final holdButton = find.byKey(const ValueKey('hold_to_confirm'));
      expect(holdButton, findsOneWidget);

      // 短按：700ms 就松手，回弹归零，对话框与数据都不动
      final shortHold = await tester.startGesture(tester.getCenter(holdButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      final charging = tester.widget<FractionallySizedBox>(
        find.descendant(
          of: holdButton,
          matching: find.byType(FractionallySizedBox),
        ),
      );
      expect(
        charging.widthFactor,
        closeTo(700 / 1500, 0.05),
        reason: '按住期间警示红要持续铺开',
      );
      await shortHold.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final released = tester.widget<FractionallySizedBox>(
        find.descendant(
          of: holdButton,
          matching: find.byType(FractionallySizedBox),
        ),
      );
      expect(released.widthFactor, 0, reason: '松手后充能要回弹归零');
      expect(find.byType(AlertDialog), findsOneWidget, reason: '短按不能确认');
      expect(provider.purgeCalls, isEmpty, reason: '短按不能触发删除');
      _expectNoPageSpinner();

      // 按住满 1500ms：1400ms 时仍然不确认
      final longHold = await tester.startGesture(tester.getCenter(holdButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1400));
      expect(
        find.byType(AlertDialog),
        findsOneWidget,
        reason: '未满 1500ms 不能确认',
      );
      expect(provider.purgeCalls, isEmpty);

      // 越过 1500ms：确认 → 关闭弹窗 → 走本地退场
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      await longHold.up();
      await tester.pump();

      expect(provider.purgeCalls, <String>['n1'], reason: '满格才确认删除');
      expect(provider.loadCalls, 1, reason: '单条彻底删除不应整页重读');
      _expectNoPageSpinner();

      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.text('要彻底删掉的笔记'), findsNothing);
      expect(find.text('留下的笔记'), findsOneWidget);
      _expectNoPageSpinner();

      await _tearDown(tester);
    });

    testWidgets('RDM-03 按住确认按钮保留 button 语义（无障碍降级路径）', (tester) async {
      final provider = _FakeRecentlyDeletedProvider(<Note>[
        _deletedNote('n1', '要彻底删掉的笔记'),
      ]);
      await _pumpScreen(tester, provider);

      await tester.tap(find.byTooltip('彻底删除').first);
      await tester.pumpAndSettle();

      final handle = tester.ensureSemantics();
      expect(
        tester.getSemantics(find.byKey(const ValueKey('hold_to_confirm'))),
        isSemantics(
          label: '彻底删除',
          isButton: true,
          hasTapAction: true,
          hasLongPressAction: true,
        ),
      );
      handle.dispose();

      await _tearDown(tester);
    });

    testWidgets('RDM-04 减弱动态：跳过 SlideOutRow 直接摘掉，不播位移且无异常', (tester) async {
      final provider = _FakeRecentlyDeletedProvider(<Note>[
        _deletedNote('n1', '待恢复的笔记'),
        _deletedNote('n2', '留下的笔记'),
      ]);
      await _pumpScreen(tester, provider, disableAnimations: true);

      expect(
        MediaQuery.disableAnimationsOf(
          tester.element(find.byType(RecentlyDeletedScreen)),
        ),
        isTrue,
      );
      expect(find.byType(SlideOutRow), findsNWidgets(2));

      await tester.tap(find.byTooltip('恢复').first);
      await tester.pump();
      await tester.pump();

      expect(provider.restoreCalls, <String>['n1']);
      expect(
        find.byType(SlideOutRow),
        findsOneWidget,
        reason: '减弱动态下不再插入退场行，直接本地移除',
      );
      expect(find.text('待恢复的笔记'), findsNothing);
      expect(find.text('留下的笔记'), findsOneWidget);
      _expectNoPageSpinner();
      expect(tester.takeException(), isNull);

      await _tearDown(tester);
    });

    testWidgets('RDM-05 最后一条退场后平滑接到空态', (tester) async {
      final provider = _FakeRecentlyDeletedProvider(<Note>[
        _deletedNote('n1', '只剩这一条'),
      ]);
      await _pumpScreen(tester, provider);

      await tester.tap(find.byTooltip('恢复').first);
      await tester.pump();
      await tester.pump();
      expect(find.byType(SlideOutRow), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.text('只剩这一条'), findsNothing);
      expect(find.text('最近删除是空的'), findsOneWidget);
      expect(find.byType(SlideOutRow), findsNothing);
      _expectNoPageSpinner();
      expect(tester.takeException(), isNull);

      await _tearDown(tester);
    });
  });
}
