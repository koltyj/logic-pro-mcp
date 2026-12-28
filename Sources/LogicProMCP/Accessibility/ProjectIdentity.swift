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

    /// Whether a window with this title and document belongs to this project, given the documents
    /// of Logic's other project windows (nil for one without a document).
    func owns(title: String?, document other: URL?, otherDocuments: [URL?]) -> Bool {
        if let document, let other { return document == other }
        if document != nil, !otherDocuments.isEmpty, otherDocuments.allSatisfy({ $0 == document }) { return true }
        let sharesName = otherDocuments.contains { other in
            guard let other else { return false }
            return other != document && other.deletingPathExtension().lastPathComponent == name
        }
        guard !sharesName else { return false }
        guard let title, title.hasPrefix(name + " - ") else { return false }
        return !title.dropFirst(name.count + 3).contains(" - ")
    }
}
