import Foundation

/// Thread-safe in-memory cache for Logic Pro project state.
/// Read by tools for instant response; written by live reads and the StatePoller.
actor StateCache {
    private(set) var transport = TransportState()
    private(set) var tracks: [TrackState] = []
    private(set) var channelStrips: [ChannelStripState] = []
    private(set) var regions: [RegionState] = []
    private(set) var markers: [MarkerState] = []
    private(set) var project = ProjectInfo()
    private(set) var automationMode = AutomationMode.off
    /// Colors this server assigned, by track name. Logic does not expose track
    /// color to Accessibility, so this is the only color source for track reads.
    private(set) var assignedColors: [String: Int] = [:]

    /// Timestamp of last tool call — drives adaptive poll intervals.
    private(set) var lastToolAccess: Date = .distantPast

    // MARK: - Read access (tools call these)

    func getTransport() -> TransportState { transport }
    func getTracks() -> [TrackState] { tracks }
    func getTrack(at index: Int) -> TrackState? {
        guard tracks.indices.contains(index) else { return nil }
        return tracks[index]
    }
    func getSelectedTrack() -> TrackState? {
        tracks.first(where: { $0.isSelected })
    }
    func getChannelStrips() -> [ChannelStripState] { channelStrips }
    func getChannelStrip(at index: Int) -> ChannelStripState? {
        channelStrips.first(where: { $0.trackIndex == index })
    }
    func getRegions() -> [RegionState] { regions }
    func getMarkers() -> [MarkerState] { markers }
    func getProject() -> ProjectInfo { project }
    func getAutomationMode() -> AutomationMode { automationMode }

    // MARK: - Write access

    func updateTransport(_ state: TransportState) {
        transport = state
    }

    /// Colors are remembered by track name, so a name shared by several tracks
    /// can't say which one was colored; those tracks report no color.
    @discardableResult
    func updateTracks(_ newTracks: [TrackState]) -> [TrackState] {
        let counts = Dictionary(newTracks.map { ($0.name, 1) }, uniquingKeysWith: +)
        // Once a name is shared, no one can say which track the saved color belonged to.
        for (name, count) in counts where count > 1 { assignedColors.removeValue(forKey: name) }
        tracks = newTracks.map { track in
            var track = track
            if counts[track.name] == 1 { track.color = track.color ?? assignedColors[track.name] }
            return track
        }
        return tracks
    }

    func recordAssignedColor(_ color: Int, forTrackNamed name: String) {
        guard tracks.filter({ $0.name == name }).count == 1 else {
            assignedColors.removeValue(forKey: name)
            return
        }
        assignedColors[name] = color
        tracks = tracks.map { track in
            var track = track
            if track.name == name { track.color = color }
            return track
        }
    }

    /// Carry a recorded color over to a track's new name.
    func renameAssignedColor(from oldName: String, to newName: String) {
        guard oldName != newName, let color = assignedColors.removeValue(forKey: oldName) else { return }
        let others = tracks.filter { $0.name == oldName || $0.name == newName }.count
        // Move the color only if exactly one track had the old name and none has the new one.
        if others == 1 { assignedColors[newName] = color } else { assignedColors.removeValue(forKey: newName) }
    }

    func updateTrack(at index: Int, mutator: (inout TrackState) -> Void) {
        guard tracks.indices.contains(index) else { return }
        mutator(&tracks[index])
    }

    func updateChannelStrips(_ strips: [ChannelStripState]) {
        channelStrips = strips
    }

    func updateRegions(_ newRegions: [RegionState]) {
        regions = newRegions
    }

    func updateMarkers(_ newMarkers: [MarkerState]) {
        markers = newMarkers
    }

    func updateProject(_ info: ProjectInfo) {
        project = info
    }

    func updateAutomationMode(_ mode: AutomationMode) {
        automationMode = mode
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
        let regionCount: Int
        let markerCount: Int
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
            regionCount: regions.count,
            markerCount: markers.count,
            projectName: project.name,
            pollMode: mode
        )
    }
}
