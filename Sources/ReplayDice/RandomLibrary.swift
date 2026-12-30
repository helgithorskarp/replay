import Foundation
import ReplayCore

/// The same numbers for the same seed, on every machine.
struct Dice {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 ^ 0x51_7C_C1_B7_27_22_0A_95 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    /// 0 up to 1.
    mutating func unit() -> Double { Double(next() >> 11) / Double(UInt64(1) << 53) }
    mutating func chance(_ share: Double) -> Bool { unit() < share }
    mutating func between(_ low: Double, _ high: Double) -> Double { low + (high - low) * unit() }
    mutating func int(_ range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.count))
    }
    mutating func pick<T>(_ items: [T]) -> T { items[int(0...(items.count - 1))] }
}

/// How strange a library may be.
enum Strangeness: Int {
    /// What a camera writes.
    case plain
    /// What a phone can hold all the same: no date, a dead clock, a wrong or an
    /// empty position, a picture one pixel high, a face half outside.
    case odd
    /// What nothing should ever hand over: no numbers, negative sizes.
    case absurd
}

struct RandomLibrary {
    /// What somebody has deleted since.
    var deleted: [AssetRecord] = []
    var assets: [AssetRecord] = []
    var signals: [String: VisionSignals] = [:]
    var embeddings: [String: FeaturePrint] = [:]
    var deviceTimeZone: TimeZone = .gmt
    var now = Date(timeIntervalSince1970: 1_780_000_000)
    var strangeness = Strangeness.plain
    /// Pictures that are the same shot, by the number of the shot.
    var shot: [String: Int] = [:]
    /// Pictures without any date of their own.
    var undated: Set<String> = []
}

/// Makes a library, and goes on making photographs for it.
struct LibraryMaker {
    var dice: Dice
    var strangeness: Strangeness
    private var serial = 0
    private var shots = 0
    private let hasPrints: Bool
    private let hasSidecar: Bool
    private let hasMeasurements: Bool
    private let scoredShare: Double
    private let home: Coordinate?
    /// Which way a print has to go for the shipped heads to like the photograph. A random one
    /// looks like paper to them, and then the last pass has nothing to tell.
    private let liking: [Double]
    private var looks: Dice
    let zone: TimeZone
    private let locatedShare: Double

    static let zones = [
        "Atlantic/Reykjavik", "America/New_York", "Pacific/Kiritimati", "Pacific/Apia",
        "America/St_Johns", "Asia/Kathmandu", "Australia/Lord_Howe", "Asia/Tokyo",
        "Pacific/Pago_Pago", "Europe/London", "America/Sao_Paulo",
    ]
    static let towns = [
        (64.1466, -21.9426), (38.7223, -9.1393), (35.6762, 139.6503), (40.7128, -74.0060),
        (51.5072, -0.1276), (-33.8688, 151.2093), (-16.5, 179.99), (-16.8, -179.98),
        (65.98, -169.0), (1.3521, 103.8198), (-54.8, -68.3), (78.22, 15.65),
        (48.8584, 2.2945), (41.3809, 2.1228), (28.6139, 77.2090),
    ].map { Coordinate(latitude: $0.0, longitude: $0.1) }
    static let oddSpots = [
        (0.0, 0.0), (90.0, 0.0), (-90.0, 0.0), (90.0, 180.0), (-90.0, -180.0), (0.0, 180.0),
        (0.0, -180.0), (45.0, 179.9999), (45.0, -179.9999), (89.9999, 12.0), (-180.0, -180.0),
        (91.0, 10.0), (12.0, 181.0), (-0.0001, 0.0001),
    ].map { Coordinate(latitude: $0.0, longitude: $0.1) }
    static let subjects = [
        ["outdoor", "sky", "mountain", "hiking"], ["people", "party", "night", "crowd"],
        ["food", "restaurant", "plate", "drink"], ["beach", "ocean", "sand", "swimming"],
        ["concert", "stage", "crowd", "light"], ["dog", "animal", "grass", "park"],
        ["cat", "animal", "interior"], ["child", "people", "birthday", "cake"],
        ["document", "text", "paper"], ["screenshot", "screen", "computer"],
        ["snow", "winter", "outdoor"], ["street", "city", "building", "architecture"],
        ["stadium", "sports", "crowd"], [], ["fireworks", "night"],
    ]

    init(seed: UInt64, strangeness: Strangeness, liking: [Double] = []) {
        dice = Dice(seed)
        looks = Dice(seed ^ 0xFACE)
        self.liking = liking
        self.strangeness = strangeness
        hasPrints = !dice.chance(0.1)
        hasSidecar = dice.chance(0.35) || !liking.isEmpty
        hasMeasurements = dice.chance(0.5)
        scoredShare = dice.chance(0.7) ? 1 : dice.unit()
        locatedShare = dice.pick([0, 0.3, 0.9, 1, 1])
        home = dice.chance(0.8) ? dice.pick(Self.towns) : nil
        zone = TimeZone(identifier: dice.pick(Self.zones)) ?? .gmt
    }

    /// Mostly small ones, because they fail most and cost least.
    static func size(_ dice: inout Dice, atMost most: Int) -> Int {
        let share = dice.unit()
        let size: Int
        switch share {
        case ..<0.03: size = 0
        case ..<0.22: size = dice.int(1...6)
        case ..<0.55: size = dice.int(7...45)
        case ..<0.86: size = dice.int(46...220)
        case ..<0.975: size = dice.int(221...800)
        default: size = dice.int(801...3000)
        }
        return min(size, most)
    }

    mutating func library(of size: Int, now: Date) -> RandomLibrary {
        var library = RandomLibrary()
        library.deviceTimeZone = zone
        library.now = now
        library.strangeness = strangeness
        let years = dice.pick([0.02, 0.3, 1, 5, 18])
        while library.assets.count < size {
            let back = dice.between(0, years * 365.25 * 86_400)
            addOccasion(to: &library, startingAt: now.addingTimeInterval(-back), atMost: size)
        }
        return library
    }

    /// Photographs taken in one go: a place, a subject and a pace.
    mutating func addOccasion(
        to library: inout RandomLibrary, startingAt start: Date, atMost most: Int
    ) {
        let subject = dice.int(0...(Self.subjects.count - 1))
        var date = start
        if strangeness != .plain, dice.chance(0.12) {
            date = dice.pick([
                .distantPast, Date(timeIntervalSince1970: 0), Date(timeIntervalSince1970: -2_082_844_800),
                Date(timeIntervalSince1970: 1_709_164_799), Date(timeIntervalSince1970: 1_704_067_199),
                Date(timeIntervalSince1970: 4_102_444_800), Date(timeIntervalSince1970: 1_711_846_800),
                library.now, library.now.addingTimeInterval(86_400 * 400), .distantFuture,
            ])
        } else if dice.chance(0.08) {
            // New Year's Eve, Christmas, a leap day.
            date = Date(timeIntervalSince1970: dice.pick([
                1_735_686_000, 1_735_128_000, 1_709_210_000, 1_767_222_000, 1_751_630_400,
            ]))
        }
        let isAway = dice.chance(0.4)
        var place: Coordinate? = isAway ? dice.pick(Self.towns) : home
        if strangeness != .plain, dice.chance(0.2) { place = dice.pick(Self.oddSpots) }
        if strangeness == .absurd, dice.chance(0.1) {
            place = Coordinate(
                latitude: dice.pick([.nan, .infinity, 64]), longitude: dice.pick([.nan, -.infinity, 0])
            )
        }
        let pace = dice.pick([0.4, 3, 40, 400, 3_000])
        let look = print(of: subject, away: 0.35)
        let long = look.isEmpty ? [] : longPrint(around: subject)
        var left = dice.pick([1, 1, 2, 3, 4, 6, 9, 14, 30])
        let isGood = looks.between(-1, 5)
        let burst = dice.chance(0.1) ? "burst-\(serial)" : nil
        let isWithoutCamera = dice.chance(0.12)
        while left > 0, library.assets.count < most {
            left -= 1
            shots += 1
            let takes = dice.chance(0.15) ? dice.int(2...4) : 1
            let ownLook = shifted(look, by: 0.5)
            let ownLong = liked(shifted(long, by: 0.5), by: isGood + looks.between(-0.7, 0.7))
            let template = asset(at: date, place: place, burst: burst, isWithoutCamera: isWithoutCamera)
            let signal = signals(for: template, subject: subject)
            for take in 0..<takes where library.assets.count < most {
                var record = template
                serial += 1
                record.stableID = String(format: "%05d", serial)
                record.creationDate += Double(take) * dice.pick([0, 0.3, 1.2])
                if [0, -2_082_844_800, Date.distantPast.timeIntervalSince1970].contains(record.creationDate.timeIntervalSince1970) { library.undated.insert(record.stableID) }
                library.shot[record.stableID] = shots
                library.assets.append(record)
                guard dice.chance(scoredShare) else { continue }
                var seen = signal
                seen.assetID = record.stableID
                seen.featureVector = shifted(ownLook, by: 0.02)
                let isOdd = strangeness != .plain && dice.chance(0.04)
                if isOdd {
                    seen.featureVector = dice.pick([
                        [], [1], Array(repeating: 0, count: 64), Array(ownLook.prefix(17)),
                    ])
                }
                if hasSidecar, !ownLong.isEmpty {
                    // A whole print is lost now and then. The short one is in the index, made
                    // of it when the photograph was read.
                    let isLost = !dice.chance(0.97)
                    let whole = isLost ? ownLong : shifted(ownLong, by: 0.02)
                    if !isLost {
                        library.embeddings[record.stableID] = FeaturePrint(whole.map(Float.init))
                    }
                    if !isOdd { seen.featureVector = FeaturePrint.short(of: whole, count: 64) }
                }
                library.signals[record.stableID] = seen
            }
            date += pace * dice.between(0.2, 2)
            if let here = place, here.latitude.isFinite, dice.chance(0.6) {
                place = Coordinate(
                    latitude: here.latitude + dice.between(-0.002, 0.002),
                    longitude: here.longitude + dice.between(-0.002, 0.002)
                )
            }
        }
    }

    private mutating func asset(
        at date: Date, place: Coordinate?, burst: String?, isWithoutCamera: Bool
    ) -> AssetRecord {
        let kind = dice.unit()
        let media: MediaType = kind < 0.68 ? .photo : kind < 0.83 ? .livePhoto : .video
        var (width, height) = dice.pick([
            (3024, 4032), (3024, 4032), (3024, 4032), (4032, 3024), (3024, 3024), (1080, 1920),
            (1920, 1080), (2316, 3088), (1200, 1600), (9000, 2400), (828, 1792), (720, 960),
        ])
        var duration = media == .video ? dice.between(0.8, 90) : 0
        if strangeness != .plain, dice.chance(0.06) {
            (width, height) = dice.pick([
                (0, 0), (1, 1), (1, 9000), (20000, 3), (600, 12000), (300, 300), (281, 5000), (60000, 300),
            ])
            duration = dice.pick([0, 0.01, 90_000])
        }
        if strangeness == .absurd, dice.chance(0.06) {
            (width, height) = dice.pick([(-3024, 4032), (3000, -1), (0, -7), (90_000, 90_000)])
            duration = dice.pick([.nan, .infinity, -3])
        }
        let spot = dice.chance(locatedShare) ? place : nil
        var zoneName = spot.map(CoreTimeZoneResolver.identifier(for:))
        if strangeness != .plain, dice.chance(0.05) { zoneName = dice.pick(["", "Nowhere/Land", "GMT+25"]) }
        var hints: Set<SourceHint> = []
        if dice.chance(0.04) { hints.insert(dice.pick(SourceHint.allCases)) }
        return AssetRecord(
            stableID: "", creationDate: date, coordinate: spot, timeZoneIdentifier: zoneName,
            mediaType: media, duration: duration, pixelWidth: width, pixelHeight: height,
            isFavorite: dice.chance(0.06), isScreenshot: dice.chance(0.05), burstID: burst,
            sourceHints: hints,
            hasCameraMetadata: isWithoutCamera ? false : dice.chance(0.6) ? true : nil
        )
    }

    private mutating func signals(for asset: AssetRecord, subject: Int) -> VisionSignals {
        let labels = Self.subjects[subject].map { SceneLabel($0, confidence: dice.between(0.05, 1)) }
        var faces = faces()
        var print: [Double] = []
        if strangeness == .absurd, dice.chance(0.04) {
            print = Array(repeating: dice.pick([.nan, .infinity]), count: 64)
        }
        var beauty = dice.unit()
        var colour = dice.pick([[0, 0, 0], [1, 1, 1], [dice.unit(), dice.unit(), dice.unit()], [0.3, 0, 0]])
        if strangeness == .absurd, dice.chance(0.05) {
            beauty = dice.pick([.nan, .infinity, -4])
            faces.append(NormalizedRect(x: .nan, y: 0, width: 1, height: .infinity))
            colour = dice.pick([[.nan, 0, 0], [1], []])
        }
        var signals = VisionSignals(
            assetID: "", aestheticScore: beauty, isUtility: dice.chance(0.04),
            faceRects: faces, sceneLabels: labels, featureVector: print,
            textRegionCount: dice.chance(0.8) ? dice.pick([0, 0, 0, 1, 4, 60]) : nil,
            textRegionCoverage: dice.chance(0.8) ? dice.pick([0, 0, 0.01, 0.2, 0.9]) : nil,
            recognizedText: dice.chance(0.2) ? [
                RecognizedTextLine(text: dice.pick(["", " ", "EXIT", "ÞJÓÐHÁTÍÐ 2024", "🎂", "Gate 4"]), confidence: 1),
            ] : nil,
            textReadLongestSide: dice.chance(0.2) ? 2048 : nil,
            meanLinearRGB: dice.chance(0.9) ? colour : nil,
            framing: hasMeasurements && dice.chance(0.9) ? framing(with: faces) : nil,
            faceQuality: faces.isEmpty ? nil : dice.unit()
        )
        if asset.mediaType == .video {
            signals.videoFrames = (0..<dice.int(0...5)).map { index in
                VideoFrameSignal(
                    time: Double(index) * 2, aestheticScore: dice.unit(), isUtility: dice.chance(0.05),
                    faceRects: dice.chance(0.3) ? [box(large: false)] : [], sceneLabels: labels
                )
            }
        }
        return signals
    }

    private mutating func faces() -> [NormalizedRect] {
        guard dice.chance(0.45) else { return [] }
        let count = strangeness != .plain && dice.chance(0.04) ? dice.int(100...400) : dice.pick([1, 1, 2, 3, 6])
        var faces = (0..<count).map { _ in box(large: false) }
        if strangeness != .plain, dice.chance(0.1) {
            faces.append(dice.pick([
                NormalizedRect(x: -0.1, y: 0.4, width: 0.3, height: 0.3),
                NormalizedRect(x: 0.8, y: 0.9, width: 0.3, height: 0.3),
                NormalizedRect(x: 0.3, y: 0.3, width: 0, height: 0),
            ]))
        }
        if strangeness == .absurd, dice.chance(0.1) {
            faces.append(dice.pick([
                NormalizedRect(x: 4, y: 4, width: 1, height: 1),
                NormalizedRect(x: 0.5, y: 0.5, width: -0.4, height: -0.2),
                NormalizedRect(x: -9, y: -9, width: 20, height: 20),
            ]))
        }
        return faces
    }

    private mutating func box(large: Bool) -> NormalizedRect {
        let width = large ? dice.between(0.1, 1) : dice.pick([0.03, 0.1, 0.2, 0.4]) * dice.between(0.7, 1.3)
        let height = min(1, large ? dice.between(0.1, 1) : width * dice.between(0.7, 1.4))
        return NormalizedRect(
            x: dice.between(0, 1 - width), y: dice.between(0, 1 - height), width: width, height: height
        )
    }

    private mutating func framing(with faces: [NormalizedRect]) -> PhotoFraming {
        func profile(_ dice: inout Dice) -> [UInt8] {
            if dice.chance(0.05) { return [UInt8](repeating: 0, count: PhotoFraming.bins) }
            let centre = dice.between(0, 31), width = dice.between(1, 20)
            return (0..<PhotoFraming.bins).map {
                UInt8(255 * exp(-pow((Double($0) - centre) / width, 2)))
            }
        }
        var framing = PhotoFraming()
        framing.faces = faces.filter { _ in dice.chance(0.9) }.map {
            NormalizedRect(x: $0.x, y: 1 - $0.y - $0.height, width: $0.width, height: $0.height)
        }
        if dice.chance(0.4) { framing.people = (0..<dice.int(1...3)).map { _ in box(large: true) } }
        if dice.chance(0.15) { framing.animals = [box(large: dice.chance(0.5))] }
        if dice.chance(0.2) { framing.words = [box(large: false)] }
        framing.attentionColumns = profile(&dice)
        framing.attentionRows = profile(&dice)
        framing.objectColumns = profile(&dice)
        framing.objectRows = profile(&dice)
        if strangeness != .plain, dice.chance(0.05) { framing.attentionColumns = [] }
        if strangeness != .plain, dice.chance(0.05) { framing.objectRows = [7] }
        let shine = dice.unit()
        framing.light = dice.chance(0.95)
            ? (0..<(PhotoFraming.lightColumns * PhotoFraming.lightRows)).map { _ in
                UInt8(255 * shine * dice.between(0.6, 1))
            } : []
        // As the reader of a photograph hands it over, all at once.
        return PhotoFraming(
            faces: framing.faces, people: framing.people, animals: framing.animals, words: framing.words,
            attentionColumns: framing.attentionColumns, attentionRows: framing.attentionRows,
            objectColumns: framing.objectColumns, objectRows: framing.objectRows, light: framing.light
        )
    }

    // MARK: Prints

    private mutating func print(of subject: Int, away: Double) -> [Double] {
        guard hasPrints else { return [] }
        var fixed = Dice(UInt64(subject) + 1_000)
        return shifted((0..<64).map { _ in fixed.between(-1, 1) }, by: away)
    }

    private mutating func longPrint(around subject: Int) -> [Double] {
        guard hasSidecar else { return [] }
        var fixed = Dice(UInt64(subject) + 2_000)
        return shifted((0..<768).map { _ in fixed.between(-1, 1) }, by: 0.35)
    }

    private func liked(_ print: [Double], by much: Double) -> [Double] {
        guard print.count == liking.count else { return print }
        let moved = zip(print, liking).map { $0 + $1 * much }
        let length = sqrt(moved.reduce(0) { $0 + $1 * $1 })
        return moved.map { $0 / max(length, 1e-9) }
    }

    /// About this far from where it was, on the unit sphere.
    private mutating func shifted(_ vector: [Double], by distance: Double) -> [Double] {
        guard !vector.isEmpty else { return [] }
        let norm = sqrt(vector.reduce(0) { $0 + $1 * $1 })
        let step = distance / sqrt(Double(vector.count) / 3)
        let moved = vector.map { $0 / max(norm, 1e-9) + dice.between(-step, step) }
        let length = sqrt(moved.reduce(0) { $0 + $1 * $1 })
        return moved.map { $0 / max(length, 1e-9) }
    }
}
