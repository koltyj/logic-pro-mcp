extension Sequence {
    /// The first value `transform` finds. It asks once per element. `lazy.compactMap(_:).first` asks a second
    /// time for the element it found, and traps when the answer is nil by then.
    func firstValue<Value>(_ transform: (Element) throws -> Value?) rethrows -> Value? {
        for element in self {
            if let value = try transform(element) { return value }
        }
        return nil
    }
}
