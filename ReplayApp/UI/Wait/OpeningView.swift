import ReplayCore
import SwiftUI

/// The stage of the opening: the one earth, the photographs that open on it, and
/// the words, the number and the line at its foot. See `Opening`.
struct OpeningView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let opening: Opening

    var body: some View {
        RoomReader { glass in
            stage(on: glass.size)
        }
        .ignoresSafeArea()
        .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: opening.ticks)
        .task { await opening.appear() }
        // Not a task of this view: landing ends the wait and must not end itself.
        .onChange(of: model.isWaiting, initial: true) { _, isWaiting in
            if isWaiting {
                opening.start(for: model, calm: reduceMotion)
            } else if !opening.isLanding {
                opening.stop(at: model.phase)
            }
        }
        .onDisappear { opening.stop() }
    }

    private func stage(on size: CGSize) -> some View {
        let glass = PageSize(size)
        return ZStack {
            Iris(
                role: .hole, isOpen: opening.isLanded, centre: GlobeStage.centre,
                fades: reduceMotion, opening: IrisMove.landing,
                closeUp: opening.landsOn.flatMap { model.closeUp(of: $0, on: glass) }
            ) {
                earth(on: size)
            }
            // The hole is only for the eye: once the post has landed a finger goes
            // through to it, wherever the edge is by then.
            .allowsHitTesting(false)
            .overlay {
                TurnTheEarth(globe: opening.globe, stageHeight: size.height * GlobeStage.band)
                    .allowsHitTesting(isFree)
            }

            ForEach(opening.shown) { picture in
                Iris(
                    role: .window, isOpen: picture.isOpen, centre: GlobeStage.centre,
                    fades: reduceMotion, closeUp: model.closeUp(of: picture.page, on: glass)
                ) {
                    PageView(page: picture.page)
                        .environment(\.captionPlace, picture.caption.place)
                        .environment(\.topStands, true)
                        .environment(model)
                }
                PostCaption(place: picture.caption.place, date: picture.caption.date)
                    .environment(\.captionPlace, picture.caption.place)
                    .environment(\.picturesFoot, picture.page.pictures(on: glass).foot(on: glass))
                    .opacity(picture.isOpen ? 1 : 0)
                    .animation(
                        ReplayStyle.reducedMotion.delay(picture.isOpen ? 0.2 : 0),
                        value: picture.isOpen
                    )
            }
            .allowsHitTesting(false)

            if !reduceMotion {
                IrisLight(
                    isOpen: opening.isLanded || opening.shown.contains(where: \.isOpen),
                    centre: GlobeStage.centre
                )
                .allowsHitTesting(false)
            }

            if model.isWaiting || opening.isLanding { foot(isNarrow: size.width < 380) }
        }
    }

    /// Whether a finger may take the earth.
    private var isFree: Bool {
        !model.isArriving && !opening.isLanded && !opening.shown.contains(where: \.isOpen)
    }

    private func earth(on size: CGSize) -> some View {
        ZStack {
            Color.black
            GlobeStage(
                model: opening.globe, shown: opening.isEarthShown,
                resting: opening.isEarthHidden || opening.isLanded,
                still: reduceMotion
            )
            .standsAsTheEarth(on: size)
        }
        .frame(width: size.width, height: size.height)
    }

    // MARK: The foot

    private func foot(isNarrow: Bool) -> some View {
        ZStack {
            ZStack {
                Readout(opening: opening, status: status, isNarrow: isNarrow)
                    .opacity(opening.isReadoutShown ? 1 : 0)
                WaitLineMarks(part: opening.line, pages: opening.pages)
                    .underTheFootLine()
                    .opacity(opening.isLineShown ? 1 : 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityValue(opening.line.formatted(.percent.precision(.fractionLength(0))))
            .accessibilityAddTraits(.updatesFrequently)
            storage
                .opacity(opening.isReadoutShown ? 1 : 0)
                // It goes while a photograph is open. A cursor on its button does not.
                .accessibilityRepresentation { storage }
                .accessibilitySortPriority(1)
        }
        .accessibilityHidden(opening.isLanding)
        // Said twice in all: here, and when the first post stands.
        .onChange(of: opening.line >= 0.5) { _, isHalf in
            if isHalf, !opening.isLanding {
                AccessibilityNotification.Announcement("Halfway there").post()
            }
        }
    }

    private var storage: some View {
        StorageNotice()
            .padding(.horizontal, ReplayStyle.margin)
            .padding(.top, ReplayStyle.headerFloor + 14)
            .frame(maxHeight: .infinity, alignment: .top)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var status: String {
        if let places = opening.places { return places }
        // The room for it is there before the words are.
        guard opening.number != nil else {
            return opening.isReadoutShown ? "Reading your library" : " "
        }
        return opening.isStatusShown ? model.waitLine.text : " "
    }

    private var spoken: String {
        guard let number = opening.number else { return status }
        return "\(number.formatted()) \(opening.noun). \(model.waitLine.text)"
    }
}

/// The number, what it counts, and one line under it that says what is going on.
/// After the first photograph only that line, where the captions stand.
private struct Readout: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let opening: Opening
    let status: String
    let isNarrow: Bool

    /// Larger where the words under it are, so that it stays the number and they
    /// stay its noun.
    private var numberSize: CGFloat {
        typeSize.isAccessibilitySize ? (isNarrow ? 80 : 96) : (isNarrow ? 56 : 66)
    }

    var body: some View {
        Group {
            if opening.hasShownOne {
                now.standsAsTheOnlyLine()
            } else {
                count.standsOnTheEarth(floor: ReplayStyle.footCentre - 20)
            }
        }
        .animation(ReplayStyle.reducedMotion, value: status)
    }

    private var now: some View {
        Text(status)
            .foregroundStyle(ReplayStyle.secondInk)
            .id(status)
            // One after the other: at large sizes two would stand in each other.
            .transition(.asymmetric(
                insertion: .opacity.animation(.easeOut(duration: 0.25).delay(0.12)),
                removal: .opacity.animation(.easeOut(duration: 0.12))
            ))
            .font(ReplayStyle.body)
            .dynamicTypeSize(...CaptionPlace.largest)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var count: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let number = opening.number {
                Text(number.formatted())
                    .font(.system(size: numberSize, weight: .semibold).width(.compressed))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(ReplayStyle.ink)
                    .padding(.bottom, -4)
                Text(opening.noun)
                    .foregroundStyle(ReplayStyle.ink)
            }
            now
        }
        .font(ReplayStyle.body)
        .dynamicTypeSize(...CaptionPlace.largest)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The line of the wait, and the marks of the first post it breaks up into.
struct WaitLineMarks: View {
    let part: Double
    /// Nil while it is still a line.
    let pages: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .leading) {
            if let pages {
                Marks(count: PageMarks.shown(count: pages, current: 0).count)
            } else {
                PageMarks(content: .progress(part))
            }
        }
        .frame(width: PageMarks.width, height: PageMarks.height, alignment: .leading)
        .accessibilityHidden(true)
    }

    private struct Marks: View {
        let count: Int
        @State private var isApart = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let full = CGFloat(count) * 12 + CGFloat(count - 1) * 4
            let scale = min(1, PageMarks.width / full)
            HStack(spacing: isApart ? 4 * scale : 0) {
                ForEach(0..<count, id: \.self) { mark in
                    RoundedRectangle(cornerRadius: isApart ? PageMarks.height / 2 : 0)
                        .fill(.white.opacity(isApart && mark > 0 ? 0.4 : 1))
                        .frame(width: isApart ? 12 * scale : PageMarks.width / CGFloat(count))
                }
            }
            // A post with one page has no marks.
            .opacity(isApart && count < 2 ? 0 : 1)
            .onAppear {
                withAnimation(reduceMotion ? nil : .smooth(duration: IrisMove.landing)) {
                    isApart = true
                }
            }
        }
    }
}

/// The ground follows the finger, and runs on a little. Nobody says so.
struct TurnTheEarth: View {
    let globe: GlobeModel
    let stageHeight: CGFloat
    /// A quick swipe up, down or back from the edge, where that leads somewhere.
    var swiped: (() -> Void)?
    @State private var last = CGSize.zero
    @GestureState private var isDown = false

    var body: some View {
        Color.clear
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 4)
                    .updating($isDown) { _, isDown, _ in isDown = true }
                    .onChanged { drag in
                        globe.turn(
                            by: CGSize(
                                width: drag.translation.width - last.width,
                                height: drag.translation.height - last.height
                            ),
                            stageHeight: stageHeight
                        )
                        last = drag.translation
                    }
                    .onEnded { drag in
                        globe.letGo(at: drag.velocity, stageHeight: stageHeight)
                        last = .zero
                        if Self.isSwipe(drag) { swiped?() }
                    }
            )
            // The system may take a finger away without saying that it ended.
            .onChange(of: isDown) { _, isDown in
                guard !isDown else { return }
                globe.letGo(at: .zero, stageHeight: stageHeight)
                last = .zero
            }
            .accessibilityHidden(true)
    }

    private static func isSwipe(_ drag: DragGesture.Value) -> Bool {
        let speed = drag.velocity
        return drag.startLocation.x < ReplayStyle.margin
            ? drag.translation.width > 40
            : abs(speed.height) > max(500, 1.5 * abs(speed.width))
    }
}

private extension View {
    /// On the line of the captions, whose place it has. More than two lines grow
    /// upwards from there and leave the line of the wait alone.
    func standsAsTheOnlyLine() -> some View {
        let line = ReplayStyle.footCentre
        return alignmentGuide(.bottom) { @Sendable in
            line + max($0.height / 2, $0.height - 20)
        }
        .padding(.horizontal, ReplayStyle.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .allowsHitTesting(false)
    }
}

extension View {
    /// Words at the foot of the earth, from the left margin. Where they reach up
    /// over it, on a small phone or at a large text size, the earth goes out into
    /// the dark behind them.
    func standsOnTheEarth(floor: CGFloat) -> some View {
        padding(.bottom, floor)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, ReplayStyle.margin)
            .background {
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: 64)
                    Color.black
                }
                .padding(.top, -64)
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
            .allowsHitTesting(false)
    }
}
