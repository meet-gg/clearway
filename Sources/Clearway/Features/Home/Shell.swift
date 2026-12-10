import SwiftUI
import AppKit
import ClearwayCore

// MARK: - Settings window

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            safety.tabItem { Label("Safety", systemImage: "lock.shield") }
            UpdateSettings().tabItem { Label("Updates", systemImage: "arrow.down.circle") }
            ScrollView { RecentlyRemovedList().padding(20) }
                .tabItem { Label("Recently removed", systemImage: "clock.arrow.circlepath") }
        }
        .frame(width: 760, height: 520)
        .preferredColorScheme(settings.theme == "light" ? .light : settings.theme == "dark" ? .dark : nil)
    }

    private var general: some View {
        Form {
            Picker("Appearance", selection: $settings.theme) {
                Text("System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark")
            }
            Toggle("Show in menu bar (⌥⌘S opens it)", isOn: $settings.showMenuBar)
            Picker("Smart Care reminders", selection: $settings.smartCareSchedule) {
                Text("Off").tag("off"); Text("Weekly").tag("weekly"); Text("Monthly").tag("monthly")
            }
            Stepper("Offer AI chat sessions older than \(settings.sessionAgeDays) days", value: $settings.sessionAgeDays, in: 14...365, step: 7)
            LabeledContent("Full Disk Access") {
                HStack {
                    Text(FullDiskAccess.granted ? "Granted" : "Not granted").foregroundStyle(.secondary)
                    Button("Open Settings") { FullDiskAccess.openSettings() }
                }
            }
            Button("Show welcome screen again") { settings.onboarded = false }
        }
        .formStyle(.grouped)
    }

    private var safety: some View {
        Form {
            Section {
                ForEach(settings.excludedFolders, id: \.self) { p in
                    HStack {
                        Image(systemName: "folder")
                        Text(p).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button { settings.excludedFolders.removeAll { $0 == p } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    }
                }
                Button("Add folder…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true
                    if panel.runModal() == .OK {
                        for u in panel.urls where !settings.excludedFolders.contains(u.path) { settings.excludedFolders.append(u.path) }
                    }
                }
            } header: {
                Text("Excluded folders")
            } footer: {
                Text("Never scanned, moved or deleted by any tool.").foregroundStyle(.secondary)
            }
            Section("Never touch") {
                if settings.neverTouch.isEmpty {
                    Text("Right-click an item in Clean Up, Large Files or Storage Map and choose “Never touch this”.").foregroundStyle(.secondary)
                }
                ForEach(settings.neverTouch, id: \.self) { p in
                    HStack {
                        Text(p).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button { settings.neverTouch.removeAll { $0 == p } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - ⌘K command bar

struct CommandBar: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var index = 0

    private var matches: [Tool] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? Tool.allCases : Tool.allCases.filter { $0.title.lowercased().contains(q) || $0.section.rawValue.lowercased().contains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Jump to a tool…", text: $query)
                    .textFieldStyle(.plain).font(.title2)
                    .onSubmit { go() }
                    .onChange(of: query) { index = 0 }
            }
            .padding(18)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(matches.enumerated()), id: \.element) { i, t in
                            HStack(spacing: 12) {
                                Image(systemName: t.symbol).frame(width: 22)
                                Text(t.title)
                                Spacer()
                                Text(t.section.rawValue).foregroundStyle(.secondary).font(.caption)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .background(i == index ? Theme.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                            .onTapGesture { index = i; go() }
                            .id(i)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: index) { proxy.scrollTo(index) }
            }
        }
        .frame(width: 520, height: 420)
        .onKeyPress(.downArrow) { index = min(index + 1, max(0, matches.count - 1)); return .handled }
        .onKeyPress(.upArrow) { index = max(index - 1, 0); return .handled }
        .onKeyPress(.escape) { dismiss(); return .handled }
    }

    private func go() {
        guard matches.indices.contains(index) else { return }
        state.selection = matches[index]
        dismiss()
    }
}

// MARK: - Onboarding

struct OnboardingView: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var fda = FullDiskAccess.granted

    var body: some View {
        VStack(spacing: 22) {
            Illustration(symbol: "sparkles").frame(height: 220)
            Text("Welcome to Clearway").font(Theme.display(38))
            Text("See what's filling your Mac, understand every item, and clean only what you choose.")
                .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 520)

            VStack(alignment: .leading, spacing: 14) {
                point("magnifyingglass", "Scanning changes nothing", "Every scan only reads. You review before anything moves.")
                point("arrow.uturn.backward", "Everything goes to the Trash", "Put items back any time from the Trash or Recently removed.")
                point("lock", "Stays on this Mac", "No account, no analytics. File names never leave your computer.")
            }
            .frame(maxWidth: 520)

            HStack(spacing: 14) {
                IconTile(symbol: "externaldrive.badge.checkmark")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Full Disk Access (optional)").font(.headline)
                    Text("Lets Clearway measure Mail downloads, device backups, Safari data and the Trash. Everything else works without it.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if fda { Pill(text: "Granted") } else {
                    Button("Open Settings") { FullDiskAccess.openSettings() }.buttonStyle(SoftButtonStyle())
                }
            }
            .card(padding: 16)
            .frame(maxWidth: 560)

            Button("Get started") { settings.onboarded = true }.buttonStyle(PrimaryButtonStyle())
        }
        .padding(40)
        .frame(width: 680)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in fda = FullDiskAccess.granted }
    }

    private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Theme.accent).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary)
            }
        }
    }
}
