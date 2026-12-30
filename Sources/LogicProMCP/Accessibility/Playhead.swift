/// Playhead positions as bar.beat.division.tick. Logic 13's compact display shows only bar and
/// beat, so the rest is reported only when Logic shows it.
enum Playhead {
    static let axes = ["bar", "beat", "division", "tick"]

    /// The position from what each axis showed. Nil when bar or beat is hidden, or when any axis
    /// is there but could not be read: that is a failed read, not a shorter display.
    static func text(_ shown: [Reading<Int>]) -> String? {
        var parts: [Int] = []
        for axis in shown {
            switch axis {
            case .value(let number): parts.append(number)
            case .failed: return nil
            case .absent: return parts.count >= 2 ? parts.map(String.init).joined(separator: ".") : nil
            }
        }
        return parts.map(String.init).joined(separator: ".")
    }

    /// The answer after moving the playhead. `shown` holds the axes Logic displayed and confirmed.
    static func result(requested: [Int], shown: Set<String>) -> ChannelResult {
        let hidden = axes.filter { !shown.contains($0) }
        guard !hidden.isEmpty else {
            return .success("Playhead at \(requested.map(String.init).joined(separator: "."))")
        }
        let confirmed = zip(axes, requested).filter { shown.contains($0.0) }
            .map { "\($0.0) \($0.1)" }.joined(separator: ", ")
        return .unverified("Playhead at \(confirmed). Logic's display hides \(hidden.joined(separator: " and ")), "
            + "so the position within the beat is not confirmed.")
    }
}
