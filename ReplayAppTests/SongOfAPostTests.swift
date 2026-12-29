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
                trackID: library.tracks[songs?[index] ?? index].id, seed: UInt64(index),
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
        }
        return model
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
