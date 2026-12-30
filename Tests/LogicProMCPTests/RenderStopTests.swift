import Foundation
import XCTest
@testable import LogicProMCP

/// A cancelled or timed-out bounce left Logic rendering, with its file in the user's folder.
final class RenderStopTests: XCTestCase {
    /// `look` gets the seconds and how often the render was asked to stop.
    private func run(
        look: @escaping (Double, Int) -> RenderStop.Look<Int>, size: @escaping (Double, Int) -> Int64?, sends: @escaping (Int) -> Bool = { _ in true }
    ) -> (outcome: RenderStop.Outcome, cancels: Int, seconds: Double) {
        var clock = 0.0, cancels = 0, tries = 0
        let outcome = RenderStop.run(
            look: { look(clock, cancels) }, files: { size(clock, cancels).map { ["staged.wav": $0] } ?? [:] },
            cancel: { _ in
                tries += 1
                guard sends(tries) else { return false }
                cancels += 1
                return true
            }, now: { Date(timeIntervalSince1970: clock) }, pause: { clock += $0 }
        )
        return (outcome, cancels, clock)
    }

    func testARenderIsStoppedOnceAndItsEndIsWaitedFor() {
        let result = run(look: { time, cancels in cancels > 0 && time > 1 ? .idle : .rendering(1) }, size: { time, _ in Int64(min(time, 1) * 1000) })
        XCTAssertEqual(result.outcome, .stopped)
        XCTAssertEqual(result.cancels, 1)
        XCTAssertGreaterThan(result.seconds, 1.5)
    }

    func testAFinishedRenderIsNotCancelled() {
        let result = run(look: { _, _ in .idle }, size: { _, _ in 5 })
        XCTAssertEqual(result.outcome, .alreadyFinished)
        XCTAssertEqual(result.cancels, 0)
    }

    /// Cancelled right after Save: the progress window opens a moment later.
    func testARenderThatIsJustStartingIsWaitedFor() {
        let result = run(look: { time, cancels in time < 1.5 || cancels > 0 ? .idle : .rendering(1) }, size: { time, _ in time < 1.5 ? nil : 5 })
        XCTAssertEqual(result.outcome, .stopped)
        XCTAssertEqual(result.cancels, 1)
    }

    func testAnotherDialogIsNeverCancelledAndTheWaitEnds() {
        let result = run(look: { _, _ in .unclear }, size: { _, _ in 5 })
        XCTAssertEqual(result.outcome, .stillRendering)
        XCTAssertEqual(result.cancels, 0)
        XCTAssertLessThan(result.seconds, 20.5)
    }

    func testACancelThatWasNotSentIsTriedAgain() {
        let result = run(look: { _, cancels in cancels > 0 ? .idle : .rendering(1) }, size: { _, _ in 5 }, sends: { $0 == 3 })
        XCTAssertEqual(result.outcome, .stopped)
        XCTAssertLessThan(result.seconds, 2)
        let never = run(look: { _, _ in .rendering(1) }, size: { time, _ in Int64(time * 10) })
        XCTAssertEqual(never.outcome, .stillRendering)
        XCTAssertGreaterThan(never.cancels, 1)
    }

    func testAFileThatStillGrowsIsNotFinished() {
        let result = run(look: { _, _ in .idle }, size: { time, _ in Int64(min(time, 3) * 1000) })
        XCTAssertEqual(result.outcome, .alreadyFinished)
        XCTAssertGreaterThan(result.seconds, 3.5)
    }

    /// The timeout blamed the Split format although the file had the expected name.
    func testTheSplitHintNeedsFilesUnderOtherNames() {
        XCTAssertEqual(AXBounce.splitHint(written: ["/a/x.wav"], expected: "/a/x.wav"), "")
        XCTAssertEqual(AXBounce.splitHint(written: [], expected: "/a/x.wav"), "")
        XCTAssertTrue(AXBounce.splitHint(written: ["/a/x.L.wav", "/a/x.R.wav"], expected: "/a/x.wav").contains("Interleaved"))
    }
}
