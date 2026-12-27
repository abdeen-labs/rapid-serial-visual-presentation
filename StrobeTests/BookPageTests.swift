import CoreGraphics
import Testing
@testable import Strobe

/// The book page's title sizes and its chapters' numbers.
struct BookPageTests {

    private static func chapters(_ titles: [String]) -> [Chapter] {
        titles.enumerated().map { Chapter(title: $1, wordIndex: $0 * 100) }
    }

    @Test(arguments: [
        "1. Loomings", "12", "XIV", "Chapter One", "CHAPTER 3", "Part Two", "Kapitel 3", "Book First",
    ])
    func titlesThatBringANumber(title: String) {
        #expect(ChapterNumbering.bringsNumber(title))
    }

    @Test(arguments: ["Loomings", "Down the Rabbit-Hole", "Economy", "", "   ", "The Whiteness of the Whale"])
    func titlesThatDont(title: String) {
        #expect(!ChapterNumbering.bringsNumber(title))
    }

    @Test func plainTitlesAreNumberedToOneWidth() {
        let numbering = ChapterNumbering(Self.chapters((0..<12).map { _ in "Loomings" }))
        #expect(numbering.label(at: 0) == ChapterRow.Number(value: 1, widest: "00"))
        #expect(numbering.label(at: 11) == ChapterRow.Number(value: 12, widest: "00"))
    }

    @Test func oneNumberedTitleLeavesTheWholeListUnnumbered() {
        let numbering = ChapterNumbering(Self.chapters(["Preface", "Chapter 1", "Epilogue"]))
        #expect(numbering.label(at: 0) == nil)
        #expect(numbering.label(at: 2) == nil)
    }

    @Test(arguments: [false, true])
    func longerTitlesAreNeverSetLarger(isWide: Bool) {
        var last = CGFloat.infinity
        for length in stride(from: 0, through: 160, by: 4) {
            let size = ChapterListView.titleSize(length: length, isWide: isWide, isCompactHeight: false)
            #expect(size <= last)
            last = size
        }
    }
}
