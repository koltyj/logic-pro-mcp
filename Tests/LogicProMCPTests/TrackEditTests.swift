import XCTest
@testable import LogicProMCP

/// Rules measured in Logic 13 for coloring and renaming tracks.
final class TrackEditTests: XCTestCase {
    // MARK: Colors

    private func step(_ name: String, _ second: Int) -> UndoLog.Step { [name, "Dec 28, 2026", "12:14:\(second)"] }
    private func color(_ second: Int) -> UndoLog.Step { step(UndoLog.colorStep, second) }

    /// What the server sees of a history: only the steps near the current one.
    private func log(_ steps: [UndoLog.Step], current: Int? = nil) -> UndoLog {
        let current = current ?? steps.count - 1
        let near = UndoLog.nearby(current, count: steps.count)
        return UndoLog(count: steps.count, current: current, steps: Dictionary(uniqueKeysWithValues: near.map { ($0, steps[$0]) }))
    }

    private func changed(_ before: UndoLog?, _ after: UndoLog?) -> Bool? {
        let change = before.flatMap { before in after.map { UndoLog.change(from: before, to: $0) } }
        return TrackColorResult(tracks: [3], color: 5, change: change).changed
    }

    func testAColorCountsWhenTheHistoryGainsItsStep() {
        let start = [step("Create Track", 1), step("Renaming", 2)]
        XCTAssertEqual(changed(log(start), log(start + [color(3)])), true)
        XCTAssertEqual(changed(log(start + [color(3)]), log(start + [color(3), color(4)])), true,
                       "the menu title reads the same after a second color")
        XCTAssertEqual(changed(log(start + [color(3)]), log(start + [color(3)])), false)
    }

    /// A freshly opened project has no history, and its first color was never confirmed.
    func testTheFirstColorOfAProjectCounts() {
        XCTAssertEqual(changed(.empty, log([color(1)])), true)
        XCTAssertNil(changed(.empty, log((1...9).map(color))), "a list that was still loading is not nine new steps")
    }

    /// Any difference used to count as proof.
    func testAnotherEditIsNotProofOfAColor() {
        let start = [step("Create Track", 1), color(2), color(3)]
        XCTAssertNil(changed(log(start), log(start + [step("Renaming", 4)])))
        XCTAssertNil(changed(log(start), log(start + [color(4), step("Renaming", 5)])), "the color is not the current step")
        XCTAssertNil(changed(log(start), log(start, current: 1)), "an undo that lands on an older color")
        XCTAssertNil(changed(log(start, current: 1), log(start, current: 2)), "a redo of an older color")
        XCTAssertEqual(changed(log(start, current: 1), log([start[0], start[1], color(9)])), true, "a new color after an undo")
        XCTAssertEqual(changed(log(start), log(start + [step("Renaming", 4), color(5)])), true)
    }

    /// Recorded: with the Tracks area active, an open palette colored the selected regions instead.
    func testARegionColorIsNotATrackColor() {
        let start = [step("Create Track", 1), color(2)]
        let regions = step("Change Region Color", 3)
        XCTAssertNil(changed(log(start), log(start + [regions])))
        guard case .recordedForRegions = UndoLog.change(from: log(start), to: log(start + [regions])) else {
            return XCTFail("the server has to say that regions changed")
        }
        XCTAssertNil(changed(log(start), log(start + [color(3), regions])))
    }

    func testAColorNeedsProofThatNoRegionIsSelected() {
        func state(_ regions: [Bool?]) -> String { "\(RegionSelection(regions: regions))" }
        XCTAssertEqual(state([]), "none")
        XCTAssertEqual(state([false, false]), "none")
        XCTAssertEqual(state([false, true]), "some")
        XCTAssertEqual(state([nil, true]), "some")
        XCTAssertEqual(state([false, nil]), "unknown", "a region Logic did not answer for may be selected")
    }

    /// Logic keeps 100 steps and drops the oldest, so a full list does not get longer.
    func testAColorCountsWhenTheHistoryIsFull() {
        let full = (0..<100).map { step($0 % 3 == 0 ? UndoLog.colorStep : "Renaming", $0) }
        XCTAssertEqual(changed(log(full), log(full.dropFirst() + [color(200)])), true)
        XCTAssertNil(changed(log(full), log(full.dropFirst() + [step("Renaming", 200)])))
        XCTAssertNil(changed(log(full), log((300..<400).map(color))), "another list, not this one moved up")
    }

    func testAColorIsNotConfirmedWithoutAHistory() {
        XCTAssertNil(changed(nil, log([color(1)])))
        XCTAssertNil(changed(log([color(1)]), nil))
        let blocked = TrackColorResult(tracks: [3], color: 5, change: .nothing, repeatBlocked: true)
        XCTAssertNil(blocked.changed)
        XCTAssertEqual(blocked.note?.contains("another window"), true)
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
