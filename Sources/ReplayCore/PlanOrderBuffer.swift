import Foundation

/// Results that arrive in whatever order the machine finished them, released
/// strictly in the order the plan asked for them.
///
/// THIS IS THE WHOLE SAFETY ARGUMENT FOR SCORING WIDE. The Vision pass used to
/// be a serial `for` loop, so "the order work completed" and "the order state
/// was written" were the same sentence and nobody had to think about it. Once
/// four assets are in flight at once those are two different orders, and every
/// invariant this project defends lives in the second one: the journal must
/// replay a serial prefix after a crash, the pipeline reruns must fire at
/// identical scored counts with identical signal sets, and the calibration gate
/// must become ready at the same asset it always did. Widening the work while
/// keeping the commits in plan order is what makes the widened pass produce
/// byte-identical state — proved at widths 1, 2, 4 and 6 on the owner's own
/// originals (deepfix/R1-parallel-scoring.md §4.4: one SHA-256 over every
/// signal field and every embedding bit, identical at every width).
///
/// The type is deliberately dumb: it holds finished work it is not yet allowed
/// to release, and it releases in a contiguous run from a cursor. Callers index
/// by DISPATCH sequence — 0, 1, 2, … in the order work was handed out — not by
/// position in some larger plan, because a plan the caller skips entries in
/// would leave a hole the cursor could never cross.
///
/// It lives in Core rather than beside its one caller because Core is where the
/// tests are, and the failure this guards against is invisible to every other
/// gate this project owns: a fold-order bug changes which signals exist at a
/// rerun boundary, which changes the feed, and the coverage gate cannot see
/// order at all — the lesson that cost 158 slots.
public struct PlanOrderBuffer<Element> {
    private var pending: [Int: Element] = [:]
    private(set) public var nextIndex: Int

    /// - Parameter startIndex: the sequence number of the first element that
    ///   may be released. Almost always zero; a parameter so a resumed run can
    ///   say where it left off.
    public init(startIndex: Int = 0) {
        nextIndex = startIndex
    }

    /// How much finished work is being held back. The caller uses this for
    /// backpressure: one slow asset stalls the COMMITS, not the workers, and
    /// the buffer is what absorbs the difference — but only up to a bound, or
    /// a single stuck video would let the whole plan run ahead into memory.
    public var count: Int { pending.count }

    public var isEmpty: Bool { pending.isEmpty }

    /// Files a finished result under its dispatch sequence number.
    ///
    /// A repeated index is a programming error rather than a runtime condition
    /// — dispatch hands each sequence number out once — so the last write
    /// wins and nothing is silently dropped or duplicated.
    public mutating func insert(_ element: Element, at index: Int) {
        guard index >= nextIndex else { return }
        pending[index] = element
    }

    /// The next element the caller is allowed to commit, or nil when the
    /// cursor's element has not arrived yet.
    ///
    /// Called in a `while let` loop: one completion can release a whole run of
    /// results that were finished but blocked behind it.
    public mutating func nextReady() -> Element? {
        guard let element = pending.removeValue(forKey: nextIndex) else {
            return nil
        }
        nextIndex += 1
        return element
    }

    /// Drops everything still held, without advancing the cursor.
    ///
    /// The cancellation and generation-abandonment path. A pass that is being
    /// torn down must commit NOTHING further: the assets whose results are
    /// thrown away here are simply not in `scoredAssetIDs`, which is exactly
    /// the state the serial loop left behind when it returned mid-iteration,
    /// and the next pass scores them again.
    public mutating func abandon() {
        pending.removeAll()
    }
}
