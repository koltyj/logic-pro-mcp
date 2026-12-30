import Foundation
import MCP

struct OrganizeDispatcher {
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
                      let name = value.stringValue, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      name.count <= 255 else {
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

    private static func error(_ message: String) -> CallTool.Result {
        CallTool.Result(content: [.text(text: message, annotations: nil, _meta: nil)], isError: true)
    }

    static func handle(
        params: [String: Value],
        router: ChannelRouter,
        cache: StateCache,
        readProject: () async -> Result<ProjectWindow, ProjectWindow.Failure> = ProjectWindow.read,
        hasOpenStacks: () async -> Bool? = AccessibilityChannel.hasOpenStacks,
        isMixerClosed: () -> Bool = AccessibilityChannel.isMixerClosed
    ) async -> CallTool.Result {
        let options: Options
        switch parse(params) {
        case .success(let parsed): options = parsed
        case .failure(let message): return error("\(message)\nNothing changed.")
        }

        let original: ProjectWindow
        do { original = try await ProjectWindow.checked(using: readProject) }
        catch { return self.error("\(error.rawValue)\nNothing changed.") }
        await cache.noteProject(original.project.cacheKey)
        return await ProjectWindow.$target.withValue(original) {
            // Logic takes a selection only from the Mixer, so show it for as long as this takes.
            let showsMixer = !options.dryRun && (options.rename || options.color || options.stack) && isMixerClosed()
            if showsMixer {
                if let reason = await ProjectWindow.writeError(using: readProject) { return error("\(reason)\nNothing changed.") }
                let shown = await router.route(operation: "view.show_mixer")
                guard shown.isSuccess else { return error("Show the Mixer in Logic (press X) and try again. \(shown.message)\nNothing changed.") }
            }
            let result = await run(options, router: router, cache: cache, hasOpenStacks: hasOpenStacks) {
                await ProjectWindow.writeError(using: readProject)
            }
            if showsMixer, await ProjectWindow.writeError(using: readProject, evenIfCancelled: true) == nil {
                _ = await router.route(operation: "view.hide_mixer")
            }
            return result
        }
    }

    private static func run(
        _ options: Options, router: ChannelRouter, cache: StateCache,
        hasOpenStacks: () async -> Bool?, projectError: () async -> String?
    ) async -> CallTool.Result {
        var closedExisting = false
        func beforePlan(_ reason: String) -> CallTool.Result {
            let state = closedExisting ? "Requested stack closure. No rename, color or stack creation attempted." : "Nothing changed."
            return error("\(reason)\n\(state)")
        }

        let indexed = !options.names.isEmpty || !options.categories.isEmpty
        let unreadable = "Could not read the track headers or stack controls."
        guard let open = await hasOpenStacks() else { return beforePlan(unreadable) }
        let warning = """
            Closing open stacks hides their members and changes track indices. \
            Run logic_organize({params: {rename: false, color: false, stack: false}}) \
            to close stacks and get the new indices before using names or categories.
            """
        if open && indexed { return beforePlan(warning) }
        let tracks: [TrackState]
        if open && !options.dryRun {
            if let reason = await projectError() { return beforePlan(reason) }
            let closed = await router.route(operation: "track.close_stacks")
            guard closed.isSuccess else {
                return error("""
                    Stopped while closing stacks: \(closed.message)
                    Some stacks may be closed. No rename, color or stack creation attempted.
                    """)
            }
            closedExisting = true
            // The list from the same moment in which every stack was closed.
            guard let list = try? JSONDecoder().decode([TrackState].self, from: Data(closed.message.utf8)) else { return beforePlan(unreadable) }
            tracks = await TrackDispatcher.remember(list, router: router, cache: cache)
        } else {
            switch await TrackDispatcher.refreshTracks(router: router, cache: cache) {
            case .success(let fresh): tracks = fresh
            case .failure(let message): return beforePlan(message)
            }
        }
        guard !tracks.isEmpty else {
            return beforePlan("The project has no tracks to organize")
        }
        if let reason = await projectError() { return beforePlan(reason) }
        if indexed || !open && !options.dryRun {
            guard let stillOpen = await hasOpenStacks() else { return beforePlan(unreadable) }
            if stillOpen { return beforePlan(warning) }
        }
        if let bad = options.names.keys.first(where: { !tracks.indices.contains($0) })
            ?? options.categories.keys.first(where: { !tracks.indices.contains($0) }) {
            return beforePlan("Track \(bad) does not exist (\(tracks.count) tracks)")
        }
        var taken = Set(tracks.filter { options.names[$0.id] == nil || SessionOrganizer.isOutput($0) }.map { $0.name.lowercased() })
        for (index, name) in options.names where !SessionOrganizer.isOutput(tracks[index]) {
            guard taken.insert(name.lowercased()).inserted else {
                return beforePlan("The name '\(name)' is already in use. Choose distinct track names.")
            }
        }

        var names = options.names
        if options.stack && !options.dryRun && tracks.contains(where: \.isStack),
           case .success(let list) = await router.route(operation: "track.get_unnamed_stacks"),
           let unnamed = try? JSONDecoder().decode([UnnamedStack].self, from: Data(list.utf8)) {
            names.merge(SessionOrganizer.names(for: unnamed, in: tracks)) { asked, _ in asked }
        }

        let plan = SessionOrganizer.plan(
            tracks: tracks,
            nameOverrides: names,
            categoryOverrides: options.categories,
            colorOverrides: options.colors,
            rename: options.rename,
            color: options.color,
            stack: options.stack
        )
        var projected = tracks
        for rename in plan.renames {
            guard projected.indices.contains(rename.index) else { return beforePlan("Invalid track index \(rename.index).") }
            projected[rename.index].name = rename.name
        }
        for step in plan.stacks where SessionOrganizer.locate(names: step.memberNames, in: projected) == nil {
            return beforePlan("Duplicate names across groups prevent stacking \(step.memberNames). Choose distinct names.")
        }
        var report = Report(tracks: tracks, plan: plan, dryRun: options.dryRun, closedExisting: closedExisting)
        if options.dryRun { return report.result(warning: open ? warning : nil) }

        func interrupted(_ reason: String) -> CallTool.Result {
            report.stopped(error(reason), current: .failure("Original project unavailable"), attempted: false)
        }

        func stopped(_ failure: CallTool.Result) async -> CallTool.Result {
            if let reason = await projectError() { return report.stopped(failure, current: .failure(reason)) }
            let current = await TrackDispatcher.refreshTracks(router: router, cache: cache)
            if let reason = await projectError() { return report.stopped(failure, current: .failure(reason)) }
            return report.stopped(failure, current: current)
        }

        for rename in plan.renames {
            if let reason = await projectError() { return interrupted(reason) }
            let result = await TrackDispatcher.handle(
                command: "rename",
                params: ["index": .int(rename.index), "name": .string(rename.name)],
                router: router, cache: cache
            )
            guard result.isError != true else { return await stopped(result) }
            report.done.append("renamed track \(rename.index) to \(rename.name)")
        }

        func colorTracks() async -> CallTool.Result? {
            for group in plan.colors {
                if let reason = await projectError() { return interrupted(reason) }
                let result = await TrackDispatcher.setColor(
                    group.color, on: ["indices": group.indices.map(String.init).joined(separator: ",")],
                    keepWindows: true, router: router, cache: cache
                )
                guard result.isSuccess else { return await stopped(error(result.message)) }
                let outcome = switch TrackDispatcher.colorResult(result.message)?.changed {
                case true?: "Logic recorded the change"
                case false?: "Logic recorded no change, so they most likely have it already"
                case nil: "sent, not confirmed"
                }
                report.colorOutcomes.append(outcome)
                report.done.append("Color \(group.color) for tracks \(group.indices) (\(outcome))")
            }
            return nil
        }
        if !plan.colors.isEmpty {
            let failure = await colorTracks()
            // An open palette slows every step after it.
            _ = await router.route(operation: "track.close_color_windows")
            if let failure { return failure }
        }

        for step in plan.stacks {
            if let reason = await projectError() { return interrupted(reason) }
            let current: [TrackState]
            switch await TrackDispatcher.refreshTracks(router: router, cache: cache) {
            case .success(let fresh): current = fresh
            case .failure(let message):
                return await stopped(error(message))
            }
            guard let indices = SessionOrganizer.locate(names: step.memberNames, in: current) else {
                let message = "Could not find exactly the tracks \(step.memberNames) outside other stacks, so nothing was selected. Rename duplicates and run logic_organize again."
                return await stopped(error(message))
            }
            if let reason = await projectError() { return interrupted(reason) }
            let created = await TrackDispatcher.handle(
                command: "create_stack",
                params: [
                    "indices": .array(indices.map(Value.int)),
                    "kind": .string(options.summing ? "summing" : "folder"),
                    "name": .string(step.name),
                ],
                router: router, cache: cache
            )
            guard created.isError != true else { return await stopped(created) }
            report.done.append("stacked \(step.memberNames) as \(step.name)")
            // A new stack takes its first track's color, which is already the group color.
            if options.color, let stackIndex = createdStackIndex(created) {
                if let reason = await projectError() { return interrupted(reason) }
                if case .success(let rows) = await TrackDispatcher.refreshTracks(router: router, cache: cache),
                   rows.indices.contains(stackIndex), rows[stackIndex].isStack, rows[stackIndex].name == step.name {
                    await cache.recordAssignedColor(step.color, forTrackAt: stackIndex)
                }
            }
        }
        if !plan.stacks.isEmpty {
            if let reason = await projectError() { return interrupted(reason) }
            let closed = await router.route(operation: "track.close_stacks")
            guard closed.isSuccess else { return await stopped(error(closed.message)) }
            report.done.append("closed new stacks")
        }
        if let reason = await projectError() { return interrupted(reason) }
        if plan.renames.isEmpty && plan.colors.isEmpty && plan.stacks.isEmpty { return report.result() }
        if case .failure(let reason) = await TrackDispatcher.refreshTracks(router: router, cache: cache) {
            return report.stopped(error(reason), current: .failure(reason))
        }
        if let reason = await projectError() { return interrupted(reason) }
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
        let closedExisting: Bool
        var done: [String] = []
        /// One per color step that ran, in the plan's order.
        var colorOutcomes: [String] = []

        func summary() -> String {
            let unnamed = tracks.filter { track in
                track.isStack && SessionOrganizer.isDefaultStackName(track.name) && !plan.renames.contains { $0.index == track.id }
            }
            let except = unnamed.isEmpty ? "" : ", but \(unnamed.count) \(unnamed.count == 1 ? "stack is" : "stacks are") not named"
            var lines = [dryRun ? "Plan (dry run, nothing changed):" : "Organized \(tracks.count) tracks\(except):"]
            for stack in unnamed {
                lines.append("  Not named: stack \(stack.id) is still called '\(stack.name)', like a new stack in Logic. "
                    + "It was left alone, because the server can't tell whether you chose that name. Name it with logic_tracks rename.")
            }
            if closedExisting { lines.append("Closed existing stacks. Track indices below reflect the closed stacks.") }
            for track in tracks {
                let group = plan.categories[track.id]?.rawValue ?? "output, left alone"
                let newName = plan.renames.first { $0.index == track.id }.map { " -> \($0.name)" } ?? ""
                lines.append("  \(track.id) \(track.name)\(newName) [\(group)]")
            }
            for (step, group) in plan.colors.enumerated() {
                let outcome = colorOutcomes.indices.contains(step) ? " - \(colorOutcomes[step])" : ""
                lines.append("  color \(group.color): tracks \(group.indices)\(outcome)")
            }
            for step in plan.stacks {
                lines.append("  stack \(step.name): \(step.memberNames.joined(separator: ", "))")
            }
            if plan.stacks.isEmpty { lines.append("  no new stacks") }
            else { lines.append(dryRun ? "  close new stacks" : "  closed new stacks") }
            lines.append("Logic does not show a track's color to the server. A color counts as applied when Logic's undo history records it.")
            return lines.joined(separator: "\n")
        }

        func result(warning: String? = nil) -> CallTool.Result {
            let text = (warning.map { $0 + "\n" } ?? "") + summary()
            return CallTool.Result(content: [.text(text: text, annotations: nil, _meta: nil)], isError: false)
        }

        func stopped(_ failure: CallTool.Result, current: Validation<[TrackState]>, attempted: Bool = true) -> CallTool.Result {
            var steps = plan.renames.map { "rename track \($0.index)" }
                + plan.colors.map { "color tracks \($0.indices)" }
                + plan.stacks.map { "stack \($0.name)" }
            if !plan.stacks.isEmpty { steps.append("close new stacks") }
            let remaining = steps.dropFirst(done.count)
            let step = remaining.first ?? "final track read"
            let skipped = remaining.dropFirst(attempted ? 1 : 0)
            let reason = failure.content.compactMap { content -> String? in
                if case .text(let text, _, _) = content { return text }
                return nil
            }.joined(separator: " ")
            let completed = (closedExisting ? ["closed existing stacks"] : []) + done
            var lines = [
                "Stopped at \(step): \(reason)",
                "Already done: \(completed.isEmpty ? "none" : completed.joined(separator: "; "))",
                "Not attempted: \(skipped.isEmpty ? "none" : skipped.joined(separator: "; "))",
                !attempted && completed.isEmpty ? "Nothing changed." : "No rollback. Check the session before retrying.",
            ]
            switch current {
            case .success(let rows):
                lines.append("Visible tracks now:")
                for row in rows {
                    lines.append("  \(row.id) \(row.name)\(row.isStack ? " [stack]" : "")")
                }
            case .failure(let error):
                lines.append("Current track list unavailable: \(error)")
            }
            return error(lines.joined(separator: "\n"))
        }
    }
}
