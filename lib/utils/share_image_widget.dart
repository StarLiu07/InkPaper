import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:inkpaper/config/app_config.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/attachment_cache.dart';
import 'package:inkpaper/utils/image_cache_manager.dart';
import 'package:inkpaper/utils/memos_markdown_converter.dart';
import 'package:intl/intl.dart';

/// 🎨 分享模板枚举
enum ShareTemplateStyle {
  simple, // 简约风格（默认）
  card, // 卡片风格（纸卡 + 描边）
  gradient, // 纸墨风格（暖纸底）
  minimal, // 极简风格（Notion风格）
  magazine, // 杂志风格（Medium风格）
}

/// 分享图片 Widget - 用于生成分享图
/// 🔥 完全按照详情页的方式渲染，手动处理标签！
class ShareImageWidget extends StatelessWidget {
  // 🎨 自定义字体大小

  const ShareImageWidget({
    required this.content,
    required this.timestamp,
    super.key,
    this.username,
    this.isDarkMode = false,
    this.baseUrl,
    this.template = ShareTemplateStyle.simple,
    this.fontSize = 20.0, // 🎨 默认字体大小调整为 20
  });
  final String content;
  final DateTime timestamp;
  final String? username;
  final bool isDarkMode;
  final String? baseUrl;
  final ShareTemplateStyle template;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    // 根据模板类型渲染不同风格
    switch (template) {
      case ShareTemplateStyle.card:
        return _buildCardStyle();
      case ShareTemplateStyle.gradient:
        return _buildGradientStyle();
      case ShareTemplateStyle.minimal:
        return _buildMinimalStyle();
      case ShareTemplateStyle.magazine:
        return _buildMagazineStyle();
      case ShareTemplateStyle.simple:
        return _buildSimpleStyle();
    }
  }

  /// 🎨 简约风格（默认）
  Widget _buildSimpleStyle() {
    final bgColor =
        isDarkMode ? AppTheme.darkSurfaceColor : AppTheme.surfaceColor;
    final secondaryTextColor = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;

    return Container(
      width: 600,
      constraints: const BoxConstraints(minHeight: 400), // 🔧 设置最小高度，但允许扩展
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min, // 🔧 自适应内容高度
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildHeader(secondaryTextColor),
          const SizedBox(height: 24),
          // 🔥 使用 CustomizableMemoContent 支持字体大小调整
          CustomizableMemoContent(
            content: content,
            serverUrl: baseUrl,
            fontSize: fontSize, // 🎨 自定义字体大小
            isDarkMode: isDarkMode,
          ),
          const SizedBox(height: 32),
          _buildFooter(secondaryTextColor),
        ],
      ),
    );
  }

  /// 🎨 卡片风格（纸卡 + 细描边）
  Widget _buildCardStyle() {
    const secondaryTextColor = AppTheme.textSecondaryColor;

    return Container(
      width: 600,
      constraints: const BoxConstraints(minHeight: 400), // 🔧 设置最小高度
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: AppTheme.backgroundColor,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Container(
        padding: const EdgeInsets.all(28),
        decoration: BoxDecoration(
          color: AppTheme.surfaceColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppTheme.dividerColor),
          boxShadow: AppTheme.paperCardShadow(),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min, // 🔧 自适应内容高度
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildHeader(secondaryTextColor),
            const SizedBox(height: 20),
            CustomizableMemoContent(
              content: content,
              serverUrl: baseUrl,
              fontSize: fontSize, // 🎨 自定义字体大小
            ),
            const SizedBox(height: 24),
            _buildFooter(secondaryTextColor),
          ],
        ),
      ),
    );
  }

  /// 🎨 纸墨风格（单一暖纸底 + hairline 描边）
  Widget _buildGradientStyle() => Container(
        width: 600,
        constraints: const BoxConstraints(minHeight: 400), // 🔧 设置最小高度
        padding: const EdgeInsets.all(32),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              AppTheme.backgroundColor,
              AppTheme.surfaceColor,
            ],
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppTheme.dividerColor),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min, // 🔧 自适应内容高度
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildHeader(AppTheme.textTertiaryColor),
            const SizedBox(height: 24),
            CustomizableMemoContent(
              content: content,
              serverUrl: baseUrl,
              fontSize: fontSize, // 🎨 自定义字体大小
            ),
            const SizedBox(height: 32),
            _buildFooter(AppTheme.textTertiaryColor),
          ],
        ),
      );

  /// 🎨 极简风格（Notion风格）
  Widget _buildMinimalStyle() {
    const borderColor = AppTheme.dividerColor;

    return Container(
      width: 600,
      constraints: const BoxConstraints(minHeight: 400), // 🔧 设置最小高度
      padding: const EdgeInsets.all(40),
      decoration: BoxDecoration(
        color: AppTheme.surfaceColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min, // 🔧 自适应内容高度
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CustomizableMemoContent(
            content: content,
            serverUrl: baseUrl,
            fontSize: fontSize, // 🎨 自定义字体大小
          ),
          const SizedBox(height: 32),
          const Divider(color: borderColor, height: 1),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                username?.isNotEmpty ?? false ? username! : AppConfig.appName,
                style: const TextStyle(
                  color: AppTheme.textSecondaryColor,
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                ),
              ),
              Text(
                DateFormat('yyyy/MM/dd').format(timestamp),
                style: const TextStyle(
                  color: AppTheme.textTertiaryColor,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 🎨 杂志风格（Medium风格）
  Widget _buildMagazineStyle() => Container(
        width: 600,
        constraints: const BoxConstraints(minHeight: 400), // 🔧 设置最小高度
        padding: const EdgeInsets.all(40),
        decoration: BoxDecoration(
          color: AppTheme.surfaceColor,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min, // 🔧 自适应内容高度
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 大标题样式
            Container(
              padding: const EdgeInsets.only(left: 8, bottom: 16),
              decoration: const BoxDecoration(
                border: Border(
                  left: BorderSide(color: AppTheme.primaryColor, width: 4),
                ),
              ),
              child: const Text(
                AppConfig.appName,
                style: TextStyle(
                  color: AppTheme.primaryColor,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.2,
                ),
              ),
            ),
            const SizedBox(height: 24),
            CustomizableMemoContent(
              content: content,
              serverUrl: baseUrl,
              fontSize: fontSize, // 🎨 自定义字体大小
            ),
            const SizedBox(height: 32),
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceSubtleColor,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    username?.isNotEmpty ?? false ? username! : '匿名',
                    style: const TextStyle(
                      color: AppTheme.textSecondaryColor,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  DateFormat('yyyy年MM月dd日').format(timestamp),
                  style: const TextStyle(
                    color: AppTheme.textTertiaryColor,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ],
        ),
      );

  Widget _buildHeader(Color secondaryTextColor) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            username?.isNotEmpty ?? false ? username! : AppConfig.appName,
            style: TextStyle(
              color: secondaryTextColor,
              fontSize: 14,
              fontWeight: FontWeight.w400,
            ),
          ),
          Text(
            DateFormat('yyyy/MM/dd HH:mm').format(timestamp),
            style: TextStyle(
              color: secondaryTextColor,
              fontSize: 14,
              fontWeight: FontWeight.w400,
            ),
          ),
        ],
      );

  // 🔥 已删除旧的 _buildContent 方法，现在直接使用 SimpleMemoContent

  Widget _buildFooter(Color secondaryTextColor) => Align(
        alignment: Alignment.centerRight,
        child: Text(
          AppConfig.appName,
          style: TextStyle(
            color: secondaryTextColor,
            fontSize: 12,
            fontWeight: FontWeight.w300,
          ),
        ),
      );
}

/// 🎨 自定义字体大小的Memo内容组件（用于分享图片）
class CustomizableMemoContent extends StatelessWidget {
  const CustomizableMemoContent({
    required this.content,
    super.key,
    this.serverUrl,
    this.fontSize = 20.0,
    this.isDarkMode = false,
  });
  final String content;
  final String? serverUrl;
  final double fontSize;
  final bool isDarkMode;

  @override
  Widget build(BuildContext context) {
    final converter = MemosMarkdownConverter(serverUrl: serverUrl);
    final convertedContent = converter.convert(content);
    final primaryText =
        isDarkMode ? AppTheme.darkTextPrimaryColor : AppTheme.textPrimaryColor;
    final secondaryText = isDarkMode
        ? AppTheme.darkTextSecondaryColor
        : AppTheme.textSecondaryColor;
    final codeFill = isDarkMode
        ? AppTheme.darkSurfaceRaisedColor
        : AppTheme.surfaceSubtleColor;

    return MarkdownBody(
      data: convertedContent,
      softLineBreak: true,
      styleSheetTheme: MarkdownStyleSheetBaseTheme.material,
      styleSheet: MarkdownStyleSheet(
        p: TextStyle(
          color: primaryText,
          fontSize: fontSize, // 🎨 使用自定义字体大小
          height: 1.6,
          fontWeight: FontWeight.w400,
        ),
        code: TextStyle(
          color: primaryText,
          fontSize: fontSize - 1, // 代码字体稍小
          fontFamily: 'SF Mono',
          backgroundColor: codeFill,
        ),
        codeblockDecoration: BoxDecoration(
          color: codeFill,
          borderRadius: BorderRadius.circular(8),
        ),
        codeblockPadding: const EdgeInsets.all(12),
        // 中文没有真正的斜体，引用靠次级墨色 + 左侧细线区分层级
        blockquote: TextStyle(
          color: secondaryText,
          fontSize: fontSize,
        ),
        blockquoteDecoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: isDarkMode
                  ? AppTheme.darkDividerColor
                  : AppTheme.dividerColor,
              width: 2,
            ),
          ),
        ),
        h1: TextStyle(
          color: primaryText,
          fontSize: fontSize + 3,
          fontWeight: FontWeight.bold,
          height: 1.34,
        ),
        h2: TextStyle(
          color: primaryText,
          fontSize: fontSize + 2,
          fontWeight: FontWeight.bold,
          height: 1.36,
        ),
        h3: TextStyle(
          color: primaryText,
          fontSize: fontSize + 1,
          fontWeight: FontWeight.w600,
          height: 1.4,
        ),
        a: TextStyle(
          color:
              isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor,
          fontSize: fontSize,
          decoration: TextDecoration.none,
          fontWeight: FontWeight.w500,
        ),
        listBullet: TextStyle(
          color: secondaryText,
          fontSize: fontSize,
        ),
        tableBody: TextStyle(
          color: primaryText,
          fontSize: fontSize,
        ),
      ),
      imageBuilder: (uri, title, alt) => _buildImage(context, uri),
    );
  }

  Widget _buildImage(BuildContext context, Uri uri) {
    final imagePath = uri.toString();

    // 🔥 不使用 Provider，直接使用传入的参数（解决 Overlay 上下文问题）
    if (kDebugMode) {
      debugPrint('🖼️ ShareImage: 处理图片路径: $imagePath');
    }

    // 处理HTTP/HTTPS图片
    if (imagePath.startsWith('http://') || imagePath.startsWith('https://')) {
      if (kDebugMode) {
        debugPrint('🌐 ShareImage: HTTP/HTTPS 图片 $imagePath');
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: CachedNetworkImage(
            imageUrl: imagePath,
            cacheManager: ImageCacheManager.authImageCache,
            fit: BoxFit.contain,
            placeholder: (context, url) => Container(
              height: 200,
              color: isDarkMode
                  ? AppTheme.darkSurfaceRaisedColor
                  : AppTheme.surfaceSubtleColor,
              child: const Center(
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
            errorWidget: (context, url, error) => Container(
              height: 200,
              padding: const EdgeInsets.all(16),
              color: isDarkMode
                  ? AppTheme.darkSurfaceRaisedColor
                  : AppTheme.surfaceSubtleColor,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.broken_image,
                    color: AppTheme.textTertiaryColor,
                    size: 48,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '图片加载失败',
                    style: TextStyle(
                      fontSize: fontSize - 3,
                      color: AppTheme.textTertiaryColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // 已缓存到本地的服务端附件：生成分享图时读本地，离线也能出图
    final cachedAttachment = AttachmentCache.instance.fileFor(imagePath);
    if (cachedAttachment != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.file(
            cachedAttachment,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stackTrace) => Container(
              height: 200,
              padding: const EdgeInsets.all(16),
              color: isDarkMode
                  ? AppTheme.darkSurfaceRaisedColor
                  : AppTheme.surfaceSubtleColor,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.broken_image,
                    color: AppTheme.textTertiaryColor,
                    size: 48,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '图片加载失败',
                    style: TextStyle(
                      fontSize: fontSize - 3,
                      color: AppTheme.textTertiaryColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // 旧版正文里的服务器资源路径：分享图在独立的 Overlay 里渲染，
    // 账号退役后也拿不到令牌，只有本机缓存副本可用。
    final cachedLegacy = AttachmentCache.instance.fileFor(imagePath);
    if (cachedLegacy != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.file(cachedLegacy, fit: BoxFit.contain),
        ),
      );
    }

    // 处理本地文件
    if (imagePath.startsWith('file://')) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.file(
            File(imagePath.replaceFirst('file://', '')),
            fit: BoxFit.contain,
          ),
        ),
      );
    }

    return const SizedBox();
  }
}
