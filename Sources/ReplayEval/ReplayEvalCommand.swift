import Foundation
import ReplayCore

@main
enum ReplayEvalCommand {
    static func main() {
        do {
            let status = try run()
            if status != 0 {
                exit(Int32(status))
            }
        } catch {
            writeError("replay-eval: \(error.localizedDescription)\n")
            writeError("Run 'swift run replay-eval --help' for usage.\n")
            exit(2)
        }
    }

    private static func run() throws -> Int {
        let options = try CommandOptions.parse(CommandLine.arguments.dropFirst())
        if options.showHelp {
            print(CommandOptions.usage)
            return 0
        }

        let manifestURL = try ManifestLocator.locate(explicitPath: options.manifestPath)
        let manifestData = try Data(contentsOf: manifestURL)
        let tracks = try EvaluationDataLoader.decodeMusicManifest(manifestData)

        // THE GATE RUNS THE SHIPPED PIPELINE OR IT IS NOT A GATE.
        //
        // The probe and the gazetteer are files the app carries in its bundle,
        // and this binary used to load neither — so the number it printed for
        // the reference roll (must 301/360, junk 150) was a measurement of a
        // pipeline nobody ships, ten points and six times the junk away from
        // what the phone does with the same library. `ShippedInputs` owns the
        // default-is-the-bundle / environment-is-the-override contract that
        // `replay-diag` already followed, and every banner it returns is
        // printed, loudly, including the failures: a plausible-looking wrong
        // number is the thing being prevented.
        let environment = ProcessInfo.processInfo.environment
        var configuration = TuningConfiguration.default
        let probe = ShippedInputs.junkProbe(environment: environment)
        configuration.junkProbe = probe.value
        let interest = ShippedInputs.interestHead(environment: environment)
        configuration.worthinessProbe = interest.value
        let gazetteer = ShippedInputs.placeNames(environment: environment)
        // A pulled device container is not necessarily a finished pass. Same
        // switch name `replay-diag` uses, so there is one vocabulary.
        let visionIncomplete = options.visionIncomplete
            || environment["REPLAY_VISION_INCOMPLETE"] == "1"
        let calibrationSampleSize = environment["REPLAY_CAL_SAMPLE"].flatMap(Int.init)
            ?? DeviceFeedDefaults.calibrationSampleSize
        let harness = try EvaluationHarness(
            tracks: tracks,
            configuration: configuration,
            deviceTimeZone: ShippedInputs.deviceTimeZone(environment: environment),
            placeNames: gazetteer.value,
            ownerNames: ShippedInputs.ownerNames(environment: environment),
            visionScoringComplete: !visionIncomplete,
            calibrationSampleSize: calibrationSampleSize,
            referenceDate: environment["REPLAY_REF_DATE"]
                .flatMap(Double.init)
                .map(Date.init(timeIntervalSince1970:))
        )
        let stressCount = options.stressAssetCount
            ?? (options.quick
                ? EvaluationHarness.quickStressAssetCount
                : SyntheticLibraryGenerator.defaultStressAssetCount)

        print("Replay deterministic evaluation")
        print("Music manifest: \(manifestURL.path) (\(tracks.count) licensed tracks)")
        print(probe.banner)
        print(gazetteer.banner)
        print(
            calibrationSampleSize > 0
                ? "calibration pinned: sample \(calibrationSampleSize) "
                    + "seed \(DeviceFeedDefaults.calibrationSampleSeed)"
                : "calibration NOT pinned (REPLAY_CAL_SAMPLE=0)"
        )
        print(
            "feed seed \(DeviceFeedDefaults.feedSeed), zone "
                + "\(harness.deviceTimeZone.identifier), "
                + "visionScoringComplete \(harness.visionScoringComplete)"
        )
        if visionIncomplete {
            print("MID-PASS: visionScoringComplete=false — scoring gates run as they do on device")
        }
        print(
            options.quick
                ? "Mode: quick (stress scenario \(stressCount) assets)"
                : "Mode: production (stress scenario \(stressCount) assets)"
        )

        let scenarios = options.scenario.map { [$0] } ?? SyntheticScenario.allCases
        var reports: [EvaluationReport] = []
        reports.reserveCapacity(scenarios.count + (options.snapshotPath == nil ? 0 : 1))
        for scenario in scenarios {
            let report = try harness.evaluate(
                scenario,
                seed: options.seed,
                stressAssetCount: stressCount
            )
            reports.append(report)
            printReport(report)
        }
        if let snapshotPath = options.snapshotPath {
            let snapshotURL = URL(
                fileURLWithPath: (snapshotPath as NSString).expandingTildeInPath
            ).standardizedFileURL
            let data = try Data(contentsOf: snapshotURL)
            let snapshot = try EvaluationDataLoader.decodeSnapshot(data)
            // The embedding space the device runs in. Same two filenames
            // `replay-diag` looks for, resolved by the same code.
            let sidecar = ShippedInputs.embeddingSidecar(besides: snapshotURL)
            print(sidecar.banner)
            let plates = ShippedInputs.plateSidecar(besides: snapshotURL)
            print(plates.banner)
            let report = try harness.evaluate(
                snapshot: snapshot,
                name: "snapshot: \(snapshotURL.lastPathComponent)",
                fullEmbeddings: sidecar.value ?? [:],
                plates: plates.value ?? [:]
            )
            reports.append(report)
            printReport(report)
        }

        let suite = EvaluationSuiteReport(reports: reports)
        printAggregate(suite)
        return suite.passed ? 0 : 1
    }

    private static func printReport(_ report: EvaluationReport) {
        let verdict = report.passed ? "PASS" : "FAIL"
        print("\n=== [\(verdict)] \(report.name) ===")
        printCounts(report.counts)
        printMetrics(report.metrics)

        if !report.metrics.openingFive.isEmpty {
            print("  opening five:")
            for item in report.metrics.openingFive {
                print(
                    "    \(item.position + 1). \(item.month)  "
                        + "\(item.lens.rawValue)/\(item.archetype.rawValue)  "
                        + "\(item.assetCount) assets"
                )
            }
        }

        print("  checks:")
        for check in report.checks {
            let label: String
            switch check.status {
            case .passed:
                label = "PASS"
            case .failed:
                label = "FAIL"
            case .notApplicable:
                label = "N/A "
            }
            print(
                "    [\(label)] \(check.name): \(check.actual) "
                    + "(target: \(check.expectation))"
            )
            if check.status == .failed {
                if check.explanations.isEmpty {
                    print("      ranking explanation: no attributable candidate")
                } else {
                    for explanation in check.explanations {
                        print("      - \(explanation)")
                    }
                }
            }
        }

        print("  stage timings:")
        for stage in report.stageTimings.keys.sorted() {
            let milliseconds = (report.stageTimings[stage] ?? 0) * 1_000
            print("    \(stage): \(fixed(milliseconds, digits: 2)) ms")
        }
    }

    private static func printCounts(_ counts: EvaluationCounts) {
        print(
            "  counts: assets \(counts.inputAssets), "
                + "unavailable \(counts.unavailableAssets), "
                + "signals \(counts.suppliedSignals), "
                + "metadata-included \(counts.metadataIncludedAssets), "
                + "sessions \(counts.sessions)"
        )
        print(
            "          lens clusters \(counts.lensClusters), "
                + "cohesive clusters \(counts.cohesiveClusters), "
                + "promise requests \(counts.promiseRequests), "
                + "vision assets \(counts.requestedVisionAssets)"
        )
        print(
            "          candidates \(counts.postCandidates), "
                + "prepared \(counts.preparedPosts), feed \(counts.feedPosts)"
        )
        if !counts.archetypeCounts.isEmpty {
            let values = counts.archetypeCounts.keys.sorted().map {
                "\($0)=\(counts.archetypeCounts[$0] ?? 0)"
            }.joined(separator: ", ")
            print("          archetypes {\(values)}")
        }
        if !counts.decisionCounts.isEmpty {
            let values = counts.decisionCounts.keys.sorted().map {
                "\($0)=\(counts.decisionCounts[$0] ?? 0)"
            }.joined(separator: ", ")
            print("          decisions {\(values)}")
        }
    }

    private static func printMetrics(_ metrics: EvaluationMetrics) {
        print(
            "  junk leakage: \(rate(metrics.junkLeakage)); "
                + "first-40 gold coverage: \(rate(metrics.first40GoldCoverage))"
        )
        print(
            "  cooldown duplicate rate: \(rate(metrics.cooldownDuplicateRate)); "
                + "cohesion leakage: \(rate(metrics.cohesionLeakage)); "
                + "split accuracy: \(rate(metrics.splitAccuracy))"
        )
        print(
            "  diversity: lens \(fixed(metrics.lensDiversity, digits: 3)), "
                + "month \(fixed(metrics.monthDiversity, digits: 3)); "
                + "opening-five \(metrics.openingLensCount) lenses / "
                + "\(metrics.openingMonthCount) months"
        )
        print(
            "  cohesion-demotion violations: "
                + "\(metrics.cohesionDemotionViolations); "
                + "contaminated split posts: "
                + "\(metrics.splitCrossContaminatedPosts); "
                + "refresh novelty: "
                + "\(metrics.refreshTrials.filter(\.passed).count)/"
                + "\(metrics.refreshTrials.count)"
        )
    }

    private static func printAggregate(_ suite: EvaluationSuiteReport) {
        print("\n=== AGGREGATE \(suite.passed ? "PASS" : "FAIL") ===")
        print(
            "Scenarios: \(suite.reports.count), failures: \(suite.failureCount), "
                + "assets: \(suite.aggregateCounts.inputAssets), "
                + "feed posts: \(suite.aggregateCounts.feedPosts)"
        )
        printMetrics(suite.aggregateMetrics)
        print("  aggregate stage timings:")
        for stage in suite.aggregateStageTimings.keys.sorted() {
            let seconds = suite.aggregateStageTimings[stage] ?? 0
            print("    \(stage): \(fixed(seconds, digits: 3)) s")
        }
        if !suite.passed {
            print("  failed golden targets:")
            for report in suite.reports where !report.passed {
                for failure in report.failures {
                    print("    - \(report.name): \(failure.name) — \(failure.actual)")
                }
            }
        }
    }

    private static func rate(_ value: EvaluationRate) -> String {
        guard let ratio = value.value else { return "N/A (0/0)" }
        return "\(fixed(ratio * 100, digits: 2))% "
            + "(\(value.numerator)/\(value.denominator))"
    }

    private static func fixed(_ value: Double, digits: Int) -> String {
        String(format: "%.\(digits)f", value)
    }

    private static func writeError(_ message: String) {
        guard let data = message.data(using: .utf8) else { return }
        FileHandle.standardError.write(data)
    }
}

private struct CommandOptions {
    var quick = false
    var snapshotPath: String?
    var manifestPath: String?
    var scenario: SyntheticScenario?
    var stressAssetCount: Int?
    /// The seed for SYNTHETIC LIBRARY GENERATION and nothing else. It used to
    /// be handed through as the ranking seed too, which is how this binary
    /// came to rank with a value `AppModel` retired; ranking now takes
    /// `DeviceFeedDefaults.feedSeed` by name, like every other caller.
    var seed = SyntheticLibraryGenerator.defaultSeed
    var visionIncomplete = false
    var showHelp = false

    static let usage = """
    Usage: replay-eval [options]

      --quick                 Run all nine scenarios with a 2,000-asset stress case.
      --scenario NAME         Run commuter, student, no-gps, relocation, newborn,
                              tiny, stress, polluted, or fused.
      --stress-assets COUNT   Override the stress fixture size (default 50,000).
      --snapshot PATH         Also replay an anonymized Index Snapshot JSON file.
      --manifest PATH         Use this Music/manifest.json (or containing directory).
      --seed UINT64           Override the synthetic-library generator seed.
                              (Ranking's own seed is DeviceFeedDefaults.feedSeed
                              and is not overridable here — it is the phone's.)
      --vision-incomplete     Run the scoring gates in their MID-PASS branch, the
                              way a device still indexing does.
      -h, --help              Show this help.

    The pipeline is the SHIPPED one: the bundled junk probe and gazetteer, the
    phone's feed seed and home zone, calibration pinned. REPLAY_PROBE,
    REPLAY_GAZETTEER, REPLAY_DEVICE_TZ, REPLAY_CAL_SAMPLE, REPLAY_REF_DATE and
    REPLAY_VISION_INCOMPLETE override, with the same meanings as replay-diag.

    Without --quick, the stress scenario contains the production 50,000 assets.
    A failed applicable golden target exits with status 1; input errors exit 2.
    """

    static func parse<S: Sequence>(_ arguments: S) throws -> CommandOptions
    where S.Element == String {
        var result = CommandOptions()
        var iterator = Array(arguments).makeIterator()
        while let argument = iterator.next() {
            switch argument {
            case "--quick":
                result.quick = true
            case "--vision-incomplete":
                result.visionIncomplete = true
            case "--scenario":
                guard let value = iterator.next(),
                      let scenario = scenario(named: value) else {
                    throw CommandLineError.invalidValue("--scenario")
                }
                result.scenario = scenario
            case "--stress-assets":
                guard let value = iterator.next(),
                      let count = Int(value),
                      count > 0 else {
                    throw CommandLineError.invalidValue("--stress-assets")
                }
                result.stressAssetCount = count
            case "--snapshot":
                guard let value = iterator.next(), !value.isEmpty else {
                    throw CommandLineError.missingValue("--snapshot")
                }
                result.snapshotPath = value
            case "--manifest":
                guard let value = iterator.next(), !value.isEmpty else {
                    throw CommandLineError.missingValue("--manifest")
                }
                result.manifestPath = value
            case "--seed":
                guard let value = iterator.next(), let parsed = UInt64(value) else {
                    throw CommandLineError.invalidValue("--seed")
                }
                result.seed = parsed
            case "-h", "--help":
                result.showHelp = true
            default:
                if argument.hasPrefix("--snapshot=") {
                    result.snapshotPath = String(
                        argument.dropFirst("--snapshot=".count)
                    )
                } else if argument.hasPrefix("--manifest=") {
                    result.manifestPath = String(
                        argument.dropFirst("--manifest=".count)
                    )
                } else if argument.hasPrefix("--scenario="),
                          let scenario = scenario(
                            named: String(argument.dropFirst("--scenario=".count))
                          ) {
                    result.scenario = scenario
                } else if argument.hasPrefix("--stress-assets="),
                          let count = Int(argument.dropFirst("--stress-assets=".count)),
                          count > 0 {
                    result.stressAssetCount = count
                } else if argument.hasPrefix("--seed="),
                          let parsed = UInt64(argument.dropFirst("--seed=".count)) {
                    result.seed = parsed
                } else {
                    throw CommandLineError.unknownOption(argument)
                }
            }
        }
        return result
    }

    private static func scenario(named value: String) -> SyntheticScenario? {
        switch value.lowercased() {
        case "commuter": .commuterYear
        case "student": .screenshotHeavyStudentSemester
        case "no-gps", "nogps": .noGPSLibrary
        case "relocation": .twoTimeZoneRelocationYear
        case "newborn": .newbornBurstYear
        case "tiny": .tiny80AssetLibrary
        case "stress", "50k": .stress50KLibrary
        case "polluted": .pollutedEventsLibrary
        case "fused": .fusedStoriesEvening
        default: nil
        }
    }
}

private enum CommandLineError: Error, LocalizedError {
    case missingValue(String)
    case invalidValue(String)
    case unknownOption(String)

    var errorDescription: String? {
        switch self {
        case .missingValue(let option):
            "Missing value after \(option)."
        case .invalidValue(let option):
            "Invalid value for \(option)."
        case .unknownOption(let option):
            "Unknown option '\(option)'."
        }
    }
}

private enum ManifestLocator {
    static func locate(explicitPath: String?) throws -> URL {
        let manager = FileManager.default
        if let explicitPath {
            let expanded = (explicitPath as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded).standardizedFileURL
            let candidates = explicitCandidates(from: url, manager: manager)
            if let found = candidates.first(where: {
                manager.fileExists(atPath: $0.path)
            }) {
                return found
            }
            throw ManifestLocationError.notFound(
                candidates.map(\.path)
            )
        }

        var roots: [URL] = [
            URL(fileURLWithPath: manager.currentDirectoryPath),
            URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent(),
            URL(fileURLWithPath: #filePath).deletingLastPathComponent(),
            Bundle.main.bundleURL
        ]
        if let environmentPath = ProcessInfo.processInfo.environment[
            "REPLAY_MUSIC_MANIFEST"
        ] {
            let url = URL(
                fileURLWithPath: (environmentPath as NSString).expandingTildeInPath
            )
            roots.insert(url, at: 0)
        }

        var checked: [URL] = []
        var seen: Set<String> = []
        for root in roots {
            for ancestor in ancestors(of: root.standardizedFileURL) {
                let candidates = [
                    ancestor.appendingPathComponent("Music/manifest.json"),
                    ancestor.lastPathComponent == "Music"
                        ? ancestor.appendingPathComponent("manifest.json")
                        : nil
                ].compactMap { $0 }
                for candidate in candidates where seen.insert(candidate.path).inserted {
                    checked.append(candidate)
                    if manager.fileExists(atPath: candidate.path) {
                        return candidate
                    }
                }
            }
        }
        throw ManifestLocationError.notFound(checked.map(\.path))
    }

    private static func explicitCandidates(
        from url: URL,
        manager: FileManager
    ) -> [URL] {
        var isDirectory: ObjCBool = false
        if manager.fileExists(atPath: url.path, isDirectory: &isDirectory),
           isDirectory.boolValue {
            return [
                url.appendingPathComponent("manifest.json"),
                url.appendingPathComponent("Music/manifest.json")
            ]
        }
        return [url]
    }

    private static func ancestors(of start: URL) -> [URL] {
        var values: [URL] = []
        var current = start
        while true {
            values.append(current)
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            current = parent
        }
        return values
    }
}

private enum ManifestLocationError: Error, LocalizedError {
    case notFound([String])

    var errorDescription: String? {
        switch self {
        case .notFound(let paths):
            let preview = paths.prefix(8).joined(separator: ", ")
            return "Could not find Music/manifest.json. Checked: \(preview)"
        }
    }
}
