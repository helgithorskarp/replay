import Observation
import QuartzCore
import ReplayCore
import SwiftUI

/// Everything that happens between the first look at the earth and the first
/// post, as one shot that is never cut.
///
/// There is one earth for all of it. This moves the camera, counts, chooses what
/// to show next and, when the feed is ready, lands on its first post. The view
/// only draws what stands here.
@MainActor @Observable
final class Opening {
    @ObservationIgnored let globe = GlobeModel()

    // MARK: What the foot says

    /// How many photographs have been counted. Nil before anybody knows.
    private(set) var number: Int?
    private(set) var noun = ""
    /// "in 38 places", for a few seconds after the count.
    private(set) var places: String?
    /// Whether there is anything under the number yet. One thing at a time.
    private(set) var isStatusShown = false
    /// The number and its words make room while a photograph is open.
    private(set) var isReadoutShown = false
    /// A photograph has been open, and the number has had its time. From here on
    /// only what is going on is said.
    private(set) var hasShownOne = false
    /// How much of the line is full. It never goes back.
    private(set) var line = 0.0
    private(set) var isLineShown = false
    /// Goes up when something lands under the thumb.
    private(set) var ticks = 0

    // MARK: What stands on the earth

    /// A photograph on its way in, open, or on its way out.
    struct Shown: Identifiable {
        let id: String
        let page: PlannedPage
        let caption: DisplayCaption
        var isOpen = false
    }
    private(set) var shown: [Shown] = []
    private(set) var isEarthShown = false
    /// A photograph fills the glass, and the earth behind it spends nothing.
    private(set) var isEarthHidden = false

    // MARK: The landing

    /// From the moment the feed is ready until the first post stands by itself.
    private(set) var isLanding = false
    /// The hole in the earth through which the first post is seen.
    private(set) var isLanded = false
    /// How many marks the line breaks up into.
    private(set) var pages: Int?
    /// The first page of the feed.
    private(set) var landsOn: PlannedPage?

    @ObservationIgnored private var shot: Task<Void, Never>?
    @ObservationIgnored private var isCalm = false
    @ObservationIgnored private var told: Set<String> = []
    @ObservationIgnored private var lately: [Int] = []
    /// How large the library was when it was counted.
    @ObservationIgnored private var surveyed = 0
    @ObservationIgnored private var iconSince = -Double.infinity
    @ObservationIgnored private var openedAt = -Double.infinity
    @ObservationIgnored private var closedAt = -Double.infinity
    /// Waits behind its closed circle for its turn.
    @ObservationIgnored private var next: OpeningPicture?
    @ObservationIgnored private var preparedAt = -Double.infinity
    /// Everything has been looked at since then.
    @ObservationIgnored private var finishingSince: TimeInterval?
    /// The line has been on its last fifth since then, which is a little sooner.
    @ObservationIgnored private var lineFinishingSince: TimeInterval?

    // MARK: Before the wait

    /// Puts the earth on the stage, the reader's own part of the world in front.
    /// Nothing that stands on it or turns it begins before it can be drawn.
    func appear() async {
        // A post opened out of this earth once, and left the hole it came through.
        // Whoever starts over or takes the photographs away sees the earth again, and
        // without the lights of a wait that ended with no feed.
        let isLeftOver = shot == nil && !globe.starPositions.isEmpty
        if !isLanding, isLanded || isLeftOver {
            isLanded = false
            globe.beginAgain()
            globe.show(LibrarySurvey())
            globe.faceTheReader()
        }
        if globe.globeAlpha == 0 {
            globe.faceTheReader()
            globe.globeAlpha = 1
        }
        _ = await Task.detached(priority: .userInitiated) { GlobePainter.shared }.value
        isEarthShown = true
    }

    /// The first time of all the earth comes as the icon, two halves that slide
    /// into one. This stands them apart.
    func waitAsTheIcon(calm: Bool) {
        guard !UserDefaults.standard.bool(forKey: Self.hasArrivedKey) else { return }
        guard !calm else { return UserDefaults.standard.set(true, forKey: Self.hasArrivedKey) }
        globe.halves = 1
        iconSince = now
    }

    /// And this, once in a lifetime, makes them whole.
    func arriveAsTheIcon() async {
        guard globe.halves == 1, !UserDefaults.standard.bool(forKey: Self.hasArrivedKey)
        else { return }
        UserDefaults.standard.set(true, forKey: Self.hasArrivedKey)
        // It has stood since the first moment, and closes when it can be drawn.
        let hold = max(GlobeStage.takingOver, GlobeModel.halvesHold - (now - iconSince))
        globe.joinHalves(after: hold)
        await pause(hold + GlobeModel.halvesClose * 0.7)
        ticks += 1
    }
    static let hasArrivedKey = "replay.earthHasArrived"

    // MARK: The wait

    /// Runs from the moment there is access until the first post stands.
    func start(for model: AppModel, calm: Bool) {
        shot?.cancel()
        begin(calm: calm)
        shot = Task {
            await appear()
            await count(model)
            await tour(model)
            guard model.isArriving, !Task.isCancelled else { return }
            await land(model)
        }
    }

    /// There will be no landing: the wait ended without a feed. The earth stays
    /// for whoever has to say so. The next wait is one of its own, but for the one that was
    /// only broken off.
    func stop(at phase: AppPhase? = nil) {
        if phase == .emptyLibrary { WaitMemory.forget() }
        shot?.cancel()
        shot = nil
        shown = []
        globe.extinguishFlare()
        isEarthHidden = false
        withAnimation(ReplayStyle.reducedMotion) {
            isReadoutShown = false
            isLineShown = false
        }
        if !isCalm { globe.flyToOverview(duration: 1.8) }
    }

    private func begin(calm: Bool) {
        isCalm = calm
        number = nil
        places = nil
        isStatusShown = false
        hasShownOne = false
        shown = []
        told = []
        lately = []
        next = nil
        finishingSince = nil
        lineFinishingSince = nil
        pages = nil
        landsOn = nil
        isLanding = false
        isLanded = false
        isEarthHidden = false
        globe.halves = 0
        globe.beginAgain()
        line = WaitMemory.line
    }

    private func count(_ model: AppModel) async {
        // Known to everybody but the photo library itself within a moment.
        let began = now
        while model.indexedAssets.isEmpty, !model.isArriving, !Task.isCancelled {
            if now - began > 1 { withAnimation(ReplayStyle.reducedMotion) { isReadoutShown = true } }
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard let survey = await survey(model) else { return }
        noun = survey.noun
        globe.show(survey)

        // Counted before, and then the app was closed: it stands at once.
        let isKnown = WaitMemory.counted > 0
        if isCalm {
            // The earth cannot turn, so it goes and comes back turned.
            withAnimation(ReplayStyle.reducedMotion) { isEarthShown = false }
            await pause(IrisMove.fading)
        }
        globe.faceTheLights(atOnce: isCalm || isKnown)
        // To save power it does not swing, and turns there once.
        if globe.still, !isCalm { globe.flyToOverview(duration: 2.2) }
        withAnimation(ReplayStyle.reducedMotion) {
            isEarthShown = true
            isReadoutShown = true
            isLineShown = true
        }
        if isCalm || isKnown || model.isArriving {
            globe.starsShown = .max
            number = survey.total
        } else {
            let count = LibraryCount(total: survey.total)
            let start = now
            while !Task.isCancelled {
                let counted = count.number(at: now - start)
                if counted != number {
                    number = counted
                    globe.starsShown = survey.lights(at: counted)
                }
                if counted >= survey.total { break }
                // Not left half counted, and nobody waits for it either.
                if model.isArriving {
                    finishCount(survey)
                    return await pause(0.4)
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
            ticks += 1
        }
        finishCount(survey)
        if survey.places.count >= 3, !isKnown {
            await rest(0.5, model)
            places = "in \(survey.places.count.formatted()) places"
            await rest(2.6, model)
            places = nil
        }
        isStatusShown = true
        await rest(1.2, model)
    }

    private func survey(_ model: AppModel) async -> LibrarySurvey? {
        surveyed = model.indexedAssets.count
        let records = model.library
        let survey = await Task.detached(priority: .userInitiated) {
            LibrarySurvey(records: records)
        }.value
        return records.isEmpty || Task.isCancelled ? nil : survey
    }

    /// A wait that is taken up again begins with the library as it was, and the phone may
    /// have been asked for all of it since. It is read again within a moment.
    private func countAgain(_ model: AppModel) async {
        guard model.indexedAssets.count != surveyed, !model.isArriving,
              let survey = await survey(model), survey.total != number else { return }
        // The lights have other numbers now, and the next photograph one of the old.
        if let next {
            shown.removeAll { $0.id == next.id }
            told.remove(next.assetID)
            self.next = nil
        }
        lately = []
        if isCalm {
            withAnimation(ReplayStyle.reducedMotion) { isEarthShown = false }
            await pause(IrisMove.fading)
        }
        noun = survey.noun
        globe.beginAgain()
        globe.show(survey)
        if !globe.isTurned { globe.faceTheLights(atOnce: isCalm) }
        withAnimation(ReplayStyle.reducedMotion) { isEarthShown = true }
        finishCount(survey)
    }

    private func finishCount(_ survey: LibrarySurvey) {
        number = survey.total
        globe.starsShown = .max
        WaitMemory.counted = survey.total
    }

    // MARK: From place to place

    /// How long a photograph stands. A phone that saves its battery or is hot
    /// flies less.
    private var stand: Double {
        isCalm ? 3 : PhoneState.isSavingPower || PhoneState.isHot ? 3.6 : 2.2
    }

    private func tour(_ model: AppModel) async {
        while !model.isArriving, !Task.isCancelled {
            await countAgain(model)
            prepare(model)
            // A finger on the earth is not taken away from it.
            if let next, model.isDrawn(next.assetID), !globe.isTurned, !isNearlyDone(model) {
                self.next = nil
                await show(next, model)
            } else {
                await comeBack(model)
            }
        }
    }

    /// Puts the next photograph behind a closed circle, where it is fetched and
    /// drawn while nothing moves. No flight begins before that is done.
    private func prepare(_ model: AppModel) {
        if let next {
            let isComing = model.isDrawn(next.assetID) || now - preparedAt < 4
            let may = mayTell(next, model)
            guard !may || !isComing else { return }
            // The feed opens with it now, or its pixels are somewhere else.
            shown.removeAll { $0.id == next.id }
            if !may { told.remove(next.assetID) }
            self.next = nil
        }
        guard !isNearlyDone(model),
              let picture = OpeningPicture.next(
                  of: model.openingPictures(on: globe), shown: told, lately: lately
              ),
              picture.light != nil || !model.aPlaceIsComing
        else { return }
        told.insert(picture.assetID)
        guard let post = model.openingPost(of: picture),
              let page = model.plannedPages(for: post).first
        else { return }
        var caption = post.caption()
        // It stands over no light, so it names no place either.
        if picture.light == nil { caption.place = nil }
        shown.append(Shown(id: picture.id, page: page, caption: caption))
        next = picture
        preparedAt = now
    }

    private func mayTell(_ picture: OpeningPicture, _ model: AppModel) -> Bool {
        model.formingPosts.contains { $0.id == picture.id }
    }

    /// The feed should be so close that a photograph would be gone again in a
    /// moment. Once it is later than that nobody knows, and the photographs go on.
    private func isNearlyDone(_ model: AppModel) -> Bool {
        guard let finishingSince else { return false }
        let left = 2 * model.rebuildSeconds - (now - finishingSince)
        return left > 0 && left < 1.2 + IrisMove.opening + stand
    }

    /// Nothing to show just now: the words stand again, over the whole earth.
    /// Not for the moment the next photograph needs to be drawn, and later when one
    /// is there: words that come and go at once are a flicker.
    private func comeBack(_ model: AppModel) async {
        if !isReadoutShown, now - closedAt > (next == nil ? 1.2 : 2.4) {
            if !globe.isTurned { globe.flyToOverview(duration: 1.8) }
            withAnimation(ReplayStyle.reducedMotion) { isReadoutShown = true }
        }
        await rest(0.1, model)
    }

    private func show(_ picture: OpeningPicture, _ model: AppModel) async {
        withAnimation(ReplayStyle.reducedMotion) { isReadoutShown = false }
        let isThere = await fly(to: picture.light, in: 1.2, model)
        // The feed may have come to open with it during the flight.
        guard isThere, !model.isArriving, !globe.isTurned, mayTell(picture, model) else {
            globe.extinguishFlare()
            shown.removeAll { $0.id == picture.id }
            // It has not been seen, so it may come again after the finger.
            told.remove(picture.assetID)
            return
        }
        model.noteOnTheGlobe(picture.assetID)
        if let light = picture.light { lately.append(light) }
        setOpen(true, picture.id)
        hasShownOne = true
        openedAt = now
        await rest(IrisMove.opening + 0.3, model)
        isEarthHidden = true
        prepare(model)
        await rest(openedAt + IrisMove.opening + stand - now, model)
        guard !model.isArriving else { return }
        close(picture.id)
        // The camera leaves while the circle still closes on its light.
        await rest(IrisMove.closing * 0.6, model)
    }

    /// False when a finger took the earth meanwhile.
    private func fly(to light: Int?, in seconds: Double, _ model: AppModel) async -> Bool {
        // Without a flight between them the words still go before the photograph
        // comes, and one photograph before the next.
        guard !isCalm else {
            await rest(IrisMove.fading + 0.1, model)
            return true
        }
        guard let light, globe.clusters.indices.contains(light) else {
            // No place: it opens from the whole earth, and out of nobody's light.
            await rest(max(0.5, globe.flyToTheDark(duration: seconds)), model)
            return globe.phase != .touring
        }
        let place = globe.clusters[light]
        globe.fly(toLatitude: place.latitude, longitude: place.longitude, duration: seconds)
        await rest(seconds - 0.2, model)
        globe.flare(nearLatitude: place.latitude, longitude: place.longitude)
        await rest(0.2, model)
        // Not whether it has arrived: the last frame may still be to come.
        return globe.phase != .touring
    }

    private func close(_ id: String) {
        guard shown.contains(where: { $0.id == id && $0.isOpen }) else { return }
        isEarthHidden = false
        closedAt = now
        setOpen(false, id)
        globe.extinguishFlare()
        Task {
            await pause(IrisMove.closing + 0.1)
            shown.removeAll { $0.id == id && !$0.isOpen }
        }
    }

    private func setOpen(_ isOpen: Bool, _ id: String) {
        guard let index = shown.firstIndex(where: { $0.id == id }) else { return }
        shown[index].isOpen = isOpen
    }

    // MARK: The landing

    /// The feed is ready. The camera flies to where its first photograph was
    /// taken, and that photograph, in the feed and no copy of it, opens out of its
    /// light and stays.
    private func land(_ model: AppModel) async {
        // Nobody comes back to the end of it.
        while !model.isSceneActive, !Task.isCancelled { await pause(0.1) }
        let ready = now
        isLanding = true
        globe.isFree = false
        WaitMemory.forget()
        withAnimation(ReplayStyle.reducedMotion) {
            isReadoutShown = false
            isLineShown = true
            line = 1
        }
        // One that is open has a right to be seen.
        if let open = shown.last(where: \.isOpen) {
            await pause(Landing.stand(left: openedAt + IrisMove.opening - now))
            close(open.id)
        }
        shown.removeAll { $0.id == next?.id }
        // The feed is being put behind the earth, and the flight does not begin
        // with the one frame that takes.
        await pause(0.1)

        let first = model.posts.first
        let pages = first.map { model.plannedPages(for: $0) } ?? []
        landsOn = pages.first
        let light = first.flatMap {
            model.light(of: pages.first?.assetIDs ?? [], in: $0, on: globe)
        }
        if isCalm {
            await pause(IrisMove.fading)
        } else if let light, globe.clusters.indices.contains(light) {
            let place = globe.clusters[light]
            let flight = Landing.flight(after: now - ready)
            globe.fly(
                toLatitude: place.latitude, longitude: place.longitude, duration: flight
            )
            await pause(flight - 0.2)
            globe.flare(nearLatitude: place.latitude, longitude: place.longitude)
            await pause(0.2)
        } else {
            await pause(globe.flyToTheDark(duration: Landing.flight(after: now - ready)))
        }
        while !model.isFirstPageDrawn, now - ready < Landing.latest, !Task.isCancelled {
            await pause(0.016)
        }

        self.pages = pages.count
        isLanded = true
        await pause(isCalm ? IrisMove.fading : IrisMove.landed)
        model.land()
        // The feed's own words and marks come in underneath.
        withAnimation(ReplayStyle.reducedMotion) { isLineShown = false }
        // Counted from when the feed has put them there and not from when it was
        // asked to: until its own name stands, the one on top may not go.
        await pause(0.02)
        await pause(0.6)
        isLanding = false
    }

    // MARK: Time

    private var now: TimeInterval { CACurrentMediaTime() }

    /// Waits, but never past the moment the feed is ready.
    private func rest(_ seconds: Double, _ model: AppModel) async {
        let end = now + seconds
        while now < end, !model.isArriving, !Task.isCancelled {
            fillTheLine(model)
            try? await Task.sleep(for: .seconds(min(0.03, max(0.001, end - now))))
        }
    }

    private func fillTheLine(_ model: AppModel) {
        finishingSince = model.isFinishingWait ? finishingSince ?? now : nil
        let looked = model.indexingProgress ?? 0
        // Between the last photograph and the finishing the model arranges what
        // it has seen, and to the reader that is finishing too.
        let isFinishing = model.isFinishingWait || looked >= 0.98
        lineFinishingSince = isFinishing ? lineFinishingSince ?? now : nil
        let part = Self.line(looked: looked, finishing: lineFinishingSince.map { now - $0 })
        // A step that can be seen, not one for every frame.
        guard part >= line + 0.002 else { return }
        line = part
        WaitMemory.line = part
    }

    /// Four fifths of the line are for looking at photographs. The rest is for
    /// putting the feed together, which nobody can count, so it fills slower and
    /// slower and never quite.
    static func line(looked: Double, finishing seconds: Double?) -> Double {
        guard let seconds else { return looked * 0.80 }
        return 0.80 + 0.18 * (1 - exp(-seconds / 6))
    }

    private func pause(_ seconds: Double) async {
        guard seconds > 0 else { return }
        try? await Task.sleep(for: .seconds(seconds))
    }
}

/// How the number runs up: quickly at first, and slower the nearer it comes.
struct LibraryCount {
    let total: Int
    /// A dozen photographs are counted sooner than a hundred thousand.
    var seconds: Double { min(2.6, 0.7 + 0.24 * log2(Double(max(1, total)))) }

    func number(at time: Double) -> Int {
        guard time < seconds else { return total }
        let left = 1 - max(0, time) / seconds
        // Never ahead of its last frame, where the tick is.
        return min(total - 1, Int(Double(total) * (1 - pow(left, 3.2))))
    }
}

/// The feed never waits longer than this for its first post to open.
enum Landing {
    /// After the feed was ready, for a photograph that is late.
    static let latest = 2.0

    /// How much longer an open photograph stands, when it has already stood for
    /// `-left` seconds: half a second is enough to see one.
    static func stand(left: Double) -> Double { min(0.6, max(0, left + 0.5)) }

    static func flight(after spent: Double) -> Double {
        max(0.7, min(1, latest - IrisMove.landed - spent))
    }
}

/// What a wait that was broken off had come to, so that it goes on from there
/// after the app was closed.
enum WaitMemory {
    private static var store: UserDefaults { .standard }

    static var counted: Int {
        get { store.integer(forKey: "replay.wait.counted") }
        set { store.set(newValue, forKey: "replay.wait.counted") }
    }
    /// Written in whole steps, a few dozen times in a wait.
    static var line: Double {
        get { store.double(forKey: "replay.wait.line") }
        set {
            guard newValue >= line + 0.02 else { return }
            store.set(newValue, forKey: "replay.wait.line")
        }
    }

    static func forget() {
        store.removeObject(forKey: "replay.wait.counted")
        store.removeObject(forKey: "replay.wait.line")
    }
}
