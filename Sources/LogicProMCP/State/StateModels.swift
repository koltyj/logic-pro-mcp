import Foundation

/// Transport state from Logic Pro.
struct TransportState: Sendable, Codable {
    // Nil when the Control Bar hides the control or Logic gave no usable value for it.
    var isPlaying: Bool?
    var isRecording: Bool?
    var isCycleEnabled: Bool?
    var isMetronomeEnabled: Bool?
    var tempo: Double?
    /// Bar.Beat, then .Division and .Tick when Logic shows them. Nil when it shows no position.
    var position: String?
    var timePosition: String?
    var lastUpdated: Date = .distantPast
}

/// Track types in Logic Pro.
enum TrackType: String, Sendable, Codable {
    case audio
    case softwareInstrument = "software_instrument"
    case drummer
    case externalMIDI = "external_midi"
    case aux
    case bus
    case master
    case unknown
}

/// A single track's state.
struct TrackState: Sendable, Codable, Identifiable {
    let id: Int          // 0-based index
    var name: String
    var type: TrackType
    // Nil when the header hides the control or Logic gave no usable value for it.
    var isMuted: Bool?
    var isSoloed: Bool?
    var isArmed: Bool?
    var isSelected: Bool?
    /// Logic's own readout of the header's fader, e.g. "-0.1 dB".
    var volumeDb: String?
    /// -1.0 (hard left) to 1.0 (hard right).
    var pan: Double?
    /// Palette position (1-96) this server last assigned. Logic does
    /// not expose track color to Accessibility, so nil means "not set by us".
    var color: Int?
    /// True for a track stack's main track (folder or summing).
    var isStack: Bool = false
    /// Logic's own track number. A closed stack hides its tracks, which shows
    /// up as a gap in these numbers right after the stack.
    var number: Int?
}

/// Mixer channel strip state (extends track with routing info).
struct ChannelStripState: Sendable, Codable {
    var trackIndex: Int
    /// Strip name as shown in the mixer ("Basic", "Aux 1", "Stereo Out"...).
    /// The mixer includes aux, output and master strips, so trackIndex is a
    /// position in the mixer, not an index into the track list.
    var name: String?
    /// 0.0-1.0 across the fader's travel, the unit logic_mixer set_volume takes.
    /// Nil, like the values below, when the strip has no such control or it could not be read.
    var volume: Double?
    /// Logic's own readout of the fader, e.g. "-3.0 dB" or "-inf dB".
    var volumeDb: String?
    /// -1.0 (hard left) to 1.0 (hard right), the unit logic_mixer set_pan takes.
    var pan: Double?
    var eqEnabled: Bool?
    /// Nil when Logic hides the inserts or one of them could not be read.
    var plugins: [PluginSlotState]?
}

/// A plugin slot.
struct PluginSlotState: Sendable, Codable {
    var index: Int
    var name: String
    var isBypassed: Bool
}

/// Marker info.
struct MarkerState: Sendable, Codable, Identifiable {
    let id: Int
    var name: String
    var position: String
}

/// Project-level info.
struct ProjectInfo: Sendable, Codable {
    var name: String = ""
    /// From the project file, so only when the project has no unsaved changes. Nil when unknown.
    var sampleRate: Int?
    /// Nil when Logic shows no tempo.
    var tempo: Double?
    /// Nil when the Control Bar hides it.
    var timeSignature: String?
    /// Nil when the track list was not found.
    var trackCount: Int?
    var filePath: String?
    var lastUpdated: Date = .distantPast
}
