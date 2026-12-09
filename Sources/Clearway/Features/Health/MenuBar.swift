import SwiftUI
import AppKit
@preconcurrency import UserNotifications
import ClearwayCore

// MARK: - Label

struct MenuBarLabel: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "internaldrive")
            Text(Self.short(state.disk.free))
        }
        .onAppear {
            HotKey.shared.openMain = { openWindow(id: "main") }
            HotKey.shared.register()
            DiskWatcher.shared.start()
        }
    }

    /// "54 GB" without decimals, to keep the menu bar narrow.
    static func short(_ bytes: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useGB, .useTB]
        f.zeroPadsFractionDigits = false
        let gb = Double(bytes) / 1_000_000_000
        if gb >= 10 && gb < 1000 { return "\(Int(gb.rounded())) GB" }
        return f.string(fromByteCount: bytes)
    }
}

/// Refreshes free space once a minute and sends a single low-space notification.
@MainActor
final class DiskWatcher {
    static let shared = DiskWatcher()
    private var timer: Timer?
    private let alertKey = "lowSpaceAlertSent"
    static let lowThreshold: Int64 = 10_000_000_000
    static let resetThreshold: Int64 = 15_000_000_000

    func start() {
        guard timer == nil else { return }
        check()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in DiskWatcher.shared.check() }
        }
    }

    func check() {
        let disk = DiskInfo.startup()
        AppState.shared.disk = disk
        let d = UserDefaults.standard
        if disk.free < Self.lowThreshold, !d.bool(forKey: alertKey) {
            d.set(true, forKey: alertKey)
            notifyLowSpace(free: disk.free)
        } else if disk.free > Self.resetThreshold, d.bool(forKey: alertKey) {
            d.set(false, forKey: alertKey)
        }
    }

    private func notifyLowSpace(free: Int64) {
        // UNUserNotificationCenter needs a real app bundle; it traps when run as a bare executable.
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let c = UNMutableNotificationContent()
            c.title = "Your Mac is running low on space"
            c.body = "Only \(Format.bytes(free)) left on the startup disk. Open Clearway to see what can go."
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "clearway.lowspace", content: c, trigger: nil))
        }
    }
}

// MARK: - Panel

struct MenuBarPanel: View {
    @EnvironmentObject var state: AppState
    @StateObject private var monitor = HealthMonitor.shared
    @Environment(\.openWindow) private var openWindow
    @State private var confirmTrash = false
    @State private var busy: String?
    @State private var battery: BatteryInfo?
    @State private var externalVolumes: [URL] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            diskSection
            metersSection
            appsSection
            actionsSection
            if let battery { batterySection(battery) }
            Button {
                HotKey.shared.openMain = { openWindow(id: "main") }
                HotKey.shared.showMain()
            } label: {
                Text("Open Clearway").frame(maxWidth: .infinity)
            }
            .buttonStyle(PanelButtonStyle(prominent: true))
        }
        .padding(12)
        .frame(width: 340)
        .onAppear {
            monitor.watch()
            DiskWatcher.shared.check()
            battery = BatteryInfo.read()
            externalVolumes = Self.ejectableVolumes()
        }
        .onDisappear { monitor.unwatch() }
    }

    // MARK: Sections

    private var diskSection: some View {
        PanelCard {
            HStack(alignment: .firstTextBaseline) {
                Text(Format.bytes(state.disk.free)).font(Theme.display(26))
                Text("free of \(Format.bytes(state.disk.total))").foregroundStyle(.secondary)
                Spacer()
            }
            ShareBar(fraction: state.disk.usedFraction, tint: state.disk.free < DiskWatcher.lowThreshold ? Theme.danger : Theme.accent)
            if let ready = state.badges[.cleanUp], ready > 0 {
                HStack {
                    Label("\(Format.bytes(ready)) ready to free", systemImage: "sparkles").foregroundStyle(Theme.accent)
                    Spacer()
                    Button("Review") { open(.cleanUp) }.buttonStyle(.borderless)
                }
                .font(.callout)
            }
        }
    }

    private var metersSection: some View {
        HStack(spacing: 10) {
            PanelCard {
                Text("Memory").font(.caption).foregroundStyle(.secondary)
                Text(Format.percent(monitor.memory.used, of: monitor.memory.total)).font(.title3.weight(.semibold)).monospacedDigit()
                SegmentedBar(segments: MemoryColors.segments(monitor.memory), total: monitor.memory.total, height: 5, legend: false)
                Text("\(Format.bytes(monitor.memory.used)) · \(monitor.pressure.label)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            PanelCard {
                Text("CPU").font(.caption).foregroundStyle(.secondary)
                Text("\(Int((monitor.cpu * 100).rounded()))%").font(.title3.weight(.semibold)).monospacedDigit()
                Sparkline(values: monitor.cpuHistory).frame(height: 18)
                Text(monitor.temperature.map { "\(Int($0.rounded()))°C" } ?? "Thermal: \(monitor.thermalLabel)")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private var appsSection: some View {
        PanelCard {
            Text("Using the most memory").font(.caption).foregroundStyle(.secondary)
            if monitor.apps.isEmpty {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            }
            ForEach(monitor.apps.prefix(5)) { a in
                HStack(spacing: 8) {
                    SmallAppIcon(url: a.bundleURL, image: a.icon, size: 18)
                    Text(a.name).lineLimit(1)
                    Spacer()
                    Text(Format.bytes(a.memory)).monospacedDigit().foregroundStyle(.secondary)
                    Button { a.quit() } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary).help("Quit \(a.name)")
                }
                .font(.callout)
            }
        }
    }

    private var actionsSection: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Button(busy == "memory" ? "Freeing…" : "Free up memory") { freeMemory() }
                    .buttonStyle(PanelButtonStyle()).disabled(busy != nil)
                Button(busy == "trash" ? "Emptying…" : "Empty Trash") { confirmTrash = true }
                    .buttonStyle(PanelButtonStyle()).disabled(busy != nil)
            }
            if !externalVolumes.isEmpty {
                Button(busy == "eject" ? "Ejecting…" : "Eject \(externalVolumes.count) external volume\(externalVolumes.count == 1 ? "" : "s")") { ejectAll() }
                    .buttonStyle(PanelButtonStyle()).disabled(busy != nil)
            }
            if confirmTrash {
                PanelCard {
                    Text("Permanently erase everything in the Trash?").font(.callout.weight(.medium))
                    Text("This can't be undone.").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Cancel") { confirmTrash = false }.buttonStyle(PanelButtonStyle())
                        Button("Empty Trash") { confirmTrash = false; emptyTrash() }.buttonStyle(PanelButtonStyle(destructive: true))
                    }
                }
            }
        }
    }

    private func batterySection(_ b: BatteryInfo) -> some View {
        PanelCard {
            HStack {
                Label("Battery", systemImage: b.isCharging ? "battery.100.bolt" : "battery.75").font(.callout.weight(.medium))
                Spacer()
                if let c = b.charge { Text("\(c)%").monospacedDigit().foregroundStyle(.secondary) }
            }
            HStack {
                Text("Condition: \(b.condition)")
                if let h = b.healthFraction { Text("· \(Int((h * 100).rounded()))% capacity") }
                Spacer()
                Text("\(b.cycleCount) cycles")
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Actions

    private func open(_ tool: Tool) {
        state.selection = tool
        HotKey.shared.openMain = { openWindow(id: "main") }
        HotKey.shared.showMain()
    }

    private func freeMemory() {
        busy = "memory"
        Task {
            let r = await Shell.runAsAdmin("/usr/sbin/purge")
            busy = nil
            if r.ok {
                MaintenanceCatalog.markRun("memory")
                ActionLog.shared.increment("maintenanceRuns")
                state.show("Memory cache cleared")
            }
        }
    }

    private func emptyTrash() {
        busy = "trash"
        Task {
            let ok = await TrashService.emptyTrash()
            busy = nil
            state.refreshDisk()
            state.show(ok ? "Trash emptied" : "Couldn't empty the Trash")
        }
    }

    private func ejectAll() {
        busy = "eject"
        let vols = externalVolumes
        Task {
            var failed = 0
            for v in vols {
                let ok = await Task.detached { (try? NSWorkspace.shared.unmountAndEjectDevice(at: v)) != nil }.value
                if !ok { failed += 1 }
            }
            busy = nil
            externalVolumes = Self.ejectableVolumes()
            state.show(failed == 0 ? "Ejected \(vols.count) volume\(vols.count == 1 ? "" : "s")" : "\(failed) volume\(failed == 1 ? "" : "s") couldn't be ejected (in use?)")
        }
    }

    static func ejectableVolumes() -> [URL] {
        let keys: [URLResourceKey] = [.volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey, .volumeIsLocalKey]
        let vols = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return vols.filter { u in
            guard u.path != "/", let v = try? u.resourceValues(forKeys: Set(keys)) else { return false }
            return (v.volumeIsEjectable == true || v.volumeIsRemovable == true || v.volumeIsInternal == false) && v.volumeIsLocal != false
        }
    }
}

// MARK: - Panel styling

struct PanelCard<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) { content() }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct PanelButtonStyle: ButtonStyle {
    var prominent = false
    var destructive = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .foregroundStyle(destructive ? Color.white : prominent ? Color.black : Color.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(destructive ? Theme.danger : prominent ? Color.white : Theme.cardStrong,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}
