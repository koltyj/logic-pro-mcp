import Foundation
import MCP

/// Handles MCP resource read requests for logic:// URIs.
struct ResourceHandlers {

    /// Handle a ReadResource request by URI.
    static func read(
        uri: String,
        cache: StateCache,
        router: ChannelRouter
    ) async throws -> ReadResource.Result {
        await cache.recordToolAccess()

        // Handle parameterized URIs like logic://tracks/{index}
        if uri.hasPrefix("logic://tracks/") {
            let indexStr = String(uri.dropFirst("logic://tracks/".count))
            if let index = Int(indexStr) {
                return try await readTracks(cache: cache, router: router, uri: uri, index: index)
            }
        }

        switch uri {
        case "logic://transport/state":
            return try await readTransportState(cache: cache, router: router, uri: uri)

        case "logic://tracks":
            return try await readTracks(cache: cache, router: router, uri: uri)

        case "logic://mixer":
            return try await readMixer(router: router, uri: uri)

        case "logic://project/info":
            return try await readProjectInfo(cache: cache, router: router, uri: uri)

        case "logic://midi/ports":
            return try await readMIDIPorts(router: router, uri: uri)

        case "logic://system/health":
            return try await readSystemHealth(cache: cache, router: router, uri: uri)

        default:
            throw MCPError.invalidParams("Unknown resource URI: \(uri)")
        }
    }

    // MARK: - Individual resource handlers

    private static func readTransportState(cache: StateCache, router: ChannelRouter, uri: String) async throws -> ReadResource.Result {
        let state = await cache.getTransport()
        let json: String
        if Date().timeIntervalSince(state.lastUpdated) > ServerConfig.transportFreshness {
            let result = await cache.refreshTransport { await router.route(operation: "transport.get_state") }
            guard case .success(let measured) = result else {
                throw MCPError.internalError("Transport has not been read from Logic: \(result.message)")
            }
            json = measured
        } else {
            json = encodeJSON(state)
        }
        return ReadResource.Result(
            contents: [.text(json, uri: uri, mimeType: "application/json")]
        )
    }

    private static func readTracks(cache: StateCache, router: ChannelRouter, uri: String, index: Int? = nil) async throws -> ReadResource.Result {
        switch await TrackDispatcher.refreshTracks(router: router, cache: cache) {
        case .failure(let reason):
            throw MCPError.internalError(reason)
        case .success(let tracks):
            if let index {
                guard tracks.indices.contains(index) else { throw MCPError.invalidParams("No track at index \(index)") }
                return .init(contents: [.text(encodeJSON(tracks[index]), uri: uri, mimeType: "application/json")])
            }
            return .init(contents: [.text(encodeJSON(tracks), uri: uri, mimeType: "application/json")])
        }
    }

    private static func readMixer(router: ChannelRouter, uri: String) async throws -> ReadResource.Result {
        let result = await router.route(operation: "mixer.get_state")
        guard case .success(let json) = result else { throw MCPError.internalError(result.message) }
        return .init(contents: [.text(json, uri: uri, mimeType: "application/json")])
    }

    private static func readProjectInfo(cache: StateCache, router: ChannelRouter, uri: String) async throws -> ReadResource.Result {
        let result = await router.route(operation: "project.get_info")
        guard case .success(let json) = result else { throw MCPError.internalError(result.message) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let info = try? decoder.decode(ProjectInfo.self, from: Data(json.utf8)) { await cache.updateProject(info) }
        return .init(contents: [.text(json, uri: uri, mimeType: "application/json")])
    }

    private static func readMIDIPorts(router: ChannelRouter, uri: String) async throws -> ReadResource.Result {
        let result = await router.route(operation: "midi.list_ports")
        guard case .success(let json) = result else {
            throw MCPError.internalError("Could not list MIDI ports: \(result.message)")
        }
        return ReadResource.Result(
            contents: [.text(json, uri: uri, mimeType: "application/json")]
        )
    }

    private static func readSystemHealth(
        cache: StateCache,
        router: ChannelRouter,
        uri: String
    ) async throws -> ReadResource.Result {
        let report = await router.healthReport()
        var channels: [[String: String]] = []
        for (id, health) in report.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            channels.append([
                "channel": id.rawValue,
                "available": String(health.available),
                "latency_ms": health.latencyMs.map { String(format: "%.1f", $0) } ?? "N/A",
                "detail": health.detail,
            ])
        }
        let snap = await cache.snapshot()
        let permissions = PermissionChecker.check()
        let channelsJSON = encodeJSON(channels)
        let json = """
            {
              "logic_pro_running": \(ProcessUtils.isLogicProRunning),
              "channels": \(channelsJSON),
              "cache": {
                "poll_mode": "\(snap.pollMode)",
                "transport_age_sec": \(String(format: "%.1f", snap.transportAge)),
                "track_count": \(snap.trackCount),
                "project": "\(snap.projectName)"
              },
              "permissions": {
                "accessibility": \(permissions.accessibility),
                "automation": \(permissions.automationLogicPro),
                "automation_detail": "\(permissions.automation.describedStatus)"
              }
            }
            """
        return ReadResource.Result(
            contents: [.text(json, uri: uri, mimeType: "application/json")]
        )
    }
}
