import Foundation

/// Stops a render this server started and waits until Logic has ended it. It works without `await`,
/// because it also runs for a request that was cancelled, where every wait would end at once.
enum RenderStop {
    enum Look<Window> {
        /// The progress window of our own render. `cancel` returns whether the request was sent.
        case rendering(Window)
        /// The project window is in front again.
        case idle
        /// Another dialog is open, or Logic did not say.
        case unclear
    }

    enum Outcome: Equatable {
        case stopped
        case alreadyFinished
        case stillRendering
    }

    static func run<Window>(
        seconds: Double = 20, look: () -> Look<Window>, files: () -> [String: Int64], cancel: (Window) -> Bool,
        now: () -> Date = { Date() }, pause: (Double) -> Void = { usleep(UInt32($0 * 1_000_000)) }
    ) -> Outcome {
        let deadline = now().addingTimeInterval(seconds)
        var lastCancel: Date?
        var idleSince: Date?
        var written = files()
        while now() < deadline {
            let current = files()
            switch look() {
            case .rendering(let window):
                idleSince = nil
                if lastCancel.map({ now().timeIntervalSince($0) >= 2 }) ?? true, cancel(window) { lastCancel = now() }
            case .unclear: idleSince = nil
            case .idle:
                if current != written { idleSince = nil }
                let since = idleSince ?? now()
                idleSince = since
                // Between the save panel and the progress window there is a moment without either.
                if now().timeIntervalSince(since) >= (current.isEmpty && lastCancel == nil ? 3 : 0.7) {
                    return lastCancel == nil ? .alreadyFinished : .stopped
                }
            }
            written = current
            pause(0.1)
        }
        return .stillRendering
    }
}
