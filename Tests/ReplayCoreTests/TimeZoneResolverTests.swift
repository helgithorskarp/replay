import Foundation
import Testing
@testable import ReplayCore

@Suite("The clock a photograph was taken by")
struct TimeZoneResolverTests {
    private static let towns: [(name: String, latitude: Double, longitude: Double, zone: String)] = [
        ("London", 51.5, -0.13, "Europe/London"),
        ("Paris", 48.86, 2.35, "Europe/Paris"),
        ("Madrid", 40.42, -3.7, "Europe/Madrid"),
        ("Seville", 37.39, -5.99, "Europe/Madrid"),
        ("Santiago de Compostela", 42.88, -8.54, "Europe/Madrid"),
        ("Tenerife", 28.29, -16.63, "Atlantic/Canary"),
        ("Amsterdam", 52.37, 4.9, "Europe/Amsterdam"),
        ("Brest FR", 48.39, -4.49, "Europe/Paris"),
        ("Rennes", 48.11, -1.68, "Europe/Paris"),
        ("Oslo", 59.91, 10.75, "Europe/Oslo"),
        ("Bergen", 60.39, 5.32, "Europe/Oslo"),
        ("Tromso", 69.65, 18.96, "Europe/Oslo"),
        ("Stockholm", 59.33, 18.07, "Europe/Stockholm"),
        ("Copenhagen", 55.68, 12.57, "Europe/Copenhagen"),
        ("Warsaw", 52.23, 21.01, "Europe/Warsaw"),
        ("Krakow", 50.06, 19.94, "Europe/Warsaw"),
        ("Budapest", 47.5, 19.04, "Europe/Budapest"),
        ("Belgrade", 44.79, 20.45, "Europe/Belgrade"),
        ("Vienna", 48.21, 16.37, "Europe/Vienna"),
        ("Athens", 37.98, 23.73, "Europe/Athens"),
        ("Santorini", 36.39, 25.46, "Europe/Athens"),
        ("Istanbul", 41.01, 28.98, "Europe/Istanbul"),
        ("Moscow", 55.76, 37.62, "Europe/Moscow"),
        ("Dubai", 25.2, 55.27, "Asia/Dubai"),
        ("TelAviv", 32.08, 34.78, "Asia/Jerusalem"),
        ("Cairo", 30.04, 31.24, "Africa/Cairo"),
        ("Marrakesh", 31.63, -8, "Africa/Casablanca"),
        ("Nairobi", -1.29, 36.82, "Africa/Nairobi"),
        ("Lagos", 6.52, 3.38, "Africa/Lagos"),
        ("CapeTown", -33.92, 18.42, "Africa/Johannesburg"),
        ("Delhi", 28.61, 77.21, "Asia/Kolkata"),
        ("Mumbai", 19.08, 72.88, "Asia/Kolkata"),
        ("Bangalore", 12.97, 77.59, "Asia/Kolkata"),
        ("Kolkata", 22.57, 88.36, "Asia/Kolkata"),
        ("Hyderabad", 17.39, 78.49, "Asia/Kolkata"),
        ("Goa", 15.3, 74.12, "Asia/Kolkata"),
        ("Kathmandu", 27.72, 85.32, "Asia/Kathmandu"),
        ("Bangkok", 13.76, 100.5, "Asia/Bangkok"),
        ("ChiangMai", 18.79, 98.98, "Asia/Bangkok"),
        ("Hanoi", 21.03, 105.85, "Asia/Ho_Chi_Minh"),
        ("Singapore", 1.35, 103.82, "Asia/Singapore"),
        ("KualaLumpur", 3.14, 101.69, "Asia/Kuala_Lumpur"),
        ("Bali", -8.65, 115.22, "Asia/Makassar"),
        ("Jakarta", -6.2, 106.85, "Asia/Jakarta"),
        ("Shanghai", 31.23, 121.47, "Asia/Shanghai"),
        ("HongKong", 22.32, 114.17, "Asia/Hong_Kong"),
        ("Manila", 14.6, 120.98, "Asia/Manila"),
        ("Seoul", 37.57, 126.98, "Asia/Seoul"),
        ("Busan", 35.18, 129.08, "Asia/Seoul"),
        ("Tokyo", 35.68, 139.69, "Asia/Tokyo"),
        ("Sydney", -33.87, 151.21, "Australia/Sydney"),
        ("Brisbane", -27.47, 153.03, "Australia/Brisbane"),
        ("Melbourne", -37.81, 144.96, "Australia/Melbourne"),
        ("Auckland", -36.85, 174.76, "Pacific/Auckland"),
        ("NewYork", 40.71, -74.01, "America/New_York"),
        ("Atlanta", 33.75, -84.39, "America/New_York"),
        ("Chicago", 41.88, -87.63, "America/Chicago"),
        ("Nashville", 36.16, -86.78, "America/Chicago"),
        ("Indianapolis", 39.77, -86.16, "America/Indiana/Indianapolis"),
        ("Denver", 39.74, -104.99, "America/Denver"),
        ("Phoenix", 33.45, -112.07, "America/Phoenix"),
        ("LasVegas", 36.17, -115.14, "America/Los_Angeles"),
        ("SaltLake", 40.76, -111.89, "America/Denver"),
        ("Boise", 43.62, -116.2, "America/Boise"),
        ("SanFrancisco", 37.77, -122.42, "America/Los_Angeles"),
        ("LakeTahoe", 39.1, -120.03, "America/Los_Angeles"),
        ("Toronto", 43.65, -79.38, "America/Toronto"),
        ("Vancouver", 49.28, -123.12, "America/Vancouver"),
        ("Calgary", 51.05, -114.07, "America/Edmonton"),
        ("MexicoCity", 19.43, -99.13, "America/Mexico_City"),
        ("Cancun", 21.16, -86.85, "America/Cancun"),
        ("Havana", 23.11, -82.37, "America/Havana"),
        ("Lima", -12.05, -77.04, "America/Lima"),
        ("Bogota", 4.71, -74.07, "America/Bogota"),
        ("BuenosAires", -34.6, -58.38, "America/Argentina/Buenos_Aires"),
        ("SantiagoCL", -33.45, -70.67, "America/Santiago"),
        ("Rio", -22.91, -43.17, "America/Sao_Paulo"),
        ("Honolulu", 21.31, -157.86, "Pacific/Honolulu"),
        ("Anchorage", 61.22, -149.9, "America/Anchorage"),
        ("Reykjavik", 64.15, -21.94, "Atlantic/Reykjavik"),
        ("Akureyri", 65.68, -18.09, "Atlantic/Reykjavik"),
        ("Chennai", 13.08, 80.27, "Asia/Kolkata"),
        ("Agra", 27.18, 78.01, "Asia/Kolkata"),
        ("Pokhara", 28.21, 83.99, "Asia/Kathmandu"),
        ("Mysuru", 12.30, 76.64, "Asia/Kolkata"),
        ("Zakopane", 49.30, 19.95, "Europe/Warsaw"),
        ("Lublin", 51.25, 22.57, "Europe/Warsaw"),
        ("Kosice", 48.72, 21.26, "Europe/Bratislava"),
        ("Uppsala", 59.86, 17.64, "Europe/Stockholm"),
        ("Tartu", 58.38, 26.73, "Europe/Tallinn"),
        ("Cluj", 46.77, 23.59, "Europe/Bucharest"),
        ("Ohrid", 41.12, 20.80, "Europe/Skopje"),
        ("Corfu", 39.62, 19.92, "Europe/Athens"),
        ("Bodrum", 37.03, 27.43, "Europe/Istanbul"),
        ("Kos", 36.89, 27.29, "Europe/Athens"),
        ("Cordoba ES", 37.89, -4.78, "Europe/Madrid"),
        ("Lagos PT", 37.10, -8.67, "Europe/Lisbon"),
        ("Coimbra", 40.21, -8.42, "Europe/Lisbon"),
        ("Tangier", 35.77, -5.80, "Africa/Casablanca"),
        ("Chefchaouen", 35.17, -5.27, "Africa/Casablanca"),
        ("Lanzarote", 28.96, -13.55, "Atlantic/Canary"),
        ("Madeira", 32.65, -16.91, "Atlantic/Madeira"),
        ("Hue", 16.46, 107.59, "Asia/Ho_Chi_Minh"),
        ("Ubud", -8.51, 115.26, "Asia/Makassar"),
        ("Bandung", -6.91, 107.61, "Asia/Jakarta"),
        ("SiemReap", 13.36, 103.86, "Asia/Phnom_Penh"),
        ("Tulum", 20.21, -87.46, "America/Cancun"),
        ("Oaxaca", 17.07, -96.73, "America/Mexico_City"),
        ("Banff", 51.18, -115.57, "America/Edmonton"),
        ("Saskatoon", 52.13, -106.67, "America/Regina"),
        ("Halifax", 44.65, -63.57, "America/Halifax"),
        ("Flagstaff", 35.20, -111.65, "America/Phoenix"),
        ("Moab", 38.57, -109.55, "America/Denver"),
        ("Pensacola", 30.42, -87.22, "America/Chicago"),
        ("ElPaso", 31.76, -106.49, "America/Denver"),
        ("Cusco", -13.53, -71.97, "America/Lima"),
        ("Ushuaia", -54.80, -68.30, "America/Argentina/Ushuaia"),
        ("Santiago", -33.45, -70.67, "America/Santiago"),
        ("Manaus", -3.12, -60.02, "America/Manaus"),
        ("Zanzibar", -6.17, 39.19, "Africa/Dar_es_Salaam"),
        ("Lagos NG", 6.52, 3.38, "Africa/Lagos"),
        ("Accra", 5.60, -0.19, "Africa/Accra"),
        ("Windhoek", -22.56, 17.08, "Africa/Windhoek"),
        ("Mauritius", -20.16, 57.50, "Indian/Mauritius"),
        ("Adelaide", -34.93, 138.60, "Australia/Adelaide"),
        ("Darwin", -12.46, 130.84, "Australia/Darwin"),
        ("Uluru", -25.34, 131.04, "Australia/Darwin"),
        ("Perth", -31.95, 115.86, "Australia/Perth"),
        ("Queenstown", -45.03, 168.66, "Pacific/Auckland"),
        ("Fiji", -17.76, 177.44, "Pacific/Fiji"),
        ("Tahiti", -17.54, -149.57, "Pacific/Tahiti"),
        ("Tashkent", 41.31, 69.24, "Asia/Tashkent"),
        ("Tbilisi", 41.72, 44.79, "Asia/Tbilisi"),
        ("Petra", 30.32, 35.44, "Asia/Amman"),
        ("Riyadh", 24.71, 46.68, "Asia/Riyadh"),
        ("Tehran", 35.69, 51.39, "Asia/Tehran"),
        ("Lahore", 31.52, 74.36, "Asia/Karachi"),
        ("Colombo", 6.93, 79.86, "Asia/Colombo"),
        ("Dhaka", 23.81, 90.41, "Asia/Dhaka"),
        ("Mandalay", 21.96, 96.09, "Asia/Yangon"),
        ("Vladivostok", 43.12, 131.89, "Asia/Vladivostok"),
        ("Ulaanbaatar", 47.89, 106.91, "Asia/Ulaanbaatar"),
        ("Yogyakarta", -7.80, 110.36, "Asia/Jakarta"),
    ]

    private func offset(_ identifier: String, month: Int) throws -> Int {
        let zone = try #require(TimeZone(identifier: identifier), "\(identifier)")
        let day = try #require(Calendar(identifier: .gregorian).date(
            from: DateComponents(timeZone: .gmt, year: 2025, month: month, day: 15, hour: 12)
        ))
        return zone.secondsFromGMT(for: day)
    }

    /// Winter and summer, so a town whose neighbours change their clocks and
    /// that does not itself is caught too.
    @Test
    func townsKeepTheirOwnClockInJanuaryAndInJuly() throws {
        for town in Self.towns {
            let found = CoreTimeZoneResolver.identifier(
                for: Coordinate(latitude: town.latitude, longitude: town.longitude)
            )
            for month in [1, 7] {
                #expect(
                    try offset(found, month: month) == offset(town.zone, month: month),
                    "\(town.name) in month \(month) got \(found)"
                )
            }
        }
    }

    /// Every row can be reached, and every name is one the phone knows.
    @Test
    func everyTownInTheTableIsItsOwnNearest() {
        for row in CoreTimeZoneResolver.table {
            #expect(TimeZone(identifier: row.zone) != nil, "\(row.zone)")
            #expect(!row.towns.isEmpty)
            for town in row.towns {
                #expect(CoreTimeZoneResolver.identifier(for: Coordinate(
                    latitude: town.latitude, longitude: town.longitude
                )) == row.zone, "\(row.zone) \(town)")
            }
        }
    }

    @Test
    func openSeaKeepsAShipsClockAndNothingCrashes() {
        func zone(_ latitude: Double, _ longitude: Double) -> String {
            CoreTimeZoneResolver.identifier(for: Coordinate(latitude: latitude, longitude: longitude))
        }
        #expect(zone(32, -45) == "Etc/GMT+3")
        #expect(zone(-40, 90) == "Etc/GMT-6")
        // The far side of the date line is next door.
        #expect(zone(-16.7, -179.9) == "Pacific/Fiji")
        for longitude in [-180.0, 180, .nan, .infinity, 720] {
            #expect(TimeZone(identifier: zone(0, longitude)) != nil)
        }
        #expect(TimeZone(identifier: zone(90, 0)) != nil)
    }
}
