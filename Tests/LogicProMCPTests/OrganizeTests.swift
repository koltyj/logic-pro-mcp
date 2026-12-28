import Foundation
import MCP
import XCTest
@testable import LogicProMCP

final class SessionOrganizerTests: XCTestCase {
    func testRealSessionExports() {
        let sessions: [[(String, SessionOrganizer.Category, String)]] = [
            [
                ("01_KK_In.wav", .drums, "01 KK In"),
                ("02_KK_Out.aif", .drums, "02 KK Out"),
                ("03_SN_top_57.wav", .drums, "03 SN top 57"),
                ("04_SN_btm.wav", .drums, "04 SN btm"),
                ("OH L", .drums, "OH L"),
                ("OH_R.WAV", .drums, "OH R"),
                ("HH01_closed.wav", .drums, "HH01 closed"),
                ("Tom1_Rack.wav", .drums, "Tom1 Rack"),
                ("Tom2_Floor.aiff", .drums, "Tom2 Floor"),
                ("Kick2_bip.wav", .drums, "Kick2"),
                ("Snare_Clap_bounce.wav", .drums, "Snare Clap"),
                ("Bass Drum", .drums, "Bass Drum"),
                ("808 Kick G#", .drums, "808 Kick G#"),
                ("Ride_02.L.wav", .drums, "Ride 02.L"),
                ("Tambourine_3.wav copy", .drums, "Tambourine 3"),
                ("  Shaker__loop_97BPM.wav  ", .drums, "Shaker loop 97BPM"),
                ("808", .bass, "808"),
                ("808_Am_140bpm.wav", .bass, "808 Am 140bpm"),
                ("Bass_Gtr_DI.wav", .bass, "Bass Gtr DI"),
                ("SubBass_D#_v2.aif", .bass, "SubBass D# v2"),
                ("Synth Bass 02", .bass, "Synth Bass 02"),
                ("String Bass", .bass, "String Bass"),
                ("Upright_Bass_take_6.flac", .bass, "Upright Bass take 6"),
                ("Gtr DI", .guitars, "Gtr DI"),
                ("EGTR_Riff_L.wav", .guitars, "EGTR Riff L"),
                ("EGTR_Riff_R.wav", .guitars, "EGTR Riff R"),
                ("AGTR_12str.wav", .guitars, "AGTR 12str"),
                ("04-GuitarSolo-03.wav", .guitars, "04-GuitarSolo-03"),
                ("Rhds", .keys, "Rhds"),
                ("Wurlitzer_DI.aif", .keys, "Wurlitzer DI"),
                ("Pno_Grand_02.wav", .keys, "Pno Grand 02"),
                ("EP2_F#m_85_BPM.wav", .keys, "EP2 F#m 85 BPM"),
                ("Piano - Consolidated.wav", .keys, "Piano"),
                ("Hammond B3", .keys, "Hammond B3"),
                ("Vln_1_L.wav", .orchestral, "Vln 1 L"),
                ("Vln_2_R.wav", .orchestral, "Vln 2 R"),
                ("Cellos_Stacc.wav", .orchestral, "Cellos Stacc"),
                ("Bassoon Solo", .orchestral, "Bassoon Solo"),
                ("Bass Clarinet", .orchestral, "Bass Clarinet"),
                ("Brass_Falls_01.wav", .orchestral, "Brass Falls 01"),
            ],
            [
                ("BV", .vocals, "BV"),
                ("LV", .vocals, "LV"),
                ("BV1_L.wav", .vocals, "BV1 L"),
                ("BV2_R.wav", .vocals, "BV2 R"),
                ("LV03_Comp_7.wav", .vocals, "LV03 Comp 7"),
                ("Vox Dbl", .vocals, "Vox Dbl"),
                ("Lead_Vox_Dbl_L_Take_03.wav", .vocals, "Lead Vox Dbl L Take 03"),
                ("Lead_Vox_Dbl_R_Take_03.wav", .vocals, "Lead Vox Dbl R Take 03"),
                ("BGVs_High_1.wav", .vocals, "BGVs High 1"),
                ("Ad_Libs_2.wav", .vocals, "Ad Libs 2"),
                ("Key Vox", .vocals, "Key Vox"),
                ("Vocal Synth", .synths, "Vocal Synth"),
                ("Subtle Pad", .synths, "Subtle Pad"),
                ("Juno60_Pluck_110BPM_Cm.wav", .synths, "Juno60 Pluck 110BPM Cm"),
                ("ARP_16ths_F#min_128.wav", .synths, "ARP 16ths F#min 128"),
                ("Serum_Lead_02_bip_3.wav", .synths, "Serum Lead 02 bip 3"),
                ("FX01_Swell.wav", .fx, "FX01 Swell"),
                ("Downlifter_8bars.wav", .fx, "Downlifter 8bars"),
                ("Telephone_Noise.wav", .fx, "Telephone Noise"),
                ("Room Tone.wav", .fx, "Room Tone"),
                ("SFX_Transition_04.caf", .fx, "SFX Transition 04"),
                ("Lead", .other, "Lead"),
                ("Lead_02.wav", .other, "Lead 02"),
                ("Audio_14.wav", .other, "Audio 14"),
                ("Track_09 copy copy.wav", .other, "Track 09"),
                ("Demo_Mix_128BPM_Am.mp3", .other, "Demo Mix 128BPM Am"),
                ("Tommy_rough.m4a", .other, "Tommy rough"),
                ("Hatred_ref.wav", .other, "Hatred ref"),
                ("Gtr + Piano", .other, "Gtr + Piano"),
                ("Vox & Drums", .other, "Vox & Drums"),
            ],
            [
                ("Nova - Bass Line - 01_LV.wav", .vocals, "01 LV"),
                ("Nova - Bass Line - 02_Gtr_DI.wav", .guitars, "02 Gtr DI"),
                ("Nova - Bass Line - 03_Rhds.wav", .keys, "03 Rhds"),
                ("Nova - Bass Line - 04_808.wav", .bass, "04 808"),
                ("Nova - Bass Line - 05_Lead.wav", .other, "05 Lead"),
            ],
            [
                ("MIA_Summer_Nights_01_KK.wav", .drums, "01 KK"),
                ("MIA_Summer_Nights_02_SN.wav", .drums, "02 SN"),
                ("MIA_Summer_Nights_03_OH_L.wav", .drums, "03 OH L"),
                ("MIA_Summer_Nights_04_OH_R.wav", .drums, "04 OH R"),
                ("MIA_Summer_Nights_05_BV.wav", .vocals, "05 BV"),
            ],
        ]
        var groups = 0, names = 0, total = 0
        for session in sessions {
            let tracks = session.enumerated().map { track($0.offset, $0.element.0) }
            let plan = SessionOrganizer.plan(tracks: tracks)
            var renamed = tracks
            for rename in plan.renames { renamed[rename.index].name = rename.name }
            XCTAssertEqual(Set(renamed.map(\.name)).count, tracks.count)
            let repeatPlan = SessionOrganizer.plan(tracks: renamed)
            XCTAssertTrue(repeatPlan.renames.isEmpty)
            XCTAssertEqual(repeatPlan.categories, plan.categories)
            for (id, (raw, group, expected)) in session.enumerated() {
                let actual = plan.renames.first { $0.index == id }?.name ?? raw
                total += 1
                if plan.categories[id] == group { groups += 1 }
                if actual == expected { names += 1 }
                XCTAssertEqual(plan.categories[id], group, raw)
                XCTAssertEqual(actual, expected, raw)
            }
        }
        print("Organize corpus: groups \(groups)/\(total), names \(names)/\(total)")
    }

    func testCleanedNamesStayDistinctAndStable() {
        let raw = ["Vox_Dbl_L_03.wav", "Vox Dbl L 03", "Vox Dbl L 03 [2]", "Vox_Dbl_L_03.aif copy",
                   "Vox Dbl R 03", "Vox Dbl L 03 copy 2", "Vox Dbl L 03 Take 4", "Master.wav", "Master"]
        var tracks = raw.enumerated().map { track($0.offset, $0.element) }
        let plan = SessionOrganizer.plan(tracks: tracks, stack: false)
        for rename in plan.renames { tracks[rename.index].name = rename.name }
        XCTAssertEqual(tracks.map(\.name), [
            "Vox Dbl L 03 [3]", "Vox Dbl L 03", "Vox Dbl L 03 [2]", "Vox Dbl L 03 [4]",
            "Vox Dbl R 03", "Vox Dbl L 03 copy 2", "Vox Dbl L 03 Take 4", "Master.wav", "Master",
        ])
        let next = SessionOrganizer.plan(tracks: tracks, stack: false)
        XCTAssertTrue(next.renames.isEmpty)
        XCTAssertEqual(next.categories, plan.categories)
    }

    func testSharedPerformanceLabelsSurviveAndRenameOffStillIgnoresSongTitle() {
        let takes = ["Vox_Dbl_01_L", "Vox_Dbl_02_R", "Vox_Dbl_03_C"].enumerated().map { track($0.offset, $0.element) }
        XCTAssertEqual(SessionOrganizer.plan(tracks: takes).renames.map(\.name), ["Vox Dbl 01 L", "Vox Dbl 02 R", "Vox Dbl 03 C"])
        let tracks = ["Ray - Drums - 01_BV", "Ray - Drums - 02_LV", "Ray - Drums - 03_Rhds", "Stereo Out"]
            .enumerated().map { track($0.offset, $0.element) }
        let plan = SessionOrganizer.plan(tracks: tracks, rename: false)
        XCTAssertTrue(plan.renames.isEmpty)
        XCTAssertEqual(plan.categories, [0: .vocals, 1: .vocals, 2: .keys])
        XCTAssertEqual(plan.stacks.first?.memberNames, Array(tracks.prefix(2)).map(\.name))
    }

    func testCompoundNamesRespectSeparatorsAndInstrumentFamilies() {
        for (label, group): (String, SessionOrganizer.Category) in [
            ("Bass + Guitar", .other), ("Vocal & Synth", .other), ("Kick + Riser", .other),
            ("808 HH", .drums), ("Vocal Pads", .synths), ("Bass Sax", .orchestral),
            ("OHL", .drums), ("OHR", .drums), ("GTRDI", .guitars), ("BVdbl2", .vocals),
            ("Rider", .other), ("Snarl", .other), ("Letters", .other),
            ("LeadVoxDbl", .vocals), ("Rhds2", .keys), ("OH01", .drums),
        ] {
            XCTAssertEqual(SessionOrganizer.category(name: label, type: .audio), group, label)
        }
    }

    func testCleanupStopsAtPerformanceDetailsAndHandlesUnnumberedExports() {
        let raw = ["Ray - Drum Kit - Vox.wav", "Ray - Drum Kit - Gtr.wav", "Ray - Drum Kit - Piano.wav"]
        let plan = SessionOrganizer.plan(tracks: raw.enumerated().map { track($0.offset, $0.element) })
        XCTAssertEqual(plan.renames.map(\.name), ["Vox", "Gtr", "Piano"])
        XCTAssertEqual(plan.categories, [0: .vocals, 1: .guitars, 2: .keys])
        let takes = ["Dbl_L_01_Vox", "Dbl_L_02_Gtr", "Dbl_L_03_Piano"].enumerated().map { track($0.offset, $0.element) }
        XCTAssertEqual(SessionOrganizer.plan(tracks: takes).renames.map(\.name), ["Dbl L 01 Vox", "Dbl L 02 Gtr", "Dbl L 03 Piano"])
        XCTAssertEqual(SessionOrganizer.cleanName("Vox_Dbl_2 copy .WAV"), "Vox Dbl 2")
    }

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
        XCTAssertEqual(SessionOrganizer.category(name: "Subtle Pad", type: .audio), .synths)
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
        XCTAssertEqual(tracks.map(\.name), ["Pad", "Drums"])
        let synths = SessionOrganizer.Category.synths.defaultColor
        let drums = SessionOrganizer.Category.drums.defaultColor
        XCTAssertEqual(tracks.map(\.color), [synths, drums])
        let colors = await cache.assignedColors
        XCTAssertEqual(colors, ["Pad": synths, "Drums": drums, "Kick": drums, "Snare": drums],
                       "The closed stack and its hidden members retain their assigned colors under their final names")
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
        let mutations = await channel.calls.map(\.operation).filter { $0 != "track.get_tracks" }
        XCTAssertEqual(mutations, [
            "track.close_stacks", "track.rename", "track.set_color", "track.set_color", "track.create_stack", "track.close_stacks",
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
        XCTAssertTrue(text(result).contains("accepted Color 1 for tracks [0, 1]"))
    }

    func testSecondOrganizeSkipsAssignedColorsAndClosedStackMembers() async {
        let channel = FakeLogicChannel(tracks: [track(0, "KK.wav"), track(1, "SN"), track(2, "LV.wav")])
        let (router, cache) = await setUp(channel)
        let first = await OrganizeDispatcher.handle(params: [:], router: router, cache: cache)
        XCTAssertFalse(first.isError == true, text(first))
        let created = await cache.getTracks()
        XCTAssertEqual(created.map(\.name), ["Drums", "LV"])
        let start = await channel.calls.count
        let second = await OrganizeDispatcher.handle(params: [:], router: router, cache: cache)
        XCTAssertFalse(second.isError == true, text(second))
        let calls = await channel.calls.dropFirst(start).map(\.operation)
        XCTAssertEqual(calls.filter { !["track.close_stacks", "track.get_tracks"].contains($0) }, [])
        let visible = await cache.getTracks()
        XCTAssertEqual(visible.map(\.name), created.map(\.name))
        XCTAssertEqual(visible.map(\.color), created.map(\.color))
    }

    func testClosingNewStacksCanFailAfterCreation() async {
        let channel = FakeLogicChannel(tracks: [track(0, "Kick"), track(1, "Snare")], failing: "close_new_stacks")
        let (router, cache) = await setUp(channel)
        let result = await OrganizeDispatcher.handle(params: [:], router: router, cache: cache)
        XCTAssertTrue(result.isError == true)
        for detail in ["Stopped at close new stacks", "stacked", "0 Drums [stack]", "1 Kick", "2 Snare"] {
            XCTAssertTrue(text(result).contains(detail), text(result))
        }
    }

    func testPartialStackFailureReadsBackActualStateAndListsSkippedSteps() async {
        let channel = FakeLogicChannel(tracks: [track(0, "Kick.wav"), track(1, "SN"), track(2, "BV"), track(3, "LV")],
                                       failing: "name_new_stack")
        let (router, cache) = await setUp(channel)
        let result = await OrganizeDispatcher.handle(params: [:], router: router, cache: cache)
        let message = text(result)
        XCTAssertTrue(result.isError == true, message)
        for detail in ["renamed track 0 to Kick", "color readback unavailable", "Stopped at stack Drums",
                       "could not name", "Not attempted: stack Vocals", "0 Stack 1 [stack]", "1 Kick", "4 LV"] {
            XCTAssertTrue(message.contains(detail), message)
        }
        let visible = await cache.getTracks()
        XCTAssertEqual(visible.map(\.name), ["Stack 1", "Kick", "SN", "BV", "LV"])
    }

    func testRenameFailureSkipsRemainingRenamesColorsAndStacks() async {
        let channel = FakeLogicChannel(tracks: [track(0, "Kick.wav"), track(1, "Snare.wav")], failing: "track.rename")
        let (router, cache) = await setUp(channel)
        let result = await OrganizeDispatcher.handle(params: [:], router: router, cache: cache)
        XCTAssertTrue(result.isError == true)
        XCTAssertTrue(text(result).contains("Not attempted: rename track 1; color tracks [0, 1]; stack Drums"), text(result))
        let names = await cache.getTracks().map(\.name)
        XCTAssertEqual(names, ["Kick.wav", "Snare.wav"])
    }

    func testConflictingExactNamesStopBeforeAnyRename() async {
        let channel = FakeLogicChannel(tracks: [track(0, "Kick.wav"), track(1, "Snare")])
        let (router, cache) = await setUp(channel)
        let result = await OrganizeDispatcher.handle(params: ["names": .object(["0": .string("Snare")])], router: router, cache: cache)
        XCTAssertTrue(result.isError == true, text(result))
        let visible = await cache.getTracks()
        XCTAssertEqual(visible.map(\.name), ["Kick.wav", "Snare"])
    }

    func testColorFailureReportsEarlierRenameEvenWhenReadbackFails() async {
        let channel = FakeLogicChannel(tracks: [track(0, "Kick.wav"), track(1, "Snare")], failing: "track.set_color",
                                       failReadback: true)
        let (router, cache) = await setUp(channel)
        let result = await OrganizeDispatcher.handle(params: [:], router: router, cache: cache)
        XCTAssertTrue(result.isError == true)
        for detail in ["renamed track 0 to Kick", "Stopped at color tracks [0, 1]", "Not attempted: stack Drums",
                       "Current track list unavailable"] {
            XCTAssertTrue(text(result).contains(detail), text(result))
        }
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
    private var openMembers = Set<String>()
    private let stackKind: String
    private let failing: String?
    private let failReadback: Bool
    /// Track lists to return from successive reads, for flows whose Logic-side
    /// effect the fake does not model. Empty means serve `tracks`.
    private var script: [[TrackState]]

    private let selected: [Int]

    init(tracks: [TrackState], stackKind: String = "folder", failing: String? = nil,
         script: [[TrackState]] = [], selected: [Int] = [], failReadback: Bool = false) {
        self.tracks = tracks
        self.stackKind = stackKind
        self.failing = failing
        self.failReadback = failReadback
        self.script = script
        self.selected = selected
    }

    private func reindex() {
        tracks = tracks.enumerated().map { offset, track in
            var copy = TrackState(id: offset, name: track.name, type: track.type)
            copy.isStack = track.isStack
            copy.number = track.number
            return copy
        }
    }

    func start() async throws {}
    func stop() async {}
    func healthCheck() async -> ChannelHealth { .healthy() }

    func execute(operation: String, params: [String: String]) async -> ChannelResult {
        calls.append((operation, params))
        if operation == failing { return .error("\(operation) failed") }
        switch operation {
        case "track.get_tracks":
            if failReadback && calls.contains(where: { $0.operation == failing }) { return .error("Read failed") }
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
        case "track.close_stacks":
            if failing == "close_new_stacks" && !openMembers.isEmpty { return .error("Stack stayed open") }
            tracks.removeAll { openMembers.contains($0.name) && !$0.isStack }
            openMembers.removeAll()
            reindex()
            return .success("ok")
        case "track.create_stack":
            let rows = (params["indices"] ?? "").split(separator: ",").compactMap { Int($0) }
            guard let top = rows.min() else { return .success("ok") }
            let members = rows.map { tracks[$0] }
            openMembers.formUnion(members.map(\.name))
            tracks.removeAll { rows.contains($0.id) }
            var main = TrackState(id: 0, name: params["name"] ?? "Stack", type: .aux)
            main.isStack = true
            tracks.insert(contentsOf: [main] + members, at: min(top, tracks.count))
            if failing == "name_new_stack" {
                tracks[top].name = "Stack 1"
                reindex()
                return .error("Created the stack but could not name it")
            }
            reindex()
            return .success("{\"stackIndex\":\(top)}")
        default:
            return .success("ok")
        }
    }
}
