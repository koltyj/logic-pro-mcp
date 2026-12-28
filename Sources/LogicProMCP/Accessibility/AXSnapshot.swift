import ApplicationServices

/// An element and what is under it, read with one round trip per element.
struct AXSnapshot {
    var element: AXUIElement
    var role: String?
    var description: String?
    var title: String?
    var identifier: String?
    var value: AnyObject?
    /// The value as Logic words it, such as "-0.1 dB".
    var valueDescription: String?
    var isSelected: Bool?
    var children: [AXSnapshot] = []
    /// False when Logic did not answer for the role, a label or the children, so something may be missing.
    var isComplete = true

    /// Description, falling back to title.
    var label: String? {
        if let description, !description.isEmpty { return description }
        return title
    }

    /// Everything below this element, in document order.
    var descendants: [AXSnapshot] {
        children.flatMap { [$0] + $0.descendants }
    }

    func descendants(role: String) -> [AXSnapshot] {
        descendants.filter { $0.role == role }
    }

    private static let attributes = [
        kAXRoleAttribute, kAXDescriptionAttribute, kAXTitleAttribute, kAXChildrenAttribute,
        kAXIdentifierAttribute, kAXValueAttribute, kAXSelectedAttribute,
        kAXValueDescriptionAttribute,
    ]

    static func read(_ element: AXUIElement, depth: Int) -> AXSnapshot {
        var snapshot = AXSnapshot(element: element)
        var copied: CFArray?
        let result = AXReadBudget.call {
            AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, AXCopyMultipleAttributeOptions(), &copied)
        }
        guard result == .success, let values = copied as? [AnyObject], values.count == attributes.count else {
            snapshot.isComplete = false
            return snapshot
        }
        var readings = values.map(reading)
        // A value of a type Logic never uses here is no answer either.
        for index in [0, 1, 2] {
            if case .value(let value) = readings[index], !(value is String) { readings[index] = .failed }
        }
        if case .value(let value) = readings[3], !(value is [AXUIElement]) { readings[3] = .failed }
        func value<T>(_ index: Int) -> T? {
            if case .value(let value) = readings[index] { return value as? T }
            return nil
        }
        func failed(_ index: Int) -> Bool {
            if case .failed = readings[index] { true } else { false }
        }
        snapshot.role = value(0)
        snapshot.description = value(1)
        snapshot.title = value(2)
        // A title matters only when there is no description to go by.
        let hasDescription = snapshot.description?.isEmpty == false
        snapshot.isComplete = !failed(0) && !failed(1) && !failed(3) && (hasDescription || !failed(2))
        snapshot.identifier = value(4)
        snapshot.value = value(5)
        snapshot.isSelected = (value(6) as NSNumber?)?.boolValue
        snapshot.valueDescription = value(7)
        if depth > 0, snapshot.role != kAXPopoverRole {
            let children: [AXUIElement] = value(3) ?? []
            snapshot.children = children.map { read($0, depth: depth - 1) }
        }
        return snapshot
    }

    /// Logic puts an AXError in the place of each attribute it could not give.
    private static func reading(_ value: AnyObject) -> Reading<AnyObject> {
        if CFGetTypeID(value) == CFNullGetTypeID() { return .absent }
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return .value(value) }
        let wrapped = value as! AXValue
        guard AXValueGetType(wrapped) == .axError else { return .value(value) }
        var error = AXError.failure
        AXValueGetValue(wrapped, .axError, &error)
        if error == .cannotComplete { AXReadBudget.noteTimeout() }
        return error == .noValue || error == .attributeUnsupported ? .absent : .failed
    }
}
