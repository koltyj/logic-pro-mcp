import XCTest
@testable import LogicProMCP

final class ProjectIdentityTests: XCTestCase {
    private func url(_ name: String) -> URL { URL(fileURLWithPath: "/Music/\(name).logicx") }

    func testAnotherProjectsMarkerListIsNeverOurs() throws {
        let song = try XCTUnwrap(ProjectIdentity(title: "Song - Tracks", document: url("Song")))
        for title in ["Song 2 - Marker List", "Song - Old - Marker List", "Marker List", nil] {
            XCTAssertFalse(song.owns(title: title, document: nil, noOtherProject: false), title ?? "no title")
        }
        XCTAssertFalse(
            song.owns(title: "Song - Marker List", document: URL(fileURLWithPath: "/Old/Song.logicx"), noOtherProject: true),
            "a project with the same name in another folder"
        )
    }

    func testOurMarkerListIsFoundByDocumentTitleOrBecauseNothingElseIsOpen() throws {
        let song = try XCTUnwrap(ProjectIdentity(title: "Song - Tracks", document: url("Song")))
        XCTAssertTrue(song.owns(title: "x", document: url("Song"), noOtherProject: false))
        XCTAssertTrue(song.owns(title: "Song - Marker List", document: nil, noOtherProject: false))
        XCTAssertTrue(song.owns(title: "Song - 標記列表", document: nil, noOtherProject: false), "localized view name")
        XCTAssertTrue(song.owns(title: "Marker List", document: nil, noOtherProject: true))
    }

    func testAnUnidentifiableProjectIsRefused() {
        XCTAssertNil(ProjectIdentity(title: "Marker List", document: nil))
        XCTAssertNil(ProjectIdentity(title: nil, document: nil))
        XCTAssertEqual(ProjectIdentity(title: "My - Song - Tracks", document: nil)?.name, "My - Song")
    }
}
