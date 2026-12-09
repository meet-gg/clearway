import SwiftUI
import AppKit
import QuickLookThumbnailing
import ClearwayCore

// Small view helpers shared by the Declutter tools. Prefixed "DC" to avoid clashing with other feature folders.

let dcSixMonths: TimeInterval = 182 * 86_400

func dcCheckState(selected: Int, total: Int) -> CheckState {
    selected == 0 ? .off : (selected >= total ? .on : .mixed)
}

/// Rounded search field.
struct DCSearchField: View {
    let prompt: String
    @Binding var text: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: 320)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// "Label: Value ⌄" menu that picks one of several options.
struct DCMenu<T: Hashable>: View {
    let label: String
    let options: [(T, String)]
    @Binding var selection: T

    var body: some View {
        Menu {
            ForEach(options, id: \.0) { opt in
                Button {
                    selection = opt.0
                } label: {
                    if opt.0 == selection { Label(opt.1, systemImage: "checkmark") } else { Text(opt.1) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(label).foregroundStyle(.secondary)
                Text(options.first { $0.0 == selection }?.1 ?? "")
                Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .menuStyle(.button).buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

struct DCRevealButton: View {
    let url: URL
    var body: some View {
        Button { Apps.reveal(url) } label: { Image(systemName: "magnifyingglass.circle") .font(.title3) }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Show in Finder")
    }
}

/// Finder icon for a file.
struct DCFileIcon: View {
    let url: URL
    var size: CGFloat = 32
    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: size, height: size)
    }
}

/// Segmented tab like "Installed apps · 42".
struct DCSegments<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T
    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.0) { opt in
                Button { selection = opt.0 } label: {
                    Text(opt.1).font(.body.weight(.medium))
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .background(selection == opt.0 ? Theme.cardStrong : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .foregroundStyle(selection == opt.0 ? .primary : .secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Async Quick Look thumbnail with an in-memory cache.
struct DCThumbnail: View {
    let url: URL
    var side: CGFloat = 150
    @State private var image: NSImage?

    private static let cache = NSCache<NSURL, NSImage>()

    var body: some View {
        ZStack {
            Rectangle().fill(Theme.cardStrong)
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "photo").font(.title2).foregroundStyle(.tertiary)
            }
        }
        .frame(width: side, height: side * 0.75)
        .clipped()
        .task(id: url) {
            if let c = Self.cache.object(forKey: url as NSURL) { image = c; return }
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            let req = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side), scale: scale, representationTypes: .thumbnail)
            if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req) {
                let img = rep.nsImage
                Self.cache.setObject(img, forKey: url as NSURL)
                image = img
            }
        }
    }
}

/// Simple progress card used while a long scan runs.
struct DCProgressCard: View {
    let title: String
    var detail: String = ""
    var fraction: Double? = nil
    var body: some View {
        VStack(spacing: 14) {
            if let fraction {
                ProgressView(value: fraction).frame(maxWidth: 360)
            } else {
                ProgressView().controlSize(.large)
            }
            Text(title).font(.title3.weight(.medium))
            if !detail.isEmpty {
                Text(detail).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 520)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 80)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius))
    }
}
