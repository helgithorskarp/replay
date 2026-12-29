import Foundation
import os

/// Time that passes while the app is running.
///
/// iOS can stop the app for a minute in between, and what was due meanwhile is not late.
/// No clock of the system leaves that out: `SuspendingClock` stands still only while the
/// phone itself sleeps. So it is counted in steps, and being stopped costs one of them.
enum RunningTime {
    /// - Parameter sign: a number that changes with every sign of life. Then the time
    ///   begins again.
    static func pass(
        _ time: Duration, since sign: @Sendable () async -> Int = { 0 }
    ) async throws {
        var last = await sign()
        var steps = 0
        while steps < 10 {
            try await Task.sleep(for: time / 10)
            let now = await sign()
            steps = now == last ? steps + 1 : 0
            last = now
        }
    }
}

/// One question to the photo library, heard to its end.
///
/// PhotoKit may answer several times: with the small picture it has at hand, then
/// with a better one or with an error in its place. Whoever takes the first answer
/// loses the others. And some questions are never answered at all, so nobody waits
/// longer than `patience` for the next sign of life.
final class LibraryRequest<Value: Sendable>: Sendable {
    /// What the library says in one go.
    struct Answer: Sendable {
        var value: Value?
        /// The finished thing, an error or a cancel. Nothing comes after it.
        var isLast: Bool

        /// Nothing yet, but it is coming down.
        static var isOnItsWay: Answer { Answer(value: nil, isLast: false) }
    }

    struct Outcome: Sendable {
        /// The best of all that came.
        var value: Value?
        /// The library had still not said its last word.
        var gaveUp: Bool
    }

    private struct State {
        var waiting: CheckedContinuation<Outcome, Never>?
        var best: Value?
        var takeBack: (@Sendable () -> Void)?
        var isOver = false
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let isBetter: @Sendable (Value, Value) -> Bool

    private init(isBetter: @escaping @Sendable (Value, Value) -> Bool) {
        self.isBetter = isBetter
    }

    private struct Clocks {
        /// Begins again with every sign that something is coming.
        var patience: Task<Void, Never>
        var others: [Task<Void, Never>] = []
    }

    /// - Parameter patience: how long the next answer may take.
    /// - Parameter atMost: how long the last one may take. As long as `patience` when
    ///   nobody says.
    /// - Parameter isBetter: whether the first of two answers is worth more.
    /// - Parameter isEnough: with such a one in hand, nobody waits longer than
    ///   `moment` for a better.
    /// - Parameter question: asks, and returns how to take the question back.
    static func ask(
        patience: Duration,
        atMost: Duration? = nil,
        moment: Duration = .milliseconds(500),
        isBetter: @escaping @Sendable (Value, Value) -> Bool = { _, _ in true },
        isEnough: @escaping @Sendable (Value) -> Bool = { _ in false },
        _ question: (@escaping @Sendable (Answer) -> Void) -> @Sendable () -> Void
    ) async -> Outcome {
        let request = LibraryRequest(isBetter: isBetter)
        let clocks = OSAllocatedUnfairLock(initialState: Clocks(
            patience: request.stop(after: patience),
            others: [request.stop(after: atMost ?? patience)]
        ))
        defer { clocks.withLock { ($0.others + [$0.patience]).forEach { $0.cancel() } } }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { waiting in
                guard request.begin(waiting) else { return }
                request.canBeTakenBack(by: question { answer in
                    request.hear(answer)
                    guard !answer.isLast else { return }
                    clocks.withLock { clocks in
                        clocks.patience.cancel()
                        clocks.patience = request.stop(after: patience)
                        if let value = answer.value, isEnough(value) {
                            clocks.others.append(request.stop(after: moment))
                        }
                    }
                })
            }
        } onCancel: {
            request.stop(gaveUp: false)
        }
    }

    /// False when it was called off before it began.
    private func begin(_ waiting: CheckedContinuation<Outcome, Never>) -> Bool {
        let isOver = state.withLockUnchecked { state in
            if !state.isOver { state.waiting = waiting }
            return state.isOver
        }
        if isOver { waiting.resume(returning: Outcome(value: nil, gaveUp: false)) }
        return !isOver
    }

    private func hear(_ answer: Answer) {
        end(gaveUp: false) { state in
            if let value = answer.value,
               state.best.map({ self.isBetter(value, $0) }) ?? true {
                state.best = value
            }
            return answer.isLast
        }
    }

    /// The library may have answered before it handed out the way back.
    private func canBeTakenBack(by takeBack: @escaping @Sendable () -> Void) {
        let isOver = state.withLockUnchecked { state in
            if !state.isOver { state.takeBack = takeBack }
            return state.isOver
        }
        if isOver { takeBack() }
    }

    private func stop(after limit: Duration) -> Task<Void, Never> {
        Task {
            guard (try? await RunningTime.pass(limit)) != nil else { return }
            stop(gaveUp: true)
        }
    }

    private func stop(gaveUp: Bool) {
        end(gaveUp: gaveUp) { _ in true }?()
    }

    /// Ends it when `isOver` says so, once, and returns how to take the question
    /// back.
    @discardableResult
    private func end(
        gaveUp: Bool, when isOver: (inout State) -> Bool
    ) -> (@Sendable () -> Void)? {
        let (waiting, best, takeBack) = state.withLockUnchecked {
            state -> (CheckedContinuation<Outcome, Never>?, Value?, (@Sendable () -> Void)?) in
            guard !state.isOver, isOver(&state) else { return (nil, nil, nil) }
            state.isOver = true
            defer {
                state.waiting = nil
                state.takeBack = nil
                state.best = nil
            }
            return (state.waiting, state.best, state.takeBack)
        }
        waiting?.resume(returning: Outcome(value: best, gaveUp: gaveUp))
        return takeBack
    }
}
