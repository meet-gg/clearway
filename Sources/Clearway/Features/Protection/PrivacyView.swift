import SwiftUI
import AppKit
import ClearwayCore

@MainActor
final class PrivacyModel: ObservableObject {
    static let shared = PrivacyModel()

    enum Phase { case start, scanning, results }
    @Published var phase: Phase = .start
    @Published var items: [PrivacyItem] = []
    @Published var selected: Set<String> = []
    @Published var wifiDevice: String?
    @Published var networks: [String] = []
    @Published var currentNetwork: String?
    @Published var associated = false
    @Published var busy = false
    /// Bumped when apps launch or quit so "Quit X" banners refresh.
    @Published var runningTick = 0

    var groups: [String] {
        var seen: [String] = []
        for i in items where !seen.contains(i.group) { seen.append(i.group) }
        return seen
    }

    func isBlocked(_ i: PrivacyItem) -> Bool {
        _ = runningTick
        guard i.blockedWhileRunning, let id = i.appBundleID else { return false }
        return Apps.isRunning(id)
    }

    func canSelect(_ i: PrivacyItem) -> Bool { i.clearable && !isBlocked(i) }
    var selection: [PrivacyItem] { items.filter { selected.contains($0.id) && canSelect($0) } }
    var selectedSize: Int64 { selection.reduce(0) { $0 + $1.size } }

    func scan() {
        phase = .scanning
        Task {
            let found = await Task.detached { () -> ([PrivacyItem], String?, [String], String?, Bool) in
                let items = PrivacyScanner.scan()
                guard let dev = WiFiNetworks.device() else { return (items, nil, [], nil, false) }
                return (items, dev, WiFiNetworks.saved(device: dev), WiFiNetworks.current(device: dev), WiFiNetworks.isAssociated(device: dev))
            }.value
            items = found.0
            wifiDevice = found.1
            networks = found.2
            currentNetwork = found.3
            associated = found.4
            // Only caches are pre-selected; history, cookies and autofill are the user's call.
            selected = Set(items.filter { canSelect($0) && ($0.kind == .cache) }.map(\.id))
            phase = .results
        }
    }

    func toggle(_ i: PrivacyItem) {
        guard canSelect(i) else { return }
        if selected.contains(i.id) { selected.remove(i.id) } else { selected.insert(i.id) }
    }

    func quit(_ bundleID: String) {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).forEach { $0.terminate() }
    }

    func clear() {
        let chosen = selection
        guard !chosen.isEmpty else { return }
        busy = true
        Task {
            let files = chosen.flatMap { item in item.files.map { FoundFile(url: $0, size: FileSizer.size(of: $0), isDirectory: item.kind == .cache) } }
            let o = await TrashService.trash(files, tool: "Privacy")
            AppState.shared.showRemoved(o)
            busy = false
            scan()
        }
    }

    func forget(_ ssid: String) {
        guard let dev = wifiDevice, ssid != currentNetwork else { return }
        busy = true
        Task {
            let r = await WiFiNetworks.remove(ssid, device: dev)
            AppState.shared.show(r.ok ? "Forgot \(ssid)" : "Couldn't remove \(ssid)")
            networks = await Task.detached { WiFiNetworks.saved(device: dev) }.value
            busy = false
        }
    }
}

struct PrivacyView: View {
    @ObservedObject private var model = PrivacyModel.shared
    @State private var confirmClear = false
    @State private var forgetSSID: String?

    var body: some View {
        ToolPage(title: "Privacy", subtitle: "Browsing traces, recent items and saved networks.",
                 rescan: rescanAction, scanning: model.phase == .scanning || model.busy) {
            switch model.phase {
            case .start:
                EmptyState(symbol: "hand.raised", title: "Find traces",
                           message: "Look for browsing history, cookies, autofill data, caches, recent-item lists and saved Wi-Fi networks. Nothing is cleared until you choose.",
                           primary: ("Find traces", model.scan))
            case .scanning:
                ScanningView(title: "Looking for traces…", detail: "Safari, Chrome, Brave, Edge, Arc, Firefox, recent items, Wi-Fi")
            case .results:
                results
            }
        } bar: {
            if model.phase == .results && !model.items.isEmpty {
                let n = model.selection.count
                ActionBar(summary: n == 0 ? "Select traces to clear" : "\(n) selected · \(Format.bytes(model.selectedSize))",
                          actionTitle: "Clear \(n == 0 ? "" : "\(n) ")item\(n == 1 ? "" : "s")",
                          enabled: n > 0 && !model.busy) { confirmClear = true }
            }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in model.runningTick += 1 }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in model.runningTick += 1 }
        .alert("Clear \(model.selection.count) item\(model.selection.count == 1 ? "" : "s")?", isPresented: $confirmClear) {
            Button("Move to Trash", role: .destructive) { model.clear() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(clearMessage)
        }
        .alert("Forget \"\(forgetSSID ?? "")\"?", isPresented: Binding(get: { forgetSSID != nil }, set: { if !$0 { forgetSSID = nil } })) {
            Button("Forget", role: .destructive) { if let s = forgetSSID { model.forget(s) }; forgetSSID = nil }
            Button("Cancel", role: .cancel) { forgetSSID = nil }
        } message: {
            Text(forgetMessage)
        }
    }

    private var rescanAction: (() -> Void)? {
        guard model.phase == .results else { return nil }
        let m = model
        return { m.scan() }
    }

    private var clearMessage: String {
        let consequences = Array(Set(model.selection.map(\.consequence))).sorted().joined(separator: " ")
        return consequences + " The files go to the Trash and browsers create fresh ones when they next open."
    }

    private var forgetMessage: String {
        var s = "Your Mac stops joining this network automatically and forgets its password. This needs your administrator password."
        if model.currentNetwork == nil && model.associated {
            s += " macOS doesn't tell apps which network you're on: if this is the one you're using now, you'll be disconnected."
        }
        return s
    }

    @ViewBuilder
    private var results: some View {
        let total = model.items.filter(\.clearable).reduce(Int64(0)) { $0 + $1.size }
        HeroCard(eyebrow: "Traces found", value: Format.bytes(total),
                 sentence: "across \(model.groups.count) place\(model.groups.count == 1 ? "" : "s"), plus \(model.networks.count) saved Wi-Fi network\(model.networks.count == 1 ? "" : "s").",
                 stats: [
                    Stat(label: "Browsers", value: "\(model.groups.filter { $0 != "Recent items" }.count)", caption: "found"),
                    Stat(label: "Kinds of trace", value: "\(model.items.filter(\.clearable).count)", caption: "clearable"),
                    Stat(label: "Wi-Fi networks", value: "\(model.networks.count)", caption: "saved"),
                 ])
        if model.items.contains(where: { $0.note?.contains("Full Disk Access") == true }) {
            HStack {
                ProtectionNote(symbol: "lock", text: "Some traces (Safari history and cookies, recent items) are in protected folders. Give Clearway Full Disk Access to include them, then scan again.")
                Button("Grant Full Disk Access") { FullDiskAccess.openSettings() }.buttonStyle(SoftButtonStyle())
            }
        }
        ForEach(model.groups, id: \.self) { g in groupBlock(g) }
        wifiBlock
    }

    @ViewBuilder
    private func groupBlock(_ group: String) -> some View {
        let list = model.items.filter { $0.group == group }
        let blocked = list.filter(model.isBlocked)
        SectionTitle(title: group, trailing: Format.bytes(list.filter(\.clearable).reduce(0) { $0 + $1.size }))
        if let first = blocked.first, let id = first.appBundleID, let name = first.appName {
            HStack {
                ProtectionNote(symbol: "exclamationmark.circle", text: "Quit \(name) to clear its history and cookies. Its cache can be cleared while it's open.", tint: Theme.warn)
                Button("Quit \(name)") { model.quit(id) }.buttonStyle(SoftButtonStyle())
            }
        }
        TableCard {
            ForEach(list) { item in
                PrivacyRow(item: item, selected: model.selected.contains(item.id) && model.canSelect(item),
                           selectable: model.canSelect(item), blocked: model.isBlocked(item)) { model.toggle(item) }
            }
        }
    }

    @ViewBuilder
    private var wifiBlock: some View {
        if model.wifiDevice != nil {
            SectionTitle(title: "Saved Wi-Fi networks", trailing: "\(model.networks.count)")
            if model.networks.isEmpty {
                EmptyState(symbol: "wifi", title: "No saved networks", message: "Your Mac doesn't remember any Wi-Fi networks.", big: false)
            } else {
                TableCard {
                    ForEach(model.networks, id: \.self) { ssid in
                        HStack(spacing: 16) {
                            IconTile(symbol: "wifi", size: 36)
                            Text(ssid).font(.body.weight(.medium))
                            if ssid == model.currentNetwork { Pill(text: "Connected") }
                            Spacer()
                            Button("Forget…") { forgetSSID = ssid }
                                .buttonStyle(SoftButtonStyle())
                                .disabled(ssid == model.currentNetwork || model.busy)
                                .help(ssid == model.currentNetwork ? "You're connected to this network." : "Remove this saved network")
                        }
                        .padding(.horizontal, 20).padding(.vertical, 8)
                    }
                }
                Text("Each saved network shows where your Mac has been and is joined automatically when it's in range. Removing one also forgets its password.")
                    .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 6)
            }
        }
    }
}

private struct PrivacyRow: View {
    let item: PrivacyItem
    let selected: Bool
    let selectable: Bool
    let blocked: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            if selectable {
                CheckCircle(state: selected ? .on : .off).onTapGesture(perform: toggle)
            } else {
                Image(systemName: blocked ? "pause.circle" : "lock.circle").font(.title3).foregroundStyle(.tertiary).frame(width: 22)
            }
            IconTile(symbol: item.symbol, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.title3.weight(.medium))
                Text(item.note ?? item.detail).foregroundStyle(.secondary).lineLimit(2)
                if item.note == nil {
                    Label(blocked ? "Skipped while \(item.appName ?? "the app") is open" : item.consequence,
                          systemImage: blocked ? "pause.fill" : "info.circle")
                        .font(.callout).foregroundStyle(blocked ? Theme.warn : Color.secondary.opacity(0.8))
                }
            }
            Spacer(minLength: 12)
            if item.note == nil {
                Text(Format.bytes(item.size)).font(.title3.weight(.medium)).monospacedDigit()
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(selected ? Theme.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .opacity(selectable || item.note != nil ? 1 : 0.7)
    }
}
