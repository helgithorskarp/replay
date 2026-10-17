import Foundation

/// The name a person would say for a coordinate, answered offline from a
/// bundled gazetteer (GeoNames extract, CC BY 4.0 — the attribution ships in
/// the app). Two layers: VENUES a caption can name outright ("Wembley
/// Stadium", "Loro Parque") and CITIES as the locality fallback. The same
/// file loads on the Mac harness and the phone — parity is the point; there
/// is no network path.
public struct ResolvedPlace: Equatable, Sendable {
    public var venueName: String?
    public var venueKind: PlaceNameResolver.VenueKind?
    public var locality: String?
}

public final class PlaceNameResolver: @unchecked Sendable {
    /// Kind ids are part of the file format (gazetteer-build.py) — append only.
    public enum VenueKind: UInt8, Sendable {
        case stadium = 1, zoo = 2, museum = 3, theatre = 4, opera = 5
        case castle = 6, palace = 7, monument = 8, square = 9, garden = 10
        case marina = 11, pier = 12, quay = 13, viewpoint = 14, observatory = 15
        case lighthouse = 16, resort = 17, ruins = 18, pyramid = 19
        case touristSite = 20, airport = 21, amusementPark = 22, park = 23

        /// How much ground a thing of this kind plausibly owns. A stadium is
        /// still hundreds of metres of concourse; a museum is one building
        /// and may not claim the neighbourhood. Halved after the first device
        /// feed: nearest-within-radius named venues he was merely near
        /// ("said i was in some idk museum" — his words), and a wrong venue
        /// is a trust-killer caption.
        var claimKilometres: Double {
            switch self {
            case .stadium, .zoo, .resort, .airport, .amusementPark, .ruins:
                return 0.4
            case .park:
                return 0.18
            default:
                return 0.12
            }
        }

        /// What the FRAMES must show before a venue of this kind may be
        /// named. Nil means the kind has no reliable label signature and is
        /// trusted on its (tight) radius alone. Matched against scene labels
        /// case-insensitively, substring-both-ways, so "amusement_park"
        /// meets "amusement" and "flamingo" meets "flamingo".
        var evidenceLabels: Set<String>? {
            switch self {
            case .stadium:
                return ["stadium", "arena", "crowd", "audience", "sport",
                        "soccer", "football", "concert", "stage", "match"]
            case .zoo:
                return ["zoo", "animal", "bird", "reptile", "mammal",
                        "aquarium", "fish", "penguin", "tiger", "lion",
                        "monkey", "elephant", "giraffe", "flamingo"]
            case .amusementPark:
                return ["amusement", "rollercoaster", "carnival", "ride",
                        "ferris", "theme"]
            case .museum:
                return ["museum", "art", "painting", "sculpture", "statue",
                        "exhibit", "gallery"]
            case .airport:
                return ["airport", "airplane", "aircraft", "terminal",
                        "runway", "plane"]
            case .park, .garden:
                return ["park", "garden", "grass", "tree", "playground",
                        "foliage", "plant", "outdoor"]
            case .theatre, .opera:
                return ["theater", "theatre", "stage", "concert",
                        "performance", "audience"]
            default:
                return nil
            }
        }

        /// A KIND THAT NAMES A SINGLE OBJECT AND HAS NO LABEL SIGNATURE.
        ///
        /// The kinds above are checked against what the classifier saw; the
        /// rest — a monument, a lighthouse, a square, a viewpoint — ride on
        /// their tight radius alone, because the classifier has no word for
        /// them. Round 14 shipped the bill twice in one feed:
        ///
        ///   * **"Titanic Memorial Lighthouse, 2026"** over three frames of a
        ///     baby in a hooded coat, one of whose sentences ends *"no brand
        ///     or institution name visible"*. A lighthouse is a hundred feet
        ///     of tower; if one had been in the frame the model would have
        ///     said so.
        ///   * **"new year's eve in Times Square"** over a frame whose own
        ///     sentence reads *"…in front of the Rockefeller Center Christmas
        ///     tree"* — one post naming two landmarks, and the wrong one in
        ///     the line the reader actually reads.
        ///
        /// A radius is not evidence, it is a coincidence with a small number
        /// on it. So a landmark-class name must be SEEN: the describer's
        /// sentence says it, or the frame prints it. Localities are untouched
        /// — "Financial District" and "Reykjavík" are where the day happened
        /// and never a claim about what is in the picture — which is why this
        /// lives on the kind and not on the resolver.
        var isLandmarkClass: Bool { evidenceLabels == nil }
    }

    /// Beyond this, no city claims the spot — open water and wilderness
    /// resolve to nothing rather than the nearest coast.
    private static let localityCapKilometres = 20.0
    private static let cellDegrees = 0.2

    private let latitudes: [Int32]
    private let longitudes: [Int32]
    private let layers: [UInt8]
    private let kinds: [UInt8]
    private let populations: [UInt32]
    private let nameRanges: [Range<Int>]
    private let nameBytes: [UInt8]
    private let cells: [Int64: [Int32]]

    public init(contentsOf url: URL) throws {
        let data = try Data(contentsOf: url)
        var offset = 0
        func read<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
            guard offset + MemoryLayout<T>.size <= data.count else {
                throw CocoaError(.fileReadCorruptFile)
            }
            var value = T.zero
            withUnsafeMutableBytes(of: &value) {
                $0.copyBytes(from: data[offset..<offset + MemoryLayout<T>.size])
            }
            offset += MemoryLayout<T>.size
            return T(littleEndian: value)
        }
        guard data.count >= 12,
              data[0] == UInt8(ascii: "R"), data[1] == UInt8(ascii: "G"),
              data[2] == UInt8(ascii: "A"), data[3] == UInt8(ascii: "Z")
        else { throw CocoaError(.fileReadCorruptFile) }
        offset = 4
        let version = try read(UInt32.self)
        guard version == 1 else { throw CocoaError(.fileReadCorruptFile) }
        let count = Int(try read(UInt32.self))

        var lats = [Int32](); lats.reserveCapacity(count)
        var lons = [Int32](); lons.reserveCapacity(count)
        var lay = [UInt8](); lay.reserveCapacity(count)
        var kin = [UInt8](); kin.reserveCapacity(count)
        var pops = [UInt32](); pops.reserveCapacity(count)
        var ranges = [Range<Int>](); ranges.reserveCapacity(count)
        var names = [UInt8]()
        for _ in 0..<count {
            lats.append(try read(Int32.self))
            lons.append(try read(Int32.self))
            lay.append(try read(UInt8.self))
            kin.append(try read(UInt8.self))
            pops.append(try read(UInt32.self))
            let length = Int(try read(UInt16.self))
            guard offset + length <= data.count else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let start = names.count
            names.append(contentsOf: data[offset..<offset + length])
            offset += length
            ranges.append(start..<names.count)
        }
        var index: [Int64: [Int32]] = [:]
        for i in 0..<count {
            index[Self.cell(
                latitude: Double(lats[i]) / 1e5,
                longitude: Double(lons[i]) / 1e5
            ), default: []].append(Int32(i))
        }
        latitudes = lats
        longitudes = lons
        layers = lay
        kinds = kin
        populations = pops
        nameRanges = ranges
        nameBytes = names
        cells = index
    }

    private static func cell(latitude: Double, longitude: Double) -> Int64 {
        let latBin = Int64((latitude + 90) / cellDegrees)
        let lonBin = Int64((longitude + 180) / cellDegrees)
        return latBin << 32 | (lonBin & 0xFFFF_FFFF)
    }

    private func name(at index: Int32) -> String {
        let raw = String(decoding: nameBytes[nameRanges[Int(index)]], as: UTF8.self)
        // GeoNames names French and Austrian district records after their
        // parent city plus a code — "Marseille 02", "Wien 13" — and one of
        // them shipped as "August in Marseille 02". A person says
        // "Marseille". The trailing number is dropped only when what is left
        // is still a name; "29 Palms"-style LEADING numbers are real names
        // and untouched.
        let words = raw.split(separator: " ")
        if words.count >= 2,
           let last = words.last,
           last.count <= 2,
           last.allSatisfy(\.isNumber) {
            return words.dropLast().joined(separator: " ")
        }
        return raw
    }

    private func candidates(
        latitude: Double, longitude: Double, ringKilometres: Double
    ) -> [Int32] {
        // Cells are 0.2° tall (~22 km); one ring covers every locality query,
        // but longitude cells shrink towards the poles, so span enough
        // columns to cover the ring at this latitude.
        let latSpan = 1
        let kmPerLonDegree = max(
            1.0, 111.32 * cos(latitude * .pi / 180)
        )
        let lonSpan = max(
            1,
            Int((ringKilometres / (kmPerLonDegree * Self.cellDegrees)).rounded(.up))
        )
        var out: [Int32] = []
        for dLat in -latSpan...latSpan {
            for dLon in -lonSpan...lonSpan {
                let key = Self.cell(
                    latitude: latitude + Double(dLat) * Self.cellDegrees,
                    longitude: longitude + Double(dLon) * Self.cellDegrees
                )
                if let bucket = cells[key] { out.append(contentsOf: bucket) }
            }
        }
        return out
    }

    public func resolve(latitude: Double, longitude: Double) -> ResolvedPlace? {
        let origin = Coordinate(latitude: latitude, longitude: longitude)
        var bestVenue: (index: Int32, distance: Double)?
        var bestLocality: (index: Int32, score: Double, distance: Double)?
        for index in candidates(
            latitude: latitude, longitude: longitude,
            ringKilometres: Self.localityCapKilometres
        ) {
            let there = Coordinate(
                latitude: Double(latitudes[Int(index)]) / 1e5,
                longitude: Double(longitudes[Int(index)]) / 1e5
            )
            let distance = ReplayMath.haversineKilometers(origin, there)
            if layers[Int(index)] == 1 {
                guard let kind = VenueKind(rawValue: kinds[Int(index)]),
                      distance <= kind.claimKilometres
                else { continue }
                if bestVenue.map({ distance < $0.distance }) != false {
                    bestVenue = (index, distance)
                }
            } else {
                guard distance <= Self.localityCapKilometres else { continue }
                // A metropolis a few kilometres out beats a hamlet next
                // door only when the hamlet is genuinely further afield —
                // population discounts distance, log-scaled.
                let score = distance
                    / log(Double(max(populations[Int(index)], 10)))
                if bestLocality.map({ score < $0.score }) != false {
                    bestLocality = (index, score, distance)
                }
            }
        }
        if bestVenue == nil && bestLocality == nil { return nil }
        return ResolvedPlace(
            venueName: bestVenue.map { name(at: $0.index) },
            venueKind: bestVenue.flatMap { VenueKind(rawValue: kinds[Int($0.index)]) },
            locality: bestLocality.map { name(at: $0.index) }
        )
    }
}
