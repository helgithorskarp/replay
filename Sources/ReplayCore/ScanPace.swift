/// How many photographs are read side by side.
///
/// A phone that is hot is slowed by the system anyway, and one that is saving
/// power was asked to by its owner. One lane at a time finishes the work without
/// making either worse. While somebody is looking at the wait it takes two: a
/// second minute with the screen on costs the phone more than the second lane does.
public enum ScanPace {
    public static func width(
        full: Int, isHot: Bool, isSavingPower: Bool, isWaitedFor: Bool = false
    ) -> Int {
        isHot || isSavingPower ? min(isWaitedFor ? 2 : 1, full) : full
    }
}
