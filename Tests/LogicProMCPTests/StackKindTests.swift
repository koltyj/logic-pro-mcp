import XCTest
@testable import LogicProMCP

/// Flattening a summing stack deletes its channel strip and plug-ins. The controls are the ones
/// recorded from Logic 13 track headers and Mixer strips.
final class StackKindTests: XCTestCase {
    private let audio = StackKind.Row(hasVolume: true, hasPan: true, canRecord: true, height: 65)
    private let folder = StackKind.Row(hasVolume: true, height: 65)
    private let summing = StackKind.Row(hasVolume: true, hasPan: true, canRecord: true, height: 65)

    func testTheHeaderTellsAFolderFromASummingStack() {
        XCTAssertEqual(StackKind.of(folder, among: [audio, summing]), .folder)
        XCTAssertEqual(StackKind.of(summing, among: [audio, folder]), .summing)
        XCTAssertEqual(StackKind.of(.init(hasVolume: true, canRecord: true, height: 65), among: [audio]), .summing)
    }

    /// Recorded: a session whose headers hide pan. A summing stack looks like a folder there.
    func testAHiddenPanKnobDoesNotMakeAFolder() {
        let withoutPan = StackKind.Row(hasVolume: true, canRecord: true, height: 48)
        XCTAssertNil(StackKind.of(.init(hasVolume: true, height: 48), among: [withoutPan, withoutPan]))
        XCTAssertNil(StackKind.of(.init(hasVolume: true, height: 30), among: [audio]), "a shorter header can drop controls")
        XCTAssertNil(StackKind.of(.init(height: 65), among: [audio]), "no volume, so this header is not fully shown")
        XCTAssertNil(StackKind.of(.init(isComplete: false, hasVolume: true, height: 65), among: [audio]))
        XCTAssertNil(StackKind.of(.init(hasVolume: true, hasUnknownSlider: true, height: 65), among: [audio]), "it could be pan")
        XCTAssertNil(StackKind.of(folder, among: []))
    }

    func testAListOfOnlyFoldersIsSettledByEveryStackStripTogether() {
        func kind(_ strips: [StackKind?], stacks: Int = 2, pan: Bool = true) -> StackKind? {
            StackKind.ifEveryStackIsAFolder(stackCount: stacks, stackStrips: strips, otherStripsShowPan: pan)
        }
        XCTAssertEqual(kind([.folder, .folder]), .folder)
        XCTAssertEqual(kind([.folder, .folder, .folder]), .folder, "a hidden stack is a folder too")
        XCTAssertNil(kind([.folder, .summing]))
        XCTAssertNil(kind([.folder, nil]))
        XCTAssertNil(kind([.folder]), "one stack has no strip")
        XCTAssertNil(kind([.folder, .folder], pan: false), "the Mixer can hide pan as well")
        XCTAssertNil(kind([], stacks: 0))
    }
}
