import Foundation
import Testing

@testable import ReplayCore

/// A cluster id is a record, not a handle: the chapter cutter, kind partition, wall
/// fold, cohesion judge and coherence split each write marks into it, and
/// `CandidateProvenance` parses them once.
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

        // The wall renames with a fold suffix; chapter and kind read through it.
        let folded = CandidateProvenance(
            "occasion:trip:2023-08-26:story-ch1-kind0:folded"
        )
        #expect(folded.folded)
        #expect(folded.mintedID == "trip:2023-08-26:story-ch1-kind0")
        #expect(folded.cluster == "trip:2023-08-26")
        #expect(folded.chapter == 1)
        #expect(folded.kind == 0)

        // The cohesion judge's halves are a story cut with no chapter number: siblings, not chapters.
        let half = CandidateProvenance("outing:event-X:story-a")
        #expect(half.cluster == "outing:event-X")
        #expect(half.chapter == nil)
        #expect(!half.isChapterTelling)
        #expect(half.occasionKey == "outing:event-X:story-a")
    }

    /// History and partition grouping split on `":story-ch"`; sibling-hood splits on the
    /// shorter `":story-"`, so the judge's `a`/`b` halves are family.
    @Test("Siblings are asked at a shallower mark than history")
    func twoMarkers() {
        #expect(
            CandidateProvenance.areStorySiblings(
                "outing:event-X:story-a", "outing:event-X:story-b"
            )
        )
        // Those halves are not chapters, so history keeps them apart.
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
        // A parent telling and its chapter are alternatives, not family, or the parent and all
        // its chapters would ship.
        #expect(
            !CandidateProvenance.areStorySiblings(
                "day:2024-03-04", "day:2024-03-04:story-ch0"
            )
        )
        // A kind is a sibling of its chapter's other kinds and of the chapter itself.
        #expect(
            CandidateProvenance.areStorySiblings(
                "trip:X:story-ch1", "trip:X:story-ch1-kind0"
            )
        )
        #expect(!CandidateProvenance.areStorySiblings("day:A", "day:B"))
    }

    /// `RankingPolicy`'s names delegate and give the same answers.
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

    /// The partition group is exactly the id its parent telling was minted under, so the
    /// shipping contract finds the fallback without a side table.
    @Test("A kind's partition group is its parent's minted id")
    func groupIsTheParentsID() {
        let parent = CandidateProvenance("day:2024-03-04:story-ch0")
        for index in 0..<4 {
            let kind = CandidateProvenance("day:2024-03-04:story-ch0-kind\(index)")
            #expect(kind.partitionGroup == parent.raw)
            #expect(kind.partitionGroup == parent.mintedID)
        }
        // Through a rename the group carries the suffix; the minted id undoes it.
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

    /// An exemption from the near-duplicate wall lets a photograph show twice, so it needs
    /// checked disjointness: chapters and kinds are exact partitions, the cohesion judge's
    /// components are not.
    @Test("Only chapters and kinds are partition siblings")
    func partitionSiblingsAreNarrowerThanStorySiblings() {
        let chapters = ("day:2024-03-04:story-ch0", "day:2024-03-04:story-ch1")
        #expect(CandidateProvenance.areStorySiblings(chapters.0, chapters.1))
        #expect(CandidateProvenance.arePartitionSiblings(chapters.0, chapters.1))

        let kinds = (
            "day:2024-03-04:story-ch0-kind0", "day:2024-03-04:story-ch0-kind1"
        )
        #expect(CandidateProvenance.arePartitionSiblings(kinds.0, kinds.1))

        // Story siblings but not partition siblings.
        let components = (
            "outing:event-2023-04-08-k0km:story-a",
            "outing:event-2023-04-08-k0km:story-b"
        )
        #expect(CandidateProvenance.areStorySiblings(components.0, components.1))
        #expect(!CandidateProvenance.arePartitionSiblings(components.0, components.1))

        // An id is never its own sibling.
        #expect(!CandidateProvenance.arePartitionSiblings(chapters.0, chapters.0))
    }
}
