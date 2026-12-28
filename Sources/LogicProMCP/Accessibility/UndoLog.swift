import ApplicationServices

/// Logic's Undo History list around its current step. Logic does not expose a track's color, but
/// every color it really changes adds a "Change Track Color" step here, and one that changes nothing
/// does not (measured on Logic 13). The Edit menu cannot show that: it reads the same after a second color.
struct UndoLog: Equatable {
    /// A row's texts without its number, which shifts when the list is full.
    typealias Step = [String]

    let count: Int
    /// The row Logic marks as the current state, or -1 when there is nothing to undo.
    let current: Int
    /// The rows from a few before the current one to the one after it.
    let steps: [Int: Step]

    static let menuPath = ["Edit", "Undo History…"]
    static let colorStep = "Change Track Color"
    static let regionColorStep = "Change Region Color"
    static let empty = UndoLog(count: 0, current: -1, steps: [:])
    static func nearby(_ current: Int, count: Int) -> Range<Int> {
        max(0, current - 5)..<max(0, min(count, current + 2))
    }

    enum Change {
        /// The list gained a color step, and that step is the current one.
        case recorded
        /// The same, but the step colored regions.
        case recordedForRegions
        case nothing
        /// The list changed, but not like that: an undo, a redo, or another edit.
        case other
    }

    static func change(from before: UndoLog, to after: UndoLog) -> Change {
        if before == after { return .nothing }
        guard let newest = after.steps[after.current],
              let isNew: Change = newest.contains(colorStep) ? .recorded
                : newest.contains(regionColorStep) ? .recordedForRegions : nil else { return .other }
        if after.current > before.current {
            let continuesFromBefore = before.current < 0
                ? after.current == 0
                : before.steps[before.current] != nil && after.steps[before.current] == before.steps[before.current]
            // A redo also moves forward, but onto a step that was already listed.
            let isUnlisted = after.current >= before.count
                || (before.steps[after.current].map { $0 != newest } ?? false)
            return continuesFromBefore && isUnlisted ? isNew : .other
        }
        // A full list drops its oldest step for each new one, so every step moves up.
        let isFull = before.count == after.count && before.current == before.count - 1 && after.current == before.current
        guard isFull else { return .other }
        let movedUp = (1..<5).contains { shift in
            let kept = after.steps.filter { $0.key <= after.current - shift && before.steps[$0.key + shift] != nil }
            return !kept.isEmpty && kept.allSatisfy { before.steps[$0.key + shift] == $0.value }
        }
        return movedUp ? isNew : .other
    }

    static func window(of project: ProjectIdentity) -> AXUIElement? {
        guard let app = AXLogicProElements.appRoot() else { return nil }
        let windows: [AXUIElement] = AXHelpers.getAttribute(app, kAXWindowsAttribute) ?? []
        return AXLogicProElements.windows(of: project, among: windows) {
            AXHelpers.getTitle($0)?.hasSuffix(" - Undo History") == true
        }.first
    }

    /// Nil when the list could not be read. An empty list is an answer: nothing has been done yet.
    static func read(_ window: AXUIElement) -> UndoLog? {
        guard let table = AXHelpers.findDescendant(of: window, role: kAXTableRole, maxDepth: 4) else { return nil }
        var raw: CFTypeRef?
        let result = AXReadBudget.call { AXUIElementCopyAttributeValue(table, kAXRowsAttribute as CFString, &raw) }
        if result == .noValue { return .empty }
        guard result == .success, let rows = raw as? [AXUIElement] else { return nil }
        let marked = rows.indices.filter { (AXHelpers.getAttribute(rows[$0], kAXSelectedAttribute) as Bool?) == true }
        guard marked.count <= 1 else { return nil }
        let current = marked.first ?? -1
        var steps: [Int: Step] = [:]
        for index in nearby(current, count: rows.count) {
            let texts = AXHelpers.findAllDescendants(of: rows[index], role: kAXStaticTextRole, maxDepth: 2)
                .map { AXHelpers.getValue($0) as? String }
            guard texts.count > 1, texts.allSatisfy({ $0 != nil }) else { return nil }
            steps[index] = texts.dropFirst().compactMap { $0 }
        }
        return UndoLog(count: rows.count, current: current, steps: steps)
    }
}
