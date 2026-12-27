import CoreText
import SwiftUI

/// Centralized design tokens for the Strobe app — colors, gradients, and typography.
struct StrobeTheme {
    static let background = Color(hex: "050505") // Deep, almost black
    static let surface = Color(hex: "121212") // Slightly lighter for cards/sheets
    /// Grouped rows and cards on the library's near-black canvas; matches
    /// the system's dark grouped-row color.
    static let elevatedSurface = Color(hex: "1C1C1E")
    static let accent = Color(hex: "FF3B30") // Vibrant Red/Orange - "Strobe Red"
    static let textPrimary = Color(hex: "FAFAFA") // Off-white
    static let textSecondary = Color(hex: "A0A0A0") // Grey

    struct Gradients {
        static let mainBackground = LinearGradient(
            colors: [Color(hex: "050505"), Color(hex: "0A0A0A")],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    // MARK: - Typography

    /// Fraunces SemiBold at a fixed size, for type drawn as part of an image
    /// such as a generated cover. Text that follows Dynamic Type uses
    /// `displayType(_:relativeTo:)`.
    ///
    /// Fraunces is drawn for sizes from 9 to 144 points, and its named
    /// weights use the 9-point drawing: sturdy, with little contrast. This
    /// picks the drawing for the size, so a headline has a headline's thick
    /// and thin strokes.
    static func displayFont(fixedSize size: CGFloat) -> Font {
        let name = "Fraunces-SemiBold"
        // A widget's views are archived and drawn by the system, which has
        // to find the font by name.
        guard !isWidgetExtension else { return .custom(name, fixedSize: size) }
        let base = CTFontDescriptorCreateWithNameAndSize(name as CFString, size)
        let variation: [NSNumber: NSNumber] = [
            NSNumber(value: axisTag("opsz")): NSNumber(value: opticalSize(for: size)),
            NSNumber(value: axisTag("wght")): 600,
            NSNumber(value: axisTag("SOFT")): 0,
            NSNumber(value: axisTag("WONK")): 0,
        ]
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(
            base,
            [kCTFontVariationAttribute: variation] as CFDictionary
        )
        return Font(CTFontCreateWithFontDescriptor(descriptor, size, nil))
    }

    /// The optical size for type at `size` points: finer than the literal
    /// size, since titles are large on a screen held close, and within the
    /// font's range.
    nonisolated static func opticalSize(for size: CGFloat) -> Double {
        min(max(Double(size) * 4, 9), 144)
    }

    /// A variation axis's four-letter tag as the number Core Text keys it by.
    nonisolated static func axisTag(_ tag: String) -> UInt32 {
        tag.utf8.reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static let isWidgetExtension: Bool = {
        let info = Bundle.main.object(forInfoDictionaryKey: "NSExtension") as? [String: Any]
        return info?["NSExtensionPointIdentifier"] as? String == "com.apple.widgetkit-extension"
    }()

    /// Small secondary text such as reading status and word counts. macOS's
    /// footnote style (10pt) is too small for it.
    static var metadataFont: Font {
        #if os(macOS)
        .callout
        #else
        .footnote
        #endif
    }
}

extension Color {
    /// Initializes a Color from a hex string (supports 3, 6, and 8 character formats).
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3: // RGB (12-bit)
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6: // RGB (24-bit)
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8: // ARGB (32-bit)
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (1, 1, 1, 0)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue:  Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}

/// A button style with a subtle scale-down press animation for card-style buttons.
struct StrobeCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Fraunces at a size that follows Dynamic Type.
private struct DisplayType: ViewModifier {
    @ScaledMetric private var size: CGFloat

    init(size: CGFloat, relativeTo style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
    }

    func body(content: Content) -> some View {
        content
            .font(StrobeTheme.displayFont(fixedSize: size))
            // Large type is set a little tighter.
            .tracking(size >= 22 ? size * -0.01 : 0)
    }
}

extension View {
    /// Sets the view's text in Fraunces SemiBold, for book titles and
    /// headlines outside the reader, scaling with Dynamic Type relative to
    /// `style`.
    func displayType(_ size: CGFloat, relativeTo style: Font.TextStyle) -> some View {
        modifier(DisplayType(size: size, relativeTo: style))
    }

    /// Constrains the view's width to `maxWidth` (typically a readable column on
    /// iPad/Mac) and horizontally centers it in the parent. When `maxWidth` is
    /// `.infinity` the view simply fills the available width.
    @ViewBuilder
    func constrainedAndCentered(maxWidth: CGFloat) -> some View {
        if maxWidth == .infinity {
            self.frame(maxWidth: .infinity)
        } else {
            self
                .frame(maxWidth: maxWidth)
                .frame(maxWidth: .infinity)
        }
    }
}
