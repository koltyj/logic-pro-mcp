import XCTest
@testable import LogicProMCP

final class CommandRoutingTests: XCTestCase {
    func testFixedTransportStatesCannotFallBackToToggleKeys() {
        for operation in ["play", "stop", "record"] {
            XCTAssertEqual(ChannelRouter.channelChain(for: "transport.\(operation)"), [.accessibility, .coreMIDI])
        }
        XCTAssertEqual(ChannelRouter.channelChain(for: "transport.pause"), [.coreMIDI])
    }

    func testPianoRollUsesItsOwnShortcut() {
        XCTAssertEqual(ChannelRouter.channelChain(for: "view.toggle_piano_roll"), [.cgEvent])
    }
}
