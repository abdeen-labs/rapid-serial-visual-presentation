import Testing
import CoreGraphics
@testable import Strobe

struct PointerHidingTests {

    private static let here = CGPoint(x: 100, y: 200)
    private static let there = CGPoint(x: 140, y: 210)

    // MARK: - Reading starts and stops

    @Test func hidesWhenReadingStartsOverTheContent() {
        var hiding = PointerHiding()
        #expect(hiding.readingChanged(to: true, pointerInside: true) == .hide)
        #expect(hiding.hasHidden)
    }

    @Test func staysWhenReadingStartsWithThePointerOutside() {
        var hiding = PointerHiding()
        #expect(hiding.readingChanged(to: true, pointerInside: false) == .nothing)
        #expect(!hiding.hasHidden)
    }

    @Test func showsWhenReadingStopsAfterHiding() {
        var hiding = PointerHiding()
        _ = hiding.readingChanged(to: true, pointerInside: true)
        #expect(hiding.readingChanged(to: false, pointerInside: true) == .show)
        #expect(!hiding.hasHidden)
    }

    @Test func stoppingWithoutHidingDoesNothing() {
        var hiding = PointerHiding()
        _ = hiding.readingChanged(to: true, pointerInside: false)
        #expect(hiding.readingChanged(to: false, pointerInside: true) == .nothing)
    }

    @Test func repeatedReportsChangeNothing() {
        var hiding = PointerHiding()
        _ = hiding.readingChanged(to: true, pointerInside: true)
        #expect(hiding.readingChanged(to: true, pointerInside: true) == .nothing)
        _ = hiding.readingChanged(to: false, pointerInside: true)
        #expect(hiding.readingChanged(to: false, pointerInside: true) == .nothing)
    }

    // MARK: - Moving and resting

    @Test func aMoveWhileReadingWaitsForIdle() {
        var hiding = PointerHiding()
        _ = hiding.readingChanged(to: true, pointerInside: true)
        #expect(hiding.pointerMoved(to: Self.here) == .waitForIdle)
        #expect(hiding.pointerMoved(to: Self.there) == .waitForIdle)
    }

    @Test func aReportAtTheSameSpotIsNoMove() {
        var hiding = PointerHiding()
        _ = hiding.pointerMoved(to: Self.here)
        _ = hiding.readingChanged(to: true, pointerInside: true)
        #expect(hiding.pointerMoved(to: Self.here) == .nothing)
    }

    @Test func movesWhilePausedAreIgnored() {
        var hiding = PointerHiding()
        #expect(hiding.pointerMoved(to: Self.here) == .nothing)
        #expect(hiding.idleElapsed(pointerInside: true) == .nothing)
    }

    @Test func hidesAgainAfterResting() {
        var hiding = PointerHiding()
        _ = hiding.readingChanged(to: true, pointerInside: true)
        _ = hiding.pointerMoved(to: Self.here)
        #expect(hiding.idleElapsed(pointerInside: true) == .hide)
    }

    @Test func restingOutsideTheContentStaysVisible() {
        var hiding = PointerHiding()
        _ = hiding.readingChanged(to: true, pointerInside: false)
        _ = hiding.pointerMoved(to: Self.here)
        #expect(hiding.idleElapsed(pointerInside: false) == .nothing)
        #expect(!hiding.hasHidden)
    }

    @Test func aPointerThatEntersHidesOnceItRests() {
        var hiding = PointerHiding()
        _ = hiding.readingChanged(to: true, pointerInside: false)
        #expect(hiding.pointerMoved(to: Self.here) == .waitForIdle)
        #expect(hiding.idleElapsed(pointerInside: true) == .hide)
        #expect(hiding.readingChanged(to: false, pointerInside: true) == .show)
    }

    @Test func aWaitEndingAfterReadingStoppedDoesNothing() {
        var hiding = PointerHiding()
        _ = hiding.readingChanged(to: true, pointerInside: true)
        _ = hiding.pointerMoved(to: Self.here)
        _ = hiding.readingChanged(to: false, pointerInside: true)
        #expect(hiding.idleElapsed(pointerInside: true) == .nothing)
    }

    /// A move shows the pointer, but a report of one can come without the
    /// pointer moving, so stopping still shows it.
    @Test func stoppingAfterAMoveStillShows() {
        var hiding = PointerHiding()
        _ = hiding.readingChanged(to: true, pointerInside: true)
        _ = hiding.pointerMoved(to: Self.here)
        #expect(hiding.readingChanged(to: false, pointerInside: true) == .show)
    }
}
