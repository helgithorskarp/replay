import Testing
@testable import ReplayCore

// Mosaic is conditional. A post holding a clip never tiles, since a tiled clip is frozen
// (`PlaybackController` plays one of two `AVPlayer`s). Otherwise it tiles only when every
// frame is portrait, the tile's own orientation.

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
    // One landscape frame disqualifies the set: it would be crushed into a tile.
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
    // A persisted spec asking for a mosaic that breaks the rule re-draws as a carousel.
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
    // `tileDimensionsAgree == nil` (persisted before the field) reads as agreeing, so an
    // all-still mosaic does not shift on upgrade.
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
