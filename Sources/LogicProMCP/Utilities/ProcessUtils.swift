import Foundation
import AppKit
import os

/// Utilities for finding and interacting with the Logic Pro process.
enum ProcessUtils {
    private static let lastSeen = OSAllocatedUnfairLock(initialState: LastSeen<NSRunningApplication>())

    /// Returns the running Logic Pro application for a supported bundle ID.
    static func logicProApp() -> NSRunningApplication? {
        let found = ServerConfig.logicProBundleIDs.firstValue {
            NSRunningApplication.runningApplications(withBundleIdentifier: $0).first
        }
        return lastSeen.withLock { $0.resolve(found) { processPath($0.processIdentifier) } }
    }

    /// The program a process runs, from the kernel. Nil once the process has ended.
    private static func processPath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
    }

    /// Returns the PID of Logic Pro if running, nil otherwise.
    static func logicProPID() -> pid_t? {
        logicProApp()?.processIdentifier
    }

    /// Bundle ID of the installed Logic Pro variant, whether or not it is running.
    ///
    /// Prefers the running instance, then falls back to Launch Services so the
    /// right identifier is known before Logic Pro starts. Without the second
    /// step, a machine carrying only the unified build shipped with Apple
    /// Creator Studio (`com.apple.mobilelogic`) fell back to the display name
    /// "Logic Pro", which does not exist on disk there.
    static func installedLogicProBundleID() -> String? {
        if let running = logicProApp()?.bundleIdentifier { return running }
        for bundleID in ServerConfig.logicProBundleIDs
        where NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil {
            return bundleID
        }
        return nil
    }

    /// AppleScript target for the detected Logic Pro variant.
    static var logicProAppleScriptTarget: String {
        guard let bundleID = installedLogicProBundleID() else {
            return "application \"\(ServerConfig.logicProProcessName)\""
        }
        return "application id \"\(bundleID)\""
    }

    /// Launch Logic Pro and wait for it to register as running.
    ///
    /// Goes through Launch Services rather than AppleScript `activate`:
    /// dispatching an Apple Event is precisely what needs the Automation grant
    /// this is used to obtain, so scripting the launch is circular.
    ///
    /// - Returns: `true` once Logic Pro is running, `false` on timeout or if no
    ///   supported variant is installed.
    @discardableResult
    static func launchLogicPro(timeout: TimeInterval = 60) -> Bool {
        if isLogicProRunning { return true }
        guard
            let bundleID = installedLogicProBundleID(),
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return false }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if isLogicProRunning { return true }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return isLogicProRunning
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
        await Frontmost.bring(
            isInFront: {
                if isLogicProFrontmost { return true }
                let app = NSWorkspace.shared.frontmostApplication
                if let name = app?.localizedName, app != logicProApp() { appInFront.withLock { $0 = name } }
                return false
            }, activate: activateLogicPro,
            pause: { try? await Task.sleep(for: .seconds($0)) }
        )
    }

    /// The app that was in front of Logic last. Logic can be back for a moment when the answer is written.
    private static let appInFront = OSAllocatedUnfairLock<String?>(initialState: nil)

    /// Why Logic is not in front, after `ensureLogicFrontmost` gave up.
    static var notInFront: String { Frontmost.problem(otherApp: appInFront.withLock { $0 }) }
}

/// The app found last. macOS's lookup can come back empty for an app that is running, while another app
/// comes to the front (measured on macOS 26.7: 37 of 91,000 lookups, none without a switch).
struct LastSeen<App: Sendable>: Sendable {
    private var app: App?
    private var program: String?

    /// `found`, or the app seen before if its process still runs the same program.
    mutating func resolve(_ found: App?, program programOf: (App) -> String?) -> App? {
        if let found {
            (app, program) = (found, programOf(found))
        } else if let app, program == nil || programOf(app) != program {
            self.app = nil
        }
        return app
    }
}

/// Brings Logic to the front although other apps may come forward at the same time.
enum Frontmost {
    static let seconds = 10.0

    /// The seconds one command may still wait for the front. All its steps share them, so steps that are
    /// repeated do not add up to minutes.
    @TaskLocal static var patience: OSAllocatedUnfairLock<Double>?

    static func newPatience() -> OSAllocatedUnfairLock<Double> { OSAllocatedUnfairLock(initialState: seconds) }

    /// Whether Logic is in front. Asks for it again when it does not get there within a second.
    static func bring(
        isInFront: () -> Bool, activate: () -> Bool, now: () -> Date = { Date() }, pause: (Double) async -> Void
    ) async -> Bool {
        let start = now()
        let left = patience?.withLock { $0 } ?? seconds
        defer {
            let used = now().timeIntervalSince(start)
            patience?.withLock { $0 -= used }
        }
        repeat {
            // Never report success once cancelled, or the caller would act on a
            // request the client no longer wants.
            if Task.isCancelled { return false }
            if isInFront() { return true }
            guard left > 0 else { return false }
            guard activate() else {
                Log.error("Could not activate Logic Pro", subsystem: "process")
                return false
            }
            for _ in 0..<40 where !Task.isCancelled && !isInFront() { await pause(0.025) }
        } while now().timeIntervalSince(start) < left
        return !Task.isCancelled && isInFront()
    }

    static func problem(otherApp: String?) -> String {
        "Could not bring Logic Pro to the front" + (otherApp.map { " because \($0) keeps coming forward" } ?? "")
    }
}
