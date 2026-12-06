import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Channel that reads and mutates Logic Pro state via the macOS Accessibility API.
/// Primary channel for state queries (transport, tracks, mixer) and UI mutations
/// (clicking mute/solo buttons, reading fader values, etc.)
actor AccessibilityChannel: Channel {
    let id: ChannelID = .accessibility

    /// Set while a tempo change is converging.
    ///
    /// This is an actor, but every nudge suspends, and a second set_tempo
    /// arriving in one of those gaps would interleave with the first: each
    /// would read the other's nudges as its own progress, and neither would
    /// land where it was asked to. Only one at a time.
    private var tempoChangeInFlight = false

    func start() async throws {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1)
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
            return await transportButton("Cycle")
        case "transport.toggle_metronome":
            return await transportButton(AXLogicProElements.findTransportButton(named: "Metronome Click") == nil ? "Metronome" : "Metronome Click")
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
            for (axis, value) in zip(["bar", "beat", "division", "tick"], values) {
                guard let slider = sliders.first(where: { AXLogicProElements.label(of: $0).lowercased() == axis }) else {
                    if ["division", "tick"].contains(axis), value == 1 { continue }
                    return .error("No \(axis) slider for this position")
                }
                edits.append((slider, Double(value)))
            }
            for (slider, value) in edits {
                guard await setSlider(slider, to: value) else { return .terminal("Could not confirm playhead position \(position)") }
            }
            guard edits.allSatisfy({ AXValueExtractors.extractSliderValue($0.0) == $0.1 }) else {
                return .terminal("Playhead moved during position readback")
            }
            return .success("Playhead at \(position)")

        case "transport.set_tempo":
            return await setTempo(params: params)

        // MARK: - Track reads
        case "track.get_tracks":
            return getTracks()
        case "track.get_selected":
            return getSelectedTrack()

        // MARK: - Track mutations
        case "transport.play":
            return await transportButton("Play", desired: true)
        case "transport.record":
            return await transportButton("Record", desired: true)
        case "transport.toggle_count_in":
            return await transportButton("Count In")
        case "view.toggle_mixer":
            return await transportButton("Mixer")
        case "view.toggle_inspector":
            return await transportButton("Inspector")
        case "view.toggle_library":
            return await transportButton("Library")
        case "track.create_audio":
            return await changeTrackCount(menuPath: ["Track", "New Audio Track"], delta: 1)
        case "track.create_instrument":
            return await changeTrackCount(menuPath: ["Track", "New Software Instrument Track"], delta: 1)
        case "track.create_external_midi":
            return await changeTrackCount(menuPath: ["Track", "New External MIDI Track"], delta: 1)
        case "track.duplicate":
            return await changeTrackCount(menuPath: ["Track", "Other", "New Track With Duplicate Settings"], delta: 1, selection: params["index"].flatMap(Int.init), needsSelection: true)
        case "track.delete":
            return await changeTrackCount(menuPath: ["Track", "Delete Track"], delta: -1, selection: params["index"].flatMap(Int.init), needsSelection: true)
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
            return await setMixerValue(params: params, target: .volume)
        case "mixer.set_pan":
            return await setMixerValue(params: params, target: .pan)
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
            guard let before = await readMarkers(),
                  let item = AXLogicProElements.menuItem(path: ["Navigate", "Create Marker"]) else {
                return .error("Cannot read the Marker List or find Create Marker")
            }
            AXHelpers.performAction(item, kAXPressAction)
            guard let after = await readMarkers(), after.count == before.count + 1 else {
                return .terminal("Logic did not confirm one new marker")
            }
            let positions = Set(before.map(\.position))
            let added = after.filter { !positions.contains($0.position) }
            if added.count == 1 { return encodeResult(added[0]) }
            return .success("Logic confirmed one new marker. Read get_markers for its position.")

        case "nav.get_markers":
            guard let markers = await readMarkers() else { return .error("Could not read the full Marker List") }
            return encodeResult(markers)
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
            let previous = AXLogicProElements.mainWindow()
            guard AXHelpers.performAction(item, kAXPressAction) else {
                return .error("Logic did not accept File > New")
            }
            return await AXHelpers.poll(seconds: 5) {
                if case .open(let dialog) = AXLogicProElements.dialogScan() {
                    return .terminal("New project needs a response: \(AXLogicProElements.describeDialog(dialog))")
                }
                if let window = AXLogicProElements.mainWindow(),
                   !(previous.map { CFEqual($0, window) } ?? false),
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
            return pressEditMenuItem(prefix: operation == "edit.undo" ? "Undo" : "Redo")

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

    private func getTransportState() -> ChannelResult {
        guard let transport = AXLogicProElements.getTransportBar() else {
            return .error("Cannot locate transport bar")
        }
        let state = AXValueExtractors.extractTransportState(from: transport)
        return encodeResult(state)
    }

    private func changeTrackCount(menuPath: [String], delta: Int, selection: Int? = nil, needsSelection: Bool = false) async -> ChannelResult {
        func count() -> Int? {
            guard let list = AXLogicProElements.getTrackHeaders(),
                  let rows: [AXUIElement] = AXHelpers.getAttribute(list, kAXChildrenAttribute) else { return nil }
            return rows.count
        }
        if let selection, let failure = await selectTracks([selection]) { return .error(failure) }
        if needsSelection {
            let rows = Self.selectedRows()
            guard rows.count == 1, selection == nil || selection == rows.first else {
                return .terminal("Select exactly the requested track before deleting or duplicating it")
            }
        }
        guard let before = count(), before + delta >= 0,
              let item = AXLogicProElements.menuItem(path: menuPath) else {
            return .error("Cannot read tracks or find \(menuPath.joined(separator: " > "))")
        }
        AXHelpers.performAction(item, kAXPressAction)
        guard await AXHelpers.poll(seconds: 2, { count() == before + delta ? true : nil }) != nil else {
            return .terminal("Track count did not confirm \(menuPath.last ?? "track command"). Check Logic before retrying.")
        }
        return .success("{\"track_count\":\(before + delta)}")
    }

    private func transportButton(_ name: String, desired: Bool? = nil) async -> ChannelResult {
        guard let button = AXLogicProElements.findTransportButton(named: name),
              let current = AXValueExtractors.extractCheckboxState(button) else {
            return .error("Cannot read transport button: \(name)")
        }
        let target = desired ?? !current
        if current == target { return .success("\(name) already \(target ? "on" : "off")") }
        AXHelpers.performAction(button, kAXPressAction)
        guard await AXHelpers.poll(seconds: name == "Record" ? 6 : 2, {
            AXValueExtractors.extractCheckboxState(button) == target ? true : nil
        }) != nil else { return .terminal("Could not confirm \(name) changed. Check Logic before retrying.") }
        return .success("\(name) \(target ? "on" : "off")")
    }

    /// Set the project tempo using the Control Bar's tempo slider.
    ///
    /// The slider does not accept an absolute value. Measured on Logic Pro
    /// 12.2: with the slider reading 120, writing 140 leaves it at 121 and
    /// writing 200 also leaves it at 121 — a write moves it exactly one BPM
    /// toward the number written, whatever that number is. AXIncrement and
    /// AXDecrement move it in coarser steps (10 BPM in that same build).
    ///
    /// So the tempo has to be converged on rather than assigned: coarse
    /// actions while the gap is wide, single-BPM writes to land exactly, and
    /// a readback before reporting success. Neither step size is hardcoded —
    /// every pass re-reads the slider and stops as soon as it stops closing
    /// the gap, so the loop still terminates if a later Logic Pro changes them.
    private func setTempo(params: [String: String]) async -> ChannelResult {
        // The router passes the dispatcher's params through untouched, and the
        // dispatcher sends "bpm" — the key OSCChannel reads. This channel used
        // to read "tempo", so the AX fallback could only ever answer "missing
        // parameter" and no set_tempo ever reached the slider. Accept both.
        guard let target = Self.parseTempo(params) else {
            return .error("Missing or invalid '\(ChannelParam.tempo)' parameter")
        }
        guard let slider = AXLogicProElements.getTempoSlider() else {
            return .error("Cannot locate the tempo slider in the Control Bar")
        }
        guard var current = tempoSliderValue(slider) else {
            return .error("Cannot read the current tempo")
        }

        // Reject rather than queue. A caller that asked twice wants to know
        // that, and telling it where the slider actually is beats making it
        // wait out a convergence it did not ask for.
        //
        // Nothing above this line suspends, so no second request can slip in
        // between entering the actor and the flag going up. Keep it that way:
        // an `await` added above would open exactly the window this closes.
        guard !tempoChangeInFlight else {
            return .terminal(
                "A tempo change is already running; the slider reads "
                + "\(Self.format(current)) BPM"
            )
        }
        tempoChangeInFlight = true
        defer { tempoChangeInFlight = false }

        // The step budget bounds nudges, not time: a slider that answers
        // slowly, or a pass that keeps retrying, can hold the request far
        // longer than any caller expects. Bound the wall clock too.
        let clock = ContinuousClock()
        let started = clock.now
        let expiry = started.advanced(by: .seconds(ServerConfig.tempoConvergenceDeadline))
        var expired = false

        var steps = 0
        // Consecutive passes that could not move the slider at all. Reset by
        // any pass that does, so this counts a run of failures rather than a
        // total.
        var stuckPasses = 0
        // Cleared if a coarse step ever widens the gap. Measured, the coarse
        // step is 10 BPM and the loop only reaches for it when at least that
        // much is left, so this should not fire — but a Logic Pro that steps
        // by more than the gap would otherwise ping-pong forever.
        var coarseUsable = true

        // One loop, with the step size taken from the gap that is left.
        //
        // This used to be two passes, coarse then fine, and a pass could only
        // be left for good. Three consecutive AXError -25202 in the coarse
        // pass — routine on this slider — dropped a full-span move into ±1
        // writes permanently, and 200 steps of ±1 cannot cover 970 BPM: a
        // 990 -> 20 request stopped at 763 and a 140 -> 990 at 367, both
        // exactly 227 BPM in, both out of budget. Choosing per step means a
        // stuck pass costs one step, not the step size.
        converge: while steps < ServerConfig.tempoNudgeStepBudget {
            let gap = target - current
            guard abs(gap) > Self.tempoTolerance else { break converge }
            guard clock.now < expiry else { expired = true; break converge }
            // Re-resolve the slider every pass. Logic Pro invalidates the
            // element partway through a long nudge sequence — AXError -25202,
            // kAXErrorInvalidUIElement — and a held reference would strand the
            // tempo wherever it happened to be, then report that as a failure.
            guard let slider = AXLogicProElements.getTempoSlider() else { break converge }

            // AXIncrement/AXDecrement move 10 BPM; writing AXValue moves 1
            // toward whatever was written. Both measured against Logic Pro
            // 12.2 — neither is documented.
            let useCoarse = coarseUsable && abs(gap) >= Self.coarseNudgeStep
            steps += 1
            switch await nudgeTempo(slider, apply: {
                if useCoarse {
                    return AXHelpers.performActionResult(
                        slider, gap > 0 ? kAXIncrementAction : kAXDecrementAction
                    )
                }
                return AXHelpers.setAttributeResult(
                    slider, kAXValueAttribute, NSNumber(value: target)
                )
            }) {
            case .cancelled:
                return .terminal(Self.cancelledMessage(at: current))
            case .stuck:
                // Not fatal on its own: the next pass resolves a fresh
                // element, which is usually all -25202 needs.
                stuckPasses += 1
                if stuckPasses >= ServerConfig.tempoStuckPassLimit { break converge }
            case .moved(let next):
                stuckPasses = 0
                if next == current {
                    // Not necessarily a limit — the read may have been stale.
                    switch await confirmStall(at: current) {
                    case .cancelled: return .terminal(Self.cancelledMessage(at: current))
                    case .atLimit:   break converge
                    case .moved(let settled): current = settled
                    }
                } else {
                    current = next
                }
                if useCoarse && abs(target - current) >= abs(gap) {
                    coarseUsable = false
                }
            }
        }

        // One last read from a fresh element. The value carried out of the
        // loops is whatever the final nudge saw, and that read is exactly the
        // one that may have been stale — reporting it would understate where
        // the slider actually ended up.
        if let slider = AXLogicProElements.getTempoSlider(),
           let settled = tempoSliderValue(slider) {
            current = settled
        }

        // Report what the slider actually reads, never what was asked for.
        guard abs(target - current) <= Self.tempoTolerance else {
            let limit = expired
                ? " within \(Self.seconds(clock.now - started))"
                : ""
            // Terminal, not .error: the slider was read back, so this is a
            // measured failure. A channel that cannot read the tempo has
            // nothing to add except a success it cannot stand behind.
            return .terminal(
                "Tempo did not reach \(Self.format(target)) BPM\(limit); the slider stopped at "
                + "\(Self.format(current)) BPM after \(steps) step(s)"
            )
        }
        return .success("{\"tempo\":\(Self.format(current))}")
    }

    /// Read the target tempo out of the params the router forwarded.
    ///
    /// Accepts "tempo" as well as the canonical key so a caller that predates
    /// `ChannelParam` still reaches the slider. Not private: the tests pin the
    /// dispatcher's key to the one this channel reads, which is the check that
    /// would have caught the original mismatch.
    static func parseTempo(_ params: [String: String]) -> Double? {
        ChannelParam.parseTempo(params)
    }

    /// Half a BPM: the slider reports whole numbers, so anything closer than
    /// this is the same tempo.
    private static let tempoTolerance = 0.5

    /// How far AXIncrement/AXDecrement move the tempo slider, measured against
    /// Logic Pro 12.2. Below this much remaining gap, a coarse step would
    /// overshoot and the loop writes AXValue for ±1 instead.
    private static let coarseNudgeStep: Double = 10

    private func tempoSliderValue(_ slider: AXUIElement) -> Double? {
        (AXHelpers.getValue(slider) as? NSNumber)?.doubleValue
    }

    /// What a nudge that appeared to change nothing actually means.
    private enum StallCheck {
        /// The slider had moved after all; the nudge's read was stale.
        case moved(Double)
        /// Unchanged across every re-read: the slider is against 5 or 990.
        case atLimit
        case cancelled
    }

    /// Decide whether the slider really is against a limit.
    ///
    /// A nudge that reads back the value it started from means one of two
    /// things: the slider cannot move any further, or the read landed before
    /// Logic Pro published the new value. Measured on its own, the slider
    /// reports a write within ~23ms, well inside the settle delay — but this
    /// is not the only thing on the Accessibility actor. StatePoller walks the
    /// track and mixer trees on the same actor, and under that contention a
    /// stale read showed up in 1 of 3 attempts at a 120 -> 128 request. Taking
    /// it at face value stopped the fine pass 7 BPM short, and the unverified
    /// OSC fallback then answered "Set tempo to 128.0 BPM" for it.
    ///
    /// So one unchanged read is not evidence. Re-read from a fresh element
    /// until the value moves or stays put often enough to believe.
    private func confirmStall(at before: Double) async -> StallCheck {
        for _ in 0..<ServerConfig.tempoStallConfirmations {
            do {
                try await Task.sleep(for: .seconds(ServerConfig.tempoNudgeSettleDelay))
            } catch {
                return .cancelled
            }
            guard let slider = AXLogicProElements.getTempoSlider(),
                  let value = tempoSliderValue(slider) else { continue }
            if value != before { return .moved(value) }
        }
        return .atLimit
    }

    private enum NudgeOutcome {
        case moved(Double)
        /// AX kept refusing, or the slider would not budge.
        case stuck
        case cancelled
    }

    /// Apply one nudge and report where the slider settled.
    ///
    /// Retries, because this is not the only thing using the Accessibility
    /// actor: StatePoller reads transport state on its own schedule, and its
    /// reads land in the `await` gaps between nudges. Logic Pro intermittently
    /// refuses a nudge while it is servicing those, and treating the first
    /// refusal as fatal left the tempo stranded partway to the target. The
    /// caller re-resolves the slider between passes, so a retry here also
    /// gets a fresh element rather than re-poking an invalidated one.
    private func nudgeTempo(
        _ slider: AXUIElement, apply: () -> AXError
    ) async -> NudgeOutcome {
        var lastError = AXError.success
        for attempt in 0..<ServerConfig.tempoNudgeRetries {
            lastError = apply()
            // Back off between attempts, so a retry does not arrive while
            // Logic Pro is still busy with whatever refused the last one.
            let settle = ServerConfig.tempoNudgeSettleDelay * Double(attempt + 1)
            do {
                try await Task.sleep(for: .seconds(settle))
            } catch {
                // `try?` here would swallow cancellation and keep nudging a
                // slider nobody is waiting on any more.
                return .cancelled
            }
            if lastError == .success, let value = tempoSliderValue(slider) {
                return .moved(value)
            }
        }
        Log.debug(
            "Tempo nudge gave up after \(ServerConfig.tempoNudgeRetries) attempts, "
            + "last AXError \(lastError.rawValue)",
            subsystem: "ax"
        )
        return .stuck
    }

    private static func cancelledMessage(at tempo: Double) -> String {
        "Cancelled while setting the tempo; it now reads \(format(tempo)) BPM"
    }

    /// Elapsed time for a failure message, e.g. "15.0s".
    private static func seconds(_ elapsed: Duration) -> String {
        let value = Double(elapsed.components.seconds)
            + Double(elapsed.components.attoseconds) / 1e18
        return String(format: "%.1fs", value)
    }

    /// Trim the trailing ".0" so a whole-number tempo reads as "140".
    private static func format(_ value: Double) -> String {
        // Int(value) traps on anything Int cannot hold, and infinity satisfies
        // `value == value.rounded()`. `current` is whatever the slider reported,
        // so this has to stay total even when the value is nonsense.
        guard value.isFinite, value.magnitude < 1e15 else { return String(value) }
        return value == value.rounded() ? String(Int(value)) : String(value)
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
        let headerNames = headers.map { AXValueExtractors.extractTrackState(from: $0, index: 0).name }
        // A strip's AXDescription sometimes shows other text (measured: "140 1 4"),
        // but its name field's value is always the track name.
        let stripNames = strips.prefix(headers.count).map { strip in
            AXHelpers.findChild(of: strip, role: kAXTextFieldRole)
                .flatMap { AXHelpers.getValue($0) as? String } ?? ""
        }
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
        let label = path.joined(separator: " > ")
        guard await ProcessUtils.ensureLogicFrontmost() else {
            return "Could not bring Logic Pro to the front; it disables \(label) in the background"
        }
        guard let item = AXLogicProElements.menuItem(path: path) else {
            return "Cannot find the menu item \(label)"
        }
        if let enabled: Bool = AXHelpers.getAttribute(item, kAXEnabledAttribute), !enabled {
            return "\(label) is disabled in Logic right now"
        }
        guard AXHelpers.performAction(item, kAXPressAction) else {
            return "Failed to press \(label)"
        }
        return nil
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

    /// A summing stack has its own audio channel strip, with a pan control; a
    /// folder stack's strip has only level controls (measured on Logic 13). Menu
    /// state was not a usable signal: it depended on the selection route.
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
        let hasPan = AXHelpers.getChildren(strips[index]).contains { AXLabels.pan.matches(AXHelpers.getDescription($0)) }
        return .success("{\"index\":\(index),\"kind\":\"\(hasPan ? "summing" : "folder")\"}")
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
            switch AXHelpers.getValue(button) {
            case let number as NSNumber where number == 0 || number == 1: number.boolValue
            case let text as String where ["0", "false"].contains(text.lowercased()): false
            case let text as String where ["1", "true"].contains(text.lowercased()): true
            default: nil
            }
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

    private func readMarkers() async -> [MarkerState]? {
        let existing = AXLogicProElements.markerListWindow()
        if existing == nil {
            guard let item = AXLogicProElements.menuItem(path: ["Navigate", "Open Marker List"]) else { return nil }
            AXHelpers.performAction(item, kAXPressAction)
        }
        guard let window = await AXHelpers.poll(seconds: 2, AXLogicProElements.markerListWindow) else { return nil }
        defer {
            if existing == nil, let close: AXUIElement = AXHelpers.getAttribute(window, kAXCloseButtonAttribute) {
                AXHelpers.performAction(close, kAXPressAction)
            }
        }
        return await AXHelpers.poll(seconds: 2) {
            guard let table = AXHelpers.findDescendant(of: window, role: kAXTableRole, maxDepth: 6),
                  let children: [AXUIElement] = AXHelpers.getAttribute(table, kAXChildrenAttribute) else { return nil }
            let rows = children.filter { AXHelpers.getRole($0) == kAXRowRole }
            if rows.isEmpty {
                let labels = AXHelpers.findAllDescendants(of: window, role: kAXStaticTextRole, maxDepth: 6)
                guard labels.contains(where: { AXValueExtractors.extractTextValue($0)?.lowercased() == "0 markers" }) else { return nil }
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
            return markers
        }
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
        return ChannelStripState(
            trackIndex: index,
            name: AXHelpers.getDescription(strip),
            volume: fader.flatMap { AXValueExtractors.extractSliderValue($0) } ?? 0.0,
            pan: panKnob.flatMap { AXValueExtractors.extractSliderValue($0) } ?? 0.0,
            eqEnabled: AXLabels.onState.matches(
                eqButton.flatMap { AXHelpers.getAttribute($0, kAXValueAttribute) }
            ),
            plugins: AXLogicProElements.pluginSlots(in: strip).slots.compactMap(Self.pluginState)
        )
    }

    private static func pluginState(_ slot: AXLogicProElements.PluginSlot) -> PluginSlotState? {
        guard let bypassed = AXValueExtractors.extractCheckboxState(slot.bypassCheckbox) else { return nil }
        return PluginSlotState(
            index: slot.index,
            name: slot.name,
            isBypassed: bypassed
        )
    }

    // MARK: - Plugins

    private func listPlugins(params: [String: String]) -> ChannelResult {
        guard let indexStr = params["track_index"], let index = Int(indexStr) else {
            return .error("Missing or invalid 'track_index' parameter")
        }
        let headers = AXLogicProElements.allTrackHeaders()
        guard headers.indices.contains(index), let (_, strips) = Self.alignedMixerStrips(headers) else {
            return .error("Show the Mixer in Tracks mode so its strips can be matched to track \(index)")
        }
        let strip = strips[index]
        let found = AXLogicProElements.pluginSlots(in: strip)
        if found.hiddenCount > 0 {
            return .error(Self.hiddenSlotsMessage(index: index, count: found.hiddenCount))
        }
        let plugins = found.slots.compactMap(Self.pluginState)
        guard plugins.count == found.slots.count else { return .error("Cannot read every insert bypass state") }
        return encodeResult(plugins)
    }

    private static func hiddenSlotsMessage(index: Int, count: Int) -> String {
        "Strip \(index) has \(count) plugin slot(s), but the insert area is collapsed so Logic " +
            "does not expose their names or bypass state. Enlarge the Mixer (e.g. open it as a " +
            "window with Cmd+2) so the inserts are visible."
    }

    private func setPluginBypass(params: [String: String]) async -> ChannelResult {
        guard let indexStr = params["track_index"], let index = Int(indexStr) else {
            return .error("Missing or invalid 'track_index' parameter")
        }
        guard let slotStr = params["slot"], let slotIndex = Int(slotStr) else {
            return .error("Missing or invalid 'slot' parameter")
        }
        guard let desired = params["bypassed"].flatMap(Bool.init) else {
            return .error("Missing or invalid 'bypassed' parameter")
        }
        let headers = AXLogicProElements.allTrackHeaders()
        guard headers.indices.contains(index), let (_, strips) = Self.alignedMixerStrips(headers) else {
            return .error("Show the Mixer in Tracks mode so its strips can be matched to track \(index)")
        }
        let strip = strips[index]
        let found = AXLogicProElements.pluginSlots(in: strip)
        if found.hiddenCount > 0 {
            return .error(Self.hiddenSlotsMessage(index: index, count: found.hiddenCount))
        }
        let slots = found.slots
        guard slots.indices.contains(slotIndex) else {
            return .error("Strip \(index) has \(slots.count) loaded plugin(s); slot \(slotIndex) does not exist")
        }
        let slot = slots[slotIndex]
        guard let current = AXValueExtractors.extractCheckboxState(slot.bypassCheckbox) else {
            return .error("Cannot read bypass state of \(slot.name); not toggling blind")
        }
        if current != desired {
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
            return .error("Bypass on \(slot.name) did not change to \(desired)")
        }
        return encodeResult(PluginSlotState(index: slot.index, name: slot.name, isBypassed: desired))
    }

    private func setMixerValue(params: [String: String], target: MixerTarget) async -> ChannelResult {
        guard let index = params["track"].flatMap(Int.init), let value = params["value"].flatMap(Double.init),
              let header = AXLogicProElements.findTrackHeader(at: index) else { return .error("Cannot find the requested track") }
        let sliders = AXHelpers.findAllDescendants(of: header, role: kAXSliderRole, maxDepth: 2)
        var slider = sliders.first { element in
            switch target {
            case .volume: return AXHelpers.getDescription(element) == "Volume" || AXLabels.volumeFader.matches(AXHelpers.getDescription(element))
            case .pan: return AXLabels.pan.matches(AXHelpers.getDescription(element)) ||
                ((AXHelpers.getAttribute(element, kAXHelpAttribute) as String?) ?? "").hasPrefix("Pan")
            }
        }
        if slider == nil, let (_, strips) = Self.alignedMixerStrips(AXLogicProElements.allTrackHeaders()), strips.indices.contains(index) {
            let label = target == .volume ? AXLabels.volumeFader : AXLabels.pan
            slider = AXLogicProElements.stripControl(strips[index], role: kAXSliderRole, description: label)
        }
        guard let slider, let range = AXValueExtractors.extractSliderRange(slider),
              range.max > range.min else { return .error("Cannot read the \(target) slider range for track \(index)") }
        let fraction = target == .volume ? value : (value + 1) / 2
        guard (0...1).contains(fraction) else { return .terminal("Value is outside the \(target) range") }
        let raw: Double
        if target == .pan, range.min < 0, range.max > 0 {
            raw = value * (value < 0 ? -range.min : range.max)
        } else {
            raw = range.min + fraction * (range.max - range.min)
        }
        let expected = range.max - range.min > 2 ? raw.rounded() : raw
        guard await setSlider(slider, to: expected) else { return .terminal("Could not confirm \(target) on track \(index)") }
        return .success("{\"track\":\(index),\"\(target)\":\(value),\"raw\":\(expected)}")
    }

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

    private func setMasterVolume(params: [String: String]) -> ChannelResult {
        guard let valueStr = params["value"], let value = Double(valueStr) else {
            return .error("Missing or invalid 'value' parameter")
        }
        guard let slider = AXLogicProElements.findMasterFader() else {
            return .error("Cannot find master volume control")
        }
        guard AXHelpers.setAttribute(slider, kAXValueAttribute, NSNumber(value: value)) else {
            return .error("Failed to set master volume control")
        }
        return .success("{\"master_volume\":\(value)}")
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

    private func pressEditMenuItem(prefix: String) -> ChannelResult {
        guard let edit = AXLogicProElements.menuItem(path: ["Edit"]) else {
            return .error("Cannot find the Edit menu")
        }
        AXHelpers.performAction(edit, kAXPressAction)
        usleep(150_000)
        guard let menu = AXHelpers.getChildren(edit).first else { return .error("Cannot open the Edit menu") }
        guard let item = AXHelpers.getChildren(menu).first(where: {
            let title = AXHelpers.getTitle($0) ?? ""
            return title.hasPrefix(prefix) && !title.hasPrefix("\(prefix) History")
        }) else {
            AXHelpers.performAction(menu, kAXCancelAction)
            return .error("Cannot find Edit › \(prefix)")
        }
        let title = AXHelpers.getTitle(item) ?? prefix
        guard (AXHelpers.getAttribute(item, kAXEnabledAttribute) as Bool?) ?? true,
              AXHelpers.performAction(item, kAXPressAction) else {
            AXHelpers.performAction(menu, kAXCancelAction)
            return .error("Nothing to \(prefix.lowercased())")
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
