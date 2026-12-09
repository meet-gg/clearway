import SwiftUI
import AppKit
import ClearwayCore

@MainActor
final class PermissionsModel: ObservableObject {
    static let shared = PermissionsModel()

    @Published var grants: [TCCGrant] = []
    @Published var readable = false
    @Published var loading = false
    @Published var loaded = false
    private var names: [String: (String, URL?)] = [:]

    func load() {
        guard !loading else { return }
        loading = true
        Task {
            let r = await Task.detached { TCCReader.readAll() }.value
            grants = r.grants
            readable = r.readable
            loading = false
            loaded = true
        }
    }

    func grants(for c: PermissionCategory) -> [TCCGrant] {
        grants.filter { c.services.contains($0.service) }
            .sorted { (name(for: $0.client, isPath: $0.clientIsPath).0).localizedCaseInsensitiveCompare(name(for: $1.client, isPath: $1.clientIsPath).0) == .orderedAscending }
    }

    /// Apps allowed to use any category (deduplicated).
    var appsWithAccess: Int { Set(grants.filter(\.allowed).map(\.client)).count }

    func allowedCount(_ c: PermissionCategory) -> Int { grants(for: c).filter(\.allowed).count }

    /// Display name and app URL for a bundle id or path.
    func name(for client: String, isPath: Bool) -> (String, URL?) {
        if let n = names[client] { return n }
        var result: (String, URL?)
        if isPath {
            let u = URL(fileURLWithPath: client)
            result = (u.lastPathComponent, FileManager.default.fileExists(atPath: client) ? u : nil)
        } else if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: client) {
            result = (FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: ""), u)
        } else {
            result = (client, nil)
        }
        names[client] = result
        return result
    }

    func reset(_ g: TCCGrant) {
        Task {
            let r = await TCCReader.reset(service: g.service, bundleID: g.client)
            let app = name(for: g.client, isPath: g.clientIsPath).0
            AppState.shared.show(r.ok ? "Reset \(app). macOS will ask it again next time." : "Couldn't reset \(app): \(r.error.trimmingCharacters(in: .whitespacesAndNewlines))")
            load()
        }
    }
}

struct PermissionsView: View {
    @ObservedObject private var model = PermissionsModel.shared
    @State private var pendingReset: TCCGrant?

    private let headline = ["camera", "microphone", "screen", "fda"]

    var body: some View {
        ToolPage(title: "App Permissions", subtitle: "Which apps can use your camera, mic, screen and files.",
                 rescan: model.load, scanning: model.loading) {
            if !model.loaded {
                ScanningView(title: "Reading permissions…")
            } else if !model.readable {
                noAccessCard
                SectionTitle(title: "Review in System Settings")
                TableCard {
                    ForEach(PermissionCategory.all) { c in CategoryHeaderRow(category: c, count: nil) }
                }
            } else {
                hero
                ForEach(PermissionCategory.all) { c in categoryBlock(c) }
                ProtectionNote(symbol: "info.circle", text: "macOS doesn't let other apps take a permission away. Reset clears an app's answer for permissions you granted yourself, so it has to ask again; system-wide permissions (like Screen Recording and Full Disk Access) can only be changed in System Settings.")
            }
        }
        .onAppear { if !model.loaded { model.load() } }
        .alert("Reset this permission?", isPresented: Binding(get: { pendingReset != nil }, set: { if !$0 { pendingReset = nil } })) {
            Button("Reset", role: .destructive) { if let g = pendingReset { model.reset(g) }; pendingReset = nil }
            Button("Cancel", role: .cancel) { pendingReset = nil }
        } message: {
            if let g = pendingReset {
                let app = model.name(for: g.client, isPath: g.clientIsPath).0
                let cat = PermissionCategory.all.first { $0.services.contains(g.service) }?.title ?? g.service
                Text("\(app) loses its \(cat) answer and macOS asks again the next time it needs it. The app may need to restart.")
            }
        }
    }

    private var hero: some View {
        let stats = headline.compactMap { key in PermissionCategory.all.first { $0.key == key } }
            .map { Stat(label: $0.title, value: "\(model.allowedCount($0))", caption: "apps") }
        return HeroCard(eyebrow: "Access you've given", value: "\(model.appsWithAccess) apps",
                        sentence: "can use at least one protected part of your Mac.", stats: stats)
    }

    private var noAccessCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                IconTile(symbol: "lock.shield", size: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text("See every app's permissions in one place").font(.title3.weight(.semibold))
                    Text("macOS keeps the permission list in a protected file. With Full Disk Access, Clearway can read it (read-only) and show which apps can use your camera, microphone, screen and more. Without it, you can still review each category in System Settings.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 10) {
                Button("Grant Full Disk Access") { FullDiskAccess.openSettings() }.buttonStyle(PrimaryButtonStyle())
                Button("Check again") { model.load() }.buttonStyle(SoftButtonStyle())
            }
        }
        .card()
    }

    @ViewBuilder
    private func categoryBlock(_ c: PermissionCategory) -> some View {
        let list = model.grants(for: c)
        TableCard {
            CategoryHeaderRow(category: c, count: c.services.isEmpty ? nil : list.filter(\.allowed).count)
            if !c.services.isEmpty {
                if list.isEmpty {
                    Text("No app has asked for this yet.").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 10)
                } else {
                    ForEach(list) { g in
                        GrantRow(grant: g, info: model.name(for: g.client, isPath: g.clientIsPath),
                                 target: g.target.map { model.name(for: $0, isPath: false).0 }) { pendingReset = g }
                    }
                }
            }
        }
    }
}

private struct CategoryHeaderRow: View {
    let category: PermissionCategory
    let count: Int?
    var body: some View {
        HStack(spacing: 16) {
            IconTile(symbol: category.symbol, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(category.title).font(.title3.weight(.semibold))
                    if let count { Text("\(count) allowed").foregroundStyle(.secondary) }
                }
                Text(category.explanation).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Button("Manage") { Apps.openSettings(category.settingsPath) }.buttonStyle(SoftButtonStyle())
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
    }
}

private struct GrantRow: View {
    let grant: TCCGrant
    let info: (String, URL?)
    let target: String?
    let reset: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let u = info.1 { AppIconTile(url: u, size: 30) } else { IconTile(symbol: "app.dashed", size: 30) }
            }
            .padding(.leading, 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.0).lineLimit(1)
                if let target { Text("Can control \(target)").font(.callout).foregroundStyle(.secondary) }
                if grant.clientIsPath { ProtectionPath(url: URL(fileURLWithPath: grant.client)) }
            }
            Spacer()
            switch grant.authValue {
            case 2: Pill(text: "Allowed", tint: Theme.accent)
            case 3: Pill(text: "Limited", tint: Theme.warn)
            default: Pill(text: "Denied", tint: .secondary)
            }
            Group {
                if !grant.systemDB && !grant.clientIsPath {
                    Button("Reset", action: reset).buttonStyle(.borderless)
                } else {
                    Text("System-wide").font(.caption).foregroundStyle(.tertiary)
                }
            }
            .frame(width: 90, alignment: .trailing)
        }
        .padding(.horizontal, 20).padding(.vertical, 6)
    }
}
