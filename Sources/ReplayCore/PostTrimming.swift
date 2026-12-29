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
        let members = kept.compactMap { assets[$0].map(asItWasTold).map(onItsOwnClock) }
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
        let ends = TimePlaceCaption.localEnds(inputs)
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
        // Old prints that were given another date in Photos were not saved on that one.
        if let sittings = inputs.savedIn,
           !SavingSession.areAll(members, in: sittings)
            || !Set(facts.memberLocalYearMonths).isSubset(of: inputs.memberLocalYearMonths) {
            inputs.savedIn = nil
        }
        inputs.memberLocalYearMonths = facts.memberLocalYearMonths
        CaptionOccasionFacts.restate(&inputs)
        // Somebody has read what the day is called. It keeps that name while it is the same
        // day, which it is not when the pictures have been given another date since.
        if wasOneDay, TimePlaceCaption.localEnds(inputs) == ends { inputs.holiday = feast }
        let caption = TimePlaceCaption.write(inputs: inputs)
        post.captionInputs = inputs
        post.headline = caption.copy.headline
        post.subhead = caption.copy.subhead
        post.captionFamily = caption.copy.family
        post.captionNamesNothing = caption.namesNothing
        return post
    }

    /// The clock the day of one of its pictures is said by, on a page of its own and in a file
    /// that is sent: the picture's, or else the one its heading was told by. A file that is
    /// read later moves neither.
    public func spokenTimeZone(of asset: AssetRecord) -> TimeZone {
        if let own = asItWasTold(asset).spokenTimeZone { return own }
        // Then and now lie years apart, and the one says nothing about the other's clock.
        guard archetype != .thenAndNow, let told = captionInputs else { return .current }
        return isNearerToTheStart(asset, of: told) ? told.captionZones.start : told.captionZones.end
    }

    private func isNearerToTheStart(_ asset: AssetRecord, of told: CaptionInputs) -> Bool {
        func away(_ date: Date) -> Double { abs(asset.creationDate.timeIntervalSince(date)) }
        return away(told.startDate) <= away(told.endDate)
    }

    /// The head of a file may have been read since the post was told, and name a clock nobody
    /// knew of then, or a place beside it knew better. The day has been read, so the picture
    /// stays on the clock that its end of the post was told by.
    private func asItWasTold(_ asset: AssetRecord) -> AssetRecord {
        guard let clock = asset.headerClock, !RuleSwitches.isDisabled("caption.offsetZone")
        else { return asset }
        let told = captionInputs.flatMap {
            isNearerToTheStart(asset, of: $0) ? $0.startTimeZoneIdentifier : $0.endTimeZoneIdentifier
        }
        guard told != HeaderClock.identifier(minutes: clock) else { return asset }
        var asset = asset
        asset.headerClock = nil
        // Of then and now, only one that named its clock when it was told was told by a zone of
        // its own. The other may have it from the picture years away.
        if archetype != .thenAndNow || captionInputs?.dayWitness?.heard?.contains(asset.stableID) == true {
            asset.timeZoneIdentifier = asset.timeZoneIdentifier ?? told
        }
        return asset
    }

    /// A picture at the time the post was told with. A camera on another zone's clock was put
    /// right for that (`CameraClocks`), while its record keeps the hour it wrote. Once the
    /// record has another date than then, somebody has put it right, and that one counts.
    private func onItsOwnClock(_ asset: AssetRecord) -> AssetRecord {
        // A second for what a date loses when it is written to the file.
        guard let moved = captionInputs?.movedClocks?[asset.stableID],
              abs(asset.creationDate.timeIntervalSince(moved.recorded)) < 1,
              !RuleSwitches.isDisabled("caption.correctedClock")
        else { return asset }
        var asset = asset
        asset.creationDate = moved.told
        return asset
    }

    /// This post, knowing which of these pictures it was told with at another time than
    /// their records have.
    func keeping(_ clocks: [String: MovedClock], of ids: Set<String>) -> PostSpec {
        let moved = clocks.filter { ids.contains($0.key) }
        guard !moved.isEmpty, captionInputs != nil else { return self }
        var post = self
        post.captionInputs?.movedClocks = (captionInputs?.movedClocks ?? [:])
            .merging(moved) { _, new in new }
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
