import Foundation
import Testing
@testable import ReplayCore

/// THE LEAK ON HIS PHONE (post "everyone, at the what", 0808): a saved TikTok
/// video (576x1024, headerless) and a saved 959x959 photo formed an entire
/// 2-frame feed post. Every wall judged each frame ALONE — the probe rescued
/// the video because a dog and a person look like a memory, and the photo
/// escaped through the "several photos in one sitting is a camera burst"
/// hatch. But the SESSION is the provenance: his real capture sessions carry
/// camera headers; that one was 4 items, zero camera-shaped — a download
/// binge. Acquired media travels in packs, and the pack is the tell.
///
/// The rule is armed only when camera attestation is this library's norm — a
/// roll that is itself mostly re-encoded shares (a WhatsApp-export roll) has
/// no norm to deviate from, and the rule stands down entirely.
@Suite(.serialized)
struct DownloadSessionGateTests {
    /// A library whose sessions are overwhelmingly camera-attested, plus one
    /// all-suspect session: every member carries the download-session flag.
    /// (With no probe configured nothing is condemned here — the probe
    /// arbitrates frame fates on device; the FLAG is what post assembly's
    /// structural rules read.)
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
        // With the attestation norm armed by evidence (24-of-24 probed
        // camera-true — `wall.evidenceArmsTheNorm`), the probed-foreign lane
        // reaches some binge members FIRST and condemns them outright, which
        // is the stronger form of the same conviction; the survivors carry
        // the session flag for assembly's structural rules. The law this
        // test pins is the SESSION's: nothing from the binge ships clean.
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

    /// The other boundary from his roll: a real night out where friends'
    /// WhatsApp shares landed between his own live photos. The session is
    /// attested, so the shares are memories somebody sent him — riders, not
    /// junk. This gate must not touch them.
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

        // Real friends' shares carry the thing they were sent FOR: faces.
        // The fixture used to survive on the norm standing down (fewer than
        // 50 probed large photos), which pinned the gate's floor rather than
        // the doctrine — with evidence-based arming the norm arms here, and
        // the shares must survive by their DESIGNED escape: a group of
        // real-sized faces with no caption text is a moment somebody shared
        // because it matters.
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

    /// GENERALITY: a roll that is ITSELF mostly unattested (every frame came
    /// through a messenger re-encode) has no attestation norm, and the rule
    /// must stand down — otherwise it condemns someone's whole library.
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

    /// The owner's explicit choice outranks provenance: a favourited frame
    /// inside a download binge stays.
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
        // Flagged — or already condemned outright by an older wall, which is
        // the same protection expressed more strongly.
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

/// Twelve unambiguous camera sessions: the attestation norm every test above
/// deviates from (or fails to).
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
