import XCTest
@testable import LogicProMCP

/// Reported in PR #55: with the Browser open, one depth-first search for the track list read
/// thousands of elements, outlasted the poll and kept Logic at 100% CPU.
final class PaneSearchTests: XCTestCase {
    private struct Element {
        let name: String
        var children: [Element] = []
    }

    private func browser(rows: Int) -> Element {
        Element(name: "Browser", children: (0..<rows).map { row in
            Element(name: "Row", children: [Element(name: "Cell \(row)")])
        })
    }

    private let tracks = Element(name: "Tracks", children: [
        Element(name: "Split", children: [Element(name: "Scroll", children: [Element(name: "Tracks header")])]),
    ])

    private func search(_ panes: [Element], for name: String) -> (found: Bool, reads: Int) {
        var reads = 0
        let hit = PaneSearch.first(in: panes, children: { $0.children }) {
            reads += 1
            return $0.name == name
        }
        return (hit != nil, reads)
    }

    func testAnOpenBrowserDoesNotStopTheTrackListFromBeingFoundInBoundedTime() {
        let result = search([Element(name: "Control Bar"), browser(rows: 5_000), tracks], for: "Tracks header")
        XCTAssertTrue(result.found)
        XCTAssertLessThan(result.reads, 250)
    }

    func testAMissingTrackListGivesUpInsteadOfReadingTheWholeBrowser() {
        let result = search([browser(rows: 5_000), tracks], for: "Mixer")
        XCTAssertFalse(result.found)
        XCTAssertLessThan(result.reads, 250)
    }
}
