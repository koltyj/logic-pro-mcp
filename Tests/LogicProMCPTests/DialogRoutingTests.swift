import XCTest
@testable import LogicProMCP

final class DialogRoutingTests: XCTestCase {
    func testMarkerListCannotOpenBehindDialogButInspectionStillWorks() async {
        let router = ChannelRouter(dialogBlocker: { .dialog("Logic is asking whether to save") })
        await router.register(DialogChannel())
        let markers = await router.route(operation: "nav.get_markers")
        XCTAssertFalse(markers.isSuccess, "get_markers opens a window and must respect a pending dialog")
        XCTAssertEqual(markers.message, "Logic is asking whether to save")
        let state = await router.route(operation: "dialog.state")
        XCTAssertEqual(state.message, "Save changes?")
    }

    /// Without Accessibility permission Logic's windows are unreadable, but MIDI still works.
    func testUnreadableWindowsBlockOnlyChannelsThatUseThem() async {
        let router = ChannelRouter(dialogBlocker: { .unreadable("Cannot inspect Logic's windows") })
        let keyboard = CapturingChannel(id: .cgEvent)
        await router.register(DialogChannel())
        await router.register(keyboard)
        await router.register(CapturingChannel(id: .coreMIDI, response: .unverified("MIDI sent")))

        let note = await router.route(operation: "midi.send_note")
        XCTAssertEqual(note.message, "MIDI sent")
        let rewind = await router.route(operation: "transport.rewind")
        XCTAssertEqual(rewind.message, "MIDI sent", "the MIDI fallback must stay reachable")
        let delete = await router.route(operation: "edit.delete")
        XCTAssertFalse(delete.isSuccess, "a keystroke could answer a dialog nobody can see")
        XCTAssertTrue(delete.message.contains("Cannot inspect Logic's windows"), delete.message)
        let keystroke = await keyboard.lastCall
        XCTAssertNil(keystroke)
    }

    /// MIDI never touches Logic's windows, and mmc_stop must work whatever is on screen.
    func testAnOpenDialogDoesNotBlockMIDI() async {
        for operation in ["midi.send_note", "midi.send_cc", "mmc.stop"] {
            let router = ChannelRouter(dialogBlocker: { .dialog("Save changes?") })
            await router.register(CapturingChannel(id: .coreMIDI, response: .unverified("MIDI sent")))
            let result = await router.route(operation: operation)
            XCTAssertEqual(result.message, "MIDI sent", operation)
        }
    }

    /// Skipped behind a dialog, the server kept thinking it had opened the color windows, and could
    /// later close one the user had opened.
    func testAnOpenDialogDoesNotKeepTheColorWindowsOpen() async {
        let router = ChannelRouter(dialogBlocker: { .dialog("Save changes?") })
        let channel = CapturingChannel(id: .accessibility)
        await router.register(channel)
        _ = await router.route(operation: "track.close_color_windows")
        let closed = await channel.lastCall
        XCTAssertNotNil(closed)
    }

    func testAnOpenDialogStillBlocksCommandsWithAMIDIFallback() async {
        let router = ChannelRouter(dialogBlocker: { .dialog("Save changes?") })
        let midi = CapturingChannel(id: .coreMIDI)
        await router.register(midi)
        let result = await router.route(operation: "transport.rewind")
        XCTAssertEqual(result.message, "Save changes?")
        let call = await midi.lastCall
        XCTAssertNil(call)
    }
}

private actor DialogChannel: Channel {
    let id: ChannelID = .accessibility
    func start() async throws {}
    func stop() async {}
    func healthCheck() async -> ChannelHealth { .healthy() }
    func execute(operation: String, params: [String: String]) async -> ChannelResult {
        .success(operation == "dialog.state" ? "Save changes?" : "Marker List opened")
    }
}
