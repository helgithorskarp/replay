#if DEBUG
import ReplayCore
import XCTest
@testable import Replay

/// Which song plays with a post, and what "Another song" does.
final class SongOfAPostTests: XCTestCase {
    /// A feed whose posts play the app's songs in the order of the manifest.
    @MainActor
    private func model(posts: Int = 8, songs: [Int]? = nil) throws -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var library = try MusicLibrary.load()
        library.personalTracks = []
        model.musicLibrary = library
        var state = PersistedReplayState()
        for index in 0..<posts {
            let id = "asset-\(index)"
            state.assets.append(AssetRecord(
                stableID: id, creationDate: .now.addingTimeInterval(-Double(index) * 90_000),
                mediaType: .photo, pixelWidth: 3_000, pixelHeight: 4_000
            ))
            var signals = VisionSignals(assetID: id, aestheticScore: 0.5, featureVector: [1])
            signals.textReadLongestSide = 1_024
            state.signals[id] = signals
            state.feedState.queue.append(PostSpec(
                id: "post-\(index)", archetype: .heroShot, orderedAssetIDs: [id],
                cropRects: [:], headline: "Kitchen", subhead: "May 2, 2024",
                trackID: library.tracks[songs?[index] ?? index % library.tracks.count].id, seed: UInt64(index),
                provenance: PostProvenance(
                    lens: .hero, clusterID: "cluster-\(index)",
                    candidateID: "candidate-\(index)"
                ),
                cohesionScore: 1
            ))
        }
        state.feedState.rulesEpoch = PipelineRules.epoch
        state.checkpoint.lastCompletedAt = .now
        model.replacePersistedStateForTesting(state)
        addTeardownBlock { @MainActor in
            // These models are not the app's, and must not write its index.
            model.pendingSaveTask?.cancel()
            model.pendingReaderSave?.cancel()
        }
        return model
    }

    /// A feed that plays six songs of their own.
    @MainActor
    private func modelWithOwnSongs() throws -> AppModel {
        let model = try model(posts: 24)
        model.musicLibrary?.personalTracks = (0..<6).map { index in
            PersonalMusicTrack(
                id: "personal:\(index).mp3", url: URL(filePath: "/songs/\(index).mp3"),
                displayName: "Song \(index)"
            )
        }
        return model
    }

    /// Somebody turns to this page.
    @MainActor
    private func open(_ post: PostSpec, in row: [PostSpec]? = nil, _ model: AppModel) throws -> String {
        let song = try XCTUnwrap(model.song(for: post, in: row ?? model.posts))
        model.playback.transitionMusic(to: song.url)
        return song.id
    }

    /// The app is opened anew: nothing is dealt and nothing has been heard.
    @MainActor
    private func forget(_ model: AppModel) {
        model.dealtSongs = [:]
        model.playback.transitionMusic(to: nil)
        model.playback.ledger = SongLedger()
    }

    /// What each of them plays when it is opened another day: the feed has another order
    /// then.
    @MainActor
    private func heardNextDay(_ posts: [PostSpec], in model: AppModel) -> [String?] {
        forget(model)
        model.setQueue(model.persisted.feedState.queue.reversed())
        model.publishPersistedState()
        return posts.map { model.song(for: $0)?.id }
    }

    @MainActor
    func testWhatSomebodyLovesKeepsTheSongItPlays() throws {
        let model = try modelWithOwnSongs()
        let posts = model.posts
        let heard = posts.map { model.song(for: $0, in: posts)?.id }
        XCTAssertNotEqual(heardNextDay(posts, in: try modelWithOwnSongs()), heard)
        posts.forEach { model.toggleLike($0) }
        XCTAssertEqual(heardNextDay(posts, in: model), heard)
        // It can still be sent away.
        model.playAnotherSong(for: posts[7])
        let next = model.song(for: posts[7])?.id
        XCTAssertNotEqual(next, heard[7])
        XCTAssertEqual(heardNextDay([posts[7]], in: model), [next])
    }

    @MainActor
    func testTheHeartsFromBeforeKeepTheirSongFromTheNextStartOn() async throws {
        let model = try modelWithOwnSongs()
        let posts = model.posts
        posts.forEach { model.persisted.feedState.readerChoices.love($0, at: .now) }
        model.photoLibrary.pretendedStatus = .notDetermined
        model.stateLoaded = true
        await model.start()
        let heard = posts.map { model.song(for: $0)?.id }
        XCTAssertEqual(heardNextDay(posts, in: model), heard)
    }

    /// Songs of these names, as if somebody had exchanged all they had.
    @MainActor
    private func exchangeSongs(in model: AppModel, for names: [String]) {
        model.musicLibrary?.personalTracks = names.map {
            PersonalMusicTrack(
                id: "personal:\($0).mp3", url: URL(filePath: "/songs/\($0).mp3"), displayName: $0
            )
        }
    }

    /// The song a heart kept is gone. What plays from then on stays, whatever order the
    /// feed has another day.
    @MainActor
    func testAHeartWhoseSongIsGoneKeepsTheOneThatPlaysInstead() async throws {
        let model = try modelWithOwnSongs()
        let loved = model.posts.filter { $0.seed.isMultiple(of: 3) }
        loved.forEach { model.toggleLike($0) }
        let kept = loved.map { model.song(for: $0)?.id }

        // One of six: only the posts that had it get another.
        let gone = try XCTUnwrap(kept[0])
        model.musicLibrary?.personalTracks.removeAll { $0.id == gone }
        model.photoLibrary.pretendedStatus = .notDetermined
        model.stateLoaded = true
        await model.start()
        let next = loved.map { model.song(for: $0)?.id }
        XCTAssertFalse(next.contains(gone))
        XCTAssertTrue(kept.contains { $0 != gone })
        for (old, new) in zip(kept, next) where old != gone { XCTAssertEqual(new, old) }
        for _ in 0..<2 { XCTAssertEqual(heardNextDay(loved, in: model), next) }
        for (post, song) in zip(loved, next) {
            XCTAssertEqual(
                model.persisted.preferences.otherSongs[post.id], [try XCTUnwrap(song)], "nobody sent it away"
            )
        }

        // All of them, and the page is turned to before the app is opened anew.
        exchangeSongs(in: model, for: (0..<14).map { "new \($0)" })
        forget(model)
        let heard = try loved.map { try open($0, model) }
        XCTAssertGreaterThan(Set(heard).count, 1)
        for _ in 0..<2 { XCTAssertEqual(heardNextDay(loved, in: model), heard) }
    }

    /// The file is there and nothing can play it.
    @MainActor
    func testAHeartWithADamagedSongKeepsTheOneThatPlaysInstead() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let own = (0..<4).map { index in
            PersonalMusicTrack(
                id: "personal:\(index).wav", url: folder.appending(path: "\(index).wav"),
                displayName: "\(index)"
            )
        }
        try Data("x".utf8).write(to: own[0].url)
        for song in own[1...] { try SongLoudnessTests.write(0.0001, to: song.url) }
        let model = try model()
        model.musicLibrary?.personalTracks = own
        let post = model.posts[2]
        model.dealtSongs[post.id] = own[0].id
        model.toggleLike(post)
        model.playback.enter()
        defer { model.playback.stop() }
        XCTAssertEqual(try open(post, model), own[0].id)
        for _ in 0..<200 where model.playback.songHeard == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        let heard = try XCTUnwrap(model.songHeard?.id)
        XCTAssertNotEqual(heard, own[0].id)
        XCTAssertEqual(model.persisted.preferences.otherSongs[post.id], [heard])
        XCTAssertEqual(heardNextDay([post], in: model), [heard])
        XCTAssertEqual(heardNextDay([post], in: model), [heard])
    }

    /// Their own songs, once they are there, are the only ones that play.
    @MainActor
    func testOwnSongsGoRoundTheWholeFeed() throws {
        let model = try model(posts: 24)
        let own = (0..<6).map { index in
            PersonalMusicTrack(
                id: "personal:\(index).mp3", url: URL(filePath: "/songs/\(index).mp3"),
                displayName: "Song \(index)"
            )
        }
        model.musicLibrary?.personalTracks = own
        let heard = model.posts.compactMap { model.song(for: $0)?.id }
        XCTAssertEqual(heard.count, 24)
        XCTAssertEqual(Set(heard), Set(own.map(\.id)))
        for (place, song) in heard.enumerated() {
            XCTAssertFalse(heard[max(0, place - 3)..<place].contains(song), "at \(place)")
        }
        // A song that is gone is replaced, and the other posts keep theirs.
        model.musicLibrary?.personalTracks = Array(own.dropLast())
        let after = model.posts.compactMap { model.song(for: $0)?.id }
        for (before, now) in zip(heard, after) where before != own[5].id {
            XCTAssertEqual(before, now)
        }
        XCTAssertFalse(after.contains(own[5].id))
    }

    /// One song to try it, then ten more: the posts ahead play them all, and nothing
    /// changes behind the reader or under their eyes.
    @MainActor
    func testSongsAddedLaterReachThePostsAhead() throws {
        let folder = try XCTUnwrap(MusicLibrary.personalMusicDirectory())
        func add(_ numbers: Range<Int>) throws {
            for number in numbers {
                try Data("x".utf8).write(to: folder.appending(path: "later-\(number).m4a"))
            }
        }
        defer {
            for number in 0..<11 {
                try? FileManager.default.removeItem(
                    at: folder.appending(path: "later-\(number).m4a")
                )
            }
        }
        let model = try model(posts: 60)
        func heard() throws -> [String] {
            try model.posts.map { try XCTUnwrap(model.song(for: $0)?.id) }
        }
        try add(0..<1)
        XCTAssertEqual(model.refreshPersonalSongs().count, 1)
        let before = try heard()
        XCTAssertEqual(Set(before).count, 1)

        model.onScreenPostID = model.posts[2].id
        try add(1..<11)
        XCTAssertEqual(model.refreshPersonalSongs().count, 11)
        let after = try heard()
        XCTAssertEqual(after[...2], before[...2])
        XCTAssertEqual(Set(after).count, 11, "every song has its turn")
        XCTAssertLessThan(after.filter { $0 == before[0] }.count, 15)

        // Looking at the list, or taking a song away, deals nothing again.
        model.refreshPersonalSongs()
        XCTAssertEqual(try heard(), after)
        try FileManager.default.removeItem(at: folder.appending(path: "later-7.m4a"))
        model.refreshPersonalSongs()
        for (old, new) in zip(after, try heard()) where old != "personal:later-7.m4a" {
            XCTAssertEqual(old, new)
        }
    }

    /// An update took the song out of the app. The post is not silent for it.
    @MainActor
    func testAPostWhoseSongHasLeftTheAppGetsAnother() throws {
        let model = try model(posts: 40, songs: Array(repeating: 0, count: 40))
        func heard(_ id: String) throws -> [String] {
            let row = model.posts.map { post in
                var post = post
                post.trackID = id
                return post
            }
            let songs = try row.map { try XCTUnwrap(model.song(for: $0)?.id, "\(id) is silence") }
            for post in row { XCTAssertNotNil(model.song(for: post, in: row)) }
            return songs
        }
        let songs = try heard("gone")
        XCTAssertGreaterThan(Set(songs).count, 15, "not the same one for all")
        XCTAssertEqual(try heard("gone"), songs, "and always the same one for each")
        XCTAssertEqual(try heard("bff-knock-knock"), songs)

        // A song nobody wants is not the one that steps in, and the others stay.
        let unwanted = songs[0]
        model.persisted.preferences.otherSongs = [
            "one": [unwanted, songs[1]], "two": [unwanted, songs[1]],
        ]
        for (old, new) in zip(songs, try heard("gone")) {
            if old == unwanted { XCTAssertNotEqual(new, unwanted) } else { XCTAssertEqual(new, old) }
        }
        var post = model.posts[5]
        post.trackID = "gone"
        model.playAnotherSong(for: post)
        XCTAssertNotNil(model.persisted.preferences.otherSongs[post.id])
    }

    /// "Another song" led to one that has left the app since. What the reader sent away
    /// on the way there does not come back.
    @MainActor
    func testASongSentAwayStaysAwayWhenItsSuccessorHasLeftTheApp() throws {
        let model = try model(posts: 12)
        let tracks = try XCTUnwrap(model.musicLibrary?.tracks.map(\.id))
        for place in model.posts.indices {
            let post = model.posts[place]
            let other = tracks[(place + 20) % tracks.count]
            for sent in [[post.trackID], [post.trackID, other]] {
                model.persisted.preferences.otherSongs = [post.id: sent + ["bff-knock-knock"]]
                let song = try XCTUnwrap(model.song(for: post)?.id)
                XCTAssertFalse(sent.contains(song), "\(place)")
                XCTAssertEqual(model.song(for: post)?.id, song, "the same one every time")
                // Where the post before it plays that one, and as a part of another post.
                var before = model.posts[(place + 1) % 12]
                before.trackID = song
                let beside = try XCTUnwrap(model.song(for: post, in: [before, post])?.id)
                XCTAssertFalse((sent + [song]).contains(beside), "\(place)")
                var joined = before
                joined.trackID = post.trackID
                joined.madeOf = [before, post]
                XCTAssertFalse(sent.contains(try XCTUnwrap(model.song(for: joined)?.id)))
            }
        }
        // Asked again, it goes on from there.
        let post = model.posts[11]
        let sent = try XCTUnwrap(model.persisted.preferences.otherSongs[post.id])
        model.playAnotherSong(for: post)
        XCTAssertFalse(sent.contains(try XCTUnwrap(model.song(for: post)?.id)))

        // The same with songs of their own, one of which they have taken out again.
        model.musicLibrary?.personalTracks = (0..<4).map {
            PersonalMusicTrack(
                id: "personal:\($0).mp3", url: URL(filePath: "/songs/\($0).mp3"),
                displayName: "Song \($0)"
            )
        }
        model.persisted.preferences.otherSongs = [:]
        for post in model.posts {
            let dealt = try XCTUnwrap(model.song(for: post)?.id)
            model.persisted.preferences.otherSongs = [post.id: [dealt, "personal:gone.mp3"]]
            let song = try XCTUnwrap(model.song(for: post)?.id)
            XCTAssertNotEqual(song, dealt)
            XCTAssertTrue(song.hasPrefix("personal:"))
            model.persisted.preferences.otherSongs = [:]
        }
    }

    /// As the Files app shows them: 2 before 10, whatever the case.
    func testOwnSongsStandInTheOrderOfTheFilesApp() throws {
        final class Elsewhere: FileManager, @unchecked Sendable {
            let place = URL.temporaryDirectory.appending(path: UUID().uuidString)
            override func urls(
                for directory: FileManager.SearchPathDirectory,
                in domainMask: FileManager.SearchPathDomainMask
            ) -> [URL] { [place] }
        }
        let files = Elsewhere()
        defer { try? files.removeItem(at: files.place) }
        let folder = try XCTUnwrap(MusicLibrary.personalMusicDirectory(fileManager: files))
        for name in ["Track 10.mp3", "track 2.m4a", "Track 1.mp3", "Track 1.m4a", "Abend.wav",
                     "Cover.jpg"] {
            try Data("x".utf8).write(to: folder.appending(path: name))
        }
        XCTAssertEqual(MusicLibrary.loadPersonalTracks(fileManager: files).map(\.id), [
            "personal:Abend.wav", "personal:Track 1.m4a", "personal:Track 1.mp3",
            "personal:track 2.m4a", "personal:Track 10.mp3",
        ])
    }

    /// Nobody waits for their first feed any longer because of a song.
    @MainActor
    func testAnAddedSongIsMeasuredOnceThereIsAFeed() async throws {
        let song = try XCTUnwrap(MusicLibrary.personalMusicDirectory())
            .appending(path: "measured-\(UUID().uuidString).wav")
        try SongLoudnessTests.write(0.5, to: song)
        PhoneState.tell(["REPLAY_HEAT": "nominal", "REPLAY_LOW_POWER": "0"])
        defer {
            PhoneState.tell()
            try? FileManager.default.removeItem(at: song)
        }
        let model = try model()
        model.phase = .ready
        let name = try XCTUnwrap(OwnSongNumbers.name(of: song))
        model.waitsForItsVisit = true
        model.refreshPersonalSongs()
        try await Task.sleep(for: .seconds(1))
        XCTAssertNil(SongLoudness.own[name])
        model.waitsForItsVisit = false
        // The page asks for its song.
        XCTAssertNotNil(model.song(for: model.posts[0], in: model.posts))
        for _ in 0..<200 where SongLoudness.own[name] == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(try XCTUnwrap(SongLoudness.own[name]), -6, accuracy: 0.2)
    }

    @MainActor
    func testAPostPlaysTheSongItWasGiven() throws {
        let model = try model()
        XCTAssertEqual(model.posts.count, 8)
        XCTAssertEqual(
            model.posts.map { model.song(for: $0)?.id }, model.posts.map(\.trackID)
        )
        let song = try XCTUnwrap(model.song(for: model.posts[0]))
        XCTAssertEqual(model.musicLibrary?.song(at: song.url), song)
        XCTAssertFalse(song.title.isEmpty)
        XCTAssertNotNil(song.artist)
    }

    @MainActor
    func testAnotherSongStaysWithItsPost() throws {
        let model = try model()
        let post = model.posts[3]
        let others = model.posts.filter { $0.id != post.id }
        let before = others.map { model.song(for: $0)?.id }
        model.playAnotherSong(for: post)

        let song = try XCTUnwrap(model.song(for: post))
        XCTAssertNotEqual(song.id, post.trackID)
        XCTAssertFalse(before.contains(song.id), "a post beside it plays that one")
        XCTAssertEqual(others.map { model.song(for: $0)?.id }, before)
        XCTAssertEqual(model.persisted.preferences.otherSongs[post.id], [post.trackID, song.id])

        let data = try JSONEncoder().encode(model.persisted.preferences)
        let read = try JSONDecoder().decode(UserPreferences.self, from: data)
        XCTAssertEqual(read.otherSongs, model.persisted.preferences.otherSongs)
        let older = try JSONDecoder().decode(UserPreferences.self, from: Data("{}".utf8))
        XCTAssertEqual(older.otherSongs, [:])
    }

    /// The post it was chosen for stands in another one now, which has another name.
    @MainActor
    func testAnotherSongStaysWithAPostThatWasJoined() throws {
        let model = try model()
        let (first, second) = (model.posts[2], model.posts[3])
        model.playAnotherSong(for: second)
        let chosen = try XCTUnwrap(model.song(for: second)?.id)
        var joined = first
        joined.orderedAssetIDs += second.orderedAssetIDs
        joined.madeOf = [first, second]
        XCTAssertNotEqual(chosen, model.song(for: first)?.id)
        XCTAssertEqual(model.song(for: joined)?.id, chosen)
        // What is chosen for the whole counts before that.
        model.playAnotherSong(for: joined)
        XCTAssertNotEqual(model.song(for: joined)?.id, chosen)
    }

    /// An update makes the feed anew, and the same pictures have a post of another name. The
    /// one that was loved keeps its old name in Loved.
    @MainActor
    func testAnotherSongGoesAlongIntoAFeedMadeAnew() throws {
        let model = try model()
        let old = model.posts
        model.persisted.feedState.readerChoices.love(old[2], at: .now)
        for place in [2, 4] { model.playAnotherSong(for: old[place]) }
        let chosen = [2, 4].map { model.song(for: old[$0])?.id }
        var new = old
        for place in new.indices { new[place].id = "new-\(place)" }
        new[4].orderedAssetIDs.append("one more")
        model.persisted.feedState.queue = new
        model.takeSongsAlong(from: old)
        XCTAssertEqual([2, 4].map { model.song(for: new[$0])?.id }, chosen)
        XCTAssertEqual(model.song(for: old[2])?.id, chosen[0])
        XCTAssertNotEqual(chosen, [2, 4].map { old[$0].trackID })
        // Both were sent away from one post each, as before.
        XCTAssertEqual(model.persisted.preferences.otherSongs.count, 2)
    }

    /// Turning a page and hearing the same song go on feels as if nothing had happened.
    @MainActor
    func testTheSongChangesWithEveryPage() throws {
        let model = try model(posts: 9, songs: [0, 0, 1, 1, 1, 1, 2, 0, 0])
        func heard(in row: [PostSpec]) throws -> [String] {
            forget(model)
            return try row.map { try open($0, in: row, model) }
        }
        func changesEverywhere(_ songs: [String]) -> Bool {
            zip(songs, songs.dropFirst()).allSatisfy { $0 != $1 }
        }
        let songs = try heard(in: model.posts)
        XCTAssertTrue(changesEverywhere(songs), "\(songs)")
        // Of those that have the same, the last keeps what the feed gave it.
        for place in [1, 5, 6, 8] { XCTAssertEqual(songs[place], model.posts[place].trackID) }
        // Back through the feed every page has the song it had.
        for place in songs.indices.reversed() {
            XCTAssertEqual(try open(model.posts[place], model), songs[place])
        }

        // Loved is in the order of the hearts, where any two can meet.
        let loved = [7, 0, 8, 3, 5, 6, 1].map { model.posts[$0] }
        XCTAssertTrue(changesEverywhere(try heard(in: loved)))
        // With their own songs as well, down to the last two.
        for count in 2...5 {
            model.musicLibrary?.personalTracks = (0..<count).map {
                PersonalMusicTrack(
                    id: "personal:\($0).mp3", url: URL(filePath: "/songs/\($0).mp3"),
                    displayName: "Song \($0)"
                )
            }
            for step in [1, 2, 4, 5, 7] {
                let row = model.posts.indices.map { model.posts[$0 * step % 9] }
                XCTAssertTrue(changesEverywhere(try heard(in: row)), "\(count) songs, \(step)")
            }
        }
        // Nobody has to go through the whole feed for it, and it is the same answer.
        let row = model.posts
        for place in row.indices {
            XCTAssertEqual(
                model.song(for: row[place], in: row)?.id,
                model.song(for: row[place], in: Array(row[...min(place + 1, row.count - 1)]))?.id
            )
        }
        // One song is one song.
        model.musicLibrary?.personalTracks.removeLast(4)
        XCTAssertEqual(Set(try heard(in: model.posts)).count, 1)
    }

    /// Somebody who goes on asking hears every song before one comes back.
    @MainActor
    func testEverySongComesRound() throws {
        let model = try model(posts: 1)
        let count = try XCTUnwrap(model.musicLibrary?.tracks.count)
        var heard = [try XCTUnwrap(model.song(for: model.posts[0])?.id)]
        for _ in 1..<count {
            model.playAnotherSong(for: model.posts[0])
            heard.append(try XCTUnwrap(model.song(for: model.posts[0])?.id))
        }
        XCTAssertEqual(Set(heard).count, count)
        model.playAnotherSong(for: model.posts[0])
        XCTAssertNotEqual(model.song(for: model.posts[0])?.id, heard.last)
    }

    @MainActor
    private func bring(_ count: Int, to model: AppModel) {
        forget(model)
        model.musicLibrary?.personalTracks = (0..<count).map {
            PersonalMusicTrack(
                id: "personal:\($0).mp3", url: URL(filePath: "/songs/\($0).mp3"),
                displayName: "Song \($0)"
            )
        }
    }

    /// Whoever brought two songs or seven hears another one when they ask, and the same
    /// one when they come back to the page.
    @MainActor
    func testAnotherSongIsKeptWithFewSongsOfTheirOwn() throws {
        let model = try model(posts: 12)
        for count in 2...8 {
            for place in model.posts.indices {
                model.persisted.preferences.otherSongs = [:]
                bring(count, to: model)
                let post = model.posts[place]
                var before = try open(post, model)
                for _ in 0..<3 {
                    model.playAnotherSong(for: post)
                    let chosen = try XCTUnwrap(model.persisted.preferences.otherSongs[post.id]?.last)
                    XCTAssertNotEqual(chosen, before, "\(count) songs, \(place)")
                    XCTAssertEqual(model.song(for: post, in: model.posts)?.id, chosen)
                    before = chosen
                }
                // Turning the page is heard as before, there and back.
                for beside in [place - 1, place + 1] where model.posts.indices.contains(beside) {
                    XCTAssertNotEqual(try open(model.posts[beside], model), before)
                    XCTAssertEqual(try open(post, model), before, "\(count) songs, \(place)")
                }
            }
            // Asked for on every page, each of them stays, also when the app is opened again.
            for post in model.posts { model.playAnotherSong(for: post) }
            for _ in 0..<2 {
                for post in model.posts {
                    let songs = model.persisted.preferences.otherSongs[post.id]
                    XCTAssertEqual(try open(post, model), songs?.last)
                }
                bring(count, to: model)
            }
        }
    }

    /// Settings says that their own songs play instead of the app's.
    @MainActor
    func testOwnSongsPlayWhereAnotherOfTheAppsWasChosenBefore() throws {
        let model = try model()
        let post = model.posts[3]
        model.playAnotherSong(for: post)
        let chosen = model.song(for: post)?.id
        bring(4, to: model)
        XCTAssertEqual(model.song(for: post)?.id.hasPrefix("personal:"), true)
        // A heart and another song hold among their own.
        let loved = model.song(for: post, in: model.posts)?.id
        model.toggleLike(post)
        XCTAssertEqual(heardNextDay([post], in: model), [loved])
        model.playAnotherSong(for: post)
        let own = model.song(for: post)?.id
        XCTAssertNotEqual(own, loved)
        XCTAssertEqual(own?.hasPrefix("personal:"), true)
        // Without their songs it is the one they chose of the app's.
        bring(0, to: model)
        XCTAssertEqual(model.song(for: post)?.id, chosen)
        bring(4, to: model)
        XCTAssertEqual(model.song(for: post)?.id, own)
    }

    /// Looking for the right one on two posts does not take the others out of the feed.
    @MainActor
    func testASongPassedByIsNotSentAway() throws {
        let model = try model(posts: 40)
        bring(8, to: model)
        let (one, two) = (model.posts[3], model.posts[30])
        for (place, post) in model.posts.enumerated() {
            let song = post.id == two.id ? 3 : place
            model.dealtSongs[post.id] = "personal:\((song + 5) % 8).mp3"
        }
        for post in [one, two] {
            for _ in 0..<5 { model.playAnotherSong(for: post) }
        }
        let passed = [one, two].map {
            Set(model.persisted.preferences.otherSongs[$0.id]?.dropFirst().dropLast() ?? [])
        }
        XCTAssertFalse(passed[0].isDisjoint(with: passed[1]))
        let others = model.posts.filter { ![one.id, two.id].contains($0.id) }
        let heard = Set(others.compactMap { model.song(for: $0)?.id })
        XCTAssertEqual(heard, Set((1..<8).map { "personal:\($0).mp3" }), "all but the first")
    }

    /// The page in front plays what they have just added, and a song that is taken away
    /// stops there too.
    @MainActor
    func testAddingAndDeletingIsHeardOnThePageInFront() async throws {
        let bundled = try MusicLibrary.load()
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = try (0..<2).map { index in
            let file = folder.appending(path: "front-\(index).m4a")
            try FileManager.default.copyItem(
                at: try XCTUnwrap(bundled.song(id: bundled.tracks[index].id)?.url), to: file
            )
            return file
        }
        let model = try model()
        defer {
            for song in MusicLibrary.loadPersonalTracks() where song.displayName.hasPrefix("front-") {
                try? FileManager.default.removeItem(at: song.url)
            }
            try? FileManager.default.removeItem(at: folder)
        }
        let front = model.posts[2]
        let given = try XCTUnwrap(model.song(for: front, in: model.posts)?.url)
        model.playback.transitionMusic(to: given)
        // On the wall nothing plays, whatever is added.
        model.playback.transitionMusic(to: nil)
        let first = await model.addPersonalSongs([files[0]])
        XCTAssertNil(first)
        XCTAssertNil(model.playback.songWanted)
        model.removePersonalSong(try XCTUnwrap(model.musicLibrary?.personalTracks.first))

        model.playback.transitionMusic(to: model.song(for: front, in: model.posts)?.url)
        XCTAssertEqual(model.playback.songWanted, given)
        _ = await model.addPersonalSongs(files)
        let own = try XCTUnwrap(model.musicLibrary?.personalTracks)
        XCTAssertEqual(own.count, 2)
        let playing = try XCTUnwrap(own.first { $0.url == model.playback.songWanted })
        let other = try XCTUnwrap(own.first { $0.url != model.playback.songWanted })
        model.removePersonalSong(playing)
        XCTAssertEqual(model.playback.songWanted, other.url)
        model.removePersonalSong(other)
        XCTAssertEqual(model.playback.songWanted, given)
    }

    /// Songs that come and go in the Files app while this one waits behind it.
    @MainActor
    func testSongsChangedInFilesAreNoticedOnReturn() async throws {
        let folder = try XCTUnwrap(MusicLibrary.personalMusicDirectory())
        let names = (0..<14).map { "files-\($0).m4a" }
        func files() -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil
            )) ?? []).filter { $0.lastPathComponent.hasPrefix("files-") }
        }
        func removeAll() { for file in files() { try? FileManager.default.removeItem(at: file) } }
        removeAll()
        defer { removeAll() }
        let model = try model(posts: 60)
        model.photoLibrary.pretendedStatus = .notDetermined
        model.started = true
        model.stateLoaded = true
        func comeBack() async throws {
            model.returnToFeed()
            let there = Set(files().map { "personal:" + $0.lastPathComponent })
            for _ in 0..<100 where Set(model.musicLibrary?.personalTracks.map(\.id) ?? []) != there {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(Set(model.musicLibrary?.personalTracks.map(\.id) ?? []), there)
        }
        func plays() -> String? {
            model.playback.songWanted.flatMap { model.musicLibrary?.song(at: $0)?.id }
        }
        let given = try open(model.posts[2], model)
        for name in names { try Data("x".utf8).write(to: folder.appending(path: name)) }
        try await comeBack()
        XCTAssertEqual(plays(), given, "the song of this page plays on")
        XCTAssertTrue(MusicLibrary.isOwn(try open(model.posts[3], model)))

        // Nothing new there, nothing new here.
        let (dealt, playing) = (model.dealtSongs, try XCTUnwrap(plays()))
        model.returnToFeed()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(model.dealtSongs, dealt)
        XCTAssertEqual(plays(), playing)

        // Another one is taken away, and then the one that plays gets another name.
        let other = try XCTUnwrap(files().first { "personal:" + $0.lastPathComponent != playing })
        try FileManager.default.removeItem(at: other)
        try await comeBack()
        XCTAssertEqual(plays(), playing)
        try FileManager.default.moveItem(
            at: folder.appending(path: String(playing.dropFirst("personal:".count))),
            to: folder.appending(path: "files-renamed.m4a")
        )
        try await comeBack()
        let after = try XCTUnwrap(plays())
        XCTAssertNotEqual(after, playing)
        XCTAssertTrue(MusicLibrary.isOwn(after))

        // All of them are gone: passed over at once, and not tried one after the other.
        removeAll()
        try await comeBack()
        XCTAssertEqual(plays(), model.posts[3].trackID)
        XCTAssertTrue(model.playback.unplayableSongs.isEmpty)
    }

    /// One file is gone and one is damaged: the next song they brought steps in, and one
    /// of the app's when there is none. The songs come back with their files.
    @MainActor
    func testASongThatDoesNotOpenIsReplacedOnItsPage() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let own = (0..<3).map { index in
            PersonalMusicTrack(
                id: "personal:\(index).wav", url: folder.appending(path: "\(index).wav"),
                displayName: "\(index)"
            )
        }
        try Data("x".utf8).write(to: own[1].url)
        try SongLoudnessTests.write(0.0001, to: own[2].url)
        let model = try model()
        model.musicLibrary?.personalTracks = own
        let post = model.posts[2]
        model.dealtSongs[post.id] = own[0].id
        func plays(_ url: URL?) async throws {
            for _ in 0..<200 where model.playback.songHeard != url || url == nil {
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTAssertEqual(model.playback.songHeard, url)
        }
        model.playback.enter()
        defer { model.playback.stop() }
        model.playback.transitionMusic(to: model.song(for: post, in: model.posts)?.url)
        try await plays(own[2].url)
        XCTAssertEqual(model.song(for: post, in: model.posts)?.id, own[2].id)
        XCTAssertEqual(model.playback.unplayableSongs, [own[0].url, own[1].url])

        // Its file is back. The page goes on with what it plays until the app is opened anew.
        model.playback.leave()
        try SongLoudnessTests.write(0.0001, to: own[0].url)
        model.playback.enter()
        for _ in 0..<200 where model.playback.unplayableSongs != [own[1].url] {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(model.playback.unplayableSongs, [own[1].url])
        try await plays(own[2].url)
        model.playback.transitionMusic(to: nil)
        XCTAssertEqual(try open(post, model), own[2].id)
        forget(model)
        model.dealtSongs[post.id] = own[0].id
        XCTAssertEqual(try open(post, model), own[0].id)
        try await plays(own[0].url)

        // Nothing they brought can be opened.
        for song in own { try? FileManager.default.removeItem(at: song.url) }
        model.playback.leave()
        model.playback.enter()
        let given = model.musicLibrary?.song(id: post.trackID)?.url
        try await plays(given)
    }

    /// Taking a song away is heard where it plays and nowhere else.
    @MainActor
    func testDeletingASongLeavesAnotherOneThatPlaysAlone() throws {
        let folder = try XCTUnwrap(MusicLibrary.personalMusicDirectory())
        let files = (0..<3).map { folder.appending(path: "three-\($0).m4a") }
        defer { for file in files { try? FileManager.default.removeItem(at: file) } }
        let model = try model(posts: 12)
        func open(_ place: Int) -> URL? {
            model.playback.transitionMusic(
                to: model.song(for: model.posts[place], in: model.posts)?.url
            )
            return model.playback.songWanted
        }
        for place in 0..<11 {
            for gone in 0..<2 {
                for file in files { try Data("x".utf8).write(to: file) }
                model.persisted.preferences.otherSongs = [:]
                forget(model)
                XCTAssertEqual(model.refreshPersonalSongs().count, 3)
                for before in 0..<place { _ = open(before) }
                let playing = try XCTUnwrap(open(place))
                let others = try XCTUnwrap(model.musicLibrary?.personalTracks)
                    .filter { $0.url != playing }
                model.removePersonalSong(others[gone])
                XCTAssertEqual(model.playback.songWanted, playing, "page \(place)")
                // Turning the page is heard, there and back.
                XCTAssertEqual(open(place + 1), others[1 - gone].url, "page \(place)")
                XCTAssertEqual(open(place), playing, "page \(place)")
                // Another one is another one than what is heard.
                model.playAnotherSong(for: model.posts[place])
                XCTAssertEqual(model.playback.songWanted, others[1 - gone].url, "page \(place)")
            }
        }
    }

    /// One of three files is damaged. Whoever comes back to a page with a good song hears it
    /// go on, however the songs would be dealt with the damaged one among them.
    @MainActor
    func testComingBackLeavesASongThatPlaysAlone() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let own = (0..<3).map { index in
            PersonalMusicTrack(
                id: "personal:\(index).wav", url: folder.appending(path: "\(index).wav"),
                displayName: "\(index)"
            )
        }
        try Data("x".utf8).write(to: own[0].url)
        for song in own[1...] { try SongLoudnessTests.write(0.0001, to: song.url) }
        let model = try model()
        model.musicLibrary?.personalTracks = own
        for (place, song) in [0, 1, 2, 1, 2, 1, 2, 1].enumerated() {
            model.dealtSongs[model.posts[place].id] = own[song].id
        }
        func until(_ isTrue: () -> Bool) async throws {
            for _ in 0..<200 where !isTrue() { try await Task.sleep(for: .milliseconds(25)) }
            XCTAssertTrue(isTrue())
        }
        func open(_ place: Int) {
            model.playback.transitionMusic(
                to: model.song(for: model.posts[place], in: model.posts)?.url
            )
        }
        model.playback.enter()
        defer { model.playback.stop() }
        open(0)
        try await until { model.playback.unplayableSongs == [own[0].url] }
        open(3)
        let playing = try XCTUnwrap(model.playback.songWanted)
        try await until { model.playback.songHeard == playing }
        for _ in 0..<2 {
            model.playback.leave()
            model.playback.enter()
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertEqual(model.playback.unplayableSongs, [own[0].url], "it still does not open")
            XCTAssertEqual(model.playback.songWanted, playing)
        }
        open(4)
        XCTAssertNotEqual(model.playback.songWanted, playing)
    }

    /// The one whose turn it is is damaged. The search goes on from there, and the song just
    /// sent away does not come back. With two of which one opens nothing is offered.
    @MainActor
    func testAnotherSongLandingOnADamagedFileGoesOn() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let own = (0..<3).map { index in
            PersonalMusicTrack(
                id: "personal:\(index).wav", url: folder.appending(path: "\(index).wav"),
                displayName: "\(index)"
            )
        }
        for song in own { try SongLoudnessTests.write(0.0001, to: song.url) }
        try Data("x".utf8).write(to: own[1].url)
        let model = try model()
        model.musicLibrary?.personalTracks = own
        // The pages beside it play the third.
        for (place, song) in [1, 2, 0, 2, 0, 2, 0, 2].enumerated() {
            model.dealtSongs[model.posts[place].id] = own[song].id
        }
        let post = model.posts[2]
        func plays(_ song: PersonalMusicTrack) async throws {
            for _ in 0..<200 where model.playback.songHeard != song.url {
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTAssertEqual(model.playback.songHeard, song.url)
        }
        model.playback.enter()
        defer { model.playback.stop() }
        XCTAssertEqual(try open(post, model), own[0].id)
        try await plays(own[0])
        model.playAnotherSong(for: post)
        XCTAssertEqual(model.playback.songWanted, own[1].url)
        try await plays(own[2])
        XCTAssertEqual(model.persisted.preferences.otherSongs[post.id], [own[0].id, own[2].id])
        // And the next page is another one again.
        XCTAssertEqual(try open(model.posts[3], model), own[0].id)

        XCTAssertTrue(model.canPlayAnotherSong)
        model.musicLibrary?.personalTracks.removeLast()
        XCTAssertFalse(model.canPlayAnotherSong)
        let playing = model.playback.songWanted
        model.playAnotherSong(for: model.posts[3])
        XCTAssertEqual(model.playback.songWanted, playing)
        model.musicLibrary?.personalTracks = [own[0]]
        XCTAssertFalse(model.canPlayAnotherSong)
        model.musicLibrary?.personalTracks = []
        XCTAssertTrue(model.canPlayAnotherSong, "the app's own")
    }

    /// Once may be the post. Twice is the song.
    @MainActor
    func testASongSentAwayTwiceIsNotHeardAgain() throws {
        let model = try model(posts: 9, songs: [0, 1, 2, 3, 0, 4, 5, 6, 0])
        let song = model.posts[0].trackID
        model.playAnotherSong(for: model.posts[0])
        XCTAssertEqual(model.song(for: model.posts[8])?.id, song)
        XCTAssertTrue(model.wantedTracks.contains { $0.id == song })

        model.playAnotherSong(for: model.posts[4])
        XCTAssertNotNil(model.song(for: model.posts[8]))
        XCTAssertNotEqual(model.song(for: model.posts[8])?.id, song)
        XCTAssertFalse(model.wantedTracks.contains { $0.id == song })
    }

    /// With one song for everything the next photograph has the same one, in the feed and in
    /// Loved. The screen stays on for each of them anew.
    @MainActor
    func testEveryPhotographInFrontIsListenedToAnew() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let own = PersonalMusicTrack(
            id: "personal:0.wav", url: folder.appending(path: "0.wav"), displayName: "0"
        )
        try SongLoudnessTests.write(0.0001, to: own.url)
        let model = try model()
        model.musicLibrary?.personalTracks = [own]
        let posts = model.posts
        XCTAssertNil(model.listening)
        model.playback.enter()
        defer { model.playback.stop() }
        model.didShowPost(id: posts[0].id)
        for _ in 0..<200 where model.playback.songHeard == nil { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertEqual(model.playback.songHeard, own.url)

        /// Whether the app hears of it, and what it hears.
        func isNew(_ turn: () -> Void) -> Bool {
            let before = model.listening
            nonisolated(unsafe) var isTold = false
            withObservationTracking { _ = model.listening } onChange: { isTold = true }
            turn()
            XCTAssertNotNil(model.listening)
            return isTold && model.listening != before
        }
        XCTAssertTrue(isNew { model.didShowPost(id: posts[1].id) }, "the next post")
        XCTAssertFalse(isNew { model.keepReady(postID: posts[1].id, page: 0) }, "nobody has turned a page")
        model.lovedShelf = [posts[5], posts[6]]
        XCTAssertTrue(isNew { model.keepReady(postID: posts[5].id, page: 0) }, "Loved")
        XCTAssertTrue(isNew { model.keepReady(postID: posts[6].id, page: 0) }, "the next one there")
        XCTAssertTrue(isNew { model.keepReady(postID: posts[6].id, page: 1) }, "and its second page")
        XCTAssertFalse(isNew { model.didShowPost(id: posts[2].id, activation: .automatic) }, "under Loved")
    }
}
#endif
