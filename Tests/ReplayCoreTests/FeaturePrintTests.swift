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
}
