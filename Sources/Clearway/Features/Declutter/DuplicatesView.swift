import SwiftUI
import ClearwayCore

@MainActor
final class DuplicatesModel: ObservableObject {
    static let shared = DuplicatesModel()

    @Published var groups: [DuplicateGroup] = []
    @Published var scanning = false
    @Published var scanned = false
    @Published var phase = ""
    @Published var detail = ""
    @Published var fraction: Double? = nil
    @Published var working = false
    @Published var selection: Set<URL> = []
    @Published var expanded: Set<String> = []

    func scan() {
        guard !scanning else { return }
        scanning = true
        phase = "Listing files of 1 MB or more…"
        detail = ""
        fraction = nil
        Task {
            let found = await Task.detached(priority: .userInitiated) { () -> [DuplicateGroup] in
                let files = HomeWalker.walk(roots: [FileSizer.home], minSize: DuplicateFinder.minimumSize, progress: { url, _ in
                    let p = Format.path(url.deletingLastPathComponent())
                    Task { @MainActor in DuplicatesModel.shared.detail = p }
                })
                let n = files.count
                await MainActor.run {
                    DuplicatesModel.shared.phase = "Comparing \(n) files…"
                    DuplicatesModel.shared.detail = ""
                    DuplicatesModel.shared.fraction = 0
                }
                var last = 0.0
                return DuplicateFinder.find(files, progress: { f in
                    guard f - last > 0.01 || f >= 1 else { return }
                    last = f
                    Task { @MainActor in DuplicatesModel.shared.fraction = f }
                })
            }.value
            groups = found
            selection = Set(found.flatMap(DuplicateFinder.defaultSelection))
            expanded = []
            scanning = false
            scanned = true
        }
    }

    var totalCopies: Int { groups.reduce(0) { $0 + $1.files.count } }
    var wasted: Int64 { groups.reduce(0) { $0 + $1.wasted } }

    var selectedFiles: [FoundFile] { groups.flatMap { $0.files.filter { selection.contains($0.url) } } }

    func toggle(_ url: URL, in group: DuplicateGroup) {
        selection = DuplicateFinder.toggle(url, in: group, selection: selection)
    }

    func groupState(_ g: DuplicateGroup) -> CheckState {
        let n = g.files.filter { selection.contains($0.url) }.count
        return n == 0 ? .off : (n >= g.files.count - 1 ? .on : .mixed)
    }

    func toggleGroup(_ g: DuplicateGroup) {
        let members = Set(g.files.map(\.url))
        if groupState(g) == .off {
            selection.formUnion(DuplicateFinder.defaultSelection(g))
        } else {
            selection.subtract(members)
        }
    }

    func toggleAll() {
        if selection.isEmpty { selection = Set(groups.flatMap(DuplicateFinder.defaultSelection)) } else { selection.removeAll() }
    }

    func trashSelected() {
        guard !working, DuplicateFinder.keepsOne(groups, selection: selection) else { return }
        let chosen = selectedFiles
        guard !chosen.isEmpty else { return }
        working = true
        Task {
            let outcome = await TrashService.trash(chosen, tool: "Duplicates")
            AppState.shared.showRemoved(outcome)
            let gone = Set(outcome.records.map(\.original))
            for i in groups.indices { groups[i].files.removeAll { gone.contains($0.url.path) } }
            groups.removeAll { $0.files.count < 2 }
            selection.removeAll()
            working = false
        }
    }
}

struct DuplicatesView: View {
    @ObservedObject private var model = DuplicatesModel.shared
    @State private var confirming = false

    var body: some View {
        ToolPage(title: "Duplicates", subtitle: "Identical copies of the same file.",
                 rescan: model.scanned ? { model.scan() } : nil, scanning: model.scanning) {
            if !model.scanned {
                DCProgressCard(title: model.phase, detail: model.detail, fraction: model.fraction)
            } else if model.groups.isEmpty {
                EmptyState(symbol: "doc.on.doc", title: "No duplicates",
                           message: "No identical files of 1 MB or more were found in your home folder.", big: false)
            } else {
                HeroCard(eyebrow: "Space taken by extra copies",
                         value: Format.bytes(model.wasted),
                         sentence: "Files are compared byte for byte, so only true copies are listed. One copy of each file is always kept.",
                         stats: [
                            Stat(label: "Groups", value: "\(model.groups.count)", caption: "identical files"),
                            Stat(label: "Copies", value: "\(model.totalCopies)", caption: "in total"),
                            Stat(label: "Wasted", value: Format.bytes(model.wasted), caption: "by extras"),
                         ])
                list
            }
        } bar: {
            let sel = model.selectedFiles
            if !sel.isEmpty {
                ActionBar(summary: "\(sel.count) cop\(sel.count == 1 ? "y" : "ies") selected · \(Format.bytes(sel.reduce(0) { $0 + $1.size }))",
                          actionTitle: model.working ? "Moving…" : "Move to Trash", enabled: !model.working, destructive: true) { confirming = true }
            }
        }
        .onAppear { if !model.scanned && !model.scanning { model.scan() } }
        .alert("Move extra copies to the Trash?", isPresented: $confirming) {
            Button("Move to Trash", role: .destructive) { model.trashSelected() }
            Button("Cancel", role: .cancel) {}
        } message: {
            let sel = model.selectedFiles
            Text(confirmMessage(count: sel.count, size: sel.reduce(0) { $0 + $1.size }))
        }
    }

    private var list: some View {
        let shown = Array(model.groups.prefix(300))
        return VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: "Duplicate groups", trailing: "\(model.groups.count)")
            TableCard {
                TableHeader(columns: [("Name", nil), ("Copies", 80), ("Each", 90), ("Wasted", 90), ("", 12)],
                            allState: model.selection.isEmpty ? .off : .mixed) { model.toggleAll() }
                ForEach(shown) { g in
                    groupRow(g)
                    if model.expanded.contains(g.id) {
                        ForEach(g.files, id: \.url) { f in copyRow(f, group: g) }
                    }
                }
                if model.groups.count > shown.count {
                    Text("Showing the \(shown.count) groups that waste the most space.").foregroundStyle(.secondary).padding(12)
                }
            }
        }
    }

    private func groupRow(_ g: DuplicateGroup) -> some View {
        let open = model.expanded.contains(g.id)
        let state = model.groupState(g)
        return HStack(spacing: 16) {
            CheckCircle(state: state).onTapGesture { model.toggleGroup(g) }
            HStack(spacing: 12) {
                DCFileIcon(url: g.files[0].url, size: 32)
                Text(g.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(g.files.count)").foregroundStyle(.secondary).frame(width: 80, alignment: .leading)
            Text(Format.bytes(g.copySize)).monospacedDigit().foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
            Text(Format.bytes(g.wasted)).font(.body.weight(.semibold)).monospacedDigit().frame(width: 90, alignment: .leading)
            Image(systemName: "chevron.right").rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(.tertiary).frame(width: 12)
        }
        .padding(.horizontal, 20).padding(.vertical, 9)
        .background(state != .off ? Theme.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeOut(duration: 0.15)) {
                if open { model.expanded.remove(g.id) } else { model.expanded.insert(g.id) }
            }
        }
    }

    private func copyRow(_ f: FoundFile, group g: DuplicateGroup) -> some View {
        let selected = model.selection.contains(f.url)
        let othersSelected = g.files.filter { $0.url != f.url && model.selection.contains($0.url) }.count
        let lastKept = !selected && othersSelected == g.files.count - 1
        return HStack(spacing: 14) {
            Color.clear.frame(width: 22)
            CheckCircle(state: selected ? .on : .off)
                .opacity(lastKept ? 0.35 : 1)
                .onTapGesture { model.toggle(f.url, in: g) }
                .help(lastKept ? "One copy is always kept" : "")
            VStack(alignment: .leading, spacing: 2) {
                Text(Format.path(f.url.deletingLastPathComponent())).lineLimit(1).truncationMode(.middle)
                Text("Modified \(Format.relative(f.modified))").font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !selected { Pill(text: "Keep", tint: Theme.accent) } else { Pill(text: "Trash", tint: Theme.danger) }
            DCRevealButton(url: f.url)
        }
        .padding(.leading, 20).padding(.trailing, 46).padding(.vertical, 6)
    }
}
