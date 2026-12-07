import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/widgets/principle_decision_ui.dart';

/// 在标准 MaterialApp 中渲染待测组件。
Future<void> _pumpInApp(WidgetTester tester, Widget child) {
  return tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.lightTheme(),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  group('PrincipleDecisionPalette 对比度', () {
    test('旧浅色辅助色在卡片底色上对比度不足（红样例）', () {
      // 该断言用于证明对比度计算方法能够识别不达标配色，
      // 避免「全都通过」的假绿灯。
      expect(
        PrincipleDecisionPalette.wcagContrastRatio(
          AppTheme.warningColor,
          AppTheme.surfaceColor,
        ),
        lessThan(4.5),
      );
    });

    for (final theme in [AppTheme.lightTheme(), AppTheme.darkTheme()]) {
      for (final tone in PrincipleDecisionSemanticTone.values) {
        test('${theme.brightness.name} 模式 $tone 前景满足 WCAG AA', () {
          final surface = PrincipleDecisionPalette.surfaceColor(theme);
          final toneStyle = PrincipleDecisionPalette.resolve(theme, tone);
          final pillBackground = PrincipleDecisionPalette.compositeOver(
            toneStyle.background,
            surface,
          );

          expect(
            PrincipleDecisionPalette.wcagContrastRatio(
              toneStyle.foreground,
              surface,
            ),
            greaterThanOrEqualTo(4.5),
            reason: '卡片底色上的对比度不足',
          );
          expect(
            PrincipleDecisionPalette.wcagContrastRatio(
              toneStyle.foreground,
              pillBackground,
            ),
            greaterThanOrEqualTo(4.5),
            reason: '胶囊合成底色上的对比度不足',
          );
        });
      }
    }

    test('compositeOver 对不透明前景色直接返回原色', () {
      const opaque = Color(0xFF1E6B3A);
      expect(
        PrincipleDecisionPalette.compositeOver(opaque, AppTheme.surfaceColor),
        opaque,
      );
    });
  });

  testWidgets('PdSearchField 非空时显示清除按钮并清空文本', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final changes = <String>[];

    await _pumpInApp(
      tester,
      PdSearchField(
        controller: controller,
        hintText: '搜索原则',
        clearTooltip: '清除',
        onChanged: changes.add,
      ),
    );

    expect(find.byIcon(Icons.clear), findsNothing);

    await tester.enterText(find.byType(TextField), '坦诚清晰');
    await tester.pump();

    expect(find.byIcon(Icons.clear), findsOneWidget);

    await tester.tap(find.byIcon(Icons.clear));
    await tester.pump();

    expect(controller.text, isEmpty);
    expect(changes, ['坦诚清晰', '']);
  });

  testWidgets('PdNoticeBanner 操作按钮与关闭按钮均触发回调', (tester) async {
    var actionCount = 0;
    var dismissCount = 0;

    await _pumpInApp(
      tester,
      PdNoticeBanner(
        text: '该原则与现有决策冲突',
        detail: '请先调整冲突项',
        tone: PrincipleDecisionSemanticTone.warning,
        icon: Icons.info_outline,
        actionLabel: '去查看',
        onAction: () => actionCount++,
        actionKey: const Key('pd-notice-action'),
        onDismiss: () => dismissCount++,
        dismissTooltip: '关闭提示',
        dismissKey: const Key('pd-notice-dismiss'),
      ),
    );

    expect(find.text('该原则与现有决策冲突'), findsOneWidget);
    expect(find.text('请先调整冲突项'), findsOneWidget);

    await tester.tap(find.byKey(const Key('pd-notice-action')));
    await tester.pump();
    expect(actionCount, 1);

    await tester.tap(find.byKey(const Key('pd-notice-dismiss')));
    await tester.pump();
    expect(dismissCount, 1);
  });

  testWidgets('PdSheetFrame 渲染标题、关闭按钮与 footer', (tester) async {
    var closeCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: PdSheetFrame(
              icon: Icons.rule,
              title: '新建原则',
              subtitle: '描述你的判断标准',
              closeTooltip: '关闭表单',
              onClose: () => closeCount++,
              footer: const Text('保存'),
              child: const Text('表单主体'),
            ),
          ),
        ),
      ),
    );

    expect(find.text('新建原则'), findsOneWidget);
    expect(find.text('描述你的判断标准'), findsOneWidget);
    expect(find.text('表单主体'), findsOneWidget);
    expect(find.text('保存'), findsOneWidget);

    final closeSize = tester.getSize(find.byTooltip('关闭表单'));
    expect(closeSize.width, greaterThanOrEqualTo(48));
    expect(closeSize.height, greaterThanOrEqualTo(48));

    await tester.tap(find.byTooltip('关闭表单'));
    await tester.pump();
    expect(closeCount, 1);
  });

  testWidgets('PdMarkdownContent 渲染普通文本与粗体文本', (tester) async {
    await _pumpInApp(
      tester,
      const PdMarkdownContent(data: '普通段落文字\n\n**加粗文字**'),
    );

    expect(
      find.textContaining('普通段落文字', findRichText: true),
      findsAtLeastNWidgets(1),
    );
    expect(
      find.textContaining('加粗文字', findRichText: true),
      findsAtLeastNWidgets(1),
    );
  });

  testWidgets('confirmDiscardChanges 返回用户选择', (tester) async {
    bool? result;

    await _pumpInApp(
      tester,
      Builder(
        builder: (context) {
          return TextButton(
            onPressed: () async {
              result = await confirmDiscardChanges(
                context,
                title: '放弃修改？',
                message: '未保存的内容将丢失',
                cancelLabel: '继续编辑',
                confirmLabel: '放弃',
              );
            },
            child: const Text('触发弹窗'),
          );
        },
      ),
    );

    await tester.tap(find.text('触发弹窗'));
    await tester.pumpAndSettle();
    expect(find.text('放弃修改？'), findsOneWidget);

    await tester.tap(find.text('放弃'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });
}
