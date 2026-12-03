import Foundation
import MCP

struct TrackDispatcher {
    static let tool = Tool(
        name: "logic_tracks",
        description: """
            Track actions in Logic Pro. \
            Commands: select, create_audio, create_instrument, create_drummer, \
            create_external_midi, delete, duplicate, rename, mute, solo, arm, \
            set_color, create_stack, flatten_stack, stack_add, stack_remove. \
            Params by command: \
            select -> { index: Int } or { name: String }; \
            rename -> { index: Int, name: String }; \
            mute/solo/arm -> { index: Int, enabled: Bool }; \
            set_color -> { indices: [Int], color: Int } (1-96: Logic's palette, 4 rows of 24, top-left is 1); \
            create_stack -> { indices: [Int], kind: "folder"|"summing", name?: String }; \
            flatten_stack -> { index: Int } (the stack's main track); \
            stack_add / stack_remove -> { stack: Int, indices: [Int] } (folder stacks); \
            set_color and create_stack accept { use_selection: true } instead of indices \
            to act on the tracks already selected in Logic; \
            create_* -> {} (creates at current position); \
            delete/duplicate -> { index: Int }. \
            To clean up a whole session in one call, use logic_organize.
            """,
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "command": .object([
                    "type": .string("string"),
                    "description": .string("Track command to execute"),
                ]),
                "params": .object([
                    "type": .string("object"),
                    "description": .string("Command-specific parameters"),
                ]),
            ]),
            "required": .array([.string("command")]),
        ])
    )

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
                // Find track by name in cache
                let tracks = await cache.getTracks()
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

        case "create_drummer":
            let result = await router.route(operation: "track.create_drummer")
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "create_external_midi":
            let result = await router.route(operation: "track.create_external_midi")
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "delete":
            if let index = params["index"]?.intValue {
                let result = await router.route(
                    operation: "track.select",
                    params: ["index": String(index)]
                )
                guard result.isSuccess else {
                    return CallTool.Result(content: [.text(result.message)], isError: true)
                }
            }
            let result = await router.route(operation: "track.delete")
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "duplicate":
            if let index = params["index"]?.intValue {
                let selectResult = await router.route(
                    operation: "track.select",
                    params: ["index": String(index)]
                )
                guard selectResult.isSuccess else {
                    return CallTool.Result(content: [.text(selectResult.message)], isError: true)
                }
            }
            let result = await router.route(operation: "track.duplicate")
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "rename":
            let index = params["index"]?.intValue ?? 0
            let name = params["name"]?.stringValue ?? ""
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
            let index = params["index"]?.intValue ?? 0
            let enabled = params["enabled"]?.boolValue ?? true
            let result = await router.route(
                operation: "track.set_mute",
                params: ["index": String(index), "muted": String(enabled)]
            )
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "solo":
            let index = params["index"]?.intValue ?? 0
            let enabled = params["enabled"]?.boolValue ?? true
            let result = await router.route(
                operation: "track.set_solo",
                params: ["index": String(index), "soloed": String(enabled)]
            )
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "arm":
            let index = params["index"]?.intValue ?? 0
            let enabled = params["enabled"]?.boolValue ?? true
            let result = await router.route(
                operation: "track.set_arm",
                params: ["index": String(index), "armed": String(enabled)]
            )
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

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
            let result = await router.route(
                operation: "track.set_color",
                params: targets.merging(["color": String(color)]) { $1 }
            )
            if result.isSuccess {
                await recordColor(color, rows: coloredRows(result.message), router: router, cache: cache)
            }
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
            let kind = await router.route(operation: "track.get_stack_kind", params: ["index": String(index)])
            guard kind.isSuccess else { return error(kind.message) }
            guard kind.message.contains("\"folder\"") else {
                return error("Track \(index) is a summing stack. Flattening it deletes its channel strip and plugins, so do it in Logic if you mean to.")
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
            return await changeStackMembers(
                stack: stack,
                adding: command == "stack_add" ? indices : [],
                removing: command == "stack_remove" ? indices : [],
                router: router,
                cache: cache
            )

        default:
            return CallTool.Result(
                content: [.text("Unknown track command: \(command). Available: select, create_audio, create_instrument, create_drummer, create_external_midi, delete, duplicate, rename, mute, solo, arm, set_color, create_stack, flatten_stack, stack_add, stack_remove")],
                isError: true
            )
        }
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

    /// Rows the channel reports it colored: `{"tracks":[0,1],...}`.
    static func coloredRows(_ message: String) -> [Int] {
        struct Colored: Decodable { let tracks: [Int] }
        return (try? JSONDecoder().decode(Colored.self, from: Data(message.utf8)))?.tracks ?? []
    }

    /// Record a color against the tracks now at `rows`. Re-reads Logic first,
    /// because a stack or rename since the last poll moves rows around.
    static func recordColor(_ color: Int, rows: [Int], router: ChannelRouter, cache: StateCache) async {
        guard !rows.isEmpty, case .success(let tracks) = await refreshTracks(router: router, cache: cache) else { return }
        for index in rows where tracks.indices.contains(index) {
            await cache.recordAssignedColor(color, forTrackNamed: tracks[index].name)
        }
    }

    /// Re-read the track list from Logic into the cache.
    @discardableResult
    static func refreshTracks(router: ChannelRouter, cache: StateCache) async -> Validation<[TrackState]> {
        let result = await router.route(operation: "track.get_tracks")
        guard result.isSuccess else { return .failure(result.message) }
        guard let tracks = try? JSONDecoder().decode([TrackState].self, from: Data(result.message.utf8)) else {
            return .failure("Could not read the track list")
        }
        await cache.updateTracks(tracks)
        return .success(await cache.getTracks())
    }

    /// Logic has no command that moves a track into or out of a stack, so this
    /// flattens the folder stack and stacks the new set of tracks again. It works
    /// in Logic's track numbers, which stay put while stacks open and close.
    /// Summing stacks are refused: flattening one deletes its channel strip and plugins.
    private static func changeStackMembers(
        stack: Int,
        adding: [Int],
        removing: [Int],
        router: ChannelRouter,
        cache: StateCache
    ) async -> CallTool.Result {
        let before: [TrackState]
        switch await refreshTracks(router: router, cache: cache) {
        case .success(let fresh): before = fresh
        case .failure(let message): return error(message)
        }
        guard before.indices.contains(stack), before[stack].isStack, let stackNumber = before[stack].number else {
            return error("Track \(stack) is not a track stack")
        }
        if let bad = (adding + removing).first(where: { !before.indices.contains($0) || $0 == stack || before[$0].number == nil }) {
            return error("Track \(bad) cannot be moved in or out of stack \(stack)")
        }
        if let nested = adding.first(where: { before[$0].isStack }) {
            return error("Track \(nested) is a stack itself")
        }
        let addNumbers = adding.compactMap { before[$0].number }
        let removeNumbers = removing.compactMap { before[$0].number }

        let closed = await router.route(operation: "track.close_stacks")
        guard closed.isSuccess else { return error(closed.message) }
        let tracks: [TrackState]
        switch await refreshTracks(router: router, cache: cache) {
        case .success(let fresh): tracks = fresh
        case .failure(let message): return error(message)
        }
        let contents = SessionOrganizer.stackContents(tracks)
        guard let stackRow = tracks.firstIndex(where: { $0.number == stackNumber }),
              let members = contents[stackNumber] else {
            return error("Could not count the tracks in stack \(stack)")
        }
        if let outsider = removeNumbers.first(where: { !members.contains($0) }) {
            return error("Track number \(outsider) is not in stack \(stack)")
        }
        if let taken = addNumbers.first(where: { number in contents.values.contains { $0.contains(number) } }) {
            return error("Track number \(taken) is already in a stack")
        }
        let kind = await router.route(operation: "track.get_stack_kind", params: ["index": String(stackRow)])
        guard kind.isSuccess else { return error(kind.message) }
        guard kind.message.contains("\"folder\"") else {
            return error("Stack \(stack) is a summing stack. Rebuilding it would delete its channel strip and plugins, so add or remove its tracks in Logic by dragging.")
        }
        guard let newNumbers = SessionOrganizer.rebuildNumbers(
            stack: stackNumber, contents: members, adding: addNumbers, removing: removeNumbers
        ) else {
            return error("That would leave stack \(stack) empty. Use flatten_stack to remove the stack.")
        }
        let flattened = await router.route(operation: "track.flatten_stack", params: ["index": String(stackRow)])
        guard flattened.isSuccess else { return error(flattened.message) }
        let loose: [TrackState]
        switch await refreshTracks(router: router, cache: cache) {
        case .success(let fresh): loose = fresh
        case .failure(let message): return error("Flattened stack \(stack) but could not read the tracks again: \(message)")
        }
        let rows = newNumbers.compactMap { number in loose.firstIndex { $0.number == number } }
        guard rows.count == newNumbers.count else {
            return error("Flattened stack \(stack) but could not find all of its tracks again. They are loose, in their original order.")
        }
        let created = await router.route(operation: "track.create_stack", params: [
            "indices": rows.map(String.init).joined(separator: ","),
            "kind": "folder",
            "name": before[stack].name,
        ])
        guard created.isSuccess else {
            return error("Flattened stack \(stack) but could not rebuild it (\(created.message)). Its tracks are now loose, in their original order.")
        }
        return CallTool.Result(content: [.text(created.message)], isError: false)
    }

    private static func error(_ message: String) -> CallTool.Result {
        CallTool.Result(content: [.text(message)], isError: true)
    }
}
