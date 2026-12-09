import SwiftUI
import AppKit
import ClearwayCore

/// A running app with the memory of all its processes added up.
struct HeavyApp: Identifiable {
    let id: pid_t
    let name: String
    let icon: NSImage?
    let bundleURL: URL?
    var processes: Int
    var memory: Int64

    @MainActor func quit() {
        NSRunningApplication(processIdentifier: id)?.terminate()
    }
}

/// Live system metrics shared by the Performance page and the menu bar panel.
/// Polls every 2 seconds only while at least one view is watching.
@MainActor
final class HealthMonitor: ObservableObject {
    static let shared = HealthMonitor()

    @Published private(set) var memory = MemoryBreakdown.zero
    @Published private(set) var pressure = MemoryPressure.normal
    @Published private(set) var swap = SwapUsage(total: 0, used: 0)
    @Published private(set) var cpu: Double = 0
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var temperature: Double?
    @Published private(set) var thermalLabel = Thermal.stateLabel
    @Published private(set) var apps: [HeavyApp] = []
    let chip = SystemMetrics.chipName
    let bootTime = SystemMetrics.bootTime

    static let historyLength = 60   // 60 × 2 s = 2 minutes

    private var watchers = 0
    private var timer: Timer?
    private var lastTicks: CPUTicks?
    private var busy = false

    func watch() {
        watchers += 1
        guard timer == nil else { return }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            Task { @MainActor in HealthMonitor.shared.tick() }
        }
    }

    func unwatch() {
        watchers = max(0, watchers - 1)
        if watchers == 0 { timer?.invalidate(); timer = nil }
    }

    func tick() {
        guard !busy else { return }
        busy = true
        let previous = lastTicks
        Task {
            let sample = await Task.detached(priority: .utility) { () -> (MemoryBreakdown, MemoryPressure, SwapUsage, CPUTicks?, Double?, [ProcessSample]) in
                (SystemMetrics.memory(), SystemMetrics.pressure(), SystemMetrics.swap(), CPUTicks.sample(),
                 Thermal.cpuCelsius(), ProcessMemory.all())
            }.value
            memory = sample.0
            pressure = sample.1
            swap = sample.2
            if let now = sample.3 {
                if let previous {
                    cpu = CPUTicks.usage(from: previous, to: now)
                    cpuHistory.append(cpu)
                    if cpuHistory.count > Self.historyLength { cpuHistory.removeFirst(cpuHistory.count - Self.historyLength) }
                }
                lastTicks = now
            }
            temperature = sample.4
            thermalLabel = Thermal.stateLabel
            apps = Self.group(sample.5)
            busy = false
        }
    }

    /// Groups processes under the visible app responsible for them.
    static func group(_ samples: [ProcessSample]) -> [HeavyApp] {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        var byPid: [pid_t: HeavyApp] = [:]
        var prefixes: [(String, pid_t)] = []
        for r in running {
            byPid[r.processIdentifier] = HeavyApp(id: r.processIdentifier, name: r.localizedName ?? "App", icon: r.icon,
                                                  bundleURL: r.bundleURL, processes: 0, memory: 0)
            if let p = r.bundleURL?.path { prefixes.append((p + "/", r.processIdentifier)) }
        }
        for s in samples {
            var owner: pid_t?
            if byPid[s.pid] != nil { owner = s.pid }
            else if byPid[s.responsible] != nil { owner = s.responsible }
            else if !s.path.isEmpty, let m = prefixes.first(where: { s.path.hasPrefix($0.0) }) { owner = m.1 }
            guard let owner else { continue }
            byPid[owner]?.processes += 1
            byPid[owner]?.memory += s.footprint
        }
        return byPid.values.filter { $0.memory > 0 }.sorted { $0.memory > $1.memory }
    }
}

// MARK: - Small widgets

/// Line chart of 0…1 values.
struct Sparkline: View {
    var values: [Double]
    var capacity: Int = HealthMonitor.historyLength
    var tint: Color = Theme.accent

    var body: some View {
        GeometryReader { g in
            let step = g.size.width / CGFloat(max(1, capacity - 1))
            let offset = CGFloat(capacity - values.count) * step
            let points = values.enumerated().map { i, v in
                CGPoint(x: offset + CGFloat(i) * step, y: g.size.height * (1 - CGFloat(min(1, max(0, v)))))
            }
            ZStack {
                if points.count > 1 {
                    Path { p in
                        p.move(to: CGPoint(x: points[0].x, y: g.size.height))
                        for pt in points { p.addLine(to: pt) }
                        p.addLine(to: CGPoint(x: points.last!.x, y: g.size.height))
                        p.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [tint.opacity(0.35), tint.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    Path { p in
                        p.move(to: points[0])
                        for pt in points.dropFirst() { p.addLine(to: pt) }
                    }
                    .stroke(tint, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                }
            }
        }
    }
}

struct Segment: Identifiable {
    let id = UUID()
    let label: String
    let value: Int64
    let color: Color
}

/// Horizontal bar split into coloured parts, with an optional legend.
struct SegmentedBar: View {
    var segments: [Segment]
    var total: Int64
    var height: CGFloat = 8
    var legend = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(segments) { s in
                        Rectangle().fill(s.color)
                            .frame(width: total > 0 ? max(0, g.size.width * CGFloat(Double(s.value) / Double(total)) - 2) : 0)
                    }
                    Spacer(minLength: 0)
                }
                .background(Theme.cardStrong)
                .clipShape(Capsule())
            }
            .frame(height: height)
            if legend {
                HStack(spacing: 12) {
                    ForEach(segments) { s in
                        HStack(spacing: 5) {
                            Circle().fill(s.color).frame(width: 7, height: 7)
                            Text(s.label).foregroundStyle(.secondary)
                        }
                    }
                }
                .font(.caption)
            }
        }
    }
}

enum MemoryColors {
    static let app = Theme.accent
    static let wired = Color(red: 0.55, green: 0.55, blue: 0.95)
    static let compressed = Theme.warn
    static let cached = Color.secondary.opacity(0.45)

    static func segments(_ m: MemoryBreakdown) -> [Segment] {
        [Segment(label: "Apps", value: m.app, color: app),
         Segment(label: "Wired", value: m.wired, color: wired),
         Segment(label: "Compressed", value: m.compressed, color: compressed),
         Segment(label: "Cached", value: m.cached, color: cached)]
    }
}

extension MemoryPressure {
    var tint: Color {
        switch self { case .normal: return Theme.accent; case .warning: return Theme.warn; case .critical: return Theme.danger }
    }
}

/// Icon for a startup item or app, with a generic fallback.
struct SmallAppIcon: View {
    var url: URL?
    var image: NSImage? = nil
    var size: CGFloat = 28
    var symbol = "app.dashed"

    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable() }
            else if let url, FileManager.default.fileExists(atPath: url.path) { Image(nsImage: Apps.icon(for: url)).resizable() }
            else { Image(systemName: symbol).font(.system(size: size * 0.55)).foregroundStyle(.secondary) }
        }
        .frame(width: size, height: size)
    }
}
