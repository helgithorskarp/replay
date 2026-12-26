import AVFoundation
import os
import ReplayCore
import XCTest
@testable import Replay

/// iOS can keep Vision from working while the app is not on screen.
final class RefusedInBackgroundTests: XCTestCase {
    private struct NotNow: Error {}

    private func vision(inBackground: Bool) -> VisionAdapter {
        VisionAdapter(
            reader: WordReader { _, _ in throw NotNow() },
            isInBackground: { inBackground },
            refusal: { throw NotNow() }
        )
    }

    private let record = AssetRecord(
        stableID: "photograph", creationDate: .now, mediaType: .photo,
        pixelWidth: 3_000, pixelHeight: 4_000, sourceHints: []
    )

    private func look(with vision: VisionAdapter) async -> AppModel.ScoredAsset {
        await AppModel.scoreAsset(
            sequence: 0, record: record,
            prefetched: Task {
                VisionAdapter.blankPicture().map { .init(picture: $0, way: .local) }
            },
            photoLibrary: PhotoLibraryAdapter(), vision: vision,
            allowNetworkFetch: false, probeProvenance: false
        )
    }

    func testAPhotographNobodyMayLookAtNowIsNotWrittenDown() async {
        let refused = await look(with: vision(inBackground: true))
        XCTAssertTrue(refused.wasCancelled)
        XCTAssertNil(refused.failureReason)

        // On screen it is the photograph's own fault, and the pass goes on.
        let broken = await look(with: vision(inBackground: false))
        XCTAssertFalse(broken.wasCancelled)
        XCTAssertNotNil(broken.failureReason)
    }

    func testAPhotographInICloudIsStillOneInTheBackground() async {
        let away = await AppModel.scoreAsset(
            sequence: 0, record: record, prefetched: Task { nil },
            photoLibrary: PhotoLibraryAdapter(), vision: vision(inBackground: true),
            allowNetworkFetch: false, probeProvenance: false
        )
        XCTAssertFalse(away.wasCancelled)
        XCTAssertNotNil(away.failureReason)
    }

    /// What was refused while the app was away can come back as an error when it has
    /// been opened again.
    func testARefusalThatArrivesLateIsNotThePhotographsFault() async {
        let hasRefused = OSAllocatedUnfairLock(initialState: false)
        let vision = VisionAdapter(isInBackground: { false }, refusal: {
            let isFirst = hasRefused.withLock { was in defer { was = true }; return !was }
            if isFirst { throw NotNow() }
        })
        let seen = await look(with: vision)
        XCTAssertNotNil(seen.signals)
        XCTAssertNil(seen.failureReason)
    }

    /// The readers of words can be refused alone, while everything else is looked at.
    @MainActor
    func testAPhotographNobodyMayReadNowStaysUnread() async {
        // A clip, because a photograph always has words in the simulator.
        let record = AssetRecord(
            stableID: "clip", creationDate: .now, mediaType: .video, duration: 5
        )
        for isAway in [true, false] {
            let model = AppModel(photoLibrary: PhotoLibraryAdapter())
            model.vision = VisionAdapter(
                reader: WordReader { _, _ in throw NotNow() }, isInBackground: { isAway }
            )
            model.picturesToRead = PicturesToRead(
                photograph: { _, _ in nil },
                film: { _, _ in AVURLAsset(url: URL(filePath: "/nothing.mov")) },
                copy: { _, _ in nil }
            )
            var state = PersistedReplayState()
            state.assets = [record]
            state.signals[record.stableID] = VisionSignals(
                assetID: record.stableID, aestheticScore: 0.5, featureVector: [1]
            )
            model.replacePersistedStateForTesting(state)
            addTeardownBlock { @MainActor in model.pendingSaveTask?.cancel() }

            let pass = Task {
                _ = await model.read(
                    [record.stableID], width: { 1 }, passGen: model.passGeneration
                )
                return Task.isCancelled
            }
            let hasStopped = await pass.value
            XCTAssertEqual(hasStopped, isAway)
            XCTAssertEqual(model.persisted.signals[record.stableID] != nil, isAway)
            XCTAssertEqual(model.persisted.ioFailureReasons.isEmpty, isAway)
        }
    }

    /// A clip whose decoder was taken away half way through is not judged by the
    /// moments that came before.
    func testAClipThatWasInterruptedIsNotJudgedByHalfOfIt() async throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await ShareExportTests.makeClip(at: url)
        let clip = AVURLAsset(url: url)
        for isAway in [true, false] {
            let asked = OSAllocatedUnfairLock(initialState: 0)
            let vision = VisionAdapter(
                reader: WordReader { _, _ in [] }, isInBackground: { isAway },
                decode: { generator, time in
                    let count = asked.withLock { $0 += 1; return $0 }
                    if count == 2 { throw AVError(.operationInterrupted) }
                    return try await generator.image(at: time)
                }
            )
            do {
                let words = try await vision.readWords(in: clip)
                XCTAssertFalse(isAway)
                XCTAssertNotNil(words)
            } catch {
                XCTAssertTrue(isAway)
                let isRefusal = await vision.isRefusal(error)
                XCTAssertTrue(isRefusal)
            }
        }
        // A clip that has nothing in it is its own fault, wherever the app is.
        let isRefusal = await vision(inBackground: true)
            .isRefusal(VisionAdapterError.noVideoFrames)
        XCTAssertFalse(isRefusal)
    }
}
