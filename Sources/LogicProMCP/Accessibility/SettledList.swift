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
    /// is hidden, never fits, so a list that stays the same for a second counts too.
    static func wait<Element>(
        isolation: isolated (any Actor)? = #isolation, read: () -> Result<[Element], AXFailure>, row: (Element) -> Row,
        pause: (Double) async -> Void
    ) async -> Result<[Element], AXFailure> {
        var latest = read()
        var previous = (try? latest.get())?.map(row)
        var repeats = 0
        for _ in 0..<30 {
            await pause(0.1)
            latest = read()
            let rows = (try? latest.get())?.map(row)
            repeats = rows != nil && rows == previous ? repeats + 1 : 0
            previous = rows
            if let rows, repeats >= 10 || repeats >= 1 && matchesArrows(rows) { return latest }
        }
        if case .failure = latest { return latest }
        return .failure(AXFailure("The track list keeps changing. Try again."))
    }
}
