import XCTest
@testable import LogicProMCP

final class CommandRoutingTests: XCTestCase {
    func testTransportWorksWithoutRoutingPlaybackThroughMMC() {
        XCTAssertEqual(ChannelRouter.channelChain(for: "transport.play"), [.accessibility, .cgEvent])
        XCTAssertEqual(ChannelRouter.channelChain(for: "transport.stop"), [.cgEvent])
        XCTAssertEqual(ChannelRouter.channelChain(for: "transport.pause"), [.cgEvent])
        XCTAssertEqual(ChannelRouter.channelChain(for: "transport.record"), [.accessibility, .coreMIDI])
    }

    func testPianoRollUsesItsOwnShortcut() {
        XCTAssertEqual(ChannelRouter.channelChain(for: "view.toggle_piano_roll"), [.cgEvent])
    }
}
