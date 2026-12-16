import Foundation
import Testing
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif
@testable import Strobe

/// Correctness regression tests for optimized hot paths, plus an opt-in
/// book-length benchmark suite (enable with `STROBE_RUN_BENCHMARKS=1` under
/// `-O` to reproduce the performance timings).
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

    @Test func epubContentClosesSpacedMalformedClosingTags() {
        let html = "<p>Before</p><table><tr><td>ignored</td></tr></ table><p>After</p>"
        let content = EPUBContent.parse(Data(html.utf8))
        let words = Tokenizer.tokenize(content.text)
        #expect(words == ["Before", "After"])
    }

    @MainActor
    @Test func documentLoadAllReadingDataAsyncDecodesAllBlobs() async {
        let words = ["Hello", "world.", "Next", "paragraph."]
        let scores: [Float] = [0.3, 0.5, 0.4, 0.6]
        var ends = BlockEnds()
        ends.mark(1, as: .block)
        ends.mark(3, as: .block)
        let document = Document(
            title: "Test",
            fileName: "test.txt",
            bookmarkData: Data(),
            wordsBlob: WordStorage.encode(words),
            wordCount: words.count,
            complexityBlob: ComplexityStorage.encode(scores)
        )
        document.blockEndsBlob = BlockEndStorage.encode(ends)

        let loaded = await document.loadAllReadingDataAsync()
        #expect(loaded.words == words)
        #expect(loaded.complexityScores == scores)
        #expect(loaded.blockEnds == ends)
        #expect(document.cachedReadingWordsIfLoaded == words)
        #expect(document.cachedComplexityScoresIfLoaded == scores)
        #expect(document.cachedBlockEndsIfLoaded == ends)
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

    @MainActor
    @Test func wordViewCachedMeasurementMatchesDirectMeasurement() {
        let samples = ["the", "reading", "internationalization", "2000 BCE", "كتاب", "東京は", "—", ""]
        for font in [ReaderFont.fraunces, .inter, .ptSerif] {
            for size: CGFloat in [24, 48] {
                for word in samples {
                    let redIdx = WordView.redIndex(of: word)
                    let before = String(word.prefix(redIdx))
                    let anchor = redIdx < word.count ? String(word[word.index(word.startIndex, offsetBy: redIdx)]) : ""
                    let after = redIdx + 1 < word.count ? String(word.suffix(word.count - redIdx - 1)) : ""
                    let isArabic = word.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
                    let measured = WordView.measuredWidths(
                        for: word, before: before, anchor: anchor, after: after,
                        isArabic: isArabic, font: font, fontSize: size
                    )
                    let repeated = WordView.measuredWidths(
                        for: word, before: before, anchor: anchor, after: after,
                        isArabic: isArabic, font: font, fontSize: size
                    )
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

    // MARK: - Opt-in book-length benchmarks

    private static let sampleParagraphs: [String] = [
        "The quick, wedge-shaped vessel slipped through the morning fog—silently, steadily—toward the distant harbor of San Francisco in 1924 AD. \"Wait,\" said Dr. Eleanor Vance, adjusting her brass spectacles (bought in London during the autumn of 1919). \"Did the FBI or NASA report anything unusual at 10:30 PM?\"",
        "Across the valley, three hundred iron-framed greenhouses glittered under the pale winter sun. Every state-of-the-art instrument had been calibrated twice, yet Professor J. R. Holloway remained skeptical; experience had taught him that small anomalies—a drifted decimal like 3.14159, a stray hyphen, an unrecorded footnote—often concealed deeper structural flaws.",
        "They walked for twenty minutes without speaking, listening only to the gravel crunching beneath their boots and the far-off clang of a railway bell. Something in the air smelled of wet cedar, coal smoke, and salt water. \"I'm not sure we'll find it before dusk,\" she murmured, glancing back at the ridge.",
        "In the archives, manuscripts from 2000 BCE sat beside twentieth-century ledgers, neatly cataloged by title, author, and provenance. Many pages were brittle, annotated in pencil by long-forgotten scholars who argued fiercely in the margins—sometimes in French («C'est impossible!»), sometimes in German („Nicht so schnell“), and occasionally in terse Latin abbreviations like e.g., i.e., and cf.",
        "By afternoon the wind shifted to the northwest, driving low clouds across the bay and turning the water the color of hammered lead. Inside the observatory, however, the lamps burned warm and steady while the team checked each equation, verified every table entry, and prepared the final report for publication.",
    ]

    private static func makeBookCorpus(targetWords: Int = 100_000) -> (
        plainText: String,
        pages: [String],
        epubChapters: [Data],
        words: [String],
        chapters: [Chapter],
        blockEnds: BlockEnds
    ) {
        var pages: [String] = []
        var epubChapters: [Data] = []
        var plainParts: [String] = []
        let chapterCount = 30
        let wordsPerChapter = targetWords / chapterCount
        var pageNum = 1

        for ch in 1...chapterCount {
            var html = "<?xml version=\"1.0\" encoding=\"utf-8\"?><html><head><title>Chapter \(ch)</title><style>p{margin:0;}</style></head><body>"
            html += "<h1 id=\"ch\(ch)\">Chapter \(ch): The Long Journey</h1>"
            var chWords = 0
            var pageLines: [String] = ["The Long Journey — Running Header"]
            var pIndex = 0
            while chWords < wordsPerChapter {
                let para = sampleParagraphs[(ch + pIndex) % sampleParagraphs.count]
                chWords += para.split(separator: " ").count
                plainParts.append(para)
                html += "<p id=\"p\(ch)_\(pIndex)\">\(para.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&ldquo;")) &mdash; note &copy; 2026.</p>"
                pageLines.append(para)
                if pageLines.count >= 8 {
                    pageLines.append("Page \(pageNum) of 350")
                    pages.append(pageLines.joined(separator: "\n"))
                    pageNum += 1
                    pageLines = ["The Long Journey — Running Header"]
                }
                pIndex += 1
            }
            if pageLines.count > 1 {
                pageLines.append("- \(pageNum) -")
                pages.append(pageLines.joined(separator: "\n"))
                pageNum += 1
            }
            html += "</body></html>"
            epubChapters.append(Data(html.utf8))
        }

        let plainText = plainParts.joined(separator: "\n\n")
        let (words, blockEnds) = PlainTextParagraphs.tokenize(plainText)
        let stride = max(1, words.count / chapterCount)
        let chapters = (0..<chapterCount).map { i in
            Chapter(title: "Chapter \(i + 1): The Long Journey", wordIndex: min(i * stride, words.count - 1))
        }
        return (plainText, pages, epubChapters, words, chapters, blockEnds)
    }

    private static func measure(iterations: Int = 5, _ block: () -> Void) -> (medianMs: Double, minMs: Double) {
        let clock = ContinuousClock()
        var samples: [Double] = []
        samples.reserveCapacity(iterations)
        for _ in 0..<iterations {
            let elapsed = clock.measure { block() }
            let ms = Double(elapsed.components.seconds) * 1000.0
                + Double(elapsed.components.attoseconds) / 1e15
            samples.append(ms)
        }
        samples.sort()
        return (samples[samples.count / 2], samples[0])
    }

    /// Run with `TEST_RUNNER_STROBE_RUN_BENCHMARKS=1` under `-O` to measure
    /// book-length (100k-word) timings across import, storage, pace, search,
    /// and word layout.
    @MainActor
    @Test(.enabled(if: ProcessInfo.processInfo.environment["STROBE_RUN_BENCHMARKS"] == "1"))
    func runBookLengthBenchmarks() {
        let book = Self.makeBookCorpus(targetWords: 100_000)
        let words = book.words
        let wordsBlob = WordStorage.encode(words)
        let blockEndsBlob = BlockEndStorage.encode(book.blockEnds)
        let sampleScores = WordComplexityAnalyzer.analyzeComplexity(Array(words.prefix(5_000)))
        var fullScores: [Float] = []
        fullScores.reserveCapacity(words.count)
        while fullScores.count < words.count {
            fullScores.append(contentsOf: sampleScores.prefix(words.count - fullScores.count))
        }
        let complexityBlob = ComplexityStorage.encode(fullScores)

        let fullTiming = ReaderSettings.TimingSnapshot(
            smartTimingEnabled: true,
            sentencePauseEnabled: true,
            smartTimingPercentPerLetter: 4.0,
            smartTimingMinimumWordLength: 4,
            sentencePauseMultiplier: 1.5,
            complexityTimingEnabled: true,
            complexitySpeedUpIntensity: 0.5,
            complexitySlowDownIntensity: 0.5,
            punctuationPauses: PunctuationPauses(),
            sentenceBreakEnabled: true,
            sentenceBreakLength: 1.0
        )

        var lines: [String] = []
        lines.append("=== STROBE BENCHMARKS (words=\(words.count), pages=\(book.pages.count), blob=\(wordsBlob.count) B) ===")

        func record(_ name: String, iterations: Int = 5, _ block: () -> Void) {
            let r = Self.measure(iterations: iterations, block)
            let line = String(format: "%-42s median=%8.2f ms   min=%8.2f ms", (name as NSString).utf8String!, r.medianMs, r.minMs)
            lines.append(line)
        }

        record("1. TextCleaner.cleanPages (100k words)", iterations: 5) {
            _ = TextCleaner.cleanPages(book.pages, level: .standard)
        }
        record("2a. EPUBContent.parse (30 chapters)", iterations: 5) {
            for data in book.epubChapters {
                _ = EPUBContent.parse(data, removingGutenbergBoilerplate: true)
            }
        }
        let parsedChapters = book.epubChapters.map { EPUBContent.parse($0, removingGutenbergBoilerplate: true) }
        record("2b. EPUBContent.appendWords (100k words)", iterations: 5) {
            var out: [String] = []
            out.reserveCapacity(words.count)
            var carry: String?
            var ends = BlockEnds()
            for ch in parsedChapters {
                _ = ch.appendWords(cleanedText: ch.text, into: &out, carry: &carry, blockEnds: &ends)
            }
        }
        record("3a. Tokenizer.tokenize (100k words)", iterations: 5) {
            _ = Tokenizer.tokenize(book.plainText)
        }
        record("3b. PlainTextParagraphs.tokenize (100k)", iterations: 5) {
            _ = PlainTextParagraphs.tokenize(book.plainText)
        }
        let words20k = Array(words.prefix(20_000))
        record("4a. ComplexityAnalyzer.tagText (20k)", iterations: 3) {
            _ = WordComplexityAnalyzer.tagText(words: words20k)
        }
        record("4b. ComplexityAnalyzer.analyze (100k)", iterations: 3) {
            _ = WordComplexityAnalyzer.analyzeComplexity(words)
        }
        record("5a. WordStorage.encode (100k words)", iterations: 7) {
            _ = WordStorage.encode(words)
        }
        record("5b. WordStorage.decode (100k words)", iterations: 7) {
            _ = WordStorage.decode(wordsBlob)
        }
        record("5c. ComplexityStorage.decode (100k)", iterations: 7) {
            _ = ComplexityStorage.decode(complexityBlob)
        }
        record("5d. BlockEndStorage.decode", iterations: 7) {
            _ = BlockEndStorage.decode(blockEndsBlob)
        }
        record("6. ReadingPace.factor (100k, all on)", iterations: 5) {
            _ = ReadingPace.factor(
                words: words, complexityScores: fullScores, blockEnds: book.blockEnds,
                chapters: book.chapters, timing: fullTiming
            )
        }
        let lowered = words.map { $0.lowercased() }
        record("7. PassageView.findMatchRanges (word)", iterations: 7) {
            _ = PassageView.findMatchRanges(query: "harbor", inLowercasedWords: lowered)
        }
        let sample10k = Array(words.prefix(10_000))
        record("8a. WordView.redIndex (10k words)", iterations: 7) {
            var sum = 0
            for w in sample10k { sum += WordView.redIndex(of: w) }
            #expect(sum > 0)
        }
        record("8b. WordView.measuredWidths (10k words)", iterations: 5) {
            var totalWidth: CGFloat = 0
            for w in sample10k {
                let redIdx = WordView.redIndex(of: w)
                let before = String(w.prefix(redIdx))
                let anchor = redIdx < w.count ? String(w[w.index(w.startIndex, offsetBy: redIdx)]) : ""
                let after = redIdx + 1 < w.count ? String(w.suffix(w.count - redIdx - 1)) : ""
                let (b, a, af) = WordView.measuredWidths(
                    for: w, before: before, anchor: anchor, after: after,
                    isArabic: false, font: .fraunces, fontSize: 48
                )
                totalWidth += b + a + af
            }
            #expect(totalWidth > 0)
        }
        print(lines.joined(separator: "\n"))
    }
}
