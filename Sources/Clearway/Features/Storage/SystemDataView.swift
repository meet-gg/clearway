import SwiftUI
import ClearwayCore

// MARK: - Model

struct LibraryRow: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    let size: Int64
    let kind: LibraryKind
    let isDirectory: Bool
    var name: String { url.lastPathComponent }
}

@MainActor
final class SystemDataModel: ObservableObject {
    static let shared = SystemDataModel()
    let library = FileSizer.url("~/Library")

    @Published var top: [LibraryRow] = []
    /// Drill-down path below ~/Library (empty = top level).
    @Published var path: [LibraryRow] = []
    @Published var rows: [LibraryRow] = []
    @Published var scanning = false
    @Published var loadingLevel = false
    @Published var hasScanned = false

    @Published var snapshotCount = 0
    @Published var purgeable: Int64 = 0
    @Published var swapUsed: Int64 = 0
    @Published var thinning = false
    @Published var disk = DiskInfo.startup()

    private var cache: [URL: [LibraryRow]] = [:]

    var total: Int64 { top.reduce(0) { $0 + $1.size } }
    var safeBytes: Int64 { top.filter { $0.kind == .safe }.reduce(0) { $0 + $1.size } }
    var appDataBytes: Int64 { top.filter { $0.kind == .appData }.reduce(0) { $0 + $1.size } }
    var managedCount: Int { top.filter { $0.kind == .managed }.count }
    var biggest: LibraryRow? { top.max { $0.size < $1.size } }
    var levelTotal: Int64 { path.last?.size ?? total }

    func scan() async {
        guard !scanning else { return }
        scanning = true
        cache = [:]
        top = await load(library, parentKind: nil)
        path = []
        rows = top
        disk = DiskInfo.startup()
        await refreshManaged()
        scanning = false
        hasScanned = true
    }

    func refreshManaged() async {
        purgeable = DiskInfo.purgeable()
        async let tm = Shell.runAsync("/usr/bin/tmutil", ["listlocalsnapshots", "/"], timeout: 30)
        async let sw = Shell.runAsync("/usr/sbin/sysctl", ["vm.swapusage"], timeout: 10)
        let (t, s) = await (tm, sw)
        snapshotCount = LibraryClassifier.snapshotCount(tmutilOutput: t.output)
        swapUsed = LibraryClassifier.swapUsed(sysctlOutput: s.output) ?? 0
    }

    private func load(_ url: URL, parentKind: LibraryKind?) async -> [LibraryRow] {
        if let c = cache[url] { return c }
        let files = await FileSizer.childSizes(of: url)
        let out = files.filter { $0.size > 0 }.map { f in
            LibraryRow(url: f.url, size: f.size,
                       kind: parentKind.map { LibraryClassifier.kind(forChild: f.name, parent: $0) } ?? LibraryClassifier.kind(forTopLevel: f.name),
                       isDirectory: f.isDirectory)
        }
        cache[url] = out
        return out
    }

    func open(_ row: LibraryRow) async {
        guard row.isDirectory else { return }
        loadingLevel = true
        path.append(row)
        rows = await load(row.url, parentKind: row.kind)
        loadingLevel = false
    }

    func goTo(depth: Int) async {
        path = Array(path.prefix(depth))
        if let last = path.last { rows = await load(last.url, parentKind: last.kind) } else { rows = top }
    }

    func thinSnapshots() async {
        thinning = true
        let r = await Shell.runAsAdmin("/usr/bin/tmutil thinlocalsnapshots / 999999999999 4")
        await refreshManaged()
        thinning = false
        AppState.shared.refreshDisk()
        disk = DiskInfo.startup()
        AppState.shared.show(r.ok ? "Asked macOS to thin local snapshots" : "Snapshots weren't thinned")
    }
}

// MARK: - View

struct SystemDataView: View {
    @ObservedObject private var model = SystemDataModel.shared
    @State private var confirmThin = false

    var body: some View {
        ToolPage(title: "System Data", subtitle: "What macOS lumps into the grey System Data bar.",
                 rescan: { Task { await model.scan() } }, scanning: model.scanning) {
            if model.scanning || !model.hasScanned {
                ScanningView(title: "Measuring your Library…", detail: Format.path(model.library))
            } else {
                content
            }
        }
        .task { if !model.hasScanned { await model.scan() } }
        .alert("Thin local snapshots?", isPresented: $confirmThin) {
            Button("Cancel", role: .cancel) {}
            Button("Thin snapshots") { Task { await model.thinSnapshots() } }
        } message: {
            Text("macOS keeps hourly Time Machine snapshots on your disk and deletes them as space is needed. Thinning asks it to release them now. Your password is required, and thinned snapshots can't be restored from.")
        }
    }

    @ViewBuilder private var content: some View {
        let safeLabel = Format.bytes(model.safeBytes)
        HeroCard(
            eyebrow: "Inside your Library",
            value: Format.bytes(model.total),
            sentence: "Your Library holds app settings, caches and data macOS reports as System Data. Here's what each folder is for.",
            badge: "\(safeLabel) safe to clean", badgeSymbol: "sparkles",
            stats: [
                Stat(label: "Folders", value: "\(model.top.count)", caption: "measured"),
                Stat(label: "App data", value: Format.bytes(model.appDataBytes), caption: "kept by apps"),
                Stat(label: "Managed by macOS", value: "\(model.managedCount)", caption: model.managedCount == 1 ? "item" : "items"),
            ])

        HStack(spacing: 16) {
            InsightCard(title: "Safe to clean", value: safeLabel,
                        caption: "\(Format.percent(model.safeBytes, of: model.total)) of your Library is caches and logs. Clean Up removes them.",
                        fraction: frac(model.safeBytes, model.total))
            InsightCard(title: "Biggest folder", value: model.biggest?.name ?? "None",
                        caption: model.biggest.map { "\(Format.bytes($0.size)), \(Format.percent($0.size, of: model.total)) of your Library" } ?? "",
                        fraction: frac(model.biggest?.size ?? 0, model.total))
            InsightCard(title: "Disk", value: "\(Format.bytes(model.disk.free)) free",
                        caption: "\(Format.bytes(model.disk.used)) of \(Format.bytes(model.disk.total)) used on \(model.disk.name)",
                        fraction: model.disk.usedFraction)
        }

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                breadcrumb("Inside your Library", depth: 0, isLast: model.path.isEmpty)
                ForEach(Array(model.path.enumerated()), id: \.element.id) { i, p in
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    breadcrumb(p.name, depth: i + 1, isLast: i == model.path.count - 1)
                }
                Spacer()
                Text(Format.bytes(model.levelTotal)).font(.title3).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6)

            TableCard {
                TableHeader(columns: [("Name", nil), ("Type", 150), ("Share", 170), ("Size", 90), ("", 14)])
                if model.loadingLevel {
                    ProgressView().padding(30).frame(maxWidth: .infinity)
                } else if model.rows.isEmpty {
                    Text("Nothing here Clearway can read. Some folders need Full Disk Access.")
                        .foregroundStyle(.secondary).padding(30).frame(maxWidth: .infinity)
                } else {
                    ForEach(model.rows) { row in
                        LibraryRowView(row: row, levelTotal: model.levelTotal) {
                            Task { await model.open(row) }
                        }
                    }
                }
            }
        }

        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "Kept by macOS", trailing: "outside your Library")
            TableCard {
                ManagedRow(symbol: "clock.arrow.circlepath", title: "Local Time Machine snapshots",
                           detail: model.snapshotCount == 0
                               ? "No local snapshots right now. macOS makes them hourly while a backup disk is away."
                               : "\(model.snapshotCount) snapshot\(model.snapshotCount == 1 ? "" : "s") on your startup disk. macOS removes them on its own when space runs low.",
                           value: model.snapshotCount == 0 ? "None" : "\(model.snapshotCount)",
                           kind: model.snapshotCount > 0 ? .safe : .managed) {
                    if model.snapshotCount > 0 {
                        Button(model.thinning ? "Thinning…" : "Thin snapshots") { confirmThin = true }
                            .buttonStyle(SoftButtonStyle()).disabled(model.thinning)
                    }
                }
                ManagedRow(symbol: "icloud.and.arrow.down", title: "Purgeable space",
                           detail: "Files macOS can drop on demand, such as iCloud copies and old caches. Already counted as free when apps need room.",
                           value: Format.bytes(model.purgeable), kind: .managed) { EmptyView() }
                ManagedRow(symbol: "memorychip", title: "Swap",
                           detail: "Memory pages macOS moved to disk (/private/var/vm). It shrinks after a restart; it shouldn't be removed by hand.",
                           value: Format.bytes(model.swapUsed), kind: .managed) { EmptyView() }
                ManagedRow(symbol: "doc.on.doc", title: "Document versions",
                           detail: "Earlier versions apps save as you edit, stored in a protected system folder. macOS prunes them itself; measuring them needs administrator access.",
                           value: "Hidden", kind: .managed) { EmptyView() }
            }
        }
    }

    private func breadcrumb(_ title: String, depth: Int, isLast: Bool) -> some View {
        Button(title) { Task { await model.goTo(depth: depth) } }
            .buttonStyle(.plain)
            .font(isLast ? .title2.weight(.semibold) : .title3)
            .foregroundStyle(isLast ? .primary : .secondary)
            .disabled(isLast)
    }

    private func frac(_ a: Int64, _ b: Int64) -> Double { b > 0 ? Double(a) / Double(b) : 0 }
}

// MARK: - Pieces

extension LibraryKind {
    var tint: Color {
        switch self {
        case .safe: return Theme.accent
        case .appData: return Color(red: 0.45, green: 0.62, blue: 0.95)
        case .managed: return .secondary
        case .personal: return Theme.warn
        }
    }
}

private struct InsightCard: View {
    let title: String
    let value: String
    let caption: String
    let fraction: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).foregroundStyle(.secondary)
            Text(value).font(Theme.display(28)).lineLimit(1).minimumScaleFactor(0.6)
            ShareBar(fraction: fraction)
            Text(caption).font(.callout).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
        }
        .card(padding: 22)
    }
}

private struct LibraryRowView: View {
    let row: LibraryRow
    let levelTotal: Int64
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: row.isDirectory ? "folder.fill" : "doc.fill")
                    .foregroundStyle(row.kind.tint.opacity(0.8)).frame(width: 22)
                Text(row.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Pill(text: row.kind.label, tint: row.kind.tint).frame(width: 150, alignment: .leading)
            HStack(spacing: 8) {
                ShareBar(fraction: levelTotal > 0 ? Double(row.size) / Double(levelTotal) : 0, tint: row.kind.tint)
                Text(Format.percent(row.size, of: levelTotal)).font(.callout).monospacedDigit().foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
            }
            .frame(width: 170)
            Text(Format.bytes(row.size)).monospacedDigit().frame(width: 90, alignment: .leading)
            Image(systemName: "chevron.right").foregroundStyle(.tertiary).opacity(row.isDirectory ? 1 : 0).frame(width: 14)
        }
        .padding(.horizontal, 20).padding(.vertical, 11)
        .background(hover ? Theme.rowHover : .clear, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: open)
        .contextMenu {
            Button("Reveal in Finder") { Apps.reveal(row.url) }
            Button("Never touch this") { AppSettings.shared.addNeverTouch(row.url) }
        }
    }
}

private struct ManagedRow<Action: View>: View {
    let symbol: String
    let title: String
    let detail: String
    let value: String
    let kind: LibraryKind
    @ViewBuilder var action: () -> Action

    var body: some View {
        HStack(spacing: 16) {
            IconTile(symbol: symbol)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(title).font(.title3.weight(.medium))
                    Pill(text: kind.label, tint: kind.tint)
                }
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            action()
            Text(value).font(.title3.weight(.medium)).monospacedDigit().frame(minWidth: 80, alignment: .trailing)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }
}
