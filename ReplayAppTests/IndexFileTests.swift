#if DEBUG
import ReplayCore
import XCTest
@testable import Replay

/// The index is written and read a piece at a time, and nobody can tell from
/// what is in it.
final class IndexFileTests: XCTestCase {
    private var root = URL(filePath: "/")
    private var url: URL { root.appending(path: "index-v1.json") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "index-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }()

    /// Enough to be cut in several places, with everything in it that looks
    /// like the end of something and is not.
    private func state(photos: Int) -> PersistedReplayState {
        var state = PersistedReplayState()
        let traps = ["}", "]", "\"", "\\", "\\\"", ",{", "é 日本 🏔", "a\nb", ""]
        for number in 0..<photos {
            let id = "photo \(number) \(traps[number % traps.count])"
            state.assets.append(AssetRecord(
                stableID: id,
                creationDate: Date(timeIntervalSince1970: Double(number) * 977.125),
                mediaType: number.isMultiple(of: 5) ? .video : .photo,
                pixelWidth: 4_032, pixelHeight: 3_024
            ))
            var signals = VisionSignals(
                assetID: id, aestheticScore: 1 / Double(number + 3), isUtility: false,
                faceRects: [], sceneLabels: [],
                featureVector: (0..<64).map { 1 / Double($0 + number + 7) }
            )
            signals.recognizedText = [RecognizedTextLine(
                text: traps[number % traps.count], confidence: 0.5
            )]
            state.signals[id] = signals
            state.checkpoint.scoredAssetIDs.insert(id)
            if number.isMultiple(of: 7) { state.ioFailureReasons[id] = "}{\"" }
        }
        state.preferences.isMuted = true
        state.generation = 41
        return state
    }

    private func said(_ state: PersistedReplayState) throws -> Data {
        var state = state
        // A set is written in whatever order it happens to be in.
        let scored = state.checkpoint.scoredAssetIDs.sorted()
        state.checkpoint.scoredAssetIDs = []
        return try encoder.encode(state) + encoder.encode(scored)
    }

    func testTheSameComesBack() throws {
        for photos in [0, 1, 255, 256, 257, 3_000] {
            let state = state(photos: photos)
            let length = try IndexFile.write(state, to: url, encoder: encoder)
            let data = try Data(contentsOf: url)
            XCTAssertEqual(length, data.count)
            let back = try XCTUnwrap(IndexFile.read(data), "\(photos)")
            XCTAssertEqual(try said(back), try said(state), "\(photos)")
            // Still one ordinary JSON document, for every other reader of it.
            let whole = try decoder.decode(PersistedReplayState.self, from: data)
            XCTAssertEqual(try said(whole), try said(state), "\(photos)")
        }
    }

    func testAFileWrittenInOneGoIsRead() throws {
        let state = state(photos: 900)
        let back = try XCTUnwrap(IndexFile.read(encoder.encode(state)))
        XCTAssertEqual(try said(back), try said(state))
    }

    func testAnythingElseIsLeftToTheOtherReader() throws {
        let whole = try encoder.encode(state(photos: 40))
        XCTAssertNil(IndexFile.read(whole.dropLast(9)), "cut short")
        XCTAssertNil(IndexFile.read(whole + Data("x".utf8)), "something behind it")
        XCTAssertNil(IndexFile.read(Data()), "nothing")
        XCTAssertNil(IndexFile.read(Data("[]".utf8)), "a list")
        XCTAssertNil(IndexFile.read(Data(#"{"signals":{"a":{"isUtility":3}}}"#.utf8)))
        XCTAssertNil(IndexFile.read(Data(#"{"signals":[]}"#.utf8)))
        XCTAssertNotNil(IndexFile.read(Data(#" { "signals" : null } "#.utf8)))
    }

    /// The rule for a section that will not decode holds whoever reads it.
    func testOneBadSectionCostsOneSection() async throws {
        var text = String(decoding: try encoder.encode(state(photos: 3)), as: UTF8.self)
        let start = try XCTUnwrap(text.range(of: "\"signals\":{"))
        text.replaceSubrange(start, with: "\"signals\":{\"bad\":7,")
        try Data(text.utf8).write(to: url)
        let state = try await AppPersistence(root: root).load()
        XCTAssertEqual(state.assets.count, 3)
        XCTAssertTrue(state.signals.isEmpty)
        XCTAssertTrue(state.checkpoint.scoredAssetIDs.isEmpty)
    }

    func testHalfASaveIsSweptUp() async throws {
        let next = root.appending(path: "index-v1.next.json")
        try await AppPersistence(root: root).save(state(photos: 5))
        XCTAssertFalse(FileManager.default.fileExists(atPath: next.path))
        try Data("{\"assets\":[".utf8).write(to: next)
        let state = try await AppPersistence(root: root).load()
        XCTAssertEqual(state.assets.count, 5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: next.path))
    }

    func testTheIndexStaysOutOfTheBackup() async throws {
        let persistence = AppPersistence(root: root)
        for _ in 0..<2 { try await persistence.save(state(photos: 2)) }
        XCTAssertEqual(
            try URL(filePath: url.path)
                .resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup,
            true
        )
    }
}
#endif
