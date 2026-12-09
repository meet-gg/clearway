import SwiftUI
import ClearwayCore

/// Small pieces shared by the Protection pages (prefixed to avoid clashing with other features).

/// Monospaced, middle-truncated path ("~/Library/LaunchAgents/…").
struct ProtectionPath: View {
    let url: URL
    var body: some View {
        Text(Format.path(url))
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(.tertiary)
            .lineLimit(1).truncationMode(.middle)
            .help(url.path)
    }
}

/// Inline info card with an icon, used for caveats like "overwriting is best-effort on SSDs".
struct ProtectionNote: View {
    let symbol: String
    let text: String
    var tint: Color = .secondary
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(tint).font(.title3)
            Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct ProtectionRevealButton: View {
    let url: URL
    var body: some View {
        Button { Apps.reveal(url) } label: { Image(systemName: "magnifyingglass") }
            .buttonStyle(.borderless)
            .help("Show in Finder")
            .disabled(!FileManager.default.fileExists(atPath: url.path))
    }
}

extension Severity {
    var tint: Color {
        switch self {
        case .knownMalware: return Theme.danger
        case .suspicious: return Theme.warn
        case .unusual: return .secondary
        case .none: return Theme.accent
        }
    }

    var symbol: String {
        switch self {
        case .knownMalware: return "xmark.octagon.fill"
        case .suspicious: return "exclamationmark.triangle.fill"
        case .unusual: return "questionmark.circle.fill"
        case .none: return "checkmark.circle.fill"
        }
    }
}

/// Icon for a launch item: its app's icon when it belongs to one, else a gear.
struct LaunchItemIcon: View {
    let item: LaunchItem
    var size: CGFloat = 36
    var body: some View {
        if let app = item.appURL, FileManager.default.fileExists(atPath: app.path) {
            AppIconTile(url: app, size: size)
        } else {
            IconTile(symbol: item.isDaemon ? "gearshape.2" : "gearshape", size: size)
        }
    }
}
