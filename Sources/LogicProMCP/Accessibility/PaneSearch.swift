import ApplicationServices

/// Finds one element in a window without walking all of it.
///
/// Every element visited costs round trips to Logic, and a pane such as the Browser can hold
/// thousands. Each pane is searched breadth-first. A container with more than `widest` children
/// is a list of content, so it is passed over, and no pane costs more than `limitPerPane` visits.
enum PaneSearch {
    enum Visit {
        case found
        case lookInside
        case skip
    }

    static func first<Element>(
        in panes: [Element], widest: Int = 60, limitPerPane: Int = 200,
        children: (Element) -> [Element], visit: (Element) -> Visit
    ) -> Element? {
        for pane in panes {
            var queue = [pane]
            var next = 0
            while next < min(queue.count, limitPerPane) {
                let element = queue[next]
                next += 1
                switch visit(element) {
                case .found: return element
                case .skip: continue
                case .lookInside:
                    let inside = children(element)
                    if inside.count <= widest { queue += inside }
                }
            }
        }
        return nil
    }
}

/// Finds the list of track headers. Closures so tests can fake Logic.
struct TrackListSearch<Element> {
    let children: (Element) -> [Element]
    let role: (Element) -> String?
    let description: (Element) -> String?
    let identifier: (Element) -> String?

    /// Roles whose contents are rows of data, never the track list.
    static var contentRoles: Set<String> { [kAXTableRole, kAXOutlineRole, kAXBrowserRole] }

    /// The header sits in the pane it is named after ("Tracks header" in "Tracks"). Only there may
    /// an outline stand in for it, as in older Logic versions: anywhere else an outline is the
    /// Browser or Library, and its rows would be reported as tracks.
    func find(in panes: [Element]) -> Element? {
        var tracks: [Element] = []
        var others: [Element] = []
        for pane in panes {
            let name = description(pane) ?? ""
            let isTracks = !name.isEmpty && AXLabels.tracksHeader.variants.contains { $0.hasPrefix(name) }
            if isTracks { tracks.append(pane) } else { others.append(pane) }
        }
        return first(in: tracks, orOutline: true) ?? first(in: others, orOutline: false)
    }

    private func first(in panes: [Element], orOutline: Bool) -> Element? {
        var outline: Element?
        let list = PaneSearch.first(in: panes, children: children) { element in
            let role = role(element)
            switch role {
            case kAXGroupRole where AXLabels.tracksHeader.matches(description(element)): return .found
            case kAXListRole where identifier(element) == "Track Headers": return .found
            case kAXScrollAreaRole where identifier(element) == "Tracks": return .found
            case kAXOutlineRole:
                if orOutline { outline = outline ?? element }
                return .skip
            default: return role.map(Self.contentRoles.contains) == true ? .skip : .lookInside
            }
        }
        return list ?? outline
    }
}
