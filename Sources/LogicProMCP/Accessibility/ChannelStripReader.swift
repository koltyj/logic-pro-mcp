import ApplicationServices

/// Decides what a channel strip is, and only from a complete read. Closures so tests can fake Logic.
struct ChannelStripReader<Element> {
    let children: (Element) -> Reading<[Element]>
    let role: (Element) -> Reading<String>
    let label: (Element) -> Reading<String>

    enum StackKind: String {
        case folder, summing
    }

    /// A summing stack has its own audio channel strip, with a pan control among the strip's
    /// children; a folder stack's strip has only level controls (measured on Logic 13).
    /// Nil when that cannot be settled. Flattening a summing stack deletes its plug-ins, so
    /// "folder" needs every child read, a volume fader recognized, and no pan control.
    func stackKind(of strip: Element) -> StackKind? {
        guard case .value(let controls) = children(strip) else { return nil }
        var hasFader = false
        var complete = true
        for control in controls {
            switch label(control) {
            case .value(let text) where AXLabels.pan.matches(text): return .summing
            case .value(let text): hasFader = hasFader || AXLabels.volumeFader.matches(text)
            case .absent: break
            case .failed: complete = false
            }
        }
        return complete && hasFader ? .folder : nil
    }

    enum Inserts {
        case loaded([(name: String, slot: Element, bypass: Element)])
        /// Logic hides names and bypass states while the insert area is collapsed.
        case hidden(Int)
        /// At least one control could not be read, so slot numbers cannot be trusted.
        case unreadable
    }

    /// Loaded inserts in child order. A slot is a group that carries a bypass checkbox; empty
    /// slots are bare buttons. When the insert area is collapsed (a short mixer pane), Logic
    /// still exposes the groups but labels each one with the generic "Audio Plug-in" text of
    /// the empty-slot button, and their checkbox values are meaningless.
    func inserts(of strip: Element) -> Inserts {
        guard case .value(let controls) = children(strip) else { return .unreadable }
        var buttonLabels = Set<String>()
        var slots: [(name: String, slot: Element, bypass: Element)] = []
        for control in controls {
            guard case .value(let kind) = role(control) else { return .unreadable }
            if kind == kAXButtonRole {
                switch label(control) {
                case .value(let text): buttonLabels.insert(text)
                case .absent: break
                case .failed: return .unreadable
                }
            }
            guard kind == kAXGroupRole else { continue }
            let parts: [Element]
            switch children(control) {
            case .value(let found): parts = found
            case .absent: continue
            case .failed: return .unreadable
            }
            var bypass: Element?
            for part in parts where bypass == nil {
                guard case .value(let kind) = role(part) else { return .unreadable }
                guard kind == kAXCheckBoxRole else { continue }
                switch label(part) {
                case .value(let text): if AXLabels.bypass.matches(text) { bypass = part }
                case .absent: break
                case .failed: return .unreadable
                }
            }
            guard let bypass else { continue }
            switch label(control) {
            case .value(let name): slots.append((name, control, bypass))
            case .absent: slots.append(("", control, bypass))
            case .failed: return .unreadable
            }
        }
        let hidden = slots.filter { $0.name.isEmpty || buttonLabels.contains($0.name) }.count
        return hidden > 0 ? .hidden(hidden) : .loaded(slots)
    }
}

extension ChannelStripReader where Element == AXUIElement {
    static var live: Self {
        Self(
            children: { AXHelpers.read($0, kAXChildrenAttribute) },
            role: { AXHelpers.read($0, kAXRoleAttribute) },
            label: { element in
                let description: Reading<String> = AXHelpers.read(element, kAXDescriptionAttribute)
                switch description {
                case .value(let text) where !text.isEmpty: return .value(text)
                case .failed: return .failed
                default: return AXHelpers.read(element, kAXTitleAttribute)
                }
            }
        )
    }
}
