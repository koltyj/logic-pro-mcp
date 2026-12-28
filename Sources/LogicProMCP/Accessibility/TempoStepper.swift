import Foundation

/// Drives a Logic control that moves in steps toward a target, and confirms the
/// result by reading Logic back.
///
/// Logic 13's tempo slider, volume faders and pan knobs all ignore the value an
/// AXValue write gives them: each write moves the control one step toward that
/// value, and AXIncrement / AXDecrement move it ten. Logic also rebuilds these
/// elements after a change, so live controls look the element up again for
/// every read and write.
enum SteppedControl {
    /// What the stepper needs from a control. Closures so tests can fake Logic.
    struct Control {
        /// The control's current value in the caller's units (BPM, fader position,
        /// dB...) as Logic shows it; nil when it cannot be read.
        let read: () -> Double?
        /// Values the control can show, in the same units.
        let range: ClosedRange<Double>
        /// Move one step (or ten when `coarse`) up or down. False when Logic refused it.
        let step: (_ up: Bool, _ coarse: Bool) -> Bool
    }

    struct Policy: Sendable {
        /// Use coarse steps while at least this far from the target.
        let coarseThreshold: Double
        /// Close enough to count as the target.
        let tolerance: Double
    }

    enum Failure: Equatable, Sendable {
        case outOfRange
        case unreadable
        case refused(Double)
        case unreadableAfterWrite
        case stuck(Double)
        case gaveUp(Double)
    }

    enum Outcome: Equatable, Sendable {
        /// Logic shows the requested value.
        case reached(Double)
        /// The target falls between two steps; Logic shows the nearer one.
        case closest(Double)
        case failed(Failure)
    }

    static func drive(
        to target: Double, control: Control, policy: Policy, maxSteps: Int = 400
    ) -> Outcome {
        guard control.range.contains(target) else { return .failed(.outOfRange) }
        guard var current = control.read() else { return .failed(.unreadable) }
        var coarseAllowed = true

        for _ in 0..<maxSteps {
            let distance = abs(target - current)
            if distance <= policy.tolerance { return .reached(current) }

            let up = target > current
            let coarse = coarseAllowed && distance >= policy.coarseThreshold
            guard control.step(up, coarse) else { return .failed(.refused(current)) }
            guard let next = control.read() else { return .failed(.unreadableAfterWrite) }
            let nextDistance = abs(target - next)

            if nextDistance < distance {
                current = next
                continue
            }
            if coarse {
                // Ten steps overshot (or did nothing): finish with single steps.
                coarseAllowed = false
                current = next
                continue
            }
            guard up ? next > target : next < target else { return .failed(.stuck(next)) }
            if nextDistance <= distance { return .closest(next) }
            guard control.step(!up, false) else { return .failed(.refused(next)) }
            guard let back = control.read() else { return .failed(.unreadableAfterWrite) }
            guard back == current else { return .failed(.stuck(back)) }
            return .closest(back)
        }
        return .failed(.gaveUp(current))
    }

    /// The explanation for a failure, in the control's own terms.
    static func message(
        for failure: Failure, target: Double, what: String, format: (Double) -> String
    ) -> String {
        switch failure {
        case .outOfRange:
            return "\(format(target)) is outside the range Logic's \(what) accepts. Nothing was changed."
        case .unreadable:
            return "Cannot read Logic's \(what), so a change could not be confirmed. Nothing was changed."
        case .refused(let value):
            return "Logic refused the change. Its \(what) is \(format(value))."
        case .unreadableAfterWrite:
            return "Cannot read Logic's \(what) after changing it. Check it before relying on it."
        case .stuck(let value):
            return "Logic's \(what) did not move toward \(format(target)). It is \(format(value))."
        case .gaveUp(let value):
            return "Gave up before reaching \(format(target)). Logic's \(what) is \(format(value))."
        }
    }
}

/// Tempo on top of `SteppedControl`: one BPM per step, ten per coarse step.
enum TempoStepper {
    static let policy = SteppedControl.Policy(coarseThreshold: 10, tolerance: 0.001)

    /// The requested tempo. The dispatcher sends `bpm`; `tempo` is accepted for direct callers.
    static func target(from params: [String: String]) -> Double? {
        guard let raw = params["bpm"] ?? params["tempo"],
              let value = Double(raw.trimmingCharacters(in: .whitespaces)),
              value.isFinite
        else { return nil }
        return value
    }

    static func drive(to target: Double, control: SteppedControl.Control) -> SteppedControl.Outcome {
        SteppedControl.drive(to: target, control: control, policy: policy)
    }

    /// Channel result for an outcome: success only when Logic's own readback agrees.
    static func result(_ outcome: SteppedControl.Outcome, target: Double) -> ChannelResult {
        switch outcome {
        case .reached(let bpm):
            return .success("Tempo set to \(format(bpm)) BPM (read back from Logic)")
        case .closest(let bpm):
            return .success(
                "Tempo set to \(format(bpm)) BPM, the nearest Logic's tempo control reaches to "
                    + "\(format(target)) BPM; it moves in whole BPM (read back from Logic)"
            )
        case .failed(let failure):
            return .error(SteppedControl.message(
                for: failure, target: target, what: "tempo", format: { "\(format($0)) BPM" }
            ))
        }
    }

    static func format(_ bpm: Double) -> String {
        guard bpm.magnitude < 1e15 else { return String(bpm) }  // Int(bpm) would trap
        return bpm == bpm.rounded() ? String(Int(bpm)) : String(format: "%.2f", bpm)
    }
}
