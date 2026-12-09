import SwiftUI
import Charts
import ClearwayCore

/// What Clearway has done: space freed, free-space trend, recent removals.
struct ActivityView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var log = ActionLog.shared

    var body: some View {
        ToolPage(title: "My Activity", subtitle: "What Clearway has done for this Mac over the last month.") {
            let active = log.records.filter { !$0.restored }
            HeroCard(eyebrow: "Space freed", value: Format.bytes(log.totalFreed),
                     sentence: active.isEmpty ? "Nothing removed yet. Everything you remove shows up here and can be put back." : "Across \(active.count) items moved to the Trash.",
                     stats: [
                        Stat(label: "Free now", value: Format.bytes(state.disk.free), caption: "on \(state.disk.name)"),
                        Stat(label: "Files checked", value: "\(log.counters["filesCheckedForMalware"] ?? 0)", caption: "for malware"),
                        Stat(label: "Tasks run", value: "\(log.counters["maintenanceRuns"] ?? 0)", caption: "maintenance"),
                     ])

            if log.freeSpaceHistory.count > 1 {
                SectionTitle(title: "Free space")
                Chart(log.freeSpaceHistory, id: \.date) { p in
                    AreaMark(x: .value("Day", p.date), y: .value("Free", Double(p.value) / 1e9))
                        .foregroundStyle(Theme.accent.opacity(0.25))
                    LineMark(x: .value("Day", p.date), y: .value("Free", Double(p.value) / 1e9))
                        .foregroundStyle(Theme.accent)
                }
                .chartYAxisLabel("GB")
                .frame(height: 200)
                .card()
            }

            if !byTool.isEmpty {
                SectionTitle(title: "By tool")
                Chart(byTool, id: \.0) { item in
                    BarMark(x: .value("Freed", Double(item.1) / 1e9), y: .value("Tool", item.0))
                        .foregroundStyle(Theme.accent)
                }
                .chartXAxisLabel("GB")
                .frame(height: CGFloat(byTool.count) * 36 + 30)
                .card()
            }

            SectionTitle(title: "Recently removed", trailing: "\(log.records.count)")
            RecentlyRemovedList(limit: 15)

            SectionTitle(title: "What to do next")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 14)], spacing: 14) {
                ShortcutCard(tool: .smartCare, text: "Run all checks again.")
                ShortcutCard(tool: .security, text: "Review protections and startup items.")
                ShortcutCard(tool: .updates, text: "Check for newer app versions.")
            }
        }
    }

    private var byTool: [(String, Int64)] {
        Dictionary(grouping: log.records.filter { !$0.restored }, by: \.tool)
            .map { ($0.key, $0.value.reduce(0) { $0 + $1.size }) }
            .sorted { $0.1 > $1.1 }
    }
}

/// History list with Put Back, shared by My Activity and Settings.
struct RecentlyRemovedList: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var log = ActionLog.shared
    var limit: Int = .max

    var body: some View {
        if log.records.isEmpty {
            EmptyState(symbol: "clock.arrow.circlepath", title: "No history yet", message: "Items you move to the Trash with Clearway appear here for 30 days.", big: false)
        } else {
            TableCard {
                TableHeader(columns: [("Item", nil), ("Tool", 140), ("When", 140), ("Size", 90), ("", 100)])
                ForEach(log.records.prefix(limit)) { r in
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(URL(fileURLWithPath: r.original).lastPathComponent).font(.body.weight(.medium)).lineLimit(1)
                            Text(Format.path(URL(fileURLWithPath: r.original))).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(r.tool).frame(width: 140, alignment: .leading).foregroundStyle(.secondary)
                        Text(Format.relative(r.date)).frame(width: 140, alignment: .leading).foregroundStyle(.secondary)
                        Text(Format.bytes(r.size)).frame(width: 90, alignment: .leading).monospacedDigit()
                        Group {
                            if r.restored {
                                Text("Put back").foregroundStyle(.secondary)
                            } else if r.trashed != nil {
                                Button("Put Back") {
                                    Task {
                                        let ok = await TrashService.putBack(r)
                                        state.show(ok ? "Put back \(URL(fileURLWithPath: r.original).lastPathComponent)" : "Couldn't put it back. It may have been removed from the Trash.")
                                        state.refreshDisk()
                                    }
                                }.buttonStyle(SoftButtonStyle())
                            } else {
                                Text("In Trash").foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 100, alignment: .trailing)
                    }
                    .padding(.horizontal, 20).padding(.vertical, 8)
                }
            }
        }
    }
}
