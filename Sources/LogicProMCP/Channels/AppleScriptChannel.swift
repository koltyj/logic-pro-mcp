import Foundation

/// Channel that controls Logic Pro via AppleScript.
/// Very narrow scope: app lifecycle operations and legacy transport commands.
/// AppleScript is slow and modal, so it is used only when no better channel exists.
actor AppleScriptChannel: Channel {
    let id: ChannelID = .appleScript
    private let permission: @Sendable () -> PermissionChecker.AutomationStatus
    private let requestPermission: @Sendable () -> Void

    init(
        permission: @escaping @Sendable () -> PermissionChecker.AutomationStatus = { PermissionChecker.checkAutomation() },
        requestPermission: @escaping @Sendable () -> Void = {
            // The answer can take as long as the person does, so nothing waits for it.
            Thread.detachNewThread { _ = PermissionChecker.checkAutomation(promptIfNeeded: true) }
        }
    ) {
        self.permission = permission
        self.requestPermission = requestPermission
    }

    func start() async throws {
        Log.info("AppleScript channel started", subsystem: "appleScript")
    }

    func stop() async {
        Log.info("AppleScript channel stopped", subsystem: "appleScript")
    }

    func execute(operation: String, params: [String: String]) async -> ChannelResult {
        switch operation {
        case "project.open":
            guard let path = params["path"] else {
                return .error("Missing 'path' parameter for project.open")
            }
            return await runScript(openProjectScript(path: path))

        case "project.close":
            let saving = params["saving"] ?? "yes"
            return await runScript(closeProjectScript(saving: saving))

        case "project.save":
            return await runScript(saveProjectScript())

        case "project.save_as":
            guard let path = params["path"] else {
                return .error("Missing 'path' parameter for project.save_as")
            }
            return await runScript(saveProjectScript(path: path))

        // Transport fallbacks (AppleScript is last resort for these)
        case "transport.play":
            return await runScript(transportScript(action: "play"))
        case "transport.stop":
            return await runScript(transportScript(action: "stop"))
        case "transport.record":
            return await runScript(transportScript(action: "record"))
        case "transport.pause":
            return await runScript(transportScript(action: "pause"))

        default:
            return .error("Unsupported AppleScript operation: \(operation)")
        }
    }

    func healthCheck() async -> ChannelHealth {
        guard ProcessUtils.isLogicProRunning else {
            return .unavailable("Logic Pro is not running")
        }
        return .healthy(detail: "AppleScript ready")
    }

    // MARK: - Script execution

    private func runScript(_ source: String) async -> ChannelResult {
        // Sending the script without permission would hold every queued command until someone
        // answers macOS's prompt.
        switch permission() {
        case .notYetRequested:
            requestPermission()
            return .error("macOS has not allowed this app to control Logic Pro yet, so nothing was sent. "
                + "It should now be asking on screen. Choose Allow, then try again.")
        case .denied:
            return .error("macOS blocks this app from controlling Logic Pro. Allow it under System Settings > "
                + "Privacy & Security > Automation, then try again.")
        case .granted, .targetNotRunning, .unknown: break
        }
        // NSAppleScript must run on the main thread-ish context, but within
        // an actor we are already serialized. The actual execution is synchronous.
        var errorDict: NSDictionary?
        // Logic answers no Apple Events while a dialog is open; without a limit a script blocks for minutes.
        let script = NSAppleScript(source: "with timeout of 5 seconds\n\(source)\nend timeout")
        let result = script?.executeAndReturnError(&errorDict)

        if let error = errorDict {
            let message = error[NSAppleScript.errorMessage] as? String ?? "Unknown AppleScript error"
            let number = error[NSAppleScript.errorNumber] as? Int ?? -1
            Log.error("AppleScript error \(number): \(message)", subsystem: "appleScript")
            return .error("AppleScript error: \(message)")
        }

        let output = result?.stringValue ?? "OK"
        return .success("{\"result\":\"\(escapeJSON(output))\"}")
    }

    // MARK: - Script templates

    private func openProjectScript(path: String) -> String {
        let escaped = escapeAppleScriptString(path)
        return """
        tell \(ProcessUtils.logicProAppleScriptTarget)
            activate
            open POSIX file "\(escaped)"
        end tell
        """
    }

    private func closeProjectScript(saving: String) -> String {
        let saveClause: String
        switch saving.lowercased() {
        case "no", "false":
            saveClause = "saving no"
        case "ask":
            saveClause = "saving ask"
        default:
            saveClause = "saving yes"
        }
        return """
        tell \(ProcessUtils.logicProAppleScriptTarget)
            close front document \(saveClause)
        end tell
        """
    }

    private func saveProjectScript() -> String {
        """
        tell \(ProcessUtils.logicProAppleScriptTarget)
            save front document
        end tell
        """
    }

    private func saveProjectScript(path: String) -> String {
        let escaped = escapeAppleScriptString(path)
        return """
        tell \(ProcessUtils.logicProAppleScriptTarget)
            save front document in POSIX file "\(escaped)"
        end tell
        """
    }

    private func transportScript(action: String) -> String {
        """
        tell \(ProcessUtils.logicProAppleScriptTarget)
            \(action)
        end tell
        """
    }

    // MARK: - Helpers

    private func escapeJSON(_ string: String) -> String {
        string
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
    }

    private func escapeAppleScriptString(_ string: String) -> String {
        string
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
    }
}
