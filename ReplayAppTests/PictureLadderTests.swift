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
