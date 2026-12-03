import LogicProCatalog
import MCP
import XCTest
@testable import LogicProMCP

final class ToolCatalogTests: XCTestCase {
    typealias Handler = (String, [String: Value], ChannelRouter, StateCache) async -> CallTool.Result

    let handlers: [String: Handler] = [
        "logic_transport": TransportDispatcher.handle,
        "logic_tracks": TrackDispatcher.handle,
        "logic_mixer": MixerDispatcher.handle,
        "logic_midi": MIDIDispatcher.handle,
        "logic_edit": EditDispatcher.handle,
        "logic_navigate": NavigateDispatcher.handle,
        "logic_project": ProjectDispatcher.handle,
        "logic_system": SystemDispatcher.handle,
    ]

    /// The command enum each tool advertises must be exactly what its dispatcher handles,
    /// so an agent is never offered a command that can only fail.
    func testAdvertisedCommandsMatchTheDispatchers() async throws {
        for tool in LogicProTools.all where tool.name != "logic_organize" {
            let handle = try XCTUnwrap(handlers[tool.name], "no dispatcher for \(tool.name)")
            let advertised = try XCTUnwrap(
                tool.inputSchema.objectValue?["properties"]?.objectValue?["command"]?.objectValue?["enum"]?.arrayValue
            ).compactMap(\.stringValue)

            let result = await handle("not_a_command", [:], ChannelRouter(), StateCache())
            guard case .text(let text, _, _) = result.content.first,
                  let list = text.components(separatedBy: "Available: ").last else {
                return XCTFail("\(tool.name) did not list its commands")
            }
            let handled = list.components(separatedBy: ", ")
            XCTAssertEqual(Set(advertised), Set(handled), tool.name)
            XCTAssertEqual(advertised.count, Set(advertised).count, "\(tool.name) lists a command twice")
        }
    }

    func testEveryToolHasATitleAndAnnotations() {
        XCTAssertEqual(LogicProTools.all.count, 9)
        for tool in LogicProTools.all {
            XCTAssertNotNil(tool.title, tool.name)
            XCTAssertFalse(tool.annotations.isEmpty, tool.name)
        }
    }
}
