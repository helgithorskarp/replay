import Foundation
import Testing

@testable import ReplayCore

/// The scan does not read words, so these walk the path that keeps paperwork
/// out all the same: scan without words, read what is about to be shown,
/// rebuild, and only then let a reader near it. Everything here is invented.
@Suite("Read before shown")
struct ReadBeforeShowTests {
    /// The check strip of a specimen document from the published standard.
    private static let strip = "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<"

    private static func post(_ id: String, _ assetIDs: [String]) -> PostSpec {
        PostSpec(
            id: id, archetype: .montage, orderedAssetIDs: assetIDs, cropRects: [:],
            headline: id, subhead: id, trackID: "t", seed: 1,
            provenance: PostProvenance(
                lens: .day, clusterID: "cluster-\(id)", candidateID: "candidate-\(id)"
            ),
            cohesionScore: 1
        )
    }

    private static func read(_ id: String, lines: [String] = []) -> VisionSignals {
        VisionSignals(
            assetID: id, aestheticScore: 0.7,
            recognizedText: lines.map { RecognizedTextLine(text: $0, confidence: 1) },
            textReadLongestSide: 2_048
        )
    }

    @Test("a photograph nobody has read is not cleared")
    func unreadIsNotCleared() {
        #expect(!ReadBeforeShow.isCleared(nil))
        #expect(!ReadBeforeShow.isCleared(VisionSignals(assetID: "a", aestheticScore: 1)))
        #expect(ReadBeforeShow.isCleared(Self.read("a")))
        #expect(ReadBeforeShow.isCleared(Self.read("a", lines: ["OPEN ALL DAY"])))
        #expect(!ReadBeforeShow.isCleared(Self.read("a", lines: [Self.strip])))
    }

    @Test("a photograph looked at again keeps what was read in it")
    func lookedAtAgain() {
        let again = VisionSignals(assetID: "a", aestheticScore: 0.9)
        let kept = ReadBeforeShow.keepingWords(
            of: Self.read("a", lines: ["OPEN ALL DAY"]), in: again
        )
        #expect(ReadBeforeShow.isCleared(kept))
        #expect(kept.aestheticScore == 0.9)
        #expect(kept.recognizedText?.map(\.text) == ["OPEN ALL DAY"])
        let papers = Self.read("a", lines: [Self.strip])
        #expect(!ReadBeforeShow.isCleared(ReadBeforeShow.keepingWords(of: papers, in: again)))
        #expect(!ReadBeforeShow.isCleared(ReadBeforeShow.keepingWords(of: nil, in: again)))
    }

    /// Nor is it measured a second time, whether it was read or not.
    @Test func aPhotographLookedAtAgainKeepsItsMeasurements() {
        let framing = PhotoFraming(faces: [NormalizedRect(x: 0.4, y: 0.2, width: 0.2, height: 0.2)])
        var before = VisionSignals(assetID: "a", aestheticScore: 0.5)
        before.framing = framing
        let again = VisionSignals(assetID: "a", aestheticScore: 0.6)
        #expect(ReadBeforeShow.keepingWords(of: before, in: again).framing == framing)
        #expect(ReadBeforeShow.keepingWords(of: again, in: before).framing == framing)
    }

    @Test("a clip of which one moment was looked at is not shown before the rest of it")
    func aGlanceIsNotEnough() throws {
        var glance = Self.read("a")
        glance.isGlance = true
        #expect(!ReadBeforeShow.isCleared(glance))
        #expect(ReadBeforeShow.unread(
            in: [Self.post("one", ["a", "b"])], through: 1,
            signals: ["a": glance, "b": Self.read("b")]
        ) == ["a"])
        // It is still a glance after the app was closed on it, and older files
        // know of none.
        let saved = try JSONDecoder().decode(
            VisionSignals.self, from: JSONEncoder().encode(glance)
        )
        #expect(saved.isGlance == true)
        let whole = ReadBeforeShow.keepingWords(
            of: glance, in: VisionSignals(assetID: "a", aestheticScore: 0.7)
        )
        #expect(whole.isGlance == nil)
        #expect(ReadBeforeShow.isCleared(whole))
    }

    @Test("a clip that is worse than its first glance is arranged again")
    func theWholeCastsDoubt() {
        func clip(_ score: Double, screens: Int = 0, utility: Bool = false) -> VisionSignals {
            VisionSignals(
                assetID: "a", aestheticScore: score, isUtility: utility,
                videoFrames: (0..<4).map { index in
                    VideoFrameSignal(
                        time: Double(index), aestheticScore: score, isUtility: false,
                        sceneLabels: index < screens
                            ? [SceneLabel("screenshot", confidence: 0.9)] : []
                    )
                }
            )
        }
        let glance = VisionSignals(assetID: "a", aestheticScore: 0.6)
        #expect(!ReadBeforeShow.castsDoubt(clip(0.7), after: glance))
        #expect(!ReadBeforeShow.castsDoubt(clip(0.5, screens: 1), after: glance))
        #expect(ReadBeforeShow.castsDoubt(clip(0.7, screens: 4), after: glance))
        #expect(ReadBeforeShow.castsDoubt(clip(0.7, utility: true), after: glance))
        #expect(ReadBeforeShow.castsDoubt(clip(0.3), after: glance))
    }

    @Test("what was said of a picture goes with its post from one feed into the other")
    func whatWasSaidGoesWithThePost() {
        // Two are heard while the next feed is arranged, and the walls are asked about them where
        // somebody is about to meet them.
        var doubts = PicturesInDoubt()
        doubts.arrangementBegins()
        for id in ["friends", "paper", "later"] { doubts.doubt(id) }
        doubts.settle(["friends", "paper"], refused: ["paper"])
        doubts.takeOver(["friends", "paper"], intoLatest: true)
        #expect(!doubts.holdsBack("friends", inLatest: true))
        #expect(doubts.holdsBack("paper", inLatest: true) && !doubts.isOpen("paper", inLatest: true))
        #expect(doubts.isOpen("later", inLatest: true))

        // No feed is up, and the earth tells of one that was arranged knowing two of these.
        doubts = PicturesInDoubt()
        for id in ["friends", "refused"] { doubts.doubt(id) }
        doubts.arrangementBegins()
        doubts.doubt("late")
        doubts.takeOver(["friends", "late"], intoLatest: false)
        #expect(!doubts.holdsBack("friends"))
        #expect(doubts.open == ["refused", "late"])
    }

    @Test("a picture in doubt is held back until the feed that is up was made knowing it")
    func aDoubtIsSettledByTheFeedThatIsUp() {
        var glance = VisionSignals(assetID: "a", aestheticScore: 0.6)
        let dull = VisionSignals(assetID: "a", aestheticScore: 0.2)
        var doubts = PicturesInDoubt()
        let said1 = doubts.learn(dull, after: glance)
        #expect(!said1)
        let said2 = doubts.learn(dull, after: nil)
        #expect(!said2)
        glance.isGlance = true
        let said3 = doubts.learn(VisionSignals(assetID: "a", aestheticScore: 0.7), after: glance)
        #expect(!said3)
        #expect(!doubts.holdsBack("a"))
        let said4 = doubts.learn(dull, after: glance)
        #expect(said4)
        #expect(doubts.holdsBack("a"))

        // The new arrangement knows. The feed that is up does not, and stays up
        // when this one is thrown away.
        doubts.arrangementBegins()
        #expect(!doubts.holdsBack("a", inLatest: true))
        #expect(doubts.holdsBack("a"))
        doubts.arrangementBegins()
        // One that comes to light meanwhile is news to both.
        var late = glance
        late.assetID = "b"
        let said5 = doubts.learn(VisionSignals(assetID: "b", aestheticScore: 0.2), after: late)
        #expect(said5)
        #expect(doubts.holdsBack("b", inLatest: true))
        doubts.arrangementIsUp()
        #expect(!doubts.holdsBack("a"))
        #expect(doubts.holdsBack("b"))
        #expect(!doubts.isEmpty)
        doubts.arrangementBegins()
        doubts.arrangementIsUp()
        #expect(doubts.isEmpty)

        // A photograph is not looked at twice. Its file says something later.
        doubts.doubt("c")
        #expect(doubts.holdsBack("c") && doubts.holdsBack("c", inLatest: true))
        doubts.arrangementBegins()
        #expect(doubts.holdsBack("c") && !doubts.holdsBack("c", inLatest: true))

        // The walls are asked about a photograph. One they welcome is shown, and one they
        // refuse waits for an arrangement, as a clip does, with whatever makes no post without it.
        doubts.doubt("d")
        #expect(doubts.isOpen("c") && !doubts.isOpen("c", inLatest: true))
        #expect(doubts.isOpen("d") && doubts.isOpen("d", inLatest: true))
        doubts.settle(["c", "d"], refused: ["d", "e"])
        #expect(doubts.open.isEmpty && !doubts.holdsBack("c") && doubts.holdsBack("e"))
        #expect(doubts.holdsBack("d") && doubts.holdsBack("d", inLatest: true))
        // That was said of the posts of the feed that is up. The one that is being made has others,
        // and what came to light meanwhile is asked about those again.
        #expect(doubts.open(inLatest: true) == ["d"] && !doubts.holdsBack("e", inLatest: true))
        var made = doubts
        made.settle(["d"], refused: ["g"], inLatest: true)
        #expect(made.holdsBack("d") && !made.holdsBack("d", inLatest: true))
        made.arrangementIsUp()
        #expect(made.unsettled == ["g"])
        // The app can be ended before the next one. Then the walls are asked again.
        doubts.doubt("f")
        #expect(doubts.unsettled == ["d", "e", "f"])
        #expect(PicturesInDoubt(open: doubts.unsettled).isOpen("d"))
        doubts.arrangementBegins()
        doubts.arrangementIsUp()
        #expect(doubts.isEmpty)
    }

    @Test("the reader reaches no further than the first unread photograph")
    func depthStopsAtTheFirstUnread() {
        let queue = [
            Self.post("one", ["a", "b"]), Self.post("two", ["c"]),
            Self.post("three", ["d", "e"]), Self.post("four", ["f"])
        ]
        var signals = Dictionary(uniqueKeysWithValues:
            ["a", "b", "c", "d", "f"].map { ($0, Self.read($0)) })
        #expect(ReadBeforeShow.clearedDepth(of: queue, signals: signals) == 2)
        #expect(ReadBeforeShow.unread(in: queue, through: 4, signals: signals) == ["e"])
        #expect(ReadBeforeShow.unread(in: queue, through: 2, signals: signals).isEmpty)
        signals["e"] = Self.read("e")
        #expect(ReadBeforeShow.clearedDepth(of: queue, signals: signals) == 4)
        signals["c"] = Self.read("c", lines: [Self.strip])
        #expect(ReadBeforeShow.clearedDepth(of: queue, signals: signals) == 1)
    }

    /// The whole path. A sharp, well lit portrait page that no label and no
    /// aesthetic score objects to makes it into a post, because nothing in the
    /// scan has read it. The read before the reveal finds the strip, the post
    /// is not published, and the rebuild leaves the photograph out for good.
    @Test("an identity document without scan-time words is refused before the reveal")
    func photographedDocumentIsRefused() throws {
        let (assets, scanned) = InventedRoll.days(12, framesPerDay: 4)
        let papers = "roll-3-1"
        var signals = scanned
        signals[papers]?.sceneLabels = [
            SceneLabel("people", confidence: 0.8), SceneLabel("adult", confidence: 0.8)
        ]
        signals[papers]?.faceRects = [
            NormalizedRect(x: 0.2, y: 0.3, width: 0.13, height: 0.2)
        ]
        let input = InventedRoll.input(assets: assets, signals: signals)
        let first = ReplayPipeline.run(input).state.queue
        let depth = first.count
        // Nothing in the scan objected: this is the case the read exists for.
        try #require(first.contains { $0.orderedAssetIDs.contains(papers) })
        // And nothing at all is published while nobody has read a word.
        #expect(ReadBeforeShow.clearedDepth(of: first, signals: signals) == 0)

        let toRead = ReadBeforeShow.unread(in: first, through: depth, signals: signals)
        #expect(toRead.contains(papers))
        for id in toRead {
            signals[id]?.recognizedText = id == papers
                ? [RecognizedTextLine(text: Self.strip, confidence: 1)] : []
            signals[id]?.textReadLongestSide = 2_048
        }
        let reachable = first.prefix(
            ReadBeforeShow.clearedDepth(of: first, signals: signals)
        )
        #expect(!reachable.contains { $0.orderedAssetIDs.contains(papers) })

        var again = input
        again.signals = signals
        let second = ReplayPipeline.run(again).state.queue
        #expect(!second.isEmpty)
        #expect(!second.contains { $0.orderedAssetIDs.contains(papers) })
    }
}
