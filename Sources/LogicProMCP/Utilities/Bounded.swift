import Foundation

enum Bounded {
    /// Wait for a callback, but no longer than `seconds`. Nil when it never came.
    static func wait<T: Sendable>(
        seconds: Double, for start: (@escaping @Sendable (T) -> Void) -> Void
    ) async -> T? {
        await withCheckedContinuation { continuation in
            let once = OnceFlag()
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
                if once.tryConsume() { continuation.resume(returning: nil) }
            }
            start { value in
                if once.tryConsume() { continuation.resume(returning: value) }
            }
        }
    }
}
