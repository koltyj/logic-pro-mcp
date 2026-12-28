import ApplicationServices

/// What a track stack is, from its own track header.
///
/// The rule for "folder": the header shows nothing but the controls of a folder stack, and another
/// header that is no larger shows Volume, Pan and Record Enable. Anything else is refused. Do not
/// loosen it: flattening a summing stack deletes its channel strip and plug-ins, and a refusal costs
/// the user one click. Measured on Logic 13: a summing stack also has a pan knob, Record Enable and
/// Input Monitoring, but Logic can hide those in every header, and drops controls in small ones.
enum StackKind: String {
    case folder, summing

    enum Control {
        /// Shown on every kind of track: name, focus, zoom, disclosure arrow, Mute and Solo.
        case common
        case volume, pan, recording
        /// Not recognized, or not fully read. It could be a pan control under another name.
        case unknown
    }

    struct Header {
        let controls: Set<Control>
        /// Nil when it could not be read.
        let size: CGSize?

        init(controls: Set<Control>, size: CGSize?) {
            self.controls = controls
            self.size = size.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
        }

        func fits(in other: Header) -> Bool {
            guard let size, let otherSize = other.size else { return false }
            return size.width <= otherSize.width && size.height <= otherSize.height
        }
    }

    static func of(_ stack: Header, among others: [Header]) -> Result<StackKind, AXFailure> {
        if !stack.controls.isDisjoint(with: [.pan, .recording]) { return .success(.summing) }
        guard stack.controls == [.common, .volume] else {
            return .failure(AXFailure("Its track header lacks Volume, or shows something this server does not recognize. "
                + "Show only Volume, Pan, Record Enable, Input Monitoring, Mute and Solo in Track > Configure Track Header."))
        }
        guard others.contains(where: { $0.controls.isSuperset(of: [.volume, .pan, .recording]) && $0.fits(in: stack) }) else {
            return .failure(AXFailure("No other track header of its size or smaller shows Volume, Pan and Record Enable. "
                + "Turn them on in Track > Configure Track Header, and keep an audio or instrument track visible."))
        }
        return .success(.folder)
    }
}

extension StackKind.Header {
    init(_ header: AXSnapshot, size: CGSize?) {
        var controls = Set(header.children.map(StackKind.Control.init))
        if !header.isComplete || !Self.hasKnownEnding(header.description) { controls.insert(.unknown) }
        self.init(controls: controls, size: size)
    }

    /// Logic labels a header "Track 2 “Sub 1”, mute". Other endings, such as ", no output", mean the
    /// track differs in a way that can change its controls.
    private static func hasKnownEnding(_ description: String?) -> Bool {
        guard let description, let nameEnd = description.lastIndex(of: "”") else { return false }
        return description[description.index(after: nameEnd)...].split(separator: ",").allSatisfy {
            let state = $0.trimmingCharacters(in: .whitespaces)
            return AXLabels.mute.matches(state) || AXLabels.solo.matches(state)
        }
    }
}

extension StackKind.Control {
    init(_ control: AXSnapshot) {
        // Volume and pan contain only their value indicator.
        let isReadable = control.isComplete && control.descendants.allSatisfy { $0.isComplete && $0.role == kAXValueIndicatorRole }
        let label = control.description
        switch control.role {
        case _ where !isReadable: self = .unknown
        case kAXDisclosureTriangleRole, kAXSplitterRole, kAXTextFieldRole: self = .common
        case kAXRadioButtonRole where AXLabels.hasFocus.matches(label): self = .common
        case kAXCheckBoxRole where AXLabels.mute.matches(label) || AXLabels.solo.matches(label): self = .common
        case kAXCheckBoxRole where AXLabels.recordEnable.matches(label) || AXLabels.inputMonitoring.matches(label): self = .recording
        case kAXSliderRole where AXLabels.volume.matches(label): self = .volume
        // The pan knob has no label; its value reads "0 Pan".
        case kAXSliderRole where AXLabels.pan.isSuffix(of: control.valueDescription): self = .pan
        default: self = .unknown
        }
    }
}
