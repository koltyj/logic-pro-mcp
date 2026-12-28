import ApplicationServices

/// One Accessibility read. `failed` (a timeout, a busy Logic, an element that is gone) is kept
/// apart from `absent`, so a control Logic did not report is never taken for one that isn't there.
enum Reading<Value> {
    case value(Value)
    case absent
    case failed
}

extension AXHelpers {
    static func read<T>(_ element: AXUIElement, _ attribute: String) -> Reading<T> {
        var value: AnyObject?
        switch AXUIElementCopyAttributeValue(element, attribute as CFString, &value) {
        case .success: return (value as? T).map(Reading.value) ?? .failed
        case .noValue, .attributeUnsupported: return .absent
        default: return .failed
        }
    }
}
