import SwiftUI
import AppKit
import ClearwayCore

@MainActor
final class ShredderModel: ObservableObject {
    static let shared = ShredderModel()

    enum Phase { case start, searching, results }
    @Published var phase: Phase = .start
    @Published var files: [SensitiveFile] = []
    @Published var selected: Set<URL> = []
    @Published var shredding = false

    var selection: [SensitiveFile] { files.filter { selected.contains($0.url) } }
    var selectedSize: Int64 { selection.reduce(0) { $0 + $1.size } }

    func find() {
        phase = .searching
        Task {
            let found = await Task.detached { SensitiveFinder.find() }.value
            // Keep anything the user added by hand.
            let manual = files.filter { $0.reason == Self.chosenReason }
            files = manual + found.filter { f in !manual.contains { $0.url == f.url } }
            selected = selected.intersection(Set(files.map(\.url)))
            phase = .results
        }
    }

    nonisolated static let chosenReason = "Chosen by you"

    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        panel.prompt = "Add"
        panel.message = "Choose files or folders to shred"
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task {
            let added = await Task.detached { () -> ([SensitiveFile], [String]) in
                var ok: [SensitiveFile] = [], refused: [String] = []
                for u in urls {
                    if Shredder.refusal(for: u) != nil { refused.append(u.lastPathComponent); continue }
                    let isDir = (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                    ok.append(SensitiveFile(url: u, size: FileSizer.size(of: u, excluding: []), reason: ShredderModel.chosenReason, isDirectory: isDir))
                }
                return (ok, refused)
            }.value
            for f in added.0 where !files.contains(where: { $0.url == f.url }) { files.insert(f, at: 0) }
            selected.formUnion(added.0.map(\.url))
            if !added.1.isEmpty { AppState.shared.show("Can't shred \(added.1.joined(separator: ", ")): protected by macOS") }
            phase = .results
        }
    }

    func toggle(_ f: SensitiveFile) {
        if selected.contains(f.url) { selected.remove(f.url) } else { selected.insert(f.url) }
    }

    func toggleAll() {
        selected = selected.count == files.count ? [] : Set(files.map(\.url))
    }

    func shred() {
        let urls = selection.map(\.url)
        guard !urls.isEmpty else { return }
        shredding = true
        Task {
            let o = await Task.detached { Shredder.shred(urls) }.value
            let failed = Set(o.failures.map { $0.0 })
            files.removeAll { urls.contains($0.url) && !FileManager.default.fileExists(atPath: $0.url.path) }
            selected = selected.filter { failed.contains($0) }
            shredding = false
            ActionLog.shared.increment("filesShredded", by: Int64(o.filesShredded))
            var msg = "Shredded \(o.filesShredded) file\(o.filesShredded == 1 ? "" : "s") (\(Format.bytes(o.bytes)))"
            if let f = o.failures.first { msg += " · couldn't shred \(f.0.lastPathComponent): \(f.1)" }
            AppState.shared.show(msg)
            AppState.shared.refreshDisk()
        }
    }
}

struct ShredderView: View {
    @ObservedObject private var model = ShredderModel.shared
    @State private var confirming = false

    var body: some View {
        ToolPage(title: "Shredder", subtitle: "Erase files so they're much harder to recover.") {
            switch model.phase {
            case .start:
                EmptyState(symbol: "scissors", title: "Find files",
                           message: "Look in Downloads, Desktop and Documents for files whose names suggest bank statements, tax forms, IDs, keys or recovery phrases. Or choose files yourself.",
                           primary: ("Find files", model.find), secondary: ("Choose files…", model.choose))
                caveat
            case .searching:
                ScanningView(title: "Looking for sensitive files…", detail: "Downloads, Desktop, Documents")
            case .results:
                results
            }
        } bar: {
            if model.phase == .results && !model.files.isEmpty {
                let n = model.selection.count
                ActionBar(summary: n == 0 ? "Select files to shred" : "\(n) selected · \(Format.bytes(model.selectedSize))",
                          actionTitle: model.shredding ? "Shredding…" : "Shred \(n == 0 ? "" : "\(n) ")file\(n == 1 ? "" : "s")",
                          enabled: n > 0 && !model.shredding, destructive: true) { confirming = true }
            }
        }
        .alert("Shred \(model.selection.count) item\(model.selection.count == 1 ? "" : "s")?", isPresented: $confirming) {
            Button("Shred", role: .destructive) { model.shred() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They're overwritten with random data and deleted right away, without going to the Trash. This can't be undone.")
        }
    }

    private var caveat: some View {
        ProtectionNote(symbol: "info.circle", text: "On SSDs with APFS, the drive may keep old copies of data elsewhere, so overwriting is best-effort. FileVault encryption is what really protects deleted files.")
    }

    @ViewBuilder
    private var results: some View {
        HStack(spacing: 10) {
            SectionTitle(title: "Files to shred", trailing: model.files.isEmpty ? nil : "\(model.files.count)")
            Spacer()
            Button("Choose files…", action: model.choose).buttonStyle(SoftButtonStyle())
            Button("Find again", action: model.find).buttonStyle(SoftButtonStyle())
        }
        caveat
        if model.files.isEmpty {
            EmptyState(symbol: "checkmark.circle", title: "No sensitive-looking files found",
                       message: "Nothing in Downloads, Desktop or Documents has a name that suggests personal or financial data. You can still choose files yourself.", big: false)
        } else {
            let all: CheckState = model.selected.isEmpty ? .off : (model.selection.count == model.files.count ? .on : .mixed)
            TableCard {
                TableHeader(columns: [("File", nil), ("Why it's here", 220), ("Size", 90), ("", 40)], allState: all, toggleAll: model.toggleAll)
                ForEach(model.files) { f in
                    let sel = model.selected.contains(f.url)
                    HStack(spacing: 16) {
                        CheckCircle(state: sel ? .on : .off).onTapGesture { model.toggle(f) }
                        AppIconTile(url: f.url, size: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.url.lastPathComponent).font(.body.weight(.medium)).lineLimit(1)
                            ProtectionPath(url: f.url)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(f.reason).foregroundStyle(.secondary).lineLimit(2).frame(width: 220, alignment: .leading)
                        Text(Format.bytes(f.size)).monospacedDigit().frame(width: 90, alignment: .leading)
                        ProtectionRevealButton(url: f.url).frame(width: 40)
                    }
                    .padding(.horizontal, 20).padding(.vertical, 8)
                    .background(sel ? Theme.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                    .onTapGesture { model.toggle(f) }
                }
            }
        }
    }
}
