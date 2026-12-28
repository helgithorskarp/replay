import Foundation
import Testing
@testable import ReplayCore

/// Whoever scans a box of old prints makes sixty photographs in one afternoon. That
/// afternoon is no memory, its date is no date of one, and its pictures are no downloads.
@Suite
struct ScannedPrintsTests {
    /// Saturday 7 March 2026, one in the afternoon in Chicago.
    static let afternoon = Date(timeIntervalSince1970: 1_772_910_000)
    static let chicago = TimeZone(identifier: "America/Chicago")!

    /// Prints of several occasions, a dozen each: four prints a minute, and twenty minutes
    /// until the next envelope is found.
    static func box(
        occasions: Int, each: Int = 12, from start: Date = afternoon, long: Int = 2_400,
        signed: Bool = false
    ) -> [(AssetRecord, VisionSignals)] {
        (0..<occasions * each).map { index in
            let (occasion, place) = index.quotientAndRemainder(dividingBy: each)
            let minute = Double(occasion) * (20 + Double(each) / 4) + Double(place) / 4
            var asset = AssetRecord(
                stableID: "print-\(occasion)-\(String(format: "%02d", place))",
                creationDate: start.addingTimeInterval(minute * 60)
            )
            asset.pixelWidth = long
            asset.pixelHeight = long * 3 / 4
            asset.hasCameraMetadata = signed
            var vector = [Double](repeating: 0, count: 64)
            vector[occasion] = 2
            vector[8 + index % 56] = 0.8
            let faces = 1 + occasion % 2 * 2
            return (asset, VisionSignals(
                assetID: asset.stableID, aestheticScore: 0.7,
                faceRects: (0..<faces).map {
                    NormalizedRect(x: 0.1 + 0.25 * Double($0), y: 0.3, width: 0.2, height: 0.25)
                },
                sceneLabels: [SceneLabel("people", confidence: 0.9)], featureVector: vector
            ))
        }
    }

    static func signals(_ built: [(AssetRecord, VisionSignals)]) -> [String: VisionSignals] {
        Dictionary(uniqueKeysWithValues: built.map { ($0.1.assetID, $0.1) })
    }

    static func context(_ built: [(AssetRecord, VisionSignals)]) -> PostGenerationContext {
        PostGenerationContext(
            assets: built.map(\.0), signals: signals(built), deviceTimeZone: chicago,
            configuration: .default
        )
    }

    private func words(_ built: [(AssetRecord, VisionSignals)]) -> [String] {
        let cluster = ClusterCandidate(
            id: "day:2026-03-07", assetIDs: built.map(\.0.stableID), lens: .day,
            confidence: 0.9, features: ClusterFeatures(), cohesionScore: 0.8
        )
        return PostCandidateGenerator.generate(
            cluster: cluster, context: Self.context(built)
        ).map {
            let caption = TimePlaceCaption.display(
                inputs: $0.captionInputs, locale: Locale(identifier: "en_US")
            )
            return [caption.place, caption.date].compactMap(\.self).joined(separator: ", ")
        }
    }

    // MARK: - The words

    @Test("A wedding of the sixties is not headed with the day it was scanned")
    func thePostSaysWhenItWasSaved() {
        let said = words(Self.box(occasions: 2))
        #expect(!said.isEmpty)
        #expect(Set(said) == ["Saved in March 2026"])
    }

    @Test("Scanned on Christmas Day it is no Christmas")
    func noFeastOfTheScanningDay() {
        let christmas = Self.afternoon.addingTimeInterval(-72 * 86_400)
        let said = words(Self.box(occasions: 2, from: christmas))
        #expect(Set(said) == ["Saved in December 2025"])
    }

    @Test("An afternoon with a camera keeps its day")
    func aCameraKnowsTheDay() {
        #expect(Set(words(Self.box(occasions: 2, signed: true))) == ["March 7, 2026"])
    }

    // MARK: - The visit

    @Test("A year after the scanning no visit opens on the old prints")
    func noAnniversaryOfTheScanning() {
        func opening(signed: Bool) -> [String] {
            let assets = Self.box(occasions: 2, signed: signed).map(\.0)
            let posts = [["other"], assets.prefix(4).map(\.stableID)].map { ids in
                PostSpec(
                    id: ids[0], archetype: .montage, orderedAssetIDs: ids, cropRects: [:],
                    headline: "", subhead: "", trackID: "track", seed: 1,
                    provenance: PostProvenance(
                        lens: .day, clusterID: ids[0], candidateID: ids[0]
                    ),
                    cohesionScore: 1
                )
            }
            return VisitOrder.arrange(
                queue: posts,
                assets: Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) }),
                tellingHistory: [:], lastVisitAt: nil,
                now: Self.afternoon.addingTimeInterval(365 * 86_400),
                deviceTimeZone: Self.chicago
            ).map(\.id)
        }
        #expect(opening(signed: false).first == "other")
        #expect(opening(signed: true).first == "print-0-00")
    }

    // MARK: - The walls

    /// A library whose camera signs everything, and what else is in it. Every picture is
    /// about as doubtful to the junk probe as an old print is.
    private func condemned(_ others: [(AssetRecord, VisionSignals)]) -> Set<String> {
        var built = others
        var sessions: [Session] = []
        func session(_ id: String, _ members: [AssetRecord]) {
            sessions.append(Session(
                id: id, assetIDs: members.map(\.stableID),
                startDate: members.map(\.creationDate).min()!,
                endDate: members.map(\.creationDate).max()!,
                representativeCoordinate: nil, localTimeZoneIdentifier: nil
            ))
        }
        session("others", others.map(\.0))
        for day in 0..<80 {
            let own = Self.box(
                occasions: 1, each: 2,
                from: Self.afternoon.addingTimeInterval(Double(day - 200) * 86_400),
                long: 4_032, signed: true
            ).map { asset, signal in
                var (asset, signal) = (asset, signal)
                asset.stableID = "own-\(day)-\(asset.stableID)"
                signal.assetID = asset.stableID
                return (asset, signal)
            }
            built += own
            session("own-\(day)", own.map(\.0))
        }
        var configuration = TuningConfiguration.default
        let scalars = JunkProbe.assetScalars(asset: built[0].0, signal: built[0].1).count
        configuration.junkProbe = JunkProbe(
            weights: [Double](repeating: 0, count: 64 + scalars), bias: 1.4
        )
        let result = CoreDedupePolicy.run(
            assets: built.map(\.0), sessions: sessions, signals: Self.signals(built),
            configuration: configuration
        )
        return Set(result.decisions.filter {
            if case .junk = $0.disposition { return true } else { return false }
        }.map(\.assetID))
    }

    @Test("Prints scanned beside a phone's own pictures are not thrown out as downloads")
    func aScanIsNoDownload() {
        #expect(condemned(Self.box(occasions: 3)).isEmpty)
        // As large as the phone's own pictures they were condemned by the next wall.
        #expect(condemned(Self.box(occasions: 3, long: 2_900)).isEmpty)
    }

    @Test("What is saved off a screen is still judged as strictly as before")
    func aDownloadIsStillADownload() {
        #expect(condemned(Self.box(occasions: 3, long: 1_080)).count == 36)
        #expect(condemned(Self.box(occasions: 1)).count == 12)
        // One joke saved between two envelopes is no print.
        var joke = Self.box(occasions: 1, each: 1, from: Self.afternoon.addingTimeInterval(600))
        joke[0].0.stableID = "joke"
        joke[0].1.assetID = "joke"
        joke[0].0.pixelWidth = 1_080
        joke[0].0.pixelHeight = 1_080
        #expect(condemned(Self.box(occasions: 3) + joke) == ["joke"])
    }

    // MARK: - The tellings

    @Test("Five occasions out of one box are five posts, five sets of one day are three")
    func aBoxIsNotOneOccasion() {
        func sizes(signed: Bool) -> [Int] {
            let built = Self.box(occasions: 5, signed: signed)
            return PostCandidateGenerator.subSceneChapters(
                built.map(\.0), target: 12, minimum: 6, context: Self.context(built)
            ).map(\.count)
        }
        #expect(sizes(signed: false) == [12, 12, 12, 12, 12])
        #expect(sizes(signed: true).count == 3)
    }
}
