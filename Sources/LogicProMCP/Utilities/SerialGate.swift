/// Runs async work one at a time, in arrival order. Track commands select
/// tracks and then act on the selection across several suspensions, so two
/// overlapping calls would otherwise act on each other's tracks.
actor SerialGate {
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func run<T: Sendable>(_ work: @Sendable () async -> T) async -> T {
        if busy {
            await withCheckedContinuation { waiters.append($0) }
        } else {
            busy = true
        }
        defer {
            if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
        }
        return await work()
    }
}
