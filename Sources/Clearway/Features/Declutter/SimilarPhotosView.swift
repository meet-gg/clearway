import SwiftUI
import ClearwayCore

@MainActor
final class SimilarPhotosModel: ObservableObject {
    static let shared = SimilarPhotosModel()

    @Published var groups: [PhotoGroup] = []
    @Published var scanning = false
    @Published var scanned = false
    @Published var fraction: Double = 0
    @Published var detail = ""
    @Published var working = false
    /// Photos marked "Trash".
    @Published var trash: Set<URL> = []
    @Published var shownGroups = 30

    func scan() {
        guard !scanning else { return }
        scanning = true
        fraction = 0
        detail = "Finding images…"
        Task {
            let found = await Task.detached(priority: .userInitiated) {
                await PhotoScanner.scan(progress: { f, d in
                    Task { @MainActor in
                        SimilarPhotosModel.shared.fraction = f
                        if !d.isEmpty { SimilarPhotosModel.shared.detail = d }
                    }
                })
            }.value
            groups = found
            // The best shot of each similar group is kept; old screenshots start unticked for review.
            trash = Set(found.filter { $0.kind == .similar }.flatMap { $0.photos.dropFirst().map(\.url) })
            shownGroups = 30
            scanning = false
            scanned = true
        }
    }

    var similar: [PhotoGroup] { groups.filter { $0.kind == .similar } }
    var screenshots: PhotoGroup? { groups.first { $0.kind == .screenshots } }
    var selectedFiles: [FoundFile] { groups.flatMap(\.photos).filter { trash.contains($0.url) }.map(\.file) }

    func toggle(_ url: URL) {
        if trash.contains(url) { trash.remove(url) } else { trash.insert(url) }
    }

    func trashSelected() {
        let chosen = selectedFiles
        guard !chosen.isEmpty, !working else { return }
        working = true
        Task {
            let outcome = await TrashService.trash(chosen, tool: "Similar Photos")
            AppState.shared.showRemoved(outcome)
            let gone = Set(outcome.records.map(\.original))
            for i in groups.indices { groups[i].photos.removeAll { gone.contains($0.url.path) } }
            groups.removeAll { $0.kind == .similar ? $0.photos.count < 2 : $0.photos.isEmpty }
            trash.removeAll()
            working = false
        }
    }
}

struct SimilarPhotosView: View {
    @ObservedObject private var model = SimilarPhotosModel.shared
    @State private var confirming = false

    var body: some View {
        ToolPage(title: "Similar Photos", subtitle: "Near-identical shots, bursts and old screenshots.",
                 rescan: model.scanned ? { model.scan() } : nil, scanning: model.scanning) {
            if model.scanning {
                DCProgressCard(title: "Comparing your photos…", detail: model.detail, fraction: model.fraction)
            } else if !model.scanned {
                EmptyState(symbol: "photo.stack",
                           title: "Find look-alike photos",
                           message: "Clearway looks at the pictures in your Pictures, Desktop, Downloads and Documents folders, groups shots that look almost the same, and gathers screenshots older than a month. Your Photos library is never opened or changed.",
                           primary: ("Find similar photos", { model.scan() }))
            } else if model.groups.isEmpty {
                EmptyState(symbol: "photo.on.rectangle", title: "No similar photos",
                           message: "No look-alike pictures or old screenshots were found.", big: false)
            } else {
                hero
                ForEach(model.similar.prefix(model.shownGroups)) { g in GroupGrid(group: g, model: model) }
                if model.similar.count > model.shownGroups {
                    Button("Show more groups (\(model.similar.count - model.shownGroups) left)") { model.shownGroups += 30 }
                        .buttonStyle(SoftButtonStyle())
                }
                if let s = model.screenshots { GroupGrid(group: s, model: model) }
            }
        } bar: {
            let sel = model.selectedFiles
            if !sel.isEmpty {
                ActionBar(summary: "\(sel.count) photo\(sel.count == 1 ? "" : "s") marked Trash · \(Format.bytes(sel.reduce(0) { $0 + $1.size }))",
                          actionTitle: model.working ? "Moving…" : "Move to Trash", enabled: !model.working, destructive: true) { confirming = true }
            }
        }
        .alert("Move marked photos to the Trash?", isPresented: $confirming) {
            Button("Move to Trash", role: .destructive) { model.trashSelected() }
            Button("Cancel", role: .cancel) {}
        } message: {
            let sel = model.selectedFiles
            Text(confirmMessage(count: sel.count, size: sel.reduce(0) { $0 + $1.size }))
        }
    }

    private var hero: some View {
        let similar = model.similar
        let extra = similar.reduce(Int64(0)) { $0 + $1.photos.dropFirst().reduce(0) { $0 + $1.size } }
        let shots = model.screenshots
        return HeroCard(eyebrow: "Look-alike photos and old screenshots",
                        value: Format.bytes(extra + (shots?.size ?? 0)),
                        sentence: "The sharpest shot of each group is kept unless you choose otherwise.",
                        stats: [
                            Stat(label: "Groups", value: "\(similar.count)", caption: "of similar shots"),
                            Stat(label: "Extras", value: Format.bytes(extra), caption: "\(similar.reduce(0) { $0 + $1.photos.count - 1 }) photos"),
                            Stat(label: "Screenshots", value: Format.bytes(shots?.size ?? 0), caption: "\(shots?.photos.count ?? 0) older than 30 days"),
                        ])
    }
}

private struct GroupGrid: View {
    let group: PhotoGroup
    @ObservedObject var model: SimilarPhotosModel

    var body: some View {
        let marked = group.photos.filter { model.trash.contains($0.url) }.count
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if group.kind == .screenshots {
                    SectionTitle(title: "Old screenshots", trailing: "\(group.photos.count) · \(Format.bytes(group.size))")
                } else {
                    SectionTitle(title: group.photos.first.map { Format.relative($0.date) } ?? "Similar", trailing: "\(group.photos.count) photos · \(Format.bytes(group.size))")
                }
                Spacer()
                if group.kind == .screenshots {
                    Button(marked == group.photos.count ? "Keep all" : "Mark all as Trash") {
                        let urls = group.photos.map(\.url)
                        if marked == group.photos.count { model.trash.subtract(urls) } else { model.trash.formUnion(urls) }
                    }
                    .buttonStyle(SoftButtonStyle())
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 14)], alignment: .leading, spacing: 14) {
                ForEach(Array(group.photos.prefix(group.kind == .screenshots ? 120 : 40).enumerated()), id: \.element.id) { i, p in
                    PhotoTile(photo: p, best: group.kind == .similar && i == 0, trashed: model.trash.contains(p.url)) { model.toggle(p.url) }
                }
            }
            if group.kind == .screenshots && group.photos.count > 120 {
                Text("Showing 120 of \(group.photos.count). \"Mark all as Trash\" includes every one.").foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}

private struct PhotoTile: View {
    let photo: PhotoItem
    let best: Bool
    let trashed: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                DCThumbnail(url: photo.url, side: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(trashed ? Theme.danger : (best ? Theme.accent : .clear), lineWidth: 2))
                    .opacity(trashed ? 0.55 : 1)
                if best {
                    Text("Best").font(.caption.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Theme.accent, in: Capsule()).padding(8)
                }
            }
            .onTapGesture(count: 2) { Apps.reveal(photo.url) }
            Text(photo.url.lastPathComponent).font(.callout).lineLimit(1).truncationMode(.middle)
            HStack {
                Text(Format.bytes(photo.size)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(action: toggle) {
                    Text(trashed ? "Trash" : "Keep").font(.caption.weight(.semibold))
                        .foregroundStyle(trashed ? .white : Theme.accent)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(trashed ? Theme.danger : Theme.accentSoft, in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Switch between keeping and trashing this photo")
            }
        }
        .frame(width: 160)
    }
}
