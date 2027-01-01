import Foundation

/// No photograph is shown before its words have been read.
///
/// Reading words costs more than everything else the scan does to a
/// photograph put together, and the only thing in the app that cannot do
/// without them is the wall that keeps passports and payment cards out of the
/// feed. So the scan does not read. It notes where writing is, and the few
/// photographs that are about to be shown are read just before they are.
///
/// That makes the order a promise: a post joins the feed only once every
/// photograph in it has been read and none of them is somebody's papers.
/// Everything here is a question about signals, so nothing can publish a post
/// by forgetting to ask.
public enum ReadBeforeShow {
    /// Read, looked at properly, and not a document.
    public static func isCleared(_ signal: VisionSignals?) -> Bool {
        guard !isOwed(signal), let signal else { return false }
        return !PersonalDocument.isPresent(in: signal)
    }

    /// Whether the words that were just read on it may make it a greeting that somebody passed
    /// on. Then it is not shown before the feed has been arranged with them.
    public static func mayBeAGreeting(_ asset: AssetRecord?, _ signal: VisionSignals?) -> Bool {
        guard let asset, let signal else { return false }
        return LetteredPicture.mayBeOne(asset, signal: signal)
    }

    /// Whether somebody still has to read it, or to look at the rest of a clip.
    public static func isOwed(_ signal: VisionSignals?) -> Bool {
        signal?.textReadLongestSide == nil || signal?.isGlance == true
    }

    /// Whether the whole of a clip says something that one moment of it did not,
    /// and that a rule could hold against it. Then it is not shown before the feed
    /// has been arranged with that in mind.
    public static func castsDoubt(
        _ whole: VisionSignals, after glance: VisionSignals
    ) -> Bool {
        whole.isUtility && !glance.isUtility
            || CoreDedupePolicy.recordsAScreen(whole)
            || whole.aestheticScore < glance.aestheticScore - 0.15
    }

    /// A photograph looked at a second time says what it said the first time.
    /// The feed ends before the first unread one, so forgetting it would take
    /// away every post from there on.
    public static func keepingWords(
        of before: VisionSignals?, in signals: VisionSignals
    ) -> VisionSignals {
        guard let before else { return signals }
        var signals = signals
        signals.framing = signals.framing ?? before.framing
        signals.expression = signals.expression ?? before.expression
        if before.textReadLongestSide != nil, signals.textReadLongestSide == nil {
            signals.recognizedText = before.recognizedText
            signals.textReadLongestSide = before.textReadLongestSide
        }
        return signals
    }

    /// How much of the queue a reader may reach: the posts before the first
    /// one that still holds an unread or a refused photograph.
    public static func clearedDepth(
        of queue: [PostSpec], signals: [String: VisionSignals]
    ) -> Int {
        queue.firstIndex { post in
            !post.orderedAssetIDs.allSatisfy { isCleared(signals[$0]) }
        } ?? queue.count
    }

    /// The photographs in the first `depth` posts that nobody has read yet, in
    /// the order the reader would meet them.
    public static func unread(
        in queue: [PostSpec], through depth: Int, signals: [String: VisionSignals]
    ) -> [String] {
        var seen: Set<String> = []
        return queue.prefix(max(0, depth)).flatMap(\.orderedAssetIDs).filter {
            isOwed(signals[$0]) && seen.insert($0).inserted
        }
    }
}

/// Pictures the feed was arranged with before something was known that speaks against
/// them: a clip that turned out different from the one moment it was chosen by, or a
/// photograph whose file names no camera.
///
/// None of them is shown until the walls were asked, and what they refuse not until the
/// feed has been arranged with what is known now. An answer holds for the posts that were
/// asked about, and the next arrangement tells others, so it has a record of its own. One
/// that is thrown away has settled nothing. A post that goes from one into the other takes
/// along what was said of its pictures.
public struct PicturesInDoubt: Sendable {
    private struct Doubts {
        /// Nobody has asked the walls about these.
        var open: Set<String> = []
        /// These wait for an arrangement: the walls refuse them, or a clip is another than
        /// it seemed, and there may be a better one.
        var held: Set<String> = []
    }

    /// Of the feed that is up.
    private var up: Doubts
    /// Of the latest arrangement: what has come to light since it began.
    private var latest = Doubts()

    private subscript(inLatest: Bool) -> Doubts {
        get { inLatest ? latest : up }
        set { if inLatest { latest = newValue } else { up = newValue } }
    }

    /// - Parameter open: those that were in doubt when the app was ended.
    public init(open: Set<String> = []) { up = Doubts(open: open) }

    /// Nobody has asked the walls about these.
    public var open: Set<String> { up.open }

    /// - Parameter inLatest: here and below, whether the question is about the latest
    ///   arrangement, and not about the feed that is up.
    public func open(inLatest: Bool) -> Set<String> { self[inLatest].open }

    /// Those that wait for the walls or for an arrangement, for whoever writes them down.
    public var unsettled: Set<String> { up.open.union(up.held) }

    /// A clip was looked at again. True when that says something its glance did not.
    @discardableResult
    public mutating func learn(
        _ whole: VisionSignals, after glance: VisionSignals?
    ) -> Bool {
        guard let glance, glance.isGlance == true, whole.isGlance != true,
              ReadBeforeShow.castsDoubt(whole, after: glance)
        else { return false }
        up.held.insert(whole.assetID)
        latest.held.insert(whole.assetID)
        return true
    }

    /// Something was heard about it that a rule could hold against it.
    public mutating func doubt(_ id: String) {
        up.open.insert(id)
        latest.open.insert(id)
    }

    public func isOpen(_ id: String, inLatest: Bool = false) -> Bool {
        self[inLatest].open.contains(id)
    }

    /// The walls were `asked` about these. What they refuse can be more than that: a picture
    /// that made a post with one of them may be none without it.
    public mutating func settle(
        _ asked: Set<String>, refused: Set<String>, inLatest: Bool = false
    ) {
        self[inLatest].open.subtract(asked)
        self[inLatest].held.formUnion(refused)
    }

    /// Whether some of them have not been heard by the feed that is up.
    public var isEmpty: Bool { up.open.isEmpty && up.held.isEmpty }

    /// An arrangement is being made of everything that is known.
    public mutating func arrangementBegins() { latest = Doubts() }

    /// It took the place of the feed that was up.
    public mutating func arrangementIsUp() { up = latest }

    /// The posts with these `pictures` go from one into the other.
    public mutating func takeOver(_ pictures: [String], intoLatest: Bool) {
        let said = self[!intoLatest], known = Set(pictures)
        var mine = self[intoLatest]
        mine.open = mine.open.subtracting(known).union(said.open.intersection(known))
        mine.held = mine.held.subtracting(known).union(said.held.intersection(known))
        self[intoLatest] = mine
    }

    public func holdsBack(_ id: String, inLatest: Bool = false) -> Bool {
        self[inLatest].open.contains(id) || self[inLatest].held.contains(id)
    }
}
