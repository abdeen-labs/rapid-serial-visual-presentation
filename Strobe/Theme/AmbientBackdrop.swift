import CoreGraphics
import SwiftUI

/// The canvas behind app chrome, lit from above by a document's color, or by
/// Strobe's own (``CoverTone/ember``), or not at all.
///
/// Reading surfaces keep `ReaderBackdrop`; only the reader's finished card
/// lays an ``AmbientLight`` over it, and the welcome's demo plays on this.
/// The widget extension compiles this file too.
struct AmbientBackdrop: View {
    /// The light's color, or nil for the plain canvas.
    var tone: CoverTone?
    /// How bright the light is, from 0 to 1.
    var strength: Double = 1

    var body: some View {
        ZStack(alignment: .top) {
            StrobeTheme.background
            if let tone {
                AmbientLight(tone: tone, strength: strength)
                    .transition(.opacity)
            }
            // Breaks up the bands a dark gradient shows.
            Grain()
        }
        .animation(.easeInOut(duration: 0.5), value: tone)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The light alone, with no canvas of its own: brightest at the top edge and
/// gone by `reach` of the way down.
struct AmbientLight: View {
    let tone: CoverTone
    var strength: Double = 1
    /// How far down the light goes, as a fraction of the height, up to
    /// ``maximumReach`` points, so a tall window's text sits on the canvas.
    var reach: Double = 0.66

    @Environment(\.colorSchemeContrast) private var contrast

    private static let maximumReach: CGFloat = 760

    var body: some View {
        let color = tone.glow
        let opacity = strength * (contrast == .increased ? 0.5 : 1)

        GeometryReader { geo in
            EllipticalGradient(
                stops: [
                    .init(color: color.opacity(opacity), location: 0),
                    .init(color: color.opacity(opacity * 0.72), location: 0.3),
                    .init(color: color.opacity(opacity * 0.3), location: 0.62),
                    .init(color: color.opacity(opacity * 0.08), location: 0.85),
                    .init(color: color.opacity(0), location: 1),
                ],
                center: .top,
                startRadiusFraction: 0,
                endRadiusFraction: 1
            )
            .frame(height: min(geo.size.height * reach, Self.maximumReach))
        }
    }
}

/// Fine noise laid over a surface: the tooth of paper and cloth.
struct Grain: View {
    var opacity: Double = 1

    var body: some View {
        if let tile = Self.tile {
            Image(decorative: tile, scale: 2)
                .resizable(resizingMode: .tile)
                .opacity(opacity)
                .allowsHitTesting(false)
        }
    }

    /// White specks of varying faintness, made once and tiled.
    private static let tile: CGImage? = {
        let side = 128
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ),
              let data = context.data else { return nil }
        let bytes = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
        var state: UInt32 = 0x9E37_79B9
        for pixel in 0..<(side * side) {
            state ^= state << 13
            state ^= state >> 17
            state ^= state << 5
            // Premultiplied white: every channel is the alpha, 0 to 9 of 255.
            let alpha = UInt8(state % 10)
            for channel in 0..<4 {
                bytes[pixel * 4 + channel] = alpha
            }
        }
        return context.makeImage()
    }()
}

extension View {
    /// Backs a card or a group of rows: a clear lift over the ambient light,
    /// with an edge that catches it from above.
    func strobeCard(cornerRadius: CGFloat = 20) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background(.white.opacity(0.07), in: shape)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.16), .white.opacity(0.05)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.5
                )
                .allowsHitTesting(false)
            }
    }
}
