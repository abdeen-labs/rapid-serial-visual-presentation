import CoreGraphics
import Testing
@testable import Strobe

/// Where the reader's title goes between its back button and its group of
/// three buttons.
struct ReaderTitleRowTests {
    private func title(_ idealWidth: CGFloat, rowWidth: CGFloat) -> ClosedRange<CGFloat> {
        ReaderTitleRow.title(idealWidth: idealWidth, leading: 44, trailing: 132, rowWidth: rowWidth, spacing: 12)
    }

    @Test func aTitleWithRoomIsCenteredOnTheRow() {
        #expect(title(100, rowWidth: 800) == 350...450)
    }

    @Test func aLongerTitleMovesOverToClearTheButtons() {
        // Centered it would run to 231, past the buttons' edge at 199.
        #expect(title(120, rowWidth: 343) == 79...199)
    }

    @Test func aTitleTooLongForTheRoomTakesAllOfIt() {
        #expect(title(900, rowWidth: 343) == 56...199)
    }

    @Test func aRowTooNarrowForItsButtonsLeavesTheTitleNothing() {
        let range = title(100, rowWidth: 150)
        #expect(range.lowerBound == range.upperBound)
    }
}
