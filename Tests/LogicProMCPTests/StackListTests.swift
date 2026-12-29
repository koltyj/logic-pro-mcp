import CoreGraphics
import ApplicationServices
import XCTest
@testable import LogicProMCP

/// A track list that behaves like Logic 13's: closing a stack hides everything inside it, numbers stay
/// while stacks open and close, a nested stack's arrow is indented by 13 points, and flattening a stack
/// removes its own track, so later numbers go down by one.
private actor Session: StackRail {
    struct Track: Equatable {
        var name: String
        var level = 0
        var isStack = false
        var isSumming = false
        var isOpen = false
    }

    private(set) var tracks: [Track]
    /// What was opened, closed, flattened or created, in order.
    private(set) var log: [String] = []
    var hidesRecordEnable = false
    var isMixerClosed = false
    /// Steps that fail: "flatten", "create", "name", or "open Bass" for a stack.
    var failing: Set<String> = []
    /// What the user does before the nth step of the server.
    var user: (step: Int, act: @Sendable (isolated Session) -> Void)?
    private var steps = 0

    init(_ tracks: [Track]) { self.tracks = tracks }

    func configure(_ change: @Sendable (isolated Session) -> Void) { change(self) }

    private func step() {
        steps += 1
        if let user, user.step == steps { user.act(self) }
    }

    func toggle(_ name: String) {
        if let row = tracks.firstIndex(where: { $0.name == name && $0.isStack }) { tracks[row].isOpen.toggle() }
    }

    private var visible: [StackList.Row] {
        var rows: [StackList.Row] = [], hiddenBelow: Int?
        for (offset, track) in tracks.enumerated() {
            if let level = hiddenBelow, track.level > level { continue }
            hiddenBelow = track.isStack && !track.isOpen ? track.level : nil
            let audio: Set<StackKind.Control> = hidesRecordEnable ? [.common, .volume, .pan] : [.common, .volume, .pan, .recordEnable]
            let controls: Set<StackKind.Control> = !track.isStack ? audio : track.isSumming ? audio.union([.arrow]) : [.common, .volume, .arrow]
            rows.append(.init(number: offset + 1, name: track.name, header: .init(controls: controls, size: CGSize(width: 325, height: 65)),
                              arrow: track.isStack ? .init(x: 264 + 13 * CGFloat(track.level), isOpen: track.isOpen) : nil))
        }
        return rows
    }

    func stackRows() async -> Result<[StackList.Row], AXFailure> {
        step()
        return .success(visible)
    }

    func selectionProblem(_ wanted: [TrackID]) async -> String? {
        if isMixerClosed { return "Nothing was changed. Show the Mixer" }
        return wanted.allSatisfy { track in visible.contains { $0.id == track } } ? nil : "The track list changed"
    }

    func setStack(_ stack: TrackID, open: Bool) async -> RowPress.Outcome {
        step()
        guard let row = visible.first(where: { $0.id == stack && $0.arrow != nil }) else { return .notSent("could not find it") }
        guard tracks[row.number - 1].isOpen != open else { return .already }
        guard !failing.contains("\(open ? "open" : "close") \(stack.name)") else { return .notSent(RowPress.unreachable) }
        tracks[row.number - 1].isOpen = open
        log.append("\(open ? "open" : "close") \(stack.name)")
        return .done
    }

    func flattenFolder(_ stack: TrackID) async -> StackList.Flattened {
        step()
        guard let row = visible.first(where: { $0.id == stack && $0.arrow != nil }), !failing.contains("flatten") else {
            return .refused("Logic did not accept the selection")
        }
        log.append("flatten \(stack.name)")
        let level = tracks.remove(at: row.number - 1).level
        for index in (row.number - 1)..<tracks.count {
            guard tracks[index].level > level else { break }
            tracks[index].level -= 1
        }
        return .done
    }

    func createFolder(of wanted: [TrackID], named name: String) async -> StackList.Created {
        step()
        let rows = visible.filter { row in wanted.contains(row.id) }
        guard rows.count == wanted.count, !failing.contains("create") else { return .failed("Logic did not accept the selection") }
        log.append("create \(name)")
        let picked = Set(rows.map { $0.number - 1 }), top = picked.min()!
        let members = picked.sorted().map { index -> Track in
            var track = tracks[index]
            track.level = 1
            return track
        }
        tracks = tracks.indices.filter { !picked.contains($0) && $0 < top }.map { tracks[$0] }
            + [Track(name: failing.contains("name") ? "Sub 3" : name, isStack: true)] + members
            + tracks.indices.filter { !picked.contains($0) && $0 > top }.map { tracks[$0] }
        return failing.contains("name") ? .unnamed("the name was not taken") : .done("created")
    }

    func members(of name: String) -> [String]? {
        guard let row = tracks.firstIndex(where: { $0.name == name && $0.isStack }) else { return nil }
        return tracks[(row + 1)...].prefix { $0.level > tracks[row].level }.map(\.name)
    }

    /// Which stacks are open, and what every stack holds.
    var picture: [String: [String]] {
        Dictionary(uniqueKeysWithValues: tracks.filter(\.isStack).map { ($0.name + ($0.isOpen ? " open" : ""), members(of: $0.name)!) })
    }
}

final class StackListTests: XCTestCase {
    private typealias Track = Session.Track

    private func stack(_ name: String, _ members: [String], open: Bool = false, summing: Bool = false) -> [Track] {
        [Track(name: name, isStack: true, isSumming: summing, isOpen: open)] + members.map { Track(name: $0, level: 1) }
    }

    /// Drums 1 (2-4), Bass 5 (6-8), Keys 9 (10-12), Audio 10: Astra's fixture for the timed trials.
    private func session(drums: Bool = false, bass: Bool = false, keys: Bool = false) -> Session {
        Session(stack("Drums", ["Audio 1", "Audio 2", "Audio 3"], open: drums) + stack("Bass", ["Audio 4", "Audio 5", "Audio 6"], open: bass)
            + stack("Keys", ["Audio 7", "Audio 8", "Audio 9"], open: keys) + [Track(name: "Audio 10")])
    }

    /// The indices a client would send.
    private func index(_ name: String, in session: Session) async throws -> Int {
        let rows = try await session.stackRows().get()
        return try XCTUnwrap(rows.firstIndex { $0.name == name }, name)
    }

    private func change(_ session: Session, stack: String = "Bass", add: [String] = [], remove: [String] = []) async throws -> ChannelResult {
        let at = try await index(stack, in: session)
        var adding: [Int] = [], removing: [Int] = []
        for name in add { adding.append(try await index(name, in: session)) }
        for name in remove { removing.append(try await index(name, in: session)) }
        return await StackList.change(at: at, adding: adding, removing: removing, on: session)
    }

    // MARK: - What the commands do

    func testAddAndRemoveWithEveryStackOpenOrClosed() async throws {
        for mask in 0..<8 {
            let adding = session(drums: mask & 1 > 0, bass: mask & 2 > 0, keys: mask & 4 > 0)
            let added = try await change(adding, add: ["Audio 10"])
            XCTAssertTrue(added.isSuccess, added.message)
            let picture = await adding.picture
            XCTAssertEqual(picture["Bass"], ["Audio 4", "Audio 5", "Audio 6", "Audio 10"])
            XCTAssertEqual(picture[mask & 1 > 0 ? "Drums open" : "Drums"], ["Audio 1", "Audio 2", "Audio 3"])
            XCTAssertEqual(picture[mask & 4 > 0 ? "Keys open" : "Keys"], ["Audio 7", "Audio 8", "Audio 9"])
            guard mask & 2 > 0 else { continue }
            let removing = session(drums: mask & 1 > 0, bass: true, keys: mask & 4 > 0)
            let removed = try await change(removing, remove: ["Audio 5"])
            XCTAssertTrue(removed.isSuccess, removed.message)
            let members = await removing.members(of: "Bass")
            XCTAssertEqual(members, ["Audio 4", "Audio 6"])
        }
    }

    /// A closed stack has to be opened for the check and is flattened while it is open.
    func testAClosedStackIsOpenedOnce() async throws {
        let session = session()
        _ = try await change(session, add: ["Audio 10"])
        let log = await session.log
        XCTAssertEqual(log, ["open Bass", "flatten Bass", "create Bass"])
    }

    /// Nothing follows the last stack, so no gap in the numbers shows how many tracks it holds.
    func testTheLastStackKeepsEveryTrack() async throws {
        for open in [true, false] {
            let session = Session([Track(name: "Kick")] + stack("Toms", ["Tom 1", "Tom 2", "Tom 3"], open: open))
            let result = try await change(session, stack: "Toms", add: ["Kick"])
            XCTAssertTrue(result.isSuccess, result.message)
            let members = await session.members(of: "Toms")
            XCTAssertEqual(members, ["Kick", "Tom 1", "Tom 2", "Tom 3"])
        }
    }

    /// The state organize leaves behind: every track inside a closed folder stack.
    func testAClosedFolderIsFlattenedWhenNoOtherTrackIsVisible() async {
        let session = Session(stack("Drums", ["Kick", "Snare"]) + stack("Bass", ["Sub"]))
        let result = await StackList.flatten(at: 0, on: session)
        XCTAssertTrue(result.isSuccess, result.message)
        let picture = await session.picture
        XCTAssertEqual(picture, ["Bass": ["Sub"]])
    }

    // MARK: - Refusals leave everything as it was

    private func assertRefused(_ session: Session, _ words: String, _ command: (Session) async throws -> ChannelResult) async rethrows {
        let before = await session.tracks
        let result = try await command(session)
        XCTAssertFalse(result.isSuccess)
        XCTAssertTrue(result.message.contains(words), result.message)
        let after = await session.tracks
        XCTAssertEqual(before, after)
    }

    /// flatten_stack removed a closed folder with a summing stack in it, then said that it had failed.
    func testAStackAroundAnotherIsRefusedByEveryCommandOpenOrClosed() async throws {
        for open in [true, false] {
            for command in 0..<2 {
                let nested = Session([Track(name: "Audio 1"), Track(name: "Sub 4", isStack: true, isOpen: open),
                                      Track(name: "Sum 1", level: 1, isStack: true, isSumming: true), Track(name: "Aux 1", level: 2),
                                      Track(name: "Aux 3", level: 1), Track(name: "Audio 2")])
                try await assertRefused(nested, "contains another stack") {
                    command == 0 ? await StackList.flatten(at: 1, on: $0) : try await self.change($0, stack: "Sub 4", add: ["Audio 1"])
                }
                let log = await nested.log
                XCTAssertEqual(log, open ? [] : ["open Sub 4", "close Sub 4"])
            }
        }
        let inside = Session([Track(name: "Sub", isStack: true, isOpen: true), Track(name: "Keys", level: 1, isStack: true, isOpen: true),
                              Track(name: "Piano", level: 2), Track(name: "Organ", level: 2), Track(name: "Pad")])
        try await assertRefused(inside, "is inside another stack") { try await self.change($0, stack: "Keys", remove: ["Piano"]) }
        await assertRefused(inside, "is inside another stack") { await StackList.flatten(at: 1, on: $0) }
    }

    /// With the Mixer closed the stack was flattened and could not be built again.
    func testAClosedMixerIsRefusedBeforeAnythingIsTouched() async throws {
        for command in 0..<3 {
            let session = session(bass: true)
            await session.configure { $0.isMixerClosed = true }
            try await assertRefused(session, "Show the Mixer") {
                switch command {
                case 0: await StackList.flatten(at: 1, on: $0)
                case 1: try await self.change($0, add: ["Audio 10"])
                default: try await self.change($0, remove: ["Audio 5"])
                }
            }
            let log = await session.log
            XCTAssertEqual(log, [])
        }
    }

    func testTracksThatDoNotFitAreRefused() async throws {
        try await assertRefused(session(drums: true, bass: true), "Track 1 ('Audio 1') is already in a stack") { try await self.change($0, add: ["Audio 1"]) }
        try await assertRefused(session(bass: true), "is already in a stack") { try await self.change($0, add: ["Audio 4"]) }
        try await assertRefused(session(drums: true, bass: true), "is not in stack") { try await self.change($0, remove: ["Audio 1"]) }
        try await assertRefused(session(), "is not in stack") { try await self.change($0, remove: ["Audio 10"]) }
        try await assertRefused(session(bass: true), "would leave stack") { try await self.change($0, remove: ["Audio 4", "Audio 5", "Audio 6"]) }
        try await assertRefused(session(bass: true), "does not work with stacks inside stacks") { try await self.change($0, add: ["Keys"]) }
        await assertRefused(session(), "is not a track stack") { await StackList.flatten(at: 3, on: $0) }
        await assertRefused(session(), "is not a track stack") { await StackList.change(at: 9, adding: [0], removing: [], on: $0) }
        await assertRefused(session(), "cannot be moved") { await StackList.change(at: 1, adding: [9], removing: [], on: $0) }
    }

    /// Flattening leaves a strip with the stack's name in the Mixer, so a track of that name can't be selected.
    func testAStackNamedLikeOneOfItsTracksIsNotTakenApart() async throws {
        for open in [true, false] {
            let member = Session(stack("Bass", ["Bass", "Sub"], open: open) + [Track(name: "Pad")])
            await assertRefused(member, "both called 'Bass'") { await StackList.change(at: 0, adding: [open ? 3 : 1], removing: [], on: $0) }
            let added = Session(stack("Bass", ["Sub"], open: open) + [Track(name: "Bass")])
            await assertRefused(added, "both called 'Bass'") { await StackList.change(at: 0, adding: [open ? 2 : 1], removing: [], on: $0) }
            for session in [member, added] {
                let log = await session.log
                XCTAssertFalse(log.contains("flatten Bass"))
            }
            let flat = await StackList.flatten(at: 0, on: member)
            XCTAssertTrue(flat.isSuccess, "nothing has to be selected afterwards")
        }
        let leaving = Session(stack("Bass", ["Bass", "Sub"], open: true))
        let removed = await StackList.change(at: 0, adding: [], removing: [1], on: leaving)
        XCTAssertTrue(removed.isSuccess, removed.message)
    }

    func testAStackThatIsNotAProvenFolderIsRefused() async throws {
        for open in [true, false] {
            let summing = Session(stack("Sum", ["A", "B"], open: open, summing: true) + [Track(name: "C")])
            await assertRefused(summing, "is a summing stack") { await StackList.flatten(at: 0, on: $0) }
            try await assertRefused(summing, "is a summing stack") { try await self.change($0, stack: "Sum", add: ["C"]) }
            let log = await summing.log
            XCTAssertEqual(log, [])
        }
        let hidden = Session(stack("Drums", ["Kick"]) + stack("Bass", ["Sub"]))
        await hidden.configure { $0.hidesRecordEnable = true }
        await assertRefused(hidden, "Turn on Record Enable") { await StackList.flatten(at: 0, on: $0) }
    }

    // MARK: - Failures after the first change

    /// The server used to undo the flatten itself, and took back a flatten of the user's instead.
    func testAFailedRebuildSaysWhichStackIsLooseAndLeavesUndoToTheUser() async throws {
        let session = session(drums: true, bass: true)
        await session.configure { $0.failing = ["create"] }
        let result = try await change(session, add: ["Audio 10"])
        for words in ["Flattened stack 'Bass' but could not build it again", "Edit > Undo", "Undo History"] {
            XCTAssertTrue(result.message.contains(words), result.message)
        }
        let log = await session.log
        XCTAssertEqual(log.last, "flatten Bass", "nothing is done after the failure")
        let unnamed = self.session(bass: true)
        await unnamed.configure { $0.failing = ["name"] }
        let renamed = try await change(unnamed, add: ["Audio 10"])
        XCTAssertTrue(renamed.message.contains("The tracks were moved"), renamed.message)
    }

    func testAStackThatCannotBePutBackIsNamed() async throws {
        let session = session()
        await session.configure { $0.failing = ["flatten", "close Bass"] }
        let result = try await change(session, add: ["Audio 10"])
        XCTAssertTrue(result.message.contains("Stack 'Bass' was closed before"), result.message)
    }

    // MARK: - The user opens or closes another stack at any moment

    /// Either the whole change happens or none of it, and no other track or stack is touched.
    func testAnotherStackCanOpenOrCloseBeforeEveryStep() async throws {
        for other in ["Drums", "Keys"] {
            for wasOpen in [false, true] {
                for step in 1...20 {
                    for command in ["add", "remove", "flatten"] {
                        let session = session(drums: other == "Drums" && wasOpen, bass: command == "remove", keys: other == "Keys" && wasOpen)
                        let bass = try await index("Bass", in: session), last = try await index("Audio 10", in: session)
                        let member = command == "remove" ? try await index("Audio 5", in: session) : 0
                        let before = await session.picture
                        await session.configure { session in
                            session.user = (step + (command == "remove" ? 3 : 2), { $0.toggle(other) })
                        }
                        let result = switch command {
                        case "add": await StackList.change(at: bass, adding: [last], removing: [], on: session)
                        case "remove": await StackList.change(at: bass, adding: [], removing: [member], on: session)
                        default: await StackList.flatten(at: bass, on: session)
                        }
                        let what = "\(command) \(other) open: \(wasOpen) step \(step): \(result.message)"
                        for (name, members) in [("Drums", ["Audio 1", "Audio 2", "Audio 3"]), ("Keys", ["Audio 7", "Audio 8", "Audio 9"])] {
                            let now = await session.members(of: name)
                            XCTAssertEqual(now, members, what)
                        }
                        let now = await session.members(of: "Bass")
                        if result.isSuccess {
                            let expected = ["add": ["Audio 4", "Audio 5", "Audio 6", "Audio 10"], "remove": ["Audio 4", "Audio 6"]][command]
                            XCTAssertEqual(now, expected, what)
                        } else {
                            XCTAssertEqual(now, ["Audio 4", "Audio 5", "Audio 6"], what)
                            let after = await session.picture
                            XCTAssertEqual(after["Bass"] != nil, before["Bass"] != nil, "Bass is open or closed as before. " + what)
                        }
                    }
                }
            }
        }
    }
}

/// Recorded in Logic 13 after a stack was opened or closed.
final class SettledListTests: XCTestCase {
    private typealias Row = SettledList.Row

    private func row(_ number: Int, _ name: String, open: Bool? = nil) -> Row { Row(label: "Track \(number) “\(name)”", isOpen: open) }

    /// Archive 2 holds track 3. Each entry is one read.
    private func wait(_ reads: [[Row]?]) async -> (rows: [Row]?, reads: Int) {
        var count = 0
        let result = await SettledList.wait(read: { _ -> Result<[Row], AXFailure> in
            defer { count += 1 }
            return reads[min(count, reads.count - 1)].map(Result.success) ?? .failure(AXFailure("one row is dead"))
        }, row: { $0 }, pause: { _ in })
        return (try? result.get(), count)
    }

    private var open: [Row] { [row(1, "Lead"), row(2, "Archive", open: true), row(3, "Take"), row(4, "Pad")] }
    private var closed: [Row] { [row(1, "Lead"), row(2, "Archive", open: false), row(4, "Pad")] }

    /// organize stopped here in 4 of 6 first runs: the arrow is closed, then a row is dead, then the list is right.
    func testAClosedStackIsWaitedForUntilItsTracksAreGone() async {
        var turned = open
        turned[1] = row(2, "Archive", open: false)
        let result = await wait([turned, turned, turned, nil, nil, closed])
        XCTAssertEqual(result.rows, closed, "the old list was readable and the same twice")
    }

    func testAnOpenedStackIsWaitedForUntilItsTracksAreThere() async {
        var turned = closed
        turned[1] = row(2, "Archive", open: true)
        let result = await wait([turned, turned, turned, open])
        XCTAssertEqual(result.rows, open)
        let last = await wait([[row(1, "Drums", open: true)], [row(1, "Drums", open: true)], [row(1, "Drums", open: true), row(2, "Kick")]])
        XCTAssertEqual(last.rows?.count, 2, "the last stack has nothing after it")
    }

    func testAListThatFitsIsReadOnlyTwice() async {
        for list in [open, closed, [row(1, "Lead")]] {
            let result = await wait([list])
            XCTAssertEqual(result.rows, list)
            XCTAssertEqual(result.reads, 2)
        }
        let german = await wait([[Row(label: "Spur 5 „Bass“", isOpen: false), Row(label: "Spur 8 „Pad“", isOpen: nil)]])
        XCTAssertEqual(german.reads, 2)
    }

    /// An empty stack, or labels without a number, never fit.
    func testAListThatNeverFitsIsTakenOnceItStaysTheSame() async {
        let empty = [row(1, "Empty", open: true)], unnumbered = [Row(label: "Bass", isOpen: false), Row(label: "Pad", isOpen: nil)]
        for list in [empty, unnumbered] {
            let result = await wait([list])
            XCTAssertEqual(result.rows, list)
            XCTAssertEqual(result.reads, 11)
        }
    }

    /// A frozen Logic held the server for 31 reads of 2 seconds each.
    func testTheWaitStopsWhenLogicDoesNotAnswer() async {
        var reads = 0
        let result = await SettledList.wait(read: { _ -> Result<[Row], AXFailure> in
            reads += 1
            return .failure(AXFailure("Logic isn't responding.", isTimeout: true))
        }, row: { $0 }, pause: { _ in })
        XCTAssertEqual(reads, 1)
        XCTAssertThrowsError(try result.get())
    }

    func testSlowReadsShareOneLimit() async {
        var clock = Date(timeIntervalSince1970: 0)
        var given: [Double] = []
        let result = await SettledList.wait(seconds: 15, now: { clock }, read: { left -> Result<[Row], AXFailure> in
            given.append(left)
            clock += min(left, 6)
            return .success([self.row(given.count, "Lead")])
        }, row: { $0 }, pause: { _ in })
        XCTAssertEqual(given, [15, 9, 3], "each read may only use what is left")
        XCTAssertThrowsError(try result.get())
    }

    /// The pause returns at once after a cancel, so the remaining reads ran back to back.
    func testACancelledWaitReadsNothingMore() async {
        let list = [row(1, "Drums", open: true)]
        let reads = await Task {
            var reads = 0
            _ = await SettledList.wait(read: { _ -> Result<[Row], AXFailure> in
                reads += 1
                return .success(list)
            }, row: { $0 }, pause: { _ in withUnsafeCurrentTask { $0?.cancel() } })
            return reads
        }.value
        XCTAssertEqual(reads, 1)
    }

    /// The dead row of a closing stack answers with kAXErrorIllegalArgument (measured on Logic 13).
    func testADeadRowDoesNotCountAsLogicNotAnswering() {
        let result = AXReadBudget.run(seconds: 5) { [AXReadBudget.call { .illegalArgument }, AXReadBudget.call { .success }] }
        XCTAssertEqual(result, .success([.illegalArgument, .success]))
    }

    /// One try of `poll` over 50 tracks asks a frozen Logic once, not 50 times.
    func testAPollAsksAFrozenLogicOncePerTry() async {
        var tries = 0, asked = 0
        let found = await AXHelpers.poll(seconds: 0) { () -> Bool? in
            tries += 1
            for _ in 0..<50 {
                _ = AXReadBudget.call {
                    asked += 1
                    return .cannotComplete
                }
            }
            return true
        }
        XCTAssertNil(found)
        XCTAssertEqual(asked, tries)
    }

    func testAnArrowThatCannotBeReadIsNotClosed() {
        func isOpen(_ value: AnyObject?, role: String = kAXDisclosureTriangleRole) -> String {
            var row = AXSnapshot(element: AXUIElementCreateSystemWide()), arrow = row
            (arrow.role, arrow.value) = (role, value)
            row.children = [arrow]
            return "\(AXValueExtractors.stackIsOpen(row))"
        }
        XCTAssertEqual(isOpen(1 as NSNumber), "value(true)")
        XCTAssertEqual(isOpen(0 as NSNumber), "value(false)")
        XCTAssertEqual(isOpen(nil), "failed")
        XCTAssertEqual(isOpen(nil, role: kAXCheckBoxRole), "absent")
    }

    func testAListThatCannotBeReadIsAnError() async {
        let dead = await wait([nil])
        XCTAssertNil(dead.rows)
    }
}
