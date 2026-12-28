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
            let kind = await router.route(operation: "track.get_stack_kind", params: ["index": String(index)])
            guard kind.isSuccess else { return error(kind.message) }
            guard kind.message.contains("\"folder\"") else {
                return error("Track \(index) is a summing stack, so nothing was changed. Flattening it can cost its channel strip and plug-ins; do it in Logic if you mean to.")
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
        // Remembered colors belong to one project.
        if await cache.hasAssignedColors { await noteProject(router: router, cache: cache) }
        return .success(await cache.updateTracks(tracks))
    }

    /// Logic has no command that moves a track into or out of a stack, so this
    /// flattens the folder stack and stacks the new set of tracks again. It works
    /// in Logic's track numbers, which stay put while stacks open and close.
    /// Summing stacks are refused: flattening one can cost its channel strip and plug-ins.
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
            return error("Track \(nested) is a stack, and a stack cannot go inside another one. To move tracks from it, open it in Logic, read logic://tracks for their indices, and try again.")
        }
        let addNumbers = adding.compactMap { before[$0].number }
        let removeNumbers = removing.compactMap { before[$0].number }

        // Settle this first, while the stacks are as the user left them.
        let kind = await router.route(operation: "track.get_stack_kind", params: ["index": String(stack)])
        guard kind.isSuccess else { return error(kind.message) }
        guard kind.message.contains("\"folder\"") else {
            return error("Stack \(stack) is a summing stack, so nothing was changed. Rebuilding it can cost its channel strip and plug-ins; drag its tracks in or out in Logic.")
        }

        let read = await router.route(operation: "track.read_closed")
        guard read.isSuccess else { return error(read.message) }
        guard let tracks = try? JSONDecoder().decode([TrackState].self, from: Data(read.message.utf8)) else {
            return error("Could not read the track list")
        }
        guard let closedRow = tracks.firstIndex(where: { $0.number == stackNumber }) else {
            return error("Could not find stack \(stack) with the stacks closed. Nothing was changed.")
        }
        // A closed stack's tracks are the numbers it skips. Those of the last stack show only while it
        // is open, so they are counted again once it is flat.
        let contents = SessionOrganizer.stackContents(tracks, lastNumber: before.compactMap(\.number).max() ?? 0)
        let isLast = closedRow == tracks.count - 1
        let members = contents[stackNumber]
        guard isLast || members != nil else {
            return error("Could not count the tracks in stack \(stack)")
        }
        func row(_ number: Int) -> String {
            before.firstIndex { $0.number == number }.map { "Track \($0) ('\(before[$0].name)')" } ?? "Track number \(number)"
        }
        if let outsider = removeNumbers.first(where: { members?.contains($0) != true }) {
            return error("\(row(outsider)) is not in stack \(stack). Open the stack in Logic and read logic://tracks for the indices of its tracks.")
        }
        if let taken = addNumbers.first(where: { number in contents.values.contains { $0.contains(number) } }) {
            return error("\(row(taken)) is already in a stack. Take it out with stack_remove first.")
        }
        func rebuilt(_ members: ClosedRange<Int>) -> [Int]? {
            SessionOrganizer.rebuildNumbers(
                stack: stackNumber, contents: members, adding: addNumbers, removing: removeNumbers
            )
        }
        if let members, rebuilt(members) == nil {
            return error("That would leave stack \(stack) empty. Use flatten_stack to remove the stack.")
        }
        // Opening the stacks again can leave other rows visible, for example with stacks inside stacks.
        let reopened: [TrackState]
        switch await refreshTracks(router: router, cache: cache) {
        case .success(let fresh): reopened = fresh
        case .failure(let message): return error("\(message) Nothing was changed.")
        }
        guard let stackRow = reopened.firstIndex(where: {
            $0.isStack && $0.number == stackNumber && $0.name == before[stack].name
        }) else {
            return error("Stack \(stack) ('\(before[stack].name)') is no longer where it was, so nothing was changed. Read logic://tracks and try again.")
        }
        let flattened = await router.route(operation: "track.flatten_stack", params: [
            "index": String(stackRow), "number": String(stackNumber), "name": before[stack].name,
        ])
        guard flattened.isSuccess else { return error(flattened.message) }
        let loose: [TrackState]
        switch await refreshTracks(router: router, cache: cache) {
        case .success(let fresh): loose = fresh
        case .failure(let message): return error("Flattened stack \(stack) but could not read the tracks again: \(message)")
        }
        // Flattening removed the stack's own track, so the last member's number is one lower now.
        let lastLoose = (loose.compactMap(\.number).max() ?? 0) + 1
        let finalMembers = isLast && lastLoose > stackNumber ? (stackNumber + 1)...lastLoose : members
        guard let newNumbers = finalMembers.flatMap(rebuilt) else {
            return error("Flattened stack \(stack) but could not count its tracks. They are loose, in their original order.")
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
