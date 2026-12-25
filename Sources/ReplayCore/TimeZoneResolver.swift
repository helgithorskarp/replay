import Foundation

/// Which clock a photograph was taken by, from where it was taken.
///
/// A caption is a place and a date, so a wrong zone is a wrong caption. The
/// answer is the zone of the nearest town in the table below, which carries a
/// few towns for every zone and more of them along the borders where the hour
/// changes. Order means nothing: every town is nearest to itself, so no row can
/// hide another. Far out at sea there is no town, and the longitude decides.
///
/// Nothing is looked up online. A border village may get its neighbour's clock;
/// a stable local day and hour is what grouping needs, and towns people travel
/// to are right.
///
/// It lives in Core because the offline ingester has to give the *same* local
/// day to the *same* photograph the phone does.
public enum CoreTimeZoneResolver {
    private struct Town {
        let latitude: Double
        let x: Double, y: Double, z: Double
        let zone: Int

        init(latitude: Double, longitude: Double, zone: Int) {
            let phi = latitude * .pi / 180, lambda = longitude * .pi / 180
            self.latitude = latitude
            x = cos(phi) * cos(lambda)
            y = cos(phi) * sin(lambda)
            z = sin(phi)
            self.zone = zone
        }
    }

    static let table: [(zone: String, towns: [(latitude: Double, longitude: Double)])] =
        rows.split(separator: "\n").map { row in
            let words = row.split(separator: " ")
            let numbers = words.dropFirst().compactMap { Double($0) }
            return (
                String(words[0]),
                stride(from: 0, to: numbers.count - 1, by: 2).map {
                    (numbers[$0], numbers[$0 + 1])
                }
            )
        }

    private static let zones = table.map(\.zone)
    /// South to north, so a search can stop at the first town whose latitude
    /// alone is farther than the best one found.
    private static let towns: [Town] = table.enumerated().flatMap { index, row in
        row.towns.map {
            Town(latitude: $0.latitude, longitude: $0.longitude, zone: index)
        }
    }.sorted { ($0.latitude, $0.zone) < ($1.latitude, $1.zone) }

    /// About 1,100 km. Beyond that a ship keeps its own clock.
    private static let reachDegrees = 10.0

    public static func identifier(for coordinate: Coordinate) -> String {
        nearestZone(to: coordinate) ?? nautical(longitude: coordinate.longitude)
    }

    private static func nearestZone(to coordinate: Coordinate) -> String? {
        guard coordinate.latitude.isFinite, coordinate.longitude.isFinite,
              abs(coordinate.latitude) <= 90
        else { return nil }
        let here = Town(
            latitude: coordinate.latitude, longitude: coordinate.longitude, zone: -1
        )
        let towns = towns
        var low = 0, high = towns.count
        while low < high {
            let middle = (low + high) / 2
            if towns[middle].latitude < here.latitude { low = middle + 1 } else { high = middle }
        }
        var reach = reachDegrees
        var nearness = cos(reach * .pi / 180)
        var zone: Int?
        func look(at town: Town) {
            let dot = here.x * town.x + here.y * town.y + here.z * town.z
            guard dot > nearness else { return }
            nearness = dot
            zone = town.zone
            reach = acos(min(1, dot)) * 180 / .pi
        }
        var south = low - 1, north = low
        while true {
            let goSouth = south >= 0 && here.latitude - towns[south].latitude <= reach
            let goNorth = north < towns.count && towns[north].latitude - here.latitude <= reach
            guard goSouth || goNorth else { break }
            if goSouth { look(at: towns[south]); south -= 1 }
            if goNorth { look(at: towns[north]); north += 1 }
        }
        return zone.map { zones[$0] }
    }

    private static func nautical(longitude: Double) -> String {
        guard longitude.isFinite else { return "Etc/UTC" }
        // IANA's Etc/GMT sign is intentionally reversed: UTC+3 is Etc/GMT-3.
        let offset = Int((max(-180, min(180, longitude)) / 15).rounded())
        guard offset != 0 else { return "Etc/UTC" }
        return "Etc/GMT\(offset > 0 ? "-" : "+")\(abs(offset))"
    }

    /// Zone, then latitude and longitude of its towns.
    private static let rows = """
        Atlantic/Reykjavik 64.15 -21.94 65.68 -18.09 65.26 -14.39 63.42 -19.01 66.07 -23.13
        Atlantic/Faroe 62.01 -6.77
        Europe/London 51.51 -0.13 50.37 -4.14 50.12 -5.54 51.48 -3.18 53.48 -2.24 52.63 1.30 51.13 1.31 54.98 -1.61 54.60 -5.93 55.95 -3.19 57.48 -4.22 57.41 -6.20 60.15 -1.14 55.00 -7.32 54.15 -4.48 49.21 -2.13 53.31 -4.63 58.21 -6.39
        Europe/Dublin 53.35 -6.26 51.90 -8.47 53.27 -9.06 54.27 -8.47 52.06 -9.51 54.00 -6.40
        Europe/Lisbon 38.72 -9.14 41.15 -8.61 37.02 -7.94 41.55 -8.43 38.57 -7.91 41.81 -6.76 37.13 -7.65 39.82 -7.49 38.01 -7.86 40.54 -7.27 41.69 -8.83 41.30 -7.74 37.10 -8.67
        Atlantic/Madeira 32.65 -16.91 33.06 -16.34
        Atlantic/Azores 37.74 -25.67 38.53 -28.63 38.66 -27.22 39.45 -31.13
        Europe/Madrid 40.42 -3.70 37.39 -5.99 37.26 -6.95 37.25 -7.20 38.88 -6.97 39.47 -6.37 40.97 -5.66 41.50 -5.74 42.24 -8.72 42.34 -7.86 42.88 -8.54 43.36 -8.41 43.36 -5.85 43.26 -2.93 41.39 2.17 39.47 -0.38 38.35 -0.48 36.72 -4.42 36.01 -5.61 36.53 -6.29 39.57 2.65 38.91 1.43 41.65 -0.89 37.18 -3.60 36.84 -2.46 42.60 -5.57 40.60 -6.53 39.89 4.26 41.94 -7.44
        Africa/Ceuta 35.89 -5.32 35.29 -2.94
        Atlantic/Canary 28.29 -16.63 28.12 -15.43 28.96 -13.55 28.50 -13.86 28.68 -17.77 27.81 -17.92
        Europe/Gibraltar 36.14 -5.35
        Europe/Andorra 42.51 1.52
        Europe/Paris 48.86 2.35 45.76 4.84 43.30 5.37 43.60 1.44 44.84 -0.58 47.22 -1.55 48.39 -4.49 48.11 -1.68 49.44 1.10 50.63 3.06 50.95 1.86 49.63 -1.62 48.58 7.75 43.70 7.27 41.93 8.74 42.70 9.45 45.78 3.08 46.16 -1.15 47.32 5.04 45.92 6.87
        Europe/Monaco 43.74 7.42
        Europe/Brussels 50.85 4.35 51.21 3.22 50.63 5.57
        Europe/Luxembourg 49.61 6.13
        Europe/Amsterdam 52.37 4.90 53.22 6.57 50.85 5.69 51.44 3.57
        Europe/Berlin 52.52 13.40 53.55 9.99 48.14 11.58 50.94 6.96 50.11 8.68 51.05 13.74 54.32 10.12 47.99 7.85 54.09 12.14 49.45 11.08 54.91 8.31
        Europe/Zurich 47.38 8.54 46.20 6.14 46.95 7.45 46.02 7.75 46.50 9.84
        Europe/Vaduz 47.14 9.52
        Europe/Vienna 48.21 16.37 47.27 11.40 47.81 13.05 47.07 15.44 46.62 14.31
        Europe/Rome 41.90 12.50 45.46 9.19 45.44 12.32 43.77 11.26 40.85 14.27 38.12 13.36 37.50 15.09 39.22 9.12 41.12 16.87 40.15 18.49 45.07 7.69 40.92 9.50 45.65 13.77 35.50 12.60 38.11 15.65 46.50 11.35
        Europe/Malta 35.90 14.51
        Europe/Copenhagen 55.68 12.57 56.16 10.20 57.05 9.92 55.47 8.45 55.10 14.70
        Europe/Oslo 59.91 10.75 60.39 5.32 58.97 5.73 63.43 10.40 67.28 14.40 69.65 18.96 68.23 14.57 70.66 23.68 69.97 23.27 69.73 30.05 70.98 25.97 70.37 31.10 69.47 25.51 62.47 6.15
        Arctic/Longyearbyen 78.22 15.65
        Europe/Stockholm 59.33 18.07 57.71 11.97 55.60 13.00 57.64 18.30 63.83 20.26 65.58 22.15 67.86 20.23 65.84 23.90 59.27 15.21 62.39 17.31 56.66 16.36 63.18 14.64
        Europe/Helsinki 60.17 24.94 60.45 22.27 61.50 23.76 65.01 25.47 65.85 24.20 66.50 25.73 62.89 27.68 63.10 21.62 68.66 27.54 62.60 29.76 61.06 28.19 68.38 23.64 67.60 23.54
        Europe/Mariehamn 60.10 19.94
        Europe/Tallinn 59.44 24.75 58.38 26.72 58.25 22.49 59.36 28.00
        Europe/Riga 56.95 24.11 56.51 21.01 55.88 26.53
        Europe/Vilnius 54.69 25.28 54.90 23.90 55.70 21.14 54.40 24.05
        Europe/Kaliningrad 54.71 20.51 54.59 22.20
        Europe/Warsaw 52.23 21.01 50.06 19.94 54.35 18.65 51.11 17.04 53.43 14.55 53.13 23.16 50.04 22.00 49.30 19.95 51.25 22.57 52.41 16.93 54.10 22.93 52.03 23.12 49.78 22.77
        Europe/Prague 50.08 14.44 49.20 16.61 49.82 18.26
        Europe/Bratislava 48.15 17.11 48.72 21.26 49.06 20.30
        Europe/Budapest 47.50 19.04 47.53 21.62 46.25 20.15 46.07 18.23 47.96 21.72
        Europe/Ljubljana 46.05 14.51
        Europe/Zagreb 45.81 15.98 43.51 16.44 42.65 18.09 45.33 14.44 45.55 18.70
        Europe/Sarajevo 43.86 18.41 44.77 17.19
        Europe/Podgorica 42.43 19.26 42.42 18.77
        Europe/Tirane 41.33 19.82 39.87 20.01 40.62 20.78
        Europe/Skopje 42.00 21.43 41.12 20.80 41.03 21.33
        Europe/Belgrade 44.79 20.45 45.25 19.85 43.32 21.90 42.66 21.17
        Europe/Bucharest 44.43 26.10 46.77 23.59 45.75 21.23 47.16 27.59 44.18 28.63 47.05 21.92 44.32 23.80 47.66 23.57
        Europe/Chisinau 47.01 28.86 47.76 27.93
        Europe/Sofia 42.70 23.32 43.21 27.92 42.14 24.75 42.50 27.47 43.99 22.87
        Europe/Athens 37.98 23.73 40.64 22.94 36.39 25.46 35.34 25.13 35.51 24.02 39.62 19.92 36.43 28.22 39.67 20.85 37.45 25.33 39.11 26.55 38.25 21.73 40.85 25.87 37.79 20.90 36.89 27.29 37.75 26.98 38.37 26.14 40.94 24.41
        Asia/Nicosia 35.17 33.36 34.68 33.04 34.77 32.42
        Asia/Famagusta 35.34 33.32 35.13 33.93
        Europe/Istanbul 41.01 28.98 39.93 32.86 38.42 27.14 36.90 30.69 37.03 27.43 38.64 34.83 41.00 39.72 37.07 37.38 38.50 43.38 40.18 29.07 41.68 26.56 36.85 28.27 37.87 27.26 40.61 43.10 39.90 41.27 37.91 40.24 36.20 36.16 39.32 26.70 36.20 29.64
        Europe/Kyiv 50.45 30.52 49.84 24.03 46.48 30.73 49.99 36.23 48.47 35.04 48.62 22.29 48.29 25.94 50.75 25.33 51.50 31.29 47.10 37.54 50.91 34.80
        Europe/Simferopol 44.95 34.10 44.62 33.53 45.36 36.47
        Europe/Minsk 53.90 27.57 52.10 23.80 53.68 23.83 55.19 30.20 52.43 30.98
        Europe/Moscow 55.76 37.62 59.93 30.32 57.82 28.33 68.97 33.08 64.54 40.54 61.78 34.35 43.60 39.73 47.24 39.71 45.04 38.98 56.33 44.00 51.66 39.20 55.79 49.12 54.78 32.05 42.98 47.50 54.62 39.74 67.50 64.05 60.71 28.75 52.72 41.45
        Europe/Kirov 58.60 49.66
        Europe/Volgograd 48.71 44.51
        Europe/Astrakhan 46.35 48.04
        Europe/Saratov 51.53 46.03
        Europe/Ulyanovsk 54.32 48.40
        Europe/Samara 53.20 50.15 56.85 53.20
        Asia/Yekaterinburg 56.84 60.61 54.73 55.97 58.01 56.23 55.16 61.40 61.25 73.40 51.77 55.10 57.15 65.53 66.53 66.60
        Asia/Omsk 54.99 73.37
        Asia/Novosibirsk 55.03 82.92
        Asia/Barnaul 53.35 83.78 51.96 85.96
        Asia/Tomsk 56.48 84.95
        Asia/Novokuznetsk 53.76 87.12
        Asia/Krasnoyarsk 56.01 92.87 69.35 88.20 51.72 94.45
        Asia/Irkutsk 52.29 104.28 51.83 107.60 56.15 101.63
        Asia/Chita 52.03 113.50
        Asia/Yakutsk 62.03 129.73 50.27 127.53
        Asia/Vladivostok 43.12 131.89 48.48 135.08 42.82 132.88 50.55 137.01
        Asia/Sakhalin 46.96 142.73
        Asia/Magadan 59.56 150.80
        Asia/Ust-Nera 64.55 143.22
        Asia/Srednekolymsk 67.46 153.71
        Asia/Kamchatka 53.02 158.65
        Asia/Anadyr 64.73 177.51
        Asia/Tbilisi 41.72 44.79 41.64 41.64 42.66 44.64
        Asia/Yerevan 40.18 44.51 39.51 46.34
        Asia/Baku 40.41 49.87 40.68 46.36 39.21 45.41
        Asia/Jerusalem 32.08 34.78 31.77 35.21 32.79 34.99 29.56 34.95 32.79 35.53
        Asia/Gaza 31.50 34.47
        Asia/Hebron 31.53 35.10
        Asia/Amman 31.95 35.93 30.33 35.45 29.53 35.01 32.56 35.85
        Asia/Beirut 33.89 35.50 34.44 35.83
        Asia/Damascus 33.51 36.28 36.20 37.13 35.52 35.79 35.33 40.14
        Asia/Baghdad 33.32 44.37 36.19 44.01 30.51 47.78 36.34 43.13
        Asia/Kuwait 29.38 47.99
        Asia/Riyadh 16.89 42.55 24.71 46.68 21.49 39.19 26.43 50.10 26.62 37.92 18.22 42.51 28.38 36.57 17.49 47.13
        Asia/Bahrain 26.23 50.59
        Asia/Qatar 25.29 51.53
        Asia/Dubai 25.20 55.27 24.45 54.38 25.79 55.94 24.21 55.74 25.12 56.33
        Asia/Muscat 23.59 58.41 17.02 54.09 22.57 59.53 26.18 56.25 24.35 56.71
        Asia/Aden 15.37 44.19 12.79 45.02 12.46 53.82
        Asia/Tehran 35.69 51.39 32.65 51.67 29.59 52.58 36.30 59.61 38.08 46.29 27.18 56.27 26.56 54.02 29.50 60.86 36.68 48.48 31.32 48.67
        Asia/Kabul 34.56 69.21 34.35 62.20 31.61 65.71 36.71 67.11
        Asia/Tashkent 41.31 69.24 40.39 71.78
        Asia/Samarkand 39.65 66.98 39.77 64.42 41.38 60.36
        Asia/Ashgabat 37.96 58.33 40.02 52.97
        Asia/Dushanbe 38.56 68.79 37.49 71.55
        Asia/Bishkek 42.87 74.59 42.49 78.39 40.53 72.80
        Asia/Almaty 43.24 76.89 51.17 71.43 42.34 69.59 49.95 82.62 49.80 73.09 53.21 63.63
        Asia/Aqtau 43.65 51.17
        Asia/Oral 51.23 51.37
        Asia/Atyrau 47.09 51.92
        Asia/Aqtobe 50.28 57.17
        Asia/Karachi 24.86 67.01 31.52 74.36 33.69 73.05 30.18 66.98 35.92 74.31 25.12 62.33 32.49 74.53 35.30 75.63
        Asia/Kolkata 22.57 88.36 28.61 77.21 19.08 72.88 13.08 80.27 12.97 77.59 17.39 78.49 23.02 72.57 26.91 75.79 15.30 74.12 9.93 76.27 8.52 76.94 31.63 74.87 34.08 74.80 34.15 77.58 25.32 82.97 26.85 80.95 26.14 91.74 23.83 91.28 27.33 88.61 26.72 88.40 11.67 92.75 30.32 78.03 32.72 74.86 26.24 73.02 26.92 70.91 24.82 93.94 27.48 94.91 25.58 91.89 25.59 85.14 26.76 83.37 23.24 69.67 27.17 78.04 29.58 80.22
        Asia/Colombo 6.93 79.86 7.29 80.63 9.66 80.02 5.95 80.55
        Indian/Maldives 4.18 73.51 -0.69 73.10
        Asia/Kathmandu 27.72 85.32 28.21 83.99 27.81 86.71 26.45 87.27 28.05 81.62 28.70 80.60 27.58 84.50 27.51 83.45
        Asia/Thimphu 27.47 89.64 27.24 91.52
        Asia/Dhaka 23.81 90.41 22.36 91.78 24.89 91.87 24.37 88.60 21.43 92.01 22.85 89.54 25.74 89.25
        Asia/Yangon 16.87 96.20 21.96 96.09 21.17 94.86 25.38 97.40 12.44 98.62 20.15 92.90
        Asia/Bangkok 13.76 100.50 18.79 98.98 7.88 98.39 9.14 99.33 17.41 102.79 19.91 99.83 7.01 100.47 15.23 104.86 12.93 100.88 16.71 98.57 8.09 98.91 9.53 100.06
        Asia/Vientiane 17.98 102.63 19.89 102.14 15.12 105.80
        Asia/Phnom_Penh 11.56 104.92 13.36 103.86 10.61 103.53
        Asia/Ho_Chi_Minh 21.03 105.85 10.82 106.63 16.05 108.20 20.95 107.08 22.34 103.84 12.24 109.20 10.22 103.96 18.68 105.69 11.94 108.44 21.85 106.76
        Asia/Kuala_Lumpur 3.14 101.69 5.41 100.34 6.35 99.80 1.49 103.74 6.12 102.24 3.81 103.33
        Asia/Singapore 1.35 103.82
        Asia/Kuching 1.55 110.35 5.98 116.07 4.39 113.99 4.24 117.89
        Asia/Brunei 4.90 114.94
        Asia/Jakarta -6.21 106.85 -7.80 110.37 -7.26 112.75 3.60 98.67 -0.95 100.35 5.55 95.32 -2.98 104.76 -5.45 105.27 1.05 104.03 -8.22 114.37
        Asia/Pontianak -0.03 109.34 -2.21 113.92
        Asia/Makassar -5.15 119.43 -8.65 115.22 -8.58 116.10 -8.49 119.88 1.49 124.84 -1.27 116.83 -10.18 123.61 -3.32 114.59 -8.16 114.44
        Asia/Jayapura -2.53 140.72 -3.70 128.17 -0.86 131.25 -8.49 140.40
        Asia/Dili -8.56 125.57
        Asia/Manila 14.60 120.98 10.32 123.89 7.07 125.61 11.97 121.92 9.74 118.74 16.40 120.60 18.20 120.59
        Asia/Hong_Kong 22.32 114.17
        Asia/Macau 22.20 113.54
        Asia/Taipei 25.03 121.57 22.63 120.30 23.98 121.60
        Asia/Shanghai 31.23 121.47 39.90 116.41 23.13 113.26 30.57 104.07 34.34 108.94 25.04 102.72 45.80 126.53 41.80 123.43 22.54 114.06 24.48 118.09 18.25 109.51 25.27 110.29 36.07 120.38 30.59 114.31 36.06 103.83 29.65 91.17 38.91 121.60 49.22 119.75 40.84 111.75 22.01 100.80 29.12 110.48 40.12 94.66 22.82 108.32 40.13 124.38 42.89 129.51 50.25 127.45 38.49 106.23 31.15 81.25 29.27 88.88 20.02 110.35 26.65 101.0 39.09 100.45 28.20 112.98 47.35 130.30 46.67 131.15 43.65 111.98 43.83 87.62 39.47 75.99 43.92 81.32 47.84 88.14 37.11 79.92
        Asia/Ulaanbaatar 47.89 106.91 43.57 104.43 48.07 114.53 49.03 104.04
        Asia/Hovd 48.01 91.64
        Asia/Pyongyang 39.04 125.76 41.80 129.78 40.10 124.40
        Asia/Seoul 37.57 126.98 35.18 129.08 33.50 126.53 37.75 128.88 34.80 126.39
        Asia/Tokyo 35.68 139.69 34.69 135.50 43.06 141.35 33.59 130.40 26.21 127.68 24.34 124.16 34.39 132.46 38.27 140.87 32.75 129.88 45.42 141.68 43.33 145.58 31.60 130.56 36.56 136.65 27.09 142.19 34.20 129.29
        Africa/Cairo 30.04 31.24 25.69 32.64 24.09 32.90 27.26 33.81 27.92 34.33 28.51 34.51 31.20 29.92 29.20 25.52 31.35 27.24
        Africa/Tripoli 32.89 13.19 32.12 20.09 27.04 14.43
        Africa/Tunis 36.81 10.18 33.81 10.85 35.83 10.64 33.92 8.13
        Africa/Algiers 36.75 3.06 35.70 -0.63 36.37 6.61 22.79 5.53 31.62 -2.22 34.88 -1.31
        Africa/Casablanca 33.57 -7.59 31.63 -8.00 34.03 -5.00 35.76 -5.83 30.43 -9.60 31.51 -9.77 34.68 -1.91 30.92 -6.89 35.17 -5.27 31.10 -4.01 35.25 -3.93 35.17 -2.93
        Africa/El_Aaiun 27.15 -13.20 23.72 -15.94
        Africa/Nouakchott 18.08 -15.98 20.94 -17.04
        Africa/Dakar 14.72 -17.47 12.56 -16.27
        Africa/Banjul 13.45 -16.58
        Africa/Bissau 11.86 -15.60
        Africa/Conakry 9.64 -13.58
        Africa/Freetown 8.47 -13.23
        Africa/Monrovia 6.30 -10.80
        Africa/Abidjan 5.36 -4.01 9.46 -5.63
        Africa/Accra 5.60 -0.19 6.69 -1.62 9.40 -0.84
        Africa/Ouagadougou 12.37 -1.52
        Africa/Bamako 12.64 -8.00 16.77 -3.01
        Africa/Lome 6.13 1.22
        Africa/Porto-Novo 6.37 2.42 11.13 2.94
        Africa/Lagos 6.52 3.38 9.08 7.40 12.00 8.52 11.83 13.15 4.82 7.05
        Africa/Niamey 13.51 2.13 16.97 7.99
        Africa/Ndjamena 12.13 15.06 13.83 20.83
        Africa/Douala 4.05 9.77 3.85 11.50 10.60 14.32
        Africa/Malabo 3.75 8.78
        Africa/Libreville 0.42 9.47
        Africa/Sao_Tome 0.34 6.73
        Africa/Brazzaville -4.27 15.27 -4.78 11.86
        Africa/Kinshasa -4.44 15.27 0.05 18.26
        Africa/Lubumbashi -11.66 27.48 -1.67 29.23 0.52 25.20
        Africa/Bangui 4.39 18.56
        Africa/Khartoum 15.50 32.56 19.62 37.22 21.80 31.35
        Africa/Juba 4.85 31.58
        Africa/Addis_Ababa 9.03 38.74 12.03 39.05 13.50 39.48 7.05 38.48
        Africa/Asmara 15.32 38.93
        Africa/Djibouti 11.59 43.15
        Africa/Mogadishu 2.05 45.32 9.56 44.06
        Africa/Nairobi -1.29 36.82 -4.04 39.67 -0.09 34.77 -1.49 35.14 3.12 35.60
        Africa/Kampala 0.35 32.58 -0.61 30.65 2.77 32.30
        Africa/Kigali -1.94 30.06 -1.50 29.63
        Africa/Bujumbura -3.36 29.36
        Africa/Dar_es_Salaam -6.79 39.21 -3.39 36.68 -6.17 39.19 -2.52 32.90 -2.33 34.83 -8.91 33.46 -4.88 29.63 -10.27 40.18
        Africa/Lusaka -15.39 28.32 -17.85 25.86 -12.80 28.21 -13.64 32.65
        Africa/Blantyre -15.79 35.01 -13.96 33.77 -11.46 34.02
        Africa/Maputo -25.97 32.57 -19.83 34.84 -12.97 40.52 -23.86 35.38 -15.12 39.27
        Africa/Harare -17.83 31.05 -20.15 28.58 -17.93 25.83
        Africa/Gaborone -24.63 25.92 -19.98 23.42 -17.80 25.16
        Africa/Windhoek -22.56 17.08 -22.68 14.53 -17.92 19.77 -26.65 15.16 -19.18 15.92 -28.00 18.76
        Africa/Luanda -8.84 13.23 -14.92 13.49 -12.58 13.41
        Africa/Johannesburg -26.20 28.05 -33.92 18.42 -29.86 31.02 -33.96 25.60 -24.99 31.55 -28.45 21.26 -29.12 26.21 -23.90 29.45 -28.76 24.76
        Africa/Maseru -29.31 27.48
        Africa/Mbabane -26.31 31.14
        Indian/Antananarivo -18.88 47.51 -13.40 48.27 -23.35 43.67
        Indian/Mauritius -20.16 57.50
        Indian/Reunion -20.88 55.45
        Indian/Mahe -4.62 55.45 -9.42 46.35
        Indian/Comoro -11.70 43.26
        Indian/Mayotte -12.78 45.23
        Indian/Chagos -7.31 72.41
        Indian/Cocos -12.19 96.83
        Indian/Christmas -10.42 105.68
        Atlantic/Cape_Verde 14.93 -23.51 16.76 -22.98
        Atlantic/St_Helena -15.93 -5.72 -7.93 -14.41
        Atlantic/Bermuda 32.29 -64.78
        Atlantic/Stanley -51.70 -57.85
        Atlantic/South_Georgia -54.28 -36.51
        America/New_York 40.71 -74.01 42.36 -71.06 38.91 -77.04 33.75 -84.39 25.76 -80.19 28.54 -81.38 24.56 -81.78 30.33 -81.66 30.44 -84.28 32.08 -81.09 35.23 -80.84 35.96 -83.92 39.10 -84.51 39.96 -83.00 41.50 -81.69 44.48 -73.21 43.66 -70.26 44.80 -68.78 46.68 -68.02 40.44 -79.99 42.89 -78.88 35.05 -85.31 38.35 -81.63 32.46 -84.99 38.04 -84.50 29.73 -84.98 27.95 -82.46 36.85 -75.98 44.93 -74.89 31.58 -84.16 36.62 -83.72
        America/Detroit 42.33 -83.05 42.96 -85.67 44.76 -85.62 46.50 -84.35 46.55 -87.40 45.78 -84.73 47.12 -88.57 42.10 -86.45
        America/Kentucky/Louisville 38.25 -85.76 37.69 -85.86
        America/Indiana/Indianapolis 39.77 -86.16 41.68 -86.25 41.08 -85.14 39.47 -87.41 39.17 -86.53 40.42 -86.89
        America/Kentucky/Monticello 36.83 -84.85
        America/Indiana/Vincennes 38.68 -87.53
        America/Indiana/Petersburg 38.49 -87.28
        America/Indiana/Knox 41.30 -86.62
        America/Chicago 41.88 -87.63 44.98 -93.27 38.63 -90.20 29.95 -90.07 30.27 -97.74 29.76 -95.37 32.78 -96.80 36.16 -86.78 35.15 -90.05 39.10 -94.58 41.26 -95.93 46.79 -92.10 43.04 -87.91 30.41 -87.22 30.39 -86.50 33.52 -86.80 30.69 -88.04 32.37 -86.30 34.73 -86.59 35.47 -97.52 37.69 -97.34 46.88 -96.79 48.23 -101.30 46.81 -100.78 44.37 -100.35 43.54 -96.73 27.80 -97.40 25.90 -97.50 27.51 -99.51 29.36 -100.90 31.76 -102.36 33.58 -101.86 35.19 -101.83 41.12 -100.77 38.88 -99.33 30.16 -85.66 30.77 -85.23 41.48 -87.33 37.97 -87.57 36.99 -86.44 44.52 -88.02 48.60 -93.41 47.47 -90.34 36.97 -100.50 29.33 -103.62 30.36 -103.66 37.75 -100.02 40.20 -100.63 31.42 -103.50 48.15 -103.62 45.55 -87.90 36.24 -85.40
        America/North_Dakota/Center 47.12 -101.30
        America/Denver 39.74 -104.99 35.08 -106.65 40.76 -111.89 35.69 -105.94 31.76 -106.49 41.14 -104.82 45.78 -108.50 44.08 -103.23 46.87 -113.99 45.68 -111.04 43.48 -110.76 48.20 -114.32 38.57 -109.55 37.10 -113.58 37.28 -107.88 39.06 -108.55 32.32 -106.77 36.91 -111.46 37.19 -112.0 36.73 -110.25 41.87 -103.66 46.88 -102.79 38.47 -101.77 48.55 -109.68 42.87 -106.31 43.49 -112.04 37.01 -109.86 44.66 -111.10 32.40 -104.23 33.39 -104.52 34.40 -103.20 36.17 -109.06 38.25 -112.65 40.55 -101.90 47.11 -104.71
        America/Boise 43.62 -116.20 42.56 -114.46 43.69 -114.36 43.98 -117.24 44.91 -116.10
        America/Phoenix 33.45 -112.07 32.22 -110.97 35.20 -111.65 34.87 -111.76 36.05 -112.14 32.69 -114.63 35.19 -114.05 31.34 -110.94 36.95 -112.53 34.17 -110.0 34.48 -114.32 36.86 -111.60 31.45 -109.93
        America/Los_Angeles 34.05 -118.24 37.77 -122.42 32.72 -117.16 36.17 -115.14 39.53 -119.81 45.52 -122.68 47.61 -122.33 47.66 -117.43 38.58 -121.49 39.10 -120.03 36.60 -121.89 40.80 -124.16 42.33 -122.88 44.06 -121.31 33.83 -116.55 40.83 -115.76 38.98 -119.0 46.42 -117.02 47.68 -116.78 34.85 -114.61 32.79 -115.56 45.67 -118.79 48.75 -122.48 46.19 -123.83 36.46 -116.87 41.73 -122.64 38.07 -117.23 48.54 -117.91 48.70 -116.32 35.17 -114.57 39.25 -114.89 36.81 -114.07 33.61 -114.60 44.78 -117.83
        America/Anchorage 61.22 -149.90 64.84 -147.72 57.79 -152.41 63.07 -145.45 60.55 -145.75 64.50 -165.40 71.29 -156.79 59.64 -151.55
        America/Juneau 58.30 -134.42 59.46 -135.31 57.05 -135.33 55.34 -131.65
        America/Adak 51.88 -176.66
        Pacific/Honolulu 21.31 -157.86 20.80 -156.33 19.72 -155.08 22.08 -159.32
        Pacific/Midway 28.21 -177.38
        America/Toronto 43.65 -79.38 45.42 -75.70 45.50 -73.57 46.81 -71.21 42.31 -83.04 46.49 -81.01 48.38 -89.25 48.45 -68.52 48.83 -64.48 58.10 -68.42 53.79 -77.62 46.52 -84.33 50.22 -66.38 49.42 -82.43 47.99 -66.70 47.84 -69.53 55.28 -77.75
        America/Iqaluit 63.75 -68.52 72.70 -77.96
        America/Halifax 44.65 -63.57 45.96 -66.64 46.24 -63.13 46.14 -60.19 45.27 -66.06 47.36 -68.33 46.09 -64.78
        America/Goose_Bay 53.30 -60.33
        America/Blanc-Sablon 51.42 -57.13
        America/St_Johns 47.56 -52.71 49.95 -57.0 48.95 -54.61 47.57 -59.14 51.36 -55.60
        America/Miquelon 46.78 -56.18
        America/Atikokan 48.75 -91.62
        America/Winnipeg 49.90 -97.14 58.77 -94.16 49.77 -94.49 49.85 -99.95 48.61 -93.40
        America/Regina 50.45 -104.62 52.13 -106.67 53.20 -105.75 50.29 -107.80 49.15 -102.99 55.10 -105.28
        America/Rankin_Inlet 62.81 -92.09
        America/Edmonton 53.55 -113.49 51.05 -114.07 51.18 -115.57 52.87 -118.08 49.70 -112.84 56.73 -111.38 55.17 -118.80 50.04 -110.68 49.51 -115.77 53.28 -110.01 51.30 -116.97 51.42 -116.18 49.50 -115.07 62.45 -114.37
        America/Creston 49.10 -116.51
        America/Vancouver 49.28 -123.12 48.43 -123.37 49.89 -119.50 50.12 -122.95 53.92 -122.75 54.32 -130.32 49.15 -125.91 51.00 -118.20 50.67 -120.33 49.49 -117.29 50.70 -127.49 52.83 -119.26 53.25 -132.09
        America/Fort_Nelson 58.81 -122.70
        America/Dawson_Creek 55.76 -120.24 56.25 -120.85
        America/Whitehorse 60.72 -135.06 64.06 -139.43
        America/Inuvik 68.36 -133.72
        America/Cambridge_Bay 69.12 -105.05
        America/Resolute 74.70 -94.83
        America/Mexico_City 19.43 -99.13 20.67 -103.35 25.69 -100.32 20.97 -89.62 17.07 -96.73 16.75 -92.64 20.65 -105.22 16.85 -99.82 19.17 -96.13 21.02 -101.26 15.86 -97.07 17.99 -92.93 22.15 -100.98 14.90 -92.26 24.03 -104.67 19.85 -90.53 17.51 -91.98 28.63 -106.08 20.69 -88.20 15.85 -91.98
        America/Cancun 21.16 -86.85 20.21 -87.46 20.63 -87.08 18.50 -88.30 20.51 -86.95
        America/Mazatlan 23.25 -106.41 22.89 -109.91 24.14 -110.31 24.81 -107.39 27.80 -114.0 21.50 -104.89 26.01 -111.35
        America/Hermosillo 29.07 -110.96 27.92 -110.90 31.31 -113.54 31.29 -110.93 32.45 -114.77
        America/Tijuana 32.51 -117.04 31.87 -116.60 32.62 -115.45 31.02 -114.84 30.50 -115.94 28.66 -114.05
        America/Ciudad_Juarez 31.69 -106.42
        America/Matamoros 25.87 -97.50 26.05 -98.29 27.48 -99.52 28.70 -100.52
        America/Belize 17.50 -88.19 17.16 -89.07 17.92 -87.96
        America/Guatemala 14.63 -90.51 14.56 -90.73 16.93 -89.89 15.72 -88.59 14.83 -91.52
        America/El_Salvador 13.69 -89.22 13.48 -88.18
        America/Tegucigalpa 14.07 -87.19 15.50 -88.03 16.32 -86.54
        America/Managua 12.11 -86.24 11.97 -86.09 12.17 -83.04 11.25 -85.87
        America/Costa_Rica 9.93 -84.08 10.30 -85.84 9.99 -83.03 8.65 -83.17 10.63 -85.44
        America/Panama 8.98 -79.52 9.34 -82.24 8.43 -82.43
        America/Havana 23.11 -82.37 20.02 -75.82 23.16 -81.25
        America/Nassau 25.04 -77.35 26.53 -78.70 23.50 -75.77
        America/Jamaica 17.97 -76.79 18.47 -77.92
        America/Cayman 19.29 -81.38
        America/Port-au-Prince 18.59 -72.31 19.76 -72.20
        America/Santo_Domingo 18.49 -69.93 18.58 -68.41 19.79 -70.69 18.21 -71.10
        America/Grand_Turk 21.77 -72.27 21.46 -71.14
        America/Puerto_Rico 18.47 -66.11 18.20 -67.14
        America/St_Thomas 18.34 -64.93
        America/Tortola 18.42 -64.62
        America/Anguilla 18.22 -63.06
        America/Lower_Princes 18.03 -63.05
        America/St_Kitts 17.30 -62.72
        America/Antigua 17.12 -61.85
        America/Guadeloupe 16.24 -61.53
        America/Dominica 15.30 -61.39
        America/Martinique 14.60 -61.07
        America/St_Lucia 14.01 -60.99
        America/St_Vincent 13.16 -61.22
        America/Barbados 13.10 -59.62
        America/Grenada 12.05 -61.75
        America/Port_of_Spain 10.66 -61.51 11.18 -60.74
        America/Curacao 12.11 -68.93
        America/Aruba 12.52 -70.03
        America/Kralendijk 12.15 -68.27
        America/Caracas 10.48 -66.90 10.65 -71.61 8.59 -71.14 8.12 -63.55 10.96 -63.85 4.60 -61.11
        America/Bogota 4.71 -74.07 6.24 -75.58 10.39 -75.51 3.45 -76.53 7.89 -72.50 11.24 -74.20 12.58 -81.70 -4.21 -69.94 1.21 -77.28 3.86 -67.92
        America/Guayaquil -2.19 -79.89 -0.18 -78.47 -2.90 -79.00 -0.99 -77.81
        Pacific/Galapagos -0.74 -90.31 -0.90 -89.61
        America/Lima -12.05 -77.04 -13.53 -71.97 -16.41 -71.54 -3.75 -73.25 -8.11 -79.03 -18.01 -70.25 -5.19 -80.63 -15.84 -70.02 -12.59 -69.19 -9.53 -77.53
        America/La_Paz -16.50 -68.15 -17.78 -63.18 -20.46 -66.83 -16.16 -69.09 -11.03 -68.77 -21.44 -65.72 -21.53 -64.73
        America/Asuncion -25.26 -57.58 -25.51 -54.61 -27.33 -55.87 -22.55 -55.73
        America/Montevideo -34.90 -56.16 -34.96 -54.95 -30.90 -55.55 -32.32 -58.08 -34.46 -57.84
        America/Argentina/Buenos_Aires -34.60 -58.38 -38.00 -57.56 -38.72 -62.27 -32.94 -60.65 -27.37 -55.90 -25.60 -54.57 -31.42 -64.18 -34.92 -57.95
        America/Argentina/Mendoza -32.89 -68.85 -34.62 -68.33
        America/Argentina/Salta -24.79 -65.41 -24.19 -65.30 -22.10 -65.60 -26.83 -65.22 -23.00 -65.37 -38.95 -68.06 -41.13 -71.31 -40.16 -71.35
        America/Argentina/Catamarca -28.47 -65.78 -43.30 -65.10 -42.91 -71.32
        America/Argentina/Rio_Gallegos -51.62 -69.22 -50.34 -72.26 -49.33 -72.89 -46.55 -70.93
        America/Argentina/Ushuaia -54.80 -68.30 -53.79 -67.70
        America/Santiago -33.45 -70.67 -33.05 -71.62 -36.83 -73.05 -39.81 -73.25 -41.47 -72.94 -42.48 -73.76 -23.65 -70.40 -22.91 -68.20 -18.48 -70.31 -29.90 -71.25 -41.32 -72.99 -20.21 -70.15
        America/Punta_Arenas -53.16 -70.91 -51.73 -72.51 -54.93 -67.62 -51.0 -73.10
        America/Coyhaique -45.57 -72.07
        Pacific/Easter -27.15 -109.43
        America/Sao_Paulo -23.55 -46.63 -22.91 -43.17 -15.79 -47.88 -19.92 -43.94 -30.03 -51.23 -25.43 -49.27 -27.60 -48.55 -25.52 -54.55 -16.69 -49.25 -20.32 -40.34 -30.88 -55.53
        America/Bahia -12.97 -38.50 -16.44 -39.06
        America/Recife -8.05 -34.88
        America/Maceio -9.65 -35.74 -10.91 -37.07
        America/Fortaleza -3.73 -38.53 -2.53 -44.30 -5.79 -35.21 -5.09 -42.80 -2.80 -40.51
        America/Belem -1.46 -48.50 0.03 -51.07
        America/Araguaina -10.18 -48.33
        America/Santarem -2.44 -54.71
        America/Campo_Grande -20.47 -54.62 -19.01 -57.65 -21.13 -56.48
        America/Cuiaba -15.60 -56.10
        America/Manaus -3.12 -60.02 -3.35 -64.71
        America/Boa_Vista 2.82 -60.67
        America/Porto_Velho -8.76 -63.90
        America/Rio_Branco -9.97 -67.81 -7.63 -72.67 -4.24 -69.94
        America/Noronha -3.85 -32.43
        America/Guyana 6.80 -58.16
        America/Paramaribo 5.85 -55.20
        America/Cayenne 4.92 -52.31
        America/Nuuk 64.18 -51.72 69.22 -51.10 66.94 -53.67 60.72 -46.04 65.61 -37.64
        America/Scoresbysund 70.49 -21.97
        America/Danmarkshavn 76.77 -18.67
        America/Thule 76.53 -68.70 77.47 -69.23
        Australia/Sydney -33.87 151.21 -35.28 149.13 -32.93 151.78 -28.64 153.61 -36.45 148.26 -30.30 153.11 -36.08 146.92 -31.43 152.91 -34.29 146.05 -30.09 145.94
        Australia/Broken_Hill -31.96 141.47
        Australia/Melbourne -37.81 144.96 -38.38 142.48 -36.76 144.28 -34.19 142.16 -37.83 147.63 -38.34 141.60
        Australia/Hobart -42.88 147.33 -41.44 147.14 -39.93 143.86
        Australia/Brisbane -27.47 153.03 -28.02 153.40 -16.92 145.78 -19.26 146.82 -23.38 150.51 -20.73 139.49 -28.17 153.53 -26.57 148.79 -28.55 150.31 -10.58 142.22 -25.90 139.35 -28.22 152.03
        Australia/Lindeman -20.35 148.95
        Australia/Lord_Howe -31.55 159.08
        Australia/Adelaide -34.93 138.60 -37.83 140.78 -34.72 135.86 -29.01 134.75 -35.88 137.20 -32.13 133.67 -34.18 140.75
        Australia/Darwin -12.46 130.84 -23.70 133.88 -14.46 132.26 -25.24 130.98 -12.18 136.78 -19.65 134.19
        Australia/Perth -31.95 115.86 -17.96 122.24 -33.86 121.89 -21.93 114.13 -30.75 121.47 -35.02 117.88 -15.77 128.74 -20.73 116.85 -25.03 128.30
        Australia/Eucla -31.68 128.88
        Pacific/Auckland -36.85 174.76 -41.29 174.78 -43.53 172.64 -45.03 168.66 -45.87 170.50 -46.41 168.35 -39.06 174.08 -38.66 178.02 -35.28 174.09 -44.67 167.93
        Pacific/Chatham -43.95 -176.56
        Pacific/Norfolk -29.05 167.96
        Pacific/Noumea -22.28 166.46
        Pacific/Efate -17.73 168.32
        Pacific/Fiji -18.14 178.44 -17.80 177.42 -16.59 179.90
        Pacific/Tongatapu -21.14 -175.20 -18.65 -173.98
        Pacific/Apia -13.83 -171.76
        Pacific/Pago_Pago -14.28 -170.70
        Pacific/Rarotonga -21.21 -159.78 -18.86 -159.79
        Pacific/Niue -19.05 -169.92
        Pacific/Tahiti -17.54 -149.57 -16.50 -151.74
        Pacific/Marquesas -8.91 -140.10
        Pacific/Gambier -23.12 -134.97
        Pacific/Pitcairn -25.07 -130.10
        Pacific/Kiritimati 1.98 -157.47
        Pacific/Tarawa 1.45 172.97
        Pacific/Funafuti -8.52 179.20
        Pacific/Nauru -0.55 166.92
        Pacific/Majuro 7.09 171.38
        Pacific/Pohnpei 6.96 158.21
        Pacific/Chuuk 7.45 151.84 9.51 138.13
        Pacific/Palau 7.34 134.48
        Pacific/Guam 13.44 144.79
        Pacific/Saipan 15.18 145.75
        Pacific/Guadalcanal -9.43 159.95
        Pacific/Port_Moresby -9.44 147.18 -4.20 152.17 -5.87 144.23
        Pacific/Bougainville -6.23 155.57
        Pacific/Wake 19.28 166.65
        Pacific/Fakaofo -9.38 -171.24
        Pacific/Wallis -13.28 -176.18
        Antarctica/Palmer -64.77 -64.05 -62.20 -58.96
        Antarctica/Troll -72.00 2.53
        Antarctica/Syowa -69.00 39.58
        Antarctica/Mawson -67.60 62.88
        Antarctica/Davis -68.58 77.97
        Antarctica/Casey -66.28 110.53
        Antarctica/McMurdo -77.85 166.67
        """
}
