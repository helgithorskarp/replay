import Foundation
import Testing

@testable import ReplayCore

/// A small file is suspicious among large photographs, and says nothing in a library
/// or in years where every picture is that small.
@Suite("A picture's size is judged by its own time")
struct SizeOfItsTimeTests {
    private static let start = Date(timeIntervalSince1970: 1_300_000_000)

    private static func still(
        _ name: String, day: Int, side: Int, across: Int? = nil
    ) -> AssetRecord {
        AssetRecord(
            stableID: name, creationDate: start.addingTimeInterval(Double(day) * 86_400),
            pixelWidth: across ?? side, pixelHeight: side
        )
    }

    /// Sixty pictures of one size, then sixty of another.
    private static func library(early: Int, late: Int) -> [AssetRecord] {
        (0..<60).map { still("early-\($0)", day: $0, side: early) }
            + (60..<120).map { still("late-\($0)", day: $0, side: late) }
    }

    @Test("In a library of small pictures the size accuses nobody")
    func everythingIsSmall() {
        let roll = Self.library(early: 500, late: 500)
        #expect(MetadataPrefilter.ordinarySmallStills(in: roll, configuration: .default).count == 120)
        #expect(MetadataPrefilter.run(assets: roll).includedAssets.count == 120)
    }

    @Test("The years of a small camera are ordinary beside the years of a large one")
    func smallYears() {
        let roll = Self.library(early: 600, late: 3_500)
        let ordinary = MetadataPrefilter.ordinarySmallStills(in: roll, configuration: .default)
        // Within reach of the new camera the neighbours are large ones.
        #expect((0..<55).allSatisfy { ordinary.contains("early-\($0)") })
        #expect(ordinary.allSatisfy { $0.hasPrefix("early") })
    }

    @Test("A thumbnail among large photographs stays a suspect")
    func aThumbnail() {
        let roll = Self.library(early: 3_500, late: 3_500)
            + [Self.still("thumbnail", day: 40, side: 500)]
        #expect(MetadataPrefilter.ordinarySmallStills(in: roll, configuration: .default).isEmpty)
        #expect(
            MetadataPrefilter.run(assets: roll).decision(for: "thumbnail")?.disposition
                == .junk(reason: .tooSmall)
        )
    }

    @Test("Where every picture is tiny, one that still fills a page is a photograph")
    func tinyYears() {
        let roll = Self.library(early: 380, late: 380)
            + [Self.still("narrow", day: 40, side: 380, across: 220)]
        let answer = MetadataPrefilter.run(assets: roll)
        #expect(answer.includedAssets.count == 120)
        // A page would show the blocks of this one.
        #expect(answer.decision(for: "narrow")?.disposition == .junk(reason: .tooSmall))
    }

    @Test("The same tiny picture among large photographs is a thumbnail")
    func tinyAmongLarge() {
        let roll = Self.library(early: 3_500, late: 3_500)
            + [Self.still("tiny", day: 40, side: 380)]
        #expect(MetadataPrefilter.run(assets: roll).decision(for: "tiny")?.disposition
            == .junk(reason: .tooSmall))
    }

    @Test("A line as long as a panorama is not a picture", arguments: [1, 25, 140])
    func aLine(thickness: Int) {
        let line = AssetRecord(
            stableID: "line", creationDate: Self.start,
            pixelWidth: 3_000, pixelHeight: thickness
        )
        // Alone, in a library of small pictures, and among as many of its kind.
        for others in [[], Self.library(early: 380, late: 380)] {
            #expect(MetadataPrefilter.run(assets: others + [line])
                .decision(for: "line")?.disposition == .junk(reason: .tooSmall))
        }
    }

    @Test("A damaged file without a size is not a picture", arguments: [0, 3_000])
    func noSize(width: Int) {
        let broken = AssetRecord(
            stableID: "broken", creationDate: Self.start, pixelWidth: width, pixelHeight: 0
        )
        #expect(MetadataPrefilter.run(assets: Self.library(early: 3_500, late: 3_500) + [broken])
            .decision(for: "broken")?.disposition == .junk(reason: .tooSmall))
    }

    @Test("A long panorama is a picture")
    func aPanorama() {
        let wide = AssetRecord(
            stableID: "wide", creationDate: Self.start,
            pixelWidth: 20_000, pixelHeight: 2_000
        )
        #expect(MetadataPrefilter.run(assets: [wide]).includedAssets.count == 1)
    }

    @Test("Much smaller than its small neighbours, or without any, it stays a suspect")
    func noOrdinaryCompany() {
        let roll = Self.library(early: 650, late: 650) + [Self.still("tiny", day: 40, side: 420)]
        #expect(!MetadataPrefilter.ordinarySmallStills(in: roll, configuration: .default)
            .contains("tiny"))
        let few = (0..<10).map { Self.still("few-\($0)", day: $0, side: 500) }
        #expect(MetadataPrefilter.ordinarySmallStills(in: few, configuration: .default).isEmpty)
    }
}
