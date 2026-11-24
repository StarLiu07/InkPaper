/// Memos 资源路径工具。
///
/// MI-01 拆掉同步后这里只剩「路径长什么样」和「拼成完整 URL」两件事：
/// 上传链路（图片/附件 multipart、资源 Markdown 生成）已随账号体系删除。
/// 后续「从 Memos 导入」读取附件时可以复用 [buildImageUrl] 与
/// [isServerResourcePath]。
class MemosResourceService {
  MemosResourceService({required this.baseUrl, this.token, this.serverVersion});

  final String baseUrl;
  final String? token;
  final int? serverVersion;

  static String buildResourcePath(Map<String, dynamic> data) {
    final externalLink = data['externalLink']?.toString();
    if (externalLink != null && externalLink.isNotEmpty) {
      return externalLink;
    }

    final name = data['name']?.toString();
    final filename = data['filename']?.toString();
    if (name != null &&
        name.startsWith('attachments/') &&
        filename != null &&
        filename.isNotEmpty) {
      return '/file/$name/$filename';
    }

    final uid = data['uid']?.toString() ?? name?.split('/').last;
    if (uid != null && uid.isNotEmpty) {
      return '/o/r/$uid';
    }

    final id = data['id']?.toString();
    if (id != null && id.isNotEmpty) {
      return '/o/r/$id';
    }

    throw Exception('服务器未返回可用的资源路径');
  }

  /// 构建完整的图片URL
  String buildImageUrl(String resourcePath) {
    // 如果已经是完整URL，直接返回
    if (resourcePath.startsWith('http://') ||
        resourcePath.startsWith('https://')) {
      return resourcePath;
    }

    if (resourcePath.startsWith('attachments/')) {
      return '$baseUrl/file/$resourcePath';
    }

    // 如果是Memos资源路径，支持多种格式
    if (isServerResourcePath(resourcePath)) {
      return '$baseUrl$resourcePath';
    }

    // 如果是纯ID，尝试构建为/o/r/格式
    if (!resourcePath.contains('/') && resourcePath.isNotEmpty) {
      return '$baseUrl/o/r/$resourcePath';
    }

    // 其他情况，尝试构建完整URL
    return '$baseUrl$resourcePath';
  }

  static bool isServerResourcePath(String resourcePath) =>
      resourcePath.startsWith('/o/r/') ||
      resourcePath.startsWith('/file/') ||
      resourcePath.startsWith('attachments/') ||
      resourcePath.startsWith('/resource/') ||
      resourcePath.startsWith('/api/v1/attachments/') ||
      resourcePath.startsWith('/api/v1/resource/');
}
