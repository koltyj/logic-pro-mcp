import XCTest
@testable import LogicProMCP

/// Rules measured in Logic 13 for coloring and renaming tracks.
final class TrackEditTests: XCTestCase {
    private func log(_ rows: [String], count: Int = 100, current: [Int] = [99]) -> UndoLog {
        UndoLog(count: count, current: current, lastRows: rows)
    }

    // MARK: Colors

    /// A second color leaves the menu title "Undo Change Track Color" as it was, so only a new row counts.
    func testAColorCountsOnlyWhenTheHistoryGainsARow() {
        let first = log(["98|Renaming|11:52:29", "99|Change Track Color|12:13:20"], count: 99, current: [98])
        let second = log(["99|Change Track Color|12:13:20", "100|Change Track Color|12:13:39"], count: 100)
        XCTAssertEqual(TrackColorResult(tracks: [3], color: 5, before: first, after: second).changed, true)
        let same = TrackColorResult(tracks: [3], color: 5, before: first, after: first)
        XCTAssertEqual(same.changed, false)
        XCTAssertEqual(same.note?.contains("already"), true)
    }

    /// Logic keeps 100 rows and drops the oldest, so a full list does not get longer.
    func testAColorIsSeenWhenTheHistoryIsFull() {
        let before = log(["99|Change Track Color|12:13:39", "100|Change Track Color|12:13:47"])
        let after = log(["99|Change Track Color|12:13:47", "100|Change Track Color|12:14:10"])
        XCTAssertEqual(TrackColorResult(tracks: [3], color: 5, before: before, after: after).changed, true)
    }

    func testAColorIsNotConfirmedWithoutAHistory() {
        let rows = log(["1|Create Track|10:14:23"], count: 1, current: [0])
        for (before, after) in [(nil, rows), (rows, nil), (nil, nil)] as [(UndoLog?, UndoLog?)] {
            let result = TrackColorResult(tracks: [3], color: 5, before: before, after: after)
            XCTAssertNil(result.changed)
            XCTAssertEqual(result.note?.contains("not confirmed"), true)
        }
    }

    // MARK: Renames

    private let row = CGRect(x: 759, y: 200, width: 325, height: 65)

    func testOnlyTheEditorOverTheTrackIsTypedInto() {
        func isEditor(inList: Bool, _ value: String?, y: CGFloat) -> Bool {
            TrackRename.isEditor(.init(isInTrackList: inList, value: value, frame: CGRect(x: 854, y: y, width: 218, height: 20)),
                                 forRowAt: row, named: "Kick Out.aif")
        }
        XCTAssertTrue(isEditor(inList: true, "Kick Out.aif", y: 209))
        XCTAssertFalse(isEditor(inList: false, "Stereo Out", y: 2363), "the output track's name field had focus")
        XCTAssertFalse(isEditor(inList: false, "Kick Out.aif", y: 209), "a row's own name field ignores typing")
        XCTAssertFalse(isEditor(inList: true, "Kick In 01", y: 209), "the editor of the rename before")
        XCTAssertFalse(isEditor(inList: true, "Kick Out.aif", y: 274), "another track with the same name")
        XCTAssertFalse(isEditor(inList: true, nil, y: 209), "the editor is still opening")
    }

    private func rename(names: [String?], attempts: [TrackRename.Attempt] = [.typed, .typed]) async -> (failure: String?, typed: Int) {
        var names = names, typed = 0
        let failure = await TrackRename.run(track: 4, from: "Old", to: "New") {
            typed += 1
            return attempts[typed - 1]
        } readName: {
            names.removeFirst()
        }
        return (failure, typed)
    }

    func testARenameIsRepeatedOnceAndOnlyWhileTheOldNameShows() async {
        let first = await rename(names: ["New"])
        XCTAssertNil(first.failure)
        XCTAssertEqual(first.typed, 1)
        let second = await rename(names: ["Old", "New"])
        XCTAssertNil(second.failure)
        XCTAssertEqual(second.typed, 2)
        let never = await rename(names: ["Old", "Old"])
        XCTAssertEqual(never.failure, "Logic kept the old name 'Old' for track 4")
        XCTAssertEqual(never.typed, 2)
        let other = await rename(names: ["Someone else's"])
        XCTAssertEqual(other.typed, 1, "a name that changed some other way is not typed over")
        XCTAssertNotNil(other.failure)
    }

    func testARenameSaysWhenTheOutcomeIsUnknown() async {
        let unread = await rename(names: [nil])
        XCTAssertEqual(unread.failure?.contains("may have been renamed"), true)
        let refused = await rename(names: [], attempts: [.refused("The project changed.")])
        XCTAssertEqual(refused.failure, "The project changed.")
    }

    // MARK: Menus

    /// The Track menu kept "Rename 2 Tracks" after one track was selected, so "Rename Track" was missing.
    func testAMenuIsOpenedOnceWhenItsItemIsMissingOrDisabled() {
        for stale in [nil, "disabled"] as [String?] {
            var opened = 0
            let found = MenuLookup<String>.find({ opened == 0 ? stale : "enabled" }, isEnabled: { $0 == "enabled" }) { opened += 1 }
            guard case .ready = found else { return XCTFail("\(found)") }
            XCTAssertEqual(opened, 1)
        }
        var opened = 0
        _ = MenuLookup<String>.find({ "enabled" }, isEnabled: { _ in true }) { opened += 1 }
        XCTAssertEqual(opened, 0)
        guard case .disabled = MenuLookup<String>.find({ "off" }, isEnabled: { _ in false }, refresh: {}),
              case .missing = MenuLookup<String>.find({ nil }, isEnabled: { _ in true }, refresh: {}) else { return XCTFail("wrong reason") }
    }
}
