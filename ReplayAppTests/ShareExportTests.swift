#if DEBUG
@preconcurrency import AVFoundation
import CoreImage
import ImageIO
import ReplayCore
import UniformTypeIdentifiers
import XCTest
@testable import Replay

/// What leaves the app, checked on files the tests draw themselves.
final class ShareExportTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try ShareFolder.make()
    }

    override func tearDown() {
        ShareFolder.remove(folder)
    }

    // MARK: Photographs

    func testPhotographKeepsItsPixelsAndLosesEverythingPrivate() async throws {
        for type in [UTType.heic, .jpeg, .png, .tiff] {
            let original = try Self.photograph(type: type)
            let source = TestSource(photos: ["a": original])
            let files = try await ExportService().export(
                [.photo(assetID: "a")], from: source, named: type.identifier,
                into: folder
            )
            let file = try XCTUnwrap(files.first)
            XCTAssertEqual(files.count, 1)
            let image = try XCTUnwrap(
                CGImageSourceCreateWithURL(file as CFURL, nil)
            )
            let properties = try XCTUnwrap(
                CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [String: Any]
            )
            XCTAssertEqual(CGImageSourceGetType(image) as String?, type.identifier)
            XCTAssertEqual(properties["PixelWidth"] as? Int, 1_200, type.identifier)
            XCTAssertEqual(properties["PixelHeight"] as? Int, 900, type.identifier)
            XCTAssertEqual(properties["Orientation"] as? Int, 6, type.identifier)
            XCTAssertNil(properties["{GPS}"], type.identifier)
            XCTAssertNil(properties["{MakerApple}"], type.identifier)
            XCTAssertTrue(SharedPhotoFile.isClean(image), type.identifier)
            // The day it was taken is not a secret, and Photos sorts by it.
            let exif = properties["{Exif}"] as? [String: Any]
            XCTAssertEqual(
                exif?["DateTimeOriginal"] as? String, "2001:02:03 04:05:06",
                type.identifier
            )
            // Not one private word is left anywhere in the bytes.
            let bytes = try Data(contentsOf: file)
            for word in Self.privateWords {
                XCTAssertNil(bytes.range(of: Data(word.utf8)), "\(type) \(word)")
            }
        }
    }

    func testHeicIsNotCompressedAgain() throws {
        let original = try Self.photograph(type: .heic)
        let copy = try XCTUnwrap(SharedPhotoFile.make(from: original))
        XCTAssertEqual(try Self.pixels(of: original), try Self.pixels(of: copy.data))
    }

    /// Cameras and editors leave things ImageIO never mentions: comments, their
    /// own blocks, and behind the picture a whole clip or a second photograph.
    /// Each one is tried on a photograph that is otherwise clean and on one
    /// that is not, because those take different ways through the code.
    func testNothingHiddenInAFileTravels() throws {
        func segment(_ marker: UInt8, _ text: String) -> [UInt8] {
            let body = Array(text.utf8)
            let length = body.count + 2
            return [0xFF, marker, UInt8(length >> 8), UInt8(length & 255)] + body
        }
        let word = "HIDDENWORD"
        let blocks = segment(0xFE, word) + segment(0xE6, "GoPro\0" + word)
            + segment(0xE1, "http://ns.adobe.com/xmp/extension/\0" + word)
        let clip = [0, 0, 0, 18] + Array("mpvd".utf8) + Array(word.utf8)
        let text = [0, 0, 0, 12] + Array("tEXt".utf8) + [65, 0]
            + Array(word.utf8) + [0, 0, 0, 0]

        for isPrivate in [false, true] {
            let properties = isPrivate ? Self.privateProperties : [:]
            let jpeg = try Self.photograph(type: .jpeg, properties: properties)
            let second = try Self.photograph(type: .jpeg)
            let png = try Self.photograph(type: .png, properties: properties)
            let heic = try Self.photograph(type: .heic, properties: properties)
            // Behind the first block, which has to stay first.
            let first = 4 + Int(jpeg[4]) << 8 + Int(jpeg[5])
            let files: [(String, Data)] = [
                ("blocks", jpeg[..<first] + blocks + jpeg[first...]),
                ("clip behind a JPEG", jpeg + clip),
                ("photograph behind a JPEG", jpeg + second),
                ("text in a PNG", png[..<33] + text + png[33...]),
                ("clip behind a PNG", png[..<33] + text + png[33...] + clip),
                ("clip behind a HEIC", heic + clip),
            ]
            for (name, file) in files {
                let name = "\(name), private: \(isPrivate)"
                let copy = try XCTUnwrap(SharedPhotoFile.make(from: file), name)
                for word in Self.privateWords + [word] {
                    XCTAssertNil(copy.data.range(of: Data(word.utf8)), name)
                }
                XCTAssertEqual(
                    try Self.pixels(of: copy.data), try Self.pixels(of: file), name
                )
            }
        }
    }

    func testHDRPhotographStaysHDR() throws {
        for gainMap in GainMap.allCases {
            for type in [UTType.heic, .jpeg] {
                let original = try Self.hdrPhotograph(type: type, gainMap: gainMap)
                let before = Self.headroom(of: original)
                #if targetEnvironment(simulator)
                // The simulator cannot write the newer kind, only read it.
                if gainMap == .standard, before <= 1 { continue }
                #endif
                XCTAssertGreaterThan(before, 2, "\(type) \(gainMap)")
                let copy = try XCTUnwrap(SharedPhotoFile.make(from: original))
                XCTAssertEqual(
                    Self.headroom(of: copy.data), before, accuracy: 0.05,
                    "\(type) \(gainMap)"
                )
                // Bright, and still in colour.
                let source = try XCTUnwrap(
                    CGImageSourceCreateWithData(copy.data as CFData, nil)
                )
                let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
                XCTAssertTrue(
                    Bitmap(image).isClose(to: (51, 128, 179), x: 700, y: 500, within: 12),
                    "\(type) \(gainMap)"
                )
                for word in Self.privateWords {
                    XCTAssertNil(copy.data.range(of: Data(word.utf8)), word)
                }
            }
        }
    }

    // MARK: Clips

    func testClipKeepsItsLengthSizeAndSoundAndLosesItsLocation() async throws {
        let original = folder.appending(path: "original.mov")
        try await Self.makeClip(at: original)
        let wasPlaced = try await ExportService.namesAPlace(AVURLAsset(url: original))
        XCTAssertTrue(wasPlaced, "the test clip has to start with a location")

        let files = try await ExportService().export(
            [.clip(assetID: "a")],
            from: TestSource(clips: ["a": original]), into: folder
        )
        let asset = AVURLAsset(url: try XCTUnwrap(files.first))
        let isPlaced = try await ExportService.namesAPlace(asset)
        XCTAssertFalse(isPlaced)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 2, accuracy: 0.1)
        let video = try await asset.loadTracks(withMediaType: .video)
        let size = try await XCTUnwrap(video.first).load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 320, height: 240))
        let audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audio.count, 1)
        let metadata = try await asset.loadTracks(withMediaType: .metadata)
        XCTAssertTrue(metadata.isEmpty)
    }

    /// Some cameras write where they are as a line of text under the picture.
    func testClipLosesItsTextTrackAndKeepsItsSound() async throws {
        let original = folder.appending(path: "original.mov")
        try await Self.makeClip(at: original, caption: "HIDDENWORD")
        XCTAssertNotNil(
            try Data(contentsOf: original).range(of: Data("HIDDENWORD".utf8))
        )
        let files = try await ExportService().export(
            [.clip(assetID: "a")],
            from: TestSource(clips: ["a": original]), into: folder
        )
        let file = try XCTUnwrap(files.first)
        XCTAssertNil(try Data(contentsOf: file).range(of: Data("HIDDENWORD".utf8)))
        let asset = AVURLAsset(url: file)
        let kinds = try await asset.load(.tracks).map(\.mediaType)
        XCTAssertEqual(Set(kinds), [.video, .audio])
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 2, accuracy: 0.1)
    }

    // MARK: Pages

    func testPageMatchesThePlanWithinAPixel() async throws {
        let ids = ["red", "green", "blue"]
        var top = 100.0
        let page = SharedPage(
            pictures: zip(ids, [330.0, 247.5, 220]).map { id, height in
                defer { top += height + 2 }
                return PagePicture(assetID: id, x: 0, y: top, width: 440, height: height)
            },
            mount: PlateColor(red: 0, green: 0, blue: 0)
        )
        try await assertDrawn(page, colours: [
            "red": (255, 0, 0), "green": (0, 255, 0), "blue": (0, 0, 255),
        ])
    }

    func testCroppedPageShowsTheWindowAndNothingElse() async throws {
        // Left half red, right half green, and the window is the right half.
        let page = SharedPage(
            pictures: [
                PagePicture(
                    assetID: "half", x: 20, y: 100, width: 190, height: 190,
                    crop: NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 1)
                ),
                PagePicture(assetID: "blue", x: 230, y: 100, width: 190, height: 190),
            ],
            mount: PlateColor(red: 0, green: 0, blue: 0)
        )
        try await assertDrawn(page, colours: [
            "half": (0, 255, 0), "blue": (0, 0, 255),
        ])
    }

    /// Finds every photograph's edges in the finished file and compares them
    /// with the plan.
    private func assertDrawn(
        _ page: SharedPage, colours: [String: (Int, Int, Int)]
    ) async throws {
        let files = try await ExportService().export(
            [.page(page)], from: TestSource(), into: folder
        )
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(
            try XCTUnwrap(files.first) as CFURL, nil
        ))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let bounds = page.bounds
        let scale = Double(image.width) / bounds.width
        XCTAssertEqual(Double(image.height), bounds.height * scale, accuracy: 1)
        let bitmap = Bitmap(image)
        for picture in page.pictures {
            let colour = try XCTUnwrap(colours[picture.assetID])
            let left = (picture.x - bounds.minX) * scale
            let top = (picture.y - bounds.minY) * scale
            let right = left + picture.width * scale
            let bottom = top + picture.height * scale
            let midX = Int((left + right) / 2), midY = Int((top + bottom) / 2)
            // Colour is checked inside, edges by brightness: a JPEG keeps
            // brightness for every pixel and colour for every second one.
            for (x, y) in [
                (midX, midY), (Int(left) + 6, midY), (Int(right) - 6, midY),
            ] {
                XCTAssertTrue(
                    bitmap.isClose(to: colour, x: x, y: y), picture.assetID
                )
            }
            let half = bitmap.brightness(x: midX, y: midY) / 2
            func isPicture(_ x: Int, _ y: Int) -> Bool {
                bitmap.brightness(x: x, y: y) > half
            }
            func edge(_ from: Int, _ step: Int, _ end: Int,
                      _ inside: (Int) -> Bool) -> Int {
                var at = from
                while at != end, inside(at) { at += step }
                return at
            }
            let across = { (x: Int) in isPicture(x, midY) }
            let down = { (y: Int) in isPicture(midX, y) }
            XCTAssertEqual(Double(edge(midX, -1, -1, across) + 1), left, accuracy: 1)
            XCTAssertEqual(Double(edge(midX, 1, image.width, across)), right, accuracy: 1)
            XCTAssertEqual(Double(edge(midY, -1, -1, down) + 1), top, accuracy: 1)
            XCTAssertEqual(Double(edge(midY, 1, image.height, down)), bottom, accuracy: 1)
        }
    }

    // MARK: Posts

    private static let phone = PageSize(width: 440, height: 956)

    private static func post(
        _ pictures: [PagePicture], faces: [String: [NormalizedRect]] = [:],
        framings: [String: PhotoFraming] = [:], scan: [String: [NormalizedRect]] = [:],
        on phone: PageSize = phone, place: String? = "Porto", date: String = "2025"
    ) -> SharedPost {
        SharedPost(
            page: SharedPage(
                pictures: pictures, mount: PlateColor(red: 0.1, green: 0.06, blue: 0.03)
            ),
            frames: Dictionary(uniqueKeysWithValues: pictures.map {
                ($0.assetID, TemplateFrame(
                    aspect: $0.drawnWidth / $0.drawnHeight, faces: scan[$0.assetID] ?? [],
                    framing: framings[$0.assetID] ?? PhotoFraming(faces: faces[$0.assetID] ?? [])
                ))
            }),
            place: place, date: date
        ).laidOut(from: phone)
    }

    /// A photograph of 3 by 4 that fills the phone from edge to edge.
    private static func filling(_ id: String, on phone: PageSize = phone) -> PagePicture {
        let width = phone.aspect / 0.75
        return PagePicture(
            assetID: id, x: 0, y: 0, width: phone.width, height: phone.height,
            crop: NormalizedRect(x: (1 - width) / 2, y: 0, width: width, height: 1)
        )
    }

    private func sent(_ post: SharedPost) async throws -> (file: URL, image: CGImage) {
        let files = try await ExportService().export(
            [.post(post)], from: TestSource(), named: UUID().uuidString, into: folder
        )
        let file = try XCTUnwrap(files.first)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
        return (file, try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)))
    }

    /// The rows and columns of white letters in one part of the picture.
    private func letters(in area: CGRect, of image: CGImage) -> CGRect {
        let bitmap = Bitmap(image)
        var found = CGRect.null
        for y in Int(area.minY)..<Int(area.maxY) {
            for x in Int(area.minX)..<Int(area.maxX) where bitmap.brightness(x: x, y: y) > 200 {
                found = found.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return found
    }

    func testAPostHasItsWordsAndTheNameOfTheAppOnOneLine() async throws {
        let square = PagePicture(assetID: "blue", x: 0, y: 258, width: 440, height: 440)
        for place in [nil, "Porto"] {
            let (file, image) = try await sent(Self.post([square], place: place))
            XCTAssertEqual([image.width, image.height], [1_080, 1_920])
            let words = letters(in: CGRect(x: 0, y: 1_690, width: 540, height: 230), of: image)
            let name = letters(in: CGRect(x: 872, y: 1_690, width: 208, height: 230), of: image)
            XCTAssertEqual(words.minX, 54, accuracy: 6)
            XCTAssertEqual(name.maxX, 1_080 - 54, accuracy: 6)
            XCTAssertEqual(words.maxY, name.maxY, accuracy: 2, "one baseline")
            // The date alone is as high as the name; the place stands over it.
            XCTAssertEqual(words.height, place == nil ? name.height : name.height + 60, accuracy: 8)

            // The icon's outline before the name: the left half a third of its width lower.
            let sign = letters(in: CGRect(x: 540, y: 1_690, width: 332, height: 230), of: image)
            guard !sign.isNull else { return XCTFail("no sign before the name") }
            XCTAssertEqual(sign.width, 30, accuracy: 2)
            XCTAssertEqual(sign.height, 40, accuracy: 2)
            XCTAssertEqual(name.minX - sign.maxX, 15, accuracy: 3)
            XCTAssertEqual(sign.midY, name.midY, accuracy: 2)
            let half = CGRect(x: sign.minX, y: 1_690, width: sign.width / 2 - 2, height: 230)
            let left = letters(in: half, of: image)
            let right = letters(in: half.offsetBy(dx: sign.width / 2 + 2, dy: 0), of: image)
            XCTAssertEqual(left.minY - right.minY, 10, accuracy: 2)
            XCTAssertEqual(left.maxY - right.maxY, 10, accuracy: 2)

            // Nothing of the photographs but their pixels.
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
            let properties = try XCTUnwrap(
                CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            )
            XCTAssertNil(properties[kCGImagePropertyGPSDictionary])
            XCTAssertNil(properties[kCGImagePropertyMakerAppleDictionary])
            XCTAssertTrue(ReplayMark.isPresent(in: properties), "it would come back as a memory")
            // The ground and the photograph are the page's.
            let bitmap = Bitmap(image)
            XCTAssertTrue(bitmap.isClose(to: (26, 15, 8), x: 540, y: 100, within: 8))
            XCTAssertTrue(bitmap.isClose(to: (0, 0, 255), x: 540, y: 960, within: 40))
        }
    }

    /// White type needs 4.5 to 1, over a white photograph too, and under the name as
    /// much as under the words.
    func testTheWordsOfAPostReadOverAWhitePhotograph() async throws {
        let post = Self.post([Self.filling("white")])
        XCTAssertEqual(post.page.bounds, CGRect(x: 0, y: 0, width: 360, height: 640))
        let bitmap = Bitmap(try await sent(post).image)
        for y in [1_722, 1_776, 1_830] {
            for x in [20, 540, 700, 1_060] {
                let light = pow((bitmap.brightness(x: x, y: y) / 255 + 0.055) / 1.055, 2.4)
                XCTAssertGreaterThanOrEqual(1.05 / (light + 0.05), 4.5, "\(x) \(y)")
            }
        }
        XCTAssertGreaterThan(bitmap.brightness(x: 540, y: 900), 250, "and the rest stays white")
    }

    /// Every phone: what its page shows of a photograph, the post shows too.
    func testAPostShowsAllThatThePageShows() throws {
        for phone in [Self.phone, PageSize(width: 375, height: 667), PageSize(width: 402, height: 874)] {
            let full = Self.filling("a", on: phone)
            let half = (phone.height - 2) / 2
            let pages: [[PagePicture]] = [
                [full],
                // Whole, in the room above the words.
                [PagePicture(assetID: "a", x: 0, y: 100, width: phone.width, height: phone.width)],
                // Two that fill the phone and have nothing more to show.
                [0, half + 2].enumerated().map {
                    PagePicture(assetID: "\($0)", x: 0, y: $1, width: phone.width, height: half)
                },
                // One across, two side by side.
                [
                    PagePicture(assetID: "a", x: 0, y: 120, width: phone.width, height: 240),
                    PagePicture(assetID: "b", x: 0, y: 362, width: phone.width / 2 - 1, height: 160),
                    PagePicture(
                        assetID: "c", x: phone.width / 2 + 1, y: 362,
                        width: phone.width / 2 - 1, height: 160
                    ),
                ],
            ]
            for (index, pictures) in pages.enumerated() {
                let post = Self.post(pictures, on: phone), box = post.page.bounds
                let name = "page \(index) of \(phone.height)"
                XCTAssertEqual(post.page.pictures.map(\.assetID), pictures.map(\.assetID), name)
                XCTAssertTrue(
                    CGRect(x: -0.5, y: -0.5, width: 361, height: 641).contains(box), "\(name) \(box)"
                )
                XCTAssertEqual(box.midX, 180, accuracy: 0.01, name)
                for (new, old) in zip(post.page.pictures, pictures) {
                    XCTAssertLessThanOrEqual(new.crop.x, old.crop.x + 1e-9, name)
                    XCTAssertGreaterThanOrEqual(
                        new.crop.x + new.crop.width, old.crop.x + old.crop.width - 1e-9, name
                    )
                    // Two that fill the phone fill this glass too, a little lower.
                    let lost = index == 2 ? SharedPost.mostLost : 0
                    XCTAssertGreaterThanOrEqual(new.crop.y, old.crop.y, name)
                    XCTAssertLessThanOrEqual(
                        new.crop.y + new.crop.height, old.crop.y + old.crop.height + 1e-9, name
                    )
                    XCTAssertGreaterThanOrEqual(
                        new.crop.height, old.crop.height * (1 - lost) - 1e-9, name
                    )
                    // Never pulled out of shape.
                    XCTAssertEqual(
                        new.drawnWidth / new.drawnHeight, old.drawnWidth / old.drawnHeight,
                        accuracy: 0.01, name
                    )
                }
                // Under all of the words or clear of them.
                let glass = SharedPost.glass
                XCTAssertTrue(
                    box.maxY <= glass.captionTop || box.maxY >= glass.captionFoot && box.width > 359,
                    "\(name) \(box)"
                )
            }
        }
    }

    /// Three wide photographs that fill the phone, as the feed lays them out.
    private static func stack(_ ids: [String] = ["a", "b", "c"]) -> [PagePicture] {
        ids.enumerated().map {
            PagePicture(
                assetID: $1, x: 0, y: Double($0) * 319.3, width: 440, height: 317.4,
                crop: NormalizedRect(x: 0, y: 0.02, width: 1, height: 0.96)
            )
        }
    }

    /// What the new page shows of a photograph, from the hair of a face to its chin.
    private func assertWhole(
        _ faces: [String: [NormalizedRect]], in post: SharedPost, _ name: String = "",
        line: UInt = #line
    ) {
        for picture in post.page.pictures {
            let crop = picture.crop
            for face in faces[picture.assetID] ?? [] {
                XCTAssertLessThanOrEqual(
                    crop.y, max(0.02, face.y - 0.35 * face.height) + 1e-6,
                    "\(name) \(picture.assetID)", line: line
                )
                XCTAssertGreaterThanOrEqual(
                    crop.y + crop.height, min(0.98, face.y + face.height) - 1e-6,
                    "\(name) \(picture.assetID)", line: line
                )
            }
        }
    }

    func testThreeWidePhotographsFillTheWidth() throws {
        func face(_ x: Double, _ y: Double) -> NormalizedRect {
            NormalizedRect(x: x, y: y, width: 0.14, height: 0.18)
        }
        let pages: [(String, [String: [NormalizedRect]])] = [
            ("nobody", [:]),
            ("high and low", ["a": [face(0.2, 0.1)], "b": [face(0.5, 0.75)], "c": [face(0.4, 0.12)]]),
            // Somebody at the top and somebody at the foot: the others lose more.
            ("from top to foot", ["b": [face(0.2, 0.08), face(0.6, 0.78)]]),
            // In the middle of the last one the words would be on the chin.
            ("over the words", ["c": [face(0.1, 0.44)]]),
        ]
        for (name, faces) in pages {
            let post = Self.post(Self.stack(), faces: faces)
            XCTAssertEqual(post.page.bounds.width, 360, accuracy: 0.01, name)
            XCTAssertEqual(post.page.bounds.maxY, 640, accuracy: 0.01, name)
            XCTAssertEqual(post.page.bounds.minY, 0, accuracy: 0.01, name)
            assertWhole(faces, in: post, name)
            for picture in post.page.pictures {
                XCTAssertGreaterThanOrEqual(picture.crop.height, 0.72 * 0.96 - 1e-6, name)
                XCTAssertEqual(picture.drawnWidth / picture.drawnHeight, 440 / (317.4 / 0.96), accuracy: 0.001, name)
                for face in faces[picture.assetID] ?? [] {
                    let brow = picture.y + (face.y + 0.2 * face.height - picture.crop.y) * picture.drawnHeight
                    let chin = brow + 0.7 * face.height * picture.drawnHeight
                    XCTAssertTrue(
                        chin <= SharedPost.glass.captionTop || brow >= SharedPost.glass.captionFoot,
                        "\(name): words on a face"
                    )
                }
            }
        }
        let alike = Self.post(Self.stack()).page.pictures.map(\.crop.height)
        XCTAssertEqual(alike[0], alike[1], accuracy: 1e-6)
        XCTAssertEqual(alike[0], alike[2], accuracy: 1e-6)
    }

    /// Heads from top to foot in all of them: then nothing is cut, and the page is as
    /// narrow as it has to be.
    func testAFullWidthIsNotWorthAHead() throws {
        let heads = [0.03, 0.8].map { NormalizedRect(x: 0.3, y: $0, width: 0.14, height: 0.18) }
        let faces = ["a": heads, "b": heads, "c": heads]
        let post = Self.post(Self.stack(), faces: faces)
        assertWhole(faces, in: post)
        XCTAssertLessThanOrEqual(post.page.bounds.maxY, SharedPost.glass.captionTop)
        XCTAssertEqual(post.page.bounds.midX, 180, accuracy: 0.01)
        // One photograph alone keeps its shape: nothing of it goes.
        let alone = Self.post([PagePicture(assetID: "a", x: 0, y: 0, width: 440, height: 956)])
        XCTAssertEqual(alone.page.pictures.first?.crop, .full)
    }

    /// The head of somebody seen from behind, and a dog. Then all of the page is above
    /// the words, as wide as it can be there.
    func testTheWordsStandOnNobodysHead() {
        let dog = PhotoFraming(animals: [NormalizedRect(x: 0.05, y: 0.45, width: 0.25, height: 0.35)])
        let person = PhotoFraming(people: [NormalizedRect(x: 0.4, y: 0.55, width: 0.2, height: 0.4)])
        for (name, framing, foot) in [("dog", dog, 0.87), ("person", person, 0.15)] {
            let post = Self.post(Self.stack(), framings: ["c": framing])
            let box = (framing.animals + framing.people)[0], picture = post.page.pictures[2]
            let top = picture.y + (box.y - picture.crop.y) * picture.drawnHeight
            XCTAssertTrue(
                top + foot * box.height * picture.drawnHeight <= SharedPost.glass.captionTop
                    || top >= SharedPost.glass.captionFoot, "the words are on the \(name)"
            )
            XCTAssertGreaterThan(post.page.bounds.width, 330, name)
        }
        // Where the page on the phone has its own words on the dog, nothing changes.
        let low = PhotoFraming(animals: [NormalizedRect(x: 0.2, y: 0.5, width: 0.6, height: 0.5)])
        XCTAssertEqual(Self.post([Self.filling("a")], framings: ["a": low]).page.bounds.height, 640)
    }

    /// Everything the app knows of a photograph holds an edge back.
    func testALowerPhotographKeepsWhatIsKnownOfIt() {
        // A line of letters is not cut through.
        let line = PhotoFraming(words: [NormalizedRect(x: 0.2, y: 0.07, width: 0.6, height: 0.08)])
        let sign = Self.post(Self.stack(), framings: ["a": line, "b": line, "c": line])
        XCTAssertEqual(sign.page.bounds.width, 360, accuracy: 0.01)
        for crop in sign.page.pictures.map(\.crop) {
            XCTAssertFalse((0.075...0.145).contains(crop.y), "\(crop.y)")
        }
        // A face that only the scan found.
        let faces = ["b": [NormalizedRect(x: 0.5, y: 0.76, width: 0.14, height: 0.18)]]
        assertWhole(faces, in: Self.post(Self.stack(), framings: ["b": PhotoFraming()], scan: faces))
        // What a child holds, a second place where people look, under the face.
        var toy = PhotoFraming(faces: [NormalizedRect(x: 0.35, y: 0.1, width: 0.28, height: 0.37)])
        toy.attentionRows = (0..<32).map { $0 < 14 ? 255 : (23...27).contains($0) ? 127 : 30 }
        let child = Self.post(Self.stack(), framings: ["b": toy])
        XCTAssertGreaterThanOrEqual(child.page.pictures[1].crop.y + child.page.pictures[1].crop.height, 0.86)
        XCTAssertEqual(child.page.bounds.width, 360, accuracy: 0.01, "the others give more")
        // Nobody measured it: it stays whole.
        let page = SharedPage(pictures: Self.stack(), mount: PlateColor(red: 0, green: 0, blue: 0))
        let blind = SharedPost(page: page, frames: [:], place: nil, date: nil).laidOut(from: Self.phone)
        XCTAssertEqual(blind.page.pictures.map(\.crop), Self.stack().map(\.crop))
    }

    func testAPostCutsNoHeadAndWritesOnNoFace() throws {
        // A second person whom the page leaves out: half of them is worse than none.
        let beside = NormalizedRect(x: 0.86, y: 0.3, width: 0.1, height: 0.1)
        let post = Self.post([Self.filling("a")], faces: ["a": [beside]])
        let crop = try XCTUnwrap(post.page.pictures.first?.crop)
        let right = crop.x + crop.width
        XCTAssertTrue(right <= 0.825 + 1e-6 || right >= 0.995 - 1e-6, "\(right)")
        // A chin on the line of the name: the photograph ends above it.
        let low = NormalizedRect(x: 0.6, y: 0.82, width: 0.15, height: 0.12)
        let lifted = Self.post([Self.filling("a")], faces: ["a": [low]])
        XCTAssertLessThanOrEqual(lifted.page.bounds.maxY, SharedPost.glass.captionTop)
    }

    // MARK: All

    func testAllKeepsTheOrderOfThePost() async throws {
        let widths = (1...7).map { $0 * 40 }
        var photos: [String: Data] = [:]
        for width in widths {
            photos["\(width)"] = try Self.photograph(
                type: .jpeg, size: CGSize(width: width, height: 30)
            )
        }
        // The first ones take longest, so finishing order is not feed order.
        let source = TestSource(photos: photos) { id in
            .milliseconds(300 - (Int(id) ?? 0))
        }
        let files = try await ExportService().export(
            widths.map { .photo(assetID: "\($0)") }, from: source,
            named: "Manstu 2001-02-03", into: folder
        )
        let sizes = files.compactMap { url -> Int? in
            CGImageSourceCreateWithURL(url as CFURL, nil).flatMap {
                CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any]
            }?["PixelWidth"] as? Int
        }
        XCTAssertEqual(sizes, widths)
        XCTAssertEqual(files.first?.lastPathComponent, "Manstu 2001-02-03 01.jpeg")
        XCTAssertEqual(
            files.map(\.lastPathComponent), files.map(\.lastPathComponent).sorted()
        )
    }

    func testOneMissingPhotographMeansNothingIsSent() async throws {
        let source = TestSource(photos: ["a": try Self.photograph(type: .jpeg)])
        do {
            _ = try await ExportService().export(
                [.photo(assetID: "a"), .photo(assetID: "gone")],
                from: source, into: folder
            )
            XCTFail("a partial share went out")
        } catch {
            XCTAssertEqual(error as? ShareError, .inCloud)
        }
    }

    /// "Try again" is said only where trying again can help.
    func testAFailedShareSaysWhatCanBeDone() {
        XCTAssertFalse(ShareError.gone.words(isOne: true).message.contains("again"))
        XCTAssertEqual(
            ShareError.gone.words(isOne: false).message,
            "Some of it is no longer in your photo library."
        )
        XCTAssertEqual(ShareError(ending: CocoaError(.fileWriteOutOfSpace)), .noRoom)
        XCTAssertEqual(ShareError(ending: CocoaError(.fileReadUnknown)), .failed)
        XCTAssertEqual(ShareError(ending: ShareError.gone), .gone)
    }

    func testProgressOnlyRises() async throws {
        let photo = try Self.photograph(type: .jpeg)
        let ids = (0..<5).map(String.init)
        let source = TestSource(
            photos: Dictionary(uniqueKeysWithValues: ids.map { ($0, photo) })
        )
        let seen = Recorder()
        _ = try await ExportService().export(
            ids.map { .photo(assetID: $0) }, from: source, into: folder
        ) { seen.add($0) }
        XCTAssertEqual(seen.values.max() ?? 0, 1, accuracy: 1e-9)
        XCTAssertTrue(seen.values.allSatisfy { (0...1).contains($0) })
    }

    // MARK: What the button promises

    @MainActor
    func testThisIsThePageOnScreenAndAllIsEverythingInOrder() throws {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        let post = PostSpec(
            id: "post", archetype: .photoDump,
            orderedAssetIDs: ["a", "b", "clip", "c"], cropRects: [:],
            headline: "", subhead: "", trackID: "", seed: 1,
            provenance: PostProvenance(
                lens: .hero, clusterID: "", candidateID: ""
            ),
            cohesionScore: 1
        )
        var state = PersistedReplayState()
        state.assets = post.orderedAssetIDs.map {
            AssetRecord(
                stableID: $0,
                creationDate: Date(
                    timeIntervalSince1970: $0 == "clip" ? 1_751_630_400 : 1_704_196_800
                ),
                timeZoneIdentifier: "UTC",
                mediaType: $0 == "clip" ? .video : .photo,
                pixelWidth: 4_000, pixelHeight: 3_000
            )
        }
        model.replacePersistedStateForTesting(state)
        model.rebuildAssetIndex()
        func page(_ shape: PageShape, _ ids: String...) -> PlannedPage {
            let height = 1 / Double(ids.count)
            return PlannedPage(
                shape: shape, assetIDs: ids,
                composition: PageComposition(
                    name: "rows",
                    rects: ids.indices.map {
                        NormalizedRect(x: 0, y: Double($0) * height, width: 1, height: height)
                    },
                    crops: ids.map { _ in .full }
                )
            )
        }
        var pages = [
            page(.band, "a", "b"), page(.full, "clip"),
            page(.full, "c"),
        ]
        pages[0].mount = PlateColor(red: 0.1, green: 0.06, blue: 0.03)
        model.pagePlans[post] = pages

        XCTAssertEqual(
            pages.map { model.sharePageKind(of: $0) }, [.page, .clip, .photo]
        )
        func items(_ page: Int, _ scope: AppModel.ShareScope) -> [ShareItem] {
            model.shareItems(
                for: post, page: page, scope: scope,
                pageSize: CGSize(width: 375, height: 667)
            )
        }
        // The day of what is sent, not of the first photograph of the story.
        XCTAssertEqual(model.shareName(for: items(1, .page)), "Manstu 2025-07-04")
        XCTAssertEqual(model.shareName(for: items(0, .page)), "Manstu 2024-01-02")
        // What the head of the sheet says: a day, and how many when it is several.
        XCTAssertEqual(model.shareTitle(for: items(0, .page)),
                       SpokenDate.day(Date(timeIntervalSince1970: 1_704_196_800)))
        XCTAssertEqual(model.shareTitle(for: items(0, .all)), "4 photos and videos, 2024 to 2025")
        guard case let .page(shared)? = items(0, .page).first else {
            return XCTFail("a page of two photographs is one picture")
        }
        XCTAssertEqual(shared.pictures.map(\.assetID), ["a", "b"])
        XCTAssertEqual(shared.mount, pages[0].mount, "the colour the feed shows")
        XCTAssertEqual(shared.bounds.width, 375, accuracy: 0.01)
        XCTAssertEqual(items(1, .page), [.clip(assetID: "clip")])
        XCTAssertEqual(items(2, .page), [.photo(assetID: "c")])
        XCTAssertEqual(items(3, .page), [], "a page that is not there")
        // Every page with its words, whatever is on it and whichever is on the screen.
        XCTAssertEqual(items(0, .post).count, 3)
        XCTAssertEqual(items(2, .post), items(0, .post))
        XCTAssertEqual(model.shareTitle(for: items(1, .post)), "3 pictures, 2024 to 2025")
        for (index, ids) in [["a", "b"], ["clip"], ["c"]].enumerated() {
            guard case let .post(sent) = items(0, .post)[index] else {
                return XCTFail("page \(index) is one picture")
            }
            XCTAssertEqual(sent.page.pictures.map(\.assetID), ids)
            XCTAssertEqual(sent.page.mount, pages[index].mount)
            XCTAssertEqual(Set(sent.frames.keys), Set(ids), "no edge knows what it may not cut")
            XCTAssertEqual(sent.date, post.caption().date)
        }
        XCTAssertEqual(items(3, .post), [])
        XCTAssertEqual(items(1, .all), [
            .photo(assetID: "a"), .photo(assetID: "b"),
            .clip(assetID: "clip"), .photo(assetID: "c"),
        ])
        // One page: one picture, and the head of the sheet is its day, as it was.
        model.pagePlans[post] = [pages[2]]
        XCTAssertEqual(items(0, .post).count, 1)
        XCTAssertEqual(model.shareTitle(for: items(0, .post)), model.shareTitle(for: items(0, .page)))
        // Social apps take ten.
        model.pagePlans[post] = Array(repeating: pages[2], count: 14)
        XCTAssertEqual(items(12, .post).count, 10)
        XCTAssertEqual(items(12, .all).count, 14)
    }

    /// The menu and VoiceOver offer the same, the post first and on the page of a clip
    /// the clip.
    @MainActor
    func testThePostIsOfferedFirstAndOnAClipTheClip() {
        for kind in [AppModel.SharePageKind.photo, .page] {
            XCTAssertEqual(AppModel.shareScopes(for: kind, pages: 1), [.post, .page])
            XCTAssertEqual(AppModel.shareScopes(for: kind, pages: 3), [.post, .page, .all])
        }
        XCTAssertEqual(AppModel.shareScopes(for: .clip, pages: 1), [.page, .post])
        XCTAssertEqual(AppModel.shareScopes(for: .clip, pages: 3), [.page, .post, .all])
        func spoken(_ pages: Int) -> [String] {
            AppModel.shareScopes(for: .photo, pages: pages).map { PostSpeech.words(for: $0, pages: pages) }
        }
        XCTAssertEqual(spoken(1), ["Share post", "Share"])
        XCTAssertEqual(spoken(3), ["Share post", "Share this page", "Share all"])
    }

    /// Ten pages at once would be a hundred megabytes: each is in its file before the
    /// next one is fetched.
    func testAPageIsWrittenBeforeTheNextIsDrawn() async throws {
        let folder = try XCTUnwrap(folder), seen = Recorder()
        let source = TestSource { _ in
            seen.add(Double((try? FileManager.default.contentsOfDirectory(atPath: folder.path).count) ?? -1))
            return .zero
        }
        let page = Self.post([Self.filling("blue")])
        let files = try await ExportService().export(
            Array(repeating: .post(page), count: 4), from: source, into: folder
        )
        XCTAssertEqual(files.map(\.lastPathComponent), (1...4).map { "Manstu 0\($0).jpg" })
        XCTAssertEqual(seen.values, [0, 1, 2, 3])
    }

    // MARK: Stopping

    func testCancellingStopsTheWork() async throws {
        let source = TestSource(photos: [:]) { _ in .seconds(60) }
        let folder = try XCTUnwrap(folder)
        let task = Task {
            try await ExportService().export(
                (0..<12).map { .photo(assetID: "\($0)") }, from: source,
                into: folder
            )
        }
        try await Task.sleep(for: .milliseconds(200))
        let started = Date()
        task.cancel()
        let result = await task.result
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
        XCTAssertThrowsError(try result.get()) {
            XCTAssertTrue($0 is CancellationError, "\($0)")
        }
        XCTAssertLessThanOrEqual(source.requested.values.count, 3)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: folder.path), []
        )
    }

    @MainActor
    func testLeavingThePageCancelsAndStayingDoesNot() {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        func begin() { model.sharing = ActiveShare(postID: "post", page: 2) }

        begin()
        model.cancelShare(unlessShowing: "post")
        model.cancelShare(unlessShowing: "post", page: 2)
        // A neighbour settling its own carousel is not this reader leaving.
        model.cancelShare(unlessShowing: "other", page: 0)
        XCTAssertNotNil(model.sharing)

        model.cancelShare(unlessShowing: "post", page: 3)
        XCTAssertNil(model.sharing)

        begin()
        model.cancelShare(unlessShowing: "other")
        XCTAssertNil(model.sharing)
    }

    /// Twelve photographs from iCloud take longer than a phone waits before it
    /// locks, and locking it ends the share.
    @MainActor
    func testTheScreenStaysOnWhileFilesAreFetched() {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        let screen = UIApplication.shared
        model.sharing = ActiveShare(postID: "post", page: 0)
        XCTAssertTrue(screen.isIdleTimerDisabled)
        model.sharing?.progress = 0.5
        XCTAssertTrue(screen.isIdleTimerDisabled)
        model.cancelShare()
        XCTAssertEqual(screen.isIdleTimerDisabled, model.isWaiting)
    }

    /// A page or a rendered clip saved back to Photos must not return as a new
    /// memory, and some apps leave nothing of a file but its name.
    @MainActor
    func testWhatIsSharedIsKnownAgainByItsName() async throws {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        state.assets = [AssetRecord(
            stableID: "a", creationDate: .now, mediaType: .photo,
            pixelWidth: 1_200, pixelHeight: 900
        )]
        model.replacePersistedStateForTesting(state)
        model.rebuildAssetIndex()
        let photo = try Self.photograph(type: .jpeg)
        for count in [1, 2] {
            let items = Array(repeating: ShareItem.photo(assetID: "a"), count: count)
            let files = try await ExportService().export(
                items, from: TestSource(photos: ["a": photo]),
                named: model.shareName(for: items), into: folder
            )
            XCTAssertEqual(files.count, count)
            for name in files.map(\.lastPathComponent) {
                XCTAssertTrue(ReplayMark.isNamed(name), name)
            }
        }
    }

    func testLaunchRemovesWhatTheLastRunLeft() throws {
        let file = folder.appending(path: "left.jpg")
        try Data([1]).write(to: file)
        let older = FileManager.default.temporaryDirectory
            .appending(path: "Replay-\(UUID().uuidString).mp4")
        try Data([1]).write(to: older)
        ShareFolder.removeAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: older.path))
    }
}

// MARK: - A library made of generated pictures

private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Double] = []
    var values: [Double] { lock.withLock { stored } }
    func add(_ value: Double) { lock.withLock { stored.append(value) } }
}

private struct TestSource: ShareSource {
    var photos: [String: Data] = [:]
    var clips: [String: URL] = [:]
    var delay: @Sendable (String) -> Duration = { _ in .zero }
    let requested = Recorder()

    func sharedPhoto(assetID: String, progress: @escaping ShareSource.Progress) async throws -> Data {
        requested.add(0)
        progress(0.5)
        try await Task.sleep(for: delay(assetID))
        guard let photo = photos[assetID] else { throw ShareError.inCloud }
        return photo
    }

    func sharedClip(assetID: String, progress: @escaping ShareSource.Progress) async throws -> SharedClip {
        guard let url = clips[assetID] else { throw ShareError.inCloud }
        return SharedClip(asset: AVURLAsset(url: url))
    }

    func sharedPicture(
        assetID: String, longestSide: Double, progress: @escaping ShareSource.Progress
    ) async throws -> CGImage {
        try await Task.sleep(for: delay(assetID))
        // The white one is upright, 3 by 4, as the page was told.
        let context = try XCTUnwrap(
            assetID == "white" ? ShareExportTests.context(width: 300, height: 400)
                : ShareExportTests.context(width: 400, height: 200)
        )
        func fill(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, x: Int = 0) {
            context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
            context.fill(CGRect(x: x, y: 0, width: 400, height: 400))
        }
        switch assetID {
        case "red": fill(1, 0, 0)
        case "green": fill(0, 1, 0)
        case "blue": fill(0, 0, 1)
        case "white": fill(1, 1, 1)
        case "half":
            fill(1, 0, 0)
            fill(0, 1, 0, x: 200)
        default: throw ShareError.inCloud
        }
        return try XCTUnwrap(context.makeImage())
    }
}

/// The finished file, back in sRGB, readable by pixel from the top left.
private struct Bitmap {
    private let bytes: [UInt8]
    private let width: Int

    init(_ image: CGImage) {
        width = image.width
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )?.draw(image, in: CGRect(
                x: 0, y: 0, width: image.width, height: image.height
            ))
        }
        self.bytes = bytes
    }

    func brightness(x: Int, y: Int) -> Double {
        let at = (y * width + x) * 4
        return 0.3 * Double(bytes[at]) + 0.59 * Double(bytes[at + 1])
            + 0.11 * Double(bytes[at + 2])
    }

    func isClose(
        to colour: (Int, Int, Int), x: Int, y: Int, within reach: Int = 110
    ) -> Bool {
        let at = (y * width + x) * 4
        return abs(Int(bytes[at]) - colour.0) < reach
            && abs(Int(bytes[at + 1]) - colour.1) < reach
            && abs(Int(bytes[at + 2]) - colour.2) < reach
    }
}

private enum GainMap: CaseIterable {
    /// The open standard, which newer iPhones write.
    case standard
    /// Apple's first version, whose brightness sits in the private notes.
    case apple
}

private extension ShareExportTests {
    static let privateWords = [
        "PRIVATETOWN", "PRIVATEPERSON", "PRIVATESERIAL", "PRIVATEWORDS",
        "PRIVATEUUID", "PRIVATEHOST",
    ]

    static var privateProperties: [String: Any] { [
        "Orientation": 6,
        "{GPS}": [
            "Latitude": 10.5, "LatitudeRef": "N",
            "Longitude": 20.25, "LongitudeRef": "E",
        ],
        "{Exif}": [
            "DateTimeOriginal": "2001:02:03 04:05:06", "FNumber": 1.8,
            "SubsecTimeOriginal": "793", "ISOSpeedRatings": [80],
            "ExposureTime": 0.25, "FocalLenIn35mmFilm": 24,
            "LensModel": "Lens", "OffsetTimeOriginal": "+00:00",
            "BodySerialNumber": "PRIVATESERIAL",
            "CameraOwnerName": "PRIVATEPERSON", "UserComment": "PRIVATEWORDS",
        ],
        "{TIFF}": [
            "Make": "Maker", "Model": "Model", "Orientation": 6,
            "Artist": "PRIVATEPERSON", "HostComputer": "PRIVATEHOST",
        ],
        "{IPTC}": [
            "City": "PRIVATETOWN", "Keywords": ["PRIVATEWORDS"],
            "Byline": ["PRIVATEPERSON"],
        ],
        "{PNG}": ["Author": "PRIVATEPERSON", "Description": "PRIVATEWORDS"],
        "{MakerApple}": ["17": "PRIVATEUUID", "33": 1.01, "48": 0.009],
    ] }

    static func context(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )
    }

    static func photograph(
        type: UTType, size: CGSize = CGSize(width: 1_200, height: 900),
        properties: [String: Any] = privateProperties
    ) throws -> Data {
        let context = try XCTUnwrap(
            context(width: Int(size.width), height: Int(size.height))
        )
        for step in 0..<30 {
            context.setFillColor(CGColor(
                srgbRed: CGFloat(step) / 30, green: 0.4,
                blue: 1 - CGFloat(step) / 30, alpha: 1
            ))
            context.fill(CGRect(
                x: size.width * CGFloat(step) / 30, y: 0,
                width: size.width / 30 + 1, height: size.height
            ))
        }
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            output, type.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(
            destination, try XCTUnwrap(context.makeImage()),
            properties as CFDictionary
        )
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    static func hdrPhotograph(type: UTType, gainMap: GainMap) throws -> Data {
        let frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let base = CIImage(color: CIColor(red: 0.2, green: 0.5, blue: 0.7))
            .cropped(to: frame).settingProperties(privateProperties)
        let options: [CIImageRepresentationOption: Any]
        switch gainMap {
        case .standard:
            let space = try XCTUnwrap(
                CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
            )
            let sun = try XCTUnwrap(
                CIColor(red: 3, green: 2.5, blue: 2, colorSpace: space)
            )
            options = [.hdrImage: CIImage(color: sun)
                .cropped(to: CGRect(x: 200, y: 200, width: 150, height: 150))
                .composited(over: base)]
        case .apple:
            options = [.hdrGainMapImage: CIImage(color: .white)
                .cropped(to: CGRect(x: 100, y: 100, width: 75, height: 75))
                .composited(over: CIImage(color: .black).cropped(
                    to: CGRect(x: 0, y: 0, width: 400, height: 300)
                ))]
        }
        let context = CIContext()
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        return try XCTUnwrap(
            type == .heic
                ? context.heifRepresentation(
                    of: base, format: .RGBA8, colorSpace: space, options: options)
                : context.jpegRepresentation(
                    of: base, colorSpace: space, options: options)
        )
    }

    static func headroom(of data: Data) -> Float {
        CIImage(data: data, options: [.expandToHDR: true])?.contentHeadroom ?? 0
    }

    static func pixels(of data: Data) throws -> Data {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return try XCTUnwrap(image.dataProvider?.data) as Data
    }
}

extension ShareExportTests {
    /// Two seconds of picture and tone, with a location in the file's own
    /// metadata, in the older atom, and on a timed track.
    static func makeClip(at url: URL, caption: String? = nil) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        func item(_ identifier: AVMetadataIdentifier, type: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.dataType = type
            item.value = "+10.5000+020.2500/" as NSString
            return item
        }
        let text = kCMMetadataBaseDataType_UTF8 as String
        writer.metadata = [
            item(.quickTimeMetadataLocationISO6709, type: text),
            item(.quickTimeUserDataLocationISO6709, type: text),
        ]
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 320, AVVideoHeightKey: 240,
        ])
        let pixels = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: video, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 320,
                kCVPixelBufferHeightKey as String: 240,
            ]
        )
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000,
        ])
        let place = kCMMetadataDataType_QuickTimeMetadataLocation_ISO6709 as String
        var placeFormat: CMFormatDescription?
        CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
            allocator: nil, metadataType: kCMMetadataFormatType_Boxed,
            metadataSpecifications: [[
                kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier
                    as String:
                    AVMetadataIdentifier.quickTimeMetadataLocationISO6709.rawValue,
                kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType
                    as String: place,
            ]] as CFArray, formatDescriptionOut: &placeFormat
        )
        let track = AVAssetWriterInput(
            mediaType: .metadata, outputSettings: nil,
            sourceFormatHint: placeFormat
        )
        let places = AVAssetWriterInputMetadataAdaptor(assetWriterInput: track)
        for input in [video, audio, track] { writer.add(input) }
        let line = try caption.map { try textLine($0) }
        let lines = line.map {
            AVAssetWriterInput(
                mediaType: .subtitle, outputSettings: nil,
                sourceFormatHint: $0.formatDescription
            )
        }
        if let lines { writer.add(lines) }
        // Otherwise a writer holds back the picture until it has the sound that
        // belongs beside it, and this one thread would wait for itself.
        video.expectsMediaDataInRealTime = true
        audio.expectsMediaDataInRealTime = true
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        XCTAssertTrue(places.append(AVTimedMetadataGroup(
            items: [item(.quickTimeMetadataLocationISO6709, type: place)],
            timeRange: CMTimeRange(
                start: .zero, duration: CMTime(value: 2, timescale: 1)
            )
        )))
        track.markAsFinished()
        if let line, let lines {
            XCTAssertTrue(lines.append(line))
            lines.markAsFinished()
        }

        for frame in 0..<60 {
            if frame % 30 == 0 {
                while !audio.isReadyForMoreMediaData, writer.status == .writing {
                    try await Task.sleep(for: .milliseconds(2))
                }
                audio.append(try tone(second: frame / 30))
            }
            while !video.isReadyForMoreMediaData, writer.status == .writing {
                try await Task.sleep(for: .milliseconds(2))
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(
                nil, try XCTUnwrap(pixels.pixelBufferPool), &buffer
            )
            let made = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(made, [])
            memset(
                CVPixelBufferGetBaseAddress(made), Int32(frame * 4),
                CVPixelBufferGetDataSize(made)
            )
            CVPixelBufferUnlockBaseAddress(made, [])
            pixels.append(made, withPresentationTime: CMTime(
                value: CMTimeValue(frame), timescale: 30
            ))
        }
        video.markAsFinished()
        audio.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
    }

    /// One second of text, in the format cameras and players share.
    static func textLine(_ text: String) throws -> CMSampleBuffer {
        let style: [UInt8] = [
            0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0xFF, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 40, 1, 64, 0, 0, 0, 0, 0, 1, 0, 18,
            255, 255, 255, 255, 0, 0, 0, 18,
        ] + Array("ftab".utf8) + [0, 1, 0, 1, 5] + Array("Serif".utf8)
        let entry = [0, 0, 0, UInt8(style.count + 8)] + Array("tx3g".utf8) + style
        var format: CMFormatDescription?
        CMTextFormatDescriptionCreateFromBigEndianTextDescriptionData(
            allocator: nil, bigEndianTextDescriptionData: entry,
            size: entry.count, flavor: nil, mediaType: kCMMediaType_Subtitle,
            formatDescriptionOut: &format
        )
        let bytes = [0, UInt8(text.utf8.count)] + Array(text.utf8)
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: bytes.count,
            blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
            dataLength: bytes.count, flags: 0, blockBufferOut: &block
        )
        let data = try XCTUnwrap(block)
        CMBlockBufferReplaceDataBytes(
            with: bytes, blockBuffer: data, offsetIntoDestination: 0,
            dataLength: bytes.count
        )
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 1),
            presentationTimeStamp: .zero, decodeTimeStamp: .invalid
        )
        var size = bytes.count
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: data, formatDescription: format,
            sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &size,
            sampleBufferOut: &sample
        )
        return try XCTUnwrap(sample)
    }

    static func tone(second: Int) throws -> CMSampleBuffer {
        let rate = 44_100
        let format = try XCTUnwrap(AVAudioFormat(
            commonFormat: .pcmFormatInt16, sampleRate: Double(rate),
            channels: 1, interleaved: true
        ))
        let samples = (0..<rate).map { Int16(sin(Double($0) * 0.0627) * 8_000) }
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: rate * 2,
            blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
            dataLength: rate * 2, flags: 0, blockBufferOut: &block
        )
        let data = try XCTUnwrap(block)
        _ = samples.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(
                with: $0.baseAddress!, blockBuffer: data, offsetIntoDestination: 0,
                dataLength: rate * 2
            )
        }
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: data,
            formatDescription: format.formatDescription, sampleCount: rate,
            presentationTimeStamp: CMTime(value: CMTimeValue(second), timescale: 1),
            packetDescriptions: nil, sampleBufferOut: &sample
        )
        return try XCTUnwrap(sample)
    }
}
#endif
