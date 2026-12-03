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

        default:
            return CallTool.Result(
                content: [.text("Unknown mixer command: \(command). Available: set_volume, set_pan, set_master_volume")],
                isError: true
            )
        }
    }

    private static func error(_ message: String) -> CallTool.Result {
        CallTool.Result(content: [.text(message)], isError: true)
    }
}
