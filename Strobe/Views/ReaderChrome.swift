import SwiftUI

// The reader and the passage view draw their own bars on the reading surface
// instead of using a navigation bar, which would move the word as it showed
// and hid. These pieces make those bars look like the system's: Liquid Glass
// on iOS and macOS 26 and later, the elevated surface before that.

extension View {
    /// Backs the view with the reader's glass in `shape`, for a group of
    /// controls that share one piece of it. Buttons on their own use
    /// ``ReaderGlassButtonStyle``, which reacts to touch.
    @ViewBuilder
    func readerGlass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(StrobeTheme.elevatedSurface, in: shape)
                .overlay { ReaderSurfaceEdge(shape: shape) }
        }
    }
}

/// The edge of a control's surface where there's no Liquid Glass: a
/// hairline that catches the light from above.
private struct ReaderSurfaceEdge<S: Shape>: View {
    let shape: S

    var body: some View {
        shape
            .stroke(
                LinearGradient(
                    colors: [.white.opacity(0.18), .white.opacity(0.05)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.5
            )
            .allowsHitTesting(false)
    }
}

/// A button on the reading surface, its label on a piece of the reader's
/// glass in `shape`. The glass reacts to touch where it's available;
/// before that, the surface lightens while pressed.
struct ReaderGlassButtonStyle<S: Shape>: ButtonStyle {
    let shape: S
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .opacity(isEnabled ? 1 : 0.3)
            .contentShape(shape)
        if #available(iOS 26.0, macOS 26.0, *) {
            label.glassEffect(.regular.interactive(), in: shape)
        } else {
            label
                .background(StrobeTheme.elevatedSurface, in: shape)
                .overlay {
                    shape.fill(.white.opacity(configuration.isPressed ? 0.08 : 0))
                }
                .overlay { ReaderSurfaceEdge(shape: shape) }
        }
    }
}

/// A button inside a shared piece of reader glass (see `readerGlass(in:)`):
/// its label alone, dimmed while pressed or disabled.
struct ReaderGlassItemButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? 0.45 : 1) : 0.3)
    }
}

/// A 44 pt round icon button on the reading surface, like a bar button.
/// The icon keeps the bar size at every text size, as the system's do.
struct ReaderGlassButton: View {
    let systemImage: String
    let accessibilityLabel: String
    /// The icon's color; the primary text color when nil.
    var tint: Color? = nil
    var diameter: CGFloat = 44
    /// Whether the button sits in a group that shares one piece of glass
    /// (`readerGlass(in:)`) rather than on its own.
    var isGrouped = false
    let action: () -> Void

    var body: some View {
        styledButton
            .accessibilityLabel(accessibilityLabel)
    }

    @ViewBuilder
    private var styledButton: some View {
        if isGrouped {
            button.buttonStyle(ReaderGlassItemButtonStyle())
        } else {
            button.buttonStyle(ReaderGlassButtonStyle(shape: Circle()))
        }
    }

    private var button: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.primary))
                .frame(width: diameter, height: diameter)
                .contentShape(Rectangle())
        }
    }
}

// MARK: - Title row

/// A back button, a title, and a group of buttons in a row, the title centered
/// on the row as a navigation bar centers it. The sides differ in width, so an
/// `HStack` would center the title between them instead, off the word's line
/// below. A title too long for the middle moves over, then truncates.
nonisolated struct ReaderTitleRow: Layout {
    var spacing: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let ideal = sizes.map(\.width).reduce(0, +) + spacing * CGFloat(max(0, sizes.count - 1))
        return CGSize(
            width: proposal.replacingUnspecifiedDimensions(by: CGSize(width: ideal, height: 0)).width,
            height: sizes.map(\.height).max() ?? 0
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else {
            assertionFailure("ReaderTitleRow takes a leading view, a title, and a trailing view")
            return
        }
        let leading = subviews[0].sizeThatFits(.unspecified).width
        let trailing = subviews[2].sizeThatFits(.unspecified).width
        let title = Self.title(
            idealWidth: subviews[1].sizeThatFits(.unspecified).width,
            leading: leading, trailing: trailing, rowWidth: bounds.width, spacing: spacing
        )

        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .unspecified)
        subviews[1].place(
            at: CGPoint(x: bounds.minX + title.lowerBound, y: bounds.midY),
            anchor: .leading,
            proposal: ProposedViewSize(width: title.upperBound - title.lowerBound, height: nil)
        )
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
    }

    /// Where the title goes from the row's leading edge: centered on the row,
    /// moved over as far as it has to be to clear both sides, and no wider
    /// than the room between them.
    static func title(
        idealWidth: CGFloat, leading: CGFloat, trailing: CGFloat, rowWidth: CGFloat, spacing: CGFloat
    ) -> ClosedRange<CGFloat> {
        let start = leading + spacing
        let end = max(start, rowWidth - trailing - spacing)
        let width = min(idealWidth, end - start)
        let x = min(max((rowWidth - width) / 2, start), end - width)
        return x...(x + width)
    }
}
