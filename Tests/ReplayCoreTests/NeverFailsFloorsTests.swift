import Testing

@testable import ReplayCore

/// THE FLOOR UNDER THE INDEX WRITE.
///
/// A full disk eats the scoring checkpoint twelve times a pass without a word,
/// and the next launch scans the whole library again. The arithmetic that
/// refuses such a write lives in Core so that a test can reach it.
@Suite("Never-fails floors")
struct NeverFailsFloorsTests {

    @Test("a full volume refuses the write before it starts")
    func storageFloorRefuses() {
        // The owner's index is 34 MB.
        let payload = 34 * 1_000_000
        #expect(!StorageFloor.admitsWrite(
            payloadBytes: payload, availableBytes: 20 * 1_000_000
        ))
        #expect(StorageFloor.admitsWrite(
            payloadBytes: payload, availableBytes: 200 * 1_000_000
        ))
        // The floor is a share of the payload, not a fixed reserve: a small
        // roll must not be held to a large roll's slack.
        #expect(StorageFloor.admitsWrite(
            payloadBytes: 400_000, availableBytes: 1_000_000
        ))
    }

    @Test("a volume that declines to answer is not a refusal")
    func unknownCapacityAdmits() {
        #expect(StorageFloor.admitsWrite(
            payloadBytes: 34 * 1_000_000, availableBytes: nil
        ))
    }
}
