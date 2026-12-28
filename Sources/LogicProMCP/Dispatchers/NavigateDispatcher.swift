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
        case "get_markers":
            let result = await router.route(operation: "nav.get_markers")
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "goto_marker":
            var target: [String: String] = [:]
            if let index = params["index"]?.intValue {
                target["index"] = String(index)
            } else if let name = params["name"]?.stringValue {
                target["name"] = name
            } else {
                return CallTool.Result(content: [.text("goto_marker requires index or name")], isError: true)
            }
            let result = await router.route(operation: "nav.goto_marker", params: target)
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
