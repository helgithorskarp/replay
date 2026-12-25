import Foundation
import Testing
@testable import ReplayCore

/// A download session is provenance. A saved video and a saved photo can each pass every
/// frame-level wall, but a real capture session carries camera headers, and a session
/// with none is a batch of downloads.
///
/// The rule is armed only when camera attestation is this library's norm; a library of
/// re-encoded shares has no norm to deviate from.
@Suite(.serialized)
struct DownloadSessionGateTests {
    /// Camera-attested sessions plus one all-suspect session, whose members carry the
    /// download-session flag, which post assembly reads.
    @Test
    func aDownloadBingeSessionIsFlaggedWholesale() {
        var assets: [AssetRecord] = []
        var sessions: [Session] = []
        buildAttestedNorm(&assets, &sessions)

        let binge = [
            dsAsset(
                "tiktok-video", day(40, hour: 13), width: 576, height: 1024,
                mediaType: .video, hasCameraMetadata: false
            ),
            dsAsset(
                "saved-square", day(40, hour: 14), width: 959, height: 959,
                hasCameraMetadata: false
            ),
            dsAsset(
                "saved-wide", day(40, hour: 15), width: 961, height: 537,
                hasCameraMetadata: false
            ),
            dsAsset(
                "saved-mid", day(40, hour: 16), width: 1774, height: 1726,
                hasCameraMetadata: false
            )
        ]
        assets.append(contentsOf: binge)
        sessions.append(dsSession("binge", binge))

        let result = CoreDedupePolicy.run(
            assets: assets,
            sessions: sessions,
            signals: dsSignals(assets)
        )
        // With the norm armed by evidence (`wall.evidenceArmsTheNorm`), the probed-foreign
        // lane condemns some members outright first. Either way nothing from the session ships clean.
        for id in ["tiktok-video", "saved-square", "saved-wide", "saved-mid"] {
            #expect(
                result.downloadSessionAssetIDs.contains(id)
                    || !result.availableAssetIDs.contains(id),
                "\(id) shipped clean out of a download binge"
            )
        }
        // The camera-attested library is untouched.
        #expect(result.availableAssetIDs.contains("norm-0-a"))
        #expect(!result.downloadSessionAssetIDs.contains("norm-0-a"))
    }

    /// Friends' shares that land inside an attested night out are memories and pass.
    @Test
    func aMixedSessionKeepsItsShares() {
        var assets: [AssetRecord] = []
        var sessions: [Session] = []
        buildAttestedNorm(&assets, &sessions)

        let evening = [
            dsAsset(
                "own-live-1", day(41, hour: 20), width: 3024, height: 4032,
                hasCameraMetadata: true
            ),
            dsAsset(
                "own-live-2", day(41, hour: 21), width: 3024, height: 4032,
                hasCameraMetadata: true
            ),
            dsAsset(
                "friend-share-1", day(41, hour: 21, minute: 30), width: 914,
                height: 1706, hasCameraMetadata: false
            ),
            dsAsset(
                "friend-share-2", day(41, hour: 22), width: 914, height: 1706,
                hasCameraMetadata: false
            )
        ]
        assets.append(contentsOf: evening)
        sessions.append(dsSession("evening", evening))

        // Real shares carry what they were sent for: a group of real-sized faces and no caption
        // text is their designed escape.
        var signals = dsSignals(assets)
        for id in ["friend-share-1", "friend-share-2"] {
            signals[id] = VisionSignals(
                assetID: id,
                aestheticScore: 0.7,
                faceRects: [
                    NormalizedRect(x: 0.2, y: 0.3, width: 0.25, height: 0.3),
                    NormalizedRect(x: 0.55, y: 0.3, width: 0.25, height: 0.3),
                ],
                sceneLabels: [SceneLabel("people", confidence: 0.9)]
            )
        }

        let result = CoreDedupePolicy.run(
            assets: assets,
            sessions: sessions,
            signals: signals
        )
        #expect(result.availableAssetIDs.contains("friend-share-1"))
        #expect(result.availableAssetIDs.contains("friend-share-2"))
        #expect(!result.downloadSessionAssetIDs.contains("friend-share-1"))
        #expect(!result.downloadSessionAssetIDs.contains("friend-share-2"))
    }

    /// A library that is itself mostly unattested has no norm, and the rule stands down.
    @Test
    func anUnattestedNormLibraryStandsDown() {
        var assets: [AssetRecord] = []
        var sessions: [Session] = []
        for index in 0..<12 {
            let members = [
                dsAsset(
                    "wa-\(index)-a", day(index, hour: 10), width: 1200,
                    height: 1600, hasCameraMetadata: false
                ),
                dsAsset(
                    "wa-\(index)-b", day(index, hour: 11), width: 1200,
                    height: 1600, hasCameraMetadata: false
                )
            ]
            assets.append(contentsOf: members)
            sessions.append(dsSession("wa-\(index)", members))
        }
        let result = CoreDedupePolicy.run(
            assets: assets,
            sessions: sessions,
            signals: dsSignals(assets)
        )
        for asset in assets {
            #expect(
                result.availableAssetIDs.contains(asset.stableID),
                "\(asset.stableID) was condemned in a library with no attestation norm"
            )
        }
        #expect(result.downloadSessionAssetIDs.isEmpty)
    }

    /// A favourited frame inside a download session stays.
    @Test
    func aFavouriteEscapesTheBinge() {
        var assets: [AssetRecord] = []
        var sessions: [Session] = []
        buildAttestedNorm(&assets, &sessions)

        var kept = dsAsset(
            "kept-meme", day(42, hour: 13), width: 959, height: 959,
            hasCameraMetadata: false
        )
        kept.isFavorite = true
        let binge = [
            kept,
            dsAsset(
                "dropped-meme", day(42, hour: 14), width: 576, height: 1024,
                mediaType: .video, hasCameraMetadata: false
            ),
            dsAsset(
                "dropped-save", day(42, hour: 15), width: 961, height: 537,
                hasCameraMetadata: false
            )
        ]
        assets.append(contentsOf: binge)
        sessions.append(dsSession("kept-binge", binge))

        let result = CoreDedupePolicy.run(
            assets: assets,
            sessions: sessions,
            signals: dsSignals(assets)
        )
        #expect(result.availableAssetIDs.contains("kept-meme"))
        #expect(!result.downloadSessionAssetIDs.contains("kept-meme"))
        // Flagged, or already condemned by an older wall.
        for id in ["dropped-meme", "dropped-save"] {
            #expect(
                result.downloadSessionAssetIDs.contains(id)
                    || !result.availableAssetIDs.contains(id),
                "\(id) is available and unflagged"
            )
        }
    }

    /// A flagged frame never stands alone, no matter how good it looks.
    @Test
    func aFlaggedFrameNeverStandsAlone() {
        let share = dsAsset(
            "lone-share", day(51, hour: 12), width: 3000, height: 4000,
            hasCameraMetadata: false
        )
        let context = PostGenerationContext(
            assets: [share],
            signals: dsSignals([share]),
            configuration: .default,
            downloadSessionAssetIDs: ["lone-share"]
        )
        #expect(
            PostCandidateGenerator.filteredForLonePost([share], context: context).isEmpty
        )
    }
}

/// Twelve camera sessions: the attestation norm the tests deviate from.
private func buildAttestedNorm(
    _ assets: inout [AssetRecord], _ sessions: inout [Session]
) {
    for index in 0..<12 {
        let members = [
            dsAsset(
                "norm-\(index)-a", day(index, hour: 10), width: 3024,
                height: 4032, hasCameraMetadata: true
            ),
            dsAsset(
                "norm-\(index)-b", day(index, hour: 11), width: 3024,
                height: 4032, hasCameraMetadata: true
            )
        ]
        assets.append(contentsOf: members)
        sessions.append(dsSession("norm-\(index)", members))
    }
}

private func day(_ offset: Int, hour: Int, minute: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.date(
        from: DateComponents(
            year: 2024, month: 1, day: 1 + offset, hour: hour, minute: minute
        )
    )!
}

private func dsAsset(
    _ id: String,
    _ date: Date,
    width: Int,
    height: Int,
    mediaType: MediaType = .photo,
    hasCameraMetadata: Bool?
) -> AssetRecord {
    var asset = AssetRecord(stableID: id, creationDate: date)
    asset.pixelWidth = width
    asset.pixelHeight = height
    asset.mediaType = mediaType
    asset.hasCameraMetadata = hasCameraMetadata
    return asset
}

private func dsSession(_ id: String, _ members: [AssetRecord]) -> Session {
    Session(
        id: id,
        assetIDs: members.map(\.stableID),
        startDate: members.map(\.creationDate).min()!,
        endDate: members.map(\.creationDate).max()!,
        representativeCoordinate: nil,
        localTimeZoneIdentifier: nil
    )
}

private func dsSignals(_ assets: [AssetRecord]) -> [String: VisionSignals] {
    Dictionary(uniqueKeysWithValues: assets.map {
        (
            $0.stableID,
            VisionSignals(
                assetID: $0.stableID,
                aestheticScore: 0.7,
                sceneLabels: [SceneLabel("outdoor", confidence: 0.8)]
            )
        )
    })
}
