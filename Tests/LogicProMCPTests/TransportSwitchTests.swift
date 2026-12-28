import MCP
import XCTest
@testable import LogicProMCP

/// Play, Stop and Record are only confirmed by Logic's own button state: MMC and
/// keyboard shortcuts are sent blind, and Logic ignores MMC unless it is set up
/// to receive it.
final class TransportSwitchTests: XCTestCase {
    func testOnlyTwoOffStatesConfirmStop() {
        XCTAssertEqual(TransportSwitch.active(play: false, record: false), false)
        XCTAssertEqual(TransportSwitch.active(play: nil, record: true), true)
        XCTAssertEqual(TransportSwitch.active(play: true, record: nil), true)
        XCTAssertNil(TransportSwitch.active(play: false, record: nil))
        XCTAssertNil(TransportSwitch.active(play: nil, record: false))
        XCTAssertNil(TransportSwitch.active(play: nil, record: nil))
    }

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

    func testPressThatLogicIgnoresRemainsUnconfirmed() {
        let button = FakeTransportButton(on: false)
        button.ignoresPresses = true
        guard case .unconfirmed = TransportSwitch.set(true, read: button.read, press: button.press, seconds: 0.05) else {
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
        XCTAssertEqual(TransportSwitch.set(true, read: button.read, press: button.press, seconds: 1), .changed)
    }

    func testResultMessages() {
        XCTAssertTrue(TransportSwitch.result(.changed, what: "Playback", target: true).isSuccess)
        XCTAssertTrue(TransportSwitch.result(.already, what: "Playback", target: false).message.contains("already"))
        XCTAssertFalse(TransportSwitch.result(.failed("no"), what: "Playback", target: true).isSuccess)
    }
}

final class TransportRoutingTests: XCTestCase {
    func testStopDoesNotStartPlaybackWhenOnlyPlayIsReadableAndOff() async {
        let outcome = TransportSwitch.set(false, read: {
            TransportSwitch.active(play: false, record: nil)
        }, press: {
            XCTFail("Stop must not be pressed blindly")
            return false
        })
        let ax = TransportSwitch.result(outcome, what: "Playback", target: false)
        let router = ChannelRouter()
        await router.register(CapturingChannel(id: .accessibility, response: ax))
        await router.register(CapturingChannel(id: .cgEvent, response: .success("Space started playback")))
        let result = await router.route(operation: "transport.stop")
        XCTAssertFalse(result.isSuccess, result.message)
    }

    func testFallbackIsSafeOnlyBeforeTheTransportPress() async {
        for command in ["play", "stop", "record"] {
            let target = command != "stop"
            for accepted in [false, true] {
                var state: Bool? = !target
                let outcome = TransportSwitch.set(target, read: { state }, press: {
                    if accepted { state = nil }
                    return accepted
                }, settle: {}, seconds: 0.01)
                let ax = TransportSwitch.result(outcome, what: command, target: target)
                let router = ChannelRouter()
                await router.register(CapturingChannel(id: .accessibility, response: ax))
                let next = CapturingChannel(id: command == "record" ? .coreMIDI : .cgEvent, response: .success("toggle sent"))
                await router.register(next)
                let result = await router.route(operation: "transport.\(command)")
                let fallback = await next.lastCall
                if accepted {
                    XCTAssertNil(fallback, "A second toggle can undo \(command)")
                    XCTAssertFalse(result.isSuccess, "Cannot confirm \(command) after losing readback")
                } else {
                    XCTAssertEqual(result.message, "toggle sent", "A refused press should allow fallback")
                }
            }
        }
    }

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
