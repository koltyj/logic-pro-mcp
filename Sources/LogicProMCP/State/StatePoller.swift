import Foundation

/// Keeps the transport cache fresh in the background. Everything else is read from Logic when a
/// client asks, because reading tracks or the Mixer on a timer costs thousands of round trips.
actor StatePoller {
    private let channel: any Channel
    private let cache: StateCache
    private var pollingTask: Task<Void, Never>?

    init(channel: any Channel, cache: StateCache) {
        self.channel = channel
        self.cache = cache
    }

    /// Start the background polling loop.
    func start() {
        guard pollingTask == nil else {
            Log.warn("StatePoller already running", subsystem: "poller")
            return
        }
        pollingTask = Task {
            Log.info("StatePoller started", subsystem: "poller")
            while !Task.isCancelled {
                await poll()
                let interval = Self.interval(
                    idle: await cache.timeSinceLastToolAccess(), logicIsFrontmost: ProcessUtils.isLogicProFrontmost
                )
                do { try await Task.sleep(for: .seconds(interval)) } catch { break }
            }
            Log.info("StatePoller loop exited", subsystem: "poller")
        }
    }

    /// Stop the polling loop.
    func stop() {
        pollingTask?.cancel()
        pollingTask = nil
        Log.info("StatePoller stopped", subsystem: "poller")
    }

    /// Whether the poller is currently running.
    var isRunning: Bool {
        pollingTask != nil && pollingTask?.isCancelled == false
    }

    /// Read the transport once, unless a command is using Logic.
    func poll() async {
        guard await !cache.isRunningCommand else { return }
        await cache.refreshTransport { [channel] in await channel.execute(operation: "transport.get_state", params: [:]) }
    }

    static func interval(idle: TimeInterval, logicIsFrontmost: Bool) -> TimeInterval {
        if idle >= ServerConfig.idleThreshold { return ServerConfig.idlePollInterval }
        if idle >= ServerConfig.lightIdleThreshold || !logicIsFrontmost { return ServerConfig.lightPollInterval }
        return ServerConfig.activeTransportPollInterval
    }
}
