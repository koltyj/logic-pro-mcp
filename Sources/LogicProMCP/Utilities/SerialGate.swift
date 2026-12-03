/// Runs async work one at a time, in arrival order. Track commands select
/// tracks and then act on the selection across several suspensions, so two
/// overlapping calls would otherwise act on each other's tracks.
actor SerialGate {
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var waitingCount: Int { waiters.count }

    /// Runs `work` in turn, or returns `cancelled` without running it if the
    /// caller's task was cancelled while it waited.
    func run<T: Sendable>(cancelled: @autoclosure () -> T, _ work: @Sendable () async -> T) async -> T {
        if busy {
            await withCheckedContinuation { waiters.append($0) }
        } else {
            busy = true
        }
        defer {
            if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
        }
        if Task.isCancelled { return cancelled() }
        return await work()
    }
}
