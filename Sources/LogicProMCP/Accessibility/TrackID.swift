/// Which track a row shows. Rows move and Logic reuses its row and control elements for other tracks
/// when a stack opens or closes (measured on Logic 13), so neither a position nor a saved element says it.
struct TrackID: Hashable {
    /// Logic's label up to the name, such as `Track 5 “`. It holds the track number, which does not
    /// change when stacks open and close. Nil when the label does not quote the name.
    let prefix: String?
    let name: String

    init(label: String?, name: String) {
        self.name = name
        var prefix: String?
        for (open, close) in [("“", "”"), ("「", "」"), ("\"", "\""), ("„", "“"), ("«", "»"), ("‹", "›"), ("‘", "’"), ("『", "』")] where prefix == nil {
            guard let label, let quoted = label.range(of: open + name + close) else { continue }
            prefix = String(label[..<quoted.lowerBound]) + open
        }
        self.prefix = prefix
    }

    init(number: Int, name: String) {
        prefix = "Track \(number) “"
        self.name = name
    }

    /// Whether a row with this label can be this track. Always true without a prefix, so the name has
    /// to be compared as well: see `isShown(by:)`.
    func fits(_ label: String?) -> Bool {
        prefix.map { label?.hasPrefix($0 + name) == true } ?? true
    }

    func isShown(by row: AXSnapshot) -> Bool {
        AXValueExtractors.trackName(in: row) == name && fits(row.description)
    }

    /// Where these tracks are. Nil when one is missing or fits more than one row.
    static func positions(of tracks: [TrackID], in rows: [TrackID]) -> [Int]? {
        let found = tracks.compactMap { track -> Int? in
            let fits = rows.indices.filter { rows[$0] == track }
            return fits.count == 1 ? fits[0] : nil
        }
        return found.count == tracks.count ? found : nil
    }

    /// Whether exactly the rows of these tracks are selected. A row that does not say is never what was wanted.
    static func isSelection(_ tracks: [TrackID], in rows: [AXSnapshot]) -> Bool {
        let ids = rows.compactMap { row in AXValueExtractors.trackName(in: row).map { TrackID(label: row.description, name: $0) } }
        guard ids.count == rows.count, let wanted = positions(of: tracks, in: ids) else { return false }
        return rows.indices.allSatisfy { AXValueExtractors.rowSelection(rows[$0]) == wanted.contains($0) }
    }
}
