import ApplicationServices
import XCTest
@testable import LogicProMCP

/// Measured on Logic 13: when a stack opens, Logic reuses its row controls. A saved reference to the
/// arrow of "Bass" then was the Mute button of "Audio 1", which the server clicked in 5 of 6 trials.
final class RowPressTests: XCTestCase {
    /// Controls are handed out by position on screen, as Logic does.
    private final class Screen {
        var rows: [(track: String, control: String)]
        var isOn: [String: Bool] = [:]
        var clicked: [String] = []
        var isReachable = true
        var ignoresClicks = false

        init(_ rows: [(String, String)]) { self.rows = rows }

        func press(_ row: Int) -> Bool {
            let key = rows[row].track + " " + rows[row].control
            clicked.append(key)
            if !ignoresClicks { isOn[key, default: false].toggle() }
            return true
        }
    }

    /// `strip` stands for the Mixer: it returns whether it pressed the track's own button.
    private func set(
        _ screen: Screen, _ wanted: Bool = true, ready: @escaping () -> String? = { nil }, comeForward: @escaping () -> Void = {},
        isSettled: @escaping () -> Bool = { true }, pause: @escaping () -> Void = {}, strip: (Bool) -> RowPress.Strip = { _ in .unavailable }
    ) async -> RowPress.Outcome {
        await RowPress.set(
            to: wanted, ready: { ready() },
            find: { screen.rows.firstIndex { $0.track == "Bass" } },
            state: { screen.isOn[screen.rows[$0].track + " " + screen.rows[$0].control] ?? false },
            pressStrip: strip, isSettled: isSettled, comeForward: { comeForward(); return nil },
            reach: { screen.isReachable ? CGPoint(x: 0, y: $0) : nil },
            click: { screen.press(Int($0.y)) }, reveal: { _ in }, pause: { _ in pause() }
        )
    }

    func testTheControlIsFoundAgainAfterEveryWait() async {
        let screen = Screen([("Drums", "arrow"), ("Bass", "arrow")])
        // While Logic comes to the front, the user opens Drums.
        let outcome = await set(screen, comeForward: {
            screen.rows = [("Drums", "arrow"), ("Audio 1", "mute"), ("Bass", "arrow")]
        })
        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(screen.clicked, ["Bass arrow"])
    }

    /// The state was read from the saved control too, so the wrong button's "on" counted as success.
    func testAClickThatDidNotWorkIsNotReportedAsNothingChanged() async {
        let screen = Screen([("Drums", "arrow"), ("Bass", "arrow")])
        screen.ignoresClicks = true
        let outcome = await set(screen)
        XCTAssertEqual(outcome, .unconfirmed)
        XCTAssertEqual(screen.clicked.count, 1, "a click that may have worked is not repeated")
    }

    /// Nothing is clicked while another app is in front. That ended the command, although nothing was sent.
    func testAClickThatWasNotSentIsTriedAgain() async {
        var isOn = false, tries = 0
        let outcome = await RowPress.set(
            to: true, ready: { nil }, find: { 0 }, state: { _ in isOn }, pressStrip: { _ in .unavailable }, isSettled: { true },
            comeForward: { nil }, reach: { _ in .zero },
            click: { _ in
                tries += 1
                isOn = tries == 3
                return isOn
            }, reveal: { _ in }, pause: { _ in }
        )
        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(tries, 3)
        let never = await RowPress.set(
            to: true, ready: { nil }, find: { 0 }, state: { _ in false }, pressStrip: { _ in .unavailable }, isSettled: { true },
            comeForward: { nil }, reach: { _ in .zero }, click: { _ in false }, reveal: { _ in }, pause: { _ in }
        )
        guard case .notSent = never else { return XCTFail("\(never)") }
    }

    /// The pause returns at once after a cancel, so 20 reads ran back to back.
    func testACancelStopsTheReadsAfterAPress() async {
        let (outcome, reads) = await Task {
            var isPressed = false, reads = 0
            let outcome = await RowPress.set(
                to: true, ready: { nil }, find: { if isPressed { reads += 1 }; return 0 }, state: { _ in false },
                pressStrip: { _ in isPressed = true; return .pressed }, isSettled: { true }, comeForward: { nil },
                reach: { _ in nil }, click: { _ in false }, reveal: { _ in }, pause: { _ in withUnsafeCurrentTask { $0?.cancel() } }
            )
            return (outcome, reads)
        }.value
        XCTAssertEqual(outcome, .unconfirmed)
        XCTAssertEqual(reads, 1)
    }

    func testNothingIsClickedWhenTheTrackIsGoneOrCovered() async {
        let gone = Screen([("Drums", "arrow")])
        let missing = await set(gone)
        XCTAssertEqual(missing, .notSent("could not find it in the track list"))
        let covered = Screen([("Bass", "arrow")])
        covered.isReachable = false
        let unreachable = await set(covered)
        XCTAssertEqual(unreachable, .notSent(RowPress.unreachable))
        XCTAssertEqual(gone.clicked + covered.clicked, [])
        let already = await set(Screen([("Bass", "arrow")]), false)
        XCTAssertEqual(already, .already)
        let stopped = await set(Screen([("Bass", "arrow")]), ready: { "The project changed." })
        XCTAssertEqual(stopped, .notSent("The project changed."))
    }

    /// A click arrived after the rows had moved and soloed another stack. A press on the strip does not travel.
    func testTheMixerStripIsPressedFirstAndNothingIsClicked() async {
        let screen = Screen([("Drums", "arrow"), ("Bass", "arrow")])
        var isForward = false
        let outcome = await set(screen, comeForward: { isForward = true }, strip: { isAnyStrip in !isAnyStrip && screen.press(1) ? .pressed : .unavailable })
        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(screen.clicked, ["Bass arrow"])
        XCTAssertFalse(isForward, "Logic can stay in the background")
    }

    /// The strip is missing for a moment when another stack closes. The server clicked then, at an old place.
    func testAMissingStripIsWaitedFor() async {
        let screen = Screen([("Bass", "arrow")])
        var isForward = false, asked = 0
        let outcome = await set(screen, comeForward: { isForward = true }, strip: { _ in
            asked += 1
            guard asked == 3 else { return .later }
            return screen.press(0) ? .pressed : .later
        })
        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(screen.clicked.count, 1)
        XCTAssertFalse(isForward, "nothing was clicked")
        let mismatched = Screen([("Bass", "arrow")])
        let clicked = await set(mismatched, strip: { _ in .later })
        XCTAssertEqual(clicked, .done, "a Mixer that never follows does not block the click")
    }

    /// Logic reports the old places for up to 0.23 seconds after an arrow turned.
    func testAClickWaitsUntilTheListFitsItsArrows() async {
        let screen = Screen([("Bass", "arrow")])
        var waits = 0
        let outcome = await set(screen, isSettled: { waits >= 3 }, pause: { waits += 1 })
        XCTAssertEqual(outcome, .done)
        XCTAssertGreaterThanOrEqual(waits, 3)
        let empty = Screen([("Bass", "arrow")])
        let never = await set(empty, isSettled: { false })
        XCTAssertEqual(never, .done, "an empty stack never fits")
    }

    func testAClickWaitsUntilTheRowsStopMoving() async {
        let screen = Screen([("Drums", "arrow"), ("Bass", "arrow")])
        var moves = 3
        var places: [Int] = []
        let outcome = await RowPress.set(
            to: true, ready: { nil }, find: { screen.rows.firstIndex { $0.track == "Bass" } },
            state: { screen.isOn[screen.rows[$0].track + " arrow"] ?? false }, pressStrip: { _ in .unavailable }, isSettled: { true }, comeForward: { nil },
            reach: { CGPoint(x: 0, y: $0) }, click: { places.append(Int($0.y)); return screen.press(Int($0.y)) }, reveal: { _ in },
            pause: { _ in
                guard moves > 0 else { return }
                moves -= 1
                screen.rows.insert(("Audio \(moves)", "mute"), at: 1)
            }
        )
        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(places, [4])
    }

    /// With two strips of the same name the click comes first, because the row has the track number.
    func testAStripWithoutAUniqueNameIsOnlyUsedWhenTheRowCannotBeReached() async {
        let screen = Screen([("Bass", "arrow")])
        screen.isReachable = false
        let outcome = await set(screen, strip: { isAnyStrip in isAnyStrip && screen.press(0) ? .pressed : .unavailable })
        XCTAssertEqual(outcome, .done)
        var used = false
        _ = await set(Screen([("Drums", "arrow")]), strip: { _ in used = true; return .pressed })
        XCTAssertFalse(used, "the track is not in the list")
    }

    private func control(_ role: String, _ description: String? = nil, title: String? = nil) -> AXSnapshot {
        var control = AXSnapshot(element: AXUIElementCreateSystemWide())
        (control.role, control.description, control.title) = (role, description, title)
        return control
    }

    func testAControlIsRecognizedByItsRoleAndLabel() {
        let mute = control(kAXCheckBoxRole, "Mute"), arrow = control(kAXDisclosureTriangleRole, "")
        XCTAssertTrue(RowControl.mute.matches(mute))
        XCTAssertFalse(RowControl.stackArrow.matches(mute), "the reused arrow")
        XCTAssertTrue(RowControl.stackArrow.matches(arrow))
        XCTAssertFalse(RowControl.mute.matches(arrow))
        XCTAssertFalse(RowControl.solo.matches(mute))
        XCTAssertTrue(RowControl.record.matches(control(kAXCheckBoxRole, "Record Enable")))
        XCTAssertTrue(RowControl.solo.matches(control(kAXButtonRole, title: "S")), "older Logic versions")
        XCTAssertFalse(RowControl.inputMonitoring.matches(control(kAXButtonRole)))
    }

    /// A header as Logic shows it, with the name also in its name field.
    private func row(_ label: String, _ name: String, selected: Bool? = false) -> AXSnapshot {
        var row = control(kAXLayoutItemRole, label)
        row.children = [control(kAXTextFieldRole, name)]
        row.isSelected = selected
        return row
    }

    /// Only the number of selected rows was compared when the server did not know a language's quotes.
    func testTheWrongSelectedTrackIsNoticedInEveryLanguage() {
        let labels: [(String, (Int, String) -> String)] = [
            ("English", { "Track \($0) “\($1)”" }), ("German", { "Spur \($0) „\($1)“" }), ("French", { "Piste \($0) « \($1) »" }),
            ("Swedish", { "Spår \($0) ”\($1)”" }), ("no quotes", { "\($0) \($1)" }),
        ]
        for (language, label) in labels {
            func rows(_ selected: Set<Int>, unread: Int? = nil) -> [AXSnapshot] {
                ["Bass", "Keys", "Vox"].enumerated().map { row(label($0 + 1, $1), $1, selected: $0 == unread ? nil : selected.contains($0)) }
            }
            let bass = TrackID(label: label(1, "Bass"), name: "Bass"), vox = TrackID(label: label(3, "Vox"), name: "Vox")
            XCTAssertTrue(TrackID.isSelection([bass], in: rows([0])), language)
            XCTAssertFalse(TrackID.isSelection([bass], in: rows([1])), language)
            XCTAssertTrue(TrackID.isSelection([bass, vox], in: rows([0, 2])), language)
            XCTAssertFalse(TrackID.isSelection([bass, vox], in: rows([0, 1])), language)
            XCTAssertFalse(TrackID.isSelection([bass], in: rows([0, 1])), language)
            XCTAssertFalse(TrackID.isSelection([bass], in: rows([0], unread: 1)), "a row that does not say, \(language)")
            XCTAssertFalse(TrackID.isSelection([bass], in: rows([], unread: 0)), "the wanted row does not say, \(language)")
            XCTAssertTrue(bass.isShown(by: rows([])[0]), language)
            XCTAssertFalse(bass.isShown(by: rows([])[1]), language)
        }
    }

    func testTwoTracksThatCannotBeToldApartAreRefused() {
        func rows(_ label: (Int) -> String) -> [AXSnapshot] { [row(label(1), "Audio", selected: true), row(label(2), "Audio")] }
        let french = { (number: Int) in "Piste \(number) « Audio »" }, english = { (number: Int) in "Track \(number) “Audio”" }
        XCTAssertFalse(TrackID.isSelection([TrackID(label: french(1), name: "Audio")], in: rows(french)))
        XCTAssertFalse(TrackID.isSelection([TrackID(label: french(2), name: "Audio")], in: rows(french)))
        XCTAssertTrue(TrackID.isSelection([TrackID(label: english(1), name: "Audio")], in: rows(english)))
        XCTAssertFalse(TrackID.isSelection([TrackID(label: english(2), name: "Audio")], in: rows(english)))
    }

    func testGermanLabelsHoldTheTrackNumber() {
        XCTAssertFalse(TrackID(label: "Spur 5 „Bass“", name: "Bass").fits("Spur 6 „Bass“"))
    }

    func testTheProjectIsCheckedBeforeTheLastWayToo() async {
        let screen = Screen([("Bass", "arrow")])
        screen.isReachable = false
        var checks = 0
        let outcome = await set(screen, ready: {
            checks += 1
            return checks > 15 ? "The project changed." : nil
        }, strip: { isAnyStrip in isAnyStrip && screen.press(0) ? .pressed : .unavailable })
        XCTAssertEqual(outcome, .notSent("The project changed."))
        XCTAssertEqual(screen.clicked, [])
    }

    func testATrackIsKnownByItsNumberAndName() {
        let bass = TrackID(label: "Track 5 “Bass”, mute", name: "Bass")
        XCTAssertEqual(bass, TrackID(number: 5, name: "Bass"))
        XCTAssertTrue(bass.fits("Track 5 “Bass”"))
        XCTAssertFalse(bass.fits("Track 6 “Bass”"))
        XCTAssertFalse(bass.fits("Track 5 “Keys”"))
        XCTAssertFalse(bass.fits(nil))
        XCTAssertEqual(TrackID(label: "Track 1 “Track”", name: "Track"), TrackID(number: 1, name: "Track"))
        XCTAssertEqual(TrackID(label: "Track 2 “mute”, mute", name: "mute"), TrackID(number: 2, name: "mute"))
        XCTAssertNotNil(TrackID(label: "軌道 5「Bass」, 靜音", name: "Bass").prefix)
    }
}
