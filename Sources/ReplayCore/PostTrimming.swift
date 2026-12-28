import Foundation

extension PostSpec {
    /// This post without photographs that no longer exist, or nil when too
    /// little is left to be the post it was.
    ///
    /// The caption is written again from the photographs that remain, so a
    /// date range never covers a day the post has stopped showing.
    public func removing(
        _ gone: Set<String>,
        assets: [String: AssetRecord],
        deviceTimeZone: TimeZone,
        configuration: TuningConfiguration
    ) -> PostSpec? {
        guard !gone.isDisjoint(with: orderedAssetIDs) else { return self }
        let kept = orderedAssetIDs.filter { !gone.contains($0) }
        let minimum: Int
        switch archetype {
        case .heroShot: minimum = 1
        case .thenAndNow: minimum = 2
        case .montage where !founders.isDisjoint(with: kept):
            minimum = 1
        default:
            // A post that was already smaller than this shipped whole, and
            // stops being itself as soon as one photograph goes.
            minimum = min(
                orderedAssetIDs.count,
                max(2, configuration.minimumShrunkenStoryAssets)
            )
        }
        guard kept.count >= minimum else { return nil }

        var post = self
        post.orderedAssetIDs = kept
        if kept.count == 1, !founders.isEmpty { post.archetype = .heroShot }
        for id in gone {
            post.cropRects.removeValue(forKey: id)
            post.videoTrims.removeValue(forKey: id)
        }
        let members = kept.compactMap { assets[$0] }
            .sorted { $0.creationDate < $1.creationDate }
        guard var inputs = captionInputs,
              let earliest = members.first, let latest = members.last
        else { return post }
        let zone = inputs.startTimeZoneIdentifier ?? inputs.endTimeZoneIdentifier
        let facts = CaptionTimeResolver.resolve(
            members: members,
            deviceTimeZone: deviceTimeZone,
            neighborZoneIdentifier: { _ in zone }
        )
        let wasOneDay = TimePlaceCaption.localDays(inputs) == 1
        let feast = inputs.holiday
        inputs.assetCount = kept.count
        inputs.startDate = earliest.creationDate
        inputs.endDate = latest.creationDate
        inputs.spanSeconds = latest.creationDate
            .timeIntervalSince(earliest.creationDate)
        inputs.startTimeZoneIdentifier =
            facts.startZoneIdentifier ?? inputs.startTimeZoneIdentifier
        inputs.endTimeZoneIdentifier =
            facts.endZoneIdentifier ?? inputs.endTimeZoneIdentifier
        inputs.isAfterDark = facts.isAfterDark
        inputs.hasFramePastMidnight = facts.hasFramePastMidnight
        inputs.memberLocalYearMonths = facts.memberLocalYearMonths
        CaptionOccasionFacts.restate(&inputs)
        // It is the same day, and somebody has read what it is called.
        if wasOneDay { inputs.holiday = feast }
        let caption = TimePlaceCaption.write(inputs: inputs)
        post.captionInputs = inputs
        post.headline = caption.copy.headline
        post.subhead = caption.copy.subhead
        post.captionFamily = caption.copy.family
        post.captionNamesNothing = caption.namesNothing
        return post
    }

    /// The pictures this post can stand on alone: none, unless it began as one good
    /// picture and was given others of its minute. The name it was made under says so.
    ///
    /// Its cluster mostly says which picture that was, and the feed may open the post on
    /// another. Where it does not say, it is the one the post opens on. Where a second lone
    /// picture was taken in, and that one opens the post, it is either.
    private var founders: Set<String> {
        guard provenance.candidateID.contains(":\(PostArchetype.heroShot.rawValue):"),
              let opener = orderedAssetIDs.first else { return [] }
        let minted = CandidateProvenance.mintedClusterID(provenance.clusterID)
        guard let named = orderedAssetIDs.first(where: { minted == "hero:\($0)" })
        else { return [opener] }
        return minted == provenance.clusterID ? [named] : [named, opener]
    }

    /// This post after more pictures of its own minutes have joined it. They show the same
    /// place in the same hour, so its words stay as they are.
    func restated(with more: [AssetRecord]) -> PostSpec {
        guard var inputs = captionInputs else { return self }
        let dates = more.map(\.creationDate)
        inputs.assetCount = orderedAssetIDs.count
        inputs.startDate = dates.reduce(inputs.startDate, min)
        inputs.endDate = dates.reduce(inputs.endDate, max)
        inputs.spanSeconds = inputs.endDate.timeIntervalSince(inputs.startDate)
        var post = self
        post.captionInputs = inputs
        return post
    }
}
