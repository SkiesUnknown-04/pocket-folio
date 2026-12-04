import SwiftUI
import UIKit

enum Money {
    private static let formatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = 2
        f.locale = Locale(identifier: "en_US")
        return f
    }()

    /// "7,500"
    static func plain(_ value: Double) -> String {
        formatter.string(from: NSNumber(value: value)) ?? "0"
    }

    /// "AED 7,500", "−AED 120"
    static func aed(_ value: Double) -> String {
        (value < -0.004 ? "−" : "") + "AED " + plain(abs(value))
    }

    static func percent(_ part: Double, of whole: Double) -> String {
        guard whole > 0 else { return "0%" }
        return String(format: "%.1f%%", part / whole * 100)
    }

    /// Reads what was typed: "7,500", "7500.5", or digits in the phone's own locale.
    static func parse(_ text: String) -> Double {
        let cleaned = text.replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return 0 }
        if let value = Double(cleaned) { return max(value, 0) }
        let local = NumberFormatter()
        local.numberStyle = .decimal
        return max(local.number(from: text)?.doubleValue ?? 0, 0)
    }
}

enum Ordinal {
    static func string(_ n: Int) -> String {
        let tens = (n / 10) % 10
        let ones = n % 10
        var suffix = "th"
        if tens != 1 {
            if ones == 1 { suffix = "st" } else if ones == 2 { suffix = "nd" } else if ones == 3 { suffix = "rd" }
        }
        return "\(n)\(suffix)"
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}

extension Color {
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light)
        })
    }

    static let pfAccent = Color.adaptive(0x1D6B62, 0x56B6A8)
    static let pfOnAccent = Color.adaptive(0xFFFFFF, 0x0B1A17)
    static let pfHero = Color.adaptive(0x172026, 0x1E282D)
    static let pfHeroMint = Color(UIColor(hex: 0x8FE0CF))
    static let pfFixed = Color.adaptive(0x41546B, 0x8BA2C0)
    static let pfPockets = Color.adaptive(0x1D6B62, 0x56B6A8)
    static let pfSeparate = Color.adaptive(0x8A5A86, 0xC793C3)
    static let pfGood = Color.adaptive(0x22683F, 0x5CC489)
    static let pfWarn = Color.adaptive(0x8A530B, 0xE2A54B)
    static let pfBad = Color.adaptive(0xB93A2B, 0xF07563)

    static func group(_ group: ItemGroup) -> Color {
        switch group {
        case .fixed: return .pfFixed
        case .pockets: return .pfPockets
        case .separate: return .pfSeparate
        }
    }

    static func kind(_ kind: ItemKind) -> Color {
        switch kind.role {
        case .limit: return .pfWarn
        case .savings: return .pfGood
        case .pocket: return .pfAccent
        default: return .secondary
        }
    }
}

// MARK: - Small shared pieces

extension View {
    /// The white rounded card used for each section. Anything rounded inside it
    /// follows its corners (see Frames.swift).
    func card(_ frame: FrameInfo = FrameToken.card) -> some View {
        self
            .frameContext(frame)
            .background(RoundedRectangle(cornerRadius: frame.radius, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground)))
            .overlay(RoundedRectangle(cornerRadius: frame.radius, style: .continuous)
                .stroke(Color(.separator).opacity(0.4), lineWidth: 0.5))
    }
}

struct SectionHeader: View {
    let title: String
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.bold))
            Spacer()
            if let trailing {
                Text(trailing).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(.horizontal, 4)
    }
}

struct ProgressBar: View {
    var value: Double
    var total: Double
    var tint: Color
    var track: Color = Color(.systemGray5)
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            let fraction = total > 0 ? min(max(value / total, 0), 1) : 0
            let over = total > 0 && value > total + 0.004
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(over ? Color.pfBad : tint)
                    .frame(width: geo.size.width * fraction)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct KindChip: View {
    let kind: ItemKind

    var body: some View {
        Text(kind.label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Color.kind(kind))
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .overlay(Capsule().stroke(Color.kind(kind).opacity(0.45), lineWidth: 1))
    }
}

struct GroupDot: View {
    let group: ItemGroup

    var body: some View {
        RoundedRectangle(cornerRadius: 2.5)
            .fill(Color.group(group))
            .frame(width: 9, height: 9)
            .accessibilityHidden(true)
    }
}

struct CheckCircle: View {
    let isOn: Bool
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                .font(.title2)
                .foregroundStyle(isOn ? Color.pfAccent : Color(.tertiaryLabel))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "Done" : "Not done")
    }
}

struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.pfOnAccent : Color.primary)
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
                .background(Capsule().fill(selected ? Color.pfAccent : Color(.tertiarySystemFill)))
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A text field for an amount that keeps a Double up to date as you type.
struct AmountField: View {
    @Binding var value: Double
    var width: CGFloat = 110

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("0", text: $text)
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .focused($focused)
            .frame(width: width)
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color(.tertiarySystemFill)))
            .onAppear { text = value == 0 ? "" : Money.plain(value) }
            .onChange(of: text) { _, newText in
                if focused { value = Money.parse(newText) }
            }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { text = value == 0 ? "" : Money.plain(value) }
            }
            .onChange(of: value) { _, newValue in
                if !focused { text = newValue == 0 ? "" : Money.plain(newValue) }
            }
    }
}

/// Lays chips out in rows that wrap.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxWidth), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Presents the share sheet for a file.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
