import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Channel that reads and mutates Logic Pro state via the macOS Accessibility API.
/// Primary channel for state queries (transport, tracks, mixer) and UI mutations
/// (clicking mute/solo buttons, reading fader values, etc.)
actor AccessibilityChannel: Channel {
    let id: ChannelID = .accessibility

    func start() async throws {
        // Verify AX trust. If not trusted, the process needs to be added to
        // System Preferences > Privacy & Security > Accessibility.
        let trusted = PermissionChecker.checkAccessibility()
        guard trusted else {
            throw AccessibilityError.notTrusted
        }
        guard ProcessUtils.isLogicProRunning else {
            Log.warn("Logic Pro not running at AX channel start", subsystem: "ax")
            return
        }
        Log.info("Accessibility channel started", subsystem: "ax")
    }

    func stop() async {
        Log.info("Accessibility channel stopped", subsystem: "ax")
    }

    func execute(operation: String, params: [String: String]) async -> ChannelResult {
        if operation == "project.open" {
            guard PermissionChecker.checkAccessibility(), let path = params["path"],
                  let bundle = ProcessUtils.installedLogicProBundleID(),
                  let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
                return .error("Opening a project requires Logic Pro and Accessibility permission")
            }
            let target = URL(fileURLWithPath: path).standardizedFileURL
            let running = ProcessUtils.isLogicProRunning
            do {
                _ = try await NSWorkspace.shared.open([target], withApplicationAt: app, configuration: .init())
            } catch { return .terminal("Could not open \(path): \(error.localizedDescription)") }
            let result = await AXHelpers.poll(seconds: running ? 15 : 45) { () -> ChannelResult? in
                if Self.activeProject()?.path == target.resolvingSymlinksInPath().path { return .success("Opened \(path)") }
                if case .open(let dialog) = AXLogicProElements.dialogScan() {
                    return .terminal("Opening \(path) needs a response: \(AXLogicProElements.describeDialog(dialog))")
                }
                return nil
            }
            return result ?? .terminal("Logic has not confirmed it opened \(path)")
        }
        guard ProcessUtils.isLogicProRunning else {
            return .error("Logic Pro is not running")
        }

        switch operation {
        // MARK: - Transport reads
        case "transport.get_state":
            return getTransportState()

        // MARK: - Transport mutations
        case "transport.toggle_cycle":
            return setTransport("Cycle", what: "Cycle", to: nil)
        case "transport.toggle_metronome":
            let click = AXLogicProElements.findTransportButton(named: "Metronome Click") != nil
            return setTransport(click ? "Metronome Click" : "Metronome", what: "Metronome", to: nil)
        case "transport.toggle_count_in":
            return setTransport("Count In", what: "Count In", to: nil)
        case "transport.goto_position":
            guard let position = params["position"] else { return .error("Specify a position") }
            let values = position.split(separator: ".").compactMap { Int($0) }
            guard values.count == 4, values.allSatisfy({ $0 > 0 }),
                  let bar = AXLogicProElements.getTransportBar(),
                  let playhead = AXHelpers.findDescendant(of: bar, role: kAXGroupRole, description: "Playhead Position",
                                                         maxDepth: AXLogicProElements.transportSearchDepth) else {
                return .error("This position cannot be set through the control bar")
            }
            let sliders = AXHelpers.findAllDescendants(of: playhead, role: kAXSliderRole, maxDepth: 4)
            var edits: [(AXUIElement, Double)] = []
            var shown = Set<String>()
            for (axis, value) in zip(Playhead.axes, values) {
                guard let slider = sliders.first(where: { AXLogicProElements.label(of: $0).lowercased() == axis }) else {
                    if ["division", "tick"].contains(axis), value == 1 { continue }
                    return .error("No \(axis) slider for this position")
                }
                edits.append((slider, Double(value)))
                shown.insert(axis)
            }
            for (slider, value) in edits {
                guard await setSlider(slider, to: value) else { return .terminal("Could not confirm playhead position \(position)") }
            }
            guard edits.allSatisfy({ AXValueExtractors.extractSliderValue($0.0) == $0.1 }) else {
                return .terminal("Playhead moved during position readback")
            }
            return Playhead.result(requested: values, shown: shown)

        case "transport.set_tempo":
            return setTempo(params: params)
        case "transport.play":
            return setTransport("Play", what: "Playback", to: true)
        case "transport.record":
            return setTransport("Record", what: "Recording", to: true)
        case "transport.stop":
            return setTransport("Stop", what: "Playback", to: false)

        // MARK: - Views
        case "view.toggle_mixer":
            return setTransport("Mixer", what: "Mixer", to: nil)
        case "view.toggle_inspector":
            return setTransport("Inspector", what: "Inspector", to: nil)
        case "view.toggle_library":
            return setTransport("Library", what: "Library", to: nil)

        // MARK: - Track reads
        case "track.get_tracks":
            return getTracks()
        case "track.get_selected":
            return getSelectedTrack()

        // MARK: - Track mutations
        case "track.create_audio":
            return await changeTracks(.create, menuPath: ["Track", "New Audio Track"])
        case "track.create_instrument":
            return await changeTracks(.create, menuPath: ["Track", "New Software Instrument Track"])
        case "track.create_external_midi":
            return await changeTracks(.create, menuPath: ["Track", "New External MIDI Track"])
        case "track.duplicate":
            guard let index = params["index"].flatMap(Int.init) else { return .error("Missing or invalid 'index' parameter") }
            return await changeTracks(.duplicate(index), menuPath: ["Track", "Other", "New Track With Duplicate Settings"])
        case "track.delete":
            guard let index = params["index"].flatMap(Int.init) else { return .error("Missing or invalid 'index' parameter") }
            return await changeTracks(.delete(index), menuPath: ["Track", "Delete Track"])
        case "track.select":
            return await selectTrack(params: params)
        case "track.set_mute":
            return await setTrackToggle(params: params, button: "Mute", stateKey: "muted")
        case "track.set_solo":
            return await setTrackToggle(params: params, button: "Solo", stateKey: "soloed")
        case "track.set_input_monitoring":
            return await setTrackToggle(params: params, button: "Input Monitoring", stateKey: "enabled")
        case "track.set_arm":
            return await setTrackToggle(params: params, button: "Record", stateKey: "armed")
        case "track.rename":
            return await renameTrack(params: params)
        case "track.set_color":
            return await setTrackColor(params: params)
        case "track.create_stack":
            return await createTrackStack(params: params)
        case "track.flatten_stack":
            return await flattenTrackStack(params: params)
        case "track.get_stack_kind":
            return await getStackKind(params: params)
        case "track.close_stacks":
            return await closeStacks()

        // MARK: - Mixer reads
        case "mixer.get_state":
            return getMixerState()
        case "mixer.get_channel_strip":
            return getChannelStrip(params: params)

        // MARK: - Mixer mutations
        case "mixer.set_volume":
            return setMixerValue(params: params, target: .volume)
        case "mixer.set_pan":
            return setMixerValue(params: params, target: .pan)
        case "mixer.set_master_volume":
            return setMasterVolume(params: params)
        case "mixer.set_send":
            return .error("Send adjustment not yet implemented via AX")
        case "mixer.set_input", "mixer.set_output":
            return .error("I/O routing not yet implemented via AX")
        case "mixer.toggle_eq":
            return .error("EQ toggle not yet implemented via AX")
        case "mixer.reset_strip":
            return .error("Strip reset not yet implemented via AX")

        // MARK: - Navigation
        case "nav.create_marker":
            guard let project = AXLogicProElements.mainWindow().flatMap(AXLogicProElements.projectIdentity) else {
                return .error("Cannot identify the active project")
            }
            let before: [MarkerState]
            switch await readMarkers(of: project) {
            case .success(let markers): before = markers
            case .failure(let failure): return .error(failure.message)
            }
            guard let item = AXLogicProElements.menuItem(path: ["Navigate", "Create Marker"]) else {
                return .error("Cannot find Navigate > Create Marker")
            }
            guard AXLogicProElements.mainWindow().flatMap(AXLogicProElements.projectIdentity) == project else {
                return .error("Logic's active project changed, so no marker was created")
            }
            AXHelpers.performAction(item, kAXPressAction)
            guard case .success(let after) = await readMarkers(of: project, expecting: before.count + 1) else {
                return .terminal("Logic did not confirm one new marker")
            }
            let positions = Set(before.map(\.position))
            let added = after.filter { !positions.contains($0.position) }
            if added.count == 1 { return encodeResult(added[0]) }
            return .success("Logic confirmed one new marker. Read get_markers for its position.")

        case "nav.get_markers":
            guard let project = AXLogicProElements.mainWindow().flatMap(AXLogicProElements.projectIdentity) else {
                return .error("Cannot identify the active project")
            }
            switch await readMarkers(of: project) {
            case .success(let markers): return encodeResult(markers)
            case .failure(let failure): return .error(failure.message)
            }
        case "nav.rename_marker":
            return .error("Marker renaming not yet implemented via AX")

        // MARK: - Project
        case "dialog.state", "dialog.respond":
            switch AXLogicProElements.dialogScan() {
            case .unreadable: return .error("Cannot inspect Logic's dialogs")
            case .clear: return operation == "dialog.state" ? .success("No dialog open") : .error("No dialog open")
            case .open(let dialog):
                if operation == "dialog.state" { return .success(AXLogicProElements.describeDialog(dialog)) }
                guard let title = params["button"], !title.isEmpty else { return .error("Specify the button title") }
                let matches = AXHelpers.findAllDescendants(of: dialog, role: kAXButtonRole, maxDepth: 5)
                    .filter { AXHelpers.getTitle($0) == title }
                guard matches.count == 1 else { return .error("No unique button named \(title) on this dialog") }
                AXHelpers.performAction(matches[0], kAXPressAction)
                let closed = await AXHelpers.poll(seconds: 2) { () -> Bool? in
                    switch AXLogicProElements.dialogScan() {
                    case .clear: return true
                    case .open(let next) where !CFEqual(dialog, next): return true
                    default: return nil
                    }
                }
                return closed == true ? .success("Answered \(title)") : .terminal("Could not confirm the dialog closed")
            }
        case "project.new":
            guard await ProcessUtils.ensureLogicFrontmost(),
                  let item = ["New", "New…", "New..."].lazy.compactMap({
                      AXLogicProElements.menuItem(path: ["File", $0])
                  }).first else {
                return .error("Could not choose File > New in Logic")
            }
            guard let app = AXLogicProElements.appRoot(),
                  let previous: [AXUIElement] = AXHelpers.getAttribute(app, kAXWindowsAttribute) else {
                return .error("Cannot read Logic's open windows")
            }
            guard AXHelpers.performAction(item, kAXPressAction) else {
                return .error("Logic did not accept File > New")
            }
            return await AXHelpers.poll(seconds: 5) {
                if case .open(let dialog) = AXLogicProElements.dialogScan() {
                    return .terminal("New project needs a response: \(AXLogicProElements.describeDialog(dialog))")
                }
                if let window = AXLogicProElements.mainWindow(),
                   !previous.contains(where: { CFEqual($0, window) }),
                   AXLogicProElements.getTrackHeaders() != nil {
                    return .success("Opened a new project")
                }
                return nil
            } ?? .terminal("Chose File > New, but Logic has not confirmed a new project")
        case "project.close", "project.save":
            guard let main = AXLogicProElements.mainWindow() else {
                return .error("Cannot identify the active project")
            }
            guard let project = AXLogicProElements.documentURL(of: main) else {
                return .error(operation == "project.save"
                    ? "Logic has not provided a document path. Use File > Save in Logic to choose a name and location."
                    : "Cannot confirm which project to close because Logic has not provided a document path.")
            }
            guard let item = AXLogicProElements.menuItem(path: ["File", operation == "project.save" ? "Save" : "Close Project"]) else {
                return .error("Cannot find the active project's File menu command")
            }
            let before = Self.lastProjectWrite(project)
            guard AXHelpers.performAction(item, kAXPressAction) else { return .error("Logic did not accept the File menu command") }
            let outcome = await AXHelpers.poll(seconds: 5) { () -> ChannelResult? in
                if case .open(let dialog) = AXLogicProElements.dialogScan() {
                    return .terminal("Logic needs a response: \(AXLogicProElements.describeDialog(dialog))")
                }
                if operation == "project.save" {
                    if AXLogicProElements.documentURL(of: main)?.path == project.path,
                       (AXHelpers.getAttribute(main, kAXEditedAttribute) as Bool?) == false {
                        return .success("Sent Save for \(project.path). Logic reports no unsaved changes.")
                    }
                    if let after = Self.lastProjectWrite(project), after != before { return .success("Saved \(project.path)") }
                } else if let app = AXLogicProElements.appRoot(),
                          let windows: [AXUIElement] = AXHelpers.getAttribute(app, kAXWindowsAttribute),
                          !windows.contains(where: { CFEqual($0, main) }),
                          !windows.contains(where: { AXLogicProElements.documentURL(of: $0)?.path == project.path }) {
                    return .success("Closed \(project.path)")
                }
                return nil
            }
            return outcome ?? .terminal("Sent the File menu command, but could not confirm a change to \(project.path)")

        case "edit.undo", "edit.redo":
            return pressEditMenuItem(operation == "edit.undo" ? AXLabels.undo : AXLabels.redo)

        case "project.get_info":
            return getProjectInfo()

        // MARK: - Regions
        case "region.get_regions":
            return .error("Region reading not yet implemented via AX")
        case "region.select", "region.loop", "region.set_name", "region.move", "region.resize":
            return .error("Region operations not yet implemented via AX")

        // MARK: - Plugins
        case "plugin.list":
            return listPlugins(params: params)
        case "plugin.bypass":
            return await setPluginBypass(params: params)
        case "plugin.insert", "plugin.remove":
            return .error("Plugin insert/remove are not implemented via AX")

        // MARK: - Bounce
        case "project.bounce_export":
            return await AXBounce.run(params: params)

        // MARK: - Automation
        case "automation.get_mode":
            return .error("Automation mode reading not yet implemented via AX")
        case "automation.set_mode":
            return .error("Automation mode setting not yet implemented via AX")

        default:
            return .error("Unsupported AX operation: \(operation)")
        }
    }

    func healthCheck() async -> ChannelHealth {
        guard PermissionChecker.checkAccessibility() else {
            return .unavailable("Accessibility not trusted — add this process in System Preferences")
        }
        guard ProcessUtils.isLogicProRunning else {
            return .unavailable("Logic Pro is not running")
        }
        // Quick smoke test: can we reach the app root?
        guard AXLogicProElements.appRoot() != nil else {
            return .unavailable("Cannot access Logic Pro AX element")
        }
        return .healthy(detail: "AX connected to Logic Pro")
    }

    // MARK: - Transport

    private func setSlider(_ slider: AXUIElement, to target: Double) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while clock.now < deadline, !Task.isCancelled, let current = AXValueExtractors.extractSliderValue(slider) {
            if abs(current - target) < 0.0001 { return true }
            AXHelpers.setAttribute(slider, kAXValueAttribute, NSNumber(value: target))
            guard let next = await AXHelpers.poll(seconds: 0.4, {
                AXValueExtractors.extractSliderValue(slider).flatMap { $0 != current ? $0 : nil }
            }), abs(next - target) < abs(current - target) else { return false }
        }
        return false
    }

    private func getTransportState() -> ChannelResult {
        guard let transport = AXLogicProElements.getTransportBar() else {
            return .error("Cannot locate transport bar")
        }
        let state = AXValueExtractors.extractTransportState(from: transport)
        return encodeResult(state)
    }

    private func changeTracks(_ change: TrackListChange, menuPath: [String]) async -> ChannelResult {
        guard let window = AXLogicProElements.mainWindow() else {
            return .error("Cannot locate Logic's project window")
        }
        func headers() -> [AXUIElement]? {
            AXLogicProElements.getTrackHeaders(in: window).flatMap { AXHelpers.getAttribute($0, kAXChildrenAttribute) }
        }
        func names(_ rows: [AXUIElement]) -> [String]? {
            let names = rows.compactMap(AXValueExtractors.readableTrackName)
            return names.count == rows.count ? names : nil
        }
        guard await ProcessUtils.ensureLogicFrontmost() else {
            return .error("Could not bring Logic Pro to the front; it disables Track menu commands in the background")
        }
        if let row = change.row, let failure = await selectTracks([row]) { return .error(failure) }

        // Nothing from here to the press suspends, and the selection is checked last.
        guard AXLogicProElements.isMainWindow(window) else {
            return .error("Logic's main window changed, so nothing was sent")
        }
        let command: AXUIElement
        switch menuCommand(menuPath) {
        case .success(let item): command = item
        case .failure(let failure): return .error(failure.message)
        }
        guard let rows = headers(), let before = names(rows) else {
            return .error("Cannot read every track name, so nothing was changed")
        }
        if let row = change.row {
            guard rows.indices.contains(row) else { return .error("Track at index \(row) not found (\(rows.count) tracks)") }
            guard let isStack = AXValueExtractors.stackState(rows[row]) else {
                return .error("Cannot tell whether track \(row) is a track stack, so nothing was changed")
            }
            guard !isStack else {
                return .error("Track \(row) ('\(before[row])') is a track stack, and the command would include the tracks inside it. Do it in Logic, or use flatten_stack first. Nothing was changed.")
            }
            let selection = rows.map(AXValueExtractors.rowSelection)
            guard selection.indices.allSatisfy({ selection[$0] == ($0 == row) }) else {
                return .error("Could not confirm that only track \(row) is selected, so nothing was changed")
            }
        }
        guard AXHelpers.performAction(command, kAXPressAction) else {
            return .error("Logic refused \(menuPath.joined(separator: " > "))")
        }

        // Logic can show a half-updated list for a moment, so a wrong result must hold for 2 seconds.
        var wrongSince: Date?
        let result = await AXHelpers.poll(seconds: 15) { () -> ChannelResult? in
            if case .open(let dialog) = AXLogicProElements.dialogScan() {
                return .terminal("Logic needs a response: \(AXLogicProElements.describeDialog(dialog))")
            }
            guard let after = headers().flatMap(names) else { return nil }
            let count = "{\"track_count\":\(after.count)}"
            switch change.outcome(before: before, after: after) {
            case .pending:
                wrongSince = nil
                return nil
            case .confirmed: return .success(count)
            case .sameName(let name):
                return .unverified("\(count) A neighboring track is also named '\(name)', so only the selection shows which one was deleted.")
            case .other(let what):
                let since = wrongSince ?? Date()
                wrongSince = since
                guard Date().timeIntervalSince(since) >= 2 else { return nil }
                return .terminal("Logic \(what). Undo this in Logic before doing anything else.")
            }
        }
        return result ?? .terminal("Logic has not confirmed \(menuPath.last ?? "the track command"). Read logic://tracks before retrying, or you may do it twice.")
    }

    /// Turn a Control Bar button on or off, or flip it when `target` is nil, and confirm it
    /// from Logic's own button state. "Stop" turns playback and recording off.
    private func setTransport(_ name: String, what: String, to target: Bool?) -> ChannelResult {
        guard let window = AXLogicProElements.mainWindow(),
              !AXLogicProElements.transportContainers(in: window).isEmpty else {
            return .error("Cannot locate Logic's Control Bar")
        }
        let stopping = name == "Stop"
        if stopping, AXLogicProElements.findTransportButton(named: "Play", in: window) == nil,
           AXLogicProElements.findTransportButton(named: "Record", in: window) == nil {
            return .error("Logic's Control Bar hides Play and Record")
        }
        let read = { () -> Bool? in
            guard AXLogicProElements.isMainWindow(window) else { return nil }
            return stopping ? AXLogicProElements.transportIsActive(in: window)
                : AXLogicProElements.transportToggleIsOn(name, in: window)
        }
        guard let target = target ?? read().map({ !$0 }) else {
            return .error("Cannot read \(what) in Logic's Control Bar")
        }
        let outcome = TransportSwitch.set(
            target,
            read: read,
            press: {
                let button = stopping
                    ? AXLogicProElements.findStopButton(in: window)
                    : AXLogicProElements.findTransportButton(named: name, in: window)
                guard let button, AXLogicProElements.isMainWindow(window) else { return false }
                return AXHelpers.performAction(button, kAXPressAction)
            },
            attempts: name == "Record" ? 200 : 70
        )
        guard AXLogicProElements.isMainWindow(window) else {
            return .terminal("Logic's main window changed. Check the transport before retrying.")
        }
        return TransportSwitch.result(outcome, what: what, target: target)
    }

    private func setTempo(params: [String: String]) -> ChannelResult {
        guard let target = TempoStepper.target(from: params) else {
            return .error("Missing or invalid 'bpm' parameter")
        }
        guard let window = AXLogicProElements.mainWindow() else {
            return .error("Cannot locate Logic's project window")
        }
        if let slider = AXLogicProElements.findTempoSlider(in: window) {
            let control = AXSteppedSlider.control(
                find: { AXLogicProElements.findTempoSlider(in: window) },
                range: AXSteppedSlider.range(of: slider) ?? 5...990
            )
            return TempoStepper.result(TempoStepper.drive(to: target, control: control), target: target)
        }
        // Older Logic: an editable tempo text field.
        guard AXLogicProElements.isMainWindow(window),
              let transport = AXLogicProElements.transportContainers(in: window).first else {
            return .error("Cannot locate Logic's transport bar")
        }
        let texts = AXHelpers.findAllDescendants(of: transport, role: kAXTextFieldRole, maxDepth: 4)
        for field in texts {
            let desc = AXHelpers.getDescription(field)?.lowercased() ?? ""
            guard desc.contains("tempo") || desc.contains("bpm") else { continue }
            let text = TempoStepper.format(target)
            AXHelpers.setAttribute(field, kAXValueAttribute, text as CFTypeRef)
            AXHelpers.performAction(field, kAXConfirmAction)
            Thread.sleep(forTimeInterval: ServerConfig.verifyAfterWriteDelay)
            let raw = AXHelpers.getValue(field)
            let shown = (raw as? NSNumber)?.doubleValue
                ?? (raw as? String).flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if let shown, abs(shown - target) <= TempoStepper.policy.tolerance {
                return .success("Tempo set to \(text) BPM (read back from Logic)")
            }
            let seen = shown.map { "\(TempoStepper.format($0)) BPM" } ?? "nothing readable"
            return .error("Wrote \(text) BPM to Logic's tempo field, but it shows \(seen)")
        }
        return .error("Cannot locate Logic's tempo control")
    }

    // MARK: - Tracks

    private func getTracks() -> ChannelResult {
        let headers = AXLogicProElements.allTrackHeaders()
        if headers.isEmpty {
            return .error("No track headers found — is a project open?")
        }
        let tracks = headers.enumerated().map { index, header in
            AXValueExtractors.extractTrackState(from: header, index: index)
        }
        return encodeResult(tracks)
    }

    private func getSelectedTrack() -> ChannelResult {
        let headers = AXLogicProElements.allTrackHeaders()
        for (index, header) in headers.enumerated() {
            if AXValueExtractors.isTrackSelected(header) {
                let track = AXValueExtractors.extractTrackState(from: header, index: index)
                return encodeResult(track)
            }
        }
        return .error("No track is currently selected")
    }

    private func selectTrack(params: [String: String]) async -> ChannelResult {
        guard let indexStr = params["index"], let index = Int(indexStr) else {
            return .error("Missing or invalid 'index' parameter")
        }
        if let failure = await selectTracks([index]) {
            return .error(failure)
        }
        return .success("{\"selected\":\(index)}")
    }

    // MARK: - Selection, color, stacks

    /// Select exactly `indices` and read the selection back. Returns nil on
    /// success, otherwise why Logic did not take it. Color and stack commands
    /// act on the selection, so they must never run on an unconfirmed one.
    private func selectTracks(_ indices: [Int]) async -> String? {
        if let app = AXLogicProElements.appRoot() {
            let windows: [AXUIElement] = AXHelpers.getAttribute(app, kAXWindowsAttribute) ?? []
            if windows.contains(where: { AXHelpers.getAttribute($0, kAXModalAttribute) == true }) {
                return "Logic is showing a dialog (for example \"Number of MIDI ports changed\" after the first MIDI command). Close it in Logic, then try again."
            }
        }
        guard let rail = AXLogicProElements.getTrackHeaders() else {
            return "Cannot locate the track list. Is a project open?"
        }
        let headers = AXHelpers.getChildren(rail)
        if let missing = indices.first(where: { !headers.indices.contains($0) }) {
            return "Track at index \(missing) not found (\(headers.count) tracks)"
        }
        let wanted = Set(indices)
        // Logic 13 ignores selection written to the track list but takes it from the Mixer.
        if let (mixer, strips) = Self.alignedMixerStrips(headers) {
            AXHelpers.setAttribute(mixer, kAXSelectedChildrenAttribute, indices.map { strips[$0] } as CFArray)
            if await selectionSettles(headers, wanted) { return nil }
        }
        AXHelpers.setAttribute(rail, kAXSelectedChildrenAttribute, indices.map { headers[$0] } as CFArray)
        if await selectionSettles(headers, wanted) { return nil }
        for (row, header) in headers.enumerated() {
            AXHelpers.setAttribute(header, kAXSelectedAttribute, NSNumber(value: wanted.contains(row)))
        }
        if await selectionSettles(headers, wanted) { return nil }
        // Server 0.1.0 selected a track by pressing its header, which some older Logic versions accept.
        if indices.count == 1 {
            AXHelpers.performAction(headers[indices[0]], kAXPressAction)
            if await selectionSettles(headers, wanted) { return nil }
        }
        return "Logic did not accept the track selection \(indices), so nothing was changed. "
            + "Show the Mixer in the main window (press X in Logic) and try again, or select the "
            + "tracks in Logic yourself and repeat the call with use_selection: true."
    }

    /// The Mixer and its strips, only when the strips line up with the tracks
    /// row for row, so a strip index always names the same track.
    private static func alignedMixerStrips(_ headers: [AXUIElement]) -> (AXUIElement, [AXUIElement])? {
        guard let mixer = AXLogicProElements.getMixerArea() else { return nil }
        let strips = AXHelpers.getChildren(mixer)
        let headerNames = headers.map(AXValueExtractors.extractTrackName)
        // A strip's AXDescription sometimes shows other text (measured: "140 1 4"),
        // but its name field's value is always the track name.
        let stripNames = strips.prefix(headers.count).map { AXLogicProElements.stripName($0) ?? "" }
        let stackRows = Set(headers.indices.filter { AXValueExtractors.isStackHeader(headers[$0]) })
        guard SessionOrganizer.mixerMatchesTracks(stripNames: Array(stripNames), trackNames: headerNames, stackRows: stackRows) else {
            return nil
        }
        return (mixer, strips)
    }

    private func selectionSettles(_ headers: [AXUIElement], _ wanted: Set<Int>) async -> Bool {
        for _ in 0..<8 {
            let matches = headers.indices.allSatisfy {
                AXValueExtractors.isRowSelected(headers[$0]) == wanted.contains($0)
            }
            if matches { return true }
            do { try await Task.sleep(for: .milliseconds(40)) } catch { return false }
        }
        return false
    }

    private static func selectedRows() -> [Int] {
        let headers = AXLogicProElements.allTrackHeaders()
        return headers.indices.filter { AXValueExtractors.isRowSelected(headers[$0]) }
    }

    private static func indexList(_ raw: String?) -> [Int]? {
        let parsed = raw?.split(separator: ",").compactMap { Int($0) } ?? []
        return parsed.isEmpty ? nil : parsed
    }

    /// Select the tracks named by `indices`, or confirm the user's own
    /// selection when `use_selection` is set. Returns the rows acted on.
    private func resolveTargets(_ params: [String: String]) async -> Result<[Int], AXFailure> {
        if let indices = Self.indexList(params["indices"]) {
            if let failure = await selectTracks(indices) { return .failure(AXFailure(failure)) }
            return .success(indices)
        }
        guard params["use_selection"] == "true" else {
            return .failure(AXFailure("Missing 'indices' (or use_selection: true)"))
        }
        let rows = Self.selectedRows()
        return rows.isEmpty ? .failure(AXFailure("No tracks are selected in Logic")) : .success(rows)
    }

    /// Logic greys out Track menu commands while it is in the background.
    private func pressMenu(_ path: [String]) async -> String? {
        guard await ProcessUtils.ensureLogicFrontmost() else {
            return "Could not bring Logic Pro to the front; it disables \(path.joined(separator: " > ")) in the background"
        }
        return pressMenuItem(path)
    }

    /// Press a menu item, with Logic already frontmost. Returns why it could not, or nil.
    private func pressMenuItem(_ path: [String]) -> String? {
        switch menuCommand(path) {
        case .failure(let failure): return failure.message
        case .success(let item):
            return AXHelpers.performAction(item, kAXPressAction) ? nil : "Failed to press \(path.joined(separator: " > "))"
        }
    }

    private func menuCommand(_ path: [String]) -> Result<AXUIElement, AXFailure> {
        let label = path.joined(separator: " > ")
        guard let item = AXLogicProElements.menuItem(path: path) else {
            return .failure(AXFailure("Cannot find the menu item \(label)"))
        }
        if let enabled: Bool = AXHelpers.getAttribute(item, kAXEnabledAttribute), !enabled {
            return .failure(AXFailure("\(label) is disabled in Logic right now"))
        }
        return .success(item)
    }

    /// Wait for a control in a dialog, sheet or palette Logic just opened.
    /// Searches sheets on the main window and every other window, never the
    /// main window's whole tree, which is large and holds unrelated matches.
    private func waitForDialogControl(role: String?, label: String) async -> AXUIElement? {
        for _ in 0..<20 {
            guard let app = AXLogicProElements.appRoot() else { return nil }
            let windows: [AXUIElement] = AXHelpers.getAttribute(app, kAXWindowsAttribute) ?? []
            let main = AXLogicProElements.mainWindow()
            let roots = windows.flatMap { window -> [AXUIElement] in
                guard let main, CFEqual(window, main) else { return [window] }
                return AXHelpers.getChildren(window).filter { AXHelpers.getRole($0) == kAXSheetRole }
            }
            for root in roots {
                if let hit = AXHelpers.findDescendant(of: root, role: role, title: label, maxDepth: 8)
                    ?? AXHelpers.findDescendant(of: root, role: role, description: label, maxDepth: 8) {
                    return hit
                }
            }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return nil }
        }
        return nil
    }

    /// Close a dialog this channel opened so it does not block Logic.
    private func cancelDialog() async {
        if let cancel = await waitForDialogControl(role: kAXButtonRole, label: "Cancel") {
            AXHelpers.performAction(cancel, kAXPressAction)
        }
    }

    private static func stackRows() -> [SessionOrganizer.StackRow] {
        AXLogicProElements.allTrackHeaders().enumerated().compactMap { row, header in
            guard AXValueExtractors.isStackHeader(header) else { return nil }
            return SessionOrganizer.StackRow(index: row, name: AXValueExtractors.extractTrackState(from: header, index: row).name)
        }
    }

    private static func stackCount() -> Int { stackRows().count }

    private func waitForStackCount(_ isDone: (Int) -> Bool) async -> Bool {
        for _ in 0..<60 {
            if isDone(Self.stackCount()) { return true }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return false }
        }
        return false
    }

    private func setTrackColor(params: [String: String]) async -> ChannelResult {
        guard let colorStr = params["color"], let color = Int(colorStr), color >= 1 else {
            return .error("Missing or invalid 'color' parameter")
        }
        let rows: [Int]
        switch await resolveTargets(params) {
        case .success(let resolved): rows = resolved
        case .failure(let failure): return .error(failure.message)
        }
        let wasOpen = Self.colorPalette() != nil
        if !wasOpen, let failure = await pressMenu(["Track", "Assign Track Color…"]) {
            // Older Logic versions open the same palette from View > Show Colors.
            guard await pressMenu(["View", "Show Colors"]) == nil else { return .error(failure) }
        }
        var palette: AXUIElement?
        for _ in 0..<20 where palette == nil {
            palette = Self.colorPalette()
            if palette == nil {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return .error("Cancelled") }
            }
        }
        guard let palette else {
            return .error("Logic's color palette did not open")
        }
        if !wasOpen {
            // A newly opened palette is still moving into place.
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return .error("Cancelled") }
        }
        let cells = AXHelpers.findAllDescendants(of: palette, maxDepth: 4)
            .filter { AXHelpers.getChildren($0).isEmpty && Self.actions($0).contains(kAXPressAction) }
        let swatches = SessionOrganizer.paletteSwatches(cells.compactMap { cell -> (AXUIElement, CGPoint)? in
            guard let value: AXValue = AXHelpers.getAttribute(cell, kAXPositionAttribute) else { return nil }
            var origin = CGPoint.zero
            return AXValueGetValue(value, .cgPoint, &origin) ? (cell, origin) : nil
        })
        guard swatches.indices.contains(color - 1) else {
            return .error("Logic's palette has \(swatches.count) colors; choose 1-\(swatches.count)")
        }
        let (swatch, center) = swatches[color - 1]
        guard await ProcessUtils.ensureLogicFrontmost() else {
            return .error("Could not bring Logic Pro to the front to use the color palette")
        }
        // Logic 13's swatches report success to AXPress and do nothing, so a real click follows.
        AXHelpers.performAction(swatch, kAXPressAction)
        if await Self.undoBecomes("Undo Change Track Color", tries: 6) {
            return .unverified("{\"tracks\":\(rows),\"color\":\(color)}")
        }
        guard Self.click(at: center) else {
            return .error("Could not post a mouse click")
        }
        if await Self.undoBecomes("Undo Change Track Color", tries: 40) {
            // Logic does not expose track color to Accessibility; the undo entry is the readback.
            return .unverified("{\"tracks\":\(rows),\"color\":\(color)}")
        }
        return .error("Clicked Color \(color) but Logic recorded no change. If the tracks already have that color, nothing needed to change.")
    }

    private static func actions(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        AXUIElementCopyActionNames(element, &names)
        return (names as? [String]) ?? []
    }

    private static func undoBecomes(_ title: String, tries: Int) async -> Bool {
        for _ in 0..<tries {
            if undoTitle() == title { return true }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return false }
        }
        return false
    }

    private static func colorPalette() -> AXUIElement? {
        guard let app = AXLogicProElements.appRoot() else { return nil }
        let windows: [AXUIElement] = AXHelpers.getAttribute(app, kAXWindowsAttribute) ?? []
        return windows.first {
            AXHelpers.getTitle($0) == "Color" && AXHelpers.getAttribute($0, kAXSubroleAttribute) == kAXFloatingWindowSubrole
        }
    }

    private static func undoTitle() -> String? {
        guard let bar = AXLogicProElements.getMenuBar(),
              let edit = AXHelpers.getChildren(bar).first(where: { AXHelpers.getTitle($0) == "Edit" }),
              let menu = AXHelpers.getChildren(edit).first,
              let first = AXHelpers.getChildren(menu).first else { return nil }
        return AXHelpers.getTitle(first)
    }

    /// A real left click, then the pointer goes back where it was.
    private static func click(at point: CGPoint) -> Bool {
        let source = CGEventSource(stateID: .hidSystemState)
        let saved = CGEvent(source: nil)?.location
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                      mouseCursorPosition: point, mouseButton: .left) else { return false }
            event.post(tap: .cghidEventTap)
            usleep(40_000)
        }
        if let saved { CGWarpMouseCursorPosition(saved) }
        return true
    }

    private func createTrackStack(params: [String: String]) async -> ChannelResult {
        let kindLabel = params["kind"] == "summing" ? "Summing stack" : "Folder stack"
        let rows: [Int]
        switch await resolveTargets(params) {
        case .success(let resolved): rows = resolved
        case .failure(let failure): return .error(failure.message)
        }
        let stacksBefore = Self.stackRows()
        if let failure = await pressMenu(["Track", "Create Track Stack…"]) {
            return .error(failure)
        }
        // Logic 13 labels the choice "Folder stack"; earlier versions use "Folder Stack".
        var kind = await waitForDialogControl(role: kAXRadioButtonRole, label: kindLabel)
        if kind == nil {
            kind = await waitForDialogControl(role: kAXRadioButtonRole, label: kindLabel.capitalized)
        }
        guard let kind, AXHelpers.performAction(kind, kAXPressAction) else {
            await cancelDialog()
            return .error("The Create Track Stack dialog did not offer '\(kindLabel)'")
        }
        guard let create = await waitForDialogControl(role: kAXButtonRole, label: "Create"),
              AXHelpers.performAction(create, kAXPressAction) else {
            await cancelDialog()
            return .error("Could not press Create in the Create Track Stack dialog")
        }
        guard await waitForStackCount({ $0 > stacksBefore.count }) else {
            return .error("Logic did not create the track stack")
        }
        guard let stackIndex = SessionOrganizer.newStackRow(before: stacksBefore, after: Self.stackRows(), expected: rows.min()) else {
            return .error("Logic created a track stack but its row could not be found, so it was not named")
        }
        if let name = params["name"], !name.isEmpty {
            let renamed = await renameTrack(params: ["index": String(stackIndex), "name": name])
            guard renamed.isSuccess else {
                return .error("Created the stack at track \(stackIndex) but could not name it: \(renamed.message)")
            }
        }
        return encodeResult(StackResult(stackIndex: stackIndex, kind: kindLabel, tracks: rows, name: params["name"]))
    }

    /// See `ChannelStripReader.stackKind`. Menu state was not a usable signal: it depended on
    /// the selection route.
    private func getStackKind(params: [String: String]) async -> ChannelResult {
        guard let indexStr = params["index"], let index = Int(indexStr) else {
            return .error("Missing or invalid 'index' parameter")
        }
        let headers = AXLogicProElements.allTrackHeaders()
        guard headers.indices.contains(index), AXValueExtractors.isStackHeader(headers[index]) else {
            return .error("Track \(index) is not a track stack")
        }
        guard let (_, strips) = Self.alignedMixerStrips(headers) else {
            return .error("Show the Mixer in the main window (press X in Logic) so the stack type can be read")
        }
        let nestedPan = AXLogicProElements.stripControl(
            strips[index], role: kAXSliderRole, description: AXLogicProElements.StripControl.pan
        )
        guard let kind = nestedPan != nil ? .summing : ChannelStripReader.live.stackKind(of: strips[index]) else {
            return .error("Could not read all of stack \(index)'s channel strip, so its type is unknown. Nothing was changed.")
        }
        return .success("{\"index\":\(index),\"kind\":\"\(kind.rawValue)\"}")
    }

    /// Close every open stack, so each stack's tracks show up as a gap in
    /// Logic's track numbers. The arrow ignores AXPress (measured on Logic 13),
    /// so this clicks it.
    private func closeStacks() async -> ChannelResult {
        var closed = 0
        for _ in 0..<100 {
            let open = AXLogicProElements.allTrackHeaders()
                .compactMap(AXValueExtractors.stackArrow)
                .first { (AXHelpers.getValue($0) as? NSNumber)?.intValue == 1 }
            guard let arrow = open else { return .success("{\"closed\":\(closed)}") }
            guard await ProcessUtils.ensureLogicFrontmost() else {
                return .error("Could not bring Logic Pro to the front to close a track stack")
            }
            // Some Logic versions close a stack on AXPress; Logic 13 needs a real click.
            AXHelpers.performAction(arrow, kAXPressAction)
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return .error("Cancelled") }
            if (AXHelpers.getValue(arrow) as? NSNumber)?.intValue == 1 {
                guard let frame = AXHelpers.frame(arrow), Self.click(at: CGPoint(x: frame.midX, y: frame.midY)) else {
                    return .error("Could not click a track stack's arrow")
                }
            }
            var shut = false
            for _ in 0..<20 where !shut {
                shut = (AXHelpers.getValue(arrow) as? NSNumber)?.intValue == 0
                if !shut {
                    do { try await Task.sleep(for: .milliseconds(50)) } catch { return .error("Cancelled") }
                }
            }
            guard shut else { return .error("Clicked a track stack's arrow but the stack stayed open") }
            closed += 1
        }
        return .error("Could not close all track stacks")
    }

    private func flattenTrackStack(params: [String: String]) async -> ChannelResult {
        guard let indexStr = params["index"], let index = Int(indexStr) else {
            return .error("Missing or invalid 'index' parameter")
        }
        guard let header = AXLogicProElements.findTrackHeader(at: index) else {
            return .error("Track at index \(index) not found")
        }
        guard AXValueExtractors.isStackHeader(header) else {
            return .error("Track \(index) is not a track stack")
        }
        if let failure = await selectTracks([index]) {
            return .error(failure)
        }
        let stacksBefore = Self.stackCount()
        if let failure = await pressMenu(["Track", "Flatten Stack"]) {
            return .error(failure)
        }
        guard await waitForStackCount({ $0 < stacksBefore }) else {
            return .error("Logic did not flatten the stack at track \(index)")
        }
        return .success("{\"flattened\":\(index)}")
    }

    private func setTrackToggle(
        params: [String: String], button buttonName: String, stateKey: String
    ) async -> ChannelResult {
        guard let indexStr = params["index"], let index = Int(indexStr) else {
            return .error("Missing or invalid 'index' parameter")
        }
        guard let desired = params[stateKey].flatMap(Bool.init) else {
            return .error("Missing or invalid '\(stateKey)' parameter")
        }
        let finder: (Int) -> AXUIElement? = switch buttonName {
        case "Input Monitoring": AXLogicProElements.findTrackInputMonitorButton
        case "Mute": AXLogicProElements.findTrackMuteButton
        case "Solo": AXLogicProElements.findTrackSoloButton
        case "Record": AXLogicProElements.findTrackArmButton
        default: { _ in nil }
        }
        guard let button = finder(index) else {
            return .error("Track \(index) has no \(buttonName) button. Logic hides it on some track types, and when the track header is too narrow to show it.")
        }
        // Only a value that is clearly on or off counts; anything else means "can't read it".
        let state = { () -> Bool? in
            AXValueExtractors.toggleState(AXHelpers.getValue(button))
        }
        // The button flips on each press, so press only when it isn't already in the requested state.
        guard let current = state() else {
            return .error("Cannot read \(buttonName) state on track \(index); not toggling blind")
        }
        let reply = { (changed: Bool) in
            ChannelResult.success("{\"track\":\(index),\"\(stateKey)\":\(desired),\"changed\":\(changed)}")
        }
        if current == desired { return reply(false) }
        guard await ProcessUtils.ensureLogicFrontmost() else {
            return .error("Could not bring Logic Pro to the front to press \(buttonName)")
        }
        // Logic 13 accepts AXPress on these buttons and ignores it, so a real click follows.
        AXHelpers.performAction(button, kAXPressAction)
        if await Self.waitForToggle(state, toBe: desired) { return reply(true) }
        // Click only when the button is still readable and still wrong, the call wasn't
        // cancelled, and nothing (a dialog, another app) covers the spot we would click.
        switch state() {
        case desired: return reply(true)
        case nil: return .error("Pressed \(buttonName) on track \(index); its state is now unknown")
        default: break
        }
        guard !Task.isCancelled else {
            return .error("Cancelled; \(buttonName) on track \(index) is still \(desired ? "off" : "on")")
        }
        guard let frame = AXHelpers.frame(button) else {
            return .error("Cannot locate \(buttonName) on track \(index) to click it")
        }
        let point = CGPoint(x: frame.midX, y: frame.midY)
        guard Self.isOnTop(button, at: point) else {
            return .error("Something is covering \(buttonName) on track \(index); close it and try again")
        }
        guard Self.click(at: point) else {
            return .error("Could not click \(buttonName) on track \(index)")
        }
        if await Self.waitForToggle(state, toBe: desired) { return reply(true) }
        return .error("Clicked \(buttonName) on track \(index) but could not confirm it is \(desired ? "on" : "off"); read logic://tracks to check")
    }

    /// True when the element under `point` is `element` or one of its children.
    private static func isOnTop(_ element: AXUIElement, at point: CGPoint) -> Bool {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(
            AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit
        ) == .success else { return false }
        var current = hit
        for _ in 0..<6 {
            guard let node = current else { return false }
            if CFEqual(node, element) { return true }
            current = AXHelpers.getAttribute(node, kAXParentAttribute)
        }
        return false
    }

    private static func waitForToggle(_ state: () -> Bool?, toBe desired: Bool) async -> Bool {
        for _ in 0..<20 {
            if state() == desired { return true }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return false }
        }
        return false
    }

    /// Logic 13's track name field is read-only to Accessibility, so this uses
    /// Track > Rename Track, types into the field it opens, and reads the name back.
    private func renameTrack(params: [String: String]) async -> ChannelResult {
        guard let indexStr = params["index"], let index = Int(indexStr),
              let name = params["name"], !name.isEmpty else {
            return .error("Missing 'index' or 'name' parameter")
        }
        if let failure = await selectTracks([index]) {
            return .error(failure)
        }
        var field: AXUIElement?
        if await pressMenu(["Track", "Rename Track"]) != nil {
            // Older Logic versions without Track > Rename Track let the name field be typed into.
            field = AXLogicProElements.findTrackNameField(trackIndex: index)
            field.map { AXHelpers.performAction($0, kAXPressAction) }
        }
        for _ in 0..<20 where field == nil {
            if let app = AXLogicProElements.appRoot(),
               let focused: AXUIElement = AXHelpers.getAttribute(app, kAXFocusedUIElementAttribute),
               AXHelpers.getRole(focused) == kAXTextFieldRole {
                field = focused
            } else {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return .error("Cancelled") }
            }
        }
        guard let field else {
            return .error("Logic did not open a name field for track \(index)")
        }
        guard AXHelpers.setAttribute(field, kAXValueAttribute, name as CFTypeRef) else {
            return .error("Logic did not accept the new name for track \(index)")
        }
        AXHelpers.performAction(field, kAXConfirmAction)
        for _ in 0..<20 {
            if let header = AXLogicProElements.findTrackHeader(at: index),
               AXValueExtractors.extractTrackState(from: header, index: index).name == name {
                return encodeResult(["track": String(index), "name": name])
            }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { break }
        }
        return .error("Renamed track \(index) but Logic does not show the name '\(name)'")
    }

    // MARK: - Mixer

    private enum MixerTarget {
        case volume
        case pan
    }

    /// Read `project`'s Marker List, opening it if needed. With `expecting`, wait until it shows
    /// that many markers: an open list keeps showing its old rows for a moment after a change.
    private func readMarkers(
        of project: ProjectIdentity, expecting count: Int? = nil
    ) async -> Result<[MarkerState], AXFailure> {
        let window: AXUIElement
        var opened = false
        if case .found(let list) = AXLogicProElements.markerList(of: project) {
            window = list
        } else {
            guard AXLogicProElements.mainWindow().flatMap(AXLogicProElements.projectIdentity) == project else {
                return .failure(AXFailure("Logic's active project changed; its Marker List was not opened"))
            }
            guard let app = AXLogicProElements.appRoot(),
                  let item = AXLogicProElements.menuItem(path: ["Navigate", "Open Marker List"]),
                  let previous: [AXUIElement] = AXHelpers.getAttribute(app, kAXWindowsAttribute) else {
                return .failure(AXFailure("Cannot find Navigate > Open Marker List"))
            }
            AXHelpers.performAction(item, kAXPressAction)
            guard let list = await AXHelpers.poll(seconds: 2, { () -> AXUIElement? in
                guard case .found(let list) = AXLogicProElements.markerList(of: project, openedAfter: previous) else { return nil }
                return list
            }) else {
                if case .notOurs = AXLogicProElements.markerList(of: project, openedAfter: previous) {
                    return .failure(AXFailure("Cannot tell whether the open Marker List belongs to '\(project.name)'. Close other projects and their Marker Lists, then try again."))
                }
                return .failure(AXFailure("The Marker List did not open"))
            }
            window = list
            opened = true
        }
        defer {
            if opened, let close: AXUIElement = AXHelpers.getAttribute(window, kAXCloseButtonAttribute) {
                AXHelpers.performAction(close, kAXPressAction)
            }
        }
        let markers = await AXHelpers.poll(seconds: 2) { () -> [MarkerState]? in
            guard let table = AXHelpers.findDescendant(of: window, role: kAXTableRole, maxDepth: 6),
                  let children: [AXUIElement] = AXHelpers.getAttribute(table, kAXChildrenAttribute) else { return nil }
            let rows = children.filter { AXHelpers.getRole($0) == kAXRowRole }
            if rows.isEmpty {
                let labels = AXHelpers.findAllDescendants(of: window, role: kAXStaticTextRole, maxDepth: 6)
                // The count label is localized ("0 markers"), but always starts with the number.
                guard labels.contains(where: {
                    AXValueExtractors.extractTextValue($0)?.range(of: #"^0\s"#, options: .regularExpression) != nil
                }) else { return nil }
            }
            var markers: [MarkerState] = []
            for (index, row) in rows.enumerated() {
                let position = AXHelpers.findAllDescendants(of: row, role: kAXSliderRole, maxDepth: 3)
                    .prefix(4).compactMap { AXValueExtractors.extractSliderValue($0).flatMap(Int.init(exactly:)) }
                guard position.count == 4 else { return nil }
                let name = AXHelpers.findAllDescendants(of: row, role: kAXCellRole, maxDepth: 2)
                    .compactMap(AXHelpers.getDescription).first { !$0.isEmpty } ?? ""
                markers.append(MarkerState(id: index, name: name, position: position.map(String.init).joined(separator: " ")))
            }
            return count == nil || markers.count == count ? markers : nil
        }
        return markers.map(Result.success) ?? .failure(AXFailure("Could not read the full Marker List"))
    }

    private func getMixerState() -> ChannelResult {
        guard let mixer = AXLogicProElements.getMixerArea() else {
            return .error("Cannot locate mixer — is it visible?")
        }
        let strips = AXHelpers.getChildren(mixer)
        let channelStrips = strips.enumerated().map { index, strip in
            Self.channelStripState(for: strip, index: index)
        }
        return encodeResult(channelStrips)
    }

    private func getChannelStrip(params: [String: String]) -> ChannelResult {
        guard let indexStr = params["index"], let index = Int(indexStr) else {
            return .error("Missing or invalid 'index' parameter")
        }
        guard let mixer = AXLogicProElements.getMixerArea() else {
            return .error("Cannot locate mixer — is it visible?")
        }
        let strips = AXHelpers.getChildren(mixer)
        guard index >= 0 && index < strips.count else {
            return .error("Channel strip index \(index) out of range")
        }
        return encodeResult(Self.channelStripState(for: strips[index], index: index))
    }

    /// Read one channel strip. Shared by mixer.get_state and
    /// mixer.get_channel_strip so both resolve controls the same way.
    private static func channelStripState(for strip: AXUIElement, index: Int) -> ChannelStripState {
        let fader = AXLogicProElements.stripControl(
            strip, role: kAXSliderRole, description: AXLogicProElements.StripControl.volume
        )
        let panKnob = AXLogicProElements.stripControl(
            strip, role: kAXSliderRole, description: AXLogicProElements.StripControl.pan
        )
        let eqButton = AXLogicProElements.stripControl(
            strip, role: kAXButtonRole, description: AXLogicProElements.StripControl.eq
        )
        // Report in the units logic_mixer writes: volume 0-1 of the fader's travel
        // (plus Logic's dB readout), pan -1 (left) to 1 (right).
        let faderRange = fader.flatMap(AXSteppedSlider.range) ?? 0...233
        return ChannelStripState(
            trackIndex: index,
            name: AXHelpers.getDescription(strip),
            volume: fader.flatMap(AXSteppedSlider.rawValue).map {
                MixerScale.normalizedFader(position: $0, range: faderRange)
            } ?? 0.0,
            volumeDb: fader.flatMap { MixerScale.decibels(from: AXSteppedSlider.valueDescription($0)) }
                .map(MixerScale.formatDecibels),
            pan: panKnob.flatMap(AXSteppedSlider.rawValue).map { MixerScale.normalizedPan(position: $0) } ?? 0.0,
            eqEnabled: AXLabels.onState.matches(
                eqButton.flatMap { AXHelpers.getAttribute($0, kAXValueAttribute) }
            ),
            plugins: try? readInserts(of: strip, named: "This strip").get().map(\.state)
        )
    }

    private typealias Insert = (slot: AXLogicProElements.PluginSlot, state: PluginSlotState)

    /// Every loaded insert with its bypass state. One unreadable insert fails the whole read,
    /// because dropping it would shift the slot numbers after it.
    private static func readInserts(of strip: AXUIElement, named name: String) -> Result<[Insert], AXFailure> {
        switch AXLogicProElements.pluginSlots(in: strip) {
        case .unreadable:
            return .failure(AXFailure("\(name): could not read every insert, so slot numbers are not safe to use. Try again."))
        case .hidden(let count):
            return .failure(AXFailure("\(name) has \(count) plugin slot(s) whose names Logic hides because the insert area "
                + "is collapsed. Make the Mixer taller so the inserts are visible."))
        case .loaded(let slots):
            let inserts = slots.compactMap { slot -> Insert? in
                AXValueExtractors.extractCheckboxState(slot.bypassCheckbox).map {
                    (slot, PluginSlotState(index: slot.index, name: slot.name, isBypassed: $0))
                }
            }
            guard inserts.count == slots.count else {
                return .failure(AXFailure("\(name): could not read every insert's bypass state. Try again."))
            }
            return .success(inserts)
        }
    }

    // MARK: - Plugins

    private func listPlugins(params: [String: String]) -> ChannelResult {
        guard let index = params["track_index"].flatMap(Int.init) else {
            return .error("Missing or invalid 'track_index' parameter")
        }
        switch bindStrip(track: index).flatMap({ Self.readInserts(of: $0.strip, named: $0.name) }) {
        case .success(let inserts): return encodeResult(inserts.map(\.state))
        case .failure(let failure): return .error(failure.message)
        }
    }

    private func setPluginBypass(params: [String: String]) async -> ChannelResult {
        guard let index = params["track_index"].flatMap(Int.init) else {
            return .error("Missing or invalid 'track_index' parameter")
        }
        guard let slotIndex = params["slot"].flatMap(Int.init) else {
            return .error("Missing or invalid 'slot' parameter")
        }
        guard let desired = params["bypassed"].flatMap(Bool.init) else {
            return .error("Missing or invalid 'bypassed' parameter")
        }
        let inserts: [Insert]
        switch bindStrip(track: index).flatMap({ Self.readInserts(of: $0.strip, named: $0.name) }) {
        case .success(let read): inserts = read
        case .failure(let failure): return .error(failure.message)
        }
        guard inserts.indices.contains(slotIndex) else {
            return .error("Track \(index) has \(inserts.count) loaded plugin(s); slot \(slotIndex) does not exist")
        }
        let (slot, state) = inserts[slotIndex]
        if state.isBypassed != desired {
            guard AXHelpers.performAction(slot.bypassCheckbox, kAXPressAction) else {
                return .error("Failed to press bypass on \(slot.name)")
            }
        }
        // Logic updates the checkbox's AXValue asynchronously after a press;
        // reading it straight away returns the old state.
        let settled = await AXHelpers.poll(seconds: 2) {
            AXValueExtractors.extractCheckboxState(slot.bypassCheckbox) == desired ? true : nil
        }
        guard settled != nil else {
            return .terminal("Could not confirm that bypass on \(slot.name) is \(desired). Read list_plugins before retrying.")
        }
        return encodeResult(PluginSlotState(index: slot.index, name: slot.name, isBypassed: desired))
    }

    private static let mixerClosedMessage =
        "Logic's Mixer is not open. Open it (press X in Logic) so its faders can be read and set."

    /// The one mixer strip that belongs to a track, matched by a name no other track or strip has.
    private struct BoundStrip {
        /// "'Bass' (track 3)"
        let name: String
        let strip: AXUIElement
        /// The strip again, or nil once the project, the track list or the Mixer changed.
        let current: () -> AXUIElement?
    }

    private func bindStrip(track index: Int) -> Result<BoundStrip, AXFailure> {
        guard let window = AXLogicProElements.mainWindow(),
              let mixer = AXLogicProElements.getMixerArea(in: window) else {
            return .failure(AXFailure(Self.mixerClosedMessage))
        }
        guard let rail = AXLogicProElements.getTrackHeaders(in: window) else {
            return .failure(AXFailure("Cannot locate Logic's track list"))
        }
        let headers = AXHelpers.getChildren(rail)
        guard let binding = MixerStripTarget.track(
            index: index, trackNames: headers.map(AXValueExtractors.extractTrackName),
            stripNames: AXHelpers.getChildren(mixer).map(AXLogicProElements.stripName)
        ) else {
            return .failure(AXFailure("Cannot match track \(index) to a unique mixer strip. Its name must differ from every other track's. Check logic://tracks and the Mixer in Tracks view."))
        }
        let header = headers[index]
        let current = { () -> AXUIElement? in
            guard AXLogicProElements.isMainWindow(window) else { return nil }
            let rows = AXHelpers.getChildren(rail)
            guard rows.indices.contains(index), CFEqual(header, rows[index]),
                  AXValueExtractors.extractTrackName(from: header) == binding.name else { return nil }
            return binding.resolve(in: AXHelpers.getChildren(mixer), name: AXLogicProElements.stripName)
        }
        guard let strip = current() else {
            return .failure(AXFailure("The track list or Mixer changed while track \(index) was being matched. Try again."))
        }
        return .success(BoundStrip(name: "'\(binding.name)' (track \(index))", strip: strip, current: current))
    }

    private func setMixerValue(params: [String: String], target: MixerTarget) -> ChannelResult {
        guard let index = params["track"].flatMap(Int.init) else {
            return .error("Missing or invalid 'track' parameter")
        }
        let bound: BoundStrip
        switch bindStrip(track: index) {
        case .success(let match): bound = match
        case .failure(let failure): return .error(failure.message)
        }
        let name = bound.name
        let description = target == .volume
            ? AXLogicProElements.StripControl.volume
            : AXLogicProElements.StripControl.pan
        let find = {
            bound.current().flatMap { AXLogicProElements.stripControl($0, role: kAXSliderRole, description: description) }
        }
        switch target {
        case .volume:
            return setFader(find: find, name: name, params: params)
        case .pan:
            guard let valueStr = params["value"], let value = Double(valueStr) else {
                return .error("Missing or invalid 'value' parameter")
            }
            guard let knob = find() else { return .error("\(name) has no pan control") }
            let position = MixerScale.panPosition(normalized: value)
            let control = AXSteppedSlider.control(
                find: find, range: AXSteppedSlider.range(of: knob) ?? MixerScale.panLeft...MixerScale.panRight
            )
            let outcome = SteppedControl.drive(to: position, control: control, policy: MixerScale.positionPolicy)
            return Self.mixerResult(outcome, what: "pan", name: name, target: position, format: {
                "\(Int($0)) (\(String(format: "%.2f", MixerScale.normalizedPan(position: $0))))"
            })
        }
    }

    private func setMasterVolume(params: [String: String]) -> ChannelResult {
        guard let window = AXLogicProElements.mainWindow(),
              let mixer = AXLogicProElements.getMixerArea(in: window) else { return .error(Self.mixerClosedMessage) }
        let descriptions = AXHelpers.getChildren(mixer).map(AXHelpers.getDescription)
        guard let binding = MixerStripTarget.master(descriptions: descriptions) else {
            return .error("Cannot identify a unique Master or Stereo Out strip in the Mixer")
        }
        let find = { () -> AXUIElement? in
            guard AXLogicProElements.isMainWindow(window),
                  let strip = binding.resolve(in: AXHelpers.getChildren(mixer), name: AXHelpers.getDescription)
            else { return nil }
            return AXLogicProElements.stripControl(
                strip, role: kAXSliderRole, description: AXLogicProElements.StripControl.volume
            )
        }
        return setFader(find: find, name: binding.name, params: params)
    }

    /// Move a volume fader to `db` (Logic's own dB readout) or `value` (0-1 of its
    /// travel), stepping it and confirming each step by reading Logic back.
    private func setFader(
        find: @escaping () -> AXUIElement?, name: String, params: [String: String]
    ) -> ChannelResult {
        guard let fader = find() else { return .error("\(name) has no volume fader") }
        let positions = AXSteppedSlider.range(of: fader) ?? 0...233
        let summary = { (expected: Double) -> String? in
            guard let slider = find(), let position = AXSteppedSlider.rawValue(slider) else { return nil }
            let db = MixerScale.decibels(from: AXSteppedSlider.valueDescription(slider))
            guard (params["db"] == nil ? position : db) == expected else { return nil }
            let normalized = MixerScale.normalizedFader(position: position, range: positions)
            return "\(db.map(MixerScale.formatDecibels) ?? "? dB") (fader \(Int(position)) of "
                + "\(Int(positions.upperBound)), value \(String(format: "%.2f", normalized)))"
        }
        if let dbStr = params["db"] {
            guard let db = Double(dbStr), db.isFinite else { return .error("Invalid 'db' parameter") }
            let control = AXSteppedSlider.control(find: find, range: -Double.infinity...6) {
                MixerScale.decibels(from: AXSteppedSlider.valueDescription($0))
            }
            let outcome = SteppedControl.drive(to: db, control: control, policy: MixerScale.decibelPolicy)
            return Self.mixerResult(
                outcome, what: "volume", name: name, target: db, format: MixerScale.formatDecibels, shown: summary
            )
        }
        guard let valueStr = params["value"], let value = Double(valueStr) else {
            return .error("Missing 'value' (0.0-1.0) or 'db' parameter")
        }
        let position = MixerScale.faderPosition(normalized: value, range: positions)
        let control = AXSteppedSlider.control(find: find, range: positions)
        let outcome = SteppedControl.drive(to: position, control: control, policy: MixerScale.positionPolicy)
        return Self.mixerResult(
            outcome, what: "volume", name: name, target: position, format: { "fader \(Int($0))" }, shown: summary
        )
    }

    /// Success only when Logic's readback agrees; the message says what Logic shows.
    static func mixerResult(
        _ outcome: SteppedControl.Outcome, what: String, name: String, target: Double,
        format: (Double) -> String, shown: ((Double) -> String?)? = nil
    ) -> ChannelResult {
        switch outcome {
        case .reached(let value), .closest(let value):
            let level: String
            if let shown {
                guard let confirmed = shown(value) else {
                    return .error("Could not confirm the final \(what) of \(name). Check Logic before retrying.")
                }
                level = confirmed
            } else {
                level = format(value)
            }
            let detail = if case .closest = outcome { ", the nearest step to \(format(target))" } else { "" }
            return .success("Set \(what) of \(name) to \(level)\(detail) (read back from Logic)")
        case .failed(let failure):
            return .error(SteppedControl.message(
                for: failure, target: target, what: "\(what) on \(name)", format: format
            ))
        }
    }

    // MARK: - Project

    private static func lastProjectWrite(_ project: URL) -> Date? {
        let alternatives = project.appendingPathComponent("Alternatives")
        let folders = (try? FileManager.default.contentsOfDirectory(at: alternatives, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap {
            try? $0.appendingPathComponent("ProjectData").resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }.max()
    }

    private static func activeProject() -> URL? {
        AXLogicProElements.mainWindow().flatMap(AXLogicProElements.documentURL)
    }

    /// Press Edit > Undo or Redo. `.error` means no menu item was found, for example in a
    /// language `AXLabels` does not know, so the keyboard shortcut may still be tried.
    private func pressEditMenuItem(_ command: AXLabel) -> ChannelResult {
        guard let bar = AXLogicProElements.getMenuBar(),
              let edit = AXHelpers.getChildren(bar).first(where: { AXLabels.editMenu.matches(AXHelpers.getTitle($0)) }) else {
            return .error("Cannot find the Edit menu")
        }
        AXHelpers.performAction(edit, kAXPressAction)
        usleep(150_000)
        guard let menu = AXHelpers.getChildren(edit).first else { return .error("Cannot open the Edit menu") }
        guard let item = AXHelpers.getChildren(menu).first(where: { command.isMenuCommand(AXHelpers.getTitle($0)) }) else {
            AXHelpers.performAction(menu, kAXCancelAction)
            usleep(300_000)
            return .error("Cannot find Edit > \(command)")
        }
        let title = AXHelpers.getTitle(item) ?? command.description
        guard (AXHelpers.getAttribute(item, kAXEnabledAttribute) as Bool?) ?? true,
              AXHelpers.performAction(item, kAXPressAction) else {
            AXHelpers.performAction(menu, kAXCancelAction)
            return .terminal("Nothing to \(command.description.lowercased())")
        }
        usleep(300_000)  // let the menu finish closing; an immediate click elsewhere can be lost
        return .unverified("Pressed \(title). Logic has no independent undo-history readback.")
    }

    private func getProjectInfo() -> ChannelResult {
        guard let window = AXLogicProElements.mainWindow() else {
            return .error("Cannot locate Logic Pro main window")
        }
        let title = AXHelpers.getTitle(window) ?? "Unknown"
        var info = ProjectInfo()
        info.name = title
        info.lastUpdated = Date()
        return encodeResult(info)
    }

    // MARK: - JSON encoding

    private func encodeResult<T: Encodable>(_ value: T) -> ChannelResult {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            let data = try encoder.encode(value)
            guard let json = String(data: data, encoding: .utf8) else {
                return .error("Failed to encode result to UTF-8")
            }
            return .success(json)
        } catch {
            return .error("JSON encoding failed: \(error.localizedDescription)")
        }
    }
}

private struct StackResult: Encodable {
    let stackIndex: Int
    let kind: String
    let tracks: [Int]
    let name: String?
}

private struct AXFailure: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

// MARK: - Errors

enum AccessibilityError: Error, CustomStringConvertible {
    case notTrusted

    var description: String {
        switch self {
        case .notTrusted:
            return "Process is not trusted for Accessibility. Add it in System Preferences > Privacy & Security > Accessibility."
        }
    }
}
