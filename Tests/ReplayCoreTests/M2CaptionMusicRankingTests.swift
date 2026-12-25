import Foundation
import Testing
@testable import ReplayCore

/// The music matcher, the ranker, and what the CAPTION FACT SHEET still owes
/// the words — the clock, the zones, and a spec that must decode however old
/// it is.
///
/// It was mostly a caption-writer suite. On 2026-08-21 the writer died and
/// with it the validator tests, the register-ladder tests, the hashtag
/// fallback and the claim-evidence regressions — seven hundred lines whose
/// subject no longer exists. What is left is what was never about wording:
/// the endpoint timezones that decide which DAY a post is, the device-zone
/// fallback, the decode-never-throws contract, and the music and ranking
/// tests that always lived here.
@Suite
struct M2CaptionMusicRankingTests {
    /// A SPEC OLDER THAN THE FIELDS ON IT MUST STILL DECODE.
    ///
    /// The standing rule (`PersistedReplayState.init(from:)`): a field added
    /// to a persisted type may never cost a user their index. It cuts the
    /// other way too — `captionStamp` was REMOVED on 0821 with the writer it
    /// recorded, and a spec still carrying one has to decode as if it never
    /// did, or every phone with a queue on it reindexes from nothing.
    @Test
    func postSpecDecodesWithoutOrWithRetiredCaptionFields() throws {
        let legacy = """
        {"archetype":"montage","captionNamesNothing":true,"cohesionScore":0.5,
         "cropRects":{},"headline":"may 3, 2023","id":"post:legacy",
         "orderedAssetIDs":["asset-1"],
         "provenance":{"lens":"day","clusterID":"c","candidateID":"c:v0","eventIDs":[]},
         "seed":7,"subhead":"2023","tileDimensionsAgree":true,"trackID":"t1",
         "videoTrims":{}}
        """
        let spec = try JSONDecoder().decode(
            PostSpec.self, from: Data(legacy.utf8)
        )
        #expect(spec.captionInputs == nil)
        #expect(spec.headline == "may 3, 2023")

        // The same spec as a phone that shipped the caption stamp wrote it.
        // The retired key is simply not read.
        let stamped = """
        {"archetype":"montage","captionNamesNothing":true,"cohesionScore":0.5,
         "cropRects":{},"headline":"may 3, 2023","id":"post:legacy",
         "captionStamp":{"source":"model","sawDescription":true},
         "captionFamily":"place-read",
         "orderedAssetIDs":["asset-1"],
         "provenance":{"lens":"day","clusterID":"c","candidateID":"c:v0","eventIDs":[]},
         "seed":7,"subhead":"2023","tileDimensionsAgree":true,"trackID":"t1",
         "videoTrims":{}}
        """
        let restamped = try JSONDecoder().decode(
            PostSpec.self, from: Data(stamped.utf8)
        )
        #expect(restamped.headline == "may 3, 2023")
        #expect(restamped.captionFamily == "place-read")
    }

    /// THE CAPTURE ZONE DECIDES THE DATE, not the machine reading the file.
    ///
    /// 2024-01-01T00:30Z is still December 31 in Los Angeles, and the rung the
    /// caption stands on has to be the one the photographer was living in.
    @Test
    func theCaptureZoneDecidesWhichDayAPostIsOn() {
        let instant = Date(timeIntervalSince1970: 1_704_069_000) // 2024-01-01T00:30Z
        var inputs = CaptionInputs(
            startDate: instant,
            endDate: instant.addingTimeInterval(2 * 86_400),
            season: .winter,
            timeZoneIdentifier: "America/Los_Angeles",
            labels: [],
            assetCount: 8,
            anniversaryYears: 4
        )
        inputs.memberLocalYearMonths = [202312, 202401]
        let written = TimePlaceCaption.write(inputs: inputs)
        // Local December 31 to local January 2. Three days say which days,
        // where they used to print the two years they touch.
        #expect(written.copy.headline == "Dec 31 to Jan 2, 2024")
        #expect(written.copy.subhead.isEmpty)
        #expect(written.namesNothing)
    }

    /// TWO ENDPOINTS, TWO ZONES. Thirty minutes apart in absolute time, and
    /// locally December 31 in Los Angeles and January 1 in Tokyo — so the post
    /// crosses a year and may claim neither month.
    ///
    /// The span must be printed ONCE. A month span glued to a year span once
    /// shipped *"2023 to 2024, 2023 to 2024"* on the owner's own feed. The
    /// two days now say themselves, and the year is still said once.
    @Test
    func endpointTimezonesControlTheRungAndTheEraIsSaidOnce() {
        var inputs = CaptionInputs(
            startDate: m2CMRDateTime(2024, 1, 1, 7, 0),
            endDate: m2CMRDateTime(2024, 1, 1, 7, 30),
            season: .winter,
            startTimeZoneIdentifier: "America/Los_Angeles",
            endTimeZoneIdentifier: "Asia/Tokyo",
            deviceTimeZoneIdentifier: "Europe/London",
            labels: [],
            assetCount: 8,
            anniversaryYears: 1
        )
        inputs.memberLocalYearMonths = [202312, 202401]
        let written = TimePlaceCaption.write(inputs: inputs)
        #expect(written.copy.headline == "Dec 31 to Jan 1, 2024")
        #expect(!written.copy.headline.contains("frame"))
        #expect(written.copy.subhead.isEmpty)
    }

    /// AN INVALID CAPTURE ZONE FALLS BACK TO THE DEVICE'S, NEVER TO GMT.
    ///
    /// 02:00 UTC on January 1 is still December 31 in Honolulu. Nothing here
    /// is about wording: it is about which date the fact sheet resolves to.
    @Test
    func missingOrInvalidCaptureZonesUseDeviceTimezoneInsteadOfGMT() {
        var inputs = CaptionInputs(
            startDate: m2CMRDateTime(2024, 1, 1, 2, 0),
            endDate: m2CMRDateTime(2024, 1, 1, 2, 30),
            season: .winter,
            startTimeZoneIdentifier: nil,
            endTimeZoneIdentifier: "Not/A_Time_Zone",
            deviceTimeZoneIdentifier: "Pacific/Honolulu",
            labels: [],
            assetCount: 1
        )
        inputs.memberLocalYearMonths = [202312]
        let written = TimePlaceCaption.write(inputs: inputs)
        #expect(written.copy.headline == "December 31, 2023")
        #expect(!written.copy.headline.contains("January"))
    }

    @Test
    func legacySingleTimezonePayloadDecodesIntoBothEndpoints() throws {
        let inputs = CaptionInputs(
            startDate: m2CMRDate(2024, 1, 1),
            endDate: m2CMRDate(2024, 1, 2),
            season: .winter,
            timeZoneIdentifier: "America/New_York",
            labels: ["city"],
            assetCount: 2
        )
        let encoded = try JSONEncoder().encode(inputs)
        var legacyObject = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        legacyObject.removeValue(forKey: "startTimeZoneIdentifier")
        legacyObject.removeValue(forKey: "endTimeZoneIdentifier")
        legacyObject.removeValue(forKey: "deviceTimeZoneIdentifier")
        let legacyData = try JSONSerialization.data(withJSONObject: legacyObject)
        let decoded = try JSONDecoder().decode(CaptionInputs.self, from: legacyData)

        #expect(decoded.startTimeZoneIdentifier == "America/New_York")
        #expect(decoded.endTimeZoneIdentifier == "America/New_York")
        #expect(decoded.timeZoneIdentifier == "America/New_York")

        let distinct = CaptionInputs(
            startDate: inputs.startDate,
            endDate: inputs.endDate,
            season: .winter,
            startTimeZoneIdentifier: "America/New_York",
            endTimeZoneIdentifier: "Europe/Paris",
            deviceTimeZoneIdentifier: "Atlantic/Reykjavik",
            assetCount: 2
        )
        let roundTrip = try JSONDecoder().decode(
            CaptionInputs.self,
            from: JSONEncoder().encode(distinct)
        )
        #expect(roundTrip == distinct)
    }

    @Test
    func generationAndRefreshAttachActualSelectedEndpointTimezones() throws {
        let deviceZone = try #require(TimeZone(identifier: "Europe/London"))
        let start = m2CMRDateTime(2023, 7, 1, 0, 0)
        let zoneIDs = [
            "America/Los_Angeles",
            "Pacific/Honolulu",
            "Asia/Tokyo",
            "Australia/Sydney"
        ]
        let assets = (0..<28).map { index in
            AssetRecord(
                stableID: "caption-zone-\(index)",
                creationDate: start.addingTimeInterval(Double(index) * 21_600),
                timeZoneIdentifier: zoneIDs[index % zoneIDs.count]
            )
        }
        let signals = Dictionary(uniqueKeysWithValues: assets.enumerated().map {
            index, asset in
            (
                asset.stableID,
                VisionSignals(
                    assetID: asset.stableID,
                    aestheticScore: 0.58 + Double(index % 10) / 30,
                    faceRects: index.isMultiple(of: 4)
                        ? [NormalizedRect(x: 0.4, y: 0.3, width: 0.2, height: 0.2)]
                        : [],
                    sceneLabels: [SceneLabel("concert", confidence: 0.9)],
                    featureVector: [
                        Double(index % 7) / 10,
                        Double(index % 5) / 10
                    ]
                )
            )
        })
        let cluster = ClusterCandidate(
            id: "caption-zone-cluster",
            assetIDs: assets.map(\.stableID),
            lens: .outing,
            confidence: 0.9,
            features: ClusterFeatures(season: .summer, seasonYear: 2023),
            cohesionScore: 0.9
        )
        let generationContext = PostGenerationContext(
            assets: assets,
            signals: signals,
            referenceDate: m2CMRDate(2026, 1, 1),
            deviceTimeZone: deviceZone,
            baseSeed: 44
        )
        let firstCandidate = try #require(
            PostCandidateGenerator.generate(
                cluster: cluster,
                archetype: .montage,
                context: generationContext
            ).first
        )
        let firstZones = try #require(
            m2CMREndpointZones(for: firstCandidate, assets: assets)
        )
        #expect(firstCandidate.captionInputs.startTimeZoneIdentifier == firstZones.start)
        #expect(firstCandidate.captionInputs.endTimeZoneIdentifier == firstZones.end)
        #expect(firstCandidate.captionInputs.deviceTimeZoneIdentifier == deviceZone.identifier)

        let prepared = try PostMaterializer.prepare(
            candidate: firstCandidate,
            tracks: [m2CMRTrack()]
        )
        var state = FeedState(queue: [prepared.spec])
        state = RefreshEngine.record(prepared.spec, in: state, wasSeen: true)
        let refreshed = try #require(
            try RefreshEngine.refresh(
                previous: prepared.spec,
                cluster: cluster,
                context: RefreshContext(
                    assets: assets,
                    signals: signals,
                    musicTracks: [m2CMRTrack()],
                    state: state,
                    referenceDate: m2CMRDate(2026, 1, 1),
                    deviceTimeZone: deviceZone,
                    seed: 901
                )
            )
        )
        let refreshedCandidate = refreshed.prepared.candidate
        let refreshedZones = try #require(
            m2CMREndpointZones(for: refreshedCandidate, assets: assets)
        )
        #expect(
            refreshedCandidate.captionInputs.startTimeZoneIdentifier
                == refreshedZones.start
        )
        #expect(
            refreshedCandidate.captionInputs.endTimeZoneIdentifier
                == refreshedZones.end
        )
        #expect(
            refreshedCandidate.captionInputs.deviceTimeZoneIdentifier
                == deviceZone.identifier
        )
    }

    @Test
    func musicManifestEnforcesLicenseAndMatcherIsSeededWithinTopThree() throws {
        let json = """
        {
          "tracks": [
            {
              "id": "night", "filename": "night.m4a",
              "moodTags": ["night", "neon"], "bpm": 128,
              "energy": 0.92, "valence": 0.65, "loopable": true,
              "license": "generated: SynthTrack.swift"
            },
            {
              "id": "warm", "filename": "warm.m4a",
              "moodTags": ["warm", "sunny"], "bpm": 96,
              "energy": 0.55, "valence": 0.80, "loopable": true,
              "license": "CC0-1.0"
            },
            {
              "id": "mellow", "filename": "mellow.m4a",
              "moodTags": ["winter", "minimal"], "bpm": 72,
              "energy": 0.22, "valence": 0.35, "loopable": true,
              "license": "CC0"
            }
          ]
        }
        """
        let manifest = try MusicManifest.decode(Data(json.utf8))
        let target = MusicMoodVector(energy: 0.9, valence: 0.65, warmth: 0.5, night: 1)
        let first = try MusicMatcher.match(target: target, tracks: manifest.tracks, seed: 12)
        let second = try MusicMatcher.match(target: target, tracks: manifest.tracks, seed: 12)
        #expect(first == second)
        #expect(first.topMatches.count == 3)
        #expect(first.topMatches.contains { $0.trackID == first.track.id })

        var invalid = manifest.tracks
        invalid[0].license = "all rights reserved"
        #expect(throws: MusicManifestError.self) {
            _ = try MusicManifest(tracks: invalid)
        }
    }

    @Test
    func rankerEnforcesCooldownOpeningDiversityAndExplainsLikeNudge() throws {
        let tracks = [m2CMRTrack()]
        let months = [1, 2, 3, 4, 5, 6, 7]
        let lenses: [LensType] = [.trip, .outing, .season, .trip, .outing, .season, .hero]
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        var clusters: [ClusterCandidate] = []
        var candidates: [PostCandidate] = []
        for index in months.indices {
            let asset = AssetRecord(
                stableID: "rank-\(index)",
                creationDate: m2CMRDate(2022 + index % 2, months[index], 2)
            )
            assets.append(asset)
            signals[asset.stableID] = VisionSignals(
                assetID: asset.stableID,
                aestheticScore: 0.75 + Double(index) / 100,
                faceRects: index.isMultiple(of: 2)
                    ? [NormalizedRect(x: 0.4, y: 0.3, width: 0.2, height: 0.2)]
                    : []
            )
            let cluster = ClusterCandidate(
                id: "rank-cluster-\(index)",
                assetIDs: [asset.stableID],
                lens: lenses[index],
                confidence: 0.8,
                features: ClusterFeatures(),
                cohesionScore: 0.9
            )
            clusters.append(cluster)
            candidates.append(m2CMRCandidate(index, asset: asset, cluster: cluster))
        }
        // This high-quality candidate reuses rank-0 and must remain blocked.
        var duplicate = m2CMRCandidate(99, asset: assets[0], cluster: clusters[1])
        duplicate.id = "rank-duplicate"
        duplicate.clusterID = "rank-cluster-duplicate"
        duplicate.lens = .anniversary
        candidates.append(duplicate)
        clusters.append(
            ClusterCandidate(
                id: duplicate.clusterID,
                assetIDs: [assets[0].stableID],
                lens: duplicate.lens,
                confidence: 1,
                features: ClusterFeatures(),
                cohesionScore: 1
            )
        )
        let prepared = try PostMaterializer.prepare(candidates: candidates, tracks: tracks)
        let likedPrior = PostSpec(
            id: "liked",
            archetype: .heroShot,
            orderedAssetIDs: ["prior"],
            cropRects: ["prior": .full],
            headline: "January, 2021",
            subhead: "One frame",
            trackID: tracks[0].id,
            seed: 1,
            provenance: PostProvenance(
                lens: .trip,
                clusterID: "old-trip",
                candidateID: "old"
            ),
            cohesionScore: 1
        )
        let state = FeedState(queue: [likedPrior], likedPostIDs: ["liked"])
        var config = TuningConfiguration.default
        config.openingCount = 5
        config.assetCooldownPositions = 5
        let context = RankingContext(
            assets: assets,
            signals: signals,
            clusters: clusters,
            feedState: state,
            referenceDate: m2CMRDate(2026, 1, 1),
            deviceTimeZone: .gmt,
            configuration: config,
            seed: 33
        )
        let result = FeedRanker.rank(prepared, context: context)
        #expect(result.posts.count >= 5)
        let opening = Array(result.posts.prefix(5))
        let openingMonths = Set(opening.compactMap { post in
            post.orderedAssetIDs.first.flatMap { id in
                assets.first { $0.stableID == id }.map {
                    Calendar(identifier: .gregorian).component(.month, from: $0.creationDate)
                }
            }
        })
        #expect(openingMonths.count >= 3)
        #expect(Set(opening.map(\.provenance.lens)).count >= 2)
        for index in 1..<result.posts.count {
            #expect(
                result.posts[index - 1].provenance.lens
                    != result.posts[index].provenance.lens
            )
            #expect(
                result.posts[index - 1].provenance.clusterID
                    != result.posts[index].provenance.clusterID
            )
        }
        #expect(result.posts.filter { $0.orderedAssetIDs.contains("rank-0") }.count == 1)
        #expect(
            result.explanation(for: "rank-candidate-0")?.components["likedAffinity"] ?? 0 > 0
        )
        #expect(
            result.explanations.contains {
                $0.components["storyDepth"] != nil
            }
        )
        #expect(result == FeedRanker.rank(prepared, context: context))
    }

    @Test
    func streamingRankerCompletesAValidOpeningAndContinuesWhenInfeasible() throws {
        let retainedAssets = [
            AssetRecord(stableID: "retained-jan", creationDate: m2CMRDate(2023, 1, 2)),
            AssetRecord(stableID: "retained-feb", creationDate: m2CMRDate(2023, 2, 2))
        ]
        let candidateMonths = [3, 4, 5, 6]
        let candidateLenses: [LensType] = [.season, .trip, .outing, .anniversary]
        let candidateAssets = candidateMonths.indices.map { index in
            AssetRecord(
                stableID: "stream-\(index)",
                creationDate: m2CMRDate(2023, candidateMonths[index], 2)
            )
        }
        let clusters = candidateAssets.indices.map { index in
            ClusterCandidate(
                id: "stream-cluster-\(index)",
                assetIDs: [candidateAssets[index].stableID],
                lens: candidateLenses[index],
                confidence: 0.9,
                features: ClusterFeatures(),
                cohesionScore: 0.9
            )
        }
        let candidates = candidateAssets.indices.map {
            m2CMRCandidate($0 + 200, asset: candidateAssets[$0], cluster: clusters[$0])
        }
        let prepared = try PostMaterializer.prepare(
            candidates: candidates,
            tracks: [m2CMRTrack()]
        )
        let assets = retainedAssets + candidateAssets
        let signals = Dictionary(uniqueKeysWithValues: candidateAssets.map {
            (
                $0.stableID,
                VisionSignals(assetID: $0.stableID, aestheticScore: 0.8)
            )
        })
        let retained = [
            m2CMRPost("retained-a", asset: retainedAssets[0], lens: .trip),
            m2CMRPost("retained-b", asset: retainedAssets[1], lens: .outing)
        ]
        var configuration = TuningConfiguration.default
        configuration.openingCount = 5
        let context = RankingContext(
            assets: assets,
            signals: signals,
            clusters: clusters,
            feedState: FeedState(queue: retained),
            referenceDate: m2CMRDate(2026, 1, 1),
            deviceTimeZone: .gmt,
            configuration: configuration,
            seed: 9
        )
        let completed = FeedRanker.rank(prepared, context: context)
        let opening = Array((retained + completed.posts).prefix(5))
        #expect(opening.count == 5)
        let months = Set(opening.compactMap { post in
            post.orderedAssetIDs.first.flatMap { id in
                assets.first { $0.stableID == id }.map {
                    var calendar = Calendar(identifier: .gregorian)
                    calendar.timeZone = .gmt
                    return calendar.component(.month, from: $0.creationDate)
                }
            }
        })
        #expect(months.count >= 3)
        #expect(Set(opening.map(\.provenance.lens)).count >= 2)

        let sameMonthAssets = (0..<4).map {
            AssetRecord(
                stableID: "compressed-\($0)",
                creationDate: m2CMRDate(2023, 1, $0 + 1)
            )
        }
        let compressed = sameMonthAssets.indices.map {
            m2CMRPost(
                "compressed-\($0)",
                asset: sameMonthAssets[$0],
                lens: $0.isMultiple(of: 2) ? .trip : .outing
            )
        }
        var infeasibleContext = context
        infeasibleContext.assets = sameMonthAssets + candidateAssets
        infeasibleContext.feedState = FeedState(queue: compressed)
        // An unsatisfiable opening used to abandon the whole feed. Measured on
        // a real library that is the common case, not the exceptional one — it
        // published four posts from over a hundred valid candidates — so the
        // ranker now keeps the best safe partial opening, warns, and continues
        // under the ongoing constraints, which are asserted below.
        let stopped = FeedRanker.rank(prepared, context: infeasibleContext)
        #expect(!stopped.posts.isEmpty)
        #expect(!stopped.constraintWarnings.isEmpty)
        let cooldown = infeasibleContext.configuration.assetCooldownPositions
        for (position, post) in stopped.posts.enumerated() {
            let assets = Set(post.orderedAssetIDs)
            let lower = max(0, position - cooldown)
            for neighbor in lower..<position {
                #expect(
                    assets.isDisjoint(with: stopped.posts[neighbor].orderedAssetIDs),
                    "continuing past an infeasible opening must still honor the asset cooldown"
                )
            }
        }
    }
}

private func m2CMRCandidate(
    _ index: Int,
    asset: AssetRecord,
    cluster: ClusterCandidate
) -> PostCandidate {
    PostCandidate(
        id: "rank-candidate-\(index)",
        clusterID: cluster.id,
        lens: cluster.lens,
        archetype: .heroShot,
        orderedAssetIDs: [asset.stableID],
        cropHints: [asset.stableID: CropHint(frame: .fullBleed9x16)],
        captionInputs: CaptionInputs(
            startDate: asset.creationDate,
            endDate: asset.creationDate,
            season: .summer,
            labels: ["city"],
            assetCount: 1
        ),
        musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0.2),
        cohesionScore: cluster.cohesionScore ?? 1,
        noveltySeed: UInt64(index + 100)
    )
}

private func m2CMRTrack() -> MusicTrack {
    MusicTrack(
        id: "generated-test",
        filename: "generated-test.m4a",
        moodTags: ["warm"],
        bpm: 100,
        energy: 0.5,
        valence: 0.5,
        loopable: true,
        license: "generated"
    )
}

private func m2CMRPost(
    _ id: String,
    asset: AssetRecord,
    lens: LensType
) -> PostSpec {
    PostSpec(
        id: id,
        archetype: .heroShot,
        orderedAssetIDs: [asset.stableID],
        cropRects: [asset.stableID: .full],
        headline: "January, 2023",
        subhead: "One frame",
        trackID: m2CMRTrack().id,
        seed: 1,
        provenance: PostProvenance(
            lens: lens,
            clusterID: "cluster:\(id)",
            candidateID: "candidate:\(id)"
        ),
        cohesionScore: 1
    )
}

private func m2CMRDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
}

private func m2CMRDateTime(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int,
    _ minute: Int
) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.date(
        from: DateComponents(
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        )
    )!
}

private func m2CMRSeed(forTemplateVariant target: Int) -> UInt64 {
    for value in 0..<1_024 {
        let seed = UInt64(value)
        var generator = ReplaySeededGenerator(seed: seed)
        if generator.index(upperBound: 6) == target {
            return seed
        }
    }
    preconditionFailure("Every template variant must have a reachable seed")
}

private func m2CMREndpointZones(
    for candidate: PostCandidate,
    assets: [AssetRecord]
) -> (start: String?, end: String?)? {
    let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
    let selected = candidate.orderedAssetIDs.compactMap { byID[$0] }
    guard let earliest = selected.min(by: {
        $0.creationDate == $1.creationDate
            ? $0.stableID < $1.stableID
            : $0.creationDate < $1.creationDate
    }),
    let latest = selected.max(by: {
        $0.creationDate == $1.creationDate
            ? $0.stableID < $1.stableID
            : $0.creationDate < $1.creationDate
    }) else { return nil }
    return (earliest.timeZoneIdentifier, latest.timeZoneIdentifier)
}
