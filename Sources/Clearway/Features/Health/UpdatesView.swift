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

    enum Action { case appStore, brew, openApp, download, website }

    /// The best way to get this update, in order of how hands-off it is.
    static func action(for r: UpdateResult) -> Action {
        if r.source == .appStore { return .appStore }
        if r.brewToken != nil { return .brew }
        if r.app.hasOwnUpdater || r.source == .sparkle || r.source == .electron { return .openApp }
        if r.downloadURL != nil { return .download }
        return r.homepage != nil ? .website : .openApp
    }

    static func label(for a: Action) -> String {
        switch a {
        case .appStore: return "Open App Store"
        case .brew: return "Update"
        case .openApp: return "Open to update"
        case .download: return "Download"
        case .website: return "Get update"
        }
    }

    func update(_ r: UpdateResult) {
        switch Self.action(for: r) {
        case .appStore:
            NSWorkspace.shared.open(r.storeURL ?? URL(string: "macappstore://showUpdatesPage")!)
        case .brew:
            // Homebrew-installed: run the upgrade in Terminal so the user sees progress and any password prompt.
            let cmd = "brew upgrade --cask \(Shell.quote(r.brewToken ?? ""))"
            let script = "tell application \"Terminal\"\n activate\n do script \"\(cmd)\"\nend tell"
            var err: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&err)
            if err != nil { NSWorkspace.shared.open(r.app.url) }
        case .openApp:
            // Apps with a built-in updater (Sparkle, Chrome, Electron…) install the update themselves once opened.
            NSWorkspace.shared.open(r.app.url)
        case .download:
            NSWorkspace.shared.open(r.downloadURL!)
        case .website:
            NSWorkspace.shared.open(r.homepage!)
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
                ScanningView(title: "Checking for updates…", detail: model.total > 0 ? "\(model.progress) of \(model.total) apps" : "", progress: model.total > 0 ? Double(model.progress) / Double(model.total) : nil)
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
                if result.brewToken != nil { Pill(text: "Homebrew", tint: .secondary) }
                else if result.source == .homebrew || result.source == .electron { Pill(text: result.source.rawValue, tint: .secondary) }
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

    private var helpText: String {
        switch UpdatesModel.action(for: result) {
        case .appStore: return "Opens this app in the App Store."
        case .brew: return "Runs brew upgrade --cask \(result.brewToken ?? "") in Terminal."
        case .openApp: return "Opens the app; its built-in updater installs the new version."
        case .download: return "Downloads the new version from the developer."
        case .website: return "Opens the developer's website."
        }
    }

    @ViewBuilder
    private var actions: some View {
        if result.status == .available {
            Button(UpdatesModel.label(for: UpdatesModel.action(for: result)), action: update)
                .buttonStyle(SoftButtonStyle())
                .help(helpText)
        } else {
            Button("Open") { NSWorkspace.shared.open(result.app.url) }.buttonStyle(.borderless)
        }
    }
}
