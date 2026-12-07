// ============================================================
// 单元测试 · 更新安装包复用
//
// 弹窗是短命对象：用户点「稍后安装」关掉 App、或者进程被系统回收，内存里的
// 缓存就没了，但 `cacheDir/updates` 下的安装包还在。这里验证进程内缓存 miss
// 后能按版本号把上次下完的包认回来，并且只认大小和 Release 公布的字节数
// 精确对上的文件。
// ============================================================

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/config/app_config.dart';
import 'package:inkpaper/services/update_check_service.dart';
import 'package:inkpaper/services/update_installer.dart';

/// 一个永远不会被解析的直链：用例如果退化成真的走网络，会立刻失败而不是
/// 悄悄下一个几十 MB 的包。
const String _unreachableApk = 'https://inkpaper.invalid/InkPaper-1.1.77.apk';

UpdateCheckResult _result({required int? size, String latest = '1.1.77'}) =>
    UpdateCheckResult(
      currentVersion: '1.1.76',
      latestVersion: latest,
      releasePageUrl: Uri.parse(
        'https://github.com/StarLiu07/InkPaper/releases/tag/v$latest',
      ),
      releaseName: 'InkPaper v$latest',
      releaseNotes: '- 修好了下载',
      apkDownloadUrl: Uri.parse(_unreachableApk),
      apkSizeBytes: size,
      sourceId: 'github',
      sourceLabel: 'GitHub',
    );

Future<File> _writeApk(Directory dir, String name, int bytes) async {
  final file = File('${dir.path}${Platform.pathSeparator}$name');
  await file.writeAsBytes(List<int>.filled(bytes, 0), flush: true);
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(AppConfig.channelNativeAlarm);
  late Directory updatesDir;

  setUp(() async {
    UpdateInstaller.forgetCache();
    updatesDir = await Directory.systemTemp.createTemp('inkpaper-updates-test');
    // 原生侧给的目录：Android 上是 cacheDir/updates，这里换成临时目录。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getApkUpdatesDir') {
        return updatesDir.path;
      }
      return null;
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await updatesDir.delete(recursive: true);
    UpdateInstaller.forgetCache();
  });

  test('UI-01 进程内缓存 miss 后按版本号复用已下完的安装包', () async {
    final apk = await _writeApk(updatesDir, 'InkPaper-1.1.77.apk', 4096);
    // 模拟重启：内存缓存清空，只剩盘上的文件。
    UpdateInstaller.forgetCache();

    final file = await UpdateInstaller().download(_result(size: 4096));

    expect(file.path, apk.path);
    // 复用之后缓存也要补回来，同一进程里再点一次安装不必再找。
    expect(UpdateInstaller.cachedApkFor('1.1.77')?.path, apk.path);
  });

  test('UI-02 大小对不上的安装包不会被复用', () async {
    await _writeApk(updatesDir, 'InkPaper-1.1.77.apk', 1024);
    UpdateInstaller.forgetCache();

    expect(
      await UpdateInstaller.findDownloadedApk(_result(size: 4096)),
      isNull,
    );
    expect(UpdateInstaller.cachedApkFor('1.1.77'), isNull);
  });

  test('UI-03 只有 .part 半成品时不算已下好', () async {
    // 大小刚好对上也不行：`.part` 是没改名的半成品。
    await _writeApk(updatesDir, 'InkPaper-1.1.77.apk.part', 4096);
    UpdateInstaller.forgetCache();

    expect(
      await UpdateInstaller.findDownloadedApk(_result(size: 4096)),
      isNull,
    );
  });

  test('UI-04 Release 没给字节数时不复用，无法确认完整性', () async {
    await _writeApk(updatesDir, 'InkPaper-1.1.77.apk', 4096);
    UpdateInstaller.forgetCache();

    expect(
      await UpdateInstaller.findDownloadedApk(_result(size: null)),
      isNull,
    );
    expect(UpdateInstaller.cachedApkFor('1.1.77'), isNull);
  });

  test('UI-05 文件被系统清掉后退回正常下载', () async {
    final apk = await _writeApk(updatesDir, 'InkPaper-1.1.77.apk', 4096);
    UpdateInstaller.forgetCache();
    expect(
      await UpdateInstaller.findDownloadedApk(_result(size: 4096)),
      isNotNull,
    );

    // 系统回收缓存目录：内存里的路径要作废，下一次下载重新走网络。
    await apk.delete();
    expect(UpdateInstaller.cachedApkFor('1.1.77'), isNull);
    expect(
      await UpdateInstaller.findDownloadedApk(_result(size: 4096)),
      isNull,
    );
  });
}
