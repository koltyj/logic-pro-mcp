import Foundation

/// Which project a Logic window belongs to.
struct ProjectIdentity: Equatable {
    let name: String
    let document: URL?

    /// Logic titles windows "<project> - <view>", for example "Song - Tracks".
    init?(title: String?, document: URL?) {
        self.document = document
        if let document {
            name = document.deletingPathExtension().lastPathComponent
        } else if let title, let separator = title.range(of: " - ", options: .backwards) {
            name = String(title[..<separator.lowerBound])
        } else {
            return nil
        }
    }

    /// Whether a window of this project could have this title and document. `noOtherProject` is
    /// true when every other project window open in Logic belongs to this project.
    func owns(title: String?, document other: URL?, noOtherProject: Bool) -> Bool {
        if let document, let other { return document == other }
        if noOtherProject { return true }
        guard let title, title.hasPrefix(name + " - ") else { return false }
        return !title.dropFirst(name.count + 3).contains(" - ")
    }
}
