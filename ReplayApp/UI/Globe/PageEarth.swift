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
        /// The one of the opening stands behind the page already.
        case standing
    }

    let light: Light
    @Environment(\.standingEarth) private var standing

    var body: some View {
        ZStack {
            switch light {
            case .dark:
                Color.black
                DarkEarth()
            case .feed:
                Color.black
                if standing == nil { FeedEarthView() } else { DarkEarth() }
            case .standing: EmptyView()
            }
        }
        .accessibilityHidden(true)
    }
}

/// The reader's own part of the world by night, turning slowly.
struct DarkEarth: View {
    @Environment(\.standingEarth) private var standing
    @State private var own = GlobeModel()
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoomReader { screen in
            GlobeStage(
                model: standing ?? own, shown: shown || standing != nil,
                resting: false, still: reduceMotion
            )
                .standsAsTheEarth(on: screen.size)
        }
        .onAppear {
            guard !shown, standing == nil else { return }
            own.faceTheReader()
            own.globeAlpha = 1
            shown = true
        }
    }
}

extension EnvironmentValues {
    /// The earth that stood here a moment ago, which a page of words goes on with
    /// instead of bringing its own.
    @Entry var standingEarth: GlobeModel?
}

private struct FeedEarthView: View {
    @Environment(AppModel.self) private var model
    /// The feed's own, so on no other screen.
    @Environment(FeedLook.self) private var look: FeedLook?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Moment: Equatable {
        let feed: FeedEarth.Feed
        let isInFront: Bool
    }

    var body: some View {
        let earth = model.feedEarth
        let isInFront = look?.isOnTail ?? true
        RoomReader { screen in
            // Only one earth at a time: this is the page behind the photograph
            // that has just closed into its light.
            if look?.visit == nil {
                GlobeStage(
                    model: earth.globe, shown: true,
                    resting: model.lovedShelf != nil, still: reduceMotion
                )
                .standsAsTheEarth(on: screen.size)
            }
        }
        .task(id: Moment(feed: .init(model.readablePosts), isInFront: isInFront)) {
            await earth.know(model.readablePosts, in: model.assetsByStableID)
            // Left before the places were known: they come on next time.
            guard isInFront, !Task.isCancelled else { return }
            await earth.lightUp(atOnce: reduceMotion)
        }
    }
}

/// The earth of the feed, kept from one page of words to the next, so that it
/// goes on where it was and its lights come on once.
@MainActor
final class FeedEarth {
    /// Tells one feed from the next without reading all of it.
    struct Feed: Equatable {
        let count: Int, first: String?, last: String?

        init(_ posts: [PostSpec]) {
            (count, first, last) = (posts.count, posts.first?.id, posts.last?.id)
        }
    }

    let globe = GlobeModel()
    private var known: Feed?
    private var isLit = false

    /// The years of a life in this many seconds.
    private static let evening = 1.8

    /// Where the photographs in these posts were taken.
    func know(_ posts: [PostSpec], in records: [String: AssetRecord]) async {
        let feed = Feed(posts)
        guard feed != known else { return }
        let survey = await LibrarySurvey.of(posts, in: records)
        guard !Task.isCancelled else { return }
        let isFirst = known == nil
        known = feed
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
