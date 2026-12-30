import ApplicationServices
import XCTest
@testable import LogicProMCP

/// Values measured in Logic 13 track headers and mixer strips. A control Logic does not show, or
/// does not answer for, must be left out: "unmuted" and "0.0 dB" are claims about the session.
final class TrackReadingTests: XCTestCase {
    private func control(_ role: String, _ description: String?, _ value: Any? = nil, words: String? = nil) -> AXSnapshot {
        var control = AXSnapshot(element: AXUIElementCreateSystemWide())
        control.role = role
        control.description = description
        control.value = value.map { $0 as AnyObject }
        control.valueDescription = words
        return control
    }

    private func header(_ controls: [AXSnapshot]) -> AXSnapshot {
        var header = control(kAXLayoutItemRole, "Track 8 “Audio 3”")
        header.children = controls
        return header
    }

    private func name(_ text: String) -> AXSnapshot { control(kAXTextFieldRole, text, 0) }

    func testAHeaderReportsWhatItShows() throws {
        let track = try XCTUnwrap(AXValueExtractors.extractTrackState(from: header([
            name("Audio 3"), control(kAXCheckBoxRole, "Mute", 1), control(kAXCheckBoxRole, "Solo", 0),
            control(kAXSliderRole, "Volume", 172, words: "-0.1 dB"), control(kAXSliderRole, "", 65, words: "1 Pan"),
        ]), index: 7))
        XCTAssertEqual(track.name, "Audio 3")
        XCTAssertEqual(track.number, 8)
        XCTAssertEqual(track.isMuted, true)
        XCTAssertEqual(track.isSoloed, false)
        XCTAssertEqual(track.volumeDb, "-0.1 dB")
        XCTAssertEqual(try XCTUnwrap(track.pan), 1.0 / 63.0, accuracy: 1e-9)
        XCTAssertNil(track.isArmed, "this header has no Record Enable button")
    }

    func testAMuteThatOnlyComesFromAnotherTracksSoloIsOff() throws {
        let track = AXValueExtractors.extractTrackState(from: header([name("Bass"), control(kAXCheckBoxRole, "Mute", -1)]), index: 0)
        XCTAssertEqual(track?.isMuted, false)
    }

    func testUnreadableControlsAreNotReportedAsOffOrZero() throws {
        let track = try XCTUnwrap(AXValueExtractors.extractTrackState(from: header([
            name("Bass"), control(kAXCheckBoxRole, "Mute"), control(kAXCheckBoxRole, "Solo", "?"),
            control(kAXSliderRole, "Volume"),
        ]), index: 0))
        XCTAssertNil(track.isMuted)
        XCTAssertNil(track.isSoloed)
        XCTAssertNil(track.volumeDb)
        XCTAssertNil(track.pan)
    }

    func testAnUnreadSelectionIsNotReportedAsUnselected() throws {
        func selected(_ focus: Any?, _ row: Bool?) throws -> Bool? {
            var row_ = header([name("Bass"), control(kAXRadioButtonRole, "Has Focus", focus)])
            row_.isSelected = row
            return try XCTUnwrap(AXValueExtractors.extractTrackState(from: row_, index: 0)).isSelected
        }
        XCTAssertNil(try selected(nil, nil))
        XCTAssertEqual(try selected(0, nil), false)
        XCTAssertEqual(try selected(1, nil), true)
        XCTAssertEqual(try selected(nil, true), true)
    }

    func testATrackWithoutAReadableNameIsNotATrack() {
        var row = header([control(kAXCheckBoxRole, "Mute", 0)])
        row.description = nil
        XCTAssertNil(AXValueExtractors.extractTrackState(from: row, index: 0))
        XCTAssertNil(AXValueExtractors.extractTrackState(from: header([]), index: 0), "a row without controls was not read")
    }

    private func strip(_ controls: [AXSnapshot]) -> AXSnapshot {
        var strip = control(kAXLayoutItemRole, "180 24 4")
        strip.children = controls
        return strip
    }

    /// Logic described 17 of 63 strips with numbers in the live test.
    func testAStripIsNamedByItsNameFieldNotItsDescription() throws {
        let state = try XCTUnwrap(AccessibilityChannel.channelStripState(
            for: strip([control(kAXTextFieldRole, "name", "Audio 19")]), index: 23
        ))
        XCTAssertEqual(state.name, "Audio 19")
        XCTAssertNil(state.volume)
        XCTAssertNil(state.pan, "the master strip has no pan knob")
        XCTAssertNil(state.eqEnabled)
    }

    func testAnUnreadStripIsAnError() {
        XCTAssertNil(AccessibilityChannel.channelStripState(for: strip([]), index: 0))
        XCTAssertNil(AccessibilityChannel.channelStripState(for: strip([control(kAXTextFieldRole, "name")]), index: 0))
    }

    func testAWriteSkippedByTheTimeLimitWasNotSent() {
        var answer: Bool?
        _ = AXReadBudget.run(seconds: 0) {
            answer = AXHelpers.setAttribute(AXUIElementCreateSystemWide(), kAXValueAttribute, 1 as CFNumber)
        }
        XCTAssertEqual(answer, false)
    }

    func testATimeoutInsideOneAnswerEndsTheRead() {
        let result = AXReadBudget.run(seconds: 5) {
            AXReadBudget.noteTimeout()
            return "tracks"
        }
        XCTAssertEqual(result, .failure(.notResponding))
    }

    func testSampleRateComesFromTheProjectFileOrIsLeftOut() throws {
        let project = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).logicx")
        defer { try? FileManager.default.removeItem(at: project) }
        func save(_ alternative: String, rate: Int) throws {
            let folder = project.appendingPathComponent("Alternatives/\(alternative)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["SampleRate": rate], format: .binary, options: 0)
                .write(to: folder.appendingPathComponent("MetaData.plist"))
        }
        XCTAssertNil(ProjectFile.sampleRate(at: project))
        try save("000", rate: 48_000)
        XCTAssertEqual(ProjectFile.sampleRate(at: project), 48_000)
        try save("001", rate: 96_000)
        XCTAssertNil(ProjectFile.sampleRate(at: project), "the file does not say which alternative is open")
        let empty = String(decoding: try JSONEncoder().encode(ProjectInfo()), as: UTF8.self)
        XCTAssertFalse(empty.contains("44100") || empty.contains("4/4"), empty)
    }
}

final class AssignedColorTests: XCTestCase {
    private func track(_ id: Int, _ name: String, stack: Bool = false) -> TrackState {
        var track = TrackState(id: id, name: name, type: .unknown)
        track.isStack = stack
        return track
    }

    func testAStackKeepsItsColorWhenAMemberSharesItsName() async {
        let cache = StateCache()
        let tracks = [track(0, "Drums", stack: true), track(1, "Drums"), track(2, "Kick")]
        await cache.updateTracks(tracks)
        await cache.recordAssignedColor(5, forTrackNamed: "Drums")
        let colors = await cache.updateTracks(tracks).map(\.color)
        XCTAssertEqual(colors, [5, nil, nil])
        await cache.recordAssignedColor(7, forTrackAt: 1)
        let both = await cache.updateTracks(tracks).map(\.color)
        XCTAssertEqual(both, [5, 7, nil])
    }

    func testColorsDoNotCarryOverToAnotherProject() async {
        let cache = StateCache()
        await cache.updateTracks([track(0, "Kick")])
        await cache.recordAssignedColor(5, forTrackAt: 0)
        await cache.noteProject("/A.logicx")
        let same = await cache.updateTracks([track(0, "Kick")]).first?.color
        XCTAssertEqual(same, 5)
        await cache.noteProject("/B.logicx")
        let other = await cache.updateTracks([track(0, "Kick")]).first?.color
        XCTAssertNil(other)
    }
}
