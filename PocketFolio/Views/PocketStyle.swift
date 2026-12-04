import SwiftUI

/// Each pocket keeps the same colour and icon everywhere, so it's recognised at a glance.
struct PocketStyle {
    let bar: Color
    let tint: Color
    let ink: Color
    let icon: String

    static let violet = PocketStyle(bar: .adaptive(0x5A4BB8, 0x9D92F0), tint: .adaptive(0xECEBFB, 0x2A2647),
                                    ink: .adaptive(0x4A3DA8, 0xC9C2FF), icon: "repeat")
    static let coral = PocketStyle(bar: .adaptive(0xD0683C, 0xE88A60), tint: .adaptive(0xFBEAE2, 0x3D2419),
                                   ink: .adaptive(0x9A4321, 0xF4B394), icon: "cup.and.saucer")
    static let slate = PocketStyle(bar: .adaptive(0x5B708A, 0x8BA2C0), tint: .adaptive(0xE6EBF2, 0x232B36),
                                   ink: .adaptive(0x41546B, 0xB7C6D9), icon: "shield")
    static let green = PocketStyle(bar: .adaptive(0x3B8A4A, 0x6CC07B), tint: .adaptive(0xE4F1E6, 0x1E3323),
                                   ink: .adaptive(0x22683F, 0x9ED9A9), icon: "leaf")
    static let amber = PocketStyle(bar: .adaptive(0xC98A12, 0xE2A54B), tint: .adaptive(0xFBF0D9, 0x3A2C12),
                                   ink: .adaptive(0x7A4F00, 0xF0C67A), icon: "gauge.with.needle")
    static let teal = PocketStyle(bar: .pfAccent, tint: .adaptive(0xE3EFEC, 0x1B2F2C),
                                  ink: .adaptive(0x1D6B62, 0x8FE0CF), icon: "building.columns")
    static let gray = PocketStyle(bar: .adaptive(0x8A9599, 0x9AA5A9), tint: .adaptive(0xEEF1F0, 0x2A3033),
                                  ink: .adaptive(0x4F5A60, 0xC3CACD), icon: "arrow.up.right")
    static let purple = PocketStyle(bar: .adaptive(0x7B6FD0, 0xA79EF0), tint: .adaptive(0xF3F0FB, 0x2C2742),
                                    ink: .adaptive(0x4A3DA8, 0xC9C2FF), icon: "bag")

    static let buffer = slate
    static let currentAccount = teal

    private static let cycle: [PocketStyle] = [coral, violet, green, amber, slate]

    static func of(_ name: String) -> PocketStyle {
        let n = name.lowercased()
        if n.contains("cyber") || n.contains("subscri") { return violet }
        if n.contains("outing") || n.contains("lifestyle") { return coral }
        if n.contains("grocer") || n.contains("daily") { return green.withIcon("cart") }
        if n.contains("health") { return green.withIcon("cross.case") }
        if n.contains("judo") || n.contains("sport") || n.contains("gym") { return amber.withIcon("figure.martial.arts") }
        if n.contains("car") || n.contains("fuel") { return amber.withIcon("car") }
        let index = abs(n.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }) % cycle.count
        return cycle[index].withIcon("wallet.pass")
    }

    /// The look for any month item: pockets by name, then by kind.
    static func of(item: MonthItem) -> PocketStyle {
        switch item.systemRole {
        case Roles.refillBuffer: return buffer.withIcon("arrow.uturn.backward")
        case Roles.refillSavings: return green.withIcon("arrow.uturn.backward")
        case Roles.purchase: return purple
        default: break
        }
        switch item.kind.role {
        case .pocket, .limit: return of(item.name)
        case .savings: return green
        case .transfer: return gray
        default: return gray.withIcon("doc.text")
        }
    }

    func withIcon(_ icon: String) -> PocketStyle {
        PocketStyle(bar: bar, tint: tint, ink: ink, icon: icon)
    }
}

/// A rounded square with the pocket's icon.
struct IconTile: View {
    @Environment(\.frameInfo) private var frame
    let style: PocketStyle
    var size: CGFloat = 40

    /// Inside a card it follows the card's corners; on its own it keeps its usual shape.
    private var radius: CGFloat {
        guard let frame else { return size * 0.3 }
        return min(frame.inner, size * 0.4)
    }

    var body: some View {
        Image(systemName: style.icon)
            .font(.system(size: size * 0.45, weight: .medium))
            .foregroundStyle(style.ink)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(style.tint))
            .accessibilityHidden(true)
    }
}

/// A bar that goes down as money is spent, with a mark for where it should be today.
struct PocketBar: View {
    let share: Double
    var mark: Double? = nil
    let color: Color
    var height: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color(.systemGray5)).frame(height: height)
                Capsule().fill(color).frame(width: max(width * min(max(share, 0), 1), 0), height: height)
                if let mark {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color.primary)
                        .frame(width: 3, height: height + 8)
                        .offset(x: min(max(width * mark - 1.5, 0), max(width - 3, 0)))
                }
            }
            .frame(width: width, height: geo.size.height)
        }
        .frame(height: height + 8)
        .accessibilityHidden(true)
    }
}

/// "Steady", "Slow down a bit"…
struct PaceChip: View {
    let pace: Pockets.Pace

    var body: some View {
        let colors: (Color, Color) = {
            switch pace {
            case .steady: return (Color.adaptive(0xE3EFEC, 0x1B2F2C), Color.adaptive(0x14514A, 0x8FE0CF))
            case .slowDown, .empty: return (Color.adaptive(0xFBF0D9, 0x3A2C12), Color.adaptive(0x7A4F00, 0xF0C67A))
            case .notSent: return (Color(.tertiarySystemFill), Color.secondary)
            }
        }()
        Text(pace.label)
            .font(.caption.weight(.semibold))
            .foregroundStyle(colors.1)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(Capsule().fill(colors.0))
    }
}

/// Small progress made of segments: "2 of 6".
struct StepDots: View {
    let done: Int
    let total: Int
    var current: Int? = nil
    var color: Color = .pfAccent
    var track: Color = Color(.systemGray5)
    var height: CGFloat = 6

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<max(total, 1), id: \.self) { index in
                Capsule()
                    .fill(index < done ? color : (index == current ? color.opacity(0.45) : track))
                    .frame(height: height)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(done) of \(total) done")
    }
}

/// The big filled button used at the bottom of the calmer screens.
struct BigButton: View {
    let title: String
    var systemImage: String? = nil
    var tint: Color = .pfAccent
    var foreground: Color = .pfOnAccent
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
            .font(.headline)
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, minHeight: 54)
            .concentricBackground(tint, fallback: 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A gentle green "well done" card.
struct WinCard: View {
    let title: String
    let message: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "checkmark")
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.pfGood))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(Color.adaptive(0x174A2C, 0x9ED9A9))
                Text(message).font(.subheadline).foregroundStyle(Color.pfGood)
            }
            Spacer(minLength: 0)
        }
        .akFrame(FrameToken.card, Color.adaptive(0xE4F1E6, 0x1E3323))
        .accessibilityElement(children: .combine)
    }
}
