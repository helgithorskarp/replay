import Testing
@testable import ReplayCore

// The conditional-mosaic rules (2026-08-05, the owner's decision, verbatim):
// "I don't like the posts where we have SPLIT SCREENS. I would rather prefer
// have it a swipeable post ... because it just looks off sometimes when the
// DIMENSIONS of the pictures is bad", and "the split screen stuff DOESN'T
// WORK WITH VIDEO". Hard rule: a post holding ANY clip never tiles — a tiled
// clip is frozen, `PlaybackController` plays exactly one of two `AVPlayer`s.
// Conditional rule: tiles only when every frame is portrait, the orientation
// class the tile itself belongs to. Mosaic is conditioned, never deleted: it
// is what took the renderer from two effective shapes to three.

@Test
func videoExcludesMosaicFromEveryMenu() {
    // Even a photoDump (tiles by nature) and even as the alternative shape.
    for archetype in [PostArchetype.photoDump, .montage, .tripRecap, .seasonRecap] {
        let menu = PostLayout.available(
            archetype: archetype, frameCount: 8, videoCount: 1, framesTile: true
        )
        #expect(!menu.contains(.mosaic), "\(archetype) with video offered a tile")
    }
}

@Test
func disagreeingDimensionsExcludeMosaic() {
    let menu = PostLayout.available(
        archetype: .photoDump, frameCount: 6, videoCount: 0, framesTile: false
    )
    #expect(menu == [.carousel])
}

@Test
func agreeingStillDumpStillTilesNaturally() {
    // The condition must not kill the shape: an all-portrait, all-still dump
    // is exactly what mosaic was built for, and it stays the natural look.
    let menu = PostLayout.available(
        archetype: .photoDump, frameCount: 6, videoCount: 0, framesTile: true
    )
    #expect(menu.first == .mosaic)
    #expect(menu.contains(.carousel))
}

@Test
func framesTileMeansEveryFramePortrait() {
    #expect(PostLayout.framesTile(dimensions: [(3024, 4032), (1080, 1920)]))
    // One landscape frame disqualifies the set — the "Emerald Bay crushed
    // into a tile" case, reference slot 146: [1.331, 0.75, 0.75].
    #expect(!PostLayout.framesTile(dimensions: [(4032, 3024), (3024, 4032), (3024, 4032)]))
    // A square is not portrait: it fills 56% of a 9:16 tile, the letterbox
    // look the rule exists to refuse. And all-landscape fails too — the tile
    // stays portrait no matter what is put in it.
    #expect(!PostLayout.framesTile(dimensions: [(2000, 2000), (3024, 4032)]))
    #expect(!PostLayout.framesTile(dimensions: [(1920, 1080), (1920, 1080), (1920, 1080)]))
    #expect(!PostLayout.framesTile(dimensions: []))
}

@Test
func resolveRefusesARequestedMosaicOverVideo() {
    // A persisted spec that asked for mosaic before the hard rule existed
    // re-draws as a carousel — the feed must never show a frozen tile.
    let resolved = PostLayout.resolve(
        .mosaic,
        archetype: .montage,
        assetIDs: ["a", "b", "c", "d"],
        videoTrims: ["b": VideoTrim(assetID: "b", start: 0, duration: 3)],
        framesTile: true
    )
    #expect(resolved == .carousel)
}

@Test
func resolveRefusesARequestedMosaicOverDimensions() {
    let resolved = PostLayout.resolve(
        .mosaic,
        archetype: .photoDump,
        assetIDs: ["a", "b", "c", "d"],
        videoTrims: [:],
        framesTile: false
    )
    #expect(resolved == .carousel)
}

@Test
func legacySpecsWithoutTheFieldKeepTheirShape() {
    // `tileDimensionsAgree == nil` (pre-field persistence) reads as "agrees":
    // a shipped all-still mosaic must not shift under the reader on upgrade.
    let spec = PostSpec(
        id: "post:x", archetype: .photoDump,
        orderedAssetIDs: ["a", "b", "c", "d"],
        cropRects: [:], headline: "", subhead: "",
        trackID: "t", seed: 1,
        provenance: PostProvenance(lens: .day, clusterID: "c", candidateID: "x"),
        cohesionScore: 1
    )
    #expect(spec.tileDimensionsAgree == nil)
    #expect(spec.drawnLayout == .mosaic)
}
