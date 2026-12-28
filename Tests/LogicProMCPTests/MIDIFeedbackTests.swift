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

    func testKeepsASysExOfExactlyOneMebibyte() async {
        let sysEx = longSysEx(1_048_576)
        let events = await receive(chunks(of: sysEx) + [[noteOn]])

        XCTAssertEqual(events.count, 2)
        XCTAssertTrue(events.first == .sysEx(sysEx))
        XCTAssertEqual(events.last, noteOnEvent)
    }

    func testDropsAnOversizedSysExAndStillReadsWhatFollows() async {
        let short: [UInt8] = [0xF0, 0x7E, 0xF7]
        let oversized = [longSysEx(1_048_577), longSysEx(2_000_000), longSysEx(2_000_000).dropLast()]
        var unexpected: [String] = []
        for sysEx in oversized {
            let events = await receive(chunks(of: Array(sysEx)) + [[noteOn], [short]])
            if events != [noteOnEvent, .sysEx(short)] {
                unexpected.append("\(sysEx.count) bytes gave \(events.count) events")
            }
        }

        XCTAssertEqual(unexpected, [])
    }

    func testEngineKeepsOnlyTheNewestEventsWhenNothingReadsThem() async throws {
        let engine = MIDIEngine()
        let name = "Test \(UUID().uuidString)"
        try await engine.createVirtualPort(named: name)
        var client: MIDIClientRef = 0
        var port: MIDIPortRef = 0
        XCTAssertEqual(MIDIClientCreateWithBlock("Test sender" as CFString, &client, nil), noErr)
        defer { MIDIClientDispose(client) }
        XCTAssertEqual(MIDIOutputPortCreate(client, "Out" as CFString, &port), noErr)
        let destination = try XCTUnwrap(destination(named: "\(name)-In"))

        withPacketList((0..<1000).map { [0xB0, UInt8($0 / 128), UInt8($0 % 128)] }) {
            XCTAssertEqual(MIDISend(port, destination, $0), noErr)
        }
        try await Task.sleep(for: .seconds(1))
        await engine.stop()

        let events = await engine.inboundMessages.reduce(into: []) { $0.append($1) }
        XCTAssertEqual(events, (936..<1000).map {
            .controlChange(channel: 0, controller: UInt8($0 / 128), value: UInt8($0 % 128))
        })
    }

    func testTruncatedMessagesYieldNothing() async {
        let events = await receive([[[0x90], [0x90, 60], [0xB0, 1], [0xC0], [0xE0, 0], [0xF7], [60, 100]]])

        XCTAssertEqual(events, [])
    }

    private func longSysEx(_ count: Int) -> [UInt8] {
        [0xF0] + (0..<(count - 2)).map { UInt8($0 % 128) } + [0xF7]
    }

    private func chunks(of sysEx: [UInt8]) -> [[[UInt8]]] {
        stride(from: 0, to: sysEx.count, by: 750).map { [Array(sysEx[$0..<min($0 + 750, sysEx.count)])] }
    }

    private func destination(named name: String) -> MIDIEndpointRef? {
        (0..<MIDIGetNumberOfDestinations()).map(MIDIGetDestination).first {
            var value: Unmanaged<CFString>?
            guard MIDIObjectGetStringProperty($0, kMIDIPropertyName, &value) == noErr else { return false }
            return value?.takeRetainedValue() as String? == name
        }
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
