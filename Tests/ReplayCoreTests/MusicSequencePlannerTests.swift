import Foundation
import Testing
@testable import ReplayCore

@Suite
struct MusicSequencePlannerTests {
    /// The reader's own songs: none again soon, and every one of them heard.
    @Test(arguments: [2, 3, 5, 14, 30])
    func ownSongsGoRoundTheFeed(count: Int) {
        let songs = (0..<count).map { "personal:Song \($0).mp3" }
        let posts = (0..<130).map { "post:\($0):story" }
        let dealt = MusicSequencePlanner.deal(songs, over: posts)
        let heard = posts.compactMap { dealt[$0] }
        #expect(heard.count == posts.count)
        #expect(Set(heard) == Set(songs))
        for (place, song) in heard.enumerated() {
            #expect(!heard[max(0, place - count / 2)..<place].contains(song))
        }
    }

    @Test
    func aPostThatSlipsInLeavesTheOthersTheirSongs() {
        let songs = (0..<14).map { "personal:Song \($0).mp3" }
        let posts = (0..<130).map { "post:\($0):story" }
        let dealt = MusicSequencePlanner.deal(songs, over: posts)
        var grown = posts
        grown.insert("post:new", at: 40)
        grown.append("post:last")
        // While the app is open no song changes.
        let kept = MusicSequencePlanner.deal(songs, over: grown, keeping: dealt)
        #expect(posts.allSatisfy { kept[$0] == dealt[$0] })
        #expect(kept["post:new"] != nil)
        #expect(kept["post:new"] != dealt[posts[39]])
        #expect(kept["post:new"] != dealt[posts[40]])
        // The next time it is opened few do.
        let again = MusicSequencePlanner.deal(songs, over: grown)
        #expect(posts.count { again[$0] != dealt[$0] } < posts.count / 3)
    }

    @Test
    func oneOwnSongPlaysEverywhereAndNoSongNowhere() {
        let one = MusicSequencePlanner.deal(["only"], over: ["a", "b", "c"])
        #expect(one == ["a": "only", "b": "only", "c": "only"])
        #expect(MusicSequencePlanner.deal([], over: ["a"]).isEmpty)
    }

    @Test
    func assignmentIsDeterministicAndEnforcesThreePostCooldown() throws {
        let tracks = (0..<9).map {
            sequenceTrack($0, energy: 0.38 + Double($0) * 0.015)
        }
        let posts = (0..<18).map(sequencePost)
        let moods = Dictionary(uniqueKeysWithValues: posts.map {
            (
                $0.provenance.candidateID,
                MusicMoodVector(
                    energy: 0.46,
                    valence: 0.62,
                    warmth: 0.78,
                    night: 0.12
                )
            )
        })
        let prior = ["track-0", "track-1", "track-2"]

        let first = try MusicSequencePlanner.assign(
            posts: posts,
            moodsByCandidateID: moods,
            tracks: tracks,
            priorTrackIDs: prior
        )
        let second = try MusicSequencePlanner.assign(
            posts: posts,
            moodsByCandidateID: moods,
            tracks: tracks,
            priorTrackIDs: prior
        )

        #expect(first == second)
        var history = prior
        for post in first {
            #expect(!history.suffix(3).contains(post.trackID))
            history.append(post.trackID)
        }
        #expect(Set(first.prefix(5).map(\.trackID)).count >= 4)
    }

    /// A feed made anew deals its songs again. What somebody gave a heart keeps the one it had
    /// then, and no post close to it plays the same.
    @Test
    func aPostWithAHeartKeepsItsSong() throws {
        let tracks = (0..<12).map { sequenceTrack($0, energy: 0.2 + Double($0) * 0.05) }
        let posts = (0..<30).map(sequencePost)
        let moods = Dictionary(uniqueKeysWithValues: posts.enumerated().map {
            ($1.provenance.candidateID, MusicMoodVector(
                energy: 0.2 + Double($0 % 7) * 0.1, valence: 0.6, warmth: 0.7, night: 0.1
            ))
        })
        func songs(_ choices: ReaderChoices) throws -> [String] {
            try MusicSequencePlanner.assign(
                posts: posts, moodsByCandidateID: moods, tracks: tracks,
                keeping: choices.songs(of: posts)
            ).map(\.trackID)
        }
        let dealt = try songs(ReaderChoices())
        var choices = ReaderChoices()
        // The song that another post two places on would play, so that one has to choose again.
        for (place, song) in [(6, dealt[8]), (17, dealt[19]), (20, "a song that is gone")] {
            #expect(dealt[place] != song)
            // The feed has it under another name now.
            var loved = posts[place]
            (loved.id, loved.trackID) = ("then \(place)", song)
            choices.love(loved, at: .now)
        }
        let kept = try songs(choices)
        #expect(kept[6] == dealt[8] && kept[17] == dealt[19])
        #expect(tracks.map(\.id).contains(kept[20]))
        for place in kept.indices {
            #expect(!kept[max(0, place - 3)..<place].contains(kept[place]), "\(place)")
        }
    }

    @Test
    func cooldownStaysInsideTheClosestMusicalNeighborhood() throws {
        let close = (0..<5).map {
            sequenceTrack($0, energy: 0.40 + Double($0) * 0.01)
        }
        let remote = (5..<9).map {
            sequenceTrack($0, energy: 0.98, tags: ["night", "club"])
        }
        let tracks = close + remote
        let posts = (0..<20).map(sequencePost)
        let moods = Dictionary(uniqueKeysWithValues: posts.map {
            (
                $0.provenance.candidateID,
                MusicMoodVector(
                    energy: 0.42,
                    valence: 0.6,
                    warmth: 0.9,
                    night: 0.05
                )
            )
        })

        let assigned = try MusicSequencePlanner.assign(
            posts: posts,
            moodsByCandidateID: moods,
            tracks: tracks
        )

        let closeIDs = Set(close.map(\.id))
        #expect(assigned.allSatisfy { closeIDs.contains($0.trackID) })
    }

    @Test
    func variedFeedGivesTheWholeCatalogMeaningfulExposure() throws {
        let tracks = [
            sequenceTrack(0, energy: 0.34, tags: ["warm", "lofi"]),
            sequenceTrack(1, energy: 0.43, tags: ["warm", "daylight"]),
            sequenceTrack(2, energy: 0.91, tags: ["night", "action"]),
            sequenceTrack(3, energy: 0.69, tags: ["night", "neon"]),
            sequenceTrack(4, energy: 0.73, tags: ["warm", "travel"]),
            sequenceTrack(5, energy: 0.54, tags: ["night", "reflective"]),
            sequenceTrack(6, energy: 0.40, tags: ["minimal", "space"]),
            sequenceTrack(7, energy: 0.76, tags: ["night", "upbeat"]),
            sequenceTrack(8, energy: 0.84, tags: ["night", "club"])
        ]
        let posts = (0..<54).map(sequencePost)
        let targetMoods = [
            MusicMoodVector(energy: 0.35, valence: 0.62, warmth: 0.9, night: 0.05),
            MusicMoodVector(energy: 0.84, valence: 0.7, warmth: 0.4, night: 0.92),
            MusicMoodVector(energy: 0.62, valence: 0.65, warmth: 0.72, night: 0.25)
        ]
        let moods = Dictionary(uniqueKeysWithValues: posts.enumerated().map {
            (
                $0.element.provenance.candidateID,
                targetMoods[$0.offset % targetMoods.count]
            )
        })

        let assigned = try MusicSequencePlanner.assign(
            posts: posts,
            moodsByCandidateID: moods,
            tracks: tracks
        )

        #expect(Set(assigned.map(\.trackID)).count == tracks.count)
    }

    /// The moods of a feed bunch together: here every post measures between .30 and
    /// .40. The liveliest of them still gets one of the liveliest songs, and the
    /// calmest one of the calmest.
    @Test
    func aPostGetsTheSongThatStandsWhereItStands() throws {
        let tracks = (0..<20).map { sequenceTrack($0, energy: 0.1 + Double($0) * 0.04) }
        let posts = (0..<20).map(sequencePost)
        let moods = Dictionary(uniqueKeysWithValues: posts.enumerated().map {
            (
                $0.element.provenance.candidateID,
                MusicMoodVector(
                    energy: 0.30 + Double($0.offset) * 0.005,
                    valence: 0.6, warmth: 0.6, night: 0
                )
            )
        })
        let energies = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0.energy) })
        let assigned = try MusicSequencePlanner.assign(
            posts: posts, moodsByCandidateID: moods, tracks: tracks
        ).compactMap { energies[$0.trackID] }

        #expect(Set(assigned).count > tracks.count * 3 / 4)
        let calm = assigned.prefix(5).reduce(0, +) / 5
        let lively = assigned.suffix(5).reduce(0, +) / 5
        #expect(lively - calm > 0.35, "calm \(calm), lively \(lively)")
    }

    @Test
    func standingsSpreadAFeedAndLeaveASinglePostWhereItIs() {
        #expect(MusicStanding.standings([]) == [])
        #expect(abs(MusicStanding.standings([0.32])[0] - 0.32) < 0.1)
        let bunched = MusicStanding.standings((0..<90).map { 0.5 + Double($0) * 0.0001 })
        #expect(bunched[0] < 0.1)
        #expect(bunched[89] > 0.9)
        #expect(bunched == bunched.sorted())
        let equal = MusicStanding.standings([0.7, 0.7, 0.7])
        #expect(Set(equal).count == 1)
    }

    @Test
    func anotherSongIsTheNearestThatHasNotBeenSentAway() {
        let tracks = (0..<9).map { sequenceTrack($0, energy: 0.1 + Double($0) * 0.1) }
        let next = MusicSequencePlanner.another(than: "track-4", among: tracks, avoiding: [])
        #expect(["track-3", "track-5"].contains(next?.id))
        let third = MusicSequencePlanner.another(
            than: "track-4", among: tracks, avoiding: ["track-3", "track-5"]
        )
        #expect(["track-2", "track-6"].contains(third?.id))
        #expect(MusicSequencePlanner.another(
            than: "track-0", among: tracks, avoiding: Set(tracks.map(\.id))
        ) == nil)
        // A song that is no longer shipped still has a successor.
        #expect(MusicSequencePlanner.another(than: "gone", among: tracks, avoiding: []) != nil)
    }

    @Test
    func picturesDecideTheMood() {
        func mood(_ words: [[String]], hour: Int = 14, season: Season = .summer) -> MusicMoodVector {
            var hours = Array(repeating: 0, count: 24)
            hours[hour] = words.count
            return PostMood.mood(
                words: words, features: ClusterFeatures(localHourHistogram: hours),
                season: season, isHard: false
            )
        }
        let stadium = mood([["people", "crowd", "stadium"], ["sport", "grass"]])
        let baby = mood([["baby", "people"], ["bedding", "baby"]])
        let lake = mood([["outdoor", "sky", "lake"], ["mountain", "sky"]])
        let desk = mood([["wood_processed"], ["material"]])
        #expect(stadium.energy > desk.energy)
        #expect(desk.energy > lake.energy)
        #expect(lake.energy > baby.energy)
        #expect(baby.warmth > stadium.warmth)
        #expect(mood([["christmas_tree"]]).valence > desk.valence)
        #expect(mood([["people"]], hour: 23).night > 0.9)
        #expect(mood([["snow"]], season: .winter).warmth < mood([["snow"]]).warmth)
        #expect(mood([]).energy.isFinite)
    }

    private func mood(
        _ words: [[String]], hour: Int = 14, season: Season = .autumn, isHard: Bool = false
    ) -> MusicMoodVector {
        var hours = Array(repeating: 0, count: 24)
        hours[hour] = words.count
        return PostMood.mood(
            words: words, features: ClusterFeatures(localHourHistogram: hours),
            season: season, isHard: isHard
        )
    }

    /// Vision says "celebration" of a wreath as surely as "wreath".
    @Test
    func aHardDayIsNeitherLivelyNorGlad() {
        let plain = mood([["material"]])
        let funeral = mood([["carnation"], ["people", "adult", "tree", "fence", "foliage",
            "structure", "plant", "wood_natural", "monument", "grave"],
            ["celebration", "wreath", "grave"]], isHard: true)
        #expect(funeral.energy < plain.energy - 0.2)
        #expect(funeral.valence < plain.valence - 0.2)
        let ward = mood([["interior_room", "hospital", "bed"]], hour: 23, isHard: true)
        #expect(ward.energy < plain.energy - 0.2 && ward.valence < plain.valence - 0.2)
        // Advent and a birth stay as glad as they were.
        #expect(mood([["celebration", "wreath"]]).valence > plain.valence)
        #expect(mood([["hospital", "people", "baby"]]).valence > plain.valence)
    }

    @Test
    func nightAloneMakesNothingLively() {
        for quiet in [["food", "table"], ["people", "adult"], ["baby", "bed"]] {
            #expect(mood([quiet], hour: 1).energy < mood([quiet], hour: 14).energy)
        }
        #expect(mood([["dancing", "crowd"]], hour: 1).energy
            > mood([["dancing", "crowd"]], hour: 14).energy)
        #expect(mood([["fireworks"]], hour: 23).energy > mood([["fireworks"]], hour: 14).energy)
    }

    /// One night in a feed of days: a supper, a bandaged hand and a sleeping child are
    /// quiet, a dance floor is not.
    @Test
    func theNightHasItsOwnQuietSongs() throws {
        let tracks = try MusicManifest.decode(
            Data(contentsOf: musicDirectory().appending(path: "manifest.json"))
        ).tracks
        let middle = tracks.map(\.energy).sorted()[tracks.count / 2]
        let days = [
            mood([["people"]]), mood([["beach", "sky"]]), mood([["baby"]]),
            mood([["snow"]], season: .winter), mood([["dog"], ["garden"]]), mood([["material"]]),
        ]
        func energy(of night: MusicMoodVector, at place: Int) throws -> Double {
            let posts = (0..<40).map(sequencePost)
            let moods = Dictionary(uniqueKeysWithValues: posts.enumerated().map {
                ($1.provenance.candidateID, $0 == place ? night : days[($0 * 5 + $0 / 7) % 6])
            })
            let song = try MusicSequencePlanner.assign(
                posts: posts, moodsByCandidateID: moods, tracks: tracks
            )[place].trackID
            return try #require(tracks.first { $0.id == song }).energy
        }
        for place in stride(from: 0, to: 40, by: 3) {
            for quiet in [["food", "table"], ["people", "adult", "jacket"], ["baby", "bed"]] {
                #expect(try energy(of: mood([quiet], hour: 1), at: place) <= middle, "\(quiet)")
            }
            #expect(try energy(of: mood([["dancing", "crowd"]], hour: 1), at: place) > middle)
        }
    }

    /// Wherever it stands in a long feed, whatever was played before it.
    @Test
    func aHardDayGetsACalmSongOfTheShippedOnes() throws {
        let tracks = try MusicManifest.decode(
            Data(contentsOf: musicDirectory().appending(path: "manifest.json"))
        ).tracks
        let energies = tracks.map(\.energy).sorted()
        let valences = tracks.map(\.valence).sorted()
        let songs = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        let ordinary = [
            mood([["people"]]), mood([["beach", "sky"]]), mood([["baby"]]),
            mood([["food"]], hour: 22), mood([["snow"]], season: .winter),
            mood([["dancing"]], hour: 23), mood([["dog"], ["garden"]]), mood([["material"]]),
        ]
        let grave = mood([["flower"], ["grave", "wreath", "celebration"]], isHard: true)
        for place in 0..<60 {
            let posts = (0..<60).map(sequencePost)
            let moods = Dictionary(uniqueKeysWithValues: posts.enumerated().map {
                ($1.provenance.candidateID, $0 == place ? grave : ordinary[($0 * 5 + $0 / 7) % 8])
            })
            let assigned = try MusicSequencePlanner.assign(
                posts: posts, moodsByCandidateID: moods, tracks: tracks
            )
            let song = try #require(songs[assigned[place].trackID])
            #expect(song.energy <= energies[tracks.count / 2], "\(place): \(song.id)")
            #expect(song.valence < valences[tracks.count * 2 / 3], "\(place): \(song.id)")
        }
    }

    /// An audio file without a manifest entry has no licence record.
    @Test
    func shippedManifestAndBundledAudioDescribeTheSameCatalogue() throws {
        let music = musicDirectory()
        let manifest = try MusicManifest.decode(
            Data(contentsOf: music.appending(path: "manifest.json"))
        )
        let declared = Set(manifest.tracks.map(\.filename))
        let onDisk = Set(
            try FileManager.default
                .contentsOfDirectory(atPath: music.path())
                .filter { $0.hasSuffix(".m4a") }
        )
        #expect(declared == onDisk, "manifest and Music/ disagree")
        #expect(declared.count == manifest.tracks.count, "two ids share one file")
        for track in manifest.tracks {
            #expect(MusicLicensePolicy.isAllowed(track.license))
            if MusicLicensePolicy.requiresAttribution(track.license) {
                #expect(!(track.attribution ?? "").isEmpty, "\(track.id) lacks credit")
            }
            // The feed names every song it plays.
            #expect(!(track.title ?? "").isEmpty, "\(track.id) lacks a title")
            #expect(!(track.artist ?? "").isEmpty, "\(track.id) lacks an artist")
        }
    }

    /// Somebody who looks a song up in the credits lands on its own page.
    @Test
    func everySongLeadsToWhereItComesFrom() throws {
        let tracks = try MusicManifest.decode(
            Data(contentsOf: musicDirectory().appending(path: "manifest.json"))
        ).tracks
        let library = "https://www.scottbuckley.com.au/library/"
        let songs = tracks.filter { $0.artist == "Scott Buckley" }
        #expect(songs.count == 8)
        for song in songs {
            let page = (song.title ?? "").lowercased().replacingOccurrences(of: " ", with: "-")
            #expect(song.license == "CC-BY-4.0: \(library)\(page)/")
        }
        // Made with voices nobody names, or called after what the app says it does not show.
        #expect(!tracks.contains { $0.license.contains("Slam_Funk") })
        for title in ["Hangover", "Where I’m High"] {
            #expect(!tracks.contains { $0.title == title })
        }
    }

    /// What we write about the songs is what we ship.
    @Test
    func thePapersCountTheSongs() throws {
        let music = musicDirectory()
        let count = try MusicManifest.decode(
            Data(contentsOf: music.appending(path: "manifest.json"))
        ).tracks.count
        for (paper, phrases) in [
            ("README.md", ["contains \(count) instrumental tracks"]),
            ("Music/README.md", ["ships \(count) instrumental tracks"]),
            ("docs/app-store.md", [
                "content: \(count) songs", "All \(count) songs", "None of the \(count) songs",
                "in place of the \(count)",
            ]),
        ] {
            let text = try String(
                contentsOf: music.deletingLastPathComponent().appending(path: paper), encoding: .utf8
            ).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            for phrase in phrases { #expect(text.contains(phrase), "\(paper): \(phrase)") }
        }
    }

    /// About 95 posts is the real workload, and their moods are narrow, which must not
    /// collapse the rotation to a few songs.
    @Test
    func shippedCatalogueStaysVariedAcrossAFullLengthFeed() throws {
        let manifest = try MusicManifest.decode(
            Data(contentsOf: musicDirectory().appending(path: "manifest.json"))
        )
        let posts = (0..<95).map(sequencePost)
        let warmths = [0.347, 0.5, 0.647, 0.8, 0.8, 0.8]
        let moods = Dictionary(uniqueKeysWithValues: posts.enumerated().map {
            index, post -> (String, MusicMoodVector) in
            (
                post.provenance.candidateID,
                MusicMoodVector(
                    energy: 0.28 + Double(index % 7) * 0.045,
                    valence: 0.42 + Double(index % 5) * 0.085,
                    warmth: warmths[index % warmths.count],
                    night: index % 9 == 0 ? 0.85 : Double(index % 4) * 0.06
                )
            )
        })

        let assigned = try MusicSequencePlanner.assign(
            posts: posts,
            moodsByCandidateID: moods,
            tracks: manifest.tracks
        )
        let used = assigned.map(\.trackID)
        let distinct = Set(used)
        var counts: [String: Int] = [:]
        for id in used { counts[id, default: 0] += 1 }

        #expect(distinct.count >= 24, "only \(distinct.count) distinct tracks in 95 posts")
        #expect((counts.values.max() ?? 0) <= 8, "a track repeated \(counts.values.max() ?? 0) times")
        // No song may return inside a ten-post window.
        for window in stride(from: 0, to: used.count - 10, by: 1) {
            let slice = used[window..<(window + 10)]
            #expect(Set(slice).count == slice.count, "repeat inside window \(window)")
        }
    }
}

private func musicDirectory() -> URL {
    URL(filePath: #filePath)
        .deletingLastPathComponent() // ReplayCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // repo root
        .appending(path: "Music")
}

private func sequenceTrack(
    _ index: Int,
    energy: Double,
    tags: [String] = ["warm", "daylight"]
) -> MusicTrack {
    MusicTrack(
        id: "track-\(index)",
        filename: "track-\(index).m4a",
        moodTags: tags,
        bpm: 84 + index,
        energy: energy,
        valence: 0.62,
        loopable: true,
        license: "CC0"
    )
}

private func sequencePost(_ index: Int) -> PostSpec {
    PostSpec(
        id: "post-\(index)",
        archetype: .heroShot,
        orderedAssetIDs: ["asset-\(index)"],
        cropRects: ["asset-\(index)": .full],
        headline: "Memory \(index)",
        subhead: "Replay",
        trackID: "track-0",
        seed: UInt64(index + 1),
        provenance: PostProvenance(
            lens: .hero,
            clusterID: "cluster-\(index)",
            candidateID: "candidate-\(index)"
        ),
        cohesionScore: 1
    )
}
