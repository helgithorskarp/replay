import AVFoundation
import ImageIO
import Photos
import ReplayCore
import os

/// What the head of a still's file says about who made it.
struct StillHeader: Equatable, Sendable {
    var hasMake = false
    /// It names a maker and nothing of a shot, as scanners and the machines of photo labs do.
    var isScanned = false
    var madeByReplay = false
    /// The clock it was taken by, which a camera without a place writes too.
    var clock: Int?

    /// Nil while the head of the file is not complete: cut off inside it, a JPEG is read as
    /// a picture that says nothing at all, not even how large it is.
    init?(_ data: Data) {
        guard data.count >= 4 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return nil }
        // The camera's name is in the directory of a TIFF, and its size is only said once the
        // pixels are there.
        let tiff = all[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        guard all[kCGImagePropertyPixelWidth] != nil || tiff != nil else { return nil }
        let exif = all[kCGImagePropertyExifDictionary] as? [CFString: Any]
        hasMake = (tiff?[kCGImagePropertyTIFFMake] as? String)?.isEmpty == false
        isComplete = all[kCGImagePropertyPixelWidth] != nil || !hasMake || exif != nil
        isScanned = hasMake && isComplete && Self.isScan(exif ?? [:])
        madeByReplay = ReplayMark.isPresent(in: all)
        clock = exif.flatMap(HeaderClock.minutes(exif:))
    }

    init() {}

    /// Whether nothing that is still to come can add to it.
    private(set) var isComplete = true

    /// A date of its own is when the picture was taken, whoever wrote it, and Photos shows it.
    /// Only a file that says it is a scan may write the day of the scanning there as well.
    private static func isScan(_ exif: [CFString: Any]) -> Bool {
        func date(_ key: CFString) -> String? {
            (exif[key] as? String).flatMap { $0.contains(/[1-9]/) ? $0 : nil }
        }
        let taken = date(kCGImagePropertyExifDateTimeOriginal)
        // 1 is a scanner for film, 2 one for prints, 3 a camera.
        if let source = exif[kCGImagePropertyExifFileSource] as? Int, source == 1 || source == 2 {
            return taken == nil || taken == date(kCGImagePropertyExifDateTimeDigitized)
        }
        return taken == nil && [
            kCGImagePropertyExifExposureTime, kCGImagePropertyExifShutterSpeedValue,
            kCGImagePropertyExifFNumber, kCGImagePropertyExifApertureValue,
            kCGImagePropertyExifISOSpeedRatings, kCGImagePropertyExifFocalLength,
        ].allSatisfy { exif[$0] == nil }
    }
}

/// Listens to the pieces of a file until its head is complete, and answers once.
final class HeadReader: @unchecked Sendable {
    /// Nearly every head ends before this. What is longer is looked at each time it has
    /// doubled.
    static let usual = 256 * 1024
    /// A depth picture, a long history of edits and a large preview stand before the size.
    static let longest = 4 * 1024 * 1024
    /// So much of a scan is laid aside to reach what stands behind its pixels.
    static let longestScan = 128 * 1024 * 1024

    private let lock = NSLock()
    private var data = Data()
    private var nextLook = 0
    private var aside: FileHandle?
    private var count = 0
    private var soFar: StillHeader?
    private var finished = false
    var requestID: PHAssetResourceDataRequestID?
    private let resume: (StillHeader?) -> Void
    init(resume: @escaping (StillHeader?) -> Void) { self.resume = resume }

    /// What a file says that came in one piece.
    static func header(of whole: Data) -> StillHeader? {
        // A small file that arrived without an answer is one that says nothing.
        StillHeader(whole) ?? (whole.count < usual ? StillHeader() : nil)
    }

    private func finish(_ header: StillHeader?) -> Bool {
        finished = true
        (data, aside) = (Data(), nil)
        resume(header)
        return true
    }

    /// Returns true when nothing more has to come.
    func append(_ chunk: Data) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !finished else { return true }
        count += chunk.count
        if let aside {
            guard count <= Self.longestScan, (try? aside.write(contentsOf: chunk)) != nil
            else { return finish(soFar) }
            return false
        }
        data.append(chunk)
        let directory = Self.directory(of: data)
        if (directory ?? 0) < count, count >= nextLook {
            if let header = StillHeader(data) {
                if header.isComplete { return finish(header) }
                soFar = header
            }
            if count >= Self.usual { nextLook = count * 2 }
        }
        if let directory {
            guard directory < Self.longestScan else { return finish(nil) }
            guard directory >= count || count >= Self.usual else { return false }
            aside = Self.nameless()
            guard let aside, (try? aside.write(contentsOf: data)) != nil
            else { return finish(soFar) }
            data = Data()
        } else if count >= Self.longest {
            return finish(soFar)
        }
        return false
    }

    func complete(error: Error?) {
        lock.lock(); defer { lock.unlock() }
        guard !finished else { return }
        guard error == nil, let whole = aside.map({ Self.mapped($0, count) }) ?? data
        else { _ = finish(soFar); return }
        _ = finish(Self.header(of: whole) ?? soFar)
    }

    /// Where a TIFF says its directory is, which can be behind fifty megabytes of pixels.
    private static func directory(of data: Data) -> Int? {
        let head = [UInt8](data.prefix(8))
        guard head.count == 8 else { return nil }
        if head.starts(with: [0x49, 0x49, 42, 0]) {
            return head[4...].reversed().reduce(0) { $0 << 8 | Int($1) }
        }
        return head.starts(with: [0x4D, 0x4D, 0, 42]) ? head[4...].reduce(0) { $0 << 8 | Int($1) } : nil
    }

    /// A file without a name: it is gone with whoever holds it, even if the app is ended.
    private static func nameless() -> FileHandle? {
        let place = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: place) }
        guard FileManager.default.createFile(atPath: place.path, contents: nil) else { return nil }
        return try? FileHandle(forUpdating: place)
    }

    /// The file as if it were in memory. Only what is looked at is.
    private static func mapped(_ file: FileHandle, _ count: Int) -> Data? {
        guard let start = mmap(nil, count, PROT_READ, MAP_PRIVATE, file.fileDescriptor, 0),
              start != MAP_FAILED else { return nil }
        return Data(bytesNoCopy: start, count: count, deallocator: .unmap)
    }
}

/// Who a film says recorded it.
enum FilmMaker {
    /// Films that were asked who made them and named nobody. One that only iCloud has, or of a
    /// phone that writes its version and not its name, says the same every time. Once is
    /// enough until the app is started again.
    static let nameless = OSAllocatedUnfairLock(initialState: Set<String>())

    /// Nil where nobody can tell: a phone with Android need not write its name, but it
    /// writes its version, and so does everything else that makes a film there.
    static func isNamed(in film: AVAsset) async -> Bool? {
        guard var items = try? await film.load(.metadata) else { return nil }
        // `AVAsset.metadata` is one format, the common one. An iPhone writes its
        // make into the QuickTime metadata keyspace, so every available format is
        // asked.
        for format in (try? await film.load(.availableMetadataFormats)) ?? [] {
            items += (try? await film.loadMetadata(for: format)) ?? []
        }
        let names = items.flatMap { item in
            [item.identifier?.rawValue, item.commonKey.map { ".\($0.rawValue)" }]
                .compactMap { $0?.lowercased() }
        }
        if names.contains(where: { name in
            [".make", ".manufacturer", ".model"].contains(where: name.hasSuffix)
        }) { return true }
        return names.contains { $0.hasSuffix("com.android.version") } ? nil : false
    }
}
