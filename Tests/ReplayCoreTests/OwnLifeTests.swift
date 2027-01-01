import Foundation
import Testing

@testable import ReplayCore

/// Pictures that came from a screen leave the feed, and photographs from a
/// friend stay.
@Suite("Only their own life")
struct OwnLifeTests {

    private struct Frame {
        var id: String
        var day = 0.0
        var worth = 0.5
        var axis = 0
        var size = (3024, 4032)
        var header: Bool? = true
        /// Whether `LostHeaders` let it off the missing header.
        var excused = false
        var place = false
        var loved = false
        var junk = 0.0
        var faces = 0
        var labels: [SceneLabel] = []
        var clip = false
        var words = ""
    }

    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// Runs the pass over some posts, in a library of 120 photographs its own
    /// camera took and twelve good posts made of them.
    private func kept(
        _ posts: [(cluster: String, frames: [Frame])], library: Int = 120,
        beside others: [Frame] = [], missingName: Double = 0
    ) -> [[String]?] {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        var worth: [String: Double] = [:]
        func add(_ f: Frame) {
            var asset = AssetRecord(
                stableID: f.id, creationDate: start.addingTimeInterval(f.day * 86_400),
                coordinate: f.place ? Coordinate(latitude: 10, longitude: 10) : nil,
                mediaType: f.clip ? .video : .photo, pixelWidth: f.size.0, pixelHeight: f.size.1,
                isFavorite: f.loved, hasCameraMetadata: f.header
            )
            if f.excused { asset.cameraHeaderLikelihood = JunkProbe.headerWithheldValue }
            assets.append(asset)
            var vector = [Double](repeating: 0, count: 64)
            vector[f.axis % 32] = 1
            // The last number is all the probe below reads.
            vector[63] = f.junk
            signals[f.id] = VisionSignals(
                assetID: f.id, aestheticScore: 0.6,
                faceRects: (0..<f.faces).map {
                    NormalizedRect(x: 0.1 + 0.2 * Double($0), y: 0.3, width: 0.15, height: 0.15)
                },
                sceneLabels: f.labels, featureVector: vector
            )
            if !f.words.isEmpty {
                signals[f.id]?.recognizedText = [
                    RecognizedTextLine(text: f.words, confidence: 1)
                ]
            }
            worth[f.id] = f.worth
        }
        posts.flatMap(\.frames).forEach(add)
        others.forEach(add)
        for k in 0..<library {
            add(Frame(id: "own-\(k)", day: 100 + Double(k), worth: 0.8, axis: k))
        }
        var prepared = posts.enumerated().map {
            post("p\($0.offset)", $0.element.frames.map(\.id), cluster: $0.element.cluster)
        }
        for k in 0..<12 { prepared.append(post("own\(k)", ["own-\(k * 2)", "own-\(k * 2 + 1)"])) }

        var configuration = TuningConfiguration.default
        var weights = [Double](repeating: 0, count: 64 + 11)
        weights[63] = 10
        // Unless a test wants to know what the missing name of a camera costs.
        weights[74] = -missingName
        configuration.junkProbe = JunkProbe(weights: weights, bias: -5)
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        let context = RankingContext(
            assets: assets, signals: signals, clusters: [],
            referenceDate: start.addingTimeInterval(86_400 * 400),
            deviceTimeZone: .gmt, configuration: configuration, worthByID: worth
        )
        var selected = Array(prepared.indices)
        var descriptors = prepared.map {
            FeedRanker.storyDescriptor(
                assetIDs: $0.spec.orderedAssetIDs, lens: .day,
                assetsByID: byID, signals: signals
            )
        }
        var sets = prepared.map { Set($0.spec.orderedAssetIDs) }
        var recipes = prepared.map { $0.spec.orderedAssetIDs.joined() }
        _ = FeedRanker.keepTheirOwnLife(
            selected: &selected, prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &sets, candidateRecipes: &recipes,
            assetsByID: byID, context: context
        )
        let kept = posts.indices.map {
            selected.contains($0) ? prepared[$0].spec.orderedAssetIDs : nil
        }
        // Of a feed that stands the same is asked without making one. Nobody looks there
        // whether two pictures that are left are two looks at one moment.
        let feed = posts.map { $0.frames.map(\.id) } + (0..<12).map { ["own-\($0 * 2)", "own-\($0 * 2 + 1)"] }
        let gone = FeedRanker.leavingForTheirOrigin(
            feed, of: feed, loved: Set(assets.filter(\.isFavorite).map(\.stableID)), context: context
        )
        for (ids, left) in zip(feed, kept) {
            let stays = Set(ids).subtracting(gone)
            #expect(stays.isEmpty == (left == nil) && stays.isSuperset(of: left ?? []), "\(ids)")
            if let left, left.count > 1 { #expect(stays == Set(left)) }
        }
        return kept
    }

    private func post(
        _ name: String, _ ids: [String], cluster: String = "day:x"
    ) -> PreparedPost {
        let inputs = CaptionInputs(
            startDate: start, endDate: start, season: .autumn, assetCount: ids.count
        )
        return PreparedPost(
            candidate: PostCandidate(
                id: name, clusterID: cluster, lens: .day, archetype: .montage,
                orderedAssetIDs: ids, cropHints: [:], captionInputs: inputs,
                musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
                cohesionScore: 0.8, noveltySeed: 1
            ),
            spec: PostSpec(
                id: "post:\(name)", archetype: .montage, orderedAssetIDs: ids,
                cropRects: [:], headline: name, subhead: name, trackID: "t", seed: 1,
                provenance: PostProvenance(
                    lens: .day, clusterID: cluster, candidateID: name
                ),
                cohesionScore: 0.8, captionInputs: inputs
            ),
            musicMatch: MusicMatch(
                track: MusicTrack(
                    id: "t", filename: "t.m4a", moodTags: [], bpm: 100,
                    energy: 0.5, valence: 0.5, loopable: true, license: "CC0"
                ),
                distance: 0, topMatches: []
            )
        )
    }

    // MARK: - Saved pictures

    private let saved = Frame(id: "saved", worth: 0.6, size: (1188, 792), header: false)

    private func runs(_ change: (inout Frame) -> Void) -> Bool {
        var frame = saved
        change(&frame)
        return kept([("day:a", [frame])])[0] != nil
    }

    @Test("A post of pictures nothing witnessed, in a shape no camera here makes, does not run")
    func savedPictures() {
        #expect(!runs { _ in })
    }

    @Test("Anything that vouches for it lets it run")
    func whatVouches() {
        #expect(runs { $0.size = (1200, 1600) }, "a shape the cameras make")
        #expect(runs { $0.header = nil }, "a header nobody could read is not a missing one")
        #expect(runs { $0.place = true })
        #expect(runs { $0.loved = true })
        #expect(runs { $0.faces = 3 }, "a group of friends")
        #expect(runs { $0.labels = [SceneLabel("baby", confidence: 0.6)] })
    }

    @Test("A good look saves several saved pictures together, never one by itself")
    func aPressPhotographIsAlwaysGood() {
        let good = Frame(id: "good", worth: 0.9, size: (1188, 792), header: false)
        #expect(kept([("day:a", [good])])[0] == nil)
        #expect(kept([("day:a", [good, saved])])[0] != nil, "a shoot sent in one go")
        #expect(kept([("day:a", [saved, Frame(
            id: "other", worth: 0.6, size: (1188, 792), header: false
        )])])[0] == nil)
    }

    @Test("A shape that came in with clutter goes with it, whatever its header claims")
    func cameInWithClutter() {
        func runs(
            _ size: (Int, Int) = (500, 348), junk: Double = 0.9, hours: Double = 1,
            pictures: Int = 2, header: Bool? = false, excused: Bool = false
        ) -> Bool {
            let night = (0..<pictures).map {
                Frame(id: "world-\($0)", worth: 0.9, axis: $0, size: size)
            }
            return kept([("day:a", night)], beside: [Frame(
                id: "chart", day: hours / 24, size: (500, 348), header: header,
                excused: excused, place: true, junk: junk
            )])[0] != nil
        }
        #expect(!runs())
        #expect(!runs(excused: true), "clutter speaks for its format with the header found")
        #expect(runs(header: nil, excused: true), "nobody looked for a header")
        #expect(runs(junk: 0.4), "nothing gave itself away")
        #expect(runs(hours: 9))
        #expect(runs(pictures: 1), "one photograph cropped to the shape of a joke")
        #expect(runs((3000, 2088)), "their own, cropped alike")
        #expect(runs((3024, 4032)), "their own camera's shape, on the same evening")
    }

    @Test("One witnessed photograph vouches for the post it is in")
    func companyVouches() {
        let own = Frame(id: "mine", worth: 0.6)
        #expect(kept([("day:a", [own, saved])])[0] == ["mine", "saved"])
    }

    @Test("A library too small to know its own shapes refuses nothing")
    func smallLibrary() {
        #expect(kept([("day:a", [saved])], library: 60)[0] != nil)
    }

    @Test("A box of scanned prints is not a pile of saved pictures")
    func scannedPrints() {
        func prints(_ count: Int, of size: (Int, Int)) -> [Frame] {
            (0..<count).map {
                Frame(id: "print-\($0)", day: 300 + Double($0), size: size, header: false)
            }
        }
        #expect(kept([("day:a", [saved])], beside: prints(150, of: (1800, 1200)))[0] != nil)
        #expect(kept([("day:a", [saved])], beside: prints(150, of: (900, 1200)))[0] == nil)
    }

    @Test("A box of forty prints is one as well, and speaks for nothing else saved that hour")
    func aSmallBoxOfPrints() {
        /// Prints of six by four inches, one a minute, of which every third was opened.
        func box(_ size: (Int, Int), every minutes: Double = 1) -> [Frame] {
            (0..<40).map {
                Frame(id: "print-\($0)", day: Double($0) * minutes / 1_440, axis: $0,
                      size: size, header: $0 % 3 == 0 ? false : nil)
            }
        }
        func runs(_ size: (Int, Int), in box: [Frame]) -> Bool {
            let one = Frame(id: "one", day: 10.5 / 1_440, worth: 0.6, size: size, header: false)
            return kept([("day:a", [one])], beside: box)[0] != nil
        }
        #expect(runs((1_800, 1_200), in: box((1_800, 1_200))))
        #expect(runs((1_200, 1_800), in: box((1_800, 1_200))), "an upright one")
        #expect(!runs((1_080, 1_080), in: box((1_800, 1_200))), "a joke between two envelopes")
        #expect(!runs((1_188, 792), in: box((1_800, 1_200))), "a press photograph of that shape")
        #expect(!runs((1_188, 792), in: box((1_188, 792))), "too small for the scan of a print")
        #expect(!runs((1_800, 1_200), in: box((1_800, 1_200), every: 0.1)), "saved in one go")
    }

    @Test("Clips nobody has read yet still say what shape this phone films in")
    func unreadClips() {
        func clips(_ header: Bool?) -> [Frame] {
            (0..<20).map {
                Frame(id: "clip-\($0)", day: 300 + Double($0), size: (1080, 1920),
                      header: header, clip: true)
            }
        }
        var still = saved
        still.size = (1242, 2208)
        #expect(kept([("day:a", [still])], beside: clips(nil))[0] != nil)
        #expect(kept([("day:a", [still])], beside: clips(false))[0] == nil)
    }

    // MARK: - Made on a screen

    @Test("A picture made on a screen leaves the post, and the photographs stay")
    func madeOnAScreen() {
        let own = Frame(id: "mine", worth: 0.8)
        func left(_ change: (inout Frame) -> Void) -> Bool {
            var chat = Frame(
                id: "chat", worth: 0.45, axis: 3, size: (914, 1706), header: false, junk: 0.6
            )
            change(&chat)
            return kept([("day:a", [own, chat])])[0] == ["mine"]
        }
        #expect(left { _ in })
        #expect(left { $0.place = true }, "an edited screenshot keeps its place")
        #expect(!left { $0.worth = 0.8 }, "worth more than it looks like a screen")
        #expect(!left { $0.junk = 0.2 })
        #expect(!left { $0.size = (3024, 4032) })
        #expect(!left { $0.header = true })
        // Unread, only what nobody would stop for goes, or what looks like a
        // screen to the labeller as well.
        #expect(left { $0.header = nil })
        #expect(!left { $0.header = nil; $0.worth = 0.55 })
        #expect(left {
            $0.header = nil; $0.worth = 0.55
            $0.labels = [SceneLabel("screenshot", confidence: 0.25)]
        })
    }

    @Test("A portrait out of a box of prints stays in its post without a camera's name")
    func aPrintIsNotMadeOnAScreen() {
        func left(_ change: (inout Frame) -> Void) -> Bool {
            let box = (0..<40).map {
                Frame(id: "print-\($0)", day: Double($0) / 1_440, axis: $0,
                      size: (1_800, 1_200), header: $0 % 3 == 0 ? false : nil)
            }
            let good = Frame(
                id: "good", day: 10.2 / 1_440, worth: 0.9, axis: 1, size: (1_800, 1_200),
                header: false, faces: 1
            )
            // Clutter more than it is worth, but only for want of the name.
            var plain = Frame(
                id: "plain", day: 20.2 / 1_440, worth: 0.45, axis: 3, size: (1_800, 1_200),
                header: false, junk: 0.55, faces: 1
            )
            change(&plain)
            let post = kept([("day:a", [good, plain])], beside: box, missingName: 4)[0]
            #expect(post?.first == "good")
            return post == ["good"]
        }
        #expect(!left { _ in })
        #expect(!left { $0.size = (1_200, 1_800) }, "an upright one")
        #expect(left { $0.faces = 0 }, "a view may be anybody's wallpaper")
        #expect(left { $0.size = (1_188, 792) }, "saved from a page that afternoon")
        #expect(left { $0.junk = 0.9; $0.worth = 0.6 }, "it looks like clutter by itself")
    }

    @Test("Words on a picture as large as a phone's screen settle it, however good it is")
    func wordsAcrossASavedStory() {
        let own = Frame(id: "mine", worth: 0.8)
        func left(_ change: (inout Frame) -> Void) -> Bool {
            var story = Frame(
                id: "story", worth: 0.9, axis: 3, size: (1_242, 2_208), header: false,
                faces: 3, words: "what a night"
            )
            change(&story)
            return kept([("day:a", [own, story])])[0] == ["mine"]
        }
        #expect(left { _ in })
        #expect(!left { $0.words = "" }, "a friend's photograph, saved from a chat")
        #expect(!left { $0.words = "12" }, "the number on a shirt")
        #expect(!left { $0.size = (3_024, 4_032) }, "a street sign in a photograph")
        #expect(!left { $0.header = true })
    }

    @Test("A picture that came off a screen goes with the clutter saved beside it")
    func savedInOneGo() {
        let own = Frame(id: "mine", day: 0.1, worth: 0.8)
        func left(
            _ size: (Int, Int) = (1_512, 2_688), header: Bool? = false,
            beside: (Int, Int) = (1_122, 2_208), junk: Double = 0.6, minutes: Double = 1,
            words: String = "", outing: Bool = false, album: Int = 0
        ) -> Bool {
            let portrait = Frame(
                id: "portrait", worth: 0.7, axis: 3, size: size, header: header, faces: 1
            )
            let chat = Frame(
                id: "chat", day: minutes / 1_440, worth: 0.4, axis: 5, size: beside,
                header: false, junk: junk, words: words
            )
            let view = Frame(
                id: "view", day: outing ? 2 / 1_440 : 0.4, worth: 0.6, axis: 7,
                size: (3_024, 4_032), header: false
            )
            let saved = (0..<album).map {
                Frame(
                    id: "saved-\($0)", day: Double($0 + 1) / 14_400, worth: 0.7, axis: 9 + $0,
                    size: size, header: false, faces: 1
                )
            }
            return kept([("day:a", [own, portrait])], beside: [chat, view] + saved)[0]
                == ["mine"]
        }
        #expect(left())
        #expect(!left(minutes: 9), "another evening's clutter")
        #expect(!left(junk: 0.2, words: "what a night"), "a friend's picture with a line on it")
        #expect(!left((1_536, 2_048)), "a friend's photograph, sent through a chat")
        #expect(!left(header: true), "their own camera")
        #expect(!left(beside: (1_200, 1_600)), "an advert that was sent")
        #expect(!left(outing: true), "a friend's pictures of one outing, all sent at once")
        #expect(!left((1_440, 1_920)), "as long as a screen, and as wide as any photograph")
        #expect(left(album: 1))
        #expect(!left(album: 4), "a whole evening saved at once, with one silly page in it")
    }

    @Test("Two looks at one moment do not leave the feed with the picture beside them")
    func oneMomentIsLeft() {
        let minute = 1.0 / 1_440
        let best = Frame(id: "best", worth: 0.8)
        let chat = Frame(
            id: "chat", worth: 0.45, axis: 3, size: (914, 1706), header: false, junk: 0.6
        )
        func left(after minutes: Double) -> [String]? {
            let other = Frame(id: "other", day: minutes * minute, worth: 0.6, axis: 5)
            return kept([("day:a", [chat, best, other])])[0]
        }
        #expect(left(after: 1) == ["best"], "the exit refuses a pair this close")
        #expect(left(after: 90) == ["best", "other"])
    }
}
