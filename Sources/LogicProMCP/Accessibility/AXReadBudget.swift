import ApplicationServices
import Foundation

/// One time limit for a group of Accessibility reads. Every read waits up to
/// `ServerConfig.axOperationTimeout` when Logic is stuck, so walking 200 tracks could block the
/// server for many minutes. The first timeout, or the end of the limit, makes every later read
/// in the group fail at once, and the group reports that instead of a partial answer.
final class AXReadBudget: @unchecked Sendable {
    enum Exhausted: Error, Equatable {
        case notResponding
        case tooSlow(seconds: Double)

        var message: String {
            switch self {
            case .notResponding: "Logic isn't responding. It may be busy or loading; try again in a moment."
            case .tooSlow(let seconds): "Logic took longer than \(Int(seconds)) seconds to answer, so the read was stopped."
            }
        }
    }

    @TaskLocal private static var current: AXReadBudget?

    private let seconds: Double
    private let deadline: Date
    private let now: () -> Date
    private let parent: AXReadBudget?
    private var exhausted: Exhausted?

    private init(seconds: Double, now: @escaping () -> Date) {
        self.seconds = seconds
        self.now = now
        deadline = now().addingTimeInterval(seconds)
        parent = Self.current
    }

    /// Run `body` under its own limit. A result that rests on a failed read is never returned.
    static func run<T>(
        seconds: Double, now: @escaping () -> Date = { Date() }, _ body: () -> T
    ) -> Result<T, Exhausted> {
        let budget = AXReadBudget(seconds: seconds, now: now)
        let value = $current.withValue(budget) { body() }
        return budget.exhausted.map(Result.failure) ?? .success(value)
    }

    /// Run a search that has no limit of its own under one, unless its caller already set one.
    static func search<T>(_ body: () -> T?) -> T? {
        guard current == nil else { return body() }
        return (try? run(seconds: 10, body).get()) ?? nil
    }

    /// Make one Accessibility call, or fail it without asking Logic when the limit is spent.
    static func call(_ body: () -> AXError) -> AXError {
        guard let current else { return body() }
        return current.isSpent ? .cannotComplete : current.note(body())
    }

    /// Whether the current limit is used up, so the next call would be skipped, not sent.
    static var isExhausted: Bool { current?.isSpent == true }

    /// Record a timeout that Logic reported for one attribute inside a larger answer.
    static func noteTimeout() {
        _ = current?.note(.cannotComplete)
    }

    private var isSpent: Bool {
        if exhausted != nil { return true }
        if parent?.isSpent == true {
            exhausted = parent?.exhausted
        } else if now() >= deadline {
            exhausted = .tooSlow(seconds: seconds)
        }
        return exhausted != nil
    }

    private func note(_ result: AXError) -> AXError {
        if result == .cannotComplete {
            exhausted = .notResponding
            _ = parent?.note(result)
        }
        return result
    }
}
