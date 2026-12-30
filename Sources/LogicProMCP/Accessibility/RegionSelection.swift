import ApplicationServices

/// Whether any region is selected. While the Tracks area is active, Logic selects a track's regions
/// along with the track, and its open color palette then colors those regions and leaves the track
/// alone (measured on Logic 13).
enum RegionSelection {
    case none
    case some
    /// Logic did not say for every region, or not in time.
    case unknown

    enum Item {
        case region(isSelected: Bool)
        /// It may be a selected region.
        case unread
        /// Lanes also hold buttons, which are never selected.
        case other
    }

    /// Look through the lanes, up to the first region that is selected or was not read.
    /// `children` is nil when Logic did not answer, as opposed to having none.
    static func scan<Element>(
        contents: Element, children: (Element) -> [Element]?, item: (Element) -> Item
    ) -> RegionSelection {
        guard let lanes = children(contents) else { return .unknown }
        for lane in lanes {
            guard let items = children(lane) else { return .unknown }
            for element in items {
                switch item(element) {
                case .region(isSelected: true): return .some
                case .unread: return .unknown
                case .region, .other: continue
                }
            }
        }
        return .none
    }

    /// One limit for a whole read. A read that runs out of time cannot rule out a selected region.
    static func limited(seconds: Double = 2, now: @escaping () -> Date = { Date() }, _ read: () -> RegionSelection) -> RegionSelection {
        (try? AXReadBudget.run(seconds: seconds, now: now, read).get()) ?? .unknown
    }

    /// Logic lists every region of the visible tracks, also those scrolled out of view.
    static func read(in window: AXUIElement) -> RegionSelection {
        limited {
            let contents = PaneSearch.first(in: AXHelpers.getChildren(window), children: AXHelpers.getChildren) { element in
                guard AXHelpers.getRole(element) == kAXGroupRole else { return .lookInside }
                let label = AXHelpers.getDescription(element)
                if AXLabels.tracksContents.matches(label) { return .found }
                return AXLabels.tracksHeader.matches(label) || AXLabels.mixer.matches(label) ? .skip : .lookInside
            }
            return contents.map { scan(contents: $0, children: children, item: item) } ?? .unknown
        }
    }

    private static func children(of element: AXUIElement) -> [AXUIElement]? {
        var raw: CFTypeRef?
        let result = AXReadBudget.call { AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &raw) }
        if result == .noValue { return [] }
        return result == .success ? raw as? [AXUIElement] : nil
    }

    private static func item(_ element: AXUIElement) -> Item {
        if let isSelected: Bool = AXHelpers.getAttribute(element, kAXSelectedAttribute) { return .region(isSelected: isSelected) }
        guard let role = AXHelpers.getRole(element) else { return .unread }
        return role == kAXLayoutItemRole ? .unread : .other
    }
}
