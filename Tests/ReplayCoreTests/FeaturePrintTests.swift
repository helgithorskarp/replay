import Foundation
import Testing
@testable import ReplayCore

@Suite("What a photograph is compared by")
struct FeaturePrintTests {
    private func numbers(_ count: Int, _ step: Float) -> [Float] {
        (0..<count).map { (Float($0) * step).truncatingRemainder(dividingBy: 1) }
    }

    /// Every photograph of the library has one while a feed is made, so a copy of
    /// each would be hundreds of megabytes on a phone that has none to spare.
    @Test
    func aPrintIsAWindowIntoTheFileAndNotACopyOfIt() throws {
        let print = FeaturePrint(numbers(768, 0.37))
        let file = try #require(SidecarRecords.record(id: "a", payload: print.halves, unit: 2))
        let read = try #require(SidecarRecords.read(file, unit: 2).payloads["a"])
        let begins = file.withUnsafeBytes { Int(bitPattern: $0.baseAddress) }
        let ends = begins + file.count
        read.withUnsafeBytes {
            let at = Int(bitPattern: $0.baseAddress)
            #expect(at > begins && at < ends)
        }
        #expect(FeaturePrint(halves: read) == print)
    }

    @Test
    func aSignalWithAWholePrintIsWrittenDownAsItsNumbers() throws {
        let print = FeaturePrint(numbers(32, 0.25))
        var signal = VisionSignals(assetID: "a", aestheticScore: 0)
        signal.look = .whole(print)
        #expect(signal.featureVector == print.values)
        let back = try JSONDecoder().decode(
            VisionSignals.self, from: JSONEncoder().encode(signal)
        )
        #expect(back.featureVector == print.values)
    }

    /// The ranking asks without opening the prints up. It has to hear what the
    /// plain numbers would have said, on either side of the bar.
    @Test
    func aPrintIsAsNearAsItsNumbersAre() {
        for (one, other) in [(0.31, 0.31), (0.31, 0.32), (0.11, 0.73)] as [(Float, Float)] {
            let (one, other) = (
                FeaturePrint(numbers(768, one)), FeaturePrint(numbers(768, other))
            )
            let far = zip(one.values, other.values).reduce(0) {
                $0 + ($1.0 - $1.1) * ($1.0 - $1.1)
            }
            for bar in [far * 0.99, far * 1.01, 0.5] {
                #expect(Look.whole(one).isWithin(bar, of: .whole(other)) == (far < bar))
                #expect(Look.short(one.values).isWithin(bar, of: .whole(other)) == (far < bar))
            }
        }
    }

    /// Nothing like any other whose number is not its own.
    private func look(_ number: Int, off: Double = 0) -> [Double] {
        func chance(_ at: Int, _ number: Int) -> Double {
            let far = sin(Double(at * 7 + number * 131 + 1) * 12.9898) * 43_758.5453
            return far - far.rounded(.down) - 0.5
        }
        let values = (0..<768).map { chance($0, number) + off * chance($0, number + 1) }
        let norm = sqrt(values.reduce(0) { $0 + $1 * $1 })
        return values.map { $0 / norm }
    }

    /// A photograph that has lost its whole print, and whose file is in iCloud today, has the
    /// short one only.
    @Test
    func aWholePrintIsComparedWithAShortOne() throws {
        let whole = FeaturePrint(look(1).map(Float.init))
        for (other, isNear) in [(look(1, off: 0.1), true), (look(5), false)] {
            let short = FeaturePrint.short(of: other, count: 64)
            let far = try #require(ReplayMath.vectorDistance(whole.values, short))
            #expect(isNear ? far < 0.2 : far > 1.1)
            #expect(ReplayMath.vectorDistance(short, whole.values) == far)
            #expect(Look.whole(whole).isWithin(0.45 * 0.45, of: .short(short)) == isNear)
            #expect(Look.short(short).isWithin(0.45 * 0.45, of: .whole(whole)) == isNear)
        }
        let middle = ReplayMath.centroid([look(1), FeaturePrint.short(of: look(1), count: 64)])
        #expect(try #require(ReplayMath.vectorDistance(middle, look(1))) < 0.001)
    }

    @Test
    func twoTakesAreOneShotWhenOneHasLostItsWholePrint() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        func context(_ first: Look, _ second: Look) -> SameShot.Context {
            var signals: [String: VisionSignals] = [:]
            for (id, look) in [("a", first), ("b", second)] {
                signals[id] = VisionSignals(assetID: id, aestheticScore: 0)
                signals[id]?.look = look
            }
            let assets = ["a", "b"].enumerated().map {
                AssetRecord(
                    stableID: $1, creationDate: start.addingTimeInterval(Double($0) * 4),
                    mediaType: .photo, pixelWidth: 3_000, pixelHeight: 4_000
                )
            }
            return SameShot.Context(
                assets: Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) }),
                signals: signals, configuration: .init()
            )
        }
        let whole = Look.whole(FeaturePrint(look(1).map(Float.init)))
        let again = Look.short(FeaturePrint.short(of: look(1, off: 0.1), count: 64))
        let another = Look.short(FeaturePrint.short(of: look(5), count: 64))
        #expect(SameShot.isSame("a", "b", in: context(whole, again)))
        #expect(!SameShot.isSame("a", "b", in: context(whole, another)))
    }

    /// How rare a likeness is here is measured on a few pairs out of the whole library.
    /// Opened up, all of its prints were half a gigabyte for half a second.
    @Test
    func measuringTheLibraryLeavesItsPrintsClosed() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let assets = (0..<40).map {
            AssetRecord(
                stableID: "a\($0)", creationDate: start.addingTimeInterval(Double($0) * 90_000),
                mediaType: .photo, pixelWidth: 3_000, pixelHeight: 4_000
            )
        }
        func frames(opened: Bool) -> [PostCoherence.Frame] {
            var signals: [String: VisionSignals] = [:]
            for (at, asset) in assets.enumerated() {
                let print = FeaturePrint(numbers(768, 0.013 * Float(at + 1)))
                signals[asset.stableID] = VisionSignals(
                    assetID: asset.stableID, aestheticScore: 0
                )
                signals[asset.stableID]?.look = opened ? .short(print.values) : .whole(print)
            }
            return FeedRanker.libraryFrames(context: RankingContext(
                assets: assets, signals: signals, clusters: [],
                referenceDate: start, configuration: TuningConfiguration()
            )).all
        }
        let closed = frames(opened: false)
        #expect(closed.count == assets.count)
        #expect(closed.allSatisfy { if case .whole = $0.look { true } else { false } })
        let bar = PostCoherence.attachDistanceBar(frames: closed, rarity: 0.2)
        #expect(bar != nil)
        #expect(bar == PostCoherence.attachDistanceBar(frames: frames(opened: true), rarity: 0.2))
    }
}
