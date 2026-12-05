import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;

/// 目录会话失败的类别。
///
/// 页面按类别给不同反馈：取消不是错误；授权失效要重新选目录；读取失败带上
/// 具体原因；没有 HTML 走既有的「未找到 HTML」对话框；通道缺失只可能出现在
/// 非 Android 环境或测试里。
enum FlomoDirectoryFailure {
  /// 授权被回收或提供方不支持持久授权。
  permission,

  /// 读取/复制来源目录失败。
  read,

  /// 上一次目录选择还没结束。
  busy,

  /// 会话已被释放或不存在。
  session,

  /// 快照里没有 HTML 文件。
  notFoundHtml,

  /// 当前环境没有这个通道（桌面、测试或插件未注册）。
  unavailable,
}

/// 目录会话异常，页面按 [failure] 选择提示文案。
class FlomoDirectoryException implements Exception {
  const FlomoDirectoryException(
    this.failure,
    this.message, {
    this.code,
  });

  final FlomoDirectoryFailure failure;
  final String message;

  /// 平台返回的原始错误码，便于诊断。
  final String? code;

  @override
  String toString() => 'FlomoDirectoryException($failure, $message, $code)';
}

/// 一次目录会话的快照信息。
class FlomoDirectoryPick {
  const FlomoDirectoryPick({
    required this.sessionId,
    required this.localRootPath,
  });

  /// 会话 ID，刷新与释放都用它。
  final String sessionId;

  /// 应用私有暂存区里的快照根目录。
  final String localRootPath;
}

/// 目录会话能力。
///
/// 页面只依赖这个接口：真机走 [FlomoImportDirectoryService]，测试注入假实现，
/// 不用把平台通道塞进 widget 测试。
abstract class FlomoDirectorySessionService {
  /// 选择来源目录并等待完整快照；用户取消返回 null。
  Future<FlomoDirectoryPick?> pickDirectory();

  /// 从同一授权树重新生成快照，返回新的根目录。
  Future<FlomoDirectoryPick> refreshDirectory(String sessionId);

  /// 释放会话暂存目录。重复释放安全。
  Future<void> releaseDirectory(String sessionId);

  /// 在快照里递归查找 HTML。按路径排序，保证多文件选择的顺序稳定。
  Future<List<File>> findHtmlFiles(String localRootPath);
}

/// Android 文档树会话的 Dart 端。
///
/// 与原生 `com.didichou.inkpaper/flomo_import` 通道对齐：
/// - `pickDirectory` → `{sessionId, localRootPath}` 或 null；
/// - `refreshDirectory(sessionId)` → `{sessionId, localRootPath}`；
/// - `releaseDirectory(sessionId)` → 任意返回值。
class FlomoImportDirectoryService implements FlomoDirectorySessionService {
  FlomoImportDirectoryService({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'com.didichou.inkpaper/flomo_import';

  /// 与原生 `FlomoImportErrors` 一一对应的错误码。
  ///
  /// 原生会把读取途中的权限异常（SecurityException）归到 [codePermission]
  /// （授权被回收），其它 I/O 失败归到 [codeRead]；页面据此决定是重新授权
  /// 还是原地重试。
  static const String codePick = 'SAF_PICK';
  static const String codePermission = 'SAF_PERMISSION';
  static const String codeRead = 'SAF_READ';
  static const String codeBusy = 'SAF_BUSY';
  static const String codeSession = 'SAF_SESSION';

  final MethodChannel _channel;

  @override
  Future<FlomoDirectoryPick?> pickDirectory() async {
    final result = await _invokeMap('pickDirectory');
    if (result == null) {
      return null;
    }
    return _toPick(result);
  }

  @override
  Future<FlomoDirectoryPick> refreshDirectory(String sessionId) async {
    final result = await _invokeMap(
      'refreshDirectory',
      <String, Object?>{'sessionId': sessionId},
    );
    if (result == null) {
      throw const FlomoDirectoryException(
        FlomoDirectoryFailure.session,
        '刷新失败：原生端没有返回新快照',
      );
    }
    return _toPick(result);
  }

  @override
  Future<void> releaseDirectory(String sessionId) async {
    try {
      await _channel.invokeMethod<Object?>(
        'releaseDirectory',
        <String, Object?>{'sessionId': sessionId},
      );
    } on MissingPluginException {
      // 非 Android 环境没有这个通道，释放是空操作。
    } on PlatformException catch (error) {
      // 释放失败不影响页面继续使用：暂存目录会由下次启动的清理兜底。
      if (error.code != 'SAF_SESSION') {
        throw _mapError(error);
      }
    }
  }

  @override
  Future<List<File>> findHtmlFiles(String localRootPath) async {
    final directory = Directory(localRootPath);
    if (!await directory.exists()) {
      throw FlomoDirectoryException(
        FlomoDirectoryFailure.read,
        '暂存目录不存在：$localRootPath',
      );
    }
    final files = <File>[];
    try {
      await for (final entity in directory.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File && _isHtmlPath(entity.path)) {
          files.add(entity);
        }
      }
    } on Object catch (error) {
      throw FlomoDirectoryException(
        FlomoDirectoryFailure.read,
        '读取暂存目录失败：$error',
      );
    }
    files.sort(
      (a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()),
    );
    if (files.isEmpty) {
      throw FlomoDirectoryException(
        FlomoDirectoryFailure.notFoundHtml,
        '暂存目录里没有 HTML 文件：$localRootPath',
      );
    }
    return files;
  }

  /// HTML 内容摘要，用于确认刷新后的源文件仍是同一份。
  static Future<String> digestOf(File file) async {
    final bytes = await file.readAsBytes();
    return sha256.convert(bytes).toString();
  }

  Future<Map<String, Object?>?> _invokeMap(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    try {
      final raw = await _channel.invokeMethod<Object?>(method, arguments);
      if (raw == null) {
        return null;
      }
      if (raw is Map) {
        return <String, Object?>{
          for (final entry in raw.entries) '${entry.key}': entry.value,
        };
      }
      throw FlomoDirectoryException(
        FlomoDirectoryFailure.read,
        '原生返回的数据格式不正确：$raw',
      );
    } on MissingPluginException {
      throw const FlomoDirectoryException(
        FlomoDirectoryFailure.unavailable,
        '当前环境不支持目录授权读取',
        code: 'MISSING_PLUGIN',
      );
    } on PlatformException catch (error) {
      throw _mapError(error);
    }
  }

  FlomoDirectoryPick _toPick(Map<String, Object?> map) {
    final sessionId = map['sessionId'];
    final root = map['localRootPath'];
    if (sessionId is! String ||
        sessionId.isEmpty ||
        root is! String ||
        root.isEmpty) {
      throw const FlomoDirectoryException(
        FlomoDirectoryFailure.read,
        '原生返回的会话信息不完整',
      );
    }
    return FlomoDirectoryPick(sessionId: sessionId, localRootPath: root);
  }

  FlomoDirectoryException _mapError(PlatformException error) {
    final code = error.code;
    final message = error.message ?? '目录操作失败';
    switch (code) {
      case codePermission:
        return FlomoDirectoryException(
          FlomoDirectoryFailure.permission,
          message,
          code: code,
        );
      case codeBusy:
        return FlomoDirectoryException(
          FlomoDirectoryFailure.busy,
          message,
          code: code,
        );
      case codeSession:
        return FlomoDirectoryException(
          FlomoDirectoryFailure.session,
          message,
          code: code,
        );
      case codePick:
      case 'MISSING_PLUGIN':
        return FlomoDirectoryException(
          FlomoDirectoryFailure.unavailable,
          message,
          code: code,
        );
      default:
        return FlomoDirectoryException(
          FlomoDirectoryFailure.read,
          message,
          code: code,
        );
    }
  }

  static bool _isHtmlPath(String filePath) {
    final lower = path.extension(filePath).toLowerCase();
    return lower == '.html' || lower == '.htm';
  }
}
