import SwiftUI
import ClearwayCore

// MARK: - Model

@MainActor
final class StorageMapModel: ObservableObject {
    static let shared = StorageMapModel()
    let home = FileSizer.home

    /// Folders drilled into below home (empty = home).
    @Published var path: [URL] = []
    @Published var entries: [MapEntry] = []
    @Published var scanning = false
    @Published var hasScanned = false
    @Published var growth: [(entry: MapEntry, delta: Int64)] = []

    private var cache: [URL: [MapEntry]] = [:]
    /// Sizes from the previous session, loaded once so every level compares against the same baseline.
    private let previous: StorageSnapshot?
    private var current: StorageSnapshot

    init() {
        let prev = StorageSnapshot.load()
        previous = prev
        current = StorageSnapshot(date: Date(), sizes: prev?.sizes ?? [:])
    }

    var currentURL: URL { path.last ?? home }
    var levelTotal: Int64 { entries.reduce(0) { $0 + $1.size } }
    var previousDate: Date? { previous?.date }
    var unused: [MapEntry] { entries.filter { $0.isUnused() } }

    func scan(force: Bool = false) async {
        if force { cache = [:] }
        await load(currentURL)
    }

    private func load(_ url: URL) async {
        if let c = cache[url] {
            entries = c
            computeGrowth()
            return
        }
        scanning = true
        let result = await StorageScanner.children(of: url)
        // Ignore a result that arrives after the user navigated elsewhere.
        cache[url] = result
        if url == currentURL { entries = result }
        scanning = false
        hasScanned = true
        record(result)
        computeGrowth()
    }

    private func record(_ list: [MapEntry]) {
        for e in list { current.sizes[e.url.path] = e.size }
        current.date = Date()
        let snap = current
        Task.detached { snap.save() }
    }

    private func computeGrowth() {
        guard let previous else { growth = []; return }
        let now = Dictionary(uniqueKeysWithValues: entries.map { ($0.url.path, $0.size) })
        let deltas = StorageSnapshot.growth(previous: previous.sizes, current: now, minimum: 10 * 1024 * 1024)
        let byPath = Dictionary(uniqueKeysWithValues: entries.map { ($0.url.path, $0) })
        growth = deltas.prefix(10).compactMap { d in byPath[d.path].map { ($0, d.delta) } }
    }

    func open(_ e: MapEntry) async {
        guard e.isDirectory else { return }
        path.append(e.url)
        await load(e.url)
    }

    func goTo(depth: Int) async {
        path = Array(path.prefix(depth))
        await load(currentURL)
    }

    func neverTouch(_ e: MapEntry) {
        AppSettings.shared.addNeverTouch(e.url)
        remove(e.url)
    }

    func trash(_ e: MapEntry) async {
        let outcome = await TrashService.trash([FoundFile(url: e.url, size: e.size, modified: e.newest, isDirectory: e.isDirectory)], tool: "Storage Map")
        AppState.shared.showRemoved(outcome)
        if !outcome.records.isEmpty { remove(e.url) }
    }

    /// Drops an item from the current level and forgets cached sizes of its ancestors.
    private func remove(_ url: URL) {
        entries.removeAll { $0.url == url }
        cache[currentURL] = entries
        for p in [home] + path.dropLast() { cache[p] = nil }
        computeGrowth()
    }
}

// MARK: - View

struct StorageMapView: View {
    @ObservedObject private var model = StorageMapModel.shared
    @State private var pendingTrash: MapEntry?

    var body: some View {
        ToolPage(title: "Storage Map", subtitle: "Every folder drawn to the size it really takes.",
                 rescan: { Task { await model.scan(force: true) } }, scanning: model.scanning) {
            breadcrumbs
            if model.scanning && model.entries.isEmpty || !model.hasScanned {
                ScanningView(title: "Measuring \(model.currentURL.lastPathComponent)…", detail: Format.path(model.currentURL))
            } else if model.entries.isEmpty {
                EmptyState(symbol: "square.grid.3x3", title: "Nothing to show", message: "This folder is empty, or Clearway can't read it without Full Disk Access.", big: false)
            } else {
                TreemapCanvas(entries: model.entries, depth: model.path.count,
                              open: { e in Task { await model.open(e) } },
                              neverTouch: model.neverTouch, trash: { pendingTrash = $0 })
                    .frame(height: 480)
                    .overlay { if model.scanning { ProgressView().controlSize(.large) } }
                legend
                lists
            }
        }
        .task { if !model.hasScanned { await model.scan() } }
        .alert("Move \(pendingTrash?.name ?? "") to the Trash?", isPresented: Binding(get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } })) {
            Button("Cancel", role: .cancel) { pendingTrash = nil }
            Button("Move to Trash", role: .destructive) {
                if let e = pendingTrash { Task { await model.trash(e) } }
                pendingTrash = nil
            }
        } message: {
            Text(confirmMessage(count: 1, size: pendingTrash?.size ?? 0))
        }
    }

    private var breadcrumbs: some View {
        HStack(spacing: 6) {
            crumb("Home", depth: 0, isLast: model.path.isEmpty)
            ForEach(Array(model.path.enumerated()), id: \.element) { i, u in
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                crumb(u.lastPathComponent, depth: i + 1, isLast: i == model.path.count - 1)
            }
            Spacer()
            if model.hasScanned { Text(Format.bytes(model.levelTotal)).font(.title3).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 6)
    }

    private func crumb(_ title: String, depth: Int, isLast: Bool) -> some View {
        Button(title) { Task { await model.goTo(depth: depth) } }
            .buttonStyle(.plain)
            .font(isLast ? .title2.weight(.semibold) : .title3)
            .foregroundStyle(isLast ? .primary : .secondary)
            .disabled(isLast || model.scanning)
    }

    private var legend: some View {
        HStack(spacing: 18) {
            Label("Click a folder to look inside. Right-click for more.", systemImage: "cursorarrow.click")
            Spacer()
            HStack(spacing: 6) { RoundedRectangle(cornerRadius: 3).fill(MapColors.folder(rank: 0.1, depth: model.path.count)).frame(width: 14, height: 14); Text("Folder") }
            HStack(spacing: 6) { RoundedRectangle(cornerRadius: 3).fill(MapColors.file(rank: 0.1)).frame(width: 14, height: 14); Text("File") }
            HStack(spacing: 6) { Image(systemName: "moon.zzz.fill"); Text("Unused for a year") }
        }
        .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 6)
    }

    @ViewBuilder private var lists: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: "Grew since last scan",
                             trailing: model.previousDate.map { Format.relative($0) })
                TableCard {
                    if model.previousDate == nil {
                        note("This is the first scan. Next time, folders that got bigger show up here.")
                    } else if model.growth.isEmpty {
                        note("Nothing here grew by more than 10 MB.")
                    } else {
                        ForEach(model.growth, id: \.entry.id) { g in
                            entryRow(g.entry, trailing: "+\(Format.bytes(g.delta))", tint: Theme.warn)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)

            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(title: "Unused for a year", trailing: Format.bytes(model.unused.reduce(0) { $0 + $1.size }))
                TableCard {
                    if model.unused.isEmpty {
                        note("Every folder here has changed in the last year.")
                    } else {
                        ForEach(model.unused.prefix(10)) { e in
                            entryRow(e, trailing: Format.bytes(e.size), tint: .primary, sub: "Last changed \(Format.relative(e.newest))")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func note(_ s: String) -> some View {
        Text(s).foregroundStyle(.secondary).padding(18).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func entryRow(_ e: MapEntry, trailing: String, tint: Color, sub: String? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: e.isDirectory ? "folder.fill" : "doc.fill").foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.name).font(.body.weight(.medium)).lineLimit(1)
                Text(sub ?? Format.path(e.url)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(trailing).monospacedDigit().foregroundStyle(tint)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .contentShape(Rectangle())
        .onTapGesture { Task { await model.open(e) } }
        .contextMenu { menu(e) }
    }

    @ViewBuilder private func menu(_ e: MapEntry) -> some View {
        Button("Reveal in Finder") { Apps.reveal(e.url) }
        Button("Never touch this") { model.neverTouch(e) }
        Divider()
        Button("Move to Trash…", role: .destructive) { pendingTrash = e }
    }
}

// MARK: - Treemap drawing

enum MapColors {
    /// Teal shades: larger items and shallower levels are brighter.
    static func folder(rank: Double, depth: Int) -> Color {
        let d = Double(min(depth, 5))
        return Color(hue: 0.47 + d * 0.008, saturation: 0.62 - d * 0.05, brightness: 0.78 - rank * 0.38 - d * 0.03)
    }

    static func file(rank: Double) -> Color {
        Color(hue: 0.50, saturation: 0.22, brightness: 0.62 - rank * 0.25)
    }

    static let other = Color.secondary.opacity(0.25)
}

private struct TreemapCanvas: View {
    let entries: [MapEntry]
    let depth: Int
    let open: (MapEntry) -> Void
    let neverTouch: (MapEntry) -> Void
    let trash: (MapEntry) -> Void
    @State private var hovered: URL?

    private static let maxBlocks = 60

    /// Up to `maxBlocks` largest items, plus one "Other" block for the rest.
    private var blocks: [(entry: MapEntry?, size: Int64, label: String)] {
        var out: [(MapEntry?, Int64, String)] = entries.prefix(Self.maxBlocks).map { ($0, $0.size, $0.name) }
        let rest = entries.dropFirst(Self.maxBlocks)
        if !rest.isEmpty {
            out.append((nil, rest.reduce(0) { $0 + $1.size }, "\(rest.count) smaller items"))
        }
        return out
    }

    var body: some View {
        GeometryReader { g in
            let items = blocks
            let rects = Treemap.squarify(sizes: items.map { Double($0.size) }, in: CGRect(origin: .zero, size: g.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    let r = rects[i].insetBy(dx: 1.5, dy: 1.5)
                    if r.width > 1, r.height > 1 {
                        block(item, rank: Double(i) / Double(max(1, items.count - 1)), rect: r)
                            .frame(width: r.width, height: r.height)
                            .offset(x: r.minX, y: r.minY)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }

    @ViewBuilder
    private func block(_ item: (entry: MapEntry?, size: Int64, label: String), rank: Double, rect: CGRect) -> some View {
        let e = item.entry
        let isHover = e != nil && hovered == e?.url
        let fill: Color = e == nil ? MapColors.other : (e!.isDirectory ? MapColors.folder(rank: rank, depth: depth) : MapColors.file(rank: rank))
        let showText = rect.width > 54 && rect.height > 30
        let unused = e?.isUnused() ?? false

        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(fill.opacity(isHover ? 1 : 0.88))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(isHover ? 0.7 : 0), lineWidth: 2))
            .overlay(alignment: .topLeading) {
                if showText {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            if unused { Image(systemName: "moon.zzz.fill").font(.caption2) }
                            Text(item.label).font(rect.width > 140 && rect.height > 60 ? .headline : .caption.weight(.semibold)).lineLimit(1)
                        }
                        if rect.height > 46 {
                            Text(Format.bytes(item.size)).font(.caption).opacity(0.85)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(8)
                }
            }
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { hovered = e?.url } else if hovered == e?.url { hovered = nil }
            }
            .onTapGesture { if let e, e.isDirectory { open(e) } }
            .help(e.map { "\($0.name) · \(Format.bytes($0.size))\($0.isUnused() ? " · unused for a year" : "")" } ?? item.label)
            .contextMenu {
                if let e {
                    Button("Reveal in Finder") { Apps.reveal(e.url) }
                    Button("Never touch this") { neverTouch(e) }
                    Divider()
                    Button("Move to Trash…", role: .destructive) { trash(e) }
                }
            }
    }
}
