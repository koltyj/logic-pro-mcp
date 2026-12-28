import ApplicationServices

/// Whether any region is selected. While the Tracks area is active, Logic selects a track's regions
/// along with the track, and its open color palette then colors those regions and leaves the track
/// alone (measured on Logic 13).
enum RegionSelection {
    case none
    case some
    /// Logic did not say for every region.
    case unknown

    /// `regions` holds one entry per region: selected, not selected, or not read.
    init(regions: [Bool?]) {
        if regions.contains(true) { self = .some } else { self = regions.contains(nil) ? .unknown : .none }
    }

    /// Logic lists every region of the visible tracks, also those scrolled out of view.
    static func read(in window: AXUIElement) -> RegionSelection {
        let contents = AXReadBudget.search {
            PaneSearch.first(in: AXHelpers.getChildren(window), children: AXHelpers.getChildren) { element in
                guard AXHelpers.getRole(element) == kAXGroupRole else { return .lookInside }
                let label = AXHelpers.getDescription(element)
                if AXLabels.tracksContents.matches(label) { return .found }
                return AXLabels.tracksHeader.matches(label) || AXLabels.mixer.matches(label) ? .skip : .lookInside
            }
        }
        guard let contents else { return .unknown }
        guard let lanes = children(of: contents) else { return .unknown }
        var regions: [Bool?] = []
        for lane in lanes {
            guard let items = children(of: lane) else { return .unknown }
            for item in items.map({ AXSnapshot.read($0, depth: 0) }) {
                // Lanes also hold buttons, which are never selected.
                if item.isSelected == true || item.role == kAXLayoutItemRole || item.role == nil {
                    regions.append(item.isSelected)
                }
            }
        }
        return RegionSelection(regions: regions)
    }

    /// Nil when Logic did not answer, as opposed to having none.
    private static func children(of element: AXUIElement) -> [AXUIElement]? {
        var raw: CFTypeRef?
        let result = AXReadBudget.call { AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &raw) }
        if result == .noValue { return [] }
        return result == .success ? raw as? [AXUIElement] : nil
    }
}
