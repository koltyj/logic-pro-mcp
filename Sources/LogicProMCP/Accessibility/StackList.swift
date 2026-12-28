import CoreGraphics

/// Looks inside a track stack. Logic does not say which tracks are in one: only the stacks' own arrows
/// are indented. So this opens or closes the one stack in question, compares the lists, and puts it back.
/// Everything the visible list can settle is settled before that.
enum StackList {
    struct Row {
        /// Logic's own track number.
        let number: Int
        let name: String
        let header: StackKind.Header
        /// Nil for a track that is not a stack.
        var arrow: Arrow?
    }

    struct Arrow {
        let x: CGFloat
        let isOpen: Bool
    }

    struct Contents: Codable, Equatable {
        /// Logic's track numbers of the first and last track in the stack.
        let first: Int
        let last: Int
        /// The tracks to add that are in a stack already.
        let taken: [Int]
    }

    typealias Read = () async -> Result<[Row], AXFailure>
    /// Open or close the stack with this track number. Returns why it could not, or nil.
    typealias SetOpen = (_ number: Int, _ open: Bool) async -> String?

    static let summing = "is a summing stack, so nothing was changed. This command works only on folder stacks. "
        + "Do it in Logic: drag tracks in or out, or choose Track > Flatten Stack, which removes only the grouping "
        + "(plug-ins, fader, sends and routing stay, and one Undo restores the group)."

    /// Why this stack cannot be treated as a folder stack, or nil when its header proves that it is one.
    static func refusal(at index: Int, in rows: [Row]) -> StackKind.Refusal? {
        let others = rows.indices.filter { $0 != index }.map { rows[$0].header }
        switch StackKind.of(rows[index].header, among: others) {
        case .success(.folder): return nil
        case .success(.summing): return .init(message: "Track \(index) \(summing)", needsComparison: false)
        case .failure(let refusal):
            return .init(message: "Could not prove that stack \(index) is a folder stack, so nothing was changed. \(refusal.message)",
                         needsComparison: refusal.needsComparison)
        }
    }

    /// Prove that a stack is a folder. With every track inside closed stacks no other header shows the
    /// controls to compare with, so a closed stack is opened for that. Returns the stack, and whether it was opened.
    static func proveFolder(
        at index: Int, isolation: isolated (any Actor)? = #isolation, read: Read, setOpen: SetOpen
    ) async -> Result<(stack: Row, wasOpened: Bool), AXFailure> {
        let rows: [Row]
        switch await read() {
        case .success(let found): rows = found
        case .failure(let failure): return .failure(failure)
        }
        guard rows.indices.contains(index), let arrow = rows[index].arrow else {
            return .failure(AXFailure("Track \(index) is not a track stack"))
        }
        let stack = rows[index]
        guard let refusal = refusal(at: index, in: rows) else { return .success((stack, false)) }
        guard refusal.needsComparison, !arrow.isOpen else { return .failure(AXFailure(refusal.message)) }

        var reason = refusal.message
        if await setOpen(stack.number, true) == nil {
            switch await read() {
            case .failure(let failure): reason = failure.message
            case .success(let opened):
                guard isStill(stack, at: index, in: opened) else {
                    reason = moved
                    break
                }
                guard let refusal = Self.refusal(at: index, in: opened) else { return .success((stack, true)) }
                reason = refusal.message
            }
        }
        return .failure(AXFailure(await putBack(stack, open: false, setOpen: setOpen).map { "\(reason) \($0)" } ?? reason))
    }

    /// The tracks in a folder stack, and which of the tracks to add are in a stack already.
    static func contents(
        of index: Int, adding: [Int], isolation: isolated (any Actor)? = #isolation, read: Read, setOpen: SetOpen
    ) async -> Result<Contents, AXFailure> {
        let rows: [Row]
        switch await read() {
        case .success(let found): rows = found
        case .failure(let failure): return .failure(failure)
        }
        guard rows.indices.contains(index), let arrow = rows[index].arrow else {
            return .failure(AXFailure("Track \(index) is not a track stack"))
        }
        let nested = "so nothing was changed. This command does not work with stacks inside stacks; drag the tracks in Logic."
        let title = "Stack \(index) ('\(rows[index].name)')"
        guard isTopLevel(arrow, in: rows) else { return .failure(AXFailure("\(title) is inside another stack, \(nested)")) }
        if let next = rows[(index + 1)...].lazy.compactMap(\.arrow).first, !isTopLevel(next, in: rows) {
            return .failure(AXFailure("\(title) contains another stack, \(nested)"))
        }
        let refusal = refusal(at: index, in: rows)
        if let refusal, !refusal.needsComparison || arrow.isOpen { return .failure(AXFailure(refusal.message)) }

        let members: [Row], opened: [Row]
        switch await look(into: index, in: rows, read: read, setOpen: setOpen) {
        case .success(let found): (members, opened) = found
        case .failure(let failure): return .failure(failure)
        }
        if members.contains(where: { $0.arrow != nil }) { return .failure(AXFailure("\(title) contains another stack, \(nested)")) }
        if refusal != nil, let refusal = Self.refusal(at: index, in: opened) { return .failure(AXFailure(refusal.message)) }
        let numbers = members.map(\.number)
        // A track that Logic hides would be left out of the new stack.
        guard let last = numbers.last, last > rows[index].number, numbers == Array((rows[index].number + 1)...last),
              opened.first(where: { $0.number > last }).map({ $0.number == last + 1 }) ?? true else {
            return .failure(AXFailure("Could not count the tracks in stack \(index), so nothing was changed. Show any hidden tracks and try again."))
        }

        var inside: [Int: [Row]] = [:]
        var taken: [Int] = []
        for number in adding {
            // Only the nearest top-level stack above a track can hold it, and only while it is open.
            guard let row = rows.firstIndex(where: { $0.number == number }),
                  let holder = rows[..<row].lastIndex(where: { $0.arrow.map { isTopLevel($0, in: rows) } ?? false }),
                  rows[holder].arrow?.isOpen == true, holder != index else { continue }
            if inside[holder] == nil {
                switch await look(into: holder, in: rows, read: read, setOpen: setOpen) {
                case .success(let found): inside[holder] = found.inside
                case .failure(let failure): return .failure(failure)
                }
            }
            if inside[holder]?.contains(where: { $0.number == number }) == true { taken.append(number) }
        }
        taken += adding.filter { numbers.contains($0) }
        return .success(Contents(first: rows[index].number + 1, last: last, taken: taken))
    }

    /// Logic 13 indents a nested stack's arrow by 13 points, at every row height and header width.
    /// A nested stack only shows while the one around it does, so the leftmost arrow is at the top level.
    private static func isTopLevel(_ arrow: Arrow, in rows: [Row]) -> Bool {
        arrow.x < (rows.compactMap { $0.arrow?.x }.min() ?? arrow.x) + 6
    }

    /// The rows inside a stack, and the whole list while it is open.
    private static func look(
        into index: Int, in rows: [Row], isolation: isolated (any Actor)? = #isolation, read: Read, setOpen: SetOpen
    ) async -> Result<(inside: [Row], opened: [Row]), AXFailure> {
        let stack = rows[index], wasOpen = stack.arrow?.isOpen == true
        let problem = await setOpen(stack.number, !wasOpen)
        let other = problem == nil ? await read() : .success([])
        let left = await putBack(stack, open: wasOpen, setOpen: setOpen)
        if let left { return .failure(AXFailure(problem.map { "\(sentence($0)) \(left)" } ?? left)) }
        if let problem { return .failure(AXFailure("\(sentence(problem)) Nothing was changed.")) }
        return other.flatMap { other in
            let opened = wasOpen ? rows : other
            let closed = Set((wasOpen ? other : rows).map(\.number))
            guard isStill(stack, at: index, in: other) else { return .failure(AXFailure(moved)) }
            return .success((opened.filter { !closed.contains($0.number) }, opened))
        }
    }

    private static let moved = "The track list changed, so nothing was changed. Try again."

    /// Opening or closing a stack does not move it, so a stack in another row means that the user is
    /// changing the list too.
    private static func isStill(_ stack: Row, at index: Int, in rows: [Row]) -> Bool {
        rows.indices.filter { rows[$0].number == stack.number && rows[$0].name == stack.name } == [index]
    }

    static func sentence(_ message: String) -> String { message.hasSuffix(".") ? message : message + "." }

    /// Returns what the user has to do when the stack could not be put back.
    static func putBack(
        _ stack: Row, open: Bool, isolation: isolated (any Actor)? = #isolation, setOpen: SetOpen
    ) async -> String? {
        guard await setOpen(stack.number, open) != nil else { return nil }
        return "Stack '\(stack.name)' was \(open ? "open" : "closed") before and could not be \(open ? "opened" : "closed") again. "
            + "\(open ? "Open" : "Close") it in Logic. No track was changed."
    }
}
