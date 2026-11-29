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
    required this.createdFiles,
    required this.failures,
  });

  /// 改写过附件路径的正文。
  final String content;

  /// 结构化元数据：顺序与远端 `attachments` 一致，服务器资源的路径已换成本地
  /// `file://` 绝对路径，普通外链原样保留。
  final List<Map<String, dynamic>> resourceList;

  /// 本条笔记引用到的本地文件（绝对路径），含此前批次已经落地的同名文件。
  ///
  /// 只用于展示与统计，**不可以**拿它去做回滚：里面可能混着别的笔记正在
  /// 引用的文件，删掉就会连带毁掉别人的图。
  final List<String> savedFiles;

  /// 本次调用**新创建**的文件（绝对路径），此前不存在的那些。
  ///
  /// 回滚只能清这一份：它有明确的所有权——由本次导入写出、此前无人引用。
  /// 已存在的同名文件（`savedFiles` 里被复用的情况）不在此列。
  final List<String> createdFiles;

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
///   `isComplete == false`，由导入器把整条笔记计入失败；本次新建的文件由调用方
///   用 [discard] 清掉，下次重试重新下载。
/// * **回滚只清自己新建的文件**。文件名是确定性的，同一远端资源在多次导入里
///   落到同一个文件上；早先批次已提交的笔记可能正引用着它，因此「写之前就
///   存在」的文件一律只算复用、不算新建：既不重写（服务端换了字节也不能把
///   早先笔记正在用的那份改坏），回滚时也不删。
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
  /// 调用方据此跳过整条笔记。本次**新创建**的文件列在 `createdFiles` 里，调用方
  /// 回滚时只清这一份；此前已存在、这次被复用的同名文件不在此列，避免把上一批
  /// 笔记还在引用的图删掉。
  Future<MemosAttachmentPersistResult> persist(MemosRemoteNote note) async {
    final attachments = note.attachments;
    if (attachments.isEmpty) {
      return MemosAttachmentPersistResult(
        content: note.content,
        resourceList: const <Map<String, dynamic>>[],
        savedFiles: const <String>[],
        createdFiles: const <String>[],
        failures: const <String>[],
      );
    }

    final directory = await _imagesDirectory();
    final savedFiles = <String>[];
    final createdFiles = <String>[];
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
        // 确定性命名意味着同一个远端资源每次都是同一个文件名。早先批次已经
        // 落地的文件属于早先的笔记：这里既不覆盖（换了字节就把它改坏了），
        // 也不在回滚时删除（那是别人的文件）。
        final existedBefore = await target.exists();
        final data = await download(attachment.path);
        if (!existedBefore) {
          await _writeVerified(target, data.bytes);
        }
        final localPath = 'file://${target.path}';
        savedFiles.add(target.path);
        if (!existedBefore) {
          createdFiles.add(target.path);
        }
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
        createdFiles: createdFiles,
        failures: failures,
      );
    }

    return MemosAttachmentPersistResult(
      content: rewriteContent(note.content, replacements),
      resourceList: resourceList,
      savedFiles: savedFiles,
      createdFiles: createdFiles,
      failures: const <String>[],
    );
  }

  /// 删掉本次新建、但最终没被任何笔记引用的文件。
  ///
  /// 只接受 [MemosAttachmentPersistResult.createdFiles]，不接受 `savedFiles`：
  /// 后者含被复用的旧文件，删掉会连带毁掉早先批次笔记里的图（共享附件误删
  /// 的根因就在这里）。失败静默——清理是尽力而为，留下一个没人引用的文件只会
  /// 占空间，不会让数据变错。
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
