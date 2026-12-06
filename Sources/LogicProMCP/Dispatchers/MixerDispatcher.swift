import Foundation
import MCP

struct MixerDispatcher {
    static func handle(
        command: String,
        params: [String: Value],
        router: ChannelRouter,
        cache: StateCache
    ) async -> CallTool.Result {
        switch command {
        case "set_volume":
            let track: Int
            let value: Double
            switch InputValidation.int(params, keys: ["track", "index"], range: 0...999_999, label: "track") {
            case .success(let parsed): track = parsed
            case .failure(let message): return error(message)
            }
            switch InputValidation.double(params, keys: ["value", "volume"], range: 0...1, label: "value") {
            case .success(let parsed): value = parsed
            case .failure(let message): return error(message)
            }
            let result = await router.route(
                operation: "mixer.set_volume",
                params: ["track": String(track), "value": String(value)]
            )
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "set_pan":
            let track: Int
            let value: Double
            switch InputValidation.int(params, keys: ["track", "index"], range: 0...999_999, label: "track") {
            case .success(let parsed): track = parsed
            case .failure(let message): return error(message)
            }
            switch InputValidation.double(params, keys: ["value", "pan"], range: -1...1, label: "value") {
            case .success(let parsed): value = parsed
            case .failure(let message): return error(message)
            }
            let result = await router.route(
                operation: "mixer.set_pan",
                params: ["track": String(track), "value": String(value)]
            )
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "set_master_volume":
            let value: Double
            switch InputValidation.double(params, keys: ["value", "volume"], range: 0...1, label: "value") {
            case .success(let parsed): value = parsed
            case .failure(let message): return error(message)
            }
            let result = await router.route(
                operation: "mixer.set_master_volume",
                params: ["value": String(value)]
            )
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "bypass_plugin":
            guard let track = params["track"]?.intValue ?? params["track_index"]?.intValue, track >= 0,
                  let slot = params["slot"]?.intValue, slot >= 0,
                  let bypassed = params["bypassed"]?.boolValue else {
                return error("bypass_plugin requires nonnegative track and slot indices and a bypassed boolean")
            }
            let result = await router.route(
                operation: "plugin.bypass",
                params: ["track_index": String(track), "slot": String(slot), "bypassed": String(bypassed)]
            )
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "list_plugins":
            guard let track = params["track"]?.intValue ?? params["track_index"]?.intValue else {
                return CallTool.Result(content: [.text("list_plugins requires 'track'")], isError: true)
            }
            let result = await router.route(
                operation: "plugin.list",
                params: ["track_index": String(track)]
            )
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        default:
            return CallTool.Result(
                content: [.text("Unknown mixer command: \(command). Available: set_volume, set_pan, set_master_volume, list_plugins, bypass_plugin")],
                isError: true
            )
        }
    }

    private static func error(_ message: String) -> CallTool.Result {
        CallTool.Result(content: [.text(message)], isError: true)
    }
}
