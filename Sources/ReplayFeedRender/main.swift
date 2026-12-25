import AppKit
import Foundation
import Photos
import ReplayCore

// Renders a feed as images so it can be looked at off the phone.
//
// A page is drawn as the phone shows it: one page per swipe, shaped like the
// screen, each photograph on a flat mount (`ReplayApp/UI/PostTemplates.swift`).
// A filmstrip would show landscape and portrait at the same size and hide the
// shape of a post; `--legacy-strip` draws that strip from the same pixels, for
// comparison.
//
// Cropping: a photograph on a templated page is drawn through the source
// window ReplayCore solved, and a lone clip through its `SoloClipPage` window.
// Solo photographs are aspect-fit, as on the phone, so their stored crop hints
// are only marked. This tool links ReplayCore so that it has no page geometry
// of its own; `--parity` re-solves every composed page from its template name
// and fails if a rectangle differs by more than half a point.
//
// USAGE
//   replay-feed-render <pulled-index-v1.json> <output-dir> [options]
//   replay-feed-render <snapshot.json> <output-dir> <posts-dump.json> [options]
//
//   --thumbs DIR     take pixels from a local thumbnail folder (NAME.jpg)
//                    instead of PhotoKit. For machines where Photos access is
//                    denied; also makes a run reproducible.
//   --idmap FILE     JSON {feedAssetID: thumbnailName} used with --thumbs
//                    (Tools/loop/work/arch-0805/dev2lib.json).
//   --page W:H       page aspect. Default 440:956, the reference phone.
//   --page-height N  how tall one drawn page is, in pixels. Default 480, a
//                    sheet-sized page. 956 is true phone geometry: the gutter
//                    between cells is a fixed number, so on a smaller page it
//                    is relatively wider than on the phone.
//   --only A,B,C     render only these 0-based post indices.
//   --per-sheet N    posts per audit sheet (default 6).
//   --max-pages N    pages drawn per post strip (default 10).
//   --legacy-strip   draw a filmstrip instead of pages.
//   --hints          outline each frame's stored crop hint on a solo page,
//                    where nothing applies it.
//   --no-templates   draw multi-photograph pages without the template library,
//                    for a before and after from the same pixels.
//   --parity         re-solve every composed page from its template name and
//                    exit non-zero if any rectangle moves by over 0.5pt.
//   --names          print the template each page takes, one line per post.
//   --scrims         draw the two shipping scrims over each page, with the
//                    plate compensated underneath, as the phone composites it.
//                    No wordmark, position bar, caption or buttons.
//
// Output: NN-<archetype>-<headline>.jpg per post, sheet-NN.jpg audit sheets,
// feed-summary.txt. Nothing leaves the machine.

let rawArguments = Array(CommandLine.arguments.dropFirst())

func flagValue(_ name: String) -> String? {
    guard let index = rawArguments.firstIndex(of: name), index + 1 < rawArguments.count
    else { return nil }
    return rawArguments[index + 1]
}
func hasFlag(_ name: String) -> Bool { rawArguments.contains(name) }

let flagsTakingValues = [
    "--thumbs", "--idmap", "--page", "--only", "--per-sheet", "--max-pages",
    "--page-height", "--catalogue", "--plan-json",
]
var positionals: [String] = []
var skipNext = false
for argument in rawArguments {
    if skipNext { skipNext = false; continue }
    if argument.hasPrefix("--") {
        if flagsTakingValues.contains(argument) { skipNext = true }
        continue
    }
    positionals.append(argument)
}

guard positionals.count >= 2 else {
    print("""
    usage: replay-feed-render <state-or-snapshot.json> <output-dir> [posts-dump.json]
                              [--thumbs DIR] [--idmap FILE] [--page W:H]
                              [--page-height N] [--only A,B,C] [--per-sheet N]
                              [--legacy-strip] [--hints]
    """)
    exit(1)
}
func expand(_ path: String) -> URL {
    URL(fileURLWithPath: NSString(string: path).expandingTildeInPath)
}
let stateURL = expand(positionals[0])
let outputURL = expand(positionals[1])
let dumpURL = positionals.count >= 3 ? expand(positionals[2]) : nil

let legacyStrip = hasFlag("--legacy-strip")
let showHints = hasFlag("--hints")
let noTemplates = hasFlag("--no-templates")
let showScrims = hasFlag("--scrims") || hasFlag("--chrome")
let showChrome = hasFlag("--chrome")
let checkParity = hasFlag("--parity")
let printNames = hasFlag("--names")
let thumbsDirectory = flagValue("--thumbs").map(expand)
let perSheet = flagValue("--per-sheet").flatMap(Int.init) ?? 6
let onlyIndices: Set<Int>? = flagValue("--only").map {
    Set($0.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) })
}

// The page is the phone's screen, not a nominal 9:16: `FeedView` draws every
// page `.ignoresSafeArea()`. How much mount surrounds a frame depends on it.
var pageAspect: CGFloat = 440.0 / 956.0
if let spec = flagValue("--page") {
    let parts = spec.split(separator: ":").compactMap { Double($0) }
    if parts.count == 2, parts[1] > 0 { pageAspect = CGFloat(parts[0] / parts[1]) }
}

guard let data = try? Data(contentsOf: stateURL),
      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
    print("cannot read state json at \(stateURL.path)")
    exit(1)
}
let assetRows = root["assets"] as? [[String: Any]] ?? []

/// The frames' own dimensions, dates and media type, as `ReplayCore` wants
/// them. Only the fields the packer reads are filled in; inventing a source
/// hint or a coordinate would be inventing evidence.
let assetRecordsByID: [String: AssetRecord] = assetRows.reduce(into: [:]) { out, row in
    guard let id = row["stableID"] as? String,
          let millis = row["creationDate"] as? Double,
          let width = row["pixelWidth"] as? Int,
          let height = row["pixelHeight"] as? Int else { return }
    out[id] = AssetRecord(
        stableID: id,
        creationDate: Date(timeIntervalSince1970: millis / 1000),
        mediaType: MediaType(rawValue: row["mediaType"] as? String ?? "") ?? .photo,
        pixelWidth: width,
        pixelHeight: height
    )
}

/// The embedding sidecar beside the snapshot, in the device's 768-d space.
///
/// The packer keeps two frames of one take off one page only where it can
/// compare them (`FrameGeometry.repeatKey`). A run that prints
/// `sidecar: none` has clip pages that may differ from the phone's.
let embeddingsByID: [String: [Double]] = {
    let candidates = [
        stateURL.deletingLastPathComponent()
            .appendingPathComponent("embeddings-v1.bin"),
        stateURL.deletingPathExtension().appendingPathExtension("embeddings.bin"),
    ]
    guard let url = candidates.first(where: {
        FileManager.default.fileExists(atPath: $0.path)
    }), let data = try? Data(contentsOf: url) else {
        print("sidecar: none — clip pages will not use near-identity")
        return [:]
    }
    var out: [String: [Double]] = [:]
    var offset = 0
    func readUInt16() -> Int? {
        guard offset + 2 <= data.count else { return nil }
        let value = Int(data[offset]) | (Int(data[offset + 1]) << 8)
        offset += 2
        return value
    }
    while offset < data.count {
        guard let idLength = readUInt16(), offset + idLength <= data.count,
              let id = String(
                data: data.subdata(in: offset..<(offset + idLength)),
                encoding: .utf8
              ) else { break }
        offset += idLength
        guard let dimension = readUInt16(),
              offset + dimension * 2 <= data.count else { break }
        let vectorData = data.subdata(in: offset..<(offset + dimension * 2))
        offset += dimension * 2
        var vector = [Double](repeating: 0, count: dimension)
        vectorData.withUnsafeBytes { bytes in
            let halves = bytes.bindMemory(to: Float16.self)
            for index in 0..<dimension { vector[index] = Double(halves[index]) }
        }
        out[id] = vector
    }
    print("sidecar: \(out.count) full embeddings from \(url.lastPathComponent)")
    return out
}()

/// The page plan of a persisted feed, run through the phone's own packer,
/// because a pulled `index-v1.json` carries none and a second derivation would
/// draw pages the phone does not.
///
/// `nil` when the post cannot be measured (an unknown archetype or a frame
/// missing from the asset table); the caller then derives pages by layout.
func packedPlan(
    archetype rawArchetype: String,
    requestedLayout: String?,
    assetIDs: [String],
    videoTrimIDs: [String],
    framesTile: Bool,
    pageAspect: Double
) -> [(shape: String, ids: [String])]? {
    guard let archetype = PostArchetype(rawValue: rawArchetype),
          !assetIDs.isEmpty else { return nil }
    var assetsByID: [String: AssetRecord] = [:]
    for id in assetIDs {
        guard let record = assetRecordsByID[id] else { return nil }
        assetsByID[id] = record
    }
    let trims = Dictionary(
        videoTrimIDs.map { ($0, VideoTrim(assetID: $0, start: 0, duration: 0)) },
        uniquingKeysWith: { first, _ in first }
    )
    let layout = PostLayout.resolve(
        requestedLayout.flatMap(PostLayout.init(rawValue:)),
        archetype: archetype,
        assetIDs: assetIDs,
        videoTrims: trims,
        framesTile: framesTile
    )
    return PagePacker.plan(
        assetIDs: assetIDs,
        layout: layout,
        archetype: archetype,
        geometry: FrameGeometryBuilder.geometry(
            assetIDs: assetIDs, assetsByID: assetsByID,
            vector: { embeddingsByID[$0] }
        ),
        pageAspect: pageAspect
    ).map { (shape: $0.shape.rawValue, ids: $0.assetIDs) }
}

// MARK: - Posts

struct PostRow {
    let archetype: String
    let lens: String
    let headline: String
    let subhead: String
    let assetIDs: [String]
    /// The drawn layout as the pipeline dumped it. Not re-derived from the
    /// archetype: the ranker re-shapes posts and refuses tiles for clips, so a
    /// derivation could draw a feed the phone does not show. `nil` on dumps
    /// without the field.
    let layout: String?
    /// The page plan the pipeline decided: one entry per swipe, with its shape
    /// and frames. Drawn as given, so the sheet cannot disagree with the phone.
    /// `nil` on dumps without the field.
    let pages: [(shape: String, ids: [String])]?
}

var posts: [PostRow] = []
if let dumpURL {
    guard let dumpData = try? Data(contentsOf: dumpURL),
          let rows = try? JSONSerialization.jsonObject(with: dumpData) as? [[String: Any]] else {
        print("cannot read posts dump at \(dumpURL.path)")
        exit(1)
    }
    posts = rows.map { row in
        let members = row["members"] as? [[String: Any]] ?? []
        let plan = (row["pages"] as? [[String: Any]])?.compactMap {
            page -> (shape: String, ids: [String])? in
            guard let shape = page["shape"] as? String,
                  let ids = page["ids"] as? [String] else { return nil }
            return (shape, ids)
        }
        return PostRow(
            archetype: row["archetype"] as? String ?? "unknown",
            lens: row["lens"] as? String ?? "",
            headline: row["headline"] as? String ?? "",
            subhead: row["subhead"] as? String ?? "",
            assetIDs: members.compactMap { $0["id"] as? String },
            layout: row["layout"] as? String,
            pages: plan
        )
    }
} else {
    let feedState = root["feedState"] as? [String: Any] ?? [:]
    let queue = feedState["queue"] as? [[String: Any]] ?? []
    posts = queue.map { post in
        let archetype = post["archetype"] as? String ?? "unknown"
        let assetIDs = post["orderedAssetIDs"] as? [String] ?? []
        let layout = post["layout"] as? String
        return PostRow(
            archetype: archetype,
            lens: (post["provenance"] as? [String: Any])?["lens"] as? String ?? "",
            headline: post["headline"] as? String ?? "",
            subhead: post["subhead"] as? String ?? "",
            assetIDs: assetIDs,
            layout: layout,
            // A persisted feed carries no plan, so it is recomputed with the
            // phone's packer.
            pages: packedPlan(
                archetype: archetype,
                requestedLayout: layout,
                assetIDs: assetIDs,
                videoTrimIDs: Array(
                    (post["videoTrims"] as? [String: Any] ?? [:]).keys
                ),
                framesTile: post["tileDimensionsAgree"] as? Bool ?? true,
                pageAspect: Double(pageAspect)
            )
        )
    }
}
guard !posts.isEmpty else {
    print("no posts to render (empty queue and no dump)")
    exit(1)
}

// MARK: - Layout (mirrors ReplayCore PostLayout — keep in step)

enum Layout: String {
    case single, mosaic, carousel

    /// `PostLayout.of(archetype:frameCount:)`, Sources/ReplayCore/Models.swift.
    static func of(archetype: String, frameCount: Int) -> Layout {
        if archetype == "heroShot" || frameCount <= 1 { return .single }
        if archetype == "photoDump", frameCount >= 3 { return .mosaic }
        return .carousel
    }

    /// `PostLayout.pages(_:)`. A mosaic balances its pages so none ends in half
    /// a screen of black.
    func pages<T>(_ frames: [T]) -> [[T]] {
        switch self {
        case .single: return frames.isEmpty ? [] : [[frames[0]]]
        case .carousel: return frames.map { [$0] }
        case .mosaic:
            guard !frames.isEmpty else { return [] }
            let count = max(1, Int((Double(frames.count) / 4.0).rounded()))
            var out: [[T]] = []
            var start = 0
            for page in 0..<count {
                let remaining = frames.count - start
                let size = remaining / (count - page)
                    + (remaining % (count - page) > 0 ? 1 : 0)
                out.append(Array(frames[start..<(start + size)]))
                start += size
            }
            return out
        }
    }
}

// MARK: - Crop hints

struct HintState {
    /// nil when the feed recorded no hint for this frame at all.
    let rect: (x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat)?
    let recorded: Bool
    var isNonFull: Bool {
        guard let rect else { return false }
        return rect.width < 0.999 || rect.height < 0.999
    }
}

var hintByID: [String: HintState] = [:]
/// The same hints as `ReplayCore` wants them, in Vision's space with origin
/// bottom-left, so a sheet crops where the phone crops.
var cropHintByID: [String: CropHint] = [:]
/// The salient boxes, read from the signals: the hint carries only their
/// centre. The phone places frames in slots by the boxes, so the sheet must.
var salientRectsByID: [String: [NormalizedRect]] = [:]
@MainActor func templateHint(_ id: String) -> TemplateCropHint? {
    cropHintByID[id].map {
        TemplateCropHint($0, salientRects: salientRectsByID[id] ?? [])
    }
}
// A library snapshot carries no hints, only the faces they are built from. The
// phone builds a hint from the same faces, so reconstructing it keeps a clip
// from being cropped here and not there. A pulled state's own `cropHints` win.
if let signals = root["signals"] as? [String: [String: Any]] {
    for (id, signal) in signals {
        let faces = (signal["faceRects"] as? [[String: Double]] ?? []).map {
            NormalizedRect(
                x: $0["x"] ?? 0, y: $0["y"] ?? 0,
                width: $0["width"] ?? 1, height: $0["height"] ?? 1
            )
        }
        let salient = (signal["salientRects"] as? [[String: Double]] ?? []).map {
            NormalizedRect(
                x: $0["x"] ?? 0, y: $0["y"] ?? 0,
                width: $0["width"] ?? 1, height: $0["height"] ?? 1
            )
        }
        if !salient.isEmpty { salientRectsByID[id] = salient }
        guard !faces.isEmpty else { continue }
        cropHintByID[id] = CropHint(
            frame: .fullBleed9x16, preferredRect: nil, faceRects: faces
        )
    }
}
if let hints = root["cropHints"] as? [String: [String: Any]] {
    func rect(_ any: Any?) -> NormalizedRect? {
        guard let values = any as? [String: Double] else { return nil }
        return NormalizedRect(
            x: values["x"] ?? 0, y: values["y"] ?? 0,
            width: values["width"] ?? 1, height: values["height"] ?? 1
        )
    }
    for (id, hint) in hints {
        cropHintByID[id] = CropHint(
            frame: FrameKind(rawValue: hint["frame"] as? String ?? "")
                ?? .fullBleed9x16,
            preferredRect: rect(hint["preferredRect"]),
            faceRects: (hint["faceRects"] as? [[String: Double]] ?? [])
                .compactMap { rect($0) },
            saliencyPointX: hint["saliencyPointX"] as? Double,
            saliencyPointY: hint["saliencyPointY"] as? Double
        )
        if let stored = rect(hint["preferredRect"]) {
            hintByID[id] = HintState(
                rect: (
                    CGFloat(stored.x), CGFloat(stored.y),
                    CGFloat(stored.width), CGFloat(stored.height)
                ),
                recorded: true
            )
        } else {
            // A nil `preferredRect` is the planner saying "letterbox this, do
            // not clip it", which is what the app does to a solo photograph.
            hintByID[id] = HintState(rect: nil, recorded: true)
        }
    }
}

// MARK: - Pixels

struct AssetKey: Hashable {
    let second: Int
    let width: Int
    let height: Int
}
var metaByID: [String: (key: AssetKey, isVideo: Bool)] = [:]
for row in assetRows {
    guard let id = row["stableID"] as? String,
          let millis = row["creationDate"] as? Double,
          let width = row["pixelWidth"] as? Int,
          let height = row["pixelHeight"] as? Int else { continue }
    metaByID[id] = (
        AssetKey(second: Int(millis / 1000), width: width, height: height),
        (row["mediaType"] as? String) == "video"
    )
}

var thumbnailNameByID: [String: String] = [:]
if let mapPath = flagValue("--idmap"),
   let mapData = try? Data(contentsOf: expand(mapPath)),
   let map = try? JSONSerialization.jsonObject(with: mapData) as? [String: String] {
    thumbnailNameByID = map
}

var libraryByKey: [AssetKey: PHAsset] = [:]
if thumbsDirectory == nil {
    let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    guard status == .authorized || status == .limited else {
        print("""
        photos access not granted (status \(status.rawValue)).
        Pass --thumbs <dir> [--idmap <file>] to render from local thumbnails
        instead — e.g. --thumbs Tools/loop/work/thumbs \
        --idmap Tools/loop/work/arch-0805/dev2lib.json
        """)
        exit(1)
    }
    // One pass over the library builds the match index; per-post fetches would
    // hammer PhotoKit thousands of times.
    let fetch = PHAsset.fetchAssets(with: PHFetchOptions())
    fetch.enumerateObjects { asset, _, _ in
        guard let date = asset.creationDate else { return }
        let key = AssetKey(
            second: Int(date.timeIntervalSince1970),
            width: asset.pixelWidth,
            height: asset.pixelHeight
        )
        if libraryByKey[key] == nil { libraryByKey[key] = asset }
    }
    print("library index: \(libraryByKey.count) assets")
}

try? FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)

func slug(_ value: String) -> String {
    String(
        value.lowercased()
            .map { $0.isLetter || $0.isNumber ? $0 : "-" }
            .prefix(40)
    )
}

func photoKitImage(for asset: PHAsset, height: CGFloat) async -> NSImage? {
    await withCheckedContinuation { continuation in
        let options = PHImageRequestOptions()
        options.isSynchronous = false
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        var resumed = false
        let aspect = CGFloat(max(1, asset.pixelWidth)) / CGFloat(max(1, asset.pixelHeight))
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: height * aspect, height: height),
            contentMode: .aspectFit,
            options: options
        ) { image, info in
            let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            guard !degraded, !resumed else { return }
            resumed = true
            continuation.resume(returning: image)
        }
    }
}

@MainActor
func localThumbnail(for id: String, in directory: URL) -> NSImage? {
    let name = thumbnailNameByID[id] ?? id
    for ext in ["jpg", "jpeg", "png", "JPG"] {
        let url = directory.appendingPathComponent(name).appendingPathExtension(ext)
        if let image = NSImage(contentsOf: url), image.size.width > 0 {
            return posterFrame(of: image, id: id)
        }
    }
    return nil
}

/// Returns the poster frame of a clip's thumbnail.
///
/// This folder may store a video as sampled frames side by side, and drawing
/// the strip would crop to repeats of one face. The frames have the asset's
/// shape, so their count is the strip's aspect over the asset's; only an image
/// at least half a frame wider than the asset is treated as a strip.
@MainActor
func posterFrame(of image: NSImage, id: String) -> NSImage {
    guard let meta = metaByID[id], meta.isVideo,
          image.size.width > 0, image.size.height > 0 else { return image }
    let assetAspect = Double(meta.key.width) / Double(max(1, meta.key.height))
    let imageAspect = Double(image.size.width / image.size.height)
    let frames = (imageAspect / max(1e-6, assetAspect)).rounded()
    guard frames >= 2, imageAspect / assetAspect > 1.5 else { return image }
    let width = image.size.width / CGFloat(frames)
    let poster = NSImage(size: NSSize(width: width, height: image.size.height))
    poster.lockFocus()
    image.draw(
        in: NSRect(origin: .zero, size: poster.size),
        from: NSRect(x: 0, y: 0, width: width, height: image.size.height),
        operation: .copy, fraction: 1
    )
    poster.unlockFocus()
    return poster
}

@MainActor
func pixels(for id: String, height: CGFloat) async -> NSImage? {
    if let thumbsDirectory { return localThumbnail(for: id, in: thumbsDirectory) }
    guard let meta = metaByID[id] else { return nil }
    // Capture timestamps can round differently across devices; allow ±1 s.
    let match = libraryByKey[meta.key]
        ?? libraryByKey[AssetKey(second: meta.key.second - 1, width: meta.key.width, height: meta.key.height)]
        ?? libraryByKey[AssetKey(second: meta.key.second + 1, width: meta.key.width, height: meta.key.height)]
    guard let match else { return nil }
    return await photoKitImage(for: match, height: height)
}

// MARK: - The templates, chosen for the whole feed in order

/// One page the reader swipes, after the template library has had it.
struct RenderPage {
    let shape: String
    let ids: [String]
    /// `nil` for a solo page, a page holding a clip, and a page no template can
    /// hold: all three draw without a template.
    let composition: PageComposition?
    /// The lone clip's window, from `SoloClipPage`; `nil` except on a solo clip
    /// that is worth cropping.
    var soloWindow: SoloClipWindow?
}

/// The colour a frame averages to, in linear light, from a 16x16 downsample:
/// what `VisionAdapter.meanLinearRGB` records on the phone, read from the
/// pixels here because a pulled index may lack it.
///
/// It decides the plate and whether a set is a typology, and so the choice of
/// template, so it is needed for every page, including those `--only` skips.
@MainActor
func meanLinearRGB(_ image: NSImage) -> [Double]? {
    guard let tiff = image.tiffRepresentation,
          let source = NSBitmapImageRep(data: tiff)?.cgImage else { return nil }
    let side = 16
    var pixels = [UInt8](repeating: 0, count: side * side * 4)
    guard let context = CGContext(
        data: &pixels, width: side, height: side,
        bitsPerComponent: 8, bytesPerRow: side * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    context.interpolationQuality = .medium
    context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
    var total = [0.0, 0.0, 0.0]
    for pixel in 0..<(side * side) {
        for channel in 0..<3 {
            let encoded = Double(pixels[pixel * 4 + channel]) / 255
            total[channel] += encoded <= 0.04045
                ? encoded / 12.92
                : pow((encoded + 0.055) / 1.055, 2.4)
        }
    }
    return total.map { $0 / Double(side * side) }
}

var meanColorByID: [String: [Double]] = [:]
var pagesByPost: [[RenderPage]] = []
if !legacyStrip, !noTemplates {
    // Every frame that shares a page with another, across the whole queue.
    var needed: [String] = []
    var seenNeeded: Set<String> = []
    for post in posts {
        let plan = post.pages
            ?? Layout.of(archetype: post.archetype, frameCount: post.assetIDs.count)
                .pages(post.assetIDs)
                .map { (shape: $0.count > 1 ? "tiles" : "full", ids: $0) }
        for page in plan where page.ids.count > 1 {
            for id in page.ids where seenNeeded.insert(id).inserted {
                needed.append(id)
            }
        }
    }
    print("colour pass: \(needed.count) frames")
    for id in needed {
        if let image = await pixels(for: id, height: 96),
           let mean = meanLinearRGB(image) {
            meanColorByID[id] = mean
        }
    }

    var composer = FeedPageComposer()
    let wideClipSolo = !RuleSwitches.isDisabled("pack.wideClipSolo")
    /// The lone clip's window, asked of `ReplayCore` exactly as
    /// `FeedPagePlanner` asks it, so a sheet crops where the phone crops.
    func templateFrame(_ id: String) -> TemplateFrame {
        let aspect = assetRecordsByID[id].map {
            Double(max(1, $0.pixelWidth)) / Double(max(1, $0.pixelHeight))
        } ?? 0.75
        return TemplateFrame(
            aspect: aspect,
            hint: templateHint(id),
            meanLinearRGB: meanColorByID[id]
        )
    }
    func windowed(_ page: RenderPage) -> RenderPage {
        guard wideClipSolo, page.ids.count == 1, let id = page.ids.first,
              metaByID[id]?.isVideo ?? false else { return page }
        var page = page
        page.soloWindow = SoloClipPage.window(
            frame: templateFrame(id), isVideo: true, pageAspect: pageAspect
        )
        return page
    }
    for post in posts {
        composer.beginPost()
        let plan = post.pages
            ?? Layout.of(archetype: post.archetype, frameCount: post.assetIDs.count)
                .pages(post.assetIDs)
                .map { (shape: $0.count > 1 ? "tiles" : "full", ids: $0) }
        var out: [RenderPage] = []
        for page in plan {
            // A composed page never holds a clip, including one from a
            // persisted index.
            guard page.ids.count > 1,
                  !page.ids.contains(where: { metaByID[$0]?.isVideo ?? false })
            else {
                out.append(windowed(RenderPage(
                    shape: page.shape, ids: page.ids, composition: nil
                )))
                continue
            }
            let frames = page.ids.map(templateFrame)
            var offset = 0
            for part in composer.plan(frames) {
                let ids = Array(
                    page.ids[offset..<min(page.ids.count, offset + part.count)]
                )
                offset += part.count
                out.append(windowed(RenderPage(
                    shape: ids.count > 1 ? page.shape : "full",
                    ids: ids,
                    composition: part.composition
                )))
            }
        }
        pagesByPost.append(out)
    }
    // The packer's plan in `replay-pagelab`'s input shape, so the whole feed
    // can be measured (fill, dead band, template spread).
    if let planPath = flagValue("--plan-json") {
        var rows: [[String: Any]] = []
        for (index, post) in posts.enumerated() {
            let plan = post.pages ?? []
            var pages: [[String: Any]] = []
            for page in plan {
                var frames: [[String: Any]] = []
                for id in page.ids {
                    guard let record = assetRecordsByID[id] else { continue }
                    var frame: [String: Any] = [
                        "id": id, "w": record.pixelWidth, "h": record.pixelHeight,
                    ]
                    if let mean = meanColorByID[id] { frame["mean"] = mean }
                    if let hint = cropHintByID[id] {
                        var out: [String: Any] = [
                            "faceRects": hint.faceRects.map {
                                ["x": $0.x, "y": $0.y,
                                 "width": $0.width, "height": $0.height]
                            },
                        ]
                        if let preferred = hint.preferredRect {
                            out["preferredRect"] = [
                                "x": preferred.x, "y": preferred.y,
                                "width": preferred.width, "height": preferred.height,
                            ]
                        }
                        if let x = hint.saliencyPointX, let y = hint.saliencyPointY {
                            out["saliencyPointX"] = x
                            out["saliencyPointY"] = y
                        }
                        frame["hint"] = out
                    }
                    frames.append(frame)
                }
                pages.append(["shape": page.shape, "frames": frames])
            }
            rows.append([
                "name": "\(index + 1) \(post.headline)", "pages": pages,
            ])
        }
        if let data = try? JSONSerialization.data(
            withJSONObject: ["posts": rows], options: []
        ) {
            try? data.write(to: expand(planPath))
            print("wrote plan to \(planPath)")
        }
    }
    if printNames {
        for (index, pages) in pagesByPost.enumerated() {
            print(String(format: "%02d %-40@ %@", index + 1,
                         posts[index].headline as NSString,
                         pages.map { $0.composition?.templateName ?? "full" }
                             .joined(separator: " ") as NSString))
        }
    }
}

// MARK: - The page, drawn the way the phone draws it

struct Frame {
    let id: String
    let image: NSImage?
    let isVideo: Bool
    let hint: HintState?
    /// width / height of the picture this tile draws. Taken from the pixels
    /// actually in hand when there are any, since the page geometry has to be the
    /// geometry of what is drawn, and from the feed's own asset table when
    /// there are not.
    let aspect: Double
}

/// One photograph, whole, in the rectangle the packer solved for it.
func drawPhotograph(_ frame: Frame, in rect: NSRect, ordinal: Int?) {
    guard let image = frame.image else {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.white.withAlphaComponent(0.45),
        ]
        NSAttributedString(string: "no pixels", attributes: attributes)
            .draw(at: NSPoint(x: rect.minX + 8, y: rect.midY))
        return
    }
    let scale = min(
        rect.width / max(1, image.size.width),
        rect.height / max(1, image.size.height)
    )
    let width = image.size.width * scale
    let height = image.size.height * scale
    let fitted = NSRect(
        x: rect.midX - width / 2, y: rect.midY - height / 2,
        width: width, height: height
    )
    image.draw(in: fitted)

    // The stored crop hint, drawn over the frame it was computed for and never
    // applied to it. Normalized rects here are Vision's, origin bottom-left,
    // which is also AppKit's, so the outline needs no flip.
    if showHints, let hint = frame.hint, let stored = hint.rect, hint.isNonFull {
        let outline = NSRect(
            x: fitted.minX + stored.x * fitted.width,
            y: fitted.minY + stored.y * fitted.height,
            width: stored.width * fitted.width,
            height: stored.height * fitted.height
        )
        let path = NSBezierPath(rect: outline.insetBy(dx: 0.5, dy: 0.5))
        path.lineWidth = 1.5
        path.setLineDash([5, 4], count: 2, phase: 0)
        NSColor.systemOrange.withAlphaComponent(0.9).setStroke()
        path.stroke()
    }

    // Hint state: a filled amber square is a computed non-full crop, a hollow
    // grey one a hint that asks for nothing (full rect or nil), and no square
    // means no hint.
    if let hint = frame.hint {
        let marker = NSRect(x: rect.maxX - 13, y: rect.maxY - 13, width: 7, height: 7)
        if hint.isNonFull {
            NSColor.systemOrange.withAlphaComponent(0.85).setFill()
            marker.fill()
        } else {
            NSColor.white.withAlphaComponent(0.35).setStroke()
            NSBezierPath(rect: marker).stroke()
        }
    }
    if frame.isVideo {
        NSColor.systemOrange.setFill()
        NSRect(x: rect.minX + 6, y: rect.maxY - 18, width: 12, height: 12).fill()
    }
    if let ordinal {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .bold),
            .foregroundColor: NSColor.white,
            .backgroundColor: NSColor.black.withAlphaComponent(0.7),
        ]
        NSAttributedString(string: " \(ordinal) ", attributes: attributes)
            .draw(at: NSPoint(x: rect.minX + 4, y: rect.minY + 4))
    }
}

/// The mount.
///
/// The phone paints it `value / (1 - alpha(y))` and the scrims bring it back to
/// one flat colour. Without `--scrims` that colour is painted directly; with
/// it, the ramp is painted and the scrims drawn over, which is what can be
/// compared with a screenshot.
func drawMount(_ color: PlateColor, in rect: NSRect, compensated: Bool) {
    guard compensated else {
        NSColor(
            calibratedRed: color.red, green: color.green, blue: color.blue,
            alpha: 1
        ).setFill()
        rect.fill()
        return
    }
    let bands = 256
    let height = rect.height / CGFloat(bands)
    for band in 0..<bands {
        // AppKit's origin is bottom-left; the compensation depends on distance
        // down the page.
        let down = (Double(bands - band) - 0.5) / Double(bands)
        let painted = color.painted(at: down * PageMetrics.height)
        NSColor(
            calibratedRed: painted.red, green: painted.green,
            blue: painted.blue, alpha: 1
        ).setFill()
        NSRect(
            x: rect.minX, y: rect.minY + CGFloat(band) * height,
            width: rect.width, height: height + 0.5
        ).fill()
    }
}

// MARK: - The chrome
//
// Drawn from `PageMetrics` and `ReplayStyle` so a sheet shows the page the
// reader meets:
//
//   FeedHeader        "Replay" 17 heavy and two 44pt circles, centred 72 below
//                     the top of the glass
//   CarouselSegments  8 below them, 3pt high, 4pt gaps
//   FeedPostCopy      the place 13 semibold over the date 13 regular, 4 apart,
//                     the date's baseline 60 above the edge
//   FeedActionRail    two 44pt circles, 10 apart, standing on that baseline
enum Chrome {
    static let margin: CGFloat = 18
    static let button = CGFloat(PageMetrics.button)
    static let buttonSpacing: CGFloat = 10
    static let headerCentre = CGFloat(PageMetrics.wordmarkCentre)
    static var segmentY: CGFloat {
        CGFloat(PageMetrics.chromeInk - PageMetrics.positionBarHeight)
    }
    static var copyBaseline: CGFloat { CGFloat(PageMetrics.copyBaseline) }

    /// A page point in AppKit's bottom-left space, for a page drawn in `rect`.
    static func y(_ down: CGFloat, in rect: NSRect, scale: CGFloat) -> CGFloat {
        rect.maxY - down * scale
    }

    static func glassCircle(centre: NSPoint, radius: CGFloat) {
        let box = NSRect(
            x: centre.x - radius, y: centre.y - radius,
            width: radius * 2, height: radius * 2
        )
        NSColor.white.withAlphaComponent(0.16).setFill()
        NSBezierPath(ovalIn: box).fill()
        NSColor.white.withAlphaComponent(0.25).setStroke()
        let ring = NSBezierPath(ovalIn: box.insetBy(dx: 0.5, dy: 0.5))
        ring.lineWidth = 1
        ring.stroke()
    }

    /// `baseline` is where the letters stand; `NSAttributedString` draws from
    /// under the descenders.
    static func shadowedText(
        _ text: String, baseline: NSPoint, font: NSFont,
        color: NSColor, tracking: CGFloat
    ) {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = 4
        shadow.shadowOffset = NSSize(width: 0, height: -1.5)
        NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: color,
            .kern: tracking,
            .shadow: shadow,
        ]).draw(at: NSPoint(x: baseline.x, y: baseline.y + font.descender))
    }

    /// Everything the reader sees on top of the photographs.
    static func draw(
        in rect: NSRect, place: String, date: String,
        pages: Int, index: Int
    ) {
        let scale = rect.height / CGFloat(PageMetrics.height)
        let left = rect.minX + margin * scale

        shadowedText(
            "Replay",
            baseline: NSPoint(
                x: left, y: y(headerCentre + 6, in: rect, scale: scale)
            ),
            font: NSFont.systemFont(ofSize: 17 * scale, weight: .heavy),
            color: .white, tracking: -0.6 * scale
        )
        let right = rect.maxX - (margin + button / 2) * scale
        let step = button + buttonSpacing
        let foot = copyBaseline - button / 2
        for (x, down) in [
            (right, headerCentre), (right - step * scale, headerCentre),
            (right, foot), (right, foot - step),
        ] {
            glassCircle(
                centre: NSPoint(x: x, y: y(down, in: rect, scale: scale)),
                radius: button / 2 * scale
            )
        }

        if pages > 1 {
            let available = (CGFloat(PageMetrics.width) - margin * 2) * scale
            let gap = 4 * scale
            let width = (available - gap * CGFloat(pages - 1)) / CGFloat(pages)
            for page in 0..<pages {
                NSColor.white
                    .withAlphaComponent(page == index ? 1 : 0.32).setFill()
                NSBezierPath(roundedRect: NSRect(
                    x: left + CGFloat(page) * (width + gap),
                    y: y(segmentY + 3, in: rect, scale: scale),
                    width: width, height: 3 * scale
                ), xRadius: 1.5 * scale, yRadius: 1.5 * scale).fill()
            }
        }

        let lineStep = CGFloat(PageMetrics.placeLine + PageMetrics.copyGap)
        for (text, weight, down) in [
            (date, NSFont.Weight.regular, copyBaseline),
            (place, .semibold, copyBaseline - lineStep),
        ] where !text.isEmpty {
            shadowedText(
                text,
                baseline: NSPoint(x: left, y: y(down, in: rect, scale: scale)),
                font: NSFont.systemFont(ofSize: 13 * scale, weight: weight),
                color: .white, tracking: 0
            )
        }
    }
}

/// The shipping scrims (`FeedScrims`), read from `PageMetrics` and drawn over a
/// finished page.
func drawScrims(in rect: NSRect) {
    let bands = 256
    let height = rect.height / CGFloat(bands)
    for band in 0..<bands {
        let down = (Double(bands - band) - 0.5) / Double(bands)
        let alpha = PageMetrics.scrimAlpha(at: down * PageMetrics.height)
        guard alpha > 0.001 else { continue }
        NSColor.black.withAlphaComponent(CGFloat(alpha)).setFill()
        NSRect(
            x: rect.minX, y: rect.minY + CGFloat(band) * height,
            width: rect.width, height: height + 0.5
        ).fill()
    }
}

/// The slot's outline, rounded where `SlotCorners` says. The radii are
/// fractions of the page's width, so every page size has the same shape.
/// AppKit's y runs up and the page's down, so "top" here is `maxY`.
func slotPath(_ slot: NSRect, corners: SlotCorners, pageWidth: CGFloat) -> NSBezierPath {
    let limit = min(slot.width, slot.height) / 2
    func radius(_ value: Double) -> CGFloat {
        min(limit, max(0, CGFloat(value) * pageWidth))
    }
    let topLeft = radius(corners.topLeading)
    let topRight = radius(corners.topTrailing)
    let bottomLeft = radius(corners.bottomLeading)
    let bottomRight = radius(corners.bottomTrailing)
    if topLeft == 0, topRight == 0, bottomLeft == 0, bottomRight == 0 {
        return NSBezierPath(rect: slot)
    }
    let path = NSBezierPath()
    path.move(to: NSPoint(x: slot.minX + bottomLeft, y: slot.minY))
    path.line(to: NSPoint(x: slot.maxX - bottomRight, y: slot.minY))
    path.appendArc(
        withCenter: NSPoint(x: slot.maxX - bottomRight, y: slot.minY + bottomRight),
        radius: bottomRight, startAngle: 270, endAngle: 360
    )
    path.line(to: NSPoint(x: slot.maxX, y: slot.maxY - topRight))
    path.appendArc(
        withCenter: NSPoint(x: slot.maxX - topRight, y: slot.maxY - topRight),
        radius: topRight, startAngle: 0, endAngle: 90
    )
    path.line(to: NSPoint(x: slot.minX + topLeft, y: slot.maxY))
    path.appendArc(
        withCenter: NSPoint(x: slot.minX + topLeft, y: slot.maxY - topLeft),
        radius: topLeft, startAngle: 90, endAngle: 180
    )
    path.line(to: NSPoint(x: slot.minX, y: slot.minY + bottomLeft))
    path.appendArc(
        withCenter: NSPoint(x: slot.minX + bottomLeft, y: slot.minY + bottomLeft),
        radius: bottomLeft, startAngle: 180, endAngle: 270
    )
    path.close()
    return path
}

/// One photograph of a templated page: the source window drawn so it exactly
/// fills its slot, clipped to it.
func drawComposedFrame(
    _ frame: Frame, window: NormalizedRect, in slot: NSRect,
    corners: SlotCorners, pageWidth: CGFloat, ordinal: Int?
) {
    let outline = slotPath(slot, corners: corners, pageWidth: pageWidth)
    guard let image = frame.image else {
        NSColor(calibratedWhite: 0.10, alpha: 1).setFill()
        outline.fill()
        return
    }
    NSGraphicsContext.saveGraphicsState()
    outline.setClip()
    let width = slot.width / CGFloat(max(1e-6, window.width))
    let height = slot.height / CGFloat(max(1e-6, window.height))
    // The window is measured from the top of the photograph and AppKit draws
    // from the bottom, so the vertical offset is taken from the far edge.
    image.draw(in: NSRect(
        x: slot.minX - CGFloat(window.x) * width,
        y: slot.minY - CGFloat(1 - window.y - window.height) * height,
        width: width, height: height
    ))
    NSGraphicsContext.restoreGraphicsState()
    if frame.isVideo {
        NSColor.systemOrange.setFill()
        NSRect(x: slot.minX + 6, y: slot.maxY - 18, width: 12, height: 12).fill()
    }
    if let ordinal {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .bold),
            .foregroundColor: NSColor.white,
            .backgroundColor: NSColor.black.withAlphaComponent(0.7),
        ]
        NSAttributedString(string: " \(ordinal) ", attributes: attributes)
            .draw(at: NSPoint(x: slot.minX + 4, y: slot.minY + 4))
    }
}

/// A whole page, in the shape the pipeline chose for it. `full` is one frame
/// bleeding to the edges; a composed page is its template's rectangles on the
/// page's plate; anything else divides the page into cells and aspect-fits one
/// photograph into each.
@MainActor
func drawPage(
    _ frames: [Frame], shape: String, composition: PageComposition?,
    in rect: NSRect, firstOrdinal: Int, soloWindow: SoloClipWindow? = nil
) {
    drawMount(
        .derived(from: frames.compactMap {
            meanColorByID[$0.id] ?? $0.image.flatMap(meanLinearRGB)
        }),
        in: rect, compensated: showScrims
    )
    defer { if showScrims { drawScrims(in: rect) } }
    func slot(_ box: NormalizedRect) -> NSRect {
        NSRect(
            x: rect.minX + CGFloat(box.x) * rect.width,
            y: rect.maxY - CGFloat(box.y + box.height) * rect.height,
            width: CGFloat(box.width) * rect.width,
            height: CGFloat(box.height) * rect.height
        )
    }
    if let soloWindow, let only = frames.first, frames.count == 1 {
        drawComposedFrame(
            only, window: soloWindow.crop, in: slot(soloWindow.rect),
            corners: .square, pageWidth: rect.width, ordinal: firstOrdinal
        )
        return
    }
    if let composition, frames.count > 1, composition.rects.count == frames.count {
        for (index, frame) in frames.enumerated() {
            drawComposedFrame(
                frame,
                window: composition.crops.indices.contains(index)
                    ? composition.crops[index] : .full,
                in: slot(composition.rects[index]),
                corners: composition.corners(at: index),
                pageWidth: rect.width,
                ordinal: firstOrdinal + index
            )
        }
        return
    }
    // The cells, the aspect-fit sizes and the offsets all come out of
    // `PageShape.photoPlacements`, the same pure function the phone calls, so a
    // sheet cannot put an edge where the phone does not.
    let placements = (frames.count > 1 ? PageShape(rawValue: shape) ?? .full : .full).photoPlacements(
        frames.map { FrameGeometry(aspect: $0.aspect, isVideo: $0.isVideo) },
        pageWidth: Double(rect.width),
        pageHeight: Double(rect.height)
    )
    for placement in placements where placement.index < frames.count {
        // AppKit's origin is bottom-left; the page reads top-down.
        let top = placement.cellY
            + (placement.cellHeight - placement.drawnHeight) / 2
            + placement.photoOffsetY
        let x = placement.cellX
            + (placement.cellWidth - placement.drawnWidth) / 2
        drawPhotograph(
            frames[placement.index],
            in: NSRect(
                x: rect.minX + CGFloat(x),
                y: rect.maxY - CGFloat(top + placement.drawnHeight),
                width: CGFloat(placement.drawnWidth),
                height: CGFloat(placement.drawnHeight)
            ),
            ordinal: firstOrdinal + placement.index
        )
    }
}

// MARK: - Render

// One page, in pixels. The gutter between cells is the phone's seam in points,
// used here as pixels, so only at 956 is a sheet the phone's geometry exactly;
// 480 is the default so that a sheet holds six posts.
let pageHeight = CGFloat(flagValue("--page-height").flatMap(Double.init) ?? 480)
let pageWidth = (pageHeight * pageAspect).rounded()
let pageGap: CGFloat = 8
// How many of a post's pages a strip shows; `--max-pages` raises it to compare
// long posts.
let maxPagesDrawn = flagValue("--max-pages").flatMap(Int.init) ?? 10
let legacyStripHeight: CGFloat = 340

struct RenderedPost {
    let index: Int
    let title: String
    let detail: String
    let body: NSImage
}

func writeJPEG(_ image: NSImage, to url: URL) {
    guard let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.82])
    else { return }
    try? jpeg.write(to: url)
}

// MARK: - The catalogue
//
// One page per template on real photographs, at phone geometry with the
// chrome. The selection rule is bypassed: this asks whether a page is good,
// while the feed sheets show which page a post gets.
struct CatalogueEntry: Decodable {
    let template: String
    let ids: [String]
    var headline: String?
    var dateline: String?
}
struct CatalogueInput: Decodable { let pages: [CatalogueEntry] }

if let cataloguePath = flagValue("--catalogue") {
    guard let data = try? Data(contentsOf: expand(cataloguePath)),
          let input = try? JSONDecoder().decode(CatalogueInput.self, from: data)
    else {
        print("cannot read catalogue at \(cataloguePath)")
        exit(1)
    }
    var drawn: [(String, NSImage)] = []
    // Several candidate frame sets may be offered for one template; the first
    // that composes is the one drawn, so the catalogue is one page per template
    // rather than one per attempt.
    var alreadyDrawn: Set<String> = []
    for entry in input.pages {
        // `--every-page` keeps repeats, for judging a run of one template.
        guard hasFlag("--every-page") || !alreadyDrawn.contains(entry.template)
        else { continue }
        guard let template = PageTemplateLibrary.all.first(where: {
            $0.name == entry.template
        }) else {
            print("unknown template \(entry.template)")
            continue
        }
        var frames: [Frame] = []
        var templateFrames: [TemplateFrame] = []
        var mean: [[Double]] = []
        for id in entry.ids {
            let image = await pixels(for: id, height: pageHeight * 1.5)
            let aspect = assetRecordsByID[id].map {
                Double(max(1, $0.pixelWidth)) / Double(max(1, $0.pixelHeight))
            } ?? image.map { Double($0.size.width / max(1, $0.size.height)) } ?? 0.75
            frames.append(Frame(
                id: id, image: image,
                isVideo: false, hint: hintByID[id], aspect: aspect
            ))
            let colour = image.flatMap(meanLinearRGB)
            if let colour { mean.append(colour) }
            templateFrames.append(TemplateFrame(
                aspect: aspect,
                hint: templateHint(id),
                meanLinearRGB: colour
            ))
        }
        guard let evaluation = TemplateSolver.evaluate(
            template, frames: templateFrames
        ), frames.allSatisfy({ $0.image != nil }) else { continue }
        alreadyDrawn.insert(entry.template)
        let composition = PageComposition(
            templateName: template.name,
            plateStyle: evaluation.plate,
            plateColor: PlateColor.derived(from: mean),
            rects: evaluation.rects.map(\.normalized),
            crops: evaluation.crops,
            fill: evaluation.fill,
            keep: evaluation.keep,
            silhouette: evaluation.silhouette
        )
        let page = NSImage(size: NSSize(width: pageWidth, height: pageHeight))
        let box = NSRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
        page.lockFocus()
        drawPage(
            frames, shape: "template", composition: composition,
            in: box, firstOrdinal: 1
        )
        if showChrome {
            Chrome.draw(
                in: box,
                place: entry.headline ?? template.name.lowercased(),
                date: entry.dateline ?? template.spec,
                pages: 4, index: 1
            )
        }
        page.unlockFocus()
        drawn.append((
            String(
                format: "%@  %@  %@  fill %.0f%%  keep %.3f",
                template.name, template.spec,
                evaluation.plate.rawValue.uppercased(),
                evaluation.fill * 100, evaluation.keep
            ),
            page
        ))
    }
    // Sheets of six pages, labelled.
    let perRow = 6
    let gap: CGFloat = 14
    let labelHeight: CGFloat = 26
    for (sheetIndex, chunk) in stride(from: 0, to: drawn.count, by: perRow)
        .map({ Array(drawn[$0..<min($0 + perRow, drawn.count)]) }).enumerated() {
        let sheet = NSImage(size: NSSize(
            width: gap + CGFloat(perRow) * (pageWidth + gap),
            height: pageHeight + gap * 2 + labelHeight
        ))
        sheet.lockFocus()
        NSColor(calibratedWhite: 0.05, alpha: 1).setFill()
        NSRect(origin: .zero, size: sheet.size).fill()
        for (offset, page) in chunk.enumerated() {
            let x = gap + CGFloat(offset) * (pageWidth + gap)
            page.1.draw(in: NSRect(
                x: x, y: gap + labelHeight, width: pageWidth, height: pageHeight
            ))
            NSAttributedString(string: page.0, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor(calibratedWhite: 0.78, alpha: 1),
            ]).draw(at: NSPoint(x: x, y: gap + 4))
        }
        sheet.unlockFocus()
        writeJPEG(sheet, to: outputURL.appendingPathComponent(
            String(format: "catalogue-%02d.jpg", sheetIndex + 1)
        ))
    }
    print("catalogue: \(drawn.count) of \(PageTemplateLibrary.all.count) templates "
        + "drawn from \(input.pages.count) candidate frame sets")
    let missing = PageTemplateLibrary.all.map(\.name)
        .filter { !alreadyDrawn.contains($0) }
    if !missing.isEmpty {
        print("  no legal frame set on this roll for: \(missing.joined(separator: ", "))")
    }
    exit(0)
}

var summary: [String] = []
var rendered: [RenderedPost] = []
var parityFailures: [String] = []
var parityChecked = 0
var framesSeen = 0
var framesWithNonFullHint = 0
var framesWithoutPixels = 0

for (index, post) in posts.enumerated() {
    if let onlyIndices, !onlyIndices.contains(index) { continue }
    var frames: [Frame] = []
    var missing = 0
    let requestHeight = legacyStrip ? legacyStripHeight : pageHeight * 1.5
    for id in post.assetIDs.prefix(48) {
        let image = await pixels(for: id, height: requestHeight)
        if image == nil { missing += 1 }
        framesSeen += 1
        let hint = hintByID[id]
        if hint?.isNonFull == true { framesWithNonFullHint += 1 }
        let recorded = assetRecordsByID[id].map {
            Double(max(1, $0.pixelWidth)) / Double(max(1, $0.pixelHeight))
        }
        frames.append(Frame(
            id: id,
            image: image,
            isVideo: metaByID[id]?.isVideo ?? false,
            hint: hint,
            aspect: image.map { Double($0.size.width) / Double(max(1, $0.size.height)) }
                ?? recorded ?? 0.75
        ))
    }
    framesWithoutPixels += missing

    // A dump row's `drawnLayout` wins. A dump without it falls back to the
    // derivation, and a derived mosaic is refused for a row with any video
    // frame, because the app never tiles motion (`PostLayout.available`).
    let derived = Layout.of(archetype: post.archetype, frameCount: post.assetIDs.count)
    var layout = post.layout.flatMap(Layout.init(rawValue:)) ?? derived
    if layout == .mosaic, frames.contains(where: \.isVideo) {
        // An explicit "mosaic" also gives way to the video rule, as the app's
        // `resolve` does.
        layout = .carousel
    }
    // The dumped page plan wins over everything; the post-level shape is the
    // fallback.
    let frameByID = Dictionary(frames.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    let pages: [(shape: String, frames: [Frame], composition: PageComposition?,
                 soloWindow: SoloClipWindow?)]
    if index < pagesByPost.count {
        // The templated plan, chosen for the whole feed in order, so that the
        // ledger is the feed's and not this post's.
        pages = pagesByPost[index].map {
            ($0.shape, $0.ids.compactMap { frameByID[$0] }, $0.composition,
             $0.soloWindow)
        }
    } else if let plan = post.pages, !plan.isEmpty {
        pages = plan.map {
            ($0.shape, $0.ids.compactMap { frameByID[$0] }, nil, nil)
        }
    } else {
        pages = layout.pages(frames).map {
            ($0.count > 1 ? "tiles" : "full", $0, nil, nil)
        }
    }
    // Parity: every rectangle about to be drawn is re-solved from the
    // template's name and compared with the plan.
    if checkParity {
        for page in pages {
            guard let composition = page.composition,
                  let template = PageTemplateLibrary.all.first(where: {
                      $0.name == composition.templateName
                  })
            else { continue }
            let solved = TemplateSolver.evaluate(
                template,
                frames: page.frames.map { frame in
                    TemplateFrame(
                        aspect: assetRecordsByID[frame.id].map {
                            Double(max(1, $0.pixelWidth))
                                / Double(max(1, $0.pixelHeight))
                        } ?? frame.aspect,
                        hint: templateHint(frame.id),
                        meanLinearRGB: meanColorByID[frame.id]
                    )
                }
            )
            guard let solved, solved.rects.count == composition.rects.count else {
                parityFailures.append(
                    "post \(index + 1) \(composition.templateName): re-solve failed"
                )
                continue
            }
            for (drawn, expected) in zip(composition.rects, solved.rects) {
                let dx = abs(drawn.x * PageMetrics.width - expected.x)
                let dy = abs(drawn.y * PageMetrics.height - expected.y)
                let dw = abs(drawn.width * PageMetrics.width - expected.width)
                let dh = abs(drawn.height * PageMetrics.height - expected.height)
                if max(max(dx, dy), max(dw, dh)) > 0.5 {
                    parityFailures.append(
                        "post \(index + 1) \(composition.templateName): "
                            + String(format: "%.2f/%.2f/%.2f/%.2f", dx, dy, dw, dh)
                    )
                }
            }
            parityChecked += 1
        }
    }
    let title = String(
        format: "%02d %@/%@ | %@ — %@",
        index + 1, post.lens, post.archetype, post.headline, post.subhead
    )
    // The page shapes, in order, so the sheet's label says what the reader
    // will actually swipe through rather than one post-level word for it.
    let shapeRun = pages.map { page -> String in
        // The label names the template, or the packer's shape where no
        // template holds the page.
        if let name = page.composition?.templateName { return name }
        switch page.shape {
        case "full": return "1"
        case "tiles": return "T\(page.frames.count)"
        case "grid": return "G6"
        case "stack": return "S3"
        case "band": return "B2"
        default: return "?"
        }
    }.joined(separator: " ")
    let detail = "\(layout.rawValue.uppercased())  \(post.assetIDs.count)f / "
        + "\(pages.count)p  [\(shapeRun)]"
    summary.append(
        title + " | \(post.assetIDs.count) assets, \(missing) unmatched"
            + " | \(layout.rawValue) \(pages.count) page(s) [\(shapeRun)]"
    )
    guard !frames.isEmpty else { continue }

    let body: NSImage
    if legacyStrip {
        // The filmstrip: every frame at its own aspect, all one height.
        let drawn = frames.compactMap { frame -> (NSImage, Frame)? in
            guard let image = frame.image else { return nil }
            return (image, frame)
        }
        guard !drawn.isEmpty else { continue }
        let widths = drawn.map { legacyStripHeight * $0.0.size.width / max(1, $0.0.size.height) }
        let totalWidth = widths.reduce(0, +) + 6 * CGFloat(drawn.count - 1)
        body = NSImage(size: NSSize(width: totalWidth, height: legacyStripHeight))
        body.lockFocus()
        NSColor.black.setFill()
        NSRect(x: 0, y: 0, width: totalWidth, height: legacyStripHeight).fill()
        var x: CGFloat = 0
        for (offset, pair) in drawn.enumerated() {
            let rect = NSRect(x: x, y: 0, width: widths[offset], height: legacyStripHeight)
            pair.0.draw(in: rect)
            if pair.1.isVideo {
                NSColor.systemOrange.setFill()
                NSRect(x: x + 6, y: legacyStripHeight - 18, width: 12, height: 12).fill()
            }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .bold),
                .foregroundColor: NSColor.white,
                .backgroundColor: NSColor.black.withAlphaComponent(0.7),
            ]
            NSAttributedString(string: " \(offset + 1) ", attributes: attributes)
                .draw(at: NSPoint(x: x + 4, y: 4))
            x += widths[offset] + 6
        }
        body.unlockFocus()
    } else {
        // An image wider than the graphics backing store comes back black from
        // `lockFocus` with no error, so clamp the strip and say so in the
        // summary.
        let widthCap = Int((8000 - pageGap) / (pageWidth + pageGap))
        let drawable = min(maxPagesDrawn, max(1, widthCap))
        if pages.count > drawable {
            summary.append("    (strip shows the first \(drawable) of "
                           + "\(pages.count) pages)")
        }
        let shown = Array(pages.prefix(drawable))
        let totalWidth = pageWidth * CGFloat(shown.count) + pageGap * CGFloat(shown.count - 1)
        body = NSImage(size: NSSize(width: totalWidth, height: pageHeight))
        body.lockFocus()
        NSColor(calibratedWhite: 0.05, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: totalWidth, height: pageHeight).fill()
        var ordinal = 1
        for (offset, page) in shown.enumerated() {
            let rect = NSRect(
                x: CGFloat(offset) * (pageWidth + pageGap), y: 0,
                width: pageWidth, height: pageHeight
            )
            drawPage(
                page.frames, shape: page.shape, composition: page.composition,
                in: rect, firstOrdinal: ordinal, soloWindow: page.soloWindow
            )
            ordinal += page.frames.count
            if showChrome {
                // A post with a place carries the date in its subhead, and one
                // without carries it in its headline.
                let hasPlace = !post.subhead.isEmpty
                Chrome.draw(
                    in: rect,
                    place: hasPlace ? post.headline : "",
                    date: hasPlace ? post.subhead : post.headline,
                    pages: pages.count, index: offset
                )
            }
            // The page dots the reader actually sees along the top of a
            // multi-page post.
            if !showChrome, shown.count > 1 || pages.count > 1 {
                let span = min(pageWidth - 24, CGFloat(pages.count) * 16)
                let step = span / CGFloat(pages.count)
                for dot in 0..<pages.count {
                    let dotRect = NSRect(
                        x: rect.midX - span / 2 + CGFloat(dot) * step,
                        y: rect.maxY - 14, width: step - 4, height: 3
                    )
                    NSColor.white.withAlphaComponent(dot == offset ? 0.95 : 0.35).setFill()
                    dotRect.fill()
                }
            }
        }
        body.unlockFocus()
    }

    let name = String(format: "%02d-%@-%@.jpg", index + 1, post.archetype, slug(post.headline))
    writeJPEG(body, to: outputURL.appendingPathComponent(name))
    rendered.append(RenderedPost(index: index + 1, title: title, detail: detail, body: body))
}

// MARK: - Audit sheets

// Every sheet says what it is and what it leaves out.
let banner: String = {
    if legacyStrip {
        return "LEGACY STRIP — raw-aspect thumbnails, NOT what the phone shows. "
            + "No page shape, no mount. For comparison only."
    }
    var line = "Pages as the phone draws them: \(Int(pageWidth))x\(Int(pageHeight)) "
        + "(\(String(format: "%.3f", pageAspect)) — iPhone 16 Pro Max). "
    if noTemplates {
        line += "TEMPLATES OFF — multi-photo pages drawn the pre-2026-08-07 way: "
            + "whole, in rows. "
    } else {
        line += "Multi-photo pages are TEMPLATED: a slot is filled by its crop "
            + "(cap 0.86, no faceRect intersected). Solo PHOTOGRAPH pages are "
            + "whole. A solo CLIP whose fit would fall below the roll's own "
            + "page (0.614) is drawn through `SoloClipPage`'s window: full "
            + "width, centred, cropped to 3:4 and no deeper, unless a faceRect "
            + "refuses it. "
    }
    line += "Every page stands on one flat mount. "
    line += "NOT drawn: caption + scrims, chrome, motion, video playback. "
    line += "Crop hints: \(framesWithNonFullHint) of \(framesSeen) frames carry a "
        + "non-full one; amber square = such a frame, and on a solo page nothing "
        + "applies it."
    if parityChecked > 0 {
        line += " Parity: \(parityChecked) composed pages re-solved, "
            + "\(parityFailures.count) disagreed by more than 0.5pt."
    }
    if thumbsDirectory != nil {
        line += " Pixels from local thumbnails, not full-resolution originals."
    }
    if framesWithoutPixels > 0 {
        line += " \(framesWithoutPixels) frame(s) had no pixels available."
    }
    return line
}()

let sheetWidth: CGFloat = 2400
let bannerHeight: CGFloat = 34
let sheetLabelHeight: CGFloat = 30
let sheetRowHeight: CGFloat = legacyStrip ? 190 : 300
let labelAttributes: [NSAttributedString.Key: Any] = [
    .font: NSFont.monospacedSystemFont(ofSize: 15, weight: .semibold),
    .foregroundColor: NSColor.white,
]
let detailAttributes: [NSAttributedString.Key: Any] = [
    .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
    .foregroundColor: NSColor(calibratedWhite: 0.62, alpha: 1),
]
let bannerAttributes: [NSAttributedString.Key: Any] = [
    .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium),
    .foregroundColor: legacyStrip
        ? NSColor.systemOrange
        : NSColor(calibratedRed: 0.55, green: 0.78, blue: 0.98, alpha: 1),
]

let chunkSize = max(1, perSheet)
for (sheetIndex, chunk) in stride(from: 0, to: rendered.count, by: chunkSize)
    .map({ Array(rendered[$0..<min($0 + chunkSize, rendered.count)]) }).enumerated() {
    let rowHeight = sheetRowHeight + sheetLabelHeight
    let sheet = NSImage(size: NSSize(
        width: sheetWidth,
        height: bannerHeight + rowHeight * CGFloat(chunk.count)
    ))
    sheet.lockFocus()
    NSColor(calibratedWhite: 0.047, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: sheet.size.width, height: sheet.size.height).fill()
    NSAttributedString(string: banner, attributes: bannerAttributes)
        .draw(in: NSRect(x: 10, y: sheet.size.height - bannerHeight + 4,
                         width: sheetWidth - 20, height: bannerHeight - 6))
    for (row, post) in chunk.enumerated() {
        let rowBottom = sheet.size.height - bannerHeight - CGFloat(row + 1) * rowHeight
        let scale = sheetRowHeight / post.body.size.height
        let drawWidth = min(post.body.size.width * scale, sheetWidth)
        post.body.draw(
            in: NSRect(x: 0, y: rowBottom, width: drawWidth, height: sheetRowHeight),
            from: NSRect(
                x: 0, y: 0,
                width: min(post.body.size.width, sheetWidth / scale),
                height: post.body.size.height
            ),
            operation: .sourceOver,
            fraction: 1
        )
        NSAttributedString(string: post.title, attributes: labelAttributes)
            .draw(at: NSPoint(x: 8, y: rowBottom + sheetRowHeight + 12))
        NSAttributedString(string: post.detail, attributes: detailAttributes)
            .draw(at: NSPoint(x: 8, y: rowBottom + sheetRowHeight - 2))
    }
    sheet.unlockFocus()
    writeJPEG(sheet, to: outputURL.appendingPathComponent(
        String(format: "sheet-%02d.jpg", sheetIndex + 1)
    ))
}

let summaryText = ([banner, ""] + summary).joined(separator: "\n")
try? summaryText.write(
    to: outputURL.appendingPathComponent("feed-summary.txt"),
    atomically: true,
    encoding: .utf8
)
print(summaryText)
print("rendered \(rendered.count) posts to \(outputURL.path)")
if checkParity {
    print("parity: \(parityChecked) composed pages re-solved from their template, "
        + "\(parityFailures.count) failures")
    for failure in parityFailures.prefix(20) { print("  \(failure)") }
    if !parityFailures.isEmpty { exit(2) }
}
