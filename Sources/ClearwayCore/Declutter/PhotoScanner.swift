import Foundation
import Vision
import ImageIO

/// One image considered by Similar Photos.
public struct PhotoItem: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let size: Int64
    public let date: Date?
    public let pixels: Int
    public var file: FoundFile { FoundFile(url: url, size: size, modified: date) }
}

public struct PhotoGroup: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable { case similar, screenshots }
    public let id: String
    public let kind: Kind
    /// Best (kept) photo first for `.similar`.
    public var photos: [PhotoItem]
    public var size: Int64 { photos.reduce(0) { $0 + $1.size } }
}

public enum PhotoScanner {
    public static let extensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "gif", "webp", "bmp"]
    /// Feature-print distance under which two photos count as near-identical (revision 2 prints).
    public static let threshold: Float = 0.4
    public static let screenshotAge: TimeInterval = 30 * 86_400
    public static let maxImages = 6000

    public static var roots: [URL] {
        ["Pictures", "Desktop", "Downloads", "Documents"].map { FileSizer.home.appendingPathComponent($0) }
    }

    /// Image files in the roots (never inside photo libraries, which the walker skips).
    public static func collect(isCancelled: () -> Bool = { false }) -> [WalkedFile] {
        let files = HomeWalker.walk(roots: roots, minSize: 16 * 1024, skip: [], extensions: extensions, isCancelled: isCancelled)
        return Array(files.sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }.prefix(maxImages))
    }

    public static func pixelCount(_ url: URL) -> Int {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return 0 }
        let w = p[kCGImagePropertyPixelWidth] as? Int ?? 0, h = p[kCGImagePropertyPixelHeight] as? Int ?? 0
        return w * h
    }

    public static func isScreenshot(_ url: URL) -> Bool {
        let n = url.lastPathComponent
        if n.hasPrefix("Screenshot ") || n.hasPrefix("Screen Shot ") { return true }
        if let item = MDItemCreateWithURL(nil, url as CFURL),
           let v = MDItemCopyAttribute(item, "kMDItemIsScreenCapture" as CFString) as? Bool { return v }
        return false
    }

    public static func featurePrint(_ url: URL) -> VNFeaturePrintObservation? {
        let req = VNGenerateImageFeaturePrintRequest()
        req.revision = VNGenerateImageFeaturePrintRequestRevision2
        req.imageCropAndScaleOption = .scaleFill
        let handler = VNImageRequestHandler(url: url, options: [:])
        do { try handler.perform([req]) } catch { return nil }
        return req.results?.first as? VNFeaturePrintObservation
    }

    /// Leader clustering: each item joins the first cluster whose leader is within `threshold`.
    /// Comparing against the leader (not any member) avoids long chains of drifting shots.
    public static func cluster(count: Int, threshold: Float, distance: (Int, Int) -> Float?) -> [[Int]] {
        var clusters: [[Int]] = []
        for i in 0..<count {
            var placed = false
            for c in clusters.indices {
                if let d = distance(clusters[c][0], i), d <= threshold {
                    clusters[c].append(i); placed = true; break
                }
            }
            if !placed { clusters.append([i]) }
        }
        return clusters.filter { $0.count > 1 }
    }

    /// Kept photo first: most pixels, then biggest file, then newest.
    public static func ranked(_ photos: [PhotoItem]) -> [PhotoItem] {
        photos.sorted { a, b in
            if a.pixels != b.pixels { return a.pixels > b.pixels }
            if a.size != b.size { return a.size > b.size }
            return (a.date ?? .distantPast) > (b.date ?? .distantPast)
        }
    }

    /// Full scan: similar groups (best first) plus one group of old screenshots.
    public static func scan(progress: ((Double, String) -> Void)? = nil, isCancelled: @escaping () -> Bool = { false }) async -> [PhotoGroup] {
        progress?(0, "Finding images…")
        let files = collect(isCancelled: isCancelled)
        let now = Date()
        var screenshots: [PhotoItem] = []
        var candidates: [WalkedFile] = []
        for f in files {
            if isScreenshot(f.url) {
                let d = f.created ?? f.modified ?? now
                if now.timeIntervalSince(d) > screenshotAge {
                    screenshots.append(PhotoItem(url: f.url, size: f.allocated, date: d, pixels: 0))
                    continue
                }
            }
            candidates.append(f)
        }
        // Feature prints, a few at a time.
        var prints = [VNFeaturePrintObservation?](repeating: nil, count: candidates.count)
        var done = 0
        let width = max(2, ProcessInfo.processInfo.activeProcessorCount - 2)
        await withTaskGroup(of: (Int, VNFeaturePrintObservation?).self) { group in
            var next = 0
            func add() {
                guard next < candidates.count else { return }
                let i = next, url = candidates[i].url
                next += 1
                group.addTask { isCancelled() ? (i, nil) : (i, featurePrint(url)) }
            }
            for _ in 0..<width { add() }
            for await (i, fp) in group {
                prints[i] = fp
                done += 1
                if done % 20 == 0 { progress?(Double(done) / Double(max(1, candidates.count)) * 0.9, candidates[i].url.lastPathComponent) }
                add()
            }
        }
        if isCancelled() { return [] }
        progress?(0.92, "Comparing photos…")
        let clusters = cluster(count: candidates.count, threshold: threshold) { a, b in
            guard let pa = prints[a], let pb = prints[b] else { return nil }
            var d: Float = 0
            do { try pa.computeDistance(&d, to: pb) } catch { return nil }
            return d
        }
        var groups: [PhotoGroup] = clusters.map { idx in
            let items = idx.map { i -> PhotoItem in
                let f = candidates[i]
                return PhotoItem(url: f.url, size: f.allocated, date: f.modified, pixels: pixelCount(f.url))
            }
            let r = ranked(items)
            return PhotoGroup(id: r[0].url.path, kind: .similar, photos: r)
        }
        .sorted { $0.size > $1.size }
        if !screenshots.isEmpty {
            groups.append(PhotoGroup(id: "old-screenshots", kind: .screenshots,
                                     photos: screenshots.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }))
        }
        progress?(1, "")
        return groups
    }
}
