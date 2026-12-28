import ApplicationServices
import Foundation

/// Low-level wrappers around the macOS Accessibility (AX) API.
/// All functions are synchronous; they block briefly while the AX subsystem responds.
enum AXHelpers {
    /// Create an AXUIElement reference for a running application by PID.
    static func axApp(pid: pid_t) -> AXUIElement {
        _ = messagingTimeout
        return AXUIElementCreateApplication(pid)
    }

    /// Without a timeout one read of a busy Logic can block for minutes. Setting it on the
    /// system-wide element covers every Accessibility call in this process.
    private static let messagingTimeout: Void = {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), Float(ServerConfig.axOperationTimeout))
    }()

    /// Get a typed attribute value from an AX element.
    /// Returns nil on any error (element gone, attribute missing, type mismatch).
    static func getAttribute<T>(_ element: AXUIElement, _ attribute: String) -> T? {
        var value: AnyObject?
        let result = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard result == .success else { return nil }
        return value as? T
    }

    /// Whether Logic may have acted on a write or press. A timeout (kAXErrorCannotComplete) counts:
    /// a press that opens a dialog does not answer in time although Logic acted on it, and a busy
    /// Logic can apply a write late. Callers read the result back rather than send it again.
    static func mayHaveActed(_ result: AXError) -> Bool {
        result == .success || result == .cannotComplete
    }

    /// Set an attribute value on an AX element.
    /// False only when Logic refused it; see `mayHaveActed`.
    @discardableResult
    static func setAttribute(_ element: AXUIElement, _ attribute: String, _ value: CFTypeRef) -> Bool {
        mayHaveActed(AXUIElementSetAttributeValue(element, attribute as CFString, value))
    }

    /// Get the children of an AX element.
    static func getChildren(_ element: AXUIElement) -> [AXUIElement] {
        guard let children: CFArray = getAttribute(element, kAXChildrenAttribute) else {
            return []
        }
        var result: [AXUIElement] = []
        for i in 0..<CFArrayGetCount(children) {
            let ptr = CFArrayGetValueAtIndex(children, i)
            let child = unsafeBitCast(ptr, to: AXUIElement.self)
            result.append(child)
        }
        return result
    }

    /// Perform a named action on an AX element (e.g. kAXPressAction).
    /// False only when Logic refused it; see `mayHaveActed`.
    @discardableResult
    static func performAction(_ element: AXUIElement, _ action: String) -> Bool {
        mayHaveActed(AXUIElementPerformAction(element, action as CFString))
    }

    /// Get the role string of an element (e.g. "AXButton", "AXSlider").
    static func getRole(_ element: AXUIElement) -> String? {
        getAttribute(element, kAXRoleAttribute)
    }

    /// Get the title of an element.
    static func getTitle(_ element: AXUIElement) -> String? {
        getAttribute(element, kAXTitleAttribute)
    }

    /// Subrole, e.g. AXStandardWindow. Distinguishes a project window from a
    /// plugin editor or a dialog, which share the AXWindow role.
    static func getSubrole(_ element: AXUIElement) -> String? {
        getAttribute(element, kAXSubroleAttribute)
    }

    /// Get the identifier of an element.
    static func getIdentifier(_ element: AXUIElement) -> String? {
        getAttribute(element, kAXIdentifierAttribute)
    }

    /// Find a child element matching optional criteria.
    /// Searches direct children only (not recursive) for performance.
    static func findChild(
        of element: AXUIElement,
        role: String? = nil,
        title: String? = nil,
        identifier: String? = nil,
        description: String? = nil
    ) -> AXUIElement? {
        let children = getChildren(element)
        for child in children {
            if let role, getRole(child) != role { continue }
            if let title, getTitle(child) != title { continue }
            if let identifier, getIdentifier(child) != identifier { continue }
            if let description, getDescription(child) != description { continue }
            return child
        }
        return nil
    }

    /// Recursive version of findChild. Searches the entire subtree via DFS.
    /// Use sparingly — deep trees can be slow.
    static func findDescendant(
        of element: AXUIElement,
        role: String? = nil,
        title: String? = nil,
        identifier: String? = nil,
        description: String? = nil,
        maxDepth: Int = 10
    ) -> AXUIElement? {
        guard maxDepth > 0 else { return nil }
        let children = getChildren(element)
        for child in children {
            let roleMatch = role == nil || getRole(child) == role
            let titleMatch = title == nil || getTitle(child) == title
            let idMatch = identifier == nil || getIdentifier(child) == identifier
            let descriptionMatch = description == nil || getDescription(child) == description
            if roleMatch && titleMatch && idMatch && descriptionMatch {
                return child
            }
            if let found = findDescendant(
                of: child, role: role, title: title, identifier: identifier, description: description,
                maxDepth: maxDepth - 1
            ) {
                return found
            }
        }
        return nil
    }

    /// Find a direct child whose AXDescription matches any spelling of `label`.
    static func findChild(
        of element: AXUIElement,
        role: String? = nil,
        description label: AXLabel
    ) -> AXUIElement? {
        getChildren(element).first { child in
            (role == nil || getRole(child) == role) && label.matches(getDescription(child))
        }
    }

    /// Recursive search for an element whose AXDescription matches any spelling of `label`.
    static func findDescendant(
        of element: AXUIElement,
        role: String? = nil,
        description label: AXLabel,
        maxDepth: Int = 10
    ) -> AXUIElement? {
        findDescendant(of: element, maxDepth: maxDepth) { child in
            (role == nil || getRole(child) == role) && label.matches(getDescription(child))
        }
    }

    /// Recursive search for an element whose AXTitle matches any spelling of `label`.
    static func findDescendant(
        of element: AXUIElement,
        role: String? = nil,
        title label: AXLabel,
        maxDepth: Int = 10
    ) -> AXUIElement? {
        findDescendant(of: element, maxDepth: maxDepth) { child in
            (role == nil || getRole(child) == role) && label.matches(getTitle(child))
        }
    }

    /// Depth-first search with an arbitrary predicate.
    static func findDescendant(
        of element: AXUIElement,
        maxDepth: Int = 10,
        where predicate: (AXUIElement) -> Bool
    ) -> AXUIElement? {
        guard maxDepth > 0 else { return nil }
        for child in getChildren(element) {
            if predicate(child) { return child }
            if let found = findDescendant(of: child, maxDepth: maxDepth - 1, where: predicate) {
                return found
            }
        }
        return nil
    }

    /// Collect all descendants matching criteria. Useful for enumerating track headers, etc.
    static func findAllDescendants(
        of element: AXUIElement,
        role: String? = nil,
        maxDepth: Int = 5
    ) -> [AXUIElement] {
        var results: [AXUIElement] = []
        collectDescendants(of: element, role: role, maxDepth: maxDepth, into: &results)
        return results
    }

    private static func collectDescendants(
        of element: AXUIElement,
        role: String?,
        maxDepth: Int,
        into results: inout [AXUIElement]
    ) {
        guard maxDepth > 0 else { return }
        let children = getChildren(element)
        for child in children {
            if role == nil || getRole(child) == role {
                results.append(child)
            }
            collectDescendants(of: child, role: role, maxDepth: maxDepth - 1, into: &results)
        }
    }

    /// Get the number of children without allocating the full array.
    static func getChildCount(_ element: AXUIElement) -> Int? {
        var count: CFIndex = 0
        let result = AXUIElementGetAttributeValueCount(element, kAXChildrenAttribute as CFString, &count)
        guard result == .success else { return nil }
        return count
    }

    /// Get the value of an element (kAXValueAttribute).
    static func getValue(_ element: AXUIElement) -> AnyObject? {
        var value: AnyObject?
        let result = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value)
        guard result == .success else { return nil }
        return value
    }

    /// Screen frame from AXPosition and AXSize.
    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let positionValue: AXValue = getAttribute(element, kAXPositionAttribute),
              let sizeValue: AXValue = getAttribute(element, kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue, .cgPoint, &origin),
              AXValueGetValue(sizeValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// Re-run `probe` every 100 ms until it returns a value or `seconds` pass.
    /// Logic Pro applies many AX actions asynchronously, so a value read
    /// straight after a press is often the old one.
    static func poll<T>(seconds: Double, isolation: isolated (any Actor)? = #isolation, _ probe: () -> T?) async -> T? {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            if let value = probe() { return value }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return nil }
        } while Date() < deadline && !Task.isCancelled
        return probe()
    }

    /// Get the on-screen position of an element (kAXPositionAttribute).
    static func getPosition(_ element: AXUIElement) -> CGPoint? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &value) == .success,
              let axValue = value, CFGetTypeID(axValue) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(axValue as! AXValue, .cgPoint, &point) else { return nil }
        return point
    }

    /// Get the description of an element (kAXDescriptionAttribute).
    static func getDescription(_ element: AXUIElement) -> String? {
        getAttribute(element, kAXDescriptionAttribute)
    }
}
