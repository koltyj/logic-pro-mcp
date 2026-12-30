import ApplicationServices
import XCTest
@testable import LogicProMCP

/// Flattening a summing stack deletes its channel strip and plug-ins, and a skipped insert moves
/// every later slot number, so a read that fails must never look like "there is nothing here".
final class ChannelStripReaderTests: XCTestCase {
    private struct Control {
        var role = kAXSliderRole as String
        var label: String?
        var children: [Control] = []
        var failsToRead = false
    }

    private let reader = ChannelStripReader<Control>(
        children: { $0.failsToRead ? .failed : .value($0.children) },
        role: { .value($0.role) },
        label: { $0.failsToRead ? .failed : $0.label.map(Reading.value) ?? .absent }
    )

    private func strip(_ children: [Control]) -> Control { Control(role: "AXLayoutItem", children: children) }
    private let fader = Control(label: "volume fader")
    private let pan = Control(label: "pan")
    private let unreadable = Control(failsToRead: true)

    func testStackKindComesFromTheControlsLogicShows() {
        XCTAssertEqual(reader.stackKind(of: strip([fader, pan])), .summing)
        XCTAssertEqual(reader.stackKind(of: strip([fader, Control(role: kAXButtonRole)])), .folder)
    }

    func testAStripThatCannotBeFullyReadIsNeverAFolderStack() {
        XCTAssertNil(reader.stackKind(of: unreadable), "the strip timed out")
        XCTAssertNil(reader.stackKind(of: strip([fader, unreadable])), "the unread control could be pan")
        XCTAssertNil(reader.stackKind(of: strip([])), "an empty answer proves nothing")
        XCTAssertNil(reader.stackKind(of: strip([Control(label: "Lautstärke")])), "labels in an unknown language")
    }

    private func insert(_ name: String?, bypass: Control = Control(role: kAXCheckBoxRole, label: "bypass")) -> Control {
        Control(role: kAXGroupRole, label: name, children: [bypass])
    }

    private func names(_ inserts: ChannelStripReader<Control>.Inserts) -> [String]? {
        if case .loaded(let slots) = inserts { return slots.map(\.name) }
        return nil
    }

    func testInsertsAreTheGroupsWithABypassBox() {
        let controls = [insert("EQ"), Control(role: kAXGroupRole, label: "Sends"), fader, insert("Comp")]
        XCTAssertEqual(names(reader.inserts(of: strip(controls))), ["EQ", "Comp"])
    }

    func testAnUnreadableInsertFailsTheReadInsteadOfRenumberingTheRest() {
        let broken = insert("EQ", bypass: Control(role: kAXCheckBoxRole, failsToRead: true))
        let timedOut = Control(role: kAXGroupRole, label: "EQ", failsToRead: true)
        for first in [broken, timedOut] {
            guard case .unreadable = reader.inserts(of: strip([first, insert("Comp")])) else {
                return XCTFail("Comp must not become slot 0")
            }
        }
    }

    func testCollapsedInsertsAreReportedAsHidden() {
        let emptySlot = Control(role: kAXButtonRole, label: "Audio Plug-in")
        guard case .hidden(2) = reader.inserts(of: strip([emptySlot, insert("Audio Plug-in"), insert(nil)])) else {
            return XCTFail("inserts without a real name cannot be addressed")
        }
    }
}
