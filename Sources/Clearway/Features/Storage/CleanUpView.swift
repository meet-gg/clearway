import SwiftUI
import ClearwayCore

// MARK: - Model

@MainActor
final class CleanUpModel: ObservableObject {
    static let shared = CleanUpModel()

    @Published var groups: [CleanGroup] = []
    @Published var notes: [URL: String] = [:]
    @Published var selected: Set<String> = []
    /// Individual files the user unticked inside a selected group.
    @Published var unticked: Set<URL> = []
    @Published var scanning = false
    @Published var hasScanned = false
    @Published var disk = DiskInfo.startup()

    func scan() async {
        guard !scanning else { return }
        scanning = true
        let days = AppSettings.shared.sessionAgeDays
        let result = await Access.$quiet.withValue(true) { await CleanupScanner.scan(sessionAgeDays: days) }
        groups = result.groups
        notes = result.notes
        selected = Set(result.groups.filter { $0.safety.preselected && !$0.isEmpty }.map(\.id))
        unticked = []
        disk = DiskInfo.startup()
        scanning = false
        hasScanned = true
        updateBadge()
    }

    var safeGroups: [CleanGroup] { groups.filter { $0.safety == .safe } }
    var reviewGroups: [CleanGroup] { groups.filter { $0.safety != .safe } }
    var selectableGroups: [CleanGroup] { groups.filter { !$0.isEmpty && $0.safety != .managed } }

    func chosenFiles(_ g: CleanGroup) -> [FoundFile] {
        if g.id == CleanupRules.trashID || g.command != nil { return g.files }
        return g.files.filter { !unticked.contains($0.url) }
    }

    func selectedSize(_ g: CleanGroup) -> Int64 { chosenFiles(g).reduce(0) { $0 + $1.size } }

    var selectedGroups: [CleanGroup] { groups.filter { selected.contains($0.id) } }
    var selectedBytes: Int64 { selectedGroups.reduce(0) { $0 + selectedSize($1) } }
    var foundBytes: Int64 { groups.reduce(0) { $0 + $1.size } }
    var selectedCount: Int { selectedGroups.reduce(0) { $0 + chosenFiles($1).count } }
    var emptiesTrash: Bool { selectedGroups.contains { $0.id == CleanupRules.trashID } }
    /// Selected groups holding important data (chats, VMs, models, backups): need a second confirmation.
    var criticalSelection: [CleanGroup] { selectedGroups.filter { $0.critical && selectedSize($0) > 0 } }

    func toggle(_ g: CleanGroup) {
        guard !g.isEmpty else { return }
        if selected.contains(g.id) { selected.remove(g.id) } else { selected.insert(g.id) }
        updateBadge()
    }

    func allState(_ list: [CleanGroup]) -> CheckState {
        let ids = list.filter { !$0.isEmpty }.map(\.id)
        let on = ids.filter { selected.contains($0) }.count
        return on == 0 ? .off : on == ids.count ? .on : .mixed
    }

    func toggleAll(_ list: [CleanGroup]) {
        let ids = list.filter { !$0.isEmpty }.map(\.id)
        if allState(list) == .on { selected.subtract(ids) } else { selected.formUnion(ids) }
        updateBadge()
    }

    func toggleFile(_ f: FoundFile, in g: CleanGroup) {
        if unticked.contains(f.url) { unticked.remove(f.url) } else { unticked.insert(f.url) }
        // Ticking a file inside an unselected group selects the group.
        if !unticked.contains(f.url) { selected.insert(g.id) }
        if chosenFiles(g).isEmpty { selected.remove(g.id) }
        updateBadge()
    }

    func neverTouch(_ f: FoundFile) {
        AppSettings.shared.addNeverTouch(f.url)
        for i in groups.indices { groups[i].files.removeAll { $0.url == f.url } }
        unticked.remove(f.url)
        updateBadge()
    }

    func updateBadge() {
        AppState.shared.badges[.cleanUp] = selectedBytes
    }

    var confirmText: String {
        let trashGroup = selectedGroups.first { $0.id == CleanupRules.trashID }
        let movable = selectedGroups.filter { $0.id != CleanupRules.trashID }
        var parts: [String] = []
        let tools = selectedGroups.filter { $0.command != nil }
        let count = movable.filter { $0.command == nil }.reduce(0) { $0 + chosenFiles($1).count }
        let size = movable.filter { $0.command == nil }.reduce(0) { $0 + selectedSize($1) }
        if count > 0 { parts.append(confirmMessage(count: count, size: size)) }
        if !tools.isEmpty {
            parts.append(tools.map { "\($0.title): runs \($0.command!.display) (\(Format.bytes($0.size)))" }.joined(separator: "\n") + "\nThese are removed by the tool itself, not moved to the Trash.")
        }
        if let trashGroup {
            parts.append("The Trash will be emptied first (\(Format.bytes(trashGroup.size))). Emptying the Trash is permanent and can't be undone.")
        }
        return parts.joined(separator: "\n\n")
    }

    func clean() async {
        let movable = selectedGroups.filter { $0.id != CleanupRules.trashID && $0.command == nil }.flatMap { chosenFiles($0) }
        // Tool cleanups (brew, docker, simctl) run their own command; nothing goes to the Trash.
        var toolFreed: Int64 = 0
        var toolErrors: [String] = []
        for g in selectedGroups { if let c = g.command {
            if let err = await ToolCleanups.run(c) { toolErrors.append(err) } else {
                toolFreed += g.size
                // No Trash copy exists, so the record has no Put Back.
                ActionLog.shared.add([RemovalRecord(original: "\(g.title) (\(c.display))", trashed: nil, size: g.size, tool: "Clean Up")])
            }
        } }
        let trashSize = selectedGroups.first { $0.id == CleanupRules.trashID }?.size ?? 0
        // Empty the Trash before moving new things into it, or we'd delete them for good.
        var emptied = false
        if emptiesTrash { emptied = await TrashService.emptyTrash() }
        if !movable.isEmpty {
            let outcome = await TrashService.trash(movable, tool: "Clean Up")
            AppState.shared.showRemoved(outcome)
        } else if emptiesTrash {
            AppState.shared.refreshDisk()
            AppState.shared.show(emptied ? "Emptied the Trash · \(Format.bytes(trashSize)) freed" : "Couldn't empty the Trash")
        } else if toolFreed > 0 {
            AppState.shared.refreshDisk()
            AppState.shared.show("\(Format.bytes(toolFreed)) freed")
        }
        if !toolErrors.isEmpty { AppState.shared.show(toolErrors.joined(separator: "\n")) }
        await scan()
    }
}

// MARK: - View

struct CleanUpView: View {
    @ObservedObject private var model = CleanUpModel.shared
    @State private var openGroup: CleanGroup?
    @State private var confirming = false
    @State private var confirmingCritical = false

    var body: some View {
        ToolPage(title: "Clean Up", subtitle: "Caches, logs and leftovers, each explained before removal.",
                 rescan: { Task { await model.scan() } }, scanning: model.scanning) {
            if model.scanning || !model.hasScanned {
                ScanningView(title: "Looking for things you can safely let go…", detail: "Caches, logs, developer tools and AI assistants")
            } else if model.groups.isEmpty {
                EmptyState(symbol: "sparkles", title: "Nothing to clean", message: "Your caches and leftovers are already tidy. Check back in a few weeks.")
            } else {
                content
            }
        } bar: {
            if model.hasScanned && !model.scanning && !model.groups.isEmpty {
                let n = model.selectedGroups.count
                ActionBar(summary: "\(n) group\(n == 1 ? "" : "s") selected",
                          actionTitle: "Free up \(Format.bytes(model.selectedBytes))",
                          enabled: n > 0 && model.selectedBytes > 0) { confirming = true }
            }
        }
        .task { if !model.hasScanned { await model.scan() } }
        .sheet(item: $openGroup) { g in
            CleanGroupSheet(groupID: g.id, model: model) { openGroup = nil }
        }
        .alert("Free up \(Format.bytes(model.selectedBytes))?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button(model.criticalSelection.isEmpty ? (model.emptiesTrash ? "Clean and empty Trash" : "Move to Trash") : "Continue…",
                   role: .destructive) {
                if model.criticalSelection.isEmpty { Task { await model.clean() } } else { confirmingCritical = true }
            }
        } message: {
            Text(model.confirmText)
        }
        .sheet(isPresented: $confirmingCritical) {
            CriticalConfirmSheet(groups: model.criticalSelection, size: { model.selectedSize($0) }) { ok in
                confirmingCritical = false
                if ok { Task { await model.clean() } }
            }
        }
    }

    @ViewBuilder private var content: some View {
        let disk = model.disk
        HeroCard(
            eyebrow: "Ready to free",
            value: Format.bytes(model.selectedBytes),
            sentence: "Everything marked safe is ticked for you. Items that need a second look stay unticked until you choose them.",
            badge: "\(Format.bytes(disk.free)) free on \(disk.name)",
            stats: [
                Stat(label: "Found", value: Format.bytes(model.foundBytes)),
                Stat(label: "Selected", value: "\(model.selectedGroups.count) of \(model.selectableGroups.count)", caption: "groups"),
                Stat(label: "Free after cleaning", value: Format.bytes(disk.free + model.selectedBytes), caption: "of \(Format.bytes(disk.total))"),
            ])

        if !model.safeGroups.isEmpty {
            groupSection(title: "Safe to remove", list: model.safeGroups)
        }
        if !model.reviewGroups.isEmpty {
            groupSection(title: "Needs review", list: model.reviewGroups)
        }
    }

    private func groupSection(title: String, list: [CleanGroup]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: title, trailing: Format.bytes(list.reduce(0) { $0 + $1.size }))
            TableCard {
                TableHeader(columns: [("Group", nil), ("Size", 110)],
                            allState: model.allState(list), toggleAll: { model.toggleAll(list) })
                ForEach(list) { g in
                    GroupRow(group: displayGroup(g), selected: model.selected.contains(g.id),
                             toggle: { model.toggle(g) },
                             open: g.files.isEmpty ? nil : { openGroup = g })
                }
            }
        }
    }

    /// Shows the size the user actually picked when files inside a group were unticked.
    private func displayGroup(_ g: CleanGroup) -> CleanGroup {
        guard model.selected.contains(g.id), g.files.contains(where: { model.unticked.contains($0.url) }) else { return g }
        var copy = g
        copy.files = model.chosenFiles(g)
        return copy
    }
}

// MARK: - Detail sheet

private struct CleanGroupSheet: View {
    let groupID: String
    @ObservedObject var model: CleanUpModel
    let close: () -> Void

    private var group: CleanGroup? { model.groups.first { $0.id == groupID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let g = group {
                HStack(alignment: .top, spacing: 14) {
                    IconTile(symbol: g.symbol)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(g.title).font(.title2.weight(.semibold))
                            SafetyPill(safety: g.safety)
                        }
                        Text(g.detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if let note = g.note { Text(note).foregroundStyle(Theme.warn).font(.callout) }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Format.bytes(model.selectedSize(g))).font(Theme.display(28))
                        Text("\(model.chosenFiles(g).count) of \(g.files.count) items").foregroundStyle(.secondary).font(.callout)
                    }
                }
                .padding(24)

                if let c = g.command {
                    Label("Cleaned with \(c.display), the tool's own command, so it stays consistent. This can't be undone from the Trash, and items can't be picked one by one.", systemImage: "terminal")
                        .foregroundStyle(.secondary).padding(.horizontal, 24).padding(.bottom, 12)
                }
                if g.id == CleanupRules.trashID {
                    Label("Emptying the Trash removes everything in it permanently. Items can't be picked one by one here.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Theme.warn).padding(.horizontal, 24).padding(.bottom, 12)
                }

                Rectangle().fill(Theme.divider).frame(height: 1)
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(g.files) { f in fileRow(f, in: g) }
                    }
                    .padding(12)
                }
                Rectangle().fill(Theme.divider).frame(height: 1)
            }
            HStack {
                Text("Files go to the Trash, so you can put them back.").foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: close).buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(minWidth: 720, idealWidth: 820, minHeight: 520, idealHeight: 640)
    }

    private func fileRow(_ f: FoundFile, in g: CleanGroup) -> some View {
        let isTrash = g.id == CleanupRules.trashID || g.command != nil
        let on = model.selected.contains(g.id) && !model.unticked.contains(f.url)
        return HStack(spacing: 14) {
            if !isTrash {
                CheckCircle(state: on ? .on : .off).onTapGesture { model.toggleFile(f, in: g) }
            }
            Image(systemName: f.isDirectory ? "folder" : "doc").foregroundStyle(.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(f.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(Format.path(f.url)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                if let note = model.notes[f.url] {
                    Text(note).font(.caption).foregroundStyle(note.contains("uncommitted change") ? Theme.warn : .secondary)
                }
            }
            Spacer(minLength: 8)
            if let m = f.modified {
                Text(Format.relative(m)).font(.callout).foregroundStyle(.tertiary).lineLimit(1)
            }
            Text(Format.bytes(f.size)).monospacedDigit().frame(width: 90, alignment: .trailing)
            Button { Apps.reveal(f.url) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless).help("Reveal in Finder")
            Menu {
                Button("Reveal in Finder") { Apps.reveal(f.url) }
                Button("Never touch this") { model.neverTouch(f) }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(on ? Theme.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 10))
        .contextMenu {
            Button("Reveal in Finder") { Apps.reveal(f.url) }
            Button("Never touch this") { model.neverTouch(f) }
        }
    }
}


/// Second confirmation for important data. Lists exactly what can't simply be rebuilt.
struct CriticalConfirmSheet: View {
    let groups: [CleanGroup]
    let size: (CleanGroup) -> Int64
    let done: (Bool) -> Void
    @State private var understood = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: "exclamationmark.shield.fill").font(.system(size: 30)).foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text("This includes important data").font(Theme.display(24))
                    Text("Unlike caches, these aren't rebuilt automatically. Please confirm once more.")
                        .foregroundStyle(.secondary)
                }
            }
            VStack(spacing: 0) {
                ForEach(groups) { g in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: g.symbol).frame(width: 22).foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(g.title).font(.headline)
                            Text(g.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Text(Format.bytes(size(g))).font(.callout.monospacedDigit().weight(.medium))
                    }
                    .padding(14)
                    if g.id != groups.last?.id { Divider() }
                }
            }
            .background(Color.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.orange.opacity(0.25)))
            Toggle("I understand these will need to be downloaded or recreated, and some can't be recovered once the Trash is emptied.", isOn: $understood)
                .toggleStyle(.checkbox).font(.callout)
            HStack {
                Text("Everything still goes to the Trash first.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { done(false) }.keyboardShortcut(.cancelAction)
                Button("Yes, move to Trash") { done(true) }
                    .buttonStyle(PrimaryButtonStyle()).disabled(!understood)
            }
        }
        .padding(26)
        .frame(width: 560)
    }
}
