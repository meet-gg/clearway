import SwiftUI
import ClearwayCore

@MainActor
final class ExtensionsModel: ObservableObject {
    static let shared = ExtensionsModel()
    @Published private(set) var items: [AddOn] = []
    @Published private(set) var scanning = false
    @Published private(set) var scanned = false

    func scan() {
        guard !scanning else { return }
        scanning = true
        Task {
            items = await Task.detached(priority: .userInitiated) { ExtensionScanner.scanAll() }.value
            scanning = false
            scanned = true
        }
    }

    func trash(_ a: AddOn) {
        guard let url = a.url else { return }
        Task {
            let outcome = await TrashService.trash([FoundFile(url: url, size: a.size, isDirectory: true)], tool: "Extensions")
            AppState.shared.showRemoved(outcome)
            if !outcome.records.isEmpty { items.removeAll { $0.id == a.id } }
        }
    }
}

struct ExtensionsView: View {
    @StateObject private var model = ExtensionsModel.shared
    @State private var confirm: AddOn?

    private var grouped: [(AddOn.Category, [AddOn])] {
        let d = Dictionary(grouping: model.items, by: \.category)
        return AddOn.Category.allCases.compactMap { c in
            guard let list = d[c], !list.isEmpty else { return nil }
            return (c, list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending })
        }
    }

    var body: some View {
        ToolPage(title: "Extensions", subtitle: "Browser extensions and system plug-ins in one place.",
                 rescan: model.scan, scanning: model.scanning) {
            if !model.scanned {
                ScanningView(title: "Looking for extensions…")
            } else if model.items.isEmpty {
                EmptyState(symbol: "puzzlepiece.extension", title: "No extensions found",
                           message: "Clearway didn't find third-party browser extensions or system plug-ins. Browser folders may need Full Disk Access to be read.",
                           big: false)
            } else {
                HeroCard(eyebrow: "Extensions", value: "\(model.items.count) found",
                         sentence: "Add-ons slow things down a little each. Keep the ones you use.",
                         stats: [
                            Stat(label: "Browser", value: "\(count([.safari, .chromium, .firefox]))"),
                            Stat(label: "App extensions", value: "\(count([.appExtensions]))"),
                            Stat(label: "System plug-ins", value: "\(count([.quickLook, .spotlight, .internetPlugins, .inputMethods, .screenSavers, .prefPanes]))"),
                            Stat(label: "Total size", value: Format.bytes(model.items.reduce(0) { $0 + $1.size })),
                         ])
                ForEach(grouped, id: \.0) { cat, list in
                    VStack(alignment: .leading, spacing: 10) {
                        SectionTitle(title: cat.rawValue, trailing: "\(list.count)")
                        Text(cat.explanation).foregroundStyle(.secondary).padding(.horizontal, 6)
                        TableCard {
                            TableHeader(columns: [("Name", nil), ("Where", 220), ("Version", 100), ("Size", 90), ("", 190)])
                            ForEach(list) { a in row(a) }
                        }
                    }
                }
            }
        }
        .onAppear { if !model.scanned { model.scan() } }
        .confirmationDialog("Move \(confirm?.name ?? "") to the Trash?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) { if let c = confirm { model.trash(c) }; confirm = nil }
            Button("Cancel", role: .cancel) { confirm = nil }
        } message: {
            Text(confirm.map { confirmMessage(count: 1, size: $0.size) } ?? "")
        }
    }

    private func count(_ cats: Set<AddOn.Category>) -> Int { model.items.filter { cats.contains($0.category) }.count }

    private func row(_ a: AddOn) -> some View {
        let hostRunning = a.hostBundleID.map(Apps.isRunning) ?? false
        return HStack(spacing: 16) {
            HStack(spacing: 12) {
                AddOnIcon(addOn: a)
                VStack(alignment: .leading, spacing: 2) {
                    Text(a.name).font(.body.weight(.medium)).lineLimit(1)
                    Text(a.identifier).font(.caption).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(a.host).foregroundStyle(.secondary).lineLimit(1).frame(width: 220, alignment: .leading)
            Text(a.version.isEmpty ? "—" : a.version).foregroundStyle(.secondary).lineLimit(1).frame(width: 100, alignment: .leading)
            Text(Format.bytes(a.size)).monospacedDigit().frame(width: 90, alignment: .leading)
            HStack(spacing: 8) {
                if let u = a.url { Button("Reveal") { Apps.reveal(u) }.buttonStyle(.borderless) }
                if a.isUserItem {
                    Button("Move to Trash") { confirm = a }
                        .buttonStyle(SoftButtonStyle())
                        .disabled(hostRunning)
                        .help(hostRunning ? "Quit the browser first" : "Moves it to the Trash. You can put it back.")
                }
            }
            .frame(width: 190, alignment: .trailing)
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
    }
}

struct AddOnIcon: View {
    let addOn: AddOn
    var body: some View {
        Group {
            if let i = addOn.iconURL, let img = NSImage(contentsOf: i) {
                Image(nsImage: img).resizable().interpolation(.high)
            } else if let u = addOn.appURL, FileManager.default.fileExists(atPath: u.path) {
                Image(nsImage: Apps.icon(for: u)).resizable()
            } else {
                Image(systemName: addOn.category.symbol).foregroundStyle(.secondary)
            }
        }
        .frame(width: 30, height: 30)
    }
}
