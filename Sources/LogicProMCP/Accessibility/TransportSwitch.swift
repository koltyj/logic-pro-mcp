import Foundation

/// Turns one of Logic's transport states (playing, recording) on or off and
/// confirms it from Logic's own button state.
///
/// MMC and keyboard shortcuts are sent blind: Logic ignores MMC unless it is set
/// up to receive it, and a shortcut goes to whatever has focus. Logic 13's Play
/// and Record are AXCheckBoxes whose value is 1 while active, so a press can be
/// read back. Nothing is pressed when Logic already shows the requested state,
/// because pressing Stop while stopped moves the playhead to the start.
enum TransportSwitch {
    enum Outcome: Equatable {
        /// Logic already showed the requested state; nothing was pressed.
        case already
        /// Pressed, and Logic now shows the requested state.
        case changed
        case unconfirmed(String)
        case failed(String)
    }

    static func active(play: Bool?, record: Bool?) -> Bool? {
        if play == true || record == true { return true }
        return play == false && record == false ? false : nil
    }

    static func set(
        _ target: Bool,
        read: () -> Bool?,
        press: () -> Bool,
        settle: () -> Void = { Thread.sleep(forTimeInterval: 0.03) },
        seconds: Double = 2
    ) -> Outcome {
        guard let current = read() else {
            let reason = "Cannot read Logic's transport state, so nothing was pressed"
            return target ? .failed(reason) : .unconfirmed(reason)
        }
        if current == target { return .already }
        guard press() else { return .failed("Logic refused the button press") }
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            if read() == target { return .changed }
            settle()
        } while Date() < deadline
        return .unconfirmed("Could not confirm the change after the press. Check Logic before retrying.")
    }

    /// `what` names the state ("Playback", "Recording"); success only on Logic's readback.
    static func result(_ outcome: Outcome, what: String, target: Bool) -> ChannelResult {
        let state = target ? "on" : "off"
        switch outcome {
        case .already:
            return .success("\(what) was already \(state) in Logic; nothing pressed")
        case .changed:
            return .success("\(what) turned \(state) (read back from Logic)")
        case .unconfirmed(let reason):
            return .terminal("\(what): \(reason)")
        case .failed(let reason):
            return .error("\(what): \(reason)")
        }
    }
}
