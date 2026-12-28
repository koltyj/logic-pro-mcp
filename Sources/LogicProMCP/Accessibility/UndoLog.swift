import ApplicationServices

/// The end of Logic's Undo History list. Logic does not expose a track's color, but every color it
/// really changes adds a row here, and one that changes nothing does not (measured on Logic 13).
/// The menu title "Undo Change Track Color" cannot show that: it reads the same after a second color.
struct UndoLog: Equatable {
    /// Logic drops the oldest row once the list is full (100 rows by default), so the count alone
    /// can stay the same after a new step.
    let count: Int
    let current: [Int]
    let lastRows: [String]

    static let menuPath = ["Edit", "Undo History…"]
    private static let compared = 6

    static func window(of project: ProjectIdentity) -> AXUIElement? {
        guard let app = AXLogicProElements.appRoot() else { return nil }
        let windows: [AXUIElement] = AXHelpers.getAttribute(app, kAXWindowsAttribute) ?? []
        return windows.first { AXHelpers.getTitle($0) == "\(project.name) - Undo History" }
    }

    static func read(_ window: AXUIElement) -> UndoLog? {
        guard let table = AXHelpers.findDescendant(of: window, role: kAXTableRole, maxDepth: 4),
              let rows: [AXUIElement] = AXHelpers.getAttribute(table, kAXRowsAttribute), !rows.isEmpty else { return nil }
        let last = rows.suffix(compared).map { row in
            AXHelpers.findAllDescendants(of: row, role: kAXStaticTextRole, maxDepth: 2)
                .map { AXHelpers.getValue($0) as? String ?? "" }.joined(separator: "|")
        }
        guard last.allSatisfy({ !$0.isEmpty }) else { return nil }
        let current = rows.indices.suffix(compared).filter {
            (AXHelpers.getAttribute(rows[$0], kAXSelectedAttribute) as Bool?) == true
        }
        return UndoLog(count: rows.count, current: Array(current), lastRows: last)
    }
}
