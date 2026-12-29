import Foundation
import CoreGraphics

#if canImport(UIKit)
import UIKit
import SwiftUI
#elseif canImport(AppKit)
import AppKit
#endif

/// Unified "Studio Craft" v6 design system shared between macOS (AppKit) and iOS/iPadOS (SwiftUI/UIKit).
/// Every chrome surface is strictly opaque with crisp 1px hairlines so Intel macOS & iPadOS avoid
/// expensive live Gaussian blur compositing while delivering a clean, modern Apple-native aesthetic.
/// UI chrome adapts to system Light/Dark appearances; PDF & template paper stays bright/original.
enum DesignTokens {
    struct RGBA {
        let r: CGFloat
        let g: CGFloat
        let b: CGFloat
        let a: CGFloat
        init(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) {
            self.r = r; self.g = g; self.b = b; self.a = a
        }
    }

    // Dark Mode Palette (Deep Obsidian Slate — high contrast, low glare for long study sessions)
    static let darkCanvasBackdrop  = RGBA(0.082, 0.090, 0.110) // #15171C
    static let darkChromePrimary   = RGBA(0.114, 0.125, 0.155) // #1D2027
    static let darkChromeSecondary = RGBA(0.096, 0.106, 0.133) // #181B22
    static let darkTabTrack        = RGBA(0.071, 0.078, 0.098) // #121419
    static let darkCardSurface     = RGBA(0.129, 0.145, 0.180) // #21252E
    static let darkElevatedPill    = RGBA(0.145, 0.165, 0.208) // #252A35
    static let darkSidebarBg       = RGBA(0.098, 0.108, 0.137) // #191B23
    static let darkControlFill     = RGBA(1.0, 1.0, 1.0, 0.075)
    static let darkSubtleFill      = RGBA(1.0, 1.0, 1.0, 0.045)
    static let darkCardHover       = RGBA(1.0, 1.0, 1.0, 0.060)
    static let darkHairline        = RGBA(1.0, 1.0, 1.0, 0.095)
    static let darkElevatedBorder  = RGBA(1.0, 1.0, 1.0, 0.140)
    static let darkAccent          = RGBA(0.247, 0.525, 0.980) // #3F86FA
    static let darkAccentSoft      = RGBA(0.247, 0.525, 0.980, 0.180)
    static let darkFocusRing       = RGBA(0.380, 0.630, 1.000, 0.950)

    // Light Mode Palette (Clean Studio Paper — crisp white elevation on cool mist canvas)
    static let lightCanvasBackdrop  = RGBA(0.933, 0.941, 0.957) // #EEF0F4
    static let lightChromePrimary   = RGBA(1.000, 1.000, 1.000) // #FFFFFF
    static let lightChromeSecondary = RGBA(0.969, 0.975, 0.984) // #F7F9FB
    static let lightTabTrack        = RGBA(0.902, 0.914, 0.937) // #E6E9EF
    static let lightCardSurface     = RGBA(1.000, 1.000, 1.000) // #FFFFFF
    static let lightElevatedPill    = RGBA(1.000, 1.000, 1.000) // #FFFFFF
    static let lightSidebarBg       = RGBA(0.953, 0.961, 0.976) // #F3F5F9
    static let lightControlFill     = RGBA(0.059, 0.090, 0.165, 0.055)
    static let lightSubtleFill      = RGBA(0.059, 0.090, 0.165, 0.032)
    static let lightCardHover       = RGBA(0.059, 0.090, 0.165, 0.038)
    static let lightHairline        = RGBA(0.059, 0.090, 0.165, 0.095)
    static let lightElevatedBorder  = RGBA(0.059, 0.090, 0.165, 0.135)
    static let lightAccent          = RGBA(0.145, 0.388, 0.922) // #2563EB
    static let lightAccentSoft      = RGBA(0.145, 0.388, 0.922, 0.110)
    static let lightFocusRing       = RGBA(0.145, 0.388, 0.922, 0.900)

    // Semantic Accents
    static let warmGoldRGB        = RGBA(0.961, 0.620, 0.043) // #F59E0B (Bookmarks, Favorites, Hobonichi)
    static let emeraldRGB         = RGBA(0.063, 0.725, 0.506) // #10B981 (Synced / Healthy)
    static let coralRedRGB        = RGBA(0.937, 0.267, 0.267) // #EF4444 (Errors / Destructive)
    static let skyFolderTopRGB    = RGBA(0.329, 0.678, 0.980)
    static let skyFolderBottomRGB = RGBA(0.184, 0.518, 0.902)

    // Concentric Radii & Crisp Motion
    static let radiusSmall: CGFloat  = 7
    static let radiusMedium: CGFloat = 10
    static let radiusCard: CGFloat   = 12
    static let radiusLarge: CGFloat  = 14
    static let radiusPill: CGFloat   = 999
    static let motionQuick: TimeInterval = 0.14
    static let motionStandard: TimeInterval = 0.20

    /// Pure cross-platform responsive layout & typography metrics (`width < 600` = compact).
    struct AdaptiveMetrics: Equatable, Sendable {
        let isCompact: Bool
        let availableWidth: CGFloat
        let horizontalPadding: CGFloat
        let gridMinWidth: CGFloat
        let gridMaxWidth: CGFloat
        let gridSpacing: CGFloat
        let gridColumnCount: Int
        let cardWidth: CGFloat
        let cardCornerRadius: CGFloat
        let pillCornerRadius: CGFloat
        let primaryBarHeight: CGFloat
        let secondaryBarHeight: CGFloat
        let ribbonBarHeight: CGFloat
        let pinnedBarHeight: CGFloat
        let minHitTarget: CGFloat
        let headerTitleSize: CGFloat
        let sectionLabelSize: CGFloat
        let cardTitleSize: CGFloat
        let cardSubtitleSize: CGFloat
        let pillLabelSize: CGFloat
        let badgeLabelSize: CGFloat

        init(
            isCompact: Bool,
            availableWidth: CGFloat,
            horizontalPadding: CGFloat,
            gridMinWidth: CGFloat,
            gridMaxWidth: CGFloat,
            gridSpacing: CGFloat,
            gridColumnCount: Int,
            cardWidth: CGFloat,
            cardCornerRadius: CGFloat,
            pillCornerRadius: CGFloat,
            primaryBarHeight: CGFloat,
            secondaryBarHeight: CGFloat,
            ribbonBarHeight: CGFloat,
            pinnedBarHeight: CGFloat,
            minHitTarget: CGFloat,
            headerTitleSize: CGFloat,
            sectionLabelSize: CGFloat,
            cardTitleSize: CGFloat,
            cardSubtitleSize: CGFloat,
            pillLabelSize: CGFloat,
            badgeLabelSize: CGFloat
        ) {
            self.isCompact = isCompact
            self.availableWidth = availableWidth
            self.horizontalPadding = horizontalPadding
            self.gridMinWidth = gridMinWidth
            self.gridMaxWidth = gridMaxWidth
            self.gridSpacing = gridSpacing
            self.gridColumnCount = gridColumnCount
            self.cardWidth = cardWidth
            self.cardCornerRadius = cardCornerRadius
            self.pillCornerRadius = pillCornerRadius
            self.primaryBarHeight = primaryBarHeight
            self.secondaryBarHeight = secondaryBarHeight
            self.ribbonBarHeight = ribbonBarHeight
            self.pinnedBarHeight = pinnedBarHeight
            self.minHitTarget = minHitTarget
            self.headerTitleSize = headerTitleSize
            self.sectionLabelSize = sectionLabelSize
            self.cardTitleSize = cardTitleSize
            self.cardSubtitleSize = cardSubtitleSize
            self.pillLabelSize = pillLabelSize
            self.badgeLabelSize = badgeLabelSize
        }

        static func forWidth(_ rawWidth: CGFloat) -> AdaptiveMetrics {
            let width = max(240, rawWidth.isFinite ? rawWidth : 1024)
            let compact = width < 600
            let hPad: CGFloat = compact ? 14 : 24
            let gap: CGFloat = compact ? 12 : 22
            let minW: CGFloat = compact ? 140 : 160
            let maxW: CGFloat = compact ? 210 : 206
            let innerW = max(120, width - hPad * 2)

            // Guarantee a clean 2-column grid on iPhone / Slide Over widths >= 300pt
            let rawCols = Int(((innerW + gap) / (minW + gap)).rounded(.down))
            let cols: Int
            if compact && width >= 300 {
                cols = max(2, rawCols)
            } else {
                cols = max(1, rawCols)
            }
            let rawCardW = (innerW - gap * CGFloat(max(0, cols - 1))) / CGFloat(cols)
            let cardW = max(80, min(maxW, rawCardW))

            return AdaptiveMetrics(
                isCompact: compact,
                availableWidth: width,
                horizontalPadding: hPad,
                gridMinWidth: minW,
                gridMaxWidth: maxW,
                gridSpacing: gap,
                gridColumnCount: cols,
                cardWidth: cardW,
                cardCornerRadius: DesignTokens.radiusCard,
                pillCornerRadius: DesignTokens.radiusPill,
                primaryBarHeight: 44,
                secondaryBarHeight: compact ? 42 : 46,
                ribbonBarHeight: 32,
                pinnedBarHeight: 28,
                minHitTarget: compact ? 36 : 32,
                headerTitleSize: compact ? 19 : 23,
                sectionLabelSize: compact ? 10.5 : 11,
                cardTitleSize: compact ? 12.5 : 13.5,
                cardSubtitleSize: compact ? 10.5 : 11.5,
                pillLabelSize: compact ? 11.5 : 12,
                badgeLabelSize: compact ? 9.5 : 10
            )
        }

        static let compact = AdaptiveMetrics.forWidth(390)
        static let regular = AdaptiveMetrics.forWidth(1024)
    }

    /// Backwards-friendly alias matching `DesignTokens.Metrics`.
    typealias Metrics = AdaptiveMetrics

    #if canImport(AppKit)
    private static func dynamicNS(light: RGBA, dark: RGBA) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(red: c.r, green: c.g, blue: c.b, alpha: c.a)
        }
    }

    static let nsCanvasBackdrop  = dynamicNS(light: lightCanvasBackdrop, dark: darkCanvasBackdrop)
    static let nsChromePrimary   = dynamicNS(light: lightChromePrimary, dark: darkChromePrimary)
    static let nsChromeSecondary = dynamicNS(light: lightChromeSecondary, dark: darkChromeSecondary)
    static let nsTabTrack        = dynamicNS(light: lightTabTrack, dark: darkTabTrack)
    static let nsCardSurface     = dynamicNS(light: lightCardSurface, dark: darkCardSurface)
    static let nsElevatedPill    = dynamicNS(light: lightElevatedPill, dark: darkElevatedPill)
    static let nsSidebarBg       = dynamicNS(light: lightSidebarBg, dark: darkSidebarBg)
    static let nsControlFill     = dynamicNS(light: lightControlFill, dark: darkControlFill)
    static let nsSubtleFill      = dynamicNS(light: lightSubtleFill, dark: darkSubtleFill)
    static let nsCardHover       = dynamicNS(light: lightCardHover, dark: darkCardHover)
    static let nsHairline        = dynamicNS(light: lightHairline, dark: darkHairline)
    static let nsElevatedBorder  = dynamicNS(light: lightElevatedBorder, dark: darkElevatedBorder)
    static let nsAccent          = dynamicNS(light: lightAccent, dark: darkAccent)
    static let nsAccentSoft      = dynamicNS(light: lightAccentSoft, dark: darkAccentSoft)
    static let nsFocusRing       = dynamicNS(light: lightFocusRing, dark: darkFocusRing)
    static let nsWarmGold        = NSColor(red: warmGoldRGB.r, green: warmGoldRGB.g, blue: warmGoldRGB.b, alpha: 1.0)
    static let nsEmerald         = NSColor(red: emeraldRGB.r, green: emeraldRGB.g, blue: emeraldRGB.b, alpha: 1.0)
    static let nsCoralRed        = NSColor(red: coralRedRGB.r, green: coralRedRGB.g, blue: coralRedRGB.b, alpha: 1.0)
    static let nsPageBorder      = dynamicNS(light: RGBA(0.820, 0.843, 0.878, 1.0), dark: RGBA(0.175, 0.192, 0.230, 1.0))
    #endif

    #if canImport(UIKit)
    private static func dynamicUI(light: RGBA, dark: RGBA) -> UIColor {
        UIColor { traits in
            let c = (traits.userInterfaceStyle == .dark) ? dark : light
            return UIColor(red: c.r, green: c.g, blue: c.b, alpha: c.a)
        }
    }

    static let uiCanvasBackdrop  = dynamicUI(light: lightCanvasBackdrop, dark: darkCanvasBackdrop)
    static let uiChromePrimary   = dynamicUI(light: lightChromePrimary, dark: darkChromePrimary)
    static let uiChromeSecondary = dynamicUI(light: lightChromeSecondary, dark: darkChromeSecondary)
    static let uiCardSurface     = dynamicUI(light: lightCardSurface, dark: darkCardSurface)
    static let uiElevatedPill    = dynamicUI(light: lightElevatedPill, dark: darkElevatedPill)
    static let uiSubtleFill      = dynamicUI(light: lightSubtleFill, dark: darkSubtleFill)
    static let uiHairline        = dynamicUI(light: lightHairline, dark: darkHairline)
    static let uiElevatedBorder  = dynamicUI(light: lightElevatedBorder, dark: darkElevatedBorder)
    static let uiAccent          = dynamicUI(light: lightAccent, dark: darkAccent)
    static let uiAccentSoft      = dynamicUI(light: lightAccentSoft, dark: darkAccentSoft)
    static let uiFocusRing       = dynamicUI(light: lightFocusRing, dark: darkFocusRing)

    static func color(_ light: RGBA, dark: RGBA, scheme: ColorScheme) -> Color {
        let c = (scheme == .dark) ? dark : light
        return Color(red: Double(c.r), green: Double(c.g), blue: Double(c.b), opacity: Double(c.a))
    }

    static func canvasBackdrop(_ scheme: ColorScheme) -> Color {
        color(lightCanvasBackdrop, dark: darkCanvasBackdrop, scheme: scheme)
    }
    static func chromePrimary(_ scheme: ColorScheme) -> Color {
        color(lightChromePrimary, dark: darkChromePrimary, scheme: scheme)
    }
    static func chromeSecondary(_ scheme: ColorScheme) -> Color {
        color(lightChromeSecondary, dark: darkChromeSecondary, scheme: scheme)
    }
    static func tabTrack(_ scheme: ColorScheme) -> Color {
        color(lightTabTrack, dark: darkTabTrack, scheme: scheme)
    }
    static func cardSurface(_ scheme: ColorScheme) -> Color {
        color(lightCardSurface, dark: darkCardSurface, scheme: scheme)
    }
    static func elevatedPill(_ scheme: ColorScheme) -> Color {
        color(lightElevatedPill, dark: darkElevatedPill, scheme: scheme)
    }
    static func controlFill(_ scheme: ColorScheme) -> Color {
        color(lightControlFill, dark: darkControlFill, scheme: scheme)
    }
    static func subtleFill(_ scheme: ColorScheme) -> Color {
        color(lightSubtleFill, dark: darkSubtleFill, scheme: scheme)
    }
    static func hairline(_ scheme: ColorScheme) -> Color {
        color(lightHairline, dark: darkHairline, scheme: scheme)
    }
    static func elevatedBorder(_ scheme: ColorScheme) -> Color {
        color(lightElevatedBorder, dark: darkElevatedBorder, scheme: scheme)
    }
    static func accent(_ scheme: ColorScheme) -> Color {
        color(lightAccent, dark: darkAccent, scheme: scheme)
    }
    static func accentSoft(_ scheme: ColorScheme) -> Color {
        color(lightAccentSoft, dark: darkAccentSoft, scheme: scheme)
    }
    static func focusRing(_ scheme: ColorScheme) -> Color {
        color(lightFocusRing, dark: darkFocusRing, scheme: scheme)
    }
    static func cardHover(_ scheme: ColorScheme) -> Color {
        color(lightCardHover, dark: darkCardHover, scheme: scheme)
    }
    static let warmGold     = Color(red: Double(warmGoldRGB.r), green: Double(warmGoldRGB.g), blue: Double(warmGoldRGB.b))
    static let emerald      = Color(red: Double(emeraldRGB.r), green: Double(emeraldRGB.g), blue: Double(emeraldRGB.b))
    static let coralRed     = Color(red: Double(coralRedRGB.r), green: Double(coralRedRGB.g), blue: Double(coralRedRGB.b))
    static let skyFolderTop = Color(red: Double(skyFolderTopRGB.r), green: Double(skyFolderTopRGB.g), blue: Double(skyFolderTopRGB.b))
    #endif
}

/// Unified SF Symbol registry shared across iPhone, iPad, and macOS so every action uses
/// identical, crisp Apple-native iconography.
enum DesignIcons {
    static let documents       = "doc.richtext"
    static let journals        = "calendar"
    static let favorites       = "star.fill"
    static let recents         = "clock"
    static let folder          = "folder.fill"
    static let studyTape       = "rectangle.fill.on.rectangle.fill"
    static let layers          = "square.3.layers.3d"
    static let lasso           = "lasso"
    static let deepLink        = "link.badge.plus"
    static let excerptCard     = "rectangle.inset.topright.filled"
    static let splitView       = "rectangle.split.2x1"
    static let swapPanes       = "arrow.left.arrow.right"
    static let quickCapture    = "square.and.pencil"
    static let commandPalette  = "magnifyingglass.circle"
    static let pinPage         = "pin.fill"
    static let pageOverview    = "square.grid.2x2"
    static let bookmarks       = "bookmark.fill"
    static let annotatedFilter = "pencil.and.outline"
    static let sync            = "arrow.triangle.2.circlepath"
    static let syncOK          = "checkmark.icloud"
    static let syncError       = "exclamationmark.icloud"
    static let search          = "magnifyingglass"
    static let settings        = "gearshape"
    static let jumpBack        = "arrow.uturn.backward"
    static let extendedMargin  = "sidebar.right"
    static let hand            = "hand.raised"
    static let pen             = "pencil.tip"
    static let highlighter     = "highlighter"
    static let eraser          = "eraser"
    static let text            = "textbox"
    static let laser           = "scope"
    static let undo            = "arrow.uturn.backward"
    static let redo            = "arrow.uturn.forward"
    static let add             = "plus"
    static let close           = "xmark"
    static let back            = "chevron.left"
    static let more            = "ellipsis.circle"
    static let gridView        = "square.grid.2x2"
    static let listView        = "list.bullet"

    static let allSymbols: [String] = [
        documents, journals, favorites, recents, folder, studyTape, layers, lasso,
        deepLink, excerptCard, splitView, swapPanes, quickCapture, commandPalette,
        pinPage, pageOverview, bookmarks, annotatedFilter, sync, syncOK, syncError,
        search, settings, jumpBack, extendedMargin, hand, pen, highlighter, eraser,
        text, laser, undo, redo, add, close, back, more, gridView, listView
    ]
}


/// Pure, zero-allocation scroll-direction hysteresis controller for auto-hiding toolbars in Scroll / Read mode.
/// Shared across iPadOS (`PDFNotebookViewController`) and macOS (`MacZeroScrollCanvasView`):
/// - Hides chrome after scrolling down past `hideThreshold` while away from Page 1's top edge.
/// - Reveals immediately when scrolling back up past `showThreshold` or returning near the top of Page 1.
/// - Ignores top and bottom rubber-band overscroll bounce so document bounds never trigger flicker.
struct ScrollChromeHysteresis: Sendable {
    var hideThreshold: CGFloat = 44.0
    var showThreshold: CGFloat = 26.0
    var topRevealZone: CGFloat = 28.0
    var bottomBounceGuard: CGFloat = 12.0

    private(set) var isHidden: Bool = false
    private var lastY: CGFloat = 0
    private var hasAnchor: Bool = false
    private var accumulatedDelta: CGFloat = 0

    init(
        hideThreshold: CGFloat = 44.0,
        showThreshold: CGFloat = 26.0,
        topRevealZone: CGFloat = 28.0,
        bottomBounceGuard: CGFloat = 12.0
    ) {
        self.hideThreshold = hideThreshold
        self.showThreshold = showThreshold
        self.topRevealZone = topRevealZone
        self.bottomBounceGuard = bottomBounceGuard
    }

    @discardableResult
    mutating func reset(currentY: CGFloat = 0, hidden: Bool = false) -> Bool {
        let changed = (isHidden != hidden)
        isHidden = hidden
        lastY = currentY
        hasAnchor = true
        accumulatedDelta = 0
        return changed
    }

    @discardableResult
    mutating func setHidden(_ hidden: Bool, currentY: CGFloat) -> Bool {
        let changed = (isHidden != hidden)
        isHidden = hidden
        lastY = currentY
        hasAnchor = true
        accumulatedDelta = 0
        return changed
    }

    /// Processes a scroll offset update. Returns `true` ONLY on the single frame where `isHidden` transitions.
    mutating func update(
        offsetY: CGFloat,
        minY: CGFloat,
        maxY: CGFloat,
        enabled: Bool
    ) -> Bool {
        guard enabled else {
            return reset(currentY: offsetY, hidden: false)
        }
        guard (maxY - minY) > 80.0 else {
            return reset(currentY: offsetY, hidden: false)
        }
        if !hasAnchor {
            lastY = offsetY
            hasAnchor = true
            accumulatedDelta = 0
            return false
        }

        // Always reveal near the top of Page 1
        if offsetY <= minY + topRevealZone {
            lastY = offsetY
            accumulatedDelta = 0
            if isHidden {
                isHidden = false
                return true
            }
            return false
        }

        // Ignore rubber-band bounce at the very bottom of the document
        if offsetY >= maxY - bottomBounceGuard {
            lastY = offsetY
            accumulatedDelta = 0
            return false
        }

        let dy = offsetY - lastY
        lastY = offsetY
        guard abs(dy) > 0.2 else { return false }

        if (dy > 0 && accumulatedDelta < 0) || (dy < 0 && accumulatedDelta > 0) {
            accumulatedDelta = 0
        }
        accumulatedDelta += dy

        if !isHidden && accumulatedDelta >= hideThreshold {
            isHidden = true
            accumulatedDelta = 0
            return true
        }
        if isHidden && accumulatedDelta <= -showThreshold {
            isHidden = false
            accumulatedDelta = 0
            return true
        }
        return false
    }
}
