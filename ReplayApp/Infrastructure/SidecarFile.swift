import Foundation
import ReplayCore

/// One append-only file beside the index: a small record per photo that is too
/// big for the JSON snapshot and too costly to compute twice.
///
/// Owned by the actor that owns the index, never shared. Two failures shape it:
///
/// * **A write cut short.** The reader stops at a torn record, so anything
///   appended behind one would be lost without a word. The torn end is cut off
///   when the file is read, again after a write that failed, and once more
///   before the next append in case neither of those could.
/// * **A file that would not open this once.** Not reading it is not the same
///   as there being nothing in it, so nothing is cut or appended until it has
///   been read; what is waiting stays in memory for the next try.
///
/// Appending also means that a photo read twice is in the file twice, so a file with
/// over twice as many records as photos is written again. For deleted ones see `keepOnly`.
struct SidecarFile {
    let url: URL
    /// Bytes per counted unit in a record's payload.
    let unit: Int
    private let fileManager: FileManager
    private var waiting = Data()
    private var waitingRecords = 0
    private var batch = WriteBatch(size: 8)
    /// Where the last whole record ends. Nil until the file has been read.
    private var intactLength: Int?

    init(url: URL, unit: Int = 1, fileManager: FileManager = .default) {
        self.url = url
        self.unit = unit
        self.fileManager = fileManager
    }

    /// Where a file set aside with an unreadable index is kept.
    var setAsideURL: URL { url.appendingPathExtension("unreadable") }
    private var nextURL: URL { url.appendingPathExtension("next") } // A kill can leave it behind.

    /// Every record on disk, or nil when there is a file and it did not open.
    mutating func load() -> [String: Data]? {
        guard fileManager.fileExists(atPath: url.path) else {
            intactLength = 0
            return [:]
        }
        // Mapped, so that a hundred thousand records are the file's memory and not
        // the app's. Nothing below `intactLength` is ever written again, and a file
        // that is replaced or removed stays as it was for whoever is reading it.
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else {
            intactLength = nil
            return nil
        }
        let found = SidecarRecords.read(data, unit: unit)
        intactLength = found.intact
        leaveOutOfBackup(url)
        try? fileManager.removeItem(at: nextURL)
        if found.intact < data.count { cutBack(to: found.intact) }
        if found.records > 2 * found.payloads.count { try? rewrite(found.payloads) }
        return found.payloads
    }

    /// Takes out every photo that is not in `library`, which has to be all of it. When
    /// it throws the file is as it was; `CancellationError` is `isBusy` saying not now.
    mutating func keepOnly(_ library: Set<String>, unless isBusy: () -> Bool) throws {
        try? fileManager.removeItem(at: setAsideURL) // All read again by the time a feed is finished.
        try flush()
        guard fileManager.fileExists(atPath: url.path) else { return }
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        let found = SidecarRecords.read(data, unit: unit).payloads
        let live = found.filter { library.contains($0.key) }
        if live.count < found.count { try rewrite(live, unless: isBusy) }
    }

    /// Whole or not at all: the replacement is written beside the file and
    /// swapped in, so a kill or a full disk leaves the old file as it was. A piece
    /// at a time, because sixty thousand photos are hundreds of megabytes.
    private mutating func rewrite(_ live: [String: Data], unless isBusy: () -> Bool = { false }) throws {
        let size = live.reduce(0) { $0 + 4 + $1.key.utf8.count + $1.value.count }
        try requireRoomForTheReader(besides: size, at: url)
        defer { try? fileManager.removeItem(at: nextURL) }
        try Data().write(to: nextURL, options: .completeFileProtectionUntilFirstUserAuthentication)
        leaveOutOfBackup(nextURL)
        let handle = try FileHandle(forWritingTo: nextURL)
        defer { try? handle.close() }
        var piece = Data()
        func land() throws {
            if isBusy() { throw CancellationError() }
            try handle.write(contentsOf: piece)
            piece.removeAll(keepingCapacity: true)
        }
        for (id, payload) in live.sorted(by: { $0.key < $1.key }) {
            guard let record = SidecarRecords.record(id: id, payload: payload, unit: unit)
            else { throw CocoaError(.fileWriteUnknown) }
            piece.append(record)
            if piece.count >= 1 << 20 { try land() }
        }
        try land()
        try handle.synchronize()
        guard rename(nextURL.path, url.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        intactLength = size
    }

    private func cutBack(to length: Int) {
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        try? handle.truncate(atOffset: UInt64(length))
    }

    /// Lands in batches: a force-quit costs at most seven photos' records.
    mutating func append(id: String, payload: Data) throws {
        guard let record = SidecarRecords.record(id: id, payload: payload, unit: unit)
        else { return }
        waiting.append(record)
        waitingRecords += 1
        if batch.isDue(waitingRecords) { try flush() }
    }

    mutating func flush() throws {
        guard waitingRecords > 0 else { return }
        batch.failed(with: waitingRecords)
        if intactLength == nil { _ = load() }
        guard var end = intactLength else {
            throw CocoaError(.fileReadNoPermission)
        }
        try requireRoomForTheReader(besides: waiting.count, at: url)
        if !fileManager.fileExists(atPath: url.path) {
            // Taken away since it was read. Its old length would be filled with
            // zeros, and nothing behind zeros can be read.
            end = 0
            try fileManager.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try Data().write(
                to: url,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
            leaveOutOfBackup(url)
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(end))
        try handle.seekToEnd()
        do {
            try handle.write(contentsOf: waiting)
            try handle.synchronize()
        } catch {
            // What did land is part of a record at best.
            try? handle.truncate(atOffset: UInt64(end))
            throw error
        }
        intactLength = end + waiting.count
        waiting.removeAll(keepingCapacity: true)
        waitingRecords = 0
        batch.landed()
    }

    /// Moves the file next to an index that would not decode. The records are
    /// keyed by photo and may be all that is left of an hour's reading.
    mutating func setAside() {
        try? fileManager.removeItem(at: setAsideURL)
        try? fileManager.moveItem(at: url, to: setAsideURL)
        forget()
    }

    mutating func remove(includingSetAside: Bool = false) {
        for file in [url, nextURL] { try? fileManager.removeItem(at: file) }
        if includingSetAside { try? fileManager.removeItem(at: setAsideURL) }
        forget()
    }

    private mutating func forget() {
        waiting.removeAll(keepingCapacity: false)
        waitingRecords = 0
        batch.landed()
        intactLength = nil
    }
}

/// When a buffer of small records is worth writing.
///
/// A write that failed keeps everything for the next one, so on a full iPhone
/// each try is longer than the last. Waiting for twice as much before trying
/// again keeps a scan of the whole library from writing it hundreds of times.
struct WriteBatch {
    let size: Int
    private var due: Int

    init(size: Int) {
        self.size = size
        due = size
    }

    func isDue(_ waiting: Int) -> Bool { waiting >= due }
    mutating func failed(with waiting: Int) { due = max(size, 2 * waiting) }
    mutating func landed() { due = size }
}

/// Refuses a write of something the phone can make again when it would take the
/// last of the room: a heart has to fit in there. The app writes these all the
/// time while it reads a library, so it would be the one to fill the phone up.
func requireRoomForTheReader(besides bytes: Int, at url: URL) throws {
    #if DEBUG
    // "nearly" has room for the index and for nothing beside it.
    if ["1", "nearly"].contains(PhoneState.told("REPLAY_DISK_FULL")) { throw POSIXError(.ENOSPC) }
    #endif
    var disk = statfs()
    guard statfs(url.deletingLastPathComponent().path, &disk) == 0 else { return }
    guard StorageFloor.leavesRoomForTheReader(
        writing: bytes, freeBytes: Int64(disk.f_bavail) * Int64(disk.f_bsize)
    ) else { throw POSIXError(.ENOSPC) }
}

/// Marks a file the phone can make again, so it takes no room in anybody's
/// iCloud backup. Set after every atomic write, because the new file does not
/// inherit it.
func leaveOutOfBackup(_ url: URL) {
    var url = url
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? url.setResourceValues(values)
}
