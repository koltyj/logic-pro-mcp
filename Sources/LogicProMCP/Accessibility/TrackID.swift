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
        for (open, close) in [("“", "”"), ("「", "」"), ("\"", "\"")] where prefix == nil {
            guard let label, let quoted = label.range(of: open + name + close) else { continue }
            prefix = String(label[..<quoted.lowerBound]) + open
        }
        self.prefix = prefix
    }

    init(number: Int, name: String) {
        prefix = "Track \(number) “"
        self.name = name
    }

    /// Whether a row with this label can be this track. Its name still has to be compared.
    func fits(_ label: String?) -> Bool {
        prefix.map { label?.hasPrefix($0 + name) == true } ?? true
    }
}
