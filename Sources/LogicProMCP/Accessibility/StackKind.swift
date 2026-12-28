import ApplicationServices

/// What a track stack is, from its own track header.
///
/// The rule for "folder": the header shows nothing but the controls of a folder stack, and another
/// header that is no larger shows Volume, Pan and Record Enable. Input Monitoring does not stand in
/// for Record Enable. Anything else is refused. Do not loosen it: a summing stack flattened or rebuilt
/// by mistake loses its grouping, and a refusal costs the user one click. (Its bus, plug-ins, fader,
/// sends and routing stay, and one Undo restores the group.) Measured on Logic 13: a summing stack also has a pan control, Record Enable and Input Monitoring, but Logic can hide
/// those in every header, and drops controls in small ones.
enum StackKind: String {
    case folder, summing

    enum Control {
        /// Shown on every kind of track: name, focus, zoom, Mute and Solo.
        case common
        case arrow, volume, pan, recordEnable, inputMonitoring
        /// Not recognized. It could be a pan control under another name.
        case unknown
    }

    struct Header {
        let controls: Set<Control>
        /// Nil when it could not be read.
        let size: CGSize?
        var isReadable = true
        /// What Logic calls the controls and track states this server does not know.
        var unknown: [String] = []

        init(controls: Set<Control>, size: CGSize?) {
            self.controls = controls
            self.size = size.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
        }

        func fits(in other: Header) -> Bool {
            guard let size, let otherSize = other.size else { return false }
            return size.width <= otherSize.width && size.height <= otherSize.height
        }
    }

    /// The other header must show all of these. A folder stack shows only Volume.
    private static let compared: [(control: Control, name: String)] = [
        (.volume, "Volume"), (.pan, "Pan"), (.recordEnable, "Record Enable"),
    ]

    /// Says the one thing to do next.
    struct Refusal: Error {
        let message: String
        /// The stack's own header looks like a folder's, and only the other headers fall short.
        let needsComparison: Bool
    }

    static func of(_ stack: Header, among others: [Header]) -> Result<StackKind, Refusal> {
        if !stack.controls.isDisjoint(with: [.pan, .recordEnable, .inputMonitoring]) { return .success(.summing) }
        func refuse(_ next: String, needsComparison: Bool = false) -> Result<StackKind, Refusal> {
            .failure(Refusal(message: next, needsComparison: needsComparison))
        }

        guard stack.isReadable, let size = stack.size else { return refuse("Logic did not answer for its whole track header. Try again.") }
        guard stack.controls.contains(.volume) else {
            // Logic 13 drops Volume and Pan from headers 14 points high or 219 wide, and shows Volume at 48 by 325.
            if size.height < 48 { return refuse("Make the tracks taller, until their headers show Volume and Pan, and try again.") }
            // Hiding Volume also makes the headers narrower, so the width does not tell the two apart.
            return refuse("Make the track headers wider, until they show Volume and Pan. If they stay hidden, "
                + "turn them on in Track > Configure Track Header. Then try again.")
        }
        guard stack.controls == [.common, .arrow, .volume], stack.unknown.isEmpty else {
            guard !stack.unknown.isEmpty else { return refuse("Logic did not answer for its whole track header. Try again.") }
            let names = stack.unknown.map { "\"\($0)\"" }.joined(separator: ", ")
            return refuse("Its track header also shows \(names), which this server does not know. Turn that off in Track > Configure Track Header and try again.")
        }
        if others.contains(where: { other in compared.allSatisfy { other.controls.contains($0.control) } && other.fits(in: stack) }) {
            return .success(.folder)
        }
        guard others.contains(where: { !$0.controls.contains(.arrow) }) else {
            return refuse("Open a stack or show an audio track, so there is another track header to compare with, and try again.", needsComparison: true)
        }
        let missing = compared.filter { item in !others.contains { $0.controls.contains(item.control) } }.map(\.name)
        guard missing.isEmpty else {
            return refuse("Turn on \(missing.joined(separator: " and ")) in Track > Configure Track Header and try again. If already on, show an audio track.", needsComparison: true)
        }
        return refuse("Make its track header as large as the audio tracks' headers and try again.", needsComparison: true)
    }
}

extension StackKind.Header {
    init(_ header: AXSnapshot, size: CGSize?) {
        self.init(controls: Set(header.children.map(StackKind.Control.init)), size: size)
        isReadable = header.isComplete && header.descendants.allSatisfy(\.isComplete)
        unknown = header.children.filter { StackKind.Control($0) == .unknown }.map { control in
            [control.label, control.role].compactMap { $0 }.first { !$0.isEmpty } ?? "a control without a name"
        }
            + Self.unknownStates(in: header.description)
    }

    /// Logic labels a header "Track 2 “Sub 1”, mute". Other states, such as "no output", mean the
    /// track differs in a way that can change its controls.
    private static func unknownStates(in description: String?) -> [String] {
        guard let description, let nameEnd = description.lastIndex(of: "”") else { return ["a track without a name"] }
        return description[description.index(after: nameEnd)...].split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !AXLabels.mute.matches($0) && !AXLabels.solo.matches($0) }
    }
}

extension StackKind.Control {
    init(_ control: AXSnapshot) {
        let label = control.description
        // Volume and pan contain only their value indicator.
        let isPlain = control.descendants.allSatisfy { $0.role == kAXValueIndicatorRole }
        switch control.role {
        case _ where !isPlain: self = .unknown
        case kAXDisclosureTriangleRole: self = .arrow
        case kAXSplitterRole, kAXTextFieldRole: self = .common
        case kAXRadioButtonRole where AXLabels.hasFocus.matches(label): self = .common
        case kAXCheckBoxRole where AXLabels.mute.matches(label) || AXLabels.solo.matches(label): self = .common
        case kAXCheckBoxRole where AXLabels.recordEnable.matches(label): self = .recordEnable
        case kAXCheckBoxRole where AXLabels.inputMonitoring.matches(label): self = .inputMonitoring
        case kAXSliderRole where AXLabels.volume.matches(label): self = .volume
        // The pan knob has no label; its value reads "0 Pan".
        case kAXSliderRole where AXLabels.pan.isSuffix(of: control.valueDescription): self = .pan
        default: self = .unknown
        }
    }
}
