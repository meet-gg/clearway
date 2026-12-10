import SwiftUI
import ClearwayCore

struct RootView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var updater = AppUpdater.shared

    var body: some View {
        Group {
            if settings.onboarded { main } else { SetupView().transition(.opacity) }
        }
        .animation(.smooth, value: settings.onboarded)
        .preferredColorScheme(settings.theme == "light" ? .light : settings.theme == "dark" ? .dark : nil)
        .tint(Theme.accent)
    }

    private var main: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 230, ideal: 260, max: 320)
        } detail: {
            ZStack(alignment: .bottomTrailing) {
                state.selection.view
                    .id(state.selection)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                ToastHost()
            }
        }
        .sheet(isPresented: $state.showCommandBar) { CommandBar() }
        .sheet(isPresented: Binding(get: { updater.showPrompt && settings.onboarded }, set: { if !$0 { updater.dismiss() } })) {
            UpdatePrompt()
        }
        .onAppear {
            state.refreshDisk()
            // Warm the slow login/background-items dump so Performance and Security open fast.
            Task.detached(priority: .utility) { _ = StartupItems.load() }
            // Fill the Clean Up sidebar badge in the background so it shows before the page is opened.
            Task {
                guard state.badges[.cleanUp] == nil else { return }
                let r = await Access.$quiet.withValue(true) { await CleanupScanner.scan(sessionAgeDays: AppSettings.shared.sessionAgeDays) }
                let safe = r.groups.filter { $0.safety == .safe }.reduce(0) { $0 + $1.size }
                if state.badges[.cleanUp] == nil { state.badges[.cleanUp] = safe }
            }
        }
    }
}

struct Sidebar: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            // Custom sidebar (instead of List) so selection uses our neutral highlight, not the system accent.
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    BrandHeader()
                    ForEach(ToolSection.allCases, id: \.self) { section in
                        if section != .home {
                            Text(section.rawValue)
                                .font(.headline).foregroundStyle(.secondary)
                                .padding(.horizontal, 12).padding(.top, 18).padding(.bottom, 6)
                        }
                        ForEach(Tool.allCases.filter { $0.section == section }) { row($0) }
                    }
                }
                .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 12)
            }

            UpdateBanner()
            Divider()
            HStack(spacing: 10) {
                Text(initials)
                    .font(.headline).foregroundStyle(.black)
                    .frame(width: 36, height: 36)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 1) {
                    Text(Apps.macName).font(.headline).lineLimit(1)
                    Text("\(Format.bytes(state.disk.free)) free").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                SettingsLink { Image(systemName: "gearshape") }.buttonStyle(.borderless)
            }
            .padding(14)
        }
    }

    private var initials: String {
        let words = Apps.macName.split(separator: " ").prefix(2)
        return words.map { String($0.prefix(1)) }.joined().uppercased()
    }

    private func row(_ t: Tool) -> some View {
        let selected = state.selection == t
        return Button { state.selection = t } label: {
            HStack(spacing: 12) {
                Image(systemName: t.symbol)
                    .font(.system(size: 15))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .frame(width: 22)
                Text(t.title).font(.system(size: 14.5, weight: selected ? .medium : .regular))
                Spacer()
                if let b = state.badges[t], b > 0 {
                    Text(Format.bytes(b)).font(.caption.weight(.medium)).monospacedDigit()
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Theme.cardStrong, in: Capsule())
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(selected ? Color.primary.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ToastHost: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        if let t = state.toast {
            HStack(spacing: 14) {
                Image(systemName: "arrow.uturn.backward.circle").font(.title2).foregroundStyle(Theme.accent)
                Text(t.message).font(.body.weight(.medium))
                if let undo = t.undo {
                    Button("Undo") {
                        state.toast = nil
                        Task { await undo() }
                    }.buttonStyle(PrimaryButtonStyle())
                }
                Button { state.toast = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .shadow(radius: 20)
            .padding(24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: t.id) {
                try? await Task.sleep(for: .seconds(12))
                if state.toast?.id == t.id { state.toast = nil }
            }
        }
    }
}


/// Logo and name at the top of the sidebar.
struct BrandHeader: View {
    var body: some View {
        HStack(spacing: 11) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().interpolation(.high)
                .frame(width: 34, height: 34)
                .shadow(color: Theme.accent.opacity(0.25), radius: 6, y: 2)
            VStack(alignment: .leading, spacing: 0) {
                Text("Clearway").font(Theme.display(22, weight: .medium))
                Text("Mac cleaner · v\(SelfUpdate.currentVersion ?? "dev")")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 10).padding(.bottom, 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Clearway")
    }
}
