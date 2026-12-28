import Foundation

/// Facts Logic writes into a saved project and does not show in its window.
enum ProjectFile {
    /// The saved sample rate. Nil when the project has several alternatives, because the file
    /// does not say which one is open.
    static func sampleRate(at project: URL) -> Int? {
        let folder = project.appendingPathComponent("Alternatives")
        let alternatives = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let files = alternatives.map { $0.appendingPathComponent("MetaData.plist") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        guard files.count == 1, let data = try? Data(contentsOf: files[0]),
              let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let rate = (values["SampleRate"] as? NSNumber)?.intValue, rate > 0 else { return nil }
        return rate
    }
}
