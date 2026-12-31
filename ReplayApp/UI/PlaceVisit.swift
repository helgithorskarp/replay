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
        /// The earth close by, for as long as the reader likes.
        case standing
        /// The camera flies back to the light, if a finger took it away.
        case returning
        /// The photograph grows out of it, and a finger reaches the feed again.
        case opening
    }

    let post: PostSpec
    /// The one they left, whose place this is.
    let page: Int
    let kind: FeedPagerView.Kind
    let globe = GlobeModel()
    private(set) var stage = Stage.closing
    /// Nothing is left of the photograph but its light.
    private(set) var isShut = false
    /// What the reader has from there. Until that is known, what stood there.
    private(set) var words: String?
    /// Counts what the hand feels.
    private(set) var ticks = 0
    /// The words stand over the earth, and the ones on the page beneath may go.
    var hasTheWords = false

    private let model: AppModel
    /// Reduce Motion: it fades, and the earth stands still.
    private let calm: Bool
    private let ended: () -> Void
    private var place: PlaceLight?
    private var move: Task<Void, Never>?
    private static let flying = 0.9

    init(
        post: PostSpec, page: Int, kind: FeedPagerView.Kind, words: String? = nil, model: AppModel,
        calm: Bool = UIAccessibility.isReduceMotionEnabled, ended: @escaping () -> Void
    ) {
        self.post = post
        self.page = page
        self.kind = kind
        self.words = words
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
        model.playback.coverClip(true)
        begin { [self] in
            await makeReady()
            guard !Task.isCancelled else { return }
            guard place != nil else { return end() }
            isShut = true
            guard await Self.pause(IrisMove.closing) else { return }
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
            globe.isFree = false
            // The light has to be in the middle before anything opens there.
            if !calm, let place, globe.phase != .onStation {
                stage = .returning
                globe.fly(
                    toLatitude: place.latitude, longitude: place.longitude, duration: Self.flying
                )
                guard await Self.pause(Self.flying) else { return }
            }
            stage = .opening
            isShut = false
            if isAway { ticks += 1 }
            model.playback.coverClip(false)
            guard await Self.pause(IrisMove.opening) else { return }
            end()
        }
    }

    /// The feed is simply there again.
    func end() {
        move?.cancel()
        model.playback.coverClip(false)
        ended()
    }

    /// The circle waits for the earth behind it, and the words do not.
    private func makeReady() async {
        if place == nil, let found = await model.placeLight(of: post, page: page) {
            place = found
            words = found.words
            globe.show(found.survey, sorted: found.sorted)
            globe.stand(overLatitude: found.latitude, longitude: found.longitude)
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
        // In the place of the heart and share, which come back when it goes.
        let hasTheWay = visit.hasTheWords && visit.stage != .opening
        let page = model.carouselPage(for: visit.post.id)
        // Another page that is turned to while this one still opens has words of its own.
        let hasLeft = visit.stage == .opening && page != visit.page
        RoomReader { glass in
            ZStack {
                Iris(
                    role: .hole, isOpen: !visit.isShut, centre: GlobeStage.centre,
                    fades: reduceMotion, closeUp: closeUp(on: PageSize(glass.size))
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

                PageCaption(
                    post: visit.post, page: page,
                    count: visit.stage == .opening ? nil : visit.words
                )
                .opacity(visit.hasTheWords && !hasLeft ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityElement(children: .combine)
                .accessibilityFocused($isOnTheWords)

                // A finger may be anywhere, and this is where it looks for a way.
                GlassEffectContainer {
                    if hasTheWay {
                        RoundButton(
                            systemImage: "xmark", label: "Back to the photo", action: visit.open
                        )
                    }
                }
                .onTheFootLine(.trailing)
                .animation(ReplayStyle.appearing, value: hasTheWay)
            }
        }
        .allowsHitTesting(visit.stage != .opening)
        .accessibilityAction(.escape, visit.open)
        .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: visit.ticks)
        .onAppear { visit.hasTheWords = true }
        .onChange(of: visit.words) { isOnTheWords = true }
    }

    /// Of the page in front of the reader. It closes around the face on it.
    private func closeUp(on glass: PageSize) -> CloseUp? {
        let pages = model.plannedPages(for: visit.post)
        let page = model.carouselPage(for: visit.post.id)
        return pages.indices.contains(page) ? model.closeUp(of: pages[page], on: glass) : nil
    }
}
