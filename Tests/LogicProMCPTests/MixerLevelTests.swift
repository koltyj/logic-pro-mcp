import MCP
import XCTest
@testable import LogicProMCP

/// Logic 13's volume fader is an AXSlider from 0 to 233 (173 is 0.0 dB) whose
/// AXValueDescription is the level in dB, written with the system's decimal
/// separator ("-1,1 dB"). Pan runs -64 (left) to 63 (right). Both move one
/// step per AXValue write and ten per AXIncrement / AXDecrement, like tempo.
final class MixerScaleTests: XCTestCase {
    func testFaderPositionFromNormalizedValue() {
        XCTAssertEqual(MixerScale.faderPosition(normalized: 0, range: 0...233), 0)
        XCTAssertEqual(MixerScale.faderPosition(normalized: 1, range: 0...233), 233)
        XCTAssertEqual(MixerScale.faderPosition(normalized: 173.0 / 233.0, range: 0...233), 173)
    }

    func testNormalizedValueFromFaderPosition() {
        XCTAssertEqual(MixerScale.normalizedFader(position: 173, range: 0...233), 173.0 / 233.0, accuracy: 1e-9)
        XCTAssertEqual(MixerScale.normalizedFader(position: 0, range: 0...233), 0)
        XCTAssertEqual(MixerScale.normalizedFader(position: 233, range: 0...233), 1)
    }

    func testPanPositionUsesLogicsAsymmetricRange() {
        XCTAssertEqual(MixerScale.panPosition(normalized: -1), -64)
        XCTAssertEqual(MixerScale.panPosition(normalized: 1), 63)
        XCTAssertEqual(MixerScale.panPosition(normalized: 0), 0)
        XCTAssertEqual(MixerScale.panPosition(normalized: -0.5), -32)
        XCTAssertEqual(MixerScale.panPosition(normalized: 0.5), 32)
    }

    func testNormalizedPanFromPosition() {
        XCTAssertEqual(MixerScale.normalizedPan(position: -64), -1)
        XCTAssertEqual(MixerScale.normalizedPan(position: 63), 1)
        XCTAssertEqual(MixerScale.normalizedPan(position: 0), 0)
    }

    func testDecibelsParseLogicsLocalizedText() {
        XCTAssertEqual(MixerScale.decibels(from: "0,0 dB"), 0)
        XCTAssertEqual(MixerScale.decibels(from: "-1,1 dB")!, -1.1, accuracy: 1e-9)
        XCTAssertEqual(MixerScale.decibels(from: "+3,5 dB")!, 3.5, accuracy: 1e-9)
        XCTAssertEqual(MixerScale.decibels(from: "\u{2212}12.0 dB")!, -12, accuracy: 1e-9)
        XCTAssertEqual(MixerScale.decibels(from: "-\u{221E} dB"), -.infinity)
        XCTAssertNil(MixerScale.decibels(from: "loud"))
        XCTAssertNil(MixerScale.decibels(from: nil))
    }
}

final class MixerSteppingTests: XCTestCase {
    /// A fader whose dB changes 0.1 per step near unity and 0.5 per step below position 100.
    private func fader(at position: Double) -> FakeSteppedSlider {
        let slider = FakeSteppedSlider(value: position, range: 0...233)
        slider.measure = { pos in pos >= 100 ? (pos - 173) * 0.1 : -7.3 - (100 - pos) * 0.5 }
        slider.measuredRange = -Double.infinity...6
        return slider
    }

    private func near(_ outcome: SteppedControl.Outcome, _ expected: Double, closest: Bool,
                      file: StaticString = #filePath, line: UInt = #line) {
        switch outcome {
        case .reached(let value) where !closest, .closest(let value) where closest:
            XCTAssertEqual(value, expected, accuracy: 1e-6, file: file, line: line)
        default:
            XCTFail("unexpected outcome \(outcome)", file: file, line: line)
        }
    }

    func testFaderReachesExactDecibels() {
        let slider = fader(at: 173)
        near(SteppedControl.drive(to: -3, control: slider.control, policy: MixerScale.decibelPolicy), -3, closest: false)
        XCTAssertEqual(slider.value, 143)
    }

    func testFaderStopsAtTheCloserSideWhenDecibelsFallBetweenSteps() {
        let slider = fader(at: 173)
        // Steps near -8 dB are -7.8 (pos 99) and -8.3 (pos 98): -7.8 is closer, so it steps back.
        near(SteppedControl.drive(to: -8, control: slider.control, policy: MixerScale.decibelPolicy), -7.8, closest: true)
        XCTAssertEqual(slider.value, 99)
    }

    func testOvershootingCoarseStepFallsBackToFineSteps() {
        let slider = fader(at: 90)   // -12.3 dB; a coarse step up lands on -7.3, past -10
        let eager = SteppedControl.Policy(coarseThreshold: 1, tolerance: 0.05)
        near(SteppedControl.drive(to: -10, control: slider.control, policy: eager), -9.8, closest: true)
    }

    func testPanStepsToPosition() {
        let slider = FakeSteppedSlider(value: 0, range: -64...63)
        XCTAssertEqual(SteppedControl.drive(to: -32, control: slider.control, policy: MixerScale.positionPolicy), .reached(-32))
        XCTAssertEqual(slider.coarseMoves, 3)
        XCTAssertEqual(slider.fineMoves, 2)
    }
}

final class MixerRoutingTests: XCTestCase {
    private func dispatch(_ command: String, _ params: [String: Value])
        async -> (result: CallTool.Result, osc: (operation: String, params: [String: String])?,
                  ax: (operation: String, params: [String: String])?) {
        let osc = CapturingChannel(id: .osc)
        let ax = CapturingChannel(id: .accessibility)
        let router = ChannelRouter()
        await router.register(osc)
        await router.register(ax)
        let result = await MixerDispatcher.handle(command: command, params: params, router: router, cache: StateCache())
        return (result, await osc.lastCall, await ax.lastCall)
    }

    func testVolumeNeverGoesThroughOSC() async {
        let call = await dispatch("set_volume", ["track": .int(1), "value": .double(0.5)])
        XCTAssertFalse(call.result.isError == true)
        XCTAssertNil(call.osc, "volume was sent over OSC")
        XCTAssertEqual(call.ax?.operation, "mixer.set_volume")
        XCTAssertEqual(call.ax?.params, ["track": "1", "value": "0.5"])
    }

    func testPanNeverGoesThroughOSC() async {
        let call = await dispatch("set_pan", ["track": .int(1), "value": .double(-0.25)])
        XCTAssertFalse(call.result.isError == true)
        XCTAssertNil(call.osc, "pan was sent over OSC")
        XCTAssertEqual(call.ax?.operation, "mixer.set_pan")
    }

    func testVolumeAcceptsDecibels() async {
        let call = await dispatch("set_volume", ["track": .int(1), "db": .double(-3)])
        XCTAssertFalse(call.result.isError == true)
        XCTAssertEqual(call.ax?.params, ["track": "1", "db": "-3.0"])
    }

    func testDecibelsAboveLogicsMaximumAreRejected() async {
        let call = await dispatch("set_volume", ["track": .int(1), "db": .double(9)])
        XCTAssertTrue(call.result.isError == true)
        XCTAssertNil(call.ax)
    }
}
