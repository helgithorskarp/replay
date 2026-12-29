import Foundation
import ReplayCore

/// A finished feed gets a few new photographs: once by arranging the whole library
/// again, once by arranging only what lies around them (`Surroundings`). Both should
/// tell the same new posts.
struct NewPhotographs {
    let assets: [AssetRecord]
    let signals: [String: VisionSignals]
    let embeddings: [String: FeaturePrint]
    let plates: [String: GreyPlate]
    let configuration: TuningConfiguration
    let deviceTimeZone: TimeZone
    let placeNames: PlaceNameResolver?
    /// Arranges nothing but the last of these moments.
    let moments: Int
    /// How many photographs come at least, and from how many hours.
    let atLeast: Int
    let reach: Int

    private struct Arrangement {
        var feed: [PostSpec]
        var seconds: Double
        var count: Int
        /// What the posts the feed ended before are made of.
        var cut: [Set<String>]
    }

    private func arrange(
        _ library: [AssetRecord], at date: Date, around feed: [PostSpec],
        bringing new: Set<String> = []
    ) -> Arrangement {
        var state = FeedState()
        state.queue = feed
        state.rulesEpoch = PipelineRules.epoch
        for (position, post) in feed.enumerated() {
            for id in post.orderedAssetIDs { state.lastShownPositions[id] = position }
        }
        let known = Set(library.map(\.stableID))
        let sample = CalibrationSampler.sample(
            assets: assets.filter { $0.creationDate <= date },
            size: DeviceFeedDefaults.calibrationSampleSize,
            seed: DeviceFeedDefaults.calibrationSampleSeed
        )
        let start = ContinuousClock.now
        var input = ReplayPipelineInput(
            assets: library,
            signals: signals.filter { known.contains($0.key) },
            fullEmbeddings: embeddings.filter { known.contains($0.key) },
            plates: plates.filter { known.contains($0.key) },
            referenceDate: date,
            deviceTimeZone: deviceTimeZone,
            musicTracks: [MusicTrack(
                id: "t", filename: "t.m4a", moodTags: ["chill"], bpm: 90,
                energy: 0.5, valence: 0.5, loopable: true, license: "CC0"
            )],
            feedState: state,
            configuration: configuration,
            seed: DeviceFeedDefaults.feedSeed,
            visionScoringComplete: true,
            calibration: CalibrationPopulation(assets: sample, allSignals: signals),
            retainedQueueIsLocked: !feed.isEmpty,
            retainedQueueIsFinished: !feed.isEmpty,
            placeNames: placeNames
        )
        input.newAssetIDs = new
        let output = ReplayPipeline.run(input)
        let took = start.duration(to: .now).components
        let behind = Set(output.ranking.filter {
            $0.rejectedReasons.contains("feed-ended-before-it")
        }.map(\.candidateID))
        return Arrangement(
            feed: output.state.queue,
            seconds: Double(took.seconds) + Double(took.attoseconds) / 1e18,
            count: library.count,
            cut: (output.candidates + (output.rankingResult.mintedCandidates ?? []))
                .filter { behind.contains($0.id) }.map { Set($0.orderedAssetIDs) }
        )
    }

    func play() {
        let inOrder = assets.sorted {
            ($0.creationDate, $0.stableID) < ($1.creationDate, $1.stableID)
        }
        for moment in 0..<moments {
            // From the middle of the library to its end.
            let at = inOrder.count / 2
                + (inOrder.count / 2 - atLeast - 1) * (moment + 1) / moments
            let known = Array(inOrder[..<at])
            guard let last = known.last else { continue }
            // The rest of that evening and the day after it.
            var end = at + atLeast
            let nextDay = inOrder[end - 1].creationDate.addingTimeInterval(24 * 3_600)
            while end < inOrder.count, end < at + 96, inOrder[end].creationDate < nextDay { end += 1 }
            let new = Set(inOrder[at..<end].map(\.stableID))
            let now = inOrder[end - 1].creationDate.addingTimeInterval(3_600)

            let before = arrange(
                known, at: last.creationDate.addingTimeInterval(3_600), around: []
            )
            let feed = before.feed
            let library = Array(inOrder[..<end])
            let whole = arrange(library, at: now, around: feed, bringing: new)
            let shown = Set(feed.flatMap(\.orderedAssetIDs))
            let part = Surroundings.of(new, shown: shown, in: library, reach: reach)
            let near = arrange(
                part.map { part in library.filter { part.contains($0.stableID) } } ?? library,
                at: now, around: feed, bringing: new
            )
            func joined(_ result: Arrangement) -> [PostSpec] {
                VisitOrder.slippingIn(
                    result.feed, into: feed, startingIDs: Set(feed.map(\.id)),
                    visibleID: feed.first?.id, newAssetIDs: new, others: 0,
                    isUnread: { _ in true }
                )
            }
            let (one, other) = (joined(whole), joined(near))
            func told(_ feed: [PostSpec]) -> [[String]] {
                feed.map(\.orderedAssetIDs).filter { !new.isDisjoint(with: $0) }
            }
            func left(_ now: [PostSpec]) -> Int {
                Set(feed.map(\.id)).subtracting(now.map(\.id)).count
            }
            print(String(
                format: "%@  %d new in %d: whole %.1f s, %d posts with %d new, %d left"
                    + " · around %d %.1f s, %d posts with %d new, %d left  %@",
                "\(last.creationDate)".prefix(10) as CVarArg, new.count, library.count,
                whole.seconds, told(one).count,
                Set(told(one).joined()).intersection(new).count, left(one),
                near.count, near.seconds, told(other).count,
                Set(told(other).joined()).intersection(new).count, left(other),
                told(one) == told(other) ? "SAME" : "OTHER"
            ))
            // What may take the place of a post somebody hides. A post the feed ended
            // before must not be among them the next day.
            let held = Set(feed.map(\.id))
            let offered = whole.feed.map { Set($0.orderedAssetIDs) }.enumerated().filter {
                !held.contains(whole.feed[$0.offset].id) && $0.element.isDisjoint(with: new)
            }.map(\.element)
            let back = offered.filter { post in
                before.cut.contains { $0.intersection(post).count * 2 >= post.count }
            }
            print("    the feed of \(feed.count) ended before \(before.cut.count) posts, "
                + "the next one before \(whole.cut.count); \(offered.count) posts of old "
                + "photographs are offered again, \(back.count) of them cut the day before")
            if told(one) != told(other) {
                func short(_ posts: [[String]]) -> String {
                    posts.map { post in
                        post.map { ($0.prefix(4)) + (new.contains($0) ? "*" : "") }
                            .joined(separator: " ")
                    }.joined(separator: " | ")
                }
                print("    whole  \(short(told(one)))\n    around \(short(told(other)))")
            }
        }
    }
}
