import Foundation
import ReplayCore

/// What has to hold of every feed, asked without the code that made it.
struct Checks {
    static let phones = [
        (375, 667), (375, 812), (390, 844), (393, 852), (402, 874), (420, 912), (430, 932), (440, 956),
    ].map { PageSize(width: $0.0, height: $0.1) }
    static let readers = ["en_US", "en_GB", "is_IS", "ja_JP", "ar_EG"].map(Locale.init(identifier:))

    let assets: [String: AssetRecord]
    let signals: [String: VisionSignals]
    let undated: Set<String>
    /// Pictures that have their long print.
    let long: Set<String>
    let shot: [String: Int]
    private(set) var failures: [String] = []

    /// Photographs that were there once. A place that was named beside one stays true.
    private let once: [AssetRecord]

    init(_ library: RandomLibrary) {
        once = library.deleted
        assets = Dictionary(library.assets.map { ($0.stableID, $0) }, uniquingKeysWith: { one, _ in one })
        signals = library.signals
        undated = library.undated
        long = Set(library.embeddings.keys)
        shot = library.shot
    }

    mutating func fail(_ kind: String, _ detail: String) {
        failures.append("\(kind): \(detail)")
    }

    // MARK: The feed

    mutating func feed(_ queue: [PostSpec], songs: Set<String>, drawing: Bool, asRanked: Bool = false) {
        var ids: Set<String> = [], used: [String: String] = [:], shots: [Int: (post: String, id: String)] = [:]
        for post in queue {
            if !ids.insert(post.id).inserted { fail("same post twice", post.id) }
            if post.orderedAssetIDs.isEmpty { fail("post without a picture", post.id) }
            var own: Set<String> = []
            for id in post.orderedAssetIDs {
                if assets[id] == nil { fail("picture not in the library", "\(id) in \(post.id)") }
                if !own.insert(id).inserted { fail("picture twice in a post", "\(id) in \(post.id)") }
                if let other = used[id], other != post.id {
                    fail("picture in two posts", "\(id) in \(other) and \(post.id)")
                }
                used[id] = post.id
                // An odd library has prints of nothing but noughts. Nobody can tell what they show.
                if let number = shot[id], let print = signals[id]?.featureVector,
                   print.count == 64, print.contains(where: { $0 != 0 }) {
                    if let other = shots[number], other.post != post.id {
                        let gap = abs(assets[id]!.creationDate.timeIntervalSince(assets[other.id]!.creationDate))
                        fail("shot in two posts",
                             "\(other) and \(id) \(post.id), \(gap) s apart, long prints \(long.contains(other.id)) \(long.contains(id))")
                    }
                    shots[number] = (post.id, id)
                }
            }
            if !songs.contains(post.trackID) { fail("song nobody has", "\(post.trackID) in \(post.id)") }
            if !post.cohesionScore.isFinite { fail("score is no number", post.id) }
            words(of: post)
            if drawing { for phone in Self.phones { pages(of: post, on: phone) } }
        }
        // A new visit moves posts, and each keeps its song.
        guard asRanked else { return }
        for (one, next) in zip(queue, queue.dropFirst()) where one.trackID == next.trackID && songs.count > 3 {
            fail("same song twice running", "\(one.id) and \(next.id)")
        }
    }

    // MARK: Pages

    mutating func pages(of post: PostSpec, on phone: PageSize) {
        let name = "\(post.id) on \(Int(phone.width))x\(Int(phone.height))"
        let frames = Dictionary(uniqueKeysWithValues: Set(post.orderedAssetIDs).compactMap { id in
            assets[id].map { (id, TemplateFrame(record: $0, signals: signals[id])) }
        })
        let pages = FeedPagePlanner.pages(of: post, on: phone, assetsByID: assets) { frames[$0] }
        if pages.isEmpty { fail("post without a page", name) }
        let drawn = pages.flatMap(\.assetIDs)
        if drawn.sorted() != post.orderedAssetIDs.sorted() {
            fail("pages lose a picture", "\(name): \(pages.map(\.assetIDs)) of \(post.orderedAssetIDs)")
        }
        if drawn.first != post.orderedAssetIDs.first {
            fail("post opens on another picture", "\(name): \(pages.map(\.assetIDs)) of \(post.orderedAssetIDs)")
        }
        for page in pages {
            let (rects, crops) = (page.composition.rects, page.composition.crops)
            guard !page.assetIDs.isEmpty else { fail("page without a picture", name); continue }
            guard rects.count == page.assetIDs.count, crops.count == rects.count else {
                fail("page without a box for a picture", name); continue
            }
            for shade in [page.shade.top, page.shade.bottom] where !(0...1).contains(shade) {
                fail("shade out of range", "\(name): \(shade)")
            }
            for colour in [page.mount.red, page.mount.green, page.mount.blue] where !(0...1).contains(colour) {
                fail("ground out of range", "\(name): \(colour)")
            }
            for (index, rect) in rects.enumerated() {
                let crop = crops[index], id = page.assetIDs[index]
                let where_ = "\(name) \(page.composition.name) \(id) \(rect) crop \(crop)"
                guard Self.isInside(rect), rect.width > 0, rect.height > 0 else {
                    fail("box outside the page", where_); continue
                }
                guard Self.isInside(crop), crop.width > 0, crop.height > 0 else {
                    fail("window outside the picture", where_); continue
                }
                for other in rects[(index + 1)...] where
                    min(rect.x + rect.width, other.x + other.width) - max(rect.x, other.x) > 1e-6
                    && min(rect.y + rect.height, other.y + other.height) - max(rect.y, other.y) > 1e-6 {
                    fail("boxes on top of each other", where_)
                }
                guard let frame = frames[id], page.composition.name != "unknown" else {
                    fail("picture nobody can place", where_); continue
                }
                let across = rect.width * phone.width / crop.width
                let down = rect.height * phone.height / crop.height
                if abs(across / down / frame.aspect - 1) > 0.01 { fail("picture out of shape", where_) }
                cut(frame, crop, where_)
            }
        }
    }

    private static func isInside(_ box: NormalizedRect) -> Bool {
        [box.x, box.y, box.width, box.height].allSatisfy(\.isFinite)
            && box.x >= -1e-6 && box.y >= -1e-6 && box.width >= 0 && box.height >= 0
            && box.x + box.width <= 1 + 1e-6 && box.y + box.height <= 1 + 1e-6
    }

    /// Faces stay whole and people keep all but a shoulder, unless the crop is
    /// only a sliver.
    private mutating func cut(_ frame: TemplateFrame, _ crop: NormalizedRect, _ where_: String) {
        guard crop.width * crop.height < 1 - CropWindow.sliver - 1e-6 else { return }
        guard let framing = frame.framing ?? (frame.isVideo ? PhotoFraming() : nil) else {
            fail("cropped without being measured", where_); return
        }
        func seen(_ box: NormalizedRect) -> NormalizedRect? {
            let left = max(0, box.x), top = max(0, box.y)
            let right = min(1, box.x + box.width), foot = min(1, box.y + box.height)
            guard right > left, foot > top else { return nil }
            return NormalizedRect(x: left, y: top, width: right - left, height: foot - top)
        }
        func lost(_ box: NormalizedRect) -> Double {
            let left = max(0, crop.x - box.x) + max(0, box.x + box.width - crop.x - crop.width)
            let top = max(0, crop.y - box.y) + max(0, box.y + box.height - crop.y - crop.height)
            return max(left / box.width, top / box.height)
        }
        let faces = (framing.faces + frame.faces).compactMap(seen)
        let largest = (framing.faces + frame.faces).map { $0.width * $0.height }.max() ?? 0
        for face in faces where face.width * face.height >= 0.121 * largest && lost(face) > 1e-6 {
            fail("face cut", "\(where_) face \(face)")
        }
        guard !frame.isVideo else { return }
        for person in framing.people.compactMap(seen) where person.width * person.height > 0.016
            && person.height >= 0.46 * (framing.people.map(\.height).max() ?? 0) && lost(person) > 0.67 {
            fail("person cut", "\(where_) person \(person)")
        }
        for animal in framing.animals.compactMap(seen)
        where animal.width * animal.height > 0.011 && lost(animal) > 0.131 {
            fail("animal cut", "\(where_) animal \(animal)")
        }
    }

    // MARK: Words

    private static let months = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December",
    ]

    /// Every day a picture may have been taken on, whatever clock it was read by. Before five
    /// in the morning it may be told with the evening before.
    private func days(of date: Date) -> [(Int, Int, Int)] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return [-19.0, 0, 14].map { hours in
            let parts = calendar.dateComponents([.year, .month, .day], from: date.addingTimeInterval(hours * 3_600))
            return (parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }
    }

    mutating func words(of post: PostSpec) {
        let members = post.orderedAssetIDs.compactMap { assets[$0] }
        guard !members.isEmpty else { return }
        for reader in Self.readers {
            let caption = post.caption(for: reader)
            let name = "\(post.id) \(reader.identifier) \"\(caption.place ?? "-") / \(caption.date)\""
            if caption.date.trimmingCharacters(in: .whitespaces).isEmpty { fail("no words", name) }
            if let place = caption.place {
                if place.trimmingCharacters(in: .whitespaces).isEmpty { fail("empty place", name) }
                func isPlaced(_ asset: AssetRecord) -> Bool {
                    guard let at = asset.coordinate else { return false }
                    return at.latitude.isFinite && at.longitude.isFinite && abs(at.latitude) <= 90
                        && abs(at.longitude) <= 180 && !(at.latitude == 0 && at.longitude == 0)
                }
                // One that does not know where it was goes by what was taken beside it.
                let isKnown = members.contains(where: isPlaced) || members.contains { member in
                    (once + assets.values).contains {
                        isPlaced($0) && abs($0.creationDate.timeIntervalSince(member.creationDate)) <= 6 * 3_600
                    }
                }
                if !isKnown { fail("place without a position", name) }
            }
            if members.contains(where: { undated.contains($0.stableID) }) {
                fail("date without a date", name)
            }
            claim(caption.date, of: members, name)
        }
        let spoken = post.caption(for: Self.readers[0]).sentence(position: 1, photos: members.count, videos: 0)
        if spoken.contains(", ,") || spoken.isEmpty { fail("broken sentence", spoken) }
    }

    /// Every year, month and day the line names has to be one of every picture.
    private mutating func claim(_ line: String, of members: [AssetRecord], _ name: String) {
        let words = line.split { " ,".contains($0) }.map(String.init)
        let numbers = words.compactMap { Int($0) }
        let years = numbers.filter { $0 > 31 }
        let dayNumbers = numbers.filter { (1...31).contains($0) }
        let named = words.compactMap { word in
            Self.months.firstIndex { $0 == word || (word.count == 3 && $0.hasPrefix(word)) }.map { $0 + 1 }
        }
        guard let first = years.min(), let last = years.max() else {
            fail("date without a year", name); return
        }
        let from = (first, named.first ?? 1, dayNumbers.first ?? 1)
        let to = (last, named.last ?? 12, dayNumbers.last ?? 31)
        guard from <= to || line.contains("Dec") else { fail("date runs backwards", name); return }
        // "Dec 30 to Jan 2, 2025" names only the later year.
        let start = from <= to ? from : (first - 1, from.1, from.2)
        for member in members where !days(of: member.creationDate).contains(where: { start <= $0 && $0 <= to }) {
            fail("date that is not true", "\(name) of \(member.creationDate)")
            return
        }
    }
}
