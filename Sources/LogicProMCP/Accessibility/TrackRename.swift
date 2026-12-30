import CoreGraphics

/// The rules for renaming a track through the editor Logic opens for Track > Rename Track.
enum TrackRename {
    /// A text field that has keyboard focus.
    struct Field {
        /// True when it sits directly in the track list. The name fields inside track rows can hold
        /// focus too, and accept text without renaming anything (measured on Logic 13).
        let isInTrackList: Bool
        let value: String?
        let frame: CGRect
    }

    /// Whether the focused field is the editor for the row at `row`, whose name is `oldName`.
    static func isEditor(_ field: Field, forRowAt row: CGRect, named oldName: String) -> Bool {
        field.isInTrackList && field.value == oldName
            && row.minY <= field.frame.midY && field.frame.midY <= row.maxY
    }

    enum Attempt {
        case typed
        /// Stop. Nothing was typed.
        case refused(String)
    }

    /// Type the name and read it back, again only if the track still has its old name. Logic closes the
    /// name editor when another app comes forward, which can happen more than once.
    /// Returns why the track is not renamed, or nil.
    static func run(
        track: Int, from oldName: String, to newName: String, isolation: isolated (any Actor)? = #isolation,
        type: () async -> Attempt, readName: () async -> String?
    ) async -> String? {
        var current: String? = oldName
        for _ in 0..<5 where current == oldName && !Task.isCancelled {
            // After a cancel the steps fail for that reason alone, so only the name counts.
            if case .refused(let reason) = await type(), !Task.isCancelled { return reason }
            current = await readName()
        }
        if Task.isCancelled {
            if current == oldName { return "Cancelled. Track \(track) still has its old name '\(oldName)'." }
            if current == nil { return "Cancelled. Could not read track \(track), so it may have been renamed. Check it in Logic." }
        }
        switch current {
        case newName: return nil
        case oldName: return "Logic kept the old name '\(oldName)' for track \(track)"
        case let other?: return "Track \(track) is now named '\(other)', not '\(newName)'"
        case nil: return "Could not read track \(track) after typing '\(newName)', so it may have been renamed. Check it in Logic."
        }
    }
}
