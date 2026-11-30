# Pencil Ink Native v5.2.1 (iPadOS + Native Intel macOS)

Ultra-low-overhead native PDF reader, annotator, Hobonichi planner, and Obsidian-compatible `.ink.json` companion built with pure UIKit (iPadOS) and pure AppKit (Intel x86_64 macOS).

## Architecture Highlights (v5.2.1)

- **Zero-Copy Kernel-Purgeable `IOSurface` Rendering (iPadOS & macOS):** Both platforms recycle 64-byte-aligned `32BGRA` `IOSurface` textures through FIFO pools with 150 ms WindowServer anti-ghosting cool-down and `kIOSurfacePurgeableVolatile` kernel marking, backed by Two-Tier LZ4 RAM + zero-copy SSD slice caching (`PageRasterCache` / `MacProgressivePDFRenderer`) and viewport-clipped zoom crops.
- **Zero Live-Blur, Zero-Shadow Studio Craft UI:** Strictly opaque high-contrast dark & light palettes (`DesignTokens`), 1-tap iPad Focus/Zen Mode, Quick Library Filters (*All · Favorites · Annotated*), live cover/paper previews, and card-grouped macOS windows — zero `NSVisualEffectView`, `UIBlurEffect`, `CoreImage`, or offscreen `.shadow()` compositing passes.
- **Reactive Power & Thermal Governor (`PowerGovernor`):** Event-driven thermal & Low Power Mode budget scaling across raster caps, lookahead prefetch, zoom crops, display-link frame rate ranges, and Drive sync cadence, paired with macOS occlusion/sleep App Nap hibernation and iPadOS jetsam-safe background teardown.
- **240 Hz Handwriting & Smart Palm Rejection:** `OneEuroSmoother` stabilization with pen-up convergence, lift-off hook rejection, zoom-invariant velocity pressure for 3rd-party styluses, GPU `CAShapeLayer` uniform + filled fountain/brush ribbon preview, hold-to-shape snapping, stroke/pixel eraser, lasso transform, and inline text boxes.
- **Obsidian-Compatible Google Drive CRDT Sync:** Off-main-thread CRDT delta merge, 8 MB resumable chunked PDF uploads/downloads, 0-byte server-side rename & move-to-folder, 120-day `.PencilInk-Trash` synchronization, 90-day tombstone garbage collection, and 1-click `PENCIL-INK-DEVICE:` key pairing.
- **Comprehensive Performance & Efficiency Testing (Track 7):**
  - **iPadOS:** Settings → *Performance & Efficiency Self-Test* (7-phase on-device hardware & engine benchmark + Live 1 Hz Darwin telemetry).
  - **macOS:** Tools → *Performance & Battery Self-Test* (`⌘⌥B`, 7-phase Sub-5 EI test + 9-benchmark engine suite + Live 1 Hz monitor).
  - **Xcode / CI:** `PencilInkNativeTests` & `PencilInkMacTests` (`XCTClockMetric`, `XCTCPUMetric`, `XCTMemoryMetric`, `XCTStorageMetric`).
