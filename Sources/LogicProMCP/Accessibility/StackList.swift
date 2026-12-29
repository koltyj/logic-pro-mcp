import CoreGraphics

/// The track list and the few things stack commands do to it.
protocol StackRail: Actor {
    /// Read until it is the same twice: while a stack opens or closes, Logic lists only some of the tracks.
    func stackRows() async -> Result<[StackList.Row], AXFailure>
    /// Why Logic would not take a selection of these tracks now, or nil.
    func selectionProblem(_ tracks: [TrackID]) async -> String?
    func setStack(_ stack: TrackID, open: Bool) async -> RowPress.Outcome
    func flattenFolder(_ stack: TrackID) async -> StackList.Flattened
    func createFolder(of tracks: [TrackID], named name: String) async -> StackList.Created
    /// Undo the last step if it is a flatten. Returns whether the stack is back.
    func undoFlatten(of stack: TrackID) async -> Bool
}

/// Changes folder stacks. Logic does not say which tracks are in a stack: only the stacks' own arrows are
/// indented. So a stack is opened to see what it holds, and closed once to count its tracks. Tracks are
/// followed by number and name, which stay the same while the user opens or closes other stacks.
enum StackList {
    struct Row {
        /// Logic's own track number.
        let number: Int
        let name: String
        let header: StackKind.Header
        /// Nil for a track that is not a stack.
        var arrow: Arrow?
        var id: TrackID { TrackID(number: number, name: name) }
    }

    struct Arrow {
        let x: CGFloat
        let isOpen: Bool
    }

    enum Flattened {
        case done
        case refused(String)
        case unconfirmed(String)
    }

    enum Created {
        /// create_stack's answer.
        case done(String)
        case unnamed(String)
        case failed(String)
    }

    /// A folder stack that is open now, without a stack inside it.
    private struct Folder {
        let stack: Row
        /// The whole list, with the stack open.
        let rows: [Row]
        /// The whole list from before, when it had to be opened.
        let closed: [Row]?
    }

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

    // MARK: - Commands

    static func flatten<Rail: StackRail>(at index: Int, on rail: isolated Rail) async -> ChannelResult {
        let folder: Folder
        switch await openFolder(at: index, in: await rail.stackRows(), on: rail) {
        case .success(let found): folder = found
        case .failure(let failure): return .error(failure.message)
        }
        switch await rail.flattenFolder(folder.stack.id) {
        case .done: return .success("{\"flattened\":\(index)}")
        case .unconfirmed(let reason): return .terminal(reason)
        case .refused(let reason): return await refuse(reason, folder, on: rail)
        }
    }

    /// Logic has no command that moves a track into or out of a stack, so this flattens the folder and
    /// stacks the new set of tracks again. Everything that needs is checked before the first change.
    static func change<Rail: StackRail>(
        at index: Int, adding: [Int], removing: [Int], on rail: isolated Rail
    ) async -> ChannelResult {
        let start = await rail.stackRows()
        guard case .success(let rows) = start else { return .error(start.failureMessage) }
        guard rows.indices.contains(index), let arrow = rows[index].arrow else { return .error("Track \(index) is not a track stack") }
        if let bad = (adding + removing).first(where: { !rows.indices.contains($0) || $0 == index }) {
            return .error("Track \(bad) cannot be moved in or out of stack \(index)")
        }
        if let nested = adding.first(where: { rows[$0].arrow != nil }) {
            return .error("Track \(nested) is a stack, and this command does not work with stacks inside stacks. To move tracks from it, open it in Logic, read logic://tracks for their indices, and try again.")
        }
        func outsider(_ track: Int) -> String {
            "Track \(track) ('\(rows[track].name)') is not in stack \(index). Open the stack in Logic and read logic://tracks for the indices of its tracks."
        }
        // The tracks of a closed stack are not in the list, so a track that is cannot be one of them.
        if let track = removing.first, !arrow.isOpen { return .error(outsider(track)) }
        if let problem = await rail.selectionProblem((adding + removing).map { rows[$0].id }) { return .error(problem) }

        let folder: Folder
        switch await openFolder(at: index, in: start, on: rail) {
        case .success(let found): folder = found
        case .failure(let failure): return .error(failure.message)
        }
        let members: [Row]
        switch await contents(of: folder, on: rail) {
        case .success(let found): members = found
        case .failure(let failure): return await refuse(failure.message, folder, on: rail)
        }
        let inside = Set(members.map(\.id))
        if let track = removing.first(where: { !inside.contains(rows[$0].id) }) { return await refuse(outsider(track), folder, on: rail) }
        for track in adding {
            let isTaken: Bool
            if inside.contains(rows[track].id) {
                isTaken = true
            } else {
                switch await isInStack(rows[track].id, folder, on: rail) {
                case .success(let answer): isTaken = answer
                case .failure(let failure): return await refuse(failure.message, folder, on: rail)
                }
            }
            if isTaken {
                return await refuse("Track \(track) ('\(rows[track].name)') is already in a stack. Take it out with stack_remove first.", folder, on: rail)
            }
        }
        let removed = Set(removing.map { rows[$0].id })
        let wanted = (members.filter { !removed.contains($0.id) } + adding.map { rows[$0] }).sorted { $0.number < $1.number }
        guard !wanted.isEmpty else {
            return await refuse("That would leave stack \(index) empty. Use flatten_stack to remove the stack.", folder, on: rail)
        }
        // Flattening leaves the stack's strip in the Mixer (measured on Logic 13), and the tracks are selected there.
        guard !wanted.contains(where: { $0.name == folder.stack.name }) else {
            return await refuse("Stack \(index) and one of its tracks are both called '\(folder.stack.name)', so it could not be built again and nothing was changed. "
                + "Rename one of them and try again.", folder, on: rail)
        }
        if let problem = await rail.selectionProblem([folder.stack.id] + wanted.map(\.id)) { return await refuse(problem, folder, on: rail) }

        switch await rail.flattenFolder(folder.stack.id) {
        case .done: break
        case .refused(let reason): return await refuse(reason, folder, on: rail)
        case .unconfirmed(let reason): return .terminal(reason)
        }
        // Flattening removes the stack's own track, so every later number is one lower.
        let loose = wanted.map { TrackID(number: $0.number > folder.stack.number ? $0.number - 1 : $0.number, name: $0.name) }
        switch await rail.createFolder(of: loose, named: folder.stack.name) {
        case .done(let answer): return .success(answer)
        case .unnamed(let reason):
            return .terminal("The tracks were moved, but the rebuilt stack could not be named '\(folder.stack.name)' again: \(reason)")
        case .failed(let reason):
            let what = "Flattened stack '\(folder.stack.name)' but could not rebuild it: \(sentence(reason))"
            guard await rail.undoFlatten(of: folder.stack.id) else {
                return .terminal("\(what) Its tracks may be loose now. Choose Edit > Undo in Logic until '\(folder.stack.name)' is back.")
            }
            return await refuse("\(what) The flatten was undone, so the stack is back.", folder, on: rail)
        }
    }

    // MARK: - Looking inside

    /// Open a stack if it is closed, and prove that it is a folder without a stack inside it.
    /// What the visible list can settle is settled before that. After a failure the stack is as it was.
    private static func openFolder<Rail: StackRail>(
        at index: Int, in list: Result<[Row], AXFailure>, on rail: isolated Rail
    ) async -> Result<Folder, AXFailure> {
        guard case .success(let rows) = list else { return .failure(AXFailure(list.failureMessage)) }
        guard rows.indices.contains(index), let arrow = rows[index].arrow else {
            return .failure(AXFailure("Track \(index) is not a track stack"))
        }
        let stack = rows[index]
        let nested = "so nothing was changed. This command does not work with stacks inside stacks; drag the tracks in Logic."
        let title = "Stack \(index) ('\(stack.name)')"
        func problem(_ rows: [Row], at row: Int) -> StackKind.Refusal? {
            guard rows[row].arrow.map({ isTopLevel($0, in: rows) }) == true else {
                return .init(message: "\(title) is inside another stack, \(nested)", needsComparison: false)
            }
            if let next = rows[(row + 1)...].lazy.compactMap(\.arrow).first, !isTopLevel(next, in: rows) {
                return .init(message: "\(title) contains another stack, \(nested)", needsComparison: false)
            }
            return refusal(at: row, in: rows)
        }
        let first = problem(rows, at: index)
        // With every track inside closed stacks, only opening one shows a header to compare with.
        if let first, !first.needsComparison || arrow.isOpen { return .failure(AXFailure(first.message)) }
        if let problem = await rail.selectionProblem([stack.id]) { return .failure(AXFailure(problem)) }
        if arrow.isOpen { return .success(Folder(stack: stack, rows: rows, closed: nil)) }

        if let failure = unset(await rail.setStack(stack.id, open: true), stack, open: true) { return .failure(AXFailure(failure)) }
        let opened = await rail.stackRows()
        let reason: String
        switch opened {
        case .failure(let failure): reason = failure.message
        case .success(let now):
            guard let row = position(of: stack.id, in: now) else {
                reason = moved
                break
            }
            guard let problem = problem(now, at: row) else { return .success(Folder(stack: stack, rows: now, closed: rows)) }
            reason = problem.message
        }
        return .failure(AXFailure(await putBack(stack, open: false, on: rail).map { "\(sentence(reason)) \($0)" } ?? reason))
    }

    /// The tracks in an open folder. While it is closed they are the numbers it skips, up to the next row,
    /// whatever the user does with other stacks at the same moment.
    private static func contents<Rail: StackRail>(of folder: Folder, on rail: isolated Rail) async -> Result<[Row], AXFailure> {
        let closed: [Row]
        if let known = folder.closed {
            closed = known
        } else {
            switch await closing(folder.stack, on: rail) {
            case .success(let rows): closed = rows
            case .failure(let failure): return .failure(failure)
            }
        }
        guard position(of: folder.stack.id, in: closed) != nil else { return .failure(AXFailure(moved)) }
        let first = folder.stack.number + 1
        let end = closed.map(\.number).filter { $0 >= first }.min() ?? .max
        let members = folder.rows.filter { (first..<max(first, end)).contains($0.number) }
        // A track that Logic hides would be left out of the new stack.
        guard !members.isEmpty, members.enumerated().allSatisfy({ $1.number == first + $0 && $1.arrow == nil }),
              end == .max || end == first + members.count else {
            return .failure(AXFailure("Could not count the tracks in stack '\(folder.stack.name)', so nothing was changed. Show any hidden tracks and try again."))
        }
        return .success(members)
    }

    /// Whether a track is in another stack. Only the nearest top-level stack above it can hold it, and only while it is open.
    private static func isInStack<Rail: StackRail>(_ track: TrackID, _ folder: Folder, on rail: isolated Rail) async -> Result<Bool, AXFailure> {
        guard let row = position(of: track, in: folder.rows) else { return .failure(AXFailure(moved)) }
        guard let holder = folder.rows[..<row].last(where: { $0.arrow.map { isTopLevel($0, in: folder.rows) } ?? false }),
              holder.id != folder.stack.id, holder.arrow?.isOpen == true else { return .success(false) }
        return await closing(holder, on: rail).map { position(of: track, in: $0) == nil }
    }

    /// The list while an open stack is closed. It is open again afterwards.
    private static func closing<Rail: StackRail>(_ stack: Row, on rail: isolated Rail) async -> Result<[Row], AXFailure> {
        if let failure = unset(await rail.setStack(stack.id, open: false), stack, open: false) { return .failure(AXFailure(failure)) }
        let rows = await rail.stackRows()
        if let left = await putBack(stack, open: true, on: rail) { return .failure(AXFailure(left)) }
        return rows
    }

    /// Logic 13 indents a nested stack's arrow by 13 points, at every row height and header width.
    /// A nested stack only shows while the one around it does, so the leftmost arrow is at the top level.
    private static func isTopLevel(_ arrow: Arrow, in rows: [Row]) -> Bool {
        arrow.x < (rows.compactMap { $0.arrow?.x }.min() ?? arrow.x) + 6
    }

    private static func position(of track: TrackID, in rows: [Row]) -> Int? {
        let found = rows.indices.filter { rows[$0].id == track }
        return found.count == 1 ? found[0] : nil
    }

    // MARK: - Answers

    private static let moved = "The track list changed, so nothing was changed. Try again."

    static func sentence(_ message: String) -> String { message.hasSuffix(".") ? message : message + "." }

    private static func refuse<Rail: StackRail>(_ reason: String, _ folder: Folder, on rail: isolated Rail) async -> ChannelResult {
        guard folder.closed != nil, let left = await putBack(folder.stack, open: false, on: rail) else { return .error(reason) }
        return .error("\(sentence(reason)) \(left)")
    }

    /// Why a stack is not open or closed as wanted, or nil.
    private static func unset(_ outcome: RowPress.Outcome, _ stack: Row, open: Bool) -> String? {
        switch outcome {
        case .already, .done: nil
        case .notSent(let reason): "Could not \(open ? "open" : "close") stack '\(stack.name)': \(sentence(reason)) Nothing was changed."
        case .unconfirmed: unconfirmed(stack.name, open: open)
        }
    }

    static func unconfirmed(_ name: String, open: Bool) -> String {
        "Clicked the arrow of stack '\(name)', but it does not show as \(open ? "open" : "closed"), so it can't be confirmed what the click did. "
            + "Check that stack and the tracks around it in Logic."
    }

    /// Returns what the user has to do when the stack could not be put back.
    private static func putBack<Rail: StackRail>(_ stack: Row, open: Bool, on rail: isolated Rail) async -> String? {
        let outcome = await rail.setStack(stack.id, open: open)
        if outcome.isSet { return nil }
        return "Stack '\(stack.name)' was \(open ? "open" : "closed") before and could not be \(open ? "opened" : "closed") again. "
            + (outcome == .unconfirmed ? unconfirmed(stack.name, open: open) : "\(open ? "Open" : "Close") it in Logic.")
    }
}

private extension Result where Failure == AXFailure {
    var failureMessage: String {
        if case .failure(let failure) = self { failure.message } else { "" }
    }
}
