import Foundation
import MCP
import XCTest
@testable import LogicProMCP

final class SessionOrganizerTests: XCTestCase {
    func testCategoriesMatchCommonTrackNames() {
        let cases: [(String, SessionOrganizer.Category)] = [
            ("Kick In", .drums), ("snare_top", .drums), ("OH L", .drums), ("Hi Hat", .drums),
            ("808", .bass), ("Bass DI", .bass), ("Bass Synth", .bass), ("Sub", .bass),
            ("Lead Vox", .vocals), ("BGV 2", .vocals), ("Adlibs", .vocals), ("Vocals Dbl", .vocals),
            ("Gtr Rhythm L", .guitars), ("Acoustic", .guitars),
            ("Rhodes", .keys), ("Grand Piano", .keys),
            ("Strings Hi", .orchestral), ("Brass Section", .orchestral),
            ("Saw Lead", .synths), ("Warm Pad", .synths), ("Pluck Arp", .synths),
            ("Riser 1", .fx), ("Reverse Cymbal FX", .drums), ("Impact", .fx),
            ("Audio 7", .other), ("Track 3", .other),
        ]
        for (name, expected) in cases {
            XCTAssertEqual(SessionOrganizer.category(name: name, type: .audio), expected, name)
        }
        XCTAssertEqual(SessionOrganizer.category(name: "Kyle", type: .drummer), .drums)
        XCTAssertEqual(SessionOrganizer.category(name: "Subtle Pad", type: .audio), .bass,
                       "prefix match is documented behavior; override with categories")
    }

    func testSectionNamesAreVocalsUnlessAnInstrumentIsNamed() {
        // Track names from a real vocal template, read from Logic 13.
        for name in ["Hook 1", "Verse Xtra", "Backings 3", "Chorus Dbl"] {
            XCTAssertEqual(SessionOrganizer.category(name: name, type: .audio), .vocals, name)
        }
        XCTAssertEqual(SessionOrganizer.category(name: "Verse Pad", type: .audio), .synths)
        XCTAssertEqual(SessionOrganizer.category(name: "Hook Piano", type: .audio), .keys)
    }

    func testOutputTracksAreLeftAlone() {
        var master = track(2, "Out")
        master = TrackState(id: 2, name: "Out", type: .master)
        let plan = SessionOrganizer.plan(tracks: [track(0, "Kick"), track(1, "Stereo Out"), master])
        XCTAssertEqual(plan.colors.flatMap(\.indices), [0])
        XCTAssertNil(plan.categories[1])
        XCTAssertNil(plan.categories[2])
    }

    func testShortKeywordsOnlyMatchWholeWords() {
        XCTAssertEqual(SessionOrganizer.category(name: "Ohio Pad", type: .audio), .synths)
        XCTAssertEqual(SessionOrganizer.category(name: "Epic Riser", type: .audio), .fx)
    }

    func testCleanNameRemovesExportClutter() {
        XCTAssertEqual(SessionOrganizer.cleanName("Lead_Vox_01.wav"), "Lead Vox 01")
        XCTAssertEqual(SessionOrganizer.cleanName("Kick copy copy"), "Kick")
        XCTAssertEqual(SessionOrganizer.cleanName("  Bass   DI.AIF"), "Bass DI")
        XCTAssertEqual(SessionOrganizer.cleanName("Piano"), "Piano")
    }

    func testPlanRenamesColorsAndStacksByGroup() {
        let tracks = [
            track(0, "Kick.wav"), track(1, "Lead Vox"), track(2, "Snare"),
            track(3, "Bass"), track(4, "BGV"), track(5, "Audio 9"),
        ]
        let plan = SessionOrganizer.plan(tracks: tracks)

        XCTAssertEqual(plan.renames, [.init(index: 0, name: "Kick")])
        XCTAssertEqual(plan.colors, [
            .init(color: SessionOrganizer.Category.vocals.defaultColor, indices: [1, 4]),
            .init(color: SessionOrganizer.Category.drums.defaultColor, indices: [0, 2]),
            .init(color: SessionOrganizer.Category.bass.defaultColor, indices: [3]),
            .init(color: SessionOrganizer.Category.other.defaultColor, indices: [5]),
        ])
        XCTAssertEqual(plan.stacks.map(\.name), ["Drums", "Vocals"],
                       "stacks follow their first track's position; single tracks and 'other' are not stacked")
        XCTAssertEqual(plan.stacks[0].memberNames, ["Kick", "Snare"])
    }

    func testPlanHonorsOverridesAndSwitches() {
        let tracks = [track(0, "Audio 1"), track(1, "Audio 2"), track(2, "Kick")]
        let plan = SessionOrganizer.plan(
            tracks: tracks,
            nameOverrides: [0: "Clap"],
            categoryOverrides: [1: .drums],
            colorOverrides: [.drums: 20],
            stack: false
        )
        XCTAssertEqual(plan.renames, [.init(index: 0, name: "Clap")])
        XCTAssertEqual(plan.colors, [.init(color: 20, indices: [0, 1, 2])])
        XCTAssertTrue(plan.stacks.isEmpty)

        let untouched = SessionOrganizer.plan(tracks: tracks, rename: false, color: false, stack: false)
        XCTAssertTrue(untouched.renames.isEmpty && untouched.colors.isEmpty && untouched.stacks.isEmpty)
    }

    func testPlanLeavesExistingStacksAlone() {
        // organize closes every stack first, so tracks already in a stack are hidden.
        var drumsStack = track(0, "Drums")
        drumsStack.isStack = true
        let tracks = [drumsStack, track(1, "Snare"), track(2, "Tom")]
        let plan = SessionOrganizer.plan(tracks: tracks)
        XCTAssertEqual(plan.stacks.first?.memberNames, ["Snare", "Tom"])
        XCTAssertFalse(plan.colors.flatMap(\.indices).contains(0), "stack main tracks keep their own color")
    }

    func testLocateRefusesAmbiguousNames() {
        let tracks = [track(0, "Kick"), track(1, "Pad"), track(2, "Snare")]
        XCTAssertEqual(SessionOrganizer.locate(names: ["Kick", "Snare"], in: tracks), [0, 2])
        XCTAssertNil(SessionOrganizer.locate(names: ["Kick", "Snare"], in: tracks + [track(3, "Kick")]))
        XCTAssertNil(SessionOrganizer.locate(names: ["Kick", "Clap"], in: tracks))
    }

    func testTrackNumbersComeFromLogicsHeaderLabel() {
        XCTAssertEqual(AXValueExtractors.trackNumber(fromHeaderDescription: "Track 19 “Reverb”"), 19)
        XCTAssertNil(AXValueExtractors.trackNumber(fromHeaderDescription: "Reverb"))
        XCTAssertNil(AXValueExtractors.trackNumber(fromHeaderDescription: nil))
    }

    func testClosedStackContentsAreTheNumbersItSkips() {
        // Read from Logic 13 after organize: Beat 1, Record Track 2, Vocals 3, FX 18, Stereo Out 21.
        var vocals = numbered(2, "Vocals", 3)
        vocals.isStack = true
        var fx = numbered(3, "FX", 18)
        fx.isStack = true
        let tracks = [numbered(0, "Beat", 1), numbered(1, "Record Track", 2), vocals, fx, numbered(4, "Stereo Out", 21)]
        XCTAssertEqual(SessionOrganizer.stackContents(tracks), [3: 4...17, 18: 19...20])

        var open = numbered(1, "FX", 2)
        open.isStack = true
        XCTAssertEqual(SessionOrganizer.stackContents([numbered(0, "Beat", 1), open, numbered(2, "Reverb", 3)]), [:],
                       "an open stack skips no numbers")
    }

    func testRebuildNumbersAccountForTheRemovedMainTrack() {
        // FX is track 18 holding 19 and 20. Add Beat (1), remove Delay (20).
        // Flattening deletes track 18, so 19 becomes 18.
        XCTAssertEqual(SessionOrganizer.rebuildNumbers(stack: 18, contents: 19...20, adding: [1], removing: [20]), [1, 18])
        XCTAssertNil(SessionOrganizer.rebuildNumbers(stack: 18, contents: 19...19, adding: [], removing: [19]))
    }

    func testNewStackRowIsTheStackThatAppeared() {
        let before: [SessionOrganizer.StackRow] = [.init(index: 0, name: "Drums"), .init(index: 6, name: "Vocals")]
        let after: [SessionOrganizer.StackRow] = [
            .init(index: 0, name: "Drums"), .init(index: 4, name: "Track Stack"), .init(index: 9, name: "Vocals"),
        ]
        XCTAssertEqual(SessionOrganizer.newStackRow(before: before, after: after), 4)
        XCTAssertEqual(SessionOrganizer.newStackRow(before: [], after: [.init(index: 3, name: "Stack")]), 3)
        XCTAssertNil(SessionOrganizer.newStackRow(before: before, after: before), "no new stack")
        XCTAssertNil(SessionOrganizer.newStackRow(
            before: before, after: [.init(index: 0, name: "Bass"), .init(index: 2, name: "Keys"), .init(index: 5, name: "FX")]
        ), "stacks changed in ways one new stack cannot explain")
        // An existing stack shares the new stack's default name: either row could be new.
        let sameName: [SessionOrganizer.StackRow] = [.init(index: 0, name: "N"), .init(index: 7, name: "N")]
        XCTAssertNil(SessionOrganizer.newStackRow(before: [.init(index: 4, name: "N")], after: sameName),
                     "ambiguous without knowing where Logic put it")
        XCTAssertEqual(SessionOrganizer.newStackRow(before: [.init(index: 4, name: "N")], after: sameName, expected: 0), 0)
    }

    func testSerialGateSkipsWorkCancelledWhileWaiting() async {
        let gate = SerialGate()
        let log = EventLog()
        let (release, releaseFirst) = AsyncStream<Void>.makeStream()
        let first = Task {
            await gate.run(cancelled: "cancelled") {
                await log.add("first started")
                for await _ in release { break }
                return "first"
            }
        }
        while await log.events.isEmpty { await Task.yield() }
        let second = Task {
            await gate.run(cancelled: "cancelled") { await log.add("second ran"); return "second" }
        }
        while await gate.waitingCount == 0 { await Task.yield() }
        second.cancel()
        releaseFirst.finish()
        let firstResult = await first.value
        let secondResult = await second.value
        XCTAssertEqual(firstResult, "first")
        XCTAssertEqual(secondResult, "cancelled")
        let events = await log.events
        XCTAssertEqual(events, ["first started"], "a cancelled request must not touch Logic")
        let third = await gate.run(cancelled: "cancelled") { "third" }
        XCTAssertEqual(third, "third", "the gate is released for later requests")
    }

    func testSerialGateNeverOverlapsWork() async {
        let gate = SerialGate()
        let log = EventLog()
        await withTaskGroup(of: Void.self) { group in
            for id in 0..<5 {
                group.addTask {
                    await gate.run(cancelled: ()) {
                        await log.add("start \(id)")
                        try? await Task.sleep(for: .milliseconds(5))
                        await log.add("end \(id)")
                    }
                }
            }
        }
        let events = await log.events
        XCTAssertEqual(events.count, 10)
        for pair in stride(from: 0, to: events.count, by: 2) {
            XCTAssertEqual(events[pair].dropFirst(6), events[pair + 1].dropFirst(4), "work overlapped: \(events)")
        }
    }

    func testMixerIsOnlyUsedForSelectionWhenItLinesUpWithTheTracks() {
        // Strip order read from a Logic 13 project with the Mixer in Tracks view.
        let tracks = ["Beat", "Hook 1", "Reverb"]
        XCTAssertTrue(SessionOrganizer.mixerMatchesTracks(stripNames: tracks, trackNames: tracks))
        XCTAssertFalse(SessionOrganizer.mixerMatchesTracks(stripNames: ["Beat", "Preview", "Hook 1"], trackNames: tracks))
        XCTAssertFalse(SessionOrganizer.mixerMatchesTracks(stripNames: ["Beat", "Hook 1"], trackNames: tracks))
        XCTAssertFalse(SessionOrganizer.mixerMatchesTracks(stripNames: [], trackNames: []))
        // After organize renamed a new stack to "Vocals", its strip still read "Sub 1".
        let afterStack = ["Beat", "Vocals", "Reverb"]
        XCTAssertTrue(SessionOrganizer.mixerMatchesTracks(
            stripNames: ["Beat", "Sub 1", "Reverb"], trackNames: afterStack, stackRows: [1]))
        XCTAssertFalse(SessionOrganizer.mixerMatchesTracks(
            stripNames: ["Beat", "Sub 1", "Delay"], trackNames: afterStack, stackRows: [1]),
            "only stack rows may differ")
    }

    func testPaletteSwatchesFollowTheGridAndSkipTheResetButton() {
        // AXPositions read from Logic 13's 4 x 24 palette. The window sits at (0, 945);
        // a real click at (57.5, 992.5) colored the track with the top-left swatch.
        var cells: [(Int, CGPoint)] = [(0, CGPoint(x: 16, y: 1003))]
        for (row, y) in [1001.0, 1021, 1041, 1061].enumerated() {
            for column in 0..<24 {
                cells.append((1 + row * 24 + column, CGPoint(x: 45 + 28 * Double(column), y: y)))
            }
        }
        let swatches = SessionOrganizer.paletteSwatches(cells.shuffled())
        XCTAssertEqual(swatches.count, 96, "the reset button is not a color")
        XCTAssertEqual(swatches.map(\.0), Array(1...96), "top row first, left to right")
        XCTAssertEqual(swatches[0].1, CGPoint(x: 57, y: 992.5))
        XCTAssertEqual(swatches[25].1, CGPoint(x: 85, y: 1012.5))
    }

    func testCacheNeverColorsTracksThatShareAName() async {
        let cache = StateCache()
        await cache.updateTracks([track(0, "Audio 1"), track(1, "Audio 1"), track(2, "Kick")])
        await cache.recordAssignedColor(4, forTrackNamed: "Audio 1")
        await cache.updateTracks([track(0, "Audio 1"), track(1, "Audio 1"), track(2, "Kick")])
        let colors = await cache.getTracks().map(\.color)
        XCTAssertEqual(colors, [nil, nil, nil], "Logic colored one of them, and the name can't say which")
    }

    func testSavedColorIsDroppedWhenANameBecomesShared() async {
        // The sequence from review: color a unique Kick, add a second Kick, rename the second.
        let cache = StateCache()
        await cache.updateTracks([track(0, "Kick")])
        await cache.recordAssignedColor(4, forTrackNamed: "Kick")
        await cache.updateTracks([track(0, "Kick"), track(1, "Kick")])
        await cache.renameAssignedColor(from: "Kick", to: "Kick 2")
        await cache.updateTracks([track(0, "Kick"), track(1, "Kick 2")])
        let colors = await cache.getTracks().map(\.color)
        XCTAssertEqual(colors, [nil, nil], "neither track can be shown with color 4")
    }

    func testRenameOntoATakenNameDropsTheColor() async {
        let cache = StateCache()
        await cache.updateTracks([track(0, "Kick"), track(1, "Snare")])
        await cache.recordAssignedColor(4, forTrackNamed: "Kick")
        await cache.renameAssignedColor(from: "Kick", to: "Snare")
        await cache.updateTracks([track(0, "Snare"), track(1, "Snare")])
        let colors = await cache.getTracks().map(\.color)
        XCTAssertEqual(colors, [nil, nil])
    }

    func testCacheKeepsAssignedColorsAcrossPollsAndRenames() async {
        let cache = StateCache()
        await cache.updateTracks([track(0, "Kick")])
        await cache.recordAssignedColor(4, forTrackNamed: "Kick")
        await cache.updateTracks([track(0, "Kick")])
        let polled = await cache.getTrack(at: 0)
        XCTAssertEqual(polled?.color, 4)

        await cache.renameAssignedColor(from: "Kick", to: "Kick In")
        await cache.updateTracks([track(0, "Kick In")])
        let renamed = await cache.getTrack(at: 0)
        XCTAssertEqual(renamed?.color, 4)
    }
}

final class TrackOrganizeDispatchTests: XCTestCase {
    func testSetColorRoutesIndicesAndRecordsTheColor() async {
        let channel = FakeLogicChannel(tracks: [track(0, "Kick"), track(1, "Snare")])
        let (router, cache) = await setUp(channel)

        let result = await TrackDispatcher.handle(
            command: "set_color",
            params: ["indices": .array([.int(0), .int(1)]), "color": .int(3)],
            router: router, cache: cache
        )

        XCTAssertFalse(result.isError == true)
        let colorCall = await channel.calls.first { $0.operation == "track.set_color" }
        XCTAssertEqual(colorCall?.params, ["indices": "0,1", "color": "3"])
        let kick = await cache.getTrack(at: 0)
        XCTAssertEqual(kick?.color, 3)
    }

    func testSetColorRecordsAgainstTheTracksLogicHasNow() async {
        // The cache still holds the list from before a stack was made.
        var stack = track(0, "Drums")
        stack.isStack = true
        let channel = FakeLogicChannel(tracks: [stack, track(1, "Kick"), track(2, "Snare"), track(3, "Bass")])
        let (router, cache) = await setUp(channel)
        await cache.updateTracks([track(0, "Kick"), track(1, "Snare"), track(2, "Bass")])

        _ = await TrackDispatcher.handle(
            command: "set_color", params: ["indices": .array([.int(1)]), "color": .int(3)], router: router, cache: cache
        )

        let colors = await cache.getTracks().map(\.color)
        XCTAssertEqual(colors, [nil, 3, nil, nil], "row 1 is Kick in Logic now, not Snare")
    }

    func testSetColorOnTheUsersSelectionRecordsTheColoredRows() async {
        let channel = FakeLogicChannel(tracks: [track(0, "Kick"), track(1, "Snare")], selected: [1])
        let (router, cache) = await setUp(channel)

        let result = await TrackDispatcher.handle(
            command: "set_color", params: ["use_selection": .bool(true), "color": .int(7)], router: router, cache: cache
        )

        XCTAssertFalse(result.isError == true)
        let colors = await cache.getTracks().map(\.color)
        XCTAssertEqual(colors, [nil, 7])
    }

    func testMalformedColorAndStackRequestsNeverReachLogic() async {
        let cases: [(String, [String: Value])] = [
            ("set_color", ["color": .int(3)]),
            ("set_color", ["indices": .array([.int(0)]), "color": .int(-1)]),
            ("set_color", ["indices": .array([.int(0), .int(0)]), "color": .int(2)]),
            ("create_stack", ["indices": .array([.int(0)]), "kind": .string("bus")]),
            ("create_stack", ["indices": .string("all")]),
            ("stack_add", ["indices": .array([.int(1)])]),
            ("flatten_stack", [:]),
        ]
        for (command, params) in cases {
            let channel = FakeLogicChannel(tracks: [track(0, "Kick")])
            let (router, cache) = await setUp(channel)
            let result = await TrackDispatcher.handle(command: command, params: params, router: router, cache: cache)
            XCTAssertTrue(result.isError == true, "\(command) \(params)")
            let calls = await channel.calls
            XCTAssertTrue(calls.isEmpty, "\(command) routed \(calls)")
        }
    }

    func testCreateStackPassesKindNameAndSelection() async {
        let channel = FakeLogicChannel(tracks: [])
        let (router, cache) = await setUp(channel)

        _ = await TrackDispatcher.handle(
            command: "create_stack",
            params: ["use_selection": .bool(true), "kind": .string("summing"), "name": .string("Drums")],
            router: router, cache: cache
        )

        let calls = await channel.calls
        XCTAssertEqual(calls.last?.operation, "track.create_stack")
        XCTAssertEqual(calls.last?.params, ["use_selection": "true", "kind": "summing", "name": "Drums"])
    }

    func testStackAddRebuildsAFolderStackByTrackNumber() async {
        // Clap 1, closed stack Drums 2 holding Kick 3, Snare 4.
        var drums = numbered(1, "Drums", 2)
        drums.isStack = true
        let start = [numbered(0, "Clap", 1), drums, numbered(2, "Snare", 4)]
        // After flattening, Drums is gone and Kick shows up as track 2.
        let flat = [numbered(0, "Clap", 1), numbered(1, "Kick", 2), numbered(2, "Snare", 3)]
        let channel = FakeLogicChannel(tracks: start, stackKind: "folder", script: [start, start, flat])
        let (router, cache) = await setUp(channel)

        let result = await TrackDispatcher.handle(
            command: "stack_add",
            params: ["stack": .int(1), "indices": .array([.int(0)])],
            router: router, cache: cache
        )

        XCTAssertFalse(result.isError == true, text(result))
        let operations = await channel.calls.map(\.operation)
        XCTAssertEqual(operations, [
            "track.get_tracks", "track.close_stacks", "track.get_tracks", "track.get_stack_kind",
            "track.flatten_stack", "track.get_tracks", "track.create_stack",
        ])
        let create = await channel.calls.last
        XCTAssertEqual(create?.params, ["indices": "0,1", "kind": "folder", "name": "Drums"])
    }

    /// Nothing follows the last stack, so no gap in the numbers shows how many tracks it holds.
    func testStackRemoveWorksOnTheLastFolderStack() async {
        var toms = numbered(1, "Toms", 2)
        toms.isStack = true
        let open = [numbered(0, "Kick", 1), toms, numbered(2, "Tom 1", 3), numbered(3, "Tom 2", 4), numbered(4, "Tom 3", 5)]
        let closed = [numbered(0, "Kick", 1), toms]
        let flat = [numbered(0, "Kick", 1), numbered(1, "Tom 1", 2), numbered(2, "Tom 2", 3), numbered(3, "Tom 3", 4)]
        let channel = FakeLogicChannel(tracks: flat, script: [open, closed, flat])
        let (router, cache) = await setUp(channel)
        let result = await TrackDispatcher.handle(
            command: "stack_remove", params: ["stack": .int(1), "indices": .array([.int(3)])], router: router, cache: cache
        )
        XCTAssertFalse(result.isError == true, text(result))
        let create = await channel.calls.last
        XCTAssertEqual(create?.params, ["indices": "1,3", "kind": "folder", "name": "Toms"], "Tom 2 leaves, the others stay")
    }

    func testStackAddKeepsEveryTrackOfAClosedLastStack() async {
        var toms = numbered(1, "Toms", 2)
        toms.isStack = true
        let closed = [numbered(0, "Kick", 1), toms]
        let flat = [numbered(0, "Kick", 1), numbered(1, "Tom 1", 2), numbered(2, "Tom 2", 3)]
        let channel = FakeLogicChannel(tracks: flat, script: [closed, closed, flat])
        let (router, cache) = await setUp(channel)
        let result = await TrackDispatcher.handle(
            command: "stack_add", params: ["stack": .int(1), "indices": .array([.int(0)])], router: router, cache: cache
        )
        XCTAssertFalse(result.isError == true, text(result))
        let create = await channel.calls.last
        XCTAssertEqual(create?.params["indices"], "0,1,2")
    }

    func testStackAddRefusesSummingStacksBeforeFlattening() async {
        var drums = numbered(0, "Drums", 1)
        drums.isStack = true
        let tracks = [drums, numbered(1, "Clap", 3)]
        let channel = FakeLogicChannel(tracks: tracks, stackKind: "summing")
        let (router, cache) = await setUp(channel)

        let result = await TrackDispatcher.handle(
            command: "stack_add",
            params: ["stack": .int(0), "indices": .array([.int(1)])],
            router: router, cache: cache
        )

        XCTAssertTrue(result.isError == true)
        let operations = await channel.calls.map(\.operation)
        XCTAssertFalse(operations.contains("track.flatten_stack"), "a summing stack's strip and plugins must survive")
    }

    func testFlattenRefusesSummingStacks() async {
        var stack = track(0, "Drums")
        stack.isStack = true
        let channel = FakeLogicChannel(tracks: [stack], stackKind: "summing")
        let (router, cache) = await setUp(channel)

        let result = await TrackDispatcher.handle(command: "flatten_stack", params: ["index": .int(0)], router: router, cache: cache)

        XCTAssertTrue(result.isError == true)
        let operations = await channel.calls.map(\.operation)
        XCTAssertFalse(operations.contains("track.flatten_stack"))
    }

    func testOrganizeRecordsColorsUnderTheNewNamesAndColorsTheRealStackRow() async {
        let channel = FakeLogicChannel(tracks: [track(0, "Pad"), track(1, "Kick.wav"), track(2, "Snare")])
        let (router, cache) = await setUp(channel)

        let result = await OrganizeDispatcher.handle(params: [:], router: router, cache: cache)

        XCTAssertFalse(result.isError == true, text(result))
        let tracks = await cache.getTracks()
        XCTAssertEqual(tracks.map(\.name), ["Pad", "Drums", "Kick", "Snare"])
        let synths = SessionOrganizer.Category.synths.defaultColor
        let drums = SessionOrganizer.Category.drums.defaultColor
        XCTAssertEqual(tracks.map(\.color), [synths, drums, drums, drums], "Kick was renamed from Kick.wav before it was colored")
        let colored = await channel.calls.filter { $0.operation == "track.set_color" }.map { $0.params["indices"] }
        XCTAssertFalse(colored.contains("1"), "the new stack row is never clicked; Logic gives it its first track's color")
    }

    func testOrganizeDryRunChangesNothing() async {
        let channel = FakeLogicChannel(tracks: [track(0, "Kick.wav"), track(1, "Snare"), track(2, "Vox")])
        let (router, cache) = await setUp(channel)

        let result = await OrganizeDispatcher.handle(params: ["dry_run": .bool(true)], router: router, cache: cache)

        XCTAssertFalse(result.isError == true)
        let operations = await channel.calls.map(\.operation)
        XCTAssertEqual(operations, ["track.get_tracks"])
        XCTAssertTrue(text(result).contains("stack Drums: Kick, Snare"))
    }

    func testOrganizeRunsRenameThenColorThenStack() async {
        let channel = FakeLogicChannel(tracks: [track(0, "Kick.wav"), track(1, "Snare"), track(2, "Vox")])
        let (router, cache) = await setUp(channel)

        let result = await OrganizeDispatcher.handle(params: [:], router: router, cache: cache)

        XCTAssertFalse(result.isError == true, text(result))
        let mutations = await channel.calls.map(\.operation).filter { !$0.contains(".get_") }
        XCTAssertEqual(mutations, [
            "track.close_stacks", "track.rename", "track.set_color", "track.set_color", "track.create_stack",
        ], "stacks close first; a new stack takes its first track's color, so it is not colored again")
        let create = await channel.calls.first { $0.operation == "track.create_stack" }
        XCTAssertEqual(create?.params, ["indices": "0,1", "kind": "folder", "name": "Drums"])
    }

    func testOrganizeStopsAndReportsWhenAStepFails() async {
        let channel = FakeLogicChannel(tracks: [track(0, "Kick"), track(1, "Snare")], failing: "track.create_stack")
        let (router, cache) = await setUp(channel)

        let result = await OrganizeDispatcher.handle(params: [:], router: router, cache: cache)

        XCTAssertTrue(result.isError == true)
        XCTAssertTrue(text(result).contains("Stopped at stack Drums"))
        XCTAssertTrue(text(result).contains("colored tracks [0, 1]"))
    }

    func testOrganizeRejectsBadOptionsBeforeReadingLogic() async {
        let cases: [[String: Value]] = [
            ["stack_kind": .string("bus")],
            ["categories": .object(["0": .string("woodwinds")])],
            ["colors": .object(["drums": .int(500)])],
            ["names": .object(["x": .string("Kick")])],
            ["dry_run": .string("yes")],
        ]
        for params in cases {
            let channel = FakeLogicChannel(tracks: [track(0, "Kick")])
            let (router, cache) = await setUp(channel)
            let result = await OrganizeDispatcher.handle(params: params, router: router, cache: cache)
            XCTAssertTrue(result.isError == true, "\(params)")
            let calls = await channel.calls
            XCTAssertTrue(calls.isEmpty)
        }
    }

    private func setUp(_ channel: FakeLogicChannel) async -> (ChannelRouter, StateCache) {
        let router = ChannelRouter()
        await router.register(channel)
        return (router, StateCache())
    }

    private func text(_ result: CallTool.Result) -> String {
        result.content.compactMap { content -> String? in
            if case .text(let text, _, _) = content { return text }
            return nil
        }.joined()
    }
}

private actor EventLog {
    private(set) var events: [String] = []
    func add(_ event: String) { events.append(event) }
}

private func track(_ id: Int, _ name: String) -> TrackState {
    TrackState(id: id, name: name, type: .audio)
}

private func numbered(_ id: Int, _ name: String, _ number: Int) -> TrackState {
    var state = track(id, name)
    state.number = number
    return state
}

/// Stands in for the Accessibility channel: serves a track list, applies
/// renames and stacking to it, and records every call.
private actor FakeLogicChannel: Channel {
    nonisolated let id: ChannelID = .accessibility
    private(set) var calls: [(operation: String, params: [String: String])] = []
    private var tracks: [TrackState]
    private let stackKind: String
    private let failing: String?
    /// Track lists to return from successive reads, for flows whose Logic-side
    /// effect the fake does not model. Empty means serve `tracks`.
    private var script: [[TrackState]]

    private let selected: [Int]

    init(tracks: [TrackState], stackKind: String = "folder", failing: String? = nil,
         script: [[TrackState]] = [], selected: [Int] = []) {
        self.tracks = tracks
        self.stackKind = stackKind
        self.failing = failing
        self.script = script
        self.selected = selected
    }

    func start() async throws {}
    func stop() async {}
    func healthCheck() async -> ChannelHealth { .healthy() }

    func execute(operation: String, params: [String: String]) async -> ChannelResult {
        calls.append((operation, params))
        if operation == failing { return .error("\(operation) failed") }
        switch operation {
        case "track.get_tracks":
            let data = try! JSONEncoder().encode(script.isEmpty ? tracks : script.removeFirst())
            return .success(String(decoding: data, as: UTF8.self))
        case "track.rename":
            if let index = params["index"].flatMap(Int.init), let name = params["name"], tracks.indices.contains(index) {
                tracks[index].name = name
            }
            return .success("ok")
        case "track.set_color":
            let rows = params["indices"].map { $0.split(separator: ",").compactMap { Int($0) } } ?? selected
            return .unverified("{\"tracks\":\(rows),\"color\":\(params["color"] ?? "0")}")
        case "track.get_stack_kind":
            return .success("{\"kind\":\"\(stackKind)\"}")
        case "track.create_stack":
            let rows = (params["indices"] ?? "").split(separator: ",").compactMap { Int($0) }
            guard let top = rows.min() else { return .success("ok") }
            let members = rows.map { tracks[$0] }
            tracks.removeAll { rows.contains($0.id) }
            var main = TrackState(id: 0, name: params["name"] ?? "Stack", type: .aux)
            main.isStack = true
            tracks.insert(contentsOf: [main] + members, at: min(top, tracks.count))
            tracks = tracks.enumerated().map { offset, track in
                var copy = TrackState(id: offset, name: track.name, type: track.type)
                copy.isStack = track.isStack
                return copy
            }
            return .success("{\"stackIndex\":\(top)}")
        default:
            return .success("ok")
        }
    }
}
