import Foundation

/// Thread-safe in-memory cache for Logic Pro project state.
/// Read by tools for instant response; written by live reads and the StatePoller.
actor StateCache {
    private(set) var transport = TransportState()
    private(set) var tracks: [TrackState] = []
    private(set) var project = ProjectInfo()
    /// Colors this server assigned. Logic does not expose track color to Accessibility, so this is
    /// the only color source for track reads. A stack and one of its tracks may share a name.
    private struct ColoredTrack: Hashable {
        let name: String
        let isStack: Bool
    }
    private var assignedColors: [ColoredTrack: Int] = [:]
    /// The project the colors belong to. Nil until it is known.
    private var projectIdentity: String?

    /// Timestamp of last tool call — drives adaptive poll intervals.
    private(set) var lastToolAccess: Date = .distantPast

    // MARK: - Read access (tools call these)

    func getTransport() -> TransportState { transport }
    func getTracks() -> [TrackState] { tracks }
    func getTrack(at index: Int) -> TrackState? {
        guard tracks.indices.contains(index) else { return nil }
        return tracks[index]
    }
    func getProject() -> ProjectInfo { project }

    // MARK: - Write access

    func updateTransport(_ state: TransportState) {
        transport = state
    }

    /// Forget colors when another project is in front.
    func noteProject(_ identity: String) {
        if let projectIdentity, projectIdentity != identity { assignedColors = [:] }
        projectIdentity = identity
    }

    /// Colors are remembered by track name, so a name shared by several tracks of one kind
    /// can't say which one was colored; those tracks report no color.
    @discardableResult
    func updateTracks(_ newTracks: [TrackState]) -> [TrackState] {
        let counts = Dictionary(newTracks.map { (Self.key($0), 1) }, uniquingKeysWith: +)
        // Once a name is shared, no one can say which track the saved color belonged to.
        for (key, count) in counts where count > 1 { assignedColors.removeValue(forKey: key) }
        tracks = newTracks.map { track in
            var track = track
            if counts[Self.key(track)] == 1 { track.color = track.color ?? assignedColors[Self.key(track)] }
            return track
        }
        return tracks
    }

    private static func key(_ track: TrackState) -> ColoredTrack {
        ColoredTrack(name: track.name, isStack: track.isStack)
    }

    /// Record a color for the stack with this name, or for the track when no stack has it.
    func recordAssignedColor(_ color: Int, forTrackNamed name: String) {
        guard let track = tracks.first(where: { $0.name == name && $0.isStack }) ?? tracks.first(where: { $0.name == name })
        else { return }
        recordAssignedColor(color, forTrackAt: track.id)
    }

    func recordAssignedColor(_ color: Int, forTrackAt index: Int) {
        guard tracks.indices.contains(index) else { return }
        let key = Self.key(tracks[index])
        guard tracks.filter({ Self.key($0) == key }).count == 1 else {
            assignedColors.removeValue(forKey: key)
            return
        }
        if assignedColors.isEmpty { projectIdentity = nil }
        assignedColors[key] = color
        tracks[index].color = color
    }

    /// Carry a recorded color over to a track's new name.
    func renameAssignedColor(from oldName: String, to newName: String) {
        guard oldName != newName else { return }
        for isStack in [true, false] {
            let old = ColoredTrack(name: oldName, isStack: isStack)
            let new = ColoredTrack(name: newName, isStack: isStack)
            guard let color = assignedColors.removeValue(forKey: old) else { continue }
            // Move the color only if exactly one track had the old name and none has the new one.
            let others = tracks.filter { Self.key($0) == old || Self.key($0) == new }.count
            if others == 1 { assignedColors[new] = color } else { assignedColors.removeValue(forKey: new) }
        }
    }

    func updateTrack(at index: Int, mutator: (inout TrackState) -> Void) {
        guard tracks.indices.contains(index) else { return }
        mutator(&tracks[index])
    }

    func updateProject(_ info: ProjectInfo) {
        project = info
    }

    // MARK: - Commands

    private var runningCommands = 0
    var isRunningCommand: Bool { runningCommands > 0 }

    /// Run a client's request. Background polling waits until it is done.
    func runningCommand<T: Sendable>(_ work: @Sendable () async throws -> T) async rethrows -> T {
        runningCommands += 1
        defer {
            runningCommands -= 1
            recordToolAccess()
        }
        return try await work()
    }

    /// Read the transport with `read` and store it. Returns the raw result.
    @discardableResult
    func refreshTransport(_ read: @Sendable () async -> ChannelResult) async -> ChannelResult {
        let result = await read()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if case .success(let json) = result,
           let state = try? decoder.decode(TransportState.self, from: Data(json.utf8)) {
            transport = state
        }
        return result
    }

    var hasAssignedColors: Bool { !assignedColors.isEmpty }

    // MARK: - Tool access tracking

    func recordToolAccess() {
        lastToolAccess = Date()
    }

    func timeSinceLastToolAccess() -> TimeInterval {
        Date().timeIntervalSince(lastToolAccess)
    }

    // MARK: - Bulk state for diagnostics

    struct CacheSnapshot: Sendable {
        let transportAge: TimeInterval
        let trackCount: Int
        let projectName: String
        let pollMode: String
    }

    func snapshot() -> CacheSnapshot {
        let idle = timeSinceLastToolAccess()
        let mode: String
        if idle < ServerConfig.lightIdleThreshold {
            mode = "active"
        } else if idle < ServerConfig.idleThreshold {
            mode = "light"
        } else {
            mode = "idle"
        }
        return CacheSnapshot(
            transportAge: Date().timeIntervalSince(transport.lastUpdated),
            trackCount: tracks.count,
            projectName: project.name,
            pollMode: mode
        )
    }
}
