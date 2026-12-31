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

    private func words(
        _ built: [(AssetRecord, VisionSignals)], context: PostGenerationContext? = nil
    ) -> [String] {
        let cluster = ClusterCandidate(
            id: "day:2026-03-07", assetIDs: built.map(\.0.stableID), lens: .day,
            confidence: 0.9, features: ClusterFeatures(), cohesionScore: 0.8
        )
        return PostCandidateGenerator.generate(
            cluster: cluster, context: context ?? Self.context(built)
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

    @Test("Whoever has little but scans reads the same words")
    func aPhoneFullOfPrints() {
        // Next to nothing is signed there, so no missing header counts (`LostHeaders`).
        var built = Self.box(occasions: 5)
        let input = ReplayPipelineInput(
            assets: built.map(\.0), signals: Self.signals(built),
            deviceTimeZone: Self.chicago, musicTracks: []
        ).normalized()
        for index in built.indices { built[index].0 = input.assets[index] }
        #expect(built.allSatisfy { !$0.0.provenance.headerProvenAbsent })
        // `VisitOrder` has the records as they were read, and asks the same sittings.
        let sittings = SavingSession.all(in: input.assets)
        #expect(sittings.count == 1)
        #expect(SavingSession.all(in: Self.box(occasions: 5).map(\.0)) == sittings)
        let said = words(built)
        #expect(!said.isEmpty)
        #expect(Set(said) == ["Saved in March 2026"])
        // Nobody has looked yet: nothing is known of any of them.
        for index in built.indices {
            built[index].0.hasCameraMetadata = nil
            built[index].0.cameraHeaderLikelihood = nil
        }
        #expect(Set(words(built)) == ["March 7, 2026"])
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

    @Test("Every occasion of the box reaches the feed as a post of its own")
    func theFeedTellsTheWholeBox() throws {
        let song = MusicTrack(
            id: "song", filename: "song.m4a", moodTags: ["warm"], bpm: 105, energy: 0.6,
            valence: 0.6, loopable: true, license: "generated"
        )
        func tellings(signed: Bool, tellings: Int) throws -> [Set<String>] {
            let built = Self.box(occasions: 5, signed: signed)
            var configuration = TuningConfiguration.default
            // So that a day of the camera has as many tellings to choose from.
            configuration.occasionDayDisjointTellings = tellings
            let cluster = ClusterCandidate(
                id: "day:2026-03-07", assetIDs: built.map(\.0.stableID), lens: .day,
                confidence: 0.9, features: ClusterFeatures(), cohesionScore: 0.8
            )
            let candidates = PostCandidateGenerator.generate(
                cluster: cluster,
                context: PostGenerationContext(
                    assets: built.map(\.0), signals: Self.signals(built),
                    deviceTimeZone: Self.chicago, configuration: configuration
                )
            )
            return FeedRanker.rank(
                try PostMaterializer.prepare(candidates: candidates, tracks: [song]),
                context: RankingContext(
                    assets: built.map(\.0), signals: Self.signals(built), clusters: [cluster],
                    referenceDate: Self.afternoon.addingTimeInterval(90 * 86_400),
                    deviceTimeZone: Self.chicago, configuration: .default
                )
            ).posts.map { Set($0.orderedAssetIDs.map { String($0.prefix(7)) }) }
        }
        let told = try tellings(signed: false, tellings: 3)
        #expect(told.count == 5)
        #expect(told.allSatisfy { $0.count == 1 })
        // A day in front of a camera is no box. What belongs together of it is one post.
        let day = try tellings(signed: true, tellings: 5)
        #expect(day.count < 3 && day.reduce(Set()) { $0.union($1) }.count > 2, "\(day)")
    }

    // MARK: - What else happened that day

    /// The feed of a library with the box, a phone that signs its pictures, and these.
    private func feed(
        with others: [(AssetRecord, VisionSignals)], unread: Set<Int> = []
    ) -> ReplayPipelineOutput {
        var built = Self.box(occasions: 5) + others
        for index in unread { built[index].0.hasCameraMetadata = nil }
        // One face in one place, picture after picture, would be somebody before a mirror.
        let company = built[12].1.faceRects
        for index in built.indices {
            built[index].1.faceRects = company
            built[index].1.sceneLabels.append(
                SceneLabel(String(built[index].0.stableID.prefix(7)), confidence: 0.9)
            )
        }
        for month in 1...6 {
            built += pictures(
                2, "own\(month)", at: Double(-month) * 30 * 24 * 60, showing: 8 + month
            )
        }
        return ReplayPipeline.run(ReplayPipelineInput(
            assets: built.map(\.0), signals: Self.signals(built),
            referenceDate: Self.afternoon.addingTimeInterval(90 * 86_400),
            deviceTimeZone: Self.chicago,
            musicTracks: [MusicTrack(
                id: "song", filename: "song.m4a", moodTags: ["warm"], bpm: 105, energy: 0.6,
                valence: 0.6, loopable: true, license: "generated"
            )]
        ))
    }

    /// Photographs from the phone, two minutes apart, so many minutes after the scanning began.
    private func pictures(
        _ count: Int, _ name: String, at minute: Double, showing look: Int = 6
    ) -> [(AssetRecord, VisionSignals)] {
        Self.box(occasions: 1, each: count, long: 4_032, signed: true).enumerated()
            .map { index, built in
                var (asset, signal) = built
                asset.stableID = "\(name)-\(String(format: "%02d", index))"
                asset.creationDate =
                    Self.afternoon.addingTimeInterval((minute + Double(index) * 2) * 60)
                signal.assetID = asset.stableID
                signal.featureVector = (0..<64).map {
                    $0 == look ? 2 : $0 == 20 + index * 7 % 40 ? 0.8 : 0
                }
                return (asset, signal)
            }
    }

    @Test("A dinner on the day of the scanning costs no old occasion, and keeps its own day")
    func theDinnerOfThatDay() throws {
        /// What a post shows: the envelopes, or what the phone took.
        func shown(_ post: PostSpec) -> Set<String> {
            Set(post.orderedAssetIDs.map {
                String($0.prefix($0.hasPrefix("print") ? 7 : 6))
            })
        }
        func words(_ post: PostSpec) throws -> String? {
            TimePlaceCaption.display(
                inputs: try #require(post.captionInputs), locale: Locale(identifier: "en_US")
            ).date
        }
        let envelopes = Set((0..<5).map { "print-\($0)" })
        #expect(Set(feed(with: []).state.queue.flatMap(shown)).isSuperset(of: envelopes))
        // Before the scanning, in the middle of it, and an hour after it.
        for (start, count) in [(-90.0, 16), (40, 1), (40, 16), (170, 5)] {
            let queue = feed(with: pictures(count, "dinner", at: start)).state.queue
            #expect(Set(queue.flatMap(shown)).isSuperset(of: envelopes), "\(start) \(count)")
            for post in queue {
                let shown = shown(post)
                #expect(shown.isSubset(of: envelopes) || shown.isDisjoint(with: envelopes))
                if shown.isSubset(of: envelopes) {
                    #expect(shown.count == 1)
                    #expect(try words(post) == "Saved in March 2026")
                } else if shown.contains("dinner") {
                    #expect(try words(post) == "March 7, 2026")
                }
            }
            if count > 2 { #expect(queue.contains { shown($0).contains("dinner") }) }
        }
    }

    @Test("A box of prints has the same name whatever else its day holds")
    func theNameOfTheBox() {
        func names(_ output: ReplayPipelineOutput) -> Set<String> {
            Set(output.events.filter { $0.assetIDs.contains { $0.hasPrefix("print") } }.map(\.id))
        }
        let alone = names(feed(with: []))
        #expect(!alone.isEmpty)
        #expect(names(feed(with: pictures(16, "dinner", at: 40))) == alone)
        #expect(names(feed(with: pictures(1, "coffee", at: 88))) == alone)
    }

    // MARK: - Originals in iCloud

    /// The prints of a box in the order in which their files are opened.
    private func order(_ draw: UInt64) -> [Int] {
        var state = draw
        return (0..<60).map { index in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (state >> 33, index)
        }.sorted { $0 < $1 }.map(\.1)
    }

    /// The envelopes in each post of prints, with its words.
    private func told(_ output: ReplayPipelineOutput) throws -> [(Set<String>, String?)] {
        try output.state.queue.compactMap { post in
            let envelopes = post.orderedAssetIDs.filter { $0.hasPrefix("print") }
                .map { String($0.prefix(7)) }
            guard !envelopes.isEmpty else { return nil }
            return (Set(envelopes), TimePlaceCaption.display(
                inputs: try #require(post.captionInputs), locale: Locale(identifier: "en_US")
            ).date)
        }
    }

    @Test("With half of the box unopened every envelope is one post, under one heading",
          arguments: [1, 2, 3] as [UInt64])
    func halfOfTheBoxIsUnread(draw: UInt64) throws {
        let whole = try told(feed(with: []))
        let half = try told(feed(with: [], unread: Set(order(draw).prefix(30))))
        #expect(half.map(\.0) == whole.map(\.0))
        #expect(half.allSatisfy { $0.0.count == 1 && $0.1 == "Saved in March 2026" })
    }

    @Test("A box whose files are opened a few at a time is never told in two halves")
    func theBoxIsReadLittleByLittle() throws {
        let order = order(4)
        var before: [(Set<String>, String?)] = []
        for opened in stride(from: 0, through: 60, by: 6) {
            let told = try told(feed(with: [], unread: Set(order.dropFirst(opened))))
            if opened == 0 { before = told }
            // One occasion as it always was, or the box it is, and nothing between.
            let words = Set(told.compactMap(\.1))
            #expect(words.count == 1, "\(opened): \(words)")
            #expect(told.count >= before.count, "\(opened)")
            #expect(
                told.map(\.0.count).max() ?? 0 <= before.map(\.0.count).max() ?? 0, "\(opened)"
            )
            if opened >= 30 { #expect(words == ["Saved in March 2026"]) }
        }
    }

    // MARK: - A small box

    @Test("Forty prints of six by four inches lose no occasion beside a phone's own pictures")
    func aSmallBox() throws {
        func told(opened: Set<Int>) throws -> [(Set<String>, String?)] {
            var built = Self.box(occasions: 4, each: 10, long: 1_800)
            for index in built.indices {
                built[index].0.pixelHeight = 1_200
                built[index].0.hasCameraMetadata = opened.contains(index) ? false : nil
                built[index].1.faceRects = built[10].1.faceRects.dropLast()
                built[index].1.sceneLabels.append(
                    SceneLabel(String(built[index].0.stableID.prefix(7)), confidence: 0.9)
                )
            }
            built[21].1.featureVector[7] = 0.1
            for week in 1...60 {
                built += pictures(
                    2, "own\(week)", at: Double(-week) * 7 * 24 * 60, showing: 8 + week % 12
                )
            }
            var configuration = TuningConfiguration.default
            let scalars = JunkProbe.assetScalars(asset: built[0].0, signal: built[0].1).count
            // A faded print is worth a little less than what the phone takes.
            configuration.worthinessProbe = JunkProbe(
                weights: (0..<64 + scalars).map { $0 < 4 ? -0.25 : 0 }, bias: 1
            )
            // One faded print looks like clutter, but only for want of a camera's name.
            configuration.junkProbe = JunkProbe(
                weights: (0..<63 + scalars).map { $0 == 7 ? 26 : 0 } + [-4], bias: -1
            )
            return try self.told(ReplayPipeline.run(ReplayPipelineInput(
                assets: built.map(\.0), signals: Self.signals(built),
                referenceDate: Self.afternoon.addingTimeInterval(90 * 86_400),
                deviceTimeZone: Self.chicago,
                musicTracks: [MusicTrack(
                    id: "song", filename: "song.m4a", moodTags: ["warm"], bpm: 105, energy: 0.6,
                    valence: 0.6, loopable: true, license: "generated"
                )],
                configuration: configuration
            )))
        }
        for opened in [Set(0..<40), Set(stride(from: 0, to: 40, by: 3))] {
            let told = try told(opened: opened)
            #expect(Set(told.flatMap(\.0)) == Set((0..<4).map { "print-\($0)" }))
            #expect(Set(told.map(\.1)) == ["Saved in March 2026"])
        }
    }
}
