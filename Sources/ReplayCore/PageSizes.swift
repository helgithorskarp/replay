import Foundation

/// The sizes that websites hand their pictures out in.
///
/// A picture saved off a page has no camera's name in it and no place, and neither has
/// one that a friend sent. So that alone accuses nobody, least of all with a face in
/// front. The size tells some of them apart. Whoever makes a page scales its pictures
/// to 1200 along the long side, which is what a shared link shows, and the social
/// networks scale theirs to 1080 across, whatever the shape. Cameras, the screens of
/// phones and the messengers most people use write other sizes.
///
/// A photographer hands an album out like that as well. So a size of which a dozen came
/// without a long pause, or within a day and a night, is somebody's day, and says nothing.
///
/// And so does a nursery, a school or a club that writes to the family through an app of
/// its own. What it sends is seen by the way it comes: photographs in the shape a phone
/// takes them in, all of one size, a few at a time and again and again. A page gives one
/// picture, and the next page cuts its own to another shape. Most of what such an app
/// sends is the room, the lunch and the boots, so of those pictures only the ones with
/// somebody in them come in, and only if nothing about them looks saved and nobody wrote
/// across them (`LetteredBand`). They are guests (`guests`): the feed is made without
/// them, and then they are told in the room that is left (`FeedRanker.tellGuests`).
enum PageSizes {
    static let ofALink = 1_200
    static let ofANetwork = 1_080
    /// So many of one size are an album, if no pause between them is longer than the
    /// longest one. The calendar has no part in it: a wedding ends after midnight, and
    /// midnight is at another hour in every country.
    static let album = 12
    static let longestPause: TimeInterval = 6 * 3_600
    /// So many within a day and a night are one too, whatever pause lies between the
    /// church and the party.
    static let aDay: TimeInterval = 86_400
    /// So many are still one in a feed that is there: whoever deletes the doubles of an
    /// album does not mean its posts.
    private static var leftOfAnAlbum: Int {
        RuleSwitches.isDisabled("sizes.finishedAlbums") ? album : 6
    }
    /// Pictures that came no further apart than this came together.
    static let together: TimeInterval = 60
    /// On so many days somebody gives, and does not save a few by chance.
    static let deliveries = 3
    /// Surer than one in fifty is not worth more anywhere (`FullerFeed`). Of a hundred
    /// pictures of people that were saved off pages in a real library none came so far.
    static let sureNotSaved = 0.02
    /// What cameras make, and what an app of the reader's own cuts their pictures to.
    private static let photographs = [1, 5.0 / 4, 4.0 / 3, 3.0 / 2, 16.0 / 9]
    /// From here on upright is the screen of a phone.
    private static let narrowestScreen = 1.9
    private static let tolerance = 0.02

    /// Whether this still has such a size and nothing that speaks for a camera.
    static func isOne(_ asset: AssetRecord) -> Bool {
        !asset.isFavorite && isOfSuchASize(asset)
    }

    private static func isOfSuchASize(_ asset: AssetRecord) -> Bool {
        // The size is asked first: it settles nearly every picture of a large library.
        isAPagesSize(asset) && asset.mediaType != .video && !asset.isScreenshot
            && !asset.provenance.headerAttested && asset.coordinate == nil
    }

    private static func isAPagesSize(_ asset: AssetRecord) -> Bool {
        guard asset.pixelWidth > 0, asset.pixelHeight > 0 else { return false }
        if max(asset.pixelWidth, asset.pixelHeight) == ofALink { return true }
        guard asset.pixelWidth == ofANetwork else { return false }
        let shape = Double(max(asset.pixelWidth, asset.pixelHeight))
            / Double(min(asset.pixelWidth, asset.pixelHeight))
        let isAScreen = asset.pixelHeight > asset.pixelWidth && shape >= narrowestScreen
        return !isAScreen && !photographs.contains { abs($0 - shape) <= tolerance }
    }

    /// The stills that came off a page: of such a size, looked at for a camera's name
    /// without finding one, and neither part of an album nor given. What came together
    /// once stays given here, however many are saved one by one in later years.
    static func saved(among assets: [AssetRecord], finished: Bool = false) -> Set<String> {
        notGiven(nobodySigned(among: assets, finished: finished), among: assets)
    }

    /// The same before anybody has looked for a camera's name: what will be asked for one.
    /// What was given is asked last as well, because it is told last.
    static func doubtful(among assets: [AssetRecord]) -> Set<String> {
        let sized = assets.filter(isOfSuchASize)
        let strangers = strangers(among: sized, finished: false)
        return RuleSwitches.isDisabled("rank.givenAreGuests")
            ? notGiven(strangers, among: sized) : Set(strangers.map(\.stableID))
    }

    /// Everything of a size in which somebody gives the reader pictures a few at a time.
    static func given(among assets: [AssetRecord]) -> Set<String> {
        Set(sent(among: assets).filter(\.isMostOfAll).flatMap(\.all).map(\.stableID))
    }

    /// Those of them that are nobody's album, whatever they show and whoever marked them.
    static func guests(among assets: [AssetRecord]) -> Set<String> {
        let given = given(among: assets)
        return given.isEmpty ? [] : given.intersection(
            batches(of: assets, finished: false).others.joined()
                .filter(\.provenance.headerProvenAbsent).map(\.stableID)
        )
    }

    /// How the name of a delivery begins, and that of its post.
    static let delivery = "given:"

    /// The guests as they came: of one size, and no pause longer than the longest one.
    static func deliveries(of guests: [AssetRecord]) -> [CaptureEvent] {
        let batches = batches(of: guests, finished: false)
        return (batches.albums + batches.others).map {
            CaptureEvent(
                id: "\(delivery)\($0[0].stableID)", assetIDs: $0.map(\.stableID),
                startDate: $0[0].creationDate, endDate: $0[$0.count - 1].creationDate, localDayKey: ""
            )
        }
    }

    private static func notGiven(
        _ strangers: [AssetRecord], among assets: [AssetRecord]
    ) -> Set<String> {
        let given = sent(among: assets).flatMap { $0.isMostOfAll ? $0.all : $0.together }
        return Set(strangers.map(\.stableID)).subtracting(given.map(\.stableID))
    }

    /// The same once the pictures were looked at: of what was given, only what shows
    /// somebody is kept. A finished feed asks the question above, because it holds none
    /// of the others. `given` is what the whole library says, where these are a part of it.
    static func saved(
        among assets: [AssetRecord], signals: [String: VisionSignals],
        plates: [String: GreyPlate], configuration: TuningConfiguration,
        given: Set<String>? = nil
    ) -> Set<String> {
        let given = given ?? self.given(among: assets)
        return Set(nobodySigned(among: assets, finished: false).filter { asset in
            guard given.contains(asset.stableID), let signal = signals[asset.stableID]
            else { return true }
            return !showsSomebody(signal, in: asset, configuration: configuration)
                || plates[asset.stableID]?.carriesALetteredBand == true
        }.map(\.stableID))
    }

    private static func nobodySigned(
        among assets: [AssetRecord], finished: Bool
    ) -> [AssetRecord] {
        strangers(among: assets, finished: finished).filter(\.provenance.headerProvenAbsent)
    }

    /// Those that are not part of an album. A heart makes a picture no stranger.
    private static func strangers(
        among assets: [AssetRecord], finished: Bool
    ) -> [AssetRecord] {
        batches(of: assets, finished: finished).others.joined().filter { !$0.isFavorite }
    }

    /// Somebody is in the picture, and the junk probe is sure of it by the picture alone:
    /// that nobody signed it is known of all of these.
    private static func showsSomebody(
        _ signal: VisionSignals, in asset: AssetRecord, configuration: TuningConfiguration
    ) -> Bool {
        guard !signal.faceRects.isEmpty,
              let junk = configuration.junkProbe?.probabilityWithoutTheHeader(
                  embedding: signal.featureVector,
                  scalars: JunkProbe.assetScalars(asset: asset, signal: signal)
              )
        else { return false }
        return junk <= sureNotSaved
    }

    /// The pictures of one size, and those of them that came a few at a time.
    private struct Sent {
        var all, together: [AssetRecord]
        var isMostOfAll: Bool { together.count * 2 > all.count }
    }

    /// What somebody gives the reader again and again: of one size and in a phone's
    /// shape, and a few at a time on enough days. A picture with a heart counts here,
    /// or the heart would take the others out.
    private static func sent(among assets: [AssetRecord]) -> [Sent] {
        Dictionary(grouping: assets.lazy.filter {
            isOfSuchASize($0) && CaptureShapes.isAPhonesPhotograph($0)
        }) { [max($0.pixelWidth, $0.pixelHeight), min($0.pixelWidth, $0.pixelHeight)] }
            .values.compactMap { pictures in
                let all = pictures.sorted { $0.creationDate < $1.creationDate }
                let dates = all.map(\.creationDate)
                let together = all.indices.filter {
                    $0 > 0 && dates[$0].timeIntervalSince(dates[$0 - 1]) <= Self.together
                        || $0 + 1 < dates.count
                            && dates[$0 + 1].timeIntervalSince(dates[$0]) <= Self.together
                }.map { all[$0] }
                let days = Set(together.map { day(of: $0.creationDate) })
                return days.count >= deliveries ? Sent(all: all, together: together) : nil
            }
    }

    /// These posts without such pictures. A finished feed keeps its stories whatever is
    /// learned later, but a stranger is no part of them, and a feed made before anybody
    /// could tell can hold one. With a heart on it, it is no stranger.
    ///
    /// Nor is it one if the picture itself would let it in among others that were given:
    /// those may be gone, because the bowls and the boots beside the child were deleted.
    static func removed(
        from queue: [PostSpec], assets: [AssetRecord], signals: [String: VisionSignals],
        choices: ReaderChoices, deviceTimeZone: TimeZone, configuration: TuningConfiguration
    ) -> [PostSpec] {
        let shown = Set(queue.lazy.flatMap(\.orderedAssetIDs))
        let byID = Dictionary(
            assets.lazy.filter { shown.contains($0.stableID) }.map { ($0.stableID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let strangers = saved(among: assets, finished: true).filter { id in
            guard let asset = byID[id] else { return false }
            guard CaptureShapes.isAPhonesPhotograph(asset), let signal = signals[id]
            else { return true }
            return !showsSomebody(signal, in: asset, configuration: configuration)
        }
        guard !RuleSwitches.isDisabled("wall.savedImage"), !strangers.isEmpty
        else { return queue }
        return queue.compactMap { post in
            choices.isLoved(post) ? post : choices.stillTold(post.removing(
                strangers, assets: byID, deviceTimeZone: deviceTimeZone,
                configuration: configuration
            ), of: post)
        }
    }

    /// The albums and what is left of them, and what was given. Only their number shows
    /// what they are, so whoever looks at a part of a library has to look at all of them.
    static func albums(in assets: [AssetRecord]) -> Set<String> {
        Set(batches(of: assets, finished: true).albums.joined().map(\.stableID))
            .union(sent(among: assets).flatMap(\.all).map(\.stableID))
    }

    private static func day(of date: Date) -> Int {
        Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
    }

    /// Those of one size that came without a long pause, whether or not their files have
    /// been read: the albums, and the others. One with a heart counts, or the heart would
    /// take the others out.
    static func batches(
        of assets: [AssetRecord], finished: Bool
    ) -> (albums: [[AssetRecord]], others: [[AssetRecord]]) {
        struct Size: Hashable { let long, short: Int }
        let byPause = !RuleSwitches.isDisabled("sizes.albumsByPause")
        let inADay = byPause && !RuleSwitches.isDisabled("sizes.albumsInADay")
        let isCounted = RuleSwitches.isDisabled("sizes.heartsCount") ? isOne : isOfSuchASize
        let enough = finished ? leftOfAnAlbum : album
        var batches: [[AssetRecord]] = []
        var albums: Set<Int> = []
        var earlier: [Size: [(date: Date, batch: Int)]] = [:]
        for picture in assets.filter(isCounted).sorted(by: { $0.creationDate < $1.creationDate }) {
            let date = picture.creationDate
            let size = Size(
                long: max(picture.pixelWidth, picture.pixelHeight),
                short: min(picture.pixelWidth, picture.pixelHeight)
            )
            if let last = earlier[size]?.last,
               byPause ? date.timeIntervalSince(last.date) <= longestPause
                   : day(of: date) == day(of: last.date) {
                batches[last.batch].append(picture)
                earlier[size]?.append((date, last.batch))
            } else {
                earlier[size, default: []].append((date, batches.count))
                batches.append([picture])
            }
            if let latest = earlier[size]?.suffix(enough), let first = latest.first,
               inADay, latest.count == enough, date.timeIntervalSince(first.date) < aDay {
                albums.formUnion(latest.map(\.batch))
            }
        }
        albums.formUnion(batches.indices.filter { batches[$0].count >= enough })
        return (
            batches.indices.filter(albums.contains).map { batches[$0] },
            batches.indices.filter { !albums.contains($0) }.map { batches[$0] }
        )
    }
}
