import Foundation
import Testing
@testable import ReplayCore

@Suite
struct MusicSequencePlannerTests {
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

    /// The bundle once shipped `pulse.m4a` with no manifest entry at all, while
    /// the manifest and README described two different catalogues. An audio
    /// file riding along with no licence record is the failure this pins.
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
        }
    }

    /// A ~95-post feed is the real workload, and the moods that reach music are
    /// narrow: warmth holds four discrete values and daytime stills bunch at
    /// low energy. Under exactly that pressure the planner used to rotate about
    /// five songs regardless of catalogue size.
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
