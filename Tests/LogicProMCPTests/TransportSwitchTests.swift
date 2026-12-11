import MCP
import XCTest
@testable import LogicProMCP

/// Play, Stop and Record are only confirmed by Logic's own button state: MMC and
/// keyboard shortcuts are sent blind, and Logic ignores MMC unless it is set up
/// to receive it.
final class TransportSwitchTests: XCTestCase {
    func testAlreadyInTargetStatePressesNothing() {
        let button = FakeTransportButton(on: true)
        XCTAssertEqual(TransportSwitch.set(true, read: button.read, press: button.press), .already)
        XCTAssertEqual(button.presses, 0)
    }

    func testPressThatChangesStateIsConfirmed() {
        let button = FakeTransportButton(on: false)
        XCTAssertEqual(TransportSwitch.set(true, read: button.read, press: button.press), .changed)
        XCTAssertEqual(button.presses, 1)
    }

    func testPressThatLogicIgnoresFails() {
        let button = FakeTransportButton(on: false)
        button.ignoresPresses = true
        guard case .failed = TransportSwitch.set(true, read: button.read, press: button.press, attempts: 3) else {
            return XCTFail("a press that changes nothing must not be reported as success")
        }
    }

    func testUnreadableStateFailsWithoutPressing() {
        let button = FakeTransportButton(on: false)
        button.unreadable = true
        guard case .failed = TransportSwitch.set(true, read: button.read, press: button.press) else {
            return XCTFail("cannot confirm without a readback")
        }
        XCTAssertEqual(button.presses, 0)
    }

    func testRefusedPressFails() {
        let button = FakeTransportButton(on: false)
        button.refusesPresses = true
        guard case .failed = TransportSwitch.set(true, read: button.read, press: button.press) else {
            return XCTFail("a refused press must fail")
        }
    }

    func testStateThatChangesAfterADelayIsStillConfirmed() {
        let button = FakeTransportButton(on: false)
        button.lag = 2
        XCTAssertEqual(TransportSwitch.set(true, read: button.read, press: button.press, attempts: 5), .changed)
    }

    func testResultMessages() {
        XCTAssertTrue(TransportSwitch.result(.changed, what: "Playback", target: true).isSuccess)
        XCTAssertTrue(TransportSwitch.result(.already, what: "Playback", target: false).message.contains("already"))
        XCTAssertFalse(TransportSwitch.result(.failed("no"), what: "Playback", target: true).isSuccess)
    }
}

final class TransportRoutingTests: XCTestCase {
    /// When Accessibility can confirm the change, MMC must not be used: it would
    /// report an unverified "success" and stop the router before Accessibility runs.
    func testPlayStopRecordGoThroughAccessibilityBeforeMMC() async {
        for command in ["play", "stop", "record"] {
            let midi = CapturingChannel(id: .coreMIDI)
            let ax = CapturingChannel(id: .accessibility)
            let router = ChannelRouter()
            await router.register(midi)
            await router.register(ax)

            let result = await TransportDispatcher.handle(
                command: command, params: [:], router: router, cache: StateCache()
            )

            XCTAssertFalse(result.isError == true, command)
            let axCall = await ax.lastCall
            XCTAssertEqual(axCall?.operation, "transport.\(command)")
            let midiCall = await midi.lastCall
            XCTAssertNil(midiCall, "\(command) went to MMC although Accessibility succeeded")
        }
    }
}

private final class FakeTransportButton: @unchecked Sendable {
    var on: Bool
    var ignoresPresses = false
    var refusesPresses = false
    var unreadable = false
    /// Reads that still show the old state after a press.
    var lag = 0
    private(set) var presses = 0
    private var pending: Bool?

    init(on: Bool) { self.on = on }

    var read: () -> Bool? {
        { [unowned self] in
            guard !self.unreadable else { return nil }
            if let next = self.pending {
                if self.lag > 0 { self.lag -= 1 } else { self.on = next; self.pending = nil }
            }
            return self.on
        }
    }

    var press: () -> Bool {
        { [unowned self] in
            guard !self.refusesPresses else { return false }
            self.presses += 1
            if !self.ignoresPresses { self.pending = !self.on }
            return true
        }
    }
}
