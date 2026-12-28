import ApplicationServices
import Foundation

/// Extract typed values from AX elements.
/// These handle the various ways Logic Pro represents values in its AX tree.
enum AXValueExtractors {
    /// Extract a numeric value from a slider (volume fader, pan knob, etc.)
    /// Returns the AXValue as a Double, or nil if unavailable.
    static func extractSliderValue(_ element: AXUIElement) -> Double? {
        guard let value = AXHelpers.getValue(element) else { return nil }
        // AXSlider values can come as NSNumber or CFNumber
        if let number = value as? NSNumber {
            return number.doubleValue
        }
        // Try string-based value and parse
        if let str = value as? String, let parsed = Double(str) {
            return parsed
        }
        return nil
    }

    /// Extract a text value from a static text or text field element.
    /// Used for tempo display, position readout, track names, etc.
    static func extractTextValue(_ element: AXUIElement) -> String? {
        // Try kAXValueAttribute first (text fields, static text)
        if let value = AXHelpers.getValue(element) as? String {
            return value
        }
        // Fallback to kAXTitleAttribute
        return AXHelpers.getTitle(element)
    }

    static func toggleState(_ value: Any?) -> Bool? {
        switch value {
        case let number as NSNumber where number == 0 || number == 1: number.boolValue
        case let text as String where ["0", "false"].contains(text.lowercased()): false
        case let text as String where ["1", "true"].contains(text.lowercased()): true
        default: nil
        }
    }

    /// Extract a boolean state from a button or checkbox element.
    /// For toggle buttons (mute, solo, arm, cycle, metronome), the value
    /// indicates pressed/active state.
    static func extractButtonState(_ element: AXUIElement) -> Bool? {
        guard let value = AXHelpers.getValue(element) else { return nil }
        // Toggle buttons typically report 0/1 as NSNumber
        if let number = value as? NSNumber {
            return number.boolValue
        }
        // Some buttons use string "1"/"0"
        if let str = value as? String {
            return str == "1" || str.lowercased() == "true"
        }
        return nil
    }

    /// Extract checkbox state (a variant of button state, but checks kAXValueAttribute specifically).
    static func extractCheckboxState(_ element: AXUIElement) -> Bool? {
        toggleState(AXHelpers.getValue(element))
    }

    /// Extract the selected state of an element.
    static func extractSelectedState(_ element: AXUIElement) -> Bool? {
        guard let value: AnyObject = AXHelpers.getAttribute(element, kAXSelectedAttribute) else {
            return nil
        }
        if let number = value as? NSNumber {
            return number.boolValue
        }
        return nil
    }

    /// Read a track header and extract its basic state.
    static func extractTrackState(from header: AXUIElement, index: Int) -> TrackState {
        let name = extractTrackName(from: header)
        let muted = extractToggleState(from: header, label: AXLabels.mute) ?? false
        let soloed = extractToggleState(from: header, label: AXLabels.solo) ?? false
        let armed = extractToggleState(from: header, label: AXLabels.recordEnable)
            ?? extractToggleState(from: header, label: AXLabels.record)
            ?? false
        let selected = isTrackSelected(header)
        let trackType = inferTrackType(from: header)

        return TrackState(
            id: index,
            name: name,
            type: trackType,
            isMuted: muted,
            isSoloed: soloed,
            isArmed: armed,
            isSelected: selected,
            volume: 0.0,
            pan: 0.0,
            isStack: isStackHeader(header),
            number: trackNumber(fromHeaderDescription: AXHelpers.getDescription(header))
        )
    }

    /// Read transport bar elements and build a TransportState.
    static func extractTransportState(from transport: AXUIElement) -> TransportState {
        var state = TransportState()

        var resolvedPlay = false
        var resolvedRecord = false
        var resolvedCycle = false
        var resolvedMetronome = false

        let checkboxes = AXHelpers.findAllDescendants(of: transport, role: kAXCheckBoxRole, maxDepth: AXLogicProElements.transportSearchDepth)
        for checkbox in checkboxes {
            let desc = AXHelpers.getDescription(checkbox) ?? AXHelpers.getTitle(checkbox) ?? ""
            let pressed = extractCheckboxState(checkbox) ?? extractButtonState(checkbox) ?? false
            let descLower = desc.lowercased()

            if !resolvedPlay && (AXLabels.play.matches(desc) || AXHelpers.getIdentifier(checkbox) == "controlBar/playButton") {
                state.isPlaying = pressed
                resolvedPlay = true
            } else if !resolvedRecord && (AXLabels.record.matches(desc) || AXHelpers.getIdentifier(checkbox) == "controlBar/recordButton") {
                state.isRecording = pressed
                resolvedRecord = true
            } else if !resolvedCycle && (AXLabels.cycle.matches(desc) || AXHelpers.getIdentifier(checkbox) == "controlBar/cycleButton") {
                state.isCycleEnabled = pressed
                resolvedCycle = true
            } else if !resolvedMetronome && (AXLabels.metronome.matches(desc) || descLower.contains("metronome") || descLower.contains("click")) {
                state.isMetronomeEnabled = pressed
                resolvedMetronome = true
            }
        }

        // Legacy fallback: resolve only controls absent from the Logic Pro 12 checkbox tree.
        let buttons = AXHelpers.findAllDescendants(of: transport, role: kAXButtonRole, maxDepth: AXLogicProElements.transportSearchDepth)
        for button in buttons {
            let desc = AXHelpers.getDescription(button) ?? AXHelpers.getTitle(button) ?? ""
            let pressed = extractButtonState(button) ?? false
            let descLower = desc.lowercased()

            if !resolvedPlay && descLower.contains("play") {
                state.isPlaying = pressed
                resolvedPlay = true
            } else if !resolvedRecord && descLower.contains("record") && !descLower.contains("arm") {
                state.isRecording = pressed
                resolvedRecord = true
            } else if !resolvedCycle && (descLower.contains("cycle") || descLower.contains("loop")) {
                state.isCycleEnabled = pressed
                resolvedCycle = true
            } else if !resolvedMetronome && (AXLabels.metronome.matches(desc) || descLower.contains("metronome") || descLower.contains("click")) {
                state.isMetronomeEnabled = pressed
                resolvedMetronome = true
            }
        }

        let sliders = AXHelpers.findAllDescendants(of: transport, role: kAXSliderRole, maxDepth: AXLogicProElements.transportSearchDepth)
        var resolvedTempo = false
        var resolvedPosition = false
        var bar: Int?
        var beat: Int?
        var division: Int?
        var tick: Int?
        for slider in sliders {
            guard let value = extractSliderValue(slider) else { continue }
            switch AXLogicProElements.label(of: slider).lowercased() {
            case let label where AXLabels.tempo.matches(label):
                state.tempo = value
                resolvedTempo = true
            case "bar": bar = Int(value)
            case "beat": beat = Int(value)
            case "division": division = Int(value)
            case "tick": tick = Int(value)
            default: break
            }
        }
        // Logic Pro 13's compact display may expose only bar and beat.
        if let position = Playhead.text(bar: bar, beat: beat, division: division, tick: tick) {
            state.position = position
            resolvedPosition = true
        }

        // Legacy fallback: text-based tempo and position.
        let texts = AXHelpers.findAllDescendants(of: transport, role: kAXStaticTextRole, maxDepth: AXLogicProElements.transportSearchDepth)
        for text in texts {
            guard let value = extractTextValue(text) else { continue }
            let desc = AXHelpers.getDescription(text) ?? ""
            let descLower = desc.lowercased()

            if !resolvedTempo, descLower.contains("tempo") || descLower.contains("bpm") {
                if let tempo = Double(value.replacingOccurrences(of: " BPM", with: "")) {
                    state.tempo = tempo
                    resolvedTempo = true
                }
            } else if !resolvedPosition, value.filter({ $0 == "." }).count >= 2 {
                state.position = value
                resolvedPosition = true
            } else if value.contains(":") {
                // Time format HH:MM:SS
                state.timePosition = value
            }
        }

        state.lastUpdated = Date()
        return state
    }

    // MARK: - Private helpers

    static func isTrackSelected(_ header: AXUIElement) -> Bool {
        extractHasFocus(from: header) ?? extractSelectedState(header) ?? false
    }

    /// Whether a row is part of the selection. AXSelected covers multi-track
    /// selection; headers without it only mark the focused track with "Has Focus".
    static func isRowSelected(_ header: AXUIElement) -> Bool {
        rowSelection(header) ?? false
    }

    /// Nil when Logic did not say whether the row is selected.
    static func rowSelection(_ header: AXUIElement) -> Bool? {
        extractSelectedState(header) ?? extractHasFocus(from: header)
    }

    static func extractTrackName(from header: AXUIElement) -> String {
        readableTrackName(from: header) ?? "Untitled"
    }

    /// Nil when Logic did not give the track's name.
    static func readableTrackName(from header: AXUIElement) -> String? {
        if let field = AXHelpers.findDescendant(of: header, role: kAXTextFieldRole, maxDepth: 3) {
            if let description = AXHelpers.getDescription(field), !description.isEmpty {
                return description
            }
            if let name = extractTextValue(field), !name.isEmpty, name != "0" {
                return name
            }
        }
        // Legacy fallback: static text.
        if let text = AXHelpers.findDescendant(of: header, role: kAXStaticTextRole, maxDepth: 3),
           let name = extractTextValue(text), !name.isEmpty {
            return name
        }
        if let description = AXHelpers.getDescription(header),
           let start = description.firstIndex(of: "\"") ?? description.firstIndex(of: "\u{201C}"),
           let end = description.lastIndex(of: "\"") ?? description.lastIndex(of: "\u{201D}"),
           start < end {
            return String(description[description.index(after: start)..<end])
        }
        return AXHelpers.getTitle(header)
    }

    private static func extractToggleState(from header: AXUIElement, label: AXLabel) -> Bool? {
        if let checkbox = AXHelpers.findDescendant(
            of: header, role: kAXCheckBoxRole, description: label, maxDepth: 4
        ) {
            return extractCheckboxState(checkbox) ?? extractButtonState(checkbox)
        }
        let buttons = AXHelpers.findAllDescendants(of: header, role: kAXButtonRole, maxDepth: 4)
        for button in buttons {
            let desc = AXHelpers.getDescription(button) ?? AXHelpers.getTitle(button) ?? ""
            if label.isContained(in: desc) {
                return extractButtonState(button)
            }
        }
        return nil
    }

    private static func extractHasFocus(from header: AXUIElement) -> Bool? {
        guard let focus = AXHelpers.findDescendant(
            of: header, role: kAXRadioButtonRole, description: AXLabels.hasFocus, maxDepth: 4
        ) else {
            return nil
        }
        return extractSelectedState(focus) ?? extractButtonState(focus)
    }

    private static func inferTrackType(from header: AXUIElement) -> TrackType {
        // Attempt to infer type from icon description or element identifiers
        let desc = AXHelpers.getDescription(header)?.lowercased() ?? ""
        let title = AXHelpers.getTitle(header)?.lowercased() ?? ""
        let combined = desc + " " + title

        if combined.contains("audio") { return .audio }
        if combined.contains("instrument") || combined.contains("software") { return .softwareInstrument }
        if combined.contains("drummer") { return .drummer }
        if combined.contains("external") || combined.contains("midi") { return .externalMIDI }
        if combined.contains("aux") { return .aux }
        if combined.contains("bus") { return .bus }
        if combined.contains("master") || combined.contains("stereo out") { return .master }
        return .unknown
    }

    /// A track stack's main track carries the stack's disclosure arrow.
    static func isStackHeader(_ header: AXUIElement) -> Bool {
        stackArrow(header) != nil
    }

    /// Whether a row is a track stack, or nil when its controls could not all be read.
    static func stackState(_ header: AXUIElement) -> Bool? {
        let children: Reading<[AXUIElement]> = AXHelpers.read(header, kAXChildrenAttribute)
        guard case .value(let controls) = children else { return nil }
        for control in controls {
            let role: Reading<String> = AXHelpers.read(control, kAXRoleAttribute)
            guard case .value(let role) = role else { return nil }
            if role == kAXDisclosureTriangleRole { return true }
        }
        return false
    }

    /// Logic labels each track header "Track 19 “Reverb”".
    static func trackNumber(fromHeaderDescription description: String?) -> Int? {
        guard let description, description.hasPrefix("Track ") else { return nil }
        return Int(description.dropFirst(6).prefix { $0.isNumber })
    }

    /// Open (1) or closed (0) state of a stack's disclosure arrow; nil for other tracks.
    static func stackArrow(_ header: AXUIElement) -> AXUIElement? {
        AXHelpers.findChild(of: header, role: kAXDisclosureTriangleRole)
    }
}
