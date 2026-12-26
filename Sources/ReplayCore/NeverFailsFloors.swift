import Foundation

// Every feature has a floor that cannot fail on any phone: the reader is never
// asked to manage heat or storage. A floor answers "what happens on the phone
// where this does not work".
//
// It lives in Core, as `BackgroundPassPolicy` does, so the arithmetic can be
// tested on the Mac.

// MARK: - the disk the index needs

/// Every caller saves the index through `try? await persistence.save(...)`,
/// so on a full phone the scoring checkpoint would be silently discarded and
/// the library re-scanned on every launch.
///
/// An atomic write needs the new copy beside the old one before the rename, so
/// the requirement is the payload plus room to land it, as a share of the
/// payload: a small library's index should not demand the slack of a large one.
public enum StorageFloor {

    /// Bytes that must be free to land an atomic write of this size.
    public static func requirementBytes(payloadBytes: Int) -> Int64 {
        let payload = Int64(max(0, payloadBytes))
        return payload + payload / 2
    }

    /// Whether the write may be attempted. `availableBytes` is nil when the
    /// volume declines to answer, and an unanswerable question is not a
    /// refusal: the write proceeds and fails honestly if it must.
    public static func admitsWrite(
        payloadBytes: Int,
        availableBytes: Int64?
    ) -> Bool {
        guard let availableBytes else { return true }
        return availableBytes >= requirementBytes(payloadBytes: payloadBytes)
    }

    /// What is left alone for the reader's own small file. A volume refuses
    /// writes while it still counts a few megabytes as free, so it is far more
    /// than the file needs.
    public static let keptForTheReader: Int64 = 16_000_000

    /// Whether something that can be made again may be written, `bytes` long.
    public static func leavesRoomForTheReader(writing bytes: Int, freeBytes: Int64) -> Bool {
        freeBytes - Int64(max(0, bytes)) >= keptForTheReader
    }
}
