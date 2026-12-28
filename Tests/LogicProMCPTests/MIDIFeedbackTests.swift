import CoreMIDI
import XCTest
@testable import LogicProMCP

final class MIDIFeedbackTests: XCTestCase {
    private let noteOn: [UInt8] = [0x90, 60, 100]
    private let noteOnEvent = MIDIFeedback.Event.noteOn(channel: 0, note: 60, velocity: 100)

    func testReadsEveryPacketInAListLargerThanTheFixedStruct() async {
        let packets = (0..<1000).map { [0xB0, UInt8($0 % 120), UInt8($0 % 128)] as [UInt8] }
        let events = await receive([packets])

        XCTAssertEqual(events, (0..<1000).map {
            .controlChange(channel: 0, controller: UInt8($0 % 120), value: UInt8($0 % 128))
        })
    }

    func testKeepsSysExOver256BytesAndThePacketAfterIt() async {
        let sysEx = longSysEx(2002)
        let events = await receive([[sysEx, noteOn]])

        XCTAssertEqual(events, [.sysEx(sysEx), noteOnEvent])
    }

    func testEmptyListAndEmptyPacketYieldNothing() async {
        let events = await receive([[], [[]]])

        XCTAssertEqual(events, [])
    }

    func testJoinsSysExSplitAcrossPacketsAndLists() async {
        let sysEx = longSysEx(2002)
        let parts = [Array(sysEx[..<751]), Array(sysEx[751..<1501]), Array(sysEx[1501...])]
        let expected = [MIDIFeedback.Event.sysEx(sysEx), noteOnEvent]

        let acrossLists = await receive([[parts[0]], [parts[1]], [parts[2], noteOn]])
        let acrossPackets = await receive([[parts[0], parts[1], parts[2], noteOn]])

        XCTAssertEqual(acrossLists, expected)
        XCTAssertEqual(acrossPackets, expected)
    }

    func testRealTimeByteInsideSysExDoesNotEndIt() async {
        let events = await receive([[[0xF0, 0x7E]], [[0xF8]], [[0x01, 0xF7]]])

        XCTAssertEqual(events, [.sysEx([0xF0, 0x7E, 0x01, 0xF7])])
    }

    func testSysExThatNeverEndsDoesNotSwallowTheNextMessage() async {
        let events = await receive([[[0xF0, 0x7E, 0x01]], [noteOn]])

        XCTAssertEqual(events, [.unknown([0xF0, 0x7E, 0x01]), noteOnEvent])
    }

    func testTruncatedMessagesYieldNothing() async {
        let events = await receive([[[0x90], [0x90, 60], [0xB0, 1], [0xC0], [0xE0, 0], [0xF7], [60, 100]]])

        XCTAssertEqual(events, [])
    }

    private func longSysEx(_ count: Int) -> [UInt8] {
        [0xF0] + (0..<(count - 2)).map { UInt8($0 % 128) } + [0xF7]
    }

    /// Hands each packet list to one receive block, the way CoreMIDI calls it for a virtual destination.
    private func receive(_ lists: [[[UInt8]]]) async -> [MIDIFeedback.Event] {
        let (stream, continuation) = AsyncStream<MIDIFeedback.Event>.makeStream()
        let block = MIDIFeedback.receiveBlock(into: continuation)
        for packets in lists {
            withPacketList(packets) { block($0, nil) }
        }
        continuation.finish()
        return await stream.reduce(into: []) { $0.append($1) }
    }

    private func withPacketList(_ packets: [[UInt8]], _ body: (UnsafePointer<MIDIPacketList>) -> Void) {
        let size = MemoryLayout<MIDIPacketList>.size + packets.reduce(0) { $0 + $1.count + 16 }
        let storage = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { storage.deallocate() }
        let list = storage.bindMemory(to: MIDIPacketList.self, capacity: 1)
        var packet = MIDIPacketListInit(list)
        for (index, bytes) in packets.enumerated() {
            // Distinct timestamps stop MIDIPacketListAdd merging neighbours into one packet.
            packet = MIDIPacketListAdd(list, size, packet, MIDITimeStamp(index + 1), bytes.count, bytes)
        }
        XCTAssertEqual(Int(list.pointee.numPackets), packets.count)
        body(list)
    }
}
