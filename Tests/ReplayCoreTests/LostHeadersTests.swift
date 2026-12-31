import Foundation
import Testing

@testable import ReplayCore

/// A missing camera header is evidence only where the reader's own pictures keep
/// theirs.
@Suite("Lost headers")
struct LostHeadersTests {

    private static let camera = (4032, 3024)
    private static let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func pictures(
        _ name: String, _ count: Int, size: (Int, Int) = camera, header: Bool? = true,
        place: Bool = false, media: MediaType = .photo, hints: Set<SourceHint> = [],
        since: Int = 0, screen: Bool = false
    ) -> [AssetRecord] {
        (0..<count).map {
            AssetRecord(
                stableID: "\(name)-\($0)",
                creationDate: Self.start.addingTimeInterval(Double(since + $0) * 86_400),
                coordinate: place ? Coordinate(latitude: 10, longitude: 10) : nil,
                mediaType: media, pixelWidth: size.0, pixelHeight: size.1,
                isScreenshot: screen, sourceHints: hints, hasCameraMetadata: header
            )
        }
    }

    /// The names of the groups whose missing header the pipeline still holds
    /// against them.
    private func accused(
        _ groups: [AssetRecord]..., asFound: Bool = false
    ) -> Set<String> {
        let assets = ReplayPipelineInput(
            assets: groups.flatMap { $0 }, signals: [:], musicTracks: []
        ).normalized().assets
        return Set(assets.filter {
            (asFound ? $0.asFound : $0).provenance.headerProvenAbsent
        }.map { String($0.stableID.prefix { $0 != "-" }) })
    }

    // MARK: - Pictures somebody picked for the app

    /// What is as tall as a screen is still a saved picture, whoever chose it. A screenshot
    /// among them says nothing about the others.
    @Test("Whoever taps a few pictures one by one has vouched for each", arguments: [
        (20, 0, true, ["card"]), (20, 0, false, ["card", "sent"]),
        (20, 1, true, ["card"]), (43, 1, true, ["card", "sent"]), (44, 0, true, ["card", "sent"]),
    ] as [(Int, Int, Bool, Set<String>)])
    func theyWereChosen(own: Int, screens: Int, areAll: Bool, accused left: Set<String>) {
        var input = ReplayPipelineInput(
            assets: pictures("own", own) + pictures("sent", 5, size: (1600, 1200), header: false)
                + pictures("card", 2, size: (1080, 1920), header: false)
                + pictures("screen", screens, size: (1179, 2556), header: false, screen: true),
            signals: [:], musicTracks: []
        )
        input.wereChosen = areAll
        #expect(Set(input.normalized().assets.filter(\.provenance.headerProvenAbsent)
            .map { String($0.stableID.prefix { $0 != "-" }) }).subtracting(["screen"]) == left)
    }

    /// Six days in a row with what was saved and a screenshot between them, and one picture of
    /// every day of the same.
    @Test("A finger drawn over whole rows with a screenshot in them vouches for nothing")
    func aRowIsNoChoice() {
        func accused(of picturesADay: Int, screens: Int) -> Int {
            var assets = pictures("own", 6) + pictures("sent", 6, size: (1600, 1200), header: false, since: 6)
            assets = assets.flatMap { asset in
                (0..<picturesADay).map {
                    var one = asset
                    one.stableID += "-\($0)"
                    one.creationDate += Double($0) * 600
                    return one
                }
            } + pictures("screen", screens, size: (1179, 2556), header: false, screen: true)
            var input = ReplayPipelineInput(assets: assets, signals: [:], musicTracks: [])
            input.wereChosen = true
            return input.normalized().assets.count {
                !$0.isScreenshot && $0.provenance.headerProvenAbsent
            }
        }
        #expect(accused(of: 3, screens: 1) == 18)
        #expect(accused(of: 1, screens: 1) == 0)
        // Without one there is nothing that says so.
        #expect(accused(of: 3, screens: 0) == 0)
    }

    @Test("What they chose and the feed has told stays when they open the whole library")
    func whatIsToldStays() throws {
        func feed(
            of assets: [AssetRecord], werePicked: Bool, after old: FeedState? = nil
        ) -> FeedState {
            var input = ReplayPipelineInput(
                assets: assets,
                signals: signals(assets, labels: [SceneLabel("outdoor", confidence: 0.9)]),
                musicTracks: [MusicTrack(
                    id: "t", filename: "t.m4a", moodTags: [], bpm: 100, energy: 0.5,
                    valence: 0.5, loopable: true, license: "CC0"
                )],
                feedState: old ?? FeedState()
            )
            input.wereChosen = werePicked
            input.retainedQueueIsLocked = old != nil
            input.retainedQueueIsFinished = old != nil
            return ReplayPipeline.run(input).state
        }
        func sent(in feed: FeedState) -> Set<String> {
            Set(feed.queue.flatMap(\.orderedAssetIDs).filter { $0.hasPrefix("sent") })
        }
        // A small camera, and the size of what was saved off a link (`PageSizes`).
        let few = pictures("own", 12, size: (1600, 1200))
            + pictures("sent", 3, size: (1200, 900), header: false, since: 20)
        let nobodyPicked = feed(of: few, werePicked: false)
        #expect(sent(in: nobodyPicked).isEmpty && nobodyPicked.vouchedAssetIDs == nil)
        let made = feed(of: few, werePicked: true)
        #expect(sent(in: made) == ["sent-0", "sent-1", "sent-2"])

        // Saved, read again, and carried onto what the reader changed meanwhile.
        var kept = FeedState().carryingPipelineResult(
            try JSONDecoder().decode(FeedState.self, from: JSONEncoder().encode(made))
        )
        let whole = few + pictures("own later", 100, size: (1600, 1200), since: 30)
        #expect(sent(in: feed(of: whole, werePicked: false, after: kept)) == sent(in: made))
        kept.vouchedAssetIDs = nil
        #expect(sent(in: feed(of: whole, werePicked: false, after: kept)).isEmpty)
    }

    // MARK: - A library that loses headers from its own pictures

    @Test("An unsigned picture as large as the signed ones is one of them")
    func theirOwnSize() {
        let signed = pictures("signed", 80)
        let lost = pictures("lost", 12, header: false)
        let saved = pictures("saved", 8, size: (1080, 1350), header: false)
        #expect(accused(signed, lost, saved) == ["saved"])
        #expect(
            accused(signed, lost, saved, asFound: true) == ["lost", "saved"],
            "the walls can still ask what was found"
        )
    }

    @Test("So is one that still names a place, unless it is as tall as a screen")
    func aPlaceIsTheirOwn() {
        let signed = pictures("signed", 80)
        let lost = pictures("lost", 12, size: (1600, 1200), header: false, place: true)
        let story = pictures("story", 8, size: (1242, 2208), header: false, place: true)
        #expect(accused(signed, lost, story) == ["story"])
    }

    @Test("The phone before this one lost its name, and its photographs are theirs")
    func thePhoneBeforeThisOne() {
        let android = (2448, 3264)
        let former = pictures("former", 60, size: android, header: false)
        let signed = pictures("signed", 60, since: 70)
        let sent = pictures("sent", 50, size: (1440, 1080), header: false)
        #expect(accused(signed, former, sent) == ["sent"])
        #expect(accused(signed, former, sent, asFound: true) == ["sent"])
        // A week of somebody else's camera is no phone of theirs, and what comes in
        // beside their own photographs all the time is what others send.
        let borrowed = pictures("borrowed", 7, size: android, header: false)
        #expect(accused(signed, borrowed) == ["borrowed"])
        let large = pictures("large", 40, size: android, header: false, since: 80)
        #expect(accused(signed, large) == ["large"])
        // Drawings are as large as the tablet's screen.
        let tablet = (2048, 2732)
        let drawn = pictures("drawn", 60, size: tablet, header: false)
        let screens = pictures("screen", 3, size: tablet, header: nil, screen: true)
        #expect(accused(signed, drawn, screens) == ["drawn"])
    }

    @Test("Where headers are kept, the few without one stay accused")
    func headersAreKept() {
        let signed = pictures("signed", 80)
        let lost = pictures("lost", 2, header: false)
        let saved = pictures("saved", 30, size: (1080, 1350), header: false)
        #expect(accused(signed, lost, saved) == ["lost", "saved"])
    }

    @Test("A messenger that saves every picture loses nobody's headers")
    func aFullMessenger() {
        let signed = pictures("signed", 60)
        let saved = pictures("saved", 200, size: (1200, 1600), header: false)
        #expect(accused(signed, saved) == ["saved"])
    }

    @Test("Two signed pictures of one size are not what the cameras make")
    func aRareSizeProvesNothing() {
        let signed = pictures("signed", 80)
        let odd = pictures("odd", 2, size: (1080, 1350))
        let saved = pictures("saved", 20, size: (1080, 1350), header: false)
        #expect(accused(signed, odd, saved) == ["saved"])
    }

    @Test("What says itself that it was saved is never one of theirs")
    func statedStaysStated() {
        let saved = pictures("saved", 20, header: false, hints: [.savedFromWeb])
        let stamped = ReplayPipelineInput(
            assets: pictures("signed", 80) + pictures("lost", 12, header: false) + saved,
            signals: [:], musicTracks: []
        ).normalized().assets.filter { $0.stableID.hasPrefix("saved") }
        #expect(stamped.allSatisfy { $0 == $0.asFound && $0.provenance.statesAcquisition })
    }

    // MARK: - A library without a camera

    @Test("Where next to nothing is signed, nobody asks for a signature")
    func nothingIsSigned() {
        let scans = pictures("scan", 100, size: (1800, 1200), header: false)
        let screens = pictures("screen", 5, size: (1170, 2532), header: false)
        #expect(accused(scans, screens) == ["screen"])
        #expect(accused(scans, screens, asFound: true) == ["screen"])
    }

    @Test("One signed picture in five is a camera")
    func someAreSigned() {
        let signed = pictures("signed", 25)
        let others = pictures("other", 100, size: (1800, 1200), header: false)
        #expect(accused(signed, others) == ["other"])
    }

    @Test("What nobody has opened may well be signed")
    func unopened() {
        guard !RuleSwitches.isDisabled("foreign.unopenedAreOwn") else { return }
        // The originals lie in iCloud, and only the small ones that were sent get opened.
        let sent = pictures("sent", 100, size: (1280, 960), header: false)
        for own in [
            pictures("own", 30, header: nil),
            pictures("own", 30, size: (1200, 1600), header: nil, place: true),
        ] {
            #expect(accused(sent, own) == ["sent"])
        }
        // What is small and knows no place could be anybody's.
        #expect(accused(sent, pictures("small", 30, size: (1200, 1600), header: nil)) == [])
    }

    @Test("A Live Photo that was opened and names no camera is not signed")
    func anOpenedLivePhoto() {
        let lost = pictures("lost", 60, header: false, media: .livePhoto)
        for others in [[], pictures("signed", 80), pictures("signed", 80, since: 70)] {
            let after = ReplayPipelineInput(assets: lost + others, signals: [:], musicTracks: [])
                .normalized().assets.filter { $0.mediaType == .livePhoto }
            #expect(after.allSatisfy { !$0.provenance.headerProvenAbsent })
            #expect(!after.contains { $0.provenance.headerAttested })
        }
    }

    @Test("A handful of pictures is no library")
    func tooFewToSay() {
        let saved = pictures("saved", 10, size: (1800, 1200), header: false)
        #expect(accused(saved) == ["saved"])
    }

    // MARK: - What it changes

    /// A probe that reads nothing but the header, on both sides of the lone bar.
    private func headerProbe() -> TuningConfiguration {
        var configuration = TuningConfiguration.default
        var weights = [Double](repeating: 0, count: 128 + 11)
        weights[weights.count - 1] = -3
        configuration.junkProbe = JunkProbe(weights: weights, bias: 0.3)
        return configuration
    }

    private func signals(
        _ assets: [AssetRecord], labels: [SceneLabel]
    ) -> [String: VisionSignals] {
        Dictionary(uniqueKeysWithValues: assets.enumerated().map { place, asset in
            var vector = [Double](repeating: 0, count: 128)
            vector[place] = 1
            return (asset.stableID, VisionSignals(
                assetID: asset.stableID, aestheticScore: 0.7 + 0.002 * Double(place),
                sceneLabels: labels, featureVector: vector
            ))
        })
    }

    @Test("It can stand alone, and a saved picture beside it cannot")
    func theLoneCard() {
        let input = ReplayPipelineInput(
            assets: pictures("signed", 80) + pictures("lost", 12, header: false)
                + pictures("saved", 8, size: (3000, 2400), header: false),
            signals: [:], musicTracks: []
        ).normalized()
        let context = PostGenerationContext(
            assets: input.assets,
            signals: signals(input.assets, labels: [SceneLabel("outdoor", confidence: 0.9)]),
            configuration: headerProbe()
        )
        let alone = PostCandidateGenerator.filteredForLonePost(
            input.assets, context: context
        ).map(\.stableID)
        #expect(alone.contains("lost-0"))
        #expect(!alone.contains("saved-0"))
    }

    /// Six cats make a collection here, five do not.
    @Test("It takes no place in a collection of a pet, and a signed one does")
    func thePetCollection() {
        func isCollected(sixth header: Bool) -> Bool {
            let assets = ReplayPipelineInput(
                assets: pictures("signed", 80) + pictures("lost", 12, header: false)
                    + pictures("cat", 5) + pictures("another", 1, header: header),
                signals: [:], musicTracks: []
            ).normalized().assets
            let cats = assets.filter {
                $0.stableID.hasPrefix("cat") || $0.stableID.hasPrefix("another")
            }
            var configuration = TuningConfiguration.default
            configuration.recurringSubjectMinimumFrames = 6
            let context = PostGenerationContext(
                assets: cats,
                signals: signals(cats, labels: [SceneLabel("cat", confidence: 0.9)]),
                configuration: configuration
            )
            let alone = cats.map { cat in
                PostCandidate(
                    id: cat.stableID, clusterID: "hero:\(cat.stableID)", lens: .day,
                    archetype: .heroShot, orderedAssetIDs: [cat.stableID], cropHints: [:],
                    captionInputs: CaptionInputs(
                        startDate: cat.creationDate, endDate: cat.creationDate,
                        season: .autumn, assetCount: 1
                    ),
                    musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
                    cohesionScore: 0.8, noveltySeed: 1
                )
            }
            return PostCandidateGenerator.collectRecurringSubjects(
                alone, context: context
            ).contains { $0.clusterID.hasPrefix("subject:") }
        }
        #expect(isCollected(sixth: true))
        #expect(!isCollected(sixth: false))
    }
}
