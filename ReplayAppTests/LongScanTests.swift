#if DEBUG
import ReplayCore
import XCTest
@testable import Replay

/// What a scan of a very large library holds in memory, and what it costs the thread that
/// also moves the pages.
@MainActor
final class LongScanTests: XCTestCase {
    private var folder = URL.temporaryDirectory

    override func setUp() async throws {
        folder = URL.temporaryDirectory.appending(path: "long-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        PhoneState.tell()
        DeferredFetchGate.shared.pretended = nil
        try? FileManager.default.removeItem(at: folder)
    }

    /// In the middle of its first scan.
    private func scanning() -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        model.persistence = AppPersistence(root: folder)
        model.stateLoaded = true
        model.embeddingLoad = Task {}
        model.passRunningReason = .initial
        return model
    }

    private static func print(of number: Int, turned: Float = 0) -> [Float] {
        (0..<768).map { Float(($0 &* 31 &+ number) % 97) / 97 + turned }
    }

    private static func plate(of number: Int) -> GreyPlate {
        GreyPlate(encoded: Data((0..<1_200).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ number) }))
    }

    private static func looked(
        at id: String, print: [Float] = [], plate: GreyPlate? = nil, clip: Bool = false
    ) -> AppModel.ScoredAsset {
        var signals = VisionSignals(assetID: id, aestheticScore: 0.5, featureVector: [1])
        signals.isGlance = clip ? true : nil
        return AppModel.ScoredAsset(
            sequence: 0, assetID: id, signals: signals, cropHint: nil,
            fullFeatureVector: print, plate: plate, failureReason: nil, wasCancelled: false,
            hasCameraMake: nil, origin: nil, visionDuration: .zero
        )
    }

    private func look(at numbers: Range<Int>, in model: AppModel) async {
        for number in numbers {
            await model.keep(
                Self.looked(
                    at: "photo-\(number)", print: Self.print(of: number),
                    plate: Self.plate(of: number)
                ),
                cameraMetadataUpdates: [:]
            )
        }
    }

    /// The whole of a clip was read, ahead of the reader.
    private func read(_ id: String, print: [Float], plate: GreyPlate?, in model: AppModel) async {
        var headers: [String: Bool] = [:]
        _ = await model.keep(AppModel.ReadPhotograph(
            assetID: id,
            asked: .init(
                words: true, rest: true, framing: false, still: nil, labels: [],
                header: false, smile: false
            ),
            words: ([], 1_024),
            whole: VisionAnalysis(
                signals: VisionSignals(assetID: id, aestheticScore: 0.5, featureVector: [1]),
                cropHint: CropHint(frame: .card4x5), fullFeatureVector: print, plate: plate
            ),
            framing: nil, expression: nil, hasCameraMake: nil, origin: nil, clock: nil,
            wasRefused: false
        ), headers: &headers)
    }

    /// A window into a file begins where its record stands there, and numbers of the app's
    /// own begin at nothing.
    private func isWindow(_ plate: GreyPlate?) -> Bool { (plate?.encoded.startIndex ?? 0) > 0 }

    private func isWindow(_ print: FeaturePrint?) -> Bool {
        let halves = print.flatMap { Mirror(reflecting: $0).children.first?.value as? Data }
        return (halves?.startIndex ?? 0) > 0
    }

    /// For ten seconds at most.
    private func until(_ isSo: () -> Bool) async {
        let end = ContinuousClock.now + .seconds(10)
        while !isSo(), .now < end { await Task.yield() }
    }

    /// The processor time of the thread this is called on, in seconds.
    private func spent() -> Double {
        var time = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
        return Double(time.tv_sec) + Double(time.tv_nsec) / 1e9
    }

    /// Where a table lives. Another place after a write means that all of it was copied.
    private func home<Table>(of table: Table) -> UInt {
        withUnsafeBytes(of: table) { $0.load(as: UInt.self) }
    }

    // MARK: Memory

    func testAScanDoesNotKeepItsPrintsInMemory() async {
        let model = scanning()
        await look(at: 0..<4_010, in: model)
        XCTAssertEqual(model.fullEmbeddings.count, 4_010)
        XCTAssertEqual(model.fullEmbeddings.values.count { !isWindow($0) }, 10)
        XCTAssertEqual(model.plates.values.count { !isWindow($0) }, 10)
        for number in [0, 1_777, 3_999, 4_009] {
            XCTAssertEqual(
                model.fullEmbeddings["photo-\(number)"], FeaturePrint(Self.print(of: number))
            )
            XCTAssertEqual(model.plates["photo-\(number)"], Self.plate(of: number))
        }
    }

    /// Nor those of clips that were looked at by one moment.
    func testAScanOfClipsDoesNotKeepTheirPrintsInMemory() async {
        let model = scanning()
        for number in 0..<4_010 {
            await model.keep(
                Self.looked(
                    at: "clip-\(number)", print: Self.print(of: number),
                    plate: Self.plate(of: number), clip: true
                ),
                cameraMetadataUpdates: [:]
            )
        }
        XCTAssertEqual(model.fullEmbeddings.values.count { !isWindow($0) }, 10)
        XCTAssertEqual(model.plates.values.count { !isWindow($0) }, 10)
        // The whole of one is read, ahead of the reader.
        await read("clip-7", print: Self.print(of: 9_000), plate: Self.plate(of: 9_000), in: model)
        await model.exchangePrints(of: 1)
        XCTAssertTrue(model.fullEmbeddings.values.allSatisfy { isWindow($0) })
        XCTAssertTrue(model.plates.values.allSatisfy { isWindow($0) })
        XCTAssertEqual(model.fullEmbeddings["clip-7"], FeaturePrint(Self.print(of: 9_000)))
        XCTAssertEqual(model.plates["clip-7"], Self.plate(of: 9_000))
    }

    /// iOS asks for memory, and does not wait for the next thousands.
    func testAWarningIsAnsweredWithWhatThereIs() async throws {
        let model = scanning()
        await look(at: 0..<30, in: model)
        XCTAssertFalse(isWindow(model.plates["photo-3"]))
        model.giveMemoryBack()
        for _ in 0..<200 where !isWindow(model.plates["photo-3"]) {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(model.fullEmbeddings.values.allSatisfy { isWindow($0) })
        XCTAssertEqual(model.plates["photo-3"], Self.plate(of: 3))
    }

    /// It is nowhere else, so it stays, and leaves when there is room again.
    func testWhatAFullPhoneCouldNotWriteStaysInMemory() async {
        let model = scanning()
        await look(at: 0..<16, in: model)
        PhoneState.tell(["REPLAY_DISK_FULL": "1"])
        await look(at: 16..<40, in: model)
        // Looked at a second time, and the file has only the first.
        await model.keep(
            Self.looked(at: "photo-1", print: Self.print(of: 1, turned: 1)),
            cameraMetadataUpdates: [:]
        )
        await model.exchangePrints(of: 1)
        XCTAssertEqual(model.fullEmbeddings.count, 40)
        XCTAssertTrue(isWindow(model.plates["photo-7"]))
        XCTAssertEqual(model.plates["photo-39"], Self.plate(of: 39))
        XCTAssertEqual(
            model.fullEmbeddings["photo-1"], FeaturePrint(Self.print(of: 1, turned: 1))
        )
        XCTAssertEqual(
            model.printsInMemory.ids, Set((16..<40).map { "photo-\($0)" } + ["photo-1"])
        )
        PhoneState.tell()
        await model.exchangePrints(of: 1)
        XCTAssertTrue(model.fullEmbeddings.values.allSatisfy { isWindow($0) })
        XCTAssertEqual(
            model.fullEmbeddings["photo-1"], FeaturePrint(Self.print(of: 1, turned: 1))
        )
    }

    /// The scan and the reading ahead go on while the files are read.
    func testWhatIsLookedAtMeanwhileIsNotLost() async {
        let model = scanning()
        await look(at: 0..<24, in: model)
        await model.keep(
            Self.looked(at: "clip", print: Self.print(of: 500), clip: true),
            cameraMetadataUpdates: [:]
        )
        let exchange = Task { await model.exchangePrints(of: 1) }
        await until { model.printsInMemory.areLeaving }
        await read("clip", print: Self.print(of: 501), plate: nil, in: model)
        await model.keep(
            Self.looked(at: "photo-2", print: Self.print(of: 502)), cameraMetadataUpdates: [:]
        )
        await exchange.value
        XCTAssertEqual(model.fullEmbeddings["clip"], FeaturePrint(Self.print(of: 501)))
        XCTAssertEqual(model.fullEmbeddings["photo-2"], FeaturePrint(Self.print(of: 502)))
        XCTAssertEqual(model.fullEmbeddings["photo-3"], FeaturePrint(Self.print(of: 3)))
        XCTAssertEqual(model.fullEmbeddings.count, 25)
    }

    /// iOS asks for memory again and again, and each time the tables are exchanged while
    /// one of these is half written down.
    private func keepThroughWarnings(
        in model: AppModel, _ keep: (_ number: Int) async -> Void
    ) async {
        var next = 0
        for round in 0..<60 {
            await look(at: 5_000 + round..<5_001 + round, in: model)
            model.giveMemoryBack()
            await until { model.printsInMemory.areLeaving }
            // So that not always the same of its waits falls together with the same file.
            for _ in 0..<round % 3 {
                try? await model.persistence.appendPlate(assetID: "none", plate: Self.plate(of: 0))
            }
            while model.printsInMemory.areLeaving, next < 2_000 {
                await keep(next)
                next += 1
            }
        }
        await until { !model.printsInMemory.areLeaving }
        XCTAssertGreaterThan(next, 60)
        XCTAssertEqual((0..<next).filter {
            model.fullEmbeddings["photo-\($0)"] != FeaturePrint(Self.print(of: $0))
        }, [], "prints")
        XCTAssertEqual((0..<next).filter {
            model.plates["photo-\($0)"] != Self.plate(of: $0)
        }, [], "plates")
    }

    func testAPhotographHalfWrittenDownIsNotLost() async {
        let model = scanning()
        await look(at: 3_000..<3_200, in: model)
        await keepThroughWarnings(in: model) { await look(at: $0..<$0 + 1, in: model) }
    }

    func testAClipHalfWrittenDownIsNotLost() async {
        let model = scanning()
        for number in 0..<2_000 {
            await model.keep(
                Self.looked(at: "photo-\(number)", print: [1], clip: true),
                cameraMetadataUpdates: [:]
            )
        }
        await keepThroughWarnings(in: model) {
            await read(
                "photo-\($0)", print: Self.print(of: $0), plate: Self.plate(of: $0), in: model
            )
        }
    }

    /// What it could not write it is asked to write again with the next thousands, and not
    /// with every photograph.
    func testAFullPhoneDoesNotReadItsFilesForEveryPhotograph() async {
        let model = scanning()
        PhoneState.tell(["REPLAY_DISK_FULL": "1"])
        await look(at: 0..<4_000, in: model)
        XCTAssertEqual(model.printsInMemory.ids.count, 4_000)
        let watch = Task {
            var hasExchanged = false
            while !Task.isCancelled {
                if model.printsInMemory.areLeaving { hasExchanged = true }
                await Task.yield()
            }
            return hasExchanged
        }
        await look(at: 4_000..<4_050, in: model)
        watch.cancel()
        let hasExchanged = await watch.value
        XCTAssertFalse(hasExchanged)
        XCTAssertEqual(model.printsInMemory.ids.count, 4_050)
        // There is room again.
        PhoneState.tell()
        await look(at: 4_050..<8_000, in: model)
        XCTAssertEqual(model.fullEmbeddings.count, 8_000)
        XCTAssertTrue(model.fullEmbeddings.values.allSatisfy { isWindow($0) })
        XCTAssertTrue(model.plates.values.allSatisfy { isWindow($0) })
    }

    /// What a full phone kept in memory is gone with everything else, and the new scan lets
    /// go of its first thousands as any other does.
    func testStartingOverForgetsWhatAFullPhoneKept() async {
        let model = scanning()
        PhoneState.tell(["REPLAY_DISK_FULL": "1"])
        await look(at: 0..<4_000, in: model)
        XCTAssertEqual(model.printsInMemory.stayed, 4_000)
        PhoneState.tell()
        await model.startOverFromScratch()
        XCTAssertTrue(model.fullEmbeddings.isEmpty)
        XCTAssertTrue(model.printsInMemory.ids.isEmpty)
        model.stateLoaded = true
        model.embeddingLoad = Task {}
        model.passRunningReason = .initial
        await look(at: 0..<4_010, in: model)
        XCTAssertEqual(model.fullEmbeddings.values.count { !isWindow($0) }, 10)
    }

    /// A feed is finished while the files are read, and an app that is away holds nothing.
    func testWhatWasLetGoOfMeanwhileDoesNotComeBack() async {
        let model = scanning()
        await look(at: 0..<24, in: model)
        let exchange = Task { await model.exchangePrints(of: 1) }
        await until { model.printsInMemory.areLeaving }
        (model.fullEmbeddings, model.plates, model.embeddingLoad) = ([:], [:], nil)
        await exchange.value
        XCTAssertTrue(model.fullEmbeddings.isEmpty && model.plates.isEmpty)
        XCTAssertFalse(model.printsInMemory.areLeaving)
    }

    // MARK: The thread that moves the pages

    private static func record(_ number: Int, id: String? = nil) -> AssetRecord {
        AssetRecord(
            stableID: id ?? "photo-\(number)",
            creationDate: Date(timeIntervalSince1970: 1_600_000_000 + Double(number) * 900),
            mediaType: .photo, pixelWidth: 4_032, pixelHeight: 3_024
        )
    }

    private static func state(of count: Int) -> PersistedReplayState {
        var state = PersistedReplayState()
        state.assets = (0..<count).map { record($0) }
        for asset in state.assets {
            state.signals[asset.id] = VisionSignals(
                assetID: asset.id, aestheticScore: 0.5, featureVector: [1]
            )
            state.checkpoint.scoredAssetIDs.insert(asset.id)
        }
        return state
    }

    func testAPhotographLookedAtDuringASaveCopiesNoTable() async throws {
        let model = scanning()
        model.persisted = Self.state(of: 30_000)
        model.rebuildAssetIndex()
        let save = Task { await model.savePersisted() }
        let begun = folder.appending(path: "index-v1.next.json").path
        for _ in 0..<5_000 where !FileManager.default.fileExists(atPath: begun) {
            try await Task.sleep(for: .milliseconds(1))
        }
        XCTAssertTrue(model.indexIsBeingSaved)
        let before = home(of: model.persisted.signals)
        let scored = home(of: model.persisted.checkpoint.scoredAssetIDs)
        let records = home(of: model.persisted.assets)
        await model.keep(Self.looked(at: "photo-9"), cameraMetadataUpdates: [:])
        var headers = ["photo-9": true]
        model.applyCameraMetadataUpdates(&headers)
        XCTAssertEqual(home(of: model.persisted.signals), before)
        XCTAssertEqual(home(of: model.persisted.checkpoint.scoredAssetIDs), scored)
        XCTAssertEqual(home(of: model.persisted.assets), records)
        let isSaved = await save.value
        XCTAssertTrue(isSaved)
        let saved = try await AppPersistence(root: folder).load()
        XCTAssertEqual(saved.signals.count, 30_000)
    }

    func testAPhotographLookedAtDuringAnArrangementCopiesNoTable() async throws {
        let model = scanning()
        model.persisted = Self.state(of: 6_000)
        model.rebuildAssetIndex()
        for asset in model.persisted.assets {
            model.fullEmbeddings[asset.id] = [1]
            model.plates[asset.id] = Self.plate(of: 1)
        }
        for known in [nil, Set(model.persisted.signals.keys)] {
            model.lastPassHeartbeat = nil
            let arrangement = Task { await model.runPipeline(madeOf: known) }
            // Its first stage is done.
            await until { model.lastPassHeartbeat != nil }
            let began = model.lastPassHeartbeat
            await until { model.lastPassHeartbeat != began }
            XCTAssertEqual(model.rebuildsRunning, 1)
            let before = [
                home(of: model.persisted.signals), home(of: model.persisted.assets),
                home(of: model.fullEmbeddings), home(of: model.plates),
            ]
            await model.keep(
                Self.looked(at: "photo-9", print: [2], plate: Self.plate(of: 2)),
                cameraMetadataUpdates: [:]
            )
            var headers = ["photo-9": true]
            model.applyCameraMetadataUpdates(&headers)
            XCTAssertEqual(model.rebuildsRunning, 1)
            XCTAssertEqual(before, [
                home(of: model.persisted.signals), home(of: model.persisted.assets),
                home(of: model.fullEmbeddings), home(of: model.plates),
            ])
            _ = await arrangement.value
        }
    }

    /// Thirty thousand photographs are in iCloud and nobody has Wi-Fi.
    func testAnArrangementAsksForTheMissingBesideTheReader() async {
        DeferredFetchGate.shared.pretended = .init(
            hasUnmeteredNetwork: false, hasExternalPower: false, hasEnoughBattery: true
        )
        let model = scanning()
        model.persisted = Self.state(of: 30_000)
        model.persisted.assets = Array(model.persisted.assets.prefix(40))
        model.rebuildAssetIndex()
        for id in model.persisted.signals.keys {
            model.persisted.ioFailureReasons[id] = AppModel.deferredFetchReason
        }
        model.persisted.checkpoint.copies = Set(model.persisted.signals.keys)
        _ = await model.runPipeline()
        let before = spent()
        _ = await model.runPipeline()
        XCTAssertLessThan(spent() - before, 0.015)
    }

    /// It is asked in one go beside the main thread, and by others one at a time.
    func testBothWaysOfAskingForTheMissingAgree() async {
        let model = scanning()
        model.persisted = Self.state(of: 40)
        var copies: Set<String> = []
        for (number, id) in model.persisted.signals.keys.sorted().enumerated() {
            if number % 3 == 0 { model.persisted.signals[id]?.textReadLongestSide = 1_024 }
            if number % 5 == 0 { model.persisted.signals[id]?.isGlance = true }
            if number % 7 == 0 { model.persisted.signals[id] = nil }
            model.persisted.ioFailureReasons[id] = [
                nil, AppModel.deferredFetchReason, AppModel.failedFetchReason,
                AppModel.failedLookReason,
            ][number % 4]
            if number % 2 == 0 { copies.insert(id) }
        }
        model.persisted.checkpoint.copies = copies
        model.goneWhileReading = ["photo-1", "photo-39"]
        for hasWiFi in [true, false] {
            DeferredFetchGate.shared.pretended = .init(
                hasUnmeteredNetwork: hasWiFi, hasExternalPower: false, hasEnoughBattery: true
            )
            let expected = model.unavailableAssetIDs.union(model.outOfReachAssetIDs)
            XCTAssertGreaterThan(expected.count, 10)
            XCTAssertEqual(model.makePipelineInput().unavailableAssetIDs, expected)
            let aside = await model.makePipelineInputAside()
            XCTAssertEqual(aside.unavailableAssetIDs, expected)
        }
    }

    func testOneHeaderDoesNotWalkTheLibrary() {
        let model = scanning()
        model.persisted.assets = (0..<60_000).map { Self.record($0) }
        model.rebuildAssetIndex()
        let before = spent()
        for number in 0..<100 {
            var headers = ["photo-\(number * 599)": number.isMultiple(of: 2)]
            model.stagedOrigins["photo-\(number * 599 + 1)"] = .savedFromWeb
            model.applyCameraMetadataUpdates(&headers)
        }
        XCTAssertLessThan(spent() - before, 0.1)
        for number in 0..<100 {
            let at = number * 599
            XCTAssertEqual(
                model.persisted.assets[at].hasCameraMetadata, number.isMultiple(of: 2)
            )
            XCTAssertEqual(model.persisted.assets[at + 1].sourceHints, [.savedFromWeb])
            XCTAssertEqual(model.assetsByStableID["photo-\(at)"], model.persisted.assets[at])
        }
        XCTAssertEqual(model.persisted.assets.count { $0.hasCameraMetadata != nil }, 100)
    }

    /// Several of one moment, one that has left the library, and a list in no order.
    func testAHeaderFindsItsPhotograph() {
        let model = scanning()
        let burst = (0..<5).map { Self.record(50, id: "burst-\($0)") }
        let sorted = (0..<50).map { Self.record($0) } + burst + (51..<100).map { Self.record($0) }
        for list in [sorted, sorted.reversed()] {
            model.persisted.assets = list
            model.rebuildAssetIndex()
            var headers = ["burst-3": true, "gone": true]
            model.stagedClocks = ["photo-99": 540]
            model.applyCameraMetadataUpdates(&headers)
            XCTAssertTrue(headers.isEmpty)
            XCTAssertEqual(
                model.persisted.assets.filter { $0.hasCameraMetadata == true }.map(\.id),
                ["burst-3"]
            )
            XCTAssertEqual(
                model.persisted.assets.filter { $0.headerClock != nil }.map(\.id), ["photo-99"]
            )
            // Many at once.
            headers = Dictionary(uniqueKeysWithValues: list.map { ($0.id, false) })
            model.applyCameraMetadataUpdates(&headers)
            for all in [model.persisted.assets, Array(model.assetsByStableID.values)] {
                XCTAssertTrue(all.allSatisfy { $0.hasCameraMetadata == false })
            }
        }
    }
}
#endif
