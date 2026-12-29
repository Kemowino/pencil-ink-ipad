# Pencil Ink Native

Ultra-lightweight pure native PDF reader, annotator, Hobonichi planner, and Obsidian-compatible `.ink.json` companion for **iPadOS**, **iOS**, and **Intel macOS**.

![Latest Release](https://img.shields.io/badge/release-v6.0.0-0A84FF?style=flat-square)
![Platforms](https://img.shields.io/badge/platforms-iPadOS%2016%2B%20%7C%20iOS%2016%2B%20%7C%20Intel%20macOS%2013%2B-34C759?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-5.0-F05138?style=flat-square)
![Architecture](https://img.shields.io/badge/UI-Pure%20UIKit%20%2B%20AppKit-5856D6?style=flat-square)

---

## Why Pencil Ink?

- **Built for real battery life on older hardware:** Designed to run silky-smooth on Intel MacBook Pros and iPads with standby-level energy impact — zero repeating idle timers, stopped display links at rest, and zero discrete GPU wakeups on Intel Macs.
- **100% pure native UI:** UIKit (with thin SwiftUI chrome) on iPadOS/iOS and pure AppKit on macOS (`SUPPORTS_MACCATALYST: NO`, native `x86_64`). No Electron, no WebViews, no live blurs (`NSVisualEffectView`/`UIBlurEffect`), no CoreImage, and no offscreen `.shadow()` passes.
- **3rd-party stylus precision:** Protects 240 Hz input, zoom-invariant velocity pressure, smart palm rejection, lift-off hook rejection, corner-preserving One-Euro smoothing, and finger-only gating on navigation gestures.
- **Open, interoperable storage:** Stores annotations in Obsidian-compatible `.ink.json` sidecars with compact gzip/base36 `.ink.d` CRDT shards synced over Google Drive (plus crash-safe `.ink.wal` local delta journaling).

---

## Key Features (`v6.0.0`)

### Whole-App Keyboard, Mouse & Line-Snapped Typing
- Factory-aligned **line-snapped typing** (`TemplateLineGrid`) across Ruled, Cornell, Grid, Dot, Hobonichi spreads, and Extended Right Margin note extensions with pixel-identical live and committed rendering.
- Opaque **`Cmd+K` Command Palette** (`CommandPaletteEngine`) with `:N` page jumps and fuzzy search across open tabs, vault PDFs/journals, named pages, `#tags`, and quick actions.
- Single-key Reader shortcuts (`1–7` / `R,P,H,E,T,L`), **Hold `Space` + Drag** panning in any tool mode, **Option/Cmd + Scroll** cursor-anchored zoom, enhanced right-click page menus, a keyboard-drivable Library (arrows, `Enter`, `Backspace`, `/`, `Esc`), and iPadOS hardware keyboard parity.

### Journaling & Hobonichi Techo Planner
- **Named pages & `#tags`** on any PDF or journal page, synced via CRDT metadata and surfaced in Bookmarks, Command Palette, and Master Index.
- **Instant note search** (`DocumentNoteSearch`) matching page titles, `#tags`, typed text-box snippets, and Hobonichi spread labels alongside PDF text search.
- **Interactive Hobonichi spreads:** Clickable Page 1 mini-calendars and Master Index rows, subtle activity dots on pages with ink/text, auto-growing **This Week** spread, Mac **Hobonichi Ribbon**, and **`Cmd+Shift+J` Quick Daily Capture** from any tab or Library.
- **Native clickable `- [ ]` checklists** (`ChecklistNoteHelper`) rendered with crisp vector checkboxes inside plain-text notes (`Cmd+Shift+L` to toggle prefix while typing).

### Active-Study Toolkit & Full Mac Parity
- **Study Tape** masking strips with single-click/tap peek, Reveal All, and Cover All.
- **Non-Destructive Annotation Layers** filtering strokes, text boxes, and images across rendering, Eraser, Lasso, checkboxes, and remote sync.
- **Pasted & Cropped Images** (`InkAssetStore`) with bounded RAM caching, non-destructive crop handles, and lazy Drive asset sync.
- **Page-to-Page Deep Links + Jump-Back** stack (`Cmd+[`) and **Peek & Pin Margin Excerpt Cards** (static snapshot, zero timers, instant RAM release on close).
- **Extended Right Margin (`+40%`)** lined/grid note paper attached non-destructively to any PDF or template page.
- **Annotated-Only Textbook Filter**, **Quick Tool Presets**, **Pinned Reference Pages**, **Mac Lasso & Hold-to-Shape** (shared `LassoEngine` & `ShapeDetector`), **Mac Page Overview & Management**, and zero-cost lazy **In-App Split View** on both Mac and iPad (different book or same book, swap panes, draggable divider).

### Studio Craft v6 Design
- Unified opaque high-contrast design system (`DesignTokens.AdaptiveMetrics` & `DesignIcons`) across iPhone, iPad, and macOS — compact iPhone Reader ergonomics with overflow grouping, horizontal scrolling toolbars, and crisp 1px borders.

### Standby-Level Performance & Efficiency
- **Zero-wakeup standby reading sync** (`SyncStandbyPolicy`): finite backoff (`6s ×4 → 15s ×3 → 45s ×3 → nil` cutoff) reaching 0.00 wakeups/hr while reading, waking cleanly on user edits, foreground/key, network restore, or manual sync.
- **Zero-copy display scanout:** ColorSync ICC profile hashing/tagging on macOS (`MacIOSurfacePool`) and native Display P3 / sRGB matching on iPadOS/iOS (`PageRasterCache`).
- **Crash-safe `.ink.wal` delta journal** (`InkWALStore`): ~200 B append-only writes during active ink/text editing with automatic recovery from truncated tail lines and 45s idle (plus hibernate/background/sync) compaction.
- **Mac zero-RAM background tab hibernation:** Releases `PDFDocument` on tab switch while preserving viewport/slots; rebuilds lazily off the main thread on wake.
- **Detachable RunLoop observer (Mac):** Attaches `scrollCommitObserver` only during active trackpad scrolling and detaches immediately on settle, occlusion, and hibernate.
- **Per-stroke `CGPath` cache** (`StrokePathCache`, memory-pressure purgeable), tighter **`<= 6.5 MP`** zoomed ink backing cap on iOS, **Two-Tier LZ4 RAM/SSD cache**, and **zero-decode 1-page SSD warmth** after settle.

---

## Quick Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `Cmd+K` | Open Command Palette (`:N` jumps to page `N`) |
| `1–7` or `R / P / H / E / T / L` | Switch tool (Read, Pen, Highlight, Eraser, Text, Study Tape, Lasso) |
| `Space + Drag` | Pan canvas in any tool mode (tap `Space` to Page Down) |
| `[` / `]` | Step active tool size or text size down / up |
| `Cmd+\` | Toggle lazy In-App Split View (`Cmd+Opt+\` swaps panes on Mac) |
| `Cmd+Shift+T` | Jump to Today / This Week (Hobonichi) |
| `Cmd+Shift+J` | Quick Daily Capture to Today's Journal |
| `Cmd+Shift+E` | Name / `#Tag` current page |
| `Cmd+Shift+L` | Toggle `- [ ] ` checklist prefix on current line while typing |
| `Cmd+Shift+G` | Open Page Overview & Management (Mac) |
| `Cmd+[` | Jump Back after following a Page Deep Link |

---

## Download & Installation

Grab the latest prebuilt binaries from **[GitHub Releases (`/releases/latest`)](https://github.com/Kemowino/pencil-ink-ipad/releases/latest)**:

### iPadOS / iOS (iOS 16+)
1. Download **`PencilInkNative.ipa`** from the latest release.
2. Save it to your device and install using **SideStore**, **AltStore**, or **LiveContainer** (supports local fallback & atomic writes inside LiveContainer).
3. On first launch, choose your Obsidian vault folder (or select the local app folder + Google Drive CRDT sync).

### macOS — Intel `x86_64` (macOS 13+)
1. Download **`PencilInkNative-macOS.zip`** from the latest release and unzip it.
2. Drag **`PencilInkNative.app`** into `/Applications`.
3. Because release builds are ad-hoc signed, clear the quarantine flag once or open via Right-Click → **Open**:
   ```bash
   xattr -cr /Applications/PencilInkNative.app
   ```

---

## Building & Testing from Source

Requires Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (source snapshot archives `PencilInkNative-v*-source.zip` are also attached to every release):

```bash
xcodegen generate
xcodebuild -project PencilInkNative.xcodeproj -scheme PencilInkMac -configuration Debug -destination 'platform=macOS' CODE_SIGN_IDENTITY="-" test
xcodebuild -project PencilInkNative.xcodeproj -scheme PencilInkNative -configuration Debug -destination 'platform=iOS Simulator,name=iPad mini (A17 Pro)' CODE_SIGN_IDENTITY="-" test
```

GitHub Actions (`.github/workflows/build-ipa.yml`, `macos-26-intel`) runs unsigned Release builds for iOS/iPadOS `.ipa` and non-fat Intel `x86_64` macOS `.zip`, plus automated 3-platform XCTest verification across **macOS**, **iPad Simulator**, and **iPhone Simulator** on every PR and `main` push.

---

## Repository Layout

```text
project.yml          # XcodeGen spec (PencilInkNative, PencilInkMac & test targets)
Sources/
  Shared/            # Cross-platform core (InkDocument, InkWALStore, TemplateLineGrid,
                     # CommandPaletteEngine, DocumentNoteSearch, ChecklistNoteHelper,
                     # StudyToolsModel, InkAssetStore, LassoEngine, ShapeDetector,
                     # SplitViewState, HobonichiEngine, OneEuroFilter, PowerGovernor,
                     # DriveSyncManager, GoogleDriveClient, WireCodec, VaultManager,
                     # DesignTokens, PlatformShim, PerformanceBenchmarkSuite)
  iOS/               # Pure UIKit reader + thin SwiftUI chrome (iPadOS & iPhone)
  Mac/               # Pure AppKit reader & library (Intel x86_64)
Tests/
  SharedTests/       # Core efficiency tests + V6ChaosAndSoakTests
  iOSTests/          # iPadOS/iOS pool, rendering, Split View & leak soak tests
  MacTests/          # macOS pool, ICC, observer, Split View & soak tests
Resources/           # App assets for iOS & macOS
.github/workflows/   # 3-platform CI build, test & guarded release workflow
```
