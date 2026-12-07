// ============================================================
// 第三档测试 · 更新弹窗 Widget
//
// 下载与安装用可注入的假 UpdateInstaller 隔离系统通道：这里验证的是弹窗
// 自己的状态机、持久化开关与安装调用时机，真实下载速度和系统安装界面留给
// 真机验证。
// ============================================================

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/config/app_config.dart';
import 'package:inkpaper/screens/about_screen.dart';
import 'package:inkpaper/services/apk_install_service.dart';
import 'package:inkpaper/services/update_check_service.dart';
import 'package:inkpaper/services/update_download_service.dart';
import 'package:inkpaper/services/update_installer.dart';
import 'package:inkpaper/widgets/update_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _apkName = 'InkPaper-v1.1.77-android.apk';
const String _giteeApk =
    'https://gitee.com/liudengxing233/ink-paper/releases/download/v1.1.77/$_apkName';
const String _githubApk =
    'https://github.com/StarLiu07/InkPaper/releases/download/v1.1.77/$_apkName';

UpdateCheckResult _result({
  String current = '1.1.76',
  String latest = '1.1.77',
  String notes = '### 新增\n- 开屏检查更新',
  int? size = 52428800,
  bool withApk = true,
  String source = 'github',
}) {
  final isGitee = source == 'gitee';
  return UpdateCheckResult(
    currentVersion: current,
    latestVersion: latest,
    releasePageUrl: Uri.parse(
      isGitee
          ? 'https://gitee.com/liudengxing233/ink-paper/releases/tag/v$latest'
          : 'https://github.com/StarLiu07/InkPaper/releases/tag/v$latest',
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
  bool autoDownload = false,
  UpdateInstaller? installer,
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
              autoDownload: autoDownload,
              installer: installer,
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

/// 假的下载/安装链路：只记录调用次数，并把异步完成时机交给测试控制。
class _FakeInstaller extends UpdateInstaller {
  _FakeInstaller({this.downloadCompleter, this.downloadError});

  /// 为 null 时下载立即完成；给一个未完成的 Completer 就能把弹窗钉在下载态。
  final Completer<File>? downloadCompleter;

  /// 非 null 时第一次下载直接以这个异常失败，用来模拟目录创建、改名这类
  /// 会绕过下载服务、直接抛 FileSystemException 的写盘错误。
  final Object? downloadError;

  int downloadCalls = 0;
  int installCalls = 0;
  int cancelCalls = 0;

  @override
  Future<File> download(
    UpdateCheckResult result, {
    Uri? sourceUrl,
    List<Uri>? fallbackUrls,
    void Function(UpdateDownloadProgress progress)? onProgress,
  }) {
    downloadCalls++;
    final error = downloadError;
    if (error != null && downloadCalls == 1) {
      return Future<File>.error(error);
    }
    final completer = downloadCompleter;
    if (completer == null) {
      onProgress?.call(
        const UpdateDownloadProgress(received: 1024, total: 1024),
      );
      return Future<File>.value(File('InkPaper-${result.latestVersion}.apk'));
    }
    onProgress?.call(
      UpdateDownloadProgress(received: 0, total: result.apkSizeBytes),
    );
    return completer.future;
  }

  @override
  Future<ApkInstallStatus> install(File file) async {
    installCalls++;
    return ApkInstallStatus.started;
  }

  @override
  void cancel() {
    cancelCalls++;
  }
}

bool _switchValue(WidgetTester tester) =>
    tester.widget<Switch>(find.byType(Switch)).value;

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

/// 一个只有入口按钮的空页面；换 [key] 重建就能模拟 Navigator 整棵树被替换。
Future<BuildContext> _pumpPage(
  WidgetTester tester, {
  String key = 'page',
}) async {
  late BuildContext captured;
  await tester.pumpWidget(
    MaterialApp(
      key: ValueKey(key),
      home: Scaffold(
        body: Builder(
          builder: (context) {
            captured = context;
            return const Text('page');
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return captured;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // 同一版本号在上一用例里可能还开着弹窗，清掉防重复弹窗的全局锁。
    resetUpdateDialogGuards();
  });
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
      expect(find.text('GitHub'), findsOneWidget);
      expect(find.text('夸克网盘'), findsNothing);
      expect(find.text('Gitee'), findsNothing);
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

    testWidgets('UD-05 缺少 APK 直链时主按钮变成「前往发布页」', (tester) async {
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await _open(tester, _result(withApk: false));

      expect(find.text('前往发布页'), findsOneWidget);
      expect(find.text('立即更新'), findsNothing);

      await tester.tap(find.text('前往发布页'));
      await tester.pumpAndSettle();
      final arguments = calls.single.arguments as Map<Object?, Object?>;
      expect(
        arguments['url'],
        'https://github.com/StarLiu07/InkPaper/releases/tag/v1.1.77',
      );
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
    testWidgets('UD-09 默认选中 GitHub，且不再提供夸克网盘', (tester) async {
      await _open(tester, _result());

      expect(AppConfig.quarkUpdateShare, isEmpty);
      expect(find.text('GitHub'), findsOneWidget);
      expect(find.text('夸克网盘'), findsNothing);
      expect(find.text('立即更新'), findsOneWidget);

      await _openSourceMenu(tester);
      expect(_sourceOption('夸克网盘'), findsNothing);
      expect(_sourceOption('Gitee'), findsNothing);
      expect(_sourceOption('GitHub'), findsOneWidget);
    });

    testWidgets('UD-10 点五次关于页版本号后解锁 Gitee', (tester) async {
      await _open(tester, _result());
      await _openSourceMenu(tester);
      expect(_sourceOption('夸克网盘'), findsNothing);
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
        'Gitee',
        'GitHub',
      ]);
      expect(options.map((item) => item.checked), [false, true]);

      await tester.tap(_sourceOption('Gitee'));
      await tester.pumpAndSettle();
      expect(find.text('Gitee'), findsOneWidget);
      expect(find.text('GitHub'), findsNothing);
      expect(find.text('夸克网盘'), findsNothing);
      // 命中的是 GitHub 源，切到 Gitee 后没有对应直链，只能去发布页。
      expect(find.text('前往发布页'), findsOneWidget);
      expect(find.text('立即更新'), findsNothing);

      await _openSourceMenu(tester);
      await tester.tap(_sourceOption('GitHub'));
      await tester.pumpAndSettle();
      expect(find.text('GitHub'), findsOneWidget);
      expect(find.text('立即更新'), findsOneWidget);
    });

    testWidgets('UD-11 命中 Gitee 源时也默认走 GitHub 直链', (tester) async {
      await _open(tester, _result(source: 'gitee'));

      expect(find.text('GitHub'), findsOneWidget);
      expect(find.text('夸克网盘'), findsNothing);
      expect(find.text('立即更新'), findsOneWidget);

      await _openSourceMenu(tester);
      // 未解锁时 Gitee 仍不可见，只能确认默认选中 GitHub。
      expect(_sourceOption('Gitee'), findsNothing);
      expect(_sourceOption('GitHub'), findsOneWidget);
    });
  });

  group('关于页 — 自动下载开关', () {
    testWidgets('UD-12 自动下载默认关闭，切换后持久化', (tester) async {
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(const MaterialApp(home: AboutScreen()));
      await tester.pumpAndSettle();

      expect(find.text('自动下载更新'), findsOneWidget);
      expect(_switchValue(tester), isFalse);
      expect(prefs.getBool(AppConfig.prefKeyAutoDownloadUpdates), isNull);

      final toggle = find.byType(Switch);
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(_switchValue(tester), isTrue);
      expect(prefs.getBool(AppConfig.prefKeyAutoDownloadUpdates), isTrue);

      // 重建关于页：开关状态读自 SharedPreferences，而不是内存默认值。
      await tester.pumpWidget(
        const MaterialApp(key: ValueKey('about-rebuilt'), home: AboutScreen()),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      expect(_switchValue(tester), isTrue);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(_switchValue(tester), isFalse);
      expect(prefs.getBool(AppConfig.prefKeyAutoDownloadUpdates), isFalse);
    });
  });

  group('更新弹窗 — 自动下载', () {
    testWidgets('UD-13 自动下载完成后不自动安装，点「安装更新」才调用', (tester) async {
      final completer = Completer<File>();
      final installer = _FakeInstaller(downloadCompleter: completer);
      await _open(
        tester,
        _result(),
        autoDownload: true,
        installer: installer,
      );

      // 开屏检查拿到直链后直接开始下载，不需要再点「立即更新」。
      expect(installer.downloadCalls, 1);
      expect(find.text('取消下载'), findsOneWidget);
      expect(find.text('安装更新'), findsNothing);
      expect(installer.installCalls, 0);

      completer.complete(File('InkPaper-1.1.77.apk'));
      await tester.pumpAndSettle();

      // 下完停在「已下载」，不会自己拉起系统安装器。
      expect(find.text('已下载 v1.1.77'), findsOneWidget);
      expect(find.text('安装更新'), findsOneWidget);
      expect(installer.installCalls, 0);

      await tester.tap(find.text('安装更新'));
      await tester.pumpAndSettle();
      expect(installer.installCalls, 1);
      expect(find.text('已交给系统安装'), findsOneWidget);
    });

    testWidgets('UD-14 手动检查不受开关影响：点了才下载，下完直接安装', (tester) async {
      // 开关已开启，但「关于 → 检查更新」仍走原来的手动流程。
      SharedPreferences.setMockInitialValues({
        AppConfig.prefKeyAutoDownloadUpdates: true,
      });
      final completer = Completer<File>();
      final installer = _FakeInstaller(downloadCompleter: completer);
      await _open(tester, _result(), installer: installer);

      expect(installer.downloadCalls, 0);
      expect(find.text('立即更新'), findsOneWidget);

      await tester.tap(find.text('立即更新'));
      await tester.pump();
      expect(installer.downloadCalls, 1);

      completer.complete(File('InkPaper-1.1.77.apk'));
      await tester.pumpAndSettle();
      expect(installer.installCalls, 1);
      expect(find.text('已交给系统安装'), findsOneWidget);
      expect(find.text('安装更新'), findsNothing);
    });

    testWidgets('UD-15 没有 APK 直链时不自动下载，仍给发布页入口', (tester) async {
      final installer = _FakeInstaller(downloadCompleter: Completer<File>());
      await _open(
        tester,
        _result(withApk: false),
        autoDownload: true,
        installer: installer,
      );

      expect(installer.downloadCalls, 0);
      expect(installer.installCalls, 0);
      expect(find.text('前往发布页'), findsOneWidget);
      expect(find.text('取消下载'), findsNothing);
      expect(find.text('安装更新'), findsNothing);
    });

    testWidgets('UD-16 取消后迟到的下载成功不会接着安装', (tester) async {
      final completer = Completer<File>();
      final installer = _FakeInstaller(downloadCompleter: completer);
      await _open(
        tester,
        _result(),
        autoDownload: true,
        installer: installer,
      );
      expect(installer.downloadCalls, 1);

      await tester.tap(find.text('取消下载'));
      await tester.pump();
      expect(installer.cancelCalls, 1);
      // 等旧链路收尾期间不给重试入口。
      expect(find.text('立即更新'), findsNothing);
      expect(find.text('正在取消下载'), findsOneWidget);

      // 下载器在取消之后才「成功」返回：旧实现会拿这个结果继续安装。
      completer.complete(File('InkPaper-1.1.77.apk'));
      await tester.pumpAndSettle();
      expect(installer.installCalls, 0);
      expect(find.text('已下载 v1.1.77'), findsNothing);
      expect(find.text('立即更新'), findsOneWidget);
    });

    testWidgets('UD-17 取消后迟到的下载错误不会盖住提示界面', (tester) async {
      final completer = Completer<File>();
      final installer = _FakeInstaller(downloadCompleter: completer);
      await _open(
        tester,
        _result(),
        autoDownload: true,
        installer: installer,
      );

      await tester.tap(find.text('取消下载'));
      await tester.pump();
      expect(find.text('立即更新'), findsNothing);

      completer.completeError(const UpdateDownloadException('已取消下载'));
      await tester.pumpAndSettle();
      expect(find.text('更新没能完成'), findsNothing);
      expect(find.text('立即更新'), findsOneWidget);
      expect(installer.installCalls, 0);
    });

    testWidgets('UD-18 两个入口同时返回时只保留一个弹窗', (tester) async {
      final installer = _FakeInstaller(downloadCompleter: Completer<File>());
      final pageContext = await _pumpPage(tester);

      unawaited(
        showUpdateDialog(
          pageContext,
          _result(),
          autoDownload: true,
          installer: installer,
        ),
      );
      await tester.pumpAndSettle();
      expect(installer.downloadCalls, 1);
      expect(find.text('发现新版本 v1.1.77'), findsOneWidget);

      // 关于页手动检查在自动下载途中返回了同一版本：不能再开一个弹窗重复下载。
      unawaited(
        showUpdateDialog(pageContext, _result(), installer: installer),
      );
      await tester.pumpAndSettle();
      expect(find.text('发现新版本 v1.1.77'), findsOneWidget);
      expect(find.text('下载源'), findsNothing);
      expect(installer.downloadCalls, 1);
    });

    testWidgets('UD-19 取消后先等旧下载收尾，期间不能重试', (tester) async {
      final completer = Completer<File>();
      final installer = _FakeInstaller(downloadCompleter: completer);
      await _open(
        tester,
        _result(),
        autoDownload: true,
        installer: installer,
      );
      expect(installer.downloadCalls, 1);

      await tester.tap(find.text('取消下载'));
      await tester.pump();

      // 等待终止态：取消按钮没了，重试和关闭也都不给。
      expect(find.text('取消下载'), findsNothing);
      expect(find.text('立即更新'), findsNothing);
      expect(find.text('稍后再说'), findsNothing);
      expect(find.text('正在结束上一轮下载…'), findsOneWidget);
      expect(installer.downloadCalls, 1);

      // 旧链路收尾后才回到提示态，这时重试才不会和它抢同一个 .part 文件。
      completer.complete(File('InkPaper-1.1.77.apk'));
      await tester.pumpAndSettle();
      expect(find.text('立即更新'), findsOneWidget);

      await tester.tap(find.text('立即更新'));
      await tester.pumpAndSettle();
      expect(installer.downloadCalls, 2);
      expect(find.text('已下载 v1.1.77'), findsOneWidget);
    });

    testWidgets('UD-20 下载没收尾前，换一个版本也开不出新弹窗', (tester) async {
      final completer = Completer<File>();
      final installer = _FakeInstaller(downloadCompleter: completer);
      final context = await _pumpPage(tester);
      unawaited(
        showUpdateDialog(
          context,
          _result(),
          autoDownload: true,
          installer: installer,
        ),
      );
      await tester.pumpAndSettle();
      expect(installer.downloadCalls, 1);

      // Navigator 整棵树被换掉：弹窗没走 pop 就没了，下载链路还在跑。
      final fresh = await _pumpPage(tester, key: 'rebuilt');
      expect(find.text('发现新版本 v1.1.77'), findsNothing);

      // 换一个版本也不行：安装器下完会删掉别的版本安装包，同样会互删文件。
      unawaited(
        showUpdateDialog(
          fresh,
          _result(latest: '1.1.78'),
          installer: installer,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('发现新版本 v1.1.78'), findsNothing);
      expect(installer.downloadCalls, 1);

      // 旧链路收尾后，新版本才允许再弹。
      completer.complete(File('InkPaper-1.1.77.apk'));
      await tester.pumpAndSettle();
      unawaited(
        showUpdateDialog(
          fresh,
          _result(latest: '1.1.78'),
          installer: installer,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('发现新版本 v1.1.78'), findsOneWidget);
      expect(installer.downloadCalls, 1);
    });

    testWidgets('UD-21 写盘失败（FileSystemException）给提示和重试入口', (tester) async {
      // 目录创建、改名由 UpdateDownloadService 直接抛出，不走 UpdateDownloadException。
      final installer = _FakeInstaller(
        downloadError: const FileSystemException('目录创建失败', '/cache/updates'),
      );
      await _open(tester, _result(), autoDownload: true, installer: installer);

      expect(installer.downloadCalls, 1);
      expect(find.text('更新没能完成'), findsOneWidget);
      expect(find.textContaining('安装包没能保存到本地'), findsOneWidget);
      expect(find.text('重新下载'), findsOneWidget);
      expect(find.text('取消下载'), findsNothing);

      await tester.tap(find.text('重新下载'));
      await tester.pumpAndSettle();
      expect(installer.downloadCalls, 2);
      // 第二次成功：自动下载流程停在「已下载」等用户确认装。
      expect(find.text('已下载 v1.1.77'), findsOneWidget);
      expect(installer.installCalls, 0);
    });

    testWidgets('UD-22 自动下载失败后关闭，也算推迟这个版本', (tester) async {
      var postponed = 0;
      final installer = _FakeInstaller(
        downloadError: const UpdateDownloadException('下载失败（HTTP 500）'),
      );
      await _open(
        tester,
        _result(),
        autoDownload: true,
        onPostpone: () => postponed++,
        installer: installer,
      );

      expect(find.text('更新没能完成'), findsOneWidget);
      expect(postponed, 0);

      // 不记的话下次开屏还会自己再拉一遍同样下不动的包。
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(postponed, 1);
      expect(find.text('更新没能完成'), findsNothing);
    });

    testWidgets('UD-23 自动下载失败后按系统返回，同样记推迟', (tester) async {
      var postponed = 0;
      final installer = _FakeInstaller(
        downloadError: const UpdateDownloadException('下载失败（HTTP 500）'),
      );
      await _open(
        tester,
        _result(),
        autoDownload: true,
        onPostpone: () => postponed++,
        installer: installer,
      );
      expect(find.text('更新没能完成'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(postponed, 1);
      expect(find.text('更新没能完成'), findsNothing);
    });

    testWidgets('UD-24 手动检查下载失败后关闭不算推迟，保持原契约', (tester) async {
      var postponed = 0;
      final installer = _FakeInstaller(
        downloadError: const UpdateDownloadException('下载失败（HTTP 500）'),
      );
      await _open(
        tester,
        _result(),
        onPostpone: () => postponed++,
        installer: installer,
      );

      await tester.tap(find.text('立即更新'));
      await tester.pumpAndSettle();
      expect(find.text('更新没能完成'), findsOneWidget);

      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(postponed, 0);
    });
  });
}
