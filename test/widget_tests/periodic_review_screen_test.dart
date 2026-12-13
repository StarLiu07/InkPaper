// ============================================================
// 🗓 周期回顾页 · 盒模型回归
//
// 统计卡与周期切换胶囊曾用真玻璃（GlassPanel / GlassPill +
// LiquidGlassLayer），在 ListView 中滚动 / 位移后玻璃底面被画到组原点，
// 真机上留下深灰半截框、胶囊只剩悬空文字。这里锁死两处都落在纯盒模型上，
// 并覆盖窄屏、位移、滚动、亮 / 暗主题与周期切换。
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/models/app_config_model.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/periodic_review_screen.dart';
import 'package:inkpaper/services/periodic_review_service.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Size _narrowViewport = Size(320, 720);

const Key _statsKey = ValueKey<String>('periodicReviewStatsCard');

Key _pillKey(ReviewPeriod period) =>
    ValueKey<String>('periodicReviewPeriodPill_${period.name}');

Key _pillSurfaceKey(ReviewPeriod period) =>
    ValueKey<String>('periodicReviewPeriodPillSurface_${period.name}');

class _FakeAppProvider extends AppProvider {
  _FakeAppProvider({required this.snapshot});

  final List<Note> snapshot;

  @override
  AppConfig get appConfig => AppConfig();

  @override
  bool get isLoading => false;

  @override
  List<Note> get notes => snapshot;
}

/// 当天两条笔记：统计卡、标签卡、回顾卡都会渲染。
List<Note> _recentNotes() {
  final now = DateTime.now();
  final day = DateTime(now.year, now.month, now.day, 10);
  return <Note>[
    Note(
      id: 'periodic-review-1',
      content: '今天把周期回顾页的玻璃底面收回了盒模型。',
      tags: const <String>['回顾', '界面', '测试', '玻璃'],
      createdAt: day,
      updatedAt: day,
    ),
    Note(
      id: 'periodic-review-2',
      content: '顺手把胶囊切换也改成素纸青瓷，滚动时不再漂。',
      tags: const <String>['回顾', '胶囊', '对齐', '纸卡'],
      createdAt: day,
      updatedAt: day,
    ),
  ];
}

int _charCount(List<Note> notes) => notes.fold<int>(
      0,
      (sum, note) => sum + note.content.trim().length,
    );

Future<void> _pumpScreen(
  WidgetTester tester, {
  bool dark = false,
  Offset offset = Offset.zero,
}) async {
  tester.view.physicalSize = _narrowViewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(<String, Object>{});

  final provider = _FakeAppProvider(snapshot: _recentNotes());
  addTearDown(provider.dispose);

  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>.value(
      value: provider,
      child: MaterialApp(
        theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
        locale: const Locale('zh'),
        localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
          AppLocalizationsSimple.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const <Locale>[Locale('zh'), Locale('en')],
        // 位移祖先：模拟滚动 / 页面切换后控件不在页面原点的情况。
        home: Transform.translate(
          offset: offset,
          child: const PeriodicReviewScreen(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 胶囊底面必须与胶囊自身同框，不能脱离组件位置。
void _expectPillTracksSurface(WidgetTester tester, ReviewPeriod period) {
  final pill = tester.getRect(find.byKey(_pillKey(period)));
  final surface = tester.getRect(find.byKey(_pillSurfaceKey(period)));
  expect(
    surface,
    pill,
    reason: '${period.name} 胶囊底面必须与胶囊同框，不得漂到组原点',
  );
  expect(surface.height, greaterThanOrEqualTo(40));
}

BoxDecoration _pillDecoration(WidgetTester tester, ReviewPeriod period) {
  final container = tester.widget<AnimatedContainer>(
    find.byKey(_pillSurfaceKey(period)),
  );
  return container.decoration! as BoxDecoration;
}

void main() {
  group('周期回顾页 · 盒模型', () {
    testWidgets('PRV-01 窄屏与位移下不渲染液态玻璃，统计卡落在纸卡上', (tester) async {
      await _pumpScreen(tester, offset: const Offset(7, 11));
      final notes = _recentNotes();

      // 滚动容器里不再出现任何液态玻璃层 / 玻璃控件。
      expect(find.byType(LiquidGlass), findsNothing);
      expect(find.byType(LiquidGlassLayer), findsNothing);

      final statsCard = find.byKey(_statsKey);
      expect(statsCard, findsOneWidget);
      expect(tester.widget(statsCard), isA<PaperSurfaceCard>());

      final range = ReviewRange.of(ReviewPeriod.week);
      expect(
        find.descendant(
          of: statsCard,
          matching: find.text('${range.shortLabel} · ${notes.length} 条'),
        ),
        findsOneWidget,
      );
      for (final label in <String>['笔记', '活跃天数', '字数']) {
        expect(
          find.descendant(of: statsCard, matching: find.text(label)),
          findsOneWidget,
        );
      }
      final charCount = _formatCount(_charCount(notes));
      expect(
        find.descendant(of: statsCard, matching: find.text(charCount)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: statsCard,
          matching: find.text(
            '日均 ${(notes.length / range.days).toStringAsFixed(1)} 条',
          ),
        ),
        findsOneWidget,
      );

      // 标签卡与回顾卡也仍是纸卡，和统计卡视觉统一。
      expect(find.text('关注点'), findsOneWidget);
      expect(find.text('回顾'), findsOneWidget);
      expect(find.byType(PaperSurfaceCard), findsNWidgets(3));

      _expectPillTracksSurface(tester, ReviewPeriod.week);
      _expectPillTracksSurface(tester, ReviewPeriod.month);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PRV-02 周期胶囊可点击切换选中状态与统计口径', (tester) async {
      await _pumpScreen(tester);
      final notes = _recentNotes();

      final weekSemantics = tester.widget<Semantics>(
        find.byKey(_pillKey(ReviewPeriod.week)),
      );
      final monthSemantics = tester.widget<Semantics>(
        find.byKey(_pillKey(ReviewPeriod.month)),
      );
      expect(weekSemantics.properties.button, isTrue);
      expect(weekSemantics.properties.selected, isTrue);
      expect(monthSemantics.properties.selected, isFalse);

      expect(
        find.text('${ReviewRange.of(ReviewPeriod.week).shortLabel} · '
            '${notes.length} 条'),
        findsOneWidget,
      );
      expect(
        tester.widget<Text>(find.text('近7天')).style?.fontWeight,
        FontWeight.w600,
      );

      await tester.tap(find.byKey(_pillKey(ReviewPeriod.month)));
      await tester.pumpAndSettle();

      final month = ReviewRange.of(ReviewPeriod.month);
      expect(
        find.text('${month.shortLabel} · ${notes.length} 条'),
        findsOneWidget,
      );
      expect(
        find.text('日均 ${(notes.length / month.days).toStringAsFixed(1)} 条'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Semantics>(find.byKey(_pillKey(ReviewPeriod.month)))
            .properties
            .selected,
        isTrue,
      );
      expect(
        tester
            .widget<Semantics>(find.byKey(_pillKey(ReviewPeriod.week)))
            .properties
            .selected,
        isFalse,
      );
      expect(
        tester.widget<Text>(find.text('近30天')).style?.fontWeight,
        FontWeight.w600,
      );
      expect(
        tester.widget<Text>(find.text('近7天')).style?.fontWeight,
        FontWeight.w500,
      );

      // 选中态：青瓷淡染底 + 青瓷发丝描边。
      final selected = _pillDecoration(tester, ReviewPeriod.month);
      expect(
        selected.color,
        Color.alphaBlend(
          AppTheme.primaryColor.withValues(alpha: 0.12),
          AppTheme.surfaceColor.withValues(alpha: 0.88),
        ),
      );
      expect(
        selected.border,
        Border.fromBorderSide(
          BorderSide(
            color: AppTheme.primaryColor.withValues(alpha: 0.28),
            width: 0.75,
          ),
        ),
      );
      expect(selected.borderRadius, BorderRadius.circular(18));
      expect(find.byType(LiquidGlass), findsNothing);
      expect(find.byType(LiquidGlassLayer), findsNothing);

      await tester.tap(find.byKey(_pillKey(ReviewPeriod.week)));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.text('近7天')).style?.fontWeight,
        FontWeight.w600,
      );
      _expectPillTracksSurface(tester, ReviewPeriod.week);
      _expectPillTracksSurface(tester, ReviewPeriod.month);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PRV-03 暗色主题下滚动后胶囊底面仍随自身盒模型', (tester) async {
      await _pumpScreen(tester, dark: true);

      expect(find.byType(LiquidGlass), findsNothing);
      expect(find.byType(LiquidGlassLayer), findsNothing);

      final list = find.byType(ListView);
      expect(list, findsOneWidget);
      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: list, matching: find.byType(Scrollable)),
      );
      expect(scrollable.position.maxScrollExtent, greaterThan(40));
      final before = tester.getRect(find.byKey(_pillKey(ReviewPeriod.week)));
      final statsBefore = tester.getRect(find.byKey(_statsKey));

      // 只滚一小段：胶囊仍留在视口内，同时验证底面跟着自身移动。
      await tester.drag(list, const Offset(0, -40));
      await tester.pumpAndSettle();
      expect(scrollable.position.pixels, greaterThan(0));

      final after = tester.getRect(find.byKey(_pillKey(ReviewPeriod.week)));
      expect(after.top, lessThan(before.top), reason: '页面应能向下滚动');

      _expectPillTracksSurface(tester, ReviewPeriod.week);
      _expectPillTracksSurface(tester, ReviewPeriod.month);
      expect(
        tester.getRect(find.byKey(_statsKey)).top,
        lessThan(statsBefore.top),
      );

      // 暗色选中态用浅青瓷叠深纸，未选中态保留发丝描边。
      final selected = _pillDecoration(tester, ReviewPeriod.week);
      expect(
        selected.color,
        Color.alphaBlend(
          AppTheme.primaryLightColor.withValues(alpha: 0.18),
          AppTheme.darkCardColor.withValues(alpha: 0.82),
        ),
      );
      final unselected = _pillDecoration(tester, ReviewPeriod.month);
      expect(
        unselected.border,
        Border.fromBorderSide(
          AppTheme.hairlineBorder(true),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });
}

String _formatCount(int count) {
  if (count >= 10000) {
    return '${(count / 10000).toStringAsFixed(1)}w';
  }
  if (count >= 1000) {
    return '${(count / 1000).toStringAsFixed(1)}k';
  }
  return '$count';
}
