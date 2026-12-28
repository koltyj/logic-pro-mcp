import ApplicationServices
import XCTest
@testable import LogicProMCP

/// Reported in PR #55: with the Browser open, one depth-first search for the track list read
/// thousands of elements, outlasted the poll and kept Logic at 100% CPU.
final class TrackListSearchTests: XCTestCase {
    private struct Element {
        var role = kAXGroupRole as String
        var name: String?
        var identifier: String?
        var children: [Element] = []
    }

    private func browser(rows: Int) -> Element {
        let list = Element(role: kAXOutlineRole, name: "Loops", children: (0..<rows).map { row in
            Element(role: kAXRowRole, children: [Element(role: kAXCellRole, name: "Loop \(row)")])
        })
        return Element(name: "Browser", children: [Element(role: kAXScrollAreaRole, children: [list])])
    }

    private let header = Element(name: "Tracks header", children: [Element(name: "Track 1")])

    private func tracks(_ contents: [Element], name: String = "Tracks") -> Element {
        Element(name: name, children: [Element(role: kAXSplitGroupRole, children: [
            Element(role: kAXScrollAreaRole, children: contents),
        ])])
    }

    private func search(_ panes: [Element]) -> (found: String?, reads: Int) {
        var reads = 0
        let search = TrackListSearch<Element>(
            children: { $0.children },
            role: { reads += 1; return $0.role },
            description: { $0.name }, identifier: { $0.identifier }
        )
        return (search.find(in: panes)?.name, reads)
    }

    func testAnOpenBrowserDoesNotSlowTheSearch() {
        let result = search([Element(name: "Control Bar"), browser(rows: 5_000), tracks([header])])
        XCTAssertEqual(result.found, "Tracks header")
        XCTAssertLessThan(result.reads, 20)
    }

    func testWideNeighborsDoNotHideTheHeader() {
        let regions = Element(name: "Regions", children: (0..<200).map { Element(name: "Region \($0)") })
        let ruler = Element(name: "Ruler", children: (0..<200).map { Element(name: "Bar \($0)") })
        let nested = Element(name: "Header area", children: [header])
        let result = search([tracks([regions, ruler, nested])])
        XCTAssertEqual(result.found, "Tracks header")
        XCTAssertLessThan(result.reads, 20)
    }

    /// The Browser's rows used to be reported as tracks, and track commands act on those rows.
    func testAnOutlineOutsideTheTracksPaneIsNeverTheTrackList() {
        XCTAssertNil(search([browser(rows: 20)]).found)
        XCTAssertNil(search([browser(rows: 20), tracks([], name: "Spuren")]).found)
    }

    func testAnOlderLogicsOutlineInTheTracksPaneStillCounts() {
        let outline = Element(role: kAXOutlineRole, name: "Track outline")
        XCTAssertEqual(search([browser(rows: 20), tracks([outline])]).found, "Track outline")
    }

    func testTheHeaderIsFoundInAPaneWithAnUnknownName() {
        XCTAssertEqual(search([browser(rows: 5_000), tracks([header], name: "Main")]).found, "Tracks header")
    }

    func testAMissingTrackListGivesUpEarlyAndSearchesNoPaneTwice() {
        let crowded = Element(name: "Inspector", children: (0..<50).map { _ in
            Element(children: (0..<50).map { _ in Element() })
        })
        let result = search([crowded, tracks([])])
        XCTAssertNil(result.found)
        XCTAssertLessThanOrEqual(result.reads, 203)
    }
}
