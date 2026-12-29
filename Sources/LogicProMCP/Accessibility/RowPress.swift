import ApplicationServices

/// Presses a control of a track. A control that was found earlier can belong to another track by now, so
/// it is found again after every wait, and nothing waits between finding it and the press.
enum RowPress {
    enum Outcome: Equatable {
        case already
        case done
        /// Nothing was pressed.
        case notSent(String)
        /// Pressed, but the control does not show the change.
        case unconfirmed

        var isSet: Bool { self == .already || self == .done }
    }

    static let unreachable = "something is covering it; close that and try again"

    /// - Parameters:
    ///   - ready: why to stop, for example because the project changed.
    ///   - find: the control in the row that shows this track now.
    ///   - pressStrip: press the same control on the track's Mixer strip. Logic handles that at once. A
    ///     click takes a moment to arrive, and the rows can move until then (measured on Logic 13).
    ///     Returns whether it was pressed. With `isAnyStrip`, other strips may have the same name.
    ///   - comeForward: bring Logic to the front, which a click needs. Returns why it could not.
    ///   - reach: where to click, when the element at that point is this control in this track's row.
    static func set<Control>(
        to wanted: Bool, isolation: isolated (any Actor)? = #isolation,
        ready: () async -> String?, find: () -> Control?, state: (Control) -> Bool?,
        pressStrip: (_ isAnyStrip: Bool) -> Bool, comeForward: () async -> String?,
        reach: (Control) -> CGPoint?, click: (CGPoint) -> Bool, reveal: (Control) -> Void,
        pause: (Double) async -> Void
    ) async -> Outcome {
        var problem = unreachable
        var isSent = false
        /// A stack that opens moves the rows a moment after its arrow turns, so a click waits until the
        /// control is in the same place twice.
        var last: CGPoint?
        for attempt in 0..<8 where !isSent {
            if attempt > 0 { await pause(0.1) }
            if let failure = await ready() { return .notSent(failure) }
            guard let control = find() else {
                problem = "could not find it in the track list"
                continue
            }
            guard let isOn = state(control) else {
                problem = "could not read it"
                continue
            }
            if isOn == wanted { return .already }
            if pressStrip(false) {
                isSent = true
                continue
            }
            if let failure = await comeForward() { return .notSent(failure) }

            // Nothing from here to the click waits.
            problem = unreachable
            guard let control = find(), state(control) == !wanted else { continue }
            guard let point = reach(control) else {
                last = nil
                reveal(control)
                continue
            }
            if point == last {
                guard click(point) else { return .notSent("the click could not be sent") }
                isSent = true
            }
            last = point
        }
        if !isSent, problem == unreachable {
            if let failure = await ready() { return .notSent(failure) }
            isSent = pressStrip(true)
        }
        guard isSent else { return .notSent(problem) }
        for _ in 0..<20 {
            if find().flatMap(state) == wanted { return .done }
            await pause(0.1)
        }
        return .unconfirmed
    }
}

/// A control in a track's row.
enum RowControl {
    case stackArrow, mute, solo, inputMonitoring, record

    private var labels: [AXLabel] {
        switch self {
        case .stackArrow: []
        case .mute: [AXLabels.mute]
        case .solo: [AXLabels.solo]
        case .inputMonitoring: [AXLabels.inputMonitoring]
        case .record: [AXLabels.recordEnable, AXLabels.record]
        }
    }

    /// The label of the same button on a Mixer strip.
    var stripLabel: AXLabel {
        switch self {
        case .stackArrow: AXLabels.trackStack
        case .mute: AXLabels.mute
        case .solo: AXLabels.solo
        case .inputMonitoring: AXLabels.stripMonitoring
        case .record: AXLabels.record
        }
    }

    /// The one-letter title of the button in older Logic versions.
    private var title: String? {
        switch self {
        case .mute: "M"
        case .solo: "S"
        case .record: "R"
        case .stackArrow, .inputMonitoring: nil
        }
    }

    func matches(_ control: AXSnapshot) -> Bool {
        switch control.role {
        case kAXDisclosureTriangleRole: self == .stackArrow
        case kAXCheckBoxRole: labels.contains { $0.matches(control.description) }
        case kAXButtonRole: labels.contains { $0.isPrefix(of: control.description) } || (title != nil && control.title == title)
        default: false
        }
    }

    func find(in row: AXSnapshot) -> AXSnapshot? {
        let found = row.descendants.filter(matches)
        return found.first { $0.role == kAXCheckBoxRole } ?? found.first
    }
}
