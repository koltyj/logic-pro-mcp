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

    func testPianoRollUsesItsOwnShortcut() {
        XCTAssertEqual(ChannelRouter.channelChain(for: "view.toggle_piano_roll"), [.cgEvent])
    }
}
