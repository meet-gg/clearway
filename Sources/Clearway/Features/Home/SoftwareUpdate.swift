import SwiftUI
import AppKit
import UserNotifications
import ClearwayCore

/// Checks GitHub for new Clearway releases and drives the "Update available" popup.
@MainActor
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater()

    enum Phase: Equatable { case idle, checking, downloading(Double), installing, failed(String) }

    @Published private(set) var available: ClearwayRelease?
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var lastChecked: Date?
    @Published var showPrompt = false
    /// True when the user asked to check and we're showing the result (including "up to date").
    @Published private(set) var userInitiated = false

    @Published var autoCheck = UserDefaults.standard.object(forKey: "updates.autoCheck") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoCheck, forKey: "updates.autoCheck") }
    }
    @AppStorage("updates.skippedVersion") private var skippedVersion = ""
    @AppStorage("updates.remindAfter") private var remindAfter: Double = 0
    @AppStorage("updates.notifiedVersion") private var notifiedVersion = ""

    let current = SelfUpdate.currentVersion
    private var timer: Timer?

    var isBusy: Bool {
        switch phase { case .checking, .downloading, .installing: return true; default: return false }
    }

    /// Called once at launch: first check shortly after start, then every 6 hours.
    func start() {
        guard timer == nil else { return }
        Task { try? await Task.sleep(for: .seconds(4)); await self.check(userInitiated: false) }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in
            Task { @MainActor in await AppUpdater.shared.check(userInitiated: false) }
        }
    }

    func check(userInitiated: Bool) async {
        if !userInitiated && !autoCheck { return }
        if isBusy { if userInitiated { showPrompt = true; self.userInitiated = true }; return }
        if userInitiated { self.userInitiated = true; showPrompt = true }
        phase = .checking
        let rel = await SelfUpdate.latest()
        lastChecked = Date()
        phase = .idle
        guard let rel else {
            if userInitiated { phase = .failed("Couldn't reach GitHub. Check your internet connection and try again.") }
            return
        }
        guard SelfUpdate.isNewer(rel, than: current) else {
            available = nil
            return
        }
        available = rel
        guard !userInitiated else { return }
        // Automatic check: respect "Skip this version" and "Remind me later".
        if rel.version == skippedVersion || Date().timeIntervalSince1970 < remindAfter { return }
        self.userInitiated = false
        showPrompt = true
        notify(rel)
    }

    func remindLater() {
        remindAfter = Date().addingTimeInterval(24 * 3600).timeIntervalSince1970
        dismiss()
    }

    func skip() {
        if let v = available?.version { skippedVersion = v }
        dismiss()
    }

    func dismiss() {
        showPrompt = false
        userInitiated = false
        if case .failed = phase { phase = .idle }
    }

    func updateNow() {
        guard let rel = available, !isBusy else { return }
        let target = SelfUpdate.installTarget()
        guard SelfUpdate.canInstall(to: target) else {
            // No permission to replace the app here: hand over to the download page.
            NSWorkspace.shared.open(rel.page)
            phase = .failed("Clearway can't replace itself in \(target.deletingLastPathComponent().path). The download page is open: install the new version from there.")
            return
        }
        phase = .downloading(0)
        Task {
            do {
                let zip = try await SelfUpdate.download(rel) { p in
                    Task { @MainActor in AppUpdater.shared.phase = .downloading(p) }
                }
                phase = .installing
                let current = self.current
                let app = try await Task.detached { try SelfUpdate.prepare(zip: zip, expectedNewerThan: current) }.value
                try SelfUpdate.launchInstaller(newApp: app, target: target)
                try? await Task.sleep(for: .milliseconds(300))
                // The installer waits for this process to end. AppKit can refuse terminate() while a
                // sheet is open, so close windows first and exit for sure if it's still running.
                NSApp.windows.forEach { $0.close() }
                NSApp.terminate(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { exit(0) }
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func notify(_ rel: ClearwayRelease) {
        guard rel.version != notifiedVersion, !NSApp.isActive,
              Bundle.main.bundleURL.pathExtension == "app" else { return }
        notifiedVersion = rel.version
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { granted, _ in
            guard granted else { return }
            let c = UNMutableNotificationContent()
            c.title = "Clearway \(rel.version) is available"
            c.body = "Open Clearway to update. It takes a few seconds."
            center.add(UNNotificationRequest(identifier: "clearway.update.\(rel.version)", content: c, trigger: nil))
        }
    }
}

// MARK: - Popup

struct UpdatePrompt: View {
    @ObservedObject var updater = AppUpdater.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 6) {
                    Text(headline).font(Theme.display(24))
                    Text(subline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            content
            buttons
        }
        .padding(26)
        .frame(width: 520)
        .interactiveDismissDisabled(updater.isBusy)
    }

    private var headline: String {
        if case .checking = updater.phase { return "Checking for updates…" }
        if let rel = updater.available { return "Clearway \(rel.version) is here" }
        if case .failed = updater.phase { return "Update check failed" }
        return "You're up to date"
    }

    private var subline: String {
        let cur = updater.current ?? "dev build"
        if case .checking = updater.phase { return "Looking for the latest release on GitHub." }
        if updater.available != nil { return "You have \(cur). Updating takes a few seconds; Clearway reopens by itself and keeps your settings." }
        if case .failed(let msg) = updater.phase { return msg }
        return "Clearway \(cur) is the newest version."
    }

    @ViewBuilder
    private var content: some View {
        switch updater.phase {
        case .checking:
            ProgressView().controlSize(.small)
        case .downloading(let p):
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: p)
                Text("Downloading… \(Int(p * 100))%").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        case .installing:
            VStack(alignment: .leading, spacing: 6) {
                ProgressView()
                Text("Installing and restarting…").font(.caption).foregroundStyle(.secondary)
            }
        case .failed(let msg) where updater.available != nil:
            Label(msg, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        default:
            if let rel = updater.available { notes(rel) }
        }
    }

    private func notes(_ rel: ClearwayRelease) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What's new").font(.headline)
            ScrollView {
                Text(markdown(rel.notes.isEmpty ? "See the release page for details." : rel.notes))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(maxHeight: 200)
            .padding(12)
            .background(Theme.cardStrong, in: RoundedRectangle(cornerRadius: 10))
            Link("View release on GitHub", destination: rel.page).font(.caption)
        }
    }

    private func markdown(_ s: String) -> AttributedString {
        // Inline markdown only; the title is already shown above, so drop heading lines and
        // turn "- " bullets into real bullets.
        let cleaned = SelfUpdate.notesForDisplay(s)
        return (try? AttributedString(markdown: cleaned, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(cleaned)
    }

    @ViewBuilder
    private var buttons: some View {
        HStack {
            if updater.available != nil && !updater.isBusy {
                Button("Skip This Version") { updater.skip() }.buttonStyle(.borderless)
                Spacer()
                Button("Remind Me Later") { updater.remindLater() }.keyboardShortcut(.cancelAction)
                Button("Update Now") { updater.updateNow() }
                    .buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            } else if updater.isBusy {
                Spacer()
            } else {
                Spacer()
                if case .failed = updater.phase {
                    Button("Try Again") { Task { await updater.check(userInitiated: true) } }
                }
                Button("OK") { updater.dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// Small banner in the sidebar footer while an update is waiting.
struct UpdateBanner: View {
    @ObservedObject var updater = AppUpdater.shared

    var body: some View {
        if let rel = updater.available {
            Button { updater.showPrompt = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle.fill").font(.title3).foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Update available").font(.callout.weight(.semibold))
                        Text("Clearway \(rel.version)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("Update").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                }
                .padding(10)
                .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10).padding(.bottom, 8)
        }
    }
}

/// Settings › Updates tab.
struct UpdateSettings: View {
    @ObservedObject var updater = AppUpdater.shared

    var body: some View {
        Form {
            LabeledContent("Current version", value: updater.current ?? "Development build")
            Toggle("Check for updates automatically", isOn: $updater.autoCheck)
            LabeledContent("Last checked") {
                Text(updater.lastChecked.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Not yet")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Check Now") { Task { await updater.check(userInitiated: true) } }.disabled(updater.isBusy)
                if let rel = updater.available {
                    Button("Install \(rel.version)…") { updater.showPrompt = true }
                }
            }
            Text("Clearway checks GitHub for new releases. Only the release page is requested; nothing about you or your Mac is sent.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}
