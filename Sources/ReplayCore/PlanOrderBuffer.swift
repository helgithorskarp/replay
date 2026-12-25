import Foundation

/// Results that arrive in whatever order the machine finished them, released
/// strictly in the order the plan asked for them.
///
/// This is what makes scoring wide safe. With several assets in flight,
/// completion order differs from the order state is written, and the latter
/// carries the invariants: the journal replays a serial prefix after a crash,
/// pipeline reruns fire at identical scored counts with identical signal sets,
/// and the calibration gate is ready at the same asset. Committing in plan
/// order keeps the state byte-identical at any width.
///
/// It holds finished work it may not yet release and releases a contiguous run
/// from a cursor. Callers index by dispatch sequence (0, 1, 2, … in the order
/// work was handed out), not position in a larger plan, where a skipped entry
/// would leave a hole the cursor never crosses.
///
/// It lives in Core because that is where the tests are: a fold-order bug
/// changes which signals exist at a rerun boundary, which changes the feed,
/// and a coverage gate cannot see order.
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
    /// backpressure: one slow asset stalls the commits, not the workers, and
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
    /// torn down must commit nothing further: the assets whose results are
    /// thrown away here are simply not in `scoredAssetIDs`, which is exactly
    /// the state the serial loop left behind when it returned mid-iteration,
    /// and the next pass scores them again.
    public mutating func abandon() {
        pending.removeAll()
    }
}
