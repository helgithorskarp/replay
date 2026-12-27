import Foundation
@testable import ReplayCore

/// A gazetteer of a few rows, written in the format the app ships and loaded
/// through the reader the app uses. The rows are famous places at their public
/// coordinates and populations, so a test reads as geography.
enum GazetteerFixture {
    struct Row {
        var name: String
        var latitude: Double
        var longitude: Double
        var population: UInt32
        /// The file's kind id for a venue. A town has 0, a marked quarter 1.
        var kind: UInt8
        var isTown = false
        /// Two letters, or empty where the file does not say.
        var country = ""
    }

    static func town(
        _ name: String, _ latitude: Double, _ longitude: Double,
        population: UInt32, country: String = "", isQuarter: Bool = false
    ) -> Row {
        Row(name: name, latitude: latitude, longitude: longitude,
            population: population, kind: isQuarter ? 1 : 0, isTown: true,
            country: country)
    }

    static func venue(
        _ name: String, _ kind: PlaceNameResolver.VenueKind,
        _ latitude: Double, _ longitude: Double
    ) -> Row {
        Row(name: name, latitude: latitude, longitude: longitude,
            population: 0, kind: kind.rawValue)
    }

    static func resolver(_ rows: [Row]) throws -> PlaceNameResolver {
        var data = Data("RGAZ".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        append(UInt32(2))
        append(UInt32(rows.count))
        // Sorted by latitude, as the builder writes them.
        for row in rows.sorted(by: { $0.latitude < $1.latitude }) {
            append(Int32((row.latitude * 1e5).rounded()))
            append(Int32((row.longitude * 1e5).rounded()))
            append(UInt8(row.isTown ? 0 : 1))
            append(row.kind)
            append(row.population)
            if row.isTown {
                let letters = Array(row.country.utf8)
                data.append(contentsOf: letters.isEmpty ? [0, 0] : letters)
            }
            let blob = Array(row.name.utf8)
            append(UInt16(blob.count))
            data.append(contentsOf: blob)
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("gazetteer-\(UUID().uuidString).bin")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try PlaceNameResolver(contentsOf: url)
    }

    // MARK: - rows more than one suite stands on

    static let london = town("London", 51.50853, -0.12574, population: 8_961_989)
    static let holborn = town("Holborn", 51.51753, -0.12045, population: 13_023)
    static let paris = town("Paris", 48.85341, 2.3488, population: 2_138_551)
    static let cannes = town("Cannes", 43.55135, 7.01275, population: 74_545)
    static let antibes = town("Antibes", 43.58127, 7.12487, population: 76_393)
}
