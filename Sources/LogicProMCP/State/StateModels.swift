import Foundation

/// Transport state from Logic Pro.
struct TransportState: Sendable, Codable {
    var isPlaying: Bool = false
    var isRecording: Bool = false
    var isPaused: Bool = false
    var isCycleEnabled: Bool = false
    var isMetronomeEnabled: Bool = false
    var tempo: Double = 120.0
    /// Bar.Beat, then .Division and .Tick when Logic shows them. Nil when it shows no position.
    var position: String?
    var timePosition: String?
    var sampleRate: Int = 44100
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
    var isMuted: Bool = false
    var isSoloed: Bool = false
    var isArmed: Bool = false
    var isSelected: Bool = false
    var volume: Double = 0.0   // dB, 0 = unity
    var pan: Double = 0.0      // -1.0 (L) to 1.0 (R)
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
    var volume: Double = 0.0
    /// Logic's own readout of the fader, e.g. "-3.0 dB" or "-inf dB".
    var volumeDb: String?
    /// -1.0 (hard left) to 1.0 (hard right), the unit logic_mixer set_pan takes.
    var pan: Double = 0.0
    var sends: [SendState] = []
    var input: String?
    var output: String?
    var eqEnabled: Bool = false
    /// Nil when Logic hides the inserts or one of them could not be read.
    var plugins: [PluginSlotState]?
}

/// A send on a channel strip.
struct SendState: Sendable, Codable {
    var index: Int
    var destination: String
    var level: Double
    var isPreFader: Bool
}

/// A plugin slot.
struct PluginSlotState: Sendable, Codable {
    var index: Int
    var name: String
    var isBypassed: Bool
}

/// Region info.
struct RegionState: Sendable, Codable, Identifiable {
    let id: String
    var name: String
    var trackIndex: Int
    var startPosition: String   // Bar.Beat
    var endPosition: String
    var length: String
    var isSelected: Bool = false
    var isLooped: Bool = false
}

/// Marker info.
struct MarkerState: Sendable, Codable, Identifiable {
    let id: Int
    var name: String
    var position: String
}

/// Automation mode.
enum AutomationMode: String, Sendable, Codable {
    case off
    case read
    case touch
    case latch
    case write
}

/// Project-level info.
struct ProjectInfo: Sendable, Codable {
    var name: String = ""
    var sampleRate: Int = 44100
    var bitDepth: Int = 24
    /// Nil when Logic shows no tempo.
    var tempo: Double?
    var timeSignature: String = "4/4"
    /// Nil when the track list was not found.
    var trackCount: Int?
    var filePath: String?
    var lastUpdated: Date = .distantPast
}
