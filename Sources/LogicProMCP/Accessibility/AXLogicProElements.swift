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

    // MARK: - Transport

    /// Find the transport bar area (toolbar/group containing play, stop, record, etc.)
    static func getTransportBar() -> AXUIElement? {
        guard let window = mainWindow() else { return nil }
        var candidates: [AXUIElement] = []
        if let bar = AXHelpers.findChild(of: window, role: kAXGroupRole, description: AXLabels.controlBar) {
            candidates.append(bar)
        }
        // Legacy fallback: Logic Pro's transport is typically an AXToolbar near the top.
        if let toolbar = AXHelpers.findChild(of: window, role: kAXToolbarRole) {
            candidates.append(toolbar)
        }
        // Legacy fallback: a group with the old identifier.
        if let legacy = AXHelpers.findDescendant(of: window, role: kAXGroupRole, identifier: "Transport") {
            candidates.append(legacy)
        }
        for candidate in candidates where findPlayControl(in: candidate, maxDepth: transportSearchDepth) != nil {
            return candidate
        }
        // Logic Pro 13: locate the Play control anywhere in the window and climb to the
        // nearest ancestor that also holds the Tempo slider.
        if let play = findPlayControl(in: window, maxDepth: 12) {
            var node = play
            for _ in 0..<10 {
                guard let parent: AXUIElement = AXHelpers.getAttribute(node, kAXParentAttribute),
                      !CFEqual(parent, window) else { break }
                if containsTempoSlider(parent) { return parent }
                node = parent
            }
        }
        return candidates.first
    }

    /// Search depth inside the transport bar; generous so nested control-bar layouts still resolve.
    static let transportSearchDepth = 10

    /// Label of an element: description, falling back to title.
    static func label(of element: AXUIElement) -> String {
        AXHelpers.getDescription(element) ?? AXHelpers.getTitle(element) ?? ""
    }

    private static func findPlayControl(in root: AXUIElement, maxDepth: Int) -> AXUIElement? {
        let checkboxes = AXHelpers.findAllDescendants(of: root, role: kAXCheckBoxRole, maxDepth: maxDepth)
        return checkboxes.first { AXHelpers.getIdentifier($0) == "controlBar/playButton" || AXLabels.play.matches(label(of: $0)) }
    }

    private static func containsTempoSlider(_ element: AXUIElement) -> Bool {
        AXHelpers.findAllDescendants(of: element, role: kAXSliderRole, maxDepth: transportSearchDepth)
            .contains { AXLabels.tempo.matches(label(of: $0)) }
    }

    /// Find a specific transport control by its title or description.
    /// `name` is the English control name ("Cycle", "Metronome", ...); every
    /// known localized spelling is accepted.
    static func findTransportButton(named name: String) -> AXUIElement? {
        findTransportButton(label: AXLabels.label(forEnglishName: name))
    }

    static func findTransportButton(label: AXLabel) -> AXUIElement? {
        guard let transport = getTransportBar() else { return nil }
        if let checkbox = AXHelpers.findDescendant(
            of: transport, role: kAXCheckBoxRole, description: label, maxDepth: transportSearchDepth
        ) {
            return checkbox
        }
        if let checkbox = AXHelpers.findDescendant(
            of: transport, role: kAXCheckBoxRole, title: label, maxDepth: transportSearchDepth
        ) {
            return checkbox
        }
        // Legacy fallback: AXButton.
        if let button = AXHelpers.findDescendant(of: transport, role: kAXButtonRole, title: label, maxDepth: transportSearchDepth) {
            return button
        }
        return AXHelpers.findDescendant(
            of: transport, role: kAXButtonRole, description: label, maxDepth: transportSearchDepth
        )
    }

    /// The Control Bar's tempo control.
    ///
    /// Logic Pro exposes it as an AXSlider described "Tempo". There is no
    /// editable text field for the tempo anywhere in the AX tree, so a
    /// text-field lookup finds nothing and set_tempo can only go through
    /// this element.
    static func getTempoSlider() -> AXUIElement? {
        guard let transport = getTransportBar() else { return nil }
        return AXHelpers.findAllDescendants(of: transport, role: kAXSliderRole, maxDepth: transportSearchDepth)
            .first { AXLabels.tempo.matches(label(of: $0)) }
    }

    enum DialogScan {
        case clear, unreadable, open(AXUIElement)
    }

    static func dialogScan() -> DialogScan {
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
                AXHelpers.getRole($0) == kAXButtonRole && [AXLabels.ok.description, "Cancel"].contains(AXHelpers.getTitle($0))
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

    static func dialogBlocker() -> String? {
        switch dialogScan() {
        case .clear: return nil
        case .unreadable: return "Cannot inspect Logic's windows. Check Accessibility permission and retry."
        case .open(let dialog): return "Blocked by Logic dialog: \(describeDialog(dialog)). Use dialog_respond with its button title."
        }
    }

    static func markerListWindow() -> AXUIElement? {
        guard let app = appRoot() else { return nil }
        let windows: [AXUIElement] = AXHelpers.getAttribute(app, kAXWindowsAttribute) ?? []
        return windows.first { (AXHelpers.getTitle($0) ?? "").hasSuffix("Marker List") }
    }

    // MARK: - Tracks

    /// Find the track header area containing individual track rows.
    static func getTrackHeaders() -> AXUIElement? {
        guard let window = mainWindow() else { return nil }
        if let area = AXHelpers.findDescendant(
            of: window, role: kAXGroupRole, description: AXLabels.tracksHeader
        ) {
            return area
        }
        // Legacy fallbacks for older Logic Pro versions.
        if let area = AXHelpers.findDescendant(of: window, role: kAXListRole, identifier: "Track Headers") {
            return area
        }
        // Fallback: look for an AXScrollArea containing AXRow or AXGroup children
        if let area = AXHelpers.findDescendant(of: window, role: kAXScrollAreaRole, identifier: "Tracks") {
            return area
        }
        return AXHelpers.findDescendant(of: window, role: kAXOutlineRole, maxDepth: 5)
    }

    /// Find a track header at a specific index (0-based).
    static func findTrackHeader(at index: Int) -> AXUIElement? {
        guard let headers = getTrackHeaders() else { return nil }
        let rows = AXHelpers.getChildren(headers)
        guard index >= 0 && index < rows.count else { return nil }
        return rows[index]
    }

    /// Enumerate all track header rows.
    static func allTrackHeaders() -> [AXUIElement] {
        guard let headers = getTrackHeaders() else { return [] }
        return AXHelpers.getChildren(headers)
    }

    // MARK: - Mixer

    /// Find the mixer area.
    static func getMixerArea() -> AXUIElement? {
        guard let window = mainWindow() else { return nil }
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

    /// The channel strips, in mixer order.
    static func mixerStrips() -> [AXUIElement] {
        guard let mixer = getMixerArea() else { return [] }
        return AXHelpers.getChildren(mixer)
    }

    /// One channel strip by its position in the mixer.
    static func mixerStrip(at index: Int) -> AXUIElement? {
        let strips = mixerStrips()
        guard strips.indices.contains(index) else { return nil }
        return strips[index]
    }

    /// Find a control inside a channel strip by its AXDescription.
    /// Returns nil when the strip has no such control, which is a real and
    /// expected outcome — callers must not fall back to a positional guess.
    static func stripControl(
        _ strip: AXUIElement,
        role: String,
        description: AXLabel
    ) -> AXUIElement? {
        AXHelpers.findDescendant(of: strip, role: role, description: description, maxDepth: 4)
    }

    /// Find a volume fader for a specific strip index within the mixer.
    static func findFader(trackIndex: Int) -> AXUIElement? {
        guard let strip = mixerStrip(at: trackIndex) else { return nil }
        return stripControl(strip, role: kAXSliderRole, description: StripControl.volume)
    }

    /// Find the pan control for a strip in the mixer. Nil on strips that have none.
    static func findPanKnob(trackIndex: Int) -> AXUIElement? {
        guard let strip = mixerStrip(at: trackIndex) else { return nil }
        return stripControl(strip, role: kAXSliderRole, description: StripControl.pan)
    }

    /// Find the master strip's volume fader. Logic Pro normally labels it
    /// "Master"; "Stereo Out" is the output-strip fallback used by layouts
    /// that do not expose a separate master strip.
    static func findMasterFader() -> AXUIElement? {
        let strips = mixerStrips()
        let descriptions = strips.map { AXHelpers.getDescription($0) }
        for index in masterStripCandidateIndices(descriptions: descriptions) {
            if let fader = stripControl(
                strips[index], role: kAXSliderRole, description: StripControl.volume
            ) {
                return fader
            }
        }
        return nil
    }

    static func masterStripCandidateIndices(descriptions: [String?]) -> [Int] {
        func indices(matching label: AXLabel) -> [Int] {
            descriptions.indices.filter { label.matches(descriptions[$0]) }
        }
        return indices(matching: AXLabels.masterStrip) + indices(matching: AXLabels.stereoOutStrip)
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
    }

    /// Loaded insert plugins on a strip, top to bottom as shown on screen.
    ///
    /// A slot is a group that carries a bypass checkbox; empty slots are bare
    /// buttons and are skipped. When the strip's insert area is collapsed (a
    /// short mixer pane), Logic still exposes the groups but labels each one
    /// with the generic "Audio Plug-in" text of the empty-slot button, and their
    /// checkbox values are meaningless. Those are reported in `hiddenCount`
    /// instead of being returned as plugins.
    static func pluginSlots(in strip: AXUIElement) -> (slots: [PluginSlot], hiddenCount: Int) {
        let children = AXHelpers.getChildren(strip)
        let buttonLabels = Set(children.compactMap { child -> String? in
            AXHelpers.getRole(child) == kAXButtonRole ? AXHelpers.getDescription(child) : nil
        })
        var found: [(name: String, y: Double, box: AXUIElement)] = []
        var hidden = 0
        for child in children where AXHelpers.getRole(child) == kAXGroupRole {
            guard let bypass = AXHelpers.findChild(
                of: child, role: kAXCheckBoxRole, description: AXLabels.bypass
            ) else { continue }
            let name = AXHelpers.getDescription(child) ?? AXHelpers.getTitle(child) ?? ""
            if name.isEmpty || buttonLabels.contains(name) {
                hidden += 1
                continue
            }
            guard let point = AXHelpers.getPosition(child) else { hidden += 1; continue }
            found.append((name, Double(point.y), bypass))
        }
        // AX child order runs bottom-up in Logic Pro 12; screen order is what users see.
        let ordered = found.enumerated()
            .sorted { ($0.element.y, $0.offset) < ($1.element.y, $1.offset) }
            .map(\.element)
        let slots = ordered.enumerated().map {
            PluginSlot(index: $0.offset, name: $0.element.name, bypassCheckbox: $0.element.box)
        }
        return (slots, hidden)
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

    // MARK: - Arrangement

    /// Find the main arrangement area (the timeline/tracks view).
    static func getArrangementArea() -> AXUIElement? {
        guard let window = mainWindow() else { return nil }
        if let area = AXHelpers.findDescendant(of: window, role: kAXGroupRole, identifier: "Arrangement") {
            return area
        }
        return AXHelpers.findDescendant(of: window, role: kAXScrollAreaRole, identifier: "Arrangement")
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
    static func findTrackNameField(trackIndex: Int) -> AXUIElement? {
        guard let header = findTrackHeader(at: trackIndex) else { return nil }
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
