import Foundation

/// An afternoon on which somebody put a box of old prints into the phone.
///
/// The way they come shows it: a dozen stills and more, none from a camera, for longer than
/// twenty minutes, nearly all as long as each other and in the shape of a sheet of paper.
/// What friends send comes at once, and what is saved off a screen is of every size. The day
/// such a picture carries is the one on which it was put there.
///
/// Where hardly any picture kept its camera's name, a feast looks the same. But the size of
/// one's own pictures comes back on many days, and nobody sits at a scanner so often.
public struct SavingSession: Codable, Hashable, Sendable {
    var start, end: Date
    /// The longer side of the prints, in pixels.
    var longSide: Int

    /// What messengers cut photographs to. The day of a party sent over an evening is right.
    static let sentSizes: Set<Int> = [1_600, 2_048, 2_560, 4_096]
    /// A box is scanned in a few sittings. What comes on so many days is somebody's life.
    static let daysOfOnesOwn = 10
    /// June 2007. Nothing was put into a phone before, so somebody set an older date by hand.
    static let firstPhone = Date(timeIntervalSince1970: 1_183_075_200)

    /// The sittings of a library, in the order they took place.
    static func all(in assets: some Collection<AssetRecord>) -> [SavingSession] {
        var sittings: [[AssetRecord]] = []
        for still in assets.filter(mayBeSaved).sorted(by: { $0.creationDate < $1.creationDate }) {
            if let last = sittings.last?.last?.creationDate,
               still.creationDate.timeIntervalSince(last) <= 3_600 {
                sittings[sittings.count - 1].append(still)
            } else {
                sittings.append([still])
            }
        }
        let found = sittings.compactMap(SavingSession.init)
        guard !found.isEmpty else { return [] }
        var days: [Int: Set<Int>] = [:]
        for asset in assets where asset.mediaType != .video {
            days[length(asset), default: []]
                .insert(Int(asset.creationDate.timeIntervalSince1970 / 86_400))
        }
        return found.filter { days[$0.longSide, default: []].count < Self.daysOfOnesOwn }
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

    /// Whatever came without a camera in those hours came in this sitting.
    func holds(_ asset: AssetRecord) -> Bool {
        start <= asset.creationDate && asset.creationDate <= end && Self.mayBeSaved(asset)
    }

    /// Whether it is one of the prints. A screen is narrower than any.
    func isPrint(_ asset: AssetRecord) -> Bool {
        let short = Double(min(asset.pixelWidth, asset.pixelHeight))
        return Self.length(asset) == longSide && holds(asset)
            && Double(longSide) <= LostHeaders.tallestPhotograph * short
    }

    /// Whether a post of these has no day of its own: half or more came in such sittings.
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
        guard asset.mediaType == .photo, asset.creationDate >= firstPhone else { return false }
        let origin = asset.provenance
        // Where hardly anything is signed `LostHeaders` leaves exactly this in the place of
        // the answer. A header that nobody has read yet looks different.
        let isAbsent = origin.headerProvenAbsent
            || origin.evidence.contains(.rollHeaderPrior)
            && origin.cameraConfidence == JunkProbe.headerWithheldValue
        return isAbsent && !origin.statesAcquisition && !origin.hasCaptureCoordinate
    }

    private static func length(_ asset: AssetRecord) -> Int {
        max(asset.pixelWidth, asset.pixelHeight)
    }
}
