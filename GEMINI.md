# Pencil Ink Native

Native PDF reader, annotator, Hobonichi planner, and Obsidian-compatible `.ink.json` companion (currently v6.0.0) targeting **iPadOS/iOS** (UIKit/SwiftUI, iOS 16+) and **Intel macOS** (AppKit, macOS 13+, `x86_64`). Features zero-copy `IOSurface` rendering with LZ4 caching, a chunked ink engine with corner-preserving One-Euro smoothing, opaque low-overhead UI (`DesignTokens`), and Google Drive CRDT sync.

## Git Rules (Mandatory)

- **Always create a new branch before making any changes.**
- **Never push directly to `main`** (and do not run `update.bat`, which pushes directly to `main`).

## Handoff Rule

- Whenever you finish a task, hit a stubborn build error, or need a decision, end your reply with a short **Handoff Summary for Neon** (under 15 lines) listing what you changed, whether the build passed, and any remaining issue or question.

## Non-Negotiable Rules

- **Pure native UI:** iPadOS is pure UIKit (thin SwiftUI chrome) and macOS is pure AppKit (`SUPPORTS_MACCATALYST: NO`, Intel `x86_64` Release). No Electron, no WebViews.
- **Zero live blur & zero offscreen shadows:** Use opaque `DesignTokens` colors only; never add `NSVisualEffectView`, `UIBlurEffect`, CoreImage, or `.shadow()` passes.
- **Zero idle CPU / wakeups & Sub-5 Energy Impact on Intel Mac:** No repeating idle timers; stop display links on scroll settle; keep SwiftUI `AttributeGraph` out of scroll hot paths; keep macOS PDF decoding on a single serial `.background` queue with RunLoop-coalesced trackpad scroll (no `CADisplayLink` for trackpad) and 60 Hz HID coalescing.
- **Protect 3rd-party stylus feel:** Never break 240 Hz input, zoom-invariant velocity pressure, smart palm rejection, lift-off hook rejection, or finger-only gating on navigation gestures.
- **Preserve Obsidian & Google Drive wire compatibility:** Never break `.ink.json`, `.ink.d` (`WireCodec` base36 + gzip), CRDT tombstones, `PENCIL-INK-DEVICE:` keys, or LiveContainer atomic file fallbacks.
- **Compile hygiene:** Target `SWIFT_VERSION: "5.0"`, iOS 16.0, macOS 13.0; keep `Sources/Shared` cross-platform (`#if canImport(...)` / `PlatformShim`); always write an explicit `init` on any shared struct with private stored properties.

## Main Files & Directories

- `project.yml` — XcodeGen project spec for `PencilInkNative` (iOS), `PencilInkNativeTests`, `PencilInkMac` (macOS), and `PencilInkMacTests`.
- `.github/workflows/build-ipa.yml` — GitHub Actions CI build, test, artifact upload, and release workflow.
- `Sources/Shared/` — Cross-platform core:
  - `InkDocument.swift`, `InkWALStore.swift` — Document, stroke, page template, annotation models, and crash-safe `.ink.wal` append-only delta journal.
  - `VaultManager.swift` — Local vault/folder/book management (incl. `.ink.wal` & `.ink.assets` lifecycle).
  - `DriveSyncManager.swift`, `GoogleDriveClient.swift` — Google Drive CRDT delta sync, chunked transfers, and vault index.
  - `TemplateLineGrid.swift`, `CommandPaletteEngine.swift`, `DocumentNoteSearch.swift`, `ChecklistNoteHelper.swift` — Line-snapped typing, `Cmd+K` palette, title/`#tag`/note search, and clickable `- [ ]` checklists.
  - `StudyToolsModel.swift`, `InkAssetStore.swift`, `SplitViewState.swift` — Study Tape, Annotation Layers, Extended Right Margins, Pinned Pages, pasted/cropped images, Deep Links/Jump-Back, and Split View state.
  - `LassoEngine.swift`, `ShapeDetector.swift` — Shared Lasso selection/transform & smart shape detection (used by both iPadOS & macOS).
  - `HobonichiEngine.swift`, `OneEuroFilter.swift` (incl. `StrokePathCache`), `PowerGovernor.swift` (incl. `SyncStandbyPolicy`), `WireCodec.swift`, `DesignTokens.swift` (incl. `AdaptiveMetrics` & `DesignIcons`), `PlatformShim.swift`, `PerformanceBenchmarkSuite.swift`.
- `Sources/iOS/` — iOS/iPadOS app:
  - `PencilInkApp.swift` — App entry point (`@main`).
  - `Engine/` — `PageRasterCache.swift`, `PencilDrawingGestureRecognizer.swift`, `TabManager.swift`, `IOSDiagnosticsTelemetry.swift`.
  - `Models/` — `AppSettings.swift`, `IncomingFileManager.swift`, `ToolPaletteStore.swift`.
  - `Views/` — `WorkspaceRootView.swift`, `LibraryView.swift`, `NotebookScreen.swift`, `PDFNotebookViewController.swift`, `PageCanvasView.swift`, `CommandPaletteSheet.swift`, `QuickCaptureSheet.swift`, `ExcerptCardOverlay.swift`, plus import/settings/sync/diagnostics/overview sheets.
- `Sources/Mac/` — Native macOS AppKit app:
  - `MacAppDelegate.swift` — App entry point (`@main`), menu bar, and startup sync.
  - `MacWorkspaceWindowController.swift`, `MacLibraryViewController.swift`, `MacSidebarViewController.swift`, `MacToolOptionsBar.swift`, `MacHobonichiRibbonBar.swift`, `MacCommandPaletteView.swift`, `MacPageOverviewSheet.swift`, `MacSplitPaneHeaderView.swift`, `MacExcerptCardView.swift`, `MacZeroScrollCanvasView.swift`, `MacPageOverlayView.swift`, `MacInlineTextBoxView.swift`, `MacPreferences.swift`.
  - `MacProgressivePDFRenderer.swift`, `MacIOSurfacePool.swift`, `MacVirtualPDFBuilder.swift`, `MacDriveSyncWindowController.swift`, `MacDiagnosticsWindowController.swift`, `MacDiagnosticsTelemetry.swift`.
- `Tests/` — `SharedTests/` (incl. `V6ChaosAndSoakTests.swift`), `iOSTests/`, and `MacTests/` performance/efficiency & soak XCTest suites.
- `Resources/` — `Assets.xcassets` (iOS) and `MacAssets.xcassets` (macOS).

## Build & Test on GitHub

`.github/workflows/build-ipa.yml` runs on `macos-26-intel` (`timeout-minutes: 45`, with PR-safe concurrency cancelling stale non-`main` runs) on `push` to `main`/`master`, `pull_request` to `main`/`master`/`release/v6.0.0`, or manual `workflow_dispatch`:

1. Installs `xcodegen`, removes 4 obsolete Mac source files if present, and runs `xcodegen generate`.
2. Builds unsigned Release **iOS/iPadOS** `.app` (`xcodebuild -scheme PencilInkNative -configuration Release -sdk iphoneos -destination 'generic/platform=iOS'`) and packages `PencilInkNative.ipa`.
3. Builds unsigned Release **Intel `x86_64` macOS** `.app` (`xcodebuild -scheme PencilInkMac -configuration Release -destination 'generic/platform=macOS' ARCHS="x86_64"`).
4. Runs **macOS tests** (`PencilInkMacTests`) in Debug with ad-hoc signing (`xcodebuild -scheme PencilInkMac -configuration Debug -destination 'platform=macOS' test`).
5. Dynamically picks an available iPad Simulator via `xcrun simctl list devices available -j` and runs `PencilInkNativeTests` in Debug with ad-hoc signing (`test`), then dynamically picks an available **iPhone Simulator** and reuses the built test bundle (`test-without-building`) for full 3-platform CI verification (macOS + iPad + iPhone).
6. Ad-hoc signs the macOS `.app` and zips it into `PencilInkNative-macOS.zip`, and packages a clean source snapshot archive `PencilInkNative-v<CFBundleShortVersionString>-source.zip` (containing only `Sources/`, `Tests/`, `project.yml`, `GEMINI.md`, `.github/workflows/`, and `README.md` if present).
7. Uploads `PencilInkNative.ipa`, `PencilInkNative-macOS.zip`, and the `-source.zip` snapshot as workflow artifacts (30-day retention). Creates/updates the GitHub Release tagged `v<CFBundleShortVersionString>` from `project.yml` **only on `push` to `main` or `master`** (skipped on pull requests and `workflow_dispatch`).
