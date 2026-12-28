import XCTest
@testable import LogicProMCP

/// Delete and duplicate act on Logic's selection, so only the track list afterwards shows
/// which track they changed.
final class TrackListChangeTests: XCTestCase {
    private let before = ["Kick", "Snare", "Bass", "Vox"]

    func testDeletingTheRequestedTrackIsConfirmed() {
        XCTAssertEqual(TrackListChange.delete(1).outcome(before: before, after: ["Kick", "Bass", "Vox"]), .confirmed)
        XCTAssertEqual(TrackListChange.delete(1).outcome(before: before, after: before), .pending)
    }

    func testDeletingAnotherTrackNamesBoth() {
        guard case .other(let what) = TrackListChange.delete(1).outcome(before: before, after: ["Kick", "Snare", "Vox"]) else {
            return XCTFail("the count is right but Bass is gone, not Snare")
        }
        XCTAssertTrue(what.contains("'Bass' (track 2) instead of 'Snare' (track 1)"), what)
    }

    func testDeletingMoreThanOneTrackIsNotConfirmed() {
        guard case .other(let what) = TrackListChange.delete(1).outcome(before: before, after: ["Kick", "Vox"]) else {
            return XCTFail("two tracks are gone")
        }
        XCTAssertTrue(what.contains("gone: 'Snare', 'Bass'"), what)
    }

    func testNeighborsWithTheSameNameAreNotClaimedAsConfirmed() {
        let doubled = ["Kick", "Vox", "Vox"]
        XCTAssertEqual(TrackListChange.delete(1).outcome(before: doubled, after: ["Kick", "Vox"]), .sameName("Vox"))
    }

    func testDuplicateMustAppearBelowItsSource() {
        let duplicate = TrackListChange.duplicate(1)
        XCTAssertEqual(duplicate.outcome(before: before, after: ["Kick", "Snare", "Inst 1", "Bass", "Vox"]), .confirmed)
        guard case .other = duplicate.outcome(before: before, after: ["Kick", "Snare", "Bass", "Vox", "Vox"]) else {
            return XCTFail("Vox was duplicated, not Snare")
        }
        XCTAssertEqual(TrackListChange.duplicate(3).outcome(before: before, after: before + ["Inst 1"]), .confirmed)
    }

    func testADuplicateThatCouldComeFromTheNeighborIsNotConfirmed() {
        XCTAssertEqual(
            TrackListChange.duplicate(0).outcome(before: ["Kick", "Snare"], after: ["Kick", "Snare", "Snare"]),
            .sameName("Snare"), "duplicating Snare gives the same list"
        )
    }

    func testCreatingATrackLeavesTheOthersInPlace() {
        XCTAssertEqual(TrackListChange.create.outcome(before: before, after: before + ["Audio 1"]), .confirmed)
        XCTAssertEqual(TrackListChange.create.outcome(before: [], after: ["Audio 1"]), .confirmed)
        guard case .other = TrackListChange.create.outcome(before: before, after: ["Kick", "Snare", "Vox"]) else {
            return XCTFail("a track disappeared")
        }
    }
}
