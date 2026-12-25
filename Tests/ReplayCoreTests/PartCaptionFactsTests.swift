import Foundation
import Testing
@testable import ReplayCore

/// A lifted part may not wear the bag's occasion.
///
/// `coherenceLoneStrangerPolicy` cuts a stranger out of a mixed post, and the part is a
/// strict subset, so the bag's claims may not hold for it. Claims are re-derived, not
/// blanket cleared, so tests come in pairs: a part off the holiday loses it and a part
/// on it keeps it.
@Suite(.serialized)
struct PartCaptionFactsTests {
    /// An August frame cut from a July 4th post must not keep the holiday.
    @Test
    func aLiftedPartDoesNotInheritTheBagsHoliday() throws {
        // A July 4th frame and one six weeks later, attached by neither calendar nor subject.
        // The first is in Washington, since the Fourth is a holiday only on an American clock.
        let july = pcAsset(
            "july-fourth", pcDate(2024, 7, 4),
            at: Coordinate(latitude: 38.8895, longitude: -77.0353)
        )
        let august = pcAsset("august-nineteenth", pcDate(2024, 8, 19))
        let ranked = try pcRank(
            assets: [july, august],
            cluster: "quarter:2024-Q3:residue",
            // The bag's sheet says the Fourth because its anchor frame does, which is false of
            // the other half.
            holiday: "Fourth of July",
            weekday: "Thursday",
            venue: "Regent's Park Zoo"
        )

        #expect(ranked.posts.count == 2)
        let lifted = try #require(
            ranked.posts.first { $0.orderedAssetIDs == ["august-nineteenth"] }
        )
        let inputs = try #require(lifted.captionInputs)
        #expect(inputs.holiday == nil)
        // Re-derived, not merely dropped.
        #expect(inputs.weekday == "Monday")
        // A venue belongs to the occasion, and a part is the frames that attached to nothing there.
        #expect(inputs.venueName == nil)
        #expect(!lifted.headline.lowercased().contains("fourth of july"))
        #expect(!lifted.headline.lowercased().contains("zoo"))
        // The anchor, on the Fourth, keeps it.
        let anchor = try #require(
            ranked.posts.first { $0.orderedAssetIDs == ["july-fourth"] }
        )
        #expect(anchor.captionInputs?.holiday == "Fourth of July")
    }

    /// A part whose own frame is on Christmas Day keeps the word.
    @Test
    func aLiftedPartKeepsAHolidayItsOwnFrameIsActuallyOn() throws {
        let october = pcAsset("october", pcDate(2024, 10, 3))
        let christmas = pcAsset("christmas", pcDate(2024, 12, 25))
        let ranked = try pcRank(
            assets: [october, christmas],
            cluster: "quarter:2024-Q4:residue",
            holiday: nil,
            weekday: "Thursday",
            venue: nil
        )

        #expect(ranked.posts.count == 2)
        let lifted = try #require(
            ranked.posts.first { $0.orderedAssetIDs == ["christmas"] }
        )
        #expect(lifted.captionInputs?.holiday == "Christmas")
        #expect(lifted.captionInputs?.weekday == "Wednesday")
    }

    /// What stays behind is re-asked too: when the strangers were the earliest frames, the
    /// post's first day changes and the holiday must be re-derived, not dropped.
    @Test
    func whatACutLeavesBehindSaysItsOwnHoliday() throws {
        let morning = pcDate(2024, 12, 25)
        let christmas = (0..<3).map {
            pcAsset("christmas-\($0)", morning.addingTimeInterval(Double($0) * 120))
        }
        let ranked = try pcRank(
            assets: [
                pcAsset("october", pcDate(2024, 10, 3)),
                pcAsset("november", pcDate(2024, 11, 10)),
            ] + christmas,
            cluster: "quarter:2024-Q4:residue",
            holiday: nil,
            weekday: "Thursday",
            venue: nil
        )
        let post = try #require(ranked.posts.first)
        #expect(Set(post.orderedAssetIDs) == Set(christmas.map(\.stableID)))
        #expect(post.headline == "Christmas 2024")
        #expect(post.captionInputs?.weekday == "Wednesday")
    }

    /// The place name follows the cut both ways: a bag over two cities says neither, and
    /// each half, in one city, says its own.
    @Test
    func bothHalvesOfACutSayTheirOwnTown() throws {
        let london = pcAsset(
            "in-london", pcDate(2024, 7, 4),
            at: Coordinate(latitude: 51.5085, longitude: -0.1257)
        )
        let paris = pcAsset(
            "in-paris", pcDate(2024, 8, 19),
            at: Coordinate(latitude: 48.8534, longitude: 2.3488)
        )
        let ranked = try pcRank(
            assets: [london, paris],
            cluster: "quarter:2024-Q3:residue",
            holiday: nil,
            weekday: "Thursday",
            venue: nil,
            namer: PlaceNamer(
                resolver: try GazetteerFixture.resolver([
                    GazetteerFixture.london, GazetteerFixture.paris,
                ]),
                assets: [london, paris], signals: [:],
                placeIdentity: .empty, deviceTimeZone: .gmt
            )
        )
        let headlines = Dictionary(
            uniqueKeysWithValues: ranked.posts.map {
                ($0.orderedAssetIDs, $0.headline)
            }
        )
        #expect(headlines == [["in-london"]: "London", ["in-paris"]: "Paris"])
    }

    /// A part holds fewer frames than the burst count it would inherit, which would caption
    /// one photograph "the same shot, over and over".
    ///
    /// Only the lifted part is re-derived. The anchor goes through `refreshCaptionAfterTrim`,
    /// which leaves this field (see its note); the test asserts that staleness as a known
    /// limit so that fixing it fails here.
    @Test
    func aLiftedPartDoesNotInheritTheBagsBurstCount() throws {
        let winter = pcAsset("winter", pcDate(2024, 1, 15))
        let summer = pcAsset("summer", pcDate(2024, 6, 20))
        let ranked = try pcRank(
            assets: [winter, summer],
            cluster: "quarter:2024-Q1:residue",
            holiday: nil,
            weekday: "Monday",
            venue: nil,
            burst: 9
        )

        let lifted = try #require(
            ranked.posts.first { $0.provenance.clusterID.contains(":part-") }
        )
        #expect(lifted.captionInputs?.tightestBurstCount == 1)
        let anchor = try #require(
            ranked.posts.first { !$0.provenance.clusterID.contains(":part-") }
        )
        #expect(
            anchor.captionInputs?.tightestBurstCount == 9,
            Comment(
                rawValue: "the trim side now recomputes the burst too — delete "
                    + "this line and the note in refreshCaptionAfterTrim"
            )
        )
    }
}

// MARK: - fixtures

private func pcDate(
    _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12
) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.date(
        from: DateComponents(year: year, month: month, day: day, hour: hour)
    )!
}

private func pcAsset(
    _ id: String, _ date: Date, at coordinate: Coordinate? = nil
) -> AssetRecord {
    AssetRecord(
        stableID: id, creationDate: date, coordinate: coordinate,
        timeZoneIdentifier: "GMT"
    )
}

private func pcInputs(start: Date, end: Date, count: Int) -> CaptionInputs {
    CaptionInputs(
        startDate: start,
        endDate: end,
        season: .summer,
        timeZoneIdentifier: "GMT",
        assetCount: count,
        weekday: "Wednesday"
    )
}

/// Rank one bag that is a union of two strangers, and hand back the feed.
private func pcRank(
    assets: [AssetRecord],
    cluster clusterID: String,
    holiday: String?,
    weekday: String?,
    venue: String?,
    burst: Int = 1,
    namer: PlaceNamer? = nil
) throws -> RankingResult {
    let cluster = ClusterCandidate(
        id: clusterID,
        assetIDs: assets.map(\.stableID),
        lens: .season,
        confidence: 0.9,
        features: ClusterFeatures(
            span: assets.map(\.creationDate).max()!
                .timeIntervalSince(assets.map(\.creationDate).min()!)
        ),
        cohesionScore: 0.9
    )
    let candidate = PostCandidate(
        id: "residue",
        clusterID: cluster.id,
        lens: cluster.lens,
        archetype: .photoDump,
        orderedAssetIDs: assets.map(\.stableID),
        cropHints: Dictionary(
            uniqueKeysWithValues: assets.map {
                ($0.stableID, CropHint(frame: .fullBleed9x16))
            }
        ),
        captionInputs: CaptionInputs(
            startDate: assets.map(\.creationDate).min()!,
            endDate: assets.map(\.creationDate).max()!,
            season: .summer,
            timeZoneIdentifier: "GMT",
            venueName: venue,
            labels: ["outdoor"],
            assetCount: assets.count,
            weekday: weekday,
            holiday: holiday,
            tightestBurstCount: burst
        ),
        musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
        cohesionScore: 0.9,
        noveltySeed: ReplayMath.stableSeed("residue")
    )
    // No feature vectors, so ATTACH's subject clause never fires.
    let signals = Dictionary(uniqueKeysWithValues: assets.map {
        (
            $0.stableID,
            VisionSignals(
                assetID: $0.stableID,
                aestheticScore: 0.8,
                sceneLabels: [SceneLabel("outdoor", confidence: 0.85)]
            )
        )
    })
    let prepared = try PostMaterializer.prepare(
        candidates: [candidate],
        tracks: [
            MusicTrack(
                id: "part-track",
                filename: "part.m4a",
                moodTags: ["warm"],
                bpm: 100,
                energy: 0.5,
                valence: 0.5,
                loopable: true,
                license: "generated"
            )
        ]
    )
    var configuration = TuningConfiguration.default
    configuration.openingCount = 0
    configuration.maximumFeedPosts = 40
    configuration.maximumHeroFraction = 0.9
    return FeedRanker.rank(
        prepared,
        context: RankingContext(
            assets: assets,
            signals: signals,
            clusters: [cluster],
            referenceDate: pcDate(2026, 1, 1),
            deviceTimeZone: .gmt,
            configuration: configuration,
            placeNamer: namer
        )
    )
}
