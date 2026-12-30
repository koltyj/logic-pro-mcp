import MCP
import XCTest
@testable import LogicProMCP

/// Logic 13's tempo control is an AXSlider that ignores the value it is given:
/// each AXValue write moves the tempo one BPM toward it, and AXIncrement /
/// AXDecrement move it ten. These tests drive a fake with that behavior.
final class TempoStepperTests: XCTestCase {
    func testAlreadyAtTargetWritesNothing() {
        let slider = FakeSteppedSlider(value: 116, range: 5...990)
        XCTAssertEqual(TempoStepper.drive(to: 116, control: slider.control), .reached(116))
        XCTAssertEqual(slider.writes, 0)
    }

    func testSmallChangeStepsOneBpmAtATime() {
        let slider = FakeSteppedSlider(value: 121, range: 5...990)
        XCTAssertEqual(TempoStepper.drive(to: 116, control: slider.control), .reached(116))
        XCTAssertEqual(slider.fineMoves, 5)
        XCTAssertEqual(slider.coarseMoves, 0)
    }

    func testLargeChangeUsesCoarseStepsFirst() {
        let slider = FakeSteppedSlider(value: 60, range: 5...990)
        XCTAssertEqual(TempoStepper.drive(to: 175, control: slider.control), .reached(175))
        XCTAssertEqual(slider.coarseMoves, 11)
        XCTAssertEqual(slider.fineMoves, 5)
    }

    func testLargeDecreaseUsesCoarseStepsDown() {
        let slider = FakeSteppedSlider(value: 200, range: 5...990)
        XCTAssertEqual(TempoStepper.drive(to: 116, control: slider.control), .reached(116))
        XCTAssertEqual(slider.coarseMoves, 8)
        XCTAssertEqual(slider.fineMoves, 4)
    }

    func testFractionalTargetStopsAtClosestWholeBpm() {
        let slider = FakeSteppedSlider(value: 120, range: 5...990)
        guard case .closest(let value) = TempoStepper.drive(to: 116.5, control: slider.control) else {
            return XCTFail("a whole-BPM control cannot reach 116.5 exactly")
        }
        XCTAssertEqual(abs(value - 116.5), 0.5, accuracy: 0.0001)
        XCTAssertEqual(value, slider.value, "reported tempo must be what Logic shows")
    }

    func testNearestTempoRequiresAConfirmedCorrection() {
        func drive(accept: Bool, back: Double?) -> SteppedControl.Outcome {
            var value: Double? = 120
            let control = SteppedControl.Control(read: { value }, range: 5...990) { up, _ in
                if up {
                    value = 121
                    return true
                }
                if accept { value = back }
                return accept
            }
            return TempoStepper.drive(to: 120.2, control: control)
        }
        XCTAssertEqual(drive(accept: true, back: 120), .closest(120))
        XCTAssertEqual(drive(accept: false, back: 121), .failed(.refused(121)))
        XCTAssertEqual(drive(accept: true, back: nil), .failed(.unreadableAfterWrite))
        XCTAssertEqual(drive(accept: true, back: 121), .failed(.stuck(121)))
        XCTAssertEqual(drive(accept: true, back: 119), .failed(.stuck(119)))
    }

    func testMovingAwayWithoutCrossingTheTargetIsNotANearestStep() {
        var value = 120.0
        let control = SteppedControl.Control(read: { value }, range: 5...990) { up, _ in
            value += up ? -1 : 1
            return true
        }
        XCTAssertEqual(TempoStepper.drive(to: 121, control: control), .failed(.stuck(119)))
    }

    func testControlThatDoesNotMoveFails() {
        let slider = FakeSteppedSlider(value: 120, range: 5...990)
        slider.stuck = true
        XCTAssertEqual(TempoStepper.drive(to: 116, control: slider.control), .failed(.stuck(120)))
        guard case .error(let message) = TempoStepper.result(.failed(.stuck(120)), target: 116) else {
            return XCTFail("a write that changes nothing must not be reported as success")
        }
        XCTAssertTrue(message.contains("120"), message)
    }

    func testUnreadableControlFails() {
        let slider = FakeSteppedSlider(value: 120, range: 5...990)
        slider.unreadable = true
        XCTAssertEqual(TempoStepper.drive(to: 116, control: slider.control), .failed(.unreadable))
        XCTAssertEqual(slider.writes, 0)
    }

    func testTargetOutsideLogicsRangeFailsBeforeWriting() {
        let slider = FakeSteppedSlider(value: 120, range: 5...990)
        XCTAssertEqual(TempoStepper.drive(to: 995, control: slider.control), .failed(.outOfRange))
        XCTAssertEqual(slider.writes, 0)
    }

    func testTargetAcceptsBpmAndTempoKeys() {
        XCTAssertEqual(TempoStepper.target(from: ["bpm": "116.0"]), 116)
        XCTAssertEqual(TempoStepper.target(from: ["tempo": "128"]), 128)
        XCTAssertNil(TempoStepper.target(from: ["bpm": "fast"]))
        for raw in ["inf", "-inf", "nan", "1e400"] {
            XCTAssertNil(TempoStepper.target(from: ["bpm": raw]), raw)
        }
        XCTAssertNil(TempoStepper.target(from: [:]))
    }

    func testATempoTooLargeForAnIntegerIsRejectedInsteadOfCrashing() {
        let slider = FakeSteppedSlider(value: 120, range: 5...990)
        let result = TempoStepper.result(TempoStepper.drive(to: 1e300, control: slider.control), target: 1e300)
        XCTAssertFalse(result.isSuccess, result.message)
    }

    /// The slider lookup returns nothing once another project's window is in front.
    func testSwitchingProjectsMidChangeStopsTheRemainingSteps() {
        let original = FakeSteppedSlider(value: 120, range: 5...990)
        let control = SteppedControl.Control(
            read: { original.writes < 3 ? original.control.read() : nil },
            range: 5...990,
            step: { original.control.step($0, $1) }
        )
        let outcome = TempoStepper.drive(to: 200, control: control)
        XCTAssertEqual(outcome, .failed(.unreadableAfterWrite))
        XCTAssertEqual(original.writes, 3, "kept stepping after the original project was gone")
        XCTAssertFalse(TempoStepper.result(outcome, target: 200).isSuccess)
    }
}

final class LateAnswerTests: XCTestCase {
    /// A busy Logic can apply a write after the timeout. Calling that a refusal stops a tempo or
    /// rename that already happened and invites a second try.
    func testATimeoutIsNotARefusal() {
        XCTAssertTrue(AXHelpers.mayHaveActed(.success))
        XCTAssertTrue(AXHelpers.mayHaveActed(.cannotComplete))
        for refusal in [AXError.attributeUnsupported, .actionUnsupported, .invalidUIElement, .apiDisabled] {
            XCTAssertFalse(AXHelpers.mayHaveActed(refusal), "\(refusal.rawValue)")
        }
    }
}

final class TempoRoutingTests: XCTestCase {
    /// OSC is fire-and-forget: Logic ignores it unless it is set up as an OSC
    /// control surface, and the send still "succeeds". Tempo must never take it.
    func testSetTempoNeverGoesThroughOSC() async {
        let osc = CapturingChannel(id: .osc)
        let ax = CapturingChannel(id: .accessibility)
        let router = ChannelRouter()
        await router.register(osc)
        await router.register(ax)

        let result = await TransportDispatcher.handle(
            command: "set_tempo",
            params: ["tempo": .double(116)],
            router: router,
            cache: StateCache()
        )

        XCTAssertFalse(result.isError == true)
        let oscCall = await osc.lastCall
        XCTAssertNil(oscCall, "tempo was sent over OSC")
        let axCall = await ax.lastCall
        XCTAssertEqual(axCall?.operation, "transport.set_tempo")
        XCTAssertEqual(axCall.flatMap { TempoStepper.target(from: $0.params) }, 116)
    }
}

/// A set_tempo that arrives without a tempo must not touch the project. It used to default to
/// 120, so a caller that put `tempo` beside `command` instead of inside `params` reset the project.
final class SetTempoMissingTempoTests: XCTestCase {
    func testMissingTempoIsAnErrorThatShowsWhereTheTempoGoesAndReachesNoChannel() async {
        let router = ChannelRouter()
        let channel = CapturingChannel(id: .accessibility)
        await router.register(channel)
        let result = await TransportDispatcher.handle(
            command: "set_tempo", params: [:], router: router, cache: StateCache()
        )
        XCTAssertEqual(result.isError, true)
        guard case .text(let message, _, _)? = result.content.first else { return XCTFail("no message") }
        XCTAssertTrue(message.contains(#""params": {"tempo""#), message)
        let call = await channel.lastCall
        XCTAssertNil(call, "a request without a tempo still reached a channel")
    }
}

/// A Logic 13 slider: a fine step moves it one unit toward the target, a coarse step ten,
/// and it stops at its ends. `measure` maps its position to what the caller targets
/// (the position itself, or a fader's dB).
final class FakeSteppedSlider: @unchecked Sendable {
    var value: Double
    let range: ClosedRange<Double>
    var measure: (Double) -> Double = { $0 }
    var measuredRange: ClosedRange<Double>?
    var stuck = false
    var unreadable = false
    private(set) var fineMoves = 0
    private(set) var coarseMoves = 0
    var writes: Int { fineMoves + coarseMoves }

    init(value: Double, range: ClosedRange<Double>) {
        self.value = value
        self.range = range
    }

    var control: SteppedControl.Control {
        SteppedControl.Control(
            read: { [unowned self] in self.unreadable ? nil : self.measure(self.value) },
            range: measuredRange ?? range,
            step: { [unowned self] up, coarse in
                if coarse { self.coarseMoves += 1 } else { self.fineMoves += 1 }
                guard !self.stuck else { return true }
                let moved = self.value + (up ? 1 : -1) * (coarse ? 10 : 1)
                self.value = min(self.range.upperBound, max(self.range.lowerBound, moved))
                return true
            }
        )
    }
}

actor CapturingChannel: Channel {
    nonisolated let id: ChannelID
    private(set) var lastCall: (operation: String, params: [String: String])?

    let response: ChannelResult

    init(id: ChannelID, response: ChannelResult = .success("ok")) {
        self.id = id
        self.response = response
    }

    func start() async throws {}
    func stop() async {}

    func execute(operation: String, params: [String: String]) async -> ChannelResult {
        lastCall = (operation, params)
        return response
    }

    func healthCheck() async -> ChannelHealth { .healthy() }
}
