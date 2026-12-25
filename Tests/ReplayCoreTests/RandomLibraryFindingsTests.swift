import Foundation
import Testing

@testable import ReplayCore

/// What thousands of random libraries (`replay-dice`) broke, each as the
/// smallest library that still broke.
struct RandomLibraryFindingsTests {
    /// Two trips between the same two days, with a day at home in between: the
    /// second flies back over the date line and lives those days again. Two
    /// clusters of one name ended the app.
    @Test func twoTripsOverTheSameDaysAreTwoTrips() {
        let start = Date(timeIntervalSince1970: 1_717_200_000)
        let home = Coordinate(latitude: 0, longitude: 0)
        func event(_ name: String, _ hour: Double, _ day: String, _ at: Coordinate) -> CaptureEvent {
            CaptureEvent(
                id: name, assetIDs: ["\(name)-1", "\(name)-2"],
                startDate: start.addingTimeInterval(hour * 3_600),
                endDate: start.addingTimeInterval(hour * 3_600 + 600),
                representativeCoordinate: at, localDayKey: day
            )
        }
        let west = Coordinate(latitude: 0, longitude: -160)
        let east = Coordinate(latitude: 0, longitude: 170)
        let events = [
            event("a", 0, "2024-06-01", east), event("b", 20, "2024-06-02", east),
            event("home", 24, "2024-06-02", home),
            event("c", 30, "2024-06-01", west), event("d", 44, "2024-06-02", west),
        ]
        let assets = events.flatMap { event in
            event.assetIDs.enumerated().map { offset, id in
                AssetRecord(
                    stableID: id,
                    creationDate: event.startDate.addingTimeInterval(Double(offset) * 300),
                    coordinate: event.representativeCoordinate
                )
            }
        } + (0..<30).map {
            AssetRecord(
                stableID: "at-home-\($0)",
                creationDate: start.addingTimeInterval(Double($0 - 40) * 86_400), coordinate: home
            )
        }
        let trips = EventTripLens().discover(in: LensContext(
            assets: assets, sessions: [], events: events, deviceTimeZone: .gmt
        ))
        #expect(trips.count == 2)
        #expect(Set(trips.map(\.id)).count == trips.count)
    }
}
