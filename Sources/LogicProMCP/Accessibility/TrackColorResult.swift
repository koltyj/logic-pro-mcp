import Foundation

/// What `track.set_color` answers.
struct TrackColorResult: Codable, Equatable {
    let tracks: [Int]
    let color: Int
    /// True when Logic's undo history recorded the change, false when it recorded none.
    /// Nil when the history could not be read.
    let changed: Bool?
    let note: String?

    init(tracks: [Int], color: Int, before: UndoLog?, after: UndoLog?) {
        self.tracks = tracks
        self.color = color
        if let before, let after {
            changed = before != after
            note = before != after ? nil
                : "Logic recorded no change, so these tracks most likely have this color already."
        } else {
            changed = nil
            note = "Sent, but not confirmed: Logic's undo history could not be read."
        }
    }
}
