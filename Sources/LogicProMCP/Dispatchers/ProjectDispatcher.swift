import Foundation
import MCP

struct ProjectDispatcher {
    static func handle(
        command: String,
        params: [String: Value],
        router: ChannelRouter,
        cache: StateCache
    ) async -> CallTool.Result {
        switch command {
        case "new":
            let result = await router.route(operation: "project.new")
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "open":
            let path: String
            switch InputValidation.logicProjectPath(params, mustExist: true) {
            case .success(let validatedPath):
                path = validatedPath
            case .failure(let message):
                return CallTool.Result(content: [.text(message)], isError: true)
            }
            let result = await router.route(
                operation: "project.open",
                params: ["path": path]
            )
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "save":
            let result = await router.route(operation: "project.save")
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "save_as":
            let path: String
            switch InputValidation.logicProjectPath(params, mustExist: false) {
            case .success(let validatedPath):
                path = validatedPath
            case .failure(let message):
                return CallTool.Result(content: [.text(message)], isError: true)
            }
            let result = await router.route(
                operation: "project.save_as",
                params: ["path": path]
            )
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "close":
            let result = await router.route(operation: "project.close")
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "bounce":
            guard !params.isEmpty else {
                let result = await router.route(operation: "project.bounce")
                return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)
            }
            var exportParams = bounceParams(params)
            guard exportParams.count == params.count else {
                return CallTool.Result(content: [.text("Unknown bounce parameter or invalid parameter type")], isError: true)
            }
            // Validate before touching Logic, so a bad call never opens the dialog.
            switch BounceRequest.parse(exportParams) {
            case .failure(let error):
                return CallTool.Result(content: [.text(error.message)], isError: true)
            case .success(let request):
                if let problem = request.preflight() {
                    return CallTool.Result(content: [.text(problem.message)], isError: true)
                }
            }
            guard let window = AXLogicProElements.mainWindow() else {
                return CallTool.Result(content: [.text("Cannot identify the project to bounce")], isError: true)
            }
            guard let project = AXLogicProElements.documentURL(of: window) else {
                return CallTool.Result(content: [.text("Logic has not provided a document path to verify the bounce. Save the project in Logic and retry.")], isError: true)
            }
            exportParams["project_path"] = project.path
            let opened = await router.route(operation: "project.bounce")
            guard opened.isSuccess else {
                return CallTool.Result(content: [.text(opened.message)], isError: true)
            }
            let result = await router.route(operation: "project.bounce_export", params: exportParams)
            return CallTool.Result(content: [.text(result.message)], isError: !result.isSuccess)

        case "launch":
            if ProcessUtils.isLogicProRunning {
                return CallTool.Result(content: [.text("Logic Pro is already running")], isError: false)
            }
            if ProcessUtils.launchLogicPro() {
                return CallTool.Result(content: [.text("Logic Pro launched")], isError: false)
            }
            return CallTool.Result(content: [.text("Failed to launch Logic Pro")], isError: true)

        case "quit":
            if !ProcessUtils.isLogicProRunning {
                return CallTool.Result(content: [.text("Logic Pro is not running")], isError: false)
            }
            do {
                if try runAppleScript("tell \(ProcessUtils.logicProAppleScriptTarget) to quit") {
                    return CallTool.Result(content: [.text("Logic Pro quit")], isError: false)
                }
                return CallTool.Result(content: [.text("Failed to quit Logic Pro")], isError: true)
            } catch {
                return CallTool.Result(content: [.text("Failed to quit Logic Pro: \(error)")], isError: true)
            }

        default:
            return CallTool.Result(
                content: [.text("Unknown project command: \(command). Available: new, open, save, save_as, close, bounce, launch, quit")],
                isError: true
            )
        }
    }

    /// Flatten MCP values into the string params channels take.
    static func bounceParams(_ params: [String: Value]) -> [String: String] {
        var result: [String: String] = [:]
        for key in ["directory", "filename", "file_type"] {
            if let value = params[key]?.stringValue { result[key] = value }
        }
        for key in ["bit_depth", "sample_rate"] {
            if let value = params[key]?.intValue {
                result[key] = String(value)
            } else if let value = params[key]?.doubleValue {
                result[key] = Int(exactly: value).map(String.init) ?? String(value)
            } else if let value = params[key]?.stringValue {
                result[key] = value
            }
        }
        if let value = params["overwrite"]?.boolValue { result["overwrite"] = String(value) }
        if let value = params["timeout_seconds"]?.doubleValue {
            result["timeout_seconds"] = String(value)
        } else if let value = params["timeout_seconds"]?.intValue {
            result["timeout_seconds"] = String(value)
        }
        return result
    }

    private static func runAppleScript(_ script: String) throws -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        try process.run()
        let deadline = Date().addingTimeInterval(ServerConfig.appleScriptTimeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        guard !process.isRunning else {
            process.terminate()
            throw NSError(
                domain: "LogicProMCP.AppleScript",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "AppleScript timed out"]
            )
        }
        return process.terminationStatus == 0
    }
}
