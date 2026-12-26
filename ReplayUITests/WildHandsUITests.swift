import XCTest

/// A two-year-old and somebody in a hurry, with the phone in their hands.
///
/// Every burst is a handful of gestures that do not wait for the app. After each
/// one the screen has a moment to come to rest, and then what must always hold is
/// looked at. The dice are fixed: `WILD_SEED` plays another evening, `WILD_BURSTS`
/// a longer one, and `WILD_ARGS` are launch arguments, for the largest text size.
final class WildHandsUITests: XCTestCase {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func roll(_ range: ClosedRange<Double>) -> Double { .random(in: range, using: &self) }
        mutating func happens(_ chance: Double) -> Bool { roll(0...1) < chance }
    }

    private struct Thing {
        let type: XCUIElement.ElementType
        let id, label: String
        let frame: CGRect
        var isButton: Bool { type == .button || type == .popUpButton }
    }

    private let env = ProcessInfo.processInfo.environment
    private var app: XCUIApplication!
    private var dice = Dice(state: 0)
    private var story: [String] = []

    override func setUp() { continueAfterFailure = true }

    func testATwoYearOld() { play("two years old", seed: 2, burst: toddler) }
    func testAnImpatientAdult() { play("in a hurry", seed: 40, burst: adult) }

    private func play(_ who: String, seed: UInt64, burst: ([Thing]) -> Fingers) {
        dice.state = env["WILD_SEED"].flatMap(UInt64.init) ?? seed
        app = XCUIApplication()
        app.launchArguments = ["-replay.resumePostID", ""]
            + (env["WILD_ARGS"]?.components(separatedBy: " ") ?? [])
        app.launch()
        XCTAssertTrue(app.otherElements["feed-page-0"].waitForExistence(timeout: 90), "no feed")
        var covered = 0, failures = 0
        for number in 1...(env["WILD_BURSTS"].flatMap(Int.init) ?? 40) {
            let things = look()
            let hands = burst(things)
            story.append(hands.paths.map { path in
                let a = path[0], b = path[path.count - 1]
                return String(format: "%.2f-%.2fs (%.0f,%.0f)>(%.0f,%.0f)", a.at, b.at, a.x, a.y, b.x, b.y)
            }.joined(separator: " "))
            hands.play()
            if app.state == .notRunning || app.state == .unknown {
                tell("\(who), burst \(number): the app ended")
                return
            }
            if app.state != .runningForeground { app.activate(); sleep(1) }
            // A moment to come to rest, and then all of it has to be right.
            var wrong: [String] = [], waited = 0.0
            let since = Date()
            repeat {
                usleep(300_000)
                wrong = faults(in: look())
                waited = Date().timeIntervalSince(since)
            } while !wrong.isEmpty && waited < 6
            if !wrong.isEmpty {
                failures += 1
                tell("\(who), burst \(number): \(wrong.joined(separator: "; "))")
                // The same fault again and again says nothing new.
                if failures > 3 { return }
                app.terminate(); app.launch()
                _ = app.otherElements["feed-page-0"].waitForExistence(timeout: 60)
            }
            // Nobody stays in a sheet for ever.
            covered = isCovered(look()) ? covered + 1 : 0
            if covered > 3 { leave(); covered = 0 }
        }
    }

    private func tell(_ what: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.lifetime = .keepAlways
        add(picture)
        if let folder = env["TOUR_OUT"] {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(
                to: URL(fileURLWithPath: folder + "/wild-\(dice.state % 100_000).png")
            )
        }
        XCTFail(what + "\nplayed before it:\n" + story.suffix(4).joined(separator: "\n"))
    }

    // MARK: What a hand does

    private var width: Double { Double(app.frame.width) }
    private var height: Double { Double(app.frame.height) }

    /// Anywhere, anything, sometimes with both hands.
    private func toddler(_: [Thing]) -> Fingers {
        var hands = Fingers()
        let w = width, h = height
        func somewhere() -> (Double, Double) {
            // Not from the edge, where the system takes the finger for itself.
            (dice.roll(2...(w - 2)), dice.roll(30...(h - 26)))
        }
        for _ in 0..<Int(dice.roll(3...9)) {
            // Sometimes before the last one has let go.
            let pause = dice.happens(0.25) ? -dice.roll(0...0.3) : dice.roll(0.02...0.5)
            let here = somewhere()
            switch dice.roll(0...1) {
            case ..<0.3: hands.tap(here.0, here.1, after: pause, for: dice.roll(0.02...0.2))
            case ..<0.42:
                hands.tap(here.0, here.1, after: pause)
                hands.tap(here.0 + dice.roll(-15...15), here.1, after: dice.roll(0.04...0.25))
            case ..<0.52: hands.tap(here.0, here.1, after: pause, for: dice.roll(0.35...1.4))
            case ..<0.8: hands.drag(from: here, to: somewhere(), after: pause, for: dice.roll(0.05...0.9))
            case ..<0.9:
                // Begun, thought better of, and let go.
                let there = (min(w - 2, max(2, here.0 + dice.roll(-90...90))),
                             min(h - 26, max(30, here.1 + dice.roll(-190...190))))
                hands.drag(from: here, to: there, after: pause, for: dice.roll(0.1...0.5), resting: dice.roll(0...0.7))
            default:
                let begins = hands.end + abs(pause), time = dice.roll(0.1...0.8)
                hands.put(from: here, to: somewhere(), at: begins, for: time)
                hands.put(from: somewhere(), to: somewhere(), at: begins + dice.roll(0...0.2), for: time)
            }
        }
        return hands
    }

    /// Knows what they want, and never waits for it.
    private func adult(_ things: [Thing]) -> Fingers {
        var hands = Fingers()
        let w = width, h = height
        let buttons = things.filter {
            $0.isButton && $0.frame.width > 8 && !Self.leavesTheApp($0.label)
                && $0.frame.midX > 0 && $0.frame.midX < w && $0.frame.midY > 20 && $0.frame.midY < h - 20
        }
        for _ in 0..<Int(dice.roll(2...7)) {
            let pause = dice.roll(0.03...0.45), x = w * dice.roll(0.25...0.75)
            switch dice.roll(0...1) {
            case ..<0.45:
                guard let button = buttons.randomElement(using: &dice) else { continue }
                for _ in 0..<(dice.happens(0.3) ? 2 : 1) {
                    hands.tap(button.frame.midX, button.frame.midY, after: dice.roll(0.05...0.4))
                }
            case ..<0.68: hands.drag(from: (x, h * 0.72), to: (x + 8, h * dice.roll(0.15...0.5)), after: pause, for: dice.roll(0.05...0.2))
            case ..<0.8: hands.drag(from: (x, h * 0.3), to: (x - 8, h * dice.roll(0.5...0.85)), after: pause, for: dice.roll(0.05...0.2))
            case ..<0.92:
                let left = dice.happens(0.7)
                hands.drag(from: (w * (left ? 0.85 : 0.15), h * 0.5), to: (w * (left ? 0.15 : 0.85), h * 0.52), after: pause, for: dice.roll(0.05...0.25))
            default:
                hands.tap(x, h * 0.45, after: pause)
                if dice.happens(0.6) { hands.tap(x, h * 0.45, after: 0.09) }
            }
        }
        return hands
    }

    private static func leavesTheApp(_ label: String) -> Bool {
        ["Open Settings", "Contact", "Start over", "Never show", "Show all again"]
            .contains { label.hasPrefix($0) }
    }

    // MARK: What must hold

    private func look() -> [Thing] {
        guard let top = try? app.snapshot() else { return [] }
        var things: [Thing] = []
        func walk(_ one: XCUIElementSnapshot) {
            things.append(Thing(type: one.elementType, id: one.identifier, label: one.label, frame: one.frame))
            one.children.forEach(walk)
        }
        walk(top)
        return things
    }

    private func isCovered(_ things: [Thing]) -> Bool {
        things.contains {
            // Loved is a modal container, which is an alert to the runner.
            [.sheet, .alert, .navigationBar, .menu].contains($0.type)
                || $0.id == "ActivityListView" || $0.id.hasPrefix("PopoverDismiss")
                || ["Hide this post", "This photo", "This video", "This page"].contains($0.label)
        }
    }

    private func faults(in things: [Thing]) -> [String] {
        guard app.state == .runningForeground else { return ["not in front"] }
        guard !things.isEmpty else { return ["nothing can be read from the screen"] }
        var wrong: [String] = []
        if things.count(where: { $0.type == .sheet }) > 1 { wrong.append("two sheets") }
        if isCovered(things) { return wrong }
        let screen = CGRect(x: 0, y: 0, width: width, height: height)
        // A tap on the words has closed the photograph into its light on the earth.
        // There is one way back, and nothing to love or to share meanwhile.
        let ways = things.count { $0.isButton && $0.label == "Back to the photo" }
        if ways > 0 {
            if ways > 1 { wrong.append("\(ways) earths") }
            let left = things.filter {
                $0.isButton && ["Love", "Remove from Loved", "Share"].contains($0.label)
            }
            if !left.isEmpty { wrong.append("\(left.map(\.label)) over the earth") }
            return wrong
        }
        // The feed was there before the first burst, and no hand can take it away.
        let all = things.filter { $0.id.hasPrefix("feed-page-") && $0.frame.height > screen.height * 0.8 }
        let pages = all.filter { abs($0.frame.midY - screen.midY) < screen.height / 2 - 2 }
        guard pages.count == 1, let page = pages.first else {
            return wrong + ["\(pages.count) posts on screen: \(pages.map(\.id))"]
        }
        if abs(page.frame.midY - screen.midY) > 2 {
            wrong.append("\(page.id) rests \(Int(page.frame.midY - screen.midY)) points away")
        }
        let line = height - (height < width * 2 ? 48 : 72)
        func inTheFoot(_ labels: Set<String>) -> [Thing] {
            things.filter { $0.isButton && labels.contains($0.label) && $0.frame.midY > screen.height / 2 }
        }
        let hearts = inTheFoot(["Love", "Remove from Loved"])
        let shares = inTheFoot(["Share", "Cancel sharing"])
        guard Int(page.id.dropFirst("feed-page-".count)) != nil else {
            if !hearts.isEmpty { wrong.append("a heart on \(page.id)") }
            return wrong
        }
        for (name, found, x) in [("heart", hearts, width - 87), ("share", shares, width - 41)] {
            guard found.count == 1, let one = found.first else {
                wrong.append("\(found.count) times the \(name)")
                continue
            }
            if abs(one.frame.midX - x) > 3 || abs(one.frame.midY - line) > 3 {
                wrong.append("the \(name) stands at \(one.frame)")
            }
        }
        // The number that VoiceOver says is the page they are on. The frame of a
        // post is as large as its pictures were before they were cropped.
        let number = (Int(page.id.dropFirst("feed-page-".count)) ?? 0) + 1
        let middle = CGPoint(x: screen.midX, y: screen.midY)
        let posts = things.filter {
            ["post-photo", "post-carousel"].contains($0.id) && $0.frame.contains(middle)
        }
        if !posts.contains(where: { $0.label.hasPrefix("Post \(number),") }) {
            wrong.append("\(page.id) says \(posts.map { $0.label.prefix(9) })")
        }
        return wrong
    }

    /// Out of whatever lies over the feed, the way a grown-up would go.
    private func leave() {
        for _ in 0..<4 where isCovered(look()) {
            for name in ["Cancel", "Done", "Close", "OK", "Back"] {
                let button = app.buttons[name].firstMatch
                if button.exists, button.isHittable { button.tap(); usleep(700_000); break }
            }
            if !isCovered(look()) { return }
            var hand = Fingers()
            hand.tap(width / 2, 34)
            hand.play()
            usleep(700_000)
        }
        guard isCovered(look()) else { return }
        app.terminate(); app.launch()
        _ = app.otherElements["feed-page-0"].waitForExistence(timeout: 60)
    }
}
