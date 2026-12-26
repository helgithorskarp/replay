import Testing

@testable import ReplayCore

/// The floor under the index write. A full disk must not silently eat the scoring
/// checkpoint, so the arithmetic that refuses such a write lives in Core where a test
/// reaches it.
@Suite("Never-fails floors")
struct NeverFailsFloorsTests {

    @Test("a full volume refuses the write before it starts")
    func storageFloorRefuses() {
        // A large index, 34 MB.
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

    @Test("what can be made again never takes the last of the room")
    func roomForTheReader() {
        let floor = StorageFloor.keptForTheReader
        #expect(!StorageFloor.leavesRoomForTheReader(writing: 20_000, freeBytes: 2_200_000))
        #expect(!StorageFloor.leavesRoomForTheReader(writing: 20_000, freeBytes: floor))
        #expect(StorageFloor.leavesRoomForTheReader(writing: 20_000, freeBytes: floor + 20_000))
    }

    @Test("a volume that declines to answer is not a refusal")
    func unknownCapacityAdmits() {
        #expect(StorageFloor.admitsWrite(
            payloadBytes: 34 * 1_000_000, availableBytes: nil
        ))
    }
}
