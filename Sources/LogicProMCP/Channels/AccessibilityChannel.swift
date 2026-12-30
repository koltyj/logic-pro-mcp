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

    /// Reads of many elements, with the seconds each may take in total.
    private static let readLimits: [String: Double] = [
        "transport.get_state": 3, "project.get_info": 5, "project.get_identity": 3, "track.get_selected": 20,
        "mixer.get_state": 30, "mixer.get_channel_strip": 10, "plugin.list": 20,
    ]

    func execute(operation: String, params: [String: String]) async -> ChannelResult {
        if let limit = Self.readLimits[operation], ProcessUtils.isLogicProRunning {
            switch AXReadBudget.run(seconds: limit, { read(operation, params: params) }) {
            case .success(let result): return result
            case .failure(let exhausted): return .error(exhausted.message)
            }
        }
        if ProjectWindow.target == nil,
           ["track.rename", "track.set_color", "track.create_stack", "track.close_stacks", "track.change_stack", "track.flatten_stack",
            "track.set_mute", "track.set_solo", "track.set_arm", "track.set_input_monitoring"].contains(operation) {
            let original: ProjectWindow
            do { original = try await ProjectWindow.checked() }
            catch { return .error(error.rawValue) }
            return await ProjectWindow.$target.withValue(original) {
                await perform(operation: operation, params: params)
            }
        }
        return await perform(operation: operation, params: params)
    }

    private func read(_ operation: String, params: [String: String]) -> ChannelResult {
        switch operation {
        case "transport.get_state": getTransportState()
        case "project.get_info": getProjectInfo()
        case "project.get_identity": getProjectIdentity()
        case "track.get_selected": getSelectedTrack()
        case "mixer.get_state": getMixerState()
        case "mixer.get_channel_strip": getChannelStrip(params: params)
        case "plugin.list": listPlugins(params: params)
        default: .error("Unsupported AX read: \(operation)")
        }
    }

    private func perform(operation: String, params: [String: String]) async -> ChannelResult {
        if operation == "project.open" {
            guard PermissionChecker.checkAccessibility(), let path = params["path"],
                  let bundle = ProcessUtils.installedLogicProBundleID(),
                  let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
                return .error("Opening a project requires Logic Pro and Accessibility permission")
            }
            let target = URL(fileURLWithPath: path).standardizedFileURL
            let running = ProcessUtils.isLogicProRunning
            let opened = await Bounded.wait(seconds: 30) { done in
                NSWorkspace.shared.open([target], withApplicationAt: app, configuration: .init()) { _, error in
                    done(error?.localizedDescription ?? "")
                }
            }
            guard let failure = opened else {
                return .terminal("macOS did not answer within 30 seconds, so \(path) may still open. Check Logic before retrying.")
            }
            guard failure.isEmpty else { return .terminal("Could not open \(path): \(failure)") }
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
            return await movePlayhead(to: position)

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
        case "view.show_mixer":
            let result = setTransport("Mixer", what: "Mixer", to: true)
            guard result.isSuccess else { return result }
            // Its strips appear a moment later.
            _ = await AXHelpers.poll(seconds: 3) { () -> Bool? in
                guard case .matched? = (try? Self.identifiedRows().get()).map({ Self.matchMixer($0.map(\.row)) }) else { return nil }
                return true
            }
            return result
        case "view.hide_mixer":
            return setTransport("Mixer", what: "Mixer", to: false)
        case "view.toggle_inspector":
            return setTransport("Inspector", what: "Inspector", to: nil)
        case "view.toggle_library":
            return setTransport("Library", what: "Library", to: nil)

        case "track.get_tracks":
            return await getTracks()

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
            return await setTrackToggle(params: params, control: .mute, name: "Mute", stateKey: "muted")
        case "track.set_solo":
            return await setTrackToggle(params: params, control: .solo, name: "Solo", stateKey: "soloed")
        case "track.set_input_monitoring":
            return await setTrackToggle(params: params, control: .inputMonitoring, name: "Input Monitoring", stateKey: "enabled")
        case "track.set_arm":
            return await setTrackToggle(params: params, control: .record, name: "Record", stateKey: "armed")
        case "track.rename":
            return await renameTrack(params: params)
        case "track.get_unnamed_stacks":
            let window = ProjectWindow.target
            return encodeResult(unnamedStacks.filter {
                window.map { [here = $0.window] in CFEqual(here.window, $0.window) && here.project == $0.project } ?? false
            }.map(\.stack))
        case "track.close_color_windows":
            closeColorWindows()
            return .success("{}")
        case "track.set_color":
            return await setTrackColor(params: params)
        case "track.create_stack":
            return await createTrackStack(params: params)
        case "track.flatten_stack":
            guard let index = params["index"].flatMap(Int.init) else { return .error("Missing or invalid 'index' parameter") }
            return await StackList.flatten(at: index, on: self)
        case "track.change_stack":
            guard let index = params["index"].flatMap(Int.init) else { return .error("Missing or invalid 'index' parameter") }
            return await StackList.change(at: index, adding: Self.indexList(params["adding"]) ?? [],
                                          removing: Self.indexList(params["removing"]) ?? [], on: self)
        case "track.close_stacks":
            return await closeStacks()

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
        case "nav.goto_marker":
            guard let project = AXLogicProElements.mainWindow().flatMap(AXLogicProElements.projectIdentity) else {
                return .error("Cannot identify the active project")
            }
            let markers: [MarkerState]
            switch await readMarkers(of: project) {
            case .success(let read): markers = read
            case .failure(let failure): return .error(failure.message)
            }
            let matches = markers.filter { marker in
                params["index"].map { Int($0) == marker.id }
                    ?? (params["name"].map { marker.name.caseInsensitiveCompare($0) == .orderedSame } == true)
            }
            guard matches.count == 1 else { return .error("Specify a unique marker name or index") }
            guard AXLogicProElements.mainWindow().flatMap(AXLogicProElements.projectIdentity) == project else {
                return .error("Logic's active project changed, so the playhead was not moved")
            }
            return await movePlayhead(to: matches[0].position.replacingOccurrences(of: " ", with: "."))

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
                  let item = ["New", "New…", "New..."].firstValue({ AXLogicProElements.menuItem(path: ["File", $0]) }) else {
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
            // In the background Logic greys out Save, but accepts a press and does nothing. It enables Save a
            // moment after it came to the front. Close works in the background (measured on Logic 13).
            if operation == "project.save" {
                guard await ProcessUtils.ensureLogicFrontmost() else { return .error("\(ProcessUtils.notInFront), so nothing was sent") }
                guard await AXHelpers.poll(seconds: 3, { AXHelpers.getAttribute(item, kAXEnabledAttribute) == true ? true : nil }) != nil else {
                    return .error("File > Save is greyed out in Logic right now, so nothing was sent")
                }
            }
            guard AXLogicProElements.isMainWindow(main) else { return .error("Logic's front project changed, so nothing was sent") }
            guard AXHelpers.performAction(item, kAXPressAction) else { return .error("Logic did not accept the File menu command") }
            let outcome = await AXHelpers.poll(seconds: 5) { () -> ChannelResult? in
                if case .open(let dialog) = AXLogicProElements.dialogScan() {
                    return .terminal("Logic needs a response: \(AXLogicProElements.describeDialog(dialog))")
                }
                if operation == "project.save" {
                    if AXLogicProElements.documentURL(of: main)?.path == project.path,
                       AXLogicProElements.hasUnsavedChanges(main) == false {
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
            return await pressEditMenuItem(operation == "edit.undo" ? AXLabels.undo : AXLabels.redo)

        // MARK: - Regions
        case "region.get_regions":
            return .error("Region reading not yet implemented via AX")
        case "region.select", "region.loop", "region.set_name", "region.move", "region.resize":
            return .error("Region operations not yet implemented via AX")

        // MARK: - Plugins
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

    private func movePlayhead(to position: String) async -> ChannelResult {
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
    }

    private func getTransportState() -> ChannelResult {
        guard let transport = AXLogicProElements.transportBar() else {
            return .error("Cannot locate transport bar")
        }
        let state = AXValueExtractors.extractTransportState(from: transport)
        return encodeResult(state)
    }

    /// Every track's name, or nil when one could not be read.
    private static func trackNames(_ rows: [AXSnapshot]) -> [String]? {
        let names = rows.compactMap(AXValueExtractors.trackName)
        return names.count == rows.count ? names : nil
    }

    private func changeTracks(_ change: TrackListChange, menuPath: [String]) async -> ChannelResult {
        guard let window = AXLogicProElements.mainWindow() else {
            return .error("Cannot locate Logic's project window")
        }
        guard await ProcessUtils.ensureLogicFrontmost() else {
            return .error("\(ProcessUtils.notInFront); it disables Track menu commands in the background")
        }
        if let row = change.row, let failure = await selectTracks(at: [row]) { return .error(failure) }

        // Nothing from here to the press suspends, and the selection is checked last.
        func prepare() -> Result<(command: AXUIElement, names: [String]), AXFailure> {
            guard AXLogicProElements.isMainWindow(window) else {
                return .failure(AXFailure("Logic's main window changed, so nothing was sent"))
            }
            let command: AXUIElement
            switch menuCommand(menuPath) {
            case .success(let item): command = item
            case .failure(let failure): return .failure(failure)
            }
            guard let rows = AXLogicProElements.trackRows(in: window), let before = Self.trackNames(rows) else {
                return .failure(AXFailure("Cannot read every track name, so nothing was changed"))
            }
            if let row = change.row {
                guard rows.indices.contains(row) else {
                    return .failure(AXFailure("Track at index \(row) not found (\(rows.count) tracks)"))
                }
                guard let isStack = AXValueExtractors.stackState(rows[row]) else {
                    return .failure(AXFailure("Cannot tell whether track \(row) is a track stack, so nothing was changed"))
                }
                guard !isStack else {
                    return .failure(AXFailure("Track \(row) ('\(before[row])') is a track stack, and the command would include the tracks inside it. Do it in Logic, or use flatten_stack first. Nothing was changed."))
                }
                let selection = rows.map { AXValueExtractors.rowSelection($0.element) }
                guard TrackListChange.isOnlySelection(row, in: selection) else {
                    return .failure(AXFailure("Could not confirm that only track \(row) is selected, so nothing was changed"))
                }
            }
            return .success((command, before))
        }
        let command: AXUIElement
        let before: [String]
        switch Self.bounded(prepare) {
        case .success(let ready): (command, before) = ready
        case .failure(let failure): return .error("\(failure.message)")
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
            guard let rows = AXLogicProElements.trackRows(in: window), let after = Self.trackNames(rows) else { return nil }
            let count = "{\"track_count\":\(after.count)}"
            switch change.outcome(before: before, after: after) {
            case .pending:
                wrongSince = nil
                return nil
            case .confirmed: return .success(count)
            case .sameName(let name):
                let did = if case .delete = change { "deleted" } else { "duplicated" }
                return .unverified("\(count) A neighboring track is also named '\(name)', so only the selection shows which one was \(did).")
            case .other(let what):
                let since = wrongSince ?? Date()
                wrongSince = since
                guard Date().timeIntervalSince(since) >= 2 else { return nil }
                return .terminal("Logic \(what). Undo this in Logic before doing anything else.")
            }
        }
        return result ?? .terminal("Logic has not confirmed \(menuPath.last ?? "the track command"). Read logic://tracks before retrying, or you may do it twice.")
    }

    private static let controlBarHidden = "Logic's Control Bar is hidden, so nothing was changed. "
        + "Show it from Logic's View menu, then try again."

    /// Turn a Control Bar button on or off, or flip it when `target` is nil, and confirm it
    /// from Logic's own button state. "Stop" turns playback and recording off.
    private func setTransport(_ name: String, what: String, to target: Bool?) -> ChannelResult {
        guard let window = ProjectWindow.trackWindow,
              !AXLogicProElements.transportContainers(in: window).isEmpty else {
            return .error(Self.controlBarHidden)
        }
        let stopping = name == "Stop"
        // Stopping is confirmed by both buttons being off. Nothing is pressed yet, so the router
        // can still use Logic's Stop key.
        if stopping, AXLogicProElements.findTransportButton(named: "Play", in: window) == nil
            || AXLogicProElements.findTransportButton(named: "Record", in: window) == nil {
            return .error("Logic's Control Bar hides Play or Record, so stopping cannot be confirmed from it")
        }
        if !stopping, AXLogicProElements.findTransportButton(named: name, in: window) == nil {
            return .error("Logic's Control Bar does not show \(name), so nothing was pressed. "
                + "Control-click the Control Bar in Logic and choose Customize Control Bar and Display to add it.")
        }
        let readButtons = { () -> Bool? in
            guard AXLogicProElements.isMainWindow(window) else { return nil }
            return stopping ? AXLogicProElements.transportIsActive(in: window)
                : AXLogicProElements.transportToggleIsOn(name, in: window)
        }
        let read = { AXReadBudget.search(readButtons) }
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
            seconds: name == "Record" ? 6 : 2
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
            return .error(Self.controlBarHidden)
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

    private func getTracks() async -> ChannelResult {
        guard ProjectWindow.trackWindow != nil else { return .error(Self.noTrackList) }
        switch await Self.retrying({ Self.identifiedRows().flatMap { Self.trackStates($0.map(\.row)) } }) {
        case .success(let tracks): return tracks.isEmpty ? .error("The project has no tracks") : encodeResult(tracks)
        case .failure(let failure): return .error(failure.message)
        }
    }

    /// Every row as a track. One row Logic did not describe fails the read, because a made-up
    /// name or state would be acted on.
    private static func trackStates(_ rows: [AXSnapshot]) -> Result<[TrackState], AXFailure> {
        var tracks: [TrackState] = []
        for (index, row) in rows.enumerated() {
            guard let track = AXValueExtractors.extractTrackState(from: row, index: index) else {
                return .failure(AXFailure("Could not read track \(index). Try again."))
            }
            tracks.append(track)
        }
        return .success(tracks)
    }

    private static let noTrackList = "Cannot find Logic's track list. Open a project and show its track headers. "
        + "If Logic runs in a language other than English or Traditional Chinese, add its name for \"Tracks header\" "
        + "as tracksHeader in LOGIC_PRO_MCP_AX_LABELS."

    private func getSelectedTrack() -> ChannelResult {
        guard let rows = AXLogicProElements.trackRows() else { return .error(Self.noTrackList) }
        switch Self.trackStates(rows) {
        case .success(let tracks):
            if let selected = tracks.first(where: { $0.isSelected == true }) { return encodeResult(selected) }
            return .error(tracks.contains { $0.isSelected == nil } ? "Could not read which track is selected" : "No track is currently selected")
        case .failure(let failure): return .error(failure.message)
        }
    }

    /// Run reads that lead up to a change under one limit, so a stuck Logic is reported once.
    private static func bounded<T>(_ body: () -> Result<T, AXFailure>) -> Result<T, AXFailure> {
        AXReadBudget.run(seconds: 20, body).mapError { AXFailure("\($0.message) Nothing was changed.") }.flatMap { $0 }
    }

    private func selectTrack(params: [String: String]) async -> ChannelResult {
        guard let indexStr = params["index"], let index = Int(indexStr) else {
            return .error("Missing or invalid 'index' parameter")
        }
        if let failure = await selectTracks(at: [index]) {
            return .error(failure)
        }
        return .success("{\"selected\":\(index)}")
    }

    // MARK: - Selection, color, stacks

    /// The track list with every row's track, or why it could not be read.
    private static func identifiedRows() -> Result<[(row: AXSnapshot, id: TrackID)], AXFailure> {
        guard let rows = AXLogicProElements.trackRows(in: ProjectWindow.trackWindow) else { return .failure(AXFailure(noTrackList)) }
        guard let names = trackNames(rows), rows.allSatisfy({ AXValueExtractors.stackState($0) != nil }) else {
            return .failure(AXFailure("Could not read every track header. Try again."))
        }
        return .success(zip(rows, names).map { ($0, TrackID(label: $0.description, name: $1)) })
    }

    /// One row is dead for a moment when a stack closes, so a read that fails is tried again.
    private static func retrying<T>(_ read: @Sendable () -> Result<T, AXFailure>) async -> sending Result<T, AXFailure> {
        let deadline = Date().addingTimeInterval(20)
        var latest = bounded(read)
        _ = await AXHelpers.poll(seconds: 1) { () -> Bool? in
            if case .failure = latest, Date() < deadline { latest = bounded(read) }
            return (try? latest.get()) != nil ? true : nil
        }
        return latest
    }

    /// The track list after a stack was opened, closed, made or removed.
    private static func settledRows() async -> sending Result<[(row: AXSnapshot, id: TrackID)], AXFailure> {
        await SettledList.wait(read: { secondsLeft in
            AXReadBudget.run(seconds: secondsLeft, arrowRows).mapError { AXFailure($0.message, isTimeout: true) }.flatMap { $0 }
        }, row: settledRow, pause: { try? await Task.sleep(for: .seconds($0)) })
    }

    /// The track list, or a failure when a stack does not say whether it is open.
    private static func arrowRows() -> Result<[(row: AXSnapshot, id: TrackID)], AXFailure> {
        identifiedRows().flatMap { rows in
            let isUnclear = rows.contains { if case .failed = AXValueExtractors.stackIsOpen($0.row) { true } else { false } }
            return isUnclear ? .failure(AXFailure("Cannot read a stack's arrow. Try again.")) : .success(rows)
        }
    }

    private static func settledRow(_ found: (row: AXSnapshot, id: TrackID)) -> SettledList.Row {
        let isOpen: Bool? = if case .value(let state) = AXValueExtractors.stackIsOpen(found.row) { state } else { nil }
        return .init(label: found.row.description, isOpen: isOpen)
    }

    private static func trackIDs(at indices: [Int]) async -> Result<[TrackID], AXFailure> {
        await retrying(identifiedRows).flatMap { rows in
            if let missing = indices.first(where: { !rows.indices.contains($0) }) {
                return .failure(AXFailure("Track at index \(missing) not found (\(rows.count) tracks)"))
            }
            return .success(indices.map { rows[$0].id })
        }
    }

    /// The row that shows this track now.
    private static func row(of track: TrackID) -> AXSnapshot? {
        AXReadBudget.search {
            guard let list = AXLogicProElements.getTrackHeaders(in: ProjectWindow.trackWindow) else { return nil }
            let rows = AXHelpers.getChildren(list).filter { track.fits(AXHelpers.getDescription($0)) }
                .map { AXSnapshot.read($0, depth: AXValueExtractors.headerDepth) }
                .filter(track.isShown)
            return rows.count == 1 ? rows[0] : nil
        }
    }

    private func selectTracks(at indices: [Int]) async -> String? {
        switch await Self.trackIDs(at: indices) {
        case .success(let tracks): await selectTracks(tracks)
        case .failure(let failure): failure.message
        }
    }

    /// Select exactly these tracks and read the selection back. Returns nil on
    /// success, otherwise why Logic did not take it. Color and stack commands
    /// act on the selection, so they must never run on an unconfirmed one.
    private func selectTracks(_ tracks: [TrackID]) async -> String? {
        /// Logic 13 takes a selection only from the Mixer, and drops it when a stack opens or closes at
        /// that moment, so it is sent twice. The others are for older versions.
        enum Way { case mixer, list, rows, press }
        var advice = ""
        for way in [Way.mixer, .mixer, .list, .rows, .press] where way != .press || tracks.count == 1 {
            if let failure = await ProjectWindow.writeError() { return failure }
            // Nothing from here to the write waits, so the rows still show these tracks.
            let sent = Self.bounded { () -> Result<Bool, AXFailure> in
                if let app = AXLogicProElements.appRoot() {
                    let windows: [AXUIElement] = AXHelpers.getAttribute(app, kAXWindowsAttribute) ?? []
                    if windows.contains(where: { AXHelpers.getAttribute($0, kAXModalAttribute) == true }) {
                        return .failure(AXFailure("Logic is showing a dialog (for example \"Number of MIDI ports changed\" after the first MIDI command). Close it in Logic, then try again."))
                    }
                }
                guard let list = AXLogicProElements.getTrackHeaders(in: ProjectWindow.trackWindow) else { return .failure(AXFailure(Self.noTrackList)) }
                // Logic lists only some of the tracks for a moment while a stack opens or closes.
                guard case .success(let found) = Self.identifiedRows(),
                      let positions = TrackID.positions(of: tracks, in: found.map(\.id)) else {
                    advice = "The track list changed. Try again."
                    return .success(false)
                }
                let headers = found.map(\.row.element)
                switch way {
                case .mixer:
                    let mixer = Self.matchMixer(found.map(\.row))
                    advice = mixer.problem(for: positions) ?? "Try again."
                    guard case .matched(let area, let strips) = mixer else { return .success(false) }
                    let wanted = positions.compactMap { strips[$0] }
                    guard wanted.count == positions.count else { return .success(false) }
                    AXHelpers.setAttribute(area, kAXSelectedChildrenAttribute, wanted as CFArray)
                case .list:
                    AXHelpers.setAttribute(list, kAXSelectedChildrenAttribute, positions.map { headers[$0] } as CFArray)
                case .rows:
                    for (row, header) in headers.enumerated() {
                        AXHelpers.setAttribute(header, kAXSelectedAttribute, NSNumber(value: positions.contains(row)))
                    }
                case .press:
                    AXHelpers.performAction(headers[positions[0]], kAXPressAction)
                }
                return .success(true)
            }
            switch sent {
            case .failure(let failure): return failure.message
            case .success(false):
                try? await Task.sleep(for: .milliseconds(150))
                continue
            case .success(true): break
            }
            if await AXHelpers.poll(seconds: 1, { Self.isSelection(tracks) ? true : nil }) != nil { return nil }
        }
        return "Logic did not accept the selection of \(Self.names(tracks)), so nothing was changed. \(advice) "
            + "Or select the tracks in Logic yourself and repeat the call with use_selection: true."
    }

    private static func names(_ tracks: [TrackID]) -> String { tracks.map { "'\($0.name)'" }.joined(separator: ", ") }

    private static func isSelection(_ tracks: [TrackID]) -> Bool {
        AXReadBudget.search {
            AXLogicProElements.trackRows(in: ProjectWindow.trackWindow).map { TrackID.isSelection(tracks, in: $0) }
        } ?? false
    }

    /// How the Mixer's strips line up with the track list. Logic 13 takes a selection only from the Mixer.
    private enum MixerMatch {
        case closed
        case mismatched
        /// One strip per track, nil where no strip, or more than one, could be the track's.
        case matched(area: AXUIElement, strips: [AXUIElement?])

        /// Why these rows cannot be selected, or nil.
        func problem(for rows: [Int]) -> String? {
            switch self {
            case .closed: return "Show the Mixer in the main window (press X in Logic) and try again."
            case .mismatched:
                return "The Mixer is open, but its strips do not follow the track list, so the server cannot tell which "
                    + "strip belongs to which track. Click Tracks at the top of the Mixer and try again."
            case .matched(_, let strips):
                let unclear = rows.filter { strips[$0] == nil }
                return unclear.isEmpty ? nil
                    : "The server cannot tell which Mixer strip belongs to track \(unclear.map(String.init).joined(separator: ", ")). "
                        + "Unhide hidden tracks, give tracks and buses different names, and try again."
            }
        }
    }

    private static func matchMixer(_ rows: [AXSnapshot]) -> MixerMatch {
        guard let mixer = AXLogicProElements.getMixerArea(in: ProjectWindow.trackWindow) else { return .closed }
        let strips = AXHelpers.getChildren(mixer)
        guard let trackNames = trackNames(rows) else { return .mismatched }
        // A strip's AXDescription sometimes shows other text (measured: "140 1 4"),
        // but its name field's value is always the track name.
        let stripNames = strips.map { AXLogicProElements.stripName($0) ?? "" }
        let stackRows = Set(rows.indices.filter { AXValueExtractors.stackState(rows[$0]) == true })
        let stackStrips = stackRows.isEmpty ? [] : Set(strips.indices.filter { AXLogicProElements.isStackStrip(strips[$0]) })
        guard let found = SessionOrganizer.mixerStrips(
            stripNames: stripNames, stackStrips: stackStrips, trackNames: trackNames, stackRows: stackRows
        ) else {
            return .mismatched
        }
        return .matched(area: mixer, strips: found.map { $0.map { strips[$0] } })
    }

    private struct Targets {
        let rows: [Int]
        let tracks: [TrackID]
    }

    private static func selectedTargets() async -> Result<Targets, AXFailure> {
        await retrying(identifiedRows).map { found in
            let rows = found.indices.filter { AXValueExtractors.rowSelection(found[$0].row.element) == true }
            return Targets(rows: rows, tracks: rows.map { found[$0].id })
        }
    }

    private static func indexList(_ raw: String?) -> [Int]? {
        let parsed = raw?.split(separator: ",").compactMap { Int($0) } ?? []
        return parsed.isEmpty ? nil : parsed
    }

    /// Select the tracks named by `indices`, or confirm the user's own
    /// selection when `use_selection` is set. Returns the rows acted on.
    private func resolveTargets(_ params: [String: String]) async -> Result<Targets, AXFailure> {
        if let rows = Self.indexList(params["indices"]) {
            switch await Self.trackIDs(at: rows) {
            case .failure(let failure): return .failure(failure)
            case .success(let tracks):
                if let failure = await selectTracks(tracks) { return .failure(AXFailure(failure)) }
                return .success(Targets(rows: rows, tracks: tracks))
            }
        }
        guard params["use_selection"] == "true" else {
            return .failure(AXFailure("Missing 'indices' (or use_selection: true)"))
        }
        return await Self.selectedTargets().flatMap {
            $0.rows.isEmpty ? .failure(AXFailure("No tracks are selected in Logic")) : .success($0)
        }
    }

    /// Logic greys out Track menu commands while it is in the background. When the command acts on the
    /// selection, `tracks` must still be the selected ones right before the press.
    private func pressMenu(_ path: [String], on tracks: [TrackID]? = nil) async -> (message: String, allowFallback: Bool)? {
        let label = path.joined(separator: " > ")
        for _ in 0..<5 {
            guard await ProcessUtils.ensureLogicFrontmost() else { break }
            if let failure = await ProjectWindow.writeError() { return (failure, false) }
            let command = menuCommand(path)
            if let failure = await ProjectWindow.writeError() { return (failure, false) }
            if let tracks, !Self.isSelection(tracks) {
                return ("The selection changed in Logic, so \(label) was not pressed. Try again.", false)
            }
            // Another app came forward, which also greys the command out. Nothing is pressed yet.
            guard ProcessUtils.isLogicProFrontmost else { continue }
            switch command {
            case .failure(let failure): return (failure.message, true)
            case .success(let item): return AXHelpers.performAction(item, kAXPressAction) ? nil : ("Failed to press \(label)", true)
            }
        }
        return ("\(ProcessUtils.notInFront); it disables \(label) in the background", false)
    }

    private func menuCommand(_ path: [String]) -> Result<AXUIElement, AXFailure> {
        let label = path.joined(separator: " > ")
        let found = MenuLookup.find({ AXLogicProElements.menuItem(path: path) }, isEnabled: {
            (AXHelpers.getAttribute($0, kAXEnabledAttribute) as Bool?) != false
        }, refresh: {
            // Without the opened menu itself there is no way to close it again.
            guard let title = AXLogicProElements.menuItem(path: Array(path.prefix(1))),
                  let menu = AXHelpers.getChildren(title).first else { return }
            AXHelpers.performAction(title, kAXPressAction)
            usleep(200_000)
            AXHelpers.performAction(menu, kAXCancelAction)
            usleep(200_000)
        })
        switch found {
        case .ready(let item): return .success(item)
        case .disabled: return .failure(AXFailure("\(label) is disabled in Logic right now"))
        case .missing: return .failure(AXFailure("Cannot find the menu item \(label)"))
        }
    }

    /// Wait for a control in a dialog, sheet or palette Logic just opened.
    /// Searches sheets on the main window and every other window, never the
    /// main window's whole tree, which is large and holds unrelated matches.
    private func waitForDialogControl(role: String?, label: String) async -> AXUIElement? {
        await AXHelpers.poll(seconds: 3) { Self.dialogControl(role: role, label: label) }
    }

    private static func dialogControl(role: String?, label: String) -> AXUIElement? {
        guard let app = AXLogicProElements.appRoot() else { return nil }
        let windows: [AXUIElement] = AXHelpers.getAttribute(app, kAXWindowsAttribute) ?? []
        let main = AXLogicProElements.mainWindow()
        for window in windows {
            let isMain = main.map { CFEqual(window, $0) } == true
            let roots = isMain ? AXHelpers.getChildren(window).filter { AXHelpers.getRole($0) == kAXSheetRole } : [window]
            for root in roots {
                if let hit = AXHelpers.findDescendant(of: root, role: role, title: label, maxDepth: 8)
                    ?? AXHelpers.findDescendant(of: root, role: role, description: label, maxDepth: 8) {
                    return hit
                }
            }
        }
        return nil
    }

    /// Stop with the Create Track Stack dialog open: close it, or say that it is still there. It is
    /// a sheet of the original project's window, so this never touches another project.
    private func abandonStackDialog(_ reason: String) async -> String {
        guard let window = ProjectWindow.trackWindow else { return reason }
        func sheet() -> AXUIElement? {
            AXHelpers.getChildren(window).first { AXHelpers.getRole($0) == kAXSheetRole }
        }
        guard let open = await AXHelpers.poll(seconds: 1, sheet) else { return reason }
        if let cancel = AXHelpers.findDescendant(of: open, role: kAXButtonRole, title: "Cancel", maxDepth: 8) {
            AXHelpers.performAction(cancel, kAXPressAction)
            if await AXHelpers.poll(seconds: 2, { sheet() == nil ? true : nil }) != nil { return reason }
        }
        return "\(reason) Its Create Track Stack dialog is still open; close it in Logic."
    }

    private static func stacks(in rows: [(row: AXSnapshot, id: TrackID)]) -> [SessionOrganizer.StackRow] {
        rows.indices.filter { AXValueExtractors.stackState(rows[$0].row) == true }.map {
            SessionOrganizer.StackRow(index: $0, name: rows[$0].id.name, id: rows[$0].id)
        }
    }

    private func waitForStacks(_ isDone: (Int) -> Bool) async -> [SessionOrganizer.StackRow]? {
        await AXHelpers.poll(seconds: 8) {
            guard let stacks = (try? Self.identifiedRows().get()).map(Self.stacks), isDone(stacks.count) else { return nil }
            return stacks
        }
    }

    /// Stacks this server made and could not name.
    private var unnamedStacks: [(window: ProjectWindow, stack: UnnamedStack)] = []

    /// The color palette and undo history, when this server opened them.
    private var openedPalette: AXUIElement?
    private var openedUndoLog: AXUIElement?

    private func setTrackColor(params: [String: String]) async -> ChannelResult {
        let result = await applyTrackColor(params: params)
        if params["keep_windows"] != "true" { closeColorWindows() }
        return result
    }

    private func applyTrackColor(params: [String: String]) async -> ChannelResult {
        guard let colorStr = params["color"], let color = Int(colorStr), color >= 1 else {
            return .error("Missing or invalid 'color' parameter")
        }
        let rows: [Int]
        switch await resolveTargets(params) {
        case .success(let resolved): rows = resolved.rows
        case .failure(let failure): return .error(failure.message)
        }
        guard let project = ProjectWindow.target?.project, let window = ProjectWindow.trackWindow else { return .error("No project to color") }
        var logWindow = UndoLog.window(of: project)
        var isNewLog = false
        if logWindow == nil, await pressMenu(UndoLog.menuPath) == nil {
            logWindow = await AXHelpers.poll(seconds: 2) { UndoLog.window(of: project) }
            openedUndoLog = logWindow
            isNewLog = logWindow != nil
        }
        func log() -> UndoLog? {
            guard let logWindow else { return nil }
            return (try? AXReadBudget.run(seconds: 2) { UndoLog.read(logWindow) }.get()) ?? nil
        }
        var before: UndoLog?
        var change: UndoLog.Change?
        var repeatBlocked = false
        // Logic 13's swatches ignore AXPress, so this is a real click. A click that changes nothing
        // is repeated once, so a lost click is not mistaken for a color the tracks already had.
        var attempt = 0
        /// The palette hides while another app is in front. A click that was not sent is tried again.
        var blocked = 0
        var lostFront = false
        while attempt < 2 {
            func refuse(_ reason: String) -> ChannelResult {
                .error(attempt == 0 ? "\(reason) Color \(color) was not applied."
                    : "\(reason) Color \(color) was clicked once before that, so it may already have been applied to tracks \(rows).")
            }
            let palette: AXUIElement
            switch await trackPalette() {
            case .success(let found): palette = found
            case .failure(let failure):
                blocked += 1
                if blocked < 5, !Task.isCancelled, !ProcessUtils.isLogicProFrontmost { continue }
                return refuse("\(failure.message).")
            }
            let swatches = Self.swatches(in: palette)
            guard swatches.indices.contains(color - 1) else {
                return refuse(swatches.isEmpty ? "Could not read Logic's palette." : "Logic's palette has \(swatches.count) colors; choose 1-\(swatches.count).")
            }
            let center = swatches[color - 1]
            AXHelpers.performAction(palette, kAXRaiseAction)
            if attempt == 0 {
                before = isNewLog ? await settledLog(log) : log()
            }
            // Give Logic a moment to deselect the regions. A read that fails will not get better by waiting.
            _ = await AXHelpers.poll(seconds: 1) { () -> Bool? in
                if case .some = RegionSelection.read(in: window) { return nil }
                return true
            }
            if let failure = await ProjectWindow.writeError() { return refuse(failure) }

            // Nothing from here to the click waits.
            let refusal = ColorClick.run(
                regions: { RegionSelection.read(in: window) },
                isOriginalProject: {
                    AXLogicProElements.isMainWindow(window) && AXLogicProElements.projectIdentity(of: window) == project
                },
                isPaletteOnTop: { Self.isInWindow(palette, at: center) },
                click: { Self.click(at: center) }
            )
            switch refusal {
            case nil: break
            case .regionsSelected:
                return refuse("Regions are selected and would take the color instead of the tracks. Choose Edit > Select > Deselect All in Logic and try again.")
            case .regionsUnknown:
                return refuse("Could not read whether regions are selected. Show the Tracks area in Logic's main window and try again.")
            case .projectChanged:
                return refuse(ProjectWindow.Failure.changed.rawValue)
            case .paletteCovered, .notSent:
                blocked += 1
                lostFront = lostFront || !ProcessUtils.isLogicProFrontmost
                if blocked < 5, !Task.isCancelled { continue }
                guard attempt > 0 else {
                    return refuse(lostFront ? "\(ProcessUtils.notInFront)." : "Another window is covering Logic's palette. Move it and try again.")
                }
                repeatBlocked = true
            }
            if repeatBlocked { break }
            guard let before else {
                // Nothing to compare with. Give Logic a moment to take the click before its windows close.
                try? await Task.sleep(for: .milliseconds(200))
                break
            }
            change = await AXHelpers.poll(seconds: 1) { () -> UndoLog.Change? in
                guard let now = log() else { return nil }
                switch UndoLog.change(from: before, to: now) {
                case .recorded: return .recorded
                case .recordedForRegions: return .recordedForRegions
                case .nothing, .other: return nil
                }
            }
            if change == nil, let now = log() { change = UndoLog.change(from: before, to: now) }
            guard case .nothing? = change else { break }
            attempt += 1
        }
        if case .recordedForRegions? = change {
            return .error("Logic colored regions with Color \(color) instead of tracks \(rows). Choose Edit > Undo Change Region Color in Logic.")
        }
        let result = TrackColorResult(tracks: rows, color: color, change: change, repeatBlocked: repeatBlocked)
        if result.changed == true { return encodeResult(result) }
        if let failure = await ProjectWindow.writeError() {
            return .error("\(failure) Color \(color) may already have been applied to tracks \(rows) in the original project.")
        }
        return .unverified(encodeResult(result).message)
    }

    /// The history once it reads the same twice. A window that just opened can still be filling its list.
    private func settledLog(_ read: () -> UndoLog?) async -> UndoLog? {
        var previous = read()
        return await AXHelpers.poll(seconds: 2) { () -> UndoLog? in
            let now = read()
            defer { previous = now }
            return now != nil && now == previous ? now : nil
        }
    }

    /// The palette, set to color tracks. Choosing Track > Assign Track Color also deselects all regions,
    /// so it comes before every color: an open palette colors selected regions instead (measured on Logic 13).
    private func trackPalette() async -> Result<AXUIElement, AXFailure> {
        let wasOpen = Self.colorPalette() != nil
        if let failure = await pressMenu(["Track", "Assign Track Color…"]) {
            guard failure.allowFallback else { return .failure(AXFailure(failure.message)) }
            // Older Logic versions open the same palette from View > Show Colors.
            // One that was open already may be set to color regions.
            guard !wasOpen, await pressMenu(["View", "Show Colors"]) == nil else { return .failure(AXFailure(failure.message)) }
        }
        guard let palette = await AXHelpers.poll(seconds: 2, Self.colorPalette) else {
            return .failure(AXFailure("Logic's color palette did not open"))
        }
        if !wasOpen {
            openedPalette = palette
            // A newly opened palette is still moving into place.
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return .failure(AXFailure("Cancelled")) }
        }
        return .success(palette)
    }

    /// Where to click for each color.
    private static func swatches(in palette: AXUIElement) -> [CGPoint] {
        let read = AXReadBudget.run(seconds: 5) {
            AXHelpers.findAllDescendants(of: palette, maxDepth: 4)
                .filter { AXHelpers.getChildren($0).isEmpty && actions($0).contains(kAXPressAction) }
                .compactMap { cell -> (AXUIElement, CGPoint)? in
                    guard let value: AXValue = AXHelpers.getAttribute(cell, kAXPositionAttribute) else { return nil }
                    var origin = CGPoint.zero
                    return AXValueGetValue(value, .cgPoint, &origin) ? (cell, origin) : nil
                }
        }
        return SessionOrganizer.paletteSwatches((try? read.get()) ?? []).map(\.1)
    }

    /// Close the palette and the undo history if this server opened them.
    private func closeColorWindows() {
        for window in [openedPalette, openedUndoLog].compactMap({ $0 }) {
            let button: AXUIElement? = AXHelpers.getAttribute(window, kAXCloseButtonAttribute)
            button.map { _ = AXHelpers.performAction($0, kAXPressAction) }
        }
        openedPalette = nil
        openedUndoLog = nil
    }

    private static func isInWindow(_ window: AXUIElement, at point: CGPoint) -> Bool {
        let owner: AXUIElement? = AXHelpers.element(at: point).flatMap { AXHelpers.getAttribute($0, kAXWindowAttribute) }
        return owner.map { CFEqual($0, window) } ?? false
    }

    private static func actions(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        AXUIElementCopyActionNames(element, &names)
        return (names as? [String]) ?? []
    }

    private static func colorPalette() -> AXUIElement? {
        guard let app = AXLogicProElements.appRoot() else { return nil }
        let windows: [AXUIElement] = AXHelpers.getAttribute(app, kAXWindowsAttribute) ?? []
        return windows.first {
            AXHelpers.getTitle($0) == "Color" && AXHelpers.getAttribute($0, kAXSubroleAttribute) == kAXFloatingWindowSubrole
        }
    }

    /// Turn a control of a track on or off. Every press on a track's row goes through here.
    private func setRowControl(_ control: RowControl, of track: TrackID, to wanted: Bool) async -> RowPress.Outcome {
        await RowPress.set(
            to: wanted,
            ready: { await ProjectWindow.writeError() },
            find: { Self.row(of: track).flatMap(control.find) },
            state: { AXValueExtractors.toggleState(AXHelpers.getValue($0.element)) },
            pressStrip: { Self.pressStrip(control, of: track, to: wanted, isAnyStrip: $0) },
            isSettled: { (try? Self.bounded(Self.arrowRows).get()).map { SettledList.matchesArrows($0.map(Self.settledRow)) } ?? false },
            comeForward: {
                guard await ProcessUtils.ensureLogicFrontmost() else { return ProcessUtils.notInFront }
                return await ProjectWindow.writeError()
            },
            reach: { Self.clickPoint($0.element, control, of: track) },
            click: { Self.click(at: $0) },
            reveal: { AXHelpers.reveal($0.element) },
            pause: { try? await Task.sleep(for: .seconds($0)) }
        )
    }

    /// Where to click a control, if the element at that point is that control in this track's row. What is
    /// at the point is read last, because Logic reuses its elements for other tracks.
    private static func clickPoint(_ element: AXUIElement, _ control: RowControl, of track: TrackID) -> CGPoint? {
        guard let frame = AXHelpers.frame(element) else { return nil }
        let point = CGPoint(x: frame.midX, y: frame.midY)
        var node = AXHelpers.element(at: point)
        var isControl = false
        for _ in 0..<8 {
            guard let current = node else { return nil }
            if isControl, AXHelpers.getRole(current) == kAXLayoutItemRole || track.prefix != nil && track.fits(AXHelpers.getDescription(current)) {
                return track.isShown(by: AXSnapshot.read(current, depth: AXValueExtractors.headerDepth)) ? point : nil
            }
            isControl = isControl || CFEqual(current, element) && control.matches(AXSnapshot.read(current, depth: 0))
            node = AXHelpers.getAttribute(current, kAXParentAttribute)
        }
        return nil
    }

    /// A real left click, then the pointer goes back where it was. Refuses when Logic is not in front,
    /// or another app's window, such as a macOS permission prompt, is at that spot.
    private static func click(at point: CGPoint) -> Bool {
        guard ProcessUtils.isLogicProFrontmost else { return false }
        var owner: pid_t = 0
        guard let hit = AXHelpers.element(at: point), AXUIElementGetPid(hit, &owner) == .success,
              owner == ProcessUtils.logicProPID() else {
            return false
        }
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
        switch await resolveTargets(params) {
        case .failure(let failure): return .error(failure.message)
        case .success(let targets):
            let isSumming = params["kind"] == "summing"
            switch await createTrackStack(of: targets, kindLabel: isSumming ? "Summing stack" : "Folder stack", name: params["name"]) {
            case .done(let answer): return .success(answer)
            case .unnamed(let reason), .failed(let reason): return .error(reason)
            }
        }
    }

    /// The tracks have to be selected.
    private func createTrackStack(of targets: Targets, kindLabel: String, name: String?) async -> StackList.Created {
        let rows = targets.rows
        let stacksBefore: [SessionOrganizer.StackRow]
        switch await Self.retrying(Self.identifiedRows) {
        case .success(let rows): stacksBefore = Self.stacks(in: rows)
        case .failure(let failure): return .failed(failure.message)
        }
        var kind: AXUIElement?
        for _ in 0..<3 {
            if let failure = await pressMenu(["Track", "Create Track Stack…"], on: targets.tracks) {
                return .failed(failure.message)
            }
            // Logic 13 labels the choice "Folder stack"; earlier versions use "Folder Stack".
            kind = await waitForDialogControl(role: kAXRadioButtonRole, label: kindLabel)
            if kind == nil {
                kind = await waitForDialogControl(role: kAXRadioButtonRole, label: kindLabel.capitalized)
            }
            // Logic drops the command when another app comes forward at that moment.
            guard kind == nil, !Task.isCancelled, case .clear = AXLogicProElements.dialogScan() else { break }
        }
        if let failure = await ProjectWindow.writeError() { return .failed(await abandonStackDialog(failure)) }
        guard let kind, AXHelpers.performAction(kind, kAXPressAction) else {
            return .failed(await abandonStackDialog("The Create Track Stack dialog did not offer '\(kindLabel)'."))
        }
        let create = await waitForDialogControl(role: kAXButtonRole, label: "Create")
        if let failure = await ProjectWindow.writeError() { return .failed(await abandonStackDialog(failure)) }
        guard let create, AXHelpers.performAction(create, kAXPressAction) else {
            return .failed(await abandonStackDialog("Could not press Create in the Create Track Stack dialog."))
        }
        guard let stacksAfter = await waitForStacks({ $0 > stacksBefore.count }) else {
            if let failure = await ProjectWindow.writeError() {
                return .failed("\(failure) The stack may already have been created in the original project.")
            }
            return .failed("Could not confirm that Logic created the track stack. Check it in Logic before trying again.")
        }
        guard let stackIndex = SessionOrganizer.newStackRow(before: stacksBefore, after: stacksAfter, expected: rows.min()),
              let stack = stacksAfter.first(where: { $0.index == stackIndex })?.id else {
            return .unnamed("Logic created a track stack but its row could not be found, so it was not named")
        }
        if let name, !name.isEmpty, let failure = await renameTrack(stack, at: stackIndex, to: name) {
            if let window = ProjectWindow.target {
                unnamedStacks.append((window, UnnamedStack(shownName: stack.name, name: name, trackCount: rows.count)))
            }
            return .unnamed("Created the stack at track \(stackIndex) but could not name it: \(failure)")
        }
        // The next command works from this list.
        let settled = try? await Self.settledRows().get()
        let row = settled.flatMap { rows in rows.firstIndex { $0.id.prefix == stack.prefix && $0.id.name == (name ?? stack.name) } }
        return .done(encodeResult(StackResult(stackIndex: row ?? stackIndex, kind: kindLabel, tracks: rows, name: name)).message)
    }

    /// The track list for `StackList`. Mixer strips and menu states are not used to tell stacks apart:
    /// neither proves which stack they belong to, and the menu's depended on the selection route.
    private static func stackList() -> Result<[StackList.Row], AXFailure> {
        bounded {
            guard let rows = AXLogicProElements.trackRows(in: ProjectWindow.trackWindow) else { return .failure(AXFailure(noTrackList)) }
            return stackList(rows)
        }
    }

    private static func stackList(_ rows: [AXSnapshot]) -> Result<[StackList.Row], AXFailure> {
        var list: [StackList.Row] = []
        for (index, row) in rows.enumerated() {
            guard let number = AXValueExtractors.trackNumber(fromHeaderDescription: row.description),
                  let name = AXValueExtractors.trackName(in: row), let isStack = AXValueExtractors.stackState(row) else {
                return .failure(AXFailure("Could not read track \(index). Try again."))
            }
            var item = StackList.Row(number: number, name: name, header: .init(row, size: AXHelpers.frame(row.element)?.size))
            if isStack {
                guard let arrow = row.children.first(where: { $0.role == kAXDisclosureTriangleRole }),
                      let value = arrow.value as? NSNumber, let frame = AXHelpers.frame(arrow.element) else {
                    return .failure(AXFailure("Cannot read the stack arrow of track \(index). Try again."))
                }
                item.arrow = .init(x: frame.minX, isOpen: value.intValue == 1)
            }
            list.append(item)
        }
        return .success(list)
    }

    /// Close every open stack. Returns the tracks as they are listed once every stack is closed.
    private func closeStacks() async -> ChannelResult {
        for _ in 0..<100 {
            switch await Self.settledRows() {
            case .failure(let failure): return .error(failure.message)
            case .success(let rows):
                guard let stack = rows.first(where: { Self.isOpenStack($0.row) })?.id else {
                    switch Self.trackStates(rows.map(\.row)) {
                    case .success(let tracks): return encodeResult(tracks)
                    case .failure(let failure): return .error(failure.message)
                    }
                }
                switch await setRowControl(.stackArrow, of: stack, to: false) {
                case .already, .done: break
                case .notSent(let reason): return .error("Could not close stack '\(stack.name)': \(reason)")
                case .unconfirmed: return .error(StackList.unconfirmed(stack.name, open: false))
                }
            }
        }
        return .error("Could not close all track stacks")
    }

    /// Whether the project window is there and shows no Mixer.
    static func isMixerClosed() -> Bool {
        AXReadBudget.search { ProjectWindow.trackWindow.map { AXLogicProElements.getMixerArea(in: $0) == nil } } ?? false
    }

    private static func isOpenStack(_ row: AXSnapshot) -> Bool {
        if case .value(true) = AXValueExtractors.stackIsOpen(row) { true } else { false }
    }

    /// Press the button on the track's Mixer strip. Matching the strips takes a while, so the strip's name
    /// and the button's state are read again last. Unless `isAnyStrip`, no other strip may have the name.
    /// A flattened stack leaves its strip behind, without the stack button, so stacks are only compared with stacks.
    private static func pressStrip(_ control: RowControl, of track: TrackID, to wanted: Bool, isAnyStrip: Bool) -> RowPress.Strip {
        let button = bounded { () -> Result<AXUIElement?, AXFailure> in
            let later = AXFailure("The Mixer does not follow the track list yet")
            guard case .success(let found) = identifiedRows(), let row = TrackID.positions(of: [track], in: found.map(\.id))?.first else {
                return .failure(later)
            }
            let area: AXUIElement, strips: [AXUIElement?]
            switch matchMixer(found.map(\.row)) {
            case .closed: return .success(nil)
            case .mismatched: return .failure(later)
            case .matched(let mixer, let matched): (area, strips) = (mixer, matched)
            }
            let isStack = AXValueExtractors.stackState(found[row].row) == true
            let isTwin = found.contains { $0.id != track && $0.id.name == track.name && (AXValueExtractors.stackState($0.row) == true) == isStack }
            let same = AXHelpers.getChildren(area).filter {
                AXLogicProElements.stripName($0) == track.name && AXLogicProElements.isStackStrip($0) == isStack
            }
            if !isAnyStrip, isTwin || same.count > 1 { return .success(nil) }
            guard let strip = strips[row] else { return isAnyStrip ? .success(nil) : .failure(later) }
            guard let button = AXLogicProElements.stripButton(strip, control.stripLabel) else { return .success(nil) }
            guard AXLogicProElements.isStackStrip(strip) == isStack,
                  let parent: AXUIElement = AXHelpers.getAttribute(button, kAXParentAttribute), CFEqual(parent, strip),
                  let value = AXHelpers.getValue(button) as? String, AXLabels.onState.matches(value) != wanted,
                  AXLogicProElements.stripName(strip) == track.name else { return .failure(later) }
            return .success(button)
        }
        switch button {
        case .failure: return .later
        case .success(nil): return .unavailable
        case .success(let button?): return AXHelpers.performAction(button, kAXPressAction) ? .pressed : .later
        }
    }

    static func hasOpenStacks() async -> Bool? {
        try? await retrying(arrowRows).get().contains { isOpenStack($0.row) }
    }

    private func setTrackToggle(
        params: [String: String], control: RowControl, name: String, stateKey: String
    ) async -> ChannelResult {
        guard let index = params["index"].flatMap(Int.init) else {
            return .error("Missing or invalid 'index' parameter")
        }
        guard let desired = params[stateKey].flatMap(Bool.init) else {
            return .error("Missing or invalid '\(stateKey)' parameter")
        }
        let track: TrackID
        switch await Self.retrying(Self.identifiedRows) {
        case .failure(let failure): return .error(failure.message)
        case .success(let rows):
            guard rows.indices.contains(index) else { return .error("Track at index \(index) not found (\(rows.count) tracks)") }
            guard control.find(in: rows[index].row) != nil else {
                return .error("Track \(index) has no \(name) button. Logic hides it on some track types, and when the track header is too narrow to show it.")
            }
            track = rows[index].id
        }
        let outcome = await setRowControl(control, of: track, to: desired)
        switch outcome {
        case .already, .done:
            return .success("{\"track\":\(index),\"name\":\(encodeResult(track.name).message),\"\(stateKey)\":\(desired),\"changed\":\(outcome == .done)}")
        case .notSent(let reason):
            return .error("Could not press \(name) on track \(index) ('\(track.name)'), so nothing was changed: \(reason)")
        case .unconfirmed:
            return .terminal("Clicked \(name) on track \(index) ('\(track.name)'), but it does not show as \(desired ? "on" : "off"), "
                + "so it can't be confirmed what the click did. Read logic://tracks to check it and the tracks around it.")
        }
    }

    /// Logic 13's track name field is read-only to Accessibility, so this uses
    /// Track > Rename Track, types into the field it opens, and reads the name back.
    private func renameTrack(params: [String: String]) async -> ChannelResult {
        guard let indexStr = params["index"], let index = Int(indexStr),
              let name = params["name"], !name.isEmpty else {
            return .error("Missing 'index' or 'name' parameter")
        }
        switch await Self.trackIDs(at: [index]) {
        case .failure(let failure): return .error(failure.message)
        case .success(let tracks):
            if let failure = await renameTrack(tracks[0], at: index, to: name) { return .error(failure) }
            return encodeResult(["track": String(index), "name": name])
        }
    }

    /// Returns why the track is not renamed, or nil.
    private func renameTrack(_ track: TrackID, at index: Int, to name: String) async -> String? {
        if track.name == name { return nil }
        let failure = await TrackRename.run(track: index, from: track.name, to: name) {
            await typeName(name, over: track)
        } readName: {
            let isRenamed = await AXHelpers.poll(seconds: 1.5) { Self.currentName(of: track, or: name) == name ? true : nil }
            if isRenamed == true { return name }
            // A cancel ends the wait at once, and Logic may still be taking the name.
            if Task.isCancelled { usleep(500_000) }
            return Self.currentName(of: track, or: name)
        }
        if failure == nil { unnamedStacks.removeAll { $0.stack.shownName == track.name } }
        return failure.map { Self.dialogProblem() ?? $0 }
    }

    /// The name this track has now, which may be `newName` already.
    private static func currentName(of track: TrackID, or newName: String) -> String? {
        AXReadBudget.search {
            guard let prefix = track.prefix else {
                // The old name first: another track can have the new one already.
                return [track.name, newName].first { row(of: TrackID(label: nil, name: $0)) != nil }
            }
            guard let list = AXLogicProElements.getTrackHeaders(in: ProjectWindow.trackWindow) else { return nil }
            let rows = AXHelpers.getChildren(list).filter { AXHelpers.getDescription($0)?.hasPrefix(prefix) == true }
            return rows.count == 1 ? AXValueExtractors.trackName(in: AXSnapshot.read(rows[0], depth: AXValueExtractors.headerDepth)) : nil
        }
    }

    /// What an open dialog is asking, if one is open. Logic ignores most commands until it is answered.
    private static func dialogProblem() -> String? {
        guard case .open(let dialog) = AXLogicProElements.dialogScan() else { return nil }
        return "Logic is showing a dialog: \(AXLogicProElements.describeDialog(dialog)). Answer it, then try again."
    }

    private func typeName(_ name: String, over track: TrackID) async -> TrackRename.Attempt {
        if let dialog = Self.dialogProblem() { return .refused(dialog) }
        if let failure = await selectTracks([track]) { return .refused(failure) }
        var find = { Self.nameEditor(of: track) }
        if let failure = await pressMenu(["Track", "Rename Track"], on: [track]) {
            guard failure.allowFallback else { return .refused(failure.message) }
            // Older Logic versions without Track > Rename Track let the name field be typed into.
            if let failure = await ProjectWindow.writeError() { return .refused(failure) }
            find = { Self.row(of: track).flatMap { AXLogicProElements.findTrackNameField(in: $0.element) } }
            guard let field = find() else { return .refused(failure.message) }
            AXHelpers.performAction(field, kAXPressAction)
        } else {
            _ = await AXHelpers.poll(seconds: 2, find)
        }
        if let failure = await ProjectWindow.writeError() { return .refused(failure) }
        guard let field = find() else { return .typed }
        if AXHelpers.setAttribute(field, kAXValueAttribute, name as CFTypeRef) {
            if let failure = await ProjectWindow.writeError() {
                return .refused("\(failure) Track '\(track.name)' may already have been renamed in the original project.")
            }
            AXHelpers.performAction(field, kAXConfirmAction)
        }
        return .typed
    }

    /// The editor Logic opened over this track's name.
    private static func nameEditor(of track: TrackID) -> AXUIElement? {
        guard let app = AXLogicProElements.appRoot(), let list = AXLogicProElements.getTrackHeaders(in: ProjectWindow.trackWindow),
              let focused: AXUIElement = AXHelpers.getAttribute(app, kAXFocusedUIElementAttribute),
              AXHelpers.getRole(focused) == kAXTextFieldRole, let frame = AXHelpers.frame(focused),
              let row = row(of: track), let rowFrame = AXHelpers.frame(row.element) else { return nil }
        let parent: AXUIElement? = AXHelpers.getAttribute(focused, kAXParentAttribute)
        let field = TrackRename.Field(
            isInTrackList: parent.map { CFEqual($0, list) } ?? false,
            value: AXHelpers.getValue(focused) as? String, frame: frame
        )
        return TrackRename.isEditor(field, forRowAt: rowFrame, named: track.name) ? focused : nil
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
        var states: [ChannelStripState] = []
        for (index, strip) in strips.enumerated() {
            guard let state = Self.channelStripState(
                for: AXSnapshot.read(strip, depth: AXLogicProElements.stripDepth), index: index
            ) else { return .error("Could not read mixer strip \(index). Try again.") }
            states.append(state)
        }
        return encodeResult(states)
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
        let strip = AXSnapshot.read(strips[index], depth: AXLogicProElements.stripDepth)
        return Self.channelStripState(for: strip, index: index).map(encodeResult)
            ?? .error("Could not read mixer strip \(index). Try again.")
    }

    /// Read one channel strip. Shared by mixer.get_state and
    /// mixer.get_channel_strip so both resolve controls the same way.
    static func channelStripState(for strip: AXSnapshot, index: Int) -> ChannelStripState? {
        // The strip's own description can show other text (measured: "140 1 4"), but its name field
        // always holds the track name.
        let nameField = strip.children.first { $0.role == kAXTextFieldRole }
        guard strip.isComplete, !strip.children.isEmpty, let name = nameField.map({ $0.value as? String }) ?? strip.description else {
            return nil
        }
        let controls = strip.descendants
        func control(_ role: String, _ label: AXLabel) -> AXSnapshot? {
            controls.first { $0.role == role && label.matches($0.description) }
        }
        let fader = control(kAXSliderRole, AXLogicProElements.StripControl.volume)
        let pan = control(kAXSliderRole, AXLogicProElements.StripControl.pan)
        let eq = control(kAXButtonRole, AXLogicProElements.StripControl.eq)
        // Report in the units logic_mixer writes: volume 0-1 of the fader's travel
        // (plus Logic's dB readout), pan -1 (left) to 1 (right).
        let faderRange = fader.flatMap { AXSteppedSlider.range(of: $0.element) } ?? 0...233
        return ChannelStripState(
            trackIndex: index,
            name: name,
            volume: fader.flatMap { AXValueExtractors.number($0.value) }.map {
                MixerScale.normalizedFader(position: $0, range: faderRange)
            },
            volumeDb: fader.flatMap { MixerScale.decibels(from: $0.valueDescription) }
                .map(MixerScale.formatDecibels),
            pan: pan.flatMap { AXValueExtractors.number($0.value) }.map { MixerScale.normalizedPan(position: $0) },
            eqEnabled: (eq?.value as? String).map(AXLabels.onState.matches),
            plugins: try? readInserts(of: strip, named: "This strip").get().map(\.state)
        )
    }

    private typealias Insert = (slot: AXLogicProElements.PluginSlot, state: PluginSlotState)

    /// Every loaded insert with its bypass state. One unreadable insert fails the whole read,
    /// because dropping it would shift the slot numbers after it.
    private static func readInserts(of strip: AXSnapshot, named name: String) -> Result<[Insert], AXFailure> {
        switch AXLogicProElements.pluginSlots(in: strip) {
        case .unreadable:
            return .failure(AXFailure("\(name): could not read every insert, so slot numbers are not safe to use. Try again."))
        case .hidden(let count):
            return .failure(AXFailure("\(name) has \(count) plugin slot(s) whose names Logic hides because the insert area "
                + "is collapsed. Make the Mixer taller so the inserts are visible."))
        case .loaded(let slots):
            let inserts = slots.compactMap { slot -> Insert? in
                slot.isBypassed.map {
                    (slot, PluginSlotState(index: slot.index, name: slot.name, isBypassed: $0))
                }
            }
            guard inserts.count == slots.count else {
                return .failure(AXFailure("\(name): could not read every insert's bypass state. Try again."))
            }
            return .success(inserts)
        }
    }

    private func readInserts(track index: Int) -> Result<[Insert], AXFailure> {
        Self.bounded {
            bindStrip(track: index).flatMap {
                Self.readInserts(of: AXSnapshot.read($0.strip, depth: AXLogicProElements.stripDepth), named: $0.name)
            }
        }
    }

    // MARK: - Plugins

    private func listPlugins(params: [String: String]) -> ChannelResult {
        guard let index = params["track_index"].flatMap(Int.init) else {
            return .error("Missing or invalid 'track_index' parameter")
        }
        switch readInserts(track: index) {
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
        switch readInserts(track: index) {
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
        let rows = AXSnapshot.read(rail, depth: AXValueExtractors.headerDepth + 1).children
        guard let trackNames = Self.trackNames(rows) else {
            return .failure(AXFailure("Could not read every track's name. Try again."))
        }
        guard let binding = MixerStripTarget.track(
            index: index, trackNames: trackNames,
            stripNames: AXHelpers.getChildren(mixer).map(AXLogicProElements.stripName)
        ) else {
            return .failure(AXFailure("Cannot match track \(index) to a unique mixer strip. Its name must differ from every other track's. Check logic://tracks and the Mixer in Tracks view."))
        }
        let header = rows[index].element
        let current = { () -> AXUIElement? in
            guard AXLogicProElements.isMainWindow(window) else { return nil }
            let rows = AXHelpers.getChildren(rail)
            guard rows.indices.contains(index), CFEqual(header, rows[index]),
                  AXValueExtractors.trackName(in: AXSnapshot.read(header, depth: AXValueExtractors.headerDepth)) == binding.name
            else { return nil }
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
        switch Self.bounded({ bindStrip(track: index) }) {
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
        guard let binding = MixerStripTarget.master(names: AXHelpers.getChildren(mixer).map(AXLogicProElements.stripName)) else {
            return .error("Cannot identify a unique Master or Stereo Out strip in the Mixer")
        }
        let find = { () -> AXUIElement? in
            guard AXLogicProElements.isMainWindow(window),
                  let strip = binding.resolve(in: AXHelpers.getChildren(mixer), name: AXLogicProElements.stripName)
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
    private func pressEditMenuItem(_ command: AXLabel) async -> ChannelResult {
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
        let before = Self.undoHistory(in: menu)
        guard (AXHelpers.getAttribute(item, kAXEnabledAttribute) as Bool?) ?? true,
              AXHelpers.performAction(item, kAXPressAction) else {
            AXHelpers.performAction(menu, kAXCancelAction)
            return .terminal("Nothing to \(command.description.lowercased())")
        }
        // Logic moves the action to the other command once it is done.
        let after = await AXHelpers.poll(seconds: 2) { () -> UndoHistory? in
            let now = Self.undoHistory(in: menu)
            return now != nil && now != before ? now : nil
        }
        usleep(300_000)  // let the menu finish closing; an immediate click elsewhere can be lost
        if case .open(let dialog) = AXLogicProElements.dialogScan() {
            return .terminal("Logic needs a response: \(AXLogicProElements.describeDialog(dialog))")
        }
        if after != nil { return .success("\(title): done, and Logic's Edit menu shows the change") }
        let opposite = command == AXLabels.undo ? before?.canRedo : before?.canUndo
        return opposite == false
            ? .terminal("Pressed \(title), but Logic's Edit menu shows that nothing was done. Try again.")
            : .unverified("Pressed \(title), but Logic's Edit menu reads the same as before, so this is not confirmed.")
    }

    private struct UndoHistory: Equatable {
        let undo: String
        let redo: String
        let canUndo: Bool
        let canRedo: Bool
    }

    /// What the first two items of the Edit menu offer to undo and redo.
    private static func undoHistory(in menu: AXUIElement) -> UndoHistory? {
        let items = AXHelpers.getChildren(menu).prefix(2)
        guard items.count == 2, let undo = AXHelpers.getTitle(items[0]), let redo = AXHelpers.getTitle(items[1]),
              let canUndo: Bool = AXHelpers.getAttribute(items[0], kAXEnabledAttribute),
              let canRedo: Bool = AXHelpers.getAttribute(items[1], kAXEnabledAttribute) else { return nil }
        return UndoHistory(undo: undo, redo: redo, canUndo: canUndo, canRedo: canRedo)
    }

    /// The project's path, or its name when Logic gives no path.
    private func getProjectIdentity() -> ChannelResult {
        guard let project = ProjectWindow.trackWindow.flatMap(AXLogicProElements.projectIdentity) else {
            return .error("Cannot identify the active project")
        }
        return .success(project.cacheKey)
    }

    private func getProjectInfo() -> ChannelResult {
        guard let window = AXLogicProElements.mainWindow() else {
            return .error("Cannot locate Logic Pro main window")
        }
        var info = ProjectInfo()
        let document = AXLogicProElements.documentURL(of: window)
        guard let name = AXLogicProElements.projectIdentity(of: window)?.name ?? AXHelpers.getTitle(window) else {
            return .error("Logic did not give the project's name")
        }
        info.name = name
        info.filePath = document?.path
        info.trackCount = AXLogicProElements.getTrackHeaders(in: window).flatMap(AXHelpers.getChildCount)
        info.tempo = AXLogicProElements.findTempoSlider(in: window).flatMap(AXValueExtractors.extractSliderValue)
        info.timeSignature = AXLogicProElements.timeSignature(in: window)
        if let document, AXLogicProElements.hasUnsavedChanges(window) == false {
            info.sampleRate = ProjectFile.sampleRate(at: document)
        }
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

extension AccessibilityChannel: StackRail {
    func stackRows() async -> Result<[StackList.Row], AXFailure> {
        await Self.settledRows().flatMap { rows in Self.bounded { Self.stackList(rows.map(\.row)) } }
    }

    func selectionProblem(_ tracks: [TrackID]) async -> String? {
        // The Mixer follows the track list a moment later when a stack opens or closes.
        var problem: String?
        _ = await AXHelpers.poll(seconds: 0.5) { () -> Bool? in
            problem = Self.selectionProblemNow(tracks)
            return problem == nil ? true : nil
        }
        return problem
    }

    private static func selectionProblemNow(_ tracks: [TrackID]) -> String? {
        if let dialog = Self.dialogProblem() { return dialog }
        switch Self.bounded(Self.identifiedRows) {
        case .failure(let failure): return failure.message
        case .success(let found):
            guard let positions = TrackID.positions(of: tracks, in: found.map(\.id)) else {
                return "The track list changed, or two tracks can't be told apart, so nothing was changed. Try again."
            }
            return Self.matchMixer(found.map(\.row)).problem(for: positions).map { "Nothing was changed. \($0)" }
        }
    }

    func setStack(_ stack: TrackID, open: Bool) async -> RowPress.Outcome {
        await setRowControl(.stackArrow, of: stack, to: open)
    }

    func flattenFolder(_ stack: TrackID) async -> StackList.Flattened {
        if let failure = await selectTracks([stack]) { return .refused(failure) }
        guard await ProcessUtils.ensureLogicFrontmost() else {
            return .refused("\(ProcessUtils.notInFront); it disables Track menu commands in the background")
        }
        if let failure = await ProjectWindow.writeError() { return .refused(failure) }

        // Nothing from here to the press waits. Finding the command can open the menu, so it comes
        // first, and the stack itself is checked last.
        let ready = Self.bounded {
            menuCommand(["Track", "Flatten Stack"]).flatMap { command in
                Self.stackList().flatMap { rows -> Result<AXUIElement, AXFailure> in
                    guard let index = TrackID.positions(of: [stack], in: rows.map(\.id))?.first, rows[index].arrow != nil else {
                        return .failure(AXFailure("Stack '\(stack.name)' is no longer where it was, so nothing was changed. Try again."))
                    }
                    if let refusal = StackList.refusal(at: index, in: rows) { return .failure(AXFailure(refusal.message)) }
                    guard Self.isSelection([stack]) else {
                        return .failure(AXFailure("Could not confirm that only stack '\(stack.name)' is selected, so nothing was changed"))
                    }
                    return .success(command)
                }
            }
        }
        switch ready {
        case .failure(let failure): return .refused(failure.message)
        case .success(let command):
            guard AXHelpers.performAction(command, kAXPressAction) else { return .refused("Logic refused Track > Flatten Stack") }
        }
        let deadline = Date().addingTimeInterval(20)
        for _ in 0..<8 where Date() < deadline {
            if case .success(let rows) = await stackRows(), !rows.contains(where: { $0.id == stack && $0.arrow != nil }) { return .done }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return .unconfirmed("Pressed Track > Flatten Stack, but '\(stack.name)' still shows as a stack, so it can't be confirmed what happened. Check it in Logic.")
    }

    func createFolder(of tracks: [TrackID], named name: String) async -> StackList.Created {
        if await selectTracks(tracks) != nil { return .failed("Logic did not accept the selection of \(Self.names(tracks))") }
        switch await Self.selectedTargets() {
        case .failure(let failure): return .failed(failure.message)
        case .success(let targets):
            guard Set(targets.tracks) == Set(tracks) else { return .failed("The selection changed in Logic") }
            return await createTrackStack(of: targets, kindLabel: "Folder stack", name: name)
        }
    }

}

struct AXFailure: Error {
    let message: String
    /// Logic did not answer in time, so asking again would only wait again.
    let isTimeout: Bool
    init(_ message: String, isTimeout: Bool = false) { (self.message, self.isTimeout) = (message, isTimeout) }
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
