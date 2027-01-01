import Foundation

extension PostSpec {
    /// This post without photographs that no longer exist, or nil when too
    /// little is left to be the post it was.
    ///
    /// The caption is written again from the photographs that remain, so a
    /// date range never covers a day the post has stopped showing.
    ///
    /// - Parameter wereDeleted: by the reader, in Photos. Whoever tidies up there deletes
    ///   the lesser takes, and the one that is left still tells their moment.
    public func removing(
        _ gone: Set<String>,
        assets: [String: AssetRecord],
        deviceTimeZone: TimeZone,
        configuration: TuningConfiguration,
        wereDeleted: Bool = false
    ) -> PostSpec? {
        guard !gone.isDisjoint(with: orderedAssetIDs) else { return self }
        if let madeOf {
            let left = whatIsLeft(
                of: madeOf, without: gone, assets: assets, deviceTimeZone: deviceTimeZone,
                configuration: configuration, wereDeleted: wereDeleted
            )
            // One that got pictures back may still be enough with those.
            if left != nil || madeOf.count > 1 { return left }
        }
        let kept = orderedAssetIDs.filter { !gone.contains($0) }
        let minimum: Int
        switch archetype {
        case .heroShot: minimum = 1
        case .thenAndNow: minimum = 2
        case .montage where !founders.isDisjoint(with: kept):
            minimum = 1
        case _ where wereDeleted && isOfOneMoment:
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
        if kept.count == 1 { post.archetype = .heroShot }
        for id in gone {
            post.cropRects.removeValue(forKey: id)
            post.videoTrims.removeValue(forKey: id)
        }
        return telling(post, assets: assets, deviceTimeZone: deviceTimeZone)
    }

    /// This post with nothing but these photographs, however few they are, in the words of
    /// their own days. For what somebody loved, or asks to see again. Nil when none is left.
    public func telling(
        only isShowable: (String) -> Bool, assets: [String: AssetRecord], deviceTimeZone: TimeZone
    ) -> PostSpec? {
        guard var left = keepingOnly(isShowable) else { return nil }
        let kept = left.orderedAssetIDs
        guard kept.count < orderedAssetIDs.count else { return left }
        if kept.count == 1 { left.archetype = .heroShot }
        var whole = self
        if let madeOf {
            whole.captionInputs = facts(
                for: madeOf.filter { !Set(kept).isDisjoint(with: $0.orderedAssetIDs) }, of: madeOf
            )
            // Whoever asks later what it was made of gets nothing back that is not shown.
            left.madeOf = madeOf.compactMap {
                $0.telling(only: kept.contains, assets: assets, deviceTimeZone: deviceTimeZone)
            }
        }
        return whole.telling(left, assets: assets, deviceTimeZone: deviceTimeZone)
    }

    /// What is left of this post, in the words for it.
    private func telling(
        _ left: PostSpec, assets: [String: AssetRecord], deviceTimeZone: TimeZone
    ) -> PostSpec {
        var post = left
        let kept = left.orderedAssetIDs
        // A post from before its zones were kept knew no camera's clock.
        let members = kept.compactMap { assets[$0].map(onItsOwnClock) }
            .map { asset in var asset = asset; asset.headerClock = nil; return asset }
            .sorted { $0.creationDate < $1.creationDate }
        guard var inputs = captionInputs,
              let earliest = members.first, let latest = members.last
        else { return post }
        let zone = inputs.startTimeZoneIdentifier ?? inputs.endTimeZoneIdentifier
        let facts = CaptionTimeResolver.resolve(
            members: members,
            deviceTimeZone: isToldWithZones ? zoneOfThePhoneThen : deviceTimeZone,
            told: isToldWithZones ? { toldZoneIdentifier(of: $0) } : nil,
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
        inputs.startTimeZoneIdentifier = facts.startZoneIdentifier
        inputs.endTimeZoneIdentifier = facts.endZoneIdentifier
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
        // The picture of the first town may be the one that is gone.
        if !goesTheWholeWay(members) { inputs.route = nil }
        return post.saying(inputs)
    }

    /// This post in the words for these facts.
    func saying(_ inputs: CaptionInputs) -> PostSpec {
        let caption = TimePlaceCaption.write(inputs: inputs)
        var post = self
        post.captionInputs = inputs
        post.headline = caption.copy.headline
        post.subhead = caption.copy.subhead
        post.captionFamily = caption.copy.family
        post.captionNamesNothing = caption.namesNothing
        return post
    }

    /// The clock the day of one of its pictures is said by, on a page of its own and in a file
    /// that is sent: the one it was told by.
    public func spokenTimeZone(of asset: AssetRecord) -> TimeZone {
        if let zone = toldZoneIdentifier(of: asset).flatMap(LocalClock.zone) { return zone }
        return isToldWithZones || archetype != .thenAndNow ? zoneOfThePhoneThen : .current
    }

    /// The moment one of its pictures is told at, on a page of its own and in a file that is
    /// sent, also where its camera ran on another zone's clock.
    public func spokenDate(of asset: AssetRecord) -> Date { onItsOwnClock(asset).creationDate }

    /// An evening that went on past midnight is told with the day it began, and so is every
    /// picture of it. This is the last second of that day, and nil for every other post.
    public var endOfItsEvening: Date? { captionInputs.flatMap(OneNight.evening(of:))?.endDate }

    private var zoneOfThePhoneThen: TimeZone {
        captionInputs?.deviceTimeZoneIdentifier.flatMap(LocalClock.zone) ?? .current
    }

    private var isToldWithZones: Bool { captionInputs?.dayWitness?.zones != nil }

    /// The zone this picture was told by, or nil for the phone's. A post from before that was
    /// kept knows its two ends and what has a place. Whoever has given the picture another place
    /// in Photos since has put its clock right too.
    private func toldZoneIdentifier(of asset: AssetRecord) -> String? {
        let own = isToldWithZones
            ? captionInputs?.dayWitness?.zones?[asset.stableID] : ReplayMath.placeTimeZoneIdentifier(for: asset)
        if let own {
            guard let place = asset.coordinate, ReplayGeography.isValid(place),
                  asset.timeZoneIdentifier != own else { return own }
            return CoreTimeZoneResolver.identifier(for: place)
        }
        // Then and now lie years apart, and the one says nothing about the other's clock.
        guard archetype != .thenAndNow, let told = captionInputs else { return nil }
        func away(_ date: Date) -> Double { abs(asset.creationDate.timeIntervalSince(date)) }
        return away(told.startDate) <= away(told.endDate) ? told.startTimeZoneIdentifier : told.endTimeZoneIdentifier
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

    /// All of it was taken in the few minutes of one sitting.
    private var isOfOneMoment: Bool {
        guard let inputs = captionInputs else { return false }
        return inputs.endDate.timeIntervalSince(inputs.startDate) <= PostCandidateGenerator.sittingChainGap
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
        // Each goes by its own clock, and one that has none by that of the post.
        let zone = inputs.startTimeZoneIdentifier ?? inputs.endTimeZoneIdentifier
        inputs.dayWitness?.zones?.merge(
            CaptionTimeResolver.zones(of: more, neighborZoneIdentifier: { _ in zone })
        ) { told, _ in told }
        inputs.keepClocks(of: more)
        var post = self
        post.captionInputs = inputs
        return post
    }

    /// This post, made of several, without photographs that no longer exist.
    ///
    /// None of them goes for what became of another. So it stays while one of them would
    /// have stayed alone, and what is left of the others stays with that one. Where none would,
    /// it stays as long as any other post of so many pictures: whoever reads it sees one.
    private func whatIsLeft(
        of parts: [PostSpec], without gone: Set<String>, assets: [String: AssetRecord],
        deviceTimeZone: TimeZone, configuration: TuningConfiguration, wereDeleted: Bool
    ) -> PostSpec? {
        let kept = Set(orderedAssetIDs).subtracting(gone)
        func alone(_ part: PostSpec) -> PostSpec? {
            part.removing(
                Set(part.orderedAssetIDs).subtracting(kept), assets: assets,
                deviceTimeZone: deviceTimeZone, configuration: configuration,
                wereDeleted: wereDeleted
            )
        }
        guard let rest = keepingOnly(kept.contains),
              rest.orderedAssetIDs.count >= max(2, configuration.minimumShrunkenStoryAssets)
                  || parts.contains(where: { alone($0) != nil }) else { return nil }
        let left = parts.filter { !kept.isDisjoint(with: $0.orderedAssetIDs) }
        var post: PostSpec
        if left.count == 1, Set(rest.orderedAssetIDs).isSubset(of: left[0].orderedAssetIDs),
           let one = alone(left[0]) {
            // It is that post again, in this one's place and to its song. What was said of all of
            // them together is true of it as well, where it says nothing of its own.
            post = one
            if var inputs = one.captionInputs, inputs.venueName == nil, inputs.placeName == nil,
               let all = facts(for: left, of: parts), all.venueName != nil || all.placeName != nil {
                (inputs.venueName, inputs.placeName) = (all.venueName, all.placeName)
                post = one.saying(inputs)
            }
            post.id = id
            post.trackID = trackID
            post.seed = seed
            post.provenance = provenance
            post.orderedAssetIDs = rest.orderedAssetIDs
            post.cropRects = rest.cropRects
            post.videoTrims = rest.videoTrims
        } else {
            // How few may be left was asked above, and a single picture asks for no more.
            var whole = self
            whole.madeOf = nil
            whole.archetype = .heroShot
            whole.captionInputs = facts(for: left, of: parts)
            guard let restated = whole.removing(
                gone, assets: assets, deviceTimeZone: deviceTimeZone,
                configuration: configuration
            ) else { return nil }
            // What joined later is in none of them, and is drawn as well.
            post = restated
            post.archetype = archetype == .heroShot && rest.orderedAssetIDs.count > 1
                ? .montage : archetype
        }
        post.madeOf = parts
        return post
    }

    /// What the words are written from when only these are left of the posts it was made of.
    /// A place stays while one of them named it. When that one is gone, it is the place they
    /// all name, or none: what one of them knows is not true of the others. One that none of
    /// them ever named was given to all of them together, and is true of every picture.
    private func facts(for left: [PostSpec], of parts: [PostSpec]) -> CaptionInputs? {
        guard var facts = captionInputs else { return nil }
        for name in [\CaptionInputs.venueName, \CaptionInputs.placeName] {
            let said = facts[keyPath: name], names = left.map { $0.captionInputs?[keyPath: name] }
            guard !names.contains(said),
                  said == nil || parts.contains(where: { $0.captionInputs?[keyPath: name] == said })
            else { continue }
            facts[keyPath: name] = Set(names).count == 1 ? names[0] : nil
        }
        return facts
    }
}
