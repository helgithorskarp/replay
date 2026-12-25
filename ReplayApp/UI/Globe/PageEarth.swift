import ReplayCore
import SwiftUI

/// The earth behind a page of words. It tells the truth: dark where nothing has
/// been looked at, and lit wherever the feed has photographs from.
struct PageEarth: View {
    enum Light {
        /// No photograph has been looked at, or none may be.
        case dark
        /// The places of the posts there are, more of them as more arrive.
        case feed
    }

    let light: Light

    var body: some View {
        ZStack {
            Color.black
            switch light {
            case .dark: DarkEarth()
            case .feed: FeedEarthView()
            }
        }
        .accessibilityHidden(true)
    }
}

/// The reader's own part of the world by night, turning slowly.
struct DarkEarth: View {
    @State private var globe = GlobeModel()
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { screen in
            GlobeStage(model: globe, shown: shown, resting: false, still: reduceMotion)
                .standsAsTheEarth(on: screen.size)
        }
        .onAppear {
            guard !shown else { return }
            globe.faceTheReader()
            globe.globeAlpha = 1
            shown = true
        }
    }
}

private struct FeedEarthView: View {
    @Environment(AppModel.self) private var model
    /// The feed's own, so on no other screen.
    @Environment(FeedLook.self) private var look: FeedLook?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Moment: Equatable {
        let posts: Int
        let isInFront: Bool
    }

    var body: some View {
        let earth = model.feedEarth
        let isInFront = look?.isOnTail ?? true
        GeometryReader { screen in
            GlobeStage(
                model: earth.globe, shown: true,
                resting: model.lovedShelf != nil, still: reduceMotion
            )
            .standsAsTheEarth(on: screen.size)
        }
        .task(id: Moment(posts: model.readablePosts.count, isInFront: isInFront)) {
            await earth.know(model.readablePosts, in: model.assetsByStableID)
            if isInFront { await earth.lightUp(atOnce: reduceMotion) }
        }
    }
}

/// The earth of the feed, kept from one page of words to the next, so that it
/// goes on where it was and its lights come on once.
@MainActor
final class FeedEarth {
    let globe = GlobeModel()
    private var known = 0
    private var isLit = false

    /// The years of a life in this many seconds.
    private static let evening = 1.8

    /// Where the photographs in these posts were taken.
    func know(_ posts: [PostSpec], in records: [String: AssetRecord]) async {
        guard posts.count != known || known == 0 else { return }
        let survey = await LibrarySurvey.of(posts, in: records)
        guard !Task.isCancelled else { return }
        let isFirst = known == 0
        known = posts.count
        if isFirst {
            globe.globeAlpha = 1
            globe.starsShown = 0
        }
        globe.show(survey)
        if survey.places.isEmpty { globe.faceTheReader() } else {
            globe.faceTheLights(atOnce: isFirst)
        }
    }

    /// The places come on in the order the reader was there.
    func lightUp(atOnce: Bool) async {
        guard !isLit else { return }
        isLit = true
        let count = Double(globe.starPositions.count)
        let start = ContinuousClock.now
        while !atOnce, !Task.isCancelled {
            let gone = (ContinuousClock.now - start) / .seconds(Self.evening)
            guard gone < 1 else { break }
            // Quick at first, and the last ones one by one.
            globe.starsShown = Int(count * (1 - pow(1 - gone, 2.2)))
            try? await Task.sleep(for: .milliseconds(16))
        }
        globe.starsShown = .max
    }
}
