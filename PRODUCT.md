# Product

<!-- impeccable:product-schema 1 -->

## Platform

android

## Users

Single primary user — the personal owner/author of **InkPaper+** (personal Android fork of InkPaper). Uses the app on an Android phone throughout the day in short, frequent, often one-handed bursts to capture fleeting thoughts, todos, links, and photos, supplemented by quieter sessions to browse, search, review, or reflect on accumulated notes.

## Product Purpose

A local-first, offline-by-default personal knowledge and fleeting-note capture app for Android. It makes instantaneous thought capture (Markdown text, nested `#tags`, checkboxes, images/Live photos) effortless while keeping all notes, media, and history under local control. Success means opening the app and capturing a thought in seconds with one hand, scanning recent notes with zero visual clutter, and reaching deeper knowledge tools (tags, search, AI insights, random walk, backups) smoothly when needed.

## Positioning

Local-first SQLite ownership and instant one-handed fleeting-note capture paired with deep personal knowledge workflows (nested tag trees, related-note discovery, Random Walk, 6-lens AI Insights, Cognitive Map, Principles & Decisions, and multi-source local imports from Memos, Flomo, and WeRead plus encrypted WebDAV backup) — strictly offline-capable and Android-native, with zero cloud lock-in.

## Operating Context

- **Primary device & posture**: Android smartphone in compact portrait orientation, frequently operated one-handed in varied lighting (bright outdoor/commute daylight as well as dim nighttime reading/capture).
- **Daily loop (Phase 1 priority)**: Home note stream → quick note capture/editing → note detail reading/refining → primary navigation (currently sidebar/drawer, explicitly open to IA and navigation redesign).
- **Secondary workflows (subsequent rollout waves)**: Tags management, search & filters, AI Insights, Cognitive Map, Random Walk / Periodic Review, Principles & Decisions, Imports/Backups, and Settings.
- **Unchanged boundaries**: The 13 existing Android home-screen widgets and underlying SQLite data/sync engines remain out of scope for this UI redesign.

## Capabilities and Constraints

- **Technical stack**: Flutter / Dart (`>=3.0.0 <4.0.0`, Flutter 3.47.7) + Android native Kotlin/Gradle. Android-only (no iOS/macOS/Windows/Linux/Web targets).
- **Functional preservation**: All existing local SQLite storage, Markdown rendering, nested `#tags`, todo toggling, media/Live photo handling, search, imports (Memos/Flomo/WeRead), WebDAV backup, and optional AI capabilities must stay intact.
- **Localization**: Chinese (`zh`) and English (`en`) maintained in `lib/l10n/translations.dart` and `lib/l10n/app_localizations_simple.dart` (no ARB generation).
- **Theme & typography**: Supports both light and dark themes, system font scaling, and user-selectable/imported interface fonts.
- **Open for redesign**: Existing interaction habits, navigation structure, and home information architecture are explicitly unlocked and may be redesigned from first principles.
- **Known Flutter rendering constraints** (`LESSONS.md`): Never use capture-based `LiquidGlassLayer` inside scrollable containers; any remaining floating glass surfaces must clip cleanly and avoid `InkSparkle` / split hotspots.
- **Build environment note**: Local workstation runs Flutter 3.47.7 (`dart tool/inkpaper.dart verify` runs locally); Android SDK and JDK 17 are not currently installed on this workstation for local emulator/APK builds.

## Brand Commitments

- **Identity**: **InkPaper+** (小纸 / InkPaper+), personal fork (`StarLiu07/InkPaper`, `applicationId: com.starliu07.inkpaper`).
- **Visual commitments**: None carried forward from the legacy Glass-Paper theme; the visual system, navigation model, and core screen layouts are approved for full replacement.

## Evidence on Hand

- Full working Flutter codebase in `lib/` (`lib/screens/`, `lib/widgets/`, `lib/themes/`, `lib/routes/`, `lib/providers/`, `lib/core/state/`) and test suites in `test/unit/` and `test/widget_tests/`.
- Incumbent visual system (evidence / anti-reference for redesign) lives in `lib/themes/app_theme.dart`, `lib/themes/app_typography.dart`, and `lib/widgets/glass_surface.dart`.
- No commercial claims, customer counts, pricing, or marketing copy apply (personal app).

## Product Principles

1. **Capture beats configuration**: One-handed fleeting-note capture (text, tags, todos, images) is the highest-frequency daily job and must always have the shortest path.
2. **Content owns the screen**: The user's notes, Markdown structure, tags, and photos are the visual hero; chrome recedes cleanly.
3. **Calm density for rapid scanning**: Information hierarchy (body, timestamp, tags, media, pinned/todo cues) must scan effortlessly at phone width without decorative noise.
4. **Depth on demand**: Power features (AI Insights, Random Walk, Cognitive Map, Principles & Decisions, multi-source imports) stay cleanly accessible without crowding the everyday capture stream.
5. **Native Android ergonomics**: Respect Android system Back gesture, edge-to-edge window insets, 48×48 dp touch targets, and dynamic font scaling in both light and dark modes.

## Accessibility & Inclusion

- Minimum 48×48 dp touch targets with clear separation for reliable one-handed thumb reach.
- First-class legibility and contrast in both light and dark modes, with graceful adaptation to system font scaling and bilingual (Chinese/English) text lengths.
- Respect Android system reduced-motion / remove-animations preferences.
