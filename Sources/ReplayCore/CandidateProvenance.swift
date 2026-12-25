import Foundation

/// What a cluster id says, parsed once.
///
/// A candidate's cluster id is a record, written in punctuation, of everything
/// that happened to the post:
///
///     day:2024-03-04                            an occasion
///     day:2024-03-04:story-ch0                  …cut into chapters
///     day:2024-03-04:story-ch0-kind1            …one chapter partitioned by kind
///     occasion:day:2024-03-04:story-ch0:folded  …that swallowed a foreign cluster
///     outing:event-X:story-a                    …split in two by the cohesion judge
///     quarter:2018-Q2:residue                   …a quarterly stray bucket
///     <cluster>:part-3                          …a component the coherence split lifted
///
/// Several stages write these marks and every question about an id is answered
/// here, so readers cannot disagree. `occasionHistoryKey` splits on
/// `":story-ch"` while `areStorySiblings` splits on `":story-"`: that is
/// deliberate, since the cohesion judge's `:story-a` / `:story-b` are siblings
/// but not chapters. The `RankingPolicy` entry points delegate here.
///
/// The hot path does not build values: `areStorySiblings` runs about two
/// million times per ranking pass, so the static entry points are
/// allocation-free byte scans and `init` is for the few readers that want the
/// whole answer.
public struct CandidateProvenance: Hashable, Sendable {

    /// The id exactly as it was written.
    public let raw: String
    /// The occasion this telling is of — the id with every later rename and
    /// every story mark stripped. `day:2024-03-04` for all four of that day's
    /// shapes above.
    public let cluster: String
    /// Which chapter of that occasion the cutter cut, when it cut any.
    public let chapter: Int?
    /// Which kind of that chapter the partition split out, when it split any.
    public let kind: Int?
    /// The post was renamed `occasion:<id>:folded` because it swallowed a foreign
    /// cluster's frames, so it is no longer purely a telling of its own cluster,
    /// and every id-keyed comparison has to know that.
    public let folded: Bool

    /// The id generation minted, recovered from one the repair family renamed
    /// — `mintedClusterID`'s answer, stored rather than recomputed.
    public let mintedID: String
    /// Telling history is kept per occasion: a chapter's `":story-chN"` suffix
    /// is a generation-time artifact, and recording under it would fragment
    /// one occasion's history across synthetic keys.
    ///
    /// Computed from the RAW id, `occasion:` prefix and all, because that is
    /// what `occasionHistoryKey` has always answered and refresh, the pipeline
    /// and the budget wall all key on it: a renamed post is genuinely a
    /// different object to them, and a caller that wants the two unified
    /// mints first (see `M2Captions`' sibling lane).
    public let occasionKey: String
    /// The partition group a kind telling belongs to — `<cluster>:story-ch<k>`
    /// — which is also, exactly, the id its parent telling was minted under.
    /// `nil` when this id is not a kind telling.
    public let partitionGroup: String?

    public init(_ clusterID: String) {
        self.raw = clusterID
        self.folded = clusterID.hasPrefix(Self.foldedPrefix)
            && clusterID.hasSuffix(Self.foldedSuffix)
        self.mintedID = Self.mintedClusterID(clusterID)
        self.occasionKey = Self.occasionHistoryKey(clusterID)
        self.partitionGroup = Self.kindPartitionGroup(clusterID)

        // The story marks are read off the MINTED id, so a folded telling and
        // an unfolded one answer the same chapter and the same kind. That is
        // the whole point of naming these fields rather than re-deriving them
        // at each site: the rename is handled once, here.
        let core = mintedID
        guard let marker = core.range(of: Self.storyMarker) else {
            self.cluster = core
            self.chapter = nil
            self.kind = nil
            return
        }
        self.cluster = String(core[..<marker.lowerBound])
        let tail = core[marker.upperBound...]
        // `ch<k>` is a chapter; anything else after `:story-` is one of the
        // cohesion judge's bare `a`/`b` tags, which are siblings but not
        // chapters and carry no number of their own.
        guard tail.hasPrefix("ch") else {
            self.chapter = nil
            self.kind = nil
            return
        }
        let afterCh = tail.dropFirst(2)
        let chapterDigits = afterCh.prefix { $0.isNumber }
        self.chapter = Int(chapterDigits)
        let afterChapter = afterCh.dropFirst(chapterDigits.count)
        guard afterChapter.hasPrefix(Self.kindMarker) else {
            self.kind = nil
            return
        }
        self.kind = Int(
            afterChapter.dropFirst(Self.kindMarker.count).prefix { $0.isNumber }
        )
    }

    /// Whether this id is one kind of a partitioned occasion.
    public var isKindTelling: Bool { partitionGroup != nil }

    /// Whether the cutter cut this occasion into chapters at all.
    ///
    /// True on the mark, not on the number: the shadow and history rules key
    /// on the presence of `":story-ch"`, and an id whose chapter index is
    /// unreadable is still a chapter telling as far as they are concerned.
    /// (`occasionKey` is the id up to that mark, so it differs from the raw id
    /// exactly when the mark is there.)
    public var isChapterTelling: Bool { occasionKey != raw }

    /// Two distinct sub-stories cut out of one parent cluster. Only true
    /// siblings qualify: the same story twice, or a different lens over the
    /// same event, is still a retelling.
    public static func areSiblings(
        _ lhs: CandidateProvenance,
        _ rhs: CandidateProvenance
    ) -> Bool {
        areStorySiblings(lhs.raw, rhs.raw)
    }

    // MARK: - the marks

    static let foldedPrefix = "occasion:"
    static let foldedSuffix = ":folded"
    /// Any story cut — chapters (`ch0`) and the cohesion judge's halves
    /// (`a`, `b`) alike. Sibling-hood is asked at this mark.
    static let storyMarker = ":story-"
    private static let storyMarkerBytes: StaticString = ":story-"
    /// A chapter specifically. History and partition grouping are asked here,
    /// one character deeper, and the difference is load-bearing.
    static let chapterMarker = ":story-ch"
    static let kindMarker = "-kind"

    // MARK: - the allocation-free entry points

    /// The id generation minted, recovered from one the repair family renamed.
    ///
    /// Both marks are required, which is what makes this unambiguous: nothing
    /// generation mints carries the `occasion:` prefix, and the suffix is
    /// written only by the wall. Deliberately NOT folded into
    /// `occasionHistoryKey` — see `occasionKey`.
    public static func mintedClusterID(_ clusterID: String) -> String {
        guard clusterID.hasPrefix(foldedPrefix),
              clusterID.hasSuffix(foldedSuffix)
        else { return clusterID }
        return String(
            clusterID.dropFirst(foldedPrefix.count)
                .dropLast(foldedSuffix.count)
        )
    }

    /// Telling history per occasion. See `occasionKey`.
    public static func occasionHistoryKey(_ clusterID: String) -> String {
        clusterID.components(separatedBy: chapterMarker).first ?? clusterID
    }

    /// The partition group, or `nil` when this id is not a kind telling.
    ///
    /// Read from a candidate's cluster id, never a shipped spec's: the wall
    /// renames a folded post and the month merge renames its base, while the
    /// candidate keeps the id generation minted.
    public static func kindPartitionGroup(_ clusterID: String) -> String? {
        guard let marker = clusterID.range(of: chapterMarker) else { return nil }
        guard let kind = clusterID[marker.upperBound...].range(of: kindMarker)
        else { return nil }
        return String(clusterID[..<kind.lowerBound])
    }

    /// Chapters of one story are siblings; a parent telling and its chapters
    /// are alternatives, not family.
    ///
    /// A parent and its chapters are not siblings: counting them so lets a parent
    /// telling and all its chapters ship together. The chapter cutter fits its
    /// chapter count inside `occasionTellingBudget` instead.
    /// budget instead; see `occasionTellingBudget`.
    public static func areStorySiblings(_ lhs: String, _ rhs: String) -> Bool {
        guard lhs != rhs,
              let lhsPrefix = prefixLengthBeforeStoryMarker(lhs),
              let rhsPrefix = prefixLengthBeforeStoryMarker(rhs),
              lhsPrefix == rhsPrefix else { return false }
        return lhs.utf8.prefix(lhsPrefix).elementsEqual(rhs.utf8.prefix(rhsPrefix))
    }

    /// The narrow sibling relation: siblings the partition contract vouches for, a
    /// strictly smaller family than `areStorySiblings`.
    ///
    /// Sharing everything before `":story-"` covers chapters of an occasion, kinds
    /// of a chapter, and the cohesion judge's components. Only the first two are
    /// exact partitions of their parent's frames (`subSceneChapters` and
    /// `kindPartitions` check it), so only they promise that a frame in one is not
    /// in the other. The near-duplicate wall reads this one, because an exemption
    /// from it is a licence to show a photograph twice. Both wear the chapter mark
    /// (`:story-ch<k>` and `:story-ch<k>-kind<j>`).
    public static func arePartitionSiblings(_ lhs: String, _ rhs: String) -> Bool {
        areStorySiblings(lhs, rhs)
            && lhs.range(of: chapterMarker) != nil
            && rhs.range(of: chapterMarker) != nil
    }

    /// UTF-8 offset of the first `":story-"`, or nil. Cluster IDs are
    /// ASCII-generated and the marker is ASCII, so a byte scan finds exactly
    /// what `range(of:)` found — without the Unicode machinery that made this
    /// two-million-call helper one of ranking's hottest frames.
    private static func prefixLengthBeforeStoryMarker(_ id: String) -> Int? {
        ByteScan.firstOffset(of: storyMarkerBytes, in: id)
    }
}

extension PostCandidate {
    /// Everything this candidate's cluster id says, parsed once. See
    /// `CandidateProvenance`.
    public var provenanceParts: CandidateProvenance {
        CandidateProvenance(clusterID)
    }
}

extension PostProvenance {
    /// Everything this post's cluster id says, parsed once.
    ///
    /// A shipped post's id may have been renamed by the wall or the month
    /// merge, which is exactly why the parsed form carries `folded` and
    /// `mintedID` as fields rather than leaving each reader to remember.
    public var parts: CandidateProvenance { CandidateProvenance(clusterID) }
}
