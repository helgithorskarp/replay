import Foundation

/// The missing camera headers that accuse nobody.
///
/// A picture without a header was usually sent or saved, because a camera signs
/// what it takes. That is evidence only where the reader's own pictures keep their
/// headers, and some libraries lose them: they came out of an app, off an old
/// phone or from a scanner. Three things show it, and a fourth needs no showing.
///
/// * The unsigned pictures look like the library's own. One is exactly as large as
///   the pictures its cameras sign, so that something on the way dropped the
///   camera's name and nothing else, or it still names a place, which nothing taken
///   off a page does. Where a good part of them are like that, each of those is
///   judged on its own as if nobody had read its header. The junk walls, the pages
///   of loose ends and the collections of a pet, where nobody looks at one picture
///   by itself, keep the doubt (`AssetRecord.asFound`). Where hardly any are like
///   that, a missing header means what it always means, for the few as well.
/// * They are the phone before this one: photograph after photograph of one size, on
///   many days, each as large as a camera writes them, from a time in which hardly
///   anything else is signed. A camera took those whatever became of their headers,
///   and nobody keeps a doubt. What a messenger or a page leaves behind is smaller,
///   and lies among signed pictures.
/// * Next to nothing in the library is signed. There is no camera to compare with,
///   and nobody keeps a doubt. What a camera probably took and nobody has opened may
///   well be signed.
/// * Somebody gave the app a few pictures and no others. They looked at each of them and
///   chose it, and twelve pictures say nothing about what their phone signs.
///
/// A phone's own screen speaks against a place and against the second case: a story
/// saved out of an app is as tall as the screen and can keep where it was saved.
///
/// Many missing headers alone are no answer. Somebody whose messenger saves every
/// picture has more of those than of their own, and their own are signed.
struct LostHeaders: Sendable {
    /// The part of the unsigned pictures that has to look like the library's own.
    /// Where headers are kept it is a few in a hundred, where they are lost most.
    static let goodPart = 0.25
    /// So much of a library has to be unsigned before there is no camera in it.
    static let hardlyAnySigned = 0.9
    /// So many can be tapped one by one.
    static let mostChosen = 50
    /// Fewer signed pictures of one size are a coincidence.
    static let minimumOfOneSize = 3
    /// Twice as tall as wide is a screen, four to three a photograph.
    static let tallestPhotograph = 1.6
    /// A phone somebody carried about was used on many days, and the smallest sensors of
    /// the last fifteen years have five million points. A camera inside an app writes a
    /// size of its own too, but a smaller one, and few people take it out so often.
    static let daysOfAPhone = 20
    static let smallestSensor = 5_000_000
    /// What is thought of its photographs: as much as of a witnessed one, and still told
    /// apart from one that nobody has opened (`AssetRecord.isExcusedForItsHeader`).
    static let ofAFormerPhone = CameraHeaderPrior.witnessed.nextUp

    struct Size: Hashable {
        let long, short: Int
        init(_ asset: AssetRecord) {
            long = max(asset.pixelWidth, asset.pixelHeight)
            short = min(asset.pixelWidth, asset.pixelHeight)
        }
    }

    private let signedSizes: Set<Size>
    /// The sizes of phones whose name was lost altogether.
    private let formerSizes: Set<Size>
    private var ownGoUnsigned = false
    private var nothingIsSigned = false
    private let vouchedFor: Set<String>

    /// - Parameter vouchedFor: what they chose earlier and the feed has told. It stays
    ///   theirs when they add hundreds or open the whole library.
    init(
        assets: [AssetRecord], wereChosen: Bool = false, vouchedFor: Set<String> = []
    ) {
        self.vouchedFor = vouchedFor
        var sizes: [Size: Int] = [:]
        var signed = 0
        for asset in assets where asset.mediaType != .video
            && !asset.provenance.statesAcquisition
            && asset.provenance.attestsCapture {
            signed += 1
            sizes[Size(asset), default: 0] += 1
        }
        let bar = max(
            Double(Self.minimumOfOneSize), CaptureShapes.rareShare * Double(signed)
        )
        signedSizes = Set(sizes.filter { Double($0.value) >= bar }.keys)

        let unsigned = assets.filter(Self.isUnsigned)
        formerSizes = Self.sizesOfFormerPhones(in: assets, unsigned: unsigned)
        ownGoUnsigned = !unsigned.isEmpty
            && Double(unsigned.filter(looksLikeTheirOwn).count)
                >= Self.goodPart * Double(unsigned.count)
        let unopened = RuleSwitches.isDisabled("foreign.unopenedAreOwn")
            ? 0 : assets.count(where: ProvenanceVerdict.isProbablyACameras)
        nothingIsSigned = wereChosen && Self.wereTappedOneByOne(assets)
            || ForeignWitness.trueRateLowerBound(
                attested: unsigned.count, probed: signed + unsigned.count + unopened
            ) > Self.hardlyAnySigned
    }

    /// Whoever gives the app hundreds of pictures drew a finger over whole rows, and vouched
    /// for none of them. So did most who give it a screenshot. But a row takes whole days
    /// along, and where most photographs are the only ones of their day each was tapped on: a
    /// screenshot among those says nothing about the others.
    static func wereTappedOneByOne(_ assets: [AssetRecord]) -> Bool {
        guard assets.count <= mostChosen,
              !RuleSwitches.isDisabled("provenance.chosenByHand") else { return false }
        guard assets.contains(where: \.isScreenshot) else { return true }
        let taken = assets.filter { !$0.isScreenshot }.map(\.creationDate).sorted()
        let besideAnother = taken.indices.count { at in
            at > 0 && taken[at].timeIntervalSince(taken[at - 1]) < 86_400
                || at + 1 < taken.count && taken[at + 1].timeIntervalSince(taken[at]) < 86_400
        }
        return besideAnother * 2 < taken.count
    }

    private static func sizesOfFormerPhones(
        in assets: [AssetRecord], unsigned: [AssetRecord]
    ) -> Set<Size> {
        var taken: [Size: [Date]] = [:]
        for asset in unsigned where isShapedLikeAPhotograph(asset)
            && asset.pixelWidth * asset.pixelHeight >= smallestSensor {
            taken[Size(asset), default: []].append(asset.creationDate)
        }
        guard !taken.isEmpty else { return [] }
        // What is drawn on a tablet has the size of its screen.
        let screens = Set(assets.filter(\.isScreenshot).map(Size.init))
        let signed = assets.filter(\.provenance.attestsCapture).map(\.creationDate)
        return Set(taken.filter { size, dates in
            guard !screens.contains(size), let first = dates.min(), let last = dates.max()
            else { return false }
            let days = Set(dates.map { Int($0.timeIntervalSince1970 / 86_400) })
            return days.count >= daysOfAPhone
                && signed.count { $0 >= first && $0 <= last } < dates.count
        }.keys)
    }

    private static func isUnsigned(_ asset: AssetRecord) -> Bool {
        asset.mediaType != .video && asset.provenance.headerProvenAbsent
            && !asset.provenance.statesAcquisition
    }

    static func isShapedLikeAPhotograph(_ asset: AssetRecord) -> Bool {
        let size = Size(asset)
        return Double(size.long) < tallestPhotograph * Double(size.short)
    }

    private func looksLikeTheirOwn(_ asset: AssetRecord) -> Bool {
        signedSizes.contains(Size(asset)) || formerSizes.contains(Size(asset))
            || asset.provenance.hasCaptureCoordinate
            && Self.isShapedLikeAPhotograph(asset)
    }

    /// The records with the headers that say nothing put in question.
    func applied(to assets: [AssetRecord]) -> [AssetRecord] {
        guard ownGoUnsigned || nothingIsSigned || !formerSizes.isEmpty || !vouchedFor.isEmpty
        else { return assets }
        return assets.map { asset in
            guard Self.isUnsigned(asset) else { return asset }
            if formerSizes.contains(Size(asset)) {
                return asset.withHeaderUnread(Self.ofAFormerPhone)
            }
            if nothingIsSigned || vouchedFor.contains(asset.stableID),
               Self.isShapedLikeAPhotograph(asset) {
                return asset.withHeaderUnread()
            }
            guard ownGoUnsigned, looksLikeTheirOwn(asset) else { return asset }
            var copy = asset
            copy.cameraHeaderLikelihood = JunkProbe.headerWithheldValue
            return copy
        }
    }
}
