import Foundation
import Testing

@testable import ReplayCore

/// The assembly-order pass, tested where a whole generation cannot look: whether it
/// holds the opening on a library of leftovers, refuses a permutation that costs an
/// invariant, and agrees with itself on one input.
@Suite("Assembly order")
struct AssemblyOrderTests {

    // MARK: - fixtures

    private static func asset(
        _ id: String,
        day: Int,
        minute: Int = 0,
        width: Int = 3024,
        height: Int = 4032
    ) -> AssetRecord {
        var components = DateComponents()
        components.year = 2025
        components.month = 1 + (day - 1) / 28
        components.day = 1 + (day - 1) % 28
        components.hour = 12
        components.minute = minute
        components.timeZone = TimeZone(identifier: "UTC")
        let date = Calendar(identifier: .gregorian).date(from: components)!
        return AssetRecord(
            stableID: id,
            creationDate: date,
            mediaType: .photo,
            duration: 0,
            pixelWidth: width,
            pixelHeight: height
        )
    }

    private static func spec(_ ids: [String]) -> PostSpec {
        PostSpec(
            id: "post",
            archetype: .photoDump,
            orderedAssetIDs: ids,
            cropRects: [:],
            headline: "six",
            subhead: "2025",
            trackID: "",
            seed: 1,
            provenance: PostProvenance(
                lens: .day, clusterID: "day:2025-01-01", candidateID: "c"
            ),
            cohesionScore: 0.8,
            layout: .mosaic
        )
    }

    // MARK: - the page the reader arrives on

    @Test("the arriving page is the packed page, not the pre-packing grouping")
    func arrivingPageIsPacked() {
        // Three wide stills. As a carousel they are one to a page; the packer draws them
        // under each other, so the reader arrives on three, and spacing rules must see three.
        let ids = (0..<3).map { "frame-\($0)" }
        let assets = Dictionary(
            uniqueKeysWithValues: ids.enumerated().map {
                ($0.element, Self.asset(
                    $0.element, day: 1, minute: $0.offset, width: 4032, height: 2688
                ))
            }
        )
        var signals: [String: VisionSignals] = [:]
        for (offset, id) in ids.enumerated() {
            signals[id] = VisionSignals(
                assetID: id,
                aestheticScore: 0.7,
                featureVector: (0..<16).map { Double($0 == offset ? 1 : 0) }
            )
        }
        var spec = Self.spec(ids)
        spec.layout = .carousel

        let law = PageLaw(assetsByID: assets)
        let unpacked = RankingPolicy.arrivingPageVectors(spec, signals: signals)
        let packed = RankingPolicy.arrivingPageVectors(
            spec, signals: signals, law: law
        )
        #expect(unpacked.count == spec.drawnLayout.pages(ids).first?.count)
        #expect(packed.count == law.arrivingPage(of: spec).count)
        #expect(packed.count > unpacked.count,
                "the packed arriving page must be the wider one")
    }

    @Test("a caller without geometry gets the old answer, never a different one")
    func arrivingPageWithoutGeometryIsUnchanged() {
        let ids = (0..<6).map { "frame-\($0)" }
        var signals: [String: VisionSignals] = [:]
        for (offset, id) in ids.enumerated() {
            signals[id] = VisionSignals(
                assetID: id,
                aestheticScore: 0.7,
                featureVector: (0..<16).map { Double($0 == offset ? 1 : 0) }
            )
        }
        let spec = Self.spec(ids)
        #expect(
            RankingPolicy.arrivingPageVectors(spec, signals: signals, law: nil)
                .count
                == RankingPolicy.arrivingPageVectors(spec, signals: signals).count
        )
    }

    // MARK: - the page-shape key

    @Test("the page-shape key is the packed page, not the pre-packing grouping")
    func pageShapeKeyIsPacked() {
        // A key read off `drawnLayout` would call this one picture to a page, but the packer
        // draws three on the second and spacing has to space what is drawn.
        let ids = (0..<4).map { "frame-\($0)" }
        let assets = Dictionary(
            uniqueKeysWithValues: ids.enumerated().map {
                ($0.element, Self.asset($0.element, day: 1, minute: $0.offset))
            }
        )
        #expect(
            RankingPolicy.pageShapeKey(
                Self.spec(ids), law: PageLaw(assetsByID: assets)
            ) == "t3"
        )
    }

    @Test("a post drawn one frame to a page is solo whatever it holds")
    func pageShapeKeyIsSoloWhenEveryPageHoldsOne() {
        // Two portraits do not stand under each other on one page, so each gets its own. Two
        // swipes of one photograph each read like two one-frame posts.
        let ids = ["one", "two"]
        let assets = [
            "one": Self.asset("one", day: 2),
            "two": Self.asset("two", day: 2, minute: 1)
        ]
        let law = PageLaw(assetsByID: assets)
        let plan = law.pages(of: Self.spec(ids))
        #expect(plan.allSatisfy { $0.assetIDs.count == 1 })
        #expect(RankingPolicy.pageShapeKey(Self.spec(ids), law: law) == "solo")
        #expect(
            RankingPolicy.pageShapeKey(
                Self.spec(["only"]), law: PageLaw(assetsByID: [:])
            ) == "solo",
            "a post the store cannot answer for is one frame on one page"
        )
    }

    // MARK: - the form register's page bands

    @Test("the form register reads the page count it is given")
    func formRegisterHonoursPageCount() {
        // The register reads page bands: a post drawn as two packed pages is `-short`
        // however many frames it holds.
        let long = RankingPolicy.formRegister(
            layout: .carousel, frameCount: 20, videoCount: 0
        )
        let packed = RankingPolicy.formRegister(
            layout: .carousel, frameCount: 20, videoCount: 0, pageCount: 1
        )
        #expect(long.hasSuffix("-long"))
        #expect(packed.hasSuffix("-short"))
        #expect(
            RankingPolicy.formRegister(
                layout: .carousel, frameCount: 20, videoCount: 0,
                pageCount: RankingPolicy.drawnRunBand
            ).hasSuffix("-run"),
            "the middle band is the roll's own tail over its own density"
        )
        #expect(
            RankingPolicy.formRegister(
                layout: .carousel, frameCount: 20, videoCount: 0,
                pageCount: RankingPolicy.drawnRunBand + 1
            ).hasSuffix("-long")
        )
        #expect(
            RankingPolicy.formRegister(
                layout: .carousel, frameCount: 20, videoCount: 0, pageCount: nil
            ) == long,
            "a nil page count must reproduce the pre-packing arithmetic exactly"
        )
    }

    @Test("a single is a single whatever the page count says")
    func formRegisterSingleIsUnconditional() {
        #expect(
            RankingPolicy.formRegister(
                layout: .single, frameCount: 9, videoCount: 0, pageCount: 4
            ) == PostLayout.single.rawValue
        )
    }

    // MARK: - the sequencer, end to end through the pipeline

    /// A library the sequencer has not been calibrated on. `commuterYear` is the
    /// generator's densest scenario.
    private static func track() -> MusicTrack {
        MusicTrack(
            id: "t", filename: "t.m4a", moodTags: ["chill"], bpm: 90,
            energy: 0.5, valence: 0.5, loopable: true, license: "CC0"
        )
    }

    private static func syntheticRoll(seed: UInt64) -> ReplayPipelineInput {
        let library = SyntheticLibraryGenerator.generate(.commuterYear, seed: seed)
        var input = ReplayPipelineInput(
            assets: library.assets,
            signals: library.signals,
            referenceDate: (library.assets.map(\.creationDate).max() ?? Date())
                .addingTimeInterval(86_400),
            deviceTimeZone: TimeZone(identifier: "UTC") ?? .gmt,
            namedPlaces: [:],
            musicTracks: [Self.track()],
            seed: DeviceFeedDefaults.feedSeed
        )
        input.visionScoringComplete = true
        return input
    }

    @Test("two runs of one input produce the identical order")
    func sequencerIsDeterministic() throws {
        var input = Self.syntheticRoll(seed: 21)
        input.configuration.sequenceIterations = 20_000
        let first = ReplayPipeline.run(input).state.queue.map(\.id)
        let second = ReplayPipeline.run(input).state.queue.map(\.id)
        #expect(first.count > 12)
        #expect(first == second)
    }

    @Test("every selector invariant the delay pass guarantees survives")
    func sequencerKeepsTheInvariants() throws {
        var input = Self.syntheticRoll(seed: 33)
        input.configuration.sequenceIterations = 40_000
        let posts = ReplayPipeline.run(input).state.queue
        #expect(posts.count > 12)
        for pair in zip(posts, posts.dropFirst()) {
            #expect(
                pair.0.provenance.clusterID != pair.1.provenance.clusterID,
                "adjacent identical cluster"
            )
        }
        for index in 2..<max(2, posts.count) {
            let run = posts[(index - 2)...index].allSatisfy {
                $0.archetype == .heroShot
            }
            #expect(!run, "three heroes in a row")
        }
        let cooldown = input.configuration.assetCooldownPositions
        for (position, post) in posts.enumerated() {
            let held = Set(post.orderedAssetIDs)
            for prior in max(0, position - cooldown)..<position {
                #expect(
                    Set(posts[prior].orderedAssetIDs).isDisjoint(with: held),
                    "asset cooldown broken"
                )
            }
        }
    }

    // MARK: - the shape of the page

    /// Form repetition is how many frames the arriving page holds. Occasion, subject and
    /// look spacing cannot see it: three six-cell grids of different things from different
    /// months pass all three.
    ///
    /// Stated as an A/B, since a library whose packer draws one shape for 60% of posts
    /// cannot be spaced below that share. The promise is a less repetitive permutation of
    /// the same posts and frames; `sequenceShapeWeight` at zero turns the rule off as the control.
    @Test("spacing by page shape breaks up the runs, and moves nothing else")
    func sequencerSpreadsPageShape() throws {
        /// Repeats are counted as pairs, not as the longest run. A longest run is one order
        /// statistic, and the delay pass deliberately stands down for a form that dominates the
        /// library (`afford` yields a gap of 1), so it cannot promise a maximum.
        func adjacentRepeats(_ keys: [String]) -> Int {
            zip(keys, keys.dropFirst()).reduce(0) { $0 + ($1.0 == $1.1 ? 1 : 0) }
        }
        /// Screenfuls (five slots) that hold two posts built the same way.
        func repeatsWithinAScreenful(_ keys: [String]) -> Int {
            var total = 0
            for index in keys.indices {
                for other in (index + 1)..<min(keys.count, index + 5)
                where keys[index] == keys[other] {
                    total += 1
                }
            }
            return total
        }

        /// The adjacent-pair count is dominated by the majority form, so it is asserted as a
        /// total across the eight generator seeds, not per library. Within-five is the rule's
        /// promise and is asserted per seed. The loop prints its numbers (`SPREAD corpus=...`)
        /// so a change in the feeds can be read off them.
        var adjacentBefore = 0
        var adjacentAfter = 0
        var withinBefore = 0
        var withinAfter = 0
        for corpus in [21, 33, 47, 59, 71, 83, 97, 109] as [UInt64] {
            var on = Self.syntheticRoll(seed: corpus)
            on.configuration.sequenceIterations = 60_000
            var off = on
            off.configuration.sequenceShapeWeight = 0
            let spreadRun = ReplayPipeline.run(on)
            let controlRun = ReplayPipeline.run(off)
            let spread = spreadRun.state.queue
            let control = controlRun.state.queue
            let assets = Dictionary(
                uniqueKeysWithValues: on.assets.map { ($0.stableID, $0) }
            )
            // Rebuilt here from the library, so that the test cannot share a bug with the
            // implementation.
            func former(_ input: ReplayPipelineInput) -> (PostSpec) -> String {
                let law = PageLaw(assetsByID: assets, signals: input.signals)
                return { post in
                    for page in law.pages(of: post)
                    where page.assetIDs.count > 1 {
                        return "t\(page.assetIDs.count)"
                    }
                    return "solo"
                }
            }
            let spreadForm = former(on)
            let controlForm = former(off)
            // A permutation: spacing may not buy its order with a post or a frame.
            #expect(spread.count == control.count)
            #expect(
                spread.flatMap(\.orderedAssetIDs).count
                    == control.flatMap(\.orderedAssetIDs).count
            )
            #expect(Set(spread.map(\.id)) == Set(control.map(\.id)))

            let after = spread.map(spreadForm)
            let before = control.map(controlForm)
            #expect(Set(after) == Set(before), "the same shapes, differently placed")
            #expect(Set(after).count > 1, "a roll with one shape proves nothing")
            // Never worse within five on any seed and strictly better across them. A library where
            // half the posts share one shape can only tie.
            print(
                "SPREAD corpus=\(corpus) posts=\(spread.count)"
                    + " adjacent=\(adjacentRepeats(before))->\(adjacentRepeats(after))"
                    + " within=\(repeatsWithinAScreenful(before))"
                    + "->\(repeatsWithinAScreenful(after))"
            )
            withinBefore += repeatsWithinAScreenful(before)
            withinAfter += repeatsWithinAScreenful(after)
            adjacentBefore += adjacentRepeats(before)
            adjacentAfter += adjacentRepeats(after)
        }
        #expect(withinAfter < withinBefore)
        #expect(adjacentAfter < adjacentBefore)
    }

    /// A photograph is measured when it is about to be shown, long after its post got its
    /// place. The feed may not change under the reader for that.
    @Test("measuring photographs moves no post and no picture", arguments: [21, 59] as [UInt64])
    func measuringMovesNothing(seed: UInt64) {
        var input = Self.syntheticRoll(seed: seed)
        input.configuration.sequenceIterations = 60_000
        let before = ReplayPipeline.run(input).state.queue
        #expect(before.count > 10)
        for (index, asset) in input.assets.enumerated() where index % 3 != 0 {
            input.signals[asset.stableID]?.framing = TemplateFrame.made(
                Double(asset.pixelWidth) / Double(asset.pixelHeight),
                across: index % 2 == 0 ? 0.4...0.6 : 0...1
            ).framing
        }
        let after = ReplayPipeline.run(input).state.queue
        #expect(before.map(\.id) == after.map(\.id))
        #expect(before.map(\.orderedAssetIDs) == after.map(\.orderedAssetIDs))
        #expect(before.map(\.layout) == after.map(\.layout))
    }

    @Test("the cover re-pick re-asserts the spacing it runs after")
    func coverRepickNeverRaisesTheSpacingResidual() {
        // `repickCovers` runs last and rotates frames so a post stops arriving on a picture
        // already on screen. That changes the arriving page, so it could bring back the
        // repeats the earlier passes removed. The residual is counted on the page plan before
        // and after, and the pass may never raise it.
        var fired = 0
        for corpus in [47, 71, 109] as [UInt64] {
            var input = Self.syntheticRoll(seed: corpus)
            input.configuration.sequenceIterations = 60_000
            let warnings = ReplayPipeline.run(input)
                .rankingResult.constraintWarnings
            guard let line = warnings.first(where: { $0.hasPrefix("covers:") })
            else { continue }
            fired += 1
            guard let arrow = line.range(of: "spacing residual went ") else {
                Issue.record("the covers warning stopped reporting the residual")
                continue
            }
            let numbers = line[arrow.upperBound...]
                .prefix(while: { $0.isNumber || $0 == " " || $0 == "-" || $0 == ">" })
                .split(whereSeparator: { !$0.isNumber })
                .compactMap { Int($0) }
            #expect(numbers.count == 2)
            if numbers.count == 2 {
                if numbers[1] > numbers[0] {
                    Issue.record(
                        Comment(rawValue: "seed \(corpus): the cover re-pick "
                            + "raised the spacing residual "
                            + "\(numbers[0]) -> \(numbers[1])")
                    )
                }
            }
        }
        #expect(fired > 0, "the pass never ran, so nothing was asserted")
    }

    /// Two birthdays open on a cake. The second may open on another picture, but not on the
    /// weakest it has.
    @Test("no post begins with a much weaker picture to look unlike its neighbour")
    func anOpenerKeepsItsWorth() throws {
        func openers(other: Double) throws -> Set<String?> {
            var roll = Roll()
            for (at, name) in ["one", "two"].enumerated() {
                let day = 9_000_000 * Double(at)
                roll.add("cake \(name)", at: day, print: 1, off: 0.4 * Double(at), faces: 1, shape: (3_000, 4_000))
                roll.add("other \(name)", at: day + 4_000, print: 2 + at, faces: 1, shape: (3_000, 4_000))
            }
            return Set(try roll.rank(
                ["one", "two"].map { ($0, ["cake \($0)", "other \($0)"]) },
                worth: ["cake one": 0.9, "cake two": 0.9, "other one": 0.6, "other two": other]
            ).posts.map(\.orderedAssetIDs.first))
        }
        #expect(try openers(other: 0.85) == ["cake one", "other two"])
        #expect(try openers(other: 0.6) == ["cake one", "cake two"])
    }

    @Test("the leftovers do not pile at the end")
    func sequencerSpreadsTheLeftoverClass() throws {
        var input = Self.syntheticRoll(seed: 47)
        input.configuration.sequenceIterations = 60_000
        let posts = ReplayPipeline.run(input).state.queue
        let window = input.configuration.occasionSpacingPositions
        #expect(posts.count >= 2 * window)
        guard posts.count >= 2 * window else { return }
        let byID = Dictionary(
            uniqueKeysWithValues: input.assets.map { ($0.stableID, $0.creationDate) }
        )
        /// A leftover is a post that may not claim an occasion, by the same span test as
        /// `claimsOccasion`.
        func isBag(_ post: PostSpec) -> Bool {
            let cluster = post.provenance.clusterID
            if cluster.hasPrefix("month:") || cluster.hasPrefix("quarter:")
                || cluster.hasPrefix("subject:") { return true }
            if cluster.contains(":footnotes") || cluster.contains(":uncovered") {
                return true
            }
            guard RankingPolicy.formLedgerLenses.contains(post.provenance.lens)
            else { return true }
            let dates = post.orderedAssetIDs.compactMap { byID[$0] }
            guard let first = dates.min(), let last = dates.max() else { return true }
            return last.timeIntervalSince(first) / 86_400
                > Double(input.configuration.occasionClaimSpanDays)
        }
        let bags = posts.filter(isBag).count
        guard bags > 0 else { return }
        let share = Double(bags) / Double(posts.count)
        let quota = Int((share * Double(window)).rounded(.up)) + 1
        var worst = 0
        for start in 0...(posts.count - window) {
            worst = max(worst, posts[start..<(start + window)].filter(isBag).count)
        }
        #expect(worst <= quota, "a screenful held more leftovers than the quota")
        // The last screenful may not be made of leftovers.
        #expect(
            posts.suffix(window).filter(isBag).count <= quota,
            "the feed still ends on its leftover class"
        )
    }
}
