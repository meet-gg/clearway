import SwiftUI
import ClearwayCore

/// `Clearway --selftest <dir>`: opens every page offscreen, lets it load, saves a screenshot
/// of each to <dir>, and exits 0 only if every page rendered real content. A crash fails it too.
/// Used by scripts/qa.sh and CI. Read-only: pages only scan, nothing is removed.
@MainActor
enum SelfTest {
    static var outputDir: URL? {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--selftest"), i + 1 < a.count else { return nil }
        return URL(fileURLWithPath: a[i + 1])
    }

    static func run(_ dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Keep the normal window out of the way; render into an offscreen one.
        NSApp.windows.forEach { $0.orderOut(nil) }
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1100, height: 760),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        var results: [(String, Bool, String)] = []

        func snap(_ name: String, _ view: AnyView, wait: Double) async {
            let t = Date()
            let host = NSHostingView(rootView: view.environmentObject(AppState.shared)
                .frame(width: 1100, height: 760).background(Color(nsColor: .windowBackgroundColor)))
            host.frame = NSRect(x: 0, y: 0, width: 1100, height: 760)
            window.contentView = host
            window.orderFrontRegardless()
            // Wait until the page stops changing (loaders and shimmer animate; finished pages don't).
            var rep: NSBitmapImageRep?
            var last = -1, stable = 0
            try? await Task.sleep(for: .seconds(wait))
            while Date().timeIntervalSince(t) < 25 {
                host.layoutSubtreeIfNeeded()
                // Right after launch the view may not have a backing store yet: try again shortly.
                guard let r = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                    try? await Task.sleep(for: .milliseconds(500)); continue
                }
                host.cacheDisplay(in: host.bounds, to: r)
                rep = r
                let sig = signature(r)
                stable = sig == last ? stable + 1 : 0
                last = sig
                if stable >= 2 { break }
                try? await Task.sleep(for: .milliseconds(700))
            }
            guard let rep else { results.append((name, false, "no bitmap")); return }
            let colors = distinctColors(rep)
            try? rep.representation(using: NSBitmapImageRep.FileType.png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png"))
            // A page that rendered nothing is one or two flat colours.
            let ok = colors >= 12
            results.append((name, ok, String(format: "%d colours, %.1fs", colors, Date().timeIntervalSince(t))))
        }

        await snap("setup", AnyView(SetupView()), wait: 1)
        for tool in Tool.allCases {
            AppState.shared.selection = tool
            await snap(tool.rawValue, tool.view, wait: 1.5)
        }

        var report = ""
        for (name, ok, info) in results { report += "\(ok ? "PASS" : "FAIL") \(name) (\(info))\n" }
        let failed = results.filter { !$0.1 }.count
        report += failed == 0 ? "\nAll \(results.count) pages rendered.\n" : "\n\(failed) page(s) failed.\n"
        try? report.write(to: dir.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        print(report)
        exit(failed == 0 ? 0 : 1)
    }

    /// Cheap fingerprint of the rendered page.
    static func signature(_ rep: NSBitmapImageRep) -> Int {
        var h = Hasher()
        let step = max(6, rep.pixelsWide / 90)
        for y in stride(from: 0, to: rep.pixelsHigh, by: step) {
            for x in stride(from: 0, to: rep.pixelsWide, by: step) {
                if let c = rep.colorAt(x: x, y: y) { h.combine(Int(c.redComponent * 255)); h.combine(Int(c.greenComponent * 255)) }
            }
        }
        return h.finalize()
    }

    /// Distinct colours on a coarse grid (enough to tell a blank page from a real one).
    static func distinctColors(_ rep: NSBitmapImageRep) -> Int {
        var seen = Set<UInt32>()
        let step = max(4, rep.pixelsWide / 120)
        for y in stride(from: 0, to: rep.pixelsHigh, by: step) {
            for x in stride(from: 0, to: rep.pixelsWide, by: step) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let v = (UInt32(c.redComponent * 31) << 10) | (UInt32(c.greenComponent * 31) << 5) | UInt32(c.blueComponent * 31)
                seen.insert(v)
            }
        }
        return seen.count
    }
}
