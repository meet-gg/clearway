import SwiftUI
import ClearwayCore

@MainActor
final class CloudCleanupModel: ObservableObject {
    static let shared = CloudCleanupModel()

    @Published var providers: [CloudProviderResult] = []
    @Published var scanning = false
    @Published var scanned = false
    @Published var detail = ""
    @Published var working = false
    @Published var selection: Set<URL> = []
    @Published var expanded: Set<String> = []

    func scan() {
        guard !scanning else { return }
        scanning = true
        detail = ""
        Task {
            let found = await Task.detached(priority: .userInitiated) {
                CloudScanner.scan(progress: { name in Task { @MainActor in CloudCleanupModel.shared.detail = name } })
            }.value
            providers = found
            selection = selection.filter { u in found.contains { $0.files.contains { $0.url == u } } }
            expanded = Set(found.filter { !$0.files.isEmpty }.prefix(1).map(\.id))
            scanning = false
            scanned = true
        }
    }

    var total: Int64 { providers.reduce(0) { $0 + $1.size } }
    var fileCount: Int { providers.reduce(0) { $0 + $1.files.count } }
    var selectedFiles: [FoundFile] { providers.flatMap { $0.files.filter { selection.contains($0.url) } } }

    func state(_ p: CloudProviderResult) -> CheckState {
        dcCheckState(selected: p.files.filter { selection.contains($0.url) }.count, total: p.files.count)
    }

    func toggleProvider(_ p: CloudProviderResult) {
        let urls = p.files.map(\.url)
        if state(p) == .on { selection.subtract(urls) } else { selection.formUnion(urls) }
    }

    func makeOnlineOnly() {
        let chosen = selectedFiles
        guard !chosen.isEmpty, !working else { return }
        working = true
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { CloudScanner.makeOnlineOnly(chosen) }.value
            let done = Set(outcome.evicted)
            for i in providers.indices { providers[i].files.removeAll { done.contains($0.url) } }
            selection.subtract(done)
            AppState.shared.refreshDisk()
            var msg = "Made \(outcome.evicted.count) file\(outcome.evicted.count == 1 ? "" : "s") online-only · \(Format.bytes(outcome.freed)) freed"
            if !outcome.failures.isEmpty { msg += " · \(outcome.failures.count) skipped" }
            if outcome.evicted.isEmpty, let f = outcome.failures.first { msg = "Couldn't free \(f.0.lastPathComponent): \(f.1)" }
            AppState.shared.show(msg)
            working = false
        }
    }
}

struct CloudCleanupView: View {
    @ObservedObject private var model = CloudCleanupModel.shared
    @State private var confirming = false

    var body: some View {
        ToolPage(title: "Cloud Cleanup", subtitle: "Free local copies of files already safe in the cloud.",
                 rescan: model.scanned ? { model.scan() } : nil, scanning: model.scanning) {
            if model.scanning {
                DCProgressCard(title: "Checking your cloud folders…", detail: model.detail)
            } else if !model.scanned {
                EmptyState(symbol: "icloud.and.arrow.down",
                           title: "Keep files in the cloud, not on your disk",
                           message: "Clearway finds files in iCloud Drive, Dropbox, Google Drive and OneDrive that are fully uploaded but also stored on this Mac. Making them online-only removes the local copy; the file stays in the cloud and downloads again when you open it. Nothing is deleted.",
                           primary: ("Check cloud folders", { model.scan() }))
            } else if model.providers.isEmpty {
                EmptyState(symbol: "icloud.slash", title: "No cloud folders",
                           message: "iCloud Drive and File Provider services such as Dropbox or Google Drive weren't found on this Mac.", big: false)
            } else {
                HeroCard(eyebrow: "Downloaded copies of cloud files",
                         value: Format.bytes(model.total),
                         sentence: "\(model.fileCount) files of 256 KB or more could be made online-only without losing anything.",
                         stats: [
                            Stat(label: "Services", value: "\(model.providers.count)", caption: "found"),
                            Stat(label: "Files", value: "\(model.fileCount)", caption: "stored locally"),
                            Stat(label: "Selected", value: Format.bytes(model.selectedFiles.reduce(0) { $0 + $1.size }), caption: "\(model.selection.count) files"),
                         ])
                SectionTitle(title: "By service", trailing: "\(model.providers.count)")
                TableCard {
                    TableHeader(columns: [("Service", nil), ("Files", 80), ("Size", 90), ("", 12)])
                    ForEach(model.providers) { p in
                        providerRow(p)
                        if model.expanded.contains(p.id) {
                            ForEach(p.files.prefix(200), id: \.url) { f in fileRow(f, root: p.root) }
                            if p.files.count > 200 {
                                Text("Showing the 200 largest files. Ticking the service selects all \(p.files.count).")
                                    .foregroundStyle(.secondary).padding(.leading, 76).padding(.vertical, 8)
                            }
                        }
                    }
                }
            }
        } bar: {
            let sel = model.selectedFiles
            if !sel.isEmpty {
                ActionBar(summary: "\(sel.count) file\(sel.count == 1 ? "" : "s") selected · \(Format.bytes(sel.reduce(0) { $0 + $1.size })) to free",
                          actionTitle: model.working ? "Working…" : "Make online-only", enabled: !model.working) { confirming = true }
            }
        }
        .alert("Make selected files online-only?", isPresented: $confirming) {
            Button("Make online-only") { model.makeOnlineOnly() }
            Button("Cancel", role: .cancel) {}
        } message: {
            let sel = model.selectedFiles
            Text("The local copies of \(sel.count) file\(sel.count == 1 ? "" : "s") (\(Format.bytes(sel.reduce(0) { $0 + $1.size }))) will be removed from this Mac. They stay in the cloud and download again when opened, which needs an internet connection.")
        }
    }

    private func providerRow(_ p: CloudProviderResult) -> some View {
        let open = model.expanded.contains(p.id)
        return HStack(spacing: 16) {
            CheckCircle(state: model.state(p)).onTapGesture { model.toggleProvider(p) }
                .opacity(p.files.isEmpty ? 0.3 : 1)
            HStack(spacing: 12) {
                IconTile(symbol: p.symbol, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name).font(.title3.weight(.medium)).lineLimit(1)
                    Text(Format.path(p.root)).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(p.files.count)").foregroundStyle(.secondary).frame(width: 80, alignment: .leading)
            Text(Format.bytes(p.size)).font(.body.weight(.semibold)).monospacedDigit().frame(width: 90, alignment: .leading)
            Image(systemName: "chevron.right").rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(.tertiary).frame(width: 12)
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !p.files.isEmpty else { return }
            withAnimation(.easeOut(duration: 0.15)) {
                if open { model.expanded.remove(p.id) } else { model.expanded.insert(p.id) }
            }
        }
    }

    private func fileRow(_ f: FoundFile, root: URL) -> some View {
        let selected = model.selection.contains(f.url)
        let rel = f.url.deletingLastPathComponent().path.replacingOccurrences(of: root.path, with: "")
        return HStack(spacing: 14) {
            Color.clear.frame(width: 22)
            CheckCircle(state: selected ? .on : .off).onTapGesture {
                if selected { model.selection.remove(f.url) } else { model.selection.insert(f.url) }
            }
            DCFileIcon(url: f.url, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(f.name).lineLimit(1).truncationMode(.middle)
                Text(rel.isEmpty ? "/" : rel).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(Format.bytes(f.size)).monospacedDigit().frame(width: 90, alignment: .leading)
            DCRevealButton(url: f.url)
        }
        .padding(.leading, 20).padding(.trailing, 20).padding(.vertical, 5)
        .background(selected ? Theme.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 10))
    }
}
