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
        guard let signal, !isOwed(signal) else { return false }
        return !PersonalDocument.isPresent(in: signal)
    }

    /// Whether somebody still has to read it, or to look at the rest of a clip.
    private static func isOwed(_ signal: VisionSignals) -> Bool {
        signal.textReadLongestSide == nil || signal.isGlance == true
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
            (signals[$0].map(isOwed) ?? true) && seen.insert($0).inserted
        }
    }
}
