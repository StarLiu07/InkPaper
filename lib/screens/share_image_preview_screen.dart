import 'dart:async'; // 🚀 导入 Timer
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:inkpaper/config/app_config.dart'; // 🔥 导入AppConfig
import 'package:inkpaper/l10n/app_localizations_simple.dart'; // 🌍 国际化
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/image_utils.dart';
import 'package:inkpaper/utils/share_image_widget.dart'; // 🔥 导入模板枚举
import 'package:inkpaper/utils/share_utils.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

class ShareImagePreviewScreen extends StatefulWidget {
  const ShareImagePreviewScreen({
    required this.noteId,
    required this.content,
    required this.timestamp,
    super.key,
  });
  final String noteId;
  final String content;
  final DateTime timestamp;

  @override
  State<ShareImagePreviewScreen> createState() =>
      _ShareImagePreviewScreenState();
}

class _ShareImagePreviewScreenState extends State<ShareImagePreviewScreen> {
  ShareTemplateStyle _currentTemplate = ShareTemplateStyle.simple;
  bool _isGeneratingPreview = true; // 🔥 初始状态改为 true，避免闪现错误页面
  Uint8List? _previewImageBytes;
  double _fontSize = 20; // 🎨 默认字体大小调整为 20

  // 🚀 防抖定时器 - 避免频繁重新生成预览
  Timer? _debounceTimer;

  @override
  void initState() {
    super.initState();
    // 🔥 立即开始生成预览 - 延迟到 build 完成后
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _generatePreview();
      }
    });
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    super.dispose();
  }

  // 🎨 生成预览图（使用新方法，支持多模板）
  Future<void> _generatePreview() async {
    setState(() {
      _isGeneratingPreview = true;
    });

    try {
      final provider = Provider.of<AppProvider>(context, listen: false);
      // 分享卡片不再有账号/服务器身份：卡片按通用 Markdown 渲染图片，
      // 历史服务器资源只走本机缓存副本。

      // 🔥 修复：从resourceList中提取图片并添加到content（和详情页一样）
      var contentWithImages = widget.content;
      final notes = provider.notes;
      final currentNote = notes.firstWhere(
        (note) => note.id == widget.noteId,
        orElse: () => Note(
          id: widget.noteId,
          content: widget.content,
          createdAt: widget.timestamp,
          updatedAt: widget.timestamp,
        ),
      );

      // 检查content是否已包含图片
      final hasImagesInContent =
          RegExp(r'!\[.*?\]\((.*?)\)').hasMatch(contentWithImages);

      if (!hasImagesInContent && currentNote.resourceList.isNotEmpty) {
        // content中没有图片，但resourceList有，则添加
        final imagePaths = <String>[];
        for (final resource in currentNote.resourceList) {
          final uid = resource['uid'] as String?;
          final type = resource['type'] as String?;
          final filename = resource['filename'] as String?;

          // 🛡️ 过滤掉视频文件，只保留图片
          if (uid != null) {
            // 检查是否为视频文件
            var isVideo = false;
            if (type != null && type.toLowerCase().startsWith('video')) {
              isVideo = true;
            } else if (filename != null) {
              final ext = filename.toLowerCase();
              if (ext.endsWith('.mov') ||
                  ext.endsWith('.mp4') ||
                  ext.endsWith('.avi') ||
                  ext.endsWith('.mkv') ||
                  ext.endsWith('.webm') ||
                  ext.endsWith('.flv')) {
                isVideo = true;
              }
            }

            if (!isVideo) {
              imagePaths.add('/o/r/$uid');
            }
          }
        }

        if (imagePaths.isNotEmpty) {
          // 在内容末尾添加图片
          contentWithImages += '\n\n';
          for (final path in imagePaths) {
            contentWithImages += '![]($path)\n';
          }
        }
      }

      if (kDebugMode) {
        debugPrint('📄 SharePreview: 开始生成预览图...');
      }

      // 🔥 使用新的预览方法，传递包含图片的content和字体大小
      final imageBytes = await ShareUtils.generatePreviewImageFromWidget(
        context: context,
        content: contentWithImages, // ← 使用包含图片的content
        timestamp: widget.timestamp,
        template: _currentTemplate, // 🎨 传递模板参数
        fontSize: _fontSize, // 🎨 传递字体大小
      );

      if (!mounted) {
        if (kDebugMode) {
          debugPrint('⚠️ SharePreview: Widget 已卸载，取消更新状态');
        }
        return;
      }

      if (kDebugMode) {
        debugPrint('🔄 SharePreview: 准备调用 setState...');
      }

      setState(() {
        if (kDebugMode) {
          debugPrint('🔄 SharePreview: setState 内部执行中...');
        }
        _previewImageBytes = imageBytes;
        _isGeneratingPreview = false;
        if (kDebugMode) {
          debugPrint(
            '🔄 SharePreview: setState 内部完成 - _isGeneratingPreview = $_isGeneratingPreview',
          );
        }
      });

      if (kDebugMode) {
        debugPrint('✅ SharePreview: setState 调用完成');
      }

      // 🔧 强制触发下一帧渲染
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (kDebugMode) {
          debugPrint('🎬 SharePreview: PostFrameCallback 执行，强制标记需要重建');
        }
        if (mounted) {
          // 再次确保状态已更新
          setState(() {});
        }
      });
    } on Object catch (e) {
      setState(() {
        _isGeneratingPreview = false;
      });
      if (mounted) {
        final l10n = AppLocalizationsSimple.of(context);
        SnackBarUtils.showError(
          context,
          '${l10n?.shareImageGenerationFailed ?? "预览图生成失败"}: $e',
        );
      }
    }
  }

  // 🎨 构建预览内容
  Widget _buildPreviewContent(AppLocalizationsSimple? l10n) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = isDark ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final muted = theme.colorScheme.onSurfaceVariant;
    // 正在生成预览
    if (_isGeneratingPreview) {
      if (kDebugMode) {
        debugPrint('🎨 显示：加载中');
      }
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(
              valueColor: AlwaysStoppedAnimation<Color>(accent),
            ),
            const SizedBox(height: 16),
            Text(
              l10n?.shareImageGeneratingPreview ?? '正在生成预览...',
              style: TextStyle(color: muted, fontSize: 14),
            ),
            const SizedBox(height: 8),
            Text(
              l10n?.shareImageLoadingImages ?? '正在加载图片，请稍候...',
              style: TextStyle(
                color: muted.withValues(alpha: 0.7),
                fontSize: 12,
              ),
            ),
          ],
        ),
      );
    }

    // 预览图已生成
    if (_previewImageBytes != null) {
      if (kDebugMode) {
        debugPrint('🎨 显示：预览图 (${_previewImageBytes!.length} bytes)');
      }
      return SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(
              _previewImageBytes!,
              fit: BoxFit.fitWidth,
              width: double.infinity,
              gaplessPlayback: true, // 🔥 避免图片闪烁
            ),
          ),
        ),
      );
    }

    // 生成失败
    if (kDebugMode) {
      debugPrint('🎨 显示：错误');
    }
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.error_outline,
            size: 48,
            color: muted.withValues(alpha: 0.6),
          ),
          const SizedBox(height: 16),
          Text(
            l10n?.shareImageGenerationFailed ?? '图片生成失败',
            style: TextStyle(color: muted, fontSize: 16),
          ),
        ],
      ),
    );
  }

  // 🎨 显示模板选择器（参考备份样式 - 横向滚动）
  void _showTemplateSelector(AppLocalizationsSimple? l10n) {
    showGlassBottomSheet<void>(
      context: context,
      builder: (BuildContext sheetContext) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setModalState) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GlassSectionHeader(
                title: l10n?.shareImageChangeTemplate ?? '更换模板',
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              ),
              // 模板网格（横向滚动）
              SizedBox(
                height: 148,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  children: [
                    for (final template in ShareTemplateStyle.values) ...[
                      _buildTemplateCard(template, setModalState, l10n),
                      const SizedBox(width: 12),
                    ],
                  ],
                ),
              ),
              // 确定按钮
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
                child: SizedBox(
                  width: double.infinity,
                  child: GlassPrimaryButton(
                    label: '确定',
                    minimumSize: const Size(0, 42),
                    onPressed: () => Navigator.of(sheetContext).pop(),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // 🎨 构建模板卡片（横向滚动样式）
  Widget _buildTemplateCard(
    ShareTemplateStyle template,
    StateSetter setModalState,
    AppLocalizationsSimple? l10n,
  ) {
    // 获取模板名称（带回退文本）
    String title;
    switch (template) {
      case ShareTemplateStyle.simple:
        title = l10n?.shareTemplateSimple ?? '简约';
        break;
      case ShareTemplateStyle.card:
        title = l10n?.shareTemplateCard ?? '卡片';
        break;
      case ShareTemplateStyle.gradient:
        title = l10n?.shareTemplateGradient ?? '纸墨';
        break;
      case ShareTemplateStyle.minimal:
        title = l10n?.shareTemplateMinimal ?? '极简';
        break;
      case ShareTemplateStyle.magazine:
        title = l10n?.shareTemplateMagazine ?? '杂志';
        break;
    }
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    final accent =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final isSelected = _currentTemplate == template;

    final card = PaperSurfaceCard(
      padding: EdgeInsets.zero,
      child: SizedBox(
        width: 100,
        height: 140,
        child: Column(
          children: [
            // 模板预览
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: _getTemplatePreviewColor(template),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.fromBorderSide(
                      AppTheme.hairlineBorder(isDarkMode),
                    ),
                  ),
                  child: Center(
                    child: _getTemplatePreviewContent(template),
                  ),
                ),
              ),
            ),

            // 模板名称和选中标记
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (isSelected)
                    Icon(Icons.check_circle_rounded, color: accent, size: 13),
                  if (isSelected) const SizedBox(width: 4),
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight:
                          isSelected ? FontWeight.w600 : FontWeight.normal,
                      color: isSelected
                          ? accent
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    return GestureDetector(
      onTap: () {
        // 更新对话框中的状态
        setModalState(() {});
        // 更新主页面状态
        setState(() {
          _currentTemplate = template;
        });
        // 重新生成预览
        _generatePreview();
      },
      // 选中模板用青瓷发丝描边 + 淡青瓷底带标出。外层容器类型、圆角与
      // 1.5px 间隙在选中前后保持不变，只切换描边与底色，避免重建子树。
      child: Container(
        padding: const EdgeInsets.all(1.5),
        decoration: BoxDecoration(
          color: isSelected
              ? accent.withValues(alpha: isDarkMode ? 0.1 : 0.05)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isSelected
                ? accent.withValues(alpha: 0.55)
                : Colors.transparent,
            width: 1.25,
          ),
        ),
        child: card,
      ),
    );
  }

  // 获取模板预览颜色
  Color _getTemplatePreviewColor(ShareTemplateStyle template) {
    switch (template) {
      case ShareTemplateStyle.simple:
        return AppTheme.surfaceColor;
      case ShareTemplateStyle.card:
        return AppTheme.backgroundColor;
      case ShareTemplateStyle.gradient:
        return AppTheme.surfaceSubtleColor;
      case ShareTemplateStyle.minimal:
        return AppTheme.surfaceColor;
      case ShareTemplateStyle.magazine:
        return AppTheme.surfaceColor;
    }
  }

  // 获取模板预览内容
  Widget _getTemplatePreviewContent(ShareTemplateStyle template) {
    final primaryColor = _getTemplatePrimaryColor(template);

    return Container(
      padding: const EdgeInsets.all(2),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // 顶部日期和标题
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 20,
                height: 4,
                color: primaryColor.withValues(alpha: 0.7),
              ),
              Container(
                width: 15,
                height: 4,
                color: primaryColor.withValues(alpha: 0.7),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // 内容线条
          Container(
            width: double.infinity,
            height: 3,
            color: primaryColor.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 4),
          Container(
            width: double.infinity,
            height: 3,
            color: primaryColor.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 4),
          Container(
            width: double.infinity * 0.7,
            height: 3,
            color: primaryColor.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 8),
          // 底部信息
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              width: 25,
              height: 3,
              color: primaryColor.withValues(alpha: 0.6),
            ),
          ),
        ],
      ),
    );
  }

  // 获取模板主色调
  Color _getTemplatePrimaryColor(ShareTemplateStyle template) {
    switch (template) {
      case ShareTemplateStyle.simple:
        return AppTheme.textTertiaryColor;
      case ShareTemplateStyle.card:
        return AppTheme.primaryColor;
      case ShareTemplateStyle.gradient:
        return AppTheme.textSecondaryColor;
      case ShareTemplateStyle.minimal:
        return AppTheme.textTertiaryColor;
      case ShareTemplateStyle.magazine:
        return AppTheme.primaryColor;
    }
  }

  // 🎨 分享图片（支持多模板）
  Future<void> _shareImage() async {
    if (!mounted) {
      return;
    }

    final l10n = AppLocalizationsSimple.of(context);

    // ✅ 检查预览图是否已生成
    if (_previewImageBytes == null) {
      SnackBarUtils.showWarning(
        context,
        l10n?.shareImageWaitForPreview ?? '请等待预览图生成完成',
      );
      return;
    }

    try {
      if (kDebugMode) {
        debugPrint('📤 开始分享预览图...');
      }

      // ✅ 直接使用已生成的预览图分享（不重新生成！）
      final tempDir = await getTemporaryDirectory();
      final fileName =
          'inkpaper_share_${DateTime.now().millisecondsSinceEpoch}.png';
      final file = File('${tempDir.path}/$fileName');

      await file.writeAsBytes(_previewImageBytes!);

      await Share.shareXFiles(
        [XFile(file.path)],
        text:
            '来自${AppConfig.appName}的分享\n\n${widget.content.length > 100 ? '${widget.content.substring(0, 100)}...' : widget.content}',
      );

      if (kDebugMode) {
        debugPrint('✅ 分享完成');
      }
    } on Object catch (e) {
      if (mounted) {
        SnackBarUtils.showError(
          context,
          '${l10n?.shareImageShareFailed ?? "分享失败"}: $e',
        );
      }
      if (kDebugMode) {
        debugPrint('❌ 分享图片失败: $e');
      }
    }
  }

  // 保存图片
  Future<void> _saveImage() async {
    if (!mounted) {
      return;
    }

    final l10n = AppLocalizationsSimple.of(context);

    if (_previewImageBytes == null) {
      SnackBarUtils.showWarning(
        context,
        l10n?.shareImageWaitForPreview ?? '请等待预览图生成完成',
      );
      return;
    }

    final savingText = l10n?.shareImageSaving ?? '正在保存...';

    // 显示加载对话框
    unawaited(
      showGlassDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          content: Row(
            children: [
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  savingText,
                  style: TextStyle(
                    fontSize: 14,
                    color: Theme.of(dialogContext).colorScheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    try {
      await ImageUtils.saveImageBytes(
        context,
        _previewImageBytes!,
        fileName: 'inkpaper_share_${DateTime.now().millisecondsSinceEpoch}.png',
      );

      // 关闭加载对话框
      if (mounted) {
        Navigator.of(context).pop();
      }
    } on Object catch (e) {
      // 关闭加载对话框
      if (mounted) {
        Navigator.of(context).pop();
      }

      if (mounted) {
        final l10n = AppLocalizationsSimple.of(context);
        SnackBarUtils.showError(
          context,
          '${l10n?.shareImageSaveFailed ?? "保存失败"}: $e',
        );
      }
      if (kDebugMode) {
        debugPrint('Error saving image: $e');
      }
    }
  }

  // 🚀 防抖更新字体大小 - 实时预览
  void _updateFontSizeWithDebounce(double newSize) {
    setState(() {
      _fontSize = newSize;
    });

    // 取消之前的定时器
    _debounceTimer?.cancel();

    // 设置新的定时器：用户停止调整600ms后才重新生成预览
    _debounceTimer = Timer(const Duration(milliseconds: 600), () {
      if (mounted) {
        _generatePreview();
      }
    });
  }

  // 🎨 显示字体大小设置 - 实时预览版
  void _showFontSizeSettings(AppLocalizationsSimple? l10n) {
    final initialFontSize = _fontSize; // 记录初始值
    var currentFontSize = _fontSize; // 🔥 弹窗内部的字体大小状态

    void finishAndClose() {
      _debounceTimer?.cancel();
      if (_fontSize != initialFontSize) {
        _generatePreview();
      }
    }

    showGlassBottomSheet<void>(
      context: context,
      builder: (BuildContext sheetContext) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setModalState) {
            final isDarkMode = Theme.of(context).brightness == Brightness.dark;
            final accent =
                isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
            final muted = Theme.of(context).colorScheme.onSurfaceVariant;
            return PopScope(
              onPopInvokedWithResult: (didPop, result) {
                // 关闭时触发最后一次生成
                finishAndClose();
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 标题和说明
                    Row(
                      children: [
                        const GlassIconBadge(
                          icon: Icons.text_fields_rounded,
                          size: 30,
                          iconSize: 17,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                l10n?.shareImageFontSizeTitle ?? '字体大小',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color:
                                      Theme.of(context).colorScheme.onSurface,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                l10n?.shareImageFontSizeDesc ?? '调整分享图片中的文字大小',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        // 当前字体大小显示
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '${currentFontSize.toInt()}px',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: accent,
                            ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 16),

                    // 字体大小滑块
                    Row(
                      children: [
                        Icon(Icons.text_decrease, size: 20, color: muted),
                        Expanded(
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              activeTrackColor: accent,
                              thumbColor: accent,
                              inactiveTrackColor: accent.withValues(
                                alpha: 0.2,
                              ),
                              overlayColor: accent.withValues(alpha: 0.14),
                            ),
                            child: Slider(
                              value: currentFontSize,
                              min: 12,
                              max: 24,
                              divisions: 12,
                              label: '${currentFontSize.toInt()}px',
                              onChanged: (value) {
                                // 🔥 更新弹窗内部状态
                                setModalState(() {
                                  currentFontSize = value;
                                });
                                // 🔥 同时更新外部状态（立即预览）
                                _updateFontSizeWithDebounce(value);
                              },
                            ),
                          ),
                        ),
                        Icon(Icons.text_increase, size: 24, color: muted),
                      ],
                    ),

                    const SizedBox(height: 14),

                    // 快捷按钮
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () {
                              setModalState(() {
                                currentFontSize = 20.0;
                              });
                              _updateFontSizeWithDebounce(20);
                            },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: accent,
                              side: BorderSide(
                                color: accent.withValues(alpha: 0.3),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                            child: Text(
                              l10n?.shareImageFontSizeReset ?? '重置',
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: GlassPrimaryButton(
                            label: l10n?.shareImageFontSizeDone ?? '完成',
                            minimumSize: const Size(0, 46),
                            onPressed: () => Navigator.of(sheetContext).pop(),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    ).then((_) {
      // 弹窗关闭时，确保生成最终预览
      finishAndClose();
    });
  }

  @override
  Widget build(BuildContext context) {
    // 🌍 获取国际化对象（使用回退机制）
    final l10n = AppLocalizationsSimple.of(context);

    return GlassScaffold(
      appBar: GlassScaffold.buildGlassAppBar(
        context,
        title: l10n?.shareImageTitle ?? '分享图片',
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          tooltip: l10n?.close ?? '关闭',
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          // 🎨 更多按钮 - 字体大小调整
          IconButton(
            icon: const Icon(Icons.more_vert_rounded),
            onPressed: () => _showFontSizeSettings(l10n),
            tooltip: l10n?.shareImageFontSettings ?? '字体设置',
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          // 预览区域
          Expanded(
            child: _buildPreviewContent(l10n),
          ),

          // 底部操作栏：素纸底条，按钮在纸面上各占一个落点。
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: PaperSurfaceCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    GlassPill(
                      icon: Icons.auto_awesome_mosaic_outlined,
                      label: l10n?.shareImageChangeTemplate ?? '更换模板',
                      onTap: () => _showTemplateSelector(l10n),
                    ),
                    GlassPill(
                      icon: Icons.ios_share_rounded,
                      label: l10n?.shareImageShare ?? '分享',
                      onTap: _shareImage,
                    ),
                    GlassPrimaryButton(
                      label: l10n?.shareImageSave ?? '保存',
                      minimumSize: const Size(0, 40),
                      onPressed: _saveImage,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
