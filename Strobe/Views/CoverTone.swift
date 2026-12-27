import CoreGraphics
import SwiftUI

/// The color a document lends the app: the cloth of its generated cover and
/// the light behind the screens that show it (``AmbientBackdrop``). A
/// document without its own cover takes one from ``palette`` by its ID; one
/// with a cover takes its light from the picture (``sampled(from:)``).
///
/// The widget extension compiles this file too.
nonisolated struct CoverTone: Hashable, Sendable {
    /// The cloth.
    let rgb: UInt32
    /// The foil stamped into it.
    let foilRGB: UInt32

    init(rgb: UInt32, foil: UInt32) {
        self.rgb = rgb
        self.foilRGB = foil
    }

    var background: Color { Self.color(rgb) }
    var foil: Color { Self.color(foilRGB) }

    /// The cloth where light falls on it, at a cover's top leading corner.
    var lit: Color { Self.color(HSB(rgb).scaled(saturation: 1.05, brightness: 1.5).rgb) }
    /// The cloth in shade, at the opposite corner.
    var shaded: Color { Self.color(HSB(rgb).scaled(saturation: 1.12, brightness: 0.82).rgb) }
    /// The light it throws on a screen, held dark enough for white text.
    var glow: Color {
        Self.color(HSB(rgb).scaled(saturation: 1.15, brightness: 1.6, brightnessLimit: 0.4).rgb)
    }

    /// The title and label color on every tone.
    static let ink = color(0xF4ECE1)

    /// Strobe's own light, for screens that belong to no document: the
    /// welcome, What's New, and an empty library. Not in ``palette``.
    static let ember = CoverTone(rgb: 0x4A1713, foil: 0xF0B49C)

    /// Kept clear of the accent red, which marks reading progress. The order
    /// is fixed: a document finds its tone by index.
    static let palette: [CoverTone] = [
        CoverTone(rgb: 0x4A1C2A, foil: 0xE3B58C), // wine
        CoverTone(rgb: 0x1C2B44, foil: 0xD9C08A), // ink blue
        CoverTone(rgb: 0x1E3B30, foil: 0xD8BE82), // forest
        CoverTone(rgb: 0x3D2344, foil: 0xDDB4C4), // plum
        CoverTone(rgb: 0x4B3424, foil: 0xE6C48E), // tobacco
        CoverTone(rgb: 0x16393D, foil: 0xCFC9A0), // deep teal
        slate,
        CoverTone(rgb: 0x3F3D1E, foil: 0xE0D08C), // olive
        CoverTone(rgb: 0x221F40, foil: 0xB9B6E8), // indigo
        CoverTone(rgb: 0x4F2C1C, foil: 0xEDB98A), // rust
        CoverTone(rgb: 0x2A3A22, foil: 0xD3CF92), // moss
        CoverTone(rgb: 0x3A2A33, foil: 0xDDBBAA), // mauve
    ]

    /// The palette's one near-gray, which also stands for a colorless cover.
    static let slate = CoverTone(rgb: 0x2E343B, foil: 0xC9D1D9)

    static func tone(for id: UUID) -> CoverTone {
        palette[index(for: id)]
    }

    /// A palette index derived from the UUID's bytes, so a document keeps
    /// its color across launches.
    static func index(for id: UUID) -> Int {
        Int(hash(of: id) % UInt32(palette.count))
    }

    /// The UUID's bytes hashed with FNV-1a. `UUID.hashValue` is reseeded on
    /// every launch.
    static func hash(of id: UUID) -> UInt32 {
        var hash: UInt32 = 2_166_136_261
        withUnsafeBytes(of: id.uuid) { bytes in
            for byte in bytes {
                hash = (hash ^ UInt32(byte)) &* 16_777_619
            }
        }
        return hash
    }

    private static func color(_ rgb: UInt32) -> Color {
        Color(
            .sRGB,
            red: Double(rgb >> 16 & 0xFF) / 255,
            green: Double(rgb >> 8 & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }
}

// MARK: - From a picture

nonisolated extension CoverTone {
    /// The tone of a book's own cover: its most prominent hue, brought to
    /// the palette's depth so every document's light is equally deep. A
    /// black, white, or gray cover gives ``slate``. Nil only when the image
    /// can't be read. Safe off the main actor.
    static func sampled(from image: CGImage) -> CoverTone? {
        let width = 24
        let height = 36
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ),
              let data = context.data else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = data.bindMemory(to: UInt8.self, capacity: width * height * 4)

        // Hues vote in twelve buckets, vivid pixels more than dull ones.
        let bucketCount = 12
        var weights = [Double](repeating: 0, count: bucketCount)
        var sums = [(red: Double, green: Double, blue: Double)](repeating: (0, 0, 0), count: bucketCount)
        for pixel in 0..<(width * height) {
            let red = Double(bytes[pixel * 4]) / 255
            let green = Double(bytes[pixel * 4 + 1]) / 255
            let blue = Double(bytes[pixel * 4 + 2]) / 255
            let color = HSB(red: red, green: green, blue: blue)
            guard color.saturation > 0.15, color.brightness > 0.1 else { continue }
            let weight = color.saturation * color.saturation * color.brightness
            let bucket = min(bucketCount - 1, Int(color.hue * Double(bucketCount)))
            weights[bucket] += weight
            sums[bucket].red += red * weight
            sums[bucket].green += green * weight
            sums[bucket].blue += blue * weight
        }
        guard let best = weights.indices.max(by: { weights[$0] < weights[$1] }),
              weights[best] / Double(width * height) > 0.004 else { return slate }
        let average = HSB(
            red: sums[best].red / weights[best],
            green: sums[best].green / weights[best],
            blue: sums[best].blue / weights[best]
        )
        let cloth = HSB(
            hue: average.hue,
            saturation: min(max(average.saturation, 0.35), 0.62),
            brightness: 0.27
        )
        let foil = HSB(hue: average.hue, saturation: 0.25, brightness: 0.9)
        return CoverTone(rgb: cloth.rgb, foil: foil.rgb)
    }

    /// A color as hue, saturation, and brightness, each from 0 to 1.
    nonisolated struct HSB: Equatable, Sendable {
        var hue: Double
        var saturation: Double
        var brightness: Double

        init(hue: Double, saturation: Double, brightness: Double) {
            self.hue = hue
            self.saturation = saturation
            self.brightness = brightness
        }

        init(red: Double, green: Double, blue: Double) {
            let high = max(red, green, blue)
            let low = min(red, green, blue)
            let range = high - low
            var sector = 0.0
            if range > 0 {
                if high == red {
                    sector = (green - blue) / range
                } else if high == green {
                    sector = (blue - red) / range + 2
                } else {
                    sector = (red - green) / range + 4
                }
            }
            hue = (sector < 0 ? sector + 6 : sector) / 6
            saturation = high > 0 ? range / high : 0
            brightness = high
        }

        init(_ rgb: UInt32) {
            self.init(
                red: Double(rgb >> 16 & 0xFF) / 255,
                green: Double(rgb >> 8 & 0xFF) / 255,
                blue: Double(rgb & 0xFF) / 255
            )
        }

        func scaled(saturation saturationScale: Double, brightness brightnessScale: Double, brightnessLimit: Double = 1) -> HSB {
            HSB(
                hue: hue,
                saturation: min(1, saturation * saturationScale),
                brightness: min(brightnessLimit, brightness * brightnessScale)
            )
        }

        var rgb: UInt32 {
            func channel(_ offset: Double) -> UInt32 {
                let position = (offset + hue * 6).truncatingRemainder(dividingBy: 6)
                let value = brightness - brightness * saturation * max(0, min(position, 4 - position, 1))
                return UInt32((min(max(value, 0), 1) * 255).rounded())
            }
            return channel(5) << 16 | channel(3) << 8 | channel(1)
        }
    }
}
