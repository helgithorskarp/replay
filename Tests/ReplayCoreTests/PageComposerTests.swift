import Foundation
import Testing
@testable import ReplayCore

/// Every kind of iPhone the app runs on, in points.
let phones = [
    PageSize.reference, PageSize(width: 402, height: 874), PageSize(width: 393, height: 852),
    PageSize(width: 375, height: 812), PageSize(width: 414, height: 896),
    PageSize(width: 375, height: 667),
]

/// Thin and wide, square and tall: the shapes a camera roll holds.
let shapes = [9.0 / 19.5, 0.5, 9.0 / 16, 0.6, 2.0 / 3, 0.75, 0.8, 0.95, 1, 1.1, 4.0 / 3, 1.5, 16.0 / 9, 2.2]

extension TemplateFrame {
    /// A made-up picture that was looked at. What pulls the eye lies evenly
    /// over `across` from left to right and over `down` from top to bottom.
    static func made(
        _ aspect: Double,
        across: ClosedRange<Double> = 0.35...0.65, down: ClosedRange<Double> = 0.35...0.65,
        faces: [NormalizedRect] = [], people: [NormalizedRect] = [],
        inFilm: [NormalizedRect]? = nil,
        animals: [NormalizedRect] = [], inFront: [NormalizedRect]? = nil,
        words: [NormalizedRect] = [], light: UInt8 = 60, isVideo: Bool = false, pixelWidth: Int? = nil, looks: Double = 0.5
    ) -> TemplateFrame {
        func profile(_ span: ClosedRange<Double>) -> [UInt8] {
            (0..<PhotoFraming.bins).map {
                span.contains((Double($0) + 0.5) / Double(PhotoFraming.bins)) ? 255 : 0
            }
        }
        return TemplateFrame(
            aspect: aspect, faces: faces,
            framing: PhotoFraming(
                faces: faces, people: people, peopleInFilm: inFilm, animals: animals,
                inFront: inFront, words: words,
                attentionColumns: profile(across), attentionRows: profile(down),
                objectColumns: profile(across), objectRows: profile(down),
                light: Array(
                    repeating: light, count: PhotoFraming.lightColumns * PhotoFraming.lightRows
                )
            ),
            isVideo: isVideo, pixelWidth: pixelWidth, looks: looks
        )
    }
}

func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> NormalizedRect {
    NormalizedRect(x: x, y: y, width: width, height: height)
}

private func points(_ composition: PageComposition, on page: PageSize) -> [PageBox] {
    composition.rects.map {
        PageBox(x: $0.x * page.width, y: $0.y * page.height,
                width: $0.width * page.width, height: $0.height * page.height)
    }
}

/// What holds for every page there is, whatever is on it.
private func check(
    _ composition: PageComposition, of frames: [TemplateFrame], on page: PageSize,
    _ note: String = "", sourceLocation: SourceLocation = #_sourceLocation
) {
    let boxes = points(composition, on: page)
    let words = Comment(rawValue: "\(composition.name) \(note) on \(page.width)x\(page.height)")
    #expect(boxes.count == frames.count && composition.crops.count == frames.count,
            words, sourceLocation: sourceLocation)
    for (index, frame) in frames.enumerated() {
        let place = boxes[index], crop = composition.crops[index]
        // On the glass, and seen in its own proportions.
        #expect(place.x > -0.01 && place.right < page.width + 0.01, words,
                sourceLocation: sourceLocation)
        #expect(place.y > -0.01 && place.foot < page.height + 0.01, words,
                sourceLocation: sourceLocation)
        #expect(crop.x > -1e-9 && crop.x + crop.width < 1 + 1e-9, words,
                sourceLocation: sourceLocation)
        #expect(crop.y > -1e-9 && crop.y + crop.height < 1 + 1e-9, words,
                sourceLocation: sourceLocation)
        #expect(abs(frame.aspect * crop.width / crop.height - place.width / place.height) < 1e-6,
                words, sourceLocation: sourceLocation)
        // Cut on one axis at most.
        #expect(crop.width > 1 - 1e-9 || crop.height > 1 - 1e-9, words,
                sourceLocation: sourceLocation)
        // A face that is seen at all is seen whole.
        for face in frame.faces where frame.framing != nil {
            #expect(face.x > crop.x - 1e-9 && face.x + face.width < crop.x + crop.width + 1e-9,
                    words, sourceLocation: sourceLocation)
            #expect(face.y > crop.y - 1e-9 && face.y + face.height < crop.y + crop.height + 1e-9,
                    words, sourceLocation: sourceLocation)
        }
    }
    // In the middle of the glass or, but for a strip under the clock, all of it
    // or all of it above the words. The lower edge ends above these or lies
    // under all of them.
    let top = boxes.map(\.y).min() ?? 0, foot = boxes.map(\.foot).max() ?? 0
    #expect(abs(top - (page.height - foot)) < 0.01
            || top < page.strip + 0.01 && abs(foot - page.height) < 0.01
            || (top < 0.01 || abs(top - page.strip) < 0.01) && abs(foot - page.roomBottom) < 0.01,
            words, sourceLocation: sourceLocation)
    #expect(foot <= page.captionTop + 0.01 || foot >= page.marks.foot - 0.01,
            words, sourceLocation: sourceLocation)
}

/// How much of a person the crop of a page takes away, along the side that is cropped.
private func lost(_ person: NormalizedRect, _ crop: NormalizedRect) -> Double {
    let left = max(0, crop.x - person.x), top = max(0, crop.y - person.y)
    let right = max(0, person.x + person.width - crop.x - crop.width)
    let foot = max(0, person.y + person.height - crop.y - crop.height)
    return max((left + right) / person.width, (top + foot) / person.height)
}

@Suite("One picture on a page")
struct OnePictureTests {
    private func page(_ frame: TemplateFrame, on page: PageSize = .reference) throws -> PageComposition {
        let composition = try #require(PageComposer.compose([frame], shape: .full, on: page))
        check(composition, of: [frame], on: page, "\(frame.aspect)")
        return composition
    }

    /// A small phone takes a tenth off the side of an upright photograph to fill the glass
    /// above the words, and somebody can stand in just that tenth, with a face that has to
    /// stay in at the other side.
    @Test("Nobody at the edge is cut down to a slice", arguments: phones)
    func noSlices(phone: PageSize) throws {
        for aspect in [0.6, 2.0 / 3, 0.75, 0.8] {
            for width in [0.05, 0.08, 0.104, 0.15, 0.25] {
                for start in [0.02, 0.98 - width] {
                    let person = box(start, 0.19, width, 0.79)
                    let frame = TemplateFrame.made(
                        aspect, across: 0...1, down: 0...1,
                        faces: [box(start < 0.5 ? 0.8 : 0.02, 0.3, 0.18, 0.15)], people: [person]
                    )
                    let composition = try page(frame, on: phone)
                    #expect(lost(person, composition.crops[0]) <= 2.0 / 3 + 1e-9,
                            "\(composition.name) \(aspect) \(person) on \(phone)")
                }
            }
        }
    }

    @Test("It fills the phone when its subject stays in", arguments: phones)
    func fills(phone: PageSize) throws {
        for shape in [9.0 / 19.5, 0.5, 9.0 / 16, 2.0 / 3, 0.75] {
            let composition = try page(.made(shape), on: phone)
            #expect(composition.name == "fills" && composition.rects == [.full], "\(shape)")
        }
    }

    @Test("Else it reaches down to the words, from the upper edge or from under the clock",
          arguments: phones)
    func top(phone: PageSize) throws {
        // Two people as far apart as the picture is wide where this page cuts it.
        let sides = [box(0.05, 0.3, 0.08, 0.08), box(0.87, 0.3, 0.08, 0.08)]
        for (name, start) in [("top", 0), ("top-nearly", phone.strip)] {
            let shape = phone.width / (phone.roomBottom - start)
            let composition = try page(.made(shape * 1.05, faces: sides), on: phone)
            #expect(composition.name == name)
            let place = points(composition, on: phone)[0]
            #expect(abs(place.y - start) < 0.01 && abs(place.foot - phone.roomBottom) < 0.01)
            #expect(abs(place.width - phone.width) < 0.01)
        }
    }

    @Test("Or it fills the room between them and as much ground at the top", arguments: phones)
    func room(phone: PageSize) throws {
        // Two people as far apart as the picture is wide where the room cuts it.
        let room = phone.width / phone.roomHeight
        let sides = [box(0.05, 0.3, 0.08, 0.08), box(0.87, 0.3, 0.08, 0.08)]
        let composition = try page(.made(room * 1.05, faces: sides), on: phone)
        #expect(composition.name == "room")
        let place = points(composition, on: phone)[0]
        #expect(abs(place.y - phone.roomTop) < 0.01 && abs(place.foot - phone.roomBottom) < 0.01)
        #expect(abs(place.width - phone.width) < 0.01)
    }

    @Test("No thin strip of ground stays beside an upright picture, whatever is at its edge")
    func trimmed() throws {
        let faces = [box(0.02, 0.4, 0.13, 0.1), box(0.85, 0.4, 0.13, 0.1)]
        let atTheEdge = [box(0, 0.3, 0.3, 0.05), box(0.7, 0.6, 0.3, 0.05)]
        for phone in phones where !phone.isShort {
            // A hand gives way to all of the glass above the words, and so does a clip.
            for frame in [
                TemplateFrame.made(9.0 / 16, across: 0...1, down: 0...1,
                                   people: [box(0.01, 0.02, 0.98, 0.98)]),
                TemplateFrame(aspect: 9.0 / 16, isVideo: true),
            ] {
                let composition = try page(frame, on: phone)
                #expect(composition.name == "top" && composition.crops[0].height == 1)
                #expect(composition.crops[0].width > 1 - PageComposer.trimAlone)
            }
            // A face, a line of letters and an animal do not, nor what nobody looked at.
            for frame in [
                TemplateFrame.made(9.0 / 16, faces: faces),
                TemplateFrame.made(9.0 / 16, words: atTheEdge),
                TemplateFrame.made(9.0 / 16, animals: [
                    box(0, 0.3, 0.15, 0.1), box(0.85, 0.3, 0.15, 0.1),
                ]),
                TemplateFrame(aspect: 9.0 / 16),
            ] {
                let composition = try page(frame, on: phone)
                #expect(composition.name == "top-nearly" && composition.rects[0].width > 0.999)
                #expect(composition.crops[0].width * composition.crops[0].height
                        >= 1 - CropWindow.sliver)
            }
        }
    }

    @Test("A wider one grows as far as its subject lets it")
    func grown() throws {
        var last = 1.0
        for half in [0.32, 0.36, 0.4, 0.43, 0.46] {
            let composition = try page(.made(4.0 / 3, across: (0.5 - half)...(0.5 + half)))
            #expect(composition.name == "grown" && composition.rects[0].width > 0.999, "\(half)")
            #expect(composition.rects[0].height <= last + 1e-9)
            last = composition.rects[0].height
        }
        // Not one height for all of them, and still higher than whole.
        #expect(last < 0.42 && last > 0.35)
    }

    @Test("And when it can lose nothing it stands whole", arguments: phones)
    func whole(phone: PageSize) throws {
        for shape in shapes {
            let composition = try page(.made(shape, across: 0...1, down: 0...1), on: phone)
            // What a crop of this size takes, the frame of the camera took too.
            #expect(composition.crops[0].width * composition.crops[0].height
                    >= PageComposer.keptAboveTheWords, "\(shape)")
        }
        let wide = try page(.made(1.5, across: 0...1), on: phone)
        #expect(wide.name == "whole" && wide.crops == [.full] && wide.rects[0].width > 0.999)
    }

    @Test("Nobody looked at it: it is whole, but for a sliver", arguments: phones)
    func unmeasured(phone: PageSize) throws {
        for shape in shapes {
            let composition = try page(TemplateFrame(aspect: shape), on: phone)
            let kept = composition.crops[0].width * composition.crops[0].height
            #expect(kept >= 1 - CropWindow.sliver - 1e-9, "\(shape)")
        }
        let nearly = try page(TemplateFrame(aspect: phone.aspect * 1.03), on: phone)
        #expect(nearly.name == "fills")
    }

    @Test("A panorama is no thinner than a quarter of the page, unless something would be lost", arguments: phones)
    func panorama(phone: PageSize) throws {
        for aspect in [PageMetrics.panorama + 0.01, 3.6, 6] {
            // Somebody and what they look at, in the middle or nearer to one end.
            for x in [0.1, 0.45, 0.8] {
                let person = box(x, 0.4, 0.04, 0.5)
                let composition = try page(.made(
                    aspect, across: x...(x + 0.1), faces: [box(x + 0.01, 0.42, 0.02, 0.1)],
                    people: [person]
                ), on: phone)
                #expect(composition.rects[0].height >= 0.25 - 1e-9, "\(aspect) \(x)")
                #expect(lost(person, composition.crops[0]) < 0.34)
            }
            // Two at its ends, a view that goes on to both sides, and one nobody measured.
            for frame in [
                TemplateFrame.made(aspect, people: [box(0.02, 0.3, 0.05, 0.6), box(0.93, 0.3, 0.05, 0.6)]),
                .made(aspect, across: 0...1), TemplateFrame(aspect: aspect),
            ] { #expect(try page(frame, on: phone).crops[0].width >= 1 - CropWindow.sliver, "\(aspect)") }
        }
        #expect(try page(.made(PageMetrics.panorama - 0.05)).name != "whole")
    }

    @Test("A crop never shows a picture coarser than the screen can bear")
    func enlargement() throws {
        #expect(try page(.made(0.75, pixelWidth: 3024)).name == "fills")
        #expect(try page(.made(0.75, pixelWidth: 700)).name != "fills")
        #expect(try page(.made(1.5, pixelWidth: 700)).name == "grown")
        #expect(try page(.made(1.5, pixelWidth: 550)).name == "whole")
        // Less than a tenth off the sides draws it hardly larger than whole.
        let nearly = PageSize.reference.aspect / 0.93
        #expect(try page(.made(nearly, pixelWidth: 300)).name == "fills")
    }

    @Test("Everything that matters refuses a crop that would cut it", arguments: [
        "face", "person", "animal", "letters", "pull",
    ])
    func refusals(what: String) throws {
        func frame(at x: Double, wide: Double) -> TemplateFrame {
            let place = box(x, 0.3, wide, 0.3)
            return .made(
                0.75, across: what == "pull" ? x...(x + wide) : 0.35...0.65,
                faces: what == "face" ? [place] : [], people: what == "person" ? [place] : [],
                animals: what == "animal" ? [place] : [], words: what == "letters" ? [place] : []
            )
        }
        #expect(try page(frame(at: 0.4, wide: 0.2)).name == "fills")
        let across = try page(frame(at: 0.04, wide: 0.92))
        // A shoulder may go on either side, and no more than that.
        #expect(across.name != "fills" && across.crops[0].width > 0.68 * 0.92)
        // Held at the side it stands at, not only in the middle.
        guard what != "letters" else { return }
        let left = try #require(CropWindow.solve(
            frame(at: 0.1, wide: 0.2), aspect: PageSize.reference.aspect, keeping: 0
        ))
        let right = try #require(CropWindow.solve(
            frame(at: 0.7, wide: 0.2), aspect: PageSize.reference.aspect, keeping: 0
        ))
        #expect(left.rect.x <= 0.14 && right.rect.x + right.rect.width >= 0.86)
    }

    @Test("Letters are shown whole or not at all")
    func letters() throws {
        let line = box(0.02, 0.8, 0.3, 0.05)
        let window = try #require(CropWindow.solve(
            .made(0.75, words: [line]), aspect: PageSize.reference.aspect, keeping: 0.85
        )).rect
        #expect(window.x >= line.x + 0.9 * line.width || window.x <= line.x + 0.1 * line.width)
        // Print too small to read on the page may be cut.
        let small = TemplateFrame.made(0.75, words: [box(0, 0.8, 1, 0.01)])
        #expect(try page(small).name == "fills")
    }

    @Test("Of the crops that keep enough, the one that leaves the back of the head on")
    func wholeHeads() throws {
        // Somebody who looks to the right, where the eye is pulled too.
        let frame = TemplateFrame.made(0.75, across: 0.5...0.9, faces: [box(0.3, 0.3, 0.2, 0.2)])
        func start(keeping least: Double) throws -> Double {
            try #require(CropWindow.solve(
                frame, aspect: PageSize.reference.aspect, keeping: least
            )).rect.x
        }
        #expect(try abs(start(keeping: 0) - 0.23) < 0.002)
        #expect(try start(keeping: 0.9) > 0.245)
    }

    @Test("A face the scan put beside the picture, or turned inside out, stops nothing")
    func impossibleFaces() throws {
        for x in [-3, -0.9, 1, 1.4, 40, .infinity, .nan] {
            for width in [-0.4, 0, 0.2, 5] {
                let frame = TemplateFrame.made(
                    0.75, across: 0.3...0.7, faces: [box(x, 0.3, width, 0.2)]
                )
                guard let window = CropWindow.solve(
                    frame, aspect: PageSize.reference.aspect, keeping: 0
                ) else { continue }
                #expect(window.rect.x >= 0 && window.rect.x + window.rect.width <= 1 + 1e-9)
            }
        }
    }

    @Test("Two friends at the two sides are both in the picture")
    func twoPeople() throws {
        let faces = [box(0.08, 0.3, 0.14, 0.12), box(0.78, 0.3, 0.14, 0.12)]
        for shape in [0.75, 1.0, 4.0 / 3, 16.0 / 9] {
            #expect(try page(.made(shape, faces: faces)).name != "fills", "\(shape)")
        }
        // Somebody far behind them has no say.
        let passer = box(0.02, 0.3, 0.03, 0.03)
        let friend = box(0.4, 0.3, 0.2, 0.2)
        let frame = TemplateFrame(
            aspect: 0.75, framing: TemplateFrame.made(0.75, faces: [friend, passer]).framing
        )
        #expect(PageComposer.compose([frame], shape: .full)?.name == "fills")
    }

    @Test("A whole figure keeps its hands, somebody near may lose a shoulder")
    func people() throws {
        func window(face: Double) -> NormalizedRect? {
            CropWindow.solve(.made(
                1, faces: [box(0.5 - face / 2, 0.12, face, face)], people: [box(0.2, 0.1, 0.6, 0.85)]
            ), aspect: 0.5, keeping: 0)?.rect
        }
        #expect(window(face: 0.08) == nil)
        #expect(window(face: 0.2) != nil)
    }

    @Test("The words do not stand on a face where another page keeps them off it")
    func facesAndWords() throws {
        // At the foot of the picture, where the caption is.
        let low = TemplateFrame.made(0.6, faces: [box(0.2, 0.86, 0.2, 0.1)])
        let filling = PageComposition(
            name: "fills", rects: [.full],
            crops: [try #require(CropWindow.solve(
                low, aspect: PageSize.reference.aspect, keeping: 0
            )).rect]
        )
        #expect(PageComposer.facesUnderWords(filling, [low], on: .reference) == 1)
        let composition = try page(low)
        #expect(composition.name == "top")
        #expect(PageComposer.facesUnderWords(composition, [low], on: .reference) == 0)
    }

    @Test("Nor on a face so large that they cover only its mouth")
    func largeFaceAndWords() throws {
        let close = TemplateFrame.made(0.52, faces: [box(0.25, 0.5, 0.5, 0.48)])
        #expect(try page(close).name == "top")
        // Under the chin there is room for them.
        let higher = TemplateFrame.made(0.52, faces: [box(0.25, 0.36, 0.5, 0.48)])
        #expect(try page(higher).name == "fills")
    }

    @Test("The camera does not stand on the face a picture is of", arguments: phones)
    func facesAndTheCamera(phone: PageSize) throws {
        func name(_ faces: [NormalizedRect]) throws -> String {
            try page(.made(phone.aspect * 1.1, faces: faces), on: phone).name
        }
        let high = box(0.42, 0, 0.16, 0.11), friend = box(0.4, 0.4, 0.2, 0.15)
        // Under the clock the picture is clear of it; a home button has no camera there.
        let frame = TemplateFrame.made(phone.width / phone.roomHeight, faces: [high])
        #expect(try page(frame, on: phone).name == (phone.isShort ? "fills" : "top-nearly"))
        // A passer-by behind the one it is of does not cost the page its size.
        #expect(try name([high, box(0.3, 0.4, 0.4, 0.3)]) == "fills")
        #expect(try name([friend]) == "fills")
    }

    @Test("A wide clip that nothing else fits is seen through a 3:4 window")
    func clips() throws {
        func clip(_ faces: [NormalizedRect] = []) -> TemplateFrame {
            .made(16.0 / 9, across: 0...1, faces: faces, isVideo: true)
        }
        let composition = try page(clip())
        #expect(composition.name == "clip" && composition.crops[0].height == 1)
        let place = points(composition, on: .reference)[0]
        #expect(abs(place.width / place.height - 0.75) < 1e-6)
        // It moves to a face, and two faces far apart keep the clip whole.
        let aside = try page(clip([box(0.08, 0.3, 0.1, 0.2)]))
        #expect(aside.name == "clip" && aside.crops[0].x < 0.08)
        #expect(try page(clip([box(0.05, 0.3, 0.1, 0.2), box(0.85, 0.3, 0.1, 0.2)])).name == "whole")
        // A photograph is never seen that way.
        #expect(try page(.made(16.0 / 9, across: 0...1)).name == "whole")
    }

    /// Two people at the two sides whose faces were found in no moment.
    @Test("Nobody is cut out of a wide clip", arguments: phones)
    func nobodyIsCutOut(phone: PageSize) throws {
        func seen(
            _ people: [NormalizedRect], onStill: [NormalizedRect] = [], _ aspect: Double = 16.0 / 9
        ) throws -> PageComposition {
            try page(.made(
                aspect, across: 0...1, people: onStill, inFilm: people, isVideo: true
            ), on: phone)
        }
        let left = box(0.05, 0.25, 0.15, 0.6), right = box(0.7, 0.2, 0.15, 0.65)
        for people in [[left, right], [left, box(0.3, 0.3, 0.1, 0.5), box(0.5, 0.2, 0.1, 0.6), right]] {
            let page = try seen(people)
            // As wide as they need and no wider, and larger than the whole of it was.
            #expect(people.allSatisfy { lost($0, page.crops[0]) < 1e-9 })
            #expect(abs(page.crops[0].width - (right.x + right.width - left.x)) < 1e-6)
            #expect(page.rects[0].width > 1 - 1e-9)
            #expect(page.rects[0].height > phone.aspect / (16.0 / 9) * 1.15)
        }
        // From one side to the other it stands whole.
        #expect(try seen([box(-0.01, 0.2, 0.2, 0.7), box(0.85, 0.2, 0.16, 0.7)]).crops == [.full])
        // One of the two is on the still, the other comes later.
        #expect(try lost(left, seen([right], onStill: [left]).crops[0]) < 1e-9)
        // One alone, somebody small behind them and a clip with nobody are seen as before.
        for (people, aspect) in [([right], 16.0 / 9), ([right, box(0.02, 0.4, 0.04, 0.1)], 16.0 / 9), ([], 1.5)] {
            let page = try seen([], onStill: people, aspect)
            #expect(page.name == "clip")
            #expect(abs(page.crops[0].width * aspect - max(0.75, phone.width / phone.roomHeight)) < 1e-6)
            #expect(people.isEmpty || lost(right, page.crops[0]) < 0.17)
        }
        // A face is a reason too, and beside it there are hair and a shoulder.
        let faces = [box(0.1, 0.3, 0.1, 0.2), box(0.75, 0.3, 0.1, 0.2)]
        let two = try page(.made(16.0 / 9, faces: faces, inFilm: [], isVideo: true), on: phone)
        #expect(two.name == "clip" && faces.allSatisfy { lost($0, two.crops[0]) < 1e-9 })
        #expect(two.crops[0].x + two.crops[0].width > 0.94)
    }

    /// The window that is as wide as two people need shows the dog that sits beside them,
    /// and goes round a name on a wall, not through it.
    @Test("What stands beside the people of a wide clip stays in it", arguments: phones)
    func whatStandsBesideThemStays(phone: PageSize) throws {
        let (left, right) = (box(0.05, 0.2, 0.15, 0.7), box(0.55, 0.2, 0.15, 0.7))
        func seen(dog: NormalizedRect? = nil, name: NormalizedRect? = nil) throws -> NormalizedRect {
            try page(.made(
                16.0 / 9, across: 0...1, people: [left, right], inFilm: [left, right],
                animals: dog.map { [$0] } ?? [], words: name.map { [$0] } ?? [], isVideo: true
            ), on: phone).crops[0]
        }
        let alone = try seen()
        #expect(abs(alone.x + alone.width - 0.7) < 1e-6)
        let dog = box(0.75, 0.5, 0.18, 0.4)
        #expect(try lost(dog, seen(dog: dog)) < 1e-9)
        #expect(try seen(dog: box(0.75, 0.5, 0.05, 0.1)) == alone, "a speck far off")
        #expect(try abs(seen(name: box(0.6, 0.05, 0.3, 0.08)).width - 0.85) < 1e-6)
        #expect(try seen(name: box(0.72, 0.05, 0.2, 0.08)) == alone, "beside the edge")
        #expect(try seen(name: box(0.6, 0.05, 0.3, 0.01)) == alone, "too small to read")
        #expect(try seen(dog: box(0.9, 0.5, 0.12, 0.4), name: box(-0.02, 0.05, 0.2, 0.08)) == .full)
    }

    /// Four times as wide as high, somebody a third as high as the strip is a hundredth of it.
    @Test("Nobody is cut off the end of a panorama", arguments: phones)
    func nobodyIsCutOffAPanorama(phone: PageSize) throws {
        let group = [0.4, 0.45, 0.5].map { box($0, 0.3, 0.04, 0.55) }, apart = box(0.05, 0.5, 0.03, 0.36)
        for aspect in [4, 16.0 / 3] {
            #expect(try page(.made(aspect, across: 0.35...0.6, people: group), on: phone).crops[0].width < 0.99)
            let whole = try page(.made(aspect, across: 0.35...0.6, people: group + [apart]), on: phone)
            #expect(lost(apart, whole.crops[0]) < 0.17)
        }
    }

    /// They stand further off than somebody who comes near the lens at another moment, or
    /// far off with nobody else there.
    @Test("Nobody is cut out of a wide clip for being small", arguments: phones)
    func nobodySmallIsCutOut(phone: PageSize) throws {
        let (left, right) = (box(0.05, 0.35, 0.1, 0.42), box(0.8, 0.35, 0.1, 0.42))
        let (farLeft, farRight) = (box(0.05, 0.4, 0.05, 0.25), box(0.85, 0.4, 0.05, 0.25))
        let near = box(0.35, 0, 0.3, 1)
        for (people, eye) in [
            ([left, right, near, left, right], 0...1.0), ([left, right, near], 0.4...0.6),
            ([farLeft, farRight], 0...1), ([farLeft, farRight, near], 0...1),
        ] {
            let page = try page(.made(16.0 / 9, across: eye, inFilm: people, isVideo: true), on: phone)
            #expect(people.allSatisfy { lost($0, page.crops[0]) < 1e-9 }, "\(people.count) \(eye)")
            #expect(page.crops[0].width < 0.86)
        }
        // In each moment by itself they are those who matter. Whoever strolls by on the far
        // side of a park is not, though nobody else was found.
        #expect(CropWindow.peopleThatMatter(in: [left, near, right]) == [near])
        #expect(CropWindow.peopleThatMatter(in: [farLeft, farRight]) == [farLeft, farRight])
        #expect(CropWindow.peopleThatMatter(in: [box(0.05, 0.2, 0.03, 0.11)]).isEmpty)
    }

    /// A clip that an earlier version measured shows what it showed, until it is looked
    /// through once.
    @Test("A clip nobody has looked through keeps the page it had", arguments: phones)
    func aClipOfAnEarlierVersion(phone: PageSize) throws {
        func seen(_ aspect: Double, _ people: [NormalizedRect], _ faces: [NormalizedRect] = []) throws -> PageComposition {
            try page(.made(aspect, across: 0...1, faces: faces, people: people, isVideo: true), on: phone)
        }
        let near = box(0.1, 0.1, 0.25, 0.85), far = box(0.93, 0.4, 0.02, 0.08)
        #expect(try seen(16.0 / 9, [near, far]) == seen(16.0 / 9, [near]))
        // Somebody near the lens, with a small one far behind.
        let her = box(0.0821, 0.0045, 0.9229, 0.99), child = box(0.0748, 0.4157, 0.0749, 0.2667)
        let face = [box(0.4489, 0.0709, 0.2061, 0.2748)]
        #expect(try seen(4.0 / 3, [her, child], face) == seen(4.0 / 3, [her], face))
        // Two far apart did not change the window, nor did two faces.
        let two = [box(0.05, 0.25, 0.15, 0.6), box(0.7, 0.2, 0.15, 0.65)]
        #expect(try abs(seen(16.0 / 9, two).crops[0].width * 16 / 9
            - max(0.75, phone.width / phone.roomHeight)) < 1e-6)
        let faces = [box(0.05, 0.3, 0.1, 0.2), box(0.85, 0.3, 0.1, 0.2)]
        for frame in [
            TemplateFrame(aspect: 16.0 / 9, faces: faces, isVideo: true),
            .made(16.0 / 9, faces: faces, isVideo: true),
        ] { #expect(try page(frame, on: phone).name == "whole") }
        // And the file it is in opens as it did.
        let old = Data(#"{"faces":[],"people":[],"animals":[],"words":[],"attentionColumns":[],"attentionRows":[],"objectColumns":[],"objectRows":[],"light":[]}"#.utf8)
        #expect(try JSONDecoder().decode(PhotoFraming.self, from: old).peopleInFilm == nil)
        for people in [nil, [], two] {
            let framing = PhotoFraming(people: [her], peopleInFilm: people)
            #expect(try JSONDecoder().decode(PhotoFraming.self, from: JSONEncoder().encode(framing)) == framing)
        }
    }

    @Test("Every shape, every subject, every phone", arguments: phones)
    func everything(phone: PageSize) throws {
        for shape in shapes {
            for step in 0..<9 {
                let x = Double(step) * 0.1
                let face = box(x, 0.02 + 0.09 * Double(step), 0.12, 0.1)
                for isVideo in [false, true] {
                    _ = try page(.made(
                        shape, across: x...(x + 0.12), faces: [face], isVideo: isVideo
                    ), on: phone)
                }
            }
        }
    }
}

@Suite("Several pictures on a page")
struct SeveralPicturesTests {
    private func compose(
        _ frames: [TemplateFrame], _ shape: PageShape, on page: PageSize = .reference,
        after previous: PageComposition? = nil
    ) -> PageComposition? {
        PageComposer.compose(frames, shape: shape, on: page, after: previous)
    }

    /// From one side of the glass to the other, a hairline apart, and none
    /// smaller than its row allows.
    private func checkEdges(
        _ composition: PageComposition, of frames: [TemplateFrame], on page: PageSize
    ) {
        check(composition, of: frames, on: page, "\(frames.map(\.aspect))")
        let rows = Dictionary(grouping: points(composition, on: page)) { ($0.y * 10).rounded() }
            .sorted { $0.key < $1.key }.map { $0.value.sorted { $0.x < $1.x } }
        for row in rows {
            #expect(abs(row[0].x) < 0.01 && abs(row[row.count - 1].right - page.width) < 0.01)
            for (left, right) in zip(row, row.dropFirst()) {
                #expect(abs(right.x - left.right - PageComposer.hairline) < 0.01)
                #expect(abs(right.height - left.height) < 0.01)
            }
        }
        for (upper, lower) in zip(rows, rows.dropFirst()) {
            #expect(abs(lower[0].y - upper[0].foot - PageComposer.hairline) < 0.01)
        }
    }

    @Test("Rows fill the phone when each can give up the same small share")
    func rowsFill() throws {
        for frames in [
            [1.5, 1.5, 1.5], [1.4, 1.5, 1.6], [1.0, 0.95], [4.0 / 3, 0.75],
        ].map({ $0.map { TemplateFrame.made($0) } }) {
            let composition = try #require(compose(frames, frames.count == 2 ? .band : .stack))
            #expect(composition.name == "rows" && composition.fill > 0.99)
            let shares = composition.crops.map { $0.width * $0.height }
            #expect(try #require(shares.max()) - #require(shares.min()) < 1e-6)
            checkEdges(composition, of: frames, on: .reference)
        }
    }

    @Test("Else they grow as far as they can, else they stand whole")
    func rowsGrow() throws {
        let some = [1.5, 1.5].map { TemplateFrame.made($0, across: 0.15...0.85) }
        let grown = try #require(compose(some, .band))
        #expect(grown.name == "rows-grown" && grown.fill > 0.65)
        let all = [1.5, 1.5].map { TemplateFrame.made($0, faces: [box(0.03, 0.2, 0.94, 0.6)]) }
        #expect(try #require(compose(all, .band)).name == "rows-whole")
        let unknown = [1.5, 1.5].map { TemplateFrame(aspect: $0) }
        let whole = try #require(compose(unknown, .band))
        #expect(whole.name == "rows-whole" && whole.crops == [.full, .full])
        for frames in [some, all, unknown] {
            checkEdges(try #require(compose(frames, .band)), of: frames, on: .reference)
        }
    }

    @Test("Rows that nearly fill the phone leave one strip, under its clock", arguments: phones)
    func rowsNearlyFill(phone: PageSize) throws {
        let high = phone.height - phone.strip
        // Whole they are this much lower.
        func shape(_ missing: Double) -> Double {
            2 * phone.width / ((high - PageComposer.hairline) * (1 - missing))
        }
        // Something at either edge.
        let dogs = [box(0, 0.1, 0.3, 0.8), box(0.7, 0.1, 0.3, 0.8)]
        for missing in [0.02, 0.05, 0.075] {
            let friends = [0, 1].map { _ in TemplateFrame.made(shape(missing), animals: dogs) }
            let composition = try #require(compose(friends, .band, on: phone))
            #expect(composition.name == "rows-nearly", "\(missing)")
            let place = points(composition, on: phone)
            #expect(abs(place[0].y - phone.strip) < 0.01)
            #expect(abs(place[1].foot - phone.height) < 0.01)
            checkEdges(composition, of: friends, on: phone)
        }
        // A face and a line of letters keep what they need, and so does anybody
        // when the strip would cost more than a few per cent. Where no lower page
        // has room for them they get pages of their own.
        for other in [
            TemplateFrame.made(shape(0.06), faces: [box(0.03, 0.1, 0.94, 0.8)]),
            TemplateFrame.made(shape(0.06), words: [box(0, 0.4, 0.2, 0.1), box(0.8, 0.4, 0.2, 0.1)]),
            TemplateFrame.made(shape(0.12), animals: dogs),
        ] {
            guard let composition = compose([other, other], .band, on: phone) else { continue }
            #expect(composition.name != "rows" && composition.name != "rows-nearly")
            checkEdges(composition, of: [other, other], on: phone)
        }
    }

    @Test("The strip is not worth a part of a small face at the edge", arguments: phones)
    func stripAndFaces(phone: PageSize) throws {
        let high = phone.height - phone.strip
        let shape = 2 * phone.width / ((high - PageComposer.hairline) * 0.98)
        func name(_ width: Double) -> String? {
            let faces = [box(0, 0.3, width, 0.2), box(1 - width, 0.3, width, 0.2)]
            let friends = TemplateFrame.made(shape, faces: faces)
            return compose([friends, friends], .band, on: phone)?.name
        }
        // One per cent of the picture at either side: little of a large face, a
        // sixth of a small one.
        #expect(name(0.3) == "rows-nearly")
        #expect(name(0.06) != "rows-nearly")
    }

    @Test("Pictures that would have to shrink do not share a page", arguments: phones)
    func noShrinking(phone: PageSize) {
        for shape in PageShape.allCases where shape.count > 1 {
            for one in shapes {
                for other in shapes {
                    let frames = (0..<shape.count).map {
                        TemplateFrame.made($0 == 0 ? one : other)
                    }
                    let known = frames.map { FrameGeometry(aspect: $0.aspect, isVideo: false) }
                    guard shape.admits(known, on: phone),
                          let composition = compose(frames, shape, on: phone) else { continue }
                    checkEdges(composition, of: frames, on: phone)
                    // Not lower than it is alone at that width, but for a sliver.
                    #expect(shape == .lead || composition.crops.allSatisfy {
                        $0.height > 1 - CropWindow.sliver - 1e-9
                    })
                }
            }
        }
    }

    @Test("Three portraits: the strongest across the page, two side by side")
    func lead() throws {
        for strongest in 0..<3 {
            let frames = (0..<3).map {
                TemplateFrame.made(0.75, looks: $0 == strongest ? 0.9 : 0.4)
            }
            let composition = try #require(compose(frames, .lead))
            #expect(composition.name == "lead" && composition.fill > 0.99)
            #expect(composition.rects[strongest].width == 1)
            #expect(composition.rects.filter { $0.width < 0.6 }.count == 2)
            checkEdges(composition, of: frames, on: .reference)
        }
        // A face leads before a slightly prettier wall.
        let friend = TemplateFrame.made(0.75, faces: [box(0.4, 0.4, 0.2, 0.15)], looks: 0.5)
        let wall = TemplateFrame.made(0.75, looks: 0.6)
        let composition = try #require(compose([wall, wall, friend], .lead))
        #expect(composition.rects[2].width == 1)
    }

    @Test("Another leads when only then the page fills the phone")
    func nearlyAsStrong() throws {
        // The strongest loses something as soon as it is drawn higher.
        func page(others: Double) throws -> PageComposition {
            let stiff = TemplateFrame.made(1, across: 0...1, looks: 0.6)
            let free = TemplateFrame.made(0.7, looks: others)
            return try #require(compose([stiff, free, free], .lead))
        }
        #expect(try page(others: 0.55).rects[0].width < 1 && page(others: 0.55).name == "lead")
        #expect(try page(others: 0.1).rects[0].width == 1)
    }

    @Test("Two such pages in a row are each other's mirror")
    func mirror() throws {
        let frames = (0..<3).map { TemplateFrame.made(0.75, looks: $0 == 0 ? 0.9 : 0.4) }
        let first = try #require(compose(frames, .lead))
        let second = try #require(compose(frames, .lead, after: first))
        let third = try #require(compose(frames, .lead, after: second))
        #expect(first.rects[0].y < 0.01 && second.rects[0].y > 0.3 && third.rects[0].y < 0.01)
        checkEdges(second, of: frames, on: .reference)
        // Any other page before it changes nothing.
        let alone = try #require(compose([frames[0]], .full))
        #expect(compose(frames, .lead, after: alone) == first)
    }

    @Test("The words cross no face of the two small ones: they go up, or change sides")
    func leadAndWords() throws {
        func friend(at x: Double) -> TemplateFrame {
            .made(0.75, faces: [box(x, 0.45, 0.4, 0.4)], looks: 0.4)
        }
        let large = TemplateFrame.made(0.75, looks: 0.9), view = TemplateFrame.made(0.75, looks: 0.4)
        func isLow(_ page: PageComposition) -> Bool { page.rects[0].y > 0.3 }
        let frames = [large, friend(at: 0.1), view]
        let first = try #require(compose(frames, .lead))
        #expect(isLow(first) && first.rects[1].x < first.rects[2].x)
        // The next one has to have the large one on top, and there they change sides.
        let second = try #require(compose(frames, .lead, after: first))
        #expect(!isLow(second) && second.rects[1].x > second.rects[2].x)
        checkEdges(second, of: frames, on: .reference)
        // On the other side the buttons would stand on this one: then twice the same page.
        let middle = [large, friend(at: 0.3), view]
        let third = try #require(compose(middle, .lead, after: first))
        #expect(isLow(third))
        for page in [(frames, first), (frames, second), (middle, third)] {
            #expect(PageComposer.facesUnderWords(page.1, page.0, on: .reference) == 0)
        }
    }

    @Test("Three that leave the words nowhere but on a face are no page together")
    func leadAndNoRoomForWords() throws {
        // Faces from edge to edge that cannot give up a little of their height either.
        let close = TemplateFrame.made(0.5, down: 0...1, faces: [box(0.05, 0.02, 0.9, 0.96)])
        #expect(compose([close, close, close], .lead) == nil)
        // Rows of such pictures are, with the words on as few as can be.
        let wide = TemplateFrame.made(0.95, down: 0...1, faces: [box(0.05, 0.02, 0.9, 0.96)])
        let rows = try #require(compose([wide, wide], .band))
        #expect(PageComposer.facesUnderWords(rows, [wide, wide], on: .reference) == 1)
    }

    @Test("Of two arrangements the one that keeps the words off a face")
    func arrangement() throws {
        // A face where the caption would stand, if this one were the lower.
        let person = TemplateFrame.made(1.05, faces: [box(0.1, 0.68, 0.16, 0.16)])
        let view = TemplateFrame.made(1.05)
        let own = try #require(compose([view, view], .band))
        #expect(own.rects[0].y < own.rects[1].y)
        #expect(PageComposer.facesUnderWords(own, [view, person], on: .reference) == 1)
        let turned = try #require(compose([view, person], .band))
        #expect(turned.rects[0].y > turned.rects[1].y)
        #expect(PageComposer.facesUnderWords(turned, [view, person], on: .reference) == 0)
        checkEdges(turned, of: [view, person], on: .reference)
    }

    @Test("The camera stays and the name of the app leaves: a face goes under the name first")
    func arrangementUnderTheCamera() throws {
        let underTheName = TemplateFrame.made(1.05, faces: [box(0.101, 0.117, 0.14, 0.071)])
        // Large, with a corner of it under the camera.
        let underTheCamera = TemplateFrame.made(1.05, faces: [box(0.181, 0.021, 0.279, 0.377)])
        for frames in [[underTheName, underTheCamera], [underTheCamera, underTheName]] {
            let composition = try #require(compose(frames, .band))
            let isFirst = frames[0] == underTheName
            #expect((composition.rects[0].y < composition.rects[1].y) == isFirst)
        }
    }

    @Test("A family does not give up its place because the camera stands on somebody's hair")
    func arrangementWithHairUnderTheCamera() throws {
        let view = TemplateFrame.made(1.05)
        let hair = TemplateFrame.made(1.05, faces: [box(0.5, 0.07, 0.19, 0.22)])
        let eyes = TemplateFrame.made(1.05, faces: [box(0.5, 0.035, 0.19, 0.15)])
        for (person, staysFirst) in [(hair, true), (eyes, false)] {
            let composition = try #require(compose([person, view], .band))
            #expect((composition.rects[0].y < composition.rects[1].y) == staysFirst)
        }
    }

    @Test("Of those that keep the words off every face, the one with most faces clear at the top")
    func arrangementAtTheTop() throws {
        // Friends whose faces the camera and the menu would stand on.
        let friends = TemplateFrame.made(1.05, faces: [
            box(0.42, 0.01, 0.14, 0.1), box(0.8, 0.14, 0.14, 0.1),
        ])
        let view = TemplateFrame.made(1.05)
        let turned = try #require(compose([friends, view], .band))
        #expect(turned.rects[0].y > turned.rects[1].y)
        checkEdges(turned, of: [friends, view], on: .reference)
        // Not when the words at the foot would then stand on one.
        let low = TemplateFrame.made(1.05, faces: [
            box(0.42, 0.01, 0.14, 0.1), box(0.1, 0.72, 0.16, 0.16),
        ])
        let kept = try #require(compose([low, view], .band))
        #expect(kept.rects[0].y < kept.rects[1].y)
    }

    @Test("Rows that cannot fill the glass reach from its upper edge to the words")
    func rowsAboveTheWords() throws {
        // Two friends so far apart that neither page higher than this leaves them whole.
        let friends = [box(0.13, 0.3, 0.04, 0.05), box(0.84, 0.3, 0.04, 0.05)]
        let frames = [0, 1].map { _ in TemplateFrame.made(4.0 / 3, faces: friends) }
        let composition = try #require(compose(frames, .band))
        let places = points(composition, on: .reference)
        #expect(composition.name == "rows-grown" && abs(places[0].y) < 0.01)
        #expect(abs(places[1].foot - PageSize.reference.roomBottom) < 0.01)
        checkEdges(composition, of: frames, on: .reference)
    }

    @Test("A crop in a row is held to the same sharpness")
    func sharpness() throws {
        let coarse = [1.5, 1.5].map { TemplateFrame.made($0, pixelWidth: 500) }
        #expect(try #require(compose(coarse, .band)).crops.allSatisfy { $0.width >= 0.9 })
        let fine = [1.5, 1.5].map { TemplateFrame.made($0, pixelWidth: 3000) }
        #expect(try #require(compose(fine, .band)).crops.allSatisfy { $0.width < 0.9 })
    }
}

@Suite("The room on every phone")
struct PageSizeTests {
    @Test("The room, the caption and the marks follow each other with air between", arguments: phones)
    func order(phone: PageSize) {
        #expect(phone.captionTop - phone.roomBottom == PageMetrics.clearance)
        #expect(phone.captionFoot < phone.marks.y && phone.marks.foot < phone.height)
        #expect(phone.roomHeight > 0.7 * phone.height)
        #expect(phone.coveringHeight > phone.roomBottom && phone.coveringHeight < phone.height)
        // One as high as the glass above the words starts where the glass does, or under the clock.
        for start in [0, phone.strip] {
            let block = phone.roomBottom - start
            #expect(phone.top(ofBlock: block) == start && phone.isClear(block))
        }
        // The buttons stand beside the words, on the same line.
        let words = phone.caption, buttons = phone.capsule
        #expect(words.right < buttons.x && buttons.right < phone.width)
        #expect(abs((words.y + words.foot) - (buttons.y + buttons.foot)) < 1e-9)
        // As far from the foot of the glass as the wordmark is from its top.
        #expect(phone.height - phone.footCentre == phone.wordmarkCentre)
    }

    @Test("The strip ends under the clock and above the wordmark", arguments: phones)
    func strip(phone: PageSize) {
        #expect(phone.strip > (phone.isShort ? 20 : 40) && phone.strip < phone.wordmark.y)
        let high = phone.height - phone.strip
        #expect(phone.top(ofBlock: high) == phone.strip && phone.isClear(high))
        // A little lower, and it would cut through the words up there.
        #expect(phone.top(ofBlock: high - 1) == (phone.strip + 1) / 2)
    }

    @Test("A block stands in the middle of the glass and never leaves it", arguments: phones)
    func blocks(phone: PageSize) {
        for height in stride(from: 100, through: phone.height, by: 7) {
            let top = phone.top(ofBlock: height)
            #expect(top >= 0 && top + height <= phone.height + 1e-9)
            if height <= phone.roomHeight {
                #expect(abs(top - (phone.height - top - height)) < 1e-9)
                #expect(top + height <= phone.roomBottom + 1e-9)
            }
        }
    }
}
