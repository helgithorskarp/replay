import AppKit
import CoreImage
import Foundation
import Photos
import ReplayCore

// Renders a feed as images so it can be *looked at* off-device.
//
// WHAT THIS DRAWS, AND WHY IT CHANGED (2026-08-05)
// ------------------------------------------------
// Until today this tool drew every post as a horizontal filmstrip of raw-aspect
// thumbnails. That is not what the phone shows, and every eye-judgement made off
// these sheets inherited the difference. The phone shows one PAGE per swipe,
// shaped like the screen, with the photograph aspect-FIT inside it over a
// blurred, dimmed render of itself (`ReplayApp/UI/PostTemplates.swift`,
// `AssetImageView` + `AmbientImageRenderer`). A landscape photograph therefore
// occupies about a third of the page, and the rest is ambience. A filmstrip
// hides that completely: it shows landscape and portrait at the same size, so
// post shape — the thing this project is currently being judged on — is exactly
// what the old sheets could not show.
//
// So a page is now drawn as a page. `--legacy-strip` reproduces the old
// geometry from the same pixels, which is how the two are compared.
//
// ON CROPPING — THE NEGATIVE THAT STOPPED BEING ONE (2026-08-07)
// --------------------------------------------------------------
// Until the template library shipped, this comment recorded a defect: 512 of
// the device feed's 633 delivered frames carried a computed, non-full
// `CropHint.preferredRect` and NOTHING EVER APPLIED ONE. Every display path was
// aspect-fit and `ExportService` took the parameter as `crop _:`.
//
// A MULTI-PHOTOGRAPH PAGE NOW DRAWS ITS CROP. `PageTemplateLibrary` gives each
// such page a template and each photograph on it a source window, both of them
// solved in ReplayCore, and this renderer draws exactly those rectangles —
// which is the whole reason it links ReplayCore rather than owning a second
// page geometry. `--parity` re-solves every page from its template name and
// refuses to finish if any rectangle differs by more than half a point.
//
// SOLO pages are unchanged: they are still aspect-fit over their own ambience,
// exactly as the phone draws them, and the amber hint marker still says which
// of them carry a rectangle nothing uses.
//
// USAGE
//   replay-feed-render <pulled-index-v1.json> <output-dir> [options]
//   replay-feed-render <snapshot.json> <output-dir> <posts-dump.json> [options]
//
//   --thumbs DIR     take pixels from a local thumbnail folder (NAME.jpg)
//                    instead of PhotoKit. Needed on machines where Photos
//                    access is denied, and makes the tool reproducible.
//   --idmap FILE     JSON {feedAssetID: thumbnailName} used with --thumbs
//                    (Tools/loop/work/arch-0805/dev2lib.json).
//   --page W:H       page aspect. Default 440:956, an iPhone 16 Pro Max in
//                    points — the phone this feed was pulled from.
//   --page-height N  how tall one drawn page is, in pixels. Default 480, which
//                    is a sheet-sized page. Pass 956 to draw at TRUE phone
//                    geometry: the two-point gutter between cells is an
//                    absolute number, so at 480 it is more than twice the gap
//                    the phone shows and the page is not quite the phone's.
//   --only A,B,C     render only these 0-based post indices.
//   --per-sheet N    posts per audit sheet (default 6).
//   --max-pages N    pages drawn per post strip (default 10).
//   --legacy-strip   draw the pre-2026-08-05 filmstrip instead of pages.
//   --hints          outline each frame's stored crop hint on a SOLO page,
//                    where nothing applies it.
//   --no-templates   draw multi-photograph pages the way the app drew them
//                    before the template library, for a before/after off the
//                    same pixels.
//   --parity         re-solve every composed page from its template name and
//                    exit non-zero if any rectangle moves by over 0.5pt.
//   --names          print the template each page takes, one line per post.
//   --scrims         draw the two shipping scrims over each page, and paint the
//                    plate compensated underneath them, so the sheet is the
//                    phone's own composite rather than the colour it resolves
//                    to. Still no wordmark, position bar, caption or buttons.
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

// The page is the phone's screen, not a nominal 9:16. `FeedView` renders every
// page `.ignoresSafeArea()`, so the page IS the display: 440x956 points on the
// iPhone 16 Pro Max this feed came off. The difference is not cosmetic — a 4:3
// landscape frame fills 42% of a 9:16 page and 35% of this one, and how much
// ambience surrounds a frame is the whole point of drawing pages at all.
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
/// them. Only the fields the packer reads are filled in; everything else keeps
/// `AssetRecord`'s defaults, because a renderer that invented a `sourceHint` or
/// a coordinate would be inventing evidence.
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

/// THE EMBEDDING SIDECAR, beside the snapshot, in the device's own 768-d space.
///
/// The packer refuses to put two frames of one continuous take on one page
/// (`FrameGeometry.repeatKey`), and it can only do that where it can compare
/// the pixels. Without this the sheets would draw the pre-0814 page for every
/// clip run in the feed and be believed anyway — the same class of divergence
/// as a sheet that re-implements the packer. The line below is the proof it
/// loaded; a run that prints `sidecar: none` is a run whose clip pages are not
/// the phone's.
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

/// THE PAGE PLAN OF A PERSISTED FEED, run through the phone's own packer.
///
/// A pulled `index-v1.json` carries no plan, and until 2026-08-06 this renderer
/// answered that with a hand-rolled `Layout.pages` that only ever emits `tiles`
/// and `full` — never `grid`, `stack` or `band` — and cuts the pages in
/// different places. On post 26 of the pulled device feed the phone draws
/// `[T4 G6 T3]` and the sheets drew `[T5 T4 T4]`; `T5` is a shape `PagePacker`
/// CANNOT produce (`tiles.capacity == [3, 4]`, and `admits` rejects its
/// landscape spanning cell for portrait frames). So every eye verdict ever
/// taken off a device-feed sheet was judged against pages the phone never drew.
/// This is the same class of defect as a harness that loads a model the app
/// does not, and it does not survive this run.
///
/// `nil` only when the post cannot be measured at all — an unknown archetype or
/// a frame missing from the asset table — in which case the caller keeps the
/// old derivation rather than guessing.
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
    /// The DRAWN layout as the pipeline dumped it. The renderer must not
    /// re-derive shape from the archetype: the ranker re-shapes posts (form
    /// substitution) and the conditional-mosaic rule refuses tiles for video
    /// or disagreeing dimensions, and a sheet that re-derives silently draws
    /// a feed the phone does not show. nil on dumps older than the field.
    let layout: String?
    /// The PAGE PLAN the pipeline decided: one entry per swipe, each naming
    /// its shape and the frames on it. The renderer DRAWS THIS and does not
    /// re-derive it — a sheet that re-implements the packer is a sheet that
    /// will one day disagree with the phone and be believed anyway.
    /// nil on dumps older than the field, which fall back to the derivation.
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
            // A persisted feed carries no plan, so the plan is RECOMPUTED with
            // the packer the phone itself runs. It used to fall back to a
            // derivation that could only draw `tiles` and `full` — see
            // `packedPlan` for what that cost.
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

// MARK: - Crop hints (recorded, marked, never applied)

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
/// The SAME hints, as `ReplayCore` wants them — Vision's own space, origin
/// bottom-left, faces and saliency included. The template library's crop solver
/// reads these, so a sheet crops where the phone crops.
var cropHintByID: [String: CropHint] = [:]
/// THE SALIENT BOXES, off the signals rather than off the hints — the hint has
/// only ever carried their centre. Read here so a rendered sheet places frames
/// in slots by the same subject geometry the phone places them by; PARITY IS
/// PERMANENT, and an index written before the field existed simply has none.
var salientRectsByID: [String: [NormalizedRect]] = [:]
@MainActor func templateHint(_ id: String) -> TemplateCropHint? {
    cropHintByID[id].map {
        TemplateCropHint($0, salientRects: salientRectsByID[id] ?? [])
    }
}
// A LIBRARY SNAPSHOT CARRIES NO HINTS, ONLY THE FACES THEY ARE BUILT FROM, and
// the difference used to be invisible because nothing on a solo page read one.
// `CropPlanner.hint` on the phone is `faceRects: signal?.faceRects ?? []`, so
// the same faces are the same hint — and without this a sheet rendered from a
// snapshot crops a clip the phone refuses to crop, which is the parity bug this
// whole instrument exists to prevent. A pulled state's own `cropHints` still
// win: they are the record, this is the reconstruction.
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
            // not clip it" — which is what the app does to every solo frame.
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

/// A CLIP'S THUMBNAIL IN THIS FOLDER IS A FILMSTRIP, and every sheet drawn from
/// one has been a lie about the page.
///
/// `Tools/loop/work/thumbs` stores a video as N sampled frames laid side by
/// side — 3568x400 for a 3840x2160 clip, which is five 713x400 frames — and
/// this tool drew the whole strip into the page as if it were the poster. On a
/// solo page that was survivable, because a 8.9:1 image aspect-fit into a 0.46
/// page is a thin band either way; the moment a page CROPS — a composed slot,
/// or `SoloClipPage`'s window — it is not survivable at all: the crop lands on
/// four repeats of one face and the sheet shows a page the phone never draws.
///
/// The strip is self-describing: its frames are the asset's own shape, so the
/// count is the strip's aspect over the asset's, and a strip of one is a
/// poster. Only an image at least half a frame wider than the asset's aspect is
/// treated as one, so a photograph — and a video already stored as a poster —
/// is returned untouched.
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

// MARK: - The templates, chosen for the WHOLE feed in order

/// One page the reader swipes, after the template library has had it.
struct RenderPage {
    let shape: String
    let ids: [String]
    /// `nil` for a solo page, a page holding a clip, and a page no template can
    /// hold — all three draw the way the app drew them before.
    let composition: PageComposition?
    /// THE LONE CLIP'S WINDOW, from `SoloClipPage` — the same pure function the
    /// phone calls, never a second answer. `nil` on every page but a solo clip
    /// the roll's own page is worth cropping for.
    var soloWindow: SoloClipWindow?
}

/// THE COLOUR A FRAME AVERAGES TO, in linear light, from a 16x16 downsample —
/// the same quantity `VisionAdapter.meanLinearRGB` records on the phone, read
/// here from whatever pixels this run has, because a pulled index written
/// before the field existed carries none.
///
/// It decides the PLATE, and it decides whether a set of photographs is a
/// typology — which decides whether a page gets a hero or gets equality. So it
/// cannot be skipped for the pages that are not being drawn: the ledger has to
/// walk the whole feed or a `--only` sheet shows a different feed.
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
    // Every frame that shares a page with another, across the WHOLE queue.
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
            // NO COMPOSED PAGE HOLDS A CLIP (0822). The packer cannot plan
            // one, and a page arriving from a persisted index is refused here
            // on the same sentence: a frame with motion in it gets a page.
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
    // The packer's plan, in `replay-pagelab`'s own input shape, so the whole
    // feed can be MEASURED — fill, dead band, template spread — by the same
    // instrument that proved the port against the design.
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

let ciContext = CIContext()

/// `AmbientImageRenderer.render` verbatim: a 96px-longest-side downsample,
/// gaussian sigma 7, saturation 0.88, no brightness change. Doing it at full
/// resolution with a big radius looks similar and is not the same thing — the
/// downsample is what makes the ambience a wash of colour rather than a
/// recognisable soft copy of the photograph.
func ambientRender(_ image: NSImage) -> NSImage? {
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let cgImage = rep.cgImage else { return nil }
    let source = CIImage(cgImage: cgImage)
    let longest = max(source.extent.width, source.extent.height)
    guard longest > 0 else { return nil }
    let scale = min(1, 96 / longest)
    let downsampled = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    let adjusted = downsampled
        .clampedToExtent()
        .applyingGaussianBlur(sigma: 7)
        .cropped(to: downsampled.extent)
        .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.88])
    guard let output = ciContext.createCGImage(adjusted, from: adjusted.extent)
    else { return nil }
    return NSImage(
        cgImage: output,
        size: NSSize(width: adjusted.extent.width, height: adjusted.extent.height)
    )
}

struct Frame {
    let id: String
    let image: NSImage?
    let ambient: NSImage?
    let isVideo: Bool
    let hint: HintState?
    /// width / height of the picture this tile draws. Taken from the pixels
    /// actually in hand when there are any — the page geometry has to be the
    /// geometry of what is drawn — and from the feed's own asset table when
    /// there are not.
    let aspect: Double
}

/// One tile: black base, the ambience filling the tile at 1.12x under a 30%
/// black wash, then the photograph aspect-fit and whole. `AssetImageView`.
///
/// `photoOffsetY` moves the PHOTOGRAPH inside the tile, positive DOWN the page,
/// exactly as `AssetImageView`'s `.offset(y:)` does on the phone. The black
/// base and the ambience never move: they are what fills the page to its edges.
func drawTile(
    _ frame: Frame, in rect: NSRect, ordinal: Int?, photoOffsetY: CGFloat = 0,
    /// `false` draws the page's GROUND only — black plus the ambience — for a
    /// lone clip whose picture is drawn afterwards through its own window.
    /// Everything below the ambience is unchanged, which is the point: the
    /// page keeps filling edge to edge exactly as it does today.
    drawPhotograph: Bool = true
) {
    NSColor.black.setFill()
    rect.fill()
    if let ambient = frame.ambient {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).setClip()
        let scale = max(
            rect.width / max(1, ambient.size.width),
            rect.height / max(1, ambient.size.height)
        ) * 1.12
        let width = ambient.size.width * scale
        let height = ambient.size.height * scale
        ambient.draw(in: NSRect(
            x: rect.midX - width / 2, y: rect.midY - height / 2,
            width: width, height: height
        ))
        NSColor.black.withAlphaComponent(0.30).setFill()
        rect.fill()
        NSGraphicsContext.restoreGraphicsState()
    }
    guard drawPhotograph else { return }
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
    // AppKit's origin is bottom-left, so moving the photograph DOWN the page
    // is a NEGATIVE y here.
    let fitted = NSRect(
        x: rect.midX - width / 2, y: rect.midY - height / 2 - photoOffsetY,
        width: width, height: height
    )
    image.draw(in: fitted)

    // The stored crop hint, drawn over the frame it was computed for and never
    // applied to it. Normalized rects here are Vision's, origin bottom-left,
    // which is also AppKit's — so the outline needs no flip.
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

    // Hint state, always. Filled amber square = a computed non-full crop that
    // the app throws away; hollow grey = a hint that asks for nothing (full
    // rect, or nil meaning "letterbox me"); nothing = no hint recorded.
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

/// THE PLATE.
///
/// On the phone it is painted `value / (1 - alpha(y))` and the shipping scrims
/// bring it back down, so what the eye sees is one flat colour. THIS TOOL DOES
/// NOT DRAW CHROME, so by default it paints the flat colour directly — the
/// composite, which is the thing a sheet exists to show. Pass `--scrims` and it
/// paints the compensated ramp and draws the scrims over the page instead,
/// which is the same picture arrived at the phone's way and the only setting in
/// which a sheet can be diffed against a screenshot.
func drawPlate(_ color: PlateColor, in rect: NSRect, compensated: Bool) {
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
        // AppKit's origin is bottom-left; the compensation is a function of
        // distance DOWN the page.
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

// MARK: - The chrome, drawn and never designed
//
// Transcribed from `ReplayApp/UI/FeedView.swift` as it ships. NOTHING here is a
// surface: no composition in the template library asks one pixel of it to move,
// and it is drawn only so a sheet shows the page the reader actually meets —
// the wordmark over the top row, the position bar across whatever is at y=116,
// the caption over the foot. Three rounds of judges asked for pages with the
// chrome on and got pages without it.
//
//   FeedScrims        top 178 at .52/.16/clear · bottom 250 at clear/.16@.42/
//                     .46@.74/.72
//   FeedHeader        .padding(.top, max(safeTop,44)+6) · "Replay" 17 .heavy
//                     tracking −0.55 · two 40pt glass circles, trailing 18
//   CarouselSegments  y = max(safeTop,48)+8+46 = 116 · 3pt · 4pt gaps
//   PostCopyView      bottom max(safeBottom,20)+26 = 896 · 11/semibold/
//                     tracking 1.6/78% UPPERCASE over 17/semibold/SERIF
//                     (New York), 5pt apart, and the second line is drawn only
//                     for a post that HAS a place — a date-led post prints the
//                     eyebrow alone. The 0821 lockup's 30pt serif is retired:
//                     "place name too big, i dont like it". Its 20.4pt line
//                     height is where `PageMetrics.captionTop` and both guards
//                     derived from it come from, so the numbers are read off
//                     `PageMetrics` here rather than transcribed again.
//   FeedActionRail    two 46pt glass circles, trailing 14, spacing 14
enum Chrome {
    static let safeTop: CGFloat = 62
    static let safeBottom: CGFloat = 34
    /// The place line's point size, and its line height READ OFF
    /// `PageMetrics` — which is where every guard derived from it is computed,
    /// so a sheet and the guard cannot disagree about how tall the copy is.
    static let placeSize: CGFloat = 17
    static var placeLine: Double { PageMetrics.placeLine }
    static var headerTop: CGFloat { max(safeTop, 44) + 6 }
    static var segmentY: CGFloat { max(safeTop, 48) + 8 + 46 }
    static var copyBottom: CGFloat { CGFloat(PageMetrics.height) - (max(safeBottom, 20) + 26) }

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

    /// NEW YORK AT A WEIGHT, which is what `.system(design: .serif)` resolves
    /// to on the phone. `NSFont` has no serif-design constructor, so the family
    /// is named — and the system face is the fallback rather than a crash,
    /// because a sheet drawn in the wrong face is a smaller lie than no sheet.
    static func serif(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: "New York",
            .traits: [NSFontDescriptor.TraitKey.weight: weight],
        ])
        return NSFont(descriptor: descriptor, size: size)
            ?? NSFont.systemFont(ofSize: size, weight: weight)
    }

    static func shadowedText(
        _ text: String, at origin: NSPoint, font: NSFont,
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
        ]).draw(at: origin)
    }

    /// Everything the reader sees on top of the photographs.
    static func draw(
        in rect: NSRect, headline: String, dateline: String,
        pages: Int, index: Int
    ) {
        let scale = rect.height / CGFloat(PageMetrics.height)
        let left = rect.minX + 18 * scale

        shadowedText(
            "Replay",
            at: NSPoint(x: left, y: y(headerTop + 8 + 17, in: rect, scale: scale)),
            font: NSFont.systemFont(ofSize: 17 * scale, weight: .heavy),
            color: .white, tracking: -0.55 * scale
        )
        for centreX in [
            rect.maxX - (18 + 20) * scale, rect.maxX - (18 + 20 + 50) * scale,
        ] {
            glassCircle(
                centre: NSPoint(
                    x: centreX, y: y(headerTop + 20, in: rect, scale: scale)
                ),
                radius: 20 * scale
            )
        }

        if pages > 1 {
            let available = (CGFloat(PageMetrics.width) - 36) * scale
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

        // The place line is drawn only when there IS a place; a date-led post
        // prints the eyebrow alone and the eyebrow sits where the place would
        // have started, which is the phone's own stack collapsing by one line.
        let placeTop = copyBottom - CGFloat(Chrome.placeLine)
        if !headline.isEmpty {
            shadowedText(
                headline,
                at: NSPoint(x: left, y: y(copyBottom, in: rect, scale: scale)),
                font: serif(size: Chrome.placeSize * scale, weight: .semibold),
                color: .white, tracking: 0
            )
        }
        shadowedText(
            dateline.uppercased(),
            at: NSPoint(
                x: left,
                y: y(headline.isEmpty ? copyBottom
                        : placeTop - CGFloat(PageMetrics.copyGap),
                     in: rect, scale: scale)
            ),
            font: NSFont.systemFont(ofSize: 11 * scale, weight: .semibold),
            color: NSColor.white.withAlphaComponent(0.78),
            tracking: 1.6 * scale
        )

        let railX = rect.maxX - (14 + 23) * scale
        for down in [copyBottom - 23, copyBottom - 23 - 60] {
            glassCircle(
                centre: NSPoint(x: railX, y: y(down, in: rect, scale: scale)),
                radius: 23 * scale
            )
        }
    }
}

/// THE SHIPPING SCRIMS, read from `PageMetrics` and drawn over a finished page.
///
/// They are drawn, never designed: this is `FeedScrims` as it ships, and the
/// only reason the tool can draw them at all is that the template library had
/// to measure them to refuse compositions that park a photograph under the
/// heaviest part of one.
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

/// THE SLOT'S OWN OUTLINE, rounded exactly where `SlotCorners` says.
///
/// The radii are solved in `ReplayCore` and are fractions of the PAGE's width;
/// this multiplies by the drawn page's width and nothing else, so a sheet at
/// 480pt tall and a phone at 956 wear the same shape rather than the same
/// number of pixels. AppKit's y runs UP and the page's runs DOWN, so "top"
/// here is `maxY`.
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
/// fills its slot, clipped to it. No letterbox, so no ambience and no dead band.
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
    // The window is measured from the TOP of the photograph and AppKit draws
    // from the bottom, so the vertical offset is taken from its far edge.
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
func drawPage(
    _ frames: [Frame], shape: String, composition: PageComposition?,
    in rect: NSRect, firstOrdinal: Int, soloWindow: SoloClipWindow? = nil
) {
    NSColor.black.setFill()
    rect.fill()
    guard frames.count > 1 else {
        if let only = frames.first {
            // THE LONE CLIP'S PAGE. The ambience still fills the page edge to
            // edge — nothing about the page changes except the size of the
            // moving picture on it — and the picture is drawn through its
            // window by the same arithmetic every composed slot uses.
            if let soloWindow {
                drawTile(only, in: rect, ordinal: nil, drawPhotograph: false)
                let box = soloWindow.rect
                let slot = NSRect(
                    x: rect.minX + CGFloat(box.x) * rect.width,
                    y: rect.maxY - CGFloat(box.y + box.height) * rect.height,
                    width: CGFloat(box.width) * rect.width,
                    height: CGFloat(box.height) * rect.height
                )
                drawComposedFrame(
                    only, window: soloWindow.crop, in: slot,
                    corners: .square, pageWidth: rect.width,
                    ordinal: firstOrdinal
                )
            } else {
                drawTile(only, in: rect, ordinal: firstOrdinal)
            }
        }
        if showScrims { drawScrims(in: rect) }
        return
    }
    if let composition, composition.rects.count == frames.count {
        drawPlate(composition.plateColor, in: rect, compensated: showScrims)
        for (index, frame) in frames.enumerated() {
            let box = composition.rects[index]
            let slot = NSRect(
                x: rect.minX + CGFloat(box.x) * rect.width,
                y: rect.maxY - CGFloat(box.y + box.height) * rect.height,
                width: CGFloat(box.width) * rect.width,
                height: CGFloat(box.height) * rect.height
            )
            drawComposedFrame(
                frame,
                window: composition.crops.indices.contains(index)
                    ? composition.crops[index] : .full,
                in: slot,
                corners: composition.corners(at: index),
                pageWidth: rect.width,
                ordinal: firstOrdinal + index
            )
        }
        if showScrims { drawScrims(in: rect) }
        return
    }
    // The cells, the aspect-fit sizes and the offsets all come out of
    // `PageShape.photoPlacements`, the same pure function the phone calls, so a
    // sheet cannot put an edge where the phone does not.
    let placements = (PageShape(rawValue: shape) ?? .full).photoPlacements(
        frames.map { FrameGeometry(aspect: $0.aspect, isVideo: $0.isVideo) },
        pageWidth: Double(rect.width),
        pageHeight: Double(rect.height)
    )
    // Rows in `drawOrder`, which is what `.zIndex` does on the phone: a row
    // whose photographs reach into a neighbouring cell is drawn after it, so
    // that cell's blurred plate cannot cut the picture off.
    let order = placements.sorted {
        ($0.drawOrder, $0.index) < ($1.drawOrder, $1.index)
    }
    for placement in order where placement.index < frames.count {
        // AppKit's origin is bottom-left; page rows read top-down.
        let box = NSRect(
            x: rect.minX + CGFloat(placement.cellX),
            y: rect.maxY - CGFloat(placement.cellY + placement.cellHeight),
            width: CGFloat(placement.cellWidth),
            height: CGFloat(placement.cellHeight)
        )
        drawTile(
            frames[placement.index], in: box,
            ordinal: firstOrdinal + placement.index,
            photoOffsetY: CGFloat(placement.photoOffsetY)
        )
    }
    if showScrims { drawScrims(in: rect) }
}

// MARK: - Render

// One page, in pixels. The gutter between cells is 2 POINTS on the phone and 2
// pixels here, so only at the phone's own 956 is a sheet the phone's geometry
// exactly; 480 remains the default because a sheet holds six posts.
let pageHeight = CGFloat(flagValue("--page-height").flatMap(Double.init) ?? 480)
let pageWidth = (pageHeight * pageAspect).rounded()
let pageGap: CGFloat = 8
// How many of a post's pages a strip shows. Ten is enough for the feed at
// large; a before/after of a post that used to be 36 swipes is not readable
// unless both sides can show all of them, hence `--max-pages`.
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
// THE WHOLE LIBRARY ON HIS OWN PHOTOGRAPHS, one page per template, at true
// phone geometry with the shipping chrome. The selection rule is bypassed on
// purpose: this sheet answers "is this page any good", and the rule's job is
// answering "which page should this post get", which the feed sheets show.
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
        // `--every-page` keeps repeats, which is what a CONSECUTIVE RUN needs:
        // the same template can and does come round again, and whether that
        // reads as repetition is the whole question the sheet is asked.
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
                id: id, image: image, ambient: nil,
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
                headline: entry.headline ?? template.name.lowercased(),
                dateline: entry.dateline ?? template.spec,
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
            ambient: image.flatMap(ambientRender),
            isVideo: metaByID[id]?.isVideo ?? false,
            hint: hint,
            aspect: image.map { Double($0.size.width) / Double(max(1, $0.size.height)) }
                ?? recorded ?? 0.75
        ))
    }
    framesWithoutPixels += missing

    // Dump rows carry `drawnLayout` — what the phone draws — and that wins.
    // Only a dump older than the field falls back to the derivation, and a
    // derived mosaic is refused when the row shows any video frame: the
    // conditional-mosaic rule (Models.swift `PostLayout.available`) never
    // tiles motion, and a sheet must not show a shape the app cannot.
    let derived = Layout.of(archetype: post.archetype, frameCount: post.assetIDs.count)
    var layout = post.layout.flatMap(Layout.init(rawValue:)) ?? derived
    if layout == .mosaic, frames.contains(where: \.isVideo) {
        // Even an explicit "mosaic" loses to the video hard rule: the app's
        // `resolve` re-draws a persisted video-mosaic as a carousel, so the
        // sheet does too.
        layout = .carousel
    }
    // The dumped PAGE PLAN wins over everything: it is what the phone draws.
    // Only a dump older than the field falls back to the post-level shape.
    let frameByID = Dictionary(frames.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    let pages: [(shape: String, frames: [Frame], composition: PageComposition?,
                 soloWindow: SoloClipWindow?)]
    if index < pagesByPost.count {
        // The TEMPLATED plan, chosen for the whole feed in order so the
        // anti-repetition ledger is the feed's and not this post's.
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
    // PARITY. Every rectangle the sheet is about to draw is re-solved from the
    // template's own name and compared against the plan. It is the invariant
    // that keeps a render honest: if these two ever disagree, every eye verdict
    // taken off a sheet is a verdict on a page the phone never drew.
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
        // The TEMPLATE is what the reader meets, so it is what the label says;
        // the packer's shape is only the fallback name for a page no template
        // holds.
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
        // The pre-2026-08-05 geometry, kept so the two can be compared from the
        // same pixels: every frame at its own aspect ratio, all the same height,
        // no page, no ambience. Nothing on this strip tells you that the
        // landscape frame occupies a third of the screen it is shown on.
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
        // A strip wider than the graphics backing store comes back ENTIRELY
        // BLACK from `lockFocus` — no error, no warning, a black JPEG that
        // looks like a rendering bug in the feed rather than in the sheet.
        // A 36-page post on a retina display crosses it (16,472 px against a
        // 16,384 limit). Clamp, and say so in the summary, because a sheet
        // that quietly omits something is what this renderer was fixed for.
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
                // THE LOCKUP'S OWN STRUCTURE, and not a second reading of it:
                // `TimePlaceCaption` headlines the PLACE and subheads the date
                // rung, or headlines the rung and leaves the subhead empty. So
                // a place exists exactly when the subhead does, and the eyebrow
                // is whichever of the two carries the date.
                let hasPlace = !post.subhead.isEmpty
                let rung = hasPlace ? post.subhead : post.headline
                let frames = pages.reduce(0) { $0 + $1.frames.count }
                let count = "\(frames) frame" + (frames == 1 ? "" : "s")
                Chrome.draw(
                    in: rect,
                    headline: hasPlace ? post.headline : "",
                    dateline: rung.isEmpty ? count : "\(rung)  ·  \(count)",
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

// Every sheet says what it is and what it is not, because a sheet that quietly
// omits something is exactly the failure this renderer was fixed for.
let banner: String = {
    if legacyStrip {
        return "LEGACY STRIP — raw-aspect thumbnails, NOT what the phone shows. "
            + "No page shape, no letterboxing, no ambience. For comparison only."
    }
    var line = "Pages as the phone draws them: \(Int(pageWidth))x\(Int(pageHeight)) "
        + "(\(String(format: "%.3f", pageAspect)) — iPhone 16 Pro Max). "
    if noTemplates {
        line += "TEMPLATES OFF — multi-photo pages drawn the pre-2026-08-07 way: "
            + "aspect-FIT over their own 96px/σ7/sat0.88 ambience at 1.12x under "
            + "30% black. "
    } else {
        line += "Multi-photo pages are TEMPLATED: a slot is filled by its crop "
            + "(cap 0.86, no faceRect intersected) on one flat plate painted "
            + "through the shipping scrims. Solo PHOTOGRAPH pages are aspect-FIT "
            + "over their own ambience, unchanged. A solo CLIP whose fit would "
            + "fall below the roll's own page (0.614) is drawn through "
            + "`SoloClipPage`'s window — full width, centred, cropped to 3:4 and "
            + "no deeper, over the same ambience — unless a faceRect refuses it, "
            + "and then it is aspect-fit too. "
    }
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
