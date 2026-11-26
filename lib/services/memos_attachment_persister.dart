import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:inkpaper/models/memos_import_source.dart';
import 'package:inkpaper/models/memos_remote_note.dart';
import 'package:inkpaper/services/memos_read_session.dart';
import 'package:inkpaper/utils/attachment_maintenance.dart';
import 'package:path_provider/path_provider.dart';

/// 下载单个附件的回调。
///
/// 生产实现就是 `MemosReadSession.readAttachment`（同源才带令牌）；测试里换成
/// 内存实现，附件链路的用例因此不依赖网络，也能精确注入失败。
typedef MemosAttachmentDownload = Future<MemosAttachmentData> Function(
  String pathOrUrl,
);

/// 一条远端笔记的附件落地结果。
class MemosAttachmentPersistResult {
  const MemosAttachmentPersistResult({
    required this.content,
    required this.resourceList,
    required this.savedFiles,
    required this.failures,
  });

  /// 改写过附件路径的正文。
  final String content;

  /// 结构化元数据：顺序与远端 `attachments` 一致，服务器资源的路径已换成本地
  /// `file://` 绝对路径，普通外链原样保留。
  final List<Map<String, dynamic>> resourceList;

  /// 本次真正写进磁盘的文件（绝对路径），供调用方在事务失败时清理。
  final List<String> savedFiles;

  /// 失败原因（人类可读），非空即表示这条笔记的附件不齐、不该提交。
  final List<String> failures;

  bool get isComplete => failures.isEmpty;
}

/// 把一条 Memos 笔记的附件下载到应用管理的本地目录，并改写正文与资源路径。
///
/// 分工（MI-03B）：
/// * **只处理服务器资源**。`attachments` 里带 `http(s)` 外链的项按「普通外链
///   保留原样」处理：不下载、不改写，正文里还是那个地址。
/// * **文件名带来源指纹**：不同服务器 / 账号下的同名资源必须落在不同文件上，
///   否则后导入的会把先导入的覆盖掉。命名沿用
///   [localFileNameForAttachment] 的可读前缀与 sha1 短摘要，再拼上
///   [MemosImportSource.fingerprint]，重复执行得到同一个文件名。
/// * **落到 `<documents>/images/`**，正文与 `resourceList` 写 `file://` 绝对
///   路径：与编辑器保存本地图片、以及备份解包后的写法完全一致，离线播放与
///   ZIP/WebDAV 往返都走同一条链路。
/// * **单条笔记要么全齐、要么全不写**。任一附件失败就记录失败原因并返回
///   `isComplete == false`，由导入器把整条笔记计入失败；本条已下载的文件由
///   调用方用 [discard] 清掉，下次重试重新下载。
class MemosAttachmentPersister {
  MemosAttachmentPersister({
    required this.source,
    required this.download,
    Future<Directory> Function()? imagesDirectoryProvider,
  }) : _imagesDirectory = imagesDirectoryProvider ?? _defaultImagesDirectory;

  /// 这条导入的来源（baseUrl + accountId），参与本地文件名。
  final MemosImportSource source;

  final MemosAttachmentDownload download;
  final Future<Directory> Function() _imagesDirectory;

  static Future<Directory> _defaultImagesDirectory() async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory('${docs.path}/images');
  }

  /// 本地文件名：`memos_<来源指纹>_<原文件名>_<路径摘要>.<扩展名>`。
  ///
  /// 前半段沿用 [localFileNameForAttachment] 的可读命名（同一路径同源时稳定），
  /// 来源指纹插在 `memos_` 之后，保证跨服务器 / 账号的同名资源不撞车。
  String fileNameFor(String remotePath) {
    final base = localFileNameForAttachment(remotePath);
    const prefix = 'memos_';
    final tail = base.startsWith(prefix) ? base.substring(prefix.length) : base;
    return '$prefix${source.fingerprint}_$tail';
  }

  /// 下载并改写一条笔记的全部附件。
  ///
  /// 不做「部分成功」：任意一个服务器资源下载失败就把 `failures` 填上并返回，
  /// 调用方据此跳过整条笔记。已写下的文件列在 `savedFiles` 里，调用方决定
  /// 保留（成功提交）还是 [discard]（放弃）。
  Future<MemosAttachmentPersistResult> persist(MemosRemoteNote note) async {
    final attachments = note.attachments;
    if (attachments.isEmpty) {
      return MemosAttachmentPersistResult(
        content: note.content,
        resourceList: const <Map<String, dynamic>>[],
        savedFiles: const <String>[],
        failures: const <String>[],
      );
    }

    final directory = await _imagesDirectory();
    final savedFiles = <String>[];
    final failures = <String>[];
    final replacements = <String, String>{};
    final resourceList = <Map<String, dynamic>>[];

    for (final attachment in attachments) {
      if (!attachment.isResolvable) {
        // 建 URL 都失败的条目（name/uid/id 全缺）：保留原样，不占失败名额。
        resourceList.add(_resourceEntry(attachment, null));
        continue;
      }
      if (attachment.isExternalLink) {
        // 普通外链保留原样，不下载也不改写。
        resourceList.add(_resourceEntry(attachment, null));
        continue;
      }

      final target = File('${directory.path}/${fileNameFor(attachment.path)}');
      try {
        final data = await download(attachment.path);
        await _writeVerified(target, data.bytes);
        final localPath = 'file://${target.path}';
        savedFiles.add(target.path);
        for (final alias in _sourceAliases(attachment.path)) {
          replacements[alias] = localPath;
        }
        resourceList.add(_resourceEntry(attachment, localPath));
      } on Object catch (error) {
        failures.add('${attachment.path}: $error');
        resourceList.add(_resourceEntry(attachment, null));
      }
    }

    if (failures.isNotEmpty) {
      return MemosAttachmentPersistResult(
        content: note.content,
        resourceList: resourceList,
        savedFiles: savedFiles,
        failures: failures,
      );
    }

    return MemosAttachmentPersistResult(
      content: rewriteContent(note.content, replacements),
      resourceList: resourceList,
      savedFiles: savedFiles,
      failures: const <String>[],
    );
  }

  /// 删掉 [persist] 写下但最终没被任何笔记引用的文件。
  ///
  /// 只在「笔记行没提交成功」或「该笔记因附件不齐放弃」时调用；失败静默——
  /// 清理是尽力而为，留下一个没人引用的文件只会占空间，不会让数据变错。
  Future<void> discard(Iterable<String> paths) async {
    for (final path in paths) {
      try {
        final file = File(path);
        if (await file.exists()) {
          await file.delete();
        }
      } on Object catch (error) {
        debugPrint('MemosAttachmentPersister: 清理未引用附件失败 $path: $error');
      }
    }
  }

  /// 同一张图在正文里可能写作服务器相对路径、也可能写成带域名的绝对 URL。
  List<String> _sourceAliases(String remotePath) {
    final aliases = <String>{remotePath};
    final baseUrl = source.baseUrl;
    if (remotePath.startsWith('/')) {
      aliases.add('$baseUrl$remotePath');
    } else {
      aliases.add('$baseUrl/$remotePath');
    }
    return aliases.toList();
  }

  /// 只替换 Markdown 图片 / HTML img 的地址，避免误伤正文里的同名文字。
  ///
  /// 长 key 优先，防止一个路径是另一个的前缀时先被短的那个换掉。
  @visibleForTesting
  static String rewriteContent(
    String content,
    Map<String, String> replacements,
  ) {
    if (replacements.isEmpty || content.isEmpty) {
      return content;
    }
    final keys = replacements.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    var rewritten = content;
    for (final key in keys) {
      if (key.isEmpty) {
        continue;
      }
      final value = replacements[key]!;
      if (key == value) {
        continue;
      }
      rewritten = rewritten
          .replaceAll(']($key)', ']($value)')
          .replaceAll('src="$key"', 'src="$value"')
          .replaceAll("src='$key'", "src='$value'");
    }
    return rewritten;
  }

  /// 结构化元数据项：服务器资源写本地路径，外链 / 不可解析项保留原路径。
  static Map<String, dynamic> _resourceEntry(
    MemosRemoteAttachment attachment,
    String? localPath,
  ) {
    final entry = <String, dynamic>{};
    if (attachment.filename != null) {
      entry['filename'] = attachment.filename;
    }
    if (attachment.mimeType != null) {
      entry['type'] = attachment.mimeType;
    }
    if (attachment.size != null) {
      entry['size'] = attachment.size;
    }
    final path =
        localPath ?? (attachment.path.isEmpty ? null : attachment.path);
    if (path != null) {
      entry['externalLink'] = path;
      if (localPath != null) {
        entry['localPath'] = localPath;
        entry['path'] = localPath;
      }
    }
    return entry;
  }

  /// 先写 `.part` 再改名，最后核对字节数：进程中途退出只会留下 `.part`，
  /// 不会在正式文件名上留下一份长度不对的半成品。
  static Future<void> _writeVerified(File target, List<int> bytes) async {
    await target.parent.create(recursive: true);
    final staging = File('${target.path}.part');
    if (await staging.exists()) {
      await staging.delete();
    }
    await staging.writeAsBytes(bytes, flush: true);
    final written = await staging.length();
    if (written != bytes.length) {
      await staging.delete();
      throw Exception('附件写入不完整（$written/${bytes.length} 字节）');
    }
    await staging.rename(target.path);
  }
}
