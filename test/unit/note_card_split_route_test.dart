// CARD-01：选择页的路由必须挂在应用自己的路由表上，且用 slide 转场，
// 集成方（窗口 C）拿到的就是 '/note-card-split/source'。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/routes/app_router.dart';
import 'package:inkpaper/screens/note_card_split_source_screen.dart';

void main() {
  test('CARD-ROUTE-01 /note-card-split/source 解析到选择页，并带 name', () {
    final appRouter = AppRouter(AppProvider());
    addTearDown(appRouter.router.dispose);

    final match = appRouter.router.configuration.findMatch(
      '/note-card-split/source',
    );

    expect(match.fullPath, '/note-card-split/source');
    expect(match.error, isNull);

    final route = match.matches.last.route;
    expect(route, isA<GoRoute>());
    expect((route as GoRoute).name, 'noteCardSplitSource');
  });

  testWidgets('CARD-ROUTE-02 该路由建出来的页面就是选择页', (tester) async {
    final appRouter = AppRouter(AppProvider());
    addTearDown(appRouter.router.dispose);

    final match = appRouter.router.configuration.findMatch(
      '/note-card-split/source',
    );
    final route = match.matches.last.route as GoRoute;
    expect(route.pageBuilder, isNotNull);

    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    final context = tester.element(find.byType(SizedBox).first);
    final state = GoRouterState(
      appRouter.router.configuration,
      uri: match.uri,
      matchedLocation: match.uri.path,
      name: route.name,
      fullPath: match.fullPath,
      pathParameters: match.pathParameters,
      pageKey: const ValueKey<String>('card-01-route'),
    );

    final page = route.pageBuilder!(context, state);
    expect(page, isA<CustomTransitionPage<void>>());
    expect(
      (page as CustomTransitionPage<void>).child,
      isA<NoteCardSplitSourceScreen>(),
    );
  });
}
