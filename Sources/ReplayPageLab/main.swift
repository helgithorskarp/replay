import Foundation
import ReplayCore

// THE INSTRUMENT FOR THE TEMPLATE LIBRARY.
//
// It walks a feed's pages through `FeedPageComposer` — the same ledger the
// phone runs, with the same feed-wide anti-repetition — and prints what each
// page becomes and what it measures. It exists for two reasons and both are
// about not being believed:
//
// 1. PORT FIDELITY. The library was designed, rendered and judged in Python
//    (`Tools/loop/work/run-0806/recon/templates/FINAL/`). A Swift
//    transcription of a 700-line solver that is *nearly* right is worthless,
//    because every sheet the design was approved on would then be a sheet of a
//    different library. Running this over the same ten posts and diffing the
//    39 template names against `roll.py` is the only proof that what ships is
//    what was judged.
// 2. AFTER-NUMBERS, taken with the shipping geometry on BOTH sides. The
//    "today" column here is `PageShape.photoPlacements`, the real page the app
//    draws right now — not a transcription of it, and not the pre-2026-08-06
//    geometry the design's own before/after was taken against.
//
// USAGE
//   replay-pagelab <pages.json> [--names] [--json <out>]
//
// INPUT  {"posts":[{"name":..,"pages":[{"shape":"grid","frames":[
//          {"id":..,"w":3024,"h":4032,
//           "mean":[r,g,b],                       linear-light mean, optional
//           "hint":{"preferredRect":{x,y,width,height},
//                   "faceRects":[...],
//                   "saliencyPointX":..,"saliencyPointY":..}}]}]}]}
//
// Hint rectangles are in VISION's space — normalised, origin BOTTOM-LEFT —
// because that is what the device persists and what `TemplateCropHint` is given
// on the phone. Flipping them here rather than there would test the wrong code.

struct InputRect: Decodable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    var core: NormalizedRect {
        NormalizedRect(x: x, y: y, width: width, height: height)
    }
}

struct InputHint: Decodable {
    var preferredRect: InputRect?
    var faceRects: [InputRect]?
    var saliencyPointX: Double?
    var saliencyPointY: Double?
}

struct InputFrame: Decodable {
    let id: String
    let w: Double
    let h: Double
    var mean: [Double]?
    var hint: InputHint?

    var templateFrame: TemplateFrame {
        TemplateFrame(
            aspect: w / h,
            hint: hint.map {
                TemplateCropHint(CropHint(
                    frame: .fullBleed9x16,
                    preferredRect: $0.preferredRect?.core,
                    faceRects: ($0.faceRects ?? []).map(\.core),
                    saliencyPointX: $0.saliencyPointX,
                    saliencyPointY: $0.saliencyPointY
                ))
            },
            meanLinearRGB: mean
        )
    }

    var geometry: FrameGeometry {
        FrameGeometry(aspect: w / h, isVideo: false)
    }
}

struct InputPage: Decodable {
    let shape: String
    let frames: [InputFrame]
}

struct InputPost: Decodable {
    let name: String
    let pages: [InputPage]
}

struct Input: Decodable {
    let posts: [InputPost]
}

let arguments = Array(CommandLine.arguments.dropFirst())

// MARK: - HIS OWN QUEUE, drawn through the shipping composer
//
//     replay-pagelab --queue <device-index.json> --sheet <posts.json>
//                    [--facts <facts.json>] [--page-aspect 0.4603]
//
// THE PAGES HE IS ACTUALLY LOOKING AT, and there was no way to draw them. A
// device index carries the FEED — `feedState.queue` is the posts his phone is
// showing, with their asset ids, their crop rects and the caption facts they
// were written from — and every instrument in this project rebuilds a feed
// from a library instead, which answers a different question: what would the
// pipeline make of this roll today, not what is on his screen tonight.
//
// For a wave about the LOOK that difference is the whole thing. He names posts
// by where they sit in his queue ("the Carmel one, post 10"), and a mockup of
// some other grouping of the same photographs is a mockup of a page he never
// saw. This reads the queue, runs `FeedPagePlanner` — the same planner the
// phone runs, with the same composer ledger — and writes the dump
// `Tools/loop/render-pages.py` already knows how to draw.
//
// It decodes SECTION BY SECTION rather than as one type, for the reason
// `DeviceIndexDecodeTests` exists: the index has no version field, so one
// section that fails to decode must not take the others with it.
if let queueFlag = arguments.firstIndex(of: "--queue"),
   arguments.count > queueFlag + 1 {
    let indexPath = NSString(string: arguments[queueFlag + 1]).expandingTildeInPath
    guard let data = FileManager.default.contents(atPath: indexPath),
          let root = try? JSONSerialization.jsonObject(with: data)
            as? [String: Any] else {
        print("cannot read \(indexPath)")
        exit(1)
    }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .millisecondsSince1970
    func section<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let raw = root[key],
              let data = try? JSONSerialization.data(withJSONObject: raw)
        else { return nil }
        return try? decoder.decode(T.self, from: data)
    }
    let assets = section([AssetRecord].self, "assets") ?? []
    let signals = section([String: VisionSignals].self, "signals") ?? [:]
    let cropHints = section([String: CropHint].self, "cropHints") ?? [:]
    guard let feedState = section(FeedState.self, "feedState") else {
        print("cannot decode feedState")
        exit(1)
    }
    let byID = Dictionary(assets.map { ($0.stableID, $0) }) { first, _ in first }
    print("index: assets=\(assets.count) signals=\(signals.count) "
        + "cropHints=\(cropHints.count) queue=\(feedState.queue.count)")
    let pageAspect: Double = {
        guard let flag = arguments.firstIndex(of: "--page-aspect"),
              arguments.count > flag + 1,
              let value = Double(arguments[flag + 1]), value > 0
        else { return PageShape.referencePageAspect }
        return value
    }()
    // AN ID IN THIS FILE IS THE LOOK-SCOPED ONE — `<assetID>/L0/001` — all
    // the way down: the queue speaks it, `assets[].stableID` is it, and
    // `signals`/`cropHints` are keyed by it. Only the frame FILES on disk are
    // named by the bare asset id, and the sheet renderer is what strips it.
    let posts = feedState.queue
    let planned = FeedPagePlanner.plan(
        posts: posts,
        assetsByID: byID,
        templateFrame: { id in
            guard let record = byID[id] else { return nil }
            return TemplateFrame(
                aspect: Double(max(1, record.pixelWidth))
                    / Double(max(1, record.pixelHeight)),
                hint: cropHints[id].map {
                    TemplateCropHint(
                        $0, salientRects: signals[id]?.salientRects ?? []
                    )
                },
                meanLinearRGB: signals[id]?.meanLinearRGB
            )
        },
        pageAspect: pageAspect
    )
    let pageHeight = PageMetrics.width / max(1e-9, pageAspect)
    var rows: [[String: Any]] = []
    var facts: [[String: Any]] = []
    let iso = ISO8601DateFormatter()
    for (index, post) in posts.enumerated() {
        let geometry = FrameGeometryBuilder.geometry(
            assetIDs: post.orderedAssetIDs, assetsByID: byID
        )
        var members: [[String: Any]] = []
        for id in post.orderedAssetIDs {
            let record = byID[id]
            members.append([
                "id": id,
                "w": record?.pixelWidth ?? 0,
                "h": record?.pixelHeight ?? 0,
                "video": record?.mediaType == .video,
                "date": record.map { iso.string(from: $0.creationDate) } ?? "",
            ])
        }
        let pages = planned.indices.contains(index) ? planned[index] : []
        rows.append([
            "id": post.id,
            "slot": index,
            "headline": post.headline,
            "subhead": post.subhead,
            "archetype": post.archetype.rawValue,
            "lens": post.provenance.lens.rawValue,
            "members": members,
            "drawn": pages.map { page -> [String: Any] in
                var row: [String: Any] = [
                    "shape": page.shape.rawValue,
                    "ids": page.assetIDs,
                    "first": page.firstFrameIndex,
                    "template": page.composition?.templateName ?? "",
                    "fill": ((page.composition?.fill
                        ?? page.soloWindow?.fill ?? page.fill) * 1000)
                        .rounded() / 1000,
                ]
                var top = -1.0
                var block = -1.0
                if let composition = page.composition {
                    top = (composition.rects.map(\.y).min() ?? 0) * pageHeight
                    block = (composition.rects
                        .map { $0.y + $0.height }.max() ?? 0) * pageHeight - top
                    row["rects"] = composition.rects.map {
                        [$0.x, $0.y, $0.width, $0.height]
                    }
                    row["crops"] = composition.crops.map {
                        [$0.x, $0.y, $0.width, $0.height]
                    }
                    row["plate"] = composition.plateStyle.rawValue
                    row["plateRGB"] = [
                        composition.plateColor.red,
                        composition.plateColor.green,
                        composition.plateColor.blue,
                    ]
                } else if let window = page.soloWindow {
                    top = window.rect.y * pageHeight
                    block = window.rect.height * pageHeight
                    row["window"] = [
                        "x": window.rect.x, "y": window.rect.y,
                        "w": window.rect.width, "h": window.rect.height,
                        "cropX": window.crop.x, "cropY": window.crop.y,
                        "cropW": window.crop.width, "cropH": window.crop.height,
                    ]
                } else {
                    let frames = page.assetIDs.compactMap(geometry)
                    if frames.count == page.assetIDs.count {
                        let bands = page.shape.photoPlacements(
                            frames,
                            pageWidth: PageMetrics.width, pageHeight: pageHeight
                        ).map { placement -> (Double, Double) in
                            let edge = placement.cellY
                                + (placement.cellHeight - placement.drawnHeight) / 2
                                + placement.photoOffsetY
                            return (edge, edge + placement.drawnHeight)
                        }
                        top = bands.map(\.0).min() ?? -1
                        block = (bands.map(\.1).max() ?? 0) - top
                    }
                }
                row["top"] = (top * 100).rounded() / 100
                row["block"] = (block * 100).rounded() / 100
                return row
            },
        ])
        var fact: [String: Any] = ["id": post.id]
        if let inputs = post.captionInputs {
            fact["inVenue"] = inputs.venueName ?? ""
            fact["inPlace"] = inputs.placeName ?? ""
            fact["inStartDate"] = iso.string(from: inputs.startDate)
            fact["inEndDate"] = iso.string(from: inputs.endDate)
        }
        facts.append(fact)
    }
    if let flag = arguments.firstIndex(of: "--sheet"), arguments.count > flag + 1 {
        try? JSONSerialization
            .data(withJSONObject: rows, options: [.prettyPrinted])
            .write(to: URL(fileURLWithPath: arguments[flag + 1]))
        print("drew \(rows.count) queue posts -> \(arguments[flag + 1])")
    }
    if let flag = arguments.firstIndex(of: "--facts"), arguments.count > flag + 1 {
        try? JSONSerialization
            .data(withJSONObject: facts, options: [.prettyPrinted])
            .write(to: URL(fileURLWithPath: arguments[flag + 1]))
    }
    let tops = rows.flatMap { ($0["drawn"] as? [[String: Any]]) ?? [] }
        .compactMap { $0["top"] as? Double }
    print("block tops: \(Set(tops).sorted().prefix(12))")
    exit(0)
}

guard let path = arguments.first(where: { !$0.hasPrefix("--") }) else {
    print("usage: replay-pagelab <pages.json> [--names] [--json <out>]")
    print("       replay-pagelab --queue <device-index.json> --sheet <out.json>")
    exit(1)
}
guard let data = FileManager.default.contents(
    atPath: NSString(string: path).expandingTildeInPath
), let input = try? JSONDecoder().decode(Input.self, from: data) else {
    print("cannot read \(path)")
    exit(1)
}

// MARK: - Measurement

/// The largest INTERIOR run of page rows carrying no photograph, as a fraction
/// of screen height. Head and foot plate sit at the page EDGE and are a
/// designed mount, not a dead band, so they are not counted here — which is the
/// same quantity the design's `finlib.deadband` reports and the same one that
/// makes "today" comparable.
func deadBand(_ rects: [(y: Double, height: Double)]) -> Double {
    guard !rects.isEmpty else { return 0 }
    let bands = rects.map { ($0.y, $0.y + $0.height) }.sorted { $0.0 < $1.0 }
    var merged: [(Double, Double)] = [bands[0]]
    for band in bands.dropFirst() {
        if band.0 <= merged[merged.count - 1].1 + 1e-9 {
            merged[merged.count - 1].1 = max(merged[merged.count - 1].1, band.1)
        } else {
            merged.append(band)
        }
    }
    var worst = 0.0
    for pair in zip(merged, merged.dropFirst()) {
        worst = max(worst, pair.1.0 - pair.0.1)
    }
    return worst / PageMetrics.height
}

/// The page AS THE APP DRAWS IT TODAY, through the shipping
/// `PageShape.photoPlacements` — cells, aspect-fit, and last night's
/// shoulder-to-shoulder offset that pushes the letterbox slack to the page's
/// edges. Not a transcription: the function itself.
func today(shape: PageShape, frames: [InputFrame])
    -> (fill: Double, dead: Double, deadCentred: Double) {
    let geometries = frames.map(\.geometry)
    let placements = shape.photoPlacements(
        geometries,
        pageWidth: PageMetrics.width,
        pageHeight: PageMetrics.height
    )
    var fill = 0.0
    var shifted: [(y: Double, height: Double)] = []
    var centred: [(y: Double, height: Double)] = []
    for placement in placements {
        fill += placement.drawnWidth * placement.drawnHeight
        let base = placement.cellY
            + (placement.cellHeight - placement.drawnHeight) / 2
        centred.append((base, placement.drawnHeight))
        shifted.append((base + placement.photoOffsetY, placement.drawnHeight))
    }
    return (
        fill / (PageMetrics.width * PageMetrics.height),
        deadBand(shifted),
        deadBand(centred)
    )
}

// MARK: - Walk the feed

struct PageResult {
    let post: String
    let shape: String
    let count: Int
    let template: String?
    let silhouette: String?
    let plate: String?
    let fill: Double
    let keep: Double
    let dead: Double
    let todayFill: Double
    let todayDead: Double
    let todayDeadCentred: Double
}

// PROPOSALS MODE. Solve `PageTemplateLibrary.proposals` — the shapes drawn for
// approval and deliberately not in the library — over the same frames, and dump
// their geometry so a renderer draws what would ship rather than a picture of
// it. Nothing about the shipping feed is touched by this flag.
if let index = arguments.firstIndex(of: "--proposals"),
   arguments.count > index + 1 {
    var out: [[String: Any]] = []
    for post in input.posts {
        for page in post.pages {
            let frames = page.frames.map(\.templateFrame)
            for template in PageTemplateLibrary.proposals
            where template.frameCount == frames.count {
                guard let solved = TemplateSolver.evaluate(
                    template, frames: frames
                ) else { continue }
                out.append([
                    "post": post.name,
                    "template": template.name,
                    "plate": solved.plate.rawValue,
                    "fill": solved.fill,
                    "ids": page.frames.map(\.id),
                    "rects": solved.rects.map {
                        [$0.normalized.x, $0.normalized.y,
                         $0.normalized.width, $0.normalized.height]
                    },
                    "crops": solved.crops.map {
                        [$0.x, $0.y, $0.width, $0.height]
                    }
                ])
            }
        }
    }
    let data = try JSONSerialization.data(
        withJSONObject: out, options: [.prettyPrinted, .sortedKeys]
    )
    try data.write(to: URL(fileURLWithPath: arguments[index + 1]))
    print("wrote \(out.count) proposal pages")
    exit(0)
}

var composer = FeedPageComposer()
var results: [PageResult] = []
var postNames: [(String, [String])] = []

for post in input.posts {
    composer.beginPost()
    var names: [String] = []
    for page in post.pages {
        let shape = PageShape(rawValue: page.shape) ?? .full
        let measuredToday = today(shape: shape, frames: page.frames)
        guard page.frames.count > 1 else {
            names.append("full")
            continue
        }
        let frames = page.frames.map(\.templateFrame)
        // The same path the phone takes, splits and all, so a page that the
        // library refuses is reported as the pages it actually becomes.
        let parts = composer.plan(frames)
        var offset = 0
        for part in parts {
            let partFrames = Array(
                page.frames[offset..<min(page.frames.count, offset + part.count)]
            )
            offset += part.count
            guard part.count > 1 else {
                names.append("full")
                continue
            }
            let partToday = parts.count == 1
                ? measuredToday
                : today(shape: .tiles, frames: partFrames)
            guard let composition = part.composition else {
                names.append("REFUSED")
                results.append(PageResult(
                    post: post.name, shape: page.shape, count: part.count,
                    template: nil, silhouette: nil, plate: nil,
                    fill: 0, keep: 0, dead: 0,
                    todayFill: partToday.fill, todayDead: partToday.dead,
                    todayDeadCentred: partToday.deadCentred
                ))
                continue
            }
            names.append(composition.templateName)
            results.append(PageResult(
                post: post.name, shape: page.shape, count: part.count,
                template: composition.templateName,
                silhouette: composition.silhouette,
                plate: composition.plateStyle.rawValue,
                fill: composition.fill,
                keep: composition.keep,
                dead: deadBand(composition.rects.map {
                    ($0.y * PageMetrics.height, $0.height * PageMetrics.height)
                }),
                todayFill: partToday.fill, todayDead: partToday.dead,
                todayDeadCentred: partToday.deadCentred
            ))
        }
    }
    postNames.append((post.name, names))
}

// MARK: - Report

func percent(_ value: Double) -> String { String(format: "%.3f", value) }

for (name, names) in postNames {
    print(name.padding(toLength: max(30, name.count), withPad: " ", startingAt: 0)
        + " " + names.joined(separator: " "))
}
print()

let composed = results.filter { $0.template != nil }
let refused = results.count - composed.count
print("multi-frame pages \(results.count)   refused \(refused)")
guard !composed.isEmpty else { exit(0) }

func mean(_ values: [Double]) -> Double {
    values.reduce(0, +) / Double(values.count)
}
print("MEAN PAGE FILL      today \(percent(mean(composed.map(\.todayFill))))"
    + "   library \(percent(mean(composed.map(\.fill))))")
print("MEAN INTERIOR DEAD  today \(percent(mean(composed.map(\.todayDead))))"
    + "   library \(percent(mean(composed.map(\.dead))))")
print("WORST INTERIOR DEAD today \(percent(composed.map(\.todayDead).max() ?? 0))"
    + "   library \(percent(composed.map(\.dead).max() ?? 0))")
print("PAGES WITH >5% DEAD today "
    + "\(composed.filter { $0.todayDead > 0.05 }.count) of \(composed.count)"
    + "   library \(composed.filter { $0.dead > 0.05 }.count) of \(composed.count)")
print("  (before 2026-08-06's cell-offset fix, today's dead band was "
    + "mean \(percent(mean(composed.map(\.todayDeadCentred))))"
    + ", worst \(percent(composed.map(\.todayDeadCentred).max() ?? 0))"
    + ", >5% on \(composed.filter { $0.todayDeadCentred > 0.05 }.count) pages)")
print("min keep \(percent(composed.map(\.keep).min() ?? 0))"
    + "   mean keep \(percent(mean(composed.map(\.keep))))")
print()

var byShape: [String: [(Double, Double)]] = [:]
for result in composed {
    byShape[result.shape, default: []].append((result.todayFill, result.fill))
}
for shape in byShape.keys.sorted() {
    let rows = byShape[shape]!
    print(String(
        format: "  %-8@ %2d pages   fill %.3f -> %.3f",
        shape as NSString, rows.count,
        mean(rows.map(\.0)), mean(rows.map(\.1))
    ))
}
print()

var usage: [String: Int] = [:]
for result in composed { usage[result.template!, default: 0] += 1 }
print("templates used (\(usage.count) distinct):")
for (name, count) in usage.sorted(by: {
    $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key
}) {
    print(String(format: "   %-12@ %d", name as NSString, count))
}

let sequence = composed.map { ($0.post, $0.template!, $0.silhouette!) }
var sameTemplateInPost = 0
var sameSilhouetteInPost = 0
var sameSilhouetteInFeed = 0
for pair in zip(sequence, sequence.dropFirst()) {
    if pair.0.0 == pair.1.0, pair.0.1 == pair.1.1 { sameTemplateInPost += 1 }
    if pair.0.0 == pair.1.0, pair.0.2 == pair.1.2 { sameSilhouetteInPost += 1 }
    if pair.0.2 == pair.1.2 { sameSilhouetteInFeed += 1 }
}
print()
print("consecutive same TEMPLATE inside a post: \(sameTemplateInPost)"
    + " of \(sequence.count - 1)")
print("consecutive same SILHOUETTE inside a post: \(sameSilhouetteInPost)"
    + " of \(sequence.count - 1)")
print("consecutive same SILHOUETTE across the whole feed: \(sameSilhouetteInFeed)"
    + " of \(sequence.count - 1)")
var opens: [String] = []
var seenPosts: Set<String> = []
for entry in sequence where seenPosts.insert(entry.0).inserted {
    opens.append(entry.1)
}
print("the template each post OPENS its multi-frame run with: \(opens)")

if let index = arguments.firstIndex(of: "--json"), index + 1 < arguments.count {
    let rows = results.map { result -> [String: Any] in
        [
            "post": result.post, "shape": result.shape, "n": result.count,
            "template": result.template ?? "REFUSED",
            "silhouette": result.silhouette ?? "",
            "plate": result.plate ?? "",
            "fill": result.fill, "keep": result.keep, "dead": result.dead,
            "todayFill": result.todayFill, "todayDead": result.todayDead,
        ]
    }
    if let out = try? JSONSerialization.data(
        withJSONObject: rows, options: [.prettyPrinted, .sortedKeys]
    ) {
        try? out.write(to: URL(fileURLWithPath: arguments[index + 1]))
    }
}
