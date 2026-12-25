import Foundation
import Testing
@testable import ReplayCore

/// Which part of a large library is arranged again for a few new photographs.
struct SurroundingsTests {
    private func library(_ count: Int) -> [AssetRecord] {
        // Newest first, as a photo library may well answer.
        (0..<count).reversed().map { index in
            AssetRecord(
                stableID: id(index),
                creationDate: Date(timeIntervalSince1970: Double(index) * 3_600),
                mediaType: .photo, pixelWidth: 3_000, pixelHeight: 4_000
            )
        }
    }

    private func id(_ index: Int) -> String { "photo-\(index)" }
    private func ids(_ range: Range<Int>) -> Set<String> { Set(range.map(id)) }

    @Test
    func tonightIsArrangedWithWhatWasTakenBeforeItAndWithTheFeed() throws {
        let part = try #require(Surroundings.of(
            ids(990..<1_000), shown: ids(10..<20), in: library(1_000), reach: 100
        ))
        #expect(part == ids(890..<1_000).union(ids(10..<20)))
    }

    /// Old photographs that were brought in later stand in the middle of the library.
    @Test
    func anOldOneIsArrangedWithBothSides() throws {
        let part = try #require(Surroundings.of(
            [id(500), id(505)], shown: [], in: library(1_000), reach: 100
        ))
        #expect(part == ids(400..<606))
        let first = try #require(Surroundings.of(
            [id(0)], shown: [], in: library(1_000), reach: 100
        ))
        #expect(first == ids(0..<101))
    }

    /// Two evenings far apart have each their own surroundings, and nothing between.
    @Test
    func twoFarApartAreTwoParts() throws {
        let part = try #require(Surroundings.of(
            [id(200), id(800)], shown: [], in: library(1_000), reach: 50
        ))
        #expect(part == ids(150..<251).union(ids(750..<851)))
    }

    @Test
    func theWholeLibraryIsArrangedWhenThatIsAsGood() {
        // Small.
        #expect(Surroundings.of([id(9)], shown: [], in: library(100), reach: 100) == nil)
        // Spread over years.
        let spread = Set(stride(from: 0, to: 1_000, by: 100).map(id))
        #expect(Surroundings.of(spread, shown: [], in: library(1_000), reach: 100) == nil)
        // The feed shows most of it.
        #expect(Surroundings.of(
            [id(999)], shown: ids(0..<700), in: library(1_000), reach: 100
        ) == nil)
        // Nothing new, as after a photograph was hidden.
        #expect(Surroundings.of([], shown: ids(0..<9), in: library(1_000), reach: 100) == nil)
        // New ones the library no longer has.
        #expect(Surroundings.of(["gone"], shown: ids(0..<9), in: library(1_000), reach: 100)
            == ids(0..<9))
    }
}
