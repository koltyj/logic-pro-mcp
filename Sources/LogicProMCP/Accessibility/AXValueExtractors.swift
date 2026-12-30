import ApplicationServices
import Foundation

/// Extract typed values from AX elements.
/// These handle the various ways Logic Pro represents values in its AX tree.
enum AXValueExtractors {
    /// Extract a numeric value from a slider (volume fader, pan knob, etc.)
    /// Returns the AXValue as a Double, or nil if unavailable.
    static func extractSliderValue(_ element: AXUIElement) -> Double? {
        number(AXHelpers.getValue(element))
    }

    static func number(_ value: AnyObject?) -> Double? {
        (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init)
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

    /// How deep a track header's controls go.
    static let headerDepth = 4

    /// Nil when the row could not be read well enough to say which track it is.
    static func extractTrackState(from header: AXSnapshot, index: Int) -> TrackState? {
        guard let name = trackName(in: header), let isStack = stackState(header) else { return nil }
        let controls = header.descendants
        func isOn(_ label: AXLabel) -> Bool? {
            let control = controls.first { $0.role == kAXCheckBoxRole && label.matches($0.description) }
                ?? controls.first { $0.role == kAXButtonRole && label.isContained(in: $0.label) }
            // -1 means another track's solo silences this one; its own button is off.
            return (control?.value as? NSNumber) == -1 ? false : control.flatMap { toggleState($0.value) }
        }
        let sliders = controls.filter { $0.role == kAXSliderRole }
        let volume = sliders.first { AXLabels.volume.matches($0.description) }
        // The header's pan knob has no description, and runs 0-127 with 64 in the middle (Logic 13).
        let pan = sliders.first { AXLabels.pan.isSuffix(of: $0.valueDescription) }
        return TrackState(
            id: index,
            name: name,
            type: inferTrackType(from: header),
            isMuted: isOn(AXLabels.mute),
            isSoloed: isOn(AXLabels.solo),
            isArmed: isOn(AXLabels.recordEnable) ?? isOn(AXLabels.record),
            isSelected: focus(in: header) ?? header.isSelected ?? false,
            volumeDb: volume.flatMap { MixerScale.decibels(from: $0.valueDescription) }.map(MixerScale.formatDecibels),
            pan: pan.flatMap { number($0.value) }.map { MixerScale.normalizedPan(position: $0 - 64) },
            isStack: isStack,
            number: trackNumber(fromHeaderDescription: header.description)
        )
    }

    /// Read transport bar elements and build a TransportState.
    static func extractTransportState(from transport: AXSnapshot) -> TransportState {
        var state = TransportState()
        let controls = transport.descendants
        let boxes = controls.filter { $0.role == kAXCheckBoxRole }
        // Logic versions before 12 use plain buttons.
        let buttons = controls.filter { $0.role == kAXButtonRole }

        func isOn(_ label: AXLabel, identifier: String?, legacy: [String]) -> Bool? {
            let box = boxes.first {
                label.matches($0.label) || (identifier != nil && $0.identifier == identifier)
            }
            let control = box ?? buttons.first { button in
                let text = button.label?.lowercased() ?? ""
                return label.matches(text) || legacy.contains { text.contains($0) } && !text.contains("arm")
            }
            return control.flatMap { toggleState($0.value) }
        }
        state.isPlaying = isOn(AXLabels.play, identifier: "controlBar/playButton", legacy: ["play"]) ?? false
        state.isRecording = isOn(AXLabels.record, identifier: "controlBar/recordButton", legacy: ["record"]) ?? false
        state.isCycleEnabled = isOn(AXLabels.cycle, identifier: "controlBar/cycleButton", legacy: ["cycle", "loop"]) ?? false
        let metronome = boxes.first {
            let text = $0.label?.lowercased() ?? ""
            return AXLabels.metronome.matches(text) || text.contains("metronome") || text.contains("click")
        }
        state.isMetronomeEnabled = metronome.flatMap { toggleState($0.value) }
            ?? isOn(AXLabels.metronome, identifier: nil, legacy: ["metronome", "click"]) ?? false

        let sliders = controls.filter { $0.role == kAXSliderRole }
        let tempo = sliders.first { AXLabels.tempo.matches($0.label) }.flatMap { number($0.value) }
        if let tempo { state.tempo = tempo }
        /// A slider that is there but gave no number is `failed`, not hidden.
        func axis(_ name: String) -> Reading<Int> {
            guard let slider = sliders.first(where: { $0.label?.lowercased() == name }) else { return .absent }
            return number(slider.value).flatMap { Int(exactly: $0.rounded(.down)) }.map(Reading.value) ?? .failed
        }
        let axes = Playhead.axes.map(axis)
        state.position = Playhead.text(axes)

        // Older Logic versions show tempo and position as text.
        let hasSliders = axes.contains { if case .absent = $0 { false } else { true } }
        var foundTempo = tempo != nil
        for text in controls where text.role == kAXStaticTextRole {
            guard let shown = text.value as? String ?? text.title else { continue }
            let name = text.description?.lowercased() ?? ""
            if !foundTempo, name.contains("tempo") || name.contains("bpm") {
                if let tempo = Double(shown.replacingOccurrences(of: " BPM", with: "")) {
                    state.tempo = tempo
                    foundTempo = true
                }
            } else if !hasSliders, state.position == nil, shown.filter({ $0 == "." }).count >= 2 {
                state.position = shown
            } else if shown.contains(":") {
                state.timePosition = shown
            }
        }
        state.lastUpdated = Date()
        return state
    }

    // MARK: - Private helpers

    /// Whether a row is part of the selection. AXSelected covers multi-track selection; headers
    /// without it only mark the focused track with "Has Focus". Nil when Logic did not say.
    static func rowSelection(_ header: AXUIElement) -> Bool? {
        extractSelectedState(header) ?? focus(in: AXSnapshot.read(header, depth: headerDepth))
    }

    static func rowSelection(_ row: AXSnapshot) -> Bool? { row.isSelected ?? focus(in: row) }

    private static func focus(in header: AXSnapshot) -> Bool? {
        header.descendants.first { $0.role == kAXRadioButtonRole && AXLabels.hasFocus.matches($0.description) }
            .flatMap { $0.isSelected ?? toggleState($0.value) }
    }

    /// Nil when Logic did not give the track's name.
    static func trackName(in header: AXSnapshot) -> String? {
        let controls = header.descendants
        if let field = controls.first(where: { $0.role == kAXTextFieldRole }) {
            if let description = field.description, !description.isEmpty { return description }
            if let name = field.value as? String ?? field.title, !name.isEmpty, name != "0" { return name }
        }
        // Older Logic versions use static text.
        if let text = controls.first(where: { $0.role == kAXStaticTextRole }),
           let name = text.value as? String ?? text.title, !name.isEmpty {
            return name
        }
        if let description = header.description,
           let start = description.firstIndex(of: "\"") ?? description.firstIndex(of: "\u{201C}"),
           let end = description.lastIndex(of: "\"") ?? description.lastIndex(of: "\u{201D}"),
           start < end {
            return String(description[description.index(after: start)..<end])
        }
        return header.title
    }

    private static func inferTrackType(from header: AXSnapshot) -> TrackType {
        let combined = [header.description, header.title].compactMap { $0?.lowercased() }.joined(separator: " ")
        if combined.contains("audio") { return .audio }
        if combined.contains("instrument") || combined.contains("software") { return .softwareInstrument }
        if combined.contains("drummer") { return .drummer }
        if combined.contains("external") || combined.contains("midi") { return .externalMIDI }
        if combined.contains("aux") { return .aux }
        if combined.contains("bus") { return .bus }
        if combined.contains("master") || combined.contains("stereo out") { return .master }
        return .unknown
    }

    /// Whether a row is a track stack, whose main track carries a disclosure arrow. Nil when its
    /// controls could not all be read.
    static func stackState(_ header: AXSnapshot) -> Bool? {
        if header.children.contains(where: { $0.role == kAXDisclosureTriangleRole }) { return true }
        return !header.children.isEmpty && header.children.allSatisfy { $0.role != nil } ? false : nil
    }

    /// Whether a stack is open, from its arrow. Absent for a track that is not a stack.
    static func stackIsOpen(_ header: AXSnapshot) -> Reading<Bool> {
        guard let arrow = header.children.first(where: { $0.role == kAXDisclosureTriangleRole }) else { return .absent }
        return (arrow.value as? NSNumber).map { .value($0.intValue == 1) } ?? .failed
    }

    /// Logic labels each track header "Track 19 “Reverb”".
    static func trackNumber(fromHeaderDescription description: String?) -> Int? {
        guard let description, description.hasPrefix("Track ") else { return nil }
        return Int(description.dropFirst(6).prefix { $0.isNumber })
    }
}
