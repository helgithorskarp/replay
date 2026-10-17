import Testing
@testable import ReplayCore

@Test
func configurationHasConservativeDefaults() {
    let configuration = TuningConfiguration.default
    #expect(configuration.sessionTimeGap == 10_800)
    #expect(configuration.assetCooldownPositions == 10)
    // Lowered from 2 after device review: seeing the same photo twice in one
    // feed reads as a bug, not a callback.
    #expect(configuration.maximumAssetUsesPerFeed == 1)
    // 6, not the pre-promotion 2. `2c87b92` promoted the 24 tuned p8 knobs
    // into `TuningConfiguration.default` so the loop and his phone run one
    // pipeline; `TunedProfile` is now a no-op wrapper that still sets this to
    // 6 for the record. This line kept asserting the old value and has failed
    // since that commit.
    //
    // Lowering the default back to 2 to satisfy it was tried and is a parity
    // break, not a fix: `replay-diag` and `EvaluationHarness` read `.default`
    // while the app reads `TunedProfile`, so every Mac number would describe a
    // feed his phone never builds. Measured on the commuter golden fixture,
    // seed 7 — 49 posts become 37.
    #expect(configuration.maximumClusterArchetypeTellings == 6)
    // Raised from 4 after real-device feeds surfaced the same summer's
    // near-identical moments within a screenful of each other.
    #expect(configuration.semanticEventCooldownPositions == 6)
    #expect(configuration.openingMaximumHeroPosts == 1)
}
