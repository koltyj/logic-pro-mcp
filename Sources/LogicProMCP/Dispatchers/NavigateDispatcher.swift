import Foundation
import MCP

struct NavigateDispatcher {
    static func handle(
        command: String,
        params: [String: Value],
        router: ChannelRouter,
        cache: StateCache
    ) async -> CallTool.Result {
        switch command {
        case "get_markers", "goto_marker":
            let listed = await router.route(operation: "nav.get_markers")
            if command == "get_markers" || !listed.isSuccess {
                return CallTool.Result(content: [.text(listed.message)], isError: !listed.isSuccess)
            }
            guard let markers = try? JSONDecoder().decode([MarkerState].self, from: Data(listed.message.utf8)) else {
                return CallTool.Result(content: [.text("Cannot read the Marker List")], isError: true)
            }
            let matches = markers.filter { marker in
                if let index = params["index"]?.intValue { return marker.id == index }
                return params["name"]?.stringValue.map { marker.name.caseInsensitiveCompare($0) == .orderedSame } == true
            }
            guard matches.count == 1 else { return CallTool.Result(content: [.text("Specify a unique marker name or index")], isError: true) }
            let result = await router.route(operation: "transport.goto_position",
                                            params: ["position": matches[0].position.replacingOccurrences(of: " ", with: ".")])
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "create_marker":
            if params["name"] != nil { return CallTool.Result(content: [.text("Logic supplies the marker name. Omit name to create the marker.")], isError: true) }
            let result = await router.route(
                operation: "nav.create_marker"
            )
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "zoom_to_fit":
            let result = await router.route(operation: "nav.zoom_to_fit")
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "toggle_view":
            guard let view = params["view"]?.stringValue else {
                return CallTool.Result(content: [.text("toggle_view requires view")], isError: true)
            }
            let operation: String
            switch view {
            case "mixer": operation = "view.toggle_mixer"
            case "piano_roll": operation = "view.toggle_piano_roll"
            case "score": operation = "view.toggle_score_editor"
            case "step_editor": operation = "view.toggle_step_editor"
            case "library": operation = "view.toggle_library"
            case "inspector": operation = "view.toggle_inspector"
            case "automation": operation = "automation.toggle_view"
            default:
                return CallTool.Result(
                    content: [.text("Unknown view: \(view). Available: mixer, piano_roll, score, step_editor, library, inspector, automation")],
                    isError: true
                )
            }
            let result = await router.route(operation: operation)
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        default:
            return CallTool.Result(
                content: [.text("Unknown navigate command: \(command). Available: toggle_view, zoom_to_fit, create_marker, get_markers, goto_marker")],
                isError: true
            )
        }
    }
}
