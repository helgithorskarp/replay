#if os(macOS)
import CoreGraphics
import Foundation
import ReplayCore

/// The grey plates of a library that has already been ingested, from whatever
/// of its pictures are on this disk:
///
///     replay-ingest --plates <snapshot.json> <out-folder> <frames-folder>...
///
/// A picture is looked up as `<frames-folder>/<asset uuid>.jpg` (a link is
/// followed). It goes through the same 512 px decode and the same reduction as
/// on the phone, and lands in `<out-folder>/<stem>.plates.bin`, which every
/// harness reads beside the snapshot or through `REPLAY_PLATES`.
///
/// A file iCloud has evicted is counted and never opened: opening it is a
/// download.
enum Plates {
    static func run(_ arguments: [String]) {
        let paths = arguments.filter { $0 != "--plates" }.map {
            URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath)
        }
        guard paths.count >= 3 else {
            print("usage: replay-ingest --plates <snapshot.json> <out-folder> <frames-folder>...")
            exit(1)
        }
        guard let ids = assetIDs(in: paths[0]) else {
            print("could not read a snapshot at \(paths[0].path)")
            exit(1)
        }
        var file = Data()
        var made = 0, missing = 0, evicted = 0, unreadable = 0
        for id in ids {
            let name = id.split(separator: "/").first.map(String.init) ?? id
            let picture = paths.dropFirst(2)
                .map { $0.appendingPathComponent("\(name).jpg").resolvingSymlinksInPath() }
                .first { FileManager.default.fileExists(atPath: $0.path) }
            guard let picture else { missing += 1; continue }
            guard !isEvicted(picture) else { evicted += 1; continue }
            guard let image = LibraryIngest.decodeStill(at: picture),
                  let plate = plate(of: image),
                  let record = SidecarRecords.record(id: id, payload: plate.encoded)
            else { unreadable += 1; continue }
            file.append(record)
            made += 1
        }
        let stem = paths[0].deletingPathExtension().lastPathComponent
        let out = paths[1].appendingPathComponent("\(stem).plates.bin")
        do {
            try file.write(to: out, options: .atomic)
        } catch {
            print("could not write \(out.path): \(error.localizedDescription)")
            exit(1)
        }
        print(
            "\(out.lastPathComponent): \(made) plates of \(ids.count) assets, "
                + "\(file.count / max(1, made)) bytes each; \(missing) with no "
                + "local picture, \(evicted) only in iCloud, \(unreadable) unreadable"
        )
    }

    /// The grey plate of a decoded frame. The phone reduces it the same
    /// way (`VisionAdapter`), so both rolls are compared through one reduction.
    private static func plate(of image: CGImage) -> GreyPlate? {
        guard let size = GreyPlate.size(ofPicture: image.width, by: image.height)
        else { return nil }
        var grey = [UInt8](repeating: 0, count: size.width * size.height)
        let drawn = grey.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: size.width, height: size.height,
                bitsPerComponent: 8, bytesPerRow: size.width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(
                x: 0, y: 0, width: size.width, height: size.height
            ))
            return true
        }
        guard drawn else { return nil }
        return GreyPlate(width: size.width, height: size.height, grey: grey)
    }

    /// Only the ids, because snapshots come with two spellings of a date and
    /// this has no use for either.
    private static func assetIDs(in snapshot: URL) -> [String]? {
        struct Ids: Decodable {
            struct Asset: Decodable { var stableID: String }
            var assets: [Asset]
        }
        return (try? Data(contentsOf: snapshot))
            .flatMap { try? JSONDecoder().decode(Ids.self, from: $0) }?
            .assets.map(\.stableID)
    }

    private static func isEvicted(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return true }
        return info.st_flags & UInt32(SF_DATALESS) != 0
    }
}
#endif
