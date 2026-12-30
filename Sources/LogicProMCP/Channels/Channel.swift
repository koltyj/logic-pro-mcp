import Foundation

/// Result of a channel operation.
enum ChannelResult: Sendable {
    case success(String)
    /// Sent, but Logic cannot confirm the outcome.
    case unverified(String)
    /// The channel could not try, or Logic refused before anything changed. The router tries the next channel.
    case error(String)
    /// A final failure: the channel acted, or measured the answer. The router stops, because a
    /// second channel could undo the change or report a success it cannot read back.
    case terminal(String)

    /// True when the channel accepted the operation, even if Logic cannot confirm the outcome.
    var isSuccess: Bool {
        switch self {
        case .success, .unverified: true
        case .error, .terminal: false
        }
    }

    var message: String {
        switch self {
        case .success(let msg), .unverified(let msg), .error(let msg), .terminal(let msg): msg
        }
    }
}

/// Health status of a channel.
struct ChannelHealth: Sendable {
    let available: Bool
    let latencyMs: Double?
    let detail: String

    static func healthy(latencyMs: Double? = nil, detail: String = "OK") -> ChannelHealth {
        ChannelHealth(available: true, latencyMs: latencyMs, detail: detail)
    }

    static func unavailable(_ reason: String) -> ChannelHealth {
        ChannelHealth(available: false, latencyMs: nil, detail: reason)
    }
}

/// Identifies the communication channels available to the server.
enum ChannelID: String, Sendable, CaseIterable {
    case coreMIDI = "CoreMIDI"
    case accessibility = "Accessibility"
    case cgEvent = "CGEvent"
    case appleScript = "AppleScript"
    case osc = "OSC"

    /// Whether the channel acts on Logic's windows, menus or keyboard focus, which an open dialog blocks.
    var usesLogicUI: Bool {
        switch self {
        case .accessibility, .cgEvent, .appleScript: true
        case .coreMIDI, .osc: false
        }
    }
}

/// Protocol that all communication channels conform to.
/// Each channel wraps a native macOS control mechanism.
protocol Channel: Actor {
    /// Which channel this is.
    nonisolated var id: ChannelID { get }

    /// Initialize the channel (create MIDI ports, AX refs, etc.)
    func start() async throws

    /// Tear down the channel.
    func stop() async

    /// Execute a named operation with parameters. Returns the result.
    func execute(operation: String, params: [String: String]) async -> ChannelResult

    /// Check if this channel is currently functional.
    func healthCheck() async -> ChannelHealth
}
