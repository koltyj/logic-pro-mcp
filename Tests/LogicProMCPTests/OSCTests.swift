import Foundation
import XCTest
@testable import LogicProMCP

final class OSCMessageTests: XCTestCase {
    private let valid = OSCMessage(
        address: "/a",
        arguments: [.int(-2), .blob(Data([1, 2, 3, 4, 5])), .string("hi"), .float(0.5), .blob(Data())]
    ).encode()

    func testDecodesWhatItEncodes() {
        XCTAssertEqual(OSCMessage.decode(valid)?.encode(), valid)
    }

    func testDecodesASliceThatDoesNotStartAtZero() {
        let slice = (Data([9, 9, 9]) + valid).dropFirst(3)
        XCTAssertEqual(OSCMessage.decode(slice)?.encode(), valid)
    }

    func testRejectsNegativeBlobSizes() {
        for size in [-1, -4, -8, Int32.min] {
            XCTAssertNil(OSCMessage.decode(blobMessage(size: size)), "size \(size)")
        }
    }

    func testRejectsBlobSizesPastTheEnd() {
        for size in [5, 8, Int32.max] {
            XCTAssertNil(OSCMessage.decode(blobMessage(size: size)), "size \(size)")
        }
    }

    func testRejectsAMissingTypeTagAfterAnUnpaddedAddress() {
        XCTAssertNil(OSCMessage.decode(Data("/a\0".utf8)))
    }

    func testRejectsAMissingStringAfterAnUnpaddedTypeTag() {
        XCTAssertNil(OSCMessage.decode(Data("/a\0\0,s\0".utf8)))
    }

    func testRejectsAMissingStringAfterAnUnpaddedBlob() {
        XCTAssertNil(OSCMessage.decode(Data("/a\0\0,bs\0\0\0\0\u{1}x".utf8)))
    }

    func testRejectsEveryTruncation() {
        for length in 0..<valid.count {
            XCTAssertNil(OSCMessage.decode(valid.prefix(length)), "length \(length)")
        }
    }

    func testSurvivesEveryCorruptedByte() {
        for index in valid.indices {
            for byte: UInt8 in [0x00, 0x7F, 0x80, 0xFF] {
                var data = valid
                data[index] = byte
                _ = OSCMessage.decode(data)
            }
        }
    }

    private func blobMessage(size: Int32) -> Data {
        Data("/a\0\0,b\0\0".utf8) + withUnsafeBytes(of: size.bigEndian) { Data($0) } + Data([1, 2, 3, 4])
    }
}

final class OSCServerTests: XCTestCase {
    func testReceivesOnLoopbackButNotOnTheLANAddress() async throws {
        guard let lanAddress = lanIPv4Address() else {
            throw XCTSkip("This machine has no LAN address to send to")
        }
        let port = try freeUDPPort()
        let server = OSCServer(port: port)
        try await server.start()
        let received = Task { await server.messages.reduce(into: Set<String>()) { $0.insert($1.address) } }

        for _ in 0..<10 {
            send("/loopback", to: "127.0.0.1", port: port)
            send("/lan", to: lanAddress, port: port)
            try await Task.sleep(for: .milliseconds(100))
        }
        await server.stop()

        let addresses = await received.value
        XCTAssertEqual(addresses, ["/loopback"])
    }

    func testKeepsOnlyTheNewestMessagesWhenNothingReadsThem() async throws {
        let port = try freeUDPPort()
        let server = OSCServer(port: port)
        try await server.start()
        try await Task.sleep(for: .milliseconds(300))

        for batch in 0..<20 {
            send((0..<20).map { "/\(batch * 20 + $0)" }, to: "127.0.0.1", port: port)
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(300))
        await server.stop()

        let count = await server.messages.reduce(0) { total, _ in total + 1 }
        XCTAssertEqual(count, 64)
    }

    private func send(_ address: String, to host: String, port: UInt16) {
        send([address], to: host, port: port)
    }

    private func send(_ addresses: [String], to host: String, port: UInt16) {
        let descriptor = socket(AF_INET, SOCK_DGRAM, 0)
        defer { close(descriptor) }
        for address in addresses {
            let data = OSCMessage(address: address).encode()
            withSocketAddress(host, port: port) { pointer, length in
                _ = data.withUnsafeBytes { sendto(descriptor, $0.baseAddress, $0.count, 0, pointer, length) }
            }
        }
    }

    private func freeUDPPort() throws -> UInt16 {
        let descriptor = socket(AF_INET, SOCK_DGRAM, 0)
        defer { close(descriptor) }
        let bound = withSocketAddress("127.0.0.1", port: 0) { Darwin.bind(descriptor, $0, $1) }
        XCTAssertEqual(bound, 0)
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        XCTAssertEqual(named, 0)
        return UInt16(bigEndian: address.sin_port)
    }

    @discardableResult
    private func withSocketAddress<Result>(
        _ host: String, port: UInt16, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Result
    ) -> Result {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr(host)
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    private func lanIPv4Address() -> String? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return nil }
        defer { freeifaddrs(first) }
        for interface in sequence(first: first, next: { $0?.pointee.ifa_next }) {
            guard let entry = interface?.pointee, let address = entry.ifa_addr,
                  address.pointee.sa_family == sa_family_t(AF_INET),
                  String(cString: entry.ifa_name).hasPrefix("en") else { continue }
            return address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                String(cString: inet_ntoa($0.pointee.sin_addr))
            }
        }
        return nil
    }
}
