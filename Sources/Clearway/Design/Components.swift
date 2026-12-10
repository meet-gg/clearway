import SwiftUI
import ClearwayCore

// MARK: - Page scaffold

/// Standard tool page: serif title, subtitle, optional "Scan again", scrolling content, optional bottom bar.
struct ToolPage<Content: View, Bar: View>: View {
    let title: String
    let subtitle: String
    var rescan: (() -> Void)? = nil
    var scanning: Bool = false
    @ViewBuilder var content: () -> Content
    @ViewBuilder var bar: () -> Bar

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(title).font(Theme.display(40))
                            Text(subtitle).font(.title3).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let rescan {
                            Button(scanning ? "Scanning…" : "Scan again", action: rescan)
                                .buttonStyle(SoftButtonStyle())
                                .disabled(scanning)
                        }
                    }
                    content()
                }
                .padding(Theme.pagePadding)
                .frame(maxWidth: 1200, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            bar()
        }
    }
}

extension ToolPage where Bar == EmptyView {
    init(title: String, subtitle: String, rescan: (() -> Void)? = nil, scanning: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, subtitle: subtitle, rescan: rescan, scanning: scanning, content: content, bar: { EmptyView() })
    }
}

// MARK: - Hero card

struct Stat: Identifiable {
    let id = UUID()
    let label: String
    let value: String
    var caption: String = ""
}

/// Big summary card: eyebrow, huge number, sentence, optional badge, then a row of stats.
struct HeroCard: View {
    let eyebrow: String
    let value: String
    var sentence: String = ""
    var badge: String? = nil
    var badgeSymbol: String = "internaldrive"
    var stats: [Stat] = []

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    Text(eyebrow).font(.headline).foregroundStyle(Theme.accent)
                    Spacer()
                    if let badge {
                        Label(badge, systemImage: badgeSymbol)
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(Theme.cardStrong, in: Capsule())
                    }
                }
                Text(value).font(Theme.display(64)).contentTransition(.numericText())
                if !sentence.isEmpty {
                    Text(sentence).font(.title3).foregroundStyle(.secondary)
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)

            if !stats.isEmpty {
                Rectangle().fill(Theme.divider).frame(height: 1)
                HStack(spacing: 0) {
                    ForEach(Array(stats.enumerated()), id: \.element.id) { i, s in
                        if i > 0 { Rectangle().fill(Theme.divider).frame(width: 1) }
                        StatCell(stat: s)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}

struct StatCell: View {
    let stat: Stat
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(stat.label).font(.headline).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(stat.value).font(Theme.display(32)).lineLimit(1).minimumScaleFactor(0.6)
                if !stat.caption.isEmpty {
                    Text(stat.caption).font(.body).foregroundStyle(.tertiary).lineLimit(1)
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Section header

struct SectionTitle: View {
    let title: String
    var trailing: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).font(.title2.weight(.semibold))
            if let trailing { Text(trailing).font(.title3).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 6)
    }
}

// MARK: - Table pieces

struct TableHeader: View {
    var columns: [(String, CGFloat?)]   // title, fixed width (nil = flexible)
    var allState: CheckState? = nil
    var toggleAll: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 16) {
            if let allState { CheckCircle(state: allState).onTapGesture { toggleAll?() } }
            ForEach(Array(columns.enumerated()), id: \.offset) { _, c in
                if let w = c.1 {
                    Text(c.0).frame(width: w, alignment: .leading)
                } else {
                    Text(c.0).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .font(.caption.weight(.semibold)).tracking(1.2).textCase(.uppercase)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20).padding(.vertical, 12)
    }
}

enum CheckState { case on, off, mixed }

struct CheckCircle: View {
    var state: CheckState
    var body: some View {
        ZStack {
            Circle().strokeBorder(Color.secondary.opacity(0.6), lineWidth: 1.5)
                .opacity(state == .off ? 1 : 0)
            if state != .off {
                Circle().fill(Theme.accent)
                Image(systemName: state == .on ? "checkmark" : "minus")
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
            }
        }
        .frame(width: 22, height: 22)
        .contentShape(Circle())
    }
}

/// Row for an explained group: checkbox, icon tile, title + explanation, safety pill, size, chevron.
struct GroupRow: View {
    let group: CleanGroup
    var selected: Bool
    var toggle: () -> Void
    var open: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 16) {
            if group.safety == .managed {
                Color.clear.frame(width: 22, height: 22)
            } else {
                CheckCircle(state: selected ? .on : .off).onTapGesture(perform: toggle)
            }
            IconTile(symbol: group.symbol)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(group.title).font(.title3.weight(.medium))
                    if group.safety != .safe { SafetyPill(safety: group.safety) }
                    if group.critical { Pill(text: "Important data", tint: .orange) }
                }
                Text(group.note ?? group.detail).font(.body).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 12)
            Text(Format.bytes(group.size)).font(.title3.weight(.medium)).monospacedDigit()
            if open != nil {
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(selected ? Theme.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .onTapGesture { open?() ?? toggle() }
    }
}

struct IconTile: View {
    let symbol: String
    var size: CGFloat = 44
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42))
            .frame(width: size, height: size)
            .background(Theme.cardStrong, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct AppIconTile: View {
    let url: URL
    var size: CGFloat = 40
    var body: some View {
        Image(nsImage: Apps.icon(for: url)).resizable().frame(width: size, height: size)
    }
}

struct SafetyPill: View {
    let safety: Safety
    var body: some View { Pill(text: safety.label, tint: safety == .safe ? Theme.accent : safety == .review ? Theme.warn : .secondary) }
}

struct Pill: View {
    let text: String
    var tint: Color = Theme.accent
    var body: some View {
        Text(text).font(.callout.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(tint.opacity(0.15), in: Capsule())
    }
}

/// Container with rounded background for table rows.
struct TableCard<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(spacing: 2) { content() }
            .padding(10)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }
}

// MARK: - Bottom action bar

struct ActionBar: View {
    let summary: String
    let actionTitle: String
    var enabled: Bool = true
    var destructive: Bool = false
    let action: () -> Void

    var body: some View {
        HStack {
            Text(summary).font(.title3).foregroundStyle(.secondary)
            Spacer()
            Button(actionTitle, action: action)
                .buttonStyle(PrimaryButtonStyle(destructive: destructive))
                .disabled(!enabled)
        }
        .padding(.horizontal, 28).padding(.vertical, 14)
        .background(Theme.cardStrong, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .padding(.horizontal, Theme.pagePadding).padding(.bottom, 20)
    }
}

// MARK: - Empty / loading states

struct EmptyState: View {
    let symbol: String
    let title: String
    let message: String
    var primary: (String, () -> Void)? = nil
    var secondary: (String, () -> Void)? = nil
    var big: Bool = true

    var body: some View {
        VStack(spacing: 16) {
            if big {
                Illustration(symbol: symbol).padding(.bottom, 12)
            } else {
                Image(systemName: symbol).font(.system(size: 40, weight: .light)).foregroundStyle(.secondary)
            }
            Text(title).font(big ? Theme.display(34) : .title2.weight(.semibold))
            Text(message).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 640)
            HStack(spacing: 12) {
                if let primary { Button(primary.0, action: primary.1).buttonStyle(PrimaryButtonStyle()) }
                if let secondary { Button(secondary.0, action: secondary.1).buttonStyle(SoftButtonStyle()) }
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, big ? 60 : 40)
        .modifier(EmptyCardModifier(big: big))
    }
}

private struct EmptyCardModifier: ViewModifier {
    let big: Bool
    func body(content: Content) -> some View {
        if big { content } else { content.background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius)) }
    }
}

/// Clearway's own illustration style: a glowing teal ring with a symbol, on a soft disc.
struct Illustration: View {
    let symbol: String
    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [Theme.accent.opacity(0.28), .clear], center: .center, startRadius: 10, endRadius: 130))
                .frame(width: 260, height: 260)
            Circle().strokeBorder(Theme.accent.opacity(0.35), lineWidth: 1).frame(width: 170, height: 170)
            Circle().strokeBorder(Theme.accent.opacity(0.18), lineWidth: 1).frame(width: 220, height: 220)
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(LinearGradient(colors: [Theme.accent, Theme.accent.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 104, height: 104)
                .shadow(color: Theme.accent.opacity(0.5), radius: 24, y: 10)
            Image(systemName: symbol).font(.system(size: 46, weight: .medium)).foregroundStyle(.white)
        }
    }
}

struct ScanningView: View {
    var title: String = "Scanning…"
    var detail: String = ""
    /// 0...1 when known; nil shows an indeterminate bar.
    var progress: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Status line
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    if !detail.isEmpty {
                        Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            .contentTransition(.opacity)
                    }
                }
                Spacer()
                if let progress { Text("\(Int(progress * 100))%").font(.callout.monospacedDigit()).foregroundStyle(.secondary) }
            }
            if let progress {
                ProgressView(value: progress).tint(Theme.accent).animation(.smooth, value: progress)
            } else {
                IndeterminateBar()
            }
            // Skeleton of the page that is about to appear
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    SkeletonBlock(width: 220, height: 34)
                    Spacer()
                    ForEach(0..<3, id: \.self) { _ in SkeletonBlock(width: 90, height: 34) }
                }
                SkeletonBlock(height: 12).frame(maxWidth: 360)
            }
            .padding(20)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            VStack(spacing: 0) {
                ForEach(0..<6, id: \.self) { i in
                    HStack(spacing: 14) {
                        SkeletonBlock(width: 18, height: 18, corner: 9)
                        SkeletonBlock(width: 32, height: 32, corner: 8)
                        VStack(alignment: .leading, spacing: 6) {
                            SkeletonBlock(width: CGFloat([180, 140, 210, 160, 120, 190][i]), height: 11)
                            SkeletonBlock(width: CGFloat([300, 260, 340, 220, 280, 250][i]), height: 9)
                        }
                        Spacer()
                        SkeletonBlock(width: 64, height: 11)
                    }
                    .padding(.horizontal, 18).padding(.vertical, 13)
                    if i < 5 { Divider().opacity(0.5) }
                }
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        }
        .shimmering()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(detail.isEmpty ? title : "\(title), \(detail)")
    }
}

/// A placeholder bar used in loading skeletons.
struct SkeletonBlock: View {
    var width: CGFloat? = nil
    var height: CGFloat
    var corner: CGFloat = 6
    var body: some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(Color.primary.opacity(0.09))
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}

/// Thin indeterminate progress bar (a sliding highlight).
struct IndeterminateBar: View {
    @State private var phase: CGFloat = -0.4
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(Theme.accent)
                    .frame(width: geo.size.width * 0.35)
                    .offset(x: geo.size.width * phase)
            }
            .clipShape(Capsule())
        }
        .frame(height: 4)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { phase = 0.65 }
        }
    }
}

/// Soft moving highlight over loading placeholders. Respects Reduce Motion.
struct Shimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var x: CGFloat = -1
    func body(content: Content) -> some View {
        content.overlay {
            if !reduceMotion {
                GeometryReader { geo in
                    LinearGradient(colors: [.clear, Color.white.opacity(0.10), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: geo.size.width * 0.5)
                        .offset(x: geo.size.width * x)
                        .blendMode(.plusLighter)
                }
                .allowsHitTesting(false)
                .onAppear { withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { x = 1.5 } }
            }
        }
        .mask(content)
    }
}

extension View {
    func shimmering() -> some View { modifier(Shimmer()) }
}

/// Thin horizontal usage bar.
struct ShareBar: View {
    var fraction: Double
    var tint: Color = Theme.accent
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.cardStrong)
                Capsule().fill(tint).frame(width: max(0, min(1, fraction)) * g.size.width)
            }
        }
        .frame(height: 6)
    }
}

// MARK: - Buttons

struct PrimaryButtonStyle: ButtonStyle {
    var destructive = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title3.weight(.semibold))
            .foregroundStyle(destructive ? .white : .black)
            .padding(.horizontal, 22).padding(.vertical, 10)
            .background(destructive ? Theme.danger : Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
    }
}

struct SoftButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .padding(.horizontal, 16).padding(.vertical, 9)
            .background(Theme.cardStrong, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

// MARK: - Confirm + toast helpers

/// Confirmation text used before every removal.
func confirmMessage(count: Int, size: Int64) -> String {
    "\(count) item\(count == 1 ? "" : "s") (\(Format.bytes(size))) will be moved to the Trash. You can put them back from the Trash or Settings › Recently removed."
}
