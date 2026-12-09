import SwiftUI
import AppKit
import ClearwayCore

@MainActor
final class UninstallerModel: ObservableObject {
    static let shared = UninstallerModel()

    enum Tab: Hashable { case apps, leftovers }
    enum Sort: Hashable { case size, name, lastOpened }

    @Published var apps: [UninstallableApp] = []
    @Published var leftovers: [LeftoverGroup] = []
    @Published var scanning = false
    @Published var scanned = false
    @Published var status = ""
    @Published var working = false

    @Published var tab: Tab = .apps
    @Published var sort: Sort = .size
    @Published var search = ""
    @Published var selectedApps: Set<URL> = []
    @Published var selectedLeftovers: Set<String> = []
    /// Related files the user unticked in a detail sheet.
    @Published var unchecked: Set<URL> = []

    func scan() {
        guard !scanning else { return }
        scanning = true
        status = "Looking for apps…"
        Task {
            let apps = await Task.detached(priority: .userInitiated) {
                await AppScanner.scanApps { name in Task { @MainActor in UninstallerModel.shared.status = name } }
            }.value
            status = "Looking for leftovers…"
            let left = await Task.detached(priority: .userInitiated) { AppScanner.scanLeftovers() }.value
            self.apps = apps
            self.leftovers = left
            selectedApps = selectedApps.filter { u in apps.contains { $0.url == u } }
            selectedLeftovers = selectedLeftovers.filter { id in left.contains { $0.bundleID == id } }
            scanning = false
            scanned = true
        }
    }

    var visibleApps: [UninstallableApp] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let list = q.isEmpty ? apps : apps.filter { $0.name.lowercased().contains(q) || $0.bundleID.lowercased().contains(q) }
        switch sort {
        case .size: return list.sorted { $0.total > $1.total }
        case .name: return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .lastOpened: return list.sorted { ($0.lastOpened ?? .distantPast) < ($1.lastOpened ?? .distantPast) }
        }
    }

    var visibleLeftovers: [LeftoverGroup] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let list = q.isEmpty ? leftovers : leftovers.filter { $0.name.lowercased().contains(q) || $0.bundleID.lowercased().contains(q) }
        switch sort {
        case .name: return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        default: return list.sorted { $0.size > $1.size }
        }
    }

    var totalSize: Int64 { apps.reduce(0) { $0 + $1.total } }
    var dataSize: Int64 { apps.reduce(0) { $0 + $1.dataSize } }
    var leftoverSize: Int64 { leftovers.reduce(0) { $0 + $1.size } }
    var notOpenedCount: Int {
        let cutoff = Date().addingTimeInterval(-dcSixMonths)
        return apps.filter { ($0.lastOpened ?? .distantFuture) < cutoff }.count
    }

    // MARK: Selection → files

    func files(for app: UninstallableApp) -> [FoundFile] {
        [FoundFile(url: app.url, size: app.appSize, isDirectory: true)] + app.related.filter { !unchecked.contains($0.id) }.map(\.file)
    }

    func files(for group: LeftoverGroup) -> [FoundFile] {
        group.files.filter { !unchecked.contains($0.id) }.map(\.file)
    }

    var pendingFiles: [FoundFile] {
        switch tab {
        case .apps: return apps.filter { selectedApps.contains($0.url) }.flatMap(files(for:))
        case .leftovers: return leftovers.filter { selectedLeftovers.contains($0.bundleID) }.flatMap(files(for:))
        }
    }

    var runningSelected: [NSRunningApplication] {
        apps.filter { selectedApps.contains($0.url) }.compactMap {
            NSRunningApplication.runningApplications(withBundleIdentifier: $0.bundleID).first
        }
    }

    // MARK: Actions

    /// Quits running selected apps (already confirmed by the user), then trashes everything selected.
    func removeSelected() {
        guard !working else { return }
        working = true
        let running = tab == .apps ? runningSelected : []
        let blockedIDs = Task { () -> Set<String> in
            for app in running { app.terminate() }
            var still = Set<String>()
            for _ in 0..<20 {
                still = Set(running.filter { !$0.isTerminated }.compactMap(\.bundleIdentifier))
                if still.isEmpty { break }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            return still
        }
        Task {
            let blocked = await blockedIDs.value
            let chosen: [FoundFile] = tab == .apps
                ? apps.filter { selectedApps.contains($0.url) && !blocked.contains($0.bundleID) }.flatMap { self.files(for: $0) }
                : pendingFiles
            let outcome = await TrashService.trash(chosen, tool: "Uninstaller")
            AppState.shared.showRemoved(outcome)
            if !blocked.isEmpty { AppState.shared.show("Couldn't quit \(blocked.count) app\(blocked.count == 1 ? "" : "s"), so \(blocked.count == 1 ? "it was" : "they were") left in place") }
            let gone = Set(outcome.records.map(\.original))
            apps.removeAll { gone.contains($0.url.path) }
            for i in apps.indices { apps[i].related.removeAll { gone.contains($0.file.url.path) } }
            for i in leftovers.indices { leftovers[i].files.removeAll { gone.contains($0.file.url.path) } }
            leftovers.removeAll { $0.files.isEmpty }
            selectedApps.removeAll()
            selectedLeftovers.removeAll()
            working = false
        }
    }
}

struct UninstallerView: View {
    @ObservedObject private var model = UninstallerModel.shared
    @State private var detailApp: UninstallableApp?
    @State private var detailLeftover: LeftoverGroup?
    @State private var confirming = false

    var body: some View {
        ToolPage(title: "Uninstaller", subtitle: "Remove apps together with the files they leave behind.",
                 rescan: model.scanned ? { model.scan() } : nil, scanning: model.scanning) {
            if !model.scanned {
                DCProgressCard(title: "Measuring your apps…", detail: model.status)
            } else {
                hero
                DCSegments(options: [(UninstallerModel.Tab.apps, "Installed apps · \(model.apps.count)"),
                                     (.leftovers, "Leftovers · \(model.leftovers.count)")],
                           selection: $model.tab)
                HStack(spacing: 12) {
                    DCSearchField(prompt: model.tab == .apps ? "Search apps" : "Search leftovers", text: $model.search)
                    Spacer()
                    DCMenu(label: "Sort:", options: model.tab == .apps
                           ? [(UninstallerModel.Sort.size, "Size"), (.name, "Name"), (.lastOpened, "Last opened")]
                           : [(UninstallerModel.Sort.size, "Size"), (.name, "Name")],
                           selection: $model.sort)
                }
                if model.tab == .apps { appsTable } else { leftoversTable }
            }
        } bar: {
            let files = model.pendingFiles
            if !files.isEmpty {
                let count = model.tab == .apps ? model.selectedApps.count : model.selectedLeftovers.count
                let noun = model.tab == .apps ? "app" : "leftover group"
                ActionBar(summary: "\(count) \(noun)\(count == 1 ? "" : "s") selected · \(Format.bytes(files.reduce(0) { $0 + $1.size }))",
                          actionTitle: model.working ? "Removing…" : (model.tab == .apps ? "Uninstall" : "Remove leftovers"),
                          enabled: !model.working, destructive: true) { confirming = true }
            }
        }
        .onAppear { if !model.scanned && !model.scanning { model.scan() } }
        .sheet(item: $detailApp) { app in AppDetailSheet(app: app, model: model) }
        .sheet(item: $detailLeftover) { g in LeftoverDetailSheet(group: g, model: model) }
        .alert(model.tab == .apps ? "Uninstall selected apps?" : "Remove leftovers?", isPresented: $confirming) {
            Button(model.runningSelected.isEmpty || model.tab != .apps ? "Move to Trash" : "Quit and move to Trash", role: .destructive) { model.removeSelected() }
            Button("Cancel", role: .cancel) {}
        } message: {
            let files = model.pendingFiles
            let running = model.tab == .apps ? model.runningSelected.compactMap(\.localizedName) : []
            let prefix = running.isEmpty ? "" : "\(ListFormatter.localizedString(byJoining: running)) \(running.count == 1 ? "is" : "are") open and will be asked to quit first. "
            Text(prefix + confirmMessage(count: files.count, size: files.reduce(0) { $0 + $1.size }))
        }
    }

    private var hero: some View {
        HeroCard(eyebrow: "Apps on this Mac",
                 value: Format.bytes(model.totalSize),
                 sentence: "\(model.apps.count) apps, with \(Format.bytes(model.dataSize)) of caches, settings and support files.",
                 stats: [
                    Stat(label: "Apps", value: "\(model.apps.count)", caption: "installed"),
                    Stat(label: "Not opened", value: "\(model.notOpenedCount)", caption: "in 6 months"),
                    Stat(label: "Leftovers", value: Format.bytes(model.leftoverSize), caption: "from \(model.leftovers.count) removed app\(model.leftovers.count == 1 ? "" : "s")"),
                 ])
    }

    // MARK: Apps table

    private var appsTable: some View {
        let list = model.visibleApps
        let selectedVisible = list.filter { model.selectedApps.contains($0.url) }.count
        return VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: "Installed apps", trailing: "\(list.count)")
            if list.isEmpty {
                EmptyState(symbol: "app.dashed", title: model.search.isEmpty ? "No apps found" : "No matches",
                           message: model.search.isEmpty ? "Third-party apps in Applications will show up here." : "Try a different name.", big: false)
            } else {
                TableCard {
                    TableHeader(columns: [("Name", nil), ("Version", 90), ("Last opened", 120), ("App", 80), ("Data", 80), ("Total", 90), ("", 12)],
                                allState: dcCheckState(selected: selectedVisible, total: list.count)) {
                        if selectedVisible == list.count { model.selectedApps.subtract(list.map(\.url)) } else { model.selectedApps.formUnion(list.map(\.url)) }
                    }
                    ForEach(list) { app in
                        AppRow(app: app, selected: model.selectedApps.contains(app.url)) {
                            if model.selectedApps.contains(app.url) { model.selectedApps.remove(app.url) } else { model.selectedApps.insert(app.url) }
                        } open: { detailApp = app }
                    }
                }
            }
        }
    }

    // MARK: Leftovers table

    private var leftoversTable: some View {
        let list = model.visibleLeftovers
        let selectedVisible = list.filter { model.selectedLeftovers.contains($0.bundleID) }.count
        return VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: "Leftovers", trailing: "\(list.count)")
            Text("Settings, caches and support files named after apps that are no longer installed. Check each one before removing it.")
                .foregroundStyle(.secondary).padding(.horizontal, 6)
            if list.isEmpty {
                EmptyState(symbol: "checkmark.seal", title: "No leftovers", message: "Nothing was found from apps you've already removed.", big: false)
            } else {
                TableCard {
                    TableHeader(columns: [("Name", nil), ("Items", 80), ("Size", 90), ("", 12)],
                                allState: dcCheckState(selected: selectedVisible, total: list.count)) {
                        let ids = list.map(\.bundleID)
                        if selectedVisible == list.count { model.selectedLeftovers.subtract(ids) } else { model.selectedLeftovers.formUnion(ids) }
                    }
                    ForEach(list) { g in
                        let sel = model.selectedLeftovers.contains(g.bundleID)
                        HStack(spacing: 16) {
                            CheckCircle(state: sel ? .on : .off).onTapGesture {
                                if sel { model.selectedLeftovers.remove(g.bundleID) } else { model.selectedLeftovers.insert(g.bundleID) }
                            }
                            HStack(spacing: 12) {
                                IconTile(symbol: "questionmark.app.dashed", size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(g.name).font(.title3.weight(.medium)).lineLimit(1)
                                    Text(g.bundleID).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(g.files.count)").frame(width: 80, alignment: .leading).foregroundStyle(.secondary)
                            Text(Format.bytes(g.size)).font(.body.weight(.medium)).monospacedDigit().frame(width: 90, alignment: .leading)
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary).frame(width: 12)
                        }
                        .padding(.horizontal, 20).padding(.vertical, 10)
                        .background(sel ? Theme.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                        .onTapGesture { detailLeftover = g }
                    }
                }
            }
        }
    }
}

private struct AppRow: View {
    let app: UninstallableApp
    let selected: Bool
    let toggle: () -> Void
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 16) {
            CheckCircle(state: selected ? .on : .off).onTapGesture(perform: toggle)
            HStack(spacing: 12) {
                AppIconTile(url: app.url, size: 36)
                Text(app.name).font(.title3.weight(.medium)).lineLimit(1)
                if app.isAppStore { Pill(text: "App Store", tint: .blue) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(app.version).lineLimit(1).truncationMode(.tail).foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
            Text(app.lastOpened.map { Format.relative($0) } ?? "—").lineLimit(1).foregroundStyle(.secondary).frame(width: 120, alignment: .leading)
            Text(Format.bytes(app.appSize)).monospacedDigit().foregroundStyle(.secondary).frame(width: 80, alignment: .leading)
            Text(Format.bytes(app.dataSize)).monospacedDigit().foregroundStyle(.secondary).frame(width: 80, alignment: .leading)
            Text(Format.bytes(app.total)).font(.body.weight(.semibold)).monospacedDigit().frame(width: 90, alignment: .leading)
            Image(systemName: "chevron.right").foregroundStyle(.tertiary).frame(width: 12)
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(selected ? Theme.selectedRow : (hover ? Theme.rowHover : .clear), in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: open)
    }
}

// MARK: - Detail sheets

private struct RelatedFileRow: View {
    let item: RelatedFile
    let checked: Bool
    let toggle: () -> Void
    var body: some View {
        HStack(spacing: 14) {
            CheckCircle(state: checked ? .on : .off).onTapGesture(perform: toggle)
            DCFileIcon(url: item.file.url, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.file.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(Format.path(item.file.url.deletingLastPathComponent())).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Pill(text: item.location.role, tint: .secondary)
            Text(Format.bytes(item.file.size)).monospacedDigit().frame(width: 80, alignment: .trailing)
            DCRevealButton(url: item.file.url)
        }
        .padding(.vertical, 6)
    }
}

private struct AppDetailSheet: View {
    let app: UninstallableApp
    @ObservedObject var model: UninstallerModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                AppIconTile(url: app.url, size: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(app.name).font(Theme.display(28))
                    Text("\(app.bundleID) · version \(app.version)").foregroundStyle(.secondary)
                }
                Spacer()
                Text(Format.bytes(model.files(for: app).reduce(0) { $0 + $1.size })).font(Theme.display(28))
            }
            Text("Uninstalling moves the app and every ticked item below to the Trash. Untick anything you'd like to keep, such as settings you may want if you reinstall.")
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 14) {
                        CheckCircle(state: .on).opacity(0.5)
                        AppIconTile(url: app.url, size: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.url.lastPathComponent).font(.body.weight(.medium))
                            Text(Format.path(app.url.deletingLastPathComponent())).font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Pill(text: "Application", tint: Theme.accent)
                        Text(Format.bytes(app.appSize)).monospacedDigit().frame(width: 80, alignment: .trailing)
                        DCRevealButton(url: app.url)
                    }
                    .padding(.vertical, 6)
                    ForEach(app.related) { item in
                        Divider().opacity(0.4)
                        RelatedFileRow(item: item, checked: !model.unchecked.contains(item.id)) {
                            if model.unchecked.contains(item.id) { model.unchecked.remove(item.id) } else { model.unchecked.insert(item.id) }
                        }
                    }
                    if app.related.isEmpty {
                        Text("No related files were found in your Library.").foregroundStyle(.secondary).padding(.vertical, 8)
                    }
                }
                .padding(14)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
            }
            HStack {
                Button("Close") { dismiss() }.buttonStyle(SoftButtonStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                Button(model.selectedApps.contains(app.url) ? "Selected for removal" : "Select for removal") {
                    model.tab = .apps
                    model.selectedApps.insert(app.url)
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(model.selectedApps.contains(app.url))
            }
        }
        .padding(28)
        .frame(width: 760, height: 560)
    }
}

private struct LeftoverDetailSheet: View {
    let group: LeftoverGroup
    @ObservedObject var model: UninstallerModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                IconTile(symbol: "questionmark.app.dashed", size: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(group.name).font(Theme.display(28))
                    Text(group.bundleID).foregroundStyle(.secondary)
                }
                Spacer()
                Text(Format.bytes(model.files(for: group).reduce(0) { $0 + $1.size })).font(Theme.display(28))
            }
            Text("No installed app uses this identifier any more. If you plan to reinstall it, you might want to keep its settings.")
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(group.files.enumerated()), id: \.element.id) { i, item in
                        if i > 0 { Divider().opacity(0.4) }
                        RelatedFileRow(item: item, checked: !model.unchecked.contains(item.id)) {
                            if model.unchecked.contains(item.id) { model.unchecked.remove(item.id) } else { model.unchecked.insert(item.id) }
                        }
                    }
                }
                .padding(14)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
            }
            HStack {
                Button("Close") { dismiss() }.buttonStyle(SoftButtonStyle()).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Select for removal") {
                    model.tab = .leftovers
                    model.selectedLeftovers.insert(group.bundleID)
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(model.selectedLeftovers.contains(group.bundleID))
            }
        }
        .padding(28)
        .frame(width: 720, height: 500)
    }
}
