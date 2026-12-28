import ApplicationServices
import MCP
import XCTest
@testable import LogicProMCP

/// Background reads share Logic's main thread with the user and with commands.
final class BackgroundWorkTests: XCTestCase {
    private func transport() throws -> ChannelResult {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var state = TransportState()
        state.lastUpdated = Date()
        state.tempo = 97
        return .success(String(decoding: try encoder.encode(state), as: UTF8.self))
    }

    func testPollingWaitsWhileACommandRuns() async throws {
        let channel = CapturingChannel(id: .accessibility, response: try transport())
        let cache = StateCache()
        let poller = StatePoller(channel: channel, cache: cache)
        await cache.runningCommand { await poller.poll() }
        let during = await channel.lastCall
        XCTAssertNil(during, "a poll ran in the middle of a command")
        await poller.poll()
        let after = await channel.lastCall
        XCTAssertEqual(after?.operation, "transport.get_state")
        let tempo = await cache.getTransport().tempo
        XCTAssertEqual(tempo, 97)
    }

    func testAFailedCommandDoesNotStopPollingForGood() async throws {
        let cache = StateCache()
        try? await cache.runningCommand { throw CancellationError() }
        let running = await cache.isRunningCommand
        XCTAssertFalse(running)
    }

    func testPollingSlowsDownWhenIdleOrWhenLogicIsInTheBackground() {
        let active = StatePoller.interval(idle: 1, logicIsFrontmost: true)
        let background = StatePoller.interval(idle: 1, logicIsFrontmost: false)
        let idle = StatePoller.interval(idle: 60, logicIsFrontmost: true)
        XCTAssertLessThan(active, background)
        XCTAssertLessThan(background, idle)
    }

    /// Slow polling must not turn into old answers.
    func testAnOldTransportReadingIsReadAgainAndAFreshOneIsNot() async throws {
        let channel = CapturingChannel(id: .accessibility, response: try transport())
        let router = ChannelRouter()
        await router.register(channel)
        let cache = StateCache()
        var old = TransportState()
        old.lastUpdated = Date(timeIntervalSinceNow: -20)
        await cache.updateTransport(old)
        let first = try await ResourceHandlers.read(uri: "logic://transport/state", cache: cache, router: router)
        XCTAssertTrue(first.contents.first?.text?.contains("97") == true)

        let untouched = CapturingChannel(id: .accessibility)
        await router.register(untouched)
        _ = try await ResourceHandlers.read(uri: "logic://transport/state", cache: cache, router: router)
        let call = await untouched.lastCall
        XCTAssertNil(call, "a reading from this second is fresh enough")
    }

    func testTheMixerIsReadWhenAskedAndAClosedMixerIsAnError() async throws {
        let router = ChannelRouter()
        await router.register(CapturingChannel(id: .accessibility, response: .error("Mixer is closed")))
        do {
            _ = try await ResourceHandlers.read(uri: "logic://mixer", cache: StateCache(), router: router)
            XCTFail("a closed Mixer must not look like a project without strips")
        } catch {
            XCTAssertTrue(String(describing: error).contains("Mixer is closed"))
        }
    }

    func testTheFirstTimeoutStopsAReadOfManyTracks() {
        var asked = 0
        let result = AXReadBudget.run(seconds: 60) {
            for _ in 0..<200 {
                _ = AXReadBudget.call {
                    asked += 1
                    return asked == 3 ? .cannotComplete : .success
                }
            }
            return "tracks"
        }
        XCTAssertEqual(asked, 3, "each further read would wait out its own timeout")
        XCTAssertEqual(result, .failure(.notResponding))
    }

    func testASlowReadEndsAtItsLimit() {
        var clock = Date()
        var asked = 0
        let result = AXReadBudget.run(seconds: 5, now: { clock }) {
            for _ in 0..<200 {
                _ = AXReadBudget.call {
                    asked += 1
                    clock += 1
                    return .success
                }
            }
        }
        XCTAssertEqual(asked, 5)
        guard case .failure(.tooSlow) = result else { return XCTFail("a partial read must not be returned") }
    }

    func testATimeoutInsideASearchAlsoEndsTheReadAroundIt() {
        let result = AXReadBudget.run(seconds: 60) {
            AXReadBudget.run(seconds: 5) { AXReadBudget.call { .cannotComplete } }
        }
        guard case .failure(.notResponding) = result else { return XCTFail("the outer read lost data") }
    }

    func testMissingAttributesAreNotATimeout() {
        XCTAssertEqual(AXReadBudget.run(seconds: 5) { AXReadBudget.call { .noValue } }, .success(.noValue))
    }

    func testWaitingForMacOSEnds() async {
        let never = await Bounded.wait(seconds: 0.05) { (_: @escaping @Sendable (Int) -> Void) in }
        XCTAssertNil(never)
        let twice = await Bounded.wait(seconds: 5) { done in
            done(1)
            done(2)
        }
        XCTAssertEqual(twice, 1)
    }

    /// An unanswered permission prompt used to hold every queued command.
    func testSaveAsAsksForPermissionInsteadOfWaitingForIt() async {
        for (status, asks) in [(PermissionChecker.AutomationStatus.notYetRequested, true), (.denied, false)] {
            let asked = OnceFlag()
            let channel = AppleScriptChannel(permission: { status }, requestPermission: { _ = asked.tryConsume() })
            let result = await channel.execute(operation: "project.save_as", params: ["path": "/tmp/x.logicx"])
            guard case .error(let message) = result else { return XCTFail("the script was sent") }
            XCTAssertTrue(message.contains("Allow"), message)
            XCTAssertEqual(asked.tryConsume(), !asks, "\(status)")
        }
    }

    func testGoToMarkerNeverFallsBackToTheKeyboard() async {
        let router = ChannelRouter()
        let keyboard = CapturingChannel(id: .cgEvent)
        await router.register(CapturingChannel(id: .accessibility, response: .error("The active project changed")))
        await router.register(keyboard)
        let result = await NavigateDispatcher.handle(
            command: "goto_marker", params: ["name": .string("Chorus")], router: router, cache: StateCache()
        )
        XCTAssertEqual(result.isError, true)
        let call = await keyboard.lastCall
        XCTAssertNil(call, "the keyboard would move the playhead in whatever project is in front")
    }
}
