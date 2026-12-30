import ApplicationServices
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

    /// Lanes 1... with the given regions, read the way the server reads Logic.
    private func scan(_ lanes: [[RegionSelection.Item]], reads: inout Int) -> RegionSelection {
        var count = 0
        let result = RegionSelection.scan(contents: [Int](), children: { path -> [[Int]]? in
            path.isEmpty ? lanes.indices.map { [$0] } : lanes[path[0]].indices.map { path + [$0] }
        }, item: { path in
            count += 1
            return lanes[path[0]][path[1]]
        })
        reads = count
        return result
    }

    func testAColorNeedsProofThatNoRegionIsSelected() {
        let off = RegionSelection.Item.region(isSelected: false), on = RegionSelection.Item.region(isSelected: true)
        var reads = 0
        XCTAssertEqual(scan([], reads: &reads), .none)
        XCTAssertEqual(scan([[off, .other], [], [off]], reads: &reads), .none)
        XCTAssertEqual(reads, 3)
        XCTAssertEqual(scan([[off], [on, off, off], [off]], reads: &reads), .some)
        XCTAssertEqual(reads, 2, "one selected region is enough")
        XCTAssertEqual(scan([[off], [.unread, off], [on]], reads: &reads), .unknown)
        XCTAssertEqual(reads, 2, "nothing after an unread region can rule it out")
        XCTAssertEqual(RegionSelection.scan(contents: 0, children: { _ -> [Int]? in nil }, item: { _ in off }), .unknown)
    }

    /// With Logic stuck, each read takes 2 seconds to fail, and a session can have thousands of regions.
    func testAStalledRegionReadGivesUpAndDoesNotCountAsNoneSelected() {
        var clock = Date(timeIntervalSince1970: 0), asked = 0
        func read(taking seconds: Double, answer: AXError) -> RegionSelection {
            clock = Date(timeIntervalSince1970: 0)
            asked = 0
            return RegionSelection.limited(seconds: 2, now: { clock }) {
                RegionSelection.scan(contents: 0, children: { $0 == 0 ? Array(1...100) : $0 <= 100 ? Array(1000...1099) : [] }, item: { _ in
                    let result = AXReadBudget.call {
                        asked += 1
                        clock += seconds
                        return answer
                    }
                    return result == .success ? .region(isSelected: false) : .unread
                })
            }
        }
        XCTAssertEqual(read(taking: 2, answer: .cannotComplete), .unknown)
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(read(taking: 0.01, answer: .success), .unknown, "10,000 slow answers do not fit in the limit")
        XCTAssertLessThanOrEqual(asked, 201)
        XCTAssertEqual(read(taking: 0.0001, answer: .success), .none)
        XCTAssertEqual(asked, 10_000)
    }

    /// The palette belongs to whichever project is in front when the click arrives.
    func testAProjectSwitchDuringTheLastChecksStopsTheClick() {
        func click(switchDuring: String?, regions: RegionSelection = .none, onTop: Bool = true) -> (refusal: ColorClick.Refusal?, clicked: Bool) {
            var isOriginal = true, clicked = false
            func step(_ name: String) { if switchDuring == name { isOriginal = false } }
            let refusal = ColorClick.run(
                regions: { step("regions"); return regions },
                isOriginalProject: { isOriginal },
                isPaletteOnTop: { onTop },
                click: { clicked = true; return true }
            )
            return (refusal, clicked)
        }
        XCTAssertNil(click(switchDuring: nil).refusal)
        XCTAssertTrue(click(switchDuring: nil).clicked)
        let switched = click(switchDuring: "regions")
        XCTAssertEqual(switched.refusal, .projectChanged)
        XCTAssertFalse(switched.clicked)
        for (result, expected) in [(click(switchDuring: nil, regions: .some), ColorClick.Refusal.regionsSelected),
                                   (click(switchDuring: nil, regions: .unknown), .regionsUnknown),
                                   (click(switchDuring: nil, onTop: false), .paletteCovered)] {
            XCTAssertEqual(result.refusal, expected)
            XCTAssertFalse(result.clicked)
        }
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

    private func rename(names: [String?], attempts: [TrackRename.Attempt] = Array(repeating: .typed, count: 5)) async -> (failure: String?, typed: Int) {
        var names = names, typed = 0
        let failure = await TrackRename.run(track: 4, from: "Old", to: "New") {
            typed += 1
            return attempts[typed - 1]
        } readName: {
            names.removeFirst()
        }
        return (failure, typed)
    }

    /// Another app came forward during both attempts, and the new stack kept the name 'Sub 7'.
    func testARenameSurvivesMoreThanOneInterruption() async {
        let result = await rename(names: ["Old", "Old", "Old", "New"])
        XCTAssertNil(result.failure)
        XCTAssertEqual(result.typed, 4)
    }

    func testARenameIsRepeatedOnlyWhileTheOldNameShows() async {
        let first = await rename(names: ["New"])
        XCTAssertNil(first.failure)
        XCTAssertEqual(first.typed, 1)
        let second = await rename(names: ["Old", "New"])
        XCTAssertNil(second.failure)
        XCTAssertEqual(second.typed, 2)
        let never = await rename(names: Array(repeating: "Old", count: 5))
        XCTAssertEqual(never.failure, "Logic kept the old name 'Old' for track 4")
        XCTAssertEqual(never.typed, 5)
        let other = await rename(names: ["Someone else's"])
        XCTAssertEqual(other.typed, 1, "a name that changed some other way is not typed over")
        XCTAssertNotNil(other.failure)
    }

    /// A cancelled rename said "Logic kept the old name", as if Logic had refused it.
    func testACancelledRenameSaysSoAndWhichNameTheTrackHas() async {
        func cancelled(_ attempt: TrackRename.Attempt, name: String?) async -> (failure: String?, typed: Int) {
            await Task {
                var typed = 0
                let failure = await TrackRename.run(track: 4, from: "Old", to: "New") {
                    typed += 1
                    withUnsafeCurrentTask { $0?.cancel() }
                    return attempt
                } readName: { name }
                return (failure, typed)
            }.value
        }
        for attempt in [TrackRename.Attempt.typed, .refused("Could not bring Logic Pro to the front")] {
            let kept = await cancelled(attempt, name: "Old")
            XCTAssertEqual(kept.failure, "Cancelled. Track 4 still has its old name 'Old'.")
            XCTAssertEqual(kept.typed, 1)
        }
        let unread = await cancelled(.typed, name: nil)
        XCTAssertEqual(unread.failure?.hasPrefix("Cancelled. Could not read track 4"), true, unread.failure ?? "nil")
        let renamed = await cancelled(.typed, name: "New")
        XCTAssertNil(renamed.failure, "Logic took the name before the cancel")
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
