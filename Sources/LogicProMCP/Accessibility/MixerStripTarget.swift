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

    static func master(descriptions: [String?]) -> Self? {
        let labels = descriptions.map { $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let preferred = labels.contains("master") ? "master" : "stereo out"
        let matches = labels.indices.filter { labels[$0] == preferred }
        guard matches.count == 1, let index = matches.first, let name = descriptions[index] else { return nil }
        return Self(index: index, name: name, count: descriptions.count)
    }

    func resolve<Strip>(in strips: [Strip], name readName: (Strip) -> String?) -> Strip? {
        guard strips.count == count, readName(strips[index]) == name else { return nil }
        return strips[index]
    }
}
