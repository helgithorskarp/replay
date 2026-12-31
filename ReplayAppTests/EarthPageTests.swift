import Foundation
import ImageIO
import ReplayCore
import SwiftUI
import Testing
import UIKit
@testable import Replay

/// The earth behind the pages of words, and the picture of it that is sent.
@Suite("The earth of the feed") @MainActor
struct EarthPageTests {
    private static let lisbon = Coordinate(latitude: 38.72, longitude: -9.14)
    private static let paris = Coordinate(latitude: 48.85, longitude: 2.35)
    private static let london = Coordinate(latitude: 51.51, longitude: -0.13)
    private static let kyoto = Coordinate(latitude: 35.01, longitude: 135.77)

    /// One photograph a year, the first one the oldest.
    private func records(_ places: [Coordinate?]) -> [String: AssetRecord] {
        Dictionary(uniqueKeysWithValues: places.enumerated().map { year, place in
            let date = Date(timeIntervalSince1970: 1_500_000_000 + Double(year) * 31_600_000)
            return ("\(year)", AssetRecord(
                stableID: "\(year)", creationDate: date, coordinate: place, mediaType: .photo
            ))
        })
    }

    private func post(_ assetIDs: [String]) -> PostSpec {
        PostSpec(
            id: assetIDs.joined(), archetype: .photoDump, orderedAssetIDs: assetIDs,
            cropRects: [:], headline: "A place", subhead: "A day",
            trackID: "track", seed: 1,
            provenance: PostProvenance(
                lens: .hero, clusterID: "cluster", candidateID: "candidate"
            ),
            cohesionScore: 1
        )
    }

    @Test("Only the places of the posts are lit, the oldest first")
    func onlyTheFeed() async {
        let records = records([Self.kyoto, Self.paris, nil, Self.lisbon])
        let survey = await LibrarySurvey.of([post(["3", "2"]), post(["1"])], in: records)
        #expect(survey.lights == [Self.paris, Self.lisbon].map {
            GlobePainter.place(latitude: $0.latitude, longitude: $0.longitude)
        })
    }

    @Test("The lights come on once, and stay on when more posts arrive")
    func once() async {
        let records = records([Self.kyoto, Self.paris, Self.lisbon])
        let earth = FeedEarth()
        await earth.know([post(["0", "1"])], in: records)
        #expect(earth.globe.starsShown == 0, "dark until somebody stands before it")
        await earth.lightUp(atOnce: true)
        #expect(earth.globe.starsShown >= 2)
        await earth.know([post(["0", "1"]), post(["2"])], in: records)
        #expect(earth.globe.starPositions.count == 3)
        #expect(earth.globe.starsShown >= 3, "the new place is lit as well")
    }

    @Test("Without a place the earth is dark and shows the reader's own side")
    func nowhere() async {
        let earth = FeedEarth()
        await earth.know([post(["0"])], in: records([nil]))
        #expect(earth.globe.starPositions.isEmpty)
        #expect(earth.globe.globeAlpha == 1)
    }

    @Test("The reader's part of the world is where their clock is, summer or not")
    func reader() throws {
        let globe = GlobeModel()
        let london = try #require(TimeZone(identifier: "Europe/London"))
        let july = Date(timeIntervalSince1970: 1_752_000_000)
        globe.faceTheReader(zone: london, now: july)
        #expect(globe.spinLongitude == 0)
        let kyoto = try #require(TimeZone(identifier: "Asia/Tokyo"))
        globe.faceTheReader(zone: kyoto, now: july)
        #expect(globe.spinLongitude == 135)
        #expect((20...30).contains(globe.viewLatitude))
    }

    @Test("The picture to send is a story's size, lit, and says who made it")
    func picture() async throws {
        let records = records([Self.london, Self.paris, Self.lisbon])
        let survey = await LibrarySurvey.of([post(["0", "1", "2"])], in: records)
        let words = EarthPicture.Words(posts: "1 post", places: 3, photographs: "3 photos")
        let lit = try #require(await EarthPicture.draw(survey, words: words))
        #expect(lit.width == 1080 && lit.height == 1920)
        let dark = try #require(await EarthPicture.draw(LibrarySurvey(), words: words))
        #expect(try warmth(of: lit) > 100)
        #expect(try warmth(of: dark) == 0, "no light is invented")

        let folder = try ShareFolder.make()
        defer { ShareFolder.remove(folder) }
        let file = try ExportService.write(lit, at: folder.appending(path: ReplayMark.software))
        let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
        let known = try #require(properties as? [CFString: Any])
        #expect(ReplayMark.isPresent(in: known))
    }

    @Test("In the head of the share sheet the earth stands alone, and no word is cut through")
    func smallPicture() async throws {
        let words = EarthPicture.Words(posts: "1 post", places: 3, photographs: "3 photos")
        let whole = try #require(await EarthPicture.draw(LibrarySurvey(), words: words))
        let small = try #require(EarthPicture.small(whole)?.cgImage)
        #expect(small.width == small.height, "the sheet cuts nothing off a square")
        // The words are the only thing white, and no light stands on this earth.
        #expect(try white(in: small) == 0)
        #expect(try white(in: whole) > 0)
    }

    private func white(in image: CGImage) throws -> Int {
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let canvas = CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        let context = try #require(canvas)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return stride(from: 0, to: bytes.count, by: 4).count {
            min(bytes[$0], bytes[$0 + 1], bytes[$0 + 2]) > 240
        }
    }

    @Test("A place or two is no number worth saying")
    func words() {
        let few = EarthPicture.Words(posts: "9 posts", places: 2, photographs: "80 photos")
        #expect(few.lines == ["9 posts", "80 photos"])
        let many = EarthPicture.Words(posts: "52 posts", places: 38, photographs: "80 photos")
        #expect(many.lines == ["52 posts from 38 places", "80 photos"])
    }

    @Test(
        "The white button stands at one height, with a choice under it and without",
        arguments: [CGSize(width: 440, height: 956), CGSize(width: 375, height: 667)]
    )
    func foot(size: CGSize) async throws {
        let one = MessageScreen(title: "Yes", detail: "No.", action: .init("Go") {})
        let two = MessageScreen(
            title: "Yes", detail: "No.", action: .init("Go") {}, other: .init("Back") {}
        )
        for page in [one, two] {
            // Beside the short words, where only the button is white.
            let button = try await PageSnapshot.of(page, size: size) {
                $0.rows(like: .white, atX: size.width - 60) != nil
            }.rows(like: .white, atX: size.width - 60)
            let rows = try #require(button)
            #expect(abs(size.height - rows.upperBound - ReplayStyle.pageButtonFloor) <= 1)
            #expect(abs(rows.upperBound - rows.lowerBound - ReplayStyle.pageButton) <= 1)
        }
    }

    @Test(
        "The first page has the same room over its button and under it",
        arguments: [CGSize(width: 440, height: 956), CGSize(width: 375, height: 667)]
    )
    func firstPage(size: CGSize) async throws {
        // As on every day but the first, when the earth comes as the icon.
        let hasArrived = UserDefaults.standard.object(forKey: Opening.hasArrivedKey)
        UserDefaults.standard.set(true, forKey: Opening.hasArrivedKey)
        defer { UserDefaults.standard.set(hasArrived, forKey: Opening.hasArrivedKey) }
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        let page = try await PageSnapshot.of(
            ZStack {
                Color.black
                WelcomeView(opening: Opening())
            }
            .environment(model),
            size: size
        ) { page in
            // The words have come up all the way.
            page.rows(like: .white, atX: size.width - 60).map {
                page.colour(x: size.width - 60, y: ($0.lowerBound + $0.upperBound) / 2).red > 0.98
            } ?? false
        }
        let button = try #require(page.rows(like: .white, atX: size.width - 60))
        #expect(abs(button.upperBound - button.lowerBound - ReplayStyle.pageButton) <= 1)
        let over = page.room(from: button.lowerBound, upward: true)
        let under = page.room(from: button.upperBound)
        #expect(abs(over - under) <= 4, "\(over) over it, \(under) under it")
        #expect(under >= 16)
    }

    /// How many pixels of the earth are clearly warm. Below it stands the icon,
    /// which always is.
    private func warmth(of image: CGImage) throws -> Int {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let canvas = CGContext(
            data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        try #require(canvas).draw(
            image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height)
        )
        return stride(from: 0, to: bytes.count / 10 * 7, by: 4).count {
            Int(bytes[$0]) - Int(bytes[$0 + 2]) > 30
        }
    }

    /// The sheet says what the picture is, not the kind and the size of a file.
    @Test("The sheet of the earth says the words on the picture")
    func headOfTheSheet() async throws {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        model.shareTheEarth()
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first(where: \.isKeyWindow)
        let root = try #require(window?.rootViewController)
        var sheet: UIActivityViewController?
        for _ in 0..<300 where sheet == nil {
            try await Task.sleep(for: .milliseconds(100))
            sheet = root.presentedViewController as? UIActivityViewController
        }
        let shown = try #require(sheet)
        let item = (shown.value(forKey: "activityItems") as? [Any])?.first as? UIActivityItemSource
        #expect(item?.activityViewControllerLinkMetadata?(shown)?.title == "Your life, so far")
        await withCheckedContinuation { done in root.dismiss(animated: false) { done.resume() } }
    }
}
