# AGENTS.md

> 通用工程纪律与闭环规则已由全局 `D:\agent-config` 统一注入，本文件**只写本项目专属的长期稳定约定**（严格控制在 150 行 / 6KB 以内）。过时命令及时同步或删除；业务踩坑按需记入本仓库 `LESSONS.md`。

## 项目概览
- **项目定位（What & Why）**：小纸（InkPaper）个人二次开发版（Fork 自 `liudengxing/InkPaper`），是一款本地优先（local-first）的 Android 个人知识笔记应用，默认完全离线（SQLite 存储 Markdown、多层级标签、图片/Live 图、全文检索、随机漫步），支持 Memos/Flomo/微信读书导入、WebDAV 加密备份及可选 AI 辅助。
- **风险等级**：`personal`
- **技术栈与入口**：
  - Flutter / Dart（CI 基线 Flutter `3.47.7`，Dart SDK `>=3.0.0 <4.0.0`，国内依赖源 `PUB_HOSTED_URL=https://pub.flutter-io.cn`）+ Android 原生（Kotlin / Gradle 8.14.3 / JDK 17）。
  - 核心目录与入口：`lib/main.dart`（启动入口）、`lib/providers/app_provider.dart`（主状态中心）、`lib/core/`（领域 Store）、`lib/routes/app_router.dart`（路由）、`lib/screens/`、`lib/widgets/`、`lib/services/`、`lib/models/`、`lib/l10n/`、`android/`、`test/`（`unit/` + `widget_tests/`）、`tool/inkpaper.dart`（统一维护 CLI）。

## 开发与运行命令
> 注：以下命令已从 `tool/inkpaper.dart` 与 `.github/workflows/ci.yml` 核实；本机已安装 Flutter `3.47.7`（`D:\flutter`）并实跑通过 `dart tool/inkpaper.dart verify`；JDK 17 / Android SDK 暂未安装（仅 `build android-*` 时需要）。

- 环境与依赖：
  - `dart tool/inkpaper.dart doctor`（检查 Flutter / Android SDK / JDK 17 环境）
  - `dart tool/inkpaper.dart deps`（等价于 `flutter pub get`；需保持 `PUB_HOSTED_URL=https://pub.flutter-io.cn` 与 `pubspec.lock` 一致）
- 本地运行：`dart tool/inkpaper.dart run`（自动注入 `--dart-define=ENVIRONMENT=development`）
- 构建打包：
  - Debug APK：`dart tool/inkpaper.dart build android-debug`
  - Release APK：`dart tool/inkpaper.dart build android-release`（arm/arm64 + 混淆 + 符号表输出至 `build/symbols`，需签名配置）
  - 按 ABI 拆包测试：`dart tool/inkpaper.dart build android-release-split`

## 低成本验证命令（Tier 1：编译 / Lint / 测试）
- 全量门禁（与 CI 一致，依次跑 `deps → format → analyze → test`）：`dart tool/inkpaper.dart verify`
- 单项检查：
  - 格式校验 / 修复：`dart tool/inkpaper.dart format` / `dart tool/inkpaper.dart format --fix`（运行前必须先跑 `deps` 生成 `.dart_tool/package_config.json`，否则 Dart formatter 会退回 tall style 报大量假差异）
  - 静态分析：`dart tool/inkpaper.dart analyze`（即 `flutter analyze`）
  - 单元与组件测试：`dart tool/inkpaper.dart test`（即 `flutter test`）
  - 密钥扫描（同 CI）：`gitleaks detect --no-git --redact -v --exit-code=2 --config=.gitleaks.toml`

## 命名约定（Agent 检索导航）
- 严格遵循 `analysis_options.yaml`：文件 `snake_case.dart`，类 `UpperCamelCase`，变量/函数 `lowerCamelCase`，私有成员前缀 `_`。
- `lib/` 内一律使用 `package:inkpaper/...` 导入（`always_use_package_imports`），禁止相对路径导入，并按 Dart SDK → Flutter → 第三方 → 本地顺序分组。
- 禁用 `print`（`avoid_print`）；单引号、尾逗号（`require_trailing_commas`）；复用组件放 `lib/widgets/`，业务逻辑下沉至 `lib/services/` 或 `lib/core/`，避免堆在 `lib/screens/`。
- 国际化统一维护在 `lib/l10n/app_localizations_simple.dart` 与 `lib/l10n/translations.dart`（项目已停用 `gen-l10n` / ARB 生成，不新增平行 ARB 体系）。
- Git 提交遵循 Conventional Commits（`<type>(<scope>): <subject>`）。

## 项目红线（不可触碰的约束）
- 严禁将任何真实 API Key、Token、Cookie、`.env`、`android/key.properties`、`*.keystore`、用户导出或备份文件提交到仓库。
- 仅维护 Android 单平台，不新增 iOS/macOS/Windows/Linux/Web 工程目录或跨平台分支代码。
- 保留 `pubspec.yaml` 中 `dependency_overrides` 对 `video_player_android: 2.12.2` 的钉选（`2.13.0` 在当前 Kotlin 编译选项下会导致 Android 构建失败；升级前必须实测 `build android-release`）。
- 禁止触碰 `key/` 与本地签名材料目录；不执行未授权的 `dart tool/inkpaper.dart release` 打 tag 或推送发布。
- 本仓库是个人 Fork（`StarLiu07/InkPaper`）：`applicationId = com.starliu07.inkpaper`、桌面名称 `InkPaper+`（Kotlin `namespace` 仍为 `com.didichou.inkpaper`，以便与官方原版共存且不影响其数据）；发版仅构建 Android APK 并发布到 `StarLiu07/InkPaper`，由 `dart tool/inkpaper.dart release vX.Y.Z` 触发，`store-check` 已按此约束校验包名与签名证书指纹。

## 扩展文档索引（按需读取）
- [项目结构与构建指南](docs/PROJECT_STRUCTURE_AND_BUILD.md)：查找 `lib/` 模块职责与关键业务文件时读取（注意其中旧描述仍提及 ARB，实际以 `lib/l10n/translations.dart` 为准）。
- [架构解析](docs/architecture/ARCHITECTURE_OVERVIEW.md)：排查 `AppProvider` 状态边界、SQLite 数据层或同步链路时读取。
- [维护与发布指南](docs/MAINTENANCE.md)：涉及版本升级、Android 签名或 CI 流程时读取。
- [调试指南](docs/development/debugging.md)：排查已知构建或运行异常时读取。
