import CoreGraphics
import Foundation
import os
import ReplayCore
import Testing
@testable import Replay

/// What is done with everything PhotoKit may answer, and in which ways it is asked.
@Suite("Asking for a photograph")
struct PictureLadderTests {
    private typealias Request = LibraryRequest<CGImage>

    private func picture(_ longer: Int, _ shorter: Int? = nil) -> CGImage {
        CGContext(
            data: nil, width: longer, height: shorter ?? longer * 3 / 4,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        )!.makeImage()!
    }

    /// Plays these answers to whoever asks, each so many milliseconds after the last.
    private func library(
        _ answers: [(after: Int, Request.Answer)],
        takenBack: OSAllocatedUnfairLock<Int> = .init(initialState: 0)
    ) -> @Sendable (@escaping @Sendable (Request.Answer) -> Void) -> @Sendable () -> Void {
        { hear in
            Task {
                for (pause, answer) in answers {
                    try? await Task.sleep(for: .milliseconds(pause))
                    hear(answer)
                }
            }
            return { takenBack.withLock { $0 += 1 } }
        }
    }

    // MARK: One question

    @Test func thePictureInALaterAnswerIsNotLost() async {
        let heard = await Request.largest(patience: .seconds(5), of: 4_000, library([
            (5, .init(value: picture(120), isLast: false)),
            (30, .init(value: picture(342), isLast: true)),
        ]))
        #expect(heard.value?.width == 342)
        #expect(!heard.gaveUp)
    }

    @Test func aPictureSurvivesTheErrorThatFollowsIt() async {
        let heard = await Request.largest(patience: .seconds(5), of: 4_000, library([
            (5, .init(value: picture(342), isLast: false)),
            (30, .init(value: nil, isLast: true)),
        ]))
        #expect(heard.value?.width == 342)
        #expect(!heard.gaveUp)
    }

    @Test func theLargestOfAllIsKept() async {
        let heard = await Request.largest(patience: .seconds(5), of: 4_000, library([
            (0, .init(value: picture(90), isLast: false)),
            (5, .init(value: picture(300), isLast: false)),
            (5, .init(value: picture(160), isLast: true)),
        ]))
        #expect(heard.value?.width == 300)
    }

    @Test func nobodyWaitsForAnAnswerThatNeverComes() async {
        let takenBack = OSAllocatedUnfairLock(initialState: 0)
        let began = ContinuousClock.now
        let heard = await Request.largest(
            patience: .milliseconds(80), of: 4_000, library([], takenBack: takenBack)
        )
        #expect(heard.value == nil)
        #expect(heard.gaveUp)
        #expect(ContinuousClock.now - began < .seconds(3))
        #expect(takenBack.withLock { $0 } == 1)
    }

    /// A large one can take longer to come down than anybody waits for a word.
    @Test func whatIsOnItsWayIsWaitedFor() async {
        let slow = Array(repeating: (100, Request.Answer.isOnItsWay), count: 8)
        let heard = await Request.largest(
            patience: .milliseconds(400), atMost: .seconds(20), of: 4_000,
            library(slow + [(100, .init(value: picture(1_024), isLast: true))])
        )
        #expect(heard.value?.width == 1_024)

        let never = Array(repeating: (20, Request.Answer.isOnItsWay), count: 400)
        let began = ContinuousClock.now
        let tried = await Request.largest(
            patience: .seconds(5), atMost: .milliseconds(200), of: 4_000, library(never)
        )
        #expect(tried.gaveUp)
        #expect(ContinuousClock.now - began < .seconds(4))
    }

    /// A small one came and then nothing. It is worth what it is worth.
    @Test func whatCameBeforeTheSilenceIsHandedOver() async {
        let heard = await Request.largest(patience: .milliseconds(120), of: 4_000, library([
            (5, .init(value: picture(200), isLast: false)),
        ]))
        #expect(heard.value?.width == 200)
        #expect(heard.gaveUp)
    }

    /// Good enough to be judged, so a better one gets a moment and not all the time
    /// there is.
    @Test func aBetterOneIsWaitedForOnlyAMoment() async {
        let began = ContinuousClock.now
        let heard = await Request.largest(patience: .seconds(30), of: 4_000, library([
            (5, .init(value: picture(342), isLast: false)),
        ]))
        #expect(heard.value?.width == 342)
        #expect(ContinuousClock.now - began < .seconds(10))
    }

    /// PhotoKit may call twice with its last word, or long after nobody listens.
    @Test func whatComesAfterTheEndChangesNothing() async throws {
        let heard = await Request.largest(patience: .seconds(5), of: 4_000, library([
            (5, .init(value: picture(342), isLast: true)),
            (5, .init(value: picture(512), isLast: true)),
            (5, .init(value: nil, isLast: true)),
        ]))
        #expect(heard.value?.width == 342)
        try await Task.sleep(for: .milliseconds(60))
    }

    /// It can also have the picture ready and answer before the question is out.
    @Test func anAnswerMayComeAtOnce() async {
        let whole = picture(512)
        let heard = await Request.largest(patience: .seconds(5), of: 4_000) { hear in
            hear(.init(value: whole, isLast: true))
            return {}
        }
        #expect(heard.value?.width == 512)
    }

    @Test func aQuestionThatIsCalledOffIsTakenBack() async throws {
        let takenBack = OSAllocatedUnfairLock(initialState: 0)
        let question = library([], takenBack: takenBack)
        let asking = Task {
            await Request.ask(patience: .seconds(60), question)
        }
        try await Task.sleep(for: .milliseconds(50))
        asking.cancel()
        let heard = await asking.value
        #expect(heard.value == nil)
        #expect(!heard.gaveUp)
        #expect(takenBack.withLock { $0 } == 1)

        // And one that was called off before it began is never asked.
        let early = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await Request.ask(patience: .seconds(60), question)
        }
        #expect(await early.value.value == nil)
    }

    // MARK: Questions that hold up the thread

    /// So many of them at once, and nobody answers, that they would stand on every thread the
    /// tasks of the app share.
    @Test func whoeverIsNotAnsweredHoldsUpNobodyElse() async {
        let library = DispatchSemaphore(value: 0), asked = OSAllocatedUnfairLock(initialState: 0)
        let line = LibraryLine("a library that is busy")
        // It answers in the end, whatever comes of this, or the threads would stand there for good.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { for _ in 0..<40 { library.signal() } }
        let began = ContinuousClock.now
        let heard = await withTaskGroup(of: Int?.self) { group in
            for _ in 0..<40 {
                group.addTask {
                    await line.ask(patience: .milliseconds(300)) {
                        asked.withLock { $0 += 1 }
                        library.wait()
                        return 7
                    }.value
                }
            }
            return await group.reduce(into: 0) { $0 += $1 == nil ? 0 : 1 }
        }
        #expect(heard == 0)
        #expect(ContinuousClock.now - began < .seconds(3))
        // Whoever comes now does not wait behind the one that stands there.
        let since = ContinuousClock.now
        #expect(await line.ask(patience: .milliseconds(290)) { 7 }.gaveUp)
        #expect(ContinuousClock.now - since < .milliseconds(250))
        // It is there again. Those for whom nobody waits any more are not asked.
        for _ in 0..<LibraryLine.lanes { library.signal() }
        #expect(await line.ask { 8 } == 8)
        #expect(await line.ask(patience: .seconds(10)) { 9 }.value == 9)
        #expect(asked.withLock { $0 } == LibraryLine.lanes)
    }

    /// Photos never says anything about one of them. The others are answered, and nobody is told
    /// that it stands.
    @Test func anAnswerThatGotLostHoldsUpNobody() async {
        let never = DispatchSemaphore(value: 0), line = LibraryLine("a library that forgot one")
        defer { never.signal() }
        #expect(await line.ask(patience: .milliseconds(200)) { never.wait() }.gaveUp)
        for n in 0..<20 {
            #expect(await line.ask { n } == n)
            #expect(await line.ask(patience: .milliseconds(200)) { n }.value == n)
        }
    }

    /// And that those behind it are answered by the other lanes does not keep it waiting.
    @Test(.timeLimit(.minutes(1))) func whoWasPassedOverInALineIsGivenUp() async {
        let never = DispatchSemaphore(value: 0), line = LibraryLine("a library that goes on")
        defer { never.signal() }
        let began = ContinuousClock.now
        async let lost = line.ask(patience: .milliseconds(500)) { never.wait() }
        try? await Task.sleep(for: .milliseconds(50))
        let others = Task {
            while !Task.isCancelled {
                _ = await line.ask(patience: .seconds(5)) { Thread.sleep(forTimeInterval: 0.1) }
            }
        }
        #expect(await lost.gaveUp && ContinuousClock.now - began < .seconds(2))
        others.cancel()
    }

    /// Each answer takes a while, and there are many in front. That is no silence.
    @Test func whoStandsFarBehindInALineThatMovesIsAnswered() async {
        let line = LibraryLine("a library that is slow")
        let heard = await withTaskGroup(of: Int?.self) { group in
            for _ in 0..<24 {
                group.addTask {
                    await line.ask(patience: .milliseconds(600)) {
                        Thread.sleep(forTimeInterval: 0.2)
                        return 1
                    }.value
                }
            }
            return await group.reduce(0) { $0 + ($1 ?? 0) }
        }
        #expect(heard == 24)
    }

    /// Nothing is known of a photograph without its handle, so nobody says that it is not there
    /// because Photos took long. Who does not want it any more is let go of at once.
    @Test func whatNothingCanBeDoneWithoutIsWaitedFor() async {
        let library = DispatchSemaphore(value: 0), line = LibraryLine("a library that is busy")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            for _ in 0..<LibraryLine.lanes { library.signal() }
        }
        let inFront = (0..<LibraryLine.lanes).map { _ in
            Task { await line.ask { library.wait(); return 1 } }
        }
        try? await Task.sleep(for: .milliseconds(100))
        // Somebody who can do without has found that it stands.
        #expect(await line.ask(patience: .milliseconds(200)) { 2 }.gaveUp)
        async let second = line.ask { 3 }
        let calledOff = Task { await line.ask { 4 } }
        calledOff.cancel()
        let since = ContinuousClock.now
        #expect(await calledOff.value == nil)
        #expect(ContinuousClock.now - since < .milliseconds(500))
        #expect(await second == 3)
        for one in inFront { #expect(await one.value == 1) }
    }

    // MARK: Photos answers nobody

    /// A library that answers at once, or keeps everybody waiting until it goes on.
    private final class Library: Sendable {
        private let state = OSAllocatedUnfairLock(
            initialState: (stands: false, waiting: [@Sendable () -> Void]())
        )
        @Sendable func ask(_ answer: @escaping @Sendable () -> Void) {
            let isAnswered = state.withLock { state in
                if state.stands { state.waiting.append(answer) }
                return !state.stands
            }
            if isAnswered { answer() }
        }
        func stand() { state.withLock { $0.stands = true } }
        func goOn() {
            let waiting = state.withLock { state in
                defer { state = (false, []) }
                return state.waiting
            }
            waiting.forEach { $0() }
        }
    }

    /// - Parameter takes: what it costs the library before it stands or answers.
    private func picture(
        of library: Library?, pulse: LibraryPulse, patience: Duration, takes: Double = 0
    ) async -> (heard: LibraryRequest<Int>.Outcome, took: Duration) {
        let start = ContinuousClock.now
        let heard = await LibraryRequest<Int>.ask(patience: patience, of: pulse) { hear in
            DispatchQueue.global().asyncAfter(deadline: .now() + takes) {
                library?.ask { hear(.init(value: 7, isLast: true)) }
            }
            return {}
        }
        return (heard, ContinuousClock.now - start)
    }

    /// Not even what it answered before is answered. Nobody is given up, and it does not matter
    /// whether others were answered a moment ago.
    @Test(arguments: [0, 0.2])
    func whileNobodyIsAnsweredNobodyIsGivenUp(takes: Double) async {
        let library = Library()
        let pulse = LibraryPulse(moment: .milliseconds(200), knock: library.ask)
        if takes == 0 { library.stand() }
        async let heard = picture(of: library, pulse: pulse, patience: .milliseconds(600), takes: takes)
        try? await Task.sleep(for: .milliseconds(100))
        pulse.hears()
        library.stand()
        try? await Task.sleep(for: .seconds(1.6))
        #expect(pulse.isSilent(for: .milliseconds(500)))
        library.goOn()
        #expect(await heard.heard.value == 7)
        #expect(!pulse.isSilent)
    }

    /// Others would be answered. Only this one is not, and so it is given up, also when its
    /// answer got lost and nobody else asks.
    @Test(.timeLimit(.minutes(1))) func oneThatStaysSilentAloneIsGivenUp() async {
        let pulse = LibraryPulse(moment: .milliseconds(200), knock: Library().ask)
        let (heard, took) = await picture(of: nil, pulse: pulse, patience: .milliseconds(900))
        #expect(heard.gaveUp && heard.value == nil)
        #expect(took < .seconds(2.5))
        let lost = pulse.asks()
        defer { pulse.ends(lost) }
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(100))
            #expect(!pulse.isSilent(for: .milliseconds(600)), "nobody is silent, one answer is lost")
        }
    }

    /// The silence does not end, or nothing has ever come and nobody knows what Photos would
    /// answer. Each waits a good while, and then it is the next one's turn to.
    @Test(.timeLimit(.minutes(1))) func nobodyWaitsForEverForASilenceToEnd() async {
        let library = Library()
        library.stand()
        for knock in [nil, library.ask] as [LibraryPulse.Knock?] {
            let pulse = LibraryPulse(moment: .milliseconds(200), longest: .seconds(1), knock: knock)
            for _ in 0..<2 {
                let (heard, took) = await picture(
                    of: library, pulse: pulse, patience: .milliseconds(300)
                )
                #expect(heard.gaveUp && took > .seconds(1) && took < .seconds(3))
            }
        }
    }

    /// A busy phone answers all of them, one after the other. Whoever asked behind seven others
    /// waits for its turn, and it is not given more to do than it has.
    @Test(.timeLimit(.minutes(1))) func whoAskedBehindOthersIsAnsweredLate() async {
        let line = DispatchQueue(label: "a library that is slow")
        let knocks = OSAllocatedUnfairLock(initialState: 0)
        let pulse = LibraryPulse(moment: .milliseconds(200)) { isAnswered in
            line.async {
                Thread.sleep(forTimeInterval: 0.3)
                knocks.withLock { $0 += 1 }
                isAnswered()
            }
        }
        let heard = await withTaskGroup(of: Int.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    await LibraryRequest<Int>.ask(patience: .milliseconds(700), of: pulse) { hear in
                        line.async {
                            Thread.sleep(forTimeInterval: 0.3)
                            hear(.init(value: 1, isLast: true))
                        }
                        return {}
                    }.value ?? 0
                }
            }
            return await group.reduce(0, +)
        }
        #expect(heard == 8)
        line.sync {}
        #expect(knocks.withLock { $0 } <= 1)
    }

    /// They all ask at the same moment, and the first of them may be the last in the line. So the
    /// answer to any of them says to all that their turn comes. One who asks later is no sign.
    @Test func whoAsksAtTheSameMomentStandsInTheSameLine() async {
        let pulse = LibraryPulse(moment: .milliseconds(200))
        let together = (0..<3).map { _ in pulse.asks() }
        defer { together.forEach(pulse.ends) }
        func signs() -> [Int] { together.map(pulse.signs(for:)) }
        pulse.hears(together[2])
        #expect(signs() == [1, 1, 0])
        try? await Task.sleep(for: LibraryPulse.atOnce + .milliseconds(50))
        let later = pulse.asks()
        defer { pulse.ends(later) }
        pulse.hears(later)
        #expect(signs() == [1, 1, 0])
        pulse.hears(together[0])
        #expect(signs() == [1, 2, 1] && pulse.signs(for: later) == 1)
        // Somebody who did not wait for it any more is answered after all.
        pulse.ends(together[0])
        pulse.hears(together[0])
        #expect(signs() == [0, 3, 2])
    }

    /// What is in iCloud has so much time and no more, though others are answered all the while.
    @Test(.timeLimit(.minutes(1))) func whatIsInICloudHasOneTimeForAll() async {
        let pulse = LibraryPulse(moment: .milliseconds(200), knock: Library().ask)
        // They all asked before.
        let others = (0..<12).map { n in
            Task { _ = await picture(of: Library(), pulse: pulse, patience: .seconds(9), takes: 0.3 * Double(n)) }
        }
        try? await Task.sleep(for: .milliseconds(50))
        let began = ContinuousClock.now
        let heard = await LibraryRequest<Int>.ask(
            patience: .milliseconds(600), atMost: .seconds(1), of: pulse, isFar: true
        ) { _ in {} }
        #expect(heard.gaveUp && ContinuousClock.now - began < .seconds(2))
        for other in others { await other.value }
    }

    /// The answer to one got lost, and those who asked after it are answered. That does not keep
    /// it waiting.
    @Test(.timeLimit(.minutes(1))) func whoWasPassedOverIsGivenUp() async {
        let pulse = LibraryPulse(moment: .milliseconds(200), knock: Library().ask)
        async let lost = picture(of: nil, pulse: pulse, patience: .milliseconds(600))
        try? await Task.sleep(for: .milliseconds(50))
        let others = Task {
            while !Task.isCancelled {
                _ = await picture(of: Library(), pulse: pulse, patience: .seconds(5), takes: 0.1)
            }
        }
        let (heard, took) = await lost
        others.cancel()
        #expect(heard.gaveUp && took < .seconds(2))
    }

    /// Photos takes long over everything, so it is silent again and again. One that it never
    /// answers is given up all the same.
    @Test(.timeLimit(.minutes(1))) func aSlowLibraryKeepsNobodyWaitingForEver() async {
        let pulse = LibraryPulse(moment: .milliseconds(200), longest: .seconds(20)) { isAnswered in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { isAnswered() }
        }
        let (heard, took) = await picture(of: nil, pulse: pulse, patience: .milliseconds(500))
        #expect(heard.gaveUp && took > .seconds(1) && took < .seconds(9))
    }

    /// Somebody leaves the app while nobody is answered. iOS stops it, and the time in between
    /// is no silence.
    @Test func whileTheAppIsStoppedNobodyIsSilent() async {
        let pulse = LibraryPulse(moment: .milliseconds(200)) { _ in }
        let waiting = pulse.asks()
        defer { pulse.ends(waiting) }
        for _ in 0..<100 where !pulse.isSilent { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(pulse.isSilent)
        _ = pulse.look(at: .now + .seconds(400))
        #expect(pulse.isSilent && !pulse.isSilent(for: .seconds(10)))
    }

    /// Nothing lies on this phone, and iCloud says nothing. That is no news of Photos. Once
    /// something has come, that is asked for again and tells them apart.
    @Test func thatICloudIsSilentSaysNothingAboutPhotos() async {
        for library in [nil, Library()] {
            let pulse = LibraryPulse(moment: .milliseconds(200), knock: library?.ask)
            let start = ContinuousClock.now
            let heard = await LibraryRequest<Int>.ask(
                patience: .milliseconds(900), of: pulse, isFar: true
            ) { _ in {} }
            #expect(heard.gaveUp && ContinuousClock.now - start < .seconds(2.5))
        }
        let library = Library()
        library.stand()
        let pulse = LibraryPulse(moment: .milliseconds(200), knock: library.ask)
        async let heard = LibraryRequest<Int>.ask(
            patience: .milliseconds(600), of: pulse, isFar: true
        ) { hear in
            library.ask { hear(.init(value: 7, isLast: true)) }
            return {}
        }
        try? await Task.sleep(for: .seconds(1.6))
        library.goOn()
        #expect(await heard.value == 7)
    }

    /// That it has nothing of these is an answer, and it comes at once.
    @Test func aLibraryWithNothingToShowIsNotSilent() async {
        let pulse = LibraryPulse(moment: .milliseconds(200))
        for _ in 0..<25 {
            let heard = await LibraryRequest<Int>.ask(patience: .seconds(3), of: pulse) { hear in
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.04) {
                    hear(.init(value: nil, isLast: true))
                }
                return {}
            }
            #expect(!heard.gaveUp && !pulse.isSilent)
        }
    }

    /// A knock that was not answered may have got lost, so there is another. Where each of them
    /// holds up a thread, a few are enough for the longest silence.
    @Test(.timeLimit(.minutes(1)), arguments: [3, .max])
    func nobodyIsSatisfiedWithOneKnock(most: Int) async {
        let knocks = OSAllocatedUnfairLock(initialState: 0)
        let pulse = LibraryPulse(
            moment: .milliseconds(60), longest: .seconds(1), anotherKnock: .milliseconds(50),
            mostKnocks: most
        ) { _ in knocks.withLock { $0 += 1 } }
        let heard = await LibraryRequest<Int>.ask(patience: .milliseconds(100), of: pulse) { _ in {} }
        #expect(heard.gaveUp)
        #expect(most == 3 ? knocks.withLock { $0 } == 3 : knocks.withLock { $0 } > 3)
    }

    /// Whoever was given up while Photos answered nobody has not been asked in vain, and it is
    /// said with the answer whether it was like that.
    @Test(.timeLimit(.minutes(1))) func aSilenceSaysNothingAboutAPhotograph() async {
        let library = Library()
        library.stand()
        for (knock, isSilence) in [(library.ask, true), (Library().ask, false)] {
            let pulse = LibraryPulse(moment: .milliseconds(200), longest: .seconds(1), knock: knock)
            let (heard, _) = await picture(of: nil, pulse: pulse, patience: .milliseconds(300))
            #expect(heard.gaveUp && heard.wasSilent == isSilence)
        }
        let files = UnopenedFiles()
        files.note("a", isUnheard: true, wasSilent: true)
        files.note("b", nil, isUnheard: true, wasSilent: true)
        #expect(files.isUnheard("a") && files.isPartUnheard("a") && !files.isFileUnheard("a"))
        #expect(files.isFileUnheard("b") && !files.isPartUnheard("b") && !files.isUnheard("b"))
        #expect(!files.wasAskedInVain("a") && !files.wasAskedInVain("b"))
        // Photos is back, and has nothing small of the first. The large one was not asked for again.
        files.note("a", .small, isUnheard: false)
        #expect(!files.wasAskedInVain("a"))
        files.note("a", .small, isUnheard: true)
        #expect(!files.wasAskedInVain("a"))
        files.note("a", isUnheard: true)
        files.note("b", nil, isUnheard: true)
        #expect(files.wasAskedInVain("a") && files.wasAskedInVain("b"))
        files.note("a", isUnheard: false)
        files.note("a", .small, isUnheard: false)
        files.note("b", nil, isUnheard: false)
        #expect(!files.wasAskedInVain("a") && !files.wasAskedInVain("b") && !files.isPartUnheard("a"))
    }

    /// Three in a row nobody answered, and a minute later Photos is there again.
    @Test func aWayThatWasSilentIsTriedAgainAfterAWhile() {
        let ways = PictureWays()
        for _ in 0..<PictureWays.silences {
            #expect(ways.isWorthAsking(.small))
            ways.note(.small, picture: nil, isEnough: false, wasSilent: true)
        }
        #expect(!ways.isWorthAsking(.small))
        #expect(!ways.isWorthAsking(.small, at: .now + .seconds(30)))
        #expect(ways.isWorthAsking(.small, at: .now + .seconds(61)))
    }

    // MARK: How small it may be

    @Test func aPreviewIsJudgedDownToThreeHundredAndTwentyPixels() {
        #expect(JudgedPicture.isEnough(picture(512), of: 4_032))
        #expect(JudgedPicture.isEnough(picture(342), of: 4_032))
        #expect(JudgedPicture.isEnough(picture(320), of: 4_032))
        #expect(!JudgedPicture.isEnough(picture(256), of: 4_032))
        #expect(!JudgedPicture.isEnough(picture(120), of: 4_032))
        // One that never was any larger is no preview.
        #expect(JudgedPicture.isEnough(picture(200), of: 200))
        #expect(!JudgedPicture.isEnough(picture(120), of: 200))
        // Nobody knows how large it is.
        #expect(!JudgedPicture.isEnough(picture(120), of: 0))
    }

    // MARK: One way after the other

    /// Climbs the ladder over a phone that answers each way with a picture this large.
    private func climb(
        _ phone: [PictureWay: Int], network: Bool = false, silent: Set<PictureWay> = [],
        ways: PictureWays = PictureWays()
    ) async -> (picture: CGImage?, asked: [PictureWay]) {
        var asked: [PictureWay] = []
        let found = await PictureLadder(own: 4_032, ways: ways).climb(mayUseNetwork: network) { way in
            asked.append(way)
            return .init(value: phone[way].map { picture($0) }, gaveUp: silent.contains(way))
        }
        return (found?.picture, asked)
    }

    @Test func theOriginalOnThePhoneComesFirst() async {
        let result = await climb([.local: 512, .preview: 342, .network: 512], network: true)
        #expect(result.picture?.width == 512)
        #expect(result.asked == [.local])
    }

    /// What the phone keeps besides the photograph is a copy, however large it is.
    @Test func whateverIsNotTheOriginalIsACopy() async {
        for way in PictureWay.allCases {
            let found = await PictureLadder(own: 4_032, ways: PictureWays())
                .climb(mayUseNetwork: true) {
                    .init(value: $0 == way ? picture(512) : nil, gaveUp: false)
                }
            #expect(found?.way == way)
            #expect(found?.isCopy == (way != .local))
        }
    }

    @Test func everyWayIsTriedBeforeTheNetwork() async {
        let all = await climb([.network: 512], network: true)
        #expect(all.picture?.width == 512)
        #expect(all.asked == PictureWay.allCases)
        #expect(all.asked.last == .network)

        let offline = await climb([.network: 512])
        #expect(offline.picture == nil)
        #expect(!offline.asked.contains(.network))
    }

    /// The copy every phone keeps comes next: it is what a photograph in iCloud is
    /// judged by.
    @Test func theCopyOnThePhoneSavesTheDownload() async {
        #expect(await climb([.small: 480, .preview: 480]).asked == [.local, .small])
        for way in [PictureWay.preview, .thumb, .small, .grid] {
            let result = await climb([way: 342, .network: 512], network: true)
            #expect(result.picture?.width == 342)
            #expect(result.asked.last == way)
        }
    }

    @Test func oneThatIsTooSmallWaitsForARealOne() async {
        let phone: [PictureWay: Int] = [.preview: 160, .small: 256, .grid: 120, .network: 512]
        #expect(await climb(phone).picture == nil)
        #expect(await climb(phone, network: true).picture?.width == 512)
    }

    /// A library of fifty thousand is not asked five times over because iOS hands
    /// nothing out that way.
    @Test func aWayThatBringsNothingIsLeftOut() async {
        let ways = PictureWays()
        for _ in 0..<PictureWays.fruitless { _ = await climb([.small: 342], ways: ways) }
        let later = await climb([.small: 342], ways: ways)
        #expect(later.picture?.width == 342)
        #expect(later.asked == [.local, .small], "and the one that brings them stays")
    }

    @Test func aWayThatNeverAnswersIsLeftOutSoon() async {
        let ways = PictureWays()
        for _ in 0..<PictureWays.silences {
            _ = await climb([:], silent: [.preview], ways: ways)
        }
        let later = await climb([:], ways: ways)
        #expect(later.asked == [.local, .small, .thumb, .grid])
    }

    /// Three that are broken in a row are no reason to pass over the next thousand.
    @Test func aWayThatHasBroughtSomethingIsAlwaysAsked() async {
        let ways = PictureWays()
        _ = await climb([.small: 480], ways: ways)
        for _ in 0..<PictureWays.fruitless { _ = await climb([:], silent: [.small], ways: ways) }
        #expect(await climb([.small: 480], ways: ways).picture?.width == 480)
    }

    @Test func theTraceSaysWhichWayBroughtThem() async throws {
        let ways = PictureWays()
        #expect(ways.newLine() == nil)
        for side in [342, 342, 480] { _ = await climb([.preview: side], ways: ways) }
        _ = await climb([.local: 512], ways: ways)
        _ = await climb([.grid: 120], ways: ways)
        let line = try #require(ways.newLine())
        #expect(line["local"] == 1 && line["local.asked"] == 5 && line["local.px"] == 512)
        #expect(line["preview"] == 3 && line["preview.px"] == 342)
        #expect(line["grid"] == 0 && line["grid.tooSmall"] == 1 && line["grid.tooSmall.px"] == 120)
        #expect(line["without"] == 1)
        #expect(ways.newLine() == nil, "once, until there is news")
    }

    // MARK: What it is good for

    /// A clip whose film is in iCloud is judged by its poster, and the rest of it is
    /// looked at before anybody sees it.
    @Test func aPosterIsOneMomentOfItsClip() async throws {
        let poster = try #require(VisionAdapter.blankPicture())
        let seen = try await VisionAdapter().scorePoster(assetID: "clip", image: poster)
        #expect(seen.signals.isGlance == true)
        #expect(seen.signals.videoFrames.isEmpty)
    }

    /// An earlier version left them waiting for Wi-Fi without having asked in every way
    /// there is now.
    @MainActor
    @Test func whatWasLeftWaitingIsAskedForOnceMore() throws {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        defer { model.pendingSaveTask?.cancel() }
        var state = PersistedReplayState()
        state.checkpoint.lastCompletedAt = .now
        state.checkpoint.scoredAssetIDs = ["seen", "waits", "broken"]
        state.signals["seen"] = VisionSignals(
            assetID: "seen", aestheticScore: 0.5, featureVector: [1]
        )
        state.ioFailureReasons = [
            "waits": AppModel.deferredFetchReason, "broken": AppModel.failedLookReason,
        ]
        model.replacePersistedStateForTesting(state)
        #expect(model.knowsANewWayToAsk)
        #expect(model.askAgainOnThePhone() == 1)
        #expect(model.persisted.checkpoint.scoredAssetIDs == ["seen", "broken"])
        #expect(model.deferredAssetCount == 1, "it waits until it has been found")

        // Still not there. It is not asked for again and again.
        model.persisted.checkpoint.scoredAssetIDs.insert("waits")
        #expect(!model.knowsANewWayToAsk)
        #expect(model.askAgainOnThePhone() == 0)
        let kept = try JSONDecoder().decode(
            IndexCheckpoint.self, from: JSONEncoder().encode(model.persisted.checkpoint)
        )
        #expect(kept.waysOfAsking == AppModel.waysOfAsking)
    }
}
