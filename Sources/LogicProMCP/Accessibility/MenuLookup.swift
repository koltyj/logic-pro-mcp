/// Logic updates a menu's titles and enabled states only when that menu opens. Until then an item can
/// read as disabled, or keep the title it had for another selection, such as "Rename 2 Tracks"
/// (measured on Logic 13).
enum MenuLookup<Item> {
    case ready(Item)
    case disabled
    case missing

    static func find(_ look: () -> Item?, isEnabled: (Item) -> Bool, refresh: () -> Void) -> MenuLookup {
        if let item = look(), isEnabled(item) { return .ready(item) }
        refresh()
        guard let item = look() else { return .missing }
        return isEnabled(item) ? .ready(item) : .disabled
    }
}
