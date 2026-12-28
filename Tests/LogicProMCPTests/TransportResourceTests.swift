import XCTest
@testable import LogicProMCP
import MCP

final class TransportResourceTests: XCTestCase {
    func testColdCacheCannotReportTheDefaultTempoAsMeasured() async {
        do {
            _ = try await ResourceHandlers.read(uri: "logic://transport/state", cache: StateCache(), router: ChannelRouter())
            XCTFail("A cold transport read requires an observation from Logic")
        } catch {
            XCTAssertTrue(String(describing: error).contains("Transport has not been read from Logic"))
        }
    }
}
