import Foundation
import AppKit

/// Utilities for finding and interacting with the Logic Pro process.
enum ProcessUtils {
    /// Returns the running Logic Pro application for a supported bundle ID.
    static func logicProApp() -> NSRunningApplication? {
        for bundleID in ServerConfig.logicProBundleIDs {
            if let app = NSRunningApplication.runningApplications(
                withBundleIdentifier: bundleID
            ).first {
                return app
            }
        }
        return nil
    }

    /// Returns the PID of Logic Pro if running, nil otherwise.
    static func logicProPID() -> pid_t? {
        logicProApp()?.processIdentifier
    }

    /// AppleScript target for the detected Logic Pro variant.
    static var logicProAppleScriptTarget: String {
        guard let bundleID = logicProApp()?.bundleIdentifier else {
            return "application \"\(ServerConfig.logicProProcessName)\""
        }
        return "application id \"\(bundleID)\""
    }

    /// System Events target for the detected Logic Pro process.
    static var logicProSystemEventsProcessTarget: String {
        guard let app = logicProApp() else {
            return "process \"\(ServerConfig.logicProProcessName)\""
        }
        return "first process whose unix id is \(app.processIdentifier)"
    }

    /// Whether Logic Pro is currently running.
    static var isLogicProRunning: Bool {
        logicProApp() != nil
    }

    /// Whether Logic Pro is currently the frontmost application.
    static var isLogicProFrontmost: Bool {
        logicProApp()?.isActive ?? false
    }

    /// Bring Logic Pro to front. Required before posting CGEvents: Logic Pro
    /// silently discards synthetic key events unless it is the active app.
    /// NSRunningApplication.activate() returns true without bringing Logic
    /// forward from a background process (measured on macOS 27). `open -b` goes
    /// through Launch Services and needs no Apple Events permission, which hosts
    /// such as T3 Code lack; osascript is the fallback.
    static func activateLogicPro() -> Bool {
        guard let bundleID = logicProApp()?.bundleIdentifier else { return false }
        return run("/usr/bin/open", ["-b", bundleID])
            || run("/usr/bin/osascript", ["-e", "tell application id \"\(bundleID)\" to activate"])
    }

    /// Run a command with a 3-second limit; true when it exits 0.
    private static func run(_ path: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning && Date() < deadline { usleep(20_000) }
        if process.isRunning {
            process.terminate()
            return false
        }
        return process.terminationStatus == 0
    }

    /// Bring Logic Pro to the front and wait for it to get there. Logic discards
    /// posted keystrokes and greys out Track menu commands while it is in the
    /// background, so this is a precondition for both, not an optimisation.
    static func ensureLogicFrontmost() async -> Bool {
        // Never report success once cancelled, or the caller would act on a
        // request the client no longer wants.
        if Task.isCancelled { return false }
        if isLogicProFrontmost { return true }
        guard activateLogicPro() else {
            Log.error("activateLogicPro() failed", subsystem: "process")
            return false
        }
        for _ in 0..<20 {
            do {
                try await Task.sleep(for: .milliseconds(25))
            } catch {
                return false
            }
            if isLogicProFrontmost { return true }
        }
        Log.warn("Logic Pro did not become frontmost within 500ms", subsystem: "process")
        return false
    }
}
