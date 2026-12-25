import AVFoundation
import Photos
import ReplayCore
import SwiftUI

/// The curve of the world, low across the bottom. The line shows how far the pass
/// has got (a real fraction, or nothing while there is none), and the points on
/// it are the stories found, each at its date on the same time axis as the sky.
enum Horizon {
    static let inset = ReplayStyle.margin
    static let rise: CGFloat = 21
    /// The band the arc is drawn into, so its `Canvas` backing store stays
    /// a sliver instead of a screen.
    static let bandHeight: CGFloat = rise + 34
    static let bandBaseline: CGFloat = rise + 8

    static func point(_ time: CGFloat, width: CGFloat, baseline: CGFloat) -> CGPoint {
        let unit = min(max(time, 0), 1)
        return CGPoint(
            x: inset + (width - inset * 2) * unit,
            y: baseline - rise * 4 * unit * (1 - unit)
        )
    }

    static func path(width: CGFloat, baseline: CGFloat) -> Path {
        var path = Path()
        let steps = 64
        for step in 0...steps {
            let next = point(
                CGFloat(step) / CGFloat(steps),
                width: width,
                baseline: baseline
            )
            if step == 0 { path.move(to: next) } else { path.addLine(to: next) }
        }
        return path
    }
}

/// The wait before a first feed: the globe, the number of photographs, and one
/// line that says how long it still takes. It goes when the first chapter is
/// ready (`AppModel.makeFirstChapter`).
struct IndexingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // The sky.
    @State private var field = SkyField()
    @State private var planes = SkyPlanes()
    @State private var skyGeneration = 0
    @State private var builtAssetCount = -1
    @State private var litBucket = -1

    // The cold open.
    @State private var wordmarkIn = false
    @State private var horizonDrawn = false
    @State private var skyIn = false
    @State private var sweep: CGFloat = 0
    @State private var sweepDone = false
    @State private var rollCount = 0

    // One story's turn.
    @State private var story: Story?
    @State private var celebrated: Set<String> = []
    @State private var shownFrames: Set<String> = []
    @State private var figureDrawn = false
    @State private var converged = false
    @State private var ignited = false
    @State private var flareDecay = false
    @State private var heroAsset: String?
    @State private var heroUp = false
    @State private var heroPush = false
    @State private var lightFell = false

    // The horizon's catalogue of found stories.
    @State private var markers: [CGFloat] = []
    @State private var markerGeneration = 0

    // When enough of the roll is located (a share of this roll, see `updateStage`),
    // the sky band becomes a globe: photographs at their coordinates, places
    // glowing, and each story flown to before it opens. Otherwise the screen keeps
    // the sky.
    private enum StageMode { case sky, globe }
    @State private var stageMode: StageMode = .sky
    @State private var globe = GlobeModel()
    @State private var lastFlownPlace: StoryPlace?
    /// The last places visited, newest first, at most two. The tour avoids them
    /// when it can, so a roll with two places does not ping-pong.
    @State private var recentPlaces: [StoryPlace] = []

    /// The camera aims at the stage's centre, so that is where a photograph opens
    /// out of the globe.
    private static let globeCentreY = 0.5 + GlobeStage.drop / Sky.band

    /// One found story, resolved into the geometry that presents it.
    private struct Story {
        let postID: String
        /// Unit positions inside the sky band, at the frames' date and time of day.
        let members: [CGPoint]
        /// The same figure enlarged around its own centre. The frames of one
        /// occasion form a knot too small to read at true scale.
        let figure: [CGPoint]
        let centre: CGPoint
        /// Where this story sits in the library's timeline.
        let time: CGFloat
        let hero: String?
        /// The place the story happened, when the globe is showing and a majority
        /// of its located frames agree. Held by value, because an index into the
        /// live cluster array goes stale when the roll refreshes.
        let place: StoryPlace?
    }

    struct StoryPlace {
        let latitude: Double
        let longitude: Double
    }

    private func samePlace(_ a: StoryPlace?, _ b: StoryPlace?) -> Bool {
        guard let a, let b else { return false }
        return ReplayGeography.distanceKilometers(
            from: Coordinate(latitude: a.latitude, longitude: a.longitude),
            to: Coordinate(latitude: b.latitude, longitude: b.longitude)
        ) <= 60
    }

    // MARK: Safety

    /// This screen is full-bleed and slow, the worst place to surface a frame the
    /// pipeline should not have kept, such as a banking app photographed off a
    /// screen. The bar to appear is therefore higher than the bar to be in the feed.
    /// A story with nothing that clears it takes its turn without a photograph.
    /// This filters only the display, not the feed. The sky shows no pixels, so it
    /// needs no filter.
    private func isSafeToShowcase(_ id: String) -> Bool {
        #if targetEnvironment(simulator)
        // Compiled only for the simulator, for recording demos: its fabricated
        // signals can never pass this check, so a synthetic demo roll may opt in
        // through the environment.
        if ProcessInfo.processInfo.environment["REPLAY_DEMO_SHOWCASE"] == "1" {
            return model.assetRecord(for: id)?.isScreenshot != true
        }
        #endif
        if model.assetRecord(for: id)?.isScreenshot == true { return false }
        guard model.isReadAndClear(id) else { return false }
        guard let signal = model.visionSignals[id] else { return false }
        if signal.isUtility { return false }
        // Text covering the frame is how Core already recognises a screen, a
        // document or a receipt — the same geometry, never the words.
        if let coverage = signal.textRegionCoverage, coverage > 0.04 { return false }
        var faces = signal.faceRects
        #if targetEnvironment(simulator)
        // Simulator only, because it guards against fabricated signals. A device
        // always produces a real text coverage and real face rects, and a
        // persisted signal without the coverage field decodes as nil there, so
        // these rules would only reject real memories.
        // The simulator's fallback invents a scene label, invents a face for some
        // frames (always the same rect) and cannot detect text, so here invented
        // evidence counts for nothing and unknown text coverage disqualifies.
        faces.removeAll {
            $0.x == 0.35 && $0.y == 0.3 && $0.width == 0.22 && $0.height == 0.24
        }
        if signal.textRegionCoverage == nil, faces.isEmpty {
            return false
        }
        #endif
        // Something has to be in it: a person, or a scene Vision could name.
        return !faces.isEmpty || !signal.sceneLabels.isEmpty
    }

    // MARK: Readout

    private var spanYears: (first: String, last: String)? {
        guard let first = field.first, let last = field.last else { return nil }
        let style = Date.FormatStyle.dateTime.year()
        return (first.formatted(style), last.formatted(style))
    }

    var body: some View {
        // Measured inside the safe area and drawn over all of it, so that the
        // clock and the home bar are known and not guessed at.
        GeometryReader { proxy in
            let safe = proxy.safeAreaInsets
            let size = CGSize(
                width: proxy.size.width + safe.leading + safe.trailing,
                height: proxy.size.height + safe.top + safe.bottom
            )
            let bandHeight = size.height * Sky.band
            let safeBottom = max(safe.bottom, 20)
            let baseline = size.height - (safeBottom + 34)
            // The count stands higher than a caption does, and the dark under
            // it has to reach as far.
            let captionLift = readoutFloor(safeBottom) + 51 - ReplayStyle.captionFloor

            ZStack {
                Color.black

                if stageMode == .globe {
                    GlobeStage(
                        model: globe,
                        shown: skyIn,
                        resting: heroUp,
                        still: reduceMotion
                    )
                    .frame(width: size.width, height: bandHeight)
                    .frame(maxHeight: .infinity, alignment: .top)
                    // Down toward the true middle of the screen — the earth
                    // is the subject, not a header.
                    .offset(y: size.height * GlobeStage.drop)
                    .transition(.opacity)
                } else {
                    ConstellationSky(
                        planes: planes,
                        generation: skyGeneration,
                        still: reduceMotion
                    )
                    .frame(width: size.width, height: bandHeight)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .opacity(skyIn ? 1 : 0)
                    .modifier(SweepReveal(progress: sweep, finished: sweepDone))
                    .transition(.opacity)
                }

                // The type stands on the sky as it stands on a photograph.
                PageShades(captionLift: captionLift)

                ignition(size: size, bandHeight: bandHeight)

                // It is there only for its own turn: between stories nothing
                // full-size stays resident while the pass is using memory.
                if let heroAsset, let story {
                    let showcase = ShowcaseImage(
                        assetID: heroAsset, captionLift: captionLift
                    )
                        // The push is anchored where the photograph was born, so it goes on
                        // expanding away from its own ignition.
                        .scaleEffect(
                            heroPush ? 1.075 : 1.012,
                            anchor: UnitPoint(
                                x: story.centre.x,
                                y: story.centre.y * Sky.band
                            )
                        )
                    if stageMode == .globe {
                        // On the globe the photograph opens out of the place the camera
                        // just landed on, from a 22pt disc to the screen, and closes back
                        // into it before the light falls to the horizon.
                        showcase
                            .mask {
                                // With Reduce Motion it only fades.
                                let isOpen = heroUp || reduceMotion
                                Circle()
                                    .frame(
                                        width: isOpen ? size.height * 2.4 : 22,
                                        height: isOpen ? size.height * 2.4 : 22
                                    )
                                    .position(
                                        x: story.centre.x * size.width,
                                        y: story.centre.y * bandHeight
                                    )
                            }
                            .opacity(heroUp ? 1 : 0)
                    } else {
                        showcase
                            .opacity(heroUp ? 1 : 0)
                    }
                }

                fallingLight(size: size, bandHeight: bandHeight, baseline: baseline)

                horizon(size: size, baseline: baseline)

                topChrome

                readout(safeBottom: safeBottom)
            }
            .frame(width: size.width, height: size.height)
            .ignoresSafeArea()
        }
        .task { await keepSkyCurrent() }
        .task { await run() }
        .onChange(of: model.isArriving) {
            // A small library is ready before the number has counted up to it.
            withAnimation(.smooth(duration: 0.3)) {
                skyIn = true
                rollCount = max(rollCount, field.total)
                // Whatever the globe was showing goes back into it: only post
                // one is there to dissolve into.
                heroUp = false
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            field.total > 0
                ? "\(library). \(model.waitLine.text)"
                : model.waitLine.text
        )
        .accessibilityAddTraits(.updatesFrequently)
    }

    /// The number on screen with its noun, for a reader who cannot see it.
    private var library: String {
        AppModel.counted(
            field.total, photos: field.hasPhotos, videos: field.hasVideos
        )
    }

    // MARK: The ignition

    @ViewBuilder
    private func ignition(size: CGSize, bandHeight: CGFloat) -> some View {
        if let story {
            let centre = CGPoint(
                x: story.centre.x * size.width,
                y: story.centre.y * bandHeight
            )
            let homes = story.members.map {
                CGPoint(x: $0.x * size.width, y: $0.y * bandHeight)
            }
            let opened = story.figure.map {
                CGPoint(x: $0.x * size.width, y: $0.y * bandHeight)
            }
            ZStack {
                // A line through the story's frames in the order taken, traced
                // with `Path.trim`. Bare moving dots against a sky of dots do
                // not read; the line does.
                ConstellationFigure(points: opened, drawn: figureDrawn)
                    .opacity(converged ? 0 : 1)
                    .animation(.easeOut(duration: 0.45), value: converged)

                // The frames lift out of the sky, hold as the figure, then pull
                // together. Each property has its own timing through stacked
                // `.animation(_:value:)`.
                ForEach(Array(homes.enumerated()), id: \.offset) { index, home in
                    ZStack {
                        Circle().fill(.white.opacity(0.15)).frame(width: 13, height: 13)
                        Circle().fill(.white).frame(width: 3.6, height: 3.6)
                    }
                    // With Reduce Motion the figure fades in and out in place.
                    .position(
                        reduceMotion
                            ? opened[index]
                            : converged ? centre : (figureDrawn ? opened[index] : home)
                    )
                    .animation(
                        reduceMotion
                            ? .easeOut(duration: 0.35)
                            : .spring(duration: 1.0, bounce: 0.16)
                                .delay(Double(index) * 0.045),
                        value: figureDrawn
                    )
                    .animation(
                        reduceMotion
                            ? .easeOut(duration: 0.35)
                            : .spring(duration: 1.05, bounce: 0.14)
                                .delay(Double(index) * 0.035),
                        value: converged
                    )
                    .opacity(ignited ? 0 : (figureDrawn ? 1 : 0))
                    .animation(.easeOut(duration: 0.45), value: ignited)
                    .animation(.easeOut(duration: 0.5), value: figureDrawn)
                }

                // Ignition. A radial gradient blooming and decaying, and a
                // ring leaving it — transform and opacity only.
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                .white.opacity(0.95),
                                .white.opacity(0.28),
                                .white.opacity(0),
                            ],
                            center: .center,
                            startRadius: 0,
                            endRadius: 65
                        )
                    )
                    .frame(width: 130, height: 130)
                    .scaleEffect(reduceMotion ? 1 : flareDecay ? 2.9 : (ignited ? 1 : 0.1))
                    .opacity(ignited && !flareDecay ? 1 : 0)
                    .position(centre)

                Circle()
                    .stroke(.white.opacity(0.5), lineWidth: 1)
                    .frame(width: 130, height: 130)
                    .scaleEffect(reduceMotion ? 1 : flareDecay ? 1.85 : (ignited ? 0.3 : 0.04))
                    .opacity(ignited && !flareDecay ? 0.9 : 0)
                    .position(centre)
            }
            .allowsHitTesting(false)
            .opacity(heroUp ? 0 : 1)
        }
    }

    // MARK: The light that falls to the horizon

    @ViewBuilder
    private func fallingLight(size: CGSize, bandHeight: CGFloat, baseline: CGFloat) -> some View {
        // With Reduce Motion nothing falls: the mark on the horizon appears.
        if let story, ignited, !reduceMotion {
            let from = CGPoint(
                x: story.centre.x * size.width,
                y: story.centre.y * bandHeight
            )
            let to = Horizon.point(story.time, width: size.width, baseline: baseline)
            ZStack {
                Circle().fill(.white.opacity(0.13)).frame(width: 15, height: 15)
                Circle().fill(.white).frame(width: 3.4, height: 3.4)
            }
            .position(lightFell ? to : from)
            .opacity(heroUp ? 0 : (lightFell ? 1 : 0.85))
            .allowsHitTesting(false)
        }
    }

    // MARK: The horizon

    @ViewBuilder
    private func horizon(size: CGSize, baseline: CGFloat) -> some View {
        ZStack {
            HorizonLine(
                width: size.width,
                progress: model.indexingProgress,
                drawn: horizonDrawn
            )
            .equatable()
            MarkerLayer(
                width: size.width,
                markers: markers,
                generation: markerGeneration
            )
            .equatable()
        }
        .frame(width: size.width, height: Horizon.bandHeight)
        .position(
            x: size.width / 2,
            y: baseline - Horizon.bandBaseline + Horizon.bandHeight / 2
        )
        .overlay(alignment: .bottom) {
            if let spanYears {
                HStack {
                    Text(spanYears.first)
                    Spacer()
                    // One year is said once.
                    if spanYears.last != spanYears.first { Text(spanYears.last) }
                }
                .font(ReplayStyle.small)
                .monospacedDigit()
                .foregroundStyle(ReplayStyle.quietInk)
                // Any larger and they stand on the line.
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .padding(.horizontal, ReplayStyle.margin)
                .padding(.bottom, safeYearInset)
                .opacity(skyIn ? 1 : 0)
            }
        }
        .allowsHitTesting(false)
    }

    /// Keeps the years clear of the home indicator.
    private var safeYearInset: CGFloat { 12 }

    // MARK: Chrome

    @ViewBuilder
    private var topChrome: some View {
        Wordmark()
            .opacity(wordmarkIn ? 1 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// From the bottom of the screen up to the foot of the words.
    private func readoutFloor(_ safeBottom: CGFloat) -> CGFloat {
        safeBottom + 34 + Horizon.rise + 34
    }

    /// How many photographs there are, and under it one line about the wait.
    private func readout(safeBottom: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(rollCount.formatted())
                .font(.system(size: 66, weight: .semibold).width(.compressed))
                .monospacedDigit()
                .tracking(-1.4)
                .foregroundStyle(ReplayStyle.ink)
                .contentTransition(.numericText(value: Double(rollCount)))
                .shadow(color: .black.opacity(0.5), radius: 8, y: 2)
                .opacity(skyIn ? 1 : 0)

            // The old line has gone before the new one comes, so that two
            // sentences never lie on top of each other.
            ZStack(alignment: .topLeading) {
                Text(model.waitLine.text)
                    .font(ReplayStyle.body)
                    .foregroundStyle(ReplayStyle.secondInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: .black.opacity(0.6), radius: 4)
                    .id(model.waitLine.text)
                    .transition(.asymmetric(
                        insertion: .opacity.animation(ReplayStyle.chrome.delay(0.15)),
                        removal: .opacity.animation(ReplayStyle.chrome)
                    ))
            }
            .animation(ReplayStyle.chrome, value: model.waitLine)
            .opacity(wordmarkIn ? 1 : 0)
        }
        .padding(.horizontal, ReplayStyle.margin)
        .padding(.bottom, readoutFloor(safeBottom))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }

    // MARK: Keeping the sky true

    /// Rebuilds the field when the roll changes and re-lights it as Vision gets
    /// through it. The lit set is bucketed, one redraw per 1/120th of the library,
    /// because a redraw is the only real cost this screen has.
    private func keepSkyCurrent() async {
        while !Task.isCancelled {
            let assets = model.indexedAssets
            if assets.count != builtAssetCount {
                builtAssetCount = assets.count
                var next = Sky.build(from: assets)
                light(&next)
                field = next
                planes = Sky.split(next.stars)
                skyGeneration += 1
                litBucket = model.visionSignals.count / litStep
                if sweepDone { rollCount = next.total }
                updateStage(with: assets)
            } else {
                let bucket = model.visionSignals.count / litStep
                if bucket != litBucket {
                    litBucket = bucket
                    light(&field)
                    planes = Sky.split(field.stars)
                    skyGeneration += 1
                    if stageMode == .globe {
                        globe.updateLit(signals: model.visionSignals)
                    }
                }
            }
            try? await Task.sleep(for: .milliseconds(450))
        }
    }

    /// Runs again whenever the roll's size changes. The stage may move from sky to
    /// globe as the roll arrives. It never moves back, and never during a story's
    /// turn, because a turn's geometry belongs to the stage that built it.
    private func updateStage(with assets: [AssetRecord]) {
        guard !assets.isEmpty else { return }
        if stageMode == .globe {
            globe.updateStars(records: assets)
            globe.updateLit(signals: model.visionSignals)
            return
        }
        guard story == nil else { return }
        let located = assets.lazy.filter {
            $0.coordinate.map(ReplayGeography.isValid) == true
        }.count
        guard assets.count >= 40,
              Double(located) >= Double(assets.count) * 0.2
        else { return }
        globe.updateStars(records: assets)
        guard globe.clusters.count >= 3 else { return }
        globe.loadLandDots()
        globe.globeAlpha = 1
        globe.updateLit(signals: model.visionSignals)
        withAnimation(.easeInOut(duration: 1.4)) {
            stageMode = .globe
        }
    }

    private var litStep: Int { max(3, builtAssetCount / 120) }

    private func light(_ field: inout SkyField) {
        let signals = model.visionSignals
        for index in field.stars.indices {
            field.stars[index].lit = signals[field.stars[index].id] != nil
        }
    }

    // MARK: The sequence

    private func run() async {
        withAnimation(.smooth(duration: 0.9)) { wordmarkIn = true }
        try? await Task.sleep(for: .milliseconds(280))
        guard !Task.isCancelled else { return }

        // The horizon draws itself before anything about the library is known.
        withAnimation(.easeInOut(duration: reduceMotion ? 0.4 : 2.0)) {
            horizonDrawn = true
        }

        // The roll arrives and becomes a sky.
        while !Task.isCancelled, field.total == 0 {
            try? await Task.sleep(for: .milliseconds(160))
        }
        guard !Task.isCancelled else { return }
        revealSky()
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 500 : 3000))

        // The stories, one at a time, for as long as the wait takes.
        while !Task.isCancelled {
            guard var next = nextStory() else {
                try? await Task.sleep(for: .milliseconds(320))
                continue
            }
            // Do not fly straight back to the place just left. If the only story
            // on offer would, wait a moment for discovery to offer another.
            if stageMode == .globe, samePlace(next.place, lastFlownPlace) {
                try? await Task.sleep(for: .milliseconds(2800))
                guard !Task.isCancelled else { return }
                if let fresher = nextStory() { next = fresher }
            }
            await present(next)
        }
    }

    private func revealSky() {
        guard field.total > 0 else { return }
        if reduceMotion {
            sweep = 1
            sweepDone = true
            rollCount = field.total
            withAnimation(.easeOut(duration: 0.7)) { skyIn = true }
            return
        }
        withAnimation(.easeOut(duration: 0.4)) { skyIn = true }
        withAnimation(.timingCurve(0.22, 0.68, 0.16, 1, duration: 2.8)) { sweep = 1 }
        Task { @MainActor in
            let steps = 18
            for step in 1...steps {
                try? await Task.sleep(for: .milliseconds(140))
                guard !Task.isCancelled else { return }
                let eased = pow(Double(step) / Double(steps), 0.7)
                withAnimation(.smooth(duration: 0.3)) {
                    rollCount = max(rollCount, Int(Double(field.total) * eased))
                }
            }
            withAnimation(.smooth(duration: 0.45)) { rollCount = field.total }
            sweepDone = true
        }
    }

    private func nextStory() -> Story? {
        guard field.total > 0 else { return nil }
        if stageMode == .globe {
            // Order of preference: a place not among the last two, then any
            // place but the last one, then a story with no place, and only then
            // a return to the last place.
            var notLastPlace: Story?
            var placeless: Story?
            var returnTrip: Story?
            var scanned = 0
            for post in model.formingPosts where !celebrated.contains(post.id) {
                guard let built = build(post) else {
                    celebrated.insert(post.id)
                    continue
                }
                if let place = built.place {
                    if !recentPlaces.contains(where: { samePlace($0, place) }) {
                        return built
                    }
                    if !samePlace(place, lastFlownPlace) {
                        if notLastPlace == nil { notLastPlace = built }
                    } else if returnTrip == nil {
                        returnTrip = built
                    }
                } else if placeless == nil {
                    placeless = built
                }
                // Scan far enough that a run of stories from one region does not
                // hide the variety further down.
                scanned += 1
                if scanned >= 40 { break }
            }
            // A story with a place outranks one without, even a return trip.
            return notLastPlace ?? returnTrip ?? placeless
        }
        for post in model.formingPosts where !celebrated.contains(post.id) {
            if let built = build(post) { return built }
            celebrated.insert(post.id)
        }
        return nil
    }

    private func build(_ post: PostSpec) -> Story? {
        let records = post.orderedAssetIDs.compactMap { model.assetRecord(for: $0) }
        guard !records.isEmpty else { return nil }
        if stageMode == .globe { return buildGlobeStory(post, records: records) }
        // At most twelve points: the figure sketches the story, it does not
        // list it.
        let members = records.prefix(12).map { record -> CGPoint in
            let star = Sky.star(for: record, in: field)
            return CGPoint(x: star.x, y: star.y)
        }
        let trueCentre = CGPoint(
            x: members.map(\.x).reduce(0, +) / CGFloat(members.count),
            y: members.map(\.y).reduce(0, +) / CGFloat(members.count)
        )
        // Open the knot out to a readable size, keeping its own proportions,
        // and pull the whole figure inboard if it would fall off an edge.
        let reachX = members.map { abs($0.x - trueCentre.x) }.max() ?? 0
        let reachY = members.map { abs($0.y - trueCentre.y) }.max() ?? 0
        let magnify = min(
            8,
            max(
                1.8,
                min(
                    reachX > 0.0005 ? 0.17 / reachX : 8,
                    reachY > 0.0005 ? 0.21 / reachY : 8
                )
            )
        )
        let centre = CGPoint(
            x: min(max(trueCentre.x, 0.24), 0.76),
            y: min(max(trueCentre.y, 0.26), 0.78)
        )
        let figure = members.map { member in
            CGPoint(
                x: centre.x + (member.x - trueCentre.x) * magnify,
                y: centre.y + (member.y - trueCentre.y) * magnify
            )
        }
        let anchor = records[records.count / 2]
        let hero = post.orderedAssetIDs
            .filter { isSafeToShowcase($0) && !shownFrames.contains($0) }
            .max {
                (model.visionSignals[$0]?.aestheticScore ?? 0)
                    < (model.visionSignals[$1]?.aestheticScore ?? 0)
            }
        return Story(
            postID: post.id,
            members: members,
            figure: figure,
            centre: centre,
            time: Sky.position(of: anchor.creationDate, in: field),
            hero: hero,
            place: nil
        )
    }

    /// A story's turn on the globe. It gets a flight only if it has a photograph
    /// that may be shown, at least half its frames are located and most of those
    /// fall in one place. Otherwise it has no flight, and only its mark on the
    /// horizon is added.
    private func buildGlobeStory(_ post: PostSpec, records: [AssetRecord]) -> Story? {
        let hero = post.orderedAssetIDs
            .filter { isSafeToShowcase($0) && !shownFrames.contains($0) }
            .max {
                (model.visionSignals[$0]?.aestheticScore ?? 0)
                    < (model.visionSignals[$1]?.aestheticScore ?? 0)
            }
        let located = records.compactMap { record -> Coordinate? in
            guard let c = record.coordinate, ReplayGeography.isValid(c) else {
                return nil
            }
            return c
        }
        var place: StoryPlace?
        if hero != nil, !located.isEmpty, located.count * 2 >= records.count {
            // The flight goes where most of the story happened, so that one stray
            // frame, such as a stop on the road, does not veto it. An even split
            // has no place.
            var votes: [Int: Int] = [:]
            for coordinate in located {
                if let index = globe.clusterIndex(
                    near: coordinate.latitude, longitude: coordinate.longitude
                ) {
                    votes[index, default: 0] += 1
                }
            }
            if let winner = votes.max(by: { $0.value < $1.value }),
               winner.value * 2 > located.count,
               globe.clusters.indices.contains(winner.key) {
                place = StoryPlace(
                    latitude: globe.clusters[winner.key].latitude,
                    longitude: globe.clusters[winner.key].longitude
                )
            }
        }
        let anchor = records[records.count / 2]
        let time = Sky.position(of: anchor.creationDate, in: field)
        // A flown story opens at the centre of the globe's face, where the
        // flight puts its place. A story without a place stays low, at its date.
        let centre = place != nil
            ? CGPoint(x: 0.5, y: Self.globeCentreY)
            : CGPoint(x: min(max(time, 0.18), 0.82), y: 0.86)
        return Story(
            postID: post.id,
            members: [],
            figure: [],
            centre: centre,
            time: time,
            hero: hero,
            place: place
        )
    }

    private func present(_ next: Story) async {
        celebrated.insert(next.postID)
        if stageMode == .globe {
            await presentOnGlobe(next)
            return
        }
        story = next
        figureDrawn = false
        converged = false
        ignited = false
        flareDecay = false
        lightFell = false
        heroUp = false
        heroPush = false

        // Let the members render at home for one beat before anything moves,
        // otherwise the springs start from the positions they were given.
        try? await Task.sleep(for: .milliseconds(60))
        guard !Task.isCancelled else { return }

        // The frames lift out of the sky and the figure is traced through
        // them, in the order they were taken.
        figureDrawn = true
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 500 : 1900))
        guard !Task.isCancelled else { return }

        // Then it pulls together. Driven by the per-view
        // `.animation(_:value:)` above, not by a transaction here.
        converged = true
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 380 : 980))
        guard !Task.isCancelled else { return }

        // Ignition is two beats, because the flare has to peak before the
        // photograph starts.
        withAnimation(.easeOut(duration: 0.22)) { ignited = true }
        try? await Task.sleep(for: .milliseconds(220))
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.75)) { flareDecay = true }

        // The photograph opens out of the flare, if this story has a frame
        // that clears the showcase bar.
        if let hero = next.hero, !model.isArriving {
            heroAsset = hero
            shownFrames.insert(hero)
            model.noteOnTheGlobe(hero)
            // No spring: an overshooting opacity reads as a flicker.
            withAnimation(.easeInOut(duration: 0.9)) { heroUp = true }
            if !reduceMotion {
                withAnimation(.easeOut(duration: 5.6)) { heroPush = true }
            }
        }

        try? await Task.sleep(for: .milliseconds(next.hero == nil ? 1900 : 4600))
        guard !Task.isCancelled else { return }

        // The photograph goes, and the story's light falls to its own date on
        // the horizon — which is where it stays for the rest of the wait.
        withAnimation(.easeInOut(duration: 0.8)) { heroUp = false }
        withAnimation(
            reduceMotion ? .easeOut(duration: 0.4) : .spring(duration: 1.05, bounce: 0.2)
        ) { lightFell = true }
        try? await Task.sleep(for: .milliseconds(1050))
        guard !Task.isCancelled else { return }

        heroAsset = nil
        markers.append(next.time)
        markerGeneration += 1
        story = nil
        figureDrawn = false
        converged = false
        ignited = false
        flareDecay = false
        lightFell = false
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 1400 : 1000))
    }

    /// One story's turn on the globe: the camera flies to the story's place, the
    /// place flares, the photograph opens and the light falls to its date.
    private func presentOnGlobe(_ next: Story) async {
        story = next
        figureDrawn = false
        converged = false
        ignited = false
        flareDecay = false
        lightFell = false
        heroUp = false
        heroPush = false

        if let place = next.place {
            if reduceMotion {
                globe.cut(toLatitude: place.latitude, longitude: place.longitude)
                try? await Task.sleep(for: .milliseconds(400))
            } else {
                globe.fly(
                    toLatitude: place.latitude, longitude: place.longitude,
                    duration: 1.7
                )
                try? await Task.sleep(for: .milliseconds(1750))
            }
            guard !Task.isCancelled else { return }
            globe.flare(nearLatitude: place.latitude, longitude: place.longitude)
            lastFlownPlace = place
            recentPlaces.insert(place, at: 0)
            if recentPlaces.count > 2 { recentPlaces.removeLast() }
            // The flare belongs to a place, so a story without one has none.
            withAnimation(.easeOut(duration: 0.22)) { ignited = true }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.75)) { flareDecay = true }
        } else {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
        }

        // On the globe a photograph appears only after a flight has arrived at
        // its place.
        let showsHero = next.place != nil ? next.hero : nil
        if let hero = showsHero, !model.isArriving {
            heroAsset = hero
            shownFrames.insert(hero)
            model.noteOnTheGlobe(hero)
            withAnimation(.easeInOut(duration: 0.9)) { heroUp = true }
            if !reduceMotion {
                withAnimation(.easeOut(duration: 5.6)) { heroPush = true }
            }
        }

        try? await Task.sleep(for: .milliseconds(showsHero == nil ? 1700 : 4600))
        guard !Task.isCancelled else { return }

        withAnimation(.easeInOut(duration: 0.9)) { heroUp = false }
        if showsHero != nil {
            // Let the iris settle back into its dot before the light falls.
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
        }
        if next.place != nil {
            withAnimation(
                reduceMotion
                    ? .easeOut(duration: 0.4)
                    : .spring(duration: 1.05, bounce: 0.2)
            ) { lightFell = true }
            try? await Task.sleep(for: .milliseconds(1050))
            guard !Task.isCancelled else { return }
        }

        // The story leaves the stage BEFORE the camera pulls out, so the
        // horizon holds one dot, not a marker and a parked light together.
        heroAsset = nil
        markers.append(next.time)
        markerGeneration += 1
        story = nil
        ignited = false
        flareDecay = false
        lightFell = false
        globe.extinguishFlare()

        if next.place != nil {
            // Every flight ends the same way: a moment's stillness, then straight
            // back out to the overview.
            if reduceMotion {
                // Still mode has no spin to vary the face, so the cut back
                // out keeps supplying it.
                globe.cutToOverview(advancingBy: 30)
            } else {
                try? await Task.sleep(for: .milliseconds(550))
                guard !Task.isCancelled else { return }
                globe.flyToOverview(duration: 1.4)
                try? await Task.sleep(for: .milliseconds(1400))
            }
        }
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 1400 : 500))
    }
}

// MARK: - Sky rendering
