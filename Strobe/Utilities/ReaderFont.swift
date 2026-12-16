import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// The available font options for the RSVP reader display.
///
/// Each case maps to a bundled font with regular and bold weights.
/// Falls back to the system font if a custom font fails to load.
enum ReaderFont: String, CaseIterable, Identifiable {
    /// The UserDefaults key used to persist the font selection.
    static let storageKey = "readerFontSelection"
    static let defaultValue: ReaderFont = .fraunces

    case fraunces
    case inter
    case spaceGrotesk
    case ptSans
    case ptSerif
    case ptMono
    case jetBrainsMono

    var id: String { rawValue }

    /// Resolves a stored raw value to a font case, falling back to the default.
    static func resolve(_ rawValue: String) -> ReaderFont {
        ReaderFont(rawValue: rawValue) ?? defaultValue
    }

    var displayName: String {
        switch self {
        case .fraunces: "Fraunces"
        case .inter: "Inter"
        case .spaceGrotesk: "Space Grotesk"
        case .ptSans: "PT Sans"
        case .ptSerif: "PT Serif"
        case .ptMono: "PT Mono"
        case .jetBrainsMono: "JetBrains Mono"
        }
    }

    var regularPostScriptName: String {
        switch self {
        case .fraunces: "Fraunces-Regular"
        case .inter: "Inter-Regular"
        case .spaceGrotesk: "SpaceGrotesk-Light_Regular"
        case .ptSans: "PTSans-Regular"
        case .ptSerif: "PTSerif-Regular"
        case .ptMono: "PTMono-Regular"
        case .jetBrainsMono: "JetBrainsMono-Regular"
        }
    }

    var boldPostScriptName: String {
        switch self {
        case .fraunces: "Fraunces-Bold"
        case .inter: "Inter-Bold"
        case .spaceGrotesk: "SpaceGrotesk-Light_Bold"
        case .ptSans: "PTSans-Bold"
        case .ptSerif: "PTSerif-Bold"
        case .ptMono: "PTMono-Bold"
        case .jetBrainsMono: "JetBrainsMono-Bold"
        }
    }

    /// Returns a SwiftUI `Font` for the regular weight at the given size.
    /// Defaults to scaling with Dynamic Type relative to `.body`. Pass
    /// `relativeTo: nil` for fixed-size contexts such as the RSVP word display,
    /// where the user already controls font size directly.
    func regularFont(size: CGFloat, relativeTo style: Font.TextStyle? = .body) -> Font {
        if let style {
            return .custom(regularPostScriptName, size: size, relativeTo: style)
        }
        return .custom(regularPostScriptName, size: size)
    }

    /// Returns a SwiftUI `Font` for the bold weight at the given size.
    /// Defaults to scaling with Dynamic Type relative to `.body`. Pass
    /// `relativeTo: nil` to opt out of scaling.
    func boldFont(size: CGFloat, relativeTo style: Font.TextStyle? = .body) -> Font {
        if let style {
            return .custom(boldPostScriptName, size: size, relativeTo: style)
        }
        return .custom(boldPostScriptName, size: size)
    }

    private struct PlatformFontKey: Hashable {
        let font: ReaderFont
        let sizeTenths: Int
        let bold: Bool
    }

    #if os(iOS)
    private static var platformFontCache: [PlatformFontKey: UIFont] = [:]

    /// Returns a platform-native font (`UIFont` on iOS, `NSFont` on macOS),
    /// with automatic fallback to the system font. Cached per (font, size, bold)
    /// on the main actor to avoid repeated CoreText descriptor lookups on every
    /// word tick.
    func platformFont(size: CGFloat, bold: Bool = false) -> UIFont {
        let key = PlatformFontKey(font: self, sizeTenths: Int((size * 10).rounded()), bold: bold)
        if let cached = Self.platformFontCache[key] {
            return cached
        }
        let name = bold ? boldPostScriptName : regularPostScriptName
        let resolved = UIFont(name: name, size: size)
            ?? .systemFont(ofSize: size, weight: bold ? .bold : .regular)
        if Self.platformFontCache.count > 64 {
            Self.platformFontCache.removeAll(keepingCapacity: true)
        }
        Self.platformFontCache[key] = resolved
        return resolved
    }
    #elseif os(macOS)
    private static var platformFontCache: [PlatformFontKey: NSFont] = [:]

    /// Returns a platform-native font (`UIFont` on iOS, `NSFont` on macOS),
    /// with automatic fallback to the system font. Cached per (font, size, bold)
    /// on the main actor to avoid repeated CoreText descriptor lookups on every
    /// word tick.
    func platformFont(size: CGFloat, bold: Bool = false) -> NSFont {
        let key = PlatformFontKey(font: self, sizeTenths: Int((size * 10).rounded()), bold: bold)
        if let cached = Self.platformFontCache[key] {
            return cached
        }
        let name = bold ? boldPostScriptName : regularPostScriptName
        let resolved = NSFont(name: name, size: size)
            ?? .systemFont(ofSize: size, weight: bold ? .bold : .regular)
        if Self.platformFontCache.count > 64 {
            Self.platformFontCache.removeAll(keepingCapacity: true)
        }
        Self.platformFontCache[key] = resolved
        return resolved
    }
    #endif
}
