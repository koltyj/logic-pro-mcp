import Foundation
import MCP

struct TrackDispatcher {
    static func handle(
        command: String,
        params: [String: Value],
        router: ChannelRouter,
        cache: StateCache
    ) async -> CallTool.Result {
        switch command {
        case "select":
            if let index = params["index"]?.intValue {
                let result = await router.route(
                    operation: "track.select",
                    params: ["index": String(index)]
                )
                return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)
            }
            if let name = params["name"]?.stringValue {
                let tracks: [TrackState]
                switch await refreshTracks(router: router, cache: cache) {
                case .success(let fresh): tracks = fresh
                case .failure(let message): return error(message)
                }
                if let track = tracks.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) {
                    let result = await router.route(
                        operation: "track.select",
                        params: ["index": String(track.id)]
                    )
                    return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)
                }
                return CallTool.Result(content: [.text("No track found matching '\(name)'")], isError: true)
            }
            return CallTool.Result(content: [.text("select requires 'index' or 'name' param")], isError: true)

        case "create_audio":
            let result = await router.route(operation: "track.create_audio")
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "create_instrument":
            let result = await router.route(operation: "track.create_instrument")
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "create_external_midi":
            let result = await router.route(operation: "track.create_external_midi")
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "create_drummer":
            let result = await router.route(operation: "track.create_drummer")
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "delete", "duplicate":
            switch trackIndex(params) {
            case .failure(let message): return error(message)
            case .success(let index):
                let result = await router.route(operation: "track." + command, params: ["index": String(index)])
                return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)
            }

        case "rename":
            let index: Int
            let name: String
            switch trackIndex(params) {
            case .success(let value): index = value
            case .failure(let message): return error(message)
            }
            switch InputValidation.string(params, keys: ["name"], maxLength: 255, label: "name") {
            case .success(let value): name = value
            case .failure(let message): return error(message)
            }
            // Colors are remembered by name, so only they need the old one.
            if await cache.hasAssignedColors { await refreshTracks(router: router, cache: cache) }
            let oldName = await cache.getTrack(at: index)?.name
            let result = await router.route(
                operation: "track.rename",
                params: ["index": String(index), "name": name]
            )
            if result.isSuccess {
                if let oldName { await cache.renameAssignedColor(from: oldName, to: name) }
                await cache.updateTrack(at: index) { $0.name = name }
            }
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "mute":
            return await setToggle("track.set_mute", key: "muted", params: params, router: router)

        case "solo":
            return await setToggle("track.set_solo", key: "soloed", params: params, router: router)

        case "input_monitoring":
            guard let index = params["index"]?.intValue, index >= 0,
                  let enabled = params["enabled"]?.boolValue else {
                return error("input_monitoring requires a nonnegative index and enabled boolean")
            }
            let result = await router.route(operation: "track.set_input_monitoring", params: ["index": String(index), "enabled": String(enabled)])
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "arm":
            return await setToggle("track.set_arm", key: "armed", params: params, router: router)

        case "set_color":
            let color: Int
            switch InputValidation.int(params, keys: ["color"], range: colorRange, label: "color") {
            case .success(let parsed): color = parsed
            case .failure(let message): return error(message)
            }
            let targets: [String: String]
            switch targetParams(params) {
            case .success(let parsed): targets = parsed
            case .failure(let message): return error(message)
            }
            let result = await setColor(color, on: targets, router: router, cache: cache)
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "create_stack":
            let kind = params["kind"]?.stringValue ?? "folder"
            guard ["folder", "summing"].contains(kind) else {
                return error("kind must be 'folder' or 'summing'")
            }
            var routed: [String: String]
            switch targetParams(params) {
            case .success(let parsed): routed = parsed
            case .failure(let message): return error(message)
            }
            routed["kind"] = kind
            if params["name"] != nil {
                switch InputValidation.string(params, keys: ["name"], maxLength: 255, label: "name") {
                case .success(let name): routed["name"] = name
                case .failure(let message): return error(message)
                }
            }
            let result = await router.route(operation: "track.create_stack", params: routed)
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "flatten_stack":
            let index: Int
            switch InputValidation.int(params, keys: ["index", "stack"], range: 0...999_999, label: "index") {
            case .success(let parsed): index = parsed
            case .failure(let message): return error(message)
            }
            let result = await router.route(operation: "track.flatten_stack", params: ["index": String(index)])
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "stack_add", "stack_remove":
            let stack: Int
            let indices: [Int]
            switch InputValidation.int(params, keys: ["stack"], range: 0...999_999, label: "stack") {
            case .success(let parsed): stack = parsed
            case .failure(let message): return error(message)
            }
            switch InputValidation.intList(params, keys: ["indices", "index"], range: 0...999_999, label: "indices") {
            case .success(let parsed): indices = parsed
            case .failure(let message): return error(message)
            }
            let result = await router.route(operation: "track.change_stack", params: [
                "index": String(stack), command == "stack_add" ? "adding" : "removing": indices.map(String.init).joined(separator: ","),
            ])
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        default:
            return CallTool.Result(
                content: [.text("Unknown track command: \(command). Available: select, create_audio, create_instrument, create_drummer, create_external_midi, input_monitoring, delete, duplicate, rename, mute, solo, arm, set_color, create_stack, flatten_stack, stack_add, stack_remove")],
                isError: true
            )
        }
    }

    private static func trackIndex(_ params: [String: Value]) -> Validation<Int> {
        InputValidation.int(params, keys: ["index"], range: 0...999_999, label: "index")
    }

    /// Mute, solo or arm one track. `enabled` defaults to true, but a value that isn't a
    /// boolean is refused, because reading "false" as true would do the opposite.
    private static func setToggle(
        _ operation: String, key: String, params: [String: Value], router: ChannelRouter
    ) async -> CallTool.Result {
        let index: Int
        switch trackIndex(params) {
        case .success(let value): index = value
        case .failure(let message): return error(message)
        }
        guard let enabled = params["enabled"].map(\.boolValue) ?? true else {
            return error("enabled must be true or false")
        }
        let result = await router.route(operation: operation, params: ["index": String(index), key: String(enabled)])
        return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)
    }

    /// Logic's track color palette: 4 rows of 24, numbered 1-96 left to right,
    /// top row first. The top row is the brightest.
    static let colorRange = 1...96

    /// Validate { indices } / { index } / { use_selection: true } into channel params.
    static func targetParams(_ params: [String: Value]) -> Validation<[String: String]> {
        if params["indices"] != nil || params["index"] != nil {
            switch InputValidation.intList(params, keys: ["indices", "index"], range: 0...999_999, label: "indices") {
            case .success(let indices): return .success(["indices": indices.map(String.init).joined(separator: ",")])
            case .failure(let message): return .failure(message)
            }
        }
        if params["use_selection"]?.boolValue == true {
            return .success(["use_selection": "true"])
        }
        return .failure("indices is required (or use_selection: true)")
    }

    /// Color tracks, and remember the color if Logic recorded the change. `keepWindows` leaves the
    /// palette open for the next color; `track.close_color_windows` closes it.
    static func setColor(
        _ color: Int, on targets: [String: String], keepWindows: Bool = false, router: ChannelRouter, cache: StateCache
    ) async -> ChannelResult {
        var params = targets
        params["color"] = String(color)
        if keepWindows { params["keep_windows"] = "true" }
        let result = await router.route(operation: "track.set_color", params: params)
        if result.isSuccess, let answer = colorResult(result.message), answer.changed == true {
            await recordColor(color, rows: answer.tracks, router: router, cache: cache)
        }
        return result
    }

    static func colorResult(_ message: String) -> TrackColorResult? {
        try? JSONDecoder().decode(TrackColorResult.self, from: Data(message.utf8))
    }

    /// Record a color against the tracks now at `rows`. Re-reads Logic first,
    /// because a stack or rename since the last poll moves rows around.
    static func recordColor(_ color: Int, rows: [Int], router: ChannelRouter, cache: StateCache) async {
        guard !rows.isEmpty, case .success(let tracks) = await refreshTracks(router: router, cache: cache) else { return }
        for index in rows where tracks.indices.contains(index) {
            await cache.recordAssignedColor(color, forTrackAt: index)
        }
        await noteProject(router: router, cache: cache)
    }

    private static func noteProject(router: ChannelRouter, cache: StateCache) async {
        let project = await router.route(operation: "project.get_identity")
        if project.isSuccess { await cache.noteProject(project.message) }
    }

    /// Re-read the track list from Logic into the cache.
    @discardableResult
    static func refreshTracks(router: ChannelRouter, cache: StateCache) async -> Validation<[TrackState]> {
        let result = await router.route(operation: "track.get_tracks")
        guard result.isSuccess else { return .failure(result.message) }
        guard let tracks = try? JSONDecoder().decode([TrackState].self, from: Data(result.message.utf8)) else {
            return .failure("Could not read the track list")
        }
        return .success(await remember(tracks, router: router, cache: cache))
    }

    /// Put a list read from Logic into the cache. Returns it with the remembered colors.
    static func remember(_ tracks: [TrackState], router: ChannelRouter, cache: StateCache) async -> [TrackState] {
        // Remembered colors belong to one project.
        if await cache.hasAssignedColors { await noteProject(router: router, cache: cache) }
        return await cache.updateTracks(tracks)
    }

    private static func error(_ message: String) -> CallTool.Result {
        CallTool.Result(content: [.text(message)], isError: true)
    }
}
