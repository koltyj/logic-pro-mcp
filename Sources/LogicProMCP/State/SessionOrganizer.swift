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
                ["vox", "vocal", "voc", "voice", "bgv", "bv", "lv", "adlib", "harmony", "harmonies", "harm", "choir", "singer", "rap"]
            case .drums:
                ["kick", "kik", "kk", "snare", "snr", "sn", "hat", "hihat", "hh", "tom", "cymbal", "crash", "ride",
                 "overhead", "oh", "drum", "clap", "rim", "rimshot", "perc", "percussion", "shaker", "tamb", "tambourine",
                 "conga", "bongo", "cowbell", "break", "breakbeat", "room"]
            case .bass:
                ["bass", "sub", "subbass", "808", "bs"]
            case .guitars:
                ["gtr", "agtr", "egtr", "guitar", "acoustic", "strat", "tele", "telecaster", "riff"]
            case .keys:
                ["piano", "pno", "keys", "keyboard", "rhodes", "rhds", "wurli", "wurlitzer", "hammond", "organ", "epiano", "ep", "clav", "clavinet"]
            case .orchestral:
                ["string", "violin", "vln", "viola", "cello", "orch", "orchestra", "orchestral", "brass", "horn",
                 "trumpet", "trombone", "sax", "saxophone", "flute", "woodwind", "harp", "bassoon", "clarinet"]
            case .synths:
                ["synth", "synthesizer", "pad", "pluck", "arp", "arpeggio", "saw", "juno", "moog", "serum", "chord", "bell"]
            case .fx:
                ["fx", "sfx", "riser", "impact", "sweep", "noise", "whoosh", "uplifter", "downlifter", "reverse",
                 "verb", "reverb", "delay", "atmos", "atmosphere", "foley"]
            case .other:
                []
            }
        }
    }

    private static let instruments = Dictionary(uniqueKeysWithValues: Category.allCases.flatMap { category in
        category.keywords.map { ($0, category) }
    })

    private static let sections: Set<String> = ["hook", "verse", "chorus", "bridge", "prechorus", "intro", "outro", "backing"]

    private static func instrumentWord(_ word: String) -> String {
        if instruments[word] != nil { return word }
        if word.hasSuffix("s") {
            for singular in [String(word.dropLast()), word.hasSuffix("es") ? String(word.dropLast(2)) : ""]
            where instruments[singular] != nil || sections.contains(singular) || singular == "lib" {
                return singular
            }
        }
        for suffix in ["l", "r", "di", "dbl"] where word.hasSuffix(suffix) {
            let stem = String(word.dropLast(suffix.count))
            if ["oh", "hh", "sn", "kk", "gtr", "agtr", "egtr", "bv", "lv", "bgv", "vox", "bs"].contains(stem) {
                return stem
            }
        }
        return word
    }

    static func category(name: String, type: TrackType) -> Category {
        let words = name.replacing(/([a-z])([A-Z])/) { "\($0.1) \($0.2)" }
            .lowercased().matches(of: /\p{L}+|\d+|[+&\/]/).map { instrumentWord(String($0.output)) }
        var groups = Set<Category>()
        var section = false
        var index = 0
        while index < words.count {
            let word = words[index]
            let next = index + 1 < words.count ? words[index + 1] : ""
            index += 1
            switch (word, next) {
            case ("acoustic", _) where instruments[next] != nil && instruments[next] != .guitars:
                continue
            case ("bass", "drum"),
                 ("808", _) where instruments[next] == .drums,
                 (_, "808") where instruments[word] == .drums:
                groups.insert(.drums)
            case ("bass", "gtr"), ("bass", "guitar"), ("bass", "synth"), ("synth", "bass"), ("string", "bass"):
                groups.insert(.bass)
            case ("bass", _) where instruments[next] == .orchestral:
                groups.insert(.orchestral)
            case ("vocal", _) where instruments[next] == .synths:
                groups.insert(.synths)
            case ("ad", "lib"):
                groups.insert(.vocals)
            case ("room", "tone"):
                groups.insert(.fx)
            default:
                if let group = instruments[word] {
                    groups.insert(group)
                } else if sections.contains(word) {
                    section = true
                }
                continue
            }
            index += 1
        }
        if groups.count > 1 && !words.contains(where: { ["+", "&", "/", "and"].contains($0) }) {
            groups.remove(.fx)
        }
        if groups.count > 1 { return .other }
        if let group = groups.first { return group }
        if type == .drummer { return .drums }
        return section ? .vocals : .other
    }

    static func isOutput(_ track: TrackState) -> Bool {
        track.type == .master || isOutputName(track.name)
    }

    private static func isOutputName(_ raw: String) -> Bool {
        let name = raw.trimmingCharacters(in: .whitespaces).lowercased()
        return name == "stereo out" || name == "master" || name.hasPrefix("output ")
    }

    static func cleanName(_ name: String) -> String {
        let spaced = name.split { $0.isWhitespace || $0 == "_" }.joined(separator: " ")
        let cleaned = spaced.replacing(/(?i)(?: ?\.(?:wav|aiff?|mp3|caf|flac|m4a)| (?:- )?(?:copy|bounce|bip|consolidated))+$/, with: "")
        return cleaned.isEmpty ? name : cleaned
    }

    private static func exportPrefix(_ names: [String]) -> String {
        guard names.count >= 3, let first = names.first else { return "" }
        let shared = names.dropFirst().reduce(first) { $0.commonPrefix(with: $1) }
        guard let space = shared.lastIndex(of: " ") else { return "" }
        let prefix = String(shared[...space])
        let parts = prefix.split(separator: " ")
        let delimited = parts.last == "-" && parts.filter { $0 == "-" }.count == 2
        let performance = ["take", "tk", "dbl", "double", "l", "r", "left", "right", "comp"]
        guard parts.count >= 2, !prefix.contains(where: \.isNumber),
              !prefix.lowercased().split(whereSeparator: { !$0.isLetter }).contains(where: { performance.contains(String($0)) }),
              delimited || category(name: prefix, type: .audio) == .other else { return "" }
        var numbers = Set<Int>()
        var groups = Set<Category>()
        for name in names {
            let rest = name.dropFirst(prefix.count)
            guard !rest.isEmpty else { return "" }
            if !delimited {
                guard let match = rest.prefixMatch(of: /(\d{1,3})[ .-]+.+/), let number = Int(match.1),
                      numbers.insert(number).inserted else { return "" }
            }
            groups.insert(category(name: String(rest), type: .audio))
        }
        return groups.subtracting([.other]).count >= (delimited ? 1 : 2) ? prefix : ""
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
        let loose = tracks.filter { !$0.isStack && !isOutput($0) }
        let cleaned = Dictionary(uniqueKeysWithValues: loose.map { ($0.id, cleanName($0.name)) })
        let prefix = exportPrefix(Array(cleaned.values))
        var reserved = Set(tracks.map { $0.name.lowercased() } + nameOverrides.values.map { $0.lowercased() })
        var claimed = Set(tracks.filter { $0.isStack || isOutput($0) }.map { $0.name.lowercased() })
        func unique(_ name: String) -> String {
            var candidate = name
            var number = 2
            while !reserved.insert(candidate.lowercased()).inserted {
                candidate = "\(name) [\(number)]"
                number += 1
            }
            return candidate
        }

        var finalNames: [Int: String] = [:]
        var renames: [Rename] = []
        var categories: [Int: Category] = [:]
        for track in tracks where !isOutput(track) {
            let label = cleaned[track.id].map { String($0.dropFirst(prefix.count)) } ?? track.name
            let proposed = rename && !track.isStack && !isOutputName(label) ? label : track.name
            var newName = track.name
            if let exact = nameOverrides[track.id] {
                newName = exact
            } else if proposed != track.name || (rename && !track.isStack && claimed.contains(proposed.lowercased())) {
                newName = unique(proposed)
            }
            claimed.insert(newName.lowercased())
            finalNames[track.id] = newName
            if newName != track.name {
                renames.append(Rename(index: track.id, name: newName))
            }
            categories[track.id] = categoryOverrides[track.id] ?? category(name: nameOverrides[track.id] ?? label, type: track.type)
        }

        func colorFor(_ category: Category) -> Int {
            colorOverrides[category] ?? category.defaultColor
        }

        var colors: [ColorGroup] = []
        if color {
            for category in Category.allCases {
                let indices = loose.filter { categories[$0.id] == category && $0.color != colorFor(category) }.map(\.id)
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
                    name: unique(category.stackName),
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

    struct StackRow: Equatable, Sendable {
        let index: Int
        let name: String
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

    /// True when the Mixer's first strips are the tracks' strips in track order.
    /// The Mixer adds output and master strips after them, and in some views
    /// puts other strips in between, which would make a strip index name a
    /// different track. A stack's strip keeps its old name after the stack is
    /// renamed (measured on Logic 13), so stack rows may differ.
    static func mixerMatchesTracks(stripNames: [String], trackNames: [String], stackRows: Set<Int> = []) -> Bool {
        guard !trackNames.isEmpty, stripNames.count == trackNames.count else { return false }
        return trackNames.indices.allSatisfy { stackRows.contains($0) || stripNames[$0] == trackNames[$0] }
    }

    /// Track numbers inside each closed stack, keyed by the stack's own number:
    /// the numbers between the stack and the next visible track.
    static func stackContents(_ tracks: [TrackState]) -> [Int: ClosedRange<Int>] {
        var contents: [Int: ClosedRange<Int>] = [:]
        for (row, track) in tracks.enumerated() where track.isStack {
            guard let number = track.number, row + 1 < tracks.count,
                  let next = tracks[row + 1].number, next > number + 1 else { continue }
            contents[number] = (number + 1)...(next - 1)
        }
        return contents
    }

    /// Track numbers to stack again after flattening stack `stack` (which
    /// deletes its main track, so every later number drops by one).
    /// Nil when nothing would be left in the stack.
    static func rebuildNumbers(stack: Int, contents: ClosedRange<Int>, adding: [Int], removing: [Int]) -> [Int]? {
        let kept = Set(contents).union(adding).subtracting(removing)
        guard !kept.isEmpty else { return nil }
        return kept.sorted().map { $0 > stack ? $0 - 1 : $0 }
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
