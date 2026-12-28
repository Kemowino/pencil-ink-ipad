import Foundation

enum NoteSearchHitKind: Int, Comparable {
    case title = 0
    case tag = 1
    case textBox = 2
    case spread = 3

    static func < (lhs: NoteSearchHitKind, rhs: NoteSearchHitKind) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

struct NoteSearchHit: Identifiable, Equatable {
    let id: String
    let slotIndex: Int
    let pageKey: String
    let pageNumber: Int
    let kind: NoteSearchHitKind
    let title: String
    let snippet: String
    let badge: String
    let score: Int

    init(
        id: String,
        slotIndex: Int,
        pageKey: String,
        pageNumber: Int,
        kind: NoteSearchHitKind,
        title: String,
        snippet: String,
        badge: String,
        score: Int
    ) {
        self.id = id
        self.slotIndex = slotIndex
        self.pageKey = pageKey
        self.pageNumber = pageNumber
        self.kind = kind
        self.title = title
        self.snippet = snippet
        self.badge = badge
        self.score = score
    }
}

/// Pure cross-platform search & metadata engine for page titles, `#tags`,
/// Hobonichi spread labels, and typed `InkTextBox` notes.
enum DocumentNoteSearch {

    static func getPageTitleAndTag(for slot: PageSlot, in doc: InkDocument) -> (title: String, tag: String) {
        if let b = slot.blank {
            let live = doc.blanks[b.id] ?? b
            let t = (live.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let tg = (live.tag ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return (t, tg)
        }
        let mark = doc.bookmarks[slot.key]
        let t = (mark?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let tg = (mark?.tag ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return (t, tg)
    }

    /// Updates a page's title and `#tag` with a fresh CRDT millisecond timestamp so
    /// Google Drive delta sync (`BlanksLogPayload` / `MarksLogPayload`) propagates cleanly.
    static func setPageTitleAndTag(
        title: String,
        tag: String,
        for slot: PageSlot,
        in doc: inout InkDocument,
        timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleOpt: String? = cleanTitle.isEmpty ? nil : cleanTitle
        let tagOpt: String? = cleanTag.isEmpty ? nil : cleanTag

        if let b = slot.blank {
            var updated = doc.blanks[b.id] ?? b
            updated.title = titleOpt
            updated.tag = tagOpt
            updated.t = timestampMs
            doc.blanks[b.id] = updated
        } else {
            var mark = doc.bookmarks[slot.key] ?? PageMark(on: true, t: timestampMs)
            // Keep existing `on` state when clearing or when editing Notes 1 / already-marked page;
            // newly named regular PDF pages set `on = true` so the bookmark/index entry syncs cleanly.
            if doc.bookmarks[slot.key] == nil && (titleOpt != nil || tagOpt != nil) {
                mark.on = true
            }
            mark.title = titleOpt
            mark.tag = tagOpt
            mark.t = timestampMs
            doc.bookmarks[slot.key] = mark
        }
        doc.updated = max(doc.updated, timestampMs)
    }

    static func search(
        query rawQuery: String,
        doc: InkDocument,
        slots: [PageSlot],
        isHobonichi: Bool,
        limit: Int = 50
    ) -> [NoteSearchHit] {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let qLower = q.lowercased()
        let isTagQuery = qLower.hasPrefix("#")
        let tagNeedle = isTagQuery ? String(qLower.dropFirst()).trimmingCharacters(in: .whitespaces) : qLower

        var hits: [NoteSearchHit] = []
        hits.reserveCapacity(min(limit, 24))

        for slot in slots {
            let pageNum = slot.index + 1
            let meta = getPageTitleAndTag(for: slot, in: doc)
            let spreadLabel = isHobonichi ? HobonichiEngine.slotLabel(for: slot, doc: doc) : "Page \(pageNum)"

            // 1. Page Title match
            if !meta.title.isEmpty, !isTagQuery {
                let tLow = meta.title.lowercased()
                if let score = matchScore(needle: qLower, haystack: tLow, base: 1000) {
                    hits.append(NoteSearchHit(
                        id: "title:\(slot.key)",
                        slotIndex: slot.index,
                        pageKey: slot.key,
                        pageNumber: pageNum,
                        kind: .title,
                        title: meta.title,
                        snippet: meta.tag.isEmpty ? spreadLabel : "\(spreadLabel) · \(meta.tag)",
                        badge: "TITLE",
                        score: score
                    ))
                }
            }

            // 2. #Tag match
            if !meta.tag.isEmpty, !tagNeedle.isEmpty {
                let tgLow = meta.tag.lowercased()
                if let score = matchScore(needle: tagNeedle, haystack: tgLow, base: isTagQuery ? 1150 : 900) {
                    let displayTitle = meta.title.isEmpty ? spreadLabel : meta.title
                    hits.append(NoteSearchHit(
                        id: "tag:\(slot.key)",
                        slotIndex: slot.index,
                        pageKey: slot.key,
                        pageNumber: pageNum,
                        kind: .tag,
                        title: displayTitle,
                        snippet: meta.tag,
                        badge: "#TAG",
                        score: score
                    ))
                }
            }

            // 3. Hobonichi spread label match (e.g. "Week 42", "Notes 3", "Oct 2026")
            if isHobonichi, !isTagQuery {
                let sLow = spreadLabel.lowercased()
                if let score = matchScore(needle: qLower, haystack: sLow, base: 650) {
                    // Avoid duplicate card when title already matched identically
                    let dupTitle = !meta.title.isEmpty && meta.title.lowercased().contains(qLower)
                    if !dupTitle {
                        hits.append(NoteSearchHit(
                            id: "spread:\(slot.key)",
                            slotIndex: slot.index,
                            pageKey: slot.key,
                            pageNumber: pageNum,
                            kind: .spread,
                            title: spreadLabel,
                            snippet: meta.tag.isEmpty ? "Journal Spread · P.\(pageNum)" : "\(meta.tag) · P.\(pageNum)",
                            badge: "SPREAD",
                            score: score
                        ))
                    }
                }
            }

            // 4. Typed InkTextBox matches (supports `#tag` inside typed notes too!)
            if let boxes = doc.texts[slot.key], !boxes.isEmpty {
                for box in boxes {
                    let text = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    let needle = isTagQuery ? qLower : qLower
                    guard let range = text.range(of: needle, options: .caseInsensitive) else { continue }
                    let snippet = makeSnippet(in: text, matchRange: range, radius: 34)
                    let baseScore = text.lowercased().hasPrefix(needle) ? 840 : 760
                    let head = meta.title.isEmpty ? spreadLabel : meta.title
                    hits.append(NoteSearchHit(
                        id: "tb:\(slot.key):\(box.id)",
                        slotIndex: slot.index,
                        pageKey: slot.key,
                        pageNumber: pageNum,
                        kind: .textBox,
                        title: head,
                        snippet: snippet,
                        badge: isTagQuery ? "#TAG" : "NOTE",
                        score: baseScore
                    ))
                }
            }
        }

        hits.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.kind != rhs.kind { return lhs.kind < rhs.kind }
            return lhs.slotIndex < rhs.slotIndex
        }
        if hits.count > limit {
            hits.removeSubrange(limit...)
        }
        return hits
    }

    /// Returns named pages, `#tagged` pages, and first-line note headings for `Cmd+K` Command Palette.
    static func namedEntries(
        doc: InkDocument,
        slots: [PageSlot],
        isHobonichi: Bool,
        limit: Int = 40
    ) -> [NoteSearchHit] {
        var out: [NoteSearchHit] = []
        out.reserveCapacity(min(limit, 32))
        for slot in slots {
            let pageNum = slot.index + 1
            let meta = getPageTitleAndTag(for: slot, in: doc)
            let spreadLabel = isHobonichi ? HobonichiEngine.slotLabel(for: slot, doc: doc) : "Page \(pageNum)"
            if !meta.title.isEmpty || !meta.tag.isEmpty {
                let title = meta.title.isEmpty ? spreadLabel : meta.title
                let snip = meta.tag.isEmpty ? "\(spreadLabel) · P.\(pageNum)" : "\(meta.tag) · P.\(pageNum)"
                out.append(NoteSearchHit(
                    id: "named:\(slot.key)",
                    slotIndex: slot.index,
                    pageKey: slot.key,
                    pageNumber: pageNum,
                    kind: meta.title.isEmpty ? .tag : .title,
                    title: title,
                    snippet: snip,
                    badge: meta.title.isEmpty ? "#TAG" : "NOTE",
                    score: meta.title.isEmpty ? 40 : 60
                ))
            }
            if out.count >= limit { break }
        }
        return out
    }

    private static func matchScore(needle: String, haystack: String, base: Int) -> Int? {
        if haystack == needle { return base + 200 }
        if haystack.hasPrefix(needle) { return base + 120 }
        if haystack.contains(needle) { return base + 40 }
        // Support multi-word tag tokens like "#study #bio"
        let words = needle.split(separator: " ")
        if words.count > 1 && words.allSatisfy({ haystack.contains($0) }) {
            return base + 20
        }
        return nil
    }

    private static func makeSnippet(in text: String, matchRange: Range<String.Index>, radius: Int) -> String {
        let collapsed = text.replacingOccurrences(of: "\n", with: " ")
        guard let range = collapsed.range(of: text[matchRange].replacingOccurrences(of: "\n", with: " "), options: .caseInsensitive) else {
            return String(collapsed.prefix(radius * 2))
        }
        let start = collapsed.index(range.lowerBound, offsetBy: -radius, limitedBy: collapsed.startIndex) ?? collapsed.startIndex
        let end = collapsed.index(range.upperBound, offsetBy: radius, limitedBy: collapsed.endIndex) ?? collapsed.endIndex
        let prefix = start > collapsed.startIndex ? "…" : ""
        let suffix = end < collapsed.endIndex ? "…" : ""
        return "\(prefix)\(collapsed[start..<end])\(suffix)"
    }
}
