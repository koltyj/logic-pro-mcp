/// Compares the track names before and after one track was added or deleted, to tell whether
/// Logic changed the track that was asked for.
enum TrackListChange: Equatable {
    /// Whether exactly this row is selected. A row whose selection could not be read (nil) may be
    /// selected too, and the command would then include it.
    static func isOnlySelection(_ row: Int, in selection: [Bool?]) -> Bool {
        selection.indices.contains(row) && selection.indices.allSatisfy { selection[$0] == ($0 == row) }
    }

    case create
    case duplicate(Int)
    case delete(Int)

    enum Outcome: Equatable {
        case pending
        case confirmed
        /// The list fits, but it also fits a change to a neighboring track with the same name.
        case sameName(String)
        /// Something else changed; the text says what.
        case other(String)
    }

    var row: Int? {
        switch self {
        case .create: nil
        case .duplicate(let row), .delete(let row): row
        }
    }

    func outcome(before: [String], after: [String]) -> Outcome {
        if before == after { return .pending }
        switch self {
        case .create:
            return Self.extraRows(in: after, comparedTo: before).isEmpty
                ? .other(Self.difference(before, after)) : .confirmed
        case .duplicate(let row):
            let added = Self.extraRows(in: after, comparedTo: before)
            if added.contains(row + 1) { return added.count == 1 ? .confirmed : .sameName(after[row + 1]) }
            guard let first = added.first else { return .other(Self.difference(before, after)) }
            return .other("added '\(after[first])' at track \(first), not below track \(row) ('\(before[row])')")
        case .delete(let row):
            let removed = Self.extraRows(in: before, comparedTo: after)
            if removed.contains(row) { return removed.count == 1 ? .confirmed : .sameName(before[row]) }
            guard let first = removed.first else { return .other(Self.difference(before, after)) }
            return .other("removed '\(before[first])' (track \(first)) instead of '\(before[row])' (track \(row))")
        }
    }

    /// Rows of `longer` that, taken out alone, leave exactly `shorter`.
    private static func extraRows(in longer: [String], comparedTo shorter: [String]) -> [Int] {
        guard longer.count == shorter.count + 1 else { return [] }
        return longer.indices.filter { row in
            longer[..<row] == shorter[..<row] && longer[(row + 1)...].elementsEqual(shorter[row...])
        }
    }

    private static func difference(_ before: [String], _ after: [String]) -> String {
        func list(_ names: [String], without others: [String]) -> String {
            var rest = others
            let extra = names.filter { name in
                guard let match = rest.firstIndex(of: name) else { return true }
                rest.remove(at: match)
                return false
            }
            return extra.isEmpty ? "none" : extra.map { "'\($0)'" }.joined(separator: ", ")
        }
        return "changed the track list from \(before.count) to \(after.count) tracks "
            + "(gone: \(list(before, without: after)); new: \(list(after, without: before)))"
    }
}
