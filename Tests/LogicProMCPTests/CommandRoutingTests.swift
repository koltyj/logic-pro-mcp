import MCP
import XCTest
@testable import LogicProMCP

final class CommandRoutingTests: XCTestCase {
    /// MMC always reports that it sent the message and Logic ignores it by default, so it must
    /// not end the chain before Logic's own Play and Stop keys are tried.
    func testPlaybackFallsBackToTheKeyboardAndNeverToMMC() async {
        for command in ["play", "stop", "pause"] {
            let router = ChannelRouter()
            let midi = CapturingChannel(id: .coreMIDI, response: .unverified("MMC sent"))
            await router.register(CapturingChannel(id: .accessibility, response: .error("Control Bar hidden")))
            await router.register(midi)
            await router.register(CapturingChannel(id: .cgEvent, response: .success("key sent")))
            let result = await router.route(operation: "transport.\(command)")
            XCTAssertEqual(result.message, "key sent", command)
            let mmc = await midi.lastCall
            XCTAssertNil(mmc, "\(command) went to MMC")
        }
    }

    /// Undo and redo find their menu items by title, so in a Logic language without known
    /// titles they need the keyboard. "Nothing to undo" is an answer and must not reach it.
    func testUndoUsesTheKeyboardOnlyWhenTheMenuWasNotFound() async {
        for command in ["undo", "redo"] {
            for (menu, expected) in [
                (ChannelResult.error("Cannot find the Edit menu"), "key sent"),
                (.terminal("Nothing to \(command)"), "Nothing to \(command)"),
            ] {
                let router = ChannelRouter()
                await router.register(CapturingChannel(id: .accessibility, response: menu))
                await router.register(CapturingChannel(id: .cgEvent, response: .unverified("key sent")))
                let result = await router.route(operation: "edit.\(command)")
                XCTAssertEqual(result.message, expected)
            }
        }
    }

    /// With Record hidden, the server sent MMC and answered without an error while Logic stayed stopped.
    func testRecordNeverFallsBackToMMC() async {
        let router = ChannelRouter()
        let midi = CapturingChannel(id: .coreMIDI, response: .unverified("MMC sent"))
        await router.register(CapturingChannel(id: .accessibility, response: .error("Record is hidden")))
        await router.register(midi)
        let result = await router.route(operation: "transport.record")
        XCTAssertFalse(result.isSuccess)
        XCTAssertEqual(result.message, "Record is hidden")
        let call = await midi.lastCall
        XCTAssertNil(call)
    }

    /// Its fallback key, Y, opens Smart Controls in Logic 13.
    func testLibraryIsNeverToggledWithAKey() async {
        let router = ChannelRouter()
        let keys = CapturingChannel(id: .cgEvent, response: .unverified("key sent"))
        await router.register(CapturingChannel(id: .accessibility, response: .error("Control Bar hidden")))
        await router.register(keys)
        let result = await NavigateDispatcher.handle(
            command: "toggle_view", params: ["view": .string("library")], router: router, cache: StateCache()
        )
        XCTAssertTrue(result.isError == true)
        let sent = await keys.lastCall
        XCTAssertNil(sent)
    }

    /// quantize opened Go To Position and ignored its value; create_drummer sent a guessed shortcut.
    func testCommandsThatPressedTheWrongKeyAreGone() async {
        for (handle, command) in [(EditDispatcher.handle, "quantize"), (TrackDispatcher.handle, "create_drummer")] as
            [((String, [String: Value], ChannelRouter, StateCache) async -> CallTool.Result, String)] {
            let router = ChannelRouter()
            let channels = ChannelID.allCases.map { CapturingChannel(id: $0) }
            for channel in channels { await router.register(channel) }
            let result = await handle(command, ["value": .string("1/16")], router, StateCache())
            XCTAssertTrue(result.isError == true, command)
            for channel in channels {
                let call = await channel.lastCall
                XCTAssertNil(call, command)
            }
        }
    }

    func testPianoRollUsesItsOwnShortcut() {
        XCTAssertEqual(ChannelRouter.channelChain(for: "view.toggle_piano_roll"), [.cgEvent])
    }
}
