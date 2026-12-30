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

final class FirstValueTests: XCTestCase {
    /// macOS found Logic once and not the second time. The server crashed while another app came forward.
    func testAnAnswerThatIsGivenOnlyOnceIsKept() {
        var asked: [String] = []
        let found = ["a", "b", "c"].firstValue { name -> Int? in
            defer { asked.append(name) }
            return name == "b" && !asked.contains("b") ? 7 : nil
        }
        XCTAssertEqual(found, 7)
        XCTAssertEqual(asked, ["a", "b"], "each is asked once, and none after the answer")
        XCTAssertNil(["a"].firstValue { _ -> Int? in nil })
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

    /// Coloring waited 10 seconds for one menu and up to 5 times 10 for the next.
    func testAllStepsOfACommandShareTheWait() async {
        var clock = 0.0, activations = 0
        await Frontmost.$patience.withValue(Frontmost.newPatience()) {
            for step in 0..<6 {
                let isInFront = await Frontmost.bring(
                    isInFront: { false }, activate: { activations += 1; return true },
                    now: { Date(timeIntervalSince1970: clock) }, pause: { clock += $0 }
                )
                XCTAssertFalse(isInFront, "step \(step)")
            }
        }
        XCTAssertGreaterThanOrEqual(clock, 10)
        XCTAssertLessThan(clock, 11.5)
        let used = activations
        await Frontmost.$patience.withValue(Frontmost.newPatience()) {
            _ = await Frontmost.bring(isInFront: { activations > used }, activate: { activations += 1; return true }, pause: { _ in })
        }
        XCTAssertEqual(activations, used + 1, "the next command starts anew")
    }

    func testAShortSwitchLeavesTimeForTheNextOne() async {
        var clock = 0.0, asked = 0
        await Frontmost.$patience.withValue(Frontmost.newPatience()) {
            for step in 0..<8 {
                let before = asked
                let isInFront = await Frontmost.bring(
                    isInFront: { asked > before }, activate: { asked += 1; clock += 0.5; return true },
                    now: { Date(timeIntervalSince1970: clock) }, pause: { clock += $0 }
                )
                XCTAssertTrue(isInFront, "switch \(step)")
            }
        }
    }

    func testTheRouterGivesEveryCommandItsOwnWait() async {
        let channel = PatienceChannel()
        let router = ChannelRouter()
        await router.register(channel)
        for _ in 0..<2 { _ = await router.route(operation: "track.select") }
        let seen = await channel.seen
        XCTAssertEqual(seen, [Frontmost.seconds, Frontmost.seconds])
    }
}

private actor PatienceChannel: Channel {
    nonisolated let id: ChannelID = .accessibility
    private(set) var seen: [Double] = []

    func start() async throws {}
    func stop() async {}
    func healthCheck() async -> ChannelHealth { .healthy() }
    func execute(operation: String, params: [String: String]) async -> ChannelResult {
        seen.append(Frontmost.patience?.withLock { left in
            defer { left = 0 }
            return left
        } ?? -1)
        return .success("ok")
    }
}
