// SIMULATOR MIRROR ONLY — see `simmirror.py`. A drop-in for
// `PhotoLibraryAdapter` whose photo library is a folder on the Mac: the asset
// records out of a persisted index, and one JPEG per asset. The app above this
// file is the shipping app, unedited.
@preconcurrency import AVFoundation
import ImageIO
@preconcurrency import Photos
@preconcurrency import PhotosUI
import ReplayCore
import UIKit
import os

struct ImageDelivery: @unchecked Sendable {
    let requestedAssetID: String
    let deliveredAssetID: String
    let image: UIImage
    let isDegraded: Bool
    let usedSiblingFallback: Bool
}

private struct UncheckedLivePhoto: @unchecked Sendable {
    let value: PHLivePhoto
}

private struct FolderIndex: Decodable {
    let assets: [AssetRecord]
}

/// What the phone already found in these photographs, for `VisionAdapter`.
enum FolderReadings {
    private struct Index: Decodable {
        var signals: [String: VisionSignals]?
        var cropHints: [String: CropHint]?
    }

    private static let file = PhotoLibraryAdapter.folder
        .appendingPathComponent("index.json")

    private static let index: Index? = {
        guard let data = try? Data(contentsOf: file) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        guard var index = try? decoder.decode(Index.self, from: data) else { return nil }
        // An older index lacks what a phone measures today. The harness reads the
        // same files for it: `index.framings.json`, `index.faces.json` and
        // `index.expressions.json`.
        if let signals = index.signals {
            let framed = ShippedInputs.framed(signals, besides: file).value ?? signals
            index.signals = ShippedInputs.faced(framed, besides: file).value ?? framed
        }
        return index
    }()

    /// The full prints a phone keeps beside its index. On the compact ones in the
    /// index itself nothing can tell how good a photograph is, and a first open
    /// would choose its posts without knowing.
    private static let prints: [String: FeaturePrint] = {
        let kept = file.deletingLastPathComponent().appendingPathComponent("embeddings-v1.bin")
        guard let data = try? Data(contentsOf: kept) else { return [:] }
        return ShippedInputs.embeddingSidecar(data: data)
    }()

    static func analysis(of assetID: String, plate: GreyPlate?) -> VisionAnalysis? {
        guard var signals = index?.signals?[assetID] else { return nil }
        // An index that a Mac made has none.
        let hint = index?.cropHints?[assetID] ?? CropHint(frame: .gridCell)
        // A look does not measure these. A phone does before it shows the photograph.
        signals.framing = nil
        signals.expression = nil
        if silent != nil {
            signals.recognizedText = nil
            signals.textReadLongestSide = nil
        }
        return VisionAnalysis(
            signals: signals, cropHint: hint,
            fullFeatureVector: prints[assetID]?.values.map(Float.init) ?? signals.featureVector.map(Float.init),
            plate: plate
        )
    }

    /// What a crop of this photograph may not lose. No simulator can measure it.
    static func framing(of image: CGImage) -> PhotoFraming? {
        name(of: image).flatMap { index?.signals?[$0]?.framing }
    }

    /// Who smiles in it, and no simulator can say that either.
    static func expression(in image: CGImage) -> FaceExpression? {
        guard knowsWhoSmiles, let name = name(of: image) else { return nil }
        return index?.signals?[name]?.expression ?? FaceExpression(faces: 0)
    }

    private static let knowsWhoSmiles =
        index?.signals?.values.contains { $0.expression != nil } == true

    /// `FramingReader` and `ExpressionReader` are only given a picture, so it carries
    /// the name of its photograph.
    static func named(_ image: CGImage?, _ assetID: String) -> CGImage? {
        guard let image else { return nil }
        objc_setAssociatedObject(image, nameKey, assetID, .OBJC_ASSOCIATION_RETAIN)
        return image
    }

    private static func name(of image: CGImage) -> String? {
        objc_getAssociatedObject(image, nameKey) as? String
    }

    nonisolated(unsafe) private static let nameKey = UnsafeRawPointer(
        UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
    )

    /// `REPLAY_SILENT=careful` is a phone whose careful text reader neither answers
    /// nor fails, and `REPLAY_SILENT=both` one where neither does. No photograph has
    /// been read before then.
    private static let silent = ProcessInfo.processInfo.environment["REPLAY_SILENT"]

    static let reader = WordReader { image, reader in
        if silent == "both" || (silent == "careful" && reader == .careful) {
            await Task.detached { try? await Task.sleep(for: .seconds(3_600)) }.value
        }
        return try await reader.words(in: image)
    }
}

/// A folder answers at once.
extension LibraryPulse {
    static let lists = LibraryPulse { $0() }
}

@MainActor
final class PhotoLibraryAdapter: NSObject {
    typealias ImageDeliveryHandler = @MainActor (ImageDelivery) -> Void

    /// `REPLAY_LIBRARY` is another folder than the one the mirror was made with.
    nonisolated static let folder = URL(
        fileURLWithPath: ProcessInfo.processInfo.environment["REPLAY_LIBRARY"]
            ?? "__REPLAY_LIBRARY__"
    )

    nonisolated private static let asWritten: [AssetRecord] = {
        // The unit the app writes its own index in.
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        guard let data = try? Data(
            contentsOf: folder.appendingPathComponent("index.json")
        ), let index = try? decoder.decode(FolderIndex.self, from: data)
        else { return [] }
        return index.assets
    }()

    /// What the files say of a camera, where the index has it. The library itself never
    /// says so, and an app that knew beforehand would not have to ask.
    nonisolated private static let cameras: [String: Bool] = Dictionary(
        asWritten.compactMap { asset in
            asset.hasCameraMetadata.map { (asset.stableID, $0) }
        }, uniquingKeysWith: { $1 }
    )

    nonisolated private static let allRecords: [AssetRecord] = {
        var assets = ofKind(asWritten)
        for index in assets.indices {
            assets[index].hasCameraMetadata = nil
            // A film of the same name beside a photograph is its moving half.
            if assets[index].mediaType == .photo, films.contains(name(of: assets[index].stableID)) {
                assets[index].mediaType = .livePhoto
            }
        }
        // `REPLAY_ROLL=30` is somebody with thirty photographs, `0` with none.
        guard let size = ProcessInfo.processInfo.environment["REPLAY_ROLL"].flatMap(Int.init)
        else { return assets }
        return Array(assets.prefix(size))
    }()

    nonisolated private static func name(of assetID: String) -> String {
        assetID.split(separator: "/").first.map(String.init) ?? assetID
    }

    nonisolated private static let films: Set<String> = {
        let files = try? FileManager.default.contentsOfDirectory(
            atPath: folder.appendingPathComponent("frames").path
        )
        return Set((files ?? []).filter { $0.hasSuffix(".mov") }.map { String($0.dropLast(4)) })
    }()

    /// `REPLAY_KIND=clips`, or several with commas: `screenshots`, `clips` and
    /// `oneday` keep only those, `unplaced` forgets every location, `icloud`
    /// leaves the pixels of all of them in iCloud, `halfcloud` of every other
    /// one, `mostcloud` of nine in ten and `oldcloud` of the older half, which is what
    /// a phone does.
    nonisolated private static let kinds = Set(
        (ProcessInfo.processInfo.environment["REPLAY_KIND"] ?? "")
            .split(separator: ",").map(String.init)
    )

    nonisolated private static func ofKind(_ assets: [AssetRecord]) -> [AssetRecord] {
        var assets = assets
        if kinds.contains("screenshots") { assets.removeAll { !$0.isScreenshot } }
        if kinds.contains("clips") { assets.removeAll { $0.mediaType != .video } }
        if kinds.contains("oneday") {
            let days = Dictionary(grouping: assets) {
                Calendar.current.startOfDay(for: $0.creationDate)
            }
            assets = days.max { ($0.value.count, $0.key) < ($1.value.count, $1.key) }?
                .value ?? []
        }
        if kinds.contains("unplaced") {
            for index in assets.indices { assets[index].coordinate = nil }
        }
        return assets
    }

    nonisolated private static let inICloud: Set<String> = {
        if kinds.contains("icloud") { return Set(allRecords.map(\.stableID)) }
        if kinds.contains("mostcloud") {
            return Set(allRecords.enumerated()
                .filter { !$0.offset.isMultiple(of: 10) }.map(\.element.stableID))
        }
        if kinds.contains("oldcloud") {
            return Set(allRecords.sorted { $0.creationDate < $1.creationDate }
                .prefix(allRecords.count / 2).map(\.stableID))
        }
        guard kinds.contains("halfcloud") else { return [] }
        return Set(allRecords.enumerated()
            .filter { $0.offset.isMultiple(of: 2) }.map(\.element.stableID))
    }()

    /// `REPLAY_PREVIEWS=480` is a phone that keeps a small copy of everything that is
    /// in iCloud, with this many pixels on its longer side.
    nonisolated private static let previewSide: CGFloat? =
        ProcessInfo.processInfo.environment["REPLAY_PREVIEWS"]
            .flatMap(Double.init).map { CGFloat($0) }

    /// What a person would do to the library, from a file in the app's
    /// Documents folder that can change while the app runs:
    /// `{"hidden": [asset ids], "only": [asset ids], "today": [asset ids]}`.
    /// `hidden` photographs are deleted (or not taken yet), `only` is what a
    /// limited selection holds, and `today` moves photographs to this day, as
    /// far apart as they were. `access` is what the reader has decided in the
    /// system's Settings meanwhile, in the words of `REPLAY_ACCESS`. `fetch` is how
    /// iCloud answers: `fails`, or `slow` for two seconds a photograph. `network` is
    /// `wifi` or `none`, in place of the network of the Mac, and `battery` is `low` or
    /// `charging`. A large library takes a moment to be listed, and a folder none: `listing`
    /// is how many seconds, and `naming` how many it takes to say only which there are. What
    /// somebody `sent` them is small, and its file knows no place and no camera.
    private struct Script: Decodable {
        var access: String?
        var fetch: String?
        var network: String?
        var battery: String?
        var listing: Double?
        var naming: Double?
        var hidden: Set<String>?
        var only: Set<String>?
        var today: Set<String>?
        var sent: Set<String>?
    }

    nonisolated private static let scriptFile =
        URL.documentsDirectory.appending(path: "library.json")

    nonisolated private static var script: Script? {
        (try? Data(contentsOf: scriptFile))
            .flatMap { try? JSONDecoder().decode(Script.self, from: $0) }
    }

    nonisolated private static var records: [AssetRecord] {
        guard let script else { return allRecords }
        let latest = allRecords
            .filter { script.today?.contains($0.stableID) == true }
            .map(\.creationDate).max() ?? .now
        let later = Date.now.timeIntervalSince(latest) - 3_600
        return allRecords.compactMap { record in
            if script.hidden?.contains(record.stableID) == true { return nil }
            if let only = script.only, !only.contains(record.stableID) { return nil }
            var record = record
            if script.sent?.contains(record.stableID) == true {
                record.coordinate = nil
                (record.pixelWidth, record.pixelHeight) = (1_600, 1_200)
            }
            if script.today?.contains(record.stableID) == true { record.creationDate += later }
            return record
        }
    }

    /// What has come down stays on the phone for a while.
    nonisolated private static let hasCome = OSAllocatedUnfairLock(initialState: Set<String>())

    /// A test's own pictures and films, in `test-library` in the Documents folder: they lie
    /// in `frames` and `clips` there, and `away.json` says which of them are in iCloud, how
    /// large a copy the phone keeps of those, and whether iCloud `fails` or is `silent`:
    /// `{"ids": [asset ids], "previews": 480, "answer": "fails"}`. Of the `unheard` ones Photos
    /// says nothing at all, and of those `unheardAtFirst` nothing when it is asked once.
    private struct Away: Decodable {
        var ids: Set<String>
        var unheard: Set<String>?
        var unheardAtFirst: Set<String>?
        var previews: Double?
        var answer: String?
    }

    nonisolated private static let testFolder =
        URL.documentsDirectory.appending(path: "test-library")

    nonisolated private static var away: Away? {
        (try? Data(contentsOf: testFolder.appending(path: "away.json")))
            .flatMap { try? JSONDecoder().decode(Away.self, from: $0) }
    }

    nonisolated private static let askedAtFirst = OSAllocatedUnfairLock(initialState: Set<String>())

    nonisolated private static func isUnheard(_ id: String) -> Bool {
        guard let away else { return false }
        return away.unheard?.contains(id) == true || away.unheardAtFirst?.contains(id) == true
            && askedAtFirst.withLock { $0.insert(id).inserted }
    }

    nonisolated private static func file(_ path: String) -> URL {
        let own = testFolder.appending(path: path)
        return FileManager.default.fileExists(atPath: own.path)
            ? own : folder.appendingPathComponent(path)
    }

    nonisolated private static func isAway(_ id: String) -> Bool {
        (inICloud.contains(id) || away?.ids.contains(id) == true)
            && !hasCome.withLock { $0.contains(id) }
    }

    /// Whether iCloud hands this one over, after as long as it takes.
    nonisolated private static func arrives(_ id: String) async -> Bool {
        guard isAway(id) else { return true }
        guard await iCloudAnswers() else { return false }
        hasCome.withLock { _ = $0.insert(id) }
        return true
    }

    nonisolated private static func iCloudAnswers() async -> Bool {
        let script = script, answer = away?.answer
        if answer == "silent" { try? await Task.sleep(for: .seconds(3_600)) }
        guard (script?.network ?? network) != "none", answer != "fails" else { return false }
        try? await Task.sleep(for: script?.fetch == "slow" ? .seconds(2) : fetchPause)
        return script?.fetch != "fails"
    }

    /// `REPLAY_FETCH_MS=700` is how long iCloud takes over a photograph.
    nonisolated private static let fetchPause: Duration =
        .milliseconds(ProcessInfo.processInfo.environment["REPLAY_FETCH_MS"].flatMap(Int.init) ?? 0)
    /// `REPLAY_NETWORK=wifi|mobile|none`, or a course like `none,60:wifi`, is the network in
    /// place of the one of the Mac. The script overrules it.
    nonisolated private static var network: String? { PhoneState.told("REPLAY_NETWORK") }
    /// `REPLAY_BATTERY=low|charging`, or `battery` in the script. Half full otherwise.
    nonisolated private static let battery = ProcessInfo.processInfo.environment["REPLAY_BATTERY"]

    private static func pretendTheNetwork() {
        // A unit test says for itself which network it has.
        guard NSClassFromString("XCTestCase") == nil,
              let network = script?.network ?? network else { return }
        let battery = script?.battery ?? battery
        let reading = DeferredFetchGate.Reading(
            hasUnmeteredNetwork: network == "wifi", hasExternalPower: battery == "charging",
            hasEnoughBattery: battery != "low", hasMeteredNetwork: network == "mobile"
        )
        if DeferredFetchGate.shared.pretended != reading {
            DeferredFetchGate.shared.pretended = reading
        }
    }

    override init() {
        super.init()
        liveStage.fetch = { [weak self] in await self?.livePhoto(assetID: $0, pixels: $1) }
        MainThreadWatch.begin()
        Self.pretendTheNetwork()
    }

    private var pending: Set<UUID> = []
    private var siblingFallbacks: [String: [String]] = [:]

    /// `REPLAY_ACCESS=ask|denied|limited` walks the permission screens, and
    /// `REPLAY_ANSWER=denied|limited` is what the question is answered with.
    nonisolated private static let access =
        ProcessInfo.processInfo.environment["REPLAY_ACCESS"] ?? ""
    /// `REPLAY_READ_MS=300` reads photographs about as slowly as a phone.
    nonisolated private static let readPause: Duration? =
        ProcessInfo.processInfo.environment["REPLAY_READ_MS"]
            .flatMap(Int.init).map { .milliseconds($0) }
    /// `REPLAY_DRAW_MS=800` makes every picture come that long after its page.
    nonisolated private static let drawPause: Duration? =
        ProcessInfo.processInfo.environment["REPLAY_DRAW_MS"]
            .flatMap(Int.init).map { .milliseconds($0) }
    private var hasAsked = false

    /// As in the app's own adapter.
    var pretendedStatus: PHAuthorizationStatus?

    var authorizationStatus: PHAuthorizationStatus {
        if let pretendedStatus { return pretendedStatus }
        var access = Self.script?.access ?? Self.access
        if access == "ask" {
            guard hasAsked else { return .notDetermined }
            access = ProcessInfo.processInfo.environment["REPLAY_ANSWER"] ?? ""
        }
        return switch access {
        case "denied": .denied
        case "restricted": .restricted
        case "limited": .limited
        default: .authorized
        }
    }

    func registerForChangesIfPermitted() {}
    /// The script file changing is the library changing.
    func observeChanges(_ handler: @escaping @MainActor (PHAuthorizationStatus) -> Void) {
        Task { @MainActor [weak self] in
            var last = try? Data(contentsOf: Self.scriptFile)
            while let self {
                try? await Task.sleep(for: .seconds(1))
                let now = try? Data(contentsOf: Self.scriptFile)
                Self.pretendTheNetwork()
                if now != last {
                    DisplayImageCache.shared.keep(only: Set(Self.records.map(\.stableID)))
                    handler(self.authorizationStatus)
                }
                last = now
            }
        }
    }
    func requestAuthorization() async -> PHAuthorizationStatus {
        hasAsked = true
        return authorizationStatus
    }
    func presentLimitedLibraryPicker(
        from viewController: UIViewController,
        whenDone: @escaping @MainActor () -> Void
    ) { whenDone() }
    nonisolated func assetIdentifiers() async -> Set<String> {
        if let time = Self.script?.naming {
            await LibraryLine.list { Thread.sleep(forTimeInterval: time) }
        }
        return Set(Self.records.map(\.stableID))
    }
    nonisolated func hearts() async -> Set<String> {
        Set(Self.records.lazy.filter(\.isFavorite).map(\.stableID))
    }
    nonisolated func present(among ids: Set<String>) async -> Set<String> {
        ids.intersection(await assetIdentifiers())
    }
    nonisolated var visibleAssetCount: Int { get async { await assetIdentifiers().count } }
    func setSiblingFallbacks(_ siblings: [String: [String]]) {
        siblingFallbacks = siblings
    }
    /// The folder does not know when one was changed. What was moved to this day moves on.
    nonisolated func fetchMetadata(changedSince date: Date? = nil) async -> [AssetRecord] {
        let script = Self.script
        // It cannot be called off.
        if date == nil, let time = script?.listing {
            await LibraryLine.list { Thread.sleep(forTimeInterval: time) }
        }
        guard date != nil, let today = script?.today else { return Self.records }
        return Self.records.filter { !today.contains($0.stableID) }
    }

    nonisolated private static func image(
        for assetID: String, longestSide: CGFloat
    ) -> CGImage? {
        let name = assetID.split(separator: "/").first.map(String.init) ?? assetID
        let url = file("frames/\(name).jpg")
        let picture = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap {
            CGImageSourceCreateThumbnailAtIndex($0, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: longestSide
            ] as CFDictionary)
        }
        // A file that is there and is no picture, as Photos says of a damaged one.
        let isDamaged = picture == nil && !isAway(assetID)
            && FileManager.default.fileExists(atPath: url.path)
        UnopenedFiles.shared.note(assetID, came: picture != nil, reason: isDamaged ? .failed : nil)
        return picture
    }

    @discardableResult
    func requestDisplayImage(
        assetID: String,
        targetSize: CGSize,
        contentMode: PHImageContentMode = .aspectFit,
        mayUseNetwork: Bool = true,
        delivery: @escaping ImageDeliveryHandler,
        unavailable: @escaping @MainActor () -> Void
    ) -> UUID {
        let token = UUID()
        pending.insert(token)
        if let cached = DisplayImageCache.shared.entry(
            assetID: assetID, targetSize: targetSize, contentMode: contentMode
        ) {
            Task { @MainActor in
                delivery(ImageDelivery(
                    requestedAssetID: assetID,
                    deliveredAssetID: cached.deliveredAssetID,
                    image: cached.image,
                    isDegraded: false,
                    usedSiblingFallback: cached.usedSiblingFallback
                ))
            }
            return token
        }
        let candidates = [assetID]
            + (siblingFallbacks[assetID] ?? []).filter { $0 != assetID }
        let longest = max(targetSize.width, targetSize.height)
        Task { [weak self] in
            if let pause = Self.drawPause { try? await Task.sleep(for: pause) }
            @Sendable func find(_ ids: [String]) async -> (String, UIImage)? {
                for id in ids where await Self.arrives(id) {
                    if let image = Self.image(for: id, longestSide: longest) {
                        return (id, UIImage(cgImage: image))
                    }
                }
                return nil
            }
            var found = await Task.detached(priority: .userInitiated) {
                await find(candidates.filter { !Self.isAway($0) })
            }.value
            if found == nil, mayUseNetwork {
                if let side = Self.away?.previews.map({ CGFloat($0) }) ?? Self.previewSide, self?.pending.contains(token) == true,
                   let copy = Self.image(for: assetID, longestSide: min(side, longest)) {
                    delivery(ImageDelivery(
                        requestedAssetID: assetID, deliveredAssetID: assetID,
                        image: UIImage(cgImage: copy), isDegraded: true,
                        usedSiblingFallback: false
                    ))
                }
                found = await Task.detached(priority: .userInitiated) {
                    await find(candidates)
                }.value
            }
            guard let self, self.pending.remove(token) != nil else { return }
            guard let (id, image) = found else { return unavailable() }
            DisplayImageCache.shared.insert(
                image, assetID: assetID, deliveredAssetID: id,
                usedSiblingFallback: id != assetID,
                targetSize: targetSize, contentMode: contentMode
            )
            delivery(ImageDelivery(
                requestedAssetID: assetID, deliveredAssetID: id, image: image,
                isDegraded: false, usedSiblingFallback: id != assetID
            ))
        }
        return token
    }

    func cancelImageRequest(_ token: UUID?) {
        if let token { pending.remove(token) }
    }
    var readyRequests: [ReadyKey: UUID] = [:]
    /// Told at every rest on a page: `AppModel.keepReady` sets this then.
    var readyKeys: Set<ReadyKey> = [] {
        didSet { liveStage.look() }
    }
    /// The Live Photo in front of the reader.
    let liveStage = LiveStage()
    nonisolated func warmHandles(_ ids: [String]) async {}
    func isFetching(_ assetID: String, size: CGSize) -> Bool { false }

    /// Through the ladder of the shipping app, with a folder where PhotoKit would be.
    nonisolated func pictureToJudge(
        assetID: String, longestSide: CGFloat = 512, allowNetwork: Bool
    ) async -> PictureLadder.Found? {
        if let pause = Self.readPause { try? await Task.sleep(for: pause) }
        // The whole picture is as large as the photograph, for all anybody can tell.
        let isUnheard = Self.isUnheard(assetID)
        UnopenedFiles.shared.note(
            assetID, isUnheard: isUnheard, wasSilent: LibraryPulse.pictures.isSilent
        )
        var found = await PictureLadder(own: 0).climb(mayUseNetwork: allowNetwork) { way in
            let previews = Self.away?.previews.map { CGFloat($0) } ?? Self.previewSide
            if isUnheard, way == .local || previews == nil { return .init(value: nil, gaveUp: true) }
            var side: CGFloat?
            switch way {
            case .local: side = Self.isAway(assetID) ? nil : longestSide
            case .small: side = previews.map { min($0, longestSide) }
            case .network: side = await Self.arrives(assetID) ? longestSide : nil
            case .preview, .thumb, .grid: break
            }
            return .init(
                value: side.flatMap { Self.image(for: assetID, longestSide: $0) },
                gaveUp: false
            )
        }
        if let picture = FolderReadings.named(found?.picture, assetID) {
            found?.picture = picture
        }
        return found
    }
    nonisolated func localCGImage(
        assetID: String, longestSide: CGFloat = 512
    ) async -> CGImage? {
        await pictureToJudge(
            assetID: assetID, longestSide: longestSide, allowNetwork: false
        )?.picture
    }
    nonisolated func readablePicture(
        assetID: String, longestSide: CGFloat, allowNetwork: Bool
    ) async -> ReadablePicture? {
        let isAway = Self.isAway(assetID), isUnheard = Self.isUnheard(assetID)
        UnopenedFiles.shared.note(
            assetID, isUnheard: isUnheard, wasSilent: LibraryPulse.pictures.isSilent
        )
        guard !isUnheard, allowNetwork || !isAway, await Self.arrives(assetID) else { return nil }
        return FolderReadings.named(Self.image(for: assetID, longestSide: longestSide), assetID)
            .map { ReadablePicture(image: $0, wasFetched: isAway) }
    }
    nonisolated func localDisplayImage(assetID: String, size: CGSize) async -> UIImage? {
        guard !Self.isAway(assetID) else { return nil }
        return Self.image(for: assetID, longestSide: max(size.width, size.height))
            .map { UIImage(cgImage: $0) }
    }
    /// The clip itself, for a library whose clips should move: in `clips/`, or
    /// in `frames/` beside its poster.
    nonisolated private static func clip(for assetID: String) -> URL? {
        let name = assetID.split(separator: "/").first.map(String.init) ?? assetID
        return ["clips", "frames"]
            .map { file("\($0)/\(name).mov") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }
    nonisolated func localAVAsset(
        assetID: String, allowNetwork: Bool = false
    ) async -> AVAsset? {
        let isUnheard = Self.isUnheard(assetID)
        UnopenedFiles.shared.note(
            assetID, isUnheard: isUnheard, wasSilent: LibraryPulse.pictures.isSilent
        )
        guard !isUnheard, allowNetwork || !Self.isAway(assetID),
              await Self.arrives(assetID) else { return nil }
        return Self.clip(for: assetID).map { AVURLAsset(url: $0) }
    }
    nonisolated func livePhoto(assetID: String, pixels: CGSize) async -> PHLivePhoto? {
        let name = Self.name(of: assetID)
        guard !Self.isAway(assetID), Self.films.contains(name) else { return nil }
        let files = ["jpg", "mov"].map {
            Self.folder.appendingPathComponent("frames/\(name).\($0)")
        }
        return await LibraryRequest<UncheckedLivePhoto>.ask(patience: .seconds(5), of: .lists) { hear in
            let id = PHLivePhoto.request(
                withResourceFileURLs: files, placeholderImage: nil, targetSize: pixels,
                contentMode: .aspectFit
            ) { @Sendable moment, info in
                let isDegraded = (info[PHLivePhotoInfoIsDegradedKey] as? Bool) ?? false
                hear(.init(
                    value: isDegraded ? nil : moment.map(UncheckedLivePhoto.init),
                    isLast: !isDegraded
                ))
            }
            return { PHLivePhoto.cancelRequest(withRequestID: id) }
        }.value?.value
    }
    /// What the index says of it (`hasCameraMetadata`), read off the file as on a phone:
    /// the records of the library come without it. A picture that came out of iCloud is
    /// a copy and not the file, which has to be fetched for itself.
    nonisolated func provenanceProbe(
        assetID: String, readingHeader: Bool = true, mayFetch: Bool = false,
        isNeeded: Bool = false
    ) async -> FileOrigin {
        let wasSent = Self.script?.sent?.contains(assetID) == true
        guard readingHeader, let hasMake = wasSent ? false : Self.cameras[assetID]
        else { return (nil, nil, nil) }
        if Self.inICloud.contains(assetID) {
            guard mayFetch, await Self.iCloudAnswers() else { return (nil, nil, nil) }
        }
        return (hasMake, nil, nil)
    }
    nonisolated func hasCameraMake(assetID: String) async -> Bool? { nil }
    nonisolated func videoHasCameraMake(assetID: String) async -> Bool? { nil }
    nonisolated func invalidateAssetCache() {}
}

/// `REPLAY_SHARE_SECONDS=4` makes every photograph take that long to arrive, as
/// if from iCloud. `REPLAY_SHARE_OFFLINE=1` makes them not arrive at all.
extension PhotoLibraryAdapter: ShareSource {
    nonisolated private static func arrive(_ progress: ShareSource.Progress) async throws {
        let environment = ProcessInfo.processInfo.environment
        if environment["REPLAY_SHARE_OFFLINE"] != nil { throw ShareError.inCloud }
        if environment["REPLAY_SHARE_GONE"] != nil { throw ShareError.gone }
        guard let seconds = environment["REPLAY_SHARE_SECONDS"]
            .flatMap(Double.init) else { return }
        for step in 1...20 {
            try await Task.sleep(for: .seconds(seconds / 20))
            progress(Double(step) / 20)
        }
    }

    nonisolated func sharedPhoto(
        assetID: String, progress: @escaping ShareSource.Progress
    ) async throws -> Data {
        try await Self.arrive(progress)
        let name = assetID.split(separator: "/").first.map(String.init) ?? assetID
        return try Data(
            contentsOf: Self.folder.appendingPathComponent("frames/\(name).jpg")
        )
    }
    nonisolated func sharedClip(
        assetID: String, progress: @escaping ShareSource.Progress
    ) async throws -> SharedClip {
        try await Self.arrive(progress)
        guard let url = Self.clip(for: assetID) else { throw ShareError.failed }
        return SharedClip(asset: AVURLAsset(url: url))
    }
    nonisolated func sharedPicture(
        assetID: String, longestSide: Double,
        progress: @escaping ShareSource.Progress
    ) async throws -> CGImage {
        try await Self.arrive(progress)
        guard let image = Self.image(for: assetID, longestSide: longestSide)
        else { throw ShareError.failed }
        return image
    }
}
