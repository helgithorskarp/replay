import Foundation
import Testing

@testable import ReplayCore

/// What the editor promises about the first posts and about every post's
/// frames, on libraries small enough to read.
@Suite("The feed editor")
struct FeedEditorTests {

    // MARK: - What the reader meets first

    private func card(
        _ appeal: Double, day: String, solo: Bool = false, clip: Bool = false,
        peopled: Bool = true, pages: Int = 2, collection: Bool = false,
        place: String = "", subject: String? = nil,
        month: String? = nil, look: Int
    ) -> FeedRanker.StorefrontCard {
        var cover = [Double](repeating: 0, count: 64)
        cover[look] = 1
        return FeedRanker.StorefrontCard(
            appeal: appeal, solo: solo, clip: clip, peopled: peopled,
            pages: pages, collection: collection,
            days: [day], events: ["event-\(day)"], month: month ?? day,
            place: place, subjects: subject.map { [$0] } ?? [], cover: cover
        )
    }

    private func order(
        _ cards: [FeedRanker.StorefrontCard],
        after earlier: [FeedRanker.StorefrontCard] = [], slots: Int
    ) -> [Int] {
        FeedRanker.storefrontOrder(
            cards, after: earlier, slots: slots, window: 12, lookBar: 0.55
        )
    }

    @Test("The first ten posts leave lone pictures for later, unless they are much better")
    func storiesComeFirst() {
        /// Every third is a lone picture.
        func lonePictures(of appeal: Double) -> [Int] {
            let cards = (0..<40).map {
                $0 % 3 == 0
                    ? card(appeal, day: "\($0)", solo: true, look: $0)
                    : card(0.6 - Double($0) / 1_000, day: "\($0)", look: $0)
            }
            return order(cards, slots: 20).enumerated()
                .filter { $0.element % 3 == 0 }.map(\.offset)
        }
        let few = lonePictures(of: 0.66)
        #expect(few.allSatisfy { $0 >= 10 } && few.count >= 3)
        #expect(lonePictures(of: 0.9).filter { $0 < 10 }.count >= 3)
    }

    @Test("The first post is one occasion with somebody in it, told in a few swipes")
    func theFirstPost() {
        let cards = [
            card(0.99, day: "a", solo: true, look: 0),
            card(0.98, day: "b", peopled: false, look: 1),
            card(0.97, day: "c", clip: true, look: 2),
            card(0.96, day: "d", collection: true, look: 3),
            card(0.95, day: "e", pages: 14, look: 4),
            card(0.60, day: "f", look: 5),
        ]
        #expect(order(cards, slots: 3).first == 5)
        // On the second page a view with nobody in it may follow, and further down a lone
        // picture too.
        #expect(order(cards, after: [card(0.5, day: "z", look: 9)], slots: 1) == [1])
        let ten = (0..<10).map { card(0.5, day: "z\($0)", look: $0 + 9) }
        #expect(order(cards, after: ten, slots: 2) == [0, 1])
    }

    @Test("A library with nobody in it still opens, on its strongest post")
    func nobodyAtAll() {
        let cards = (0..<5).map {
            card(0.5 + Double($0) / 100, day: "\($0)", peopled: false, look: $0)
        }
        #expect(order(cards, slots: 3).first == 4)
    }

    @Test("One day, one event or one picture is met once in a dozen posts")
    func nothingTwice() {
        let same = card(0.90, day: "a", look: 0)
        var twin = card(0.89, day: "b", look: 1)
        twin.cover = same.cover
        let cards = [
            same, card(0.88, day: "a", look: 2), twin,
            card(0.40, day: "c", look: 3), card(0.39, day: "d", look: 4),
        ]
        #expect(order(cards, slots: 3) == [0, 3, 4])
        // …including what is already in the queue in front of the reader.
        #expect(order(cards, after: [same], slots: 2) == [3, 4])
    }

    @Test("Of the posts of one day the strongest is met first, however long it is")
    func theBestOfTheDay() {
        let others = (0..<20).map { card(0.70, day: "o\($0)", look: $0 + 2) }
        // Two pages too many cost it a place against another day…
        let long = card(0.80, day: "a", pages: 7, look: 0)
        let short = card(0.78, day: "a", look: 1)
        let met = order([long, short] + others, after: [others[19]], slots: 22)
        #expect(met.first == 0, "\(met)")
        #expect((met.firstIndex(of: 1) ?? 0) > 12, "\(met)")
        // …and a post of another day still goes in front of it.
        let elsewhere = card(0.78, day: "b", look: 1)
        #expect(order([long, elsewhere] + others, after: [others[19]], slots: 2) == [1, 0])
    }

    @Test("The first posts fill the page when they can, later ones need not")
    func fullPagesFirst() {
        var wide = card(0.80, day: "wide", look: 0)
        wide.fill = 0.3
        let others = (0..<8).map {
            card(0.78 - Double($0) / 100, day: "o\($0)", look: $0 + 1)
        }
        #expect(order([wide] + others, slots: 9).firstIndex(of: 0) == 3)
        // Where every picture is wide none of them waits.
        let all = ([wide] + others).map { one -> FeedRanker.StorefrontCard in
            var one = one
            one.fill = 0.3
            return one
        }
        #expect(order(all, slots: 9).first == 0)
    }

    @Test("The last post is a good one, and a day the end has told goes in further up")
    func anEnding() {
        let cards = (0..<45).map {
            card(0.90 - Double($0) / 100, day: "\($0)", peopled: $0 != 22, look: $0)
        }
        // The strongest of the second half with somebody in it.
        let met = order(cards, slots: 45)
        #expect(met.last == 23, "\(met)")
        #expect(met.sorted() == Array(0..<45))
        // Only a part of a feed has no ending.
        #expect(order(cards, slots: 40).last == 39)
        // Two posts of one day, the plainest there are.
        let twice = Array(cards.dropLast(2)) + [
            card(0.10, day: "same", look: 43), card(0.09, day: "same", look: 44),
        ]
        let apart = order(twice, slots: 45)
        let first = apart.firstIndex(of: 43) ?? 0, second = apart.firstIndex(of: 44) ?? 0
        #expect(apart.count == 45 && abs(first - second) > 12, "\(apart)")
    }

    private func lasting(
        _ appeal: Double, company: Double = 0, stays: Bool = false
    ) -> FeedRanker.LastingPost {
        .init(appeal: appeal, company: company, stays: stays)
    }

    @Test("The feed ends before what falls clearly behind, unless somebody is near in it")
    func endsWhileGood() {
        let good = (0..<40).map { lasting(0.60 + Double($0) / 200) }
        let plain = [
            lasting(0.40), lasting(0.42, company: 1), lasting(0.41, stays: true),
            lasting(0.45),
        ]
        #expect(FeedRanker.behindTheRest(good + plain) == [40, 43])
        // Not quite as good as the rest is not clearly behind it.
        #expect(FeedRanker.behindTheRest(good + [lasting(0.61)]).isEmpty)
        // Where nothing is behind, nothing goes, however long the feed is.
        #expect(FeedRanker.behindTheRest(good).isEmpty)
    }

    @Test("A small library keeps its posts, and no feed loses more than a few")
    func endsWhileGoodIsNoWall() {
        func gone(good: Int, plain: Int) -> Set<Int> {
            FeedRanker.behindTheRest(
                (0..<good).map { lasting(0.60 + Double($0) / 1_000) }
                    + (0..<plain).map { lasting(0.30 - Double($0) / 1_000) }
            )
        }
        #expect(gone(good: 17, plain: 3).isEmpty)
        #expect(gone(good: 26, plain: 3).isEmpty)
        #expect(gone(good: 27, plain: 3) == [29])
        #expect(gone(good: 50, plain: 10) == Set(56..<60))
    }

    @Test("What was cut stays cut when a few new posts come to a finished feed")
    func endsWhileGoodTheNextDay() {
        let feed = (0..<60).map { 0.60 + Double($0) / 200 }
        let cut = [lasting(0.40), lasting(0.45)]
        #expect(FeedRanker.behindTheRest(feed.map { lasting($0) } + cut) == [60, 61])
        // The feed is given now, and only what is offered again can go.
        let news = [lasting(0.40, stays: true), lasting(0.70)]
        #expect(FeedRanker.behindTheRest(cut + news, after: feed, isFinished: true) == [0, 1])
        // However many plain posts come with them, the finished feed is the measure.
        let plain = (0..<30).map { lasting(0.30 + Double($0) / 200) }
        #expect(FeedRanker.behindTheRest(cut + plain, after: feed, isFinished: true).count == 32)
        #expect(FeedRanker.behindTheRest(cut, after: Array(feed.prefix(20)), isFinished: true).isEmpty)
    }

    @Test("A plain picture of a pet is still a picture of somebody of theirs")
    func endsWhileGoodButNotBeforeAPet() {
        let names = (0..<45).map { "photo\($0)" }
        let assets = names.enumerated().map { k, name in
            AssetRecord(stableID: name, creationDate: start.addingTimeInterval(Double(k) * 86_400 * 40))
        }
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        /// Two plain posts among good ones, and what one of them is labelled.
        func gone(_ label: String) -> Set<Int> {
            let signals = names.enumerated().map { k, name in
                VisionSignals(
                    assetID: name, aestheticScore: 0.6,
                    sceneLabels: k == 7 ? [.init(label, confidence: 0.15)] : [],
                    featureVector: Frame(id: name, second: 0, worth: 0, axis: k * 3).vector
                )
            }
            var selected = Array(names.indices)
            return Set(FeedRanker.arrangeStorefront(
                selected: &selected, prepared: names.map { post($0, [$0]) },
                assetsByID: byID, assetSubjectKeys: [:],
                pageLaw: PageLaw(assetsByID: byID),
                context: RankingContext(
                    assets: assets,
                    signals: Dictionary(uniqueKeysWithValues: zip(names, signals)),
                    clusters: [], referenceDate: start.addingTimeInterval(86_400 * 4_000),
                    deviceTimeZone: .gmt,
                    worthByID: Dictionary(uniqueKeysWithValues: names.enumerated().map {
                        ($1, $0 == 7 || $0 == 9 ? 0.2 : 0.7 + Double($0) / 500)
                    })
                )
            ).gone)
        }
        #expect(gone("dog") == [9])
        #expect(gone("plant") == [7, 9])
    }

    @Test("Posts that go leave the others where they were and take no part in the end")
    func theEndAfterTheCut() {
        let cards = (0..<45).map {
            card(0.90 - Double($0) / 100, day: "\($0)", peopled: $0 != 20, look: $0)
        }
        let met = FeedRanker.storefrontOrder(
            cards, after: [], slots: 45, window: 12, lookBar: 0.55,
            without: Set(41..<45)
        )
        #expect(met.sorted() == Array(0..<41), "\(met)")
        #expect(Array(met.prefix(12)) == Array(order(cards, slots: 45).prefix(12)))
        #expect(met.last == 21, "\(met)")
        // What earned a place in front of the last third keeps it.
        #expect(FeedRanker.storefrontOrder(
            cards, after: [], slots: 45, window: 12, lookBar: 0.55,
            without: [3, 41, 42, 43, 44], from: 30
        ).prefix(12).contains(3))
        // A picture of people together closes the feed before a stronger one of somebody.
        var friends = cards
        friends[33].together = true
        #expect(FeedRanker.storefrontOrder(
            friends, after: [], slots: 45, window: 12, lookBar: 0.55,
            without: Set(41..<45)
        ).last == 33)
        // So does one that has the page to itself, before a page of three.
        friends[30].together = true
        friends[30].alone = false
        #expect(FeedRanker.storefrontOrder(
            friends, after: [], slots: 45, window: 12, lookBar: 0.55,
            without: Set(41..<45)
        ).last == 33)
    }

    @Test("The post before the farewell is a strong one too, and about something else")
    func thePostBeforeTheLast() {
        var cards = (0..<40).map {
            card(0.90 - Double($0) / 100, day: "\($0)", look: $0)
        }
        #expect(order(cards, slots: 40).suffix(2) == [21, 20])
        cards[20].subjects = ["baby"]
        cards[21].subjects = ["baby"]
        #expect(order(cards, slots: 40).suffix(2) == [22, 20])
        // A clip shows nobody until it plays.
        cards[22].clip = true
        #expect(order(cards, slots: 40).suffix(2) == [23, 20])
    }

    @Test("A pet that waited its turn to the end does not end the feed")
    func thePetIsNotTheFarewell() {
        let cards = (0..<60).map {
            $0 < 10
                ? card(0.80, day: "\($0)", peopled: false, subject: "dog", look: $0)
                : card(0.90 - Double($0) / 400, day: "\($0)", look: $0)
        }
        let met = order(cards, slots: 60)
        #expect(met.suffix(20).contains { $0 < 10 }, "\(met)")
        #expect(met.suffix(2).allSatisfy { $0 >= 10 }, "\(met)")
    }

    @Test("A short feed ends well although its days come round again")
    func theEndOfAShortFeed() {
        // Each of the first days is told once more, as soon as a screenful has passed.
        let cards = (0..<25).map {
            card(0.90 - Double($0) / 100, day: "\($0 % 13)", look: $0)
        }
        #expect(order(cards, slots: 25) == Array(0..<25).filter { ![12, 13].contains($0) }
            + [13, 12])
        // What a reader is shown first is not kept for the end.
        let few = (0..<14).map {
            card(0.90 - Double($0) / 100, day: "\($0)", look: $0)
        }
        #expect(Array(order(few, slots: 14).prefix(12)) == Array(0..<12))
    }

    @Test("Between equals the opening changes place, subject and shape")
    func variety() {
        let first = card(0.90, day: "a", place: "Harbour", subject: "dog", look: 0)
        let again = card(0.80, day: "b", place: "Harbour", look: 1)
        let pet = card(0.80, day: "c", place: "Hills", subject: "dog", look: 2)
        let other = card(0.75, day: "d", place: "Market", look: 3)
        #expect(order([first, again, pet, other], slots: 2) == [0, 3])
        // Much better still wins: these are prices, not walls.
        let great = card(1.30, day: "e", place: "Harbour", look: 4)
        #expect(order([first, great, other], slots: 2) == [1, 0] ||
                order([first, great, other], slots: 2) == [1, 2])
    }

    @Test("Which of two posts comes first is the same at every start")
    func equalsKeepTheirPlace() {
        // The dog and the baby each take something off what the second post is worth.
        // Taken off in the order of a set, which is another one every time, the last
        // digit moved, and with it who comes first when somebody else is as good.
        var kept: [Set<String>] = []  // so that every set lies in another place
        func both(_ appeal: Double, day: String, look: Int) -> FeedRanker.StorefrontCard {
            let plain = card(appeal, day: day, look: look)
            kept.append(["dog", "baby"])
            return FeedRanker.StorefrontCard(
                appeal: appeal, solo: false, clip: false, peopled: true, pages: 2,
                collection: false, days: plain.days, events: plain.events,
                month: day, place: "", subjects: ["dog", "baby"], cover: plain.cover
            )
        }
        var changed = 0
        for step in 0..<40 {
            func comesFirst(against other: Double) -> Bool {
                order(
                    [
                        both(0.80 + Double(step) / 997, day: "again", look: 1),
                        card(other, day: "other", look: 2),
                    ],
                    after: [both(0.90, day: "first", look: 0)], slots: 1
                ) == [0]
            }
            // As good as it, to the last digit.
            var low = -1.0, high = 2.0
            while low.nextUp < high {
                let middle = (low + high) / 2
                if comesFirst(against: middle) { low = middle } else { high = middle }
            }
            for other in [low.nextDown, low, high, high.nextUp] {
                let first = comesFirst(against: other)
                changed += (0..<20).count { _ in comesFirst(against: other) != first }
            }
        }
        #expect(changed == 0)
    }

    @Test("The second post of one pet waits until a dozen others have been met")
    func theSamePetLater() {
        let first = card(0.90, day: "first", subject: "dog", look: 0)
        let again = card(0.85, day: "again", subject: "dog", look: 1)
        let others = (0..<28).map {
            card(0.80 - Double($0) / 100, day: "\($0)", look: $0 + 2)
        }
        let met = order([first, again] + others, slots: 30)
        #expect(met.first == 0)
        #expect((met.firstIndex(of: 1) ?? 0) >= 10, "\(met)")
        // Where there is nothing but the dog, the dog it is.
        let dogs = (0..<6).map {
            card(0.80 - Double($0) / 100, day: "\($0)", subject: "dog", look: $0)
        }
        #expect(order(dogs, slots: 6).count == 6)
    }

    /// Where the posts of `these` stand in a feed of sixty, all arranged.
    private func places(
        of these: Int, _ make: (Int) -> FeedRanker.StorefrontCard
    ) -> [Int] {
        let cards = (0..<these).map(make) + (these..<60).map {
            card(0.90 - Double($0) / 400, day: "\($0)", look: $0)
        }
        let met = order(cards, slots: 60)
        #expect(met.sorted() == Array(0..<60))
        return met.indices.filter { met[$0] < these }
    }

    @Test("The plain posts of a pet are spread through the feed and not left for its end")
    func thePetIsNotTheEnd() {
        let pet = places(of: 10) {
            card(0.74, day: "\($0)", subject: "dog", look: $0)
        }
        #expect(pet.filter { $0 >= 45 }.count <= 4, "\(pet)")
        #expect(zip(pet, pet.dropFirst()).allSatisfy { $1 - $0 >= 3 }, "\(pet)")
        // A plain post that is nobody's pet waits for its turn at the end.
        let plain = places(of: 10) { card(0.60, day: "\($0)", look: $0) }
        #expect(plain.allSatisfy { $0 >= 45 }, "\(plain)")
    }

    @Test("In a library of single pictures stories and pictures take turns to the end")
    func picturesAndStoriesTakeTurns() {
        let lone = places(of: 36) {
            card(0.72 - Double($0) / 1_000, day: "\($0)", solo: true, look: $0)
        }
        #expect(lone.last(where: { $0 < 20 }) != nil)
        let stories = Set(0..<60).subtracting(lone)
        #expect(stories.contains { $0 >= 45 }, "\(stories.sorted())")
    }

    @Test("Something green behind two people is not a subject, the same dog is")
    func greeneryIsNotADog() {
        func second(_ subject: String) -> Int {
            let first = card(0.90, day: "a", subject: subject, look: 0)
            let great = card(0.88, day: "b", subject: subject, look: 1)
            let others = (0..<20).map { card(0.70, day: "o\($0)", look: $0 + 2) }
            return order([first, great] + others, slots: 22).firstIndex(of: 1) ?? 0
        }
        #expect(second("plant") == 1)
        #expect(second("dog") > 5)
    }

    @Test("The best picture of a much photographed place is met early all the same")
    func aGreatPortraitFromHome() {
        // Nine posts from one place, the best of them handed over last.
        func met(alone: Bool) -> [Int] {
            let home = (0..<9).map {
                card(
                    $0 == 8 ? 0.86 : 0.72, day: "h\($0)", solo: alone && $0 == 8,
                    place: "Harbour", look: $0
                )
            }
            let others = (0..<27).map {
                card(0.78 - Double($0) / 200, day: "o\($0)", look: $0 + 9)
            }
            return order(others + home, slots: 36)
        }
        #expect((met(alone: false).firstIndex(of: 35) ?? 99) < 6)
        // A lone one waits for the stories that the feed begins with, and not much longer.
        let met = met(alone: true)
        #expect((met.firstIndex(of: 35) ?? 99) < 15, "\(met)")
        // The plain ones of the place still keep apart.
        let at = met.indices.filter { met[$0] >= 27 && $0 < 24 }
        #expect(zip(at, at.dropFirst()).allSatisfy { $1 - $0 > 1 }, "\(at)")
    }

    @Test("A post the exit verdict will refuse takes no part in the order")
    func refusedPostsStepAside() {
        var signals = Dictionary(uniqueKeysWithValues: (0..<60).map {
            ("roll-\($0)", VisionSignals(
                assetID: "roll-\($0)", aestheticScore: 0.7,
                sceneLabels: [SceneLabel("outdoor", confidence: 0.8)]
            ))
        })
        // A bare ceiling: nobody in it, and nothing the classifier is sure of.
        for id in ["ceiling", "sofa"] {
            signals[id] = VisionSignals(
                assetID: id, aestheticScore: 0.7,
                sceneLabels: [SceneLabel("material", confidence: 0.4)]
            )
        }
        let assets = signals.keys.sorted().enumerated().map { day, id in
            AssetRecord(
                stableID: id,
                creationDate: start.addingTimeInterval(Double(day) * 86_400)
            )
        }
        let prepared = [
            post("a", ["roll-1", "roll-2"]), post("b", ["ceiling"]),
            post("c", ["roll-3"]), post("d", ["sofa"]),
        ]
        var selected = [2, 1, 3, 0]
        let refused = FeedRanker.refusedStepAside(
            selected: &selected, prepared: prepared,
            context: RankingContext(
                assets: assets, signals: signals, clusters: [],
                // The head has seen a dog on that sofa.
                worthByID: ["ceiling": 0.3, "sofa": 0.8]
            )
        )
        #expect(refused == [1])
        #expect(selected == [2, 3, 0])
    }

    // MARK: - What a page of loose ends is about

    private func desk(_ frames: [Frame], hidden: Set<String> = []) -> FeedRanker.EditorDesk {
        let assets = frames.map {
            AssetRecord(
                stableID: $0.id, creationDate: start.addingTimeInterval($0.second),
                coordinate: $0.latitude.map { Coordinate(latitude: $0, longitude: 0) },
                mediaType: .photo, isFavorite: $0.loved
            )
        }
        let signals = Dictionary(uniqueKeysWithValues: frames.map {
            ($0.id, VisionSignals(
                assetID: $0.id, aestheticScore: $0.look,
                faceRects: $0.faces,
                sceneLabels: $0.label.map { [SceneLabel($0, confidence: 0.8)] } ?? [],
                featureVector: $0.vector
            ))
        })
        let context = RankingContext(
            assets: assets.filter { !hidden.contains($0.stableID) }, signals: signals, clusters: [],
            feedState: FeedState(hiddenAssetIDs: hidden),
            worthByID: Dictionary(uniqueKeysWithValues: frames.map { ($0.id, $0.worth) })
        )
        return FeedRanker.EditorDesk(
            context: context,
            assetsByID: Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        )
    }

    /// What is never to be shown is looked at, to know its other takes. What this library
    /// usually looks like, and how near its faces are, is read off the others.
    @Test func noBarIsReadOffWhatIsNeverToBeShown() {
        func frames(_ count: Int, _ name: String, look: Double, face: Double) -> [Frame] {
            (0..<count).map {
                Frame(
                    id: "\(name)\($0)", second: Double($0) * 86_400, worth: 0.5, look: look, axis: 0,
                    faces: [NormalizedRect(x: 0.1, y: 0.1, width: face, height: face)]
                )
            }
        }
        let own = frames(5, "own", look: 0.4, face: 0.1)
        let hidden = frames(9, "hidden", look: 0.9, face: 0.5)
        let (alone, both) = (desk(own), desk(own + hidden, hidden: Set(hidden.map(\.id))))
        #expect(both.medianFace == alone.medianFace)
        #expect(both.aestheticMedian == alone.aestheticMedian)
        #expect(both.aestheticSpread == alone.aestheticSpread)
        #expect(both.signals["hidden0"] != nil, "and it is still known by its looks")
    }

    private func things(
        _ frames: [Frame], subjects: [String: String] = [:]
    ) -> [[String]] {
        let ids = frames.map(\.id)
        return FeedRanker.looseEndThings(
            ids, desk: desk(frames), assetSubjectKeys: subjects, lookBar: 0.8
        ).map { $0.map { ids[$0] } }
    }

    private func strangers(
        _ frames: [Frame], subjects: [String: String] = [:]
    ) -> Set<String> {
        FeedRanker.plainStrangers(
            in: frames.map(\.id), desk: desk(frames),
            assetSubjectKeys: subjects, lookBar: 0.8
        )
    }

    @Test("A plain picture from the other end of the day leaves, a good one stays")
    func plainStrangersLeave() {
        let hour = 3_600.0
        let evening = [
            Frame(id: "sofa", second: 9 * hour, worth: 0.61, axis: 2),
            Frame(id: "asleep", second: 14 * hour, worth: 0.47, axis: 4),
        ]
        let pet = ["sofa": "dog", "asleep": "dog"]
        // The same dog twice is the story, however plain the second one is.
        #expect(strangers(
            [Frame(id: "classroom", second: 0, worth: 0.45, axis: 0)] + evening,
            subjects: pet
        ) == ["classroom"])
        #expect(strangers(
            [Frame(id: "sheep", second: 0, worth: 0.58, axis: 0)] + evening,
            subjects: pet
        ).isEmpty)
        #expect(strangers(
            [Frame(id: "classroom", second: 0, worth: 0.45, axis: 0, loved: true)] + evening,
            subjects: pet
        ).isEmpty)
    }

    @Test("The best picture stays when none of them has anything to do with another")
    func plainStrangersLeaveSomething() {
        let hour = 3_600.0
        #expect(strangers([
            Frame(id: "gate", second: 0, worth: 0.42, axis: 0),
            Frame(id: "bridge", second: 3 * hour, worth: 0.49, axis: 4),
            Frame(id: "street", second: 6 * hour, worth: 0.44, axis: 8),
        ]) == ["gate", "street"])
        #expect(strangers([Frame(id: "gate", second: 0, worth: 0.42, axis: 0)]).isEmpty)
    }

    @Test("Loose ends are about one thing: one afternoon, the same people, the same pet")
    func looseEndsAreOneThing() {
        let day = 86_400.0
        let frames = [
            Frame(id: "concert", second: 0, worth: 0.67, axis: 0),
            Frame(id: "dog", second: day, worth: 0.64, axis: 2),
            Frame(id: "friends", second: 2 * day, worth: 0.70, axis: 4, faces: [Self.face]),
            Frame(id: "friends-again", second: 2.4 * day, worth: 0.75, axis: 6, faces: [Self.face]),
            Frame(id: "painting", second: 30 * day, worth: 0.53, axis: 8),
            Frame(id: "painting-close", second: 30 * day + 40, worth: 0.34, axis: 10),
            Frame(id: "dog-in-spring", second: 80 * day, worth: 0.80, axis: 12),
        ]
        // Strongest first, and the strongest is what the page stays about.
        #expect(things(frames, subjects: ["dog": "dog", "dog-in-spring": "dog"]) == [
            ["dog", "dog-in-spring"], ["friends", "friends-again"],
            ["concert"], ["painting", "painting-close"],
        ])
    }

    @Test("Two faces days apart are two strangers, and a favourite is the strongest thing there is")
    func looseEndsAcrossDays() {
        let day = 86_400.0
        #expect(things([
            Frame(id: "somebody", second: 0, worth: 0.80, axis: 0, faces: [Self.face]),
            Frame(id: "somebody-else", second: 4 * day, worth: 0.60, axis: 2, faces: [Self.face], loved: true),
        ]) == [["somebody-else"], ["somebody"]])
    }

    @Test("A child is the same child two weeks later, not a year later")
    func looseEndsOfOneChild() {
        let day = 86_400.0
        func pair(_ label: String, apart: Double) -> [[String]] {
            things([
                Frame(id: "early", second: 0, worth: 0.80, axis: 0,
                      faces: [Self.face], label: label),
                Frame(id: "late", second: apart * day, worth: 0.60, axis: 2,
                      faces: [Self.face], label: label),
            ])
        }
        #expect(pair("child", apart: 14) == [["early", "late"]])
        #expect(pair("baby", apart: 14) == [["early", "late"]])
        #expect(pair("child", apart: 400) == [["early"], ["late"]])
        #expect(pair("adult", apart: 14) == [["early"], ["late"]])
    }

    @Test("An older child on two days is one post when both pictures are of the child")
    func looseEndsOfAnOlderChild() {
        let day = 86_400.0
        let across = NormalizedRect(x: 0.4, y: 0.4, width: 0.1, height: 0.1)
        func pair(_ label: String, _ late: NormalizedRect, apart: Double = 3) -> [[String]] {
            things([
                Frame(id: "dressed-up", second: 0, worth: 0.80, axis: 0,
                      faces: [Self.face], label: label),
                Frame(id: "in-the-garden", second: apart * day, worth: 0.60, axis: 2,
                      faces: [late], label: label),
                Frame(id: "friends", second: 90 * day, worth: 0.50, axis: 4,
                      faces: [Self.face, Self.face]),
            ])
        }
        let together = [["dressed-up", "in-the-garden"], ["friends"]]
        let apart = [["dressed-up"], ["in-the-garden"], ["friends"]]
        #expect(pair("child", Self.face) == together)
        #expect(pair("child", across) == apart)
        // The same day needs no such proof, and a baby is always what it is about.
        #expect(pair("child", across, apart: 0.3) == together)
        #expect(pair("baby", across) == together)
    }

    @Test("A baby and an older child are two children, however alike the pictures look")
    func looseEndsOfTwoChildren() {
        let day = 86_400.0
        func pair(_ other: String, apart: Double) -> [[String]] {
            things([
                Frame(id: "baby", second: 0, worth: 0.80, axis: 0,
                      faces: [Self.face], label: "baby"),
                Frame(id: "other", second: apart * day, worth: 0.60, axis: 0, tilt: 0.7,
                      faces: [Self.face], label: other),
            ])
        }
        #expect(pair("child", apart: 10) == [["baby"], ["other"]])
        #expect(pair("baby", apart: 10) == [["baby", "other"]])
        // On one day the two of them are the day.
        #expect(pair("child", apart: 0.2) == [["baby", "other"]])
    }

    @Test("Two gardens are one thing in one town, not in two cities")
    func looseEndsFarApart() {
        let day = 86_400.0
        func gardens(_ latitude: Double, hours: Double) -> [[String]] {
            things([
                Frame(id: "roses", second: 0, worth: 0.80, axis: 0, latitude: 51.5),
                Frame(id: "hedges", second: hours * 3_600, worth: 0.60, axis: 2,
                      latitude: latitude),
            ], subjects: ["roses": "plant", "hedges": "plant"])
        }
        #expect(gardens(51.6, hours: 72) == [["roses", "hedges"]])
        #expect(gardens(52.9, hours: 72) == [["roses"], ["hedges"]])
        // Nor are two pictures an hour apart, when the hour was a journey.
        #expect(gardens(52.0, hours: 1) == [["roses"], ["hedges"]])
        // The same dog moves house and stays the same dog.
        #expect(things([
            Frame(id: "sofa", second: 0, worth: 0.80, axis: 0, latitude: 51.5),
            Frame(id: "beach", second: 60 * day, worth: 0.60, axis: 2, latitude: 43.5),
        ], subjects: ["sofa": "dog", "beach": "dog"]) == [["sofa", "beach"]])
    }

    @Test("Two pictures that look alike are one thing, whatever the classifier called them")
    func looseEndsThatLookAlike() {
        let day = 86_400.0
        #expect(things([
            Frame(id: "on-the-sofa", second: 0, worth: 0.72, axis: 0),
            Frame(id: "concert", second: 20 * day, worth: 0.67, axis: 6),
            Frame(id: "in-the-hall", second: 50 * day, worth: 0.64, axis: 0, tilt: 0.7),
        ]) == [["on-the-sofa", "in-the-hall"], ["concert"]])
    }

    // MARK: - Which post a picture may still join

    /// The posts that may take a picture in, of an evening told in two chapters, a
    /// lunch somewhere else and the dog's own collection.
    private func open(
        second: Double, label: String? = nil, confidence: Double = 0.8,
        subject: String? = nil
    ) -> [String] {
        let shown: [(id: String, second: Double)] = [
            ("lunch", -9_000), ("seats", 0), ("seats-again", 600), ("stage", 5_400),
            ("dog", 86_400),
        ]
        let assets = shown.map {
            AssetRecord(stableID: $0.id, creationDate: start.addingTimeInterval($0.second))
        }
        let prepared = [
            post("early", ["seats", "seats-again"], cluster: "day:2024-05-04:story-ch0"),
            post("late", ["stage"], cluster: "day:2024-05-04:story-ch1"),
            post("lunch", ["lunch"], cluster: "outing:canteen"),
            post("dogs", ["dog"], cluster: "subject:dog:2024M01"),
        ]
        let stray = AssetRecord(
            stableID: "stray", creationDate: start.addingTimeInterval(second)
        )
        return FeedRanker.tellings(
            Array(prepared.indices), open: stray, prepared: prepared,
            assetsByID: Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) }),
            assetSubjectKeys: subject.map { ["stray": $0] } ?? [:],
            signals: ["stray": VisionSignals(
                assetID: "stray", aestheticScore: 0.7,
                sceneLabels: label.map { [SceneLabel($0, confidence: confidence)] } ?? []
            )]
        ).map { prepared[$0].candidate.id }
    }

    @Test("A picture joins the chapter it was taken closest to, not its neighbour")
    func theNearestChapter() {
        #expect(open(second: 900) == ["early", "lunch"])
        #expect(open(second: 5_000) == ["late", "lunch"])
        // Another occasion of the day is no chapter of this one: the picture was taken
        // nearer to the seats, and the lunch may have it all the same.
        #expect(open(second: -3_000) == ["early", "lunch"])
    }

    @Test("A collection takes only pictures of what it collects")
    func aCollectionKeepsToItsSubject() {
        #expect(!open(second: 0, label: "child").contains("dogs"))
        #expect(!open(second: 0, label: "cat").contains("dogs"))
        #expect(!open(second: 0, label: "dog", confidence: 0.1).contains("dogs"))
        // Half asleep under a blanket the classifier is hardly sure, or says nothing and
        // the picture only looks like the others.
        #expect(open(second: 0, label: "dog", confidence: 0.2).contains("dogs"))
        #expect(open(second: 0, subject: "dog").contains("dogs"))
        // A day is about the day, whoever is in the picture.
        #expect(open(second: 0, label: "child").contains("early"))
    }

    // MARK: - A photograph that may stand alone

    @Test("The interest head answers for a still it is sure of, never for a clip")
    func standsAlone() {
        func asset(_ type: MediaType, camera: Bool? = nil) -> AssetRecord {
            AssetRecord(
                stableID: "a", creationDate: start, mediaType: type,
                hasCameraMetadata: camera
            )
        }
        #expect(FeedRanker.standsAlone(asset(.photo), worth: 0.63))
        #expect(!FeedRanker.standsAlone(asset(.photo), worth: 0.61))
        #expect(!FeedRanker.standsAlone(asset(.photo), worth: nil))
        #expect(!FeedRanker.standsAlone(asset(.video), worth: 0.9))

        // Nobody in it and nothing the classifier can name: a page of its own
        // only when the head has seen why.
        let sofa = VisionSignals(
            assetID: "a", aestheticScore: 0.7,
            sceneLabels: [SceneLabel("textile", confidence: 0.5)]
        )
        func mayOpen(_ worth: Double?) -> Bool {
            PostCandidateGenerator.pageAnchorVerdict(
                asset: asset(.photo), signal: sofa, configuration: .default, worth: worth
            ).eligible
        }
        #expect(!mayOpen(nil))
        #expect(!mayOpen(0.5))
        #expect(mayOpen(0.7))
    }

    // MARK: - What a post keeps

    private struct Frame {
        var id: String
        var second: Double
        var worth: Double
        var look = 0.6
        var axis: Int
        var tilt = 0.0
        var faces: [NormalizedRect] = []
        var video = false
        var loved = false
        /// Saved out of a story app: as large as a screen, and no camera wrote it.
        var drawnOn = false
        /// How sure the junk probe of these tests is, from 0 to 1 by way of 0.5.
        var junk = 0.0
        var label: String?
        var latitude: Double?
        /// A sweep of the camera, three times as wide as it is high.
        var sweep = false

        var vector: [Double] {
            var vector = [Double](repeating: 0, count: 64)
            vector[63] = junk
            vector[axis % 64] = cos(tilt)
            vector[(axis + 1) % 64] = sin(tilt)
            return vector
        }
    }

    private static let face = NormalizedRect(x: 0.3, y: 0.3, width: 0.25, height: 0.25)
    /// Somebody the picture cuts off at its upper edge.
    private static let halfAHead = NormalizedRect(x: 0.3, y: 0.75, width: 0.25, height: 0.25)
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// Runs the editor over one post in a library that also holds enough
    /// unrelated frames for the roll's own bars to exist. With `areStanding` the
    /// neighbours are a finished feed, and the post comes to it alone.
    private func edited(
        _ frames: [Frame], neighbours: Int = 40, others: Double? = nil,
        cluster: String? = nil, areStanding: Bool = false
    ) -> (ids: [String]?, outcome: FeedRanker.EditOutcome) {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        var worth: [String: Double] = [:]
        func add(_ f: Frame) {
            assets.append(AssetRecord(
                stableID: f.id, creationDate: start.addingTimeInterval(f.second),
                mediaType: f.video ? .video : .photo, duration: f.video ? 8 : 0,
                pixelWidth: f.sweep ? 12_000 : f.drawnOn ? 1_242 : 3_024,
                pixelHeight: f.drawnOn ? 2_208 : 4_032,
                isFavorite: f.loved, hasCameraMetadata: f.drawnOn ? false : nil
            ))
            signals[f.id] = VisionSignals(
                assetID: f.id, aestheticScore: f.look, faceRects: f.faces,
                featureVector: f.vector
            )
            worth[f.id] = f.worth
        }
        frames.forEach(add)
        for k in 0..<neighbours {
            add(Frame(
                id: "other-\(k)", second: Double(k + 1) * 86_400 * 3,
                worth: others ?? 0.5 + Double(k % 10) / 25, axis: 20 + k % 40,
                tilt: Double(k) * 0.03
            ))
        }
        var prepared = [post("subject-under-test", frames.map(\.id), cluster: cluster)]
        for k in stride(from: 0, to: neighbours - 4, by: 4) {
            prepared.append(post("n\(k)", (k..<k + 4).map { "other-\($0)" }))
        }
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        var configuration = TuningConfiguration.default
        if frames.contains(where: { $0.junk > 0 }) {
            var weights = [Double](repeating: 0, count: 64 + 11)
            weights[63] = 10
            configuration.junkProbe = JunkProbe(weights: weights, bias: -5)
        }
        var state = FeedState()
        if areStanding {
            state.queue = prepared.dropFirst().map(\.spec)
            prepared = Array(prepared.prefix(1))
        }
        let context = RankingContext(
            assets: assets, signals: signals, clusters: [], feedState: state,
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
        let outcome = FeedRanker.editPosts(
            selected: &selected, prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &sets, candidateRecipes: &recipes,
            assetsByID: byID, looseBar: 0.7, context: context
        )
        return (selected.contains(0) ? prepared[0].spec.orderedAssetIDs : nil, outcome)
    }

    private func post(
        _ name: String, _ ids: [String], cluster: String? = nil
    ) -> PreparedPost {
        let clusterID = cluster ?? "day:\(name)"
        let lens: LensType = clusterID.hasPrefix("hero:") ? .hero : .day
        let inputs = CaptionInputs(
            startDate: start, endDate: start, season: .autumn, assetCount: ids.count
        )
        let candidate = PostCandidate(
            id: name, clusterID: clusterID, lens: lens, archetype: .montage,
            orderedAssetIDs: ids, cropHints: [:], captionInputs: inputs,
            musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
            cohesionScore: 0.8, noveltySeed: 1
        )
        return PreparedPost(
            candidate: candidate,
            spec: PostSpec(
                id: "post:\(name)", archetype: .montage, orderedAssetIDs: ids,
                cropRects: [:], headline: name, subhead: name, trackID: "t", seed: 1,
                provenance: PostProvenance(
                    lens: lens, clusterID: clusterID, candidateID: name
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

    @Test("Filler leaves a long post, and what the reader loved never does")
    func fillerLeaves() {
        let good = (0..<4).map {
            Frame(id: "good-\($0)", second: Double($0) * 600, worth: 0.8, axis: $0 * 2)
        }
        let plain = Frame(id: "plain", second: 3_000, worth: 0.05, axis: 10)
        var loved = Frame(id: "loved", second: 3_600, worth: 0.05, axis: 12)
        loved.loved = true
        let result = edited(good + [plain, loved])
        #expect(result.ids?.contains("plain") == false)
        #expect(result.ids?.contains("loved") == true)
        #expect(result.ids?.count == 5)
    }

    @Test("Two frames a second apart are one picture, whatever the prints say")
    func oneShutter() {
        let frames = [
            Frame(id: "a", second: 0, worth: 0.8, axis: 0),
            Frame(id: "b", second: 1, worth: 0.7, axis: 0, tilt: 0.75),
            Frame(id: "c", second: 900, worth: 0.8, axis: 4),
            Frame(id: "d", second: 1_800, worth: 0.8, axis: 6),
        ]
        let result = edited(frames)
        #expect(result.ids.map(Set.init) == ["a", "c", "d"])
    }

    @Test("Somebody new in the frame makes it another picture")
    func anotherCast() {
        let two = NormalizedRect(x: 0.6, y: 0.3, width: 0.2, height: 0.2)
        let three = NormalizedRect(x: 0.05, y: 0.3, width: 0.2, height: 0.2)
        let frames = [
            Frame(id: "a", second: 0, worth: 0.8, axis: 0, faces: [Self.face]),
            Frame(id: "b", second: 20, worth: 0.8, axis: 0, tilt: 0.42,
                  faces: [Self.face, two, three]),
            Frame(id: "c", second: 900, worth: 0.8, axis: 4),
        ]
        #expect(edited(frames).ids?.count == 3)
    }

    @Test("Small faces tell a group from one of them, and nobody new is still a repeat")
    func aSmallGroupIsAnotherPicture() {
        func faces(_ count: Int) -> [NormalizedRect] {
            (0..<count).map {
                NormalizedRect(x: 0.1 + Double($0) * 0.15, y: 0.5, width: 0.03, height: 0.03)
            }
        }
        func left(_ first: Int, _ second: Int) -> Int? {
            edited([
                Frame(id: "a", second: 0, worth: 0.8, axis: 0, faces: faces(first)),
                Frame(id: "b", second: 20, worth: 0.8, axis: 0, tilt: 0.42,
                      faces: faces(second)),
                Frame(id: "c", second: 900, worth: 0.8, axis: 4),
            ]).ids?.count
        }
        #expect(left(1, 5) == 3)
        #expect(left(2, 2) == 2)
        // Nobody in one of them is a view with a passer-by, not another group.
        #expect(left(0, 1) == 2)
    }

    @Test("A post opens on somebody, and on a still before a clip")
    func theOpener() {
        let frames = [
            Frame(id: "view", second: 0, worth: 0.8, look: 0.62, axis: 0),
            Frame(id: "clip", second: 600, worth: 0.8, axis: 2, faces: [Self.face], video: true),
            Frame(id: "smile", second: 1_200, worth: 0.7, axis: 4, faces: [Self.face]),
        ]
        #expect(edited(frames).ids?.first == "smile")
    }

    @Test("Somebody in the picture is an advantage at the front of a post, not a ticket")
    func somebodyIsAnAdvantage() {
        func opener(somebodyWorth: Double) -> String? {
            edited([
                Frame(id: "view", second: 0, worth: 0.8, axis: 0),
                Frame(id: "somebody", second: 1_200, worth: somebodyWorth, axis: 4,
                      faces: [Self.face]),
            ]).ids?.first
        }
        #expect(opener(somebodyWorth: 0.42) == "view")
        #expect(opener(somebodyWorth: 0.60) == "somebody")
    }

    @Test("A still opens before a clip that is a little better, not before one that is much better")
    func aStillIsAnAdvantage() {
        func opener(stillWorth: Double) -> String? {
            edited([
                Frame(id: "clip", second: 0, worth: 0.9, axis: 0, video: true),
                Frame(id: "still", second: 1_200, worth: stillWorth, axis: 4),
            ]).ids?.first
        }
        #expect(opener(stillWorth: 0.80) == "still")
        #expect(opener(stillWorth: 0.50) == "clip")
    }

    @Test("A plain photograph opens before one an app has drawn on")
    func plainPictureOpens() {
        func opener(drawnOnWorth: Double) -> String? {
            edited([
                Frame(id: "drawn on", second: 0, worth: drawnOnWorth, axis: 0, faces: [Self.face], drawnOn: true),
                Frame(id: "plain", second: 1_200, worth: 0.7, axis: 4, faces: [Self.face]),
            ]).ids?.first
        }
        #expect(opener(drawnOnWorth: 0.8) == "plain")
        // Much the better picture still opens, wherever it was saved from.
        #expect(opener(drawnOnWorth: 0.97) == "drawn on")
    }

    @Test("A post with nothing to stop for does not run")
    func withdrawn() {
        let frames = (0..<3).map {
            Frame(id: "dull-\($0)", second: Double($0) * 600, worth: 0.04, axis: $0 * 2)
        }
        let result = edited(frames)
        #expect(result.ids == nil)
        #expect(result.outcome.withdrawn == [0])
        // One favourite is reason enough.
        var kept = frames
        kept[1].loved = true
        #expect(edited(kept).ids?.contains("dull-1") == true)
    }

    @Test("What is left of a story alone has to be worth stopping for by itself")
    func leftAlone() {
        let ids = ["plain", "good", "loved", "clip", "early", "half-a", "half-b"]
        let worth = [
            "plain": 0.45, "good": 0.63, "loved": 0.10, "clip": 0.58,
            "early": 0.10, "half-a": 0.10, "half-b": 0.10,
        ]
        let assets = ids.map {
            AssetRecord(
                stableID: $0, creationDate: start,
                mediaType: $0 == "clip" ? .video : .photo, isFavorite: $0 == "loved"
            )
        }
        // Every post but "early" went in with company. "half" still has some.
        let prepared = [
            post("plain", ["plain"]), post("good", ["good"]),
            post("loved", ["loved"]), post("clip", ["clip"]),
            post("early", ["early"]), post("half", ["half-a", "half-b"]),
        ]
        let approved = [
            0: ["plain", "x"], 1: ["good", "x"], 2: ["loved", "x"], 3: ["clip", "x"],
            4: ["early"], 5: ["half-a", "half-b", "x"],
        ]
        func left(postBar: Double, takes: [String: String] = [:]) -> [Int] {
            var selected = Array(prepared.indices)
            let gone = FeedRanker.withdrawLeftAlone(
                selected: &selected, approved: approved, takes: takes, postBar: postBar,
                prepared: prepared,
                assetsByID: Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) }),
                context: RankingContext(
                    assets: assets, signals: [:], clusters: [], worthByID: worth
                )
            )
            #expect(gone.allSatisfy { !selected.contains($0) })
            return selected
        }
        // The plain one goes, and the clip that would do inside a story: alone it needs more.
        // What the reader loved stays.
        #expect(left(postBar: 0.52) == [1, 2, 4, 5])
        // Unless it is the better take of a picture that would have stayed.
        #expect(left(postBar: 0.52, takes: ["plain": "good"]) == [0, 1, 2, 4, 5])
        // Without a bar there was no first look, so there is no second one.
        #expect(left(postBar: 0) == Array(prepared.indices))
    }

    // MARK: - What is not worth a swipe

    @Test("Two good pictures do not wait for a third that nobody would stop for")
    func shortStoriesStayShort() {
        let hour = 3_600.0
        func kept(_ worth: Double, faces: [NormalizedRect] = []) -> Set<String> {
            Set(edited([
                Frame(id: "morning", second: 0, worth: 0.8, axis: 0),
                Frame(id: "noon", second: hour, worth: 0.7, axis: 4),
                Frame(id: "third", second: 2 * hour, worth: worth, axis: 8, faces: faces),
            ]).ids ?? [])
        }
        #expect(kept(0.35) == ["morning", "noon"])
        #expect(kept(0.42) == ["morning", "noon"], "a plain one only just above the bar")
        #expect(kept(0.46).count == 3)
        // Somebody in it is reason enough to come back, as it always was.
        #expect(kept(0.35, faces: [Self.face]).count == 3)
        #expect(kept(0.42, faces: [Self.face]).count == 3)
    }

    @Test("Two looks at one moment still need the third picture to be a story")
    func oneMomentTakesItsThird() {
        let kept = edited([
            Frame(id: "look", second: 0, worth: 0.8, axis: 0),
            Frame(id: "again", second: 100, worth: 0.7, axis: 4),
            Frame(id: "plain", second: 3_600, worth: 0.35, axis: 8),
        ]).ids
        #expect(kept?.count == 3)
    }

    @Test("A walk with nobody in it and no strong picture is told in three")
    func quietWalksAreShort() {
        func pages(best: Double, faces: [NormalizedRect] = []) -> Int? {
            edited((0..<8).map {
                Frame(id: "walk-\($0)", second: Double($0) * 600,
                      worth: $0 == 0 ? best : 0.55, axis: $0 * 2, faces: $0 == 0 ? faces : [])
            }).ids?.count
        }
        #expect(pages(best: 0.55) == 3)
        #expect(pages(best: 0.70) == 8)
        #expect(pages(best: 0.55, faces: [Self.face]) == 8)
    }

    @Test("A plain panorama is no page of a story, whoever stands in it")
    func plainPanoramasLeave() {
        func stays(_ worth: Double = 0.42, look: Double = 0.6, sweep: Bool = true) -> Bool {
            edited([
                Frame(id: "room", second: 0, worth: worth, look: look, axis: 0,
                      faces: [Self.face], sweep: sweep),
                Frame(id: "harbour", second: 3_600, worth: 0.7, axis: 4),
                Frame(id: "bridge", second: 7_200, worth: 0.8, axis: 8),
            ]).ids?.contains("room") == true
        }
        #expect(!stays())
        #expect(stays(sweep: false), "somebody in an ordinary picture is reason enough")
        #expect(stays(look: 0.9), "a view worth the sweep")
        #expect(stays(0.6))
    }

    @Test("A photographed screen is no page of a story, whoever is on it")
    func whatTheProbeDoubtsLeaves() {
        func stays(_ junk: Double, loved: Bool = false) -> Bool {
            edited([
                Frame(id: "screen", second: 0, worth: 0.6, axis: 0, faces: [Self.face],
                      loved: loved, junk: junk),
                Frame(id: "harbour", second: 3_600, worth: 0.7, axis: 4),
                Frame(id: "bridge", second: 7_200, worth: 0.8, axis: 8),
            ]).ids?.contains("screen") == true
        }
        #expect(!stays(1))
        #expect(stays(1, loved: true))
        // The probe has to be surer than the interest head, and by a margin.
        #expect(stays(0.58))
    }

    @Test("A picture with nobody in it needs more to be a post by itself")
    func lonePicturesCarry() {
        func runs(
            _ worth: Double, look: Double = 0.6, faces: [NormalizedRect] = [],
            of cluster: String = "hero:only"
        ) -> Bool {
            edited(
                [Frame(id: "only", second: 0, worth: worth, look: look, axis: 0, faces: faces)],
                neighbours: 164, cluster: cluster
            ).ids != nil
        }
        #expect(!runs(0.58))
        #expect(runs(0.64))
        #expect(runs(0.58, faces: [Self.face]))
        #expect(runs(0.58, look: 0.9), "one of the best-looking this library has")
        // The one picture of a day was not picked by itself: it needs as much with
        // somebody in it, unless it is two people together.
        let day = "day:2024-06-01"
        #expect(!runs(0.58, faces: [Self.face], of: day))
        #expect(!runs(0.58, look: 0.9, of: day))
        #expect(runs(0.64, faces: [Self.face], of: day))
        #expect(runs(0.58, faces: [Self.face, Self.halfAHead], of: day))
    }

    @Test("The speck of a head behind a knee is nobody, and three small friends are somebody")
    func aSpeckIsNobody() {
        let usual = NormalizedRect(x: 0.3, y: 0.3, width: 0.2, height: 0.2)
        func isHard(_ width: Double, count: Int = 1) -> Bool {
            desk((0..<9).map {
                Frame(id: "other-\($0)", second: Double($0), worth: 0.6, axis: $0, faces: [usual])
            } + [Frame(id: "bed", second: 60, worth: 0.6, axis: 20, faces: (0..<count).map {
                NormalizedRect(x: 0.2 * Double($0), y: 0.4, width: width, height: width)
            })]).isHardToCarryAlone("bed")
        }
        #expect(isHard(0.11))
        #expect(!isHard(0.11, count: 3))
        #expect(!isHard(0.15))
    }

    @Test("A face that fills the frame is hard to carry only where faces are small")
    func leaningIntoTheLens() {
        let near = NormalizedRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        let usual = NormalizedRect(x: 0.3, y: 0.3, width: 0.12, height: 0.12)
        func isHard(among face: NormalizedRect) -> Bool {
            desk((0..<9).map {
                Frame(id: "other-\($0)", second: Double($0), worth: 0.6, axis: $0, faces: [face])
            } + [Frame(id: "near", second: 60, worth: 0.6, axis: 20, faces: [near])])
                .isHardToCarryAlone("near")
        }
        #expect(isHard(among: usual))
        #expect(!isHard(among: near))
    }

    @Test("A short feed is not made shorter: only a long one can spare its plain posts")
    func aShortFeedKeepsItsPlainPosts() {
        let plain = [Frame(id: "plain", second: 0, worth: 0.45, axis: 0)]
        // Three posts in the whole library, all plainer than the usual bar.
        // (`withdrawn` above pins the other half: filler never runs.)
        #expect(edited(plain, neighbours: 12, others: 0.47).ids == ["plain"])
        // The same post among forty others is the one nobody would miss.
        #expect(edited(plain, neighbours: 164, others: 0.47).ids == nil)
    }

    /// One post behind a finished feed is no short feed: it runs when it would have run
    /// in the making of that feed.
    @Test("A post that comes to a finished feed clears the bar of the whole feed")
    func theBarOfAFinishedFeed() {
        for areStanding in [false, true] {
            func runs(_ worth: Double, neighbours: Int = 164) -> Bool {
                edited(
                    [Frame(id: "new", second: 0, worth: worth, axis: 0)],
                    neighbours: neighbours, others: 0.47, areStanding: areStanding
                ).ids != nil
            }
            #expect(!runs(0.45), "standing \(areStanding)")
            #expect(runs(0.6), "standing \(areStanding)")
            #expect(runs(0.45, neighbours: 12), "standing \(areStanding)")
        }
    }

    @Test("A pet collection stops at its best handful, each a different picture")
    func collectionsAreShort() {
        let frames = (0..<14).map {
            Frame(id: "pet-\($0)", second: Double($0) * 86_400, worth: 0.8,
                  axis: 0, tilt: Double($0) * 0.1)
        }
        let result = edited(frames, cluster: "occasion:subject:dog:2023M01:folded")
        #expect((3...8).contains(result.ids?.count ?? 0))
        // The same frames as an afternoon keep more: nothing caps a story.
        let story = edited(frames.enumerated().map { offset, frame in
            var other = frame; other.axis = offset; other.tilt = 0; return other
        })
        #expect(story.ids?.count == 14)
    }

    @Test("The prints find the pet the labels missed, and nobody else")
    func subjectByPrint() {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        func add(_ id: String, axis: Int, wobble: Int, label: Double?) {
            assets.append(AssetRecord(
                stableID: id, creationDate: start.addingTimeInterval(Double(assets.count))
            ))
            var vector = [Double](repeating: 0, count: 64)
            vector[axis] = 0.9
            vector[32 + wobble % 24] = 0.43
            signals[id] = VisionSignals(
                assetID: id, aestheticScore: 0.6,
                sceneLabels: label.map { [SceneLabel("dog", confidence: $0)] } ?? [],
                featureVector: vector
            )
        }
        for k in 0..<30 { add("named-\(k)", axis: 0, wobble: k, label: 0.8) }
        for k in 0..<6 { add("missed-\(k)", axis: 0, wobble: k + 40, label: nil) }
        for k in 0..<90 { add("else-\(k)", axis: 1 + k % 20, wobble: k, label: nil) }
        let keys = RecurringSubjectBudget.assetSubjectKeys(assets: assets, signals: signals)
        #expect((0..<6).allSatisfy { keys["missed-\($0)"] == "dog" })
        #expect((0..<90).allSatisfy { keys["else-\($0)"] == nil })
        // Ten examples are not enough to learn a subject from.
        let few = assets.filter { !$0.stableID.hasPrefix("named-")
            || Int($0.stableID.dropFirst(6))! < 10 }
        let shy = RecurringSubjectBudget.assetSubjectKeys(assets: few, signals: signals)
        #expect((0..<6).allSatisfy { shy["missed-\($0)"] == nil })
    }

    @Test("A library that is mostly the pet still finds the pet it was not told about")
    func subjectByPrintInAPetLibrary() {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        func add(_ id: String, axis: Int, wobble: Int, label: Double?) {
            assets.append(AssetRecord(
                stableID: id, creationDate: start.addingTimeInterval(Double(assets.count))
            ))
            var vector = [Double](repeating: 0, count: 64)
            vector[axis] = 0.9
            vector[32 + wobble % 24] = 0.43
            signals[id] = VisionSignals(
                assetID: id, aestheticScore: 0.6,
                sceneLabels: label.map { [SceneLabel("cat", confidence: $0)] } ?? [],
                featureVector: vector
            )
        }
        for k in 0..<30 { add("named-\(k)", axis: 0, wobble: k, label: 0.8) }
        for k in 0..<30 { add("missed-\(k)", axis: 0, wobble: k + 40, label: nil) }
        for k in 0..<50 { add("else-\(k)", axis: 1 + k % 20, wobble: k, label: nil) }
        let keys = RecurringSubjectBudget.assetSubjectKeys(assets: assets, signals: signals)
        #expect((0..<30).allSatisfy { keys["missed-\($0)"] == "cat" })
        #expect((0..<50).allSatisfy { keys["else-\($0)"] == nil })
    }

    /// A library of lone photographs, `pets` of them the same animal: what the
    /// feed-level rules below are asked about.
    private func library(
        others: Int, pets: Int, daysApart: Double = 1,
        peopled: Set<Int> = [], peeking: Set<Int> = [], loved: Set<Int> = [],
        sofa: Set<Int> = [], dull: Int = 0
    ) -> (names: [String], prepared: [PreparedPost], context: RankingContext,
          subjects: [String: String]) {
        let names = (0..<others).map { "other-\($0)" } + (0..<pets).map { "pet-\($0)" }
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        var worth: [String: Double] = [:]
        for (k, name) in names.enumerated() {
            let pet = k - others
            let frame = Frame(id: name, second: 0, worth: 0,
                              axis: sofa.contains(pet) ? 40 : k % 64,
                              tilt: Double(k) * 0.01)
            assets.append(AssetRecord(
                stableID: name,
                creationDate: start.addingTimeInterval(Double(k) * 86_400 * daysApart),
                mediaType: .photo, isFavorite: loved.contains(pet)
            ))
            signals[name] = VisionSignals(
                assetID: name, aestheticScore: 0.6,
                faceRects: peopled.contains(pet) ? [Self.face]
                    : peeking.contains(pet) ? [Self.halfAHead] : [],
                featureVector: frame.vector
            )
            // Every one of them good, and each pet a little better than the last.
            worth[name] = k < dull ? 0.04 : pet < 0 ? 0.80 : 0.60 + Double(pet) / 200
        }
        return (
            names, names.map { post($0, [$0], cluster: "hero:\($0)") },
            RankingContext(
                assets: assets, signals: signals, clusters: [],
                referenceDate: start.addingTimeInterval(86_400 * 4_000),
                deviceTimeZone: .gmt, worthByID: worth
            ),
            Dictionary(uniqueKeysWithValues: names.suffix(pets).map { ($0, "dog") })
        )
    }

    private func petsLeft(
        others: Int, pets: Int, peopled: Set<Int> = [], peeking: Set<Int> = [],
        loved: Set<Int> = [], sofa: Set<Int> = [], dull: Int = 0,
        backwards: Bool = false, collection: [Int] = []
    ) -> Set<Int> {
        let roll = library(
            others: others, pets: pets, peopled: peopled, peeking: peeking,
            loved: loved, sofa: sofa, dull: dull
        )
        let byID = Dictionary(
            uniqueKeysWithValues: roll.context.assets.map { ($0.stableID, $0) }
        )
        var selected = Array(roll.prepared.indices)
        if backwards { selected.reverse() }
        var prepared = roll.prepared
        // Told together, in the place of the first of them.
        if let first = collection.first {
            prepared[others + first] = post(
                "subject:dog", collection.map { roll.names[others + $0] }
            )
            selected.removeAll { collection.dropFirst().contains($0 - others) }
        }
        var descriptors = prepared.map {
            FeedRanker.storyDescriptor(
                assetIDs: $0.spec.orderedAssetIDs, lens: .day,
                assetsByID: byID, signals: roll.context.signals
            )
        }
        var sets = prepared.map { Set($0.spec.orderedAssetIDs) }
        var recipes = roll.names
        _ = FeedRanker.editPosts(
            selected: &selected, prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &sets, candidateRecipes: &recipes,
            assetsByID: byID, assetSubjectKeys: roll.subjects, looseBar: 0.7,
            context: roll.context
        )
        #expect(selected.filter { $0 < others }.count == others - dull)
        return Set(selected.filter { $0 >= others }.map { $0 - others })
    }

    @Test("A pet gets about one post in ten, and the best of them")
    func thePetIsNotTheFeed() {
        #expect(petsLeft(others: 70, pets: 20) == Set(13..<20))
        // Somebody whose library is mostly their cat came to see the cat.
        #expect(petsLeft(others: 12, pets: 20) == Set(0..<20))
        // A favourite stays, and so does the picture with somebody in it.
        #expect(petsLeft(others: 70, pets: 20, loved: [0]) == Set([0] + Array(14..<20)))
        #expect(petsLeft(others: 70, pets: 20, peopled: [1]).contains(1))
        // Pictures of the two of you leave less room for the pet alone.
        #expect(petsLeft(others: 70, pets: 20, peopled: Set(0..<6)) == Set(Array(0..<6) + Array(16..<20)))
    }

    @Test("Half a head at the edge of the picture is still a picture of the pet")
    func halfAHeadIsNobody() {
        #expect(petsLeft(others: 70, pets: 20, peeking: Set(0..<6)) == Set(13..<20))
        // Somebody whole beside the pet, and the post counts for half.
        #expect(petsLeft(others: 70, pets: 20, peopled: Set(0..<6)).isSuperset(of: 0..<6))
    }

    @Test("An evening from the months a collection tells goes before any other")
    func theCollectionToldThoseMonths() {
        // The four best evenings lie between the first and the last picture of it.
        #expect(petsLeft(others: 70, pets: 22, collection: [16, 21])
            == Set(Array(10..<16) + [16]))
        // Next to its months they are the best evenings there are.
        #expect(petsLeft(others: 70, pets: 22, collection: [16, 17])
            == Set([15, 16] + Array(18..<22) + [14]))
    }

    @Test("A picture the collection of those months shows is not a post of its own")
    func theCollectionShowsItAlready() {
        // The four plainest do not run at all. Five and seven look like the first
        // picture of the collection, and only five is from the months it tells.
        #expect(petsLeft(others: 70, pets: 8, sofa: [4, 5, 7], collection: [4, 6]) == [4, 7])
        // Another picture from those months stays, and so does everything where
        // there is little else.
        #expect(petsLeft(others: 70, pets: 8, sofa: [4, 7], collection: [4, 6]) == [4, 5, 7])
        #expect(petsLeft(others: 12, pets: 8, sofa: [4, 5, 7], collection: [4, 6])
            == [0, 1, 2, 3, 4, 5, 7])
    }

    @Test("Of many evenings on one sofa the feed keeps one")
    func theSofa() {
        // The five best are nearly one picture, and the best of them speaks for it.
        #expect(petsLeft(others: 70, pets: 20, sofa: Set(15..<20))
            == Set(Array(9..<15) + [19]))
        // Where there is room for all of them, they all stay.
        #expect(petsLeft(others: 12, pets: 20, sofa: Set(15..<20)) == Set(0..<20))
    }

    @Test("The best of a pet stay when plainer posts left the feed first")
    func thePetKeepsItsOwnWorth() {
        #expect(petsLeft(others: 80, pets: 20, dull: 10) == Set(13..<20))
        #expect(petsLeft(others: 80, pets: 20, dull: 10, backwards: true) == Set(13..<20))
    }

    /// Where the one post with somebody in it ends up, handed over just past the
    /// middle of a feed of `count` views.
    private func endOfTheFeed(count: Int) -> Int? {
        let roll = library(others: count - 1, pets: 1, peopled: [0])
        let byID = Dictionary(
            uniqueKeysWithValues: roll.context.assets.map { ($0.stableID, $0) }
        )
        var selected = Array(0..<count - 1)
        selected.insert(count - 1, at: count * 2 / 3)
        _ = FeedRanker.globalSequence(
            selected: &selected, prepared: roll.prepared,
            descriptors: roll.prepared.map {
                FeedRanker.storyDescriptor(
                    assetIDs: $0.spec.orderedAssetIDs, lens: .day,
                    assetsByID: byID, signals: roll.context.signals
                )
            },
            assetSubjectKeys: [:], assetsByID: byID,
            pageLaw: PageLaw(assetsByID: byID), context: roll.context
        )
        return selected.firstIndex(of: count - 1).map { count - $0 }
    }

    @Test("A feed somebody can finish keeps a strong post for its end, a long one does not")
    func onlyAShortFeedHasAnEnding() throws {
        #expect(try #require(endOfTheFeed(count: 40)) <= 12)
        #expect(try #require(endOfTheFeed(count: 90)) > 12)
    }

    /// Four lone pictures were chosen, the second and third do not run, and three
    /// more were turned away by the cap.
    private func seated(
        worth: [Double], told: Int? = nil, pet: Int? = nil, withdrawn: [Int] = [1, 2]
    ) -> [Int] {
        var roll = library(others: 7, pets: 0)
        for (k, name) in roll.names.enumerated() where k >= 4 {
            roll.context.worthByID[name] = worth[k - 4]
        }
        if let told {
            for index in [0, told] {
                roll.prepared[index].candidate.eventIDs = ["one-day"]
                roll.prepared[index].candidate.frameEventIDs = ["one-day"]
            }
        }
        var selected = [0, 1, 2, 3].filter { !withdrawn.contains($0) }
        var edit = FeedRanker.EditOutcome()
        edit.withdrawn = withdrawn
        seat(
            &selected, unedited: [0, 1, 2, 3], edit: edit, turnedAway: [4, 5, 6],
            prepared: &roll.prepared, subjects: pet.map { [roll.names[$0]: "dog"] } ?? [:],
            context: roll.context
        )
        return selected
    }

    private func seat(
        _ selected: inout [Int], unedited: [Int], edit: FeedRanker.EditOutcome,
        turnedAway: Set<Int> = [], chosen: [Int: [String]] = [:], tellings: [Int] = [],
        prepared: inout [PreparedPost], subjects: [String: String] = [:],
        context: RankingContext
    ) {
        let byID = Dictionary(uniqueKeysWithValues: context.assets.map { ($0.stableID, $0) })
        var descriptors = prepared.map {
            FeedRanker.storyDescriptor(
                assetIDs: $0.spec.orderedAssetIDs, lens: .day,
                assetsByID: byID, signals: context.signals
            )
        }
        var sets = prepared.map { Set($0.spec.orderedAssetIDs) }
        var recipes = prepared.map(\.candidate.id)
        _ = FeedRanker.seatTheNext(
            selected: &selected, unedited: unedited, edit: edit, turnedAway: turnedAway,
            chosen: chosen, tellings: tellings, prepared: &prepared,
            descriptors: &descriptors, candidateAssetSets: &sets,
            candidateRecipes: &recipes, assetsByID: byID, assetSubjectKeys: subjects,
            context: context
        )
    }

    /// The first of two posts was chosen for two evenings and lost the picture of the
    /// second one. Another telling holds that picture between two of other days.
    /// Returns the posts of the feed, each with its pictures.
    private func afterTheCut(
        worth: Double = 0.70, alsoShown: Bool = false, pet: Bool = false,
        chosen: Bool = true, alone: Bool = false
    ) -> [[String]] {
        var roll = library(others: 6, pets: 0)
        let names = roll.names
        for name in names[1...3] { roll.context.worthByID[name] = name == names[1] ? worth : 0.3 }
        roll.context.eventOfAsset = Dictionary(uniqueKeysWithValues: names.map { ($0, "event-\($0)") })
        // The fifth picture was taken on the evening that was cut.
        if alsoShown { roll.context.eventOfAsset[names[4]] = "event-\(names[1])" }
        roll.prepared = [
            post("two evenings", [names[0]]), post("another day", [names[4]]),
            post("the month", alone ? [names[1]] : [names[2], names[1], names[3]]),
        ]
        var selected = [0, 1]
        var edit = FeedRanker.EditOutcome()
        edit.postBar = 0.52
        seat(
            &selected, unedited: [0, 1], edit: edit,
            chosen: chosen ? [0: [names[0], names[1]], 1: [names[4]]] : [:],
            tellings: [0, 1, 2],
            prepared: &roll.prepared, subjects: pet ? [names[1]: "dog"] : [:],
            context: roll.context
        )
        return selected.map { roll.prepared[$0].spec.orderedAssetIDs }
    }

    @Test("A moment its post was cut out of is told by another telling, where it stood")
    func aLostMomentIsHeardAgain() {
        #expect(afterTheCut() == [["other-0"], ["other-1"], ["other-4"]])
        // Nobody chose it, and its story was refused for another picture.
        #expect(afterTheCut(chosen: false) == [["other-0"], ["other-4"], ["other-1"]])
    }

    @Test("A lost moment stays away when it is told, plain, or only the pet again")
    func aLostMomentMayStayLost() {
        let asItWas = [["other-0"], ["other-4"]]
        #expect(afterTheCut(alsoShown: true) == asItWas)
        #expect(afterTheCut(worth: 0.45) == asItWas)
        #expect(afterTheCut(pet: true) == asItWas)
        // A lone picture nobody chose waits for a seat.
        #expect(afterTheCut(chosen: false, alone: true) == asItWas)
    }

    @Test("A post claims the moments it shows, and a page of loose ends still claims none")
    func aPostAnswersForWhatItShows() {
        var roll = library(others: 3, pets: 0)
        roll.context.eventOfAsset = ["other-0": "a", "other-1": "b", "other-2": "c"]
        var prepared = [post("cut", ["other-0"]), post("whole", ["other-1", "other-2"]),
                        post("loose", ["other-2"])]
        prepared[0].spec.provenance.eventIDs = ["a", "b"]
        prepared[1].spec.provenance.eventIDs = ["b", "c"]
        FeedRanker.claimWhatIsShown(
            selected: [0, 1, 2], prepared: &prepared, context: roll.context
        )
        #expect(prepared.map(\.spec.provenance.eventIDs) == [["a"], ["b", "c"], nil])
    }

    @Test("The seat of a plain lone picture goes to the best one that was turned away")
    func theNextInLine() {
        #expect(seated(worth: [0.70, 0.90, 0.80]) == [0, 5, 6, 3])
        // One seat, one picture; and no seat, none.
        #expect(seated(worth: [0.70, 0.90, 0.80], withdrawn: [2]) == [0, 1, 5, 3])
        #expect(seated(worth: [0.70, 0.90, 0.80], withdrawn: []) == [0, 1, 2, 3])
    }

    @Test("A seat stays empty before it goes to a plain picture, a told day or a pet")
    func nobodyInLine() {
        #expect(seated(worth: [0.30, 0.50, 0.40]) == [0, 3])
        #expect(seated(worth: [0.30, 0.90, 0.40], told: 5) == [0, 3])
        #expect(seated(worth: [0.30, 0.90, 0.40], pet: 5) == [0, 3])
    }

    /// Which of ten lone portraits opens the feed, when the sixth is different.
    private func opensOnTheSixth(
        worth: Double = 0.8, look: Double = 0.6, company: Int = 1
    ) -> Bool {
        let names = (0..<10).map { "p\($0)" }
        var signals: [String: VisionSignals] = [:]
        for (k, name) in names.enumerated() {
            signals[name] = VisionSignals(
                assetID: name, aestheticScore: k == 5 ? look : 0.6,
                faceRects: (0..<(k == 5 ? company : 1)).map {
                    NormalizedRect(x: 0.05 + Double($0) * 0.3, y: 0.3, width: 0.2, height: 0.2)
                },
                featureVector: Frame(id: name, second: 0, worth: 0, axis: k * 3).vector
            )
        }
        let assets = names.enumerated().map { k, name in
            AssetRecord(
                stableID: name,
                creationDate: start.addingTimeInterval(Double(k) * 86_400 * 40)
            )
        }
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        var selected = Array(names.indices)
        _ = FeedRanker.arrangeStorefront(
            selected: &selected, prepared: names.map { post($0, [$0]) },
            assetsByID: byID, assetSubjectKeys: [:], pageLaw: PageLaw(assetsByID: byID),
            context: RankingContext(
                assets: assets, signals: signals, clusters: [], deviceTimeZone: .gmt,
                worthByID: Dictionary(uniqueKeysWithValues: names.enumerated().map {
                    ($1, $0 == 5 ? worth : 0.8)
                })
            )
        )
        return selected.first == 5
    }

    @Test("Between equals the better made picture and the fuller table come first")
    func whatStopsAReader() {
        #expect(!opensOnTheSixth())
        #expect(opensOnTheSixth(look: 0.9))
        #expect(opensOnTheSixth(company: 3))
        // Neither makes up for a picture nobody would stop at.
        #expect(!opensOnTheSixth(worth: 0.4, look: 0.9))
        #expect(!opensOnTheSixth(worth: 0.4, company: 3))
    }

    @Test("A strong lone picture may follow another one, an equal one waits for a story")
    func lonePicturesInARow() {
        let before = (0..<10).map {
            card(0.9, day: "z\($0)", solo: $0 % 2 == 1, look: $0 + 9)
        }
        let story = card(0.70, day: "a", look: 0)
        #expect(order(
            [story, card(0.86, day: "b", solo: true, look: 1)], after: before, slots: 1
        ) == [1])
        #expect(order(
            [story, card(0.76, day: "b", solo: true, look: 1)], after: before, slots: 1
        ) == [0])
    }

    @Test("Every post of a feed is arranged, however long it is")
    func allOfItIsArranged() {
        func front(_ count: Int) -> Int {
            let roll = library(others: count, pets: 0)
            let byID = Dictionary(
                uniqueKeysWithValues: roll.context.assets.map { ($0.stableID, $0) }
            )
            var selected = Array(roll.prepared.indices)
            return FeedRanker.arrangeStorefront(
                selected: &selected, prepared: roll.prepared, assetsByID: byID,
                assetSubjectKeys: [:], pageLaw: PageLaw(assetsByID: byID),
                context: roll.context
            ).slots
        }
        #expect(front(2) == 0)
        #expect(front(12) == 12)
        #expect(front(1_000) == 1_000)
    }

    @Test("Two posts of one pet are never neighbours")
    func petsKeepTheirDistance() {
        let roll = library(others: 34, pets: 6)
        let byID = Dictionary(
            uniqueKeysWithValues: roll.context.assets.map { ($0.stableID, $0) }
        )
        // Handed over side by side, in the middle of the feed.
        var selected = Array(0..<17) + Array(34..<40) + Array(17..<34)
        let before = selected
        _ = FeedRanker.globalSequence(
            selected: &selected, prepared: roll.prepared,
            descriptors: roll.prepared.map {
                FeedRanker.storyDescriptor(
                    assetIDs: $0.spec.orderedAssetIDs, lens: .day,
                    assetsByID: byID, signals: roll.context.signals
                )
            },
            assetSubjectKeys: roll.subjects, assetsByID: byID,
            pageLaw: PageLaw(assetsByID: byID), context: roll.context
        )
        #expect(Set(selected) == Set(before))
        let at = selected.indices.filter { selected[$0] >= 34 }
        #expect(zip(at, at.dropFirst()).allSatisfy { $1 - $0 > 2 }, "\(at)")
    }

    @Test("The monthly limit on a pet sees the photographs the labels missed")
    func theBudgetSeesEveryPet() {
        // Eighteen lone photographs over nine months, not one of them labelled.
        let roll = library(others: 0, pets: 18, daysApart: 15)
        func stamps(_ keys: [String: String]) -> [String: SubjectStamp] {
            RecurringSubjectBudget.stamps(
                retained: [], prepared: roll.prepared, assets: roll.context.assets,
                signals: roll.context.signals, subjectKeys: keys,
                timeZone: .gmt, configuration: .default
            )
        }
        #expect(stamps([:]).isEmpty)
        #expect(stamps(roll.subjects).values.filter { $0.key == "dog" }.count > 12)
    }

    @Test("A photograph no story claims earns its own post on looks, a clip never")
    func strayPhotographs() {
        let assets = [
            AssetRecord(stableID: "good", creationDate: start),
            AssetRecord(stableID: "plain", creationDate: start),
            AssetRecord(stableID: "unseen", creationDate: start),
            AssetRecord(stableID: "clip", creationDate: start, mediaType: .video, duration: 8),
        ]
        var context = PostGenerationContext(assets: assets, signals: [:])
        context.worthinessByID = ["good": 0.7, "plain": 0.5, "clip": 0.9]
        #expect(assets.filter {
            PostCandidateGenerator.strayIsAPost($0, context: context)
        }.map(\.stableID) == ["good"])
    }

    @Test("A library of forty photographs is checked for repeats like any other")
    func aSmallLibraryRepeatsItselfToo() {
        let frames = [
            Frame(id: "a", second: 0, worth: 0.8, axis: 0),
            Frame(id: "b", second: 40, worth: 0.7, axis: 0, tilt: 0.3),
            Frame(id: "c", second: 900, worth: 0.8, axis: 4),
            Frame(id: "d", second: 1_800, worth: 0.8, axis: 6),
            Frame(id: "e", second: 2_700, worth: 0.8, axis: 8),
        ]
        let result = edited(frames, neighbours: 12)
        #expect(result.ids.map(Set.init) == ["a", "c", "d", "e"])
    }

    @Test("Without the interest head the editor changes nothing")
    func noHeadNoEdit() {
        let ids = ["x", "y"]
        var prepared = [post("p", ids)]
        var selected = [0]
        var descriptors: [StoryDescriptor] = []
        var sets: [Set<String>] = [Set(ids)]
        var recipes = ["r"]
        _ = FeedRanker.editPosts(
            selected: &selected, prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &sets, candidateRecipes: &recipes,
            assetsByID: [:], looseBar: 0.7,
            context: RankingContext(assets: [], signals: [:], clusters: [])
        )
        #expect(prepared[0].spec.orderedAssetIDs == ids && selected == [0])
    }
}

/// The app and the Mac tools must judge a photograph with the same model.
@Suite("The interest head")
struct InterestHeadTests {
    @Test("The bundled head loads, and is the size the pipeline feeds it")
    func bundledHead() throws {
        let loaded = ShippedInputs.interestHead(environment: [:])
        let head = try #require(loaded.value)
        #expect(loaded.isShipped)
        let asset = AssetRecord(stableID: "a", creationDate: .distantPast)
        let signal = VisionSignals(
            assetID: "a", aestheticScore: 0.5,
            featureVector: [Double](repeating: 0.01, count: 768)
        )
        let score = head.probability(
            embedding: signal.featureVector,
            scalars: JunkProbe.assetScalars(asset: asset, signal: signal)
        )
        #expect(score.map { $0 > 0 && $0 < 1 } == true)
    }

    @Test("Turning it off, or pointing at nothing, says so out loud")
    func loudWhenMissing() {
        let off = ShippedInputs.interestHead(environment: ["REPLAY_WORTHINESS": ""])
        #expect(off.value == nil && !off.isShipped && off.banner.contains("DISABLED"))
        let lost = ShippedInputs.interestHead(
            environment: ["REPLAY_WORTHINESS": "/nowhere/at/all.json"]
        )
        #expect(lost.value == nil && !lost.isShipped && lost.banner.contains("FAILED"))
    }

    @Test("The app hands both heads to the pipeline")
    func theAppLoadsIt() throws {
        let head = JunkProbe(weights: [1, 2], bias: 0)
        let configuration = TunedProfile.configuration(probe: nil, interest: head)
        #expect(configuration.worthinessProbe != nil)
        let source = try String(
            contentsOf: URL(fileURLWithPath: "ReplayApp/AppModel.swift"), encoding: .utf8
        )
        #expect(source.contains("interest: bundledHead(\"InterestHead.weights\")"))
        let project = try String(
            contentsOf: URL(fileURLWithPath: "Replay.xcodeproj/project.pbxproj"),
            encoding: .utf8
        )
        #expect(project.contains("InterestHead.weights.json in Resources"))
    }
}
