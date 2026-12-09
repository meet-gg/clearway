import SwiftUI
import ClearwayCore

struct LargeFile: Identifiable, Hashable, Sendable {
    var id: URL { file.url }
    let file: FoundFile
    let kind: FileKind
    /// Spotlight's last-opened date, if known.
    let opened: Date?
    var lastTouched: Date? { opened ?? file.modified }
}

@MainActor
final class LargeFilesModel: ObservableObject {
    static let shared = LargeFilesModel()

    enum SizeFilter: Int64, CaseIterable { case mb50 = 52_428_800, mb100 = 104_857_600, mb500 = 524_288_000, gb1 = 1_073_741_824
        var label: String { switch self { case .mb50: return "50 MB+"; case .mb100: return "100 MB+"; case .mb500: return "500 MB+"; case .gb1: return "1 GB+" } }
    }
    enum AgeFilter: Hashable { case any, sixMonths, year
        var label: String { switch self { case .any: return "Any time"; case .sixMonths: return "6 months+"; case .year: return "1 year+" } }
        var seconds: TimeInterval { switch self { case .any: return 0; case .sixMonths: return dcSixMonths; case .year: return 365 * 86_400 } }
    }

    @Published var files: [LargeFile] = []
    @Published var scanning = false
    @Published var scanned = false
    @Published var progress = ""
    @Published var foundSoFar = 0
    @Published var working = false

    @Published var sizeFilter: SizeFilter = .mb50
    @Published var kindFilter: FileKind? = nil
    @Published var ageFilter: AgeFilter = .any
    @Published var selection: Set<URL> = []

    private var task: Task<Void, Never>?

    func scan() {
        guard !scanning else { return }
        scanning = true
        progress = "Starting…"
        foundSoFar = 0
        task = Task {
            let found = await Task.detached(priority: .userInitiated) { () -> [LargeFile] in
                let walked = HomeWalker.walk(roots: [FileSizer.home], minSize: SizeFilter.mb50.rawValue, progress: { url, n in
                    let p = Format.path(url.deletingLastPathComponent())
                    Task { @MainActor in
                        LargeFilesModel.shared.progress = p
                        LargeFilesModel.shared.foundSoFar = n
                    }
                }, isCancelled: { Task.isCancelled })
                return walked.map { w in
                    LargeFile(file: w.found, kind: FileKind.classify(w.url), opened: FileSizer.lastUsed(w.url))
                }
                .sorted { $0.file.size > $1.file.size }
            }.value
            files = found
            selection = selection.filter { u in found.contains { $0.id == u } }
            scanning = false
            scanned = true
        }
    }

    var visible: [LargeFile] {
        let now = Date()
        return files.filter { f in
            guard f.file.size >= sizeFilter.rawValue else { return false }
            if let k = kindFilter, f.kind != k { return false }
            if ageFilter != .any {
                guard let d = f.lastTouched, now.timeIntervalSince(d) >= ageFilter.seconds else { return false }
            }
            return true
        }
    }

    var forgotten: [LargeFile] {
        let cutoff = Date().addingTimeInterval(-dcSixMonths)
        return files.filter { ($0.lastTouched ?? .distantPast) < cutoff }
    }

    var selectedFiles: [FoundFile] { files.filter { selection.contains($0.id) }.map(\.file) }

    func trashSelected() {
        let chosen = selectedFiles
        guard !chosen.isEmpty, !working else { return }
        working = true
        Task {
            let outcome = await TrashService.trash(chosen, tool: "Large & Old Files")
            AppState.shared.showRemoved(outcome)
            let gone = Set(outcome.records.map(\.original))
            files.removeAll { gone.contains($0.file.url.path) }
            selection.removeAll()
            working = false
        }
    }
}

struct LargeFilesView: View {
    @ObservedObject private var model = LargeFilesModel.shared
    @State private var confirming = false

    var body: some View {
        ToolPage(title: "Large & Old Files", subtitle: "Big files you may have forgotten about.",
                 rescan: model.scanned ? { model.scan() } : nil, scanning: model.scanning) {
            if !model.scanned {
                DCProgressCard(title: "Looking through your home folder… \(model.foundSoFar) big files so far", detail: model.progress)
            } else {
                hero
                filters
                table
            }
        } bar: {
            let sel = model.selectedFiles
            if !sel.isEmpty {
                ActionBar(summary: "\(sel.count) file\(sel.count == 1 ? "" : "s") selected · \(Format.bytes(sel.reduce(0) { $0 + $1.size }))",
                          actionTitle: model.working ? "Moving…" : "Move to Trash", enabled: !model.working, destructive: true) { confirming = true }
            }
        }
        .onAppear { if !model.scanned && !model.scanning { model.scan() } }
        .alert("Move selected files to the Trash?", isPresented: $confirming) {
            Button("Move to Trash", role: .destructive) { model.trashSelected() }
            Button("Cancel", role: .cancel) {}
        } message: {
            let sel = model.selectedFiles
            Text(confirmMessage(count: sel.count, size: sel.reduce(0) { $0 + $1.size }))
        }
    }

    private var hero: some View {
        let total = model.files.reduce(0) { $0 + $1.file.size }
        let forgotten = model.forgotten
        let sel = model.selectedFiles
        return HeroCard(eyebrow: "Large files in your home folder",
                        value: Format.bytes(total),
                        sentence: "\(model.files.count) files of 50 MB or more, outside your Library and app folders.",
                        stats: [
                            Stat(label: "Files", value: "\(model.files.count)", caption: "found"),
                            Stat(label: "Forgotten", value: Format.bytes(forgotten.reduce(0) { $0 + $1.file.size }), caption: "\(forgotten.count) untouched in 6 months"),
                            Stat(label: "Selected", value: Format.bytes(sel.reduce(0) { $0 + $1.size }), caption: "\(sel.count) file\(sel.count == 1 ? "" : "s")"),
                        ])
    }

    private var filters: some View {
        HStack(spacing: 10) {
            DCMenu(label: "Size:", options: LargeFilesModel.SizeFilter.allCases.map { ($0, $0.label) }, selection: $model.sizeFilter)
            DCMenu(label: "Type:", options: [(FileKind?.none, "All")] + FileKind.allCases.map { (FileKind?.some($0), $0.filterLabel) }, selection: $model.kindFilter)
            DCMenu(label: "Last used:", options: [LargeFilesModel.AgeFilter.any, .sixMonths, .year].map { ($0, $0.label) }, selection: $model.ageFilter)
            Spacer()
        }
    }

    private var table: some View {
        let list = model.visible
        let shown = Array(list.prefix(500))
        let selectedVisible = list.filter { model.selection.contains($0.id) }.count
        return VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: "Files", trailing: "\(list.count)")
            if list.isEmpty {
                EmptyState(symbol: "doc.text.magnifyingglass", title: "Nothing matches",
                           message: model.files.isEmpty ? "No files of 50 MB or more were found in your home folder." : "Try a smaller size, another type or any age.", big: false)
            } else {
                TableCard {
                    TableHeader(columns: [("Name", nil), ("Kind", 110), ("Folder", 210), ("Last used", 170), ("Size", 80), ("", 24)],
                                allState: dcCheckState(selected: selectedVisible, total: list.count)) {
                        let ids = list.map(\.id)
                        if selectedVisible == list.count { model.selection.subtract(ids) } else { model.selection.formUnion(ids) }
                    }
                    ForEach(shown) { f in
                        LargeFileRow(item: f, selected: model.selection.contains(f.id)) {
                            if model.selection.contains(f.id) { model.selection.remove(f.id) } else { model.selection.insert(f.id) }
                        }
                    }
                    if list.count > shown.count {
                        Text("Showing the \(shown.count) largest. Narrow the filters to see the rest.")
                            .foregroundStyle(.secondary).padding(12)
                    }
                }
            }
        }
    }
}

private struct LargeFileRow: View {
    let item: LargeFile
    let selected: Bool
    let toggle: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 16) {
            CheckCircle(state: selected ? .on : .off).onTapGesture(perform: toggle)
            HStack(spacing: 12) {
                DCFileIcon(url: item.file.url, size: 32)
                Text(item.file.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Pill(text: item.kind.label, tint: item.kind == .other ? .secondary : Theme.accent)
                .frame(width: 110, alignment: .leading)
            Text(Format.path(item.file.url.deletingLastPathComponent()))
                .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                .frame(width: 210, alignment: .leading)
                .help(item.file.url.path)
            Text(lastUsed).lineLimit(1).foregroundStyle(.secondary).frame(width: 170, alignment: .leading)
            Text(Format.bytes(item.file.size)).font(.body.weight(.semibold)).monospacedDigit().frame(width: 80, alignment: .leading)
            DCRevealButton(url: item.file.url).frame(width: 24)
        }
        .padding(.horizontal, 20).padding(.vertical, 9)
        .background(selected ? Theme.selectedRow : (hover ? Theme.rowHover : .clear), in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: toggle)
    }

    private var lastUsed: String {
        if let o = item.opened { return "Opened \(Format.relative(o))" }
        if let m = item.file.modified { return "Modified \(Format.relative(m))" }
        return "Unknown"
    }
}
