import Foundation

/// Waits until the track list shows what the stack arrows say. After a stack opens or closes, Logic shows
/// the old rows for up to 0.23 seconds, all readable or with one dead row, while the arrow has already
/// turned (measured on Logic 13 with 42 to 100 rows).
enum SettledList {
    struct Row: Equatable {
        let label: String?
        /// Nil for a track that is not a stack.
        let isOpen: Bool?

        /// The first number in Logic's label: "Track 5 “Bass”", "Spur 5 „Bass“".
        var number: Int? {
            label.flatMap { Int($0.drop { !$0.isNumber }.prefix { $0.isNumber }) }
        }
    }

    /// An open stack is followed by its first track, so by the next number. A closed one skips its tracks.
    static func matchesArrows(_ rows: [Row]) -> Bool {
        rows.indices.allSatisfy { index in
            guard let isOpen = rows[index].isOpen else { return true }
            guard let number = rows[index].number else { return false }
            guard index + 1 < rows.count else { return !isOpen }
            return rows[index + 1].number.map { ($0 == number + 1) == isOpen } ?? false
        }
    }

    /// The list once it reads the same twice and fits its arrows. An empty stack, or one whose first track
    /// is hidden, never fits, so a list that stays the same for a second counts too. All reads together
    /// get `seconds`; `read` is told how many are left. A failed read is tried again, unless it timed out.
    static func wait<Element>(
        seconds: Double = 15, isolation: isolated (any Actor)? = #isolation, now: () -> Date = { Date() },
        read: (_ secondsLeft: Double) -> Result<[Element], AXFailure>, row: (Element) -> Row, pause: (Double) async -> Void
    ) async -> Result<[Element], AXFailure> {
        let deadline = now().addingTimeInterval(seconds)
        var failure: AXFailure?
        var previous: [Row]?
        var repeats = 0
        for attempt in 0...30 {
            if attempt > 0 { await pause(0.1) }
            if Task.isCancelled { return .failure(AXFailure("Cancelled")) }
            let left = deadline.timeIntervalSince(now())
            guard left > 0 else { break }
            let latest = read(left)
            switch latest {
            case .failure(let reason) where reason.isTimeout: return latest
            case .failure(let reason): (failure, previous, repeats) = (reason, nil, 0)
            case .success(let list):
                let rows = list.map(row)
                repeats = rows == previous ? repeats + 1 : 0
                (failure, previous) = (nil, rows)
                if repeats >= 10 || repeats >= 1 && matchesArrows(rows) { return latest }
            }
        }
        return .failure(failure ?? AXFailure("The track list keeps changing. Try again."))
    }
}
