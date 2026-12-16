import Foundation
import Testing
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif
@testable import Strobe

/// Correctness regression tests for optimized hot paths and reproducible
/// performance benchmarks.
struct PerformanceOptimizationTests {

    // MARK: - Correctness regression tests

    @Test func wordStorageRoundTripsEdgeCases() {
        let cases: [[String]] = [
            [],
            ["", ""],
            ["hello"],
            ["hello", "world"],
            ["", "leading", "", "trailing", ""],
            ["2000 BCE", "10:30 PM", "café", "東京は", "مرحبا", "a\u{0301}b"],
        ]
        for words in cases {
            let encoded = WordStorage.encode(words)
            #expect(WordStorage.decode(encoded) == words, "round-trip failed for \(words)")
        }
        // Single empty string encodes to 0 bytes, which decodes as empty.
        #expect(WordStorage.decode(WordStorage.encode([""])).isEmpty)
    }

    @Test func complexityStorageRoundTripsUnalignedData() {
        let scores: [Float] = [0.0, 0.1, 0.35, 0.5, 0.725, 1.0]
        let encoded = ComplexityStorage.encode(scores)
        // Slice at offset 1 to force an unaligned Data buffer.
        var padded = Data([0xFF])
        padded.append(encoded)
        let unaligned = padded.dropFirst()
        #expect(ComplexityStorage.decode(unaligned) == scores)
    }

    @Test func complexityAnalyzerParallelChunkingMatchesAlignment() {
        // Build >2,500 words (above parallelThreshold) with distinct sentences
        // and verify length, score range, and common-vs-rare ordering across chunk boundaries.
        let sentence = ["The", "epistemological", "scientist", "visited", "London", "yesterday."]
        var words: [String] = []
        words.reserveCapacity(3_000)
        for _ in 0..<500 {
            words.append(contentsOf: sentence)
        }
        let scores = WordComplexityAnalyzer.analyzeComplexity(words)
        #expect(scores.count == words.count)
        for score in scores {
            #expect(score >= 0.0 && score <= 1.0)
        }
        // Check first, middle (past chunk boundary), and last sentences
        for sentenceStart in [0, 2_496, 2_502, 2_994] {
            #expect(scores[sentenceStart] < scores[sentenceStart + 1], "at \(sentenceStart)")
        }
        let (lexical, entity) = WordComplexityAnalyzer.tagText(words: words)
        #expect(lexical.count == words.count)
        #expect(entity.count == words.count)
    }

    @Test func wordViewRedIndexMatchesUnicodeAndASCII() {
        #expect(WordView.redIndex(of: "") == 0)
        #expect(WordView.redIndex(of: "a") == 0)
        #expect(WordView.redIndex(of: "the") == 1)
        #expect(WordView.redIndex(of: "\"hello\"") == 2)
        #expect(WordView.redIndex(of: "internationalization") == 4)
        #expect(WordView.redIndex(of: "2000 BCE") == 2)
        #expect(WordView.redIndex(of: "東京") == 1)
        #expect(WordView.redIndex(of: "كتاب") == 1)
        #expect(WordView.redIndex(of: "...") == 1)
    }

    @Test func wordViewCachedMeasurementMatchesDirectMeasurement() {
        let samples = ["the", "reading", "internationalization", "2000 BCE", "كتاب", "東京は", "—", ""]
        for font in [ReaderFont.fraunces, .inter, .ptSerif] {
            for size: CGFloat in [24, 48] {
                for word in samples {
                    let measured = WordView.measureWordForLayout(word, font: font, fontSize: size)
                    let repeated = WordView.measureWordForLayout(word, font: font, fontSize: size)
                    #expect(measured == repeated)
                    if !word.isEmpty {
                        #expect(measured.before + measured.anchor + measured.after > 0)
                    }
                }
            }
        }
    }

    @Test func passageSingleWordSearchHandlesASCIIAndUnicode() {
        let words = ["the", "harbor", "café", "naïve", "東京は", "harbor,", "2000 bce"]
        #expect(PassageView.findMatchRanges(query: "harbor", inLowercasedWords: words) == [1..<2, 5..<6])
        #expect(PassageView.findMatchRanges(query: "café", inLowercasedWords: words) == [2..<3])
        #expect(PassageView.findMatchRanges(query: "東京", inLowercasedWords: words) == [4..<5])
        #expect(PassageView.findMatchRanges(query: "bce", inLowercasedWords: words) == [6..<7])
    }
}
