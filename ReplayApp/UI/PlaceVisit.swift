import ReplayCore
import SwiftUI

/// A photograph that has closed into its light on the earth, and the way back.
///
/// The feed stays where it is all the while. The earth stands over it with a
/// round hole in it, as at the end of the wait, and the hole closes on the light.
@Observable @MainActor
final class PlaceVisit {
    enum Stage {
        /// The photograph becomes smaller, from wherever its edge was.
        case closing
        /// The whole earth, for as long as the reader likes.
        case standing
        /// The camera flies to the light.
        case returning
        /// The photograph grows out of it, and a finger reaches the feed again.
        case opening
    }

    let post: PostSpec
    let kind: FeedPagerView.Kind
    let globe = GlobeModel()
    private(set) var stage = Stage.closing
    /// Nothing is left of the photograph but its light.
    private(set) var isShut = false
    /// What the reader has from there.
    private(set) var words: String?
    /// Counts what the hand feels.
    private(set) var ticks = 0
    /// The words stand over the earth, and the ones on the page beneath may go.
    var hasTheWords = false

    private let model: AppModel
    /// Reduce Motion: it fades, and the whole earth is there at once.
    private let calm: Bool
    private let ended: () -> Void
    private var place: PlaceLight?
    private var move: Task<Void, Never>?
    private static let rising = 1.0, flying = 0.9
    /// A flight begins and ends so gently that nobody sees it move: that long the
    /// circle and the camera are under way together.
    private static let together = 0.2

    init(
        post: PostSpec, kind: FeedPagerView.Kind, model: AppModel,
        calm: Bool = UIAccessibility.isReduceMotionEnabled, ended: @escaping () -> Void
    ) {
        self.post = post
        self.kind = kind
        self.model = model
        self.calm = calm
        self.ended = ended
        globe.globeAlpha = 1
        globe.isFree = false
        close()
    }

    func close() {
        stage = .closing
        globe.isFree = false
        model.playback.holdClip(true)
        begin { [self] in
            await makeReady()
            guard !Task.isCancelled else { return }
            guard place != nil else { return end() }
            isShut = true
            guard await Self.pause(IrisMove.closing - Self.together) else { return }
            if !calm { globe.flyToOverview(duration: Self.rising) }
            guard await Self.pause(Self.together) else { return }
            stage = .standing
            ticks += 1
            globe.isFree = true
        }
    }

    /// From wherever it is: a circle that is still closing turns round.
    func open() {
        guard stage == .closing || stage == .standing else { return }
        let isAway = stage == .standing
        begin { [self] in
            if !calm, let place {
                globe.isFree = false
                let isTurned = globe.viewLatitude != place.latitude
                    || globe.spinLongitude != place.longitude
                globe.fly(
                    toLatitude: place.latitude, longitude: place.longitude, duration: Self.flying
                )
                if isAway {
                    stage = .returning
                    // The light has to be in the middle before anything opens there.
                    guard await Self.pause(Self.flying - (isTurned ? 0 : Self.together))
                    else { return }
                }
            }
            stage = .opening
            isShut = false
            if isAway { ticks += 1 }
            model.playback.holdClip(false)
            guard await Self.pause(IrisMove.opening) else { return }
            end()
        }
    }

    /// The feed is simply there again.
    func end() {
        move?.cancel()
        model.playback.holdClip(false)
        ended()
    }

    /// The circle waits for the earth behind it, and the words do not.
    private func makeReady() async {
        if place == nil, let found = await model.placeLight(of: post) {
            place = found
            words = found.words
            globe.show(found.survey, sorted: found.sorted)
            globe.stand(
                overLatitude: found.latitude, longitude: found.longitude, closeBy: !calm
            )
            globe.flare(nearLatitude: found.latitude, longitude: found.longitude)
        }
        for _ in 0..<60 where place != nil && !globe.isLit {
            guard await Self.pause(0.008) else { return }
        }
    }

    private func begin(_ steps: @escaping () async -> Void) {
        move?.cancel()
        move = Task { await steps() }
    }

    private static func pause(_ seconds: Double) async -> Bool {
        (try? await Task.sleep(for: .seconds(seconds))) != nil
    }
}

/// The earth over the feed, while a photograph of it is its light. Nothing at
/// all for everybody else.
struct PlaceOnEarth: View {
    @Environment(FeedLook.self) private var look
    let kind: FeedPagerView.Kind
    /// The post in front of the reader.
    let front: String?

    var body: some View {
        ZStack {
            if let visit = look.visit, visit.kind == kind {
                EarthOverTheFeed(visit: visit).id(ObjectIdentifier(visit))
                    // Whole when it comes. Nothing is left of it after a circle
                    // has opened; when the post is gone it goes in a fade.
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
        }
        .animation(ReplayStyle.appearing, value: look.visit == nil)
        // It was hidden, its photographs are gone, or there is a new feed.
        .onChange(of: front) { _, front in
            if let visit = look.visit, visit.kind == kind, visit.post.id != front { visit.end() }
        }
        .onDisappear { if look.visit?.kind == kind { look.visit?.end() } }
    }
}

private struct EarthOverTheFeed: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var isOnTheWords: Bool
    let visit: PlaceVisit

    var body: some View {
        RoomReader { glass in
            ZStack {
                Iris(
                    role: .hole, isOpen: !visit.isShut, centre: GlobeStage.centre,
                    fades: reduceMotion
                ) {
                    ZStack {
                        Color.black
                        GlobeStage(
                            model: visit.globe, shown: true, resting: false, still: reduceMotion
                        )
                        .standsAsTheEarth(on: glass.size)
                    }
                    .frame(width: glass.size.width, height: glass.size.height)
                }
                .allowsHitTesting(false)

                TurnTheEarth(
                    globe: visit.globe, stageHeight: glass.size.height * GlobeStage.band,
                    swiped: visit.open
                )
                .onTapGesture(perform: visit.open)
                // A finger may be anywhere, a voice needs a name for it.
                .accessibilityRepresentation { Button("Back to the photo", action: visit.open) }

                PageCaption(
                    post: visit.post, page: model.carouselPage(for: visit.post.id),
                    count: visit.stage == .opening || !visit.hasTheWords ? nil : visit.words
                )
                .opacity(visit.hasTheWords ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityElement(children: .combine)
                .accessibilityFocused($isOnTheWords)
            }
        }
        .allowsHitTesting(visit.stage != .opening)
        .accessibilityAction(.escape, visit.open)
        .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: visit.ticks)
        .onAppear { visit.hasTheWords = true }
        .onChange(of: visit.words) { isOnTheWords = true }
    }
}
