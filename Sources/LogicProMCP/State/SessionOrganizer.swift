import Foundation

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

        /// Checked in `allCases` order, so "Lead Vox" is vocals before "lead" makes it a synth
        /// and "Bass Synth" is bass. Keywords of 3+ letters match the start of a word
        /// ("kick2", "vocals"); shorter ones must be the whole word ("oh", "bv").
        var keywords: [String] {
            switch self {
            case .vocals:
                ["vox", "vocal", "voc", "voice", "bgv", "bv", "adlib", "harmony", "harm", "choir", "singer", "rap"]
            case .drums:
                ["kick", "kik", "snare", "snr", "hat", "hihat", "hh", "tom", "cymbal", "crash", "ride", "overhead",
                 "oh", "drum", "clap", "rim", "perc", "shaker", "tamb", "conga", "bongo", "cowbell", "break", "room"]
            case .bass:
                ["bass", "sub", "808", "bs"]
            case .guitars:
                ["gtr", "guitar", "acoustic", "strat", "tele", "riff"]
            case .keys:
                ["piano", "keys", "key", "rhodes", "wurli", "organ", "epiano", "ep", "clav"]
            case .orchestral:
                ["string", "violin", "viola", "cello", "orch", "brass", "horn", "trumpet", "trombone", "sax",
                 "flute", "woodwind", "harp"]
            case .synths:
                ["synth", "pad", "lead", "pluck", "arp", "saw", "juno", "moog", "serum", "chord", "bell"]
            case .fx:
                ["fx", "sfx", "riser", "impact", "sweep", "noise", "whoosh", "uplifter", "downlifter", "reverse",
                 "verb", "reverb", "delay", "atmos", "foley"]
            case .other:
                []
            }
        }
    }

    /// Song-section names ("Hook 1", "Verse 2") usually label vocal takes, but
    /// only count when no instrument word matched, so "Verse Pad" stays a synth.
    static let sectionWords = ["hook", "verse", "chorus", "bridge", "prechorus", "intro", "outro", "backing", "dbl", "double"]

    static func category(name: String, type: TrackType) -> Category {
        let words = name.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
        func matches(_ keywords: [String]) -> Bool {
            keywords.contains { keyword in
                words.contains { keyword.count >= 3 ? $0.hasPrefix(keyword) : $0 == keyword }
            }
        }
        if let category = Category.allCases.first(where: { matches($0.keywords) }) {
            return category
        }
        if matches(sectionWords) { return .vocals }
        return type == .drummer ? .drums : .other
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
        var result = name
        for ext in [".wav", ".aif", ".aiff", ".mp3", ".caf", ".flac", ".m4a"]
        where result.lowercased().hasSuffix(ext) {
            result = String(result.dropLast(ext.count))
        }
        result = result.replacingOccurrences(of: "_", with: " ")
        while result.lowercased().hasSuffix(" copy") {
            result = String(result.dropLast(5))
        }
        return result.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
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
        for track in tracks where !isOutput(track) {
            let cleaned = rename ? cleanName(track.name) : track.name
            let newName = nameOverrides[track.id] ?? (cleaned.isEmpty ? track.name : cleaned)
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
                    .filter { !$0.isStack && $0.stackIndex == nil && categories[$0.id] == category }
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

    /// Find the loose tracks (not stacks, not inside a stack) carrying exactly
    /// `names`. Nil when the names do not match one-to-one, so a caller never
    /// selects a track it cannot account for.
    static func locate(names: [String], in tracks: [TrackState]) -> [Int]? {
        let wanted = Set(names)
        let hits = tracks.filter { !$0.isStack && $0.stackIndex == nil && wanted.contains($0.name) }
        guard hits.map(\.name).sorted() == names.sorted() else { return nil }
        return hits.map(\.id)
    }

    struct StackRow: Equatable, Sendable {
        let index: Int
        let name: String
    }

    /// Row of the one stack header that appeared between two reads of the
    /// track list: the first place the ordered stack names stop matching.
    static func newStackRow(before: [StackRow], after: [StackRow]) -> Int? {
        guard after.count == before.count + 1 else { return nil }
        let split = before.indices.first { before[$0].name != after[$0].name } ?? before.count
        guard after[(split + 1)...].map(\.name) == before[split...].map(\.name) else { return nil }
        return after[split].index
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

    /// Track indices for a stack rebuild: flatten the stack at `stackIndex`
    /// (which removes its main track), then stack the new member set.
    /// Returns nil when nothing would be left in the stack.
    static func rebuildIndices(
        stackIndex: Int,
        members: [Int],
        adding: [Int],
        removing: [Int]
    ) -> [Int]? {
        let kept = Set(members).union(adding).subtracting(removing).subtracting([stackIndex])
        guard !kept.isEmpty else { return nil }
        return kept.sorted().map { $0 > stackIndex ? $0 - 1 : $0 }
    }

    /// Which open stack each row belongs to, from the x offset of each row's name
    /// field. Subtracks sit indented under their stack's main track.
    static func stackMembership(indents: [Double?], isStack: [Bool]) -> [Int?] {
        let known = indents.compactMap { $0 }
        guard let base = known.min() else { return Array(repeating: nil, count: indents.count) }
        var result: [Int?] = Array(repeating: nil, count: indents.count)
        var openStacks: [(index: Int, indent: Double)] = []
        for row in indents.indices {
            let indent = indents[row] ?? base
            while let last = openStacks.last, indent <= last.indent + 1 {
                openStacks.removeLast()
            }
            if indent > base + 1 {
                result[row] = openStacks.last?.index
            }
            if isStack[row] {
                openStacks.append((row, indent))
            }
        }
        return result
    }
}
