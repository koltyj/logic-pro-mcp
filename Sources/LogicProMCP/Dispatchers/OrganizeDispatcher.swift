import Foundation
import MCP

struct OrganizeDispatcher {
    static let tool = Tool(
        name: "logic_organize",
        description: """
            Clean up a whole Logic Pro session in one call: tidy track names, color every \
            track by instrument group, and gather each group into a track stack. Groups: \
            vocals, drums, bass, guitars, keys, orchestral, synths, fx, other. \
            Params (all optional): \
            dry_run: Bool (default false; true returns the plan without touching Logic); \
            rename / color / stack: Bool (default true; turn a step off); \
            stack_kind: "folder"|"summing" (default "folder"); \
            names: { "<index>": "New Name" } (exact names for some tracks); \
            categories: { "<index>": "<group>" } (fix a track's group); \
            colors: { "<group>": Int } (palette swatch per group). \
            Groups with one track are colored but not stacked. Run dry_run first on a \
            new session, then call again with the same params to apply.
            """,
        inputSchema: .object([
            "type": .string("object"),
            "properties": .object([
                "params": .object([
                    "type": .string("object"),
                    "description": .string("Optional organize settings"),
                ]),
            ]),
        ])
    )

    struct Options {
        var dryRun = false
        var rename = true
        var color = true
        var stack = true
        var summing = false
        var names: [Int: String] = [:]
        var categories: [Int: SessionOrganizer.Category] = [:]
        var colors: [SessionOrganizer.Category: Int] = [:]
    }

    static func parse(_ params: [String: Value]) -> Validation<Options> {
        var options = Options()
        for (key, path) in [("dry_run", \Options.dryRun), ("rename", \.rename), ("color", \.color), ("stack", \.stack)] {
            guard let value = params[key] else { continue }
            guard let flag = value.boolValue else { return .failure("\(key) must be true or false") }
            options[keyPath: path] = flag
        }
        if let kind = params["stack_kind"] {
            guard let text = kind.stringValue, ["folder", "summing"].contains(text) else {
                return .failure("stack_kind must be 'folder' or 'summing'")
            }
            options.summing = text == "summing"
        }
        if let names = params["names"] {
            guard let object = names.objectValue else { return .failure("names must be an object of index: name") }
            for (key, value) in object {
                guard let index = Int(key), index >= 0,
                      let name = value.stringValue, !name.isEmpty, name.count <= 255 else {
                    return .failure("names entries must be \"<track index>\": \"<name of 1-255 characters>\"")
                }
                options.names[index] = name
            }
        }
        if let categories = params["categories"] {
            guard let object = categories.objectValue else {
                return .failure("categories must be an object of index: group")
            }
            for (key, value) in object {
                guard let index = Int(key), index >= 0,
                      let category = value.stringValue.flatMap(SessionOrganizer.Category.init(rawValue:)) else {
                    return .failure("categories entries must be \"<track index>\": one of \(groupList)")
                }
                options.categories[index] = category
            }
        }
        if let colors = params["colors"] {
            guard let object = colors.objectValue else { return .failure("colors must be an object of group: color") }
            for (key, value) in object {
                guard let category = SessionOrganizer.Category(rawValue: key),
                      let color = value.intValue, TrackDispatcher.colorRange.contains(color) else {
                    return .failure("colors entries must be \"<group>\": <swatch number>, groups: \(groupList)")
                }
                options.colors[category] = color
            }
        }
        return .success(options)
    }

    static let groupList = SessionOrganizer.Category.allCases.map(\.rawValue).joined(separator: ", ")

    static func handle(
        params: [String: Value],
        router: ChannelRouter,
        cache: StateCache
    ) async -> CallTool.Result {
        let options: Options
        switch parse(params) {
        case .success(let parsed): options = parsed
        case .failure(let message): return CallTool.Result(content: [.text(message)], isError: true)
        }
        // A closed stack hides its tracks, so with every stack closed the visible
        // tracks are exactly the ones not yet in a stack.
        if !options.dryRun {
            let closed = await router.route(operation: "track.close_stacks")
            guard closed.isSuccess else { return CallTool.Result(content: [.text(closed.message)], isError: true) }
        }
        let tracks: [TrackState]
        switch await TrackDispatcher.refreshTracks(router: router, cache: cache) {
        case .success(let fresh): tracks = fresh
        case .failure(let message): return CallTool.Result(content: [.text(message)], isError: true)
        }
        guard !tracks.isEmpty else {
            return CallTool.Result(content: [.text("The project has no tracks to organize")], isError: true)
        }
        if let bad = options.names.keys.first(where: { !tracks.indices.contains($0) })
            ?? options.categories.keys.first(where: { !tracks.indices.contains($0) }) {
            return CallTool.Result(content: [.text("Track \(bad) does not exist (\(tracks.count) tracks)")], isError: true)
        }

        let plan = SessionOrganizer.plan(
            tracks: tracks,
            nameOverrides: options.names,
            categoryOverrides: options.categories,
            colorOverrides: options.colors,
            rename: options.rename,
            color: options.color,
            stack: options.stack
        )
        var report = Report(tracks: tracks, plan: plan, dryRun: options.dryRun)
        guard !options.dryRun else { return report.result() }

        for rename in plan.renames {
            let result = await TrackDispatcher.handle(
                command: "rename",
                params: ["index": .int(rename.index), "name": .string(rename.name)],
                router: router, cache: cache
            )
            guard result.isError != true else { return report.stopped(at: "rename track \(rename.index)", result) }
            report.done.append("renamed track \(rename.index) to \(rename.name)")
        }

        for group in plan.colors {
            let result = await TrackDispatcher.handle(
                command: "set_color",
                params: ["indices": .array(group.indices.map(Value.int)), "color": .int(group.color)],
                router: router, cache: cache
            )
            guard result.isError != true else { return report.stopped(at: "color tracks \(group.indices)", result) }
            report.done.append("colored tracks \(group.indices) with Color \(group.color)")
        }

        for step in plan.stacks {
            let current: [TrackState]
            switch await TrackDispatcher.refreshTracks(router: router, cache: cache) {
            case .success(let fresh): current = fresh
            case .failure(let message):
                return report.stopped(at: "stack \(step.name)", CallTool.Result(content: [.text(message)], isError: true))
            }
            guard let indices = SessionOrganizer.locate(names: step.memberNames, in: current) else {
                let message = "Could not find exactly the tracks \(step.memberNames) outside other stacks, so nothing was selected. Rename duplicates and run logic_organize again."
                return report.stopped(at: "stack \(step.name)", CallTool.Result(content: [.text(message)], isError: true))
            }
            let created = await TrackDispatcher.handle(
                command: "create_stack",
                params: [
                    "indices": .array(indices.map(Value.int)),
                    "kind": .string(options.summing ? "summing" : "folder"),
                    "name": .string(step.name),
                ],
                router: router, cache: cache
            )
            guard created.isError != true else { return report.stopped(at: "stack \(step.name)", created) }
            report.done.append("stacked \(step.memberNames) as \(step.name)")
            // A new stack takes its first track's color, which is already the group color.
            if options.color, let stackIndex = createdStackIndex(created) {
                await TrackDispatcher.refreshTracks(router: router, cache: cache)
                if let name = await cache.getTrack(at: stackIndex)?.name {
                    await cache.recordAssignedColor(step.color, forTrackNamed: name)
                }
            }
        }
        await TrackDispatcher.refreshTracks(router: router, cache: cache)
        return report.result()
    }

    /// The row Logic put the new stack's main track on, from create_stack's result.
    static func createdStackIndex(_ result: CallTool.Result) -> Int? {
        for case .text(let text, _, _) in result.content {
            struct Created: Decodable { let stackIndex: Int }
            if let created = try? JSONDecoder().decode(Created.self, from: Data(text.utf8)) {
                return created.stackIndex
            }
        }
        return nil
    }

    struct Report {
        let tracks: [TrackState]
        let plan: SessionOrganizer.Plan
        let dryRun: Bool
        var done: [String] = []

        func summary() -> String {
            var lines = [dryRun ? "Plan (dry run, nothing changed):" : "Organized \(tracks.count) tracks:"]
            for track in tracks {
                let group = plan.categories[track.id]?.rawValue ?? "output, left alone"
                let newName = plan.renames.first { $0.index == track.id }.map { " -> \($0.name)" } ?? ""
                lines.append("  \(track.id) \(track.name)\(newName) [\(group)]")
            }
            for group in plan.colors {
                lines.append("  color \(group.color): tracks \(group.indices)")
            }
            for step in plan.stacks {
                lines.append("  stack \(step.name): \(step.memberNames.joined(separator: ", "))")
            }
            if plan.stacks.isEmpty {
                lines.append("  no stacks (no group has 2 or more loose tracks)")
            }
            lines.append("Colors are verified only by what Logic accepted; Logic does not report a track's color back.")
            return lines.joined(separator: "\n")
        }

        func result() -> CallTool.Result {
            CallTool.Result(content: [.text(summary())], isError: false)
        }

        func stopped(at step: String, _ failure: CallTool.Result) -> CallTool.Result {
            let reason = failure.content.compactMap { content -> String? in
                if case .text(let text, _, _) = content { return text }
                return nil
            }.joined(separator: " ")
            let finished = done.isEmpty ? "nothing" : done.joined(separator: "; ")
            return CallTool.Result(
                content: [.text("Stopped at \(step): \(reason)\nAlready done: \(finished)")],
                isError: true
            )
        }
    }
}
