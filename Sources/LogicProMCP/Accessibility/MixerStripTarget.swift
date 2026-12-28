import Foundation

struct MixerStripTarget {
    let index: Int
    let name: String
    private let count: Int

    static func track(index: Int, trackNames: [String], stripNames: [String?]) -> Self? {
        guard trackNames.indices.contains(index), stripNames.indices.contains(index),
              let name = stripNames[index], !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              trackNames[index] == name, trackNames.filter({ $0 == name }).count == 1,
              stripNames.filter({ $0 == name }).count == 1 else { return nil }
        return Self(index: index, name: name, count: stripNames.count)
    }

    static func master(names: [String?]) -> Self? {
        let named = { (label: AXLabel) in names.indices.filter { label.matches(names[$0]) } }
        let masters = named(AXLabels.masterStrip)
        let matches = masters.isEmpty ? named(AXLabels.stereoOutStrip) : masters
        guard matches.count == 1, let index = matches.first, let name = names[index] else { return nil }
        return Self(index: index, name: name, count: names.count)
    }

    func resolve<Strip>(in strips: [Strip], name readName: (Strip) -> String?) -> Strip? {
        guard strips.count == count, readName(strips[index]) == name else { return nil }
        return strips[index]
    }
}
