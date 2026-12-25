import Testing
@testable import ReplayCore

@Test
func configurationHasConservativeDefaults() {
    let configuration = TuningConfiguration.default
    #expect(configuration.sessionTimeGap == 10_800)
    #expect(configuration.assetCooldownPositions == 10)
    // Seeing the same photo twice in one feed reads as a bug.
    #expect(configuration.maximumAssetUsesPerFeed == 1)
    // `TuningConfiguration.default` carries the tuned values, so the harness and the app run
    // one pipeline.
    #expect(configuration.maximumClusterArchetypeTellings == 6)
    // Higher values show the same season's near-identical moments within a screenful.
    #expect(configuration.semanticEventCooldownPositions == 6)
    #expect(configuration.openingMaximumHeroPosts == 1)
}
