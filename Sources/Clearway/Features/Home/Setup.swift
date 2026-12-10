import SwiftUI
import AppKit
import Carbon
import ServiceManagement
import UserNotifications
import ClearwayCore

// MARK: - Permission model

/// Everything Clearway may ask macOS for, each requested once and tracked live.
@MainActor
final class Permissions: ObservableObject {
    static let shared = Permissions()

    enum Kind: String, CaseIterable, Identifiable {
        case fullDisk, notifications, finder, login
        var id: String { rawValue }
    }

    enum State: Equatable { case unknown, needed, asking, granted, denied }

    @Published private(set) var states: [Kind: State] = [:]
    private var timer: Timer?

    var grantedCount: Int { Kind.allCases.filter { states[$0] == .granted }.count }

    func state(_ k: Kind) -> State { states[k] ?? .unknown }

    /// First permission that still needs attention (the highlighted step).
    var current: Kind? { Kind.allCases.first { state($0) != .granted && state($0) != .denied } }

    func startWatching() {
        refresh()
        guard timer == nil else { return }
        // Full Disk Access is granted in System Settings, so poll while the setup screen is open.
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            Task { @MainActor in Permissions.shared.refresh() }
        }
    }

    func stopWatching() { timer?.invalidate(); timer = nil }

    func refresh() {
        Access.refresh()
        set(.fullDisk, FullDiskAccess.granted ? .granted : .needed)
        set(.login, SMAppService.mainApp.status == .enabled ? .granted : .needed)
        if state(.finder) != .asking {
            Task.detached(priority: .utility) {
                let s = Self.finderStatus(ask: false)
                await MainActor.run { Permissions.shared.set(.finder, s) }
            }
        }
        guard Self.canNotify else { set(.notifications, .denied); return }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let s: State
            switch settings.authorizationStatus {
            case .authorized, .provisional: s = .granted
            case .denied: s = .denied
            default: s = .needed
            }
            Task { @MainActor in Permissions.shared.set(.notifications, s) }
        }
    }

    private func set(_ k: Kind, _ s: State) {
        if states[k] != s { withAnimation(.snappy) { states[k] = s } }
    }

    // MARK: Requests

    func request(_ k: Kind) {
        switch k {
        case .fullDisk:
            FullDiskAccess.openSettings()
        case .notifications:
            guard Self.canNotify else { return }
            set(.notifications, .asking)
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { ok, _ in
                Task { @MainActor in
                    Permissions.shared.set(.notifications, ok ? .granted : .denied)
                    if !ok { Apps.openSettings("com.apple.preference.notifications") }
                }
            }
        case .finder:
            set(.finder, .asking)
            Task.detached(priority: .userInitiated) {
                let s = Self.finderStatus(ask: true)
                await MainActor.run {
                    Permissions.shared.set(.finder, s)
                    if s == .denied { Apps.openSettings("com.apple.preference.security?Privacy_Automation") }
                }
            }
        case .login:
            do { try SMAppService.mainApp.register() } catch { SMAppService.openSystemSettingsLoginItems() }
            refresh()
        }
    }

    func openSettings(for k: Kind) {
        switch k {
        case .fullDisk: FullDiskAccess.openSettings()
        case .notifications: Apps.openSettings("com.apple.preference.notifications")
        case .finder: Apps.openSettings("com.apple.preference.security?Privacy_Automation")
        case .login: SMAppService.openSystemSettingsLoginItems()
        }
    }

    /// UNUserNotificationCenter needs a real app bundle; it traps when run as a bare executable.
    static var canNotify: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    /// Apple Events permission for Finder (used to move root-owned items to the Trash with Put Back).
    nonisolated static func finderStatus(ask: Bool) -> State {
        var addr = AEAddressDesc()
        let bid = Array("com.apple.finder".utf8)
        let created = bid.withUnsafeBytes { AECreateDesc(DescType(typeApplicationBundleID), $0.baseAddress, bid.count, &addr) }
        guard created == noErr else { return .unknown }
        defer { AEDisposeDesc(&addr) }
        let status = AEDeterminePermissionToAutomateTarget(&addr, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask)
        switch Int(status) {
        case Int(noErr): return .granted
        case -1743: return .denied            // errAEEventNotPermitted
        case -1744: return .needed            // errAEEventWouldRequireUserConsent
        default: return .needed
        }
    }
}

// MARK: - Copy

extension Permissions.Kind {
    var title: String {
        switch self {
        case .fullDisk: return "Full Disk Access"
        case .notifications: return "Notifications"
        case .finder: return "Finder control"
        case .login: return "Open at login"
        }
    }

    var why: String {
        switch self {
        case .fullDisk: return "One grant instead of a macOS pop-up for every folder and app. Clearway still only reads until you choose to clean."
        case .notifications: return "Tells you when an update is ready, when space runs low, and when Smart Care finds something."
        case .finder: return "Lets Clearway move protected items to the Trash through Finder, so Put Back always works."
        case .login: return "Keeps the menu bar monitor and Smart Care reminders running after a restart."
        }
    }

    var symbol: String {
        switch self {
        case .fullDisk: return "externaldrive.badge.checkmark"
        case .notifications: return "bell.badge"
        case .finder: return "folder.badge.gearshape"
        case .login: return "power"
        }
    }

    var recommended: Bool { self == .fullDisk }

    var action: String {
        switch self {
        case .fullDisk: return "Open Settings"
        case .notifications: return "Allow"
        case .finder: return "Allow"
        case .login: return "Turn On"
        }
    }

    var hint: String? {
        switch self {
        case .fullDisk: return "In System Settings, switch on Clearway, or drag the icon on the left into the list."
        default: return nil
        }
    }
}

// MARK: - Setup screen (first launch)

struct SetupView: View {
    @ObservedObject private var perms = Permissions.shared
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                header
                VStack(spacing: 12) {
                    ForEach(Array(Permissions.Kind.allCases.enumerated()), id: \.element) { i, k in
                        PermissionRow(kind: k, step: i + 1, highlighted: perms.current == k)
                    }
                }
                footer
            }
            .frame(maxWidth: 640)
            .padding(.horizontal, 40).padding(.vertical, 28)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
        .onAppear { perms.startWatching() }
        .onDisappear { perms.stopWatching() }
    }

    private var header: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
            Text("Set up Clearway").font(Theme.display(34))
            Text("A few permissions, each asked once. Clearway never shows these pop-ups again, and scanning never changes anything.")
                .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            ProgressView(value: Double(perms.grantedCount), total: Double(Permissions.Kind.allCases.count))
                .frame(maxWidth: 260).tint(Theme.accent)
            Text("\(perms.grantedCount) of \(Permissions.Kind.allCases.count) done").font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private var footer: some View {
        let fda = perms.state(.fullDisk) == .granted
        return VStack(spacing: 10) {
            Button { finish() } label: {
                Text(perms.current == nil || fda ? "Start using Clearway" : "Continue without Full Disk Access")
                    .frame(minWidth: 240)
            }
            .buttonStyle(PrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
            Text("You can change any of these later in Settings › Permissions.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }

    private func finish() {
        perms.stopWatching()
        withAnimation(.smooth) { settings.onboarded = true }
    }
}

struct PermissionRow: View {
    @ObservedObject private var perms = Permissions.shared
    let kind: Permissions.Kind
    var step: Int? = nil
    var highlighted = false

    private var state: Permissions.State { perms.state(kind) }
    private var granted: Bool { state == .granted }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            badge
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(kind.title).font(.headline)
                    if kind.recommended && !granted { Pill(text: "Recommended", tint: .orange) }
                }
                Text(kind.why).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if highlighted, let hint = kind.hint {
                    HStack(spacing: 10) {
                        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 28, height: 28)
                            .onDrag { NSItemProvider(contentsOf: Bundle.main.bundleURL) ?? NSItemProvider() }
                            .help("Drag into the Full Disk Access list")
                        Text(hint).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.top, 4)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .background(background, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
            .strokeBorder(highlighted ? Theme.accent.opacity(0.6) : (granted ? Color.green.opacity(0.35) : .clear), lineWidth: 1.5))
        .opacity(highlighted || granted || step == nil ? 1 : 0.72)
        .animation(.snappy, value: state)
        .animation(.snappy, value: highlighted)
    }

    private var background: Color {
        granted ? Color.green.opacity(0.08) : (highlighted ? Theme.accent.opacity(0.07) : Theme.card)
    }

    private var badge: some View {
        ZStack {
            Circle().fill(granted ? Color.green : (highlighted ? Theme.accent : Theme.cardStrong))
            if granted {
                Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                    .transition(.scale.combined(with: .opacity))
            } else {
                Image(systemName: kind.symbol).font(.system(size: 15, weight: .medium))
                    .foregroundStyle(highlighted ? .white : .secondary)
            }
        }
        .frame(width: 38, height: 38)
    }

    @ViewBuilder
    private var trailing: some View {
        switch state {
        case .granted:
            Label("Granted", systemImage: "checkmark.circle.fill").labelStyle(.titleAndIcon)
                .font(.callout.weight(.semibold)).foregroundStyle(.green)
        case .asking:
            ProgressView().controlSize(.small).frame(width: 90)
        case .denied:
            Button("Open Settings") { perms.openSettings(for: kind) }.buttonStyle(SoftButtonStyle())
        default:
            if highlighted {
                Button(kind.action) { perms.request(kind) }.buttonStyle(PrimaryButtonStyle())
            } else {
                Button(kind.action) { perms.request(kind) }.buttonStyle(SoftButtonStyle())
            }
        }
    }
}

/// Settings › Permissions: the same list, any time.
struct PermissionsSettings: View {
    @ObservedObject private var perms = Permissions.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                ForEach(Permissions.Kind.allCases) { k in PermissionRow(kind: k) }
                Text("Clearway asks for each permission once. Revoke any of them in System Settings › Privacy & Security.")
                    .font(.caption).foregroundStyle(.secondary).padding(.top, 4)
            }
            .padding(20)
        }
        .onAppear { perms.startWatching() }
        .onDisappear { perms.stopWatching() }
    }
}
