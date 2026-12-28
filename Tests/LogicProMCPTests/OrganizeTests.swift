import ApplicationServices
import Foundation
import MCP
import XCTest
@testable import LogicProMCP

final class SessionOrganizerTests: XCTestCase {
    func testStudioNames() {
        checkGroups([
            ("drums", "01_KK_In.wav|02_KK_Out.aif|03_SN_top_57.wav|04_SN_btm.wav|OH L|OH_R.WAV|HH01_closed.wav"),
            ("drums", "Tom1_Rack.wav|Tom2_Floor.aiff|Kick2_bip.wav|Snare_Clap_bounce.wav|Bass Drum|808 Kick G#"),
            ("drums", "Ride_02.L.wav|Tambourine_3.wav copy|  Shaker__loop_97BPM.wav  |MIA_Summer_Nights_01_KK.wav"),
            ("drums", "MIA_Summer_Nights_02_SN.wav|MIA_Summer_Nights_03_OH_L.wav|MIA_Summer_Nights_04_OH_R.wav"),
            ("bass", "808|808_Am_140bpm.wav|Bass_Gtr_DI.wav|SubBass_D#_v2.aif|Synth Bass 02|String Bass"),
            ("bass", "Upright_Bass_take_6.flac"),
            ("guitars", "Gtr DI|EGTR_Riff_L.wav|EGTR_Riff_R.wav|AGTR_12str.wav|04-GuitarSolo-03.wav"),
            ("keys", "Rhds|Wurlitzer_DI.aif|Pno_Grand_02.wav|EP2_F#m_85_BPM.wav|Piano - Consolidated.wav|Hammond B3"),
            ("orchestral", "Vln_1_L.wav|Vln_2_R.wav|Cellos_Stacc.wav|Bassoon Solo|Bass Clarinet|Brass_Falls_01.wav"),
            ("vocals", "BV|LV|BV1_L.wav|BV2_R.wav|LV03_Comp_7.wav|Vox Dbl|Lead_Vox_Dbl_L_Take_03.wav"),
            ("vocals", "Lead_Vox_Dbl_R_Take_03.wav|BGVs_High_1.wav|Ad_Libs_2.wav|Key Vox|MIA_Summer_Nights_05_BV.wav"),
            ("synths", "Vocal Synth|Subtle Pad|Juno60_Pluck_110BPM_Cm.wav|ARP_16ths_F#min_128.wav|Serum_Lead_02_bip_3.wav"),
            ("fx", "FX01_Swell.wav|Downlifter_8bars.wav|Telephone_Noise.wav|Room Tone.wav|SFX_Transition_04.caf"),
            ("other", "Lead|Lead_02.wav|Audio_14.wav|Track_09 copy copy.wav|Demo_Mix_128BPM_Am.mp3"),
            ("other", "Gtr + Piano|Vox & Drums"),
            ("vocals", "Nova - Bass Line - 01_LV.wav"),
            ("guitars", "Nova - Bass Line - 02_Gtr_DI.wav"),
            ("keys", "Nova - Bass Line - 03_Rhds.wav"),
            ("bass", "Nova - Bass Line - 04_808.wav"),
            ("other", "Nova - Bass Line - 05_Lead.wav"),
        ], count: 78, knownMisses: ["Nova - Bass Line - 05_Lead.wav"])
    }

    func testIndependentSessions() {
        checkGroups([
            ("vocals", "MH_Glasshouse_LD VOX COMP|MH_Glasshouse_LD VOX DBL L|MH_Glasshouse_LD VOX DBL R"),
            ("vocals", "MH_Glasshouse_BGV Hi 1 L|MH_Glasshouse_BGV Hi 1 R|MH_Glasshouse_BGV Low 2"),
            ("vocals", "MH_Glasshouse_Adlibs_tk4|MH_Glasshouse_Whisper Vrs2|MH_Glasshouse_Oohs Bridge"),
            ("vocals", "MH_Glasshouse_vox chop 3|Jess Vox SM7.04_12|vox_chant_HEY_02|hook ruff tk 7|12-Voz Principal"),
            ("vocals", "13-Stimme Hook"),
            ("vocals/synths", "MH_Glasshouse_Vocoder"),
            ("vocals/fx", "MH_Glasshouse_VoxThrow Dly PRINT"),
            ("drums", "MH_Glasshouse_Kik|MH_Glasshouse_Clap Stack|Kick In.04_12|Kick Out.04_12|Snaer Top.04_12"),
            ("drums", "Snr Btm.04_12|OH L.04_12|OH R.04_12|KSHMR_Kick_12_Punchy|OS_HH_Roll_Triplet_145|Open Hat Metro"),
            ("drums", "snappy clap [prodbymako]|Rimshot dry|perc loop 2 (142bpm)|phonk cowbell|kick2|1-Kick 909"),
            ("drums", "2-hihatopenloop|3-Drum Rack|4-Bombo|5-Caja reggaeton"),
            ("bass", "MH_Glasshouse_808 Sub|Bass DI.04_12|Bass B15.04_12|Zay 808 (F#)|808 glide copy|6-Reese Mid"),
            ("synths", "MH_Glasshouse_Juno Pad|1m04_v7_Synth Pulse 110|9-leadsynth|11-Arp Plucky Am 128"),
            ("keys", "MH_Glasshouse_Pno Felt|B3 Lo.04_12|B3 Hi.04_12|Wurli Amp.04_12|18-Clavier L"),
            ("guitars", "MH_Glasshouse_AcGtr DT L|MH_Glasshouse_AcGtr DT R|Mike Gtr 57.04_12|Mike Gtr 121.04_12"),
            ("guitars", "Lap Steel.04_12|SPLICE_sad_guitar_loop_Gm_142bpm|1m04_v7_Gtr Bowed|19-Gitarre clean"),
            ("other", "MH_Glasshouse_Ruff Ref 2TRK|Talkback.04_12|1m04_v7_Temp Dial|17-Insert 14|20-Audio"),
            ("drums/other", "Floor.04_12|Rm Far Mono.04_12"),
            ("orchestral/other", "Bari Sax.04_12"),
            ("other/fx", "Crowd Mic L.04_12"),
            ("other/synths/keys", "Cymatics - Lofi Melody Loop 3 - 142 BPM C Min"),
            ("orchestral", "flute_loop_Ebm_142|1m04_v7_Vln1 Legato|1m04_v7_Vln2 Spicc|1m04_v7_Vla Trem|1m04_v7_Vc Pizz"),
            ("orchestral", "1m04_v7_Basses Sus|1m04_v7_Contrabbasso|1m04_v7_Bass Clar|1m04_v7_Bass Tbn|1m04_v7_Cor Anglais"),
            ("orchestral", "1m04_v7_Hrns a4|1m04_v7_Harp Gliss"),
            ("synths/keys", "dark bell pluck"),
            ("vocals/orchestral", "Choir One Shot C|1m04_v7_Choir Ahs"),
            ("fx", "gunshot|14-Downlifter|15-White Noise Swp"),
            ("fx/other", "vinyl crackle"),
            ("other/vocals/fx", "producer tag"),
            ("orchestral/drums", "1m04_v7_Timp Rolls"),
            ("drums/orchestral", "1m04_v7_Taiko Ens|1m04_v7_Gran Cassa"),
            ("keys/orchestral", "1m04_v7_Celeste"),
            ("fx/synths", "1m04_v7_Braam"),
            ("bass/synths", "7-Acid 303"),
            ("synths/other", "8-Serum|10-Sytrus #2"),
            ("synths/fx", "16-atmos drone"),
        ], count: 100, knownMisses: ["Snaer Top.04_12", "1m04_v7_Basses Sus"])
    }

    private func checkGroups(_ cases: [(String, String)], count: Int, knownMisses: Set<String> = []) {
        let rows = cases.flatMap { groups, names in names.split(separator: "|").map { (groups, String($0)) } }
        XCTAssertEqual(rows.count, count)
        let tracks = rows.enumerated().map { track($0.offset, $0.element.1) }
        let plan = SessionOrganizer.plan(tracks: tracks)
        for (i, row) in rows.enumerated() {
            let actual = plan.categories[i]?.rawValue ?? "missing"
            if !row.0.split(separator: "/").contains(Substring(actual)) {
                XCTAssertTrue(knownMisses.contains(row.1), "\(row.1) grouped as \(actual), expected \(row.0)")
            }
        }
    }

    func testJoinedNamesKeepTheirInstrument() {
        let stems: [SessionOrganizer.Category: String] = [
            .vocals: "vox vocal voc voice bgv adlib harmony harm choir singer rap hook verse chorus bridge prechorus intro outro backing dbl double",
            .drums: "kick kik snare snr hat hihat tom cymbal crash ride overhead drum clap rim perc shaker tamb conga bongo cowbell break room",
            .bass: "bass sub 808", .guitars: "gtr guitar acoustic strat tele riff", .keys: "piano keys key rhodes wurli organ epiano clav",
            .orchestral: "string violin viola cello orch brass horn trumpet trombone sax flute woodwind harp",
            .synths: "synth pad pluck arp saw juno moog serum chord bell",
            .fx: "sfx riser impact sweep noise whoosh uplifter downlifter reverse verb reverb delay atmos foley",
        ]
        for (group, list) in stems {
            for stem in list.split(separator: " ").map(String.init) {
                for name in [stem, stem + "s", stem + "es", stem + "in", stem + "di", stem + "loop",
                             stem + "01", stem + "Main", stem.uppercased() + "L"] {
                    XCTAssertEqual(SessionOrganizer.category(name: name, type: .audio), group, name)
                }
            }
        }
    }

    func testCleanupPreservesDistinguishingWordsAndNumbers() {
        let raw = ["Bass", "Bass DI", "Kick", "Kick", "Kick.wav", "Synth", "Synth Bounce", "Synth bip",
                   "Nova - Vox - Lead", "Vox_Dbl_L_03.wav copy", "Vox_Dbl_R_03.wav", "Audio_2 copy 3", "Master.wav"]
        var tracks = raw.enumerated().map { track($0.offset, $0.element) }
        let plan = SessionOrganizer.plan(tracks: tracks)
        XCTAssertEqual(plan.stacks.first?.name, "Bass")
        for rename in plan.renames { tracks[rename.index].name = rename.name }
        XCTAssertEqual(tracks.map(\.name), Array(raw.prefix(9)) + ["Vox Dbl L 03", "Vox Dbl R 03", "Audio 2 copy 3", "Master.wav"])
        XCTAssertTrue(SessionOrganizer.plan(tracks: tracks).renames.isEmpty)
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
            ("Cymatics - Sad Guitar - 142 BPM C Min", .guitars), ("My Song - Piano - 85 BPM.wav", .keys),
            ("Song - Bass - 01 Take", .bass), ("Artist - Vox - 02 Comp", .vocals), ("Song - Kick - 01 Dbl", .drums),
            ("Bass Synth L/R", .bass), ("Vox w/ Reverb", .vocals), ("Snare + Verb", .drums), ("Piano and Delay", .keys),
            ("DarkPiano", .keys), ("UprightBass", .bass), ("RhythmGtr", .guitars), ("RackTom1", .drums),
            ("FlrTom", .drums), ("GangVox", .vocals), ("NylonGtr", .guitars), ("ProphetPad", .synths),
            ("DubChord", .synths), ("M1Organ", .keys), ("OHs", .drums), ("BGVs", .vocals), ("LVDbl", .vocals),
            ("McCoy Vox", .vocals), ("iPad Synth", .synths), ("Room Reverb", .fx), ("Sub Riser", .fx),
            ("Acoustic Pad", .synths), ("DrumLoop Bass", .other),
            ("Kick Piano", .other), ("Gtr Harmony", .guitars), ("Vox & Piano", .other), ("Piano Pad", .keys),
            ("Piano Chords", .keys), ("Acoustic Bass", .bass), ("Ride Bell", .drums), ("Bass Riff", .bass),
            ("Vox Room", .vocals), ("Vox + Drums", .other), ("Breakdown", .other), ("Snare 808", .drums),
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

    func testMixerStripsFollowTheTracks() {
        let tracks = ["Beat", "Hook 1", "Reverb"]
        func strips(_ names: [String]) -> [Int?]? {
            SessionOrganizer.mixerStrips(stripNames: names, trackNames: tracks)
        }
        XCTAssertEqual(strips(tracks + ["Stereo Out", "Master"]), [0, 1, 2])
        XCTAssertNil(strips(["Beat", "Hook 1"]))
        XCTAssertNil(strips(["Reverb", "Hook 1", "Beat"]), "strips in another order name other tracks")
        XCTAssertNil(SessionOrganizer.mixerStrips(stripNames: [], trackNames: []))
    }

    /// Strips are listed as (name, whether it has Logic's track stack button).
    private func strips(_ strips: [(String, Bool)], for tracks: [(String, Bool)]) -> [Int?]? {
        SessionOrganizer.mixerStrips(
            stripNames: strips.map(\.0), stackStrips: Set(strips.indices.filter { strips[$0].1 }),
            trackNames: tracks.map(\.0), stackRows: Set(tracks.indices.filter { tracks[$0].1 })
        )
    }

    /// A stack was matched to whatever strip came next. Flattening then trusted a VCA's strip to say
    /// what the stack was, which could delete a summing stack's plug-ins.
    func testAStackIsNeverMatchedToTheStripThatHappensToComeNext() {
        let tracks = [("Kick", false), ("Vocals", true), ("Bass", false)]
        XCTAssertEqual(strips([("Kick", false), ("VCA 1", false), ("Sub 1", true), ("Bass", false), ("Stereo Out", false)],
                              for: tracks), [0, 2, 3])
        XCTAssertEqual(strips([("Kick", false), ("VCA 1", false), ("Sub 1", false), ("Bass", false), ("Stereo Out", false)],
                              for: tracks), [0, nil, 3], "no strip shows a stack button, and none has the stack's name")
        XCTAssertEqual(strips([("VCA 1", false), ("Sub 1", true), ("Bass", false)], for: [("Vocals", true), ("Bass", false)]),
                       [1, 2], "a stack in the first row")
        XCTAssertEqual(strips([("Kick", false), ("Sub 1", true), ("Aux 2", false), ("Stereo Out", false)],
                              for: [("Kick", false), ("Vocals", true)]), [0, 1], "a stack in the last row")
    }

    func testOnlyStacks() {
        let tracks = [("Drums", true), ("Vocals", true)]
        XCTAssertEqual(strips([("Sub 1", true), ("VCA 1", false), ("Sub 2", true), ("Stereo Out", false)], for: tracks), [0, 2])
        XCTAssertEqual(strips([("Sub 1", true), ("Sub 2", true), ("Sub 3", true)], for: tracks), [nil, nil],
                       "one stack is hidden, and nothing says which")
    }

    /// Recorded in Logic 13: flattening the stack "Toms" and building it again left a strip named "Toms".
    func testAStripLeftBehindByAFlattenedStackIsNotTheStack() {
        XCTAssertEqual(strips(
            [("Audio 1", false), ("Sub 1", true), ("Sum 1", true), ("Toms", true), ("Stereo Out", false), ("Master", false), ("Toms", false)],
            for: [("Audio 1", false), ("Sub 1", true), ("Sum 1", true), ("Toms", true)]), [0, 1, 2, 3])
    }

    /// Measured in Logic 13 with the output track shown: a bus without a track sits before the output.
    func testStripsWithoutAVisibleTrackDoNotBlockTheOthers() {
        XCTAssertEqual(strips([("Kick", false), ("Snare", false), ("Aux 3", false), ("Aux 2", false), ("Stereo Out", false), ("Master", false)],
                              for: [("Kick", false), ("Snare", false), ("Aux 3", false), ("Stereo Out", false)]), [0, 1, 2, 4])
        XCTAssertEqual(strips([("Kick", false), ("Hidden", false), ("Sub 1", true), ("Bass", false)],
                              for: [("Kick", false), ("Vocals", true), ("Bass", false)]), [0, 2, 3], "a hidden track")
    }

    func testAStripThatCouldBeEitherOfTwoIsNotGuessed() {
        XCTAssertEqual(strips([("Kick", false), ("Verb", false), ("Verb", false), ("Stereo Out", false)],
                              for: [("Kick", false), ("Verb", false), ("Stereo Out", false)]), [0, nil, 3])
        XCTAssertEqual(strips([("Gtr", false), ("Gtr", false), ("Stereo Out", false)], for: [("Gtr", false), ("Gtr", false)]),
                       [0, 1], "two tracks, two strips")
        XCTAssertEqual(strips([("Sub 1", true), ("Drums", false), ("Bass", false)], for: [("Drums", true), ("Drums", false), ("Bass", false)]),
                       [0, 1, 2], "a stack and its track share a name")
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
        let channel = FakeLogicChannel(tracks: start, stackKind: "folder", script: [start, start, start, flat])
        let (router, cache) = await setUp(channel)

        let result = await TrackDispatcher.handle(
            command: "stack_add",
            params: ["stack": .int(1), "indices": .array([.int(0)])],
            router: router, cache: cache
        )

        XCTAssertFalse(result.isError == true, text(result))
        let operations = await channel.calls.map(\.operation)
        XCTAssertEqual(operations, [
            "track.get_tracks", "track.get_stack_kind", "track.read_closed", "track.get_tracks",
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
        let channel = FakeLogicChannel(tracks: flat, script: [open, closed, open, flat])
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
        let channel = FakeLogicChannel(tracks: flat, script: [closed, closed, closed, flat])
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

    private func stackAt(_ id: Int, _ name: String, _ number: Int) -> TrackState {
        var stack = numbered(id, name, number)
        stack.isStack = true
        return stack
    }

    /// The row from before the stacks were closed was flattened, whatever had moved there since.
    func testTheStackIsFoundAgainAfterTheStacksWereClosedAndOpened() async {
        let before = [stackAt(0, "Outer", 1), stackAt(1, "Inner", 2), numbered(2, "Tom 1", 3), numbered(3, "Tom 2", 4),
                      stackAt(4, "Keys", 5), numbered(5, "Piano", 6), numbered(6, "Organ", 7), numbered(7, "Vox", 8)]
        let closed = [stackAt(0, "Outer", 1), stackAt(1, "Keys", 5), numbered(2, "Vox", 8)]
        // "Inner" stayed closed, so its tracks are gone and every later row moved up.
        let moved = [stackAt(0, "Outer", 1), stackAt(1, "Inner", 2), stackAt(2, "Keys", 5),
                     numbered(3, "Piano", 6), numbered(4, "Organ", 7), numbered(5, "Vox", 8)]
        let replaced = [stackAt(0, "Outer", 1), stackAt(1, "Drums", 5), numbered(2, "Vox", 8)]
        for (after, expected) in [(moved, "2"), (replaced, nil)] as [([TrackState], String?)] {
            let channel = FakeLogicChannel(tracks: after, failing: "track.create_stack", script: [before, closed, after])
            let (router, cache) = await setUp(channel)
            _ = await TrackDispatcher.handle(
                command: "stack_remove", params: ["stack": .int(4), "indices": .array([.int(5)])], router: router, cache: cache
            )
            let flattened = await channel.calls.first { $0.operation == "track.flatten_stack" }
            XCTAssertEqual(flattened?.params["index"], expected)
            if expected != nil {
                XCTAssertEqual(flattened?.params["number"], "5")
                XCTAssertEqual(flattened?.params["name"], "Keys")
            }
        }
    }

    /// Nothing follows the last stack, so no gap showed that its tracks were already in a stack.
    func testStackAddRefusesATrackFromTheOpenLastStack() async {
        let open = [stackAt(0, "Drums", 1), numbered(1, "Kick", 2), stackAt(2, "Keys", 3), numbered(3, "Piano", 4), numbered(4, "Organ", 5)]
        let closed = [stackAt(0, "Drums", 1), stackAt(1, "Keys", 3)]
        let channel = FakeLogicChannel(tracks: open, script: [open, closed, open])
        let (router, cache) = await setUp(channel)
        let result = await TrackDispatcher.handle(
            command: "stack_add", params: ["stack": .int(0), "indices": .array([.int(4)])], router: router, cache: cache
        )
        XCTAssertTrue(result.isError == true, text(result))
        XCTAssertTrue(text(result).contains("Track 4 ('Organ') is already in a stack"), text(result))
        let operations = await channel.calls.map(\.operation)
        XCTAssertFalse(operations.contains("track.flatten_stack"))
    }

    /// Refused calls used to close every stack first and leave them closed.
    func testARefusedStackChangeNeverOpensOrClosesAStack() async {
        var drums = numbered(0, "Drums", 1)
        drums.isStack = true
        let open = [drums, numbered(1, "Kick", 2), numbered(2, "Clap", 3)]
        for (command, kind, failing) in [("stack_add", "summing", nil), ("stack_remove", "summing", nil),
                                         ("stack_remove", "folder", "track.get_stack_kind")] as [(String, String, String?)] {
            let channel = FakeLogicChannel(tracks: open, stackKind: kind, failing: failing)
            let (router, cache) = await setUp(channel)
            let result = await TrackDispatcher.handle(
                command: command, params: ["stack": .int(0), "indices": .array([.int(1)])], router: router, cache: cache
            )
            XCTAssertTrue(result.isError == true)
            let operations = await channel.calls.map(\.operation)
            XCTAssertEqual(operations, ["track.get_tracks", "track.get_stack_kind"], command)
        }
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

        let result = await organize(params: [:], router: router, cache: cache)

        XCTAssertFalse(result.isError == true, text(result))
        let tracks = await cache.getTracks()
        XCTAssertEqual(tracks.map(\.name), ["Pad", "Drums"])
        let synths = SessionOrganizer.Category.synths.defaultColor
        let drums = SessionOrganizer.Category.drums.defaultColor
        XCTAssertEqual(tracks.map(\.color), [synths, drums])
        let reopened = await cache.updateTracks(tracks + [track(2, "Kick"), track(3, "Snare")])
        XCTAssertEqual(reopened.map(\.color), [synths, drums, drums, drums])
        let colored = await channel.calls.filter { $0.operation == "track.set_color" }.map { $0.params["indices"] }
        XCTAssertFalse(colored.contains("1"), "the new stack row is never clicked; Logic gives it its first track's color")
    }

    func testOrganizeDryRunChangesNothing() async {
        let channel = FakeLogicChannel(tracks: [track(0, "Kick.wav"), track(1, "Snare"), track(2, "Vox")])
        let (router, cache) = await setUp(channel)

        let result = await organize(params: ["dry_run": .bool(true)], router: router, cache: cache)

        XCTAssertFalse(result.isError == true)
        let operations = await channel.calls.map(\.operation)
        XCTAssertEqual(operations, ["track.get_tracks"])
        XCTAssertTrue(text(result).contains("stack Drums: Kick, Snare"))
    }

    func testOrganizeRunsRenameThenColorThenStack() async {
        let channel = FakeLogicChannel(tracks: [track(0, "Kick.wav"), track(1, "Snare"), track(2, "Vox")])
        let (router, cache) = await setUp(channel)

        let result = await organize(params: [:], router: router, cache: cache)

        XCTAssertFalse(result.isError == true, text(result))
        let mutations = await channel.calls.map(\.operation).filter { !$0.contains(".get_") }
        XCTAssertEqual(mutations, [
            "track.rename", "track.set_color", "track.set_color", "track.close_color_windows",
            "track.create_stack", "track.close_stacks",
        ], "a new stack inherits its first track's color")
        let destinations = await channel.writeProjects
        XCTAssertEqual(destinations, Array(repeating: "Original", count: mutations.count))
        let create = await channel.calls.first { $0.operation == "track.create_stack" }
        XCTAssertEqual(create?.params, ["indices": "0,1", "kind": "folder", "name": "Drums"])
    }

    func testOrganizeStopsAndReportsWhenAStepFails() async {
        let channel = FakeLogicChannel(tracks: [track(0, "Kick"), track(1, "Snare")], failing: "track.create_stack")
        let (router, cache) = await setUp(channel)

        let result = await organize(params: [:], router: router, cache: cache)

        XCTAssertTrue(result.isError == true)
        XCTAssertTrue(text(result).contains("Stopped at stack Drums"))
        XCTAssertTrue(text(result).contains("Color 1 for tracks [0, 1] (Logic recorded the change)"))
    }

    /// Logic ignored every color after the first, and organize reported them all as accepted.
    func testOrganizeSaysWhichColorsLogicDidNotRecord() async {
        for (changed, words) in [(false, "Logic recorded no change"), (nil, "sent, not confirmed")] as [(Bool?, String)] {
            let channel = FakeLogicChannel(tracks: [track(0, "Kick"), track(1, "Pad")], colorChanged: changed)
            let (router, cache) = await setUp(channel)
            let result = await organize(params: [:], router: router, cache: cache)
            XCTAssertFalse(result.isError == true, text(result))
            XCTAssertEqual(text(result).components(separatedBy: words).count - 1, 2, text(result))
            XCTAssertFalse(text(result).contains("recorded the change"), text(result))
            let remembered = await cache.getTracks().map(\.color)
            XCTAssertEqual(remembered, [nil, nil], "a color Logic did not record is not known")
        }
    }

    func testOrganizeClosesTheColorWindowsOnceEvenWhenAColorFails() async {
        for failing in [nil, "track.set_color"] {
            let channel = FakeLogicChannel(tracks: [track(0, "Kick"), track(1, "Pad"), track(2, "Vox")], failing: failing)
            let (router, cache) = await setUp(channel)
            _ = await organize(params: ["stack": .bool(false)], router: router, cache: cache)
            let calls = await channel.calls.map(\.operation).filter { !$0.contains(".get_") }
            XCTAssertEqual(calls.filter { $0 == "track.close_color_windows" }.count, 1)
            XCTAssertEqual(calls.last, "track.close_color_windows")
        }
    }

    func testSecondOrganizeOnlyResendsLooseTrackColors() async {
        let channel = FakeLogicChannel(tracks: [track(0, "KK.wav"), track(1, "SN"), track(2, "Sky High 01 LV.wav"),
                                               track(3, "Sky High 02 Rhds.wav"), track(4, "Sky High 03 Gtr.wav")])
        let (router, cache) = await setUp(channel)
        let first = await organize(params: [:], router: router, cache: cache)
        XCTAssertFalse(first.isError == true, text(first))
        let created = await cache.getTracks()
        XCTAssertEqual(created.map(\.name), ["Drums", "Sky High 01 LV", "Sky High 02 Rhds", "Sky High 03 Gtr"])
        let start = await channel.calls.count
        let second = await organize(params: [:], router: router, cache: cache)
        XCTAssertFalse(second.isError == true, text(second))
        let calls = await channel.calls.dropFirst(start).map(\.operation)
        XCTAssertEqual(calls.filter { !$0.contains(".get_") }, Array(repeating: "track.set_color", count: 3) + ["track.close_color_windows"])
        let visible = await cache.getTracks()
        XCTAssertEqual(visible.map(\.name), created.map(\.name))
        XCTAssertEqual(visible.map(\.color), created.map(\.color))
    }

    func testWritesRequireTheOriginalWindowAndDocument() async {
        let window = AXUIElementCreateSystemWide()
        let saved = ProjectIdentity(title: nil, document: URL(fileURLWithPath: "/A/Song.logicx"))!
        let original = ProjectWindow(window: window, project: saved)
        let other = ProjectIdentity(title: nil, document: URL(fileURLWithPath: "/B/Song.logicx"))!
        await ProjectWindow.$target.withValue(original) {
            for changed in [ProjectWindow(window: window, project: other),
                            ProjectWindow(window: AXUIElementCreateApplication(getpid()), project: saved)] {
                let failure = await ProjectWindow.writeError { .success(changed) }
                XCTAssertEqual(failure, ProjectWindow.Failure.changed.rawValue)
            }
            var attempts = 0
            let failure = await ProjectWindow.writeError {
                attempts += 1
                return .success(attempts == 1 ? testWindow("Song") : original)
            }
            XCTAssertNil(failure)
            XCTAssertEqual(attempts, 2)
        }
        XCTAssertNil(ProjectWindow.target)
    }

    func testProjectSwitchStopsBeforeEachWrite() async {
        let writes = ["track.rename", "track.rename", "track.set_color", "track.create_stack", "track.close_stacks"]
        for limit in 1..<writes.count {
            let channel = FakeLogicChannel(tracks: [track(0, "Kick.wav"), track(1, "Snare.wav")])
            let (router, cache) = await setUp(channel)
            let result = await organize(params: [:], router: router, cache: cache) {
                let calls = await channel.calls.map(\.operation).filter { $0 != "project.get_identity" }
                if limit == 3 { return calls.suffix(2) == ["track.close_color_windows", "track.get_tracks"] ? .changed : .current }
                if limit == 4 { return calls.suffix(2) == ["track.create_stack", "track.get_tracks"] ? .changed : .current }
                return calls.filter { !$0.contains(".get_") }.count < limit ? .current : .changed
            }
            // Closing the server's own color windows changes no project.
            let actual = await channel.calls.map(\.operation).filter { !$0.contains(".get_") && $0 != "track.close_color_windows" }
            XCTAssertEqual(actual, Array(writes.prefix(limit)), "Switch before \(writes[limit])")
            XCTAssertTrue(result.isError == true && text(result).contains("project changed"), text(result))
            XCTAssertTrue(text(result).contains("renamed track 0 to Kick"), text(result))
            XCTAssertFalse(text(result).contains("confirmed stacks closed"), text(result))
        }
    }

    func testProjectReadErrorsAndSwitchBeforeClosing() async {
        let cases: [(ProjectStatus, String, Int)] = [
            (.notRunning, "Logic Pro is not running", 1), (.notTrusted, "Accessibility", 1),
            (.unreadable, "Could not read", 3), (.changed, "project changed", 2),
        ]
        for (status, reason, expected) in cases {
            let channel = FakeLogicChannel(tracks: [track(0, "Kick.wav")])
            let (router, cache) = await setUp(channel)
            var checks = 0
            let result = await organize(params: [:], router: router, cache: cache, open: true) {
                checks += 1
                if case .changed = status, checks == 1 { return .current }
                return status
            }
            XCTAssertTrue(result.isError == true && text(result).contains(reason), text(result))
            XCTAssertTrue(text(result).contains("Nothing changed."), text(result))
            XCTAssertEqual(checks, expected)
            let calls = await channel.calls
            XCTAssertTrue(calls.isEmpty)
        }
    }

    func testTransientProjectReadRetriesBeforeContinuing() async {
        let channel = FakeLogicChannel(tracks: [track(0, "Kick.wav")])
        let (router, cache) = await setUp(channel)
        var missed = false
        let result = await organize(params: [:], router: router, cache: cache) {
            if !missed, await channel.calls.last?.operation == "track.rename" {
                missed = true
                return .unreadable
            }
            return .current
        }
        XCTAssertTrue(missed)
        XCTAssertFalse(result.isError == true, text(result))
        let writes = await channel.calls.map(\.operation).filter { !$0.contains(".get_") }
        XCTAssertEqual(writes, ["track.rename", "track.set_color", "track.close_color_windows"])
    }

    func testFailureReadbackOmitsTracksFromAnotherProject() async {
        let channel = FakeLogicChannel(tracks: [], failing: "track.rename",
                                       script: [[track(0, "Kick.wav")], [track(0, "Another project")]])
        let (router, cache) = await setUp(channel)
        let result = await organize(params: [:], router: router, cache: cache) {
            await channel.calls.filter { $0.operation == "track.get_tracks" }.count > 1 ? .changed : .current
        }
        XCTAssertTrue(text(result).contains("Current track list unavailable: The project changed"), text(result))
        XCTAssertFalse(text(result).contains("Another project"))
    }

    func testDuplicateNamesInDifferentGroupsStopBeforeAnyWrite() async {
        let channel = FakeLogicChannel(tracks: [track(0, "Kick"), track(1, "SN.wav"), track(2, "Kick")])
        let (router, cache) = await setUp(channel)
        let result = await organize(params: ["categories": .object(["2": .string("other")])], router: router, cache: cache)
        XCTAssertTrue(result.isError == true && text(result).contains("Kick"), text(result))
        XCTAssertTrue(text(result).contains("Nothing changed."), text(result))
        let calls = await channel.calls.map(\.operation)
        XCTAssertEqual(calls, ["track.get_tracks"])
    }

    func testOpenStackWarnsInPreviewAndBlocksIndexedOverridesBeforeClosing() async {
        let channel = FakeLogicChannel(tracks: [track(0, "Drums"), track(1, "Kick"), track(2, "Vox")])
        let (router, cache) = await setUp(channel)
        let preview = await organize(params: ["dry_run": .bool(true)], router: router, cache: cache, open: true)
        XCTAssertTrue(text(preview).contains("indices"), text(preview))
        XCTAssertTrue(text(preview).contains("rename: false, color: false, stack: false"), text(preview))
        for dry in [true, false] {
            let result = await organize(params: ["dry_run": .bool(dry), "names": .object(["1": .string("Snare")])],
                                        router: router, cache: cache, open: true)
            XCTAssertTrue(result.isError == true, text(result))
            XCTAssertTrue(text(result).contains("Nothing changed."), text(result))
            XCTAssertTrue(text(result).contains("logic_organize({params: {rename: false, color: false, stack: false}})"))
        }
        let calls = await channel.calls.map(\.operation)
        XCTAssertEqual(calls, ["track.get_tracks"])
    }

    func testUnconfirmedClosureDoesNotClaimTheStacksClosed() async {
        let channel = FakeLogicChannel(tracks: [track(0, "Kick.wav")])
        let (router, cache) = await setUp(channel)
        let result = await organize(params: [:], router: router, cache: cache, open: true)
        XCTAssertTrue(result.isError == true && text(result).contains("still open"), text(result))
        XCTAssertFalse(text(result).contains("Closed existing stacks"))
        XCTAssertFalse(text(result).contains("Nothing changed."))
        let calls = await channel.calls.map(\.operation)
        XCTAssertEqual(calls, ["track.close_stacks", "track.get_tracks"])
    }

    func testRecoveryCallOnlyClosesStacksAndReturnsNewIndices() async {
        var drums = track(0, "Drums")
        drums.isStack = true
        let channel = FakeLogicChannel(tracks: [drums, track(1, "Vox.wav")])
        let (router, cache) = await setUp(channel)
        var open = true
        let original = testWindow()
        let result = await OrganizeDispatcher.handle(
            params: ["rename": .bool(false), "color": .bool(false), "stack": .bool(false)],
            router: router, cache: cache, readProject: { .success(original) },
            hasOpenStacks: { defer { open = false }; return open }
        )
        XCTAssertFalse(result.isError == true, text(result))
        XCTAssertTrue(text(result).contains("Closed existing stacks."), text(result))
        XCTAssertTrue(text(result).contains("1 Vox.wav"), text(result))
        let calls = await channel.calls.map(\.operation)
        XCTAssertEqual(calls, ["track.close_stacks", "track.get_tracks"])
    }

    func testExactSwapsAndChainsAreAllowed() async {
        for last in ["Kick", "Clap"] {
            let channel = FakeLogicChannel(tracks: [track(0, "Kick"), track(1, "Snare")])
            let (router, cache) = await setUp(channel)
            let result = await organize(params: ["names": .object(["0": .string("Snare"), "1": .string(last)]),
                                                 "stack": .bool(false)], router: router, cache: cache)
            XCTAssertFalse(result.isError == true, text(result))
            let names = await cache.getTracks().map(\.name)
            XCTAssertEqual(names, ["Snare", last])
        }
    }

    func testPartialFailuresReportCurrentStateAndSkippedWork() async {
        let cases = [
            ("track.rename", ["Not attempted: rename track 1; color tracks", "0 Kick.wav"]),
            ("track.set_color", ["renamed track 0 to Kick", "Stopped at color tracks", "Not attempted: color tracks", "Current track list unavailable"]),
            ("name_new_stack", ["Logic recorded the change", "Stopped at stack Drums", "could not name",
                                "Not attempted: stack Vocals", "0 Stack 1 [stack]", "1 Kick", "4 LV"]),
            ("close_new_stacks", ["Stopped at close new stacks", "stacked", "0 Drums [stack]", "1 Kick", "2 SN"]),
        ]
        for (failure, details) in cases {
            let channel = FakeLogicChannel(tracks: [track(0, "Kick.wav"), track(1, "SN.wav"), track(2, "BV"), track(3, "LV")],
                                           failing: failure, failReadback: failure == "track.set_color")
            let (router, cache) = await setUp(channel)
            let result = await organize(params: [:], router: router, cache: cache)
            XCTAssertTrue(result.isError == true, failure)
            for detail in details + ["No rollback"] { XCTAssertTrue(text(result).contains(detail), text(result)) }
        }
    }

    func testConflictingExactNamesStopBeforeAnyRename() async {
        let channel = FakeLogicChannel(tracks: [track(0, "Kick.wav"), track(1, "Snare")])
        let (router, cache) = await setUp(channel)
        let result = await organize(params: ["names": .object(["0": .string("Snare")])], router: router, cache: cache)
        XCTAssertTrue(result.isError == true, text(result))
        XCTAssertTrue(text(result).contains("Nothing changed."), text(result))
        let visible = await cache.getTracks()
        XCTAssertEqual(visible.map(\.name), ["Kick.wav", "Snare"])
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
            let result = await organize(params: params, router: router, cache: cache)
            XCTAssertTrue(result.isError == true, "\(params)")
            XCTAssertTrue(text(result).contains("Nothing changed."), text(result))
            let calls = await channel.calls
            XCTAssertTrue(calls.isEmpty)
        }
    }

    private enum ProjectStatus {
        case current, changed, unreadable, notRunning, notTrusted
    }

    private func testWindow(_ name: String = "Original") -> ProjectWindow {
        ProjectWindow(window: AXUIElementCreateSystemWide(), project: ProjectIdentity(title: "\(name) - Tracks", document: nil)!)
    }

    private func organize(params: [String: Value], router: ChannelRouter, cache: StateCache,
                          open: Bool = false, status: () async -> ProjectStatus = { .current }) async -> CallTool.Result {
        let original = testWindow()
        return await OrganizeDispatcher.handle(params: params, router: router, cache: cache, readProject: {
            switch await status() {
            case .current: return .success(original)
            case .changed: return .success(testWindow("Another"))
            case .notRunning: return .failure(.notRunning)
            case .notTrusted: return .failure(.notTrusted)
            case .unreadable: return .failure(.unreadable)
            }
        }, hasOpenStacks: { open })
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
    private(set) var writeProjects: [String] = []
    private var openMembers = Set<String>()
    private let stackKind: String
    private let failing: String?
    private let failReadback: Bool
    /// Track lists to return from successive reads, for flows whose Logic-side
    /// effect the fake does not model. Empty means serve `tracks`.
    private var script: [[TrackState]]

    private let selected: [Int]
    /// Whether Logic recorded the color, or nil when that cannot be read.
    private let colorChanged: Bool?

    init(tracks: [TrackState], stackKind: String = "folder", failing: String? = nil,
         script: [[TrackState]] = [], selected: [Int] = [], failReadback: Bool = false,
         colorChanged: Bool? = true) {
        self.tracks = tracks
        self.stackKind = stackKind
        self.failing = failing
        self.failReadback = failReadback
        self.script = script
        self.selected = selected
        self.colorChanged = colorChanged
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
        if !operation.contains(".get_"), let target = ProjectWindow.target { writeProjects.append(target.project.cacheKey) }
        if operation == failing { return .error("\(operation) failed") }
        switch operation {
        case "project.get_identity": return .success("Original")
        case "track.get_tracks", "track.read_closed":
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
            let changed = colorChanged.map { ",\"changed\":\($0)" } ?? ""
            return .unverified("{\"tracks\":\(rows),\"color\":\(params["color"] ?? "0")\(changed)}")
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
