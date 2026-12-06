import XCTest
@testable import LogicProMCP

final class DialogRoutingTests: XCTestCase {
    func testMarkerListCannotOpenBehindDialogButInspectionStillWorks() async {
        let router = ChannelRouter(dialogBlocker: { "Logic is asking whether to save" })
        await router.register(DialogChannel())
        let markers = await router.route(operation: "nav.get_markers")
        XCTAssertFalse(markers.isSuccess, "get_markers opens a window and must respect a pending dialog")
        XCTAssertEqual(markers.message, "Logic is asking whether to save")
        let state = await router.route(operation: "dialog.state")
        XCTAssertEqual(state.message, "Save changes?")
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
