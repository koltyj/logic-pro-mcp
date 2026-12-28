import Foundation

/// Conversions between the logic_mixer API's units and Logic 13's channel strip controls.
///
/// - The volume fader is an AXSlider with positions 0...233 (173 is 0.0 dB). Its
///   AXValueDescription is the level in dB, written with the system's decimal
///   separator: "-1,1 dB", "0,0 dB", "-∞ dB".
/// - The pan knob runs from -64 (hard left) to 63 (hard right).
///
/// The API keeps its documented units: volume 0.0-1.0 across the fader's travel,
/// pan -1.0 (left) to 1.0 (right). Reads report the same units, plus dB.
enum MixerScale {
    static let panLeft = -64.0
    static let panRight = 63.0

    /// Step control in fader or pan positions: exact, ten positions per coarse step.
    static let positionPolicy = SteppedControl.Policy(coarseThreshold: 10, tolerance: 0.001)
    /// Step control in dB. Logic shows dB to 0.1; a fader step is about 0.1 dB near
    /// unity and larger lower down, where a coarse step may overshoot and fall back.
    static let decibelPolicy = SteppedControl.Policy(coarseThreshold: 3, tolerance: 0.05)

    static func faderPosition(normalized: Double, range: ClosedRange<Double>) -> Double {
        let clamped = min(1, max(0, normalized))
        return (range.lowerBound + clamped * (range.upperBound - range.lowerBound)).rounded()
    }

    static func normalizedFader(position: Double, range: ClosedRange<Double>) -> Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return min(1, max(0, (position - range.lowerBound) / span))
    }

    static func panPosition(normalized: Double) -> Double {
        let clamped = min(1, max(-1, normalized))
        return (clamped >= 0 ? clamped * panRight : -clamped * panLeft).rounded()
    }

    static func normalizedPan(position: Double) -> Double {
        position >= 0 ? min(1, position / panRight) : max(-1, -position / panLeft)
    }

    /// Parse Logic's fader description ("-1,1 dB", "−12.0 dB", "-∞ dB") into dB.
    static func decibels(from description: String?) -> Double? {
        guard var text = description?.trimmingCharacters(in: .whitespaces) else { return nil }
        guard text.lowercased().hasSuffix("db") else { return nil }
        text = String(text.dropLast(2)).trimmingCharacters(in: .whitespaces)
        text = text.replacingOccurrences(of: "\u{2212}", with: "-").replacingOccurrences(of: ",", with: ".")
        if text.contains("\u{221E}") || text.lowercased().contains("inf") {
            return text.hasPrefix("-") ? -.infinity : .infinity
        }
        return Double(text)
    }

    static func formatDecibels(_ db: Double) -> String {
        if db == -.infinity { return "-inf dB" }
        return String(format: "%.1f dB", db)
    }
}
