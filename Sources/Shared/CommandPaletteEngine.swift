import Foundation

enum CommandPaletteCategory: Int, Comparable {
    case navigation = 0
    case tab = 1
    case action = 2
    case book = 3

    static func < (lhs: CommandPaletteCategory, rhs: CommandPaletteCategory) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

enum CommandPaletteTarget: Equatable {
    case goToPage(Int)
    case openTab(String)
    case openBook(relativePath: String)
    case newRuledNotebook
    case newHobonichiJournal
    case toggleBookmark
    case fitToWidth
    case switchTool(String) // "read" | "pen" | "highlight" | "eraser" | "text" | "laser" | "tape"
    case syncNow
    case quickCapture
    case toggleExtendedMargin
    case revealAllTape
    case coverAllTape
    case togglePinPage
    case manageLayers
    case pasteImage
    case addPageLink
    case pinExcerptCard
    case jumpBack
    case openPageOverview
    case toggleSplitView
    case swapSplitPanes
    case closeSplitView
}

struct CommandPaletteCandidate: Equatable {
    let id: String
    let title: String
    let subtitle: String
    let iconName: String
    let shortcutHint: String
    let target: CommandPaletteTarget
    let category: CommandPaletteCategory
    let keywords: String
    let baseBoost: Int

    init(
        id: String,
        title: String,
        subtitle: String,
        iconName: String,
        shortcutHint: String = "",
        target: CommandPaletteTarget,
        category: CommandPaletteCategory,
        keywords: String = "",
        baseBoost: Int = 0
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.iconName = iconName
        self.shortcutHint = shortcutHint
        self.target = target
        self.category = category
        self.keywords = keywords
        self.baseBoost = baseBoost
    }
}

struct CommandPaletteResult: Identifiable, Equatable {
    let id: String
    let title: String
    let subtitle: String
    let iconName: String
    let shortcutHint: String
    let target: CommandPaletteTarget
    let category: CommandPaletteCategory
    let score: Int

    init(
        id: String,
        title: String,
        subtitle: String,
        iconName: String,
        shortcutHint: String,
        target: CommandPaletteTarget,
        category: CommandPaletteCategory,
        score: Int
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.iconName = iconName
        self.shortcutHint = shortcutHint
        self.target = target
        self.category = category
        self.score = score
    }
}

/// Pure, allocation-lean command & vault search engine shared between macOS and iPadOS.
/// Zero timers, zero external dependencies, deterministic ranking.
enum CommandPaletteEngine {
    /// Parses `:N`, `p N`, `p. N`, `pN`, `pg N`, or `page N` into a 1-based page number.
    static func parsePageJump(_ query: String) -> Int? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }

        let tail: Substring
        if trimmed.hasPrefix(":") {
            tail = trimmed.dropFirst().drop(while: { $0 == " " })
        } else if trimmed.hasPrefix("page") {
            let rest = trimmed.dropFirst(4)
            guard let first = rest.first, first == " " || first.isNumber else { return nil }
            tail = rest.drop(while: { $0 == " " })
        } else if trimmed.hasPrefix("pg.") || trimmed.hasPrefix("pg ") {
            tail = trimmed.dropFirst(3).drop(while: { $0 == " " })
        } else if trimmed.hasPrefix("p.") || trimmed.hasPrefix("p ") {
            tail = trimmed.dropFirst(2).drop(while: { $0 == " " })
        } else if trimmed.hasPrefix("p") && trimmed.count >= 2 {
            let rest = trimmed.dropFirst(1)
            guard rest.allSatisfy({ $0.isNumber }) else { return nil }
            tail = rest
        } else {
            return nil
        }

        guard !tail.isEmpty, tail.allSatisfy({ $0.isNumber }), let num = Int(tail), num >= 1 else {
            return nil
        }
        return num
    }

    /// Scores a lowercased query against a target string using exact, prefix, substring, or ordered fuzzy match.
    static func fuzzyScore(query rawQuery: String, target rawTarget: String) -> Int? {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return 0 }
        let t = rawTarget.lowercased()
        if t.isEmpty { return nil }

        if t == q { return 1000 }
        if t.hasPrefix(q) { return 850 - min(t.count, 100) }
        if let range = t.range(of: q) {
            let dist = t.distance(from: t.startIndex, to: range.lowerBound)
            var boundaryBonus = 0
            if range.lowerBound == t.startIndex {
                boundaryBonus = 80
            } else {
                let prev = t[t.index(before: range.lowerBound)]
                if prev == " " || prev == "/" || prev == "_" || prev == "-" || prev == "." {
                    boundaryBonus = 80
                }
            }
            return 650 - min(dist * 2, 120) + boundaryBonus
        }

        // Ordered character subsequence match with consecutive + word-boundary bonuses
        var qIdx = q.startIndex
        var tIdx = t.startIndex
        var prevMatchIdx: String.Index? = nil
        var score = 0

        while qIdx < q.endIndex && tIdx < t.endIndex {
            if q[qIdx] == t[tIdx] {
                score += 40
                if let prev = prevMatchIdx {
                    let gap = t.distance(from: prev, to: tIdx) - 1
                    if gap == 0 {
                        score += 35
                    } else {
                        score -= min(gap * 2, 24)
                    }
                }
                if tIdx == t.startIndex {
                    score += 45
                } else {
                    let before = t[t.index(before: tIdx)]
                    if before == " " || before == "/" || before == "_" || before == "-" || before == "." {
                        score += 45
                    }
                }
                prevMatchIdx = tIdx
                qIdx = q.index(after: qIdx)
            }
            tIdx = t.index(after: tIdx)
        }
        guard qIdx == q.endIndex else { return nil }
        return max(10, score)
    }

    static func search(
        query: String,
        candidates: [CommandPaletteCandidate],
        maxPageCount: Int? = nil,
        limit: Int = 24
    ) -> [CommandPaletteResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var results: [CommandPaletteResult] = []
        results.reserveCapacity(min(limit + 2, candidates.count + 2))

        if let requested = parsePageJump(trimmed), let maxP = maxPageCount, maxP > 0 {
            let clamped = max(1, min(maxP, requested))
            results.append(CommandPaletteResult(
                id: "nav:page:\(clamped)",
                title: "Go to Page \(clamped)",
                subtitle: requested == clamped ? "Page \(clamped) of \(maxP)" : "Clamped to page \(clamped) of \(maxP)",
                iconName: "arrow.right.doc.on.clipboard",
                shortcutHint: "Enter",
                target: .goToPage(clamped),
                category: .navigation,
                score: 2000
            ))
        }

        if trimmed.isEmpty {
            let ordered = candidates.sorted { lhs, rhs in
                if lhs.category != rhs.category { return lhs.category < rhs.category }
                if lhs.baseBoost != rhs.baseBoost { return lhs.baseBoost > rhs.baseBoost }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
            for c in ordered.prefix(limit) {
                results.append(CommandPaletteResult(
                    id: c.id,
                    title: c.title,
                    subtitle: c.subtitle,
                    iconName: c.iconName,
                    shortcutHint: c.shortcutHint,
                    target: c.target,
                    category: c.category,
                    score: c.baseBoost
                ))
            }
            return results
        }

        for c in candidates {
            let titleScore = fuzzyScore(query: trimmed, target: c.title)
            let kwScore = c.keywords.isEmpty ? nil : fuzzyScore(query: trimmed, target: c.keywords).map { Int(Double($0) * 0.65) }
            let subScore = c.subtitle.isEmpty ? nil : fuzzyScore(query: trimmed, target: c.subtitle).map { Int(Double($0) * 0.50) }
            guard let best = [titleScore, kwScore, subScore].compactMap({ $0 }).max() else {
                continue
            }
            results.append(CommandPaletteResult(
                id: c.id,
                title: c.title,
                subtitle: c.subtitle,
                iconName: c.iconName,
                shortcutHint: c.shortcutHint,
                target: c.target,
                category: c.category,
                score: best + c.baseBoost
            ))
        }

        results.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.category != rhs.category { return lhs.category < rhs.category }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
        if results.count > limit {
            results.removeSubrange(limit...)
        }
        return results
    }

    static func defaultActions(hasOpenDocument: Bool, isPadPlatform: Bool) -> [CommandPaletteCandidate] {
        var actions: [CommandPaletteCandidate] = [
            CommandPaletteCandidate(
                id: "act:new-ruled",
                title: "New Ruled Notebook",
                subtitle: "Create a lined notebook in your vault",
                iconName: "doc.badge.plus",
                shortcutHint: isPadPlatform ? "" : "Cmd+N",
                target: .newRuledNotebook,
                category: .action,
                keywords: "new notebook lined ruled create",
                baseBoost: 45
            ),
            CommandPaletteCandidate(
                id: "act:new-hobo",
                title: "New Hobonichi Journal",
                subtitle: "Create a 12-week planner spread",
                iconName: "calendar.badge.plus",
                shortcutHint: "",
                target: .newHobonichiJournal,
                category: .action,
                keywords: "new hobonichi weeks journal planner diary create",
                baseBoost: 40
            ),
            CommandPaletteCandidate(
                id: "act:quick-capture",
                title: "Quick Capture to Today's Journal",
                subtitle: "Append a line-snapped note to today's Hobonichi week",
                iconName: "square.and.pencil",
                shortcutHint: "Cmd+Shift+J",
                target: .quickCapture,
                category: .action,
                keywords: "quick capture journal daily today hobonichi memo note",
                baseBoost: 48
            ),
            CommandPaletteCandidate(
                id: "act:sync",
                title: "Sync Now",
                subtitle: "Sync annotations & vault with Google Drive",
                iconName: "arrow.triangle.2.circlepath",
                shortcutHint: isPadPlatform ? "" : "Cmd+Shift+S",
                target: .syncNow,
                category: .action,
                keywords: "google drive sync upload download refresh",
                baseBoost: 35
            )
        ]

        if hasOpenDocument {
            actions.append(contentsOf: [
                CommandPaletteCandidate(
                    id: "act:bookmark",
                    title: "Toggle Bookmark",
                    subtitle: "Bookmark or unbookmark the current page",
                    iconName: "bookmark",
                    shortcutHint: "Cmd+D",
                    target: .toggleBookmark,
                    category: .action,
                    keywords: "bookmark star pin page",
                    baseBoost: 55
                ),
                CommandPaletteCandidate(
                    id: "act:fit-width",
                    title: "Fit to Width",
                    subtitle: "Reset zoom to fit the viewport width",
                    iconName: "arrow.left.and.right.square",
                    shortcutHint: "Cmd+0",
                    target: .fitToWidth,
                    category: .action,
                    keywords: "zoom reset fit width window",
                    baseBoost: 50
                ),
                CommandPaletteCandidate(
                    id: "act:tool-read",
                    title: "Switch to Read / Hand Tool",
                    subtitle: "Scroll, select text, and navigate",
                    iconName: "hand.raised",
                    shortcutHint: "1 / R",
                    target: .switchTool("read"),
                    category: .action,
                    keywords: "tool read hand scroll select",
                    baseBoost: 30
                ),
                CommandPaletteCandidate(
                    id: "act:tool-pen",
                    title: "Switch to Pen Tool",
                    subtitle: "Draw ink strokes",
                    iconName: "pencil.tip",
                    shortcutHint: "2 / P",
                    target: .switchTool("pen"),
                    category: .action,
                    keywords: "tool pen draw write ink",
                    baseBoost: 30
                ),
                CommandPaletteCandidate(
                    id: "act:tool-hl",
                    title: "Switch to Highlighter Tool",
                    subtitle: "Highlight text and regions",
                    iconName: "highlighter",
                    shortcutHint: "3 / H",
                    target: .switchTool("highlight"),
                    category: .action,
                    keywords: "tool highlighter mark yellow",
                    baseBoost: 30
                ),
                CommandPaletteCandidate(
                    id: "act:tool-eraser",
                    title: "Switch to Eraser Tool",
                    subtitle: "Erase strokes or highlights",
                    iconName: "eraser",
                    shortcutHint: "4 / E",
                    target: .switchTool("eraser"),
                    category: .action,
                    keywords: "tool eraser delete remove",
                    baseBoost: 28
                ),
                CommandPaletteCandidate(
                    id: "act:tool-text",
                    title: "Switch to Text Tool",
                    subtitle: "Insert or edit line-snapped text boxes",
                    iconName: "textbox",
                    shortcutHint: "5 / T",
                    target: .switchTool("text"),
                    category: .action,
                    keywords: "tool text type note box",
                    baseBoost: 32
                ),
                CommandPaletteCandidate(
                    id: "act:tool-tape",
                    title: "Switch to Study Tape Tool",
                    subtitle: "Drag occlusion strips over answers to self-quiz",
                    iconName: "rectangle.fill.on.rectangle.fill",
                    shortcutHint: "Shift+S",
                    target: .switchTool("tape"),
                    category: .action,
                    keywords: "study tape quiz occlude mask cover recall",
                    baseBoost: 36
                ),
                CommandPaletteCandidate(
                    id: "act:ext-margin",
                    title: "Toggle Extended Right Margin",
                    subtitle: "Add or hide a +40% lined/grid note margin beside the page",
                    iconName: "sidebar.right",
                    shortcutHint: "",
                    target: .toggleExtendedMargin,
                    category: .action,
                    keywords: "extended right margin cornell notes width expand",
                    baseBoost: 34
                ),
                CommandPaletteCandidate(
                    id: "act:tape-reveal",
                    title: "Reveal All Study Tape",
                    subtitle: "Peek all occlusion strips on the current page",
                    iconName: "eye",
                    shortcutHint: "",
                    target: .revealAllTape,
                    category: .action,
                    keywords: "study tape reveal show peek all",
                    baseBoost: 31
                ),
                CommandPaletteCandidate(
                    id: "act:tape-cover",
                    title: "Cover All Study Tape",
                    subtitle: "Hide answers under all strips on the current page",
                    iconName: "eye.slash",
                    shortcutHint: "",
                    target: .coverAllTape,
                    category: .action,
                    keywords: "study tape cover hide mask all quiz",
                    baseBoost: 30
                ),
                CommandPaletteCandidate(
                    id: "act:pin-page",
                    title: "Pin / Unpin Current Page",
                    subtitle: "Add or remove this page from the quick reference bar",
                    iconName: "pin",
                    shortcutHint: "",
                    target: .togglePinPage,
                    category: .action,
                    keywords: "pin reference formula table sheet bookmark",
                    baseBoost: 33
                ),
                CommandPaletteCandidate(
                    id: "act:layers",
                    title: "Manage Layers",
                    subtitle: "Add, rename, or toggle annotation layers",
                    iconName: "square.3.layers.3d",
                    shortcutHint: "",
                    target: .manageLayers,
                    category: .action,
                    keywords: "layers annotations hide show toggle organize",
                    baseBoost: 32
                ),
                CommandPaletteCandidate(
                    id: "act:paste-image",
                    title: "Paste Image onto Page",
                    subtitle: "Insert clipboard image onto the current page",
                    iconName: "photo.on.rectangle.angled",
                    shortcutHint: "Cmd+V",
                    target: .pasteImage,
                    category: .action,
                    keywords: "paste image screenshot photo insert figure",
                    baseBoost: 35
                ),
                CommandPaletteCandidate(
                    id: "act:add-link",
                    title: "Add Page Link…",
                    subtitle: "Drop a clickable link pill to another page or book",
                    iconName: "link.badge.plus",
                    shortcutHint: "",
                    target: .addPageLink,
                    category: .action,
                    keywords: "link deep jump cross reference page book",
                    baseBoost: 34
                ),
                CommandPaletteCandidate(
                    id: "act:excerpt",
                    title: "Pin Excerpt Card from Current Page",
                    subtitle: "Float a static snapshot of this page in the corner while reading elsewhere",
                    iconName: "rectangle.inset.topright.filled",
                    shortcutHint: "",
                    target: .pinExcerptCard,
                    category: .action,
                    keywords: "excerpt peek pin card snapshot figure formula reference",
                    baseBoost: 34
                ),
                CommandPaletteCandidate(
                    id: "act:jump-back",
                    title: "Jump Back",
                    subtitle: "Return to the previous page before following a link",
                    iconName: "arrow.uturn.backward",
                    shortcutHint: "Cmd+[",
                    target: .jumpBack,
                    category: .action,
                    keywords: "back jump return history previous link",
                    baseBoost: 31
                ),
                CommandPaletteCandidate(
                    id: "act:split-open",
                    title: "Open in Split View",
                    subtitle: "View two books or two pages of the same book side-by-side",
                    iconName: "rectangle.split.2x1",
                    shortcutHint: "Cmd+\\",
                    target: .toggleSplitView,
                    category: .action,
                    keywords: "split view side by side dual pane second book compare",
                    baseBoost: 37
                ),
                CommandPaletteCandidate(
                    id: "act:split-swap",
                    title: "Swap Split Panes",
                    subtitle: "Exchange the left and right Split View panes",
                    iconName: "arrow.left.arrow.right",
                    shortcutHint: isPadPlatform ? "" : "Cmd+Opt+\\",
                    target: .swapSplitPanes,
                    category: .action,
                    keywords: "swap split panes switch left right",
                    baseBoost: 29
                ),
                CommandPaletteCandidate(
                    id: "act:split-close",
                    title: "Close Split View",
                    subtitle: "Hibernate and release the secondary Split View pane",
                    iconName: "rectangle",
                    shortcutHint: "Cmd+\\",
                    target: .closeSplitView,
                    category: .action,
                    keywords: "close exit single pane split view",
                    baseBoost: 27
                )
            ])
            if !isPadPlatform {
                actions.append(CommandPaletteCandidate(
                    id: "act:overview",
                    title: "Page Overview & Management",
                    subtitle: "Thumbnails, insert/duplicate/hide pages, annotated filter",
                    iconName: "square.grid.2x2",
                    shortcutHint: "Cmd+Shift+G",
                    target: .openPageOverview,
                    category: .action,
                    keywords: "overview thumbnails pages insert duplicate delete hide manage",
                    baseBoost: 38
                ))
            }
            if isPadPlatform {
                actions.append(CommandPaletteCandidate(
                    id: "act:tool-laser",
                    title: "Switch to Laser Pointer",
                    subtitle: "Temporary pointer trail for presenting",
                    iconName: "scope",
                    shortcutHint: "6 / L",
                    target: .switchTool("laser"),
                    category: .action,
                    keywords: "tool laser pointer present",
                    baseBoost: 25
                ))
            }
        }
        return actions
    }

    static func noteCandidates(from hits: [NoteSearchHit]) -> [CommandPaletteCandidate] {
        hits.map { hit in
            CommandPaletteCandidate(
                id: "docnote:\(hit.id)",
                title: hit.title,
                subtitle: hit.snippet,
                iconName: hit.kind == .tag ? "tag" : "bookmark.fill",
                shortcutHint: "P.\(hit.pageNumber)",
                target: .goToPage(hit.pageNumber),
                category: .book,
                keywords: "\(hit.title) \(hit.snippet) \(hit.badge)",
                baseBoost: hit.score
            )
        }
    }
}
