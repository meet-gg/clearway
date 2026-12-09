import SwiftUI

/// Clearway's own visual identity: graphite surfaces with a teal accent.
enum Theme {
    static let accent = Color(red: 0.24, green: 0.74, blue: 0.66)        // teal
    static let accentSoft = Color(red: 0.24, green: 0.74, blue: 0.66).opacity(0.16)
    static let warn = Color(red: 0.95, green: 0.68, blue: 0.30)
    static let danger = Color(red: 0.93, green: 0.40, blue: 0.40)

    static let card = Color.primary.opacity(0.055)
    static let cardStrong = Color.primary.opacity(0.08)
    static let divider = Color.primary.opacity(0.08)
    static let rowHover = Color.primary.opacity(0.04)
    static let selectedRow = accent.opacity(0.10)

    static let radius: CGFloat = 18
    static let pagePadding: CGFloat = 36

    /// Serif display face for page titles and hero numbers (New York, a system font).
    static func display(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }
}

extension View {
    func card(padding: CGFloat = 24) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}
