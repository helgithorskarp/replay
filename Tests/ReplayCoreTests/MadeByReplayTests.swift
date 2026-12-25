import Foundation
import Testing

@testable import ReplayCore

@Suite("Pages Replay made itself")
struct MadeByReplayTests {
    @Test("A page saved back to Photos never reaches the feed, however good it looks")
    func pageIsRefused() {
        func asset(_ id: String, _ hints: Set<SourceHint>) -> AssetRecord {
            AssetRecord(
                stableID: id, creationDate: Date(timeIntervalSince1970: 1_700_000_000),
                mediaType: .photo, pixelWidth: 3072, pixelHeight: 4096,
                isFavorite: true, sourceHints: hints
            )
        }
        var configuration = TuningConfiguration.default
        // A probe that would rescue anything else.
        configuration.junkProbe = JunkProbe(weights: [0], bias: -10)
        let result = MetadataPrefilter.run(
            assets: [asset("page", [.madeByReplay]), asset("photo", [])],
            configuration: configuration
        )
        #expect(result.includedAssets.map(\.stableID) == ["photo"])
    }
}
