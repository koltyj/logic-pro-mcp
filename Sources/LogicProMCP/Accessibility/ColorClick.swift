/// The last look before a color is clicked, and the click. The palette is shared by all open projects,
/// so the click lands in whichever project is in front. Nothing here can wait: a switch between a
/// check and the click would color the other project.
enum ColorClick {
    enum Refusal {
        case regionsSelected
        case regionsUnknown
        case projectChanged
        case paletteCovered
        case notSent
    }

    /// Returns why the click was not made, or nil. The regions take longest to read, so they come first.
    static func run(
        regions: () -> RegionSelection, isOriginalProject: () -> Bool, isPaletteOnTop: () -> Bool, click: () -> Bool
    ) -> Refusal? {
        switch regions() {
        case .none: break
        case .some: return .regionsSelected
        case .unknown: return .regionsUnknown
        }
        guard isOriginalProject() else { return .projectChanged }
        guard isPaletteOnTop() else { return .paletteCovered }
        return click() ? nil : .notSent
    }
}
