---
version: 1
slug: "lib-screens-home-screen-dart"
primary_target: "lib/screens/home_screen.dart"
related_targets: ["lib/themes/app_theme.dart","lib/widgets/glass_surface.dart","lib/widgets/note_card.dart","lib/widgets/note_editor.dart","lib/screens/note_detail_screen.dart","lib/widgets/sidebar.dart"]
---

# Surface Brief: InkPaper+ Core Redesign (Design System + Daily Loop)

- **Scope**: Unified app-wide design foundation (`AppTheme`, `AppTypography`, `GlassMaterial` / `glass_surface.dart`) + Phase 1 core daily surfaces (`HomeScreen` & `NoteCard`, `NoteEditor` / `NoteEditorPage`, `NoteDetailScreen`, `Sidebar` / `Heatmap`). Preserves existing layout topology (drawer navigation + floating bottom quick-capture input bar + pull-down shortcuts + left-swipe related notes) while replacing the legacy murky beige/celadon visual world with Apple iOS 26 Pure Crystal Liquid Glass × `front-design/core` neutral precision.
- **Mode**: Operate (Android native Flutter app; daily one-handed fleeting-note capture and rapid stream scanning).
- **Platform**: Android (`PRODUCT.md`).

## Direction contract

- **THESIS**: Keep InkPaper+'s proven zero-friction one-handed flow (drawer + full-bleed stream + floating bottom input bar), and replace its fragmented legacy beige/celadon styling with a unified Apple iOS 26 Pure Crystal Liquid Glass & `front-design/core` neutral system where the user's words and photos own the screen and floating controls read as crystal-clear optical glass.
- **OWN-WORLD**: Pure neutral light (`#F5F5F7` ground, `#FFFFFF` cards, `#F2F2F7` pills, `#1C1C1E` ink) and pure OLED dark (`#000000` ground, `#161618` cards, `#242426` pills, `#F5F5F7` text) with zero murky beige/navy/neon cast; strict `front-design/core` 4dp spacing & radius ladder (`AppRadius`: 6 / 10 / 14 / 18 / 20 / 28 / pill); `LiquidGlassSettings.ios27Regular` re-tuned to pure neutral crystal (light) and pure smoked crystal (dark) exclusively on non-scrolling floating chrome (top action pills, bottom floating composer input bar, floating detail bar, modals), while scrollable cards stay lightweight 120fps pure box-model surfaces (`LESSONS.md`).
- **STORY**: The user opens InkPaper+ one-handed, immediately reads recent notes with calm CJK line rhythm (`1.58–1.68`) and crisp unified tag pills, taps the floating crystal Liquid Glass input bar at the bottom to capture a thought in seconds, opens any note into a harmonious reading sheet, or pulls open the refined drawer for tags/heatmap/tools—feeling one cohesive, Apple-grade tool across every screen.
- **FIRST VIEWPORT**: Clean floating top chrome (crystal-glass drawer button, crisp `小纸` title, crystal-glass search/filter actions) over a full-bleed vertical note stream (`#FFFFFF` / `#161618` `20dp`-radius cards with unified metadata row, neutral tag pills, clean media grids) gliding right underneath a floating crystal Liquid Glass bottom input bar (`+` + `记点什么…` + optional voice button in one unified `InkWell`, `Clip.antiAlias`, zero `InkSparkle`).
- **FORM**: User-pinned synthesis of Apple iOS 26 Pure Crystal Liquid Glass (`LiquidGlassSettings.ios27Regular` neutral crystal/OLED smoked) + `D:\front-design\core\tokens.css` unified neutral/spacing/radius ladder; seed: none (pinned) — user words: "方向1配色 × 方向4液态玻璃质感，纯黑 OLED 烟熏玻璃暗色，底部工具栏保持输入框，统一全站圆角、字号、材质".
- **FINISH**: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance
