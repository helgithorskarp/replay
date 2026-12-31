import Foundation
import Testing

@testable import ReplayCore

/// Good morning over somebody's sunrise stood in the feed of six invented people, twenty
/// times among the first sixteen posts, and nothing the app read said that there was
/// writing on it. Whoever takes many pictures and is sent few, and whoever is sent nearly
/// all of them, has to be spared the same.
@Suite("Pictures that somebody wrote on")
struct LetteredPictureTests {
    private static let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// Numbers as Vision gives them, with as much of the sign of writing as is asked for.
    private static func eye(_ sign: Double) -> [Double] {
        let length = LetteredPicture.weights.reduce(0.0) { $0 + $1 * $1 }
        let part = (sign - LetteredPicture.offset) / length
        return LetteredPicture.weights.map { $0 * part }
    }

    private static func picture(
        _ id: String = "asked", header: Bool? = false, likelihood: Double? = nil,
        place: Bool = false, heart: Bool = false, screenshot: Bool = false,
        type: MediaType = .photo, size: (Int, Int) = (960, 1_280), day: Int = 0
    ) -> AssetRecord {
        var asset = AssetRecord(
            stableID: id, creationDate: start.addingTimeInterval(Double(day) * 86_400),
            coordinate: place ? Coordinate(latitude: 10, longitude: 10) : nil,
            mediaType: type, pixelWidth: size.0, pixelHeight: size.1,
            isFavorite: heart, isScreenshot: screenshot,
            hasCameraMetadata: header
        )
        asset.cameraHeaderLikelihood = likelihood
        return asset
    }

    private static func looked(
        _ asset: AssetRecord, _ numbers: [Double], face: Bool,
        regions: Int? = nil, words: [String] = []
    ) -> VisionSignals {
        VisionSignals(
            assetID: asset.stableID, aestheticScore: 0.8,
            faceRects: face ? [.init(x: 0.3, y: 0.1, width: 0.3, height: 0.4)] : [],
            sceneLabels: [SceneLabel("sunset_sunrise", confidence: 0.9)],
            featureVector: numbers, textRegionCount: regions,
            recognizedText: words.map { RecognizedTextLine(text: $0, confidence: 1) }
        )
    }

    /// Whether the walls let it through, alone or beside others.
    private static func isKept(
        _ asset: AssetRecord, sign: Double = 0.9, numbers: [Double]? = nil,
        face: Bool = false, plate: GreyPlate? = nil, regions: Int? = nil,
        words: [String] = [], beside others: [AssetRecord] = []
    ) -> Bool {
        let assets = [asset] + others
        return CoreDedupePolicy.run(
            assets: assets,
            sessions: assets.map {
                Session(
                    id: "s-\($0.stableID)", assetIDs: [$0.stableID],
                    startDate: $0.creationDate, endDate: $0.creationDate,
                    representativeCoordinate: nil, localTimeZoneIdentifier: nil
                )
            },
            signals: Dictionary(uniqueKeysWithValues: assets.map {
                let own = $0.stableID == asset.stableID
                return ($0.stableID, looked(
                    $0, own ? numbers ?? eye(sign) : eye(-1), face: own && face,
                    regions: own ? regions : nil, words: own ? words : []
                ))
            }),
            plates: plate.map { [asset.stableID: $0] } ?? [:]
        ).availableAssetIDs.contains(asset.stableID)
    }

    // MARK: Writing

    @Test("A sunrise that says good morning goes, the sunrise itself stays")
    func aGreeting() {
        #expect(!Self.isKept(Self.picture()))
        #expect(!Self.isKept(Self.picture(), sign: LetteredPicture.bar + 0.01))
        #expect(Self.isKept(Self.picture(), sign: LetteredPicture.bar - 0.01))
        #expect(Self.isKept(Self.picture(), sign: -1))
    }

    @Test("A camera, a place and a heart each say that it is theirs")
    func theirOwn() {
        #expect(Self.isKept(Self.picture(header: true)))
        #expect(Self.isKept(Self.picture(place: true)))
        #expect(Self.isKept(Self.picture(heart: true)))
        #expect(Self.isKept(Self.picture(header: nil, type: .livePhoto, size: (3_024, 4_032))))
        // A greeting that moves is a greeting.
        #expect(!Self.isKept(Self.picture(type: .livePhoto)))
    }

    /// Hardly any clip says who filmed it, so the writing is asked of every one that nothing
    /// vouches for.
    @Test("A clip that says good morning goes, and one they filmed stays")
    func aGreetingThatPlays() {
        func clip(header: Bool? = nil, place: Bool = false, heart: Bool = false) -> AssetRecord {
            var clip = Self.picture(
                header: header, place: place, heart: heart, type: .video, size: (720, 1_280)
            )
            clip.duration = 7.5
            return clip
        }
        #expect(!Self.isKept(clip()))
        #expect(!Self.isKept(clip(header: false)))
        #expect(Self.isKept(clip(), sign: LetteredPicture.bar - 0.01))
        #expect(Self.isKept(clip(), sign: LetteredPicture.bar + 0.01, face: true))
        #expect(Self.isKept(clip(header: true)))
        #expect(Self.isKept(clip(place: true)))
        #expect(Self.isKept(clip(heart: true)))
    }

    @Test("A header that nobody has read yet accuses nobody", arguments: [nil, 0.2, 0.9])
    func unread(likelihood: Double?) {
        #expect(Self.isKept(Self.picture(header: nil, likelihood: likelihood)))
    }

    /// Where every other picture is signed, one half is thought of the next, and one half
    /// is also what stands there when a missing header was put in question.
    @Test("Nor where exactly half of the others are signed")
    func halfOfThemSigned() throws {
        let others = (0..<244).map {
            Self.picture("\($0)", header: $0.isMultiple(of: 2), day: $0 + 1)
        }
        let prior = try #require(CameraHeaderPrior(assets: others))
        let guessed = try #require(prior.applied(to: [Self.picture(header: nil)]).first)
        #expect(abs((guessed.cameraHeaderLikelihood ?? 0) - 0.5) < 1e-9)
        #expect(Self.isKept(guessed))
    }

    @Test("Numbers of another make are not judged")
    func anotherMake() {
        #expect(LetteredPicture.sign(of: [Double](repeating: 9, count: 32)) == nil)
        #expect(LetteredPicture.sign(of: []) == nil)
        #expect(Self.isKept(Self.picture(), numbers: [Double](repeating: 9, count: 32)))
    }

    /// The print knows writing whatever the script, and what looks for text does not.
    @Test("A little writing is enough where nothing finds it, or where it is a sentence")
    func aSecondWitness() {
        let little = LetteredPicture.barWithAWitness + 0.01
        func isKept(
            _ sign: Double = little, regions: Int = 1, words: [String] = [], face: Bool = false,
            _ asset: AssetRecord = Self.picture()
        ) -> Bool {
            Self.isKept(asset, sign: sign, face: face, regions: regions, words: words)
        }
        #expect(!isKept(regions: 0))
        #expect(isKept(little - 0.02, regions: 0))
        #expect(isKept(regions: 0, face: true))
        #expect(isKept(regions: 0, Self.picture(header: true)))

        let greeting = ["Every sunrise is an invitation", "to brighten a day"]
        #expect(isKept())
        #expect(!isKept(words: greeting))
        #expect(!isKept(words: ["Понедельник, ты опять?"]))
        #expect(isKept(little - 0.02, words: greeting))
        #expect(isKept(words: greeting, face: true))
        #expect(isKept(words: ["27°", "Weston Bay", "MyWeather", "PHONE APP"]))
    }

    /// Two words can be the name of the place that somebody's own app stamped on it.
    @Test("A little writing is enough on a picture cut to a shape that no camera here makes")
    func aShapeNobodyTakes() {
        let little = LetteredPicture.barWithAWitness + 0.01
        func isKept(_ asset: AssetRecord, sign: Double = little, face: Bool = false) -> Bool {
            Self.isKept(asset, sign: sign, face: face, regions: 1, words: ["Feliz domingo"])
        }
        let card = Self.picture(size: (1_080, 1_350)), square = Self.picture(size: (1_080, 1_080))
        #expect(isKept(Self.picture()))
        #expect(isKept(Self.picture(size: (720, 1_280))), "a phone's screen")
        for asset in [card, square] {
            #expect(!isKept(asset))
            #expect(isKept(asset, sign: little - 0.02))
            #expect(isKept(asset, face: true))
        }
        #expect(isKept(Self.picture(header: true, size: (1_080, 1_350))))

        // Somebody who takes squares.
        func taken(_ count: Int, _ size: (Int, Int)) -> [AssetRecord] {
            (0..<count).map { Self.picture("\(size.1)-\($0)", header: true, size: size) }
        }
        let isCut = CaptureShapes.isCut(among: taken(20, (3_024, 4_032)) + taken(5, (2_448, 2_448)))
        #expect(!isCut(square) && isCut(card) && !isCut(Self.picture()))
    }

    /// The app asks this as soon as it has read a picture that is about to be shown.
    @Test("What was read on a picture nobody signed is a reason to arrange the feed again")
    func theWordsAreNews() {
        func isNews(_ words: [String], face: Bool = false, _ asset: AssetRecord = Self.picture()) -> Bool {
            ReadBeforeShow.mayBeAGreeting(asset, Self.looked(asset, [], face: face, words: words))
        }
        #expect(isNews(["Have a lovely morning"]))
        #expect(!isNews(["27°", "Weston Bay"]))
        #expect(!isNews(["Have a lovely morning"], face: true))
        #expect(!isNews(["Have a lovely morning"], Self.picture(header: true)))
        #expect(!ReadBeforeShow.mayBeAGreeting(nil, nil))
    }

    @Test("With somebody in the picture it takes much more, or a band as well")
    func somebody() throws {
        let some = (LetteredPicture.bar + LetteredPicture.barWithAFace) / 2
        #expect(!Self.isKept(Self.picture(), sign: some))
        #expect(Self.isKept(Self.picture(), sign: some, face: true))
        #expect(!Self.isKept(Self.picture(), sign: LetteredPicture.barWithAFace + 0.01, face: true))
        let band = try Self.plate { x, y in
            guard (52...67).contains(y) else { return Self.scene(x, y) }
            return (8..<88).contains(x) && (55...64).contains(y) && (x * x / 9 + y / 3) % 3 == 0
                ? 240 : 90
        }
        #expect(band.carriesALetteredBand)
        let little = LetteredPicture.barWithAWitness + 0.01
        for face in [true, false] {
            #expect(Self.isKept(Self.picture(), sign: little, face: face))
            #expect(!Self.isKept(Self.picture(), sign: little, face: face, plate: band))
            #expect(Self.isKept(Self.picture(), sign: little - 0.02, face: face, plate: band))
        }
    }

    /// With hardly any of sixty-one signed the library is one without a camera, and
    /// `LostHeaders` takes the doubt from all the others.
    @Test("It goes however few pictures of the library are signed", arguments: [0, 1, 20])
    func whateverIsSigned(signed: Int) throws {
        let greeting = Self.picture(size: (2_400, 3_200))
        let others = (0..<60).map {
            Self.picture(
                "other-\($0)", header: $0 < signed, size: (3_024, 4_032), day: $0 + 1
            )
        }
        let lost = LostHeaders(assets: [greeting] + others).applied(to: [greeting] + others)
        #expect(lost[0].provenance.headerProvenAbsent == (signed == 20))
        #expect(!Self.isKept(lost[0], beside: Array(lost.dropFirst())))
        // Where the camera's name is the rule, the lone picture without one goes anyway.
        guard signed < 20 else { return }
        #expect(Self.isKept(lost[0], sign: -1, beside: Array(lost.dropFirst())))
    }

    // MARK: Plates

    /// Somebody who is sent a joke between bars often has the same picture without them,
    /// and that one would only take its place.
    @Test("Bars of colour above and below are no writing", arguments: [true, false])
    func barsAlone(face: Bool) throws {
        let plate = try Self.plate { x, y in
            y < 3 || y >= Self.height - 3 ? 94 : Self.scene(x, y)
        }
        #expect(Self.isKept(Self.picture(), sign: -1, face: face, plate: plate))
        #expect(!Self.isKept(Self.picture(), face: face, plate: plate))
    }

    private static let width = 96, height = 72

    private static func scene(_ x: Int, _ y: Int) -> UInt8 {
        UInt8((x / 7 + y / 5).isMultiple(of: 2) ? 130 + (x * 13 + y * 7) % 60 : 20 + (x * 5) % 30)
    }

    private static func plate(_ grey: (Int, Int) -> UInt8) throws -> GreyPlate {
        let pixels = (0..<width * height).map { grey($0 % width, $0 / width) }
        return try #require(GreyPlate(width: width, height: height, grey: pixels))
    }
}
