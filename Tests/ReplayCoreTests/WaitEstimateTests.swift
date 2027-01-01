import Testing
@testable import ReplayCore

@Suite("What the wait says")
struct WaitEstimateTests {
    /// Runs `count` photographs at one speed and returns what was said after
    /// each of them.
    private func run(
        _ estimate: inout WaitEstimate, from start: inout Double,
        count: Int, secondsEach: Double, remaining: inout Int
    ) -> [Int?] {
        (0..<count).map { _ in
            start += secondsEach
            remaining -= 1
            estimate.looked(at: start, remaining: Double(remaining))
            return estimate.minutesLeft
        }
    }

    @Test func nothingIsPromisedBeforeEnoughHasBeenTimed() {
        var estimate = WaitEstimate(), clock = 0.0, left = 5_000
        let said = run(&estimate, from: &clock, count: 400, secondsEach: 0.1, remaining: &left)
        #expect(said.prefix(WaitEstimate.photographsNeeded).allSatisfy { $0 == nil })
        #expect(said[WaitEstimate.photographsNeeded] != nil)
    }

    @Test func aSteadyPhoneIsToldTheTruth() {
        var estimate = WaitEstimate(), clock = 0.0, left = 3_000
        let said = run(&estimate, from: &clock, count: 2_999, secondsEach: 0.1, remaining: &left)
        for (index, minutes) in said.enumerated() {
            guard let minutes else { continue }
            let truth = Double(2_999 - index) * 0.1 / 60
            #expect(Double(minutes) >= truth - 0.001)
            #expect(Double(minutes) < truth + 1.01 || minutes == 1)
        }
        #expect(estimate.minutesLeft == 1)
    }

    @Test func aPhoneThatSlowsDownRaisesItOneMinuteAtATime() {
        var estimate = WaitEstimate(), clock = 0.0, left = 6_000
        var said = run(&estimate, from: &clock, count: 600, secondsEach: 0.05, remaining: &left)
        said += run(&estimate, from: &clock, count: 1_500, secondsEach: 0.4, remaining: &left)
        let numbers = said.compactMap { $0 }
        for (before, after) in zip(numbers, numbers.dropFirst()) {
            #expect(after <= before + 1)
        }
        #expect(numbers.max()! > numbers.first!)
    }

    @Test func whatComesAfterTheLastPhotographIsCounted() {
        var estimate = WaitEstimate()
        for step in 0...200 {
            estimate.looked(at: Double(step) * 0.1, remaining: 100, finishing: 55)
        }
        #expect(estimate.minutesLeft == 2)
    }

    @Test func timeSpentAwayIsNotTimeSpentWorking() {
        var estimate = WaitEstimate(), clock = 0.0, left = 1_000
        _ = run(&estimate, from: &clock, count: 300, secondsEach: 0.05, remaining: &left)
        #expect(estimate.minutesLeft == 1)
        estimate.interrupted()
        clock += 3_600
        _ = run(&estimate, from: &clock, count: 50, secondsEach: 0.05, remaining: &left)
        #expect(estimate.minutesLeft == 1)
    }

    /// A library that is all in iCloud: every photograph fails and the next
    /// ones take its place, a chapter at a time, until none are left.
    @Test func replacingWhatIsInICloudIsPartOfTheWait() {
        let library = 12_000, chapter = 1_200, seconds = 0.03
        var estimate = WaitEstimate(), clock = 0.0, looked = 0
        var chapterOnly = WaitEstimate(), underAMinute = 0.0, truthfully = 0.0
        while looked < library {
            clock += seconds
            looked += 1
            let left = Double(library - looked) * seconds
            chapterOnly.looked(
                at: clock, remaining: Double(chapter - looked % chapter)
            )
            estimate.looked(at: clock, remaining: WaitEstimate.leftToLook(
                wanted: chapter - (looked - 1) % chapter - 1, looked: looked,
                failed: looked, untried: library - looked
            ))
            if chapterOnly.minutesLeft == 1 { underAMinute = max(underAMinute, left) }
            if estimate.minutesLeft == 1 { truthfully = max(truthfully, left) }
        }
        #expect(underAMinute > 300, "what counting one chapter would have said")
        #expect(truthfully <= 60)
    }

    @Test func whatIsLeftFollowsWhatCouldBeUsed() {
        func left(_ wanted: Int, _ looked: Int, _ failed: Int, _ untried: Int) -> Double {
            WaitEstimate.leftToLook(
                wanted: wanted, looked: looked, failed: failed, untried: untried
            )
        }
        #expect(left(900, 300, 0, 9_000) == 900)
        #expect(left(900, 300, 150, 9_000) == 1_800)
        #expect(left(900, 300, 150, 1_000) == 1_000, "never more than there is")
        #expect(left(900, 300, 300, 5_000) == 5_000)
        #expect(left(0, 0, 0, 0) == 0)
    }

    @Test func oneLineAtATime() {
        func line(
            _ estimate: WaitEstimate, finishing: Bool = false,
            resumed: Bool = false, warm: Bool = false
        ) -> WaitLine {
            .current(
                isFinishing: finishing, hasJustResumed: resumed,
                isWarm: warm, estimate: estimate
            )
        }
        let unknown = WaitEstimate()
        var long = WaitEstimate(), clock = 0.0, left = 9_000
        _ = run(&long, from: &clock, count: 200, secondsEach: 0.1, remaining: &left)
        #expect(line(unknown) == .reading)
        #expect(line(long) == .minutesLeft(15))
        #expect(line(long).text == "About 15 minutes left. Keep Manstu open.")
        #expect(line(long, warm: true) == .warm)
        #expect(line(long, resumed: true, warm: true) == .resuming)
        #expect(line(long, finishing: true, resumed: true) == .finishing)
        var nearly = WaitEstimate(), then = 0.0, few = 400
        _ = run(&nearly, from: &then, count: 200, secondsEach: 0.1, remaining: &few)
        #expect(WaitLine.current(
            isFinishing: false, hasJustResumed: false, isWarm: true,
            isStandingStill: true, estimate: nearly
        ) == .warm, "nothing is left to count down while it stands still")
        for (hasJustResumed, said) in [(false, WaitLine.photosIsBusy), (true, .finishing)] {
            #expect(WaitLine.current(
                isFinishing: true, hasJustResumed: hasJustResumed, isWarm: false,
                photosIsSilent: true, estimate: nearly
            ) == said, "nothing gets finished either, and right after a break nobody knows yet")
        }
        var short = WaitEstimate()
        left = 400
        _ = run(&short, from: &clock, count: 200, secondsEach: 0.05, remaining: &left)
        #expect(line(short, warm: true) == .reading)
    }
}
