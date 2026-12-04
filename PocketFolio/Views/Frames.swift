import SwiftUI

/// Concentric corners, the same idea as Ariakit Tailwind's `ak-frame`:
/// a frame has a corner radius and a padding, and anything rounded inside it gets
/// the frame's radius minus the padding, so the curves run parallel instead of bunching up.
/// A frame inside another frame adjusts to its parent the same way, unless it's forced.
struct FrameInfo: Equatable {
    var radius: CGFloat
    var padding: CGFloat

    /// The radius for a shape that sits `padding` in from this frame's edge.
    var inner: CGFloat { max(radius - padding, FrameToken.minimum) }
}

/// The app's frame presets (like ak-frame-card, ak-frame-container…).
enum FrameToken {
    /// Never round tighter than this, so small things still look soft.
    static let minimum: CGFloat = 6
    /// The dark box at the top of the Month screen and other hero boxes.
    static let container = FrameInfo(radius: 30, padding: 18)
    /// White cards: pockets, folded rows, plans.
    static let card = FrameInfo(radius: 26, padding: 16)
    /// Tinted rows like the buffer line.
    static let row = FrameInfo(radius: 24, padding: 14)
    /// Small boxes inside sheets and flows.
    static let field = FrameInfo(radius: 20, padding: 12)
}

private struct FrameInfoKey: EnvironmentKey {
    static let defaultValue: FrameInfo? = nil
}

extension EnvironmentValues {
    /// The frame the current view sits in, if any.
    var frameInfo: FrameInfo? {
        get { self[FrameInfoKey.self] }
        set { self[FrameInfoKey.self] = newValue }
    }
}

private struct AkFrame<S: ShapeStyle>: ViewModifier {
    @Environment(\.frameInfo) private var parent
    let frame: FrameInfo
    let style: S
    let force: Bool
    let addsPadding: Bool

    func body(content: Content) -> some View {
        let radius = force ? frame.radius : (parent?.inner ?? frame.radius)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return content
            .environment(\.frameInfo, FrameInfo(radius: radius, padding: frame.padding))
            .padding(addsPadding ? frame.padding : 0)
            .background(style, in: shape)
            .contentShape(shape)
    }
}

private struct ConcentricBackground<S: ShapeStyle>: ViewModifier {
    @Environment(\.frameInfo) private var frame
    let style: S
    let fallback: CGFloat

    func body(content: Content) -> some View {
        let radius = frame?.inner ?? fallback
        return content.background(style, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

private struct ConcentricStroke: ViewModifier {
    @Environment(\.frameInfo) private var frame
    let color: Color
    let lineWidth: CGFloat
    let fallback: CGFloat

    func body(content: Content) -> some View {
        let radius = frame?.inner ?? fallback
        return content.overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(color, lineWidth: lineWidth))
    }
}

extension View {
    /// A rounded frame: pads its content, draws its background, and lets what's inside follow its corners.
    /// Inside another frame it takes the parent's inner radius, unless `force` is on (like ak-frame-force).
    func akFrame<S: ShapeStyle>(_ frame: FrameInfo, _ style: S, force: Bool = false, padding: Bool = true) -> some View {
        modifier(AkFrame(frame: frame, style: style, force: force, addsPadding: padding))
    }

    /// A background rounded to sit concentrically inside the nearest frame (`fallback` outside one).
    func concentricBackground<S: ShapeStyle>(_ style: S, fallback: CGFloat = 14) -> some View {
        modifier(ConcentricBackground(style: style, fallback: fallback))
    }

    /// An outline rounded to sit concentrically inside the nearest frame.
    func concentricStroke(_ color: Color, lineWidth: CGFloat = 1, fallback: CGFloat = 14) -> some View {
        modifier(ConcentricStroke(color: color, lineWidth: lineWidth, fallback: fallback))
    }

    /// Tells what's inside that it sits in a frame with this radius and padding,
    /// for frames drawn some other way (like `card()`).
    func frameContext(_ frame: FrameInfo) -> some View {
        environment(\.frameInfo, frame)
    }
}
