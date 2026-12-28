import CoreMIDI
import Foundation

/// Parses inbound MIDI from Logic Pro and emits structured events.
enum MIDIFeedback {
    /// Parsed MIDI event types.
    enum Event: Sendable, Equatable {
        case noteOn(channel: UInt8, note: UInt8, velocity: UInt8)
        case noteOff(channel: UInt8, note: UInt8, velocity: UInt8)
        case controlChange(channel: UInt8, controller: UInt8, value: UInt8)
        case programChange(channel: UInt8, program: UInt8)
        case pitchBend(channel: UInt8, value: UInt16)
        case aftertouch(channel: UInt8, pressure: UInt8)
        case polyAftertouch(channel: UInt8, note: UInt8, pressure: UInt8)
        case sysEx([UInt8])
        case unknown([UInt8])
    }

    /// Longest SysEx kept, in bytes. A longer one is dropped.
    private static let maxSysExLength = 1 << 20

    /// Receive block for one virtual destination.
    ///
    /// CoreMIDI splits a long SysEx across separate packet lists, so the block keeps the unfinished part
    /// between calls. Its calls all come from CoreMIDI's single receive thread.
    static func receiveBlock(into continuation: AsyncStream<Event>.Continuation) -> MIDIReadBlock {
        var pendingSysEx: [UInt8] = []
        return { packetList, _ in
            // Packets are variable length: copying `pointee` keeps only the first 256 data bytes.
            for packet in packetList.unsafeSequence() {
                for event in parseBytes(Array(packet.sequence()), pendingSysEx: &pendingSysEx) {
                    continuation.yield(event)
                }
            }
        }
    }

    /// Parse one packet's bytes into zero or more events.
    /// `pendingSysEx` carries a SysEx that has started but not yet ended.
    private static func parseBytes(_ bytes: [UInt8], pendingSysEx: inout [UInt8]) -> [Event] {
        var events: [Event] = []
        var i = 0

        while i < bytes.count {
            let byte = bytes[i]

            // Real-time messages may arrive in the middle of any other message.
            if byte >= 0xF8 {
                i += 1
                continue
            }

            if !pendingSysEx.isEmpty {
                if byte < 0x80 || byte == 0xF7 {
                    guard pendingSysEx.count < maxSysExLength else {
                        Log.warn("Dropped a SysEx longer than \(maxSysExLength) bytes", subsystem: "midi")
                        // With nothing pending, the rest of it is skipped as data without a status byte.
                        pendingSysEx = []
                        i += 1
                        continue
                    }
                    pendingSysEx.append(byte)
                    i += 1
                    if byte == 0xF7 {
                        events.append(.sysEx(pendingSysEx))
                        pendingSysEx = []
                    }
                    continue
                }
                // Any other status byte means the SysEx was cut off.
                events.append(.unknown(pendingSysEx))
                pendingSysEx = []
            }

            if byte == 0xF0 {
                pendingSysEx = [byte]
                i += 1
                continue
            }

            // Channel voice messages.
            guard byte & 0x80 != 0 else {
                // Data byte without a status — skip.
                i += 1
                continue
            }

            let status = byte & 0xF0
            let channel = byte & 0x0F

            switch status {
            case 0x90:
                guard i + 2 < bytes.count else { break }
                let note = bytes[i + 1] & 0x7F
                let vel = bytes[i + 2] & 0x7F
                if vel == 0 {
                    events.append(.noteOff(channel: channel, note: note, velocity: 0))
                } else {
                    events.append(.noteOn(channel: channel, note: note, velocity: vel))
                }
                i += 3
                continue
            case 0x80:
                guard i + 2 < bytes.count else { break }
                events.append(.noteOff(channel: channel, note: bytes[i + 1] & 0x7F, velocity: bytes[i + 2] & 0x7F))
                i += 3
                continue
            case 0xB0:
                guard i + 2 < bytes.count else { break }
                events.append(.controlChange(channel: channel, controller: bytes[i + 1] & 0x7F, value: bytes[i + 2] & 0x7F))
                i += 3
                continue
            case 0xC0:
                guard i + 1 < bytes.count else { break }
                events.append(.programChange(channel: channel, program: bytes[i + 1] & 0x7F))
                i += 2
                continue
            case 0xE0:
                guard i + 2 < bytes.count else { break }
                let lsb = UInt16(bytes[i + 1] & 0x7F)
                let msb = UInt16(bytes[i + 2] & 0x7F)
                events.append(.pitchBend(channel: channel, value: (msb << 7) | lsb))
                i += 3
                continue
            case 0xD0:
                guard i + 1 < bytes.count else { break }
                events.append(.aftertouch(channel: channel, pressure: bytes[i + 1] & 0x7F))
                i += 2
                continue
            case 0xA0:
                guard i + 2 < bytes.count else { break }
                events.append(.polyAftertouch(channel: channel, note: bytes[i + 1] & 0x7F, pressure: bytes[i + 2] & 0x7F))
                i += 3
                continue
            default:
                break
            }

            // Unknown or incomplete — skip this byte.
            i += 1
        }

        return events
    }
}
