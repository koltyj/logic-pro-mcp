import ApplicationServices
import CoreGraphics
import Foundation

/// What to bounce and where. Parsed from channel params; pure so it can be tested.
struct BounceRequest: Equatable, Sendable {
    enum FileType: String, CaseIterable, Sendable {
        case wav, aiff, caf

        /// Title Logic Pro shows in the File Type popup. Not localized.
        var popupTitle: String {
            switch self {
            case .wav: "WAVE"
            case .aiff: "AIFF"
            case .caf: "CAF"
            }
        }

        var fileExtension: String {
            switch self {
            case .wav: "wav"
            case .aiff: "aif"
            case .caf: "caf"
            }
        }
    }

    static let bitDepths = [16, 24, 32]
    static let sampleRates = [44_100, 48_000, 88_200, 96_000, 176_400, 192_000]

    var directory: String
    /// File name without extension.
    var baseName: String
    var fileType: FileType = .wav
    var bitDepth: Int?
    var sampleRate: Int?
    var overwrite = false
    var timeoutSeconds: Double = 600

    /// Checks that depend on the file system. Run before opening the Bounce
    /// dialog, so a call that cannot succeed never leaves a dialog on screen.
    func preflight(fileManager fm: FileManager = .default) -> BounceError? {
        var isDir = ObjCBool(false)
        guard fm.fileExists(atPath: directory, isDirectory: &isDir), isDir.boolValue else {
            return BounceError("directory does not exist: \(directory)")
        }
        guard fm.isWritableFile(atPath: directory) else {
            return BounceError("directory is not writable: \(directory)")
        }
        if fm.fileExists(atPath: outputPath, isDirectory: &isDir), isDir.boolValue {
            return BounceError("Export target is a directory: \(outputPath)")
        }
        if fm.fileExists(atPath: outputPath) && !overwrite {
            return BounceError("\(outputPath) already exists; pass overwrite: true to replace it")
        }
        return nil
    }

    /// Check the finished file, then move it to the requested name. A file that is not the
    /// requested audio throws `BounceError` and never touches an existing export.
    @discardableResult
    func publish(staged path: String) throws -> ExportedAudio {
        let audio = try ExportedAudio(path: path)
        if let problem = mismatch(with: audio) {
            throw BounceError("Logic's file is not what was asked for: \(problem)")
        }
        let flags = overwrite ? 0 : UInt32(RENAME_EXCL)
        guard renamex_np(path, outputPath, flags) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return audio
    }

    private static let stagedPrefix = "LogicProMCP-"

    /// The same request under a unique name, so nothing is overwritten until it is checked.
    func staged() -> BounceRequest {
        var copy = self
        copy.baseName = Self.stagedPrefix + UUID().uuidString
        return copy
    }

    /// Files Logic wrote for this staged request. Empty for a name `staged()` did not make.
    func stagedFiles(fileManager fm: FileManager = .default) -> [String] {
        guard baseName.hasPrefix(Self.stagedPrefix),
              UUID(uuidString: String(baseName.dropFirst(Self.stagedPrefix.count))) != nil else { return [] }
        let names = (try? fm.contentsOfDirectory(atPath: directory)) ?? []
        return names.filter { $0.hasPrefix(baseName) }.sorted().map { (directory as NSString).appendingPathComponent($0) }
    }

    /// Delete this staged request's files and describe what happened, or say why they stay.
    func discardStaged(stillRendering: Bool, fileManager fm: FileManager = .default) -> String {
        let files = stagedFiles(fileManager: fm)
        if stillRendering {
            let named = files.isEmpty ? outputPath : files.joined(separator: ", ")
            return "Logic may still be rendering \(named). Cancel the bounce in Logic, then delete that file."
        }
        let kept = files.filter { (try? fm.removeItem(atPath: $0)) == nil }
        if !kept.isEmpty { return "Could not delete the unfinished \(kept.joined(separator: ", "))." }
        return files.isEmpty ? "No unfinished file was left behind." : "Deleted the unfinished file."
    }

    var outputPath: String {
        (directory as NSString).appendingPathComponent("\(baseName).\(fileType.fileExtension)")
    }

    /// Parse and validate. Returns an error message on failure.
    static func parse(_ params: [String: String]) -> Result<BounceRequest, BounceError> {
        guard let rawDir = params["directory"], !rawDir.isEmpty else {
            return .failure(.init("'directory' is required"))
        }
        // The file system stops reading a path at a NUL, so the export could land on another file.
        for (key, text) in [("directory", rawDir), ("filename", params["filename"] ?? "")]
        where text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            return .failure(.init("'\(key)' must not contain control characters"))
        }
        let directory = (rawDir as NSString).expandingTildeInPath
        guard directory.hasPrefix("/") else {
            return .failure(.init("'directory' must be an absolute path"))
        }

        var fileType = FileType.wav
        if let raw = params["file_type"]?.lowercased(), !raw.isEmpty {
            let normalized = raw == "wave" ? "wav" : (raw == "aif" ? "aiff" : raw)
            guard let parsed = FileType(rawValue: normalized) else {
                return .failure(.init("'file_type' must be one of: wav, aiff, caf"))
            }
            fileType = parsed
        }

        guard var name = params["filename"]?.trimmingCharacters(in: .whitespaces), !name.isEmpty else {
            return .failure(.init("'filename' is required"))
        }
        guard !name.contains("/"), !name.contains(":"), name != ".", name != ".." else {
            return .failure(.init("'filename' must be a plain file name, not a path"))
        }
        let ext = (name as NSString).pathExtension.lowercased()
        if ["wav", "wave", "aif", "aiff", "caf"].contains(ext) {
            name = (name as NSString).deletingPathExtension
        }
        guard !name.isEmpty, name.count <= 200 else {
            return .failure(.init("'filename' must be 1–200 characters"))
        }

        var request = BounceRequest(directory: directory, baseName: name, fileType: fileType)

        if let raw = params["bit_depth"], !raw.isEmpty {
            guard let depth = Int(raw), bitDepths.contains(depth) else {
                return .failure(.init("'bit_depth' must be 16, 24 or 32 (32 = float)"))
            }
            request.bitDepth = depth
        }
        if let raw = params["sample_rate"], !raw.isEmpty {
            guard let rate = Int(raw), sampleRates.contains(rate) else {
                return .failure(.init("'sample_rate' must be one of \(sampleRates.map(String.init).joined(separator: ", "))"))
            }
            request.sampleRate = rate
        }
        if let raw = params["overwrite"], !raw.isEmpty {
            guard let flag = Bool(raw) else { return .failure(.init("'overwrite' must be true or false")) }
            request.overwrite = flag
        }
        if let raw = params["timeout_seconds"], !raw.isEmpty {
            guard let seconds = Double(raw), seconds >= 5, seconds <= 3_600 else {
                return .failure(.init("'timeout_seconds' must be between 5 and 3600"))
            }
            request.timeoutSeconds = seconds
        }
        return .success(request)
    }
}

struct BounceError: Error, Equatable, Sendable {
    let message: String
    init(_ message: String) { self.message = message }
}

/// Which setting a popup in the Bounce dialog controls, inferred from its
/// current value. The popups carry no AX description, and their neighbouring
/// labels are localized, but these values read the same in every language.
enum BouncePopupKind: Equatable {
    case fileType, bitDepth, sampleRate, format, other

    static func classify(value: String?) -> BouncePopupKind {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else {
            return .other
        }
        if BounceRequest.FileType.allCases.contains(where: {
            $0.popupTitle.caseInsensitiveCompare(value) == .orderedSame
        }) {
            return .fileType
        }
        if value.range(of: "kHz", options: .caseInsensitive) != nil { return .sampleRate }
        if AXLabels.interleaved.matches(value) || AXLabels.split.matches(value) { return .format }
        if let number = leadingNumber(value), [8.0, 16.0, 20.0, 24.0, 32.0].contains(number) {
            return .bitDepth
        }
        return .other
    }

    /// Does a popup menu item title match the requested value for this kind?
    static func title(_ title: String, matches kind: BouncePopupKind, request: BounceRequest) -> Bool {
        switch kind {
        case .fileType:
            return title.caseInsensitiveCompare(request.fileType.popupTitle) == .orderedSame
        case .bitDepth:
            guard let depth = request.bitDepth, let number = leadingNumber(title) else { return false }
            return number == Double(depth)
        case .sampleRate:
            guard let rate = request.sampleRate, let number = leadingNumber(title),
                  title.range(of: "kHz", options: .caseInsensitive) != nil else { return false }
            return abs(number * 1_000 - Double(rate)) < 1
        case .format:
            return AXLabels.interleaved.matches(title)
        case .other:
            return false
        }
    }

    static func leadingNumber(_ text: String) -> Double? {
        let digits = text.trimmingCharacters(in: .whitespaces).prefix { $0.isNumber || $0 == "." }
        return Double(digits)
    }
}

/// Drives Logic Pro's Bounce dialog and the save panel that follows it.
///
/// Expects the Bounce dialog to have been opened already (Cmd+B). Every step
/// locates controls by role, AX identifier or value rather than by localized
/// text, so the flow works in any UI language.
enum AXBounce {
    static func run(params: [String: String]) async -> ChannelResult {
        let request: BounceRequest
        switch BounceRequest.parse(params) {
        case .success(let parsed): request = parsed
        case .failure(let error): return .error(error.message)
        }
        do {
            guard let projectPath = params["project_path"] else { throw BounceError("Missing project identity") }
            let audio = try await run(request, projectPath: projectPath)
            let path = request.outputPath
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0
            let json: [String: Any] = [
                "path": path, "bytes": size, "duration_seconds": (audio.seconds * 1_000).rounded() / 1_000,
                "sample_rate": Int(audio.sampleRate), "bit_depth": audio.bitDepth,
                "note": "The length was not compared with the project's bounce range.",
            ]
            let data = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .withoutEscapingSlashes])
            return .success(String(decoding: data, as: UTF8.self))
        } catch let error as BounceError {
            return .terminal("Bounce failed: \(error.message)")
        } catch {
            return .error("Bounce failed: \(error)")
        }
    }

    static func run(_ request: BounceRequest, projectPath: String) async throws -> ExportedAudio {
        guard let pid = ProcessUtils.logicProPID() else { throw BounceError("Logic Pro is not running") }
        let app = AXHelpers.axApp(pid: pid)
        if let problem = request.preflight() {
            if let dialog = bounceDialog(app) { cancelDialog(dialog) }
            throw problem
        }

        // 1. Bounce dialog.
        guard let dialog = await AXHelpers.poll(seconds: 5, { bounceDialog(app) }) else {
            throw BounceError("the Bounce dialog did not appear (focused window: \(focusedTitle(app)))")
        }
        let okButton: AXUIElement
        do {
            try requireProject(projectPath, app: app)
            try await configure(dialog: dialog, request: request)
            guard let button = defaultButton(of: dialog) else {
                throw BounceError("cannot find the Bounce dialog's OK button")
            }
            okButton = button
        } catch {
            cancelDialog(dialog)
            throw error
        }
        guard AXHelpers.performAction(okButton, kAXPressAction) else { throw BounceError("Could not confirm the Bounce dialog") }

        // 2. Save panel.
        guard let panel = await AXHelpers.poll(seconds: 5, { savePanel(app) }) else {
            if let remaining = bounceDialog(app), CFEqual(remaining, dialog) { cancelDialog(remaining) }
            throw BounceError("the save panel did not appear")
        }
        let staged = request.staged()
        var saved = false
        var otherFolder: String?
        do {
            otherFolder = try await choose(directory: staged.directory, in: panel)
            guard let nameField = AXHelpers.findDescendant(
                of: panel, identifier: "saveAsNameTextField", maxDepth: 6
            ) else { throw BounceError("cannot find the file name field") }
            AXHelpers.setAttribute(nameField, kAXValueAttribute, staged.baseName as CFString)
            guard await AXHelpers.poll(seconds: 2, {
                AXHelpers.getValue(nameField) as? String == staged.baseName ? true : nil
            }) != nil else { throw BounceError("Could not confirm the export filename") }
            guard let save = AXHelpers.findDescendant(of: panel, identifier: "OKButton", maxDepth: 6) else {
                throw BounceError("cannot find the save panel's Bounce button")
            }
            try requireProject(projectPath, app: app)
            guard AXHelpers.performAction(save, kAXPressAction) else { throw BounceError("Could not confirm Save") }
            saved = true
            let path = try await waitForOutput(request: staged, app: app, projectPath: projectPath)
            do {
                return try request.publish(staged: path)
            } catch let error as POSIXError {
                saved = false  // a complete export is worth keeping
                throw BounceError("Completed export at \(path), but could not publish to \(request.outputPath): \(error.localizedDescription)")
            }
        } catch {
            guard saved else {
                cancel(panel)
                throw error
            }
            let reason = (error as? BounceError)?.message ?? (error is CancellationError ? "cancelled" : "\(error)")
            if let otherFolder, staged.stagedFiles().isEmpty {
                let name = (staged.outputPath as NSString).lastPathComponent
                throw BounceError("\(reason). Logic's save panel showed the folder as '\(otherFolder)', so the export may be there, named \(name)")
            }
            let outcome = stopRender(of: staged, app: app, projectPath: projectPath)
            let state = switch outcome {
            case .stopped: "Logic's render was stopped. "
            case .alreadyFinished: "Logic was not rendering any more. "
            case .stillRendering: ""
            }
            throw BounceError("\(reason). \(state)" + staged.discardStaged(stillRendering: outcome == .stillRendering))
        }
    }

    /// Refuse to go on when Logic's front project is not the one the bounce was asked for.
    static func requireProject(_ path: String, app: AXUIElement) throws {
        if let main = AXLogicProElements.mainWindow() {
            if AXLogicProElements.documentURL(of: main)?.path == path { return }
        } else {
            // With a dialog in front Logic may name no main window. One open project is still certain.
            let windows: [AXUIElement] = AXHelpers.getAttribute(app, kAXWindowsAttribute) ?? []
            let open = Set(windows.compactMap { AXLogicProElements.documentURL(of: $0)?.path })
            if open == [path] { return }
        }
        throw BounceError("could not confirm that \(path) is still Logic's front project, so nothing was bounced")
    }

    /// End the render that writes the staged file. Its progress window has no button, only the text
    /// "To cancel, press Command-Period (⌘-.)" (measured on Logic 13).
    private static func stopRender(of staged: BounceRequest, app: AXUIElement, projectPath: String) -> RenderStop.Outcome {
        RenderStop.run(
            look: {
                let look = AXReadBudget.run(seconds: 8) { () -> RenderStop.Look<AXUIElement> in
                    if let window = progressWindow(app) { return staged.stagedFiles().isEmpty ? .unclear : .rendering(window) }
                    return projectWindowRestored(app, projectPath: projectPath) ? .idle : .unclear
                }
                return (try? look.get()) ?? .unclear
            },
            files: {
                staged.stagedFiles().reduce(into: [:]) { sizes, path in
                    sizes[path] = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0
                }
            },
            cancel: { window in
                if !ProcessUtils.isLogicProFrontmost {
                    _ = ProcessUtils.activateLogicPro()
                    usleep(300_000)
                }
                guard let shown: AXUIElement = AXHelpers.getAttribute(app, kAXFocusedWindowAttribute), CFEqual(shown, window),
                      let pid = ProcessUtils.logicProPID() else { return false }
                return (try? postKeyToFrontmost(47, flags: [.maskCommand], onlyTo: pid)) != nil // Period
            }
        )
    }

    /// The modal window Logic shows while it renders. Logic renders one bounce at a time, and takes up to
    /// half a second to answer each read meanwhile (measured on Logic 13), so this asks as little as it can.
    private static func progressWindow(_ app: AXUIElement) -> AXUIElement? {
        let focused: AXUIElement? = AXHelpers.getAttribute(app, kAXFocusedWindowAttribute)
        guard let window = focused, AXHelpers.getAttribute(window, kAXModalAttribute) == true else { return nil }
        var hasBar = false
        for part in AXHelpers.getChildren(window) {
            let read = AXSnapshot.read(part, depth: 0)
            hasBar = hasBar || read.role == kAXProgressIndicatorRole
            if hasBar, (read.value as? String)?.contains("⌘-.") == true { return window }
        }
        return nil
    }

    // MARK: - Dialog

    /// The focused window, unless it is a project window: this runs every 100 ms while a dialog
    /// opens, and a project window holds the whole Browser, track area and Mixer.
    private static func focusedDialog(_ app: AXUIElement) -> AXUIElement? {
        guard let window: AXUIElement = AXHelpers.getAttribute(app, kAXFocusedWindowAttribute),
              AXHelpers.getSubrole(window) != kAXStandardWindowSubrole || AXLogicProElements.documentURL(of: window) == nil
        else { return nil }
        return window
    }

    /// The focused window when it is the Bounce dialog: the one with a table of
    /// destination checkboxes identified "enable".
    static func bounceDialog(_ app: AXUIElement) -> AXUIElement? {
        guard let window = focusedDialog(app) else { return nil }
        let hasDestinations = AXHelpers.findDescendant(
            of: window, role: kAXCheckBoxRole, identifier: "enable", maxDepth: 6
        ) != nil
        return hasDestinations ? window : nil
    }

    static func configure(dialog: AXUIElement, request: BounceRequest) async throws {
        // Destinations: row 0 is PCM; turn it on and every other destination off,
        // so exactly one file is written.
        guard let table = AXHelpers.findDescendant(of: dialog, role: kAXTableRole, maxDepth: 3) else {
            throw BounceError("cannot find the destination list")
        }
        let rows = AXHelpers.getChildren(table).filter { AXHelpers.getRole($0) == kAXRowRole }
        guard !rows.isEmpty else { throw BounceError("the destination list is empty") }
        for (index, row) in rows.enumerated() {
            guard let box = AXHelpers.findDescendant(
                of: row, role: kAXCheckBoxRole, identifier: "enable", maxDepth: 3
            ) else { throw BounceError("Cannot read destination checkbox") }
            let want = index == 0
            if AXValueExtractors.extractCheckboxState(box) != want {
                AXHelpers.performAction(box, kAXPressAction)
                let settled = await AXHelpers.poll(seconds: 2) {
                    AXValueExtractors.extractCheckboxState(box) == want ? true : nil
                }
                guard settled != nil else {
                    throw BounceError("could not turn destination \(index) \(want ? "on" : "off")")
                }
            }
        }
        // Show the PCM settings.
        AXHelpers.setAttribute(rows[0], kAXSelectedAttribute, kCFBooleanTrue)

        func popup(_ kind: BouncePopupKind) async -> AXUIElement? {
            await AXHelpers.poll(seconds: 2) {
                AXHelpers.findAllDescendants(of: dialog, role: kAXPopUpButtonRole, maxDepth: 4)
                    .first { BouncePopupKind.classify(value: AXHelpers.getValue($0) as? String) == kind }
            }
        }

        try await select(.fileType, on: popup(.fileType), request: request)
        // Split writes one file per channel under other names, so the staged file would never appear.
        if let format = await popup(.format) {
            try await select(.format, on: format, request: request)
        } else {
            Log.warn("Cannot read the bounce Format popup in this language; it must be Interleaved", subsystem: "ax")
        }
        if request.bitDepth != nil { try await select(.bitDepth, on: popup(.bitDepth), request: request) }
        if request.sampleRate != nil { try await select(.sampleRate, on: popup(.sampleRate), request: request) }
    }

    static func select(_ kind: BouncePopupKind, on popup: AXUIElement?, request: BounceRequest) async throws {
        guard let popup else { throw BounceError("cannot find the \(kind) popup") }
        let current = AXHelpers.getValue(popup) as? String ?? ""
        if BouncePopupKind.title(current, matches: kind, request: request) { return }

        var items: [AXUIElement] = []
        for _ in 0..<2 {
            if AXHelpers.findChild(of: popup, role: kAXMenuRole) == nil {
                guard AXHelpers.performAction(popup, kAXPressAction) else { throw BounceError("cannot open the \(kind) menu") }
            }
            if let options = await AXHelpers.poll(seconds: 2, { () -> [AXUIElement]? in
                let found = AXHelpers.findAllDescendants(of: popup, role: kAXMenuItemRole, maxDepth: 3)
                return found.isEmpty ? nil : found
            }) {
                items = options
                break
            }
        }
        guard let item = items.first(where: {
            BouncePopupKind.title(AXHelpers.getTitle($0) ?? "", matches: kind, request: request)
        }) else {
            AXHelpers.performAction(popup, kAXCancelAction)
            let titles = items.compactMap { AXHelpers.getTitle($0) }.filter { !$0.isEmpty }
            throw BounceError("no \(kind) option matches the request (options: \(titles.joined(separator: ", ")))")
        }
        guard AXHelpers.performAction(item, kAXPressAction) else { throw BounceError("cannot select the requested \(kind)") }
        // The popup's AXValue updates asynchronously after the menu closes.
        let settled = await AXHelpers.poll(seconds: 2) { () -> Bool? in
            let value = AXHelpers.getValue(popup) as? String ?? ""
            return BouncePopupKind.title(value, matches: kind, request: request) && AXHelpers.findChild(of: popup, role: kAXMenuRole) == nil ? true : nil
        }
        guard settled != nil else {
            let after = AXHelpers.getValue(popup) as? String ?? ""
            throw BounceError("\(kind) is \"\(after)\" after selecting it")
        }
    }

    static func cancelDialog(_ window: AXUIElement) {
        if let button: AXUIElement = AXHelpers.getAttribute(window, kAXCancelButtonAttribute) {
            AXHelpers.performAction(button, kAXPressAction)
        }
    }

    static func defaultButton(of window: AXUIElement) -> AXUIElement? {
        if let button: AXUIElement = AXHelpers.getAttribute(window, kAXDefaultButtonAttribute) {
            return button
        }
        return AXHelpers.findDescendant(of: window, role: kAXButtonRole, title: AXLabels.ok, maxDepth: 2)
    }

    // MARK: - Save panel

    static func savePanel(_ app: AXUIElement) -> AXUIElement? {
        guard let window = focusedDialog(app) else { return nil }
        if AXHelpers.getIdentifier(window) == "save-panel" { return window }
        return AXHelpers.findDescendant(
            of: window, role: kAXTextFieldRole, identifier: "saveAsNameTextField", maxDepth: 6
        ) != nil ? window : nil
    }

    /// Point the save panel at `directory` with the standard Go To Folder sheet (Cmd+Shift+G).
    /// Returns the folder name the panel shows when it is not the expected one.
    static func choose(directory: String, in panel: AXUIElement) async throws -> String? {
        guard await ProcessUtils.ensureLogicFrontmost() else { throw BounceError(ProcessUtils.notInFront) }
        try await Task.sleep(for: .milliseconds(150))
        try postKeyToFrontmost(5, flags: [.maskCommand, .maskShift]) // G
        guard let field = await AXHelpers.poll(seconds: 3, {
            AXHelpers.findDescendant(of: panel, identifier: "PathTextField", maxDepth: 4)
        }) else {
            throw BounceError("the Go To Folder sheet did not open")
        }
        AXHelpers.setAttribute(field, kAXValueAttribute, directory as CFString)
        guard await AXHelpers.poll(seconds: 2, {
            AXHelpers.getValue(field) as? String == directory ? true : nil
        }) != nil else { throw BounceError("Could not confirm the destination folder") }
        try await Task.sleep(for: .milliseconds(300))
        try postKeyToFrontmost(36, flags: []) // Return
        let closed = await AXHelpers.poll(seconds: 3) {
            AXHelpers.findDescendant(of: panel, identifier: "GoToWindow", maxDepth: 2) == nil ? true : nil
        }
        guard closed != nil else { throw BounceError("the Go To Folder sheet did not close") }

        // Confirm the panel landed in the folder: the "Where" popup shows its display name.
        if let whereButton = AXHelpers.findDescendant(of: panel, identifier: "where popup", maxDepth: 4),
           let shown = AXHelpers.getValue(whereButton) as? String {
            let expected = FileManager.default.displayName(atPath: directory)
            let plain = (directory as NSString).lastPathComponent
            // displayName is localized for this process, which may differ from
            // Logic's UI language, so a mismatch is only logged. The path itself was
            // read back above, and only a file in `directory` counts as the result.
            if shown != expected && shown != plain {
                Log.warn("Save panel shows \"\(shown)\"; expected \(directory)", subsystem: "ax")
                return shown
            }
        }
        return nil
    }

    static func cancel(_ panel: AXUIElement) {
        if let button = AXHelpers.findDescendant(of: panel, identifier: "CancelButton", maxDepth: 6) {
            AXHelpers.performAction(button, kAXPressAction)
        }
    }

    // MARK: - Completion

    /// Wait until the bounced file exists, has stopped growing, and Logic's
    /// progress window is gone (the main window has focus again).
    static func waitForOutput(request: BounceRequest, app: AXUIElement, projectPath: String) async throws -> String {
        let deadline = Date().addingTimeInterval(request.timeoutSeconds)
        var lastSize: Int64 = -1
        var stableSince: Date?
        while Date() < deadline {
            try await Task.sleep(for: .milliseconds(500))
            let path = request.outputPath
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0
            if size > 0, size == lastSize {
                stableSince = stableSince ?? Date()
            } else {
                stableSince = nil
            }
            lastSize = size
            if let stableSince, Date().timeIntervalSince(stableSince) >= 1.5, projectWindowRestored(app, projectPath: projectPath) {
                return path
            }
        }
        throw BounceError("timed out after \(Int(request.timeoutSeconds))s waiting for \(request.outputPath)"
            + splitHint(written: request.stagedFiles(), expected: request.outputPath))
    }

    /// Only files under other names can be one file per channel.
    static func splitHint(written: [String], expected: String) -> String {
        guard !written.isEmpty, !written.contains(expected) else { return "" }
        return ". Logic wrote \(written.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")); "
            + "if that is one file per channel, set Format to Interleaved in the Bounce dialog"
    }

    static func projectWindowRestored(_ app: AXUIElement, projectPath: String) -> Bool {
        guard case .clear = AXLogicProElements.dialogScan(),
              let main = AXLogicProElements.mainWindow(),
              AXLogicProElements.documentURL(of: main)?.path == projectPath else { return false }
        if let focused: AXUIElement = AXHelpers.getAttribute(app, kAXFocusedWindowAttribute) {
            return CFEqual(focused, main)
        }
        return true
    }

    static func focusedTitle(_ app: AXUIElement) -> String {
        guard let window: AXUIElement = AXHelpers.getAttribute(app, kAXFocusedWindowAttribute) else { return "none" }
        return AXHelpers.getTitle(window) ?? AXHelpers.getDescription(window) ?? "untitled"
    }

    // MARK: - Utilities

    /// Post a keystroke through the HID event tap.
    ///
    /// The save panel is drawn by a separate system process
    /// (openAndSavePanelService), so events posted to Logic Pro's PID never
    /// reach it. A HID-level event goes to whatever is frontmost, so this
    /// refuses to post unless Logic Pro is the active app. Logic's own windows take events for its PID.
    static func postKeyToFrontmost(_ keyCode: CGKeyCode, flags: CGEventFlags, onlyTo pid: pid_t? = nil) throws {
        guard ProcessUtils.isLogicProFrontmost else {
            throw BounceError("Logic Pro is no longer the front app; not sending keystrokes elsewhere")
        }
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            throw BounceError("cannot create keyboard events")
        }
        down.flags = flags
        up.flags = flags
        for event in [down, up] {
            if let pid { event.postToPid(pid) } else { event.post(tap: .cghidEventTap) }
        }
    }
}
