import Foundation

/// A deliberately coarse, bundled coordinate resolver. It covers common
/// populated regions with IANA zones and falls back to a deterministic solar
/// longitude offset over oceans/unlisted regions. It never geocodes or opens a
/// network service. Political border precision is not required for clustering;
/// a stable local capture day/hour is.
///
/// It lives in Core rather than in the App adapters because the offline
/// ingester has to assign the *same* local day to the *same* photograph the
/// phone does. A second copy of this table would let macOS runs and device
/// runs disagree about which day a late-evening photo belongs to, and every
/// coverage number in the loop is computed per day.
public enum CoreTimeZoneResolver {
    private struct Region {
        let latitude: ClosedRange<Double>
        let longitude: ClosedRange<Double>
        let identifier: String

        func contains(_ coordinate: Coordinate) -> Bool {
            latitude.contains(coordinate.latitude) && longitude.contains(coordinate.longitude)
        }
    }

    // Specific/small regions precede broad longitude bands.
    private static let regions: [Region] = [
        Region(latitude: 63...68, longitude: -25 ... -12, identifier: "Atlantic/Reykjavik"),
        Region(latitude: 49...61, longitude: -11...2, identifier: "Europe/London"),
        Region(latitude: 36...43, longitude: -10 ... -6, identifier: "Europe/Lisbon"),
        Region(latitude: 35...60, longitude: -5...17, identifier: "Europe/Paris"),
        Region(latitude: 35...61, longitude: 17...31, identifier: "Europe/Helsinki"),
        Region(latitude: 24...50, longitude: -126 ... -114, identifier: "America/Los_Angeles"),
        Region(latitude: 24...50, longitude: -114 ... -101, identifier: "America/Denver"),
        Region(latitude: 24...50, longitude: -101 ... -86, identifier: "America/Chicago"),
        Region(latitude: 24...50, longitude: -86 ... -66, identifier: "America/New_York"),
        Region(latitude: 50...72, longitude: -170 ... -130, identifier: "America/Anchorage"),
        Region(latitude: 18...23, longitude: -161 ... -154, identifier: "Pacific/Honolulu"),
        Region(latitude: 30...46, longitude: 128...146, identifier: "Asia/Tokyo"),
        Region(latitude: 33...39, longitude: 124...132, identifier: "Asia/Seoul"),
        Region(latitude: 18...54, longitude: 73...135, identifier: "Asia/Shanghai"),
        Region(latitude: 6...36, longitude: 67...91, identifier: "Asia/Kolkata"),
        Region(latitude: 26...31, longitude: 80...89, identifier: "Asia/Kathmandu"),
        Region(latitude: -11...7, longitude: 95...120, identifier: "Asia/Singapore"),
        Region(latitude: -39 ... -10, longitude: 112...129, identifier: "Australia/Perth"),
        Region(latitude: -39 ... -10, longitude: 129...141, identifier: "Australia/Adelaide"),
        Region(latitude: -39 ... -10, longitude: 141...154, identifier: "Australia/Sydney"),
        Region(latitude: -48 ... -33, longitude: 165...180, identifier: "Pacific/Auckland"),
        Region(latitude: -35...6, longitude: -75 ... -34, identifier: "America/Sao_Paulo"),
        Region(latitude: -56 ... -20, longitude: -76 ... -66, identifier: "America/Santiago"),
        Region(latitude: -35 ... -21, longitude: 15...34, identifier: "Africa/Johannesburg")
    ]

    public static func identifier(for coordinate: Coordinate) -> String {
        if let region = regions.first(where: { $0.contains(coordinate) }),
           TimeZone(identifier: region.identifier) != nil {
            return region.identifier
        }

        // IANA's Etc/GMT sign is intentionally reversed: UTC+3 is Etc/GMT-3.
        let offset = min(14, max(-12, Int((coordinate.longitude / 15).rounded())))
        guard offset != 0 else { return "Etc/UTC" }
        let sign = offset > 0 ? "-" : "+"
        let candidate = "Etc/GMT\(sign)\(abs(offset))"
        return TimeZone(identifier: candidate) == nil ? "Etc/UTC" : candidate
    }

    #if DEBUG
    public static func assertFallbackContract() {
        assert(identifier(for: Coordinate(latitude: 64.15, longitude: -21.94)) == "Atlantic/Reykjavik")
        assert(identifier(for: Coordinate(latitude: 0, longitude: 44)) == "Etc/GMT-3")
        assert(identifier(for: Coordinate(latitude: 0, longitude: -151)) == "Etc/GMT+10")
        assert(TimeZone(identifier: identifier(for: Coordinate(latitude: -5, longitude: 179))) != nil)
    }
    #endif
}
