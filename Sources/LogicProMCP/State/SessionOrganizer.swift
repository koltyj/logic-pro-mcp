import Foundation
import CoreGraphics

/// Pure planning for `logic_organize`: sort tracks into instrument groups, pick
/// names and colors, and work out the track indices for each stack step.
enum SessionOrganizer {
    enum Category: String, CaseIterable, Sendable {
        case vocals, drums, bass, guitars, keys, orchestral, synths, fx, other

        var stackName: String {
            switch self {
            case .vocals: "Vocals"
            case .drums: "Drums"
            case .bass: "Bass"
            case .guitars: "Guitars"
            case .keys: "Keys"
            case .orchestral: "Orchestral"
            case .synths: "Synths"
            case .fx: "FX"
            case .other: "Other"
            }
        }

        /// Position in Logic's track color palette (top row, so bright and distinct).
        var defaultColor: Int {
            switch self {
            case .drums: 1
            case .bass: 3
            case .guitars: 5
            case .keys: 9
            case .orchestral: 12
            case .synths: 14
            case .vocals: 19
            case .fx: 23
            case .other: 17
            }
        }

        var keywords: [String] {
            switch self {
            case .vocals:
                ["vox", "vocal", "voc", "voice", "bgv", "bv", "lv", "voz", "whisper", "ooh", "adlib", "harmony", "harm", "choir", "singer", "rap"]
            case .drums:
                ["kick", "kik", "kk", "sn", "snare", "snr", "hat", "hihat", "hh", "tom", "cymbal", "crash", "ride", "overhead",
                 "oh", "drum", "clap", "rim", "perc", "shaker", "tamb", "conga", "bongo", "cowbell", "break", "room",
                 "taiko", "bombo", "caja", "cassa"]
            case .bass:
                ["bass", "sub", "808", "bs", "reese"]
            case .guitars:
                ["gtr", "agtr", "egtr", "acgtr", "guitar", "gitar", "acoustic", "strat", "tele", "riff"]
            case .keys:
                ["piano", "pno", "rhds", "hammond", "b3", "celest", "keys", "key", "rhodes", "wurli", "organ", "epiano", "ep", "clav"]
            case .orchestral:
                ["string", "violin", "viola", "cello", "orch", "brass", "horn", "trumpet", "trombone", "sax",
                 "flute", "woodwind", "harp", "vln", "vla", "vc", "tbn", "hrn", "clarinet", "timp", "tuba", "contrab"]
            case .synths:
                ["synth", "pad", "leads", "303", "pluck", "arp", "saw", "juno", "moog", "serum", "chord", "bell"]
            case .fx:
                ["fx", "sfx", "riser", "impact", "sweep", "noise", "whoosh", "uplifter", "downlifter", "reverse",
                 "verb", "reverb", "delay", "atmos", "foley", "braam", "gunshot", "crackle"]
            case .other:
                []
            }
        }
    }

    /// Song-section names ("Hook 1", "Verse 2") usually label vocal takes, but
    /// only count when no instrument word matched, so "Verse Pad" stays a synth.
    static let sectionWords = ["hook", "verse", "chorus", "bridge", "prechorus", "intro", "outro", "backing", "dbl", "double"]

    /// Match word starts for keywords of three or more characters. Short codes
    /// require a whole word, a number or a studio suffix such as L, R or Dbl.
    static func category(name: String, type: TrackType) -> Category {
        let fields = name.components(separatedBy: " - ")
        if fields.count >= 3, let last = fields.last, last.first?.isNumber == true,
           let instrument = match(last, sections: false) { return instrument }
        return match(name, sections: true) ?? (type == .drummer ? .drums : .other)
    }

    private static func match(_ name: String, sections: Bool) -> Category? {
        func tokens(_ label: String) -> [String] {
            label.lowercased().split { !$0.isLetter && !$0.isNumber }.map { raw -> String in
                let word = raw.hasPrefix("808") || raw == "303" ? raw : raw.drop(while: \.isNumber)
                if word.hasPrefix("lead"), word.count > 4, word != "leads" { return String(word.dropFirst(4)) }
                return String(word)
            }.filter { !["breakdown", "subtle", "telephone"].contains($0) }
        }
        let split = name.replacing(/([\p{Ll}\d])(\p{Lu})/) { "\($0.1) \($0.2)" }
        let parts = tokens(split)
        let words = split == name ? parts : parts + tokens(name)
        func matches(_ keywords: [String]) -> Bool {
            words.contains { word in
                keywords.contains { key in
                    guard word.hasPrefix(key) else { return false }
                    if key.count >= 3 { return true }
                    let suffix = word.dropFirst(key.count)
                    return suffix.allSatisfy(\.isNumber) || ["l", "r", "s", "dbl"].contains(suffix)
                }
            }
        }
        let groups = Category.allCases.filter { matches($0.keywords) }
        let phrases = words + zip(parts, parts.dropFirst()).map(+)
        func phrase(_ prefixes: String...) -> Bool {
            phrases.contains { word in prefixes.contains { word.hasPrefix($0) } }
        }
        if phrase("roomtone") { return .fx }
        if phrase("vocalpad", "vocalsynth") { return .synths }
        if phrase("bassoon", "bassclar", "basstbn", "basstrombone", "basssax", "bassflute", "coranglais") { return .orchestral }
        if phrase("bassdrum", "808kick", "808snare") { return .drums }
        if phrase("synthbass", "stringbass") || groups == [.bass, .guitars] { return .bass }
        if phrase("grandpiano", "electricpiano") { return .keys }
        if phrase("adlib") { return .vocals }
        if phrase("lapsteel", "pedalsteel") { return .guitars }
        if groups.count > 1 {
            let modifiers = ["acoustic", "riff", "room", "break", "key", "harm", "harmony", "sub", "808"]
            let instruments = groups.filter { group in
                group != .synths && group != .fx && matches(group.keywords.filter { !modifiers.contains($0) })
            }
            if instruments.count > 1 { return .other }
            if let instrument = instruments.first { return instrument }
            if let sound = groups.first(where: { $0 == .synths || $0 == .fx }) { return sound }
        }
        if let group = groups.first { return group }
        return sections && matches(sectionWords) ? .vocals : nil
    }

    /// The output and master tracks belong to no instrument group.
    static func isOutput(_ track: TrackState) -> Bool {
        if track.type == .master { return true }
        let name = track.name.trimmingCharacters(in: .whitespaces).lowercased()
        return name == "stereo out" || name == "master" || name.hasPrefix("output ")
    }

    /// Strip bounce/export clutter from a track name: audio extensions,
    /// underscores, Logic's " copy" suffix and doubled spaces.
    static func cleanName(_ name: String) -> String {
        var result = name.split { $0.isWhitespace || $0 == "_" }.joined(separator: " ")[...]
        let suffixes = [".wav", ".aif", ".aiff", ".mp3", ".caf", ".flac", ".m4a", " copy"]
        while let suffix = suffixes.first(where: { result.suffix($0.count).lowercased() == $0 }) {
            result.removeLast(suffix.count)
            while result.last == " " { result.removeLast() }
        }
        return String(result)
    }

    struct Rename: Equatable, Sendable {
        let index: Int
        let name: String
    }

    struct ColorGroup: Equatable, Sendable {
        let color: Int
        let indices: [Int]
    }

    struct StackStep: Equatable, Sendable {
        let category: Category
        let name: String
        let color: Int
        /// Final names of the tracks to stack. Positions are found again right
        /// before the step runs, because each new stack moves tracks around.
        let memberNames: [String]
    }

    struct Plan: Equatable, Sendable {
        let categories: [Int: Category]
        let renames: [Rename]
        let colors: [ColorGroup]
        let stacks: [StackStep]
    }

    static func plan(
        tracks: [TrackState],
        nameOverrides: [Int: String] = [:],
        categoryOverrides: [Int: Category] = [:],
        colorOverrides: [Category: Int] = [:],
        rename: Bool = true,
        color: Bool = true,
        stack: Bool = true
    ) -> Plan {
        var finalNames: [Int: String] = [:]
        var renames: [Rename] = []
        var categories: [Int: Category] = [:]
        var taken = Set((tracks.map(\.name) + nameOverrides.values).map { $0.lowercased() })
        for track in tracks where !isOutput(track) {
            var newName = track.name
            if let exact = nameOverrides[track.id] {
                newName = exact
            } else if rename && !track.isStack {
                let cleaned = cleanName(track.name)
                var candidate = track
                candidate.name = cleaned
                if !cleaned.isEmpty, !isOutput(candidate), taken.insert(cleaned.lowercased()).inserted {
                    newName = cleaned
                }
            }
            finalNames[track.id] = newName
            if newName != track.name {
                renames.append(Rename(index: track.id, name: newName))
            }
            categories[track.id] = categoryOverrides[track.id] ?? category(name: newName, type: track.type)
        }

        func colorFor(_ category: Category) -> Int {
            colorOverrides[category] ?? category.defaultColor
        }

        var colors: [ColorGroup] = []
        if color {
            for category in Category.allCases {
                let indices = tracks.filter { !$0.isStack && categories[$0.id] == category }.map(\.id)
                if !indices.isEmpty {
                    colors.append(ColorGroup(color: colorFor(category), indices: indices))
                }
            }
        }

        var stacks: [StackStep] = []
        if stack {
            let groups = Category.allCases.filter { $0 != .other }.compactMap { category -> (Category, [Int])? in
                let members = tracks
                    .filter { !$0.isStack && categories[$0.id] == category }
                    .map(\.id)
                return members.count >= 2 ? (category, members) : nil
            }
            .sorted { $0.1[0] < $1.1[0] }

            for (category, members) in groups {
                stacks.append(StackStep(
                    category: category,
                    name: category.stackName,
                    color: colorFor(category),
                    memberNames: members.map { finalNames[$0] ?? "" }
                ))
            }
        }

        return Plan(
            categories: categories,
            renames: renames,
            colors: colors,
            stacks: stacks
        )
    }

    /// Find the visible tracks (not stacks) carrying exactly
    /// `names`. Nil when the names do not match one-to-one, so a caller never
    /// selects a track it cannot account for.
    static func locate(names: [String], in tracks: [TrackState]) -> [Int]? {
        let wanted = Set(names)
        let hits = tracks.filter { !$0.isStack && wanted.contains($0.name) }
        guard hits.map(\.name).sorted() == names.sorted() else { return nil }
        return hits.map(\.id)
    }

    /// New names for stacks the server made and could not name. Only a closed stack that still has the name
    /// Logic gave it and as many tracks as it was made with is certainly that stack.
    static func names(for unnamed: [UnnamedStack], in tracks: [TrackState]) -> [Int: String] {
        var names: [Int: String] = [:]
        for stack in unnamed {
            let shown = tracks.indices.filter { tracks[$0].name == stack.shownName }
            guard shown.count == 1, let row = shown.first, tracks[row].isStack, let number = tracks[row].number,
                  row + 1 < tracks.count, let next = tracks[row + 1].number, next - number - 1 == stack.trackCount,
                  !tracks.contains(where: { $0.name.lowercased() == stack.name.lowercased() }),
                  !names.values.contains(stack.name) else { continue }
            names[tracks[row].id] = stack.name
        }
        return names
    }

    /// Whether Logic could have given a stack this name: "Sub 7" for a folder, "Sum 4" for a summing
    /// stack (measured on Logic 13). A user can type it too.
    static func isDefaultStackName(_ name: String) -> Bool { name.wholeMatch(of: /Su[bm] \d+/) != nil }

    struct StackRow: Equatable, Sendable {
        let index: Int
        let name: String
        var id: TrackID?
    }

    /// Row of the one stack header that appeared between two reads of the
    /// track list. When stacks share a name, more than one row could be the new
    /// one; Logic puts a new stack where its topmost track was, so `expected`
    /// breaks the tie. Nil when the answer is still unclear.
    static func newStackRow(before: [StackRow], after: [StackRow], expected: Int? = nil) -> Int? {
        guard after.count == before.count + 1 else { return nil }
        let names = before.map(\.name)
        let candidates = after.indices.filter { k in
            var rest = after.map(\.name)
            rest.remove(at: k)
            return rest == names
        }.map { after[$0].index }
        if candidates.count == 1 { return candidates[0] }
        if let expected, candidates.contains(expected) { return expected }
        return nil
    }

    /// The Mixer strip of each track, or nil when the strips do not follow the track list at all.
    /// A track's entry is nil when no strip, or more than one, could be its own.
    /// The Mixer lists strips in track order, with strips that have no track, such as a bus or a VCA,
    /// among or after them. A stack's strip can keep its old name after the stack is renamed, and
    /// flattening a stack leaves a strip with its name behind (both measured on Logic 13), so a stack
    /// is matched to the strips that carry Logic's track stack button. Names decide only when no
    /// strip shows that button.
    static func mixerStrips(
        stripNames: [String], stackStrips: Set<Int> = [], trackNames: [String], stackRows: Set<Int> = []
    ) -> [Int?]? {
        guard !trackNames.isEmpty else { return nil }
        func matches(_ row: Int, _ strip: Int) -> Bool {
            if stackRows.contains(row), !stackStrips.isEmpty { return stackStrips.contains(strip) }
            return stripNames[strip] == trackNames[row] && !stackStrips.contains(strip)
        }
        // A stack without any strip of its own must not hide the strips of the other tracks.
        let rows = trackNames.indices.filter { row in
            !stackRows.contains(row) || stripNames.indices.contains { matches(row, $0) }
        }
        // The first and the last strip each track can have. If they agree, there is only one.
        var first: [Int: Int] = [:], last: [Int: Int] = [:]
        var strip = 0
        for row in rows {
            while strip < stripNames.count, !matches(row, strip) { strip += 1 }
            guard strip < stripNames.count else { return nil }
            first[row] = strip
            strip += 1
        }
        strip = stripNames.count - 1
        for row in rows.reversed() {
            while strip >= 0, !matches(row, strip) { strip -= 1 }
            guard strip >= 0 else { return nil }
            last[row] = strip
            strip -= 1
        }
        return trackNames.indices.map { first[$0] == last[$0] ? first[$0] : nil }
    }

    /// Palette swatches in color order (top row left to right, then the next
    /// row), each with the point to click. Swatch AXPosition is the cell's
    /// left edge and lower edge (measured on Logic 13), and the size reads 0,
    /// so the center comes from the grid spacing. Cells off the grid, such as
    /// the reset button, are dropped.
    static func paletteSwatches<Cell>(_ cells: [(Cell, CGPoint)]) -> [(Cell, CGPoint)] {
        let rowCounts = Dictionary(grouping: cells, by: { $0.1.y }).mapValues(\.count)
        let onGrid = cells.filter { (rowCounts[$0.1.y] ?? 0) > 1 }
            .sorted { ($0.1.y, $0.1.x) < ($1.1.y, $1.1.x) }
        let xs = Set(onGrid.map(\.1.x)).sorted()
        let ys = Set(onGrid.map(\.1.y)).sorted()
        let dx = zip(xs, xs.dropFirst()).map { $1 - $0 }.min() ?? 28
        let dy = zip(ys, ys.dropFirst()).map { $1 - $0 }.min() ?? 20
        return onGrid.map { ($0.0, CGPoint(x: $0.1.x + dx / 2 - 2, y: $0.1.y - dy / 2 + 1.5)) }
    }
}

/// A stack this server made, which still had the name Logic gave it when naming failed.
struct UnnamedStack: Codable, Equatable, Sendable {
    let shownName: String
    let name: String
    let trackCount: Int
}
