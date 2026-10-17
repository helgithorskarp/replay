import Foundation
import Testing

@testable import ReplayCore

/// A CLUSTER ID IS A RECORD, NOT A HANDLE.
///
/// Five stages write marks into it — the chapter cutter, the kind partition,
/// the wall's fold rename, the cohesion judge's halves, the coherence split's
/// parts — and eight readers used to take them apart again, in four different
/// spellings. `CandidateProvenance` parses them once; these tests pin what it
/// says, and pin the two distinctions that were only discoverable by reading
/// two implementations side by side.
@Suite("Candidate provenance")
struct CandidateProvenanceTests {

    @Test("Every mark is read into a field")
    func theMarks() {
        let plain = CandidateProvenance("day:2024-03-04")
        #expect(plain.cluster == "day:2024-03-04")
        #expect(plain.chapter == nil)
        #expect(plain.kind == nil)
        #expect(!plain.folded)
        #expect(!plain.isChapterTelling)
        #expect(!plain.isKindTelling)

        let chapter = CandidateProvenance("day:2024-03-04:story-ch2")
        #expect(chapter.cluster == "day:2024-03-04")
        #expect(chapter.chapter == 2)
        #expect(chapter.kind == nil)
        #expect(chapter.isChapterTelling)
        #expect(!chapter.isKindTelling)

        let kind = CandidateProvenance("trip:2023-08-26:story-ch1-kind11")
        #expect(kind.cluster == "trip:2023-08-26")
        #expect(kind.chapter == 1)
        #expect(kind.kind == 11)
        #expect(kind.isKindTelling)
        #expect(kind.partitionGroup == "trip:2023-08-26:story-ch1")

        // The wall's rename, which used to break every id-keyed comparison
        // downstream of it. The chapter and the kind read THROUGH it.
        let folded = CandidateProvenance(
            "occasion:trip:2023-08-26:story-ch1-kind0:folded"
        )
        #expect(folded.folded)
        #expect(folded.mintedID == "trip:2023-08-26:story-ch1-kind0")
        #expect(folded.cluster == "trip:2023-08-26")
        #expect(folded.chapter == 1)
        #expect(folded.kind == 0)

        // The cohesion judge's halves are a story cut with no chapter number:
        // siblings, but not chapters.
        let half = CandidateProvenance("outing:event-X:story-a")
        #expect(half.cluster == "outing:event-X")
        #expect(half.chapter == nil)
        #expect(!half.isChapterTelling)
        #expect(half.occasionKey == "outing:event-X:story-a")
    }

    /// THE TWO MARKERS ARE NOT THE SAME MARKER, and that is deliberate.
    /// History and partition grouping split on `":story-ch"`; sibling-hood
    /// splits on `":story-"`, one character shorter, so the cohesion judge's
    /// `a`/`b` halves are family and their occasion key is not fragmented.
    @Test("Siblings are asked at a shallower mark than history")
    func twoMarkers() {
        #expect(
            CandidateProvenance.areStorySiblings(
                "outing:event-X:story-a", "outing:event-X:story-b"
            )
        )
        // …but those halves are NOT chapters, so history keeps them apart.
        #expect(
            CandidateProvenance.occasionHistoryKey("outing:event-X:story-a")
                == "outing:event-X:story-a"
        )
        // Chapters are both.
        #expect(
            CandidateProvenance.areStorySiblings(
                "day:2024-03-04:story-ch0", "day:2024-03-04:story-ch1"
            )
        )
        #expect(
            CandidateProvenance.occasionHistoryKey("day:2024-03-04:story-ch1")
                == "day:2024-03-04"
        )
        // A parent telling and its own chapter are ALTERNATIVES, not family —
        // the arm that was tried and retracted in 2026-08-15 because it shipped
        // the Levi's Stadium parent AND all five of its chapters.
        #expect(
            !CandidateProvenance.areStorySiblings(
                "day:2024-03-04", "day:2024-03-04:story-ch0"
            )
        )
        // A kind IS a sibling of its own chapter's other kinds and of the
        // chapter itself — they share a `:story-` prefix.
        #expect(
            CandidateProvenance.areStorySiblings(
                "trip:X:story-ch1", "trip:X:story-ch1-kind0"
            )
        )
        #expect(!CandidateProvenance.areStorySiblings("day:A", "day:B"))
    }

    /// The four `RankingPolicy` names thirty call sites speak still answer
    /// exactly what they answered — they delegate rather than duplicate.
    @Test("The ranking policy's names are the same answers")
    func rankingPolicyDelegates() {
        let ids = [
            "day:2024-03-04",
            "day:2024-03-04:story-ch0",
            "day:2024-03-04:story-ch0-kind1",
            "occasion:day:2024-03-04:story-ch0:folded",
            "occasion:day:2024-03-04:story-ch0-kind1:folded",
            "outing:event-X:story-a",
            "quarter:2018-Q2:residue",
            "day:2024-03-04:part-3",
            "day:2024-03-04:merged",
        ]
        for id in ids {
            let parts = CandidateProvenance(id)
            #expect(RankingPolicy.occasionHistoryKey(id) == parts.occasionKey)
            #expect(RankingPolicy.kindPartitionGroup(id) == parts.partitionGroup)
            #expect(RankingPolicy.mintedClusterID(id) == parts.mintedID)
            #expect(RankingPolicy.isKindTelling(id) == parts.isKindTelling)
        }
        for lhs in ids {
            for rhs in ids {
                #expect(
                    RankingPolicy.areStorySiblings(lhs, rhs)
                        == CandidateProvenance.areSiblings(
                            CandidateProvenance(lhs), CandidateProvenance(rhs)
                        )
                )
            }
        }
    }

    /// The partition group is also, exactly, the id its PARENT telling was
    /// minted under — which is what lets the shipping contract find a
    /// partition's fallback without a side table.
    @Test("A kind's partition group is its parent's minted id")
    func groupIsTheParentsID() {
        let parent = CandidateProvenance("day:2024-03-04:story-ch0")
        for index in 0..<4 {
            let kind = CandidateProvenance("day:2024-03-04:story-ch0-kind\(index)")
            #expect(kind.partitionGroup == parent.raw)
            #expect(kind.partitionGroup == parent.mintedID)
        }
        // …and through the wall's rename, the group carries the rename with it,
        // exactly as the shipping contract has always read it. The MINTED id is
        // where the rename is undone.
        let folded = CandidateProvenance(
            "occasion:day:2024-03-04:story-ch0-kind1:folded"
        )
        #expect(folded.partitionGroup == "occasion:day:2024-03-04:story-ch0")
        #expect(folded.mintedID == "day:2024-03-04:story-ch0-kind1")
    }

    @Test("A post reads its own provenance")
    func postsCarryIt() {
        let provenance = PostProvenance(
            lens: .trip,
            clusterID: "occasion:trip:2023-08-26:story-ch1-kind0:folded",
            candidateID: "c"
        )
        #expect(provenance.parts.cluster == "trip:2023-08-26")
        #expect(provenance.parts.folded)
        #expect(provenance.parts.kind == 0)
    }

    /// THE NARROW SIBLING RELATION (wave G, G3). An exemption from the
    /// near-duplicate wall is a licence to show one photograph twice, so it
    /// may only be granted where disjointness is a CHECKED contract. Chapters
    /// and kinds are exact partitions and carry the chapter mark; the cohesion
    /// judge's components share a prefix and promise nothing.
    @Test("Only chapters and kinds are partition siblings")
    func partitionSiblingsAreNarrowerThanStorySiblings() {
        let chapters = ("day:2024-03-04:story-ch0", "day:2024-03-04:story-ch1")
        #expect(CandidateProvenance.areStorySiblings(chapters.0, chapters.1))
        #expect(CandidateProvenance.arePartitionSiblings(chapters.0, chapters.1))

        let kinds = (
            "day:2024-03-04:story-ch0-kind0", "day:2024-03-04:story-ch0-kind1"
        )
        #expect(CandidateProvenance.arePartitionSiblings(kinds.0, kinds.1))

        // The cohesion judge's components: story siblings, NOT partition
        // siblings — nothing checked that they hold different frames.
        let components = (
            "outing:event-2023-04-08-k0km:story-a",
            "outing:event-2023-04-08-k0km:story-b"
        )
        #expect(CandidateProvenance.areStorySiblings(components.0, components.1))
        #expect(!CandidateProvenance.arePartitionSiblings(components.0, components.1))

        // And an id is never its own sibling, in either relation.
        #expect(!CandidateProvenance.arePartitionSiblings(chapters.0, chapters.0))
    }
}
