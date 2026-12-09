import SwiftUI
import ClearwayCore

@MainActor
final class SecurityModel: ObservableObject {
    static let shared = SecurityModel()

    @Published var protections: [ProtectionStatus] = []
    @Published var items: [LaunchItem] = []
    @Published var loading = false
    @Published var loaded = false

    var protectionsOn: Int { protections.filter { $0.isOn == true }.count }
    var protectionsOff: [ProtectionStatus] { protections.filter { $0.isOn == false } }
    var unusual: [LaunchItem] { items.filter { $0.severity > .none } }
    var toReview: Int { protectionsOff.count + unusual.count }

    func load() {
        guard !loading else { return }
        loading = true
        Task {
            let (p, i) = await Task.detached { (SecurityProbe.protections(), StartupScanner.scan()) }.value
            protections = p
            items = i
            loading = false
            loaded = true
        }
    }
}

struct SecurityView: View {
    @ObservedObject private var model = SecurityModel.shared

    var body: some View {
        ToolPage(title: "Security", subtitle: "Your Mac's built-in protections at a glance.",
                 rescan: model.load, scanning: model.loading) {
            if !model.loaded {
                ScanningView(title: "Checking your protections…", detail: "Gatekeeper, XProtect, SIP, FileVault, firewall and startup items")
            } else {
                hero
                SectionTitle(title: "macOS protection", trailing: "\(model.protectionsOn) of \(model.protections.count) on")
                TableCard {
                    TableHeader(columns: [("Protection", nil), ("Status", 90), ("", 120)])
                    ForEach(model.protections) { ProtectionRow(status: $0) }
                }
                SectionTitle(title: "Starts automatically", trailing: "\(model.items.count) item\(model.items.count == 1 ? "" : "s")")
                if model.items.isEmpty {
                    EmptyState(symbol: "checkmark.circle", title: "Nothing starts automatically",
                               message: "No launch agents or daemons were found in your Library or the system Library.", big: false)
                } else {
                    TableCard {
                        TableHeader(columns: [("Item", nil), ("Made by", 220), ("Type", 120), ("", 120)])
                        ForEach(model.items) { StartupRow(item: $0) }
                    }
                    if !model.unusual.isEmpty {
                        ProtectionNote(symbol: "ladybug", text: "Unusual doesn't mean harmful: many developer tools start this way. To remove a startup item, use Malware Removal, which stops it first and keeps a copy in the Trash.")
                    }
                }
            }
        }
        .onAppear { if !model.loaded { model.load() } }
    }

    private var hero: some View {
        let n = model.toReview
        let sentence: String
        if n == 0 {
            sentence = "Every built-in protection is on and nothing odd starts with your Mac."
        } else if model.protectionsOff.isEmpty {
            sentence = "Your protections are on. A few startup items are worth a second look."
        } else {
            sentence = "Turn on " + model.protectionsOff.map(\.title).joined(separator: ", ") + " to close the gap."
        }
        return HeroCard(
            eyebrow: n == 0 ? "Protected" : "Worth a look",
            value: n == 0 ? "All good" : "\(n) to review",
            sentence: sentence,
            stats: [
                Stat(label: "Protections", value: "\(model.protectionsOn) of \(model.protections.count)", caption: "on"),
                Stat(label: "Startup items", value: "\(model.items.count)", caption: "reviewed"),
                Stat(label: "Unusual", value: "\(model.unusual.count)", caption: "to check"),
            ])
    }
}

private struct ProtectionRow: View {
    let status: ProtectionStatus
    var body: some View {
        HStack(spacing: 16) {
            IconTile(symbol: status.symbol, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(status.title).font(.title3.weight(.medium))
                Text(status.explanation).foregroundStyle(.secondary).lineLimit(2)
                Text(status.detail).font(.callout).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                switch status.isOn {
                case .some(true): Pill(text: "On", tint: Theme.accent)
                case .some(false): Pill(text: "Off", tint: Theme.warn)
                case .none: Pill(text: "Unknown", tint: .secondary)
                }
            }
            .frame(width: 90, alignment: .leading)
            Group {
                if status.isOn != true {
                    if let anchor = status.settingsAnchor {
                        Button(status.isOn == false ? "Turn on" : "Open") { Apps.openSettings(anchor) }
                            .buttonStyle(SoftButtonStyle())
                    } else {
                        Text("From Recovery").font(.callout).foregroundStyle(.secondary)
                            .help("System Integrity Protection can only be turned on from macOS Recovery with `csrutil enable`.")
                    }
                } else {
                    Color.clear
                }
            }
            .frame(width: 120, alignment: .trailing)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }
}

private struct StartupRow: View {
    let item: LaunchItem
    var body: some View {
        HStack(spacing: 16) {
            LaunchItemIcon(item: item)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(item.displayName).font(.body.weight(.medium)).lineLimit(1)
                    if item.severity > .none { Pill(text: item.severity.label, tint: item.severity.tint) }
                }
                if item.severity > .none {
                    Text(item.reasons.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
                ProtectionPath(url: item.plist)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(item.madeBy).foregroundStyle(item.signing.trusted && item.script == nil ? .primary : .secondary)
                .lineLimit(2).frame(width: 220, alignment: .leading)
            Text(item.typeLabel).foregroundStyle(.secondary).frame(width: 120, alignment: .leading)
            HStack {
                Spacer()
                ProtectionRevealButton(url: item.plist)
            }
            .frame(width: 120)
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
    }
}
