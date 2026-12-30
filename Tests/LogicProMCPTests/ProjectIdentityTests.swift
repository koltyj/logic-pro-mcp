import XCTest
@testable import LogicProMCP

final class ProjectIdentityTests: XCTestCase {
    private func url(_ name: String) -> URL { URL(fileURLWithPath: "/Music/\(name).logicx") }

    private func song() throws -> ProjectIdentity {
        try XCTUnwrap(ProjectIdentity(title: "Song - Tracks", document: url("Song")))
    }

    func testAnotherProjectsMarkerListIsNeverOurs() throws {
        for title in ["Song 2 - Marker List", "Song - Old - Marker List", "Marker List", nil] {
            XCTAssertFalse(try song().owns(title: title, document: nil, otherDocuments: [url("Other")]), title ?? "no title")
        }
        XCTAssertFalse(
            try song().owns(title: "Song - Marker List", document: URL(fileURLWithPath: "/Old/Song.logicx"), otherDocuments: []),
            "a project with the same name in another folder"
        )
    }

    func testATitleIsNotEnoughWhenAnotherOpenProjectHasTheSameName() throws {
        let twin = URL(fileURLWithPath: "/Old/Song.logicx")
        XCTAssertFalse(try song().owns(title: "Song - Marker List", document: nil, otherDocuments: [url("Song"), twin]))
        XCTAssertTrue(try song().owns(title: "Song - Marker List", document: url("Song"), otherDocuments: [url("Song"), twin]))
    }

    func testOurMarkerListIsFoundByDocumentTitleOrBecauseNothingElseIsOpen() throws {
        let open = [url("Song"), url("Other")]
        XCTAssertTrue(try song().owns(title: "x", document: url("Song"), otherDocuments: open))
        XCTAssertTrue(try song().owns(title: "Song - Marker List", document: nil, otherDocuments: open))
        XCTAssertTrue(try song().owns(title: "Song - 標記列表", document: nil, otherDocuments: open), "localized view name")
        XCTAssertTrue(try song().owns(title: "Marker List", document: nil, otherDocuments: [url("Song")]))
        XCTAssertFalse(try song().owns(title: "Marker List", document: nil, otherDocuments: [url("Song"), nil]))
    }

    func testAnUnidentifiableProjectIsRefused() {
        XCTAssertNil(ProjectIdentity(title: "Marker List", document: nil))
        XCTAssertNil(ProjectIdentity(title: nil, document: nil))
        XCTAssertEqual(ProjectIdentity(title: "My - Song - Tracks", document: nil)?.name, "My - Song")
    }
}
