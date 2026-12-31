import ReplayCore
import XCTest
@testable import Replay

/// What the app says about itself, held to what is in it.
final class TrustTests: XCTestCase {

    // MARK: Legal texts

    func testThePolicyShipsInTheAppAndSaysWhatItShould() {
        let policy = LegalText.privacyPolicy(sellsUnlock: false)
        XCTAssertGreaterThan(policy.sections.count, 5)
        XCTAssertEqual(policy.sections[0].title, "In short")
        let short = policy.sections[0].paragraphs.joined(separator: " ")
        XCTAssertTrue(short.contains("iCloud"), "Settings leaves this to the policy")
        XCTAssertTrue(short.contains("Captions"), "Settings leaves this to the policy")
        let words = policy.sections.flatMap(\.paragraphs).joined(separator: " ")
        XCTAssertFalse(words.contains("Last updated"), "the page writes the date itself")
        let day = policy.updated.map { SpokenDate.day($0, locale: Locale(identifier: "en_US")) }
        XCTAssertNotNil(day?.wholeMatch(of: /[A-Z][a-z]+ \d+, 20\d\d/), day ?? "no date")
        XCTAssertTrue(words.contains("no analytics"))
        XCTAssertTrue(words.contains("iCloud"))
        XCTAssertTrue(words.contains("without the location"))
        XCTAssertTrue(words.contains("can name the place"), "a post shows its words")
        XCTAssertFalse(words.contains("payment"), "nothing is for sale")
        XCTAssertFalse(words.contains("##"))
        XCTAssertFalse(words.contains("http"))
        // `PersistenceTests.testOnlyTheChoicesGoIntoTheBackup` holds the rest.
        XCTAssertTrue(words.contains("notes about your photos are left out"))
    }

    /// The app runs on an iPad too, and the question is asked there in the same words.
    func testTheQuestionForThePhotosNamesNoPhone() throws {
        let question = try XCTUnwrap(
            Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryUsageDescription") as? String
        )
        XCTAssertTrue(question.contains("on this device"), question)
        XCTAssertFalse(question.contains("iPhone"), question)
    }

    func testTheRecordOfItsOwnWorkStaysOutOfTheBackup() async throws {
        await FirstOpenTrace.shared.erase()
        await FirstOpenTrace.shared.mark("test")
        let trace = try XCTUnwrap(FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first).appending(path: "Replay/first-open-v1.ndjson")
        XCTAssertEqual(
            try trace.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup,
            true
        )
    }

    func testThePurchaseIsDescribedOnlyWhenThereIsOne() {
        let selling = LegalText.privacyPolicy(sellsUnlock: true)
        XCTAssertEqual(selling.sections.last?.title, "If you buy the full feed")
        XCTAssertFalse(LegalText.terms().sections.isEmpty)
    }

    func testALegalTextIsSectionsOfParagraphs() {
        let text = LegalText(
            "Before\n\n## One\n\nFirst.\n\nSecond.\n\n## Two\n\nThird.\n\nLast updated 5 July 2025\n"
        )
        XCTAssertEqual(text.updated.map { SpokenDate.day($0, locale: Locale(identifier: "en_IS")) },
                       "5 July 2025")
        XCTAssertEqual(text.sections, [
            .init(title: nil, paragraphs: ["Before"]),
            .init(title: "One", paragraphs: ["First.", "Second."]),
            .init(title: "Two", paragraphs: ["Third."]),
        ])
    }

    // MARK: Credits

    func testEverySongIsCredited() throws {
        let credits = try Credits.load()
        let tracks = try MusicLibrary.load().tracks
        XCTAssertEqual(Set(credits.songs.map(\.id)), Set(tracks.map(\.id)))
        let musicians = credits.musicians
        XCTAssertEqual(
            musicians.flatMap(\.albums).flatMap(\.titles).sorted(), credits.songs.map(\.title).sorted()
        )
        XCTAssertEqual(Set(musicians.map(\.name)).count, musicians.count)
        for musician in musicians {
            XCTAssertFalse(musician.licences.isEmpty, musician.name)
            for album in musician.albums {
                XCTAssertNotNil(AppLinks.web(album.source), album.name)
            }
        }
        for song in credits.songs {
            XCTAssertFalse(song.title.isEmpty, song.id)
            XCTAssertFalse(song.artist.isEmpty, song.id)
            XCTAssertFalse(song.album.isEmpty, song.id)
            XCTAssertNotNil(song.licence, song.id)
            XCTAssertTrue(song.source.hasPrefix("https://"), song.id)
            let attribution = tracks.first { $0.id == song.id }?.attribution ?? ""
            XCTAssertTrue(attribution.contains("\"\(song.title)\" by \(song.artist)"), song.id)
        }
    }

    /// Songs with a page of their own are albums of one name, and stand in one order.
    func testTheCreditsStandInTheSameOrderEveryTime() throws {
        let musicians = try Credits.load().musicians
        XCTAssertGreaterThan(try XCTUnwrap(musicians.map(\.albums.count).max()), 7)
        for musician in musicians {
            for (one, next) in zip(musician.albums, musician.albums.dropFirst()) {
                XCTAssertTrue((one.name, one.titles[0]) < (next.name, next.titles[0]), next.titles[0])
            }
        }
    }

    /// The musician publishes the one song under a licence the app can use, and says
    /// nothing of the other. A file that no entry names would ship without its credit.
    func testNoSongShipsWithoutPapers() throws {
        let songs = try Credits.load().songs
        XCTAssertFalse(songs.contains { $0.title == "Knock Knock" })
        XCTAssertFalse(songs.contains { $0.source.contains("BrokeForFreeLayers") })
        let kept = try XCTUnwrap(songs.first { $0.title == "As Colourful As Ever" })
        XCTAssertEqual(kept.licence, .attribution4)
        XCTAssertEqual(kept.source, "https://brokeforfree.bandcamp.com/album/layers")

        let named = Set(try MusicLibrary.load().tracks.map(\.filename))
        let shipped = (Bundle.main.urls(forResourcesWithExtension: "m4a", subdirectory: "Music") ?? [])
            + (Bundle.main.urls(forResourcesWithExtension: "m4a", subdirectory: nil) ?? [])
        XCTAssertEqual(Set(shipped.map(\.lastPathComponent)), named)
    }

    /// Data somebody else collected arrives as a `.bin`. One with no notice is
    /// one that ships without its credit.
    func testEveryBundledDataFileHasANotice() throws {
        let covered = Set(try Credits.load().notices.flatMap(\.files))
        let shipped = Set(
            (Bundle.main.urls(forResourcesWithExtension: "bin", subdirectory: nil) ?? [])
                .map(\.lastPathComponent)
        )
        XCTAssertFalse(shipped.isEmpty)
        XCTAssertEqual(shipped, covered)
        let names = try XCTUnwrap(Credits.load().notices.first { $0.title == "Place names" })
        XCTAssertEqual(names.links.map(\.name), ["GeoNames", "CC BY 4.0"])
        for link in try Credits.load().notices.flatMap(\.links) {
            XCTAssertNotNil(AppLinks.web(link.address), link.name)
        }
        XCTAssertTrue(names.text.contains("GeoNames"))
        XCTAssertTrue(names.text.contains("data was changed"))
        // Some outlines in `Tools/loop/gazetteer-marks.py` follow its borders.
        let borders = try XCTUnwrap(Credits.load().notices.first { $0.title == "Borders" })
        XCTAssertTrue(borders.text.contains("© OpenStreetMap contributors"))
    }

    /// Without either file no post would say where it was, and nothing else would tell.
    func testThePlacesAndTheLandsAreInTheApp() throws {
        XCTAssertNotNil(try XCTUnwrap(AppModel.placeNames).lands)
    }

    // MARK: Addresses

    func testARowNeedsAnAddress() {
        XCTAssertNil(AppLinks.mail(to: ""))
        XCTAssertNil(AppLinks.web(""))
        XCTAssertNil(AppLinks.web("http://example.com"))
        XCTAssertEqual(AppLinks.mail(to: "help@example.com")?.scheme, "mailto")
        XCTAssertEqual(AppLinks.web("https://example.com/privacy")?.host(), "example.com")
        XCTAssertNotNil(AppLinks.contact, "App Review looks for a way to get in touch")
        XCTAssertNotNil(AppLinks.privacyPolicy)
    }

    // MARK: Settings sentences

    @MainActor
    func testTheFeedIsSummedUpInOneSentence() {
        XCTAssertEqual(AppModel.counted(214, "post"), "214 posts")
        XCTAssertEqual(AppModel.counted(1, "post"), "1 post")
        XCTAssertEqual(AppModel.counted(2_614, photos: true, videos: false),
                       "\(2_614.formatted()) photos")
        XCTAssertEqual(AppModel.counted(40, photos: false, videos: true), "40 videos")
        XCTAssertEqual(AppModel.counted(40, photos: true, videos: true),
                       "40 photos and videos")
        XCTAssertEqual(AppModel.counted(1, photos: true, videos: true),
                       "1 photo or video")
        XCTAssertEqual(AppModel.counted(0, photos: false, videos: false), "0 photos")
        XCTAssertEqual(AppModel.counted(photos: 1, videos: 0), "1 photo")
        XCTAssertEqual(AppModel.counted(photos: 0, videos: 1), "1 video")
        XCTAssertEqual(AppModel.counted(photos: 1, videos: 2), "3 photos and videos")
    }

    // MARK: Own songs

    /// Through Settings: copied once, never over another song, and refused in
    /// words when nothing can play it.
    @MainActor
    func testASongIsAddedAndTakenAway() async throws {
        let files = FileManager.default
        let folder = try XCTUnwrap(MusicLibrary.personalMusicDirectory())
        let picked = files.temporaryDirectory.appending(path: UUID().uuidString)
        try files.createDirectory(at: picked, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: picked) }
        let bundled = try MusicLibrary.load()
        let sounds = try bundled.tracks.prefix(2).map { try XCTUnwrap(bundled.song(id: $0.id)?.url) }
        let song = picked.appending(path: "added-song.m4a")
        try files.copyItem(at: sounds[0], to: song)
        let broken = picked.appending(path: "added-broken.m4a")
        try Data("x".utf8).write(to: broken)
        defer {
            for name in ["added-song.m4a", "added-song 2.m4a"] {
                try? files.removeItem(at: folder.appending(path: name))
            }
        }

        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        model.musicLibrary = bundled
        func added() -> [String] {
            model.refreshPersonalSongs().map(\.displayName).filter { $0.hasPrefix("added-") }
        }
        let trouble = await model.addPersonalSongs([song, song, broken])
        XCTAssertEqual(trouble, .unplayable(count: 1))
        XCTAssertEqual(added(), ["added-song"])
        try files.removeItem(at: song)
        try files.copyItem(at: sounds[1], to: song)
        let second = await model.addPersonalSongs([song])
        XCTAssertNil(second)
        XCTAssertEqual(added(), ["added-song", "added-song 2"], "another song of the same name")
        // The page may be closed meanwhile. What it shows waits for whoever opens it again.
        let adding = Task { await model.addPersonalSongs([broken, broken]) }
        for _ in 0..<1_000 where !SongsBeingAdded.shared.isAdding { await Task.yield() }
        XCTAssertTrue(SongsBeingAdded.shared.isAdding)
        _ = await adding.value
        XCTAssertFalse(SongsBeingAdded.shared.isAdding)
        XCTAssertEqual(SongsBeingAdded.shared.trouble, .unplayable(count: 2))
        SongsBeingAdded.shared.trouble = nil
        for track in model.refreshPersonalSongs() where track.displayName.hasPrefix("added-") {
            model.removePersonalSong(track)
        }
        XCTAssertEqual(added(), [])
        XCTAssertTrue(files.fileExists(atPath: song.path), "the picked file stays where it is")
    }

    // MARK: Downloads

    private typealias Reading = DeferredFetchGate.Reading
    /// In a hand at home, half full.
    private static let atHome = Reading(
        hasUnmeteredNetwork: true, hasExternalPower: false, hasEnoughBattery: true
    )
    private static let onTheCharger = Reading(hasUnmeteredNetwork: true, hasExternalPower: true)

    private func may(
        _ reason: IndexReason, waiting: Int = 3, finished: Bool = true,
        isOpen: Bool = true, _ reading: Reading
    ) -> Bool {
        AppModel.passMayFetch(
            reason: reason, waiting: waiting, hasFinishedAPass: finished,
            isOpen: isOpen, reading: reading
        )
    }

    func testOnlyAFinishedFeedOnWiFiDownloads() {
        for reason in [IndexReason.initial, .libraryChange, .background, .manual,
                       .exclusionsChanged, .fetchWaiting] {
            for reading in [Self.atHome, Self.onTheCharger] {
                XCTAssertTrue(may(reason, reading))
                XCTAssertFalse(may(reason, finished: false, reading), "the first pass stays on the phone")
                XCTAssertFalse(may(reason, waiting: 0, reading))
                var mobile = reading
                mobile.hasUnmeteredNetwork = false
                XCTAssertFalse(may(reason, mobile), "never on a metered network")
            }
        }
    }

    /// A photograph that is never to be shown is only in iCloud, and nothing else waits. It is
    /// fetched all the same, once, so that its other takes are known, and no number says so.
    @MainActor
    func testWhatIsNeverToBeShownIsFetchedToo() async {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        addTeardownBlock { @MainActor in model.pendingSaveTask?.cancel() }
        var state = PersistedReplayState()
        state.assets = [
            AssetRecord(stableID: "shown", creationDate: .now),
            AssetRecord(stableID: "hidden", creationDate: .now),
        ]
        state.signals["shown"] = VisionSignals(assetID: "shown", aestheticScore: 0.5)
        state.checkpoint.scoredAssetIDs = ["shown", "hidden"]
        state.checkpoint.lastCompletedAt = .now
        state.checkpoint.walls = PipelineRules.walls
        state.feedState.rulesEpoch = PipelineRules.epoch
        state.feedState.hiddenAssetIDs = ["hidden"]
        state.ioFailureReasons = ["hidden": AppModel.deferredFetchReason]
        model.replacePersistedStateForTesting(state)
        XCTAssertEqual(model.deferredAssetCount, 0)
        XCTAssertTrue(model.libraryIsSettled)
        XCTAssertTrue(model.hasDeferredFetchWork)
        XCTAssertTrue(model.someMayBeFetched(Self.onTheCharger))

        // The pass that may fetch puts it back among those to look at, and looks at it.
        model.persisted.checkpoint.scoredAssetIDs.remove("hidden")
        await model.catchUp(
            reason: .libraryChange, passGen: model.passGeneration, isOwed: false
        )
        XCTAssertTrue(model.persisted.checkpoint.scoredAssetIDs.contains("hidden"))

        // Looked at, it waits for nothing more: nobody is shown its words.
        state.signals["hidden"] = VisionSignals(assetID: "hidden", aestheticScore: 0.5)
        model.replacePersistedStateForTesting(state)
        XCTAssertFalse(model.hasDeferredFetchWork)
    }

    /// Off the charger it is done in front of somebody, by a phone that can spare it.
    func testThePhoneInAHandIsSpared() {
        XCTAssertFalse(may(.libraryChange, isOpen: false, Self.atHome))
        XCTAssertTrue(may(.background, isOpen: false, Self.onTheCharger))
        for spoil: (inout Reading) -> Void in [
            { $0.hasEnoughBattery = false }, { $0.isSavingPower = true }, { $0.isHot = true },
        ] {
            var reading = Self.atHome
            spoil(&reading)
            XCTAssertFalse(may(.libraryChange, reading))
            XCTAssertTrue(may(.fetchWaiting, reading), "somebody asked for it")
            reading.hasExternalPower = true
            XCTAssertTrue(may(.libraryChange, reading), "the charger makes up for it")
        }
    }

    @MainActor
    func testADownloadStopsWhenWiFiGoesAway() {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var mobile = Self.onTheCharger
        mobile.hasUnmeteredNetwork = false
        XCTAssertFalse(model.mayStillFetch(Self.onTheCharger, isOpen: true), "nobody allowed it")
        model.indexingAllowsNetworkFetch = true
        XCTAssertTrue(model.mayStillFetch(Self.onTheCharger, isOpen: true))
        XCTAssertFalse(model.mayStillFetch(mobile, isOpen: true))
        XCTAssertFalse(
            model.mayStillFetch(Self.onTheCharger, isOpen: true), "the rest waits for the next pass"
        )
        XCTAssertFalse(model.indexingAllowsNetworkFetch)
    }

    @MainActor
    func testADownloadStopsWhenTheReaderLeaves() {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        for (reason, goesOn) in [(IndexReason.libraryChange, false), (.fetchWaiting, true)] {
            model.indexingAllowsNetworkFetch = true
            model.passRunningReason = reason
            XCTAssertTrue(model.mayStillFetch(Self.atHome, isOpen: true))
            XCTAssertEqual(model.mayStillFetch(Self.atHome, isOpen: false), goesOn)
        }
    }

    // MARK: Start over

    @MainActor
    func testStartOverClearsEveryFileAndSettingAndKeepsTheSongs() async throws {
        let files = FileManager.default
        let folder = try XCTUnwrap(
            files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ).appending(path: "Replay")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        // A name no code knows: a file added next year must go too.
        try Data("x".utf8).write(to: folder.appending(path: "added-later.json"))
        let export = files.temporaryDirectory.appending(path: "Replay-test.mp4")
        try Data("x".utf8).write(to: export)
        let song = try XCTUnwrap(MusicLibrary.personalMusicDirectory())
            .appending(path: "trust-test.m4a")
        try Data("x".utf8).write(to: song)
        defer { try? files.removeItem(at: song) }
        UserDefaults.standard.set("post", forKey: AppModel.resumePostIDDefaultsKey)
        UserDefaults.standard.set(1.0, forKey: AppModel.lastActiveAtDefaultsKey)
        UserDefaults.standard.set(true, forKey: "added.later")

        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        state.preferences.isMuted = true
        state.preferences.hiddenPostIDs = ["post"]
        state.feedState.likedPostIDs = ["post"]
        model.replacePersistedStateForTesting(state)
        model.isMuted = true

        await model.startOverFromScratch()

        // The trace starts again with one line that says only that it was cleared.
        let left = try files.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(Set(left).isSubset(of: ["first-open-v1.ndjson"]), "\(left)")
        if let trace = try? String(
            contentsOf: folder.appending(path: "first-open-v1.ndjson"), encoding: .utf8
        ) {
            XCTAssertFalse(trace.contains("state.startover"))
        }
        XCTAssertFalse(files.fileExists(atPath: export.path))
        XCTAssertTrue(files.fileExists(atPath: song.path))
        for key in [AppModel.resumePostIDDefaultsKey, AppModel.lastActiveAtDefaultsKey,
                    "added.later"] {
            XCTAssertNil(UserDefaults.standard.object(forKey: key), key)
        }
        XCTAssertEqual(model.phase, .needsPermission)
        XCTAssertFalse(model.isMuted)
        XCTAssertNil(model.launchResumePostID)
        XCTAssertEqual(model.persisted.preferences, UserPreferences())
        XCTAssertTrue(model.persisted.feedState.likedPostIDs.isEmpty)
    }

    // MARK: Try again

    @MainActor
    func testTryAgainOpensTheAppOnceTheReasonIsGone() async throws {
        let files = FileManager.default
        let folder = try XCTUnwrap(
            files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ).appending(path: "Replay")
        let index = folder.appending(path: "index-v1.json")
        try? files.removeItem(at: index)
        // A folder where the file should be is there and cannot be read.
        try files.createDirectory(at: index, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: index) }

        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        await model.start()
        guard case let .failed(reason) = model.phase else {
            return XCTFail("an unreadable index has to be said out loud")
        }
        XCTAssertFalse(reason.contains("index"), reason)
        XCTAssertTrue(AppModel.failureReason(CocoaError(.fileWriteOutOfSpace))
            .contains("storage"))
        await model.retryAfterFailure()
        guard case .failed = model.phase else {
            return XCTFail("nothing was fixed yet")
        }
        try files.removeItem(at: index)
        await model.retryAfterFailure()
        if case .failed = model.phase { XCTFail("the second try had nothing in its way") }
        XCTAssertNotEqual(model.phase, .restoring)
        await model.startOverFromScratch()
    }

    // MARK: The unlock is off

    @MainActor
    func testTheShippedAppSellsNothing() {
        XCTAssertFalse(UnlockSwitch.isBuiltOn)
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        XCTAssertNil(model.purchases)
        XCTAssertNil(model.waitingPostCount)
    }
}
