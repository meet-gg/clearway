import SwiftUI
import ClearwayCore

/// State for the Maintenance page, shared with Performance's "Run tasks" card.
@MainActor
final class MaintenanceModel: ObservableObject {
    static let shared = MaintenanceModel()

    @Published private(set) var tasks: [MaintenanceTask] = MaintenanceCatalog.all()
    @Published private(set) var lastRun: [String: Date] = [:]
    @Published var selected: Set<String> = []
    @Published private(set) var running: Set<String> = []
    @Published private(set) var purgeable: Int64 = DiskInfo.purgeable()
    @Published private(set) var free: Int64 = DiskInfo.startup().free

    init() {
        reload()
        selected = Set(recommended.map(\.id))
    }

    func reload() {
        tasks = MaintenanceCatalog.all()
        lastRun = Dictionary(uniqueKeysWithValues: tasks.compactMap { t in MaintenanceCatalog.lastRun(t.id).map { (t.id, $0) } })
        purgeable = DiskInfo.purgeable()
        free = DiskInfo.startup().free
    }

    var available: [MaintenanceTask] { tasks.filter { $0.unavailableReason == nil } }
    var recommended: [MaintenanceTask] {
        available.filter { t in lastRun[t.id].map { Date().timeIntervalSince($0) > 30 * 86400 } ?? true }
    }
    var runFromClearway: Int { tasks.filter { lastRun[$0.id] != nil }.count }
    var isRunning: Bool { !running.isEmpty }

    func run(_ ids: [String]) {
        let list = tasks.filter { ids.contains($0.id) && $0.unavailableReason == nil && !running.contains($0.id) }
        guard !list.isEmpty else { return }
        running.formUnion(list.map(\.id))
        Task {
            let result = await MaintenanceCatalog.run(list)
            running.subtract(list.map(\.id))
            if !result.succeeded.isEmpty { ActionLog.shared.increment("maintenanceRuns", by: Int64(result.succeeded.count)) }
            selected.subtract(result.succeeded)
            reload()
            AppState.shared.refreshDisk()
            if let e = result.error {
                AppState.shared.show(e)
            } else {
                AppState.shared.show(result.succeeded.count == 1 ? "Task finished" : "\(result.succeeded.count) tasks finished")
            }
        }
    }
}

struct MaintenanceView: View {
    @StateObject private var model = MaintenanceModel.shared
    @State private var info: MaintenanceTask?

    private var selectable: [MaintenanceTask] { model.available }
    private var allState: CheckState {
        let n = model.selected.count
        return n == 0 ? .off : n == selectable.count ? .on : .mixed
    }

    var body: some View {
        ToolPage(title: "Maintenance", subtitle: "Small fixes macOS doesn't run on its own.") {
            HeroCard(eyebrow: "Maintenance", value: "\(model.tasks.count) tasks",
                     sentence: model.recommended.isEmpty ? "Everything has been run recently."
                        : "\(model.recommended.count) haven't been run from Clearway in the last month.",
                     badge: "Pick what to run", badgeSymbol: "wrench.and.screwdriver",
                     stats: [
                        Stat(label: "Purgeable", value: Format.bytes(model.purgeable)),
                        Stat(label: "Free now", value: Format.bytes(model.free)),
                        Stat(label: "Run from Clearway", value: "\(model.runFromClearway)", caption: "of \(model.tasks.count)"),
                     ])

            SectionTitle(title: "Tasks", trailing: model.selected.isEmpty ? nil : "\(model.selected.count) selected")
            TableCard {
                TableHeader(columns: [("", 44), ("Task", nil), ("Password", 110), ("Last run", 130), ("", 150)],
                            allState: allState, toggleAll: toggleAll)
                ForEach(model.tasks) { t in row(t) }
            }
        } bar: {
            ActionBar(summary: summary, actionTitle: model.isRunning ? "Running…" : "Run selected",
                      enabled: !model.selected.isEmpty && !model.isRunning) {
                model.run(Array(model.selected))
            }
        }
        .onAppear { model.reload() }
        .sheet(item: $info) { t in TaskInfoSheet(task: t) }
    }

    private var summary: String {
        let chosen = model.tasks.filter { model.selected.contains($0.id) }
        if chosen.isEmpty { return "Select tasks to run" }
        let admin = chosen.contains { $0.needsAdmin }
        return "\(chosen.count) task\(chosen.count == 1 ? "" : "s")" + (admin ? " · your password will be asked once" : "")
    }

    private func toggleAll() {
        model.selected = allState == .on ? [] : Set(selectable.map(\.id))
    }

    @ViewBuilder
    private func row(_ t: MaintenanceTask) -> some View {
        let disabled = t.unavailableReason != nil
        let isOn = model.selected.contains(t.id)
        HStack(spacing: 16) {
            if disabled {
                Color.clear.frame(width: 22, height: 22)
            } else {
                CheckCircle(state: isOn ? .on : .off).onTapGesture {
                    if isOn { model.selected.remove(t.id) } else { model.selected.insert(t.id) }
                }
            }
            IconTile(symbol: t.symbol)
            VStack(alignment: .leading, spacing: 3) {
                Text(t.title).font(.title3.weight(.medium))
                Text(t.unavailableReason ?? t.summary).font(.body).foregroundStyle(.secondary).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if t.needsAdmin {
                    Label("Needed", systemImage: "lock.fill").font(.callout.weight(.medium)).foregroundStyle(Theme.warn)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Theme.warn.opacity(0.15), in: Capsule())
                } else {
                    Text("No").foregroundStyle(.secondary)
                }
            }
            .frame(width: 110, alignment: .leading)
            Text(model.running.contains(t.id) ? "Running…" : Format.relative(model.lastRun[t.id]))
                .foregroundStyle(.secondary).frame(width: 130, alignment: .leading)
            HStack(spacing: 8) {
                Button { info = t } label: { Image(systemName: "info.circle") }
                    .buttonStyle(.borderless).help("What this does")
                if model.running.contains(t.id) {
                    ProgressView().controlSize(.small).frame(width: 64)
                } else {
                    Button("Run") { model.run([t.id]) }
                        .buttonStyle(SoftButtonStyle())
                        .disabled(disabled || model.isRunning)
                }
            }
            .frame(width: 150, alignment: .trailing)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(isOn ? Theme.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 12))
        .opacity(disabled ? 0.5 : 1)
    }
}

struct TaskInfoSheet: View {
    let task: MaintenanceTask
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                IconTile(symbol: task.symbol, size: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text(task.title).font(Theme.display(26))
                    Text(task.needsAdmin ? "Needs your administrator password" : "Runs without a password")
                        .foregroundStyle(.secondary)
                }
            }
            Text(task.details).font(.body).fixedSize(horizontal: false, vertical: true)
            if let why = task.unavailableReason {
                Label(why, systemImage: "exclamationmark.circle").foregroundStyle(Theme.warn)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Command").font(.caption.weight(.semibold)).tracking(1.2).textCase(.uppercase).foregroundStyle(.secondary)
                Text(task.commandText).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.cardStrong, in: RoundedRectangle(cornerRadius: 10))
            }
            HStack { Spacer(); Button("Done") { dismiss() }.buttonStyle(SoftButtonStyle()).keyboardShortcut(.defaultAction) }
        }
        .padding(28)
        .frame(width: 520)
    }
}
