/// One Accessibility read. `failed` (a timeout, a busy Logic, an element that is gone) is kept
/// apart from `absent`, so a control Logic did not report is never taken for one that isn't there.
enum Reading<Value> {
    case value(Value)
    case absent
    case failed
}
