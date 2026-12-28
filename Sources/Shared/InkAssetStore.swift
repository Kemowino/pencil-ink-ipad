import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Thread-safe, memory-bounded store for pasted/cropped images kept alongside a PDF in
/// `<Book>.pdf.ink.assets/<id>.(jpg|png)`. Uses zero live blurs, zero timers, and caps decoded
/// longest edge to 1600px so RAM and Drive sync stay lightweight.
final class InkAssetStore {
    static let shared = InkAssetStore()
    static let maxLongestSide: CGFloat = 1600.0
    static let memoryCacheCostLimit: Int = 64 * 1024 * 1024

    private let cache = NSCache<NSString, CGImage>()
    private let ioLock = NSLock()

    private init() {
        cache.totalCostLimit = Self.memoryCacheCostLimit
        cache.countLimit = 96
    }

    static func assetsDirURL(for pdfURL: URL) -> URL {
        URL(fileURLWithPath: pdfURL.path + ".ink.assets", isDirectory: true)
    }

    static func assetFilename(id: String, ext: String) -> String {
        let cleanExt = (ext.lowercased() == "png") ? "png" : "jpg"
        return "\(id).\(cleanExt)"
    }

    static func driveAssetName(for item: InkImageItem) -> String {
        "img.\(item.assetFilename)"
    }

    private func cacheKey(pdfURL: URL, id: String, ext: String) -> NSString {
        "\(pdfURL.standardizedFileURL.path)#\(Self.assetFilename(id: id, ext: ext))" as NSString
    }

    static func hasNonOpaqueAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .premultipliedFirst, .premultipliedLast, .first, .last, .alphaOnly:
            return true
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        @unknown default:
            return false
        }
    }

    static func downscaleIfNeeded(_ image: CGImage, maxLongestSide: CGFloat = maxLongestSide) -> CGImage {
        let w = CGFloat(image.width)
        let h = CGFloat(image.height)
        let longest = max(w, h)
        guard longest > maxLongestSide, longest > 0 else { return image }
        let ratio = maxLongestSide / longest
        let nw = max(1, Int((w * ratio).rounded()))
        let nh = max(1, Int((h * ratio).rounded()))
        let hasAlpha = hasNonOpaqueAlpha(image)
        let bitmapInfo: CGBitmapInfo = hasAlpha
            ? CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
            : CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: nw,
            height: nh,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            return image
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: nw, height: nh))
        return ctx.makeImage() ?? image
    }

    static func encodeImage(_ image: CGImage, jpegQuality: CGFloat = 0.82) -> (data: Data, ext: String)? {
        let scaled = downscaleIfNeeded(image)
        let usePNG = hasNonOpaqueAlpha(scaled)
        let ext = usePNG ? "png" : "jpg"
        let utType = usePNG ? UTType.png.identifier : UTType.jpeg.identifier
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, utType as CFString, 1, nil) else {
            return nil
        }
        let props: CFDictionary? = usePNG ? nil : ([kCGImageDestinationLossyCompressionQuality: jpegQuality] as CFDictionary)
        CGImageDestinationAddImage(dest, scaled, props)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return (out as Data, ext)
    }

    @discardableResult
    func saveImage(
        _ rawImage: CGImage,
        for pdfURL: URL,
        id: String = "img-\(InkStroke.newID())"
    ) throws -> (id: String, ext: String, pixelSize: CGSize) {
        let scaled = Self.downscaleIfNeeded(rawImage)
        guard let encoded = Self.encodeImage(scaled) else {
            throw NSError(domain: "InkAssetStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode image."])
        }
        let dir = Self.assetsDirURL(for: pdfURL)
        let fileURL = dir.appendingPathComponent(Self.assetFilename(id: id, ext: encoded.ext), isDirectory: false)
        ioLock.lock()
        defer { ioLock.unlock() }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try encoded.data.write(to: fileURL, options: .atomic)
        let cost = max(1, scaled.width * scaled.height * 4)
        cache.setObject(scaled, forKey: cacheKey(pdfURL: pdfURL, id: id, ext: encoded.ext), cost: cost)
        return (id, encoded.ext, CGSize(width: scaled.width, height: scaled.height))
    }

    func loadImage(id: String, ext: String?, for pdfURL: URL) -> CGImage? {
        let primaryExt = (ext?.lowercased() == "png") ? "png" : "jpg"
        let k = cacheKey(pdfURL: pdfURL, id: id, ext: primaryExt)
        if let hit = cache.object(forKey: k) {
            return hit
        }
        let dir = Self.assetsDirURL(for: pdfURL)
        let candidates: [String] = (ext == nil) ? ["jpg", "png"] : [primaryExt, primaryExt == "jpg" ? "png" : "jpg"]
        for cExt in candidates {
            let fileURL = dir.appendingPathComponent(Self.assetFilename(id: id, ext: cExt), isDirectory: false)
            guard FileManager.default.fileExists(atPath: fileURL.path),
                  let src = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
                continue
            }
            let cost = max(1, img.width * img.height * 4)
            cache.setObject(img, forKey: cacheKey(pdfURL: pdfURL, id: id, ext: cExt), cost: cost)
            return img
        }
        return nil
    }

    func assetFileURL(id: String, ext: String, for pdfURL: URL) -> URL {
        Self.assetsDirURL(for: pdfURL).appendingPathComponent(Self.assetFilename(id: id, ext: ext), isDirectory: false)
    }

    func loadRawData(id: String, ext: String, for pdfURL: URL) -> Data? {
        let url = assetFileURL(id: id, ext: ext, for: pdfURL)
        return try? Data(contentsOf: url)
    }

    func saveRawData(_ data: Data, id: String, ext: String, for pdfURL: URL) throws {
        let dir = Self.assetsDirURL(for: pdfURL)
        let url = dir.appendingPathComponent(Self.assetFilename(id: id, ext: ext), isDirectory: false)
        ioLock.lock()
        defer { ioLock.unlock() }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        cache.removeObject(forKey: cacheKey(pdfURL: pdfURL, id: id, ext: ext))
    }

    func removeAsset(id: String, ext: String?, for pdfURL: URL) {
        let dir = Self.assetsDirURL(for: pdfURL)
        let exts = (ext != nil) ? [ext!, (ext == "png" ? "jpg" : "png")] : ["jpg", "png"]
        ioLock.lock()
        defer { ioLock.unlock() }
        for e in exts {
            cache.removeObject(forKey: cacheKey(pdfURL: pdfURL, id: id, ext: e))
            let url = dir.appendingPathComponent(Self.assetFilename(id: id, ext: e), isDirectory: false)
            if FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    func clearMemoryCache() {
        cache.removeAllObjects()
    }

    // MARK: - Cross-Platform CoreGraphics Drawing (Top-Down Page Coordinates)

    /// Renders `InkImageItem`s inside an already-flipped top-down page-point CGContext.
    /// Zero blurs, zero offscreen shadows.
    func drawImages(
        _ images: [InkImageItem],
        pdfURL: URL,
        in ctx: CGContext,
        clipRect: CGRect? = nil,
        selectedID: String? = nil,
        isCropping: Bool = false
    ) {
        guard !images.isEmpty else { return }
        for item in images {
            let r = item.rect()
            if let clip = clipRect, !r.insetBy(dx: -12, dy: -12).intersects(clip) {
                continue
            }
            if let cg = loadImage(id: item.id, ext: item.ext, for: pdfURL) {
                let toDraw: CGImage
                if let crop = item.normalizedCropRect() {
                    let px = max(0, min(CGFloat(cg.width - 1), crop.minX * CGFloat(cg.width)))
                    let py = max(0, min(CGFloat(cg.height - 1), crop.minY * CGFloat(cg.height)))
                    let pw = max(1, min(CGFloat(cg.width) - px, crop.width * CGFloat(cg.width)))
                    let ph = max(1, min(CGFloat(cg.height) - py, crop.height * CGFloat(cg.height)))
                    toDraw = cg.cropping(to: CGRect(x: px, y: py, width: pw, height: ph)) ?? cg
                } else {
                    toDraw = cg
                }
                ctx.saveGState()
                ctx.interpolationQuality = .high
                ctx.translateBy(x: r.minX, y: r.maxY)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(toDraw, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))
                ctx.restoreGState()
            } else {
                // Lightweight placeholder when asset is still downloading from Drive
                ctx.saveGState()
                ctx.setFillColor(PlatformColor(red: 0.93, green: 0.93, blue: 0.95, alpha: 1.0).cgColor)
                ctx.fill(r)
                ctx.setStrokeColor(PlatformColor(red: 0.65, green: 0.65, blue: 0.70, alpha: 0.8).cgColor)
                ctx.setLineWidth(1.0)
                ctx.setLineDash(phase: 0, lengths: [4, 3])
                ctx.stroke(r)
                ctx.restoreGState()
            }

            if item.id == selectedID {
                Self.drawSelectionChrome(for: r, isCropping: isCropping, in: ctx)
            }
        }
    }

    static func drawSelectionChrome(for r: CGRect, isCropping: Bool, in ctx: CGContext) {
        ctx.saveGState()
        let borderColor = isCropping
            ? PlatformColor(red: 0.90, green: 0.50, blue: 0.10, alpha: 1.0)
            : PlatformColor(red: 0.15, green: 0.48, blue: 0.95, alpha: 1.0)
        ctx.setStrokeColor(borderColor.cgColor)
        ctx.setLineWidth(isCropping ? 2.0 : 1.5)
        if isCropping {
            ctx.setLineDash(phase: 0, lengths: [5.0, 3.0])
        }
        ctx.stroke(r)
        ctx.setLineDash(phase: 0, lengths: [])

        let hs: CGFloat = isCropping ? 9.0 : 8.0
        let corners = [
            CGPoint(x: r.minX, y: r.minY),
            CGPoint(x: r.maxX, y: r.minY),
            CGPoint(x: r.maxX, y: r.maxY),
            CGPoint(x: r.minX, y: r.maxY)
        ]
        for pt in corners {
            let hr = CGRect(x: pt.x - hs * 0.5, y: pt.y - hs * 0.5, width: hs, height: hs)
            ctx.setFillColor(PlatformColor.white.cgColor)
            ctx.fill(hr)
            ctx.setStrokeColor(borderColor.cgColor)
            ctx.setLineWidth(1.4)
            ctx.stroke(hr)
        }
        if isCropping {
            // Mid-edge crop handles
            let edges = [
                CGPoint(x: r.midX, y: r.minY),
                CGPoint(x: r.midX, y: r.maxY),
                CGPoint(x: r.minX, y: r.midY),
                CGPoint(x: r.maxX, y: r.midY)
            ]
            for pt in edges {
                let hr = CGRect(x: pt.x - 4.0, y: pt.y - 4.0, width: 8.0, height: 8.0)
                ctx.setFillColor(borderColor.cgColor)
                ctx.fill(hr)
            }
        }
        ctx.restoreGState()
    }
}
