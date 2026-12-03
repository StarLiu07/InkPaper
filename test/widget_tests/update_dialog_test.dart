// ============================================================
// 第三档测试 · 更新弹窗 Widget
// 只覆盖「提示态」的渲染与文案：下载/安装依赖系统通道，留给真机验证
// ============================================================

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/config/app_config.dart';
import 'package:inkpaper/screens/about_screen.dart';
import 'package:inkpaper/services/update_check_service.dart';
import 'package:inkpaper/widgets/update_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _apkName = 'InkPaper-v1.1.77-android.apk';
const String _giteeApk =
    'https://gitee.com/liudengxing233/ink-paper/releases/download/v1.1.77/$_apkName';
const String _githubApk =
    'https://github.com/liudengxing/InkPaper/releases/download/v1.1.77/$_apkName';

UpdateCheckResult _result({
  String current = '1.1.76',
  String latest = '1.1.77',
  String notes = '### 新增\n- 开屏检查更新',
  int? size = 52428800,
  bool withApk = true,
  String source = 'gitee',
}) {
  final isGitee = source == 'gitee';
  return UpdateCheckResult(
    currentVersion: current,
    latestVersion: latest,
    releasePageUrl: Uri.parse(
      'https://gitee.com/liudengxing233/ink-paper/releases/tag/v$latest',
    ),
    releaseName: 'InkPaper v$latest',
    releaseNotes: notes,
    apkDownloadUrl:
        withApk ? Uri.parse(isGitee ? _giteeApk : _githubApk) : null,
    apkSizeBytes: size,
    sourceId: source,
    sourceLabel: isGitee ? 'Gitee 镜像（国内加速）' : 'GitHub',
  );
}

Future<void> _open(
  WidgetTester tester,
  UpdateCheckResult result, {
  VoidCallback? onPostpone,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showUpdateDialog(
              context,
              result,
              onPostpone: onPostpone,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Future<void> _openSourceMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip('选择下载源'));
  await tester.pumpAndSettle();
}

Finder _sourceOption(String label) => find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate(
        (widget) => widget is CheckedPopupMenuItem<dynamic>,
      ),
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  group('更新弹窗 — 提示态', () {
    testWidgets('UD-01 展示新版本号与当前版本', (tester) async {
      await _open(tester, _result());

      expect(find.text('发现新版本 v1.1.77'), findsOneWidget);
      expect(
        find.textContaining('当前 v1.1.76'),
        findsOneWidget,
      );
    });

    testWidgets('UD-02 展示安装包大小，下载源放到下方选择', (tester) async {
      await _open(tester, _result());

      expect(find.textContaining('安装包 50.0 MB'), findsOneWidget);
      expect(find.text('下载源'), findsOneWidget);
      expect(find.text('夸克网盘'), findsOneWidget);
      expect(find.text('Gitee'), findsNothing);
      expect(find.text('GitHub'), findsNothing);
    });

    testWidgets('UD-03 展示更新内容', (tester) async {
      await _open(tester, _result(notes: '修好了下载完不弹安装'));

      expect(find.text('更新内容'), findsOneWidget);
      expect(find.textContaining('修好了下载完不弹安装'), findsOneWidget);
    });

    testWidgets('UD-04 没有更新说明时不渲染空区块', (tester) async {
      await _open(tester, _result(notes: ''));

      expect(find.text('更新内容'), findsNothing);
    });

    testWidgets('UD-05 备用源没有 APK 直链时可打开发布页', (tester) async {
      await _open(tester, _result(withApk: false, source: 'github'));

      expect(find.text('打开网盘下载'), findsOneWidget);
      await _openSourceMenu(tester);
      await tester.tap(_sourceOption('GitHub'));
      await tester.pumpAndSettle();
      expect(find.text('前往发布页'), findsOneWidget);
      expect(find.text('立即更新'), findsNothing);
    });

    testWidgets('UD-06 点「稍后再说」会通知调用方并关闭弹窗', (tester) async {
      var postponed = 0;
      await _open(tester, _result(), onPostpone: () => postponed++);

      await tester.tap(find.text('稍后再说'));
      await tester.pumpAndSettle();

      expect(postponed, 1);
      expect(find.text('发现新版本 v1.1.77'), findsNothing);
    });
  });

  group('更新弹窗 — 更新说明渲染', () {
    testWidgets('UD-07 按 Markdown 渲染，不再露出 ### 与 - 标记', (tester) async {
      await _open(
        tester,
        _result(notes: '### 修复\n\n- 下载完不弹安装包\n- 空白处双击不出工具栏'),
      );

      expect(find.textContaining('###'), findsNothing);
      expect(find.textContaining('修复'), findsWidgets);
      expect(find.textContaining('下载完不弹安装包'), findsOneWidget);
      expect(find.textContaining('- 空白处双击不出工具栏'), findsNothing);
    });

    testWidgets('UD-08 裁掉发布说明末尾的下载区块', (tester) async {
      await _open(
        tester,
        _result(
          notes: '### 修复\n\n- 改了下载退路\n\n---\n\n'
              '### 下载\n\n| 源 | 地址 |\n| --- | --- |\n'
              '| 国内 | [Gitee 发行版](https://gitee.com/x) |',
        ),
      );

      expect(find.textContaining('改了下载退路'), findsOneWidget);
      expect(find.textContaining('Gitee 发行版'), findsNothing);
      expect(find.textContaining('| 国内 |'), findsNothing);
    });
  });

  group('更新弹窗 — 下载源', () {
    testWidgets('UD-09 默认选中并打开夸克网盘分享页', (tester) async {
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await _open(tester, _result());

      expect(find.text('夸克网盘'), findsOneWidget);
      expect(find.text('Gitee'), findsNothing);
      expect(find.text('GitHub'), findsNothing);
      await tester.tap(find.text('打开网盘下载'));
      await tester.pumpAndSettle();
      expect(calls.single.method, 'launch');
      final arguments = calls.single.arguments as Map<Object?, Object?>;
      expect(arguments['url'], 'https://pan.quark.cn/s/b6295fc61570');
      expect(arguments['useWebView'], isFalse);
    });

    testWidgets('UD-10 点五次关于页版本号后解锁 Gitee', (tester) async {
      await _open(tester, _result());
      await _openSourceMenu(tester);
      expect(_sourceOption('夸克网盘'), findsOneWidget);
      expect(_sourceOption('GitHub'), findsOneWidget);
      expect(_sourceOption('Gitee'), findsNothing);

      await tester.pumpWidget(
        const MaterialApp(key: ValueKey('about'), home: AboutScreen()),
      );
      await tester.pumpAndSettle();
      final version = find.text('版本 ${AppConfig.getFullVersionInfo()}');
      await tester.ensureVisible(version);
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      for (var i = 0; i < 4; i++) {
        await tester.tap(version);
      }
      await tester.pump();
      expect(prefs.getBool(AppConfig.prefKeyGiteeDownloads), isNull);
      await tester.tap(version);
      await tester.pumpAndSettle();
      expect(prefs.getBool(AppConfig.prefKeyGiteeDownloads), isTrue);
      expect(find.text('已启用 Gitee 下载源'), findsOneWidget);

      await _open(tester, _result());
      await _openSourceMenu(tester);
      final options = tester.widgetList<CheckedPopupMenuItem<dynamic>>(
        find.byWidgetPredicate(
          (widget) => widget is CheckedPopupMenuItem<dynamic>,
        ),
      );
      expect(options.map((item) => (item.child! as Text).data), [
        '夸克网盘',
        'Gitee',
        'GitHub',
      ]);
      expect(options.map((item) => item.checked), [true, false, false]);

      await tester.tap(_sourceOption('GitHub'));
      await tester.pumpAndSettle();
      expect(find.text('GitHub'), findsOneWidget);
      expect(find.text('Gitee'), findsNothing);
      expect(find.text('夸克网盘'), findsNothing);
      expect(find.text('立即更新'), findsOneWidget);

      await _openSourceMenu(tester);
      await tester.tap(_sourceOption('Gitee'));
      await tester.pumpAndSettle();
      expect(find.text('Gitee'), findsOneWidget);
      expect(find.text('立即更新'), findsOneWidget);
    });

    testWidgets('UD-11 只有 GitHub 直链时仍可切换到它立即更新', (tester) async {
      await _open(tester, _result(source: 'github'));
      await _openSourceMenu(tester);
      expect(find.text('Gitee'), findsNothing);
      await tester.tap(_sourceOption('GitHub'));
      await tester.pumpAndSettle();
      expect(find.text('GitHub'), findsOneWidget);
      expect(find.text('立即更新'), findsOneWidget);
    });
  });
}
