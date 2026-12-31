#if DEBUG
import Foundation
import ReplayCore
import simd
import SwiftUI
import Testing
@testable import Replay

/// The photograph that closes into its light: where the light is, what stands
/// beside it, and who can do it at all.
@Suite("A place on the earth") @MainActor
struct PlaceOnEarthTests {
    private nonisolated static let lisbon = Coordinate(latitude: 38.72, longitude: -9.14)
    private static let sintra = Coordinate(latitude: 38.80, longitude: -9.38)
    private static let kyoto = Coordinate(latitude: 35.01, longitude: 135.77)
    private static let day = Date(timeIntervalSince1970: 1_700_000_000)

    private func record(
        _ id: String, _ place: Coordinate?, daysLater: Double = 0, _ kind: MediaType = .photo
    ) -> AssetRecord {
        AssetRecord(
            stableID: id, creationDate: Self.day + daysLater * 86_400,
            coordinate: place, mediaType: kind
        )
    }

    private func post(_ assetIDs: [String], place: String = "Lisbon", date: String = "A day") -> PostSpec {
        PostSpec(
            id: assetIDs.joined(), archetype: .photoDump, orderedAssetIDs: assetIDs,
            cropRects: [:], headline: place, subhead: date, trackID: "track", seed: 1,
            provenance: PostProvenance(lens: .hero, clusterID: "cluster", candidateID: "candidate"),
            cohesionScore: 1
        )
    }

    private func model(
        _ records: [AssetRecord], _ posts: [PostSpec],
        edit: (inout PersistedReplayState) -> Void = { _ in }
    ) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        state.checkpoint.lastCompletedAt = .now
        state.assets = records
        state.feedState.queue = posts
        edit(&state)
        model.replacePersistedStateForTesting(state)
        return model
    }

    // MARK: The words

    private func words(
        _ records: [AssetRecord], isWhole: Bool = true, isTown: Bool = true
    ) -> String {
        PlaceLight.words(for: records, isWhole: isWhole, isTown: isTown)
    }

    @Test("A place seen once says its day, and one seen for years says the years")
    func days() {
        let once = [record("a", Self.lisbon), record("b", Self.lisbon)]
        #expect(words(once) == "2 photos, \(SpokenDate.day(Self.day))")
        #expect(words([once[0]]) == "1 photo, \(SpokenDate.day(Self.day))")
        let often = once + [record("c", Self.lisbon, daysLater: 800, .video)]
        #expect(words(often) == "3 photos and videos, 2023 to 2026")
        #expect(words([often[0], record("d", Self.lisbon, daysLater: 20)]) == "2 photos, 2023")
    }

    @Test("What is not certain is not said")
    func careful() {
        let often = [record("a", Self.lisbon), record("b", Self.lisbon, daysLater: 800)]
        #expect(words(often, isWhole: false) == "2 photos", "no years while more can come")
        #expect(words(often, isTown: false) == "2 photos nearby, 2023 to 2026")
        var lost = often
        lost[0].creationDate = Date(timeIntervalSince1970: 0)
        #expect(words(lost) == "2 photos")
    }

    @Test("What was taken in the next town is not said to be from this one")
    func nextTown() throws {
        let here = [record("a", Self.lisbon), record("b", Self.lisbon)]
        func words(with other: [AssetRecord]) throws -> String {
            try #require(PlaceLight(
                of: "a", among: here + other, isWhole: true, isTown: true
            )).words
        }
        #expect(try words(with: []) == "2 photos, \(SpokenDate.day(Self.day))")
        #expect(
            try words(with: [record("c", Self.sintra)])
                == "3 photos nearby, \(SpokenDate.day(Self.day))"
        )
    }

    /// The same numbers at every run.
    private struct Dice: RandomNumberGenerator {
        var state: UInt64 = 7
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }

    @Test("Without \"nearby\", the number is that of the photographs from this town")
    func numberOfATown() throws {
        var dice = Dice()
        func near(_ place: Coordinate, _ degrees: Double) -> Coordinate {
            Coordinate(
                latitude: place.latitude + .random(in: -degrees...degrees, using: &dice),
                longitude: place.longitude + .random(in: -degrees...degrees, using: &dice)
            )
        }
        var said = 0
        for _ in 0..<300 {
            // Towns in the open sea, some of them next door to each other.
            let towns = (0..<Int.random(in: 1...4, using: &dice)).map { _ in
                near(Coordinate(latitude: 12, longitude: -38), 0.4)
            }
            let records = (0..<Int.random(in: 2...30, using: &dice)).map { index in
                record("\(index)", near(towns.randomElement(using: &dice) ?? towns[0], 0.01))
            }
            let words = try #require(PlaceLight(
                of: "0", among: records, isWhole: true, isTown: true
            )).words
            guard !words.contains("nearby"), let here = records[0].coordinate else { continue }
            said += 1
            let fromHere = records.count {
                ReplayGeography.distanceKilometers(from: here, to: $0.coordinate ?? here) <= 5.1
            }
            #expect(words.hasPrefix("\(fromHere) photo"), "\(words)")
        }
        #expect(said > 50, "\(said)")
    }

    @Test("Here is what the light stands for, without what the reader has hidden")
    func here() async throws {
        let records = [
            record("a", Self.lisbon), record("b", Self.sintra, daysLater: 1),
            record("c", Self.kyoto), record("d", nil), record("e", Self.lisbon),
            record("f", Self.lisbon), record("g", Self.lisbon, daysLater: -900),
        ]
        let one = post(["a"]), story = post(["f", "a"])
        let model = model(records, [one]) {
            $0.feedState.hiddenAssetIDs = ["e"]
            $0.feedState.readerChoices.hide(
                HiddenChoice(post: story, hiddenAt: .now, isStory: true)
            )
        }
        let light = try #require(await model.placeLight(of: one, page: 0))
        #expect(light.words.hasPrefix("3 photos nearby, "), "\(light.words)")
        #expect(light.survey.lights.count == 4, "the far one is lit too, the hidden ones are not")
        #expect(light.survey.places.count == 1)
    }

    @Test("Under the way between two towns the photographs of one are not said to be of both")
    func way() async throws {
        var one = post(["a", "b"])
        one.captionInputs = CaptionInputs(
            startDate: Self.day, endDate: Self.day, season: .autumn, assetCount: 2, route: ["Lisbon", "Kyoto"]
        )
        let model = model([record("a", Self.lisbon), record("b", Self.kyoto)], [one])
        let light = try #require(await model.placeLight(of: one, page: 0))
        #expect(light.words == "1 photo nearby, \(SpokenDate.day(Self.day))")
    }

    @Test("While the library is still being read it says no years")
    func reading() async throws {
        let one = post(["a"])
        let model = model([record("a", Self.lisbon)], [one]) {
            $0.checkpoint.lastCompletedAt = nil
        }
        let light = try #require(await model.placeLight(of: one, page: 0))
        #expect(light.words == "1 photo nearby")
    }

    // MARK: Who can

    @Test("Only a post whose caption names a place that is known leads to the earth")
    func which() {
        let records = [
            record("a", Self.lisbon), record("b", nil), record("c", Self.kyoto),
            record("d", Self.sintra),
        ]
        let model = model(records, [])
        #expect(model.photographOnEarth(of: post(["a"]), page: 0) == "a")
        #expect(model.photographOnEarth(of: post(["b"]), page: 0) == nil, "nobody knows where it was")
        #expect(model.photographOnEarth(of: post(["a"], date: ""), page: 0) == nil, "only a date is there")
        #expect(model.photographOnEarth(of: post(["gone"]), page: 0) == nil)
        #expect(
            model.photographOnEarth(of: post(["c", "b", "a", "d"]), page: 0) == "a",
            "where most of its photographs are"
        )
    }

    @Test("The words can be hit with a thumb, and only the words")
    func thumb() {
        let button = CaptionButton()
        #expect(!button.contains(.zero))
        button.stand(at: CGRect(x: 16, y: 800, width: 120, height: 34))
        #expect(button.contains(CGPoint(x: 20, y: 795.5)))
        #expect(button.contains(CGPoint(x: 135, y: 838.5)))
        #expect(!button.contains(CGPoint(x: 137, y: 817)))
        #expect(!button.contains(CGPoint(x: 60, y: 794)))
    }

    // MARK: The light

    /// Where a place is on the stage, 0 being its middle and 1 its edge.
    private func onStage(_ place: SIMD3<Float>, _ globe: GlobeModel) -> SIMD2<Float> {
        let at = globe.projectionMatrix(aspect: 0.64) * globe.modelView * SIMD4(place, 1)
        return SIMD2(at.x, at.y) / at.w
    }

    @Test("The circle ends on the light, wherever on the earth that is", arguments: [
        lisbon, Coordinate(latitude: 89.9, longitude: 30), Coordinate(latitude: -90, longitude: 0),
        Coordinate(latitude: -17, longitude: 179.99), Coordinate(latitude: 66, longitude: -180),
    ])
    func middle(_ place: Coordinate) throws {
        // Thirty other lights all around it, and photographs of its own beside it.
        let around = (0..<30).map { index in
            record("n\(index)", Coordinate(
                latitude: min(90, max(-90, place.latitude + Double(index % 6) * 0.45 - 1)),
                longitude: min(180, max(-180, place.longitude + Double(index / 6) * 0.6 - 1.2))
            ))
        }
        let light = try #require(PlaceLight(
            of: "it", among: around + [record("it", place)], isWhole: true, isTown: true
        ))
        var drawn = GlobeLights(light.survey.lights)
        drawn.showAll()
        let globe = GlobeModel()
        var now = 100.0
        globe.clock = { now }
        globe.show(light.survey)
        globe.stand(overLatitude: light.latitude, longitude: light.longitude)
        #expect(globe.clusterIndex(near: place.latitude, longitude: place.longitude) == 0)
        let nearest = try #require(drawn.drawn.map(\.place).min {
            simd_length(onStage($0, globe)) < simd_length(onStage($1, globe))
        })
        #expect(simd_length(onStage(nearest, globe)) < 0.001)
        // Out, where it stays by itself, and never away from the middle.
        globe.flyToOverview(duration: 1)
        for _ in 0..<600 {
            now += 1 / 60
            globe.advance(to: now, dt: 1 / 60)
            #expect(simd_length(onStage(nearest, globe)) < 0.001)
        }
        #expect(abs(globe.distance - GlobeModel.overviewDistance) < 0.001)
        #expect(globe.lean == 0)
    }

    @Test("The others stand at half their strength beside the light of the photograph")
    func others() {
        let places = [Self.lisbon, Self.kyoto].map {
            GlobePainter.place(latitude: $0.latitude, longitude: $0.longitude)
        }
        var lights = GlobeLights(places)
        lights.showAll()
        var visited = lights.drawn, awaited = lights.drawn
        GlobeLights.swell(&visited, by: 1, at: places[0], others: 0.5)
        #expect(visited.map(\.on) == [1, 0.5])
        #expect(visited[0].weight > visited[1].weight)
        GlobeLights.swell(&awaited, by: 1, at: places[0])
        #expect(awaited.map(\.on) == [1, 1], "in the wait they all shine")
    }

    @Test("The light in a library of sixty thousand is found while the finger lifts")
    func large() throws {
        let records = (0..<60_000).map { index in
            record("\(index)", Coordinate(
                latitude: -60 + Double(index % 1_200) * 0.1,
                longitude: -180 + Double(index % 700) * 0.5
            ), daysLater: Double(index) / 20)
        }
        let clock = ContinuousClock()
        var light: PlaceLight?
        let took = clock.measure {
            light = PlaceLight(of: "41234", among: records, isWhole: true, isTown: true)
        }
        print("sixty thousand took \(took)")
        #expect(light != nil)
        #expect(took < .seconds(5), "\(took), and this build is not optimised")
    }

    @Test("An earth that was turned stays where it was left, and comes back to its light")
    func turned() {
        let globe = GlobeModel()
        var now = 100.0
        globe.clock = { now }
        func wait(_ seconds: Double) {
            for _ in 0..<Int(seconds * 60) {
                now += 1 / 60
                globe.advance(to: now, dt: 1 / 60)
            }
        }
        globe.stand(overLatitude: 88, longitude: 170)
        globe.flyToOverview(duration: 1)
        wait(1.1)
        globe.turn(by: CGSize(width: 0.1, height: 0), stageHeight: 600)
        #expect(globe.viewLatitude == 88, "no jump away from the pole")
        globe.turn(by: CGSize(width: -200, height: -300), stageHeight: 600)
        globe.letGo(at: CGSize(width: -300, height: 0), stageHeight: 600)
        wait(4)
        let left = (globe.viewLatitude, globe.spinLongitude)
        #expect(left.0 < 60)
        wait(20)
        #expect(abs(globe.viewLatitude - left.0) < 0.1 && abs(globe.spinLongitude - left.1) < 0.1)
        globe.fly(toLatitude: 88, longitude: 170, duration: 0.9)
        wait(1)
        #expect(globe.viewLatitude == 88)
        #expect(cos((globe.spinLongitude - 170) * .pi / 180) > 0.9999)
    }

    @Test("A finger that turns it at once does not keep the camera down there")
    func turnedAtOnce() {
        let globe = GlobeModel()
        var now = 100.0
        globe.clock = { now }
        func frame(turning: CGFloat = 0) {
            now += 1 / 60
            globe.advance(to: now, dt: 1 / 60)
            if turning != 0 { globe.turn(by: CGSize(width: turning, height: 0), stageHeight: 600) }
        }
        globe.stand(overLatitude: 40, longitude: 10)
        globe.flyToOverview(duration: 1)
        for _ in 0..<12 { frame() }
        var before = globe.distance
        for _ in 0..<20 {
            frame(turning: 5)
            #expect(globe.distance > before, "it goes on drawing back")
            before = globe.distance
        }
        let turned = globe.spinLongitude
        #expect(turned < 5, "and the ground follows the finger")
        globe.letGo(at: CGSize(width: 300, height: 0), stageHeight: 600)
        for _ in 0..<60 { frame() }
        #expect(globe.distance == GlobeModel.overviewDistance && globe.lean == 0)
        #expect(globe.spinLongitude < turned - 1, "and it glides")
        // From close by, where it stood still, a finger brings all of it.
        globe.stand(overLatitude: 40, longitude: 10)
        for _ in 0..<60 { frame() }
        #expect(globe.distance == GlobeModel.flightDistance, "never by itself")
        for _ in 0..<70 { frame(turning: 1) }
        #expect(globe.distance == GlobeModel.overviewDistance && globe.lean == 0)
        // Told to go back it does, whoever holds it.
        globe.turn(by: CGSize(width: 5, height: 0), stageHeight: 600)
        globe.fly(toLatitude: 40, longitude: 10, duration: 0.9)
        for _ in 0..<60 { frame() }
        #expect(globe.viewLatitude == 40 && globe.distance == GlobeModel.flightDistance)
    }

    // MARK: There and back

    private func until(_ isTrue: () -> Bool) async throws {
        for _ in 0..<300 where !isTrue() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(isTrue())
    }

    @Test("It closes, stands and opens again on the same page of the same post")
    func thereAndBack() async throws {
        let one = post(["a", "b"])
        let model = model([record("a", Self.lisbon), record("b", Self.lisbon)], [one])
        model.recordCarouselPage(1, for: one.id)
        let look = FeedLook()
        look.showOnTheEarth(one, of: .feed, in: model)
        #expect(look.isAway)
        #expect(look.visit?.words == nil && look.showsTop)
        try await until { look.visit?.stage == .standing }
        #expect(look.visit?.isShut == true)
        #expect(look.visit?.words?.hasPrefix("2 photos nearby") == true)
        #expect(look.visit?.globe.distance == GlobeModel.flightDistance, "as near as it closed")
        look.visit?.open()
        try await until { look.visit?.stage == .opening }
        #expect(!look.isAway, "the feed answers while the photograph still grows")
        try await until { look.visit == nil }
        #expect(model.carouselPage(for: one.id) == 1)
    }

    /// The ring with its way out goes with the photograph.
    @Test("What was being sent is not sent from the earth")
    func endsAShare() async throws {
        let one = post(["a"])
        let model = model([record("a", Self.lisbon)], [one])
        let look = FeedLook()
        model.sharing = ActiveShare(postID: one.id, page: 0)
        look.showOnTheEarth(one, of: .feed, in: model)
        #expect(model.sharing == nil)
        look.visit?.end()
    }

    @Test("An earth that was turned flies back before anything opens")
    func fliesBack() async throws {
        let one = post(["a"])
        let model = model([record("a", Self.lisbon)], [one])
        let look = FeedLook()
        look.showOnTheEarth(one, of: .feed, in: model)
        let visit = try #require(look.visit)
        try await until { visit.stage == .standing }
        visit.globe.turn(by: CGSize(width: 40, height: 0), stageHeight: 600)
        visit.open()
        try await until { visit.stage == .returning }
        #expect(visit.isShut && look.isAway)
        try await until { look.visit == nil }
    }

    @Test("The top stands for as long as the earth does")
    func top() async throws {
        let one = post(["a"])
        let model = model([record("a", Self.lisbon)], [one])
        for wasThere in [true, false] {
            let look = FeedLook()
            if !wasThere { look.leaveTop() }
            look.showOnTheEarth(one, of: .feed, in: model)
            #expect(look.showsTop)
            try await until { look.visit?.stage == .standing }
            #expect(look.showsTop)
            look.visit?.open()
            try await until { look.visit?.stage == .opening }
            #expect(look.showsTop == wasThere, "and it is as it was with the photograph")
            look.visit?.end()
        }
    }

    @Test("The hint takes only the place of the date, and goes over into what is there")
    func hint() async throws {
        let one = post(["a"])
        let model = model([record("a", Self.lisbon)], [one])
        let look = FeedLook()
        look.messages.say(.place)
        #expect(PagerState(kind: .feed).message(of: look) == nil, "no glass over the name")
        look.showOnTheEarth(one, of: .feed, in: model)
        #expect(look.messages.current == nil)
        #expect(look.visit?.words == FeedMessage.place.words)
        try await until { look.visit?.words?.hasPrefix("1 photo") == true }
        look.visit?.end()
    }

    @Test("A tap while it closes turns it round, and one while it opens closes it again")
    func turnsRound() async throws {
        let one = post(["a"])
        let model = model([record("a", Self.lisbon)], [one])
        let look = FeedLook()
        look.showOnTheEarth(one, of: .feed, in: model)
        let visit = try #require(look.visit)
        try await until { visit.isShut }
        visit.open()
        try await until { visit.stage == .opening }
        #expect(!visit.isShut && visit.ticks == 0)
        look.showOnTheEarth(one, of: .feed, in: model)
        #expect(look.visit === visit && visit.stage == .closing)
        try await until { visit.stage == .standing }
        visit.end()
        #expect(look.visit == nil && !look.isAway)
    }

    /// Of the pages on the glass only the one in front of the reader. A second tap half
    /// way finds it as small as it is just then.
    @Test("The photograph grows and shrinks with the circle it is seen through")
    func photographInTheCircle() async throws {
        let window = UIWindow(windowScene: try #require(PageSnapshot.scene))
        let root = UIViewController()
        window.rootViewController = root
        window.isHidden = false
        defer { window.isHidden = true }
        let glass = window.bounds, centre = GlobeStage.centre
        let page = PagerPageCell(frame: glass)
        let next = PagerPageCell(frame: glass.offsetBy(dx: 0, dy: glass.height))
        root.view.addSubview(page)
        root.view.addSubview(next)
        let earth = IrisController(role: .hole, isOpen: true, centre: centre, content: Color.black)
        earth.closeUp = try #require(CloseUp(
            on: CGRect(x: glass.midX - 60, y: glass.midY, width: 120, height: 140), in: glass,
            centre: CGPoint(x: glass.width * centre.x, y: glass.height * centre.y)
        ))
        root.addChild(earth)
        earth.view.frame = glass
        root.view.addSubview(earth.view)
        earth.didMove(toParent: root)
        window.layoutIfNeeded()

        func sizes() throws -> [CGFloat] {
            let zoom = page.layer.animation(forKey: "closeUp") as? CAKeyframeAnimation
            return try #require(zoom?.values as? [CATransform3D]).map(\.m11)
        }
        // On a busy Mac the moment half way can be missed.
        for _ in 0..<20 {
            page.layer.removeAllAnimations()
            earth.set(isOpen: false, fades: false)
            let closing = try sizes()
            #expect(closing.first == 1 && closing.last! < 0.05)
            #expect(zip(closing, closing.dropFirst()).allSatisfy { $0 >= $1 })
            #expect(next.layer.animation(forKey: "closeUp") == nil)
            var now = CGFloat(1)
            for _ in 0..<60 where now > 0.6 {
                try await Task.sleep(for: .milliseconds(5))
                now = page.layer.presentation()?.transform.m11 ?? 1
            }
            earth.set(isOpen: true, fades: false)
            guard now > 0.2, now < 0.6 else { continue }
            let opening = try sizes()
            #expect(abs(opening[0] - now) < 0.12, "\(now)")
            #expect(opening.last == 1)
            return
        }
        Issue.record("never seen half way")
    }
}
#endif
