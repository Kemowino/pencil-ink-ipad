# Pencil Ink Native v5.2.2 (iPadOS + Native Intel macOS)

Ultra-low-overhead native PDF reader, annotator, Hobonichi planner, and Obsidian-compatible `.ink.json` companion built with pure UIKit (iPadOS) and pure AppKit (Intel x86_64 macOS).

## What's New in v5.2.2

- **Persisted Drive Vault Index & Targeted Launch Sync:** Persists folder/book Drive IDs alongside the `changes.list` page token (`PersistedVaultIndex`) so launching or returning to the app makes 1 tiny delta call (~300 B) and syncs only books that actually changed—eliminating redundant vault tree scans.
- **Auto-Hiding Toolbars in Scroll / Hand Mode:** Hysteresis-guarded (`ScrollChromeHysteresis`), pure GPU-offset chrome auto-hide on both iPadOS (top tab bar + toolbar + side rail, with 1-tap restore) and macOS (tab strip auto-hide in Read mode with top-edge hover reveal), delivering zero canvas resize or relayout jump.
- **Zero-Stutter $O(1)$ Ink Engine & Corner-Preserving Smoothing:** Incremental 16-point frozen GPU `CAShapeLayer` chunking during long strokes, atomic committed-layer handoff with deferred idle baking, corner-aware `OneEuroSmoother` (`isTurningSharply` prediction gating), and corner-pinning RDP simplification that keeps sharp letter angles (`M`, `W`, `V`, `A`) crisp.
- **Deep Active-Efficiency Pass (Intel Mac + iPad):** 60 Hz sub-frame HID coalescing on macOS trackpad bursts, pixel-gated GPU scrollbar updates, thermal-adaptive `coldDecodeCooldownMs` throttling in `PowerGovernor`, dedicated `.background` E-core lookahead prefetch queue on iPadOS, and deferred non-blocking LZ4 compression.
- **Full 5-Tool macOS Toolbar & Unified iPad-Style Home Screen:** Native macOS `Read | Pen | Highlight | Eraser | Text` segmented toolbar with Undo/Redo buttons, contextual options bar (Ballpoint/Fountain Pen, Stroke/Pixel Eraser, Highlighter, Text Box), and a unified full-width Home canvas with inline Sky-Blue Folder cards, dashed `+ New…` tile, Quick Filter pills, and clickable breadcrumbs.
- **Natural Navigation Gestures:** macOS 2-finger Smart Magnify, 2-finger/3-finger horizontal trackpad swipes between open tabs and folder history (`⌘[` / `⌘]`), iPadOS Library folder/section horizontal swipes, and finger-only left-edge swipe back to Library from any open PDF (safely gated against Apple Pencil strokes).

## Architecture Highlights

- **Zero-Copy Kernel-Purgeable `IOSurface` Rendering (iPadOS & macOS):** FIFO pools with 150 ms WindowServer anti-ghosting cool-down and `kIOSurfacePurgeableVolatile` kernel marking, backed by Two-Tier LZ4 RAM + persistent SSD slice caching (`PageRasterCache` / `MacProgressivePDFRenderer`) and viewport-clipped zoom crops.
- **Zero Live-Blur, Zero-Shadow Studio Craft UI:** Strictly opaque high-contrast dark & light palettes (`DesignTokens`), zero `NSVisualEffectView`, `UIBlurEffect`, `CoreImage`, or offscreen `.shadow()` passes.
- **Obsidian-Compatible Google Drive CRDT Sync:** Off-main-thread CRDT delta merge, 8 MB resumable chunked PDF uploads/downloads, 0-byte server-side rename & move-to-folder, 120-day `.PencilInk-Trash` sync, 90-day tombstone GC, and 1-click `PENCIL-INK-DEVICE:` key pairing.
- **Automated Performance & Efficiency Testing:** On-device iPadOS & macOS Self-Test dashboards plus Xcode/CI `PencilInkNativeTests` and `PencilInkMacTests` (`XCTClockMetric`, `XCTCPUMetric`, `XCTMemoryMetric`, `XCTStorageMetric`).
