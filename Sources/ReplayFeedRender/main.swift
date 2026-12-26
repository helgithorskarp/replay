import AppKit
import Foundation
import Photos
import ReplayCore

// Draws a feed as pictures, so that it can be looked at off the phone.
//
//   replay-feed-render <library.json> <output-dir> [feed.json] [options]
//
// `library.json` is an index taken off a phone or a snapshot. The feed is the
// queue in the index, planned here as the phone plans it, or, with a third
// file, what `replay-diag` wrote for that library. Either way a page is its
// boxes, the part of the picture seen in each, its ground and its shades, all
// from `FeedPagePlanner`: this tool knows how to draw a page and nothing about
// how one is laid out.
//
//   --thumbs DIR   pictures from a folder of ID.jpg instead of the Photos
//                  library, for a Mac without access to it and for a run that
//                  can be repeated.
//   --idmap FILE   JSON {asset id: file name}, for a folder named otherwise.
//   --page WxH     the phone, in points. Default 440x956. A feed file has been
//                  planned for one size already; name the same.
//   --scale N      pixels to the point. Default 1.
//   --only A,B,C   these posts, counted from 0.
//   --chrome       the wordmark, the position bar, the buttons and the caption.
//
// Writes one picture to a post, sheets of several, and nothing off this Mac.

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let arguments = Array(CommandLine.arguments.dropFirst())
let takesValue: Set = ["--thumbs", "--idmap", "--page", "--scale", "--only"]
var paths: [String] = []
var options: [String: String] = [:]
var place = 0
while place < arguments.count {
    let argument = arguments[place]
    place += 1
    guard argument.hasPrefix("--") else { paths.append(argument); continue }
    guard argument == "--chrome" || takesValue.contains(argument) else {
        fail("no such option: \(argument)")
    }
    options[argument] = ""
    if takesValue.contains(argument), place < arguments.count {
        options[argument] = arguments[place]
        place += 1
    }
}
guard paths.count >= 2 else {
    fail("usage: replay-feed-render <library.json> <output-dir> [feed.json] [options]")
}
func file(_ path: String) -> URL {
    URL(fileURLWithPath: NSString(string: path).expandingTildeInPath)
}

let phone: PageSize = {
    guard let sides = options["--page"]?.split(separator: "x").compactMap({ Double($0) })
    else { return .reference }
    guard sides.count == 2 else {
        fail("--page takes a width and a height in points, such as 375x667")
    }
    return PageSize(width: sides[0], height: sides[1])
}()
let scale = options["--scale"].flatMap(Double.init) ?? 1
let only = options["--only"].map { Set($0.split(separator: ",").compactMap { Int($0) }) }

// MARK: - The library and the feed

/// What an index and a snapshot have in common. Only an index holds a feed.
struct Library: Decodable {
    var assets: [AssetRecord]
    var signals: [String: VisionSignals]
    var feedState: FeedState?
}
let library: Library = {
    let decoder = JSONDecoder()
    // An index writes milliseconds, a snapshot ISO 8601.
    decoder.dateDecodingStrategy = .custom {
        let value = try $0.singleValueContainer()
        if let milliseconds = try? value.decode(Double.self) {
            return Date(timeIntervalSince1970: milliseconds / 1000)
        }
        return try Date(value.decode(String.self), strategy: .iso8601)
    }
    do {
        var read = try decoder.decode(Library.self, from: Data(contentsOf: file(paths[0])))
        read.signals = ShippedInputs.framed(read.signals, besides: file(paths[0])).value
            ?? read.signals
        return read
    } catch {
        fail("cannot read a library at \(paths[0]): \(error)")
    }
}()
let assetsByID = Dictionary(
    library.assets.map { ($0.stableID, $0) }, uniquingKeysWith: { first, _ in first }
)

struct Page {
    var ids: [String]
    var rects: [NormalizedRect]
    var crops: [NormalizedRect]
    var mount: PlateColor
    var shade: PageShade
}
struct Post {
    var archetype: String
    var headline: String
    var subhead: String
    var pages: [Page]
}

/// One row of what `replay-diag` writes.
struct Row: Decodable {
    struct Drawn: Decodable {
        var ids: [String]
        var rects, crops: [[Double]]
        var mountRGB, shade: [Double]
    }
    var archetype, headline, subhead: String
    var drawn: [Drawn]?
}

let posts: [Post] = {
    if paths.count > 2 {
        guard let data = try? Data(contentsOf: file(paths[2])),
              let rows = try? JSONDecoder().decode([Row].self, from: data) else {
            fail("cannot read a feed at \(paths[2])")
        }
        func box(_ sides: [Double]) -> NormalizedRect {
            NormalizedRect(x: sides[0], y: sides[1], width: sides[2], height: sides[3])
        }
        return rows.compactMap { row in
            row.drawn.map { drawn in
                Post(archetype: row.archetype, headline: row.headline, subhead: row.subhead,
                     pages: drawn.map {
                    Page(
                        ids: $0.ids, rects: $0.rects.map(box), crops: $0.crops.map(box),
                        mount: PlateColor(
                            red: $0.mountRGB[0], green: $0.mountRGB[1], blue: $0.mountRGB[2]
                        ),
                        shade: PageShade(
                            top: $0.shade[0], bottom: $0.shade[1],
                            reach: $0.shade.count > 2 ? $0.shade[2] : nil
                        )
                    )
                })
            }
        }
    }
    guard let queue = library.feedState?.queue else {
        fail("no feed in \(paths[0]); name the one replay-diag wrote for it")
    }
    return queue.map { post in
        Post(
            archetype: post.archetype.rawValue, headline: post.headline, subhead: post.subhead,
            pages: FeedPagePlanner.pages(of: post, on: phone, assetsByID: assetsByID) { id in
                assetsByID[id].map {
                    TemplateFrame(record: $0, signals: library.signals[id])
                }
            }.map {
                Page(ids: $0.assetIDs, rects: $0.composition.rects,
                     crops: $0.composition.crops, mount: $0.mount, shade: $0.shade)
            }
        )
    }
}()
guard !posts.isEmpty else { fail("the feed is empty") }

// MARK: - Pictures

let folder = options["--thumbs"].map(file)
let names: [String: String] = options["--idmap"]
    .flatMap { try? Data(contentsOf: file($0)) }
    .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]

/// The Mac's own Photos library holds the phone's pictures under other ids:
/// the second one was taken at and its size in pixels find it.
struct Trace: Hashable {
    var second: Int
    var width: Int
    var height: Int
}
var photos: [Trace: PHAsset] = [:]
if folder == nil {
    let access = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    guard access == .authorized || access == .limited else {
        fail("no access to the Photos library; name a folder with --thumbs")
    }
    PHAsset.fetchAssets(with: nil).enumerateObjects { asset, _, _ in
        guard let date = asset.creationDate else { return }
        let trace = Trace(second: Int(date.timeIntervalSince1970),
                          width: asset.pixelWidth, height: asset.pixelHeight)
        if photos[trace] == nil { photos[trace] = asset }
    }
}

@MainActor func picture(_ id: String) async -> NSImage? {
    let record = assetsByID[id]
    if let folder {
        let name = names[id] ?? String(id.prefix { $0 != "/" })
        guard let image = NSImage(contentsOf: folder.appendingPathComponent(name + ".jpg")),
              image.size.height > 0 else { return nil }
        guard let record, record.mediaType == .video else { return image }
        return firstFrame(of: image, aspect: TemplateFrame(record: record, signals: nil).aspect)
    }
    guard let record else { return nil }
    // Two devices may round the moment differently.
    let second = Int(record.creationDate.timeIntervalSince1970)
    let asset = [0, -1, 1].lazy.compactMap {
        photos[Trace(second: second + $0, width: record.pixelWidth, height: record.pixelHeight)]
    }.first
    guard let asset else { return nil }
    let wanted = PHImageRequestOptions()
    wanted.deliveryMode = .highQualityFormat
    wanted.isNetworkAccessAllowed = true
    return await withCheckedContinuation { answer in
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: phone.height * scale * 2, height: phone.height * scale),
            contentMode: .aspectFit, options: wanted
        ) { image, _ in answer.resume(returning: image) }
    }
}

/// A folder may keep a clip as a strip of its frames side by side.
func firstFrame(of image: NSImage, aspect: Double) -> NSImage {
    let count = (Double(image.size.width / image.size.height) / aspect).rounded()
    guard count >= 2 else { return image }
    let size = NSSize(width: image.size.width / count, height: image.size.height)
    return NSImage(size: size, flipped: false) { box in
        image.draw(in: box, from: NSRect(origin: .zero, size: size),
                   operation: .copy, fraction: 1)
        return true
    }
}

// MARK: - A page

/// Draws in points from the top left, as the page is planned.
@MainActor func canvas(_ size: NSSize, _ draw: () -> Void) -> NSImage {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
    context.translateBy(x: 0, y: size.height)
    context.scaleBy(x: 1, y: -1)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    NSColor(deviceWhite: 0.05, alpha: 1).setFill()
    NSRect(origin: .zero, size: size).fill()
    draw()
    NSGraphicsContext.restoreGraphicsState()
    let image = NSImage(size: size)
    image.addRepresentation(bitmap)
    return image
}

/// Row after row of pixels down the page, for the ground and the shades.
func rows(_ colour: (Double) -> NSColor) {
    for row in 0..<Int(phone.height * scale) {
        let y = Double(row) / scale
        colour(y + 0.5 / scale).setFill()
        NSRect(x: 0, y: y, width: phone.width, height: 1 / scale).fill(using: .sourceOver)
    }
}

func write(_ text: String, x: Double, baseline: Double, size: Double, weight: NSFont.Weight) {
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let shadow = NSShadow()
    shadow.shadowColor = .black.withAlphaComponent(0.7)
    shadow.shadowBlurRadius = 6 * scale
    shadow.shadowOffset = NSSize(width: 0, height: -2 * scale)
    NSAttributedString(string: text, attributes: [
        .font: font, .foregroundColor: NSColor.white, .shadow: shadow,
    ]).draw(at: NSPoint(x: x, y: baseline - font.ascender))
}

/// What a reader sees from the second post on: the words and the buttons at the
/// foot, and nothing at the top.
func drawChrome(of post: Post, page index: Int) {
    let margin = PageMetrics.margin, height = PageMetrics.button
    NSColor.white.withAlphaComponent(0.16).setFill()
    NSBezierPath(
        roundedRect: NSRect(
            x: phone.width - margin - PageMetrics.capsule, y: phone.footCentre - height / 2,
            width: PageMetrics.capsule, height: height
        ), xRadius: height / 2, yRadius: height / 2
    ).fill()
    if post.pages.count > 1 {
        for page in post.pages.indices {
            NSColor.white.withAlphaComponent(page == index ? 1 : 0.4).setFill()
            NSBezierPath(roundedRect: NSRect(
                x: margin + Double(page) * 16, y: phone.marksCentre - 1.5, width: 12, height: 3
            ), xRadius: 1.5, yRadius: 1.5).fill()
        }
    }
    // A post with a place has the date under it; one without is its date.
    let named = !post.subhead.isEmpty
    let step = PageMetrics.copyLine + PageMetrics.copyGap
    write(named ? post.subhead : post.headline, x: margin,
          baseline: phone.footCentre + 5 + (named ? step / 2 : 0), size: 13, weight: .regular)
    if named {
        write(post.headline, x: margin, baseline: phone.footCentre + 5 - step / 2,
              size: 13, weight: .semibold)
    }
}

@MainActor func draw(_ page: Page, _ index: Int, of post: Post, _ images: [NSImage?]) {
    let ground = page.mount
    NSColor(deviceRed: ground.red, green: ground.green, blue: ground.blue, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: phone.width, height: phone.height).fill()
    for (image, (rect, crop)) in zip(images, zip(page.rects, page.crops)) {
        let box = NSRect(
            x: rect.x * phone.width, y: rect.y * phone.height,
            width: rect.width * phone.width, height: rect.height * phone.height
        )
        guard let image else {
            NSColor(deviceWhite: 0.28, alpha: 1).setFill()
            box.fill()
            continue
        }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: box).setClip()
        let width = box.width / crop.width, height = box.height / crop.height
        image.draw(
            in: NSRect(x: box.minX - crop.x * width, y: box.minY - crop.y * height,
                       width: width, height: height),
            from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
            hints: [.interpolation: NSImageInterpolation.high.rawValue]
        )
        NSGraphicsContext.restoreGraphicsState()
    }
    // The shades lie on the pictures. The ground is dark enough by itself.
    NSGraphicsContext.saveGraphicsState()
    let pictures = NSBezierPath()
    page.rects.forEach {
        pictures.appendRect(NSRect(
            x: $0.x * phone.width, y: $0.y * phone.height,
            width: $0.width * phone.width, height: $0.height * phone.height
        ))
    }
    pictures.setClip()
    rows { y in
        NSColor(deviceWhite: 0, alpha: PageMetrics.scrimAlpha(
            at: y, on: phone, shade: page.shade
        ))
    }
    NSGraphicsContext.restoreGraphicsState()
    if options["--chrome"] != nil { drawChrome(of: post, page: index) }
}

// MARK: - Strips and sheets

let output = file(paths[1])
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

@MainActor func save(_ image: NSImage, as name: String) {
    guard let bitmap = image.representations.first as? NSBitmapImageRep,
          let data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    else { return }
    try? data.write(to: output.appendingPathComponent(name))
}

let gap = 12.0
var strips: [(title: String, image: NSImage)] = []
var missing = 0
for (index, post) in posts.enumerated() where only?.contains(index) ?? true {
    var pictures: [[NSImage?]] = []
    for page in post.pages {
        var found: [NSImage?] = []
        for id in page.ids { found.append(await picture(id)) }
        missing += found.count { $0 == nil }
        pictures.append(found)
    }
    let across = Double(post.pages.count) * (phone.width + gap) - gap
    let strip = canvas(NSSize(width: max(1, across) * scale, height: phone.height * scale)) {
        for (offset, page) in post.pages.enumerated() {
            NSGraphicsContext.saveGraphicsState()
            let move = NSAffineTransform()
            move.scale(by: scale)
            move.translateX(by: Double(offset) * (phone.width + gap), yBy: 0)
            move.concat()
            draw(page, offset, of: post, pictures[offset])
            NSGraphicsContext.restoreGraphicsState()
        }
    }
    let name = post.headline.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.prefix(40)
    save(strip, as: String(format: "%03d-", index) + post.archetype + "-" + String(name) + ".jpg")
    strips.append((
        "\(index)  \(post.headline)  \(post.subhead)",
        strip
    ))
}

// Posts side by side, as many as fit across a sheet and five rows down it.
let sheetWidth = 2600.0, stripHeight = 400.0, rowHeight = stripHeight + 34, rowsPerSheet = 5
var places: [(sheet: Int, x: Double, y: Double)] = []
var row = 0, x = 0.0
let widths = strips.map { $0.image.size.width * stripHeight / $0.image.size.height }
for width in widths {
    if x > 0, x + width > sheetWidth { row += 1; x = 0 }
    places.append((row / rowsPerSheet, x, Double(row % rowsPerSheet) * rowHeight))
    x += width + 2 * gap
}
for number in 0..<((places.last?.sheet ?? -1) + 1) {
    let sheet = canvas(NSSize(width: sheetWidth, height: rowHeight * Double(rowsPerSheet))) {
        for (index, place) in places.enumerated() where place.sheet == number {
            NSAttributedString(string: strips[index].title, attributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white,
            ]).draw(in: NSRect(x: place.x + 4, y: place.y + 8, width: widths[index], height: 18))
            strips[index].image.draw(
                in: NSRect(x: place.x, y: place.y + 28,
                           width: widths[index], height: stripHeight),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                hints: [.interpolation: NSImageInterpolation.high.rawValue]
            )
        }
    }
    save(sheet, as: String(format: "sheet-%02d.jpg", number + 1))
}
print("\(strips.count) posts drawn into \(output.path), \(missing) pictures not found")
