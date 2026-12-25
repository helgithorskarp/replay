import Foundation
import Testing

/// `DeviceFeedDefaults.homeTimeZone` names one zone so that the harness gives
/// the same answer on any machine. On a phone it would date somebody else's
/// photographs by a clock they do not live by, so the app must pass the
/// phone's own zone and never reach this one, directly or through the two
/// harness files that read it.
@Suite("The harness's home zone stays out of the app")
struct HomeTimeZoneScanTests {
    /// The files of the core that may name the zone: the declaration, and the
    /// two entry points only the harness calls.
    static let readers: Set<String> = [
        "DeviceFeedDefaults.swift", "ShippedInputs.swift", "EvaluationHarness.swift",
    ]
    /// Those entry points, lowercased as `RetiredSeedScanTests.code` returns text.
    static let doors = ["hometimezone", "shippedinputs", "evaluationharness("]

    @Test("no line of the app, and no other file of the core, can reach it")
    func theAppNeverReachesIt() throws {
        var appFiles = 0
        var coreReaders: Set<String> = []
        var phoneZones = 0
        for url in RetiredSeedScanTests.swiftFiles() {
            let path = url.path
            let inApp = path.contains("/ReplayApp/")
            guard inApp || path.contains("/Sources/ReplayCore/"),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let code = RetiredSeedScanTests.code(of: text)
            if inApp {
                appFiles += 1
                phoneZones += code.components(separatedBy: "devicetimezone: .current").count - 1
                for door in Self.doors {
                    #expect(!code.contains(door), "\(url.lastPathComponent) reaches \(door)")
                }
            } else if code.contains("hometimezone") {
                coreReaders.insert(url.lastPathComponent)
            }
        }
        #expect(appFiles > 50, "the scan has stopped seeing the app")
        #expect(phoneZones > 0, "the app no longer passes the phone's own zone")
        #expect(coreReaders == Self.readers)
    }
}
