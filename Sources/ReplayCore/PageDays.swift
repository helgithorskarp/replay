import Foundation

/// The town one picture of a post was taken in, by the rules that name a post.
struct PictureTown: Codable, Hashable, Sendable {
    var name: String
    /// Where the picture stood. Nil for one without a position, which goes by the picture
    /// taken nearest to it.
    var at: Coordinate?

    /// Somebody may have given the picture another place since.
    func isStillTrue(of asset: AssetRecord) -> Bool {
        let now = asset.coordinate.flatMap { ReplayGeography.isValid($0) ? $0 : nil }
        guard let at, let now else { return at == nil && now == nil }
        return ReplayGeography.distanceKilometers(from: at, to: now) < 0.1
    }
}

extension PostSpec {
    /// What stands under each page of this post.
    ///
    /// The first has the heading of the whole. Where the heading covers several days, a later
    /// page says the day of its own pictures, counted as the heading counts it. The place of
    /// the heading is true of every page. Where there is none, or only a way, a page says its
    /// own town, if that is known of every picture on it.
    public func captions(
        ofPages pages: [[String]], for locale: Locale = .current, asset: (String) -> AssetRecord?
    ) -> [DisplayCaption] {
        let whole = caption(for: locale)
        var captions = pages.map { _ in whole }
        guard archetype != .thenAndNow, let inputs = captionInputs, inputs.savedIn == nil,
              OneNight.evening(of: inputs) == nil, TimePlaceCaption.localDays(inputs) > 1
        else { return captions }
        let pictures = pages.map { $0.map(asset) }
        let days = pictures.map { $0.map { $0.map(spokenDay) } }
        guard Set(days.joined().compactMap(\.self)).count > 1 else { return captions }
        let hasPlace = TimePlaceCaption.placeName(inputs: inputs) != nil
        for page in pages.indices.dropFirst() {
            let known = days[page].compactMap(\.self)
                .sorted { ($0.year!, $0.month!, $0.day!) < ($1.year!, $1.month!, $1.day!) }
            guard known.count == pages[page].count, let first = known.first, let last = known.last,
                  !known.contains(where: TimePlaceCaption.isWhereClocksBegin) else { continue }
            captions[page].date = TimePlaceCaption.days(
                first, to: last, dayFirst: SpokenDate.isDayFirst(locale)
            )
            if !hasPlace, let town = town(of: pictures[page].compactMap(\.self)) {
                captions[page].place = TimePlaceCaption.shown(town)
            }
        }
        return captions
    }

    /// The date of a picture on the clock it was told by.
    private func spokenDay(of asset: AssetRecord) -> DateComponents {
        ReplayMath.localComponents(
            spokenDate(of: asset), timeZone: spokenTimeZone(of: asset), components: [.year, .month, .day]
        )
    }

    /// Whether the first and the last of these, in the order they were taken, still stand where
    /// its way begins and ends, and most of them know where they were. See `PlaceNamer.onItsWay`.
    func goesTheWholeWay(_ members: [AssetRecord]) -> Bool {
        let stops = members.filter { $0.coordinate.map(ReplayGeography.isValid) == true }
        guard let way = captionInputs?.route, let towns = captionInputs?.dayWitness?.towns,
              stops.count * 2 > members.count, let first = stops.first, let last = stops.last
        else { return false }
        return [first, last].compactMap { picture in
            towns[picture.stableID].flatMap { $0.isStillTrue(of: picture) ? $0.name : nil }
        } == way
    }

    /// The one town of all these pictures. As for a heading, at least half of them have to
    /// know themselves where they were.
    private func town(of pictures: [AssetRecord]) -> String? {
        let towns = pictures.compactMap { picture in
            captionInputs?.dayWitness?.towns?[picture.stableID].flatMap { $0.isStillTrue(of: picture) ? $0 : nil }
        }
        guard towns.count == pictures.count, Set(towns.map(\.name)).count == 1,
              towns.count(where: { $0.at != nil }) * 2 >= towns.count else { return nil }
        return towns[0].name
    }
}

extension PlaceNamer {
    /// This finished post, whose pages can say their towns where its heading says none that
    /// is true of all of it. So can those of the posts it was made of, which may come back.
    func knowingItsTowns(_ post: PostSpec, of members: [AssetRecord]) -> PostSpec {
        var post = post
        post.madeOf = post.madeOf?.map { part in
            knowingItsTowns(part, of: members.filter { part.orderedAssetIDs.contains($0.stableID) })
        }
        guard let inputs = post.captionInputs, inputs.dayWitness != nil else { return post }
        let isAsked = post.archetype != .thenAndNow && inputs.savedIn == nil
            && (inputs.route != nil || TimePlaceCaption.localDays(inputs) > 1)
            && TimePlaceCaption.placeName(inputs: inputs) == nil
        let towns = isAsked ? members.reduce(into: [:]) { $0[$1.stableID] = town(ofOne: $1) } : [:]
        post.captionInputs?.dayWitness?.towns = towns.isEmpty ? nil : towns
        return post
    }
}
