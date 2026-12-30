import Foundation
import XCTest
@testable import LogicProMCP

final class LastSeenTests: XCTestCase {
    /// macOS's lookup came back empty for a running Logic while another app came forward, and organize
    /// stopped with "Logic Pro is not running".
    func testAnEmptyLookupDoesNotMeanARunningAppQuit() {
        var seen = LastSeen<Int>()
        XCTAssertEqual(seen.resolve(42) { _ in "/Logic" }, 42)
        XCTAssertEqual(seen.resolve(nil) { _ in "/Logic" }, 42)
        XCTAssertEqual(seen.resolve(nil) { _ in "/Logic" }, 42)
    }

    func testAnAppThatQuitIsGoneAtOnce() {
        var seen = LastSeen<Int>()
        XCTAssertNil(seen.resolve(nil) { _ in "/Logic" }, "never seen")
        _ = seen.resolve(42) { _ in "/Logic" }
        XCTAssertNil(seen.resolve(nil) { _ in nil })
        XCTAssertNil(seen.resolve(nil) { _ in "/Logic" }, "it stays gone")
    }

    func testAnotherProgramWithTheOldProcessNumberIsNotTheApp() {
        var seen = LastSeen<Int>()
        _ = seen.resolve(42) { _ in "/Logic" }
        XCTAssertNil(seen.resolve(nil) { _ in "/usr/bin/other" })
    }

    func testANewProcessReplacesTheOldOne() {
        var seen = LastSeen<Int>()
        _ = seen.resolve(42) { _ in "/Logic" }
        XCTAssertEqual(seen.resolve(43) { _ in "/Logic" }, 43)
        XCTAssertEqual(seen.resolve(nil) { $0 == 43 ? "/Logic" : nil }, 43)
    }
}

final class FrontmostTests: XCTestCase {
    private func bring(
        activate: @escaping (Int) -> Bool, isInFront: @escaping (Double, Int) -> Bool
    ) async -> (isInFront: Bool, activations: Int, seconds: Double) {
        var clock = 0.0, activations = 0
        let result = await Frontmost.bring(
            isInFront: { isInFront(clock, activations) },
            activate: { activations += 1; return activate(activations) },
            now: { Date(timeIntervalSince1970: clock) }, pause: { clock += $0 }
        )
        return (result, activations, clock)
    }

    /// Logic was asked once and got half a second.
    func testAnotherAppThatComesForwardOnceIsSurvived() async {
        let result = await bring(activate: { _ in true }, isInFront: { _, asked in asked >= 3 })
        XCTAssertTrue(result.isInFront)
        XCTAssertEqual(result.activations, 3)
    }

    func testAnAppThatKeepsComingForwardEndsTheWait() async {
        let result = await bring(activate: { _ in true }, isInFront: { _, _ in false })
        XCTAssertFalse(result.isInFront)
        XCTAssertGreaterThanOrEqual(result.seconds, 10)
        XCTAssertLessThan(result.seconds, 11.5)
        XCTAssertTrue(Frontmost.problem(otherApp: "TextEdit").contains("TextEdit keeps coming forward"))
    }

    func testLogicInFrontIsLeftAlone() async {
        let result = await bring(activate: { _ in true }, isInFront: { _, _ in true })
        XCTAssertTrue(result.isInFront)
        XCTAssertEqual(result.activations, 0)
        let failed = await bring(activate: { _ in false }, isInFront: { _, _ in false })
        XCTAssertFalse(failed.isInFront)
        XCTAssertEqual(failed.activations, 1)
    }

    func testACancelledRequestNeverGetsAYes() async {
        let isInFront = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await Frontmost.bring(isInFront: { true }, activate: { true }, pause: { _ in })
        }.value
        XCTAssertFalse(isInFront)
    }
}
