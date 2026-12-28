import ApplicationServices

/// Flattening a summing stack deletes its channel strip and plug-ins, so "folder" needs proof.
enum StackKind: String {
    case folder, summing

    /// The controls in one track header.
    struct Row {
        var isComplete = true
        var hasVolume = false
        var hasPan = false
        /// A slider that is neither volume nor a recognized pan knob.
        var hasUnknownSlider = false
        /// Record Enable or Input Monitoring.
        var canRecord = false
        var height: CGFloat = 0
    }

    /// What a stack's own header shows. A summing stack has a pan knob, Record Enable and Input
    /// Monitoring; a folder stack has none of them (measured on Logic 13). A missing knob proves
    /// nothing by itself, because Logic can hide pan in every header, so another header that is no
    /// taller has to show one. Nil when the header does not settle it.
    static func of(_ row: Row, among others: [Row]) -> StackKind? {
        if row.hasPan || row.canRecord { return .summing }
        guard row.isComplete, row.hasVolume, !row.hasUnknownSlider else { return nil }
        return others.contains { $0.hasVolume && $0.hasPan && $0.height <= row.height } ? .folder : nil
    }

    /// For a list of nothing but folder stacks, where no header shows a pan knob: every strip with a
    /// track stack button is a folder's, and other strips do show pan. Which strip belongs to which
    /// stack does not matter then.
    static func ifEveryStackIsAFolder(stackCount: Int, stackStrips: [StackKind?], otherStripsShowPan: Bool) -> StackKind? {
        guard stackCount > 0, stackStrips.count >= stackCount, otherStripsShowPan,
              stackStrips.allSatisfy({ $0 == .folder }) else { return nil }
        return .folder
    }
}

extension StackKind.Row {
    init(_ header: AXSnapshot) {
        let controls = header.children
        let sliders = controls.filter { $0.role == kAXSliderRole }
        isComplete = header.isComplete && !controls.isEmpty && controls.allSatisfy(\.isComplete)
        hasVolume = sliders.contains { AXLabels.volume.matches($0.description) }
        // The header's pan knob has no description; its value reads "0 Pan" (Logic 13).
        hasPan = sliders.contains { AXLabels.pan.isSuffix(of: $0.valueDescription) }
        hasUnknownSlider = sliders.contains {
            !AXLabels.volume.matches($0.description) && !AXLabels.pan.isSuffix(of: $0.valueDescription)
        }
        canRecord = controls.contains {
            AXLabels.recordEnable.matches($0.description) || AXLabels.inputMonitoring.matches($0.description)
        }
        height = AXHelpers.frame(header.element)?.height ?? 0
    }
}
