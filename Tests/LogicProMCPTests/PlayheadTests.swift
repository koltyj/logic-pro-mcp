import XCTest
@testable import LogicProMCP

/// Logic 13's compact display shows only bar and beat. Division and tick used to be filled in as 1.
final class PlayheadTests: XCTestCase {
    func testOnlyShownPartsOfThePositionAreReported() {
        XCTAssertEqual(Playhead.text(bar: 3, beat: 2, division: nil, tick: nil), "3.2")
        XCTAssertEqual(Playhead.text(bar: 3, beat: 2, division: 4, tick: 121), "3.2.4.121")
        XCTAssertNil(Playhead.text(bar: 3, beat: nil, division: nil, tick: nil))
    }

    func testAPositionLogicHidesIsNotClaimed() {
        let full = Playhead.result(requested: [3, 1, 1, 1], shown: ["bar", "beat", "division", "tick"])
        guard case .success(let exact) = full else { return XCTFail("every part was confirmed") }
        XCTAssertTrue(exact.contains("3.1.1.1"))
        let compact = Playhead.result(requested: [3, 1, 1, 1], shown: ["bar", "beat"])
        guard case .unverified(let message) = compact else { return XCTFail("division and tick were never seen") }
        XCTAssertFalse(message.contains("3.1.1.1"), message)
        XCTAssertTrue(message.contains("division and tick"), message)
    }

    func testAnUnreadPositionIsLeftOutOfTheResource() throws {
        let json = String(decoding: try JSONEncoder().encode(TransportState()), as: UTF8.self)
        XCTAssertFalse(json.contains("osition"), json)
    }
}
