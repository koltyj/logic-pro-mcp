import Foundation

/// What `track.set_color` answers.
struct TrackColorResult: Codable, Equatable {
    let tracks: [Int]
    let color: Int
    /// True when Logic's undo history recorded the color, false when it recorded nothing.
    /// Nil when neither is certain.
    let changed: Bool?
    let note: String?

    /// `change` is nil when the history could not be read. `repeatBlocked` means the click that
    /// rules out a lost first click could not be made.
    init(tracks: [Int], color: Int, change: UndoLog.Change?, repeatBlocked: Bool = false) {
        self.tracks = tracks
        self.color = color
        switch change {
        case .recorded?:
            (changed, note) = (true, nil)
        case .nothing? where repeatBlocked:
            (changed, note) = (nil, "Sent once, but not confirmed: Logic recorded no change, and another window then covered its palette.")
        case .nothing?:
            (changed, note) = (false, "Logic recorded no change, so these tracks most likely have this color already.")
        case .other?, .recordedForRegions?:
            (changed, note) = (nil, "Sent, but not confirmed: Logic's undo history changed in another way at the same time.")
        case nil:
            (changed, note) = (nil, "Sent, but not confirmed: Logic's undo history could not be read.")
        }
    }
}
