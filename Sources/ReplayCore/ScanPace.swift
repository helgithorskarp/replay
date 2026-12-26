/// How many photographs are read side by side.
///
/// A phone that is hot is slowed by the system anyway, and one that is saving
/// power was asked to by its owner. One lane at a time finishes the work without
/// making either worse.
///
/// That is for the work nobody waits for. Somebody who does wait gets every lane of a
/// phone that is saving power: it is the same work, and a second minute with the
/// screen on costs more. A hot one takes two, because heat ends the looking altogether.
public enum ScanPace {
    public static func width(
        full: Int, isHot: Bool, isSavingPower: Bool, isWaitedFor: Bool = false
    ) -> Int {
        if isHot { return min(isWaitedFor ? 2 : 1, full) }
        return isSavingPower && !isWaitedFor ? min(1, full) : full
    }
}
