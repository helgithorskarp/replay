import Foundation
import Testing
@testable import ReplayCore

/// NAME THE PLACE. "6,700 km out" is an odometer; the caption bar is the name
/// a person would say — "Wembley Stadium", "Loro Parque", or at least the
/// town. The resolver answers from a bundled offline gazetteer (GeoNames,
/// CC BY 4.0 — attribution ships in the app), identically on Mac and phone.
@Suite(.serialized)
struct PlaceNameResolverTests {
    /// A miniature gazetteer written in the shipping binary format: Wembley
    /// Stadium (venue, STDM), a small museum, London and a nearby village.
    private func fixtureURL() throws -> URL {
        var data = Data("RGAZ".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        append(UInt32(1))
        append(UInt32(4))
        func record(lat: Double, lon: Double, layer: UInt8, kind: UInt8, pop: UInt32, name: String) {
            append(Int32((lat * 1e5).rounded()))
            append(Int32((lon * 1e5).rounded()))
            append(layer)
            append(kind)
            append(pop)
            let blob = Array(name.utf8)
            append(UInt16(blob.count))
            data.append(contentsOf: blob)
        }
        // Sorted by latitude, as the builder writes them.
        record(lat: 51.50000, lon: -0.12000, layer: 0, kind: 0, pop: 8_900_000, name: "London")
        record(lat: 51.55300, lon: -0.28600, layer: 1, kind: 3, pop: 0, name: "Tiny Museum")
        record(lat: 51.55581, lon: -0.27955, layer: 1, kind: 1, pop: 0, name: "Wembley Stadium")
        record(lat: 51.55600, lon: -0.29500, layer: 0, kind: 0, pop: 12_000, name: "Wembley")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("gaz-fixture-\(UUID().uuidString).bin")
        try data.write(to: url)
        return url
    }

    /// Standing on Wembley Way (~150 m from the stadium point): the venue
    /// wins, and the locality rides along.
    @Test
    func aStadiumOwnsItsGrounds() throws {
        let resolver = try PlaceNameResolver(contentsOf: fixtureURL())
        let place = resolver.resolve(latitude: 51.5561, longitude: -0.2796)
        #expect(place?.venueName == "Wembley Stadium")
        #expect(place?.locality == "Wembley")
    }

    /// 600 m from a museum: a museum is one building, not a campus — it may
    /// not claim the whole neighbourhood. The locality still answers.
    @Test
    func aMuseumDoesNotClaimTheNeighbourhood() throws {
        let resolver = try PlaceNameResolver(contentsOf: fixtureURL())
        let place = resolver.resolve(latitude: 51.5530, longitude: -0.2946)
        #expect(place?.venueName == nil)
        #expect(place?.locality == "Wembley")
    }

    /// Central London, no venue in range: the city answers by name.
    @Test
    func theCityAnswersWhenNoVenueIsNear() throws {
        let resolver = try PlaceNameResolver(contentsOf: fixtureURL())
        let place = resolver.resolve(latitude: 51.5010, longitude: -0.1190)
        #expect(place?.venueName == nil)
        #expect(place?.locality == "London")
    }

    /// The middle of the North Sea: nobody names it, and the resolver must
    /// say so rather than reach for the nearest coast.
    @Test
    func openWaterResolvesToNothing() throws {
        let resolver = try PlaceNameResolver(contentsOf: fixtureURL())
        #expect(resolver.resolve(latitude: 55.0, longitude: 3.0) == nil)
    }
}
