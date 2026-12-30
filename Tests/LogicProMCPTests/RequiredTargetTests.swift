import MCP
import XCTest
@testable import LogicProMCP

/// A request that lost its target used to act on track 0, bar 1, the Mixer or note 60.
final class RequiredTargetTests: XCTestCase {
    typealias Handler = (String, [String: Value], ChannelRouter, StateCache) async -> CallTool.Result

    private func run(_ handle: Handler, _ command: String, _ params: [String: Value]) async -> (isError: Bool, reached: String?, params: [String: String]?) {
        let router = ChannelRouter()
        let channels = ChannelID.allCases.map { CapturingChannel(id: $0) }
        for channel in channels { await router.register(channel) }
        let result = await handle(command, params, router, StateCache())
        for channel in channels {
            if let call = await channel.lastCall { return (result.isError == true, call.operation, call.params) }
        }
        return (result.isError == true, nil, nil)
    }

    func testAMissingTargetIsAnErrorAndReachesNoChannel() async {
        let cases: [(Handler, String, [String: Value])] = [
            (TrackDispatcher.handle, "mute", ["enabled": .bool(true)]),
            (TrackDispatcher.handle, "solo", ["enabled": .bool(true)]),
            (TrackDispatcher.handle, "arm", ["enabled": .bool(true)]),
            (TrackDispatcher.handle, "rename", ["name": .string("Kick")]),
            (TrackDispatcher.handle, "rename", ["index": .int(1)]),
            (TrackDispatcher.handle, "delete", [:]),
            (TrackDispatcher.handle, "duplicate", [:]),
            (TrackDispatcher.handle, "mute", ["index": .int(-1)]),
            (TransportDispatcher.handle, "goto_position", [:]),
            (NavigateDispatcher.handle, "toggle_view", [:]),
            (MIDIDispatcher.handle, "send_note", [:]),
            (MIDIDispatcher.handle, "send_cc", ["value": .int(1)]),
            (MIDIDispatcher.handle, "send_cc", ["controller": .int(1)]),
            (MIDIDispatcher.handle, "send_program_change", [:]),
            (MIDIDispatcher.handle, "send_pitch_bend", [:]),
            (MIDIDispatcher.handle, "send_aftertouch", [:]),
            (MIDIDispatcher.handle, "mmc_locate", [:]),
        ]
        for (handle, command, params) in cases {
            let result = await run(handle, command, params)
            XCTAssertTrue(result.isError, "\(command) \(params)")
            XCTAssertNil(result.reached, "\(command) \(params) reached Logic")
        }
    }

    func testCompleteRequestsStillReachLogic() async {
        let mute = await run(TrackDispatcher.handle, "mute", ["index": .int(3), "enabled": .bool(false)])
        XCTAssertEqual(mute.params, ["index": "3", "muted": "false"])
        let solo = await run(TrackDispatcher.handle, "solo", ["index": .int(2)])
        XCTAssertEqual(solo.params, ["index": "2", "soloed": "true"])
        let delete = await run(TrackDispatcher.handle, "delete", ["index": .int(0)])
        XCTAssertEqual(delete.params, ["index": "0"])
        let note = await run(MIDIDispatcher.handle, "send_note", ["note": .int(64)])
        XCTAssertEqual(note.params?["note"], "64")
    }

    func testAnUnusableEnabledValueIsNotReadAsTrue() async {
        let result = await run(TrackDispatcher.handle, "mute", ["index": .int(3), "enabled": .string("false")])
        XCTAssertTrue(result.isError)
        XCTAssertNil(result.reached, "\"false\" muted the track")
    }
}
