import Foundation
import Testing
@testable import ReplayCore

/// The fold that makes scoring four assets at once safe.
///
/// The Vision pass runs wide and commits narrow: workers finish in whatever
/// order the machine gives them, and `PlanOrderBuffer` releases their results
/// strictly in the order the plan asked for. Every invariant the indexing pass
/// defends lives in that second order — the journal replaying a serial prefix
/// after a crash, the pipeline reruns firing at identical scored counts with
/// identical signal sets, the calibration gate becoming ready at the same asset
/// it always did — and a bug here would move the feed's reading ORDER, which is
/// exactly the failure class the coverage gate cannot see. It cost 158 slots
/// once already.
@Suite
struct PlanOrderBufferTests {
    /// Completion order is not commit order, and only commit order is
    /// promised.
    @Test func outOfOrderCompletionCommitsInPlanOrder() {
        var buffer = PlanOrderBuffer<String>()
        var committed: [String] = []

        // A plausible width-4 finish: the third asset first, the head last.
        for index in [2, 1, 3, 0, 5, 4] {
            buffer.insert("asset-\(index)", at: index)
            while let ready = buffer.nextReady() { committed.append(ready) }
        }

        #expect(committed == (0..<6).map { "asset-\($0)" })
        #expect(buffer.isEmpty)
        #expect(buffer.nextIndex == 6)
    }

    /// Nothing is released while the head is missing, however much finishes
    /// behind it — the head-of-line stall the buffer exists to absorb.
    @Test func aStalledHeadHoldsEverythingBehindIt() {
        var buffer = PlanOrderBuffer<Int>()
        for index in 1...5 { buffer.insert(index, at: index) }

        #expect(buffer.nextReady() == nil)
        #expect(buffer.count == 5)

        // The slow asset — a twelve-frame video — finally lands, and the whole
        // run behind it commits in one burst.
        buffer.insert(0, at: 0)
        var committed: [Int] = []
        while let ready = buffer.nextReady() { committed.append(ready) }
        #expect(committed == [0, 1, 2, 3, 4, 5])
    }

    /// Cancellation mid-buffer commits nothing further. The abandoned assets
    /// are simply not in `scoredAssetIDs` — the same state the serial loop left
    /// when it returned mid-iteration — and the next pass scores them again.
    @Test func cancellationMidBufferCommitsNothingFurther() {
        var buffer = PlanOrderBuffer<Int>()
        var committed: [Int] = []

        buffer.insert(0, at: 0)
        buffer.insert(1, at: 1)
        buffer.insert(3, at: 3)
        buffer.insert(4, at: 4)
        committed.append(buffer.nextReady()!)

        // The pass is cancelled after asset 0 was committed.
        buffer.abandon()

        #expect(buffer.isEmpty)
        #expect(buffer.nextReady() == nil)
        // Even the result that WOULD have been next is gone: an abandoned pass
        // writes nothing, including work it already held.
        buffer.insert(2, at: 2)
        #expect(buffer.nextReady() == nil)
        #expect(committed == [0])
    }

    /// A generation-abandoned pass is torn down at the same boundary, and its
    /// replacement starts from its own cursor rather than inheriting a
    /// half-drained buffer.
    @Test func abandonmentLeavesTheCursorWhereItStopped() {
        var buffer = PlanOrderBuffer<Int>()
        for index in 0..<4 { buffer.insert(index, at: index) }
        _ = buffer.nextReady()
        _ = buffer.nextReady()
        buffer.abandon()

        #expect(buffer.nextIndex == 2)

        // The zombie's own late results cannot sneak in behind the cursor.
        buffer.insert(99, at: 0)
        buffer.insert(98, at: 1)
        #expect(buffer.isEmpty)
        #expect(buffer.nextReady() == nil)
    }

    /// The property that actually matters, driven the way the loop drives it:
    /// a set of workers completing in an arbitrary order produces exactly the
    /// commit sequence — and therefore exactly the journal — a serial loop
    /// would have produced.
    @Test func randomCompletionOrdersAllProduceTheSerialJournal() {
        let plan = (0..<64).map { "asset-\($0)" }
        let serialJournal = plan

        var generator = SystemRandomNumberGenerator()
        for _ in 0..<32 {
            var buffer = PlanOrderBuffer<String>()
            var journal: [String] = []
            var inFlight: [Int] = []
            var next = 0
            let width = Int.random(in: 1...6, using: &generator)

            while next < plan.count || !inFlight.isEmpty {
                while inFlight.count < width, next < plan.count {
                    inFlight.append(next)
                    next += 1
                }
                // Any in-flight worker may be the one that finishes.
                let finished = inFlight.remove(
                    at: Int.random(in: 0..<inFlight.count, using: &generator)
                )
                buffer.insert(plan[finished], at: finished)
                while let ready = buffer.nextReady() { journal.append(ready) }
            }

            #expect(journal == serialJournal)
            #expect(buffer.isEmpty)
        }
    }
}
