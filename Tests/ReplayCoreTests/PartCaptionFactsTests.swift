import Foundation
import Testing
@testable import ReplayCore

/// A LIFTED PART MAY NOT WEAR THE BAG'S OCCASION.
///
/// `coherenceLoneStrangerPolicy` cuts a lone stranger out of a post that is a
/// union of strangers. The part is a strict subset, so every claim the bag
/// made is a claim about frames the part may not hold — and the reference feed
/// proved it: a photograph taken **2024-08-19** shipped alone under the
/// headline *"the fourth of july, documented"*, beside the July-4th frame it
/// had just been cut away from, wearing the identical words.
///
/// The remedy is re-derivation and not blanket clearing, so the tests below
/// come in pairs: the part that is NOT on the holiday loses the claim, and the
/// part that IS on one keeps it.
@Suite(.serialized)
struct PartCaptionFactsTests {
    /// The exact defect, in the shape it shipped in.
    @Test
    func aLiftedPartDoesNotInheritTheBagsHoliday() throws {
        // A July-4th frame and a frame six weeks later, attached to nothing —
        // no embeddings, forty-six days apart, so the calendar cannot join
        // them and neither can the subject.
        let july = pcAsset("july-fourth", pcDate(2024, 7, 4))
        let august = pcAsset("august-nineteenth", pcDate(2024, 8, 19))
        let ranked = try pcRank(
            assets: [july, august],
            cluster: "quarter:2024-Q3:residue",
            // The bag's sheet says the Fourth of July, because its anchor
            // frame is the Fourth of July. That is true of the bag and false
            // of half of it.
            holiday: "the Fourth of July",
            weekday: "Thursday",
            venue: "zoo"
        )

        #expect(ranked.posts.count == 2)
        let lifted = try #require(
            ranked.posts.first { $0.orderedAssetIDs == ["august-nineteenth"] }
        )
        let inputs = try #require(lifted.captionInputs)
        #expect(inputs.holiday == nil)
        // Re-derived, not merely dropped: 2024-08-19 is a Monday.
        #expect(inputs.weekday == "Monday")
        // A venue is a property of the OCCASION, and a part is by construction
        // the frames that attached to nothing at that occasion.
        #expect(inputs.venueName == nil)
        #expect(!lifted.headline.lowercased().contains("fourth of july"))
        #expect(!lifted.headline.lowercased().contains("zoo"))
        // And the anchor, which really is the Fourth of July, keeps it.
        let anchor = try #require(
            ranked.posts.first { $0.orderedAssetIDs == ["july-fourth"] }
        )
        #expect(anchor.captionInputs?.holiday == "the Fourth of July")
    }

    /// THE OTHER HALF OF THE RULE. Clearing every holiday on every part would
    /// pass the test above and be wrong: a part whose own frame really is on
    /// Christmas Day has earned the word.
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

    /// The burst count is a count of frames, and a part holds fewer of them.
    /// Inherited, it clears both of the burst branch's tests over a single
    /// photograph and captions it "the same shot, over and over".
    ///
    /// THE PART ONLY, and the asymmetry is recorded rather than hidden. The
    /// surviving ANCHOR goes through `refreshCaptionAfterTrim`, which does not
    /// recompute this field — see the note there for the measurement that says
    /// why it is left alone for now. So this test asserts the lifted part and
    /// asserts the anchor's staleness as the KNOWN limit, which is how it will
    /// fail loudly on the day somebody fixes the other half.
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

private func pcAsset(_ id: String, _ date: Date) -> AssetRecord {
    AssetRecord(stableID: id, creationDate: date, timeZoneIdentifier: "GMT")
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
    burst: Int = 1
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
    // No feature vectors: the subject clause of ATTACH never fires, so these
    // bags are held together by nothing at all.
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
            configuration: configuration
        )
    )
}
