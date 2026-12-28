import ApplicationServices
import XCTest
@testable import LogicProMCP

/// Flattening a summing stack deletes its channel strip and plug-ins, so a stack is a folder only
/// when its own header proves it. The headers are the ones recorded in Logic 13.
final class StackKindTests: XCTestCase {
    private func control(_ role: String, _ description: String?, reads: String? = nil) -> AXSnapshot {
        var control = AXSnapshot(element: AXUIElementCreateSystemWide())
        control.role = role
        control.description = description
        control.valueDescription = reads
        return control
    }

    private var volume: AXSnapshot {
        var volume = control(kAXSliderRole, "Volume", reads: "+0.0 dB")
        volume.children = [control(kAXValueIndicatorRole, "Volume")]
        return volume
    }
    private var pan: AXSnapshot { control(kAXSliderRole, "", reads: "0 Pan") }
    private var record: AXSnapshot { control(kAXCheckBoxRole, "Record Enable") }
    private var input: AXSnapshot { control(kAXCheckBoxRole, "Input Monitoring") }

    /// The seven controls of every folder stack recorded, and any extra ones.
    private func stack(_ extra: [AXSnapshot] = [], ending: String = "", without: Set<String> = []) -> AXSnapshot {
        var header = control(kAXLayoutItemRole, "Track 2 “Drums”" + ending)
        header.children = [
            control(kAXRadioButtonRole, "Has Focus"), control(kAXSplitterRole, "Individual Track Zoom"),
            control(kAXDisclosureTriangleRole, ""), control(kAXCheckBoxRole, "Mute"), control(kAXCheckBoxRole, "Solo"),
            volume, control(kAXTextFieldRole, "Drums"),
        ].filter { !without.contains($0.description ?? "") } + extra
        return header
    }
    private var audio: AXSnapshot {
        var header = stack([pan, record, input])
        header.children.removeAll { $0.role == kAXDisclosureTriangleRole }
        return header
    }

    private let full = CGSize(width: 325, height: 65)

    private func kind(_ header: AXSnapshot, size: CGSize? = CGSize(width: 325, height: 65),
                      among others: [(AXSnapshot, CGSize?)]) -> StackKind? {
        try? StackKind.of(StackKind.Header(header, size: size),
                          among: others.map { StackKind.Header($0.0, size: $0.1) }).get()
    }

    private func refusal(_ header: AXSnapshot, size: CGSize? = CGSize(width: 325, height: 65),
                         among others: [(AXSnapshot, CGSize?)]) -> String {
        let result = StackKind.of(StackKind.Header(header, size: size), among: others.map { StackKind.Header($0.0, size: $0.1) })
        if case .failure(let failure) = result { return failure.message }
        return "accepted"
    }

    /// Each refusal says what to do next. Judged in a live test.
    func testARefusalNamesTheNextStep() {
        var withoutPan = audio, withoutRecord = audio
        withoutPan.children.removeAll { $0.valueDescription == "0 Pan" }
        withoutRecord.children.removeAll { $0.description == "Record Enable" }
        let small = stack([control(kAXButtonRole, "Track 2 “Drums”")], without: ["Volume"])
        XCTAssertTrue(refusal(small, size: CGSize(width: 325, height: 14), among: [(audio, full)]).contains("Make the tracks taller"))
        XCTAssertTrue(refusal(small, size: CGSize(width: 219, height: 65), among: [(audio, full)]).contains("Make the track headers wider"))
        XCTAssertTrue(refusal(stack(), among: [(withoutPan, full)]).contains("Turn on Pan in"))
        XCTAssertTrue(refusal(stack(), among: [(withoutRecord, full)]).contains("Turn on Record Enable in"))
        XCTAssertTrue(refusal(stack(), among: [(stack(), full)]).contains("Open a stack or show an audio track"))
        XCTAssertTrue(refusal(stack([control(kAXCheckBoxRole, "On/Off")]), among: [(audio, full)]).contains("\"On/Off\""))
        XCTAssertTrue(refusal(stack([control(kAXGroupRole, "")]), among: [(audio, full)]).contains("\"AXGroup\""), "a control without a name")
        var withoutCommon = stack()
        withoutCommon.children.removeAll { ![kAXDisclosureTriangleRole, kAXSliderRole].contains($0.role) }
        XCTAssertFalse(refusal(withoutCommon, among: [(audio, full)]).contains("also shows"), "nothing extra to name")
    }

    func testAFolderShowsOnlyTheFolderControlsNextToAHeaderThatShowsTheRest() {
        XCTAssertEqual(kind(stack(), among: [(audio, full)]), .folder)
        XCTAssertEqual(kind(stack(ending: ", mute"), among: [(audio, full)]), .folder)
        XCTAssertEqual(kind(stack([pan, record, input]), among: [(audio, full)]), .summing)
        XCTAssertEqual(kind(stack([record]), among: [(audio, full)]), .summing)
    }

    /// Hidden pan makes a summing stack look like a folder. Only another header can rule that out;
    /// counting stack strips in the Mixer could take a hidden folder stack for this one.
    func testAFolderIsRefusedWhenNoHeaderShowsPanAndRecordEnable() {
        var withoutPan = audio, withoutRecord = audio
        withoutPan.children.removeAll { $0.valueDescription == "0 Pan" }
        withoutRecord.children.removeAll { $0.description == "Record Enable" }
        XCTAssertNil(kind(stack(), among: []))
        XCTAssertNil(kind(stack(), among: [(stack(), full), (stack(), full)]), "only folder-like stacks")
        XCTAssertNil(kind(stack(), among: [(withoutPan, full)]))
        XCTAssertNil(kind(stack(), among: [(withoutRecord, full)]), "Input Monitoring does not stand in for Record Enable")
    }

    /// Logic drops controls in small headers, and a frame that could not be read counted as height 0.
    func testAFolderIsRefusedUnlessBothSizesAreKnownAndTheOtherHeaderIsNoLarger() {
        XCTAssertNil(kind(stack(), among: [(audio, nil)]))
        XCTAssertNil(kind(stack(), size: nil, among: [(audio, full)]))
        XCTAssertNil(kind(stack(), size: nil, among: [(audio, nil)]))
        XCTAssertNil(kind(stack(), size: .zero, among: [(audio, .zero)]))
        XCTAssertNil(kind(stack(), size: CGSize(width: 325, height: 30), among: [(audio, full)]))
        XCTAssertNil(kind(stack(), size: CGSize(width: 200, height: 65), among: [(audio, full)]))
        XCTAssertEqual(kind(stack(), size: CGSize(width: 325, height: 80), among: [(audio, full)]), .folder)
    }

    func testAFolderIsRefusedWhenAnythingInItsHeaderIsNotRecognized() {
        var unread = control(kAXSliderRole, nil), withUnreadChild = volume, unreadHeader = stack()
        unread.isComplete = false
        withUnreadChild.children[0].isComplete = false
        unreadHeader.isComplete = false
        let headers: [(String, AXSnapshot)] = [
            ("a surround panner", stack([control(kAXButtonRole, "Surround Panner")])),
            ("a binaural panner", stack([control(kAXButtonRole, "Binaural Panner")])),
            ("a knob without a value", stack([control(kAXSliderRole, "")])),
            ("a button this server does not know", stack([control(kAXCheckBoxRole, "Freeze")])),
            ("a control that was not read", stack([unread])),
            ("a value indicator that was not read", stack([withUnreadChild], without: ["Volume"])),
            ("a header that was not read", unreadHeader),
            ("no volume", stack(without: ["Volume"])),
            ("No Output", stack(ending: ", no output")),
        ]
        for (what, header) in headers { XCTAssertNil(kind(header, among: [(audio, full)]), what) }
    }

    /// A row whose selection cannot be read may be selected too, and would be flattened as well.
    func testAnUnreadableSelectionIsNotTheOnlySelection() {
        XCTAssertTrue(TrackListChange.isOnlySelection(1, in: [false, true, false]))
        XCTAssertFalse(TrackListChange.isOnlySelection(1, in: [nil, true, false]))
        XCTAssertFalse(TrackListChange.isOnlySelection(1, in: [true, true, false]))
        XCTAssertFalse(TrackListChange.isOnlySelection(1, in: [false, nil, false]))
        XCTAssertFalse(TrackListChange.isOnlySelection(3, in: [false, false, false]))
    }
}
