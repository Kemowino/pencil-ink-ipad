import Foundation

/// Crash-safe, append-only Write-Ahead Delta Ink Journal (`<Book>.pdf.ink.wal`).
///
/// During rapid writing or typing, small delta lines (~150–400 bytes) are appended instead of
/// re-encoding and rewriting multi-MB `.ink.json` files every 0.5 seconds.
/// - `InkDocument.load(for:)` replays valid lines in order (gracefully ignoring any truncated
///   trailing line after an abrupt crash or power loss).
/// - `InkDocument.save(for:)` atomically writes the compacted `.ink.json` and deletes `.ink.wal`.
enum InkWALStore {
    struct Entry: Codable, Equatable {
        let op: String
        let t: Int64
        var pageKey: String? = nil
        var targetID: String? = nil
        var stroke: InkStroke? = nil
        var textBox: InkTextBox? = nil
        var tape: StudyTapeItem? = nil
        var image: InkImageItem? = nil
        var link: PageDeepLink? = nil
        var layer: AnnotationLayer? = nil
        var mark: PageMark? = nil
        var extendedMargin: ExtendedMarginSpec? = nil

        init(
            op: String,
            t: Int64,
            pageKey: String? = nil,
            targetID: String? = nil,
            stroke: InkStroke? = nil,
            textBox: InkTextBox? = nil,
            tape: StudyTapeItem? = nil,
            image: InkImageItem? = nil,
            link: PageDeepLink? = nil,
            layer: AnnotationLayer? = nil,
            mark: PageMark? = nil,
            extendedMargin: ExtendedMarginSpec? = nil
        ) {
            self.op = op
            self.t = t
            self.pageKey = pageKey
            self.targetID = targetID
            self.stroke = stroke
            self.textBox = textBox
            self.tape = tape
            self.image = image
            self.link = link
            self.layer = layer
            self.mark = mark
            self.extendedMargin = extendedMargin
        }
    }

    private static let ioLock = NSLock()

    static func walURL(for pdfURL: URL) -> URL {
        URL(fileURLWithPath: pdfURL.path + ".ink.wal")
    }

    static func walFileSize(for pdfURL: URL) -> Int64 {
        let url = walURL(for: pdfURL)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let sz = (attrs[.size] as? NSNumber)?.int64Value else {
            return 0
        }
        return sz
    }

    static func deleteWAL(for pdfURL: URL) {
        let url = walURL(for: pdfURL)
        ioLock.lock()
        defer { ioLock.unlock() }
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Computes minimal delta entries transforming `base` into `next`.
    /// Returns `nil` when structural fields (`blanks`, `removed`, `name`, `version`) changed so the
    /// caller performs a clean full atomic `.ink.json` compaction instead.
    static func computeDelta(from base: InkDocument, to next: InkDocument) -> [Entry]? {
        if base.version != next.version || base.blanks != next.blanks || base.removed != next.removed {
            return nil
        }
        let nowMs = max(next.updated, Int64(Date().timeIntervalSince1970 * 1000))
        var out: [Entry] = []

        // 1. Strokes per page
        let strokeKeys = Set(base.pages.keys).union(next.pages.keys)
        for key in strokeKeys {
            let oldArr = base.pages[key] ?? []
            let newArr = next.pages[key] ?? []
            if oldArr == newArr { continue }
            var oldByID: [String: InkStroke] = Dictionary(minimumCapacity: oldArr.count)
            for s in oldArr { oldByID[s.id] = s }
            var newIDs = Set<String>(minimumCapacity: newArr.count)
            for s in newArr {
                newIDs.insert(s.id)
                if let prev = oldByID[s.id] {
                    if prev != s {
                        out.append(Entry(op: "addStroke", t: max(s.t, nowMs), pageKey: key, stroke: s))
                    }
                } else {
                    out.append(Entry(op: "addStroke", t: max(s.t, nowMs), pageKey: key, stroke: s))
                }
            }
            for s in oldArr where !newIDs.contains(s.id) {
                let delT = next.deleted[s.id] ?? nowMs
                out.append(Entry(op: "delStroke", t: delT, pageKey: key, targetID: s.id))
            }
        }

        // 2. Text boxes per page
        let textKeys = Set(base.texts.keys).union(next.texts.keys)
        for key in textKeys {
            let oldArr = base.texts[key] ?? []
            let newArr = next.texts[key] ?? []
            if oldArr == newArr { continue }
            var oldByID: [String: InkTextBox] = Dictionary(minimumCapacity: oldArr.count)
            for tb in oldArr { oldByID[tb.id] = tb }
            var newIDs = Set<String>(minimumCapacity: newArr.count)
            for tb in newArr {
                newIDs.insert(tb.id)
                if oldByID[tb.id] != tb {
                    out.append(Entry(op: "putText", t: max(tb.t, nowMs), pageKey: key, textBox: tb))
                }
            }
            for tb in oldArr where !newIDs.contains(tb.id) {
                out.append(Entry(op: "delText", t: nowMs, pageKey: key, targetID: tb.id))
            }
        }

        // 3. Study tapes per page
        let tapeKeys = Set(base.tapes.keys).union(next.tapes.keys)
        for key in tapeKeys {
            let oldArr = base.tapes[key] ?? []
            let newArr = next.tapes[key] ?? []
            if oldArr == newArr { continue }
            var oldByID: [String: StudyTapeItem] = Dictionary(minimumCapacity: oldArr.count)
            for item in oldArr { oldByID[item.id] = item }
            var newIDs = Set<String>(minimumCapacity: newArr.count)
            for item in newArr {
                newIDs.insert(item.id)
                if oldByID[item.id] != item {
                    out.append(Entry(op: "putTape", t: max(item.t, nowMs), pageKey: key, tape: item))
                }
            }
            for item in oldArr where !newIDs.contains(item.id) {
                out.append(Entry(op: "delTape", t: nowMs, pageKey: key, targetID: item.id))
            }
        }

        // 4. Pasted images per page
        let imageKeys = Set(base.images.keys).union(next.images.keys)
        for key in imageKeys {
            let oldArr = base.images[key] ?? []
            let newArr = next.images[key] ?? []
            if oldArr == newArr { continue }
            var oldByID: [String: InkImageItem] = Dictionary(minimumCapacity: oldArr.count)
            for item in oldArr { oldByID[item.id] = item }
            var newIDs = Set<String>(minimumCapacity: newArr.count)
            for item in newArr {
                newIDs.insert(item.id)
                if oldByID[item.id] != item {
                    out.append(Entry(op: "putImage", t: max(item.t, nowMs), pageKey: key, image: item))
                }
            }
            for item in oldArr where !newIDs.contains(item.id) {
                out.append(Entry(op: "delImage", t: nowMs, pageKey: key, targetID: item.id))
            }
        }

        // 5. Deep links per page
        let linkKeys = Set(base.links.keys).union(next.links.keys)
        for key in linkKeys {
            let oldArr = base.links[key] ?? []
            let newArr = next.links[key] ?? []
            if oldArr == newArr { continue }
            var oldByID: [String: PageDeepLink] = Dictionary(minimumCapacity: oldArr.count)
            for item in oldArr { oldByID[item.id] = item }
            var newIDs = Set<String>(minimumCapacity: newArr.count)
            for item in newArr {
                newIDs.insert(item.id)
                if oldByID[item.id] != item {
                    out.append(Entry(op: "putLink", t: max(item.t, nowMs), pageKey: key, link: item))
                }
            }
            for item in oldArr where !newIDs.contains(item.id) {
                out.append(Entry(op: "delLink", t: nowMs, pageKey: key, targetID: item.id))
            }
        }

        // 6. Annotation layers
        if base.layers != next.layers {
            var oldByID: [String: AnnotationLayer] = Dictionary(minimumCapacity: base.layers.count)
            for l in base.layers { oldByID[l.id] = l }
            var newIDs = Set<String>(minimumCapacity: next.layers.count)
            for l in next.layers {
                newIDs.insert(l.id)
                if oldByID[l.id] != l {
                    out.append(Entry(op: "setLayer", t: max(l.t, nowMs), layer: l))
                }
            }
            for l in base.layers where !newIDs.contains(l.id) {
                out.append(Entry(op: "delLayer", t: nowMs, targetID: l.id))
            }
        }

        // 7. Bookmarks, pinned pages, extended margins
        if base.bookmarks != next.bookmarks {
            for key in Set(base.bookmarks.keys).union(next.bookmarks.keys) where base.bookmarks[key] != next.bookmarks[key] {
                if let mark = next.bookmarks[key] {
                    out.append(Entry(op: "setBookmark", t: max(mark.t, nowMs), pageKey: key, mark: mark))
                } else {
                    out.append(Entry(op: "delBookmark", t: nowMs, pageKey: key))
                }
            }
        }
        if base.pinnedPages != next.pinnedPages {
            for key in Set(base.pinnedPages.keys).union(next.pinnedPages.keys) where base.pinnedPages[key] != next.pinnedPages[key] {
                if let mark = next.pinnedPages[key] {
                    out.append(Entry(op: "setPinned", t: max(mark.t, nowMs), pageKey: key, mark: mark))
                } else {
                    out.append(Entry(op: "delPinned", t: nowMs, pageKey: key))
                }
            }
        }
        if base.extendedMargins != next.extendedMargins {
            for key in Set(base.extendedMargins.keys).union(next.extendedMargins.keys) where base.extendedMargins[key] != next.extendedMargins[key] {
                let spec = next.extendedMargins[key]
                out.append(Entry(op: "setExtMargin", t: max(spec?.t ?? nowMs, nowMs), pageKey: key, extendedMargin: spec))
            }
        }

        return out
    }

    static func append(_ entries: [Entry], for pdfURL: URL) throws {
        guard !entries.isEmpty else { return }
        let encoder = JSONEncoder()
        var payload = Data()
        payload.reserveCapacity(entries.count * 220)
        for entry in entries {
            let line = try encoder.encode(entry)
            payload.append(line)
            payload.append(0x0A) // '\n'
        }

        let url = walURL(for: pdfURL)
        ioLock.lock()
        defer { ioLock.unlock() }
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try payload.write(to: url, options: .atomic)
            return
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: payload)
    }

    /// Replays all valid JSON-line WAL entries cleanly onto `doc` in append order.
    /// Any truncated or corrupted line (e.g., mid-write crash) is safely ignored.
    @discardableResult
    static func replay(into doc: inout InkDocument, for pdfURL: URL) -> Int {
        let url = walURL(for: pdfURL)
        guard FileManager.default.fileExists(atPath: url.path) else { return 0 }
        ioLock.lock()
        let raw = try? Data(contentsOf: url)
        ioLock.unlock()
        guard let raw, !raw.isEmpty else { return 0 }

        let decoder = JSONDecoder()
        var applied = 0
        for line in raw.split(separator: 0x0A, omittingEmptySubsequences: true) {
            guard let entry = try? decoder.decode(Entry.self, from: Data(line)) else { continue }
            apply(entry, to: &doc)
            if entry.t > doc.updated { doc.updated = entry.t }
            applied += 1
        }
        return applied
    }

    private static func apply(_ entry: Entry, to doc: inout InkDocument) {
        switch entry.op {
        case "addStroke":
            guard let key = entry.pageKey, let s = entry.stroke else { return }
            var list = doc.pages[key] ?? []
            if let idx = list.firstIndex(where: { $0.id == s.id }) {
                list[idx] = s
            } else {
                list.append(s)
            }
            doc.pages[key] = list
            doc.deleted.removeValue(forKey: s.id)

        case "delStroke":
            guard let key = entry.pageKey, let targetID = entry.targetID else { return }
            if var list = doc.pages[key] {
                list.removeAll { $0.id == targetID }
                if list.isEmpty { doc.pages.removeValue(forKey: key) } else { doc.pages[key] = list }
            }
            doc.deleted[targetID] = max(doc.deleted[targetID] ?? 0, entry.t)

        case "putText":
            guard let key = entry.pageKey, let tb = entry.textBox else { return }
            var list = doc.texts[key] ?? []
            if let idx = list.firstIndex(where: { $0.id == tb.id }) {
                list[idx] = tb
            } else {
                list.append(tb)
            }
            doc.texts[key] = list

        case "delText":
            guard let key = entry.pageKey, let targetID = entry.targetID else { return }
            if var list = doc.texts[key] {
                list.removeAll { $0.id == targetID }
                if list.isEmpty { doc.texts.removeValue(forKey: key) } else { doc.texts[key] = list }
            }

        case "putTape":
            guard let key = entry.pageKey, let item = entry.tape else { return }
            var list = doc.tapes[key] ?? []
            if let idx = list.firstIndex(where: { $0.id == item.id }) {
                list[idx] = item
            } else {
                list.append(item)
            }
            doc.tapes[key] = list

        case "delTape":
            guard let key = entry.pageKey, let targetID = entry.targetID else { return }
            if var list = doc.tapes[key] {
                list.removeAll { $0.id == targetID }
                if list.isEmpty { doc.tapes.removeValue(forKey: key) } else { doc.tapes[key] = list }
            }

        case "putImage":
            guard let key = entry.pageKey, let item = entry.image else { return }
            var list = doc.images[key] ?? []
            if let idx = list.firstIndex(where: { $0.id == item.id }) {
                list[idx] = item
            } else {
                list.append(item)
            }
            doc.images[key] = list

        case "delImage":
            guard let key = entry.pageKey, let targetID = entry.targetID else { return }
            if var list = doc.images[key] {
                list.removeAll { $0.id == targetID }
                if list.isEmpty { doc.images.removeValue(forKey: key) } else { doc.images[key] = list }
            }

        case "putLink":
            guard let key = entry.pageKey, let item = entry.link else { return }
            var list = doc.links[key] ?? []
            if let idx = list.firstIndex(where: { $0.id == item.id }) {
                list[idx] = item
            } else {
                list.append(item)
            }
            doc.links[key] = list

        case "delLink":
            guard let key = entry.pageKey, let targetID = entry.targetID else { return }
            if var list = doc.links[key] {
                list.removeAll { $0.id == targetID }
                if list.isEmpty { doc.links.removeValue(forKey: key) } else { doc.links[key] = list }
            }

        case "setLayer":
            guard let layer = entry.layer else { return }
            if let idx = doc.layers.firstIndex(where: { $0.id == layer.id }) {
                doc.layers[idx] = layer
            } else {
                doc.layers.append(layer)
            }

        case "delLayer":
            guard let targetID = entry.targetID else { return }
            doc.layers.removeAll { $0.id == targetID }

        case "setBookmark":
            guard let key = entry.pageKey, let mark = entry.mark else { return }
            doc.bookmarks[key] = mark

        case "delBookmark":
            guard let key = entry.pageKey else { return }
            doc.bookmarks.removeValue(forKey: key)

        case "setPinned":
            guard let key = entry.pageKey, let mark = entry.mark else { return }
            doc.pinnedPages[key] = mark

        case "delPinned":
            guard let key = entry.pageKey else { return }
            doc.pinnedPages.removeValue(forKey: key)

        case "setExtMargin":
            guard let key = entry.pageKey else { return }
            if let spec = entry.extendedMargin {
                doc.extendedMargins[key] = spec
            } else {
                doc.extendedMargins.removeValue(forKey: key)
            }

        default:
            break
        }
    }
}
