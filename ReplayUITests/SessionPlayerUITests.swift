import XCTest

/// Somebody uses the app for five sittings, one a day, and takes photographs in
/// between.
///
/// It walks the real app over an invented library, by touch, through every surface
/// there is and back. What is seen is read from the screen. What sounds and what the
/// feed holds is read from a door that only the mirror has (`SessionDoor`), so this
/// skips anywhere else. Three things are looked at after every step: whether what is
/// heard belongs to what is seen, whether a second tap went anywhere the first did not
/// lead, and whether a new day begins with something new.
final class SessionPlayerUITests: XCTestCase {
    // MARK: What the door says

    private struct Post: Decodable, Equatable {
        let id: String
        let photos: [String]
        let song: String?
        var placed = false
    }

    private struct Feed: Decodable {
        var feed: [Post] = []
        var shelf: [Post] = []
        var loved: [Post] = []
        /// So many posts of the last visit stand above the one this visit opens on.
        var above: Int?
    }

    private struct Now: Decodable {
        var phase = "", sounding: [String] = [], clips: [String] = [], looked = false
        var wanted: String?
        /// The clip that runs on the page in front.
        var front: String?
        /// The earth is in front of that clip, or the app is not on the screen.
        var covered = false, away = false
        var isLoved = false, arriving = false, working = false, whole = false, hidden: [String] = [], visit = 0
    }

    private struct Line: Decodable {
        struct Of<Value: Decodable>: Decodable { let at: Double, now: Value }
        var now: Of<Now>?
        var feed: Of<Feed>?
    }

    private struct Plan: Decodable {
        struct Day: Decodable { let photos: [String], left: Double }
        let days: [Day]
        let videos: [String]
    }

    /// What is on the glass.
    private enum Surface: Equatable, CustomStringConvertible {
        case post(Int), wall, lovedPost(Int), earth, shareMenu, share, menu
        case settings, hidden, message, end, nothing

        var description: String {
            switch self {
            case let .post(at): "post \(at + 1)"
            case let .lovedPost(at): "loved post \(at + 1)"
            case .wall: "the wall"
            case .earth: "the earth"
            case .shareMenu: "the question which to share"
            case .share: "the share sheet"
            case .menu: "the menu"
            case .settings: "Settings"
            case .hidden: "Hidden"
            case .message: "a message"
            case .end: "the last page"
            case .nothing: "nothing known"
            }
        }
    }

    // MARK: What the player remembers

    private let env = ProcessInfo.processInfo.environment
    private var app: XCUIApplication!
    private var now = Now(), feed = Feed(), saidAt = 0.0
    private var readTo: UInt64 = 0
    private var plan = Plan(days: [], videos: [])
    private var sitting = 0, taps = 0
    /// What the last look found, for when it could make nothing of it.
    private var tree = ""

    /// Photographs of every post that was on the glass, of every heart, and deleted.
    /// `old` is what was seen before this day began.
    private var seen: Set<String> = [], old: Set<String> = [], deleted: Set<String> = [], gone: Set<String> = []
    /// Of posts that stood there for a moment after another was hidden: no news, and
    /// nothing that anybody has read either.
    private var glimpsed: Set<String> = []
    private var hearts: [Post] = []
    private var readToday: [Post] = []
    /// How many posts of each day were read to their last page, and how many not.
    private var whole: [Int: Int] = [:], part: [Int: Int] = [:]
    /// Later days have begun, and what was said of a post on one is not said again.
    private var isLaterDay = false, told: Set<String> = []
    private var stand: Post?
    private var frames: [String: CGRect] = [:]

    private var checks = ["A19": 0, "A20": 0]
    private var heard = 0, silent = 0, surfaces: Set<String> = []
    /// Looks at a clip that sounded, and the ways it was left while it did.
    private var clipsHeard = 0, leftSounding: Set<String> = []
    /// Clips that still sound though they are no longer in front, by the door's clock
    /// since when. How long the slowest took, and one that took too long.
    private var clipsLeft: [String: Double] = [:], slowestClip = 0.0, lateClip: Double?
    /// The page of the post in front, and how many it has.
    private var page: (at: Int, of: Int)?
    /// Where the menu was when it was last on the glass.
    private var menu: CGRect?
    private var wrong: [String: [String]] = ["A19": [], "A20": []]
    /// The last post of a row and its song, for two that are the same.
    private var before: (row: String, id: String, song: String)?
    private var began = Date()
    /// The step that is being taken, for when the app is gone in the middle of it.
    private var doing = ""

    override func setUpWithError() throws {
        continueAfterFailure = true
        try XCTSkipUnless(env["PLAYER_DOOR"]?.isEmpty == false, "needs the mirror of parts/player.sh")
        plan = try JSONDecoder().decode(
            Plan.self, from: Data(contentsOf: URL(filePath: (env["PLAYER_LIB"] ?? "") + "/plan.json"))
        )
    }

    // MARK: The five sittings

    func testFiveSittings() throws {
        began = Date()
        open(day: 1)
        try XCTSkipUnless(waitForAPost(180), "no feed in three minutes")
        firstDay()
        for day in 2...5 {
            open(day: day)
            guard waitForAPost(60) else {
                note("A20", "sitting \(day): no post after a minute")
                break
            }
            laterDay(day)
        }
        tell()
    }

    private func firstDay() {
        // The first posts of a feed can still change while it is made.
        for page in 0..<6 {
            step("turned to post \(page + 1)")
            if [0, 2, 3, 5].contains(page) { giveAHeart(byTouch: page == 2) }
            readThePost()
            if page < 5 { app.swipeUp(velocity: .fast) }
        }
        theEarth(gap: 0.15)
        theShareSheet(twice: false)
        lovedAndBack(twice: false)
        // The library is still being looked through meanwhile.
        theClip()
        for _ in 6..<14 where !hasReadEnough {
            app.swipeUp(velocity: .fast)
            step("read on below the clip")
            readThePost()
        }
        waitUntilItRests(75)
        hideAndClose(after: 4, onTheWayBackIn: "in the first sitting")
        tidyUp()
    }

    private func laterDay(_ day: Int) {
        rest()
        isLaterDay = true
        aNewDay("as it opened")
        for page in 0..<14 {
            step("turned to post \(page + 1) on day \(day)")
            if page == day - 2 { giveAHeart(byTouch: day.isMultiple(of: 2)) }
            readThePost()
            // What was taken since is being read behind the feed, and comes in below
            // the reader, who is still at the top.
            if page == 0 {
                waitUntilItRests(30)
                aNewDay("with what was taken since")
            }
            if page == 13 || hasReadEnough { break }
            app.swipeUp(velocity: .fast)
        }
        let gaps = [0.1, 0.22, 0.3, 0.42]
        theEarth(gap: gaps[(day - 2) % 4])
        switch day {
        case 2: theShareSheet(twice: true)
        case 3: settingsAndHidden(twice: true)
        // With a song. With a clip it was left on the first day.
        case 4: leaveAndComeBack()
        default: break
        }
        if day.isMultiple(of: 2) { lovedAndBack(twice: true) }
        // On a busy Mac what was taken since comes in as late as this.
        waitUntilItRests()
        aNewDay("at its end")
        if day == 2 { hideAndClose(after: 0.6, onTheWayBackIn: "on day 2") }
        if day < 5 { tidyUp() }
    }

    // MARK: Opening and closing

    private var held: Set<String> { Set(plan.days.dropFirst(max(0, sitting - 1)).flatMap(\.photos)) }

    /// Day 1 is the first time. `day: nil` is a few minutes later on the same day.
    private func open(day: Int?) {
        if let day { sitting = day }
        app = XCUIApplication()
        app.launchArguments = [
            "-replay.hasTurnedAPage", "YES", "-replay.hasTurnedSideways", "YES",
            "-replay.hasSeenAPlace", "YES", "-replay.hasHeld", "YES",
            "-replay.hasBroughtTheTop", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_GB",
        ]
        app.launchEnvironment = [
            "REPLAY_LIBRARY": env["PLAYER_LIB"] ?? "", "REPLAY_DOOR": env["PLAYER_DOOR"] ?? "",
            "REPLAY_NETWORK": "wifi", "TZ": env["PLAYER_TZ"] ?? "Europe/London",
            "REPLAY_DOOR_LIBRARY": news(hidden: held.union(deleted)),
        ]
        if sitting == 1 { app.launchEnvironment["REPLAY_ACCESS"] = day == 1 ? "ask" : "" }
        if let day, day > 1 {
            readToday = []
            old = seen
            isLaterDay = false
            let away = Date().timeIntervalSince1970 - plan.days[day - 2].left
            app.launchEnvironment["REPLAY_DOOR_AWAY"] = "\(Int(away))"
        }
        before = nil
        clipsLeft = [:]
        doing = "opened the app"
        log("opens")
        app.launch()
        if day == 1 {
            let button = app.buttons["Make my feed"].firstMatch
            if button.waitForExistence(timeout: 90) { button.tap() }
        }
    }

    private func news(hidden: Set<String>) -> String {
        let data = try? JSONSerialization.data(withJSONObject: ["hidden": hidden.sorted()])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// A busy phone now and then hands over an app without one word of what is on its
    /// screen. The app says that it is ready then, and is opened again, once.
    private func waitForAPost(_ seconds: Double) -> Bool {
        var until = Date().addingTimeInterval(seconds)
        var blind: Date?, isSecond = false
        while Date() < until {
            let here = look()
            read()
            let isReady = now.phase == "ready" && !now.arriving
            if case .post = here, isReady {
                usleep(800_000)
                return true
            }
            blind = isReady && here == .nothing ? blind ?? Date() : nil
            if let since = blind, Date().timeIntervalSince(since) > 20, !isSecond {
                log("ready, and nothing can be read from the screen: opened again. \(tree)")
                isSecond = true
                blind = nil
                until = Date().addingTimeInterval(seconds)
                app.terminate()
                sleep(2)
                app.launch()
            }
            usleep(300_000)
        }
        return false
    }

    /// As a person does it: home first, and then out of the row of apps.
    private func close() {
        leaveTheClip("the app closed") { XCUIDevice.shared.press(.home) }
        sleep(2)
        read()
        silence("the app was left")
        app.terminate()
        // An app that is still going cannot be opened.
        sleep(1)
        surfaces.insert("closed")
    }

    // MARK: Steps

    /// Three posts of every day are read to their end and three only in part.
    private var hasReadEnough: Bool { whole[sitting, default: 0] >= 3 && part[sitting, default: 0] >= 3 }

    /// Reads the post in front as somebody does who has time for some posts and not for
    /// others: to its last page, or not that far.
    private func readThePost() {
        guard case let .post(at) = look(), let post = post(at) else { return }
        guard let first = page else { return log("no pages can be counted: \(tree)") }
        // One with a single page is always read whole.
        let isInPart = first.of > 1 && part[sitting, default: 0] < whole[sitting, default: 0]
        let goal = isInPart ? first.of / 2 : first.of
        // The first page has been looked at for a while already.
        usleep(700_000)
        var turns = 0
        while let now = page, now.at < goal, turns < goal + 2 {
            app.swipeLeft(velocity: .fast)
            usleep(1_500_000)
            look()
            turns += 1
        }
        if turns > 0 { step("turned sideways") }
        guard let last = page else { return }
        if last.at == last.of { whole[sitting, default: 0] += 1 } else { part[sitting, default: 0] += 1 }
        log("read post \(at + 1) of \(feed.feed.count) \(last.at == last.of ? "whole" : "in part"): page \(last.at) of \(last.of), \(post.photos.count) photographs")
    }

    private func giveAHeart(byTouch: Bool) {
        guard case let .post(at) = look(), let post = post(at), !isLoved(post) else { return }
        if byTouch {
            middle.doubleTap()
        } else if let heart = frames["Love"] {
            touch(heart)
        }
        sleep(1)
        read()
        guard isLoved(post) else {
            return note("A20", "a heart on post \(at + 1) was not taken")
        }
        hearts.append(post)
        step("gave a heart")
    }

    /// The photograph closes into its light, and opens again. Every tap is made twice.
    private func theEarth(gap: Double) {
        for way in ![1, 3].contains(sitting) ? ["the button"] : ["the button", "the photograph"] {
            guard let from = goAway() else { return }
            arrived([.earth], "went to the earth")
            guard look() == .earth else { return leave(to: from) }
            let loved = lovedIDs
            if way == "the button", let back = frames["Back to the photo"] {
                tapTwice(back, gap)
            } else {
                tapTwice(CGRect(x: app.frame.midX, y: app.frame.height * 0.4, width: 0, height: 0), gap)
            }
            arrived([.post(from)], "came back from the earth by \(way), tapped twice \(gap) s apart")
            sameHearts(loved, "back from the earth by \(way)")
        }
        // And on the way there, where the second tap may turn it round.
        guard ![3, 5].contains(sitting), let from = goAway(gap) else { return }
        arrived([.earth, .post(from)], "went to the earth, tapped twice \(gap) s apart")
        if look() == .earth, let back = frames["Back to the photo"] { touch(back) }
        arrived([.post(from)], "came back from the earth")
    }

    /// Onto the earth from the post in front, or from the next one that has a place.
    private func goAway(_ gap: Double? = nil) -> Int? {
        for _ in 0..<6 {
            guard let at = standing(), let share = frames["Share"] else { return nil }
            if stand?.placed == true {
                let words = CGRect(x: 48, y: share.midY, width: 0, height: 0)
                if let gap { tapTwice(words, gap) } else { touch(words) }
                sleep(1)
                return at
            }
            app.swipeUp(velocity: .fast)
            step("looked for a post with a place")
        }
        return nil
    }

    private func theShareSheet(twice: Bool) {
        guard let at = standing(), let share = frames["Share"] else { return }
        let loved = lovedIDs
        if twice { tapTwice(share, 0.2) } else { touch(share) }
        sleep(2)
        var here = look()
        if here == .post(at) || here == .nothing { sleep(3); here = look() }
        if here == .shareMenu {
            if let this = frames.first(where: { $0.key.hasPrefix("This ") })?.value { touch(this) }
            sleep(5)
        }
        arrived(twice ? [.share, .shareMenu, .post(at)] : [.share], "asked to share")
        for _ in 0..<3 where !isThere([.post(at)], look()) {
            let above = CGRect(x: app.frame.midX, y: app.frame.height * 0.12, width: 0, height: 0)
            if twice { tapTwice(above, 0.2) } else { touch(above) }
            sleep(2)
        }
        arrived([.post(at)], "put the share sheet away")
        sameHearts(loved, "after sharing")
    }

    private func settingsAndHidden(twice: Bool) {
        guard let at = standing() else { return }
        choose("Settings", twice: twice)
        arrived([.settings], "opened Settings\(twice ? " with two taps" : "")")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Hidden photos and posts'")).firstMatch
        if look() == .settings, row.exists {
            row.tap()
            arrived([.hidden], "opened Hidden")
            app.navigationBars.buttons.firstMatch.tap()
            arrived([.settings], "came back from Hidden")
        }
        let close = app.navigationBars.buttons.matching(NSPredicate(format: "label IN {'Close', 'Done'}")).firstMatch
        if close.exists {
            twice ? tapTwice(close.frame, 0.25) : close.tap()
        }
        arrived([.post(at)], "closed Settings\(twice ? " with two taps" : "")")
        leave(to: at)
    }

    private func leaveAndComeBack() {
        guard let at = standing() else { return }
        leaveTheClip("the app left") { XCUIDevice.shared.press(.home) }
        sleep(2)
        read()
        silence("the app was left")
        surfaces.insert("left")
        app.activate()
        sleep(2)
        arrived([.post(at)], "came back to the app")
    }

    private func lovedAndBack(twice: Bool) {
        guard let at = standing() else { return }
        let gap = [0.12, 0.2, 0.3, 0.45][taps % 4]
        choose("Loved", twice: twice)
        // Three or fewer are no wall: the first of them opens at once.
        arrived(feed.loved.count > 3 ? [.wall] : [.lovedPost(0)], "opened Loved\(twice ? " with two taps" : "")")
        everyHeart("in Loved")
        let loved = lovedIDs
        for tile in twice ? [1, 0] : [1] {
            guard look() == .wall else { break }
            let tiles = app.lovedTiles
            guard tiles.count > tile else { break }
            let frame = tiles.element(boundBy: tile).frame
            twice ? tapTwice(frame, gap) : touch(frame)
            arrived([.lovedPost(tile)], "opened a loved post\(twice ? " with two taps" : "")")
            app.swipeUp(velocity: .fast)
            step("turned to the next loved post")
            sameHearts(loved, "in Loved")
            guard case .lovedPost = look(), let close = frames["Close"] else { break }
            twice ? tapTwice(close, gap) : touch(close)
            // Two taps on the way out may go two steps out, and nowhere else.
            arrived(twice ? [.wall, .post(at)] : [.wall], "left a loved post\(twice ? " with two taps" : "")")
        }
        if look() != .post(at), let close = frames["Close"] {
            twice ? tapTwice(close, gap) : touch(close)
        }
        arrived([.post(at)], "closed Loved\(twice ? " with two taps" : "")")
        leave(to: at)
    }

    /// A clip is asked for its sound, and left in every way there is while it sounds.
    private func theClip() {
        guard let at = findAClip() else { return log("no clip in \(feed.feed.count) posts") }
        touch(CGRect(origin: middle.screenPoint, size: .zero))
        step("asked to hear a clip")
        leaveTheClip("the next post") { app.swipeUp(velocity: .fast) }
        step("turned to the post after the clip")
        app.swipeDown(velocity: .fast)
        guard turnToTheClip(), standing() != nil else { return }
        step("came back to the clip")
        if stand?.placed == true, let share = frames["Share"] {
            leaveTheClip("the earth") { touch(CGRect(x: 48, y: share.midY, width: 0, height: 0)) }
            sleep(1)
            arrived([.earth], "went to the earth from a clip")
            if let back = frames["Back to the photo"] { touch(back) }
            arrived([.post(at)], "came back from the earth to the clip")
        }
        lovedFromTheClip(at)
        leaveAndComeBack()
    }

    /// On a clip a tap is for its sound and brings the top for a moment: once off, once
    /// on again, and to the menu before the top has gone.
    private func lovedFromTheClip(_ at: Int) {
        guard let menu, standing() != nil else { return }
        let photograph = middle.screenPoint
        var hand = Fingers()
        hand.tap(photograph.x, photograph.y)
        hand.tap(photograph.x, photograph.y, after: 0.9)
        hand.tap(menu.midX, menu.midY, after: 0.7)
        hand.play()
        let button = app.buttons["Loved"].firstMatch
        guard button.waitForExistence(timeout: 4) else { return leave(to: at) }
        usleep(700_000)
        leaveTheClip("Loved") { button.tap() }
        arrived(feed.loved.count > 3 ? [.wall] : [.lovedPost(0)], "opened Loved from a clip")
        if let close = frames["Close"] { touch(close) }
        arrived([.post(at)], "closed Loved over the clip")
    }

    /// Down the feed to the next post with a clip, and in it to the clip.
    private func findAClip() -> Int? {
        let films = Set(plan.videos)
        for _ in 0..<6 {
            guard case let .post(at) = look() else { return nil }
            read()
            guard let next = feed.feed.indices.first(where: {
                $0 >= at && !films.isDisjoint(with: feed.feed[$0].photos)
            }) else { return nil }
            for post in feed.feed[at..<next] { glimpsed.formUnion(post.photos) }
            for _ in at..<next { app.swipeUp(velocity: .fast) }
            // Those in between were not looked at, so nobody knows the song before this one.
            before = nil
            guard case .post(next) = look() else { continue }
            if turnToTheClip() { return next }
            app.swipeUp(velocity: .fast)
        }
        return nil
    }

    private func turnToTheClip() -> Bool {
        guard case let .post(at) = look(), let post = post(at) else { return false }
        for _ in post.photos {
            rest()
            if let front = now.front, post.photos.contains(front) { return true }
            app.swipeLeft(velocity: .fast)
        }
        return false
    }

    private func leaveTheClip(_ way: String, _ go: () -> Void) {
        read()
        let sounds = !now.clips.isEmpty
        go()
        if sounds { leftSounding.insert(way) }
    }

    /// The post on the glass is hidden and the app closed, at once or a while later. It
    /// opens beside it.
    private func hideAndClose(after seconds: Double, onTheWayBackIn when: String) {
        guard case let .post(at) = look(), let post = post(at) else { return }
        let row = feed.feed
        let hiddenBefore = now.hidden.count
        choose("Hide this post", twice: false)
        usleep(UInt32(seconds * 1_000_000))
        read()
        guard now.hidden.contains(post.id) else {
            return note("A20", "\(when): hiding post \(at + 1) did nothing")
        }
        checks["A20", default: 0] += 1
        if now.hidden.count != hiddenBefore + 1 {
            note("A20", "\(when): \(now.hidden.count - hiddenBefore) posts hidden by one choice")
        }
        if seconds > 3 { step("hid a post") }
        close()
        if let next = self.post(at) { glimpsed.formUnion(next.photos) }
        gone.formUnion(post.photos)
        open(day: nil)
        guard waitForAPost(60) else { return note("A20", "\(when): no post after closing") }
        rest()
        guard case let .post(here) = look(), let opened = self.post(here) else { return }
        checks["A20", default: 0] += 1
        // The posts that stood nearest, as many as a new post may push in between.
        let near = Set(row[max(0, at - 2)...min(row.count - 1, at + 2)].map(\.id))
        if !near.contains(opened.id) || here == 0 && at > 2 {
            note("A20", "\(when): hid post \(at + 1) and closed after \(seconds) s, opened at post \(here + 1)")
        }
        step("opened again after hiding")
        everyHeart("after closing")
    }

    /// Between two sittings most photographs of some posts that were read are deleted.
    private func tidyUp() {
        close()
        let kept = Set(hearts.flatMap(\.photos)), films = Set(plan.videos)
        let several = readToday.filter {
            $0.photos.count > 2 && kept.isDisjoint(with: $0.photos) && films.isDisjoint(with: $0.photos)
                && gone.isDisjoint(with: $0.photos)
        }
        for (post, left) in zip(several.reversed(), [1, 2, 1, 2]) {
            deleted.formUnion(post.photos.dropFirst(left))
            log("deletes all but \(left) of \(post.photos.count) photographs of a post that was read")
        }
    }

    // MARK: What must hold

    /// Among the first twelve posts, from the one the visit opens on, nothing was read before
    /// today and nothing is left of what was, as long as there is something else. What was
    /// read in the visit before stands above them.
    private func aNewDay(_ when: String) {
        read()
        let row = Array(feed.feed.dropFirst(feed.above ?? 0))
        func isOld(_ post: Post) -> Bool {
            post.photos.count { old.contains($0) } * 2 >= post.photos.count
        }
        checks["A20", default: 0] += 1
        guard let unread = row.lastIndex(where: { !isOld($0) && glimpsed.isDisjoint(with: $0.photos) }) else { return }
        for (at, post) in row.prefix(12).enumerated() where at < unread && isOld(post) {
            // What was read this morning is read, whatever stands before it.
            if readToday.contains(where: { $0.id == post.id }) || !told.insert("\(sitting) \(post.id)").inserted { continue }
            let known = post.photos.count { old.contains($0) }
            note("A20", "day \(sitting), \(when): post \(at + 1) was read before (\(known) of its \(post.photos.count) photographs), and \(row.count { !isOld($0) }) were not"
                + (now.whole ? "" : " (the library was not looked through yet)"))
        }
    }

    private func everyHeart(_ when: String) {
        read()
        checks["A20", default: 0] += 1
        for heart in hearts {
            let left = Set(heart.photos).subtracting(deleted)
            guard !left.isEmpty, !feed.loved.contains(where: { left.isSubset(of: $0.photos) }) else { continue }
            note("A20", "day \(sitting), \(when): a heart is gone")
        }
    }

    private var lovedIDs: [String] { feed.loved.map(\.id) }

    private func sameHearts(_ were: [String], _ when: String) {
        read()
        if lovedIDs != were { note("A20", "\(when): the hearts went from \(were.count) to \(lovedIDs.count)") }
    }

    /// A post is where it was when it is the same one: more can have come before it.
    private func isThere(_ allowed: [Surface], _ here: Surface) -> Bool {
        guard case let .post(at) = here else { return allowed.contains(here) }
        return allowed.contains { if case .post = $0 { true } else { false } } && post(at)?.id == stand?.id
    }

    /// The post in front, which is where every way back has to lead.
    private func standing() -> Int? {
        guard case let .post(at) = look(), let post = post(at) else { return nil }
        stand = post
        return at
    }

    /// Only one of these may be on the glass now.
    private func arrived(_ allowed: [Surface], _ what: String) {
        let here = step(what)
        checks["A20", default: 0] += 1
        guard !isThere(allowed, here) else { return }
        note("A20", "\(what): \(here) instead of \(allowed.map(\.description).joined(separator: " or "))")
        if let first = allowed.last, case let .post(at) = first { leave(to: at) }
    }

    /// Nothing moves any more, and what is heard belongs to what is seen.
    @discardableResult private func step(_ what: String) -> Surface {
        doing = what
        rest()
        let here = look()
        read()
        if here == .nothing { log("nothing known: \(tree)") }
        log("\(what) -> \(here), sounding \(now.sounding), clip \(!now.clips.isEmpty)")
        guard now.looked else {
            note("A19", "\(what): the players cannot be looked at")
            return here
        }
        checks["A19", default: 0] += 1
        clipsEnd(what)
        // What was taken since can come in at any step of a later day.
        if isLaterDay { aNewDay(what) }
        switch here {
        case let .post(at):
            surfaces.insert("feed")
            guard let post = post(at) else { return here }
            remember(post)
            belongs(to: post, in: "feed", what)
        case let .lovedPost(at):
            surfaces.insert("loved post")
            guard feed.shelf.indices.contains(at) else { return here }
            belongs(to: feed.shelf[at], in: "loved", what)
        case .wall:
            surfaces.insert("Loved")
            before = nil
            silence(what)
        case .earth, .share, .settings, .hidden:
            surfaces.insert("\(here)")
            // The post beneath is still the one that plays, or nothing does.
            if let post = readToday.last { belongs(to: post, in: "feed", what) }
            // Its clip stands still while the earth is in front of it.
            if here == .earth, !now.clips.isEmpty { note("A19", "\(what): the clip beneath is still heard") }
        default:
            break
        }
        return here
    }

    private func belongs(to post: Post, in row: String, _ what: String) {
        // The feed can have moved on around it, and its song with it.
        func song() -> String? {
            (row == "feed" ? feed.feed.first { $0.id == post.id } : nil)?.song ?? post.song
        }
        func isAnother() -> Bool { now.sounding.contains { $0 != song() } }
        func isAnotherClip() -> Bool { now.clips.contains { $0 != now.front || !post.photos.contains($0) } }
        wait { isAnother() }
        if isAnother() { note("A19", "\(what): the song of another post is heard") }
        if isAnotherClip() { note("A19", "\(what): a clip that is not in front is heard") }
        if !now.clips.isEmpty && !isAnotherClip() { clipsHeard += 1 }
        if now.sounding.isEmpty && now.clips.isEmpty { silent += 1 } else { heard += 1 }
        guard let song = song() else { return }
        if let before, before.row == row, before.id != post.id, before.song == song {
            note("A19", "\(what): the same song twice in a row")
        }
        before = (row, post.id, song)
    }

    /// On a busy Mac one song goes over into the next a little late.
    private func wait(while isWrong: () -> Bool) {
        let since = Date()
        while isWrong(), Date().timeIntervalSince(since) < 3 {
            usleep(200_000)
            read()
        }
    }

    /// A clip may sound for one second after it was left, by the door's own clock.
    private func clipsEnd(_ what: String) {
        while let left = clipsLeft.values.min(), Date().timeIntervalSince1970 - left < 3.5 {
            usleep(100_000)
            read()
        }
        if let late = lateClip { note("A19", "\(what): a clip was heard for \(String(format: "%.1f", late)) s after it was left") }
        if !clipsLeft.isEmpty { note("A19", "\(what): a clip is still heard after it was left") }
        lateClip = nil
    }

    private func follow(_ now: Now, _ at: Double) {
        func isInFront(_ clip: String) -> Bool { clip == now.front && !now.covered && !now.away }
        for clip in now.clips where !isInFront(clip) && clipsLeft[clip] == nil { clipsLeft[clip] = at }
        for (clip, left) in clipsLeft where !now.clips.contains(clip) || isInFront(clip) {
            slowestClip = max(slowestClip, at - left)
            if at - left > 1 { lateClip = max(lateClip ?? 0, at - left) }
            clipsLeft[clip] = nil
        }
    }

    private func silence(_ what: String) {
        doing = what
        endIfTheAppIsGone()
        checks["A19", default: 0] += 1
        clipsEnd(what)
        wait { !now.sounding.isEmpty }
        if !now.sounding.isEmpty || !now.clips.isEmpty { note("A19", "\(what): something is still heard") }
    }

    /// An app that is gone is no fault of the feed: one line says so, and the walk is over
    /// without a word on any alarm. `parts/player.sh` asks for a second one then.
    private func endIfTheAppIsGone(_ error: String = "") {
        guard app.state == .notRunning || error.contains("Lost connection to the application") else { return }
        let time = Date().formatted(Date.FormatStyle(date: .omitted, time: .standard, locale: Locale(identifier: "en_GB")))
        log("THE APP WAS GONE at \(doing), \(time)")
        continueAfterFailure = false
        XCTFail("the app was gone at \(doing)")
    }

    private func note(_ alarm: String, _ what: String) {
        endIfTheAppIsGone()
        log("\(alarm) RED \(what)")
        guard wrong[alarm]?.contains(what) != true else { return }
        wrong[alarm, default: []].append(what)
        shoot("\(alarm)-\(wrong[alarm]?.count ?? 0)")
    }

    /// One line for each alarm, whatever became of the sittings.
    private func tell() {
        let took = Int(Date().timeIntervalSince(began))
        for (alarm, what) in [
            ("A19", "\(checks["A19"] ?? 0) looks on \(surfaces.count) surfaces, heard on \(heard), silent on \(silent), a clip heard on \(clipsHeard) and left while it sounded for \(leftSounding.isEmpty ? "nothing" : leftSounding.sorted().joined(separator: ", ")), silent at most \(String(format: "%.2f", slowestClip)) s later"),
            ("A20", "\(checks["A20"] ?? 0) looks in \(sitting) sittings, \(taps) second taps, \(hearts.count) hearts, \(seen.count) photographs seen, posts read whole and in part on each day \((1...5).map { "\(whole[$0, default: 0])+\(part[$0, default: 0])" }.joined(separator: " "))"),
        ] {
            let faults = wrong[alarm] ?? []
            // A player that hears nothing or gets nowhere has proved nothing.
            let counts = alarm == "A19"
                ? heard >= 10 && surfaces.count >= 9 && clipsHeard > 0
                    && leftSounding.isSuperset(of: ["the next post", "the earth", "Loved", "the app left"])
                : sitting == 5 && taps >= 12
                    && (1...5).allSatisfy { whole[$0, default: 0] >= 3 && part[$0, default: 0] >= 3 }
            let state = !faults.isEmpty ? "red" : counts ? "green" : "white"
            say("MACHINE \(alarm) \(state) | \(faults.isEmpty ? "" : "\(faults.count) faults: \(faults.prefix(8).joined(separator: "; ")). ")\(what), \(took) s")
            for fault in faults { XCTFail("\(alarm): \(fault)") }
        }
    }

    // MARK: Hands

    private var middle: XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)) }

    private func touch(_ frame: CGRect) {
        var hand = Fingers()
        hand.tap(frame.midX, frame.midY)
        hand.play()
    }

    /// The same place again, before anything has come to rest.
    private func tapTwice(_ frame: CGRect, _ gap: Double) {
        taps += 1
        var hand = Fingers()
        hand.tap(frame.midX, frame.midY)
        hand.tap(frame.midX, frame.midY, after: gap)
        hand.play()
    }

    private func choose(_ name: String, twice: Bool) {
        app.bringTheTop()
        app.buttons["Menu"].firstMatch.tap()
        let button = app.buttons[name].firstMatch
        guard button.waitForExistence(timeout: 4) else { return }
        // A menu is still growing when its buttons can be found.
        usleep(700_000)
        twice ? tapTwice(button.frame, 0.2) : button.tap()
    }

    /// Out of whatever is open, so that one fault does not become ten.
    private func leave(to at: Int) {
        for _ in 0..<4 {
            switch look() {
            case .post, .nothing, .end: return
            case .earth: frames["Back to the photo"].map(touch)
            case .menu, .shareMenu: touch(CGRect(x: 60, y: app.frame.height * 0.75, width: 0, height: 0))
            case .share: touch(CGRect(x: app.frame.midX, y: app.frame.height * 0.12, width: 0, height: 0))
            case .hidden: app.navigationBars.buttons.firstMatch.tap()
            case .message: app.alerts.buttons.firstMatch.tap()
            case .settings, .wall, .lovedPost:
                app.buttons.matching(NSPredicate(format: "label IN {'Close', 'Done'}")).firstMatch.tap()
            }
            sleep(2)
        }
    }

    // MARK: Eyes and ears

    private func post(_ at: Int) -> Post? {
        read()
        return feed.feed.indices.contains(at) ? feed.feed[at] : nil
    }

    private func isLoved(_ post: Post) -> Bool { lovedIDs.contains(post.id) }

    private func remember(_ post: Post) {
        seen.formUnion(post.photos)
        readToday.removeAll { $0.id == post.id }
        readToday.append(post)
    }

    @discardableResult private func look() -> Surface {
        frames = [:]
        page = nil
        let top: XCUIElementSnapshot
        do { top = try app.snapshot() } catch {
            tree = "\(error)"
            endIfTheAppIsGone(tree)
            return .nothing
        }
        var elements = 0, pages: [String] = []
        defer { tree = "\(elements) elements, pages \(pages)" }
        var ids: Set<String> = [], bars: Set<String> = [], isAlert = false, tiles = 0
        var posts: [(Int, CGRect)] = [], loved: [(Int, CGRect)] = [], isEnd = false
        var nearest = CGFloat.infinity
        let screen = top.frame
        func walk(_ one: XCUIElementSnapshot) {
            ids.insert(one.identifier)
            elements += 1
            if one.identifier.contains("-page-") || one.identifier.hasPrefix("post-") { pages.append("\(one.identifier) \(one.frame)") }
            // A picture can be larger than the glass and stand to one side of it.
            if one.identifier == "post-photo" || one.identifier == "post-carousel",
               one.frame.contains(CGPoint(x: screen.midX, y: screen.midY)),
               abs(one.frame.midY - screen.midY) < nearest {
                nearest = abs(one.frame.midY - screen.midY)
                let numbers = ((one.value as? String) ?? "").split(separator: " ").compactMap { Int($0) }
                page = numbers.count == 2 ? (numbers[0], numbers[1]) : (1, 1)
            }
            if one.elementType == .navigationBar { bars.insert(one.identifier) }
            if one.elementType == .alert, one.label.isEmpty == false { isAlert = true }
            let isInFront = abs(one.frame.midY - screen.midY) < screen.height / 2 - 2
            if one.elementType == .button || one.elementType == .popUpButton {
                // The one that can be reached last lies on top.
                if one.frame.width > 1, isInFront { frames[one.label] = one.frame }
                if one.label == "Menu", one.frame.width > 1, isInFront { menu = one.frame }
                if one.label.range(of: "[0-9] (photo|video)s?$", options: .regularExpression) != nil { tiles += 1 }
            }
            // A page can be a little taller than the glass.
            if one.frame.height > screen.height * 0.8, abs(one.frame.midY - screen.midY) < 40 {
                if let at = number(one.identifier, "feed-page-") { posts.append((at, one.frame)) }
                if let at = number(one.identifier, "loved-page-") { loved.append((at, one.frame)) }
                if one.identifier == "feed-page-fin" || one.identifier == "feed-page-loading-more" { isEnd = true }
            }
            one.children.forEach(walk)
        }
        walk(top)
        if ids.contains("ActivityListView") { return .share }
        if bars.contains("Hidden") { return .hidden }
        if bars.contains("Settings") { return .settings }
        if frames["Hide this post"] != nil { return .menu }
        if frames.keys.contains(where: { $0.hasPrefix("All ") || $0.hasPrefix("This post, ") }),
           frames.keys.contains(where: { $0.hasPrefix("This ") }) { return .shareMenu }
        if frames["Back to the photo"] != nil { return .earth }
        if let at = loved.first?.0 { return .lovedPost(at) }
        read()
        if now.isLoved { return .wall }
        if isAlert { return .message }
        if let at = posts.first?.0 { return .post(at) }
        return isEnd ? .end : .nothing
    }

    private func number(_ id: String, _ prefix: String) -> Int? {
        id.hasPrefix(prefix) ? Int(id.dropFirst(prefix.count)) : nil
    }

    /// Everything the door has written since the last look.
    private func read() {
        guard let path = env["PLAYER_DOOR"], let file = FileHandle(forReadingAtPath: path) else { return }
        defer { try? file.close() }
        try? file.seek(toOffset: readTo)
        guard let data = try? file.readToEnd(), let end = data.lastIndex(of: 10) else { return }
        readTo += UInt64(end - data.startIndex + 1)
        for line in data[...end].split(separator: 10) {
            guard let line = try? JSONDecoder().decode(Line.self, from: line) else { continue }
            if let said = line.now { now = said.now; saidAt = said.at; follow(now, saidAt) }
            if let said = line.feed { feed = said.now }
        }
    }

    /// A song begins when a page has rested, and one that ends takes its time.
    private func rest() {
        let since = Date()
        usleep(1_100_000)
        while Date().timeIntervalSince(since) < 7 {
            read()
            if Date().timeIntervalSince1970 - saidAt > 0.9 { return }
            usleep(150_000)
        }
    }

    /// The feed is whole, and nothing is being put into it.
    private func waitUntilItRests(_ seconds: Double = 20) {
        let since = Date()
        var quiet = Date()
        while Date().timeIntervalSince(since) < seconds {
            read()
            if now.working || !now.whole { quiet = Date() }
            if Date().timeIntervalSince(quiet) > 3 { return }
            usleep(300_000)
        }
        log("still working after \(Int(seconds)) s")
    }

    private func shoot(_ name: String) {
        guard let out = env["PLAYER_OUT"],
              let data = XCUIScreen.main.screenshot().image.jpegData(compressionQuality: 0.7) else { return }
        try? data.write(to: URL(filePath: "\(out)/\(name).jpg"))
    }

    private func log(_ what: String) { say(String(format: "%4.0f s  day %d  ", Date().timeIntervalSince(began), sitting) + what) }

    private func say(_ line: String) {
        guard let out = env["PLAYER_OUT"] else { return print(line) }
        let path = out + "/player.log"
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        guard let file = FileHandle(forWritingAtPath: path) else { return }
        file.seekToEndOfFile()
        file.write(Data((line + "\n").utf8))
        try? file.close()
    }
}
