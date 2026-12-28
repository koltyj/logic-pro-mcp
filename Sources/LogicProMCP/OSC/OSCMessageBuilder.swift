import Foundation

/// A single OSC argument value.
enum OSCArgument: Sendable {
    case int(Int32)
    case float(Float)
    case string(String)
    case blob(Data)

    /// OSC type tag character for this argument.
    var typeTag: Character {
        switch self {
        case .int: return "i"
        case .float: return "f"
        case .string: return "s"
        case .blob: return "b"
        }
    }
}

/// An OSC 1.0 message: address pattern + typed arguments.
struct OSCMessage: Sendable {
    let address: String
    let arguments: [OSCArgument]

    init(address: String, arguments: [OSCArgument] = []) {
        self.address = address
        self.arguments = arguments
    }

    /// Encode this message into OSC 1.0 binary format.
    func encode() -> Data {
        var data = Data()
        // Address pattern — null-terminated, padded to 4-byte boundary.
        data.append(oscString(address))
        // Type tag string: comma followed by one char per argument.
        let tags = "," + String(arguments.map(\.typeTag))
        data.append(oscString(tags))
        // Arguments.
        for arg in arguments {
            switch arg {
            case .int(let v):
                data.append(bigEndianBytes(v))
            case .float(let v):
                data.append(bigEndianBytes(v.bitPattern))
            case .string(let v):
                data.append(oscString(v))
            case .blob(let v):
                data.append(bigEndianBytes(Int32(v.count)))
                data.append(v)
                data.append(oscPadding(v.count))
            }
        }
        return data
    }

    /// Attempt to decode an OSC 1.0 message from raw data.
    static func decode(_ data: Data) -> OSCMessage? {
        var reader = OSCReader(remaining: [UInt8](data)[...])

        guard let address = reader.string(), let typeTags = reader.string() else { return nil }
        guard typeTags.hasPrefix(",") else { return nil }

        var arguments: [OSCArgument] = []
        for tag in typeTags.dropFirst() {
            switch tag {
            case "i":
                guard let bits = reader.bigEndian32() else { return nil }
                arguments.append(.int(Int32(bitPattern: bits)))
            case "f":
                guard let bits = reader.bigEndian32() else { return nil }
                arguments.append(.float(Float(bitPattern: bits)))
            case "s":
                guard let value = reader.string() else { return nil }
                arguments.append(.string(value))
            case "b":
                guard let bits = reader.bigEndian32(),
                      let blob = reader.padded(Int(Int32(bitPattern: bits))) else { return nil }
                arguments.append(.blob(Data(blob)))
            default:
                // Unknown type tag — skip decoding.
                return nil
            }
        }
        return OSCMessage(address: address, arguments: arguments)
    }
}

// MARK: - Encoding Helpers

/// Null-terminate and pad a string to a 4-byte boundary.
private func oscString(_ string: String) -> Data {
    var bytes = Data(string.utf8)
    bytes.append(0) // null terminator
    bytes.append(oscPadding(bytes.count))
    return bytes
}

/// Returns zero-padding bytes needed to reach the next 4-byte boundary.
private func oscPadding(_ length: Int) -> Data {
    let remainder = length % 4
    guard remainder != 0 else { return Data() }
    return Data(repeating: 0, count: 4 - remainder)
}

private func bigEndianBytes(_ value: Int32) -> Data {
    var big = value.bigEndian
    return Data(bytes: &big, count: 4)
}

private func bigEndianBytes(_ value: UInt32) -> Data {
    var big = value.bigEndian
    return Data(bytes: &big, count: 4)
}

// MARK: - Decoding Helpers

/// Reads OSC fields from the front of a packet. Every read goes through `take`, the only bounds check.
private struct OSCReader {
    var remaining: ArraySlice<UInt8>

    private mutating func take(_ count: Int) -> ArraySlice<UInt8>? {
        guard count >= 0, count <= remaining.count else { return nil }
        defer { remaining = remaining.dropFirst(count) }
        return remaining.prefix(count)
    }

    /// Read `count` bytes and the padding up to the next 4-byte boundary, which OSC 1.0 requires.
    mutating func padded(_ count: Int) -> ArraySlice<UInt8>? {
        guard let bytes = take(count), take((4 - count % 4) % 4) != nil else { return nil }
        return bytes
    }

    mutating func string() -> String? {
        guard let end = remaining.firstIndex(of: 0),
              let bytes = padded(end - remaining.startIndex + 1) else { return nil }
        return String(bytes: bytes.dropLast(), encoding: .utf8)
    }

    mutating func bigEndian32() -> UInt32? {
        take(4)?.reduce(0) { $0 << 8 | UInt32($1) }
    }
}
