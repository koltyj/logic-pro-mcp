import ApplicationServices
import Foundation

/// Which project a Logic window belongs to.
struct ProjectIdentity: Equatable {
    let name: String
    let document: URL?
    var cacheKey: String { document?.path ?? name }

    /// Logic titles windows "<project> - <view>", for example "Song - Tracks".
    init?(title: String?, document: URL?) {
        self.document = document
        if let document {
            name = document.deletingPathExtension().lastPathComponent
        } else if let title, let separator = title.range(of: " - ", options: .backwards) {
            name = String(title[..<separator.lowerBound])
        } else {
            return nil
        }
    }

    /// Whether a window with this title and document belongs to this project, given the documents
    /// of Logic's other project windows (nil for one without a document).
    func owns(title: String?, document other: URL?, otherDocuments: [URL?]) -> Bool {
        if let document, let other { return document == other }
        if document != nil, !otherDocuments.isEmpty, otherDocuments.allSatisfy({ $0 == document }) { return true }
        let sharesName = otherDocuments.contains { other in
            guard let other else { return false }
            return other != document && other.deletingPathExtension().lastPathComponent == name
        }
        guard !sharesName else { return false }
        guard let title, title.hasPrefix(name + " - ") else { return false }
        return !title.dropFirst(name.count + 3).contains(" - ")
    }
}

/// AXUIElement is an immutable reference. The task carries the original window
/// through the router, including nested operations such as naming a new stack.
struct ProjectWindow: @unchecked Sendable {
    let window: AXUIElement
    let project: ProjectIdentity
    @TaskLocal static var target: ProjectWindow?
    static var trackWindow: AXUIElement? { target?.window ?? AXLogicProElements.mainWindow() }

    enum Failure: String, Error {
        case changed = "The project changed. Stopped to protect the other project."
        case unreadable = "Could not read the Logic Pro project window. Make sure a project is open."
        case notRunning = "Logic Pro is not running."
        case notTrusted = "Accessibility access is not granted. Enable it in System Settings > Privacy & Security > Accessibility."
        case cancelled = "Cancelled"
    }

    static func read() -> Result<ProjectWindow, Failure> {
        guard let window = AXLogicProElements.mainWindow() else {
            if !ProcessUtils.isLogicProRunning { return .failure(.notRunning) }
            if !PermissionChecker.checkAccessibility() { return .failure(.notTrusted) }
            return .failure(.unreadable)
        }
        guard let project = AXLogicProElements.projectIdentity(of: window) else { return .failure(.unreadable) }
        return .success(ProjectWindow(window: window, project: project))
    }

    static func checked(
        using readWindow: () async -> Result<ProjectWindow, Failure> = read, evenIfCancelled: Bool = false
    ) async throws(Failure) -> ProjectWindow {
        for attempt in 0...2 {
            if Task.isCancelled, !evenIfCancelled { throw .cancelled }
            if attempt > 0 {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { if !evenIfCancelled { throw .cancelled } }
            }
            switch await readWindow() {
            case .failure(.unreadable): continue
            case .failure(let failure): throw failure
            case .success(let current):
                guard let target else { return current }
                guard CFEqual(current.window, target.window) else { throw .changed }
                if target.project.document != nil && current.project.document == nil { continue }
                guard current.project == target.project else { throw .changed }
                return target
            }
        }
        throw .unreadable
    }

    static func writeError(
        using readWindow: () async -> Result<ProjectWindow, Failure> = read, evenIfCancelled: Bool = false
    ) async -> String? {
        guard target != nil else { return nil }
        do { _ = try await checked(using: readWindow, evenIfCancelled: evenIfCancelled) }
        catch { return error.rawValue }
        return nil
    }
}
