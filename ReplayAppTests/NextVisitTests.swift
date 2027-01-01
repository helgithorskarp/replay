#if DEBUG
import os
import ReplayCore
import XCTest
@testable import Replay

/// The visit after the first one. What somebody met in part while their library was looked at
/// for the first time is told whole then, once, and until then nothing moves.
@MainActor
final class NextVisitTests: XCTestCase {
    private let hour: TimeInterval = 3_600
    private let days = 12

    override func setUp() async throws { DeferredFetchGate.shared.pretended = Self.home }

    override func tearDown() async throws {
        DeferredFetchGate.shared.pretended = nil
        UserDefaults.standard.removeObject(forKey: AppModel.resumePostIDDefaultsKey)
        UserDefaults.standard.removeObject(forKey: AppModel.openingDefaultsKey)
    }

    private static let home = DeferredFetchGate.Reading(
        hasUnmeteredNetwork: true, hasExternalPower: false, hasEnoughBattery: true
    )
    private static let charging = DeferredFetchGate.Reading(
        hasUnmeteredNetwork: true, hasExternalPower: true, hasEnoughBattery: true
    )
    private static let underground = DeferredFetchGate.Reading(
        hasUnmeteredNetwork: false, hasExternalPower: false, hasEnoughBattery: true
    )

    /// Twelve days of six photographs, each of something else. The first two of each day were
    /// looked at when somebody came to the first posts, and the others after that.
    private func makeModel(met: Int = 2) async throws -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        model.vision = VisionAdapter(reader: WordReader { _, _ in [] }, isInBackground: { false })
        model.musicLibrary = try MusicLibrary.load()
        // How much a picture is worth is read from its whole print. Those of one day look
        // related, and all of them are good.
        let probes = model.makePipelineInput().configuration
        let worth = try XCTUnwrap(probes.worthinessProbe).weights
        let junk = try XCTUnwrap(probes.junkProbe).weights
        best = (0..<768).sorted { worth[$0] - junk[$0] > worth[$1] - junk[$1] }
        var state = PersistedReplayState()
        for day in 0..<days { for index in 0..<6 { add("\(day)-\(index)", to: &state) } }
        state.assets.sort { $0.creationDate < $1.creationDate }
        let signals = state.signals, looked = state.checkpoint.scoredAssetIDs
        func isEarly(_ id: String) -> Bool { id.hasSuffix("-0") || id.hasSuffix("-1") }
        state.signals = signals.filter { isEarly($0.key) }
        state.checkpoint.scoredAssetIDs = looked.filter(isEarly)
        state.checkpoint.lastCompletedAt = .now
        model.replacePersistedStateForTesting(state)
        let made = await model.rebuiltFeed(readingThrough: .max, passGen: model.passGeneration)
        state = model.persisted
        state.signals = signals
        state.checkpoint.scoredAssetIDs = looked
        state.feedState = try XCTUnwrap(made).state
        // By their days, and with names a test can say.
        state.feedState.queue = try (0..<days).map { day in
            var post = try XCTUnwrap(state.feedState.queue.first { $0.orderedAssetIDs.contains("\(day)-0") })
            XCTAssertEqual(post.orderedAssetIDs.sorted(), ["\(day)-0", "\(day)-1"])
            post.id = "early-\(day)"
            return post
        }
        state.checkpoint.walls = PipelineRules.walls
        state.checkpoint.lastCompletedAt = nil
        var reveal = StreamingRevealState()
        reveal.isOpen = met > 0
        reveal.revealedPostIDs = state.feedState.queue.map(\.id)
        reveal.seenDepth = met
        state.feedState.streamingReveal = reveal
        model.replacePersistedStateForTesting(state)
        for (at, post) in state.feedState.queue.prefix(met).enumerated() {
            model.didShowPost(id: post.id, previousID: at > 0 ? state.feedState.queue[at - 1].id : nil)
        }
        // As the first pass ends (`PassTests` has the pass).
        model.noteWhatWasMetInPart()
        model.completePassForTesting()
        rest(model)
        return model
    }

    /// Whatever a model does by itself ends with the test.
    private func rest(_ model: AppModel) {
        addTeardownBlock { @MainActor in
            model.passGeneration &+= 1
            model.refillTask?.cancel()
            model.pendingSaveTask?.cancel()
            model.pendingReaderSave?.cancel()
            model.passWatchdogTask?.cancel()
        }
    }

    private var best: [Int] = []

    private func add(_ id: String, to state: inout PersistedReplayState) {
        let parts = id.split(separator: "-").compactMap { Int($0) }
        var look = [Double](repeating: 0, count: 768)
        look[best[parts[0]]] = 0.74
        look[best[days + 7 * parts[0] + parts[1]]] = 0.67
        let noon = Calendar.current.startOfDay(for: .now)
            .addingTimeInterval((12 - (500 + 9 * Double(parts[0])) * 24) * hour)
        state.assets.append(AssetRecord(
            stableID: id, creationDate: noon.addingTimeInterval(Double(parts[1]) * 1_200),
            mediaType: .photo, pixelWidth: 3_000, pixelHeight: 4_000, hasCameraMetadata: true
        ))
        var signals = VisionSignals(
            assetID: id, aestheticScore: 0.7 + Double(parts[1]) / 20,
            faceRects: [NormalizedRect(x: 0.35, y: 0.3, width: 0.22, height: 0.26)],
            sceneLabels: [SceneLabel("people", confidence: 0.8)],
            featureVector: look
        )
        signals.textReadLongestSide = 1_024
        signals.framing = PhotoFraming()
        state.signals[id] = signals
        state.checkpoint.scoredAssetIDs.insert(id)
    }

    private func post(_ id: String, _ ids: [String]) -> PostSpec {
        PostSpec(
            id: id, archetype: .photoDump, orderedAssetIDs: ids, cropRects: [:], headline: "Kitchen",
            subhead: "May 2, 2024", trackID: "track", seed: 1,
            provenance: PostProvenance(lens: .day, clusterID: id, candidateID: id), cohesionScore: 1
        )
    }

    private func catchUp(_ model: AppModel) async {
        await model.catchUp(reason: .libraryChange, passGen: model.passGeneration, isOwed: false)
    }

    private func comeBack(to model: AppModel, afterHours hours: Double = 7) {
        // They are somewhere in the feed when they leave.
        model.onScreenPostID = nil
        model.beginVisitIfDue(lastVisitAt: .now.addingTimeInterval(-hours * hour))
    }

    /// The catch-up, and what happens while the feed is arranged.
    private func catchUp(_ model: AppModel, meanwhile: @MainActor () -> Void) async {
        var isOver = false
        let pass = Task {
            await catchUp(model)
            isOver = true
        }
        while model.rebuildsRunning == 0, !isOver { await Task.yield() }
        XCTAssertFalse(isOver, "nothing was arranged")
        meanwhile()
        await pass.value
    }

    private func told(_ model: AppModel, _ day: Int) -> [[String]] {
        model.persisted.feedState.queue.map { $0.orderedAssetIDs.filter { $0.hasPrefix("\(day)-") }.sorted() }
            .filter { !$0.isEmpty }
    }

    private func all(of day: Int, but gone: Set<Int> = []) -> [String] {
        (0..<6).filter { !gone.contains($0) }.map { "\(day)-\($0)" }
    }

    private func assertNothingTwice(_ model: AppModel, line: UInt = #line) {
        let shown = model.persisted.feedState.queue.flatMap(\.orderedAssetIDs)
        XCTAssertEqual(shown.count, Set(shown).count, line: line)
    }

    func testADayThatWasMetInPartIsWholeAtTheNextVisit() async throws {
        let model = try await makeModel()
        let held = model.persisted.feedState.queue
        await catchUp(model)
        XCTAssertEqual(model.persisted.feedState.queue, held, "what they hold stays")
        comeBack(to: model, afterHours: 5)
        XCTAssertFalse(model.isBehind)
        await catchUp(model)
        XCTAssertEqual(model.persisted.feedState.queue, held, "and so it does within six hours")

        comeBack(to: model)
        XCTAssertEqual(Set(model.persisted.feedState.queue), Set(held), "nobody waits for it")
        XCTAssertNotNil(model.owedWhole)
        XCTAssertTrue(model.isBehind)
        model.didShowPost(id: "early-9")
        await catchUp(model)
        for day in 0..<days {
            XCTAssertEqual(told(model, day), [day < 2 ? all(of: day) : ["\(day)-0", "\(day)-1"]])
        }
        XCTAssertEqual(model.persisted.feedState.queue.count, days)
        assertNothingTwice(model)
        XCTAssertNil(model.owedWhole)
        XCTAssertFalse(model.isBehind)
        // And from now on it is the feed they hold.
        let whole = Set(model.persisted.feedState.queue)
        await catchUp(model)
        XCTAssertEqual(Set(model.persisted.feedState.queue), whole)
    }

    /// Whoever met nothing before their library was known gets no other feed, and neither does
    /// somebody whose feed was made by an earlier version.
    func testNobodyElseGetsAnotherFeed() async throws {
        let model = try await makeModel(met: 0)
        XCTAssertEqual(model.persisted.checkpoint.metInPart?.postIDs ?? [], [])
        comeBack(to: model)
        let held = model.persisted.feedState.queue
        XCTAssertFalse(model.isBehind)
        await catchUp(model)
        XCTAssertEqual(model.persisted.feedState.queue, held)
    }

    /// It is news like any other and stands behind the reader. The post they are at stays.
    func testItStandsBehindTheReader() async throws {
        let model = try await makeModel(met: 5)
        comeBack(to: model)
        let queue = model.persisted.feedState.queue
        let at = try XCTUnwrap(queue.firstIndex { $0.id == "early-7" })
        model.didShowPost(id: queue[0].id)
        model.didShowPost(id: "early-7", previousID: queue[0].id)
        await catchUp(model)
        let now = model.persisted.feedState.queue
        let place = try XCTUnwrap(now.firstIndex { $0.id == "early-7" })
        for day in 0..<5 where queue[0].id != "early-\(day)" {
            XCTAssertEqual(told(model, day), [all(of: day)])
            XCTAssertGreaterThan(try XCTUnwrap(now.firstIndex { $0.orderedAssetIDs.contains("\(day)-0") }), place)
        }
        XCTAssertLessThanOrEqual(place, at)
    }

    /// Yesterday stood above the opening, and told whole it stands below. The top is still the
    /// post the visit opened on, and the one after that when they hide it.
    func testTheTopIsWhereTheVisitOpenedWhenYesterdayIsToldWhole() async throws {
        for isLoved in [false, true] {
            let model = try await makeModel(met: 4)
            if isLoved { model.toggleLike(model.persisted.feedState.queue[0]) }
            comeBack(to: model)
            XCTAssertEqual(model.openingPostID, "early-4")
            model.didShowPost(id: "early-4")
            await catchUp(model)
            XCTAssertEqual(told(model, 1), [all(of: 1)])
            model.requestBackToTop()
            XCTAssertEqual(model.requestedVisiblePostID, "early-4")
            XCTAssertEqual(model.postsAboveTheOpening, isLoved ? 1 : 0)
            let opening = try XCTUnwrap(model.posts.first { $0.id == "early-4" })
            model.hide(post: opening, undoLifetime: .zero)
            model.refillTask?.cancel()
            XCTAssertEqual(model.openingPostID, "early-5")
        }
    }

    /// A heart is on what they saw, and that stays as they saw it.
    func testAPostWithAHeartStaysAsItIs() async throws {
        for isMeanwhile in [false, true] {
            let model = try await makeModel(met: 4)
            let loved = model.persisted.feedState.queue[2]
            if !isMeanwhile { model.toggleLike(loved) }
            comeBack(to: model)
            await catchUp(model) { if isMeanwhile { model.toggleLike(loved) } }
            XCTAssertEqual(model.persisted.feedState.queue.filter { $0.id == loved.id }, [loved])
            XCTAssertTrue(model.isLiked(loved))
            XCTAssertEqual(told(model, 3), [all(of: 3)])
            assertNothingTwice(model)
        }
    }

    /// They loved it under another name, and deleted one of its photographs in Photos since. The
    /// heart is on the rest of it, and that stays too.
    func testAPostWithAHeartStaysWhenOneOfItsPhotographsWasDeleted() async throws {
        let model = try await makeModel(met: 4)
        model.photoAuthorization = .authorized
        let rest = model.persisted.feedState.queue[2]
        var state = model.persisted
        state.feedState.readerChoices.love(
            post("loved", rest.orderedAssetIDs + ["2-deleted"]), at: .now
        )
        model.replacePersistedStateForTesting(state)
        XCTAssertTrue(model.isLiked(rest))
        comeBack(to: model)
        await catchUp(model)
        XCTAssertEqual(model.persisted.feedState.queue.filter { $0.id == rest.id }, [rest])
        XCTAssertEqual(told(model, 3), [all(of: 3)])
        assertNothingTwice(model)
    }

    /// What they come to while it is arranged, or in this visit, stays under their eyes. It has
    /// its turn at the visit after that.
    func testWhatIsReachedInThisVisitWaitsForTheNext() async throws {
        for isMeanwhile in [false, true] {
            let model = try await makeModel(met: 4)
            comeBack(to: model)
            if !isMeanwhile { model.didShowPost(id: "early-2") }
            await catchUp(model) { if isMeanwhile { model.didShowPost(id: "early-2") } }
            // Day three is the next page.
            for day in 2..<4 { XCTAssertEqual(told(model, day), [["\(day)-0", "\(day)-1"]]) }
            XCTAssertEqual(told(model, 1), [all(of: 1)])
            XCTAssertNil(model.owedWhole)
            let queue = model.persisted.feedState.queue
            comeBack(to: model)
            model.didShowPost(id: try XCTUnwrap(queue.first { $0.id == "early-9" }).id)
            XCTAssertNotNil(model.owedWhole)
            await catchUp(model)
            for day in 2..<4 { XCTAssertEqual(told(model, day), [all(of: day)]) }
            XCTAssertEqual(model.persisted.checkpoint.metInPart?.postIDs ?? [], [])
        }
    }

    /// Hidden is hidden, whenever it was: no picture of it comes back with its day.
    func testWhatWasPutAwayDoesNotComeBack() async throws {
        for isMeanwhile in [false, true] {
            for (how, away) in [("hide", 2), ("never", 2), ("hide", 0), ("never", 0)] {
                let model = try await makeModel(met: 4)
                // The day stands in two pieces, and one of them is put away.
                model.persisted.feedState.queue.append(post("more-2", ["2-2", "2-3"]))
                func putAway() {
                    let post = model.persisted.feedState.queue.first { $0.orderedAssetIDs.contains("2-\(away)") }!
                    if how == "hide" { model.hide(post: post, undoLifetime: .zero) } else { model.neverShowMedia(in: post) }
                    model.refillTask?.cancel()
                }
                if !isMeanwhile { putAway() }
                comeBack(to: model)
                await catchUp(model) { if isMeanwhile { putAway() } }
                model.justHidden = nil
                await catchUp(model)
                let left = Set(told(model, 2).joined())
                XCTAssertTrue(left.isDisjoint(with: ["2-\(away)", "2-\(away + 1)"]), "\(how), \(away), \(isMeanwhile)")
                XCTAssertTrue(left.isSuperset(of: ["2-\(2 - away)", "2-\(3 - away)"]))
                XCTAssertEqual(told(model, 3), [all(of: 3)])
                assertNothingTwice(model)
            }
        }
    }

    /// Undo and Unhide bring back what was hidden, whatever has been arranged meanwhile.
    func testWhatIsShownAgainIsThere() async throws {
        for when in ["before", "meanwhile", "after"] {
            for isUndone in [true, false] {
                let model = try await makeModel(met: 4)
                comeBack(to: model)
                let post = try XCTUnwrap(model.persisted.feedState.queue.first { $0.id == "early-2" })
                model.hide(post: post, undoLifetime: .seconds(600))
                func bringBack() throws {
                    if isUndone { model.undoHide() } else {
                        model.justHidden = nil
                        model.showAgain(try XCTUnwrap(model.hiddenItems.first))
                    }
                    model.refillTask?.cancel()
                }
                if when == "before" { try bringBack() }
                await catchUp(model) { if when == "meanwhile" { try? bringBack() } }
                if when == "after" { try bringBack() }
                XCTAssertTrue(model.hiddenItems.isEmpty)
                let now = told(model, 2)
                XCTAssertEqual(now.count, 1, "\(when), \(isUndone)")
                XCTAssertTrue(Set(now.joined()).isSuperset(of: ["2-0", "2-1"]), "\(when), \(isUndone)")
                XCTAssertEqual(told(model, 3), [all(of: 3)])
                assertNothingTwice(model)
                comeBack(to: model)
                model.didShowPost(id: "early-9")
                await catchUp(model)
                XCTAssertEqual(told(model, 2), [all(of: 2)], "\(when), \(isUndone)")
            }
        }
    }

    /// Somebody hides a piece of the day while it is told whole, and takes that back.
    func testUndoCostsNobodyTheWholeDay() async throws {
        let model = try await makeModel(met: 4)
        let piece = post("more-2", ["2-2"])
        model.persisted.feedState.queue.append(piece)
        comeBack(to: model)
        model.didShowPost(id: "early-9")
        await catchUp(model) { model.hide(post: piece, undoLifetime: .seconds(600)) }
        XCTAssertFalse(told(model, 2).joined().contains("2-2"))
        model.undoHide()
        model.refillTask?.cancel()
        XCTAssertNotNil(model.owedWhole)
        await catchUp(model)
        XCTAssertEqual(told(model, 2), [all(of: 2)])
        XCTAssertEqual(model.persisted.checkpoint.metInPart?.postIDs, [])
    }

    /// The library goes on between the visits.
    func testAPhotographThatGoesComesOrGetsAnotherDate() async throws {
        let model = try await makeModel(met: 6)
        await model.reconcile(with: model.persisted.assets.filter { $0.stableID != "2-4" && $0.stableID != "3-0" })
        add("4-6", to: &model.persisted)
        for at in model.persisted.assets.indices where model.persisted.assets[at].stableID.hasPrefix("5-") {
            model.persisted.assets[at].creationDate.addTimeInterval(-3 * 365 * 24 * hour)
        }
        model.persisted.assets.sort { $0.creationDate < $1.creationDate }
        model.rebuildAssetIndex()
        comeBack(to: model)
        model.didShowPost(id: "early-9")
        await catchUp(model)
        XCTAssertEqual(told(model, 2), [all(of: 2, but: [4])])
        XCTAssertEqual(told(model, 3), [all(of: 3, but: [0])])
        XCTAssertEqual(told(model, 4), [(0..<7).map { "4-\($0)" }])
        XCTAssertEqual(told(model, 5), [all(of: 5)])
        let post = try XCTUnwrap(model.persisted.feedState.queue.first { $0.orderedAssetIDs.contains("5-0") })
        let year = Calendar.current.component(.year, from: try XCTUnwrap(model.assetsByStableID["5-0"]).creationDate)
        XCTAssertTrue(post.caption().date.contains(String(year)), post.caption().date)
        assertNothingTwice(model)
    }

    /// Two photographs of day two are in iCloud, and nobody has read them.
    private func modelWithSomeInICloud() async throws -> AppModel {
        let model = try await makeModel(met: 4)
        let away: Set<String> = ["2-3", "2-4"]
        for id in away {
            model.persisted.signals[id]?.textReadLongestSide = nil
            model.clearedAssetIDs.remove(id)
        }
        model.persisted.checkpoint.copies = away
        model.picturesToRead = PicturesToRead(
            photograph: { id, mayFetch in
                guard !away.contains(id) || mayFetch else { return nil }
                return VisionAdapter.blankPicture().map { .init(image: $0, wasFetched: away.contains(id)) }
            },
            film: { _, _ in nil }, copy: { _, _ in VisionAdapter.blankPicture() }
        )
        return model
    }

    /// A day whose photographs are in iCloud waits for the Wi-Fi. The others do not.
    func testADayInICloudWaitsForTheWiFi() async throws {
        let model = try await modelWithSomeInICloud()
        DeferredFetchGate.shared.pretended = Self.underground
        comeBack(to: model)
        model.didShowPost(id: "early-9")
        await catchUp(model)
        XCTAssertEqual(told(model, 2), [["2-0", "2-1"]])
        XCTAssertEqual(told(model, 3), [all(of: 3)])
        XCTAssertNil(model.owedWhole, "nothing asks for it again and again")
        DeferredFetchGate.shared.pretended = Self.home
        XCTAssertNotNil(model.owedWhole)
        await catchUp(model)
        XCTAssertEqual(told(model, 2), [all(of: 2)])
        XCTAssertEqual(model.persisted.checkpoint.metInPart?.postIDs ?? [], [])
    }

    /// They leave the house while it is arranged. The feed they hold is not cut for that.
    func testTheWiFiMayGoMeanwhile() async throws {
        let model = try await modelWithSomeInICloud()
        comeBack(to: model)
        model.didShowPost(id: "early-9")
        await catchUp(model) { DeferredFetchGate.shared.pretended = Self.underground }
        XCTAssertEqual(told(model, 2), [["2-0", "2-1"]])
        XCTAssertNil(model.persisted.checkpoint.shortened)
        XCTAssertNotNil(model.owedWhole, "the other days are owed still")
        DeferredFetchGate.shared.pretended = Self.home
        await catchUp(model)
        for day in 0..<4 { XCTAssertEqual(told(model, day), [all(of: day)]) }
        XCTAssertEqual(model.persisted.checkpoint.metInPart?.postIDs, [])
    }

    /// Called off, or iOS ended the app. The feed is the one they had, and it is still owed.
    func testAnArrangementThatDoesNotEndIsOwedStill() async throws {
        let model = try await makeModel(met: 4)
        comeBack(to: model)
        model.didShowPost(id: "early-9")
        let held = model.persisted.feedState.queue
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        await catchUp(model) { model.passGeneration &+= 1 }
        XCTAssertEqual(model.persisted.feedState.queue, held)
        XCTAssertNotNil(model.owedWhole)
        try await AppPersistence(root: root).save(model.persisted)

        let next = AppModel(photoLibrary: PhotoLibraryAdapter())
        next.vision = model.vision
        next.musicLibrary = model.musicLibrary
        next.persistence = AppPersistence(root: root)
        rest(next)
        try await next.loadPersistedStateIfNeeded()
        XCTAssertEqual(next.persisted.feedState.queue.map(\.id), held.map(\.id))
        XCTAssertNotNil(next.owedWhole)
        await catchUp(next)
        XCTAssertEqual(told(next, 2), [all(of: 2)])
        XCTAssertEqual(next.persisted.checkpoint.metInPart?.postIDs, [])
    }

    /// The feed that is made anew by an update, or by Start over, has met nobody.
    func testAFeedThatIsMadeAnewOwesNothing() async throws {
        let model = try await makeModel()
        let isMade = await model.remakeFeed(passGen: model.passGeneration)
        XCTAssertTrue(isMade)
        XCTAssertEqual(model.persisted.checkpoint.metInPart?.postIDs ?? [], [])
        let another = try await makeModel()
        await another.startOverFromScratch()
        XCTAssertNil(another.persisted.checkpoint.metInPart)
    }

    /// One that cannot be read costs nothing else, and an older file has none.
    func testWhatWasMetIsKept() async throws {
        let checkpoint = try await makeModel().persisted.checkpoint
        XCTAssertEqual(checkpoint.metInPart?.postIDs, ["early-0", "early-1"])
        let kept = try JSONEncoder().encode(checkpoint)
        XCTAssertEqual(try JSONDecoder().decode(IndexCheckpoint.self, from: kept), checkpoint)
        var broken = try XCTUnwrap(JSONSerialization.jsonObject(with: kept) as? [String: Any])
        broken["metInPart"] = "nothing"
        let read = try JSONDecoder().decode(
            IndexCheckpoint.self, from: JSONSerialization.data(withJSONObject: broken)
        )
        XCTAssertNil(read.metInPart)
        XCTAssertEqual(read.lastCompletedAt, checkpoint.lastCompletedAt)
        XCTAssertNil(try JSONDecoder().decode(IndexCheckpoint.self, from: Data("{}".utf8)).metInPart)
    }

    // MARK: What it may not cost

    /// Somebody has just taken a photograph, and the days are in iCloud. Its post is there before
    /// anything is fetched, and stands before them.
    func testANewPhotographDoesNotWaitForOldDays() async throws {
        let model = try await makeModel(met: 4)
        let away = Set((0..<4).flatMap { all(of: $0, but: [0, 1]) })
        let new = (0..<4).map { "new-\($0)" }
        for id in new { addNew(id, to: &model.persisted) }
        model.rebuildAssetIndex()
        model.owe(Set(new))
        let early = OSAllocatedUnfairLock(initialState: 0), fetched = OSAllocatedUnfairLock(initialState: 0)
        putInICloud(away, of: model) { [weak model] in
            let isIn = await model?.persisted.feedState.queue.contains { $0.orderedAssetIDs.contains("new-0") }
            fetched.withLock { $0 += 1 }
            if isIn != true { early.withLock { $0 += 1 } }
            return true
        }
        comeBack(to: model)
        model.didShowPost(id: "early-9")
        await catchUp(model)
        XCTAssertEqual(early.withLock { $0 }, 0, "fetched before the new photographs were in the feed")
        XCTAssertEqual(fetched.withLock { $0 }, away.count)
        for day in 0..<4 { XCTAssertEqual(told(model, day), [all(of: day)]) }
        let queue = model.persisted.feedState.queue
        let place = try XCTUnwrap(queue.firstIndex { $0.orderedAssetIDs.contains("new-0") })
        XCTAssertLessThan(place, try XCTUnwrap(queue.firstIndex { $0.orderedAssetIDs.count == 6 }))
    }

    /// One good picture was too little for a post when it came, and the post of the day has a heart
    /// and stays as it is. With what comes next it counts as new once more, and nothing does that
    /// is older or told.
    func testWhatWasTooLittleForAPostCountsWithWhatComesNext() async throws {
        let model = try await makeModel()
        for id in ["new-0", "new-1"] { addNew(id, to: &model.persisted) }
        model.rebuildAssetIndex()
        model.owe(["new-1"])
        var new: Set<String>?
        await catchUp(model) { new = model.persisted.checkpoint.unrankedAssetIDs }
        XCTAssertEqual(new, ["new-0", "new-1"])
        XCTAssertNil(model.persisted.checkpoint.unrankedAssetIDs, "and nothing is owed")
    }

    /// The photograph is taken while the days come out of iCloud. They stop for it, and are owed.
    func testAPhotographThatIsTakenMeanwhileComesFirst() async throws {
        let model = try await makeModel(met: 4)
        putInICloud(["2-3", "2-4"], of: model) { [weak model] in
            await MainActor.run { model?.libraryHasNews = true }
            return true
        }
        comeBack(to: model)
        model.didShowPost(id: "early-9")
        let held = model.persisted.feedState.queue
        await catchUp(model)
        XCTAssertEqual(model.persisted.feedState.queue, held)
        XCTAssertNotNil(model.owedWhole)
        model.libraryHasNews = false
        await catchUp(model)
        for day in 0..<4 { XCTAssertEqual(told(model, day), [all(of: day)]) }
    }

    /// There is Wi-Fi, and iCloud does not give out some of the pictures. Their day waits, whole,
    /// and the others do not.
    func testADayWaitsUntilICloudAnswers() async throws {
        for away in [["2-5"], ["2-3", "2-4"], ["2-2", "2-3", "2-4", "2-5"]] {
            DeferredFetchGate.shared.pretended = Self.home
            let model = try await makeModel(met: 4)
            let isSilent = OSAllocatedUnfairLock(initialState: true)
            putInICloud(Set(away), of: model) { !isSilent.withLock { $0 } }
            comeBack(to: model)
            model.didShowPost(id: "early-9")
            await catchUp(model)
            XCTAssertEqual(told(model, 2), [["2-0", "2-1"]], "\(away)")
            XCTAssertEqual(model.persisted.checkpoint.metInPart?.postIDs.contains("early-2"), true)
            XCTAssertNil(model.persisted.checkpoint.shortened, "nobody has got that post")
            // With more in vain the connection counts as dead, and nothing is told.
            if away.count < 4 {
                XCTAssertNil(model.owedWhole, "nothing asks for it again and again")
                XCTAssertEqual(told(model, 3), [all(of: 3)])
            }
            isSilent.withLock { $0 = false }
            for id in away {
                model.persisted.checkpoint.didNotComeAt = nil
                if model.persisted.ioFailureReasons[id] != nil {
                    model.persisted.ioFailureReasons[id] = AppModel.deferredFetchReason
                }
            }
            model.fetchesToRead = FetchesToRead()
            DeferredFetchGate.shared.pretended = Self.charging
            comeBack(to: model)
            model.didShowPost(id: "early-5")
            await catchUp(model)
            for day in 0..<4 { XCTAssertEqual(told(model, day), [all(of: day)], "\(away)") }
            XCTAssertEqual(model.persisted.checkpoint.metInPart?.postIDs, [])
        }
    }

    /// Nobody ever fetches a film of an hour, so its day does not wait for it.
    func testNoDayWaitsForAFilmOfAnHour() async throws {
        let model = try await makeModel(met: 4)
        let at = try XCTUnwrap(model.persisted.assets.firstIndex { $0.stableID == "2-5" })
        model.persisted.assets[at].mediaType = .video
        model.persisted.assets[at].duration = 3_600
        model.rebuildAssetIndex()
        model.persisted.signals["2-5"]?.textReadLongestSide = nil
        model.clearedAssetIDs.remove("2-5")
        model.persisted.ioFailureReasons["2-5"] = AppModel.failedFetchReason
        comeBack(to: model)
        model.didShowPost(id: "early-9")
        await catchUp(model)
        XCTAssertEqual(told(model, 2), [all(of: 2, but: [5])])
    }

    /// A long day is a post for what they met and more for the rest. All of them are told.
    func testWhatIsAPostOfItsOwnIsToldToo() async throws {
        let model = try await makeModel(met: 4)
        for index in 6..<22 { addLater(index, to: &model.persisted) }
        model.persisted.assets.sort { $0.creationDate < $1.creationDate }
        model.rebuildAssetIndex()
        comeBack(to: model)
        model.didShowPost(id: "early-9")
        await catchUp(model)
        let day = told(model, 2)
        XCTAssertGreaterThan(day.count, 1)
        XCTAssertTrue(day.contains { Set($0).isSuperset(of: ["2-0", "2-1"]) }, "\(day)")
        XCTAssertGreaterThanOrEqual(day.joined().count, 20)
        for other in 4..<days { XCTAssertEqual(told(model, other), [["\(other)-0", "\(other)-1"]]) }
        assertNothingTwice(model)
        let queue = model.persisted.feedState.queue
        await catchUp(model)
        XCTAssertEqual(model.persisted.feedState.queue, queue)
    }

    /// One picture of the day was put away. What is left of the day is told without it.
    func testTheRestOfADayWithAHiddenPieceIsTold() async throws {
        for how in ["hide", "never"] {
            let model = try await makeModel(met: 4)
            let piece = post("more-2", ["2-2"])
            model.persisted.feedState.queue.append(piece)
            if how == "hide" { model.hide(post: piece, undoLifetime: .zero) } else { model.neverShowMedia(in: piece) }
            model.refillTask?.cancel()
            model.justHidden = nil
            comeBack(to: model)
            model.didShowPost(id: "early-9")
            await catchUp(model)
            XCTAssertEqual(told(model, 2), [all(of: 2, but: [2])], how)
        }
    }

    /// The page after the one on screen is half under the thumb. It stays, and so does what else
    /// the feed tells of its day, until the visit after this one.
    func testTheNextPageStays() async throws {
        for isMeanwhile in [false, true] {
            let model = try await makeModel(met: 4)
            comeBack(to: model)
            let at = try XCTUnwrap(model.persisted.feedState.queue.firstIndex { $0.id == "early-9" })
            model.persisted.feedState.queue.insert(post("more-2", ["2-2"]), at: at + 1)
            model.publishPersistedState()
            model.didShowPost(id: isMeanwhile ? "early-7" : "early-9")
            await catchUp(model) { if isMeanwhile { model.didShowPost(id: "early-9") } }
            let queue = model.persisted.feedState.queue
            let now = try XCTUnwrap(queue.firstIndex { $0.id == "early-9" })
            XCTAssertEqual(queue[now + 1].id, "more-2")
            XCTAssertEqual(told(model, 2).count, 2)
            XCTAssertEqual(told(model, 3), [all(of: 3)])
            XCTAssertNil(model.owedWhole)
            comeBack(to: model)
            model.didShowPost(id: "early-5")
            await catchUp(model)
            XCTAssertEqual(told(model, 2), [all(of: 2)])
            XCTAssertEqual(model.persisted.checkpoint.metInPart?.postIDs, [])
        }
    }

    /// Nobody has read these, and only iCloud can say what is on them, if it does.
    private func putInICloud(
        _ away: Set<String>, of model: AppModel, answers: @escaping @Sendable () async -> Bool
    ) {
        for id in away {
            model.persisted.signals[id]?.textReadLongestSide = nil
            model.clearedAssetIDs.remove(id)
        }
        model.persisted.checkpoint.copies = away
        model.picturesToRead = PicturesToRead(
            photograph: { id, mayFetch in
                if away.contains(id) {
                    guard mayFetch, await answers() else { return nil }
                }
                return VisionAdapter.blankPicture().map { .init(image: $0, wasFetched: away.contains(id)) }
            },
            film: { _, _ in nil }, copy: { _, _ in VisionAdapter.blankPicture() }
        )
    }

    /// Told whole, a day may go by the name of another of its pieces.
    func testTheSongTheyChoseForAPieceOfADayGoesAlong() async throws {
        for goesByAnotherName in [false, true] {
            let model = try await makeModel(met: 4)
            if goesByAnotherName { model.persisted.feedState.queue.append(post("more-2", ["2-2", "2-3", "2-4"])) }
            model.publishPersistedState()
            let mine = try XCTUnwrap(model.persisted.feedState.queue.first { $0.id == "early-2" })
            model.playAnotherSong(for: mine)
            let chosen = try XCTUnwrap(model.song(for: mine)?.id)
            XCTAssertNotEqual(chosen, mine.trackID)
            comeBack(to: model)
            model.didShowPost(id: "early-9")
            await catchUp(model)
            XCTAssertEqual(told(model, 2), [all(of: 2)])
            let now = try XCTUnwrap(model.persisted.feedState.queue.first { $0.orderedAssetIDs.contains("2-0") })
            XCTAssertEqual(now.id, goesByAnotherName ? "more-2" : "early-2")
            XCTAssertEqual(model.song(for: now)?.id, chosen, now.id)
        }
    }

    /// 2-6 is the better take of 2-2, four seconds later, and was looked at when 2-2 was up.
    private func addABetterTake(to model: AppModel) throws {
        let first = try XCTUnwrap(model.assetsByStableID["2-2"]), look = try XCTUnwrap(model.persisted.signals["2-2"])
        add("2-6", at: first.creationDate.addingTimeInterval(4), looks: (2, 0), to: &model.persisted)
        model.persisted.assets.sort { $0.creationDate < $1.creationDate }
        var near = (look.featureVector ?? []).map { $0 * 0.98 }
        near[best[300]] = 0.199
        model.persisted.signals["2-6"]?.featureVector = near
        model.persisted.signals["2-6"]?.aestheticScore = 0.98
        model.rebuildAssetIndex()
    }

    /// A post that stays keeps its picture, and the day beside it is told without the other take.
    func testOneShotDoesNotStandInTwoPosts() async throws {
        for (early, more) in [(["2-1", "2-0"], ["2-2"]), (["2-2"], []), (["2-2"], ["2-3"])] {
            let model = try await makeModel(met: 4)
            try addABetterTake(to: model)
            let at = try XCTUnwrap(model.persisted.feedState.queue.firstIndex { $0.id == "early-2" })
            model.persisted.feedState.queue[at].orderedAssetIDs = early
            if !more.isEmpty { model.persisted.feedState.queue.append(post("more-2", more)) }
            for _ in 0..<2 {
                comeBack(to: model)
                model.didShowPost(id: "early-9")
                await catchUp(model)
                let day = told(model, 2)
                XCTAssertEqual(day.joined().sorted(), all(of: 2), "\(early) \(more) \(day)")
                XCTAssertNil(model.owedWhole)
            }
        }
    }

    /// Three lone pictures of three days in one post, as `FeedRanker.gather` makes them.
    private func gather(_ ids: [String], in model: AppModel) {
        var collection = post("gathered", ids)
        collection.provenance.clusterID = "gathered:\(ids[0])"
        model.persisted.feedState.queue.insert(collection, at: 0)
    }

    /// It tells no day, so it stays, and each day it has a picture of is told whole beside it.
    func testACollectionStaysBesideTheDaysThatAreToldWhole() async throws {
        for isMet in [false, true] {
            let model = try await makeModel(met: 0)
            for day in 2..<5 { model.persisted.feedState.queue[day].orderedAssetIDs = (1..<5).map { "\(day)-\($0)" } }
            gather(["2-0", "3-0", "4-0"], in: model)
            let met = ["early-2", "early-3", "early-4"] + (isMet ? ["gathered"] : [])
            for id in met { model.didShowPost(id: id) }
            model.persisted.checkpoint.metInPart = MetInPart(postIDs: Set(met))
            comeBack(to: model)
            model.didShowPost(id: "early-9")
            await catchUp(model)
            for day in 2..<5 {
                XCTAssertEqual(Set(told(model, day)), [["\(day)-0"], all(of: day, but: [0])], "\(isMet)")
            }
            XCTAssertTrue(model.persisted.feedState.queue.contains { $0.id == "gathered" })
            assertNothingTwice(model)
            XCTAssertNil(model.owedWhole)
        }
    }

    /// Whoever met only that was not told any of its days in part.
    func testACollectionOpensNoDay() async throws {
        let model = try await makeModel(met: 0)
        for day in 6..<9 { model.persisted.feedState.queue[day].orderedAssetIDs = ["\(day)-1"] }
        gather(["6-0", "7-0", "8-0"], in: model)
        model.didShowPost(id: "gathered")
        var reveal = StreamingRevealState()
        (reveal.isOpen, reveal.seenDepth) = (true, 1)
        reveal.revealedPostIDs = model.persisted.feedState.queue.map(\.id)
        model.persisted.feedState.streamingReveal = reveal
        model.noteWhatWasMetInPart()
        model.persisted.feedState.streamingReveal = nil
        XCTAssertEqual(model.persisted.checkpoint.metInPart?.postIDs, [])
        model.persisted.checkpoint.metInPart = MetInPart(postIDs: ["gathered"])
        comeBack(to: model)
        model.didShowPost(id: "early-3")
        let held = model.persisted.feedState.queue
        await catchUp(model)
        XCTAssertEqual(model.persisted.feedState.queue, held)
        XCTAssertFalse(model.isBehind)
    }

    /// Taken a moment ago, all of one thing.
    private func addNew(_ id: String, to state: inout PersistedReplayState) {
        let index = Double(id.dropFirst(4)) ?? 0
        add(id, at: .now.addingTimeInterval(-7_200 + index * 1_200), looks: (120, 121 + Int(index)), to: &state)
    }

    /// The afternoon of day two, where they did other things.
    private func addLater(_ index: Int, to state: inout PersistedReplayState) {
        let noon = Calendar.current.startOfDay(for: .now).addingTimeInterval((12 - (500 + 18) * 24) * hour)
        add(
            "2-\(index)", at: noon.addingTimeInterval(4 * hour + Double(index) * 1_200),
            looks: (140 + index / 5, 150 + index), to: &state
        )
    }

    private func add(_ id: String, at date: Date, looks: (Int, Int), to state: inout PersistedReplayState) {
        var look = [Double](repeating: 0, count: 768)
        look[best[looks.0]] = 0.74
        look[best[looks.1]] = 0.67
        state.assets.append(AssetRecord(
            stableID: id, creationDate: date, mediaType: .photo, pixelWidth: 3_000, pixelHeight: 4_000,
            hasCameraMetadata: true
        ))
        var signals = VisionSignals(
            assetID: id, aestheticScore: 0.85,
            faceRects: [NormalizedRect(x: 0.35, y: 0.3, width: 0.22, height: 0.26)],
            sceneLabels: [SceneLabel("people", confidence: 0.8)], featureVector: look
        )
        signals.textReadLongestSide = 1_024
        signals.framing = PhotoFraming()
        state.signals[id] = signals
        state.checkpoint.scoredAssetIDs.insert(id)
    }
}
#endif
