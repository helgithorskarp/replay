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
    /// - Parameter stands: while it is true nobody can answer, and no time passes.
    /// - Parameter longest: nobody waits longer than this for that to end, altogether.
    static func pass(
        _ time: Duration, since sign: @Sendable () async -> Int = { 0 },
        unless stands: @Sendable () async -> Bool = { false },
        atMost longest: Duration = LibraryPulse.longest
    ) async throws {
        var last = await sign()
        var steps = 0
        var stood: Duration = .zero
        while steps < 10, stood < longest {
            try await Task.sleep(for: time / 10)
            let now = await sign()
            if now != last {
                (last, steps) = (now, 0)
            } else if await stands() {
                stood += time / 10
            } else {
                steps += 1
            }
        }
    }
}

/// Whether Photos still answers anybody.
///
/// A photograph it says nothing about is one thing, and is left for later. While iOS puts a
/// large import in order it can say nothing about any of them, and then nobody learns anything
/// about one. So when nobody has heard anything for a moment, something that was handed out
/// before is asked for once more. While that does not come either no time passes for those who
/// wait (`LibraryRequest`), and the work goes on with the same photographs afterwards.
///
/// On a busy phone Photos answers all of them, late. So an answer to somebody who asked earlier,
/// or at the same moment, lets the time of the others begin again. One to somebody who asked later
/// does not: it may be that the answer to this one got lost.
///
/// Photos can say at once which photographs there are and hand out none of them, for minutes. So
/// there is one of these for each.
final class LibraryPulse: Sendable {
    /// Asks for something that is there at once, and says when it came.
    typealias Knock = @Sendable (_ isAnswered: @escaping @Sendable () -> Void) -> Void

    /// The photographs and films, and the small copies of those in iCloud.
    static let pictures = LibraryPulse()

    private struct Question {
        var at: ContinuousClock.Instant
        /// It is about something that has to come out of iCloud.
        var isFar: Bool
        /// How many were answered that had been asked before it.
        var signs = 0
    }

    private struct State {
        /// The questions that are out, in the order they were asked.
        var asked: [Int: Question] = [:]
        var tickets = 0
        /// When somebody was answered last.
        var heard: ContinuousClock.Instant?
        var knock: Knock?
        /// When that was asked for, as long as it is out. A busy phone gets to it after all the
        /// others, and another would only be one more.
        var knocked: ContinuousClock.Instant?
        /// How often it was, and not answered.
        var knocks = 0
        /// For how long nobody has been answered, once that is no chance any more. Counted in
        /// looks, because iOS can stop the app in between.
        var silence: Duration?
        var isWatched = false

        /// Since when somebody has been waiting and nobody was answered. ICloud can say nothing
        /// while Photos does, and only what was handed out before tells the one from the other.
        var waiting: ContinuousClock.Instant? {
            asked.values.lazy.filter { knock != nil || !$0.isFar }.map(\.at).min()
                .map { first in heard.map { max($0, first) } ?? first }
        }
    }

    /// Silence is longer than this. An old phone takes its time. Nil where nobody calls it that,
    /// and only who asked before whom is known.
    private let moment: Duration?
    /// One that was not answered may have got lost.
    private let anotherKnock: Duration
    private let mostKnocks: Int
    /// Nobody waits longer than this for a silence to end. After that it is asked about later,
    /// like any other that Photos said nothing about.
    let longest: Duration
    static let longest: Duration = .seconds(300)
    /// Of those who ask within so short a time nobody knows who is first in the line of Photos.
    static let atOnce: Duration = .milliseconds(250)

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// - Parameter mostKnocks: where each of them holds up a thread, a few have to do.
    init(
        moment: Duration? = .seconds(1.5), longest: Duration = LibraryPulse.longest,
        anotherKnock: Duration = .seconds(10), mostKnocks: Int = .max, knock: Knock? = nil
    ) {
        (self.moment, self.longest) = (moment, longest)
        (self.anotherKnock, self.mostKnocks) = (anotherKnock, mostKnocks)
        state.withLock { $0.knock = knock }
    }

    /// Whether Photos has answered nobody for so long, though somebody waits.
    @Sendable static func isSilent(for time: Duration) -> Bool {
        lists.isSilent(for: time) || pictures.isSilent(for: time)
    }

    func isSilent(for time: Duration) -> Bool {
        state.withLock { $0.silence.map { $0 > time } ?? false }
    }

    var isSilent: Bool { isSilent(for: .zero) }

    /// How many were answered that had been asked before this one.
    func signs(for ticket: Int) -> Int { state.withLock { $0.asked[ticket]?.signs ?? 0 } }

    /// - Parameter isFar: whether it has to come out of iCloud.
    /// - Returns: what to hand back at the end (`ends`).
    func asks(isFar: Bool = false) -> Int {
        let (ticket, isFirst) = state.withLock { state in
            state.tickets += 1
            state.asked[state.tickets] = Question(at: .now, isFar: isFar)
            defer { state.isWatched = true }
            return (state.tickets, !state.isWatched)
        }
        if isFirst { watch() }
        return ticket
    }

    /// Something came.
    ///
    /// - Parameter ticket: whose answer it is. Nil is a sign of life that answers nobody.
    func hears(_ ticket: Int? = nil) {
        state.withLock { state in
            (state.heard, state.silence) = (.now, nil)
            guard let ticket else { return }
            let at = state.asked[ticket]?.at
            for (other, question) in state.asked where other > ticket
                || other < ticket && at.map({ $0 - question.at < Self.atOnce }) == true {
                state.asked[other]?.signs += 1
            }
        }
    }

    /// Answered, or nobody waits for it any more.
    func ends(_ ticket: Int) { state.withLock { _ = $0.asked.removeValue(forKey: ticket) } }

    /// The one that was asked for once more came.
    private func hearsTheKnock() {
        state.withLock { ($0.knocked, $0.knocks) = (nil, 0) }
        hears()
    }

    /// - Parameter knock: asks for what has just been handed out.
    func remember(_ knock: @escaping Knock) { state.withLock { $0.knock = knock } }

    /// As long as somebody waits.
    private func watch() {
        guard let moment else { return }
        Task.detached { [self] in
            while true {
                try? await Task.sleep(for: moment / 3)
                let (goesOn, knock) = look(at: .now)
                guard goesOn else { return }
                knock?({ [self] in hearsTheKnock() })
            }
        }
    }

    func look(at now: ContinuousClock.Instant) -> (goesOn: Bool, knock: Knock?) {
        state.withLock { state in
            guard let moment, let since = state.waiting else {
                (state.isWatched, state.silence) = (false, nil)
                return (false, nil)
            }
            if let silence = state.silence {
                state.silence = silence + moment / 3
            } else if now - since > moment, state.knock == nil || state.knocked != nil {
                state.silence = moment
            }
            guard now - since > moment / 2, let knock = state.knock, state.knocks < mostKnocks,
                  state.knocked.map({ now - $0 > anotherKnock }) ?? true
            else { return (true, nil) }
            state.knocks += 1
            state.knocked = now
            return (true, knock)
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
        /// And not one to anybody else who waited.
        var wasSilent = false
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
        var patience: Task<Void, Never>?
        var others: [Task<Void, Never>]
    }

    /// - Parameter patience: how long the next answer may take. Nil is for ever, or until
    ///   the one who asks is called off.
    /// - Parameter atMost: how long the last one may take. As long as `patience` when
    ///   nobody says.
    /// - Parameter isBetter: whether the first of two answers is worth more.
    /// - Parameter isEnough: with such a one in hand, nobody waits longer than
    ///   `moment` for a better.
    /// - Parameter kind: no time passes while Photos answers nobody about these, and it begins
    ///   again when somebody is answered who asked before. Nil is for what one can do without.
    /// - Parameter isFar: whether it has to come out of iCloud. Then `atMost` is all the time
    ///   there is, whoever is answered meanwhile.
    /// - Parameter question: asks, and returns how to take the question back.
    static func ask(
        patience: Duration?,
        atMost: Duration? = nil,
        moment: Duration = .milliseconds(500),
        isBetter: @escaping @Sendable (Value, Value) -> Bool = { _, _ in true },
        isEnough: @escaping @Sendable (Value) -> Bool = { _ in false },
        of kind: LibraryPulse? = .pictures, isFar: Bool = false,
        _ question: (@escaping @Sendable (Answer) -> Void) -> @Sendable () -> Void
    ) async -> Outcome {
        let request = LibraryRequest(isBetter: isBetter)
        let ticket = kind?.asks(isFar: isFar) ?? 0
        defer { kind?.ends(ticket) }
        @Sendable func stop(after limit: Duration, isAll: Bool = false) -> Task<Void, Never> {
            request.stop(
                after: limit, since: { isAll ? 0 : kind?.signs(for: ticket) ?? 0 },
                unless: { kind?.isSilent == true }, atMost: kind?.longest ?? LibraryPulse.longest
            )
        }
        let clocks = OSAllocatedUnfairLock(initialState: Clocks(
            patience: patience.map { stop(after: $0) },
            others: (atMost ?? patience).map { [stop(after: $0, isAll: isFar)] } ?? []
        ))
        defer {
            clocks.withLock {
                $0.patience?.cancel()
                $0.others.forEach { $0.cancel() }
            }
        }
        var outcome = await withTaskCancellationHandler {
            await withCheckedContinuation { waiting in
                guard request.begin(waiting) else { return }
                request.canBeTakenBack(by: question { answer in
                    // That there is nothing of this one shows nothing for the others, and that
                    // it is on its way only that somebody is there.
                    if answer.value != nil { kind?.hears(ticket) } else if !answer.isLast { kind?.hears() }
                    request.hear(answer)
                    guard !answer.isLast, let patience else { return }
                    clocks.withLock { clocks in
                        clocks.patience?.cancel()
                        clocks.patience = stop(after: patience)
                        if let value = answer.value, isEnough(value) {
                            clocks.others.append(request.stop(after: moment))
                        }
                    }
                })
            }
        } onCancel: {
            request.stop(gaveUp: false)
        }
        // The question is still out, so a silence has not ended with it.
        outcome.wasSilent = outcome.gaveUp && kind?.isSilent == true
        return outcome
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

    private func stop(
        after limit: Duration, since sign: @escaping @Sendable () -> Int = { 0 },
        unless stands: @escaping @Sendable () -> Bool = { false },
        atMost longest: Duration = LibraryPulse.longest
    ) -> Task<Void, Never> {
        Task {
            guard (try? await RunningTime.pass(
                limit, since: sign, unless: stands, atMost: longest
            )) != nil else { return }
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

/// Questions that hold up the thread that asks until Photos answers.
///
/// While iOS puts a large import in order that can take minutes. On the threads that all
/// tasks of the app share, a few of them would stop every task, and with them the clock of
/// every other question. So they stand in a line of their own.
final class LibraryLine: Sendable {
    /// So many are asked at a time. An answer that got lost holds up nobody else.
    static let lanes = 3

    private struct Front {
        var asked = 0
        /// Somebody has waited for as long as they would, and every lane is taken.
        var stands = false
    }

    private let queue = OperationQueue()
    private let front = OSAllocatedUnfairLock(initialState: Front())
    private let turns = LibraryPulse(moment: nil)

    init(_ name: String) {
        queue.name = name
        queue.maxConcurrentOperationCount = Self.lanes
    }

    /// However long it takes.
    ///
    /// - Returns: nil only when it was called off.
    func ask<Value: Sendable>(_ question: @escaping @Sendable () -> Value) async -> Value? {
        await hear(patience: nil, of: .lists, question).value
    }

    /// What one can do without, or find out in another way. Nobody waits for it longer than
    /// `patience` once the one before was answered, nor behind those who have stood there for
    /// as long.
    func ask<Value: Sendable>(
        patience: Duration, _ question: @escaping @Sendable () -> Value
    ) async -> LibraryRequest<Value>.Outcome {
        if front.withLock({ $0.stands }) { return .init(value: nil, gaveUp: true) }
        return await hear(patience: patience, of: turns, question)
    }

    private func hear<Value: Sendable>(
        patience: Duration?, of kind: LibraryPulse, _ question: @escaping @Sendable () -> Value
    ) async -> LibraryRequest<Value>.Outcome {
        let heard = await LibraryRequest<Value>.ask(patience: patience, of: kind) { hear in
            let asking = BlockOperation { [front] in
                front.withLock { $0.asked += 1 }
                let answer = question()
                front.withLock {
                    $0.asked -= 1
                    $0.stands = false
                }
                hear(.init(value: answer, isLast: true))
            }
            queue.addOperation(asking)
            // One that nobody has asked yet is never asked then.
            return { asking.cancel() }
        }
        if heard.gaveUp { front.withLock { $0.stands = $0.asked == Self.lanes } }
        return heard
    }

    /// One that is waited for however long it takes, such as a list of the whole library, but
    /// on none of the threads that the tasks of the app share. It cannot be called off.
    static func list<Value: Sendable>(
        _ priority: DispatchQoS.QoSClass = .userInitiated,
        _ question: @escaping @Sendable () -> Value
    ) async -> Value {
        let ticket = LibraryPulse.lists.asks()
        defer { LibraryPulse.lists.ends(ticket) }
        return await withCheckedContinuation { answer in
            DispatchQueue.global(qos: priority).async {
                let found = question()
                LibraryPulse.lists.hears(ticket)
                answer.resume(returning: found)
            }
        }
    }
}
