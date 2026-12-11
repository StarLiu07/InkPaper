import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:inkpaper/config/app_config.dart';
import 'package:inkpaper/l10n/app_localizations_simple.dart';
import 'package:inkpaper/themes/app_theme.dart';
import 'package:inkpaper/utils/responsive_utils.dart';
import 'package:inkpaper/utils/snackbar_utils.dart';
import 'package:inkpaper/widgets/glass_surface.dart';
import 'package:url_launcher/url_launcher.dart';

class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen({super.key});

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen>
    with TickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  final _contactController = TextEditingController();
  final _feedbackController = TextEditingController();

  int _selectedTypeIndex = 0;
  bool _isSubmitting = false;

  late AnimationController _fadeController;
  late AnimationController _slideController;
  late Animation<double> _fadeAnimation;
  late Animation<Offset> _slideAnimation;

  List<String> _getFeedbackTypes(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context);
    return [
      l10n?.featureSuggestion ?? '功能建议',
      l10n?.problemReport ?? '问题反馈',
      l10n?.uiOptimization ?? '界面优化',
      l10n?.performanceIssue ?? '性能问题',
      l10n?.other ?? '其他',
    ];
  }

  List<Map<String, dynamic>> _getQuickFeedbacks(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context);
    return [
      {
        'text': l10n?.uiBeautiful ?? '界面很漂亮，体验很棒！',
        'icon': Icons.thumb_up_rounded,
      },
      {
        'text': l10n?.moreTemplates ?? '希望增加更多笔记模板',
        'icon': Icons.extension_rounded,
      },
      {
        'text': l10n?.fasterSync ?? '备份速度可以更快一些',
        'icon': Icons.speed_rounded,
      },
      {
        'text': l10n?.moreFormats ?? '希望支持更多文件格式',
        'icon': Icons.file_present_rounded,
      },
    ];
  }

  @override
  void initState() {
    super.initState();

    _fadeController = AnimationController(
      duration: const Duration(milliseconds: 800),
      vsync: this,
    );

    _slideController = AnimationController(
      duration: const Duration(milliseconds: 1000),
      vsync: this,
    );

    _fadeAnimation = CurvedAnimation(
      parent: _fadeController,
      curve: Curves.easeOutCubic,
    );

    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, 0.3),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _slideController,
        curve: Curves.easeOutBack,
      ),
    );

    _fadeController.forward();
    _slideController.forward();
  }

  @override
  void dispose() {
    _fadeController.dispose();
    _slideController.dispose();
    _contactController.dispose();
    _feedbackController.dispose();
    super.dispose();
  }

  Future<void> _submitFeedback() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _isSubmitting = true;
    });

    try {
      // 构建邮件内容
      final feedbackTypes = _getFeedbackTypes(context);
      final subject = Uri.encodeComponent(
        'InkPaper 用户反馈 - ${feedbackTypes[_selectedTypeIndex]}',
      );
      final body = Uri.encodeComponent('''
亲爱的开发团队，

反馈类型：${feedbackTypes[_selectedTypeIndex]}
联系方式：${_contactController.text}

反馈内容：
${_feedbackController.text}

---
来自 InkPaper 应用的用户反馈
发送时间：${DateTime.now().toString().split('.')[0]}
''');

      final emailUrl =
          'mailto:${AppConfig.supportEmail}?subject=$subject&body=$body';

      if (await canLaunchUrl(Uri.parse(emailUrl))) {
        await launchUrl(Uri.parse(emailUrl));

        // 显示成功提示
        if (mounted) {
          _showSuccessDialog();
        }
      } else {
        // 如果无法打开邮件客户端，复制到剪贴板
        _copyToClipboard();
      }
    } on Object {
      if (mounted) {
        SnackBarUtils.showError(
          context,
          AppLocalizationsSimple.of(context)?.feedbackFailed ??
              '发送失败，已为您复制反馈内容到剪贴板',
        );
        _copyToClipboard();
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  void _copyToClipboard() {
    final feedbackTypes = _getFeedbackTypes(context);
    final content = '''
反馈类型：${feedbackTypes[_selectedTypeIndex]}
联系方式：${_contactController.text}
反馈内容：${_feedbackController.text}

开发团队邮箱：${AppConfig.supportEmail}
''';

    Clipboard.setData(ClipboardData(text: content));
    SnackBarUtils.showSuccess(
      context,
      '${AppLocalizationsSimple.of(context)?.feedbackCopied ?? '反馈内容已复制到剪贴板\n您可以直接发送到：'}${AppConfig.supportEmail}',
    );
  }

  void _showSuccessDialog() {
    final theme = Theme.of(context);
    final isDarkMode = theme.brightness == Brightness.dark;
    final l10n = AppLocalizationsSimple.of(context);
    final dialogSurface =
        isDarkMode ? AppTheme.darkCardColor : AppTheme.surfaceColor;
    final onSurface = theme.colorScheme.onSurface;

    showGlassDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: dialogSurface,
        contentPadding:
            ResponsiveUtils.responsivePadding(dialogContext, all: 24),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 成功图标
            GlassIconBadge(
              icon: Icons.check_circle_rounded,
              color: AppTheme.successColor,
              size: ResponsiveUtils.responsiveIconSize(dialogContext, 80),
              iconSize: ResponsiveUtils.responsiveIconSize(dialogContext, 50),
            ),

            SizedBox(
              height: ResponsiveUtils.responsiveSpacing(dialogContext, 20),
            ),

            Text(
              l10n?.feedbackSuccess ?? '反馈发送成功！',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: ResponsiveUtils.responsiveFontSize(dialogContext, 20),
                fontWeight: FontWeight.bold,
                color: onSurface,
              ),
            ),

            SizedBox(
              height: ResponsiveUtils.responsiveSpacing(dialogContext, 12),
            ),

            Text(
              l10n?.feedbackSuccessMessage ??
                  '感谢您的宝贵意见！\n我们会认真考虑您的建议，\n并在后续版本中进行优化。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: ResponsiveUtils.responsiveFontSize(dialogContext, 14),
                color: onSurface.withValues(alpha: 0.66),
                height: 1.5,
              ),
            ),

            SizedBox(
              height: ResponsiveUtils.responsiveSpacing(dialogContext, 24),
            ),

            SizedBox(
              width: double.infinity,
              child: GlassPrimaryButton(
                label: l10n?.complete ?? '完成',
                minimumSize: const Size(double.infinity, 46),
                onPressed: () {
                  Navigator.of(dialogContext).pop();
                  context.pop();
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizationsSimple.of(context);
    return GlassScaffold(
      appBar: GlassScaffold.buildGlassAppBar(
        context,
        title: l10n?.feedbackTitle ?? '意见反馈',
        actions: [
          TextButton(
            onPressed: _copyToClipboard,
            child: Text(
              l10n?.copyEmail ?? '复制邮箱',
              style: TextStyle(
                fontSize: ResponsiveUtils.responsiveFontSize(context, 14),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
      body: FadeTransition(
        opacity: _fadeAnimation,
        child: SlideTransition(
          position: _slideAnimation,
          child: _buildBody(),
        ),
      ),
    );
  }

  Widget _buildBody() => SingleChildScrollView(
        padding: ResponsiveUtils.responsivePadding(context, all: 20),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildWelcomeCard(),
              SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 24)),
              _buildQuickFeedbacks(),
              SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 24)),
              _buildFeedbackTypeSelector(),
              SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 20)),
              _buildContactField(),
              SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 20)),
              _buildFeedbackField(),
              SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 28)),
              _buildSubmitButton(),
              SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 16)),
              _buildFooterInfo(),
            ],
          ),
        ),
      );

  Widget _buildWelcomeCard() {
    final theme = Theme.of(context);
    final l10n = AppLocalizationsSimple.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.66);
    return PaperSurfaceCard(
      padding: ResponsiveUtils.responsivePadding(context, all: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const GlassIconBadge(
            icon: Icons.chat_bubble_outline_rounded,
            size: 30,
            iconSize: 18,
          ),
          SizedBox(width: ResponsiveUtils.responsiveSpacing(context, 10)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n?.yourOpinionMatters ?? '您的意见很重要',
                  style: TextStyle(
                    fontSize: ResponsiveUtils.responsiveFontSize(context, 16),
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                SizedBox(
                  height: ResponsiveUtils.responsiveSpacing(context, 6),
                ),
                Text(
                  l10n?.feedbackWelcome ?? '写下遇到的问题或建议，我们会认真查看。',
                  style: TextStyle(
                    fontSize: ResponsiveUtils.responsiveFontSize(context, 13.5),
                    color: muted,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickFeedbacks() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GlassSectionHeader(
            title: AppLocalizationsSimple.of(context)?.quickFeedback ?? '快速反馈',
            padding: EdgeInsets.zero,
          ),
          SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 10)),
          GlassLayerScope(
            child: Wrap(
              spacing: ResponsiveUtils.responsiveSpacing(context, 8),
              runSpacing: ResponsiveUtils.responsiveSpacing(context, 8),
              children: _getQuickFeedbacks(context)
                  .map(
                    (feedback) => _buildQuickFeedbackPill(
                      feedback['text'] as String,
                      feedback['icon'] as IconData,
                    ),
                  )
                  .toList(),
            ),
          ),
        ],
      );

  Widget _buildQuickFeedbackPill(String text, IconData icon) {
    final isSelected = _feedbackController.text.trim() == text;
    return GlassPill(
      // 同一平面上的胶囊只读回一次纸纹。
      inExistingLayer: true,
      icon: icon,
      label: text,
      selected: isSelected,
      minHeight: 36,
      borderRadius: 18,
      padding: ResponsiveUtils.responsivePadding(
        context,
        horizontal: 12,
        vertical: 7,
      ),
      onTap: () {
        setState(() {
          _feedbackController.text = text;
          _selectedTypeIndex = 0;
        });
      },
    );
  }

  Widget _buildFeedbackTypeSelector() {
    final types = _getFeedbackTypes(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GlassSectionHeader(
          title: AppLocalizationsSimple.of(context)?.feedbackTypeRequired ??
              '反馈类型',
          padding: EdgeInsets.zero,
        ),
        SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 10)),
        GlassLayerScope(
          child: Wrap(
            spacing: ResponsiveUtils.responsiveSpacing(context, 8),
            runSpacing: ResponsiveUtils.responsiveSpacing(context, 8),
            children: [
              for (var i = 0; i < types.length; i++)
                GlassPill(
                  inExistingLayer: true,
                  label: types[i],
                  selected: _selectedTypeIndex == i,
                  minHeight: 36,
                  borderRadius: 18,
                  padding: ResponsiveUtils.responsivePadding(
                    context,
                    horizontal: 14,
                    vertical: 7,
                  ),
                  onTap: () => setState(() => _selectedTypeIndex = i),
                ),
            ],
          ),
        ),
      ],
    );
  }

  InputDecoration _fieldDecoration({
    required String hintText,
    required Widget prefixIcon,
  }) {
    final theme = Theme.of(context);
    final isDarkMode = theme.brightness == Brightness.dark;
    final fill = isDarkMode
        ? AppTheme.darkCardColor.withValues(alpha: 0.6)
        : AppTheme.surfaceColor.withValues(alpha: 0.78);
    final hairline = AppTheme.hairlineColor(isDarkMode);
    final accent =
        isDarkMode ? AppTheme.primaryLightColor : AppTheme.primaryColor;
    final hint = isDarkMode
        ? AppTheme.darkTextTertiaryColor
        : AppTheme.textTertiaryColor;
    final radius = BorderRadius.circular(14);

    OutlineInputBorder border(Color color, [double width = 0.75]) =>
        OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: color, width: width),
        );

    return InputDecoration(
      hintText: hintText,
      hintStyle: TextStyle(
        color: hint,
        fontSize: ResponsiveUtils.responsiveFontSize(context, 14),
      ),
      filled: true,
      fillColor: fill,
      border: border(hairline),
      enabledBorder: border(hairline),
      focusedBorder: border(accent, 1.4),
      errorBorder: border(AppTheme.errorColor),
      focusedErrorBorder: border(AppTheme.errorColor, 1.4),
      contentPadding: ResponsiveUtils.responsivePadding(
        context,
        horizontal: 14,
        vertical: 12,
      ),
      prefixIcon: prefixIcon,
    );
  }

  Widget _buildContactField() {
    final theme = Theme.of(context);
    final accent = theme.brightness == Brightness.dark
        ? AppTheme.primaryLightColor
        : AppTheme.primaryColor;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GlassSectionHeader(
          title: AppLocalizationsSimple.of(context)?.contactMethod ?? '联系方式',
          padding: EdgeInsets.zero,
        ),
        SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 8)),
        TextFormField(
          controller: _contactController,
          decoration: _fieldDecoration(
            hintText: AppLocalizationsSimple.of(context)?.enterEmailOrWechat ??
                '请输入您的邮箱或微信号（选填）',
            prefixIcon: Icon(
              Icons.contact_mail_rounded,
              color: accent,
              size: ResponsiveUtils.responsiveIconSize(context, 20),
            ),
          ),
          style: TextStyle(
            color: theme.colorScheme.onSurface,
            fontSize: ResponsiveUtils.responsiveFontSize(context, 14),
          ),
        ),
      ],
    );
  }

  Widget _buildFeedbackField() {
    final theme = Theme.of(context);
    final accent = theme.brightness == Brightness.dark
        ? AppTheme.primaryLightColor
        : AppTheme.primaryColor;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            GlassSectionHeader(
              title:
                  AppLocalizationsSimple.of(context)?.feedbackContentRequired ??
                      '反馈内容',
              padding: EdgeInsets.zero,
            ),
            Text(
              ' *',
              style: TextStyle(
                fontSize: ResponsiveUtils.responsiveFontSize(context, 12.5),
                fontWeight: FontWeight.w600,
                color: AppTheme.errorColor,
              ),
            ),
          ],
        ),
        SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 8)),
        TextFormField(
          controller: _feedbackController,
          maxLines: 6,
          // 手动改动后取消快捷反馈的选中态
          onChanged: (_) {
            if (mounted) {
              setState(() {});
            }
          },
          validator: (value) {
            if (value == null || value.trim().isEmpty) {
              return AppLocalizationsSimple.of(context)?.enterFeedbackContent ??
                  '请输入您的反馈内容';
            }
            return null;
          },
          decoration: _fieldDecoration(
            hintText: AppLocalizationsSimple.of(context)
                    ?.feedbackContentPlaceholder ??
                '请详细描述您遇到的问题或建议...\n\n我们会认真阅读每一条反馈，并尽快回复您。',
            prefixIcon: Icon(
              Icons.edit_note_rounded,
              color: accent,
              size: ResponsiveUtils.responsiveIconSize(context, 20),
            ),
          ),
          style: TextStyle(
            color: theme.colorScheme.onSurface,
            fontSize: ResponsiveUtils.responsiveFontSize(context, 14),
            height: 1.5,
          ),
        ),
      ],
    );
  }

  Widget _buildSubmitButton() {
    final l10n = AppLocalizationsSimple.of(context);
    return GlassPrimaryButton(
      label: _isSubmitting
          ? (l10n?.sending ?? '发送中...')
          : (l10n?.sendFeedback ?? '发送反馈'),
      icon: _isSubmitting ? null : Icons.send_rounded,
      minimumSize: Size(
        double.infinity,
        ResponsiveUtils.responsive<double>(
          context,
          mobile: 52,
          tablet: 56,
          desktop: 60,
        ),
      ),
      onPressed: _isSubmitting ? null : _submitFeedback,
    );
  }

  Widget _buildFooterInfo() {
    final theme = Theme.of(context);
    final l10n = AppLocalizationsSimple.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.58);
    return PaperSurfaceCard(
      padding: ResponsiveUtils.responsivePadding(context, all: 16),
      child: Column(
        children: [
          Row(
            children: [
              const GlassIconBadge(
                icon: Icons.email_rounded,
                size: 26,
              ),
              SizedBox(width: ResponsiveUtils.responsiveSpacing(context, 8)),
              Expanded(
                child: Text(
                  '${l10n?.developerEmail ?? '开发团队邮箱：'}${AppConfig.supportEmail}',
                  style: TextStyle(
                    fontSize: ResponsiveUtils.responsiveFontSize(context, 12),
                    color: muted,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: ResponsiveUtils.responsiveSpacing(context, 8)),
          Row(
            children: [
              const GlassIconBadge(
                icon: Icons.schedule_rounded,
                size: 26,
              ),
              SizedBox(width: ResponsiveUtils.responsiveSpacing(context, 8)),
              Expanded(
                child: Text(
                  l10n?.feedbackResponseTime ?? '我们会在 1-3 个工作日内回复您的反馈',
                  style: TextStyle(
                    fontSize: ResponsiveUtils.responsiveFontSize(context, 12),
                    color: muted,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
