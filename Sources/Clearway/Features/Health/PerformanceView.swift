import SwiftUI
import ClearwayCore

@MainActor
final class StartupItemsModel: ObservableObject {
    static let shared = StartupItemsModel()
    @Published private(set) var login: [StartupItem] = []
    @Published private(set) var background: [StartupItem] = []
    @Published private(set) var loaded = false
    private var loading = false

    func load(force: Bool = false) {
        guard !loading, force || !loaded else { return }
        loading = true
        Task {
            let r = await Task.detached(priority: .userInitiated) { StartupItems.load() }.value
            login = r.login
            background = r.background
            loaded = true
            loading = false
        }
    }
}

struct PerformanceView: View {
    @StateObject private var monitor = HealthMonitor.shared
    @StateObject private var startup = StartupItemsModel.shared
    @StateObject private var maintenance = MaintenanceModel.shared
    @State private var sheet: StartupItem.Kind?

    var body: some View {
        ToolPage(title: "Performance", subtitle: "Memory, CPU and what launches with your Mac.",
                 rescan: { startup.load(force: true); maintenance.reload() }, scanning: !startup.loaded) {
            HStack(alignment: .top, spacing: 16) {
                maintenanceCard
                startupCard(kind: .login)
                startupCard(kind: .background)
            }
            .fixedSize(horizontal: false, vertical: true)

            SectionTitle(title: "Right now", trailing: "updates every 2 seconds")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
                memoryCard
                cpuCard
                temperatureCard
                uptimeCard
            }

            SectionTitle(title: "Heaviest apps", trailing: "by memory")
            heaviestApps
        }
        .onAppear { monitor.watch(); startup.load(); maintenance.reload() }
        .onDisappear { monitor.unwatch() }
        .sheet(item: $sheet) { kind in
            StartupItemsSheet(kind: kind, items: kind == .login ? startup.login : startup.background)
        }
    }

    // MARK: Action cards

    private var maintenanceCard: some View {
        let n = maintenance.recommended.count
        return ActionCard(symbol: "wrench.and.screwdriver",
                          title: n == 0 ? "Maintenance is up to date" : "\(n) maintenance task\(n == 1 ? "" : "s") recommended",
                          detail: n == 0 ? "Everything ran in the last month." : "Not run from Clearway in the last 30 days.") {
            EmptyView()
        } actions: {
            Button("Review") { AppState.shared.selection = .maintenance }.buttonStyle(SoftButtonStyle())
            if n > 0 {
                Button(maintenance.isRunning ? "Running…" : "Run tasks") { maintenance.run(maintenance.recommended.map(\.id)) }
                    .buttonStyle(SoftButtonStyle()).disabled(maintenance.isRunning)
            }
        }
    }

    private func startupCard(kind: StartupItem.Kind) -> some View {
        let items = kind == .login ? startup.login : startup.background
        let noun = kind == .login ? "login item" : "background item"
        return ActionCard(symbol: kind == .login ? "power" : "gearshape.2",
                          title: startup.loaded ? "\(items.count) \(noun)\(items.count == 1 ? "" : "s")" : "Counting \(noun)s…",
                          detail: kind == .login ? "Apps that open when you log in." : "Helpers that run quietly in the background.") {
            HStack(spacing: -6) {
                ForEach(items.prefix(6)) { i in
                    SmallAppIcon(url: i.appURL, size: 26, symbol: kind == .login ? "app.dashed" : "gearshape")
                }
                if items.count > 6 { Text("+\(items.count - 6)").font(.caption).foregroundStyle(.secondary).padding(.leading, 10) }
            }
            .frame(height: 26)
        } actions: {
            Button("Review") { sheet = kind }.buttonStyle(SoftButtonStyle()).disabled(items.isEmpty)
        }
    }

    // MARK: Metric cards

    private var memoryCard: some View {
        let m = monitor.memory
        return MetricCard(title: "Memory", symbol: "memorychip") {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Format.bytes(m.used)).font(Theme.display(34))
                Text("of \(Format.bytes(m.total))").foregroundStyle(.secondary)
            }
            SegmentedBar(segments: MemoryColors.segments(m), total: m.total)
            HStack {
                Label("Pressure: \(monitor.pressure.label)", systemImage: "circle.fill")
                    .labelStyle(DotLabelStyle(tint: monitor.pressure.tint))
                Spacer()
                Text("Swap \(Format.bytes(monitor.swap.used))").foregroundStyle(.secondary)
            }
            .font(.callout)
        }
    }

    private var cpuCard: some View {
        MetricCard(title: "CPU", symbol: "cpu") {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(Int((monitor.cpu * 100).rounded()))%").font(Theme.display(34)).contentTransition(.numericText())
                Text("in use").foregroundStyle(.secondary)
            }
            Sparkline(values: monitor.cpuHistory).frame(height: 40)
            HStack {
                Text(monitor.chip).lineLimit(1)
                Spacer()
                Text("last 2 minutes")
            }
            .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var temperatureCard: some View {
        MetricCard(title: "Temperature", symbol: "thermometer.medium") {
            if let t = monitor.temperature {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(Int(t.rounded()))°C").font(Theme.display(34))
                    Text("CPU, average of sensors").foregroundStyle(.secondary)
                }
                Label("Thermal state: \(monitor.thermalLabel)", systemImage: "circle.fill")
                    .labelStyle(DotLabelStyle(tint: thermalTint)).font(.callout)
            } else {
                Text(monitor.thermalLabel).font(Theme.display(34))
                Text("This Mac doesn't share sensor readings with apps, so Clearway shows the thermal state macOS reports instead. It turns Serious or Critical when the system starts slowing down to cool off.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var thermalTint: Color {
        switch monitor.thermalLabel { case "Normal": return Theme.accent; case "Fair": return Theme.warn; default: return Theme.danger }
    }

    private var uptimeCard: some View {
        MetricCard(title: "Uptime", symbol: "clock") {
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(SystemMetrics.uptimeText(since: monitor.bootTime, now: ctx.date)).font(Theme.display(34))
                    Text("since restart").foregroundStyle(.secondary)
                }
            }
            if let b = monitor.bootTime {
                Text("Last restarted \(b.formatted(date: .abbreviated, time: .shortened)). A restart now and then clears out stuck processes and finishes pending updates.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Heaviest apps

    private var heaviestApps: some View {
        let apps = Array(monitor.apps.prefix(10))
        let top = apps.first?.memory ?? 1
        return Group {
            if apps.isEmpty {
                ScanningView(title: "Measuring apps…")
            } else {
                TableCard {
                    TableHeader(columns: [("App", nil), ("Processes", 100), ("Share", 160), ("Memory", 100), ("", 80)])
                    ForEach(apps) { a in
                        HStack(spacing: 16) {
                            HStack(spacing: 12) {
                                SmallAppIcon(url: a.bundleURL, image: a.icon, size: 32)
                                Text(a.name).font(.title3.weight(.medium)).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(a.processes)").monospacedDigit().foregroundStyle(.secondary).frame(width: 100, alignment: .leading)
                            ShareBar(fraction: Double(a.memory) / Double(max(top, 1))).frame(width: 160)
                            Text(Format.bytes(a.memory)).monospacedDigit().frame(width: 100, alignment: .leading)
                            Button("Quit") { a.quit() }.buttonStyle(SoftButtonStyle()).frame(width: 80, alignment: .trailing)
                        }
                        .padding(.horizontal, 20).padding(.vertical, 8)
                    }
                }
            }
        }
    }
}

extension StartupItem.Kind: Identifiable { public var id: String { rawValue } }

// MARK: - Pieces

struct ActionCard<Extra: View, Actions: View>: View {
    let symbol: String
    let title: String
    let detail: String
    @ViewBuilder var extra: () -> Extra
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: symbol).font(.title2).foregroundStyle(Theme.accent)
            Text(title).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            extra()
            Spacer(minLength: 0)
            HStack(spacing: 8) { actions() }
        }
        .card(padding: 20)
        .frame(maxHeight: .infinity)
    }
}

struct MetricCard<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: symbol).font(.headline).foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .card(padding: 22)
    }
}

struct DotLabelStyle: LabelStyle {
    var tint: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 8, height: 8)
            configuration.title
        }
    }
}

struct StartupItemsSheet: View {
    let kind: StartupItem.Kind
    let items: [StartupItem]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(kind == .login ? "Login items" : "Background items").font(Theme.display(28))
            Text(kind == .login
                 ? "These open automatically when you log in. macOS only lets you remove them in System Settings, so Remove takes you straight there."
                 : "Helpers apps install to run without a window, such as updaters and sync agents. Turn them off under \"Allow in the Background\" in System Settings.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(items) { i in
                        HStack(spacing: 12) {
                            SmallAppIcon(url: i.appURL, size: 30, symbol: kind == .login ? "app.dashed" : "gearshape")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(i.name).font(.body.weight(.medium))
                                Text(i.developer ?? i.appURL?.deletingPathExtension().lastPathComponent ?? i.fileURL.map(Format.path) ?? i.identifier)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if let f = i.fileURL, FileManager.default.fileExists(atPath: f.path) {
                                Button("Reveal") { Apps.reveal(f) }.buttonStyle(.borderless)
                            }
                            Button("Remove") { Self.openLoginItemsSettings() }.buttonStyle(SoftButtonStyle())
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                    }
                }
                .padding(6)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
            }
            .frame(maxHeight: 380)
            HStack {
                Button("Open Login Items Settings") { Self.openLoginItemsSettings() }.buttonStyle(.borderless)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(SoftButtonStyle()).keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 560)
    }

    static func openLoginItemsSettings() {
        Apps.openSettings("com.apple.LoginItems-Settings.extension")
    }
}
