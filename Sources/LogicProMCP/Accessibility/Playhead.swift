/// Playhead positions as bar.beat.division.tick. Logic 13's compact display shows only bar and
/// beat, so the rest is reported only when Logic shows it.
enum Playhead {
    static let axes = ["bar", "beat", "division", "tick"]

    static func text(bar: Int?, beat: Int?, division: Int?, tick: Int?) -> String? {
        guard let bar, let beat else { return nil }
        var parts = [bar, beat]
        if let division {
            parts.append(division)
            if let tick { parts.append(tick) }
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
