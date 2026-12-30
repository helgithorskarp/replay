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

    /// What each of them plays when it is opened another day: the feed has another order
    /// then, and nothing is dealt yet.
    @MainActor
    private func heardNextDay(_ posts: [PostSpec], in model: AppModel) -> [String?] {
        model.dealtSongs = [:]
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
            try row.map { try XCTUnwrap(model.song(for: $0, in: row)?.id) }
        }
        func changesEverywhere(_ songs: [String]) -> Bool {
            zip(songs, songs.dropFirst()).allSatisfy { $0 != $1 }
        }
        let songs = try heard(in: model.posts)
        XCTAssertTrue(changesEverywhere(songs), "\(songs)")
        // Every second one keeps what the feed gave it.
        for place in [0, 2, 4, 6, 7] { XCTAssertEqual(songs[place], model.posts[place].trackID) }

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
}
#endif
