import Foundation
import Testing
@testable import ReplayCore

/// A feed is arranged again and again while a library is read. What is asked of its pictures
/// each time is asked in a cheaper way than it was, and has to be answered as before.
@Suite("The same feed for half the work")
struct HalfTheWorkTests {
    private func chance(_ seed: inout UInt64) -> UInt64 {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return seed >> 24
    }

    // MARK: Records

    /// A feed hands its hundred thousand records from step to step. Each hand-over copied
    /// twenty fields and counted every text and list in them; it is one address now.
    @Test
    func aRecordIsHandedOnAsOneAddress() {
        #expect(MemoryLayout<AssetRecord>.size == MemoryLayout<UnsafeRawPointer>.size)
        #expect(MemoryLayout<VisionSignals>.size == MemoryLayout<UnsafeRawPointer>.size)
    }

    @Test
    func aCopyThatIsChangedLeavesTheOtherAlone() {
        let first = AssetRecord(
            stableID: "a", creationDate: Date(timeIntervalSince1970: 1_700_000_000), isFavorite: true
        )
        var second = first
        #expect(first == second)
        second.isFavorite = false
        second.pixelWidth = 12
        #expect(first.isFavorite && first.pixelWidth != 12)
        #expect(!second.isFavorite && second.pixelWidth == 12)
        #expect(first != second)

        let seen = VisionSignals(assetID: "a", aestheticScore: 0.4)
        var again = seen
        again.sceneLabels.append(SceneLabel("beach", confidence: 0.9))
        #expect(seen.sceneLabels.isEmpty && again.sceneLabels.count == 1)
        #expect(seen != again)
    }

    // MARK: Distances

    private func print(_ seed: UInt64, near other: FeaturePrint? = nil, off: Float = 1) -> FeaturePrint {
        var seed = seed
        let base = other?.values.map(Float.init) ?? Array(repeating: 0, count: 768)
        return FeaturePrint(base.map {
            $0 + off * (Float(chance(&seed) % 2_001) / 1_000 - 1) / 16
        })
    }

    /// The quick sum may only speak where the long one would say the same.
    @Test
    func theQuickAnswerIsTheLongOne() throws {
        for seed in 0..<60 {
            let one = print(UInt64(seed) + 1)
            let two = seed % 3 == 0 ? one : print(UInt64(seed) + 900, near: one, off: Float(seed % 7) / 6)
            let far = try #require(ReplayMath.vectorDistance(one.values, two.values))
            #expect(Look.whole(one).distance(to: .whole(two)) == far)
            for bar in [far, far.nextUp, far.nextDown, far * 0.999_99, far * 1.000_01, 0.45, 0.9] {
                #expect(Look.whole(one).isNear(.whole(two), below: bar) == (far < bar))
                #expect(Look.whole(one).isNear(.whole(two), below: bar, orOnIt: true) == (far <= bar))
            }
        }
    }

    @Test
    func aPrintThatIsNoneIsNearNothing() {
        let some = Look.whole(print(1)), none = Look.whole(FeaturePrint([]))
        #expect(!some.isNear(none, below: 1) && !none.isNear(some, below: 1))
        #expect(some.distance(to: none) == nil)
        let broken = Look.whole(FeaturePrint(Array(repeating: .nan, count: 768)))
        #expect(!some.isNear(broken, below: 1))
    }

    /// Prints of two sizes are compared as the numbers in them are: the longer is shortened.
    @Test
    func aLongerPrintIsShortenedFirst() throws {
        let long = print(3)
        let short = FeaturePrint(FeaturePrint.short(of: long.values, count: 64).map(Float.init))
        let far = try #require(ReplayMath.vectorDistance(long.values, short.values))
        #expect(far < 0.01)
        #expect(Look.whole(long).distance(to: .whole(short)) == far)
        #expect(Look.whole(long).isNear(.whole(short), below: 0.1))
    }

    // MARK: Small copies

    @Test
    func aSmallCopyIsReadAsItWasWritten() throws {
        var seed: UInt64 = 7
        for round in 0..<40 {
            let width = 8 + Int(chance(&seed) % 120), height = 8 + Int(chance(&seed) % 120)
            let noise = 1 + round % 5 * 60
            let grey = (0..<width * height).map { at in
                UInt8(clamping: at % width + at / width + Int(chance(&seed)) % noise)
            }
            let code = try #require(GreyCode.encode(width: width, height: height, grey: grey))
            let read = try #require(GreyCode.decode(code))
            #expect(read.width == width && read.height == height)
            #expect(read.values == grey.map { Float(min(63, (Int($0) + 2) / 4) * 4) })
            // Cut off anywhere, it is no picture; the last byte alone may be what fills it up.
            #expect(GreyCode.decode(code.prefix(code.count - 2)) == nil)
            #expect(GreyCode.decode(code.prefix(code.count / 2)) == nil)
        }
    }

    // MARK: Words

    @Test
    func aWordIsSpokenAsItWas() {
        for label in ["beach", "disco_ball", "Sunset-Sunrise", "sky 2", "", "Übung_Eins", "ICE-Cream"] {
            #expect(SceneWords.spoken(label) == label.lowercased()
                .replacingOccurrences(of: "_", with: " ")
                .replacingOccurrences(of: "-", with: " "))
        }
    }
}
