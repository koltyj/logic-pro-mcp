import Foundation

/// Routes tool operations to the appropriate channel with fallback chains.
///
/// Each tool operation has a primary channel and optional fallbacks.
/// If the primary channel fails or is unavailable, the router tries
/// each fallback in order.
actor ChannelRouter {
    private let dialogBlocker: (@Sendable () -> String?)?

    init(dialogBlocker: (@Sendable () -> String?)? = nil) {
        self.dialogBlocker = dialogBlocker
    }

    private var channels: [ChannelID: any Channel] = [:]

    /// Static routing table: operation → ordered list of channels to try.
    /// Operations are prefixed by category (e.g., "transport.play", "track.mute").
    private static let routingTable: [String: [ChannelID]] = [
        // Transport — MMC via CoreMIDI, fallback to keyboard, then AppleScript
        "transport.play":             [.accessibility, .cgEvent],
        "transport.stop":             [.accessibility, .cgEvent],
        "transport.record":           [.accessibility, .cgEvent],
        "transport.pause":            [.cgEvent, .coreMIDI],
        "transport.rewind":           [.cgEvent, .coreMIDI],
        "transport.fast_forward":     [.cgEvent, .coreMIDI],
        "transport.toggle_count_in": [.accessibility],
        "transport.toggle_cycle":     [.accessibility, .cgEvent],
        "transport.toggle_metronome": [.accessibility, .cgEvent],
        // Accessibility first: route() returns on the first non-error result,
        // and OSC can only ever answer .unverified, so listing OSC first meant
        // the channel that can read the tempo back never ran at all.
        "transport.set_tempo":        [.accessibility, .osc],
        "transport.get_state":        [.accessibility],
        "transport.goto_position":    [.accessibility, .cgEvent],

        // Track state reading
        "track.get_tracks":           [.accessibility],
        "track.get_selected":         [.accessibility],

        // Track mutation — AX click, fallback to keyboard
        "track.select":               [.accessibility],
        "track.create_audio":         [.accessibility],
        "track.create_instrument":    [.accessibility],
        "track.create_drummer":       [.cgEvent, .accessibility],
        "track.create_external_midi": [.accessibility],
        "track.delete":               [.accessibility],
        "track.rename":               [.accessibility],
        "track.set_mute":             [.accessibility],
        "track.set_solo":             [.accessibility],
        "track.set_input_monitoring": [.accessibility],
        "dialog.state":               [.accessibility],
        "dialog.respond":             [.accessibility],
        "track.set_arm":              [.accessibility],
        "track.duplicate":            [.accessibility],
        "track.set_color":            [.accessibility],
        "track.create_stack":         [.accessibility],
        "track.flatten_stack":        [.accessibility],
        "track.get_stack_kind":       [.accessibility],
        "track.close_stacks":         [.accessibility],

        // Mixer — OSC primary for continuous, AX fallback
        "mixer.get_state":            [.accessibility],
        "mixer.set_volume":           [.accessibility, .osc],
        "mixer.set_pan":              [.accessibility, .osc],
        "mixer.set_send":             [.osc, .accessibility],
        "mixer.set_output":           [.accessibility],
        "mixer.set_input":            [.accessibility],
        "mixer.get_channel_strip":    [.accessibility],
        "mixer.set_master_volume":    [.accessibility],
        "mixer.set_output_volume":    [.osc, .accessibility],
        "mixer.get_bus_routing":      [.accessibility],
        "mixer.toggle_eq":            [.accessibility],
        "mixer.reset_strip":          [.accessibility],

        // MIDI — CoreMIDI only
        "midi.send_note":             [.coreMIDI],
        "midi.send_chord":            [.coreMIDI],
        "midi.send_cc":               [.coreMIDI],
        "midi.send_program_change":   [.coreMIDI],
        "midi.send_pitch_bend":       [.coreMIDI],
        "midi.send_aftertouch":       [.coreMIDI],
        "midi.send_sysex":            [.coreMIDI],
        "midi.list_ports":            [.coreMIDI],
        "midi.create_virtual_port":   [.coreMIDI],

        // MMC
        "mmc.play":                   [.coreMIDI],
        "mmc.stop":                   [.coreMIDI],
        "mmc.record_strobe":          [.coreMIDI],
        "mmc.record_exit":            [.coreMIDI],
        "mmc.locate":                 [.coreMIDI],
        "mmc.pause":                  [.coreMIDI],

        // Navigation — keyboard primary, AX menu fallback
        "nav.goto_bar":               [.cgEvent, .accessibility],
        "nav.goto_marker":            [.cgEvent, .accessibility],
        "nav.create_marker":          [.accessibility],
        "nav.delete_marker":          [.cgEvent, .accessibility],
        "nav.rename_marker":          [.accessibility],
        "nav.get_markers":            [.accessibility],
        "nav.zoom_to_fit":            [.cgEvent],
        "nav.set_zoom_level":         [.cgEvent],

        // Editing — keyboard primary
        "edit.undo":                  [.accessibility],
        "edit.redo":                  [.accessibility],
        "edit.cut":                   [.cgEvent],
        "edit.copy":                  [.cgEvent],
        "edit.paste":                 [.cgEvent],
        "edit.delete":                [.cgEvent],
        "edit.select_all":            [.cgEvent],
        "edit.split":                 [.cgEvent],
        "edit.join":                  [.cgEvent, .accessibility],
        "edit.quantize":              [.cgEvent, .accessibility],
        "edit.bounce_in_place":       [.cgEvent, .accessibility],
        "edit.normalize":             [.cgEvent, .accessibility],

        // Project — AppleScript for lifecycle, keyboard for save/bounce
        "project.new":                [.appleScript],
        "project.open":               [.accessibility],
        "project.save":               [.accessibility],
        "project.save_as":            [.appleScript],
        "project.close":              [.accessibility],
        "project.get_info":           [.accessibility],
        "project.bounce":             [.cgEvent],
        "project.bounce_export":      [.accessibility],
        "project.is_running":         [],  // No channel needed — pure process check

        // Views — keyboard toggle
        "view.toggle_mixer":          [.accessibility, .cgEvent],
        "view.toggle_piano_roll":     [.accessibility, .cgEvent],
        "view.toggle_score_editor":   [.cgEvent, .accessibility],
        "view.toggle_step_editor":    [.cgEvent, .accessibility],
        "view.toggle_library":        [.accessibility, .cgEvent],
        "view.toggle_inspector":      [.accessibility, .cgEvent],

        // Regions
        "region.get_regions":         [.accessibility],
        "region.select":              [.accessibility],
        "region.loop":                [.accessibility, .cgEvent],
        "region.set_name":            [.accessibility],
        "region.move":                [.accessibility],
        "region.resize":              [.accessibility],

        // Plugins
        "plugin.list":                [.accessibility],
        "plugin.insert":              [.accessibility],
        "plugin.bypass":              [.accessibility],
        "plugin.remove":              [.accessibility],

        // Automation
        "automation.get_mode":        [.accessibility],
        "automation.set_mode":        [.accessibility, .cgEvent],
        "automation.toggle_view":     [.cgEvent, .accessibility],
        "automation.get_parameter":   [.accessibility],

        // System — no channel needed
        "system.health":              [],
        "system.cache_state":         [],
        "system.refresh":             [],
        "system.permissions":         [],
    ]

    // MARK: - Lifecycle

    func register(_ channel: any Channel) {
        channels[channel.id] = channel
    }

    func startAll() async {
        for (id, channel) in channels {
            do {
                try await channel.start()
                Log.info("Channel \(id.rawValue) started", subsystem: "router")
            } catch {
                Log.warn("Channel \(id.rawValue) failed to start: \(error)", subsystem: "router")
            }
        }
    }

    func stopAll() async {
        for (_, channel) in channels {
            await channel.stop()
        }
    }

    // MARK: - Routing

    /// Route an operation through its fallback chain.
    /// Returns the result from the first channel that succeeds.
    /// The fallback chain for an operation, or an empty array if unrouted.
    /// Exposed so tests can pin an operation's channel order without standing
    /// up the channels themselves.
    static func channelChain(for operation: String) -> [ChannelID] {
        routingTable[operation] ?? []
    }

    func route(operation: String, params: [String: String] = [:]) async -> ChannelResult {
        guard let chain = Self.routingTable[operation] else {
            return .error("Unknown operation: \(operation)")
        }

        // Operations with empty chain don't need a channel
        if chain.isEmpty {
            return .success("No channel required for \(operation)")
        }

        let needsWindow = operation == "nav.get_markers" || !operation.contains(".get_")
        if needsWindow, !operation.hasPrefix("dialog."), operation != "plugin.list",
           operation != "midi.list_ports", operation != "project.bounce_export",
           let reason = dialogBlocker?() { return .error(reason) }

        var errors: [String] = []

        for channelID in chain {
            guard let channel = channels[channelID] else {
                Log.debug("Channel \(channelID.rawValue) not registered, skipping", subsystem: "router")
                continue
            }

            if operation != "project.open" {
                let health = await channel.healthCheck()
                if !health.available {
                    Log.debug("Channel \(channelID.rawValue) unhealthy: \(health.detail), trying next", subsystem: "router")
                    errors.append("\(channelID.rawValue): \(health.detail)")
                    continue
                }
            }

            let result = await channel.execute(operation: operation, params: params)
            switch result {
            case .success:
                Log.debug("\(operation) succeeded via \(channelID.rawValue)", subsystem: "router")
                return result
            case .unverified:
                Log.debug("\(operation) was sent via \(channelID.rawValue) without Logic readback", subsystem: "router")
                return result
            case .error(let msg):
                Log.debug("\(operation) failed via \(channelID.rawValue): \(msg), trying next", subsystem: "router")
                errors.append("\(channelID.rawValue): \(msg)")
            case .terminal(let msg):
                // The channel knows the answer. Every channel below it is a
                // weaker way to do the same thing — for set_tempo, one that
                // cannot read the tempo back at all — so falling through
                // would replace a known failure with an unverifiable claim
                // of success.
                Log.debug("\(operation) answered conclusively by \(channelID.rawValue): \(msg), not trying others", subsystem: "router")
                return result
            }
        }

        let detail = errors.isEmpty ? "No channels available" : errors.joined(separator: " | ")
        return .error("All channels exhausted for \(operation). \(detail)")
    }

    /// Get health status for all registered channels.
    func healthReport() async -> [ChannelID: ChannelHealth] {
        var report: [ChannelID: ChannelHealth] = [:]
        for (id, channel) in channels {
            report[id] = await channel.healthCheck()
        }
        return report
    }
}
