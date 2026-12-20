---
name: InkPaper+
description: Apple iOS 26 Pure Crystal Liquid Glass and neutral precision system for local-first Android fleeting notes.
colors:
  primary-ink: "#1c1c1e"
  primary-light: "#f5f5f7"
  primary-dark: "#000000"
  accent-neutral: "#6e6e73"
  warm-stone: "#aeaeb2"
  light-bg: "#f5f5f7"
  light-surface: "#ffffff"
  light-surface-subtle: "#f0f0f3"
  light-text-primary: "#1c1c1e"
  light-text-secondary: "#6e6e73"
  light-text-tertiary: "#8e8e93"
  light-divider: "#e5e5ea"
  dark-bg: "#000000"
  dark-surface: "#0c0c0e"
  dark-card: "#161618"
  dark-surface-raised: "#242426"
  dark-text-primary: "#f5f5f7"
  dark-text-secondary: "#a1a1aa"
  dark-text-tertiary: "#7c7c82"
  dark-divider: "#2c2c2e"
  semantic-success: "#30a46c"
  semantic-warning: "#e59400"
  semantic-error: "#e5484d"
typography:
  display:
    fontFamily: "Roboto, Noto Sans CJK SC, PingFang SC, sans-serif"
    fontSize: "28px"
    fontWeight: 600
    lineHeight: 1.25
    letterSpacing: "-0.2px"
  headline:
    fontFamily: "Roboto, Noto Sans CJK SC, PingFang SC, sans-serif"
    fontSize: "20px"
    fontWeight: 600
    lineHeight: 1.35
    letterSpacing: "-0.2px"
  title:
    fontFamily: "Roboto, Noto Sans CJK SC, PingFang SC, sans-serif"
    fontSize: "16px"
    fontWeight: 600
    lineHeight: 1.35
    letterSpacing: "-0.2px"
  body:
    fontFamily: "Roboto, Noto Sans CJK SC, PingFang SC, sans-serif"
    fontSize: "15px"
    fontWeight: 400
    lineHeight: 1.6
    letterSpacing: "0px"
  body-secondary:
    fontFamily: "Roboto, Noto Sans CJK SC, PingFang SC, sans-serif"
    fontSize: "14px"
    fontWeight: 400
    lineHeight: 1.55
    letterSpacing: "0px"
  label:
    fontFamily: "Roboto, Noto Sans CJK SC, PingFang SC, sans-serif"
    fontSize: "12px"
    fontWeight: 500
    lineHeight: 1.45
    letterSpacing: "0px"
rounded:
  xs: "6px"
  sm: "10px"
  md: "14px"
  lg: "18px"
  xl: "20px"
  sheet: "26px"
  pill: "999px"
spacing:
  xs: "4px"
  sm: "8px"
  md: "12px"
  lg: "16px"
  xl: "20px"
  xxl: "24px"
components:
  button-primary-light:
    backgroundColor: "{colors.primary-ink}"
    textColor: "{colors.light-surface}"
    rounded: "{rounded.pill}"
    padding: "10px 18px"
    height: "40px"
  button-primary-dark:
    backgroundColor: "{colors.primary-light}"
    textColor: "{colors.dark-bg}"
    rounded: "{rounded.pill}"
    padding: "10px 18px"
    height: "40px"
  card-note-light:
    backgroundColor: "{colors.light-surface}"
    textColor: "{colors.light-text-primary}"
    rounded: "{rounded.xl}"
    padding: "14px 16px"
  card-note-dark:
    backgroundColor: "{colors.dark-card}"
    textColor: "{colors.dark-text-primary}"
    rounded: "{rounded.xl}"
    padding: "14px 16px"
  tag-pill-light:
    backgroundColor: "{colors.light-surface-subtle}"
    textColor: "{colors.light-text-secondary}"
    rounded: "{rounded.pill}"
    padding: "3px 10px"
  tag-pill-dark:
    backgroundColor: "{colors.dark-surface-raised}"
    textColor: "{colors.dark-text-secondary}"
    rounded: "{rounded.pill}"
    padding: "3px 10px"
  input-field-light:
    backgroundColor: "{colors.light-surface-subtle}"
    textColor: "{colors.light-text-primary}"
    rounded: "{rounded.md}"
    padding: "16px"
  composer-bar:
    rounded: "{rounded.sheet}"
    height: "58px"
---

# Design System: InkPaper+

## Overview

**Creative North Star: "Pure Crystal Glass over Calm Neutral Paper"**

InkPaper+ is a local-first Android fleeting-note application designed for effortless one-handed capture and long-term daily scanning. Its visual language pairs a zero-cast neutral surface ladder (inspired by `front-design/core` and Apple iOS 26 clarity) with genuine GPU optical Liquid Glass reserved strictly for non-scrolling floating chrome.

The user's words, Markdown structure, and photography own every screen. Chrome recedes into crisp pure white and obsidian charcoal planes separated by whisper-thin hairlines, while floating controls (the home bottom quick-capture input bar, modal sheets, and floating bars) float cleanly above scrolling content with neutral crystal refraction and a 138° specular rim. Legacy warm-beige washes, murky celadon green glass tinting, and glossy radial plastic buttons are explicitly retired.

**Key Characteristics:**
- Pure neutral light (`#F5F5F7` / `#FFFFFF`) and true OLED dark (`#000000` / `#161618`) with zero beige, green, or navy cast.
- Single authoritative radius (`6 / 10 / 14 / 18 / 20 / 26 / 999dp`) and 4dp spacing (`4 / 8 / 12 / 16 / 20 / 24dp`) ladder in `AppRadius` and `AppSpacing`.
- True GPU `LiquidGlass` (`LiquidGlassSettings.ios27Regular` + neutral `crystalTint`) strictly on non-scrolling floating chrome; lightweight pure box-model cards inside every scroll view for 120fps scrolling and zero render artifacts.
- Calm CJK-first reading rhythm (`15sp / 1.60` stream body, `1.65–1.68` detail body) with tabular figures for timestamps and counters.

## Colors

A strictly neutral monochrome surface architecture where semantic color speaks only for real state (completion, pinning/reminders, destructive actions, and activity density).

### Primary
- **Pure Ink** (`#1c1c1e`, light primary): Primary buttons, active navigation labels, and primary focal emphasis on light surfaces.
- **Crystal White** (`#f5f5f7`, dark primary): High-contrast primary actions and focal emphasis on pure OLED dark surfaces (`#000000` foreground ink on active buttons).
- **Neutral Slate Accent** (`#6e6e73`) & **Neutral Stone** (`#aeaeb2`): Quiet secondary chrome and inactive control tracks without warm yellow cast.

### Neutral
- **Light Ground** (`#f5f5f7`): App-wide light canvas (`AppTheme.backgroundColor`).
- **Pure Card White** (`#ffffff`): Note cards, reading surfaces, and modal bodies (`AppTheme.surfaceColor`).
- **Subtle Pill Surface** (`#f0f0f3`): Tag pills, input fills, and quiet selection blocks (`AppTheme.surfaceSubtleColor`).
- **Light Ink Hierarchy**: Primary (`#1c1c1e`), Secondary (`#6e6e73`), Tertiary & Timestamps (`#8e8e93`), Divider (`#e5e5ea`).
- **OLED Black Ground** (`#000000`): Pure black dark canvas (`AppTheme.darkBackgroundColor`).
- **Obsidian Base & Card Tiers**: Base (`#0c0c0e`), Note Cards (`#161618`), Raised Inputs & Pills (`#242426`), Divider (`#2c2c2e`).
- **Dark Ink Hierarchy**: Primary (`#f5f5f7`), Secondary (`#a1a1aa`), Tertiary & Timestamps (`#7c7c82`).

### Semantic States
- **Emerald Success** (`#30a46c`): Completed todos, sync confirmation, and the 5-step activity heatmap scale (light `#EBEBEF → #268E5B`, dark `#1F1F22 → #38B274`).
- **Warm Amber Warning** (`#e59400`): Pinned status, reminders, and review cues.
- **Apple Crimson Error** (`#e5484d`): Destructive delete actions (always visually isolated from frequent editing controls) and error alerts.

### Named Rules
**The Zero-Cast Neutral Rule.** Canvas, cards, and liquid glass tint must stay optically neutral (pure white/charcoal/OLED black). Never tint global surfaces or glass with green, beige, or navy washes.

**The Semantic-Only Color Rule.** Chromatic hues appear exclusively on meaningful states (success/todo, pin/warning, destructive error, heatmap activity, or user-chosen tag colors), never as decorative chrome.

## Typography

**Display & UI Font:** Platform Android sans (`Roboto` + system CJK sans / user-imported custom interface font via `AppTypography`).
**Body Font:** Same unified sans family (with user-selectable note body font support) and `tabularFigures` (`AppTextStyles.tabular`) for timestamps, todo counts, and metrics.

**Character:** Calm, legible, and restrained. Headings cap at semi-bold (`w600`) with tight `-0.2px` tracking, while CJK body prose uses `0px` tracking and generous vertical leading for effortless mobile scanning.

### Hierarchy
- **Display** (`w600`, `28px`, `1.25` line-height, `-0.2px` tracking): Large screen titles and empty/welcome headers.
- **Headline** (`w600`, `20px`, `1.35` line-height, `-0.2px` tracking): Top app bar titles and section headings.
- **Title** (`w600`, `16px`, `1.35` line-height, `-0.2px` tracking): Card titles, modal headers, and drawer sections.
- **Body** (`w400`, `15px`, `1.60` line-height, `0px` tracking): Primary note stream text (`1.65–1.68` in full-screen note detail reading).
- **Body Secondary** (`w400`, `14px`, `1.55` line-height): Secondary descriptions, drawer items, and metadata prose.
- **Label** (`w500`, `12px`, `1.45` line-height): Tag pills, compact badges, and tabular timestamps (`11–12px`).

### Named Rules
**The Tabular Time Rule.** Every timestamp, note counter, heatmap stat, and todo ratio (`2/3`) must enable tabular figures so numbers align vertically while scanning.

## Layout

Android compact portrait is the primary canvas, laid out on a strict 4dp rhythm (`AppSpacing`: `4 / 8 / 12 / 16 / 20 / 24dp`).

- **Edge-to-edge full-bleed stream**: `HomeScreen` sets `extendBody: true` so note cards and photography glide cleanly beneath the floating bottom Liquid Glass input bar, giving real content for optical refraction.
- **Drawer + Single-Handed Bottom Capture**: Primary navigation lives in the left `Sidebar` drawer (unified `14dp` active pills and consistent 4dp row geometry across menu items and nested tags), while the highest-frequency daily action sits at thumb height as the full-width floating Liquid Glass input bar (`58dp` height, `12dp` horizontal inset, `10dp` bottom inset above system nav).
- **Card cadence**: Horizontal screen margin `12dp`, vertical inter-card gap `10dp`, card internal padding `16dp` horizontal × `14dp` vertical.
- **Touch targets**: Every interactive trigger maintains at least `48×48dp` ergonomics (or full-row hit target) with clear separation around destructive actions.

## Elevation & Depth

Depth is expressed through **tonal surface stepping + `0.75dp` hairline borders (`8%` primary ink)** rather than heavy drop shadows. In dark mode, elevation relies purely on OLED surface steps (`#000000 → #0C0C0E → #161618 → #242426`) plus subtle `1dp` 138° specular rims (`GlassSpecularBorder`), with zero murky dark shadows.

Floating controls use true GPU optical glass (`GlassMaterial.settings` with `LiquidGlassSettings.ios27Regular`, `refractionHeight: 16`, `refractionAmount: 42`, neutral `crystalTint`) paired with a subtle ambient drop shadow so floating bars separate cleanly above scrolled cards.

### Named Rules
**The Scroll-Safe Material Rule.** Never place `LiquidGlass` or `LiquidGlassLayer` inside a scrollable container (`ListView`, `SingleChildScrollView`, `CustomScrollView`, or drawer scroll lists). Scrollable items must use pure box-model surfaces (`PaperSurfaceCard`, `PaperPill`, `PaperGroupContainer`).

**The Clean Glass Ink Rule.** Every `InkWell` inside a `LiquidGlass` surface must explicitly configure `borderRadius` matching the glass shape, `canRequestFocus: false`, `focusColor: Colors.transparent`, `hoverColor: Colors.transparent`, `splashFactory: NoSplash.splashFactory`, `splashColor: Colors.transparent`, and `highlightColor` ≤ `0.10` alpha, with `clipBehavior: Clip.antiAlias` on the enclosing `LiquidGlass`.

## Shapes

All corners strictly draw from `AppRadius` in `lib/themes/app_theme.dart`:
- **Micro (`6dp`)**: Inline badges, tiny checkboxes, and heatmap cells (`4–6dp`).
- **Small (`10dp`)**: Compact inline chips and subtle sub-controls.
- **Medium (`14dp`)**: Text inputs, outlined/text buttons, sidebar active rows, search bar, and media thumbnails.
- **Large (`18dp`)**: Secondary nested containers and compact cards.
- **Extra-Large (`20dp`)**: Primary note cards, detail reading sheets, dialogs, heatmap container, and On-This-Day cards.
- **Sheet (`26dp`)**: Bottom modal sheets, quick-capture editor sheet, and the floating bottom Liquid Glass input bar (`LiquidRoundedSuperellipse`).
- **Pill (`999dp`)**: Tag pills (`NoteTagPill`), primary capsule buttons, and circular icon triggers (`GlassCircleButton`).

## Components

### Buttons
- **Shape:** Full capsule (`999dp`) for primary filled buttons; medium rounded (`14dp`) for outlined and text buttons; circular (`999dp`) for icon buttons (`GlassCircleButton`).
- **Primary:** Pure Ink (`#1c1c1e`) background with white text in light mode; Crystal White (`#f5f5f7`) background with OLED black text in dark mode; `40dp` minimum height, `18×10dp` padding, zero elevation.
- **States:** Focus and hover overlays disabled globally on Android touch (`Colors.transparent`); pressed feedback uses subtle `6–8%` foreground highlight; disabled state fades to `35%` background alpha.

### Chips & Tags (`NoteTagPill`)
- **Style:** Full pill (`999dp`), `#f0f0f3` (light) / `#242426` (dark) fill with `0.75dp` hairline border, subtle `5dp` neutral indicator dot (overridable by user custom `TagColor`), `12sp` medium text.
- **State:** Tapping navigates cleanly to filtered tag notes without bubbling up to card open/edit gestures.

### Cards (`NoteCard`, `PaperSurfaceCard`, `OnThisDayCard`)
- **Corner Style:** `AppRadius.xl` (`20dp`).
- **Background:** `#ffffff` (light) / `#161618` (dark).
- **Border & Shadow:** `0.75dp` `AppTheme.hairlineBorder`; light mode adds a single whisper shadow (`alpha 0.04, blur 4, offset 0,1`), dark mode uses zero shadow.
- **Internal Padding:** `16dp` horizontal, `14dp` vertical.

### Inputs & Quick Composer (`NoteEditor`, `NoteEditorPage`)
- **Style:** `AppRadius.md` (`14dp`) filled inputs (`85%` `#f0f0f3` light / `#242426` dark) with `0.75dp` hairline border; focused state transitions to `1.5dp` primary border.
- **Bottom Sheet Composer:** `AppRadius.sheet` (`26dp`) top radius, crisp top drag handle (`36×4dp`), unified 4dp toolbar alignment, high-contrast capsule Save button with send-push animation.

### Floating Bottom Liquid Glass Input Bar (`HomeScreen`)
- **Signature Component:** Full-width `58dp` floating `LiquidRoundedSuperellipse(borderRadius: 26)` powered by `GlassMaterial.settings(isDark: isDark, floating: true)` and neutral `crystalTint`. Left `+` icon and `"记点什么…"` placeholder share a **single unified `InkWell`** (zero seam artifacts); optional voice trigger appears on the right only when speech input is configured.

### Navigation (`Sidebar`)
- **Style:** Clean neutral drawer surface (`#f5f5f7` light / `#0c0c0e` dark) with unified `14dp` (`AppRadius.md`) active pill selection, `20dp` icons, consistent `12dp` horizontal margins across top-level entries and nested `TagTreeItem` rows, and a `20dp`-radius `Heatmap` activity card at the top.

## Do's and Don'ts

### Do:
- **Do** source every corner radius from `AppRadius` and every spacing interval from `AppSpacing` (`4dp` grid) instead of writing ad-hoc pixel literals.
- **Do** keep light mode pure neutral (`#F5F5F7` / `#FFFFFF`) and dark mode pure OLED (`#000000` / `#161618`) with `GlassMaterial.crystalTint` on floating glass layers.
- **Do** isolate destructive actions (such as Delete Note in `NoteDetailScreen` and `NoteMoreOptionsMenu`) visually with spacing and semantic crimson (`#e5484d`).
- **Do** use a single unified `InkWell` with `NoSplash.splashFactory` and `Clip.antiAlias` for multi-part glass bar targets.

### Don't:
- **Don't** place `LiquidGlass`, `LiquidGlassLayer`, `GlassPanel`, or `GlassPill` inside any scrollable list or drawer scroll view (`LESSONS.md`).
- **Don't** add radial glossy plastic highlights, neon purple/pink gradients, or murky beige/green washes to buttons or glass capsules.
- **Don't** split the bottom quick-capture `+` icon and hint text into adjacent `InkWell` widgets inside `LiquidGlass`.
- **Don't** replace the home bottom floating input bar with a multi-tab bottom navigation bar unless explicitly requested.
