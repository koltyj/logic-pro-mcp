import ApplicationServices
import Foundation

/// Logic Pro-specific AX element finders.
/// Navigates from the app root to known UI regions using role/title/structure heuristics.
/// Logic Pro's AX tree structure may change between versions; these are best-effort.
enum AXLogicProElements {
    /// Get the root AX element for Logic Pro. Returns nil if not running.
    static func appRoot() -> AXUIElement? {
        guard let pid = ProcessUtils.logicProPID() else { return nil }
        return AXHelpers.axApp(pid: pid)
    }

    /// Get the window every element lookup starts from.
    ///
    /// `AXMainWindow` is the right answer when there is one, but Logic Pro
    /// stops publishing it once the app is no longer active: the attribute
    /// answers kAXErrorNoValue (-25212) and the project window reports
    /// `AXMain = false`, while `AXWindows` still lists it perfectly well.
    /// Every element finder in this file goes through here, so returning nil
    /// in that state takes the whole Accessibility channel down — and because
    /// the router falls through to a channel that cannot verify anything,
    /// `set_tempo` then answers "sent via OSC" while the tempo never moves.
    /// Logic Pro not being frontmost is the normal case for a background
    /// server, so fall back rather than give up.
    static func mainWindow() -> AXUIElement? {
        guard let app = appRoot() else { return nil }
        if let main: AXUIElement = AXHelpers.getAttribute(app, kAXMainWindowAttribute), isProjectWindow(main) {
            return main
        }
        // The focused window only counts if it is a project window. Logic Pro
        // raises alerts on its own — "The last selected audio interface is not
        // available" appears at launch whenever an interface is unplugged — and
        // an alert takes focus with subrole AXDialog. Taking it at its word
        // sent every lookup into a window with two labels and two buttons, and
        // set_tempo answered "sent via OSC" for a tempo that never moved.
        if let focused: AXUIElement = AXHelpers.getAttribute(app, kAXFocusedWindowAttribute),
           isProjectWindow(focused) {
            return focused
        }
        let windows: [AXUIElement] = AXHelpers.getAttribute(app, kAXWindowsAttribute) ?? []
        let candidates = windows.filter(isProjectWindow)
        return candidates.count == 1 ? candidates[0] : nil
    }

    /// Whether a window can hold the Control Bar and the track area.
    /// Alerts and sheets report AXDialog (measured on Logic Pro 12.2).
    private static func isProjectWindow(_ window: AXUIElement) -> Bool {
        AXHelpers.getSubrole(window) == (kAXStandardWindowSubrole as String)
    }

    static func documentURL(of window: AXUIElement) -> URL? {
        guard let document: String = AXHelpers.getAttribute(window, kAXDocumentAttribute),
              let url = URL(string: document), url.isFileURL else { return nil }
        return url.standardizedFileURL.resolvingSymlinksInPath()
    }

    /// Logic marks unsaved changes on the window's close button, not on the window (measured on Logic 13).
    static func hasUnsavedChanges(_ window: AXUIElement) -> Bool? {
        let close: AXUIElement? = AXHelpers.getAttribute(window, kAXCloseButtonAttribute)
        return close.flatMap { AXHelpers.getAttribute($0, kAXEditedAttribute) }
    }

    static func isMainWindow(_ window: AXUIElement) -> Bool {
        guard let current = mainWindow() else { return false }
        return CFEqual(current, window)
    }

    // MARK: - Transport

    /// Where Control Bar buttons live. In Logic 13 that is an AXToolbar. Its window also has a
    /// "Control Bar" group whose Mixer and Inspector buttons sit off screen and ignore a press, so
    /// the toolbar comes first. Logic 12 has only the group.
    static func transportContainers(in window: AXUIElement? = mainWindow()) -> [AXUIElement] {
        guard let window else { return [] }
        let children = AXHelpers.getChildren(window)
        var containers: [AXUIElement] = []
        var toolbar: AXUIElement?
        for child in children {
            switch AXHelpers.getRole(child) {
            case kAXGroupRole where containers.isEmpty && AXLabels.controlBar.matches(AXHelpers.getDescription(child)):
                containers.append(child)
            case kAXToolbarRole: toolbar = toolbar ?? child
            default: break
            }
        }
        if let toolbar { containers.insert(toolbar, at: 0) }
        if !containers.isEmpty { return containers }
        let legacy = AXReadBudget.search {
            PaneSearch.first(in: children, limitPerPane: 30, children: AXHelpers.getChildren) { element in
                let role = AXHelpers.getRole(element)
                if role == kAXGroupRole, AXHelpers.getIdentifier(element) == "Transport" { return .found }
                return role.map(TrackListSearch<AXUIElement>.contentRoles.contains) == true ? .skip : .lookInside
            }
        }
        return legacy.map { [$0] } ?? []
    }

    /// The container that holds Play, or the first one when Play is hidden, with all its controls.
    static func transportBar() -> AXSnapshot? {
        let containers = transportContainers().map { AXSnapshot.read($0, depth: transportSearchDepth) }
        return containers.first { container in
            container.descendants(role: kAXCheckBoxRole).contains {
                AXLabels.play.matches($0.label) || $0.identifier == "controlBar/playButton"
            }
        } ?? containers.first
    }

    static func getTransportBar() -> AXUIElement? {
        transportBar()?.element
    }

    private static func searchTransport(
        in window: AXUIElement?, where matches: (AXUIElement) -> Bool
    ) -> AXUIElement? {
        for container in transportContainers(in: window) {
            if let hit = AXHelpers.findDescendant(of: container, maxDepth: transportSearchDepth, where: matches) {
                return hit
            }
        }
        return nil
    }

    private static func isControl(_ label: AXLabel, role: String) -> (AXUIElement) -> Bool {
        { element in
            guard AXHelpers.getRole(element) == role else { return false }
            return label.matches(AXHelpers.getDescription(element)) || label.matches(AXHelpers.getTitle(element))
                || (label == AXLabels.play && AXHelpers.getIdentifier(element) == "controlBar/playButton")
        }
    }

    /// Search depth inside the transport bar; generous so nested control-bar layouts still resolve.
    static let transportSearchDepth = 10

    /// Label of an element: description, falling back to title.
    static func label(of element: AXUIElement) -> String {
        AXHelpers.getDescription(element) ?? AXHelpers.getTitle(element) ?? ""
    }

    /// The Control Bar's tempo slider in `window`, only while that window is Logic's main
    /// window, so a tempo change stops when the user switches projects.
    static func findTempoSlider(in window: AXUIElement) -> AXUIElement? {
        guard isMainWindow(window) else { return nil }
        return searchTransport(in: window) {
            AXHelpers.getRole($0) == kAXSliderRole && AXLabels.tempo.matches(label(of: $0))
        }
    }

    /// The Control Bar's time signature, such as "4/4".
    static func timeSignature(in window: AXUIElement) -> String? {
        searchTransport(in: window) {
            AXHelpers.getRole($0) == kAXPopUpButtonRole && AXLabels.timeSignature.matches(AXHelpers.getDescription($0))
        }.flatMap { AXHelpers.getValue($0) as? String }
    }

    /// Logic 13's Stop button. It is described "Stop" only while playing or
    /// recording; when stopped Logic relabels it ("Go to Beginning", "Go to Left
    /// Locator"), so a missing Stop button means there is nothing to stop.
    static func findStopButton(in window: AXUIElement) -> AXUIElement? {
        searchTransport(in: window) {
            AXHelpers.getRole($0) == kAXButtonRole && AXLabels.stop.isPrefix(of: label(of: $0))
        }
    }

    /// Whether a transport toggle (Play, Record, Cycle) is on, from its AXValue. Nil if unreadable.
    static func transportToggleIsOn(_ name: String, in window: AXUIElement) -> Bool? {
        guard let toggle = findTransportButton(named: name, in: window) else { return nil }
        return AXValueExtractors.toggleState(AXHelpers.getValue(toggle))
    }

    /// Whether Logic is playing or recording. Nil unless its buttons settle it.
    static func transportIsActive(in window: AXUIElement) -> Bool? {
        TransportSwitch.active(
            play: transportToggleIsOn("Play", in: window), record: transportToggleIsOn("Record", in: window)
        )
    }

    /// Find a specific transport control by its title or description.
    /// `name` is the English control name ("Cycle", "Metronome", ...); every
    /// known localized spelling is accepted.
    static func findTransportButton(named name: String, in window: AXUIElement? = mainWindow()) -> AXUIElement? {
        let label = AXLabels.label(forEnglishName: name)
        // Older Logic versions use plain buttons.
        return searchTransport(in: window, where: isControl(label, role: kAXCheckBoxRole))
            ?? searchTransport(in: window, where: isControl(label, role: kAXButtonRole))
    }

    enum DialogScan {
        case clear, unreadable, open(AXUIElement)
    }

    static func dialogScan() -> DialogScan {
        AXReadBudget.search(scanDialogs) ?? .unreadable
    }

    private static func scanDialogs() -> DialogScan {
        guard let app = appRoot() else { return ProcessUtils.isLogicProRunning ? .unreadable : .clear }
        guard let windows: [AXUIElement] = AXHelpers.getAttribute(app, kAXWindowsAttribute) else { return .unreadable }
        for window in windows {
            if AXHelpers.getRole(window) == kAXHelpTagRole { continue }
            guard let subrole: String = AXHelpers.getAttribute(window, kAXSubroleAttribute) else { return .unreadable }
            if subrole == kAXDialogSubrole,
               (AXHelpers.getAttribute(window, kAXModalAttribute) as Bool?) != true {
                let buttons = AXHelpers.findAllDescendants(of: window, role: kAXButtonRole, maxDepth: 5)
                if buttons.count == 1, AXHelpers.getTitle(buttons[0]) == "WindowSharingSessionButton" { continue }
            }
            if subrole == kAXDialogSubrole || subrole == kAXSystemDialogSubrole ||
                (AXHelpers.getAttribute(window, kAXModalAttribute) as Bool?) == true { return .open(window) }
            if let sheet = AXHelpers.findChild(of: window, role: kAXSheetRole) { return .open(sheet) }
            if subrole == kAXFloatingWindowSubrole, AXHelpers.getChildren(window).contains(where: {
                AXHelpers.getRole($0) == kAXButtonRole
                    && (AXLabels.ok.matches(AXHelpers.getTitle($0)) || AXHelpers.getTitle($0) == "Cancel")
            }) { return .open(window) }
        }
        return .clear
    }

    static func describeDialog(_ dialog: AXUIElement) -> String {
        let text = AXHelpers.findAllDescendants(of: dialog, role: kAXStaticTextRole, maxDepth: 5)
            .compactMap(AXValueExtractors.extractTextValue).joined(separator: " ")
        let buttons = AXHelpers.findAllDescendants(of: dialog, role: kAXButtonRole, maxDepth: 5)
            .compactMap(AXHelpers.getTitle).joined(separator: ", ")
        return "\(text) [buttons: \(buttons)]"
    }

    static func dialogBlocker() -> ChannelRouter.UIBlock? {
        switch dialogScan() {
        case .clear: return nil
        case .unreadable: return .unreadable("Cannot inspect Logic's windows. Check Accessibility permission and retry.")
        case .open(let dialog): return .dialog("Blocked by Logic dialog: \(describeDialog(dialog)). Use dialog_respond with its button title.")
        }
    }

    static func projectIdentity(of window: AXUIElement) -> ProjectIdentity? {
        ProjectIdentity(title: AXHelpers.getTitle(window), document: documentURL(of: window))
    }

    enum MarkerListLookup {
        case found(AXUIElement)
        case none
        /// A Marker List is open, but it belongs to another project or its project is unclear.
        case notOurs
    }

    /// The project's own windows among those `isWanted` picks. Two open projects can share a name.
    static func windows(
        of project: ProjectIdentity, among windows: [AXUIElement], where isWanted: (AXUIElement) -> Bool
    ) -> [AXUIElement] {
        windows.filter { window in
            guard isWanted(window) else { return false }
            let others = windows.filter { !CFEqual($0, window) && isProjectWindow($0) }
            return project.owns(
                title: AXHelpers.getTitle(window), document: documentURL(of: window),
                otherDocuments: others.map(documentURL)
            )
        }
    }

    /// The Marker List of `project`. Its title is localized, so `previous`, the windows open
    /// before the list was requested, also lets a new window with a table count as one.
    static func markerList(of project: ProjectIdentity, openedAfter previous: [AXUIElement]? = nil) -> MarkerListLookup {
        guard let app = appRoot(),
              let windows: [AXUIElement] = AXHelpers.getAttribute(app, kAXWindowsAttribute) else { return .none }
        let lists = windows.filter { window in
            if AXLabels.markerList.variants.contains(where: { (AXHelpers.getTitle(window) ?? "").hasSuffix($0) }) {
                return true
            }
            guard let previous, !previous.contains(where: { CFEqual($0, window) }) else { return false }
            return AXHelpers.findDescendant(of: window, role: kAXTableRole, maxDepth: 6) != nil
        }
        let owned = Self.windows(of: project, among: windows) { window in lists.contains { CFEqual($0, window) } }
        if owned.count == 1 { return .found(owned[0]) }
        return lists.isEmpty ? .none : .notOurs
    }

    // MARK: - Tracks

    /// Find the track header area containing individual track rows.
    static func getTrackHeaders(in window: AXUIElement? = mainWindow()) -> AXUIElement? {
        guard let window else { return nil }
        let search = TrackListSearch(
            children: AXHelpers.getChildren, role: AXHelpers.getRole,
            description: AXHelpers.getDescription, identifier: AXHelpers.getIdentifier
        )
        return AXReadBudget.search { search.find(in: AXHelpers.getChildren(window)) }
    }

    /// Find a track header at a specific index (0-based).
    static func findTrackHeader(at index: Int, in window: AXUIElement? = mainWindow()) -> AXUIElement? {
        guard let headers = getTrackHeaders(in: window) else { return nil }
        let rows = AXHelpers.getChildren(headers)
        guard index >= 0 && index < rows.count else { return nil }
        return rows[index]
    }

    /// Every track header row with its controls, or nil when the track list was not found.
    static func trackRows(in window: AXUIElement? = mainWindow()) -> [AXSnapshot]? {
        getTrackHeaders(in: window).map {
            AXSnapshot.read($0, depth: AXValueExtractors.headerDepth + 1).children
        }
    }

    // MARK: - Mixer

    /// Find the mixer area.
    static func getMixerArea(in window: AXUIElement? = mainWindow()) -> AXUIElement? {
        guard let window else { return nil }
        // Logic Pro leaves AXIdentifier empty on these containers, so the mixer
        // has to be matched on AXDescription instead.
        //
        // Anchor on the window-level "Mixer" pane before descending: the
        // Inspector holds its own AXLayoutArea also described "Mixer" (the
        // single-channel strip), and a plain recursive search finds that one
        // first and reports one or two strips instead of the full desk.
        guard let pane = AXHelpers.findChild(
            of: window, role: kAXGroupRole, description: AXLabels.mixer
        ) else { return nil }

        // The channel strips live in an AXLayoutArea inside that pane.
        if let area = AXHelpers.findDescendant(
            of: pane, role: "AXLayoutArea", description: AXLabels.mixer, maxDepth: 3
        ) {
            return area
        }
        return pane
    }

    /// AXDescription values Logic Pro uses for the controls inside a channel
    /// strip. Strips are matched on these rather than on child order, because
    /// aux, output and master strips expose different control sets — the master
    /// strip has no pan control at all, so an ordinal lookup silently returns
    /// some other slider.
    enum StripControl {
        static let volume = AXLabels.volumeFader
        static let pan = AXLabels.pan
        static let eq = AXLabels.eq
    }

    /// How deep a channel strip's controls go.
    static let stripDepth = 4

    static func stripName(_ strip: AXUIElement) -> String? {
        AXHelpers.findChild(of: strip, role: kAXTextFieldRole)
            .flatMap { AXHelpers.getValue($0) as? String }
    }

    /// Whether a strip belongs to a track stack: only those carry this button (measured on Logic 13).
    static func isStackStrip(_ strip: AXUIElement) -> Bool { stackButton(strip) != nil }

    /// Opens or closes the stack.
    static func stackButton(_ strip: AXUIElement) -> AXUIElement? {
        AXHelpers.getChildren(strip).first {
            AXLabels.trackStack.matches(AXHelpers.getDescription($0)) && AXHelpers.getRole($0) == kAXButtonRole
        }
    }

    /// Find a control inside a channel strip by its AXDescription.
    /// Returns nil when the strip has no such control, which is a real and
    /// expected outcome — callers must not fall back to a positional guess.
    static func stripControl(
        _ strip: AXUIElement,
        role: String,
        description: AXLabel
    ) -> AXUIElement? {
        AXHelpers.findDescendant(of: strip, role: role, description: description, maxDepth: stripDepth)
    }

    // MARK: - Plugin slots

    /// A loaded insert plugin on a channel strip.
    struct PluginSlot {
        /// Position among the strip's loaded plugins, top to bottom (0-based).
        let index: Int
        /// Name as Logic Pro displays it. Logic truncates long names in the
        /// strip (e.g. "RX 10 Repa"), and AX exposes only the displayed text.
        let name: String
        let bypassCheckbox: AXUIElement
        let isBypassed: Bool?
    }

    enum PluginSlots {
        case loaded([PluginSlot])
        case hidden(Int)
        case unreadable
    }

    /// Loaded insert plugins on a strip, top to bottom as shown on screen.
    static func pluginSlots(in strip: AXSnapshot) -> PluginSlots {
        switch ChannelStripReader.live.inserts(of: strip) {
        case .unreadable: return .unreadable
        case .hidden(let count): return .hidden(count)
        case .loaded(let inserts):
            var placed: [(name: String, y: Double, box: AXSnapshot)] = []
            for insert in inserts {
                guard let point = AXHelpers.getPosition(insert.slot.element) else { return .unreadable }
                placed.append((insert.name, Double(point.y), insert.bypass))
            }
            // AX child order runs bottom-up in Logic Pro 12; screen order is what users see.
            let ordered = placed.enumerated()
                .sorted { ($0.element.y, $0.offset) < ($1.element.y, $1.offset) }
                .map(\.element)
            return .loaded(ordered.enumerated().map {
                PluginSlot(
                    index: $0.offset, name: $0.element.name, bypassCheckbox: $0.element.box.element,
                    isBypassed: AXValueExtractors.toggleState($0.element.box.value)
                )
            })
        }
    }

    // MARK: - Menu Bar

    /// Get the menu bar for Logic Pro.
    static func getMenuBar() -> AXUIElement? {
        guard let app = appRoot() else { return nil }
        return AXHelpers.getAttribute(app, kAXMenuBarAttribute)
    }

    /// Navigate menu: e.g. menuItem(path: ["File", "New..."]).
    static func menuItem(path: [String]) -> AXUIElement? {
        guard var current = getMenuBar() else { return nil }
        for title in path {
            let children = AXHelpers.getChildren(current)
            var found = false
            for child in children {
                // Menu bar items and menu items both use AXTitle
                if AXHelpers.getTitle(child) == title {
                    current = child
                    found = true
                    break
                }
                // Check child menu items inside a menu
                let subChildren = AXHelpers.getChildren(child)
                for sub in subChildren {
                    if AXHelpers.getTitle(sub) == title {
                        current = sub
                        found = true
                        break
                    }
                }
                if found { break }
            }
            if !found { return nil }
        }
        return current
    }

    // MARK: - Track Controls

    /// Find the mute control on a track header.
    static func findTrackMuteButton(trackIndex: Int) -> AXUIElement? {
        guard let header = findTrackHeader(at: trackIndex) else { return nil }
        return findToggleByDescription(in: header, label: AXLabels.mute)
            ?? AXHelpers.findDescendant(of: header, role: kAXButtonRole, title: "M")
    }

    /// Find the solo control on a track header.
    static func findTrackSoloButton(trackIndex: Int) -> AXUIElement? {
        guard let header = findTrackHeader(at: trackIndex) else { return nil }
        return findToggleByDescription(in: header, label: AXLabels.solo)
            ?? AXHelpers.findDescendant(of: header, role: kAXButtonRole, title: "S")
    }

    static func findTrackInputMonitorButton(trackIndex: Int) -> AXUIElement? {
        guard let header = findTrackHeader(at: trackIndex) else { return nil }
        return findToggleByDescription(in: header, label: AXLabels.inputMonitoring)
    }

    /// Find the record-arm control on a track header.
    static func findTrackArmButton(trackIndex: Int) -> AXUIElement? {
        guard let header = findTrackHeader(at: trackIndex) else { return nil }
        return findToggleByDescription(in: header, label: AXLabels.recordEnable)
            ?? findToggleByDescription(in: header, label: AXLabels.record)
            ?? AXHelpers.findDescendant(of: header, role: kAXButtonRole, title: "R")
    }

    /// Find the track name text field on a header.
    static func findTrackNameField(trackIndex: Int, in window: AXUIElement?) -> AXUIElement? {
        guard let header = findTrackHeader(at: trackIndex, in: window) else { return nil }
        return AXHelpers.findDescendant(of: header, role: kAXTextFieldRole, maxDepth: 4)
            ?? AXHelpers.findDescendant(of: header, role: kAXStaticTextRole, maxDepth: 4)
    }

    // MARK: - Helpers

    private static func findToggleByDescription(
        in element: AXUIElement, label: AXLabel
    ) -> AXUIElement? {
        if let checkbox = AXHelpers.findDescendant(
            of: element, role: kAXCheckBoxRole, description: label, maxDepth: 4
        ) {
            return checkbox
        }
        let buttons = AXHelpers.findAllDescendants(of: element, role: kAXButtonRole, maxDepth: 4)
        return buttons.first { label.isPrefix(of: AXHelpers.getDescription($0)) }
    }
}
