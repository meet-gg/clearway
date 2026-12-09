import SwiftUI
import ClearwayCore

/// Landing page: disk at a glance, where space goes, and shortcuts into each tool.
struct OverviewView: View {
    @EnvironmentObject var state: AppState
    @StateObject private var model = OverviewModel()

    var body: some View {
        ToolPage(title: "Overview", subtitle: "Your Mac at a glance, and where to start.", rescan: { model.scan() }, scanning: model.scanning) {
            let d = state.disk
            HeroCard(
                eyebrow: "\(d.name)",
                value: "\(Format.bytes(d.free)) free",
                sentence: "\(Format.bytes(d.used)) of \(Format.bytes(d.total)) used. Scans only look; nothing moves until you say so.",
                badge: "\(Format.percent(d.used, of: d.total)) used",
                stats: [
                    Stat(label: "Home folder", value: model.homeSize.map(Format.bytes) ?? "…"),
                    Stat(label: "Library", value: model.librarySize.map(Format.bytes) ?? "…", caption: "app data & caches"),
                    Stat(label: "Freed with Clearway", value: Format.bytes(ActionLog.shared.totalFreed), caption: "last 30 days"),
                ]
            )

            if !model.breakdown.isEmpty {
                SectionTitle(title: "Where your space goes", trailing: model.homeSize.map(Format.bytes))
                VStack(alignment: .leading, spacing: 16) {
                    UsageStrip(parts: model.breakdown)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 14)], alignment: .leading, spacing: 10) {
                        ForEach(model.breakdown) { p in
                            HStack(spacing: 8) {
                                Circle().fill(p.color).frame(width: 9, height: 9)
                                Text(p.name)
                                Spacer()
                                Text(Format.bytes(p.size)).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .card()
            }

            SectionTitle(title: "Start here")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 14)], spacing: 14) {
                ShortcutCard(tool: .smartCare, text: "Run every check at once and get one short plan.")
                ShortcutCard(tool: .cleanUp, text: "Caches, logs and developer leftovers, explained first.")
                ShortcutCard(tool: .systemData, text: "See what's hiding in the grey System Data bar.")
                ShortcutCard(tool: .storageMap, text: "Find the folders that take the most room.")
                ShortcutCard(tool: .uninstaller, text: "Remove apps together with their leftovers.")
                ShortcutCard(tool: .largeFiles, text: "Big downloads and installers you've forgotten.")
                ShortcutCard(tool: .performance, text: "Memory, CPU and what starts at login.")
                ShortcutCard(tool: .security, text: "Check macOS protections and startup items.")
            }
        }
        .task { if model.homeSize == nil { model.scan() } }
    }
}

struct ShortcutCard: View {
    @EnvironmentObject var state: AppState
    let tool: Tool
    let text: String
    var body: some View {
        Button { state.selection = tool } label: {
            HStack(alignment: .top, spacing: 14) {
                IconTile(symbol: tool.symbol)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(tool.title).font(.title3.weight(.medium))
                        if let b = state.badges[tool], b > 0 { Pill(text: Format.bytes(b)) }
                    }
                    Text(text).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .card(padding: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct UsagePart: Identifiable {
    let id = UUID()
    let name: String
    let size: Int64
    let color: Color
}

struct UsageStrip: View {
    let parts: [UsagePart]
    var body: some View {
        let total = max(1, parts.reduce(0) { $0 + $1.size })
        GeometryReader { g in
            HStack(spacing: 2) {
                ForEach(parts) { p in
                    Rectangle().fill(p.color)
                        .frame(width: max(2, g.size.width * CGFloat(p.size) / CGFloat(total)))
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 14)
    }
}

@MainActor
final class OverviewModel: ObservableObject {
    @Published var homeSize: Int64?
    @Published var librarySize: Int64?
    @Published var breakdown: [UsagePart] = []
    @Published var scanning = false

    func scan() {
        scanning = true
        AppState.shared.refreshDisk()
        Task {
            let children = await FileSizer.childSizes(of: FileSizer.home)
            let total = children.reduce(0) { $0 + $1.size }
            let lib = children.first { $0.name == "Library" }?.size ?? 0
            let palette: [Color] = [Theme.accent, .blue, .purple, .orange, .pink, .yellow, .mint, .indigo]
            var parts: [UsagePart] = []
            for (i, c) in children.prefix(7).enumerated() where c.size > 0 {
                parts.append(UsagePart(name: c.name, size: c.size, color: palette[i % palette.count]))
            }
            let rest = children.dropFirst(7).reduce(0) { $0 + $1.size }
            if rest > 0 { parts.append(UsagePart(name: "Everything else", size: rest, color: .gray)) }
            homeSize = total
            librarySize = lib
            breakdown = parts
            scanning = false
        }
    }
}
