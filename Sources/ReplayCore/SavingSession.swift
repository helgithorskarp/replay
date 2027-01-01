import Foundation

/// An afternoon on which somebody put a box of old prints into the phone.
///
/// The way they come shows it: a dozen stills and more, none from a camera, for longer than
/// twenty minutes, nearly all as long as each other and in the shape of a sheet of paper.
/// What friends send comes at once, and what is saved off a screen is of every size. The day
/// such a picture carries is the one on which it was put there.
///
/// Where a phone's own pictures lost its name, a feast looks the same. There somebody's life
/// lies on many days, and a box of prints is most of what there is (`isOwnLife`). A phone that
/// signs what it takes needs no such question, however often its owner sits at the scanner.
///
/// Where the originals lie in iCloud only some of a box are ever opened. Those show what the
/// afternoon was, and to it belongs whatever nobody has opened and is as large as they are.
public struct SavingSession: Codable, Hashable, Sendable {
    var start, end: Date
    /// The longer side of the prints, in pixels.
    var longSide: Int

    /// What messengers cut photographs to. The day of a party sent over an evening is right.
    static let sentSizes: Set<Int> = [1_600, 2_048, 2_560, 4_096]
    /// Among lost headers: what lies on so many days is somebody's life.
    static let daysOfOnesOwn = 10
    /// Whoever scans has found the next envelope by then.
    static let longestPause: TimeInterval = 3_600
    /// June 2007. Nothing was put into a phone before, so somebody set an older date by hand.
    static let firstPhone = Date(timeIntervalSince1970: 1_183_075_200)

    /// The sittings of a library, in the order they took place. The records may be as they
    /// were read or as the pipeline judged them: the answer is the same.
    static func all(in assets: some Collection<AssetRecord>) -> [SavingSession] {
        let assets = Array(assets)
        guard !sittings(in: assets).isEmpty else { return [] }
        let judged = RuleSwitches.isDisabled("provenance.lostHeaders")
            ? assets : LostHeaders(assets: assets).applied(to: assets)
        let found = sittings(in: judged)
        // Signed pictures say nothing here: a phone may well write the size of the prints.
        // Those of the phone before this one do, though nobody doubts them.
        let unsigned = judged.filter {
            (cameWithoutCamera($0) || $0.cameraHeaderLikelihood == LostHeaders.ofAFormerPhone)
                && !$0.provenance.statesAcquisition
        }.sorted { $0.creationDate < $1.creationDate }
        let days = Set(unsigned.map { Int($0.creationDate.timeIntervalSince1970 / 86_400) })
        // Where the headers of a whole life are lost there are hundreds of sittings and
        // thousands of stills, so each sitting is asked of its own hours only.
        let own = found.map { $0.pictures(among: unsigned) }
        let saved = Set(own.joined().map(\.stableID))
        var sizes: [Int: (all: Int, saved: Int)] = [:]
        for still in unsigned where still.mediaType != .video {
            let isSaved = saved.contains(still.stableID)
            sizes[length(still), default: (0, 0)].all += 1
            if isSaved { sizes[length(still), default: (0, 0)].saved += 1 }
        }
        return zip(found, own).filter { sitting, own in
            // Whoever carried a camera about has most of its pictures from other days.
            let size = sizes[sitting.longSide] ?? (0, 0)
            return size.saved * 2 >= size.all
                && !isOwnLife(own, of: unsigned.count, on: days.count)
        }.map(\.0)
    }

    /// What it holds of these, which stand in the order they were taken.
    private func pictures(among stills: [AssetRecord]) -> [AssetRecord] {
        // A second more than it asks for on either side: `holds` decides.
        let from = Self.first(from: start.addingTimeInterval(-2), in: stills, \.creationDate)
        let to = Self.first(from: end.addingTimeInterval(2), in: stills, \.creationDate)
        return from < to ? stills[from..<to].filter(holds) : []
    }

    /// Where among these, which stand in the order of their dates, this date has its place.
    private static func first<Element>(
        from date: Date, in all: [Element], _ its: (Element) -> Date
    ) -> Int {
        var low = 0, high = all.count
        while low < high {
            let middle = (low + high) / 2
            if its(all[middle]) < date { low = middle + 1 } else { high = middle }
        }
        return low
    }

    /// What stands behind the day of old prints wherever days are told apart. The scanning
    /// and a dinner of the same day are two occasions, and no post tells of both.
    static let mark = "-prints"

    /// The pictures that came in these sittings.
    static func prints(of sittings: [SavingSession], among assets: [AssetRecord]) -> Set<String> {
        guard !sittings.isEmpty, !RuleSwitches.isDisabled("gen.savingSession") else { return [] }
        return Set(assets.filter { asset in sittings.contains { $0.holds(asset) } }.map(\.stableID))
    }

    private static func sittings(in assets: [AssetRecord]) -> [SavingSession] {
        var sittings: [[AssetRecord]] = []
        for still in assets.filter(mayBeSaved).sorted(by: { $0.creationDate < $1.creationDate }) {
            if let last = sittings.last?.last?.creationDate,
               still.creationDate.timeIntervalSince(last) <= longestPause {
                sittings[sittings.count - 1].append(still)
            } else {
                sittings.append([still])
            }
        }
        let found = sittings.compactMap(SavingSession.init)
        // Those of one size are the same for every sitting of that size.
        var dates: [Int: [Date]] = [:]
        for sitting in found where dates[sitting.longSide] == nil {
            dates[sitting.longSide] = assets.filter { asset in
                sitting.hasTheirSize(asset) && (mayBeSaved(asset) || isUnopened(asset))
            }.map(\.creationDate).sorted()
        }
        return found.map { $0.reaching(over: dates[$0.longSide] ?? []) }
    }

    /// The sitting from its first print to its last, opened or not. Only the hours around it are
    /// looked at: in a life without headers every evening looks like one.
    private func reaching(over dates: [Date]) -> SavingSession {
        var whole = self
        for date in dates[Self.first(from: end, in: dates, \.self)...] {
            guard date.timeIntervalSince(whole.end) <= Self.longestPause else { break }
            whole.end = date
        }
        for date in dates[..<Self.first(from: start, in: dates, \.self)].reversed() {
            guard whole.start.timeIntervalSince(date) <= Self.longestPause else { break }
            whole.start = date
        }
        return whole
    }

    /// Whether these may be photographs that lost their headers. Those of a week of parties
    /// look the same, but none of them is most of what there is. A box that took two sittings
    /// is, and a few other pictures beside it change nothing: nine tenths of a half are
    /// enough. A wrong "Saved in" on somebody's own evening is worse than the day of the
    /// scanning on a print, so whatever is less keeps its day.
    private static func isOwnLife(_ own: [AssetRecord], of unsigned: Int, on days: Int) -> Bool {
        own.contains { !$0.provenance.headerProvenAbsent && !isSignedByAScanner($0) }
            && (days >= daysOfOnesOwn || own.count * 20 < unsigned * 9)
    }

    private init?(_ sitting: [AssetRecord]) {
        guard sitting.count >= 12, let first = sitting.first, let last = sitting.last,
              last.creationDate.timeIntervalSince(first.creationDate) >= 20 * 60
        else { return nil }
        let length = sitting.map(Self.length).sorted()[sitting.count / 2]
        (start, end, longSide) = (first.creationDate, last.creationDate, length)
        // Five inches, the smallest usual print, have 1500 dots.
        guard length >= 1_500, !Self.sentSizes.contains(length),
              sitting.count(where: isPrint) * 10 >= sitting.count * 9 else { return nil }
    }

    /// Whatever came without a camera in those hours came in this sitting, and so did what
    /// is as large as the prints and unopened: half an envelope is none. A second for what a
    /// date loses when it is written to the file.
    func holds(_ asset: AssetRecord) -> Bool {
        asset.creationDate.timeIntervalSince(start) > -1
            && asset.creationDate.timeIntervalSince(end) < 1
            && (Self.mayBeSaved(asset) || hasTheirSize(asset) && Self.isUnopened(asset))
    }

    /// Whether it is one of the prints.
    func isPrint(_ asset: AssetRecord) -> Bool { hasTheirSize(asset) && holds(asset) }

    /// As long as the prints, and in the shape of one. A screen is narrower than any.
    private func hasTheirSize(_ asset: AssetRecord) -> Bool {
        let short = Double(min(asset.pixelWidth, asset.pixelHeight))
        return Self.length(asset) == longSide
            && Double(longSide) <= LostHeaders.tallestPhotograph * short
    }

    /// Whether a post of these has no words but when they were saved. One picture of the
    /// day itself knows better.
    static func areAll(_ assets: [AssetRecord], in sittings: [SavingSession]) -> Bool {
        !assets.isEmpty && assets.allSatisfy { one in sittings.contains { $0.holds(one) } }
    }

    /// Whether a post of these has no day to come back to: half or more came in such
    /// sittings. An older feed has posts of both.
    static func made(_ assets: [AssetRecord], in sittings: [SavingSession]) -> Bool {
        let saved = assets.count { asset in sittings.contains { $0.holds(asset) } }
        return saved > 0 && saved * 2 >= assets.count
    }

    /// The record to judge a picture by. That no camera signed a print says nothing about it.
    static func judged(_ asset: AssetRecord, in sittings: [SavingSession]) -> AssetRecord {
        guard asset.provenance.headerProvenAbsent,
              sittings.contains(where: { $0.isPrint(asset) }),
              !RuleSwitches.isDisabled("probe.savingSession") else { return asset }
        var print = asset.withHeaderUnread()
        print.cameraHeaderLikelihood = nil
        return print
    }

    private static func mayBeSaved(_ asset: AssetRecord) -> Bool {
        mayHaveComeSo(asset) && cameWithoutCamera(asset)
    }

    /// Whether nobody has looked who made it. What `LostHeaders` excuses was looked at.
    private static func isUnopened(_ asset: AssetRecord) -> Bool {
        mayHaveComeSo(asset) && !asset.provenance.headerWasRead && !asset.isExcusedForItsHeader
    }

    private static func mayHaveComeSo(_ asset: AssetRecord) -> Bool {
        guard asset.mediaType != .video, asset.creationDate >= firstPhone else { return false }
        let origin = asset.provenance
        return !origin.statesAcquisition && !origin.hasCaptureCoordinate
    }

    /// The header as it was found. Where hardly anything is signed `LostHeaders` leaves the
    /// midpoint in the place of the answer. One that nobody has read yet looks different.
    private static func cameWithoutCamera(_ asset: AssetRecord) -> Bool {
        let origin = asset.asFound.provenance
        return origin.headerProvenAbsent || isSignedByAScanner(asset)
            || origin.evidence.contains(.rollHeaderPrior)
            && origin.cameraConfidence == JunkProbe.headerWithheldValue
    }

    /// Its maker's name is the scanner's. An old phone that wrote its name and nothing else
    /// looks the same, so this counts for a sitting and never for one picture.
    private static func isSignedByAScanner(_ asset: AssetRecord) -> Bool {
        asset.sourceHints.contains(.scanned) && asset.provenance.headerAttested
    }

    private static func length(_ asset: AssetRecord) -> Int {
        max(asset.pixelWidth, asset.pixelHeight)
    }
}
