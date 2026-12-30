import Foundation
import Testing
@testable import ReplayCore

/// A photograph alone on its page starts a little larger and comes to rest.
@Suite("A photograph settles")
struct StillMotionTests {
    fileprivate static func columns(at place: Double) -> [UInt8] {
        (0..<PhotoFraming.bins).map {
            UInt8(255 * exp(-pow(((Double($0) + 0.5) / 32 - place) * 6, 2)))
        }
    }

    fileprivate static func frame(
        _ aspect: Double, faces: [NormalizedRect] = [], people: [NormalizedRect] = [],
        animals: [NormalizedRect] = [], words: [NormalizedRect] = [],
        looked: (x: Double, y: Double) = (0.5, 0.5), isVideo: Bool = false,
        pixelWidth: Int = 4_032
    ) -> TemplateFrame {
        TemplateFrame(
            aspect: aspect, framing: PhotoFraming(
                faces: faces, people: people, animals: animals, inFront: [], words: words,
                attentionColumns: columns(at: looked.x), attentionRows: columns(at: looked.y),
                objectColumns: columns(at: looked.x), objectRows: columns(at: looked.y)
            ), isVideo: isVideo, pixelWidth: pixelWidth
        )
    }

    /// What is seen of the photograph at the start: the window it rests in, smaller.
    private static func seen(
        _ motion: StillMotion, in shown: NormalizedRect
    ) -> NormalizedRect {
        let start = motion.stands[0]
        func part(_ from: Double, _ length: Double, _ slide: Double) -> (Double, Double) {
            ((from - 0.5 - slide) / start.scale + 0.5, length / start.scale)
        }
        let x = part(shown.x, shown.width, start.x), y = part(shown.y, shown.height, start.y)
        return NormalizedRect(x: x.0, y: y.0, width: x.1, height: y.1)
    }

    @Test("It ends exactly where the page was composed, after some seconds")
    func rests() throws {
        let motion = try #require(StillMotion.settling(Self.frame(1.5), in: .full))
        #expect(motion.stands.last == .atRest)
        #expect(motion.stands[0].scale == 1.05)
        #expect((5...9).contains(motion.seconds))
    }

    @Test("Never an edge, wherever people look", arguments: [0.05, 0.3, 0.5, 0.81, 0.97])
    func covers(place: Double) throws {
        for shown in [NormalizedRect.full, NormalizedRect(x: 0.2, y: 0, width: 0.6, height: 1)] {
            let frame = Self.frame(1.5, looked: (place, 1 - place))
            let motion = try #require(StillMotion.settling(frame, in: shown))
            let seen = Self.seen(motion, in: shown)
            #expect(seen.x >= shown.x - 1e-9 && seen.y >= shown.y - 1e-9)
            #expect(seen.x + seen.width <= shown.x + shown.width + 1e-9)
            #expect(seen.y + seen.height <= shown.y + shown.height + 1e-9)
        }
    }

    @Test("Around the people, else the animals, else where people look")
    func around() throws {
        func place(_ frame: TemplateFrame) throws -> Double {
            let start = try #require(StillMotion.settling(frame, in: .full)).stands[0]
            return start.x / (1 - start.scale) + 0.5
        }
        let left = NormalizedRect(x: 0.2, y: 0.3, width: 0.2, height: 0.4)
        let right = NormalizedRect(x: 0.6, y: 0.3, width: 0.2, height: 0.4)
        #expect(abs(try place(Self.frame(1.5, people: [left], animals: [right])) - 0.3) < 1e-9)
        #expect(abs(try place(Self.frame(1.5, animals: [right])) - 0.7) < 1e-9)
        #expect(abs(try place(Self.frame(1.5, looked: (0.75, 0.5))) - 0.75) < 0.04)
    }

    /// Whatever a crop may not lose is seen from the beginning, with its air.
    @Test("What a crop has to keep is never outside, wherever it stands")
    func keeps() {
        var moved = 0
        for step in 0...20 {
            let x = Double(step) * 0.04
            let person = NormalizedRect(x: x, y: 0.25, width: 0.2, height: 0.6)
            let face = NormalizedRect(x: x + 0.06, y: 0.27, width: 0.08, height: 0.14)
            for shown in [NormalizedRect.full, NormalizedRect(x: 0.02, y: 0, width: 0.96, height: 1)] {
                guard let motion = StillMotion.settling(
                    Self.frame(1.4, faces: [face], people: [person]), in: shown
                ) else { continue }
                moved += 1
                let seen = Self.seen(motion, in: shown)
                // Hair and chin belong to a face; `CropWindow` gives it a fifth on each side.
                #expect(seen.x <= max(shown.x, face.x - 0.2 * face.width) + 0.002)
                #expect(seen.x + seen.width
                    >= min(shown.x + shown.width, face.x + 1.2 * face.width) - 0.002)
                #expect(motion.stands[0].scale >= 1.02)
            }
        }
        #expect(moved > 10)
    }

    @Test("A group from edge to edge, a sign at the edge, a clip and a picture nobody measured stand still")
    func stands() {
        let group = [0.0, 0.25, 0.5, 0.8].map { NormalizedRect(x: $0, y: 0.2, width: 0.2, height: 0.7) }
        let faces = group.map { NormalizedRect(x: $0.x + 0.005, y: 0.2, width: 0.19, height: 0.2) }
        #expect(StillMotion.settling(Self.frame(1.5, faces: faces, people: group), in: .full) == nil)
        let sign = NormalizedRect(x: 0.003, y: 0.5, width: 0.4, height: 0.06)
        #expect(StillMotion.settling(Self.frame(1.5, words: [sign]), in: .full) == nil)
        #expect(StillMotion.settling(Self.frame(1.5, isVideo: true), in: .full) == nil)
        #expect(StillMotion.settling(TemplateFrame(aspect: 1.5), in: .full) == nil)
    }
}

/// A panorama alone on its page stands as high as a tall picture and glides through it.
@Suite("A panorama glides")
struct GlidingPanoramaTests {
    private static func alone(_ frame: TemplateFrame, on page: PageSize = .reference) throws -> PagePicture {
        let composition = try #require(PageComposer.compose([frame], shape: .full, on: page))
        return PlannedPage(shape: .full, assetIDs: ["a"], composition: composition).pictures(on: page)[0]
    }
    private static func panorama(
        _ aspect: Double = 4, at place: Double = 0.7, people: [NormalizedRect] = [], width: Int = 12_000
    ) -> TemplateFrame {
        StillMotionTests.frame(aspect, people: people, looked: (place, 0.5), pixelWidth: width)
    }

    @Test("It is as wide as the page and half as high or a little more, undistorted", arguments: phones)
    func stands(phone: PageSize) throws {
        for aspect in [2.2, 2.4, 4, 8] {
            let picture = try Self.alone(Self.panorama(aspect), on: phone)
            // One that may be cut so far without a loss was as high before.
            guard picture.tall != nil else {
                #expect(picture.height / phone.height > 0.4)
                continue
            }
            let tall = picture.standingTall
            #expect(tall.x == 0 && abs(tall.width - phone.width) < 1e-6)
            #expect((0.44...0.61).contains(tall.height / phone.height))
            #expect(abs(tall.drawnWidth / tall.drawnHeight - aspect) < 1e-6)
            #expect(tall.crop.x >= 0 && tall.crop.x + tall.crop.width <= 1 + 1e-9)
            // Clear of the words, and in the middle like any picture that high.
            #expect(tall.y + tall.height < phone.captionTop && tall.y > 0)
        }
    }

    /// The strip is what is sent, what stands with Reduce Motion, and what the pages of a
    /// post are put together by.
    @Test("Everything that does not move knows the strip it always was")
    func strip() throws {
        let frame = Self.panorama()
        var soft = frame
        soft.pixelWidth = 1_600
        let high = try #require(PageComposer.compose([frame], shape: .full))
        let old = try #require(PageComposer.compose([soft], shape: .full))
        #expect(old.strip == nil && old.rects[0].height < 0.26)
        #expect(high.strip?.rect == old.rects[0] && high.strip?.crop == old.crops[0])
        #expect(high.fill == old.fill && high.rects[0].height > 0.5)
        var picture = try Self.alone(frame)
        #expect(picture.tall != nil)
        picture.tall = nil
        #expect(picture == (try Self.alone(soft)))
    }

    @Test("Too few pixels make a lower box, and still fewer the strip")
    func sharp() throws {
        func height(_ pixels: Int) throws -> Double {
            try Self.alone(Self.panorama(width: pixels)).tall.map { $0.height / 956 } ?? 0
        }
        #expect(abs(try height(12_000) - 0.55) < 1e-9)
        #expect(abs(try height(4_000) - 0.5) < 1e-9)
        #expect(try height(3_000) == 0)
    }

    @Test("A group from end to end, a clip, and one beside another picture stay as they are")
    func stays() throws {
        let group = (0..<9).map { NormalizedRect(x: 0.02 + 0.107 * Double($0), y: 0.2, width: 0.1, height: 0.7) }
        #expect(try Self.alone(Self.panorama(3, people: group)).tall == nil)
        var clip = Self.panorama()
        clip.isVideo = true
        #expect(try Self.alone(clip).tall == nil)
        let two = PageComposer.compose([Self.panorama(), Self.panorama()], shape: .band)
        #expect(two?.strip == nil)
        #expect(try Self.alone(Self.panorama(2.1)).tall == nil)
    }

    /// Three panoramas in a row are three pages that are fetched ahead.
    @Test("No more than a page is fetched ahead, and at most twelve million in front", arguments: [2.4, 4, 9, 14])
    func pixels(aspect: Double) throws {
        let picture = try Self.alone(Self.panorama(aspect, width: 30_000))
        let ahead = picture.fetchedSize(on: .reference), page = PageSize.reference
        #expect(ahead.width * ahead.height <= page.width * page.height + 1)
        #expect(abs(ahead.width / ahead.height - aspect) < 1e-6)
        let front = picture.standingTall.pixels(
            at: 1, scale: 3, of: (30_000, Int(30_000 / aspect)), most: 12e6
        )
        #expect(front.width * front.height <= 12e6 + 1)
        #expect(front.height >= 1.6 * (try #require(picture.tall)).height)
    }

    @Test("From one end to the other, and to rest on the people", arguments: [0.05, 0.2, 0.5, 0.7, 0.97])
    func way(place: Double) throws {
        let person = NormalizedRect(x: max(0, place - 0.03), y: 0.3, width: 0.06, height: 0.5)
        let picture = try Self.alone(Self.panorama(at: place, people: [person]))
        let window = try #require(picture.tall).crop, motion = try #require(StillMotion.gliding(picture))
        #expect(window.x <= person.x + 0.01 && window.x + window.width >= min(1, person.x + 0.05))
        // Where its window stands: the picture is slid the other way.
        let seen = motion.stands.map { window.x - $0.x }
        #expect(seen.allSatisfy { $0 >= -1e-9 && $0 <= 1 - window.width + 1e-9 })
        let ends = seen.prefix(2).sorted()
        #expect(ends[0] < 0.05 && ends[1] > 1 - window.width - 0.05)
        #expect(seen.last == window.x && motion.stands.allSatisfy { $0.scale == 1 })
        #expect((8...14).contains(motion.seconds))
        #expect(motion.times.first == 0 && motion.times.last == 1 && motion.times == motion.times.sorted())
        #expect(motion.times.count == motion.stands.count)
    }
}
