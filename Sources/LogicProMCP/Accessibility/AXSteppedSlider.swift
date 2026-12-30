import ApplicationServices
import Foundation

/// A Logic 13 AXSlider (tempo, volume fader, pan knob) as a `SteppedControl.Control`.
///
/// A fine step writes the neighbouring value (current ± 1). Logic moves one step
/// toward whatever is written, and a control that honoured the value would land
/// on the same neighbour, so the write is safe either way. A coarse step is
/// AXIncrement / AXDecrement (ten steps in Logic 13).
enum AXSteppedSlider {
    static func rawValue(_ slider: AXUIElement) -> Double? {
        AXValueExtractors.extractSliderValue(slider)
    }

    static func range(of slider: AXUIElement) -> ClosedRange<Double>? {
        guard let low = (AXHelpers.getAttribute(slider, kAXMinValueAttribute) as NSNumber?)?.doubleValue,
              let high = (AXHelpers.getAttribute(slider, kAXMaxValueAttribute) as NSNumber?)?.doubleValue,
              low <= high
        else { return nil }
        return low...high
    }

    static func valueDescription(_ slider: AXUIElement) -> String? {
        AXHelpers.getAttribute(slider, "AXValueDescription")
    }

    /// - Parameters:
    ///   - find: Locates the slider. Called for every read and write, because
    ///     Logic replaces the element after each change.
    ///   - range: What `measure` can report.
    ///   - measure: The slider in the caller's units; its AXValue by default.
    static func control(
        find: @escaping () -> AXUIElement?,
        range: ClosedRange<Double>,
        measure: @escaping (AXUIElement) -> Double? = { rawValue($0) }
    ) -> SteppedControl.Control {
        let find = { AXReadBudget.search(find) }
        func raw() -> Double? { find().flatMap(rawValue) }
        /// Logic shows a change within ~10 ms; allow 300 ms before calling it unchanged.
        func waitForChange(from before: Double) {
            let deadline = Date().addingTimeInterval(0.3)
            while Date() < deadline {
                if let now = raw(), now != before { return }
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        return SteppedControl.Control(
            read: { find().flatMap(measure) },
            range: range,
            step: { up, coarse in
                guard let slider = find(), let before = rawValue(slider) else { return false }
                let accepted = coarse
                    ? AXHelpers.performAction(slider, up ? kAXIncrementAction : kAXDecrementAction)
                    : AXHelpers.setAttribute(slider, kAXValueAttribute, NSNumber(value: before + (up ? 1 : -1)))
                guard accepted else { return false }
                waitForChange(from: before)
                return true
            }
        )
    }
}
