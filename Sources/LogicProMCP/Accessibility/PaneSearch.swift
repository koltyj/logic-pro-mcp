/// Finds one element in a window without walking all of it.
///
/// Every element visited costs round trips to Logic, and a pane such as the Browser can hold
/// thousands. Each pane is searched breadth-first and only `limitPerPane` elements deep into it,
/// so an open Browser cannot make a lookup outlast the poll that asked for it.
enum PaneSearch {
    static func first<Element>(
        in panes: [Element], limitPerPane: Int = 200,
        children: (Element) -> [Element], where matches: (Element) -> Bool
    ) -> Element? {
        for pane in panes {
            var queue = [pane]
            var next = 0
            while next < min(queue.count, limitPerPane) {
                let element = queue[next]
                next += 1
                if matches(element) { return element }
                if queue.count < limitPerPane { queue += children(element) }
            }
        }
        return nil
    }
}
