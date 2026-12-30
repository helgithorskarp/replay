import Foundation
import Testing
@testable import ReplayCore

/// What the edge of a page leaves of an arm, a friend and an ear. The page stands before
/// anybody asks, and its window goes to where less of them is lost.
@Suite("Hands, friends and ears at the edge of a page")
struct HandsAndEarsTests {
    private typealias Windows = (before: NormalizedRect, after: NormalizedRect)

    /// How much of a stretch of the picture's width is not on the page.
    private func lost(_ part: ClosedRange<Double>, _ crop: NormalizedRect) -> Double {
        part.upperBound - part.lowerBound
            - max(0, min(part.upperBound, crop.x + crop.width) - max(part.lowerBound, crop.x))
    }

    private func across(_ box: NormalizedRect, _ air: Double = 0) -> ClosedRange<Double> {
        let low = min(1, max(0, box.x - air * box.width))
        return low...max(low, min(1, box.x + (1 + air) * box.width))
    }

    /// The window of a picture as its page finds it, and where it comes to rest. The page
    /// has to be the same one.
    private func windows(
        _ frame: TemplateFrame, _ shape: PageShape = .band, on phone: PageSize
    ) throws -> Windows {
        let frames = Array(repeating: frame, count: shape == .full ? 1 : 2)
        let before = try #require(PageComposer.settled(frames, shape, on: phone, after: nil))
        let after = try #require(PageComposer.compose(frames, shape: shape, on: phone))
        #expect(after.rects == before.rects && after.name == before.name)
        #expect(after.crops[0].width == before.crops[0].width)
        return (before.crops[0], after.crops[0])
    }

    /// A picture people look at most in `gaze`, and half as much in `beside`. What stands out
    /// is there too, or in `objects`.
    private func picture(
        _ aspect: Double = 4.0 / 3, gaze: ClosedRange<Double>, beside: ClosedRange<Double>? = nil,
        objects: ClosedRange<Double>? = nil, faces: [NormalizedRect] = [], people: [NormalizedRect] = [],
        animals: [NormalizedRect] = [], words: [NormalizedRect] = [], isVideo: Bool = false
    ) -> TemplateFrame {
        var frame = TemplateFrame.made(
            aspect, across: objects ?? gaze, faces: faces, people: people, animals: animals, words: words,
            isVideo: isVideo
        )
        frame.framing?.attentionColumns = (0..<PhotoFraming.bins).map {
            let place = (Double($0) + 0.5) / Double(PhotoFraming.bins)
            return gaze.contains(place) ? 255 : beside?.contains(place) == true ? 105 : 5
        }
        return frame
    }

    @Test("Somebody at the edge keeps the arm where there is room for it", arguments: phones)
    func arm(phone: PageSize) throws {
        let person = box(0, 0.2, 0.36, 0.8)
        let page = try windows(picture(gaze: 0.05...0.5, people: [person]), on: phone)
        #expect(lost(across(person), page.before) > 0.02)
        #expect(lost(across(person), page.after) < 1e-9)
    }

    @Test("A clip stays where it is", arguments: phones)
    func clip(phone: PageSize) throws {
        let page = try windows(picture(
            gaze: 0.05...0.5, people: [box(0, 0.2, 0.36, 0.8)], isVideo: true
        ), on: phone)
        #expect(page.after == page.before)
    }

    /// Three side by side, and only two of them were found from head to foot.
    @Test("A friend who is known by a small face alone keeps the arms", arguments: phones)
    func friend(phone: PageSize) throws {
        let people = [box(0.36, 0.3, 0.14, 0.6), box(0.54, 0.3, 0.14, 0.6)]
        let faces = [box(0.41, 0.32, 0.04, 0.05), box(0.59, 0.32, 0.04, 0.05)]
        let third = box(0.82, 0.32, 0.04, 0.05)
        let page = try windows(picture(gaze: 0.4...0.86, faces: faces + [third], people: people), on: phone)
        #expect(phone.isShort || lost(across(third, 3), page.before) > 0.02)
        #expect(lost(across(third, 3), page.after) < 0.005)
    }

    @Test("An animal keeps its ear where there is room for it", arguments: phones)
    func ear(phone: PageSize) throws {
        let dog = box(0.58, 0.2, 0.4, 0.7)
        let page = try windows(picture(gaze: 0.6...0.95, animals: [dog]), on: phone)
        #expect(phone.isShort || lost(across(dog), page.before) > 0.01)
        #expect(lost(across(dog), page.after) < 1e-9)
    }

    /// The box begins inside the tip of an ear, and the other end is cut.
    @Test("One end of an animal is not paid for with the other", arguments: phones)
    func otherEar(phone: PageSize) throws {
        for turned in [false, true] {
            let low = 0.38, wide = phone.aspect / (4.0 / 3) / 1.05
            let dog = box(turned ? 1 - low - wide : low, 0.01, wide, 0.7)
            let page = try windows(picture(
                gaze: turned ? 0.5...0.6 : 0.4...0.5, animals: [dog]
            ), .full, on: phone)
            for air in [0.05, 0.15] {
                let all = across(dog, air), middle = (all.lowerBound + all.upperBound) / 2
                for side in [all.lowerBound...middle, middle...all.upperBound] {
                    #expect(lost(side, page.after) <= lost(side, page.before) + 0.005 + 1e-9)
                }
            }
        }
    }

    @Test("Somebody alone keeps the hand that shows something", arguments: phones)
    func hand(phone: PageSize) throws {
        let hand = 0.87...0.97
        let page = try windows(picture(
            gaze: 0.22...0.56, beside: hand, objects: 0...0.45, faces: [box(0.45, 0.2, 0.1, 0.1)],
            people: [box(0, 0.1, 1, 0.9)]
        ), on: phone)
        #expect(lost(hand, page.before) > 0.02)
        #expect(lost(hand, page.after) < 0.005)
    }

    /// Behind a face seen from the side is most of the head.
    @Test("A hand is not paid for with a head", arguments: phones)
    func handAgainstHead(phone: PageSize) throws {
        let face = box(0.16, 0.3, 0.13, 0.17), head = across(face, 0.8)
        let page = try windows(picture(
            gaze: 0.27...0.42, beside: 0.87...0.97, objects: 0.06...0.21, faces: [face],
            people: [box(0, 0.2, 1, 0.8)]
        ), on: phone)
        #expect(lost(head, page.after) <= lost(head, page.before) + 0.005 + 1e-9)
    }

    /// The box is round the one on the left alone.
    @Test("An arm is not paid for with the shoulder of a friend", arguments: phones)
    func shoulder(phone: PageSize) throws {
        let faces = [box(0.28, 0.2, 0.18, 0.26), box(0.53, 0.15, 0.18, 0.26)]
        let page = try windows(picture(
            gaze: 0.29...0.66, objects: 0.36...1, faces: faces, people: [box(0, 0.1, 0.54, 0.9)]
        ), on: phone)
        #expect(lost(0.71...0.98, page.after) <= lost(0.71...0.98, page.before) + 0.005 + 1e-9)
    }

    @Test("Letters that were not on the page do not come in by half", arguments: phones)
    func letters(phone: PageSize) throws {
        let person = box(0.61, 0.2, 0.36, 0.8), line = box(0.955, 0.05, 0.045, 0.05)
        let page = try windows(picture(gaze: 0.5...0.92, people: [person], words: [line]), on: phone)
        #expect(lost(across(line), page.before) > 0.044)
        #expect(lost(across(person), page.after) < 1e-9 && lost(across(line), page.after) < 1e-9)
    }

    @Test("An arm is not paid for with what people look at beside it", arguments: phones)
    func whatNobodyNamed(phone: PageSize) throws {
        let spark = 0.75...0.9
        let page = try windows(picture(
            gaze: 0.1...0.4, beside: spark, people: [box(0, 0.1, 0.4, 0.9)]
        ), on: phone)
        #expect(lost(spark, page.after) <= lost(spark, page.before) + 0.01)
    }

    @Test("Nobody moves a picture whom nobody looks at", arguments: phones)
    func bystander(phone: PageSize) throws {
        let page = try windows(picture(gaze: 0.45...0.6, people: [box(0, 0.4, 0.34, 0.5)]), on: phone)
        #expect(page.after == page.before)
    }

    /// The plain window cuts a hair's breadth off the hand.
    @Test("No page sinks for the air beside a hand", arguments: phones.filter { !$0.isShort })
    func airBesideAHand(phone: PageSize) throws {
        var frame = TemplateFrame.made(
            4.0 / 3, across: 0.22...0.65, faces: [box(0.363, 0.2, 0.087, 0.15)],
            people: [box(0.225, 0.2, 0.42, 0.63)]
        )
        frame.framing?.attentionColumns = (0..<PhotoFraming.bins).map {
            switch (Double($0) + 0.5) / Double(PhotoFraming.bins) {
            case 0.36..<0.46: 255
            case 0.1875..<0.3125: 138
            case 0.09..<0.1875: 50
            default: 12
            }
        }
        let page = try #require(PageComposer.compose([frame], shape: .full, on: phone))
        #expect(page.name == "top" && page.fill > 0.8)
    }

    /// Whatever is in a picture, and wherever: nothing is lost more than before, nobody
    /// comes in by half, no more of a face is under the words, and the page is the same.
    @Test("No window is paid for by anybody", arguments: phones)
    func nothingIsPaidFor(phone: PageSize) throws {
        var dice = Dice(state: 11), moved = 0
        for _ in 0..<1_500 {
            let shape: PageShape = dice.roll(0...1) < 0.5 ? .full : .band
            let frames = (0..<(shape == .full ? 1 : 2)).map { _ in dice.picture() }
            let before = PageComposer.settled(frames, shape, on: phone, after: nil)
            let after = PageComposer.compose(frames, shape: shape, on: phone)
            #expect(after == PageComposer.compose(frames, shape: shape, on: phone))
            guard let before, let after else { #expect(before == nil && after == nil); continue }
            #expect(after.rects == before.rects && after.name == before.name)
            #expect(PageComposer.facesUnderWords(after, frames, on: phone)
                <= PageComposer.facesUnderWords(before, frames, on: phone))
            #expect(PageComposer.faces(under: phone.island, after, frames, on: phone)
                <= PageComposer.faces(under: phone.island, before, frames, on: phone))
            for (frame, (old, new)) in zip(frames, zip(before.crops, after.crops)) where old != new {
                moved += 1
                #expect(new.width == old.width && new.height == old.height && new.y == old.y)
                #expect(new.x >= 0 && new.x + new.width <= 1 + 1e-9)
                let framing = try #require(frame.framing)
                let boxes = framing.faces + framing.people + framing.animals + framing.words
                for part in boxes.map({ across($0) }) + CropWindow.facesThatMatter(in: frame).map({ across($0, 0.35) }) {
                    let (then, now) = (lost(part, old), lost(part, new))
                    let all = part.upperBound - part.lowerBound
                    #expect(now <= then + 0.005 + 1e-9)
                    #expect(then < all - 1e-9 || now < 1e-9 || now > all - 0.006)
                }
            }
        }
        #expect(moved > 20)
    }
}

/// Pictures of chance, the same ones in every run.
private struct Dice {
    var state: UInt64

    mutating func roll(_ range: ClosedRange<Double>) -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return range.lowerBound + (range.upperBound - range.lowerBound)
            * Double((mixed ^ (mixed >> 31)) >> 11) / Double(1 << 53)
    }

    private mutating func boxes(
        _ most: Double, _ width: ClosedRange<Double>, _ height: ClosedRange<Double>
    ) -> [NormalizedRect] {
        (0..<Int(roll(0...most))).map { _ in
            let wide = roll(width), high = roll(height)
            return box(roll(0...(1 - wide)), roll(0...(1 - high)), wide, high)
        }
    }

    mutating func picture() -> TemplateFrame {
        let low = roll(0...0.7)
        var frame = TemplateFrame.made(
            [0.5625, 0.75, 1, 4.0 / 3, 1.5, 16.0 / 9][Int(roll(0...5.99))],
            across: low...roll((low + 0.1)...1),
            faces: boxes(3.5, 0.03...0.25, 0.04...0.25), people: boxes(3.5, 0.1...0.8, 0.2...1),
            animals: boxes(1.6, 0.1...0.6, 0.1...0.7), words: boxes(1.8, 0.05...0.4, 0.02...0.08)
        )
        for bin in 0..<PhotoFraming.bins {
            frame.framing?.attentionColumns[bin] = UInt8(roll(0...60))
        }
        for _ in 0..<2 {
            let peak = Int(roll(2...29))
            for step in -2...2 { frame.framing?.attentionColumns[peak + step] = UInt8(255 - 60 * abs(step)) }
        }
        return frame
    }
}
