// ============================================================
// FLOMO-05 · Android 文档树会话的 Dart 端
//
// 原生端负责把 SAF 授权树复制成普通目录，这里用假 MethodChannel 验证：
// 返回值解析、取消、错误分类、刷新与释放的参数、以及暂存目录里的 HTML 查找
// （含中文、空格、百分号、井号和大小写扩展名）。
// 真机上的系统授权行为无法在桌面复现，由 Codex 在手机验收。
// ============================================================

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/services/flomo_import_directory_service.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(FlomoImportDirectoryService.channelName);

  late List<MethodCall> calls;
  late Directory tempDir;

  void install(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return handler(call);
    });
  }

  /// `MethodCall.arguments` 是 dynamic，读参数前先按 Map 收窄。
  Map<Object?, Object?> argumentsOf(MethodCall call) =>
      (call.arguments as Map<Object?, Object?>?) ?? <Object?, Object?>{};

  setUp(() {
    calls = <MethodCall>[];
    tempDir = Directory.systemTemp.createTempSync('flomo_dir_service');
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } on Object catch (error) {
      // Windows 上偶发占用，清理失败不影响断言。
      debugPrint('清理临时目录失败: $error');
    }
  });

  test('FD-01 pickDirectory 返回会话与暂存根目录', () async {
    install(
      (call) async => <String, Object?>{
        'sessionId': 'sess-1',
        'localRootPath': p.join(tempDir.path, 'snapshot-1'),
      },
    );

    final pick = await FlomoImportDirectoryService().pickDirectory();

    expect(pick, isNotNull);
    expect(pick!.sessionId, 'sess-1');
    expect(pick.localRootPath, p.join(tempDir.path, 'snapshot-1'));
    expect(calls.single.method, 'pickDirectory');
  });

  test('FD-02 用户取消返回 null', () async {
    install((call) async => null);

    final pick = await FlomoImportDirectoryService().pickDirectory();

    expect(pick, isNull);
  });

  test('FD-03 授权失效映射成 permission', () async {
    install((call) async {
      throw PlatformException(code: 'SAF_PERMISSION', message: '授权已回收');
    });

    await expectLater(
      FlomoImportDirectoryService().pickDirectory(),
      throwsA(
        isA<FlomoDirectoryException>()
            .having(
              (e) => e.failure,
              'failure',
              FlomoDirectoryFailure.permission,
            )
            .having((e) => e.code, 'code', 'SAF_PERMISSION'),
      ),
    );
  });

  test('FD-04 读取失败与繁忙分别映射成 read / busy', () async {
    install((call) async {
      throw PlatformException(code: 'SAF_READ', message: '读取失败');
    });
    await expectLater(
      FlomoImportDirectoryService().pickDirectory(),
      throwsA(
        isA<FlomoDirectoryException>()
            .having((e) => e.failure, 'failure', FlomoDirectoryFailure.read),
      ),
    );

    install((call) async {
      throw PlatformException(code: 'SAF_BUSY', message: '还在选');
    });
    await expectLater(
      FlomoImportDirectoryService().pickDirectory(),
      throwsA(
        isA<FlomoDirectoryException>()
            .having((e) => e.failure, 'failure', FlomoDirectoryFailure.busy),
      ),
    );
  });

  test('FD-05 没有通道时映射成 unavailable', () async {
    // 不安装 handler：invokeMethod 抛 MissingPluginException。
    await expectLater(
      FlomoImportDirectoryService().pickDirectory(),
      throwsA(
        isA<FlomoDirectoryException>().having(
          (e) => e.failure,
          'failure',
          FlomoDirectoryFailure.unavailable,
        ),
      ),
    );
  });

  test('FD-06 refreshDirectory 带 sessionId 并返回新快照', () async {
    install(
      (call) async => <String, Object?>{
        'sessionId': argumentsOf(call)['sessionId'],
        'localRootPath': p.join(tempDir.path, 'snapshot-2'),
      },
    );

    final refreshed =
        await FlomoImportDirectoryService().refreshDirectory('sess-1');

    expect(refreshed.sessionId, 'sess-1');
    expect(refreshed.localRootPath, p.join(tempDir.path, 'snapshot-2'));
    expect(calls.single.method, 'refreshDirectory');
    expect(argumentsOf(calls.single)['sessionId'], 'sess-1');
  });

  test('FD-07 刷新未知会话映射成 session', () async {
    install((call) async {
      throw PlatformException(code: 'SAF_SESSION', message: '会话已释放');
    });

    await expectLater(
      FlomoImportDirectoryService().refreshDirectory('gone'),
      throwsA(
        isA<FlomoDirectoryException>()
            .having((e) => e.failure, 'failure', FlomoDirectoryFailure.session),
      ),
    );
  });

  test('FD-08 releaseDirectory 带 sessionId，重复释放不抛错', () async {
    install((call) async => true);
    final service = FlomoImportDirectoryService();

    await service.releaseDirectory('sess-1');
    await service.releaseDirectory('sess-1');

    expect(calls.map((call) => call.method).toList(), <String>[
      'releaseDirectory',
      'releaseDirectory',
    ]);
    expect(argumentsOf(calls.first)['sessionId'], 'sess-1');
  });

  test('FD-09 释放遇到已释放会话不报错', () async {
    install((call) async {
      throw PlatformException(code: 'SAF_SESSION', message: '已经没了');
    });

    await FlomoImportDirectoryService().releaseDirectory('gone');
  });

  test('FD-10 findHtmlFiles 递归且保留中文与特殊字符', () async {
    final root = Directory(p.join(tempDir.path, '导出 目录 %23'));
    final nested = Directory(p.join(root.path, '子 #目录'));
    Directory(p.join(root.path, 'file')).createSync(recursive: true);
    nested.createSync(recursive: true);
    File(p.join(root.path, '清单 1.HTML')).writeAsStringSync('<html>1</html>');
    File(p.join(nested.path, '说明%2F.htM')).writeAsStringSync('<html>2</html>');
    File(p.join(root.path, 'file', 'img.jpg')).writeAsStringSync('jpg');
    File(p.join(root.path, 'readme.md')).writeAsStringSync('md');

    final files = await FlomoImportDirectoryService().findHtmlFiles(root.path);

    expect(
      files.map((file) => p.relative(file.path, from: root.path)).toList(),
      <String>[
        p.join('子 #目录', '说明%2F.htM'),
        '清单 1.HTML',
      ],
    );
  });

  test('FD-11 没有 HTML 时抛 notFoundHtml', () async {
    final root = Directory(p.join(tempDir.path, 'empty'));
    root.createSync();
    File(p.join(root.path, 'note.txt')).writeAsStringSync('x');

    await expectLater(
      FlomoImportDirectoryService().findHtmlFiles(root.path),
      throwsA(
        isA<FlomoDirectoryException>().having(
          (e) => e.failure,
          'failure',
          FlomoDirectoryFailure.notFoundHtml,
        ),
      ),
    );
  });

  test('FD-12 暂存目录不存在时抛 read', () async {
    await expectLater(
      FlomoImportDirectoryService().findHtmlFiles(
        p.join(tempDir.path, 'not-there'),
      ),
      throwsA(
        isA<FlomoDirectoryException>()
            .having((e) => e.failure, 'failure', FlomoDirectoryFailure.read),
      ),
    );
  });

  test('FD-13 原生错误码与 Dart 映射一致', () async {
    // 这五个字符串是原生 FlomoImportErrors 的契约，Kotlin 侧同名单测锁定同一组值。
    expect(FlomoImportDirectoryService.codePick, 'SAF_PICK');
    expect(FlomoImportDirectoryService.codePermission, 'SAF_PERMISSION');
    expect(FlomoImportDirectoryService.codeRead, 'SAF_READ');
    expect(FlomoImportDirectoryService.codeBusy, 'SAF_BUSY');
    expect(FlomoImportDirectoryService.codeSession, 'SAF_SESSION');

    final cases = <String, FlomoDirectoryFailure>{
      FlomoImportDirectoryService.codePermission:
          FlomoDirectoryFailure.permission,
      FlomoImportDirectoryService.codeRead: FlomoDirectoryFailure.read,
      FlomoImportDirectoryService.codeBusy: FlomoDirectoryFailure.busy,
      FlomoImportDirectoryService.codeSession: FlomoDirectoryFailure.session,
      FlomoImportDirectoryService.codePick: FlomoDirectoryFailure.unavailable,
    };
    for (final entry in cases.entries) {
      install((call) async {
        throw PlatformException(code: entry.key, message: '来自原生');
      });
      await expectLater(
        FlomoImportDirectoryService().pickDirectory(),
        throwsA(
          isA<FlomoDirectoryException>()
              .having((e) => e.failure, 'failure', entry.value)
              .having((e) => e.code, 'code', entry.key),
        ),
        reason: '${entry.key} 应映射到 ${entry.value}',
      );
    }
  });

  test('FD-14 刷新时授权失效映射成 permission', () async {
    install((call) async {
      throw PlatformException(
        code: FlomoImportDirectoryService.codePermission,
        message: 'SecurityException: 授权已回收',
      );
    });

    await expectLater(
      FlomoImportDirectoryService().refreshDirectory('sess-1'),
      throwsA(
        isA<FlomoDirectoryException>().having(
          (e) => e.failure,
          'failure',
          FlomoDirectoryFailure.permission,
        ),
      ),
    );
  });
}
