/// How many photographs are read side by side.
///
/// A phone that is hot is slowed by the system anyway, and one that is saving
/// power was asked to by its owner. One lane at a time finishes the work without
/// making either worse.
public enum ScanPace {
    public static func width(full: Int, isHot: Bool, isSavingPower: Bool) -> Int {
        isHot || isSavingPower ? min(1, full) : full
    }
}
