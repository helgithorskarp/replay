#if DEBUG
import ReplayCore
import XCTest
@testable import Replay

/// What a scan of a very large library holds in memory.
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
        // The whole of a clip was read, ahead of the reader.
        model.fullEmbeddings["clip"] = FeaturePrint(Self.print(of: 501))
        await model.keep(
            Self.looked(at: "photo-2", print: Self.print(of: 502)), cameraMetadataUpdates: [:]
        )
        await exchange.value
        XCTAssertEqual(model.fullEmbeddings["clip"], FeaturePrint(Self.print(of: 501)))
        XCTAssertEqual(model.fullEmbeddings["photo-2"], FeaturePrint(Self.print(of: 502)))
        XCTAssertEqual(model.fullEmbeddings["photo-3"], FeaturePrint(Self.print(of: 3)))
        XCTAssertEqual(model.fullEmbeddings.count, 25)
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
}
#endif
