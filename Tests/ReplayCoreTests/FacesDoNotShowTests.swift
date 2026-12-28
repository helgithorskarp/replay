import Foundation
import Testing

@testable import ReplayCore

/// A family that covers its hair, turns away or is photographed from behind. Vision
/// says `people` and finds no face.
@Suite("A family whose faces do not show")
struct FacesDoNotShowTests {
    private static let face = [NormalizedRect(x: 0.35, y: 0.3, width: 0.22, height: 0.26)]
    private static let doorway = [
        SceneLabel("structure", confidence: 0.83), SceneLabel("conveyance", confidence: 0.83),
        SceneLabel("portal", confidence: 0.83),
    ]

    /// `days` afternoons at the door of a house, a week and more apart. `showsFace` says
    /// of each picture whether its face was found; of five the last ones have nobody in them.
    private static func family(
        days: Int, shots: Int = 5, peopled: Int = 4, showsFace: (_ day: Int, _ shot: Int) -> Bool
    ) -> ([AssetRecord], [String: VisionSignals]) {
        var (assets, signals) = InventedRoll.days(days, framesPerDay: shots)
        for (at, asset) in assets.enumerated() {
            let (day, shot) = (at / shots, at % shots)
            let isEmpty = shot % 5 >= peopled
            assets[at].hasCameraMetadata = true
            signals[asset.stableID] = VisionSignals(
                assetID: asset.stableID,
                aestheticScore: 0.5 + Double((day * 7 + shot * 3) % 17) / 40,
                faceRects: !isEmpty && showsFace(day, shot) ? face : [],
                sceneLabels: doorway
                    + (isEmpty ? [] : [SceneLabel("people", confidence: 0.76)]),
                featureVector: signals[asset.stableID]?.featureVector ?? []
            )
        }
        return (assets, signals)
    }

    private static func arranged(
        _ roll: ([AssetRecord], [String: VisionSignals])
    ) -> ReplayPipelineInput {
        InventedRoll.input(assets: roll.0, signals: roll.1).normalized()
    }

    private static func posts(_ roll: ([AssetRecord], [String: VisionSignals])) -> [[String]] {
        ReplayPipeline.run(InventedRoll.input(assets: roll.0, signals: roll.1))
            .state.queue.map(\.orderedAssetIDs)
    }

    private static func isOn(_ input: ReplayPipelineInput) -> Bool {
        input.signals.values.contains { $0.faceCount > $0.faceRects.count }
    }

    /// The days at the door are told whether a face was found on them or not.
    @Test func theSameDaysAreTold() {
        let seen = Self.posts(Self.family(days: 12) { _, _ in true })
        let unseen = Self.posts(Self.family(days: 12) { _, _ in false })
        func days(_ posts: [[String]]) -> Set<String> {
            Set(posts.joined().map { String($0.split(separator: "-")[1]) })
        }
        #expect(days(seen).count >= 10)
        #expect(days(unseen) == days(seen))
        #expect(unseen.count * 10 >= seen.count * 9)
    }

    private static func kept(_ input: ReplayPipelineInput) -> Set<String> {
        Set(CoreDedupePolicy.run(
            assets: input.assets,
            sessions: SessionClusterer.cluster(
                input.assets, configuration: input.configuration, deviceTimeZone: .gmt
            ),
            signals: input.signals, configuration: input.configuration
        ).availableAssetIDs)
    }

    private static let threeOutlined = PhotoFraming(people: (0..<3).map {
        NormalizedRect(x: 0.1 + Double($0) * 0.25, y: 0.1, width: 0.2, height: 0.6)
    })

    @Test func peopleAreCountedAndFacesAreNotInvented() throws {
        var (assets, signals) = Self.family(days: 12) { _, _ in false }
        assets[1].mediaType = .video
        signals["roll-0-0"]?.framing = Self.threeOutlined
        let input = Self.arranged((assets, signals))
        #expect(input.signals["roll-0-0"]?.faceCount == 1, "one, whatever was outlined")
        #expect(input.signals["roll-0-1"]?.faceCount == 1, "a clip counts too")
        #expect(input.signals["roll-0-4"]?.faceCount == 0, "nobody is in it")
        #expect(input.signals.values.allSatisfy { $0.faceRects.isEmpty && !$0.hasBigFace })
        // Nothing of it is written anywhere.
        let written = try JSONEncoder().encode(input.signals["roll-0-0"])
        #expect(try JSONDecoder().decode(VisionSignals.self, from: written).faceCount == 0)
        #expect(!String(decoding: written, as: UTF8.self).contains("peopleWithoutAFace"))
    }

    /// Outlines are measured only of pictures about to be shown. What is up stays up when
    /// they come, also a loved one that a friend sent, before a judge that takes many
    /// people for a sign of junk.
    @Test func outlinesThatArriveLaterChangeNothing() {
        var (assets, signals) = Self.family(days: 30) { _, _ in false }
        for at in assets.indices where assets[at].stableID.hasSuffix("-1") {
            assets[at].hasCameraMetadata = false
            assets[at].coordinate = nil
            (assets[at].pixelWidth, assets[at].pixelHeight) = (1536, 2048)
            assets[at].isFavorite = true
        }
        var input = InventedRoll.input(assets: assets, signals: signals)
        let print = signals["roll-0-0"]!.featureVector.count
        var weights = [Double](repeating: 0, count: print + 11)
        weights[print + 1] = 7.5
        input.configuration.junkProbe = JunkProbe(weights: weights, bias: -5.5)
        input.visionScoringComplete = false
        let before = ReplayPipeline.run(input).state
        let up = Set(before.queue.flatMap(\.orderedAssetIDs))
        #expect(up.count { $0.hasSuffix("-1") } >= 20)

        var later = input
        for id in up where !id.hasSuffix("-4") { later.signals[id]?.framing = Self.threeOutlined }
        let (one, two) = (input.normalized(), later.normalized())
        #expect(Self.isOn(one))
        #expect(one.signals.mapValues(\.faceCount) == two.signals.mapValues(\.faceCount))
        #expect(Self.kept(one) == Self.kept(two))
        later.feedState = FeedState().carryingPipelineResult(before)
        later.retainedQueueIsLocked = true
        let after = ReplayPipeline.run(later).state.queue
        #expect(up.subtracting(after.flatMap(\.orderedAssetIDs)).isEmpty)
    }

    /// Three outlined people beside a sign are a family at a gate, not a filmed screen.
    @Test func aFamilyBesideASignIsNoScreen() {
        var (assets, signals) = InventedRoll.days(12, framesPerDay: 5)
        for at in assets.indices {
            let id = assets[at].stableID
            assets[at].hasCameraMetadata = true
            signals[id]?.faceRects = []
            signals[id]?.sceneLabels = [
                SceneLabel("people", confidence: 0.8), SceneLabel("adult", confidence: 0.8),
            ]
            guard id.hasSuffix("-0") else { continue }
            signals[id]?.sceneLabels.append(SceneLabel("sign", confidence: 0.25))
            signals[id]?.framing = Self.threeOutlined
        }
        let input = Self.arranged((assets, signals))
        #expect(Self.isOn(input))
        var uncounted = input
        uncounted.signals = signals
        let without = Self.kept(uncounted)
        #expect(without.count { $0.hasSuffix("-0") } >= 11)
        #expect(without.subtracting(Self.kept(input)).isEmpty)
    }

    /// Several takes of one person are kept to choose from, where one of a table is.
    @Test func severalTakesOfSomebodyAreKept() {
        var (assets, signals) = Self.family(days: 12) { _, _ in false }
        for take in 0..<4 {
            for (id, original) in [("somebody", "roll-3-0"), ("nobody", "roll-3-4")] {
                var asset = assets.first { $0.stableID == original }!
                asset.stableID = "\(id)-\(take)"
                asset.creationDate += 7_200 + Double(take)
                assets.append(asset)
                var signal = signals[original]!
                signal.assetID = asset.stableID
                signal.featureVector = Roll.print(id == "nobody" ? 90 : 91, off: 0)
                signals[asset.stableID] = signal
            }
        }
        let kept = Self.kept(Self.arranged((assets, signals)))
        #expect(kept.count { $0.hasPrefix("nobody") } == 1)
        #expect(kept.count { $0.hasPrefix("somebody") } > 1)
    }

    /// Vision sees people on a page, on a slide and on a television too.
    @Test func whoIsOnAPageOrAScreenIsNoCompany() {
        var (assets, signals) = Self.family(days: 12) { _, _ in false }
        assets.reverse()
        let pages: [[(String, Double)]] = [
            [("document", 0.6), ("printed_page", 0.6)], [("television", 0.5)],
            [("structure", 0.8), ("whiteboard", 0.6)], [("consumer_electronics", 0.4)],
        ]
        for (at, page) in pages.enumerated() {
            signals["roll-\(at)-0"]?.sceneLabels =
                [SceneLabel("people", confidence: 0.8)]
                + page.map { SceneLabel($0.0, confidence: $0.1) }
        }
        signals["roll-5-0"]?.isUtility = true
        let input = Self.arranged((assets, signals))
        #expect(Self.isOn(input))
        for id in pages.indices.map({ "roll-\($0)-0" }) + ["roll-5-0"] {
            #expect(input.signals[id]?.faceCount == 0, "\(id)")
        }
    }

    /// One long afternoon from behind, a friend who always turns away, a mixed family:
    /// a library that shows its faces is arranged as it was, picture for picture.
    @Test func aLibraryThatShowsItsFacesIsLeftAlone() {
        let rolls = [
            Self.family(days: 20) { day, _ in day % 5 != 0 },
            Self.family(days: 20) { day, shot in (day + shot) % 5 > 1 },
            Self.family(days: 5, shots: 60) { day, _ in day != 2 },
            // Forty pictures of one day are all that shows no face, and most of the roll.
            Self.family(days: 1, shots: 50) { _, _ in false },
            Self.family(days: 3) { _, _ in false },
        ]
        for roll in rolls {
            let input = Self.arranged(roll)
            #expect(!Self.isOn(input))
            #expect(input.signals == roll.1)
        }
        var long = Self.family(days: 9, shots: 2) { _, _ in true }
        let stretch = Self.family(days: 1, shots: 50) { _, _ in false }
        for asset in stretch.0 {
            var copy = asset
            copy.stableID = "behind-" + asset.stableID
            copy.creationDate += 86_400
            long.0.append(copy)
            var signal = stretch.1[asset.stableID]!
            signal.assetID = copy.stableID
            long.1[copy.stableID] = signal
        }
        #expect(!Self.isOn(Self.arranged(long)))
    }

    /// Two pictures of five show people, and they come in the order the app looks at them.
    /// After thirty nobody can say; then the library says that its faces do not show and
    /// does not take it back, and what is up stays up.
    @Test func theAnswerStaysWhileTheLibraryIsRead() throws {
        let (assets, signals) = Self.family(days: 50, peopled: 2) { day, shot in
            day % 25 == 3 && shot == 0
        }
        var state = FeedState()
        var answers: [Bool] = []
        for count in [30, 100, 250] {
            let read = Set(CalibrationSampler.sample(
                assets: assets, size: count, seed: DeviceFeedDefaults.feedSeed
            ).map(\.stableID))
            var input = InventedRoll.input(
                assets: assets, signals: signals.filter { read.contains($0.key) }
            )
            input.visionScoringComplete = count == assets.count
            input.feedState = state
            input.retainedQueueIsLocked = true
            answers.append(Self.isOn(input.normalized()))
            let shown = Array(state.queue.prefix(8))
            #expect(count == 30 || !shown.isEmpty)
            var reveal = StreamingRevealState()
            reveal.isOpen = true
            reveal.revealedPostIDs = shown.map(\.id)
            input.feedState.streamingReveal = reveal
            let now = ReplayPipeline.run(input).state
            #expect(now.queue.prefix(shown.count).map(\.orderedAssetIDs)
                == shown.map(\.orderedAssetIDs))
            state = FeedState().carryingPipelineResult(now)
        }
        #expect(answers == [false, true, true])
        #expect(state.queue.count >= 20)
    }

    /// A finished feed was made before anybody counted people without a face, or before
    /// the library said so. Its posts and their pictures stay.
    @Test func aFinishedFeedKeepsItsPosts() {
        let (assets, signals) = Self.family(days: 30) { _, _ in false }
        var seen = signals
        for id in seen.keys { seen[id]?.sceneLabels.removeAll { $0.label == "people" } }
        for id in seen.keys.filter({ $0.hasSuffix("-1") }) { seen[id]?.faceRects = Self.face }
        let before = ReplayPipeline.run(InventedRoll.input(assets: assets, signals: seen)).state
        var input = InventedRoll.input(assets: assets, signals: signals)
        input.feedState = FeedState().carryingPipelineResult(before)
        input.retainedQueueIsLocked = true
        input.retainedQueueIsFinished = true
        #expect(Self.isOn(input.normalized()))
        let after = ReplayPipeline.run(input).state.queue
        #expect(before.queue.count >= 10)
        #expect(Array(after.map(\.id).prefix(before.queue.count)) == before.queue.map(\.id))
        for (old, new) in zip(before.queue, after) {
            #expect(Set(new.orderedAssetIDs).isSuperset(of: old.orderedAssetIDs))
        }
    }
}
