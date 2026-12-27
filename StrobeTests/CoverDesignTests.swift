import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import Strobe

/// The generated covers' patterns, the light a cover gives a screen, and
/// the display type's optical sizes.
struct CoverDesignTests {

    private static func image(red: Double, green: Double, blue: Double) throws -> CGImage {
        let context = try #require(CoverImage.makeContext(size: CGSize(width: 60, height: 90)))
        context.setFillColor(red: red, green: green, blue: blue, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 60, height: 90))
        return try #require(context.makeImage())
    }

    // MARK: - Patterns

    @Test func aDocumentKeepsItsPattern() throws {
        let id = try #require(UUID(uuidString: "5A1F1D00-0000-4000-8000-000000000001"))
        #expect(CoverPattern(id: id) == CoverPattern(id: id))
    }

    @Test func patternsAndTonesVaryIndependently() {
        var pairs: Set<[Int]> = []
        var motifs: Set<CoverPattern.Motif> = []
        for number in 0..<2000 {
            // The number leads, so every later byte mixes it, as in a random ID.
            let id = UUID(uuidString: String(format: "%08X-0000-4000-8000-000000000001", number))!
            let motif = CoverPattern(id: id).motif
            motifs.insert(motif)
            pairs.insert([CoverTone.index(for: id), CoverPattern.Motif.allCases.firstIndex(of: motif)!])
        }
        #expect(motifs.count == CoverPattern.Motif.allCases.count)
        #expect(pairs.count == CoverTone.palette.count * CoverPattern.Motif.allCases.count)
    }

    @Test func randomNumbersRepeatAndStayInRange() {
        var first = CoverPattern.Randomness(seed: 7)
        var second = CoverPattern.Randomness(seed: 7)
        for _ in 0..<200 {
            let value = first.next(in: 3...9)
            #expect(value == second.next(in: 3...9))
            #expect((3...9).contains(value))
        }
    }

    // MARK: - Light from a cover

    @Test func aCoverGivesItsOwnHue() throws {
        let tone = try #require(CoverTone.sampled(from: Self.image(red: 0.1, green: 0.35, blue: 0.9)))
        let sampled = CoverTone.HSB(tone.rgb)
        let original = CoverTone.HSB(red: 0.1, green: 0.35, blue: 0.9)
        #expect(abs(sampled.hue - original.hue) < 0.03)
    }

    @Test func aBrightCoverGivesADeepTone() throws {
        let tone = try #require(CoverTone.sampled(from: Self.image(red: 1, green: 0.9, blue: 0.1)))
        let sampled = CoverTone.HSB(tone.rgb)
        #expect(sampled.brightness < 0.3)
        #expect(sampled.saturation <= 0.63)
    }

    @Test(arguments: [0.0, 0.5, 1.0])
    func aColorlessCoverGivesSlate(level: Double) throws {
        #expect(CoverTone.sampled(from: try Self.image(red: level, green: level, blue: level)) == .slate)
    }

    @Test func colorsSurviveTheTripThroughHSB() {
        for tone in CoverTone.palette {
            #expect(CoverTone.HSB(tone.rgb).rgb == tone.rgb)
            #expect(CoverTone.HSB(tone.foilRGB).rgb == tone.foilRGB)
        }
    }

    // MARK: - Display type

    @Test func opticalSizeFollowsTheTypeWithinTheFontsRange() {
        #expect(StrobeTheme.opticalSize(for: 1) == 9)
        #expect(StrobeTheme.opticalSize(for: 20) == 80)
        #expect(StrobeTheme.opticalSize(for: 60) == 144)
    }

    @Test func theFontHasTheAxesDisplayTypeSets() throws {
        let font = CTFontCreateWithName("Fraunces-SemiBold" as CFString, 34, nil)
        #expect(CTFontCopyPostScriptName(font) as String == "Fraunces-SemiBold")
        let axes = try #require(CTFontCopyVariationAxes(font) as? [[CFString: Any]])
        let tags = Set(axes.compactMap { ($0[kCTFontVariationAxisIdentifierKey] as? NSNumber)?.uint32Value })
        for tag in ["opsz", "wght", "SOFT", "WONK"] {
            #expect(tags.contains(StrobeTheme.axisTag(tag)))
        }
    }
}
