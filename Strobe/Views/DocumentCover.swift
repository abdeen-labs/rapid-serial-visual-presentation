import SwiftUI

/// A book cover: the book's own when it has one (`artwork`), cropped to
/// fill, or else a generated one: cloth in a deep tone with a foil pattern,
/// both chosen from the document's ID, the title set in Fraunces, and the
/// file kind at the foot. Sized by the width it's given, at a 2:3 ratio.
///
/// The widget extension compiles this file too, so it takes plain values;
/// the app's `init(document:)` is in LibraryTiles.swift.
struct DocumentCover: View {
    let title: String
    let kind: DocumentKind
    let tone: CoverTone
    let pattern: CoverPattern
    /// False for a thumbnail shown beside the title: no text.
    let showsText: Bool
    /// False while the book's own cover decodes, so no pattern shows first.
    let showsPattern: Bool
    /// The book's own cover, drawn in place of the generated one.
    let artwork: CGImage?

    init(id: UUID, title: String, kind: DocumentKind, showsText: Bool = true, showsPattern: Bool = true, artwork: CGImage? = nil) {
        self.title = title
        self.kind = kind
        self.tone = CoverTone.tone(for: id)
        self.pattern = CoverPattern(id: id)
        self.showsText = showsText
        self.showsPattern = showsPattern
        self.artwork = artwork
    }

    /// A bound book's outline: square at the spine, softer at the fore edge.
    static let shape = UnevenRoundedRectangle(
        topLeadingRadius: 2,
        bottomLeadingRadius: 2,
        bottomTrailingRadius: 5,
        topTrailingRadius: 5,
        style: .continuous
    )

    var body: some View {
        Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    ZStack {
                        if let artwork {
                            Image(decorative: artwork, scale: 1)
                                .resizable()
                                .interpolation(.high)
                                .scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .clipped()
                        } else {
                            face(width: geo.size.width)
                        }
                        binding
                            .opacity(artwork == nil ? 1 : 0.7)
                    }
                }
            }
            .clipShape(Self.shape)
            .overlay {
                Self.shape
                    .strokeBorder(.white.opacity(0.1), lineWidth: 0.5)
            }
            // A book is bound on the left whichever way the interface reads.
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityHidden(true)
    }

    /// The groove where the boards meet the spine, and the light along it.
    private var binding: some View {
        LinearGradient(
            stops: [
                .init(color: .white.opacity(0.16), location: 0),
                .init(color: .white.opacity(0.02), location: 0.025),
                .init(color: .black.opacity(0.34), location: 0.05),
                .init(color: .white.opacity(0.13), location: 0.075),
                .init(color: .white.opacity(0), location: 0.12),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    private func face(width: CGFloat) -> some View {
        // A long title takes the room the pattern would, so it starts lower
        // and fainter.
        let isLongTitle = showsText && title.count > 32

        return ZStack(alignment: .topLeading) {
            LinearGradient(
                colors: [tone.lit, tone.shaded],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // On the smallest thumbnails a pattern would only be noise.
            if showsPattern, width >= 40 {
                CoverPatternView(pattern: pattern, tone: tone, fade: isLongTitle ? 0.55...0.85 : 0.38...0.66)
                    .opacity(isLongTitle ? 0.5 : 0.82)
            }

            Grain()

            if showsText {
                coverText(width: width)
            }
        }
    }

    private func coverText(width: CGFloat) -> some View {
        // Thumbnails keep only the title; the label would be a speck.
        let isThumbnail = width < 90

        return VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(StrobeTheme.displayFont(fixedSize: width * 0.135))
                .foregroundStyle(CoverTone.ink)
                .lineLimit(6)
                .minimumScaleFactor(0.5)
                .multilineTextAlignment(.leading)
                .shadow(color: .black.opacity(0.25), radius: 0, y: 0.5)

            Spacer(minLength: 0)

            if !isThumbnail {
                Text(kind.label)
                    .font(.system(size: max(7, width * 0.055), weight: .semibold))
                    .foregroundStyle(CoverTone.ink)
                    .padding(.horizontal, width * 0.035)
                    .padding(.vertical, width * 0.018)
                    // Keeps the label legible over the pattern.
                    .background(tone.shaded.opacity(0.9), in: .capsule)
            }
        }
        .padding(.leading, width * 0.145)
        .padding(.trailing, width * 0.08)
        .padding(.vertical, width * 0.1)
    }
}

extension View {
    /// Stands a cover off the page, with a touch of its own color in the
    /// light around it. The shadow is the outline's, so a pattern or a
    /// picture isn't drawn again to cast it.
    func coverShadow(tone: CoverTone? = nil, radius: CGFloat = 12) -> some View {
        background {
            DocumentCover.shape
                .fill(.black)
                .shadow(color: (tone?.glow ?? .clear).opacity(0.55), radius: radius * 1.6)
                .shadow(color: .black.opacity(0.55), radius: radius, y: radius * 0.7)
        }
    }
}
