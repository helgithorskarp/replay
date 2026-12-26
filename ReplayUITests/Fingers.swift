import XCTest

/// Fingers that do what they like, and at the same time.
///
/// XCUITest waits for the app to come to rest between two gestures and has only
/// one hand. Somebody impatient taps while the page is still moving, and a child
/// has a second finger on the glass.
struct Fingers {
    struct Point { var x, y, at: Double }
    /// One list for each finger: where it lands, where it goes, and when it lifts.
    private(set) var paths: [[Point]] = []
    /// When the last finger has left.
    private(set) var end = 0.0

    /// The next finger lands this long after the last one left; less than nothing
    /// is while it is still down.
    mutating func tap(_ x: Double, _ y: Double, after pause: Double = 0.05, for time: Double = 0.05) {
        drag(from: (x, y), to: (x, y), after: pause, for: time)
    }

    mutating func drag(
        from start: (Double, Double), to stop: (Double, Double), after pause: Double = 0.05,
        for time: Double, resting: Double = 0
    ) {
        let begins = max(0, end + pause)
        put(from: start, to: stop, at: begins, for: time, resting: resting)
    }

    /// At a time of its own, beside whatever the other fingers do.
    mutating func put(
        from start: (Double, Double), to stop: (Double, Double), at begins: Double,
        for time: Double, resting: Double = 0
    ) {
        var path = [Point(x: start.0, y: start.1, at: begins)]
        if start != stop {
            // One move: the system fills in the way between, and drops what is
            // handed to it in smaller steps.
            path.append(Point(x: stop.0, y: stop.1, at: begins + time))
        }
        path.append(Point(x: stop.0, y: stop.1, at: begins + time + resting))
        paths.append(path)
        end = max(end, begins + time + resting)
    }

    /// Plays all of it and returns when the last finger has left.
    ///
    /// Fingers that are down together go out as one event. Two of them that do not
    /// meet would be run together, whatever the time between them, so they are two.
    func play(file: StaticString = #filePath, line: UInt = #line) {
        let began = ContinuousClock.now
        var together: [[Point]] = [], until = 0.0
        func go() {
            guard let first = together.map({ $0[0].at }).min() else { return }
            let left = Duration.seconds(first) - began.duration(to: .now)
            if left > .zero { usleep(UInt32(left / .microseconds(1))) }
            Self.send(together.map { path in path.map { Point(x: $0.x, y: $0.y, at: $0.at - first) } })
            together = []
        }
        for path in paths.sorted(by: { $0[0].at < $1[0].at }) {
            if path[0].at >= until { go() }
            together.append(path)
            until = max(until, path[path.count - 1].at)
        }
        go()
    }

    private static func send(
        _ paths: [[Point]], file: StaticString = #filePath, line: UInt = #line
    ) {
        guard let recordClass = NSClassFromString("XCSynthesizedEventRecord"),
              let pathClass = NSClassFromString("XCPointerEventPath"),
              let hand = XCUIDevice.shared.value(forKey: "eventSynthesizer") as? NSObject
        else { return XCTFail("no hand", file: file, line: line) }
        typealias Make = @convention(c) (AnyObject, Selector, NSString, Int) -> Unmanaged<NSObject>
        typealias Land = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Unmanaged<NSObject>
        typealias Move = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Void
        typealias Lift = @convention(c) (AnyObject, Selector, Double) -> Void
        typealias Send = @convention(c) (
            AnyObject, Selector, NSObject, @escaping @convention(block) (Bool, NSError?) -> Void
        ) -> Void
        func call<T>(_ object: NSObject, _ name: String, _: T.Type) -> (T, Selector) {
            let selector = NSSelectorFromString(name)
            return (unsafeBitCast(object.method(for: selector), to: T.self), selector)
        }
        func new(_ kind: AnyClass) -> NSObject {
            (kind as AnyObject).perform(NSSelectorFromString("alloc"))
                .takeUnretainedValue() as! NSObject
        }
        let blank = new(recordClass)
        let (make, making) = call(blank, "initWithName:interfaceOrientation:", Make.self)
        let record = make(blank, making, "fingers", 1).takeUnretainedValue()
        for path in paths {
            let blank = new(pathClass)
            let (land, landing) = call(blank, "initForTouchAtPoint:offset:", Land.self)
            let finger = land(blank, landing, CGPoint(x: path[0].x, y: path[0].y), path[0].at)
                .takeUnretainedValue()
            let (move, moving) = call(finger, "moveToPoint:atOffset:", Move.self)
            for point in path.dropFirst().dropLast() {
                move(finger, moving, CGPoint(x: point.x, y: point.y), point.at)
            }
            let (lift, lifting) = call(finger, "liftUpAtOffset:", Lift.self)
            lift(finger, lifting, path.last!.at)
            _ = record.perform(NSSelectorFromString("addPointerEventPath:"), with: finger)
        }
        let sent = XCTestExpectation(description: "played")
        let (send, sending) = call(hand, "synthesizeEvent:completion:", Send.self)
        send(hand, sending, record) { _, error in
            if let error { NSLog("FINGERS %@", error) }
            sent.fulfill()
        }
        _ = XCTWaiter.wait(for: [sent], timeout: 60)
    }
}
