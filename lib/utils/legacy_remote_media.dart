import 'package:inkpaper/services/memos_resource_service.dart';

/// 旧版本把 Memos 服务器上的图片/视频地址（`/o/r/<uid>`、`/file/...`、
/// `attachments/...`）原样写在正文和 `resourceList` 里，渲染时再拼服务器
/// 地址、带上访问令牌去取。
///
/// MI-01 退役了账号与同步：服务器地址和令牌都不再保存，这类路径已经没有
/// 联网解析的可能。已经下载过的副本仍在 `AttachmentCache` 里（按路径的
/// sha1 命名），所以渲染侧只保留「读本地副本」一条路——有副本照常显示，
/// 没有就显示占位图。把历史附件真正搬进应用目录由 MI-03B 负责。
///
/// 判定逻辑本身仍复用协议适配里的 [MemosResourceService.isServerResourcePath]，
/// 部署形态不同时只改那一处。
bool isLegacyRemoteMediaPath(String path) =>
    MemosResourceService.isServerResourcePath(path);
