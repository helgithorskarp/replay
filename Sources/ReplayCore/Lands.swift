import Foundation

/// Islands, parks, lakes, mountains and coasts, which the place file does not know: it has
/// towns, and of a park one point. A list of its own (`Lands.txt`), written by hand. What a
/// post may say of a land is `PlaceNamer`'s question.
public struct Lands: Sendable {
    /// Smallest first, and of two of one size the one whose name comes first.
    let all: [Land]

    public init(contentsOf url: URL) throws {
        try self.init(String(contentsOf: url, encoding: .utf8))
    }

    /// One land on a line: name | kind | country | shape | how far beyond the shape it still
    /// counts | circles around towns of its own that lie farther out. A shape is a circle
    /// (`latitude longitude kilometres`) or the corners of an outline (`latitude longitude`).
    init(_ text: String) throws {
        all = try text.utf8.split(separator: UInt8(ascii: "\n"))
            .filter { $0.first != UInt8(ascii: "#") }
            .map(Land.init(line:))
            .sorted { ($0.kilometres, $0.name) < ($1.kilometres, $1.name) }
    }
}

struct Land: Sendable {
    private typealias Circle = (middle: Coordinate, kilometres: Double)

    let name: String
    let kind: String
    /// From its middle to its farthest corner.
    let kilometres: Double

    /// Its corners, or the middle of a circle. Longitudes count on from the first one, so an
    /// outline may go over the date line.
    private let outline: [Coordinate]
    private let radius: Double
    private let kilometresBeyond: Double
    private let townsOfItsOwn: [Circle]
    /// Outside of these nothing else is asked. Longitudes in degrees from the first corner.
    private let latitudes: ClosedRange<Double>
    private let longitudes: ClosedRange<Double>

    private static let kilometresPerDegree = 111.2

    fileprivate init(line: Substring.UTF8View) throws {
        let fields = line.split(separator: UInt8(ascii: "|"), omittingEmptySubsequences: false)
        func rows(_ field: Int, of count: Int) throws -> [[Double]] {
            try fields[field].split(separator: UInt8(ascii: ",")).map { part in
                let row = part.split(separator: UInt8(ascii: " ")).compactMap { Double(Substring($0)) }
                guard row.count == count else { throw CocoaError(.fileReadCorruptFile) }
                return row
            }
        }
        guard fields.count == 6 else { throw CocoaError(.fileReadCorruptFile) }
        let isOutline = fields[3].contains(UInt8(ascii: ","))
        let shape = try rows(3, of: isOutline ? 2 : 3)
        guard shape.count > (isOutline ? 2 : 0) else { throw CocoaError(.fileReadCorruptFile) }
        let start = shape[0][1]
        let corners = shape.map {
            Coordinate(latitude: $0[0], longitude: start + Self.turn(from: start, to: $0[1]))
        }
        let radius = isOutline ? 0 : shape[0][2]
        let beyond = try rows(4, of: 1).first?[0] ?? 0
        let towns: [Circle] = try rows(5, of: 3).map { (Coordinate(latitude: $0[0], longitude: $0[1]), $0[2]) }
        let asWritten = shape.map { Coordinate(latitude: $0[0], longitude: $0[1]) }
        guard let middle = ReplayGeography.centroid(of: asWritten)
        else { throw CocoaError(.fileReadCorruptFile) }
        kilometres = asWritten.reduce(radius) {
            max($0, ReplayGeography.distanceKilometers(from: middle, to: $1))
        }

        var (south, north, west, east) = (90.0, -90.0, 360.0, -360.0)
        for (spot, kilometres) in corners.map({ ($0, radius + beyond) }) + towns {
            let up = kilometres / Self.kilometresPerDegree * 1.01
            let (latitude, turn) = (spot.latitude, Self.turn(from: start, to: spot.longitude))
            // A degree of longitude is shorter in the north, and around a pole all are near.
            let top = abs(latitude) + up
            let along = top < 89 ? up / cos(top * .pi / 180) : 360
            (south, north) = (min(south, latitude - up), max(north, latitude + up))
            (west, east) = (min(west, turn - along), max(east, turn + along))
        }
        (latitudes, longitudes) = (south...north, west...east)
        (name, kind) = (String(Substring(fields[0])), String(Substring(fields[1])))
        (outline, self.radius, kilometresBeyond, townsOfItsOwn) = (corners, radius, beyond, towns)
    }

    /// The shorter way round from one longitude to another, in degrees.
    private static func turn(from start: Double, to end: Double) -> Double {
        (end - start).remainder(dividingBy: 360)
    }

    func holds(_ spot: Coordinate) -> Bool {
        latitudes.contains(spot.latitude)
            && longitudes.contains(Self.turn(from: outline[0].longitude, to: spot.longitude))
            && reaches(spot, within: 0)
    }

    /// Whether the spot is in this land or no farther than that outside of it.
    func reaches(_ spot: Coordinate, within more: Double) -> Bool {
        func away(_ middle: Coordinate) -> Double {
            ReplayGeography.distanceKilometers(from: middle, to: spot)
        }
        let outside = outline.count > 1 ? kilometresOutside(spot) : away(outline[0]) - radius
        return outside <= max(kilometresBeyond, more)
            || townsOfItsOwn.contains { away($0.middle) <= $0.kilometres + more }
    }

    /// How far outside the outline, and 0 inside of it.
    private func kilometresOutside(_ spot: Coordinate) -> Double {
        // Flat ground with the spot in the middle, in kilometres.
        let up = Self.kilometresPerDegree, along = up * cos(spot.latitude * .pi / 180)
        let start = outline[0].longitude, here = start + Self.turn(from: start, to: spot.longitude)
        let corners = outline.map {
            (x: ($0.longitude - here) * along, y: ($0.latitude - spot.latitude) * up)
        }
        var (isInside, nearest) = (false, Double.infinity)
        for (a, b) in zip(corners, corners.dropFirst() + corners.prefix(1)) {
            let step = (x: b.x - a.x, y: b.y - a.y)
            if (a.y > 0) != (b.y > 0), a.x - a.y * step.x / step.y > 0 { isInside.toggle() }
            let length = max(step.x * step.x + step.y * step.y, .ulpOfOne)
            let share = min(1, max(0, -(a.x * step.x + a.y * step.y) / length))
            nearest = min(nearest, hypot(a.x + share * step.x, a.y + share * step.y))
        }
        return isInside ? 0 : nearest
    }
}

extension ShippedInputs {
    /// The lands beside the place names, under the same contract: `REPLAY_LANDS` names
    /// another list than the one the app bundles, and an empty value runs without.
    public static func lands(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Lands? {
        let path = environment["REPLAY_LANDS"] ?? "ReplayApp/Resources/Lands.txt"
        let url = URL(fileURLWithPath: NSString(string: path).expandingTildeInPath)
        let lands = path.isEmpty ? nil : try? Lands(contentsOf: url)
        print("lands: \(lands.map { "\($0.all.count)" } ?? "NONE, WHICH IS NOT THE SHIPPED PIPELINE,") from '\(path)'")
        return lands
    }
}
