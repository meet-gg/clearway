import SwiftUI
import ClearwayCore

@MainActor
final class UpdatesModel: ObservableObject {
    static let shared = UpdatesModel()

    @Published private(set) var results: [UpdateResult] = []
    @Published private(set) var scanning = false
    @Published private(set) var progress = 0
    @Published private(set) var total = 0
    @Published private(set) var checkedAt: Date?

    var available: [UpdateResult] { results.filter { $0.status == .available } }
    func count(_ s: UpdateResult.Status) -> Int { results.filter { $0.status == s }.count }

    func scan() {
        guard !scanning else { return }
        scanning = true
        progress = 0
        Task {
            let apps = await Task.detached { UpdateChecker.installedApps() }.value
            total = apps.count
            let r = await UpdateChecker.check(apps) { n in
                Task { @MainActor in UpdatesModel.shared.progress = n }
            }
            results = r
            checkedAt = Date()
            scanning = false
        }
    }

    func update(_ r: UpdateResult) {
        if r.source == .appStore {
            NSWorkspace.shared.open(r.storeURL ?? URL(string: "macappstore://showUpdatesPage")!)
        } else if r.source == .sparkle || r.downloadURL == nil {
            // Sparkle apps install their own update once opened; they handle signing checks too.
            NSWorkspace.shared.open(r.app.url)
        } else if let d = r.downloadURL {
            NSWorkspace.shared.open(d)
        }
    }
}

struct UpdatesView: View {
    @StateObject private var model = UpdatesModel.shared
    @State private var filter: Filter = .available

    enum Filter: String, CaseIterable, Identifiable {
        case available = "Available", all = "All apps", selfUpdating = "Update themselves", unknown = "Can't check"
        var id: String { rawValue }
    }

    var body: some View {
        ToolPage(title: "Updates", subtitle: "Newer versions of the apps you use.", rescan: model.scan, scanning: model.scanning) {
            if model.results.isEmpty && model.scanning {
                ScanningView(title: "Checking for updates…", detail: model.total > 0 ? "\(model.progress) of \(model.total) apps" : "")
            } else if model.results.isEmpty {
                EmptyState(symbol: "arrow.down.circle", title: "Check your apps for updates",
                           message: "Clearway looks up each app's version using its own update feed, the App Store, or the Homebrew catalogue. Only app identifiers are sent; nothing about you.",
                           primary: ("Check now", model.scan))
            } else {
                hero
                Picker("", selection: $filter) {
                    ForEach(Filter.allCases) { f in Text(f.rawValue).tag(f) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 560)
                grid
            }
        }
        .onAppear { if model.results.isEmpty && !model.scanning { model.scan() } }
    }

    private var hero: some View {
        let n = model.available.count
        let time = model.checkedAt?.formatted(date: .omitted, time: .shortened) ?? ""
        return HeroCard(eyebrow: "Updates", value: "\(n) available",
                        sentence: "\(model.results.count) apps checked at \(time)",
                        badge: model.scanning ? "Checking…" : nil, badgeSymbol: "arrow.triangle.2.circlepath",
                        stats: [
                            Stat(label: "Up to date", value: "\(model.count(.upToDate))"),
                            Stat(label: "Update themselves", value: "\(model.count(.selfUpdating))"),
                            Stat(label: "Can't check", value: "\(model.count(.unknown))"),
                        ])
    }

    private var shown: [UpdateResult] {
        switch filter {
        case .available: return model.available
        case .all: return model.results.sorted { ($0.status == .available ? 0 : 1, $0.app.name) < ($1.status == .available ? 0 : 1, $1.app.name) }
        case .selfUpdating: return model.results.filter { $0.status == .selfUpdating }
        case .unknown: return model.results.filter { $0.status == .unknown }
        }
    }

    @ViewBuilder
    private var grid: some View {
        if shown.isEmpty {
            EmptyState(symbol: "checkmark.circle", title: filter == .available ? "Everything is up to date" : "Nothing here",
                       message: filter == .available ? "None of the apps Clearway can check have a newer version." : "No apps fall into this group.",
                       big: false)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16)], spacing: 16) {
                ForEach(shown) { r in UpdateCard(result: r, update: { model.update(r) }) }
            }
        }
    }
}

struct UpdateCard: View {
    let result: UpdateResult
    let update: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                AppIconTile(url: result.app.url, size: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text(result.app.name).font(.title3.weight(.semibold)).lineLimit(1)
                    versionLine
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                if result.status == .available { Pill(text: "New") }
                if result.app.isAppStore { Pill(text: "App Store", tint: .blue) }
                if result.source == .homebrew { Pill(text: "Homebrew", tint: .secondary) }
                Spacer()
                actions
            }
        }
        .card(padding: 18)
    }

    @ViewBuilder
    private var versionLine: some View {
        switch result.status {
        case .available:
            HStack(spacing: 6) {
                Text(result.app.version).foregroundStyle(.secondary)
                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
                Text(result.latest ?? "?").foregroundStyle(Theme.accent).fontWeight(.medium)
            }
            .lineLimit(1)
        case .upToDate:
            Text("\(result.app.version) · up to date").foregroundStyle(.secondary).lineLimit(1)
        case .selfUpdating:
            if let l = result.latest {
                Text("\(result.app.version) → \(l) · installs it itself").foregroundStyle(.secondary).lineLimit(1)
            } else {
                Text("\(result.app.version) · updates itself").foregroundStyle(.secondary).lineLimit(1)
            }
        case .unknown:
            Text("\(result.app.version) · no update source found").foregroundStyle(.secondary).lineLimit(1)
        }
    }

    @ViewBuilder
    private var actions: some View {
        if result.status == .available {
            if result.app.isAppStore {
                Button("Open App Store", action: update).buttonStyle(SoftButtonStyle())
            } else {
                Button("Update", action: update).buttonStyle(SoftButtonStyle())
            }
        } else {
            Button("Open") { NSWorkspace.shared.open(result.app.url) }.buttonStyle(.borderless)
        }
    }
}
