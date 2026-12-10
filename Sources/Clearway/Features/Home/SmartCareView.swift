import SwiftUI
import UserNotifications
import ClearwayCore

/// One pass over the safest checks, one short plan. Only Safe findings are pre-selected.
struct SmartCareView: View {
    @EnvironmentObject var state: AppState
    @StateObject private var model = SmartCareModel.shared
    @State private var confirm = false
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        ToolPage(title: "Smart Care", subtitle: "Every check in one pass, with a short plan you approve.", rescan: model.ran ? { model.run() } : nil, scanning: model.running) {
            if !model.ran && !model.running {
                EmptyState(symbol: "sparkles", title: "One scan, one plan",
                           message: "Clearway looks for junk, forgotten downloads, the Trash and your Mac's protections, then suggests only what's safe. Nothing moves until you approve it.",
                           primary: ("Start Smart Care", { model.run() }))
            } else if model.running {
                ScanningView(title: "Checking your Mac…", detail: model.progress)
            } else {
                HeroCard(eyebrow: "Your plan", value: Format.bytes(model.selectedSize),
                         sentence: model.selectedSize > 0 ? "Ready to free with the items ticked below." : "Nothing needs cleaning right now.",
                         stats: [
                            Stat(label: "Found", value: Format.bytes(model.groups.reduce(0) { $0 + $1.size })),
                            Stat(label: "Protections", value: "\(model.protectionsOn) of \(model.protections.count)", caption: "on"),
                            Stat(label: "Free after", value: Format.bytes(state.disk.free + model.selectedSize)),
                         ])

                if !model.groups.isEmpty {
                    SectionTitle(title: "Space", trailing: Format.bytes(model.groups.reduce(0) { $0 + $1.size }))
                    TableCard {
                        ForEach(model.groups) { g in
                            GroupRow(group: g, selected: model.selected.contains(g.id)) { model.toggle(g.id) }
                        }
                    }
                }

                SectionTitle(title: "Protection")
                TableCard {
                    ForEach(model.protections, id: \.name) { p in
                        HStack(spacing: 16) {
                            IconTile(symbol: "checkmark.shield")
                            Text(p.name).font(.title3.weight(.medium))
                            Spacer()
                            Pill(text: p.on ? "On" : "Off", tint: p.on ? Theme.accent : Theme.warn)
                        }
                        .padding(.horizontal, 20).padding(.vertical, 10)
                    }
                    Button("Open Security") { state.selection = .security }.buttonStyle(SoftButtonStyle()).padding(10)
                }

                SectionTitle(title: "Reminders")
                HStack {
                    Text("Run Smart Care automatically and notify me only when there's space to free.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $settings.smartCareSchedule) {
                        Text("Off").tag("off"); Text("Weekly").tag("weekly"); Text("Monthly").tag("monthly")
                    }
                    .pickerStyle(.segmented).frame(width: 260)
                }
                .card()
            }
        } bar: {
            if model.ran && model.selectedSize > 0 {
                ActionBar(summary: "\(model.selected.count) group\(model.selected.count == 1 ? "" : "s") selected", actionTitle: "Free up \(Format.bytes(model.selectedSize))") { confirm = true }
            }
        }
        .alert("Free up \(Format.bytes(model.selectedSize))?", isPresented: $confirm) {
            Button("Move to Trash") { Task { await model.clean() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmMessage(count: model.selectedFiles.count, size: model.selectedSize))
        }
    }
}

@MainActor
final class SmartCareModel: ObservableObject {
    static let shared = SmartCareModel()

    @Published var groups: [CleanGroup] = []
    @Published var selected: Set<String> = []
    @Published var protections: [(name: String, on: Bool)] = []
    @Published var running = false
    @Published var ran = false
    @Published var progress = ""
    var protectionsOn: Int { protections.filter(\.on).count }
    var selectedFiles: [FoundFile] { groups.filter { selected.contains($0.id) }.flatMap(\.files) }
    var selectedSize: Int64 { selectedFiles.reduce(0) { $0 + $1.size } }

    func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    func run() {
        running = true
        Task {
            let result = await Self.scan { p in Task { @MainActor in self.progress = p } }
            groups = result.groups
            protections = result.protections
            selected = Set(result.groups.filter { $0.safety.preselected }.map(\.id))
            running = false
            ran = true
            AppState.shared.refreshDisk()
            UserDefaults.standard.set(Date(), forKey: "smartCareLastRun")
        }
    }

    func clean() async {
        let outcome = await TrashService.trash(selectedFiles, tool: "Smart Care")
        AppState.shared.showRemoved(outcome)
        run()
    }

    struct Result: Sendable {
        var groups: [CleanGroup]
        var protections: [(name: String, on: Bool)]
    }

    /// The scan itself. Safe junk only, plus a read-only look at forgotten downloads and protections.
    nonisolated static func scan(progress: @escaping @Sendable (String) -> Void) async -> Result {
        var groups: [CleanGroup] = []
        progress("System junk and developer leftovers")
        // Same rules as Clean Up; Smart Care keeps only the Safe groups (never the Trash).
        let cleanup = await Access.$quiet.withValue(true) { await CleanupScanner.scan(sessionAgeDays: UserDefaults.standard.object(forKey: "sessionAgeDays") as? Int ?? 90) }
        groups += cleanup.groups.filter { $0.safety == .safe && $0.id != "trash" && !$0.isEmpty }

        progress("Forgotten downloads")
        let downloadsDir = FileSizer.url("~/Downloads")
        let downloads = !Access.mayRead(downloadsDir) ? [] : (try? FileManager.default.contentsOfDirectory(at: downloadsDir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        let sixMonths = Date().addingTimeInterval(-182 * 86400)
        var old: [FoundFile] = []
        for u in downloads {
            let s = FileSizer.size(of: u)
            guard s >= 200_000_000 else { continue }
            let used = FileSizer.lastUsed(u) ?? (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let used, used < sixMonths { old.append(FoundFile(url: u, size: s, lastUsed: used)) }
        }
        groups.append(CleanGroup(id: "downloads", title: "Large, forgotten downloads", detail: "Over 200 MB and not opened in six months. Check before removing.", symbol: "arrow.down.doc", safety: .review, files: old))

        progress("Protections")
        let gk = Shell.run("/usr/sbin/spctl", ["--status"]).output.contains("enabled")
        let fv = Shell.run("/usr/bin/fdesetup", ["status"]).output.contains("On")
        let sip = Shell.run("/usr/bin/csrutil", ["status"]).output.contains("enabled")
        let fw = Shell.run("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"]).output.lowercased().contains("enabled")
        return Result(groups: groups.filter { !$0.isEmpty }, protections: [("Gatekeeper", gk), ("FileVault", fv), ("System Integrity Protection", sip), ("Firewall", fw)])
    }
}

/// Runs Smart Care on schedule while the app is open and notifies only when there's something to free.
@MainActor
final class SmartCareScheduler {
    static let shared = SmartCareScheduler()
    private var timer: Timer?

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in Task { @MainActor in self.tick() } }
        tick()
    }

    private func tick() {
        let schedule = AppSettings.shared.smartCareSchedule
        guard schedule != "off" else { return }
        let interval: TimeInterval = schedule == "weekly" ? 7 * 86400 : 30 * 86400
        let last = UserDefaults.standard.object(forKey: "smartCareLastRun") as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > interval else { return }
        UserDefaults.standard.set(Date(), forKey: "smartCareLastRun")
        Task {
            let r = await Access.$quiet.withValue(true) { await SmartCareModel.scan { _ in } }
            let safe = r.groups.filter { $0.safety == .safe }.reduce(0) { $0 + $1.size }
            guard safe > 500_000_000 else { return }
            let c = UNMutableNotificationContent()
            c.title = "Clearway"
            c.body = "\(Format.bytes(safe)) of safe-to-remove files found. Open Smart Care to review."
            let center = UNUserNotificationCenter.current()
            _ = try? await center.requestAuthorization(options: [.alert])
            try? await center.add(UNNotificationRequest(identifier: "smartcare", content: c, trigger: nil))
        }
    }
}
