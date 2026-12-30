import ApplicationServices
import XCTest
@testable import LogicProMCP

/// Logic 13's compact display shows only bar and beat. Division and tick used to be filled in as 1.
final class PlayheadTests: XCTestCase {
    func testOnlyShownPartsOfThePositionAreReported() {
        XCTAssertEqual(Playhead.text([.value(3), .value(2), .absent, .absent]), "3.2")
        XCTAssertEqual(Playhead.text([.value(3), .value(2), .value(4), .value(121)]), "3.2.4.121")
        XCTAssertNil(Playhead.text([.value(3), .absent, .absent, .absent]))
    }

    private func bar(_ sliders: [(String, NSNumber?)]) -> AXSnapshot {
        let element = AXUIElementCreateSystemWide()
        var bar = AXSnapshot(element: element)
        bar.children = sliders.map { name, value in
            var slider = AXSnapshot(element: element)
            (slider.role, slider.description, slider.value) = (kAXSliderRole, name, value)
            return slider
        }
        return bar
    }

    /// A slider that is there but gave no value is a failed read, not the compact display.
    func testAnUnreadablePartHidesThePositionInsteadOfShorteningIt() {
        let read = { AXValueExtractors.extractTransportState(from: self.bar($0)).position }
        XCTAssertEqual(read([("bar", 3), ("beat", 2)]), "3.2")
        XCTAssertEqual(read([("bar", 3), ("beat", 2), ("division", 1), ("tick", 1)]), "3.2.1.1")
        XCTAssertNil(read([("bar", 3), ("beat", 2), ("division", nil), ("tick", 1)]))
        XCTAssertNil(read([("bar", 3), ("beat", nil)]))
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
