import Foundation

// EVERY FEATURE HAS A FLOOR THAT CANNOT FAIL ON ANY PHONE.
//
// The owner's ruling: **the user is never asked to manage heat or storage.** A
// floor is the answer to a question of the form "what happens on the phone
// where this does not work".
//
// It lives in Core for the reason `BackgroundPassPolicy` gives in its own
// header: arithmetic kept next to the device API that motivated it is
// arithmetic no test on this Mac can see.

// MARK: - the disk the index needs

/// THE INDEX IS WRITTEN TWELVE TIMES A PASS AND CHECKED NEVER.
///
/// `AppPersistence.save` writes the whole snapshot atomically — 34 MB on the
/// owner's roll — and every caller in the App reaches it through `try? await
/// persistence.save(...)`. On a phone with no room left, that is twelve places
/// per pass where the entire scoring checkpoint is silently discarded: the
/// pass keeps running, the trace says nothing, and the next launch resumes
/// from whatever the last successful write happened to be. A user in that
/// state re-scans their library on every launch for ever and is never told
/// why.
///
/// An atomic write needs the new copy to exist beside the old one before the
/// rename, so the requirement is the payload PLUS room to land it, expressed
/// as a share of the payload rather than as an absolute reserve — a 300-asset
/// roll's index is a few hundred kilobytes and has no business demanding the
/// same slack as a 15,000-asset one.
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
}
