import Foundation
import ReplayCore

/// The index on disk, a piece at a time.
///
/// One `JSONEncoder` call builds the whole file as a tree before it writes a
/// byte. For sixty thousand photographs that took four gigabytes, on phones
/// that end an app at two, and reading it back took one and a half and kept the
/// first screen waiting. The file is the same JSON it always was: only the work
/// is cut up.
enum IndexFile {
    /// Enough to keep the encoder's own cost out of sight, little enough to
    /// hold several at once. While it is written, a photograph takes thirty times
    /// the room it takes in the file: two hundred and fifty-six on each core were
    /// four hundred megabytes on top of a feed being made.
    private static let pieceBytes = 512 * 1_024
    private static let pieceCount = 48
    /// Pieces in hand at a time. Leaving the app gives a save seconds, not
    /// minutes, so it is done on every core.
    private static let width = max(2, ProcessInfo.processInfo.activeProcessorCount)

    // MARK: Writing

    /// Writes the whole state to `url`, which is replaced. Returns its length.
    static func write(_ state: PersistedReplayState, to url: URL) throws -> Int {
        try Data().write(
            to: url, options: .completeFileProtectionUntilFirstUserAuthentication
        )
        leaveOutOfBackup(url)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        var writer = Writer(handle: handle)
        try writer.list("assets", state.assets)
        try writer.value("checkpoint", state.checkpoint)
        try writer.table("cropHints", state.cropHints)
        try writer.value("feedState", state.feedState)
        try writer.value("generation", state.generation)
        try writer.table("ioFailureReasons", state.ioFailureReasons)
        try writer.value("preferences", state.preferences)
        try writer.table("signals", state.signals)
        // What the last pass worked out on its way to the feed. Only the
        // inspector reads it back, and it was a quarter of the file.
        #if DEBUG
        try writer.list("clusters", state.clusters)
        try writer.list("decisions", state.decisions)
        try writer.list("rankingExplanations", state.rankingExplanations)
        try writer.list("sessions", state.sessions)
        #endif
        try writer.finish()
        return writer.length
    }

    private struct Writer {
        let handle: FileHandle
        var length = 0
        private var waiting = Data()
        private var isFirst = true

        init(handle: FileHandle) { self.handle = handle }

        mutating func value<T: Encodable>(_ key: String, _ value: T) throws {
            open(key)
            waiting.append(try IndexFile.encoder().encode(value))
            try flush(if: IndexFile.pieceBytes)
        }

        mutating func list<T: Encodable & Sendable>(_ key: String, _ items: [T]) throws {
            open(key)
            waiting.append(UInt8(ascii: "["))
            var pieces: [[T]] = []
            var isFirst = true
            for start in stride(from: 0, to: items.count, by: IndexFile.pieceCount) {
                let end = min(start + IndexFile.pieceCount, items.count)
                pieces.append(Array(items[start..<end]))
                if pieces.count == IndexFile.width || end == items.count {
                    try inner(&pieces, isFirst: &isFirst)
                }
            }
            waiting.append(UInt8(ascii: "]"))
        }

        mutating func table<T: Encodable & Sendable>(
            _ key: String, _ items: [String: T]
        ) throws {
            open(key)
            waiting.append(UInt8(ascii: "{"))
            var pieces: [[String: T]] = []
            var piece: [String: T] = [:]
            var isFirst = true
            for (id, item) in items {
                piece[id] = item
                guard piece.count == IndexFile.pieceCount else { continue }
                pieces.append(piece)
                piece = [:]
                if pieces.count == IndexFile.width { try inner(&pieces, isFirst: &isFirst) }
            }
            if !piece.isEmpty { pieces.append(piece) }
            try inner(&pieces, isFirst: &isFirst)
            waiting.append(UInt8(ascii: "}"))
        }

        /// Some pieces without their own brackets, behind the ones before them.
        private mutating func inner<Piece: Encodable & Sendable>(
            _ pieces: inout [Piece], isFirst: inout Bool
        ) throws {
            let given = pieces
            let written = Answers<Data>(count: given.count)
            DispatchQueue.concurrentPerform(iterations: given.count) { index in
                autoreleasepool {
                    written.set(try? IndexFile.encoder().encode(given[index]), at: index)
                }
            }
            for text in try written.all() {
                if !isFirst { waiting.append(UInt8(ascii: ",")) }
                isFirst = false
                waiting.append(text.dropFirst().dropLast())
            }
            pieces.removeAll(keepingCapacity: true)
            try flush(if: IndexFile.pieceBytes)
        }

        private mutating func open(_ key: String) {
            waiting.append(contentsOf: Array("\(isFirst ? "{" : ",")\"\(key)\":".utf8))
            isFirst = false
        }

        private mutating func flush(if enough: Int) throws {
            guard waiting.count >= enough else { return }
            try handle.write(contentsOf: waiting)
            length += waiting.count
            waiting.removeAll(keepingCapacity: true)
        }

        mutating func finish() throws {
            waiting.append(UInt8(ascii: "}"))
            try flush(if: 0)
            try handle.synchronize()
        }
    }

    // MARK: Reading

    /// The state in `data`, read on every core, or nil when any part of it is
    /// not what this expects. The caller then reads the file in one go, the way
    /// that knows how to lose one section and keep the rest.
    static func read(_ data: Data) -> PersistedReplayState? {
        guard let sections = data.withUnsafeBytes({ sections(in: $0) }) else { return nil }
        var state = PersistedReplayState()
        do {
            func value<T: Decodable>(_ key: String, _ fallback: T) throws -> T {
                guard let section = sections[key], !section.isNull else { return fallback }
                return try decoder().decode(T.self, from: data[section.whole])
            }
            state.assets = try list(sections["assets"], in: data)
            state.checkpoint = try value("checkpoint", IndexCheckpoint())
            state.cropHints = try table(sections["cropHints"], in: data)
            state.feedState = try value("feedState", FeedState())
            state.generation = try value("generation", 0)
            state.ioFailureReasons = try table(sections["ioFailureReasons"], in: data)
            state.preferences = try value("preferences", UserPreferences())
            state.signals = try table(sections["signals"], in: data)
            #if DEBUG
            state.clusters = try list(sections["clusters"], in: data)
            state.decisions = try list(sections["decisions"], in: data)
            state.rankingExplanations = try list(sections["rankingExplanations"], in: data)
            state.sessions = try list(sections["sessions"], in: data)
            #endif
        } catch {
            return nil
        }
        return state
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }

    private static func list<T: Decodable & Sendable>(
        _ section: Section?, in data: Data
    ) throws -> [T] {
        guard let section, !section.isNull else { return [] }
        guard section.opens == UInt8(ascii: "[") else { throw CocoaError(.coderReadCorrupt) }
        return try decode([T].self, section, in: data).flatMap(\.self)
    }

    private static func table<T: Decodable & Sendable>(
        _ section: Section?, in data: Data
    ) throws -> [String: T] {
        guard let section, !section.isNull else { return [:] }
        guard section.opens == UInt8(ascii: "{") else { throw CocoaError(.coderReadCorrupt) }
        let pieces = try decode([String: T].self, section, in: data)
        var all = [String: T](minimumCapacity: pieces.reduce(0) { $0 + $1.count })
        for piece in pieces { all.merge(piece) { _, later in later } }
        return all
    }

    private static func decode<Piece: Decodable & Sendable>(
        _ type: Piece.Type, _ section: Section, in data: Data
    ) throws -> [Piece] {
        let answers = Answers<Piece>(count: section.pieces.count)
        DispatchQueue.concurrentPerform(iterations: section.pieces.count) { index in
            autoreleasepool {
                var text = Data(capacity: section.pieces[index].count + 2)
                text.append(section.opens)
                text.append(data[section.pieces[index]])
                text.append(section.opens + 2)
                answers.set(try? decoder().decode(type, from: text), at: index)
            }
        }
        return try answers.all()
    }

    private final class Answers<Piece: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var pieces: [Piece?]

        init(count: Int) { pieces = Array(repeating: nil, count: count) }

        func set(_ piece: Piece?, at index: Int) {
            lock.withLock { pieces[index] = piece }
        }

        func all() throws -> [Piece] {
            let found = pieces.compactMap(\.self)
            guard found.count == pieces.count else { throw CocoaError(.coderInvalidValue) }
            return found
        }
    }

    /// Where one value of the outermost object lies, and where it can be cut.
    private struct Section {
        var whole: Range<Int>
        /// `{`, `[`, or the first byte of anything else. The closing bracket is
        /// two further on in both cases.
        var opens: UInt8
        /// What is between the brackets, cut between entries.
        var pieces: [Range<Int>]
        var isNull: Bool { opens == UInt8(ascii: "n") }
    }

    private static func sections(in bytes: UnsafeRawBufferPointer) -> [String: Section]? {
        var at = 0
        func skipSpace() {
            while at < bytes.count, bytes[at] <= 0x20 { at += 1 }
        }
        /// Past the closing quote of the string that opens here.
        func skipString() -> Bool {
            at += 1
            while at < bytes.count {
                let byte = bytes[at]
                at += byte == UInt8(ascii: "\\") ? 2 : 1
                if byte == UInt8(ascii: "\"") { return true }
            }
            return false
        }
        func section() -> Section? {
            let start = at
            guard at < bytes.count else { return nil }
            let opens = bytes[at]
            guard opens == UInt8(ascii: "{") || opens == UInt8(ascii: "[") else {
                if opens == UInt8(ascii: "\"") {
                    guard skipString() else { return nil }
                } else {
                    while at < bytes.count, bytes[at] > 0x20,
                          bytes[at] != UInt8(ascii: ","), bytes[at] != UInt8(ascii: "}")
                    { at += 1 }
                }
                return at > start ? Section(whole: start..<at, opens: opens, pieces: []) : nil
            }
            at += 1
            skipSpace()
            var pieces: [Range<Int>] = []
            var pieceStart = at
            var depth = 1
            while at < bytes.count {
                switch bytes[at] {
                case UInt8(ascii: "\""):
                    guard skipString() else { return nil }
                    continue
                case UInt8(ascii: "{"), UInt8(ascii: "["):
                    depth += 1
                case UInt8(ascii: "}"), UInt8(ascii: "]"):
                    depth -= 1
                    if depth == 0 {
                        if at > pieceStart { pieces.append(pieceStart..<at) }
                        at += 1
                        return Section(whole: start..<at, opens: opens, pieces: pieces)
                    }
                case UInt8(ascii: ",")
                    where depth == 1 && at - pieceStart >= pieceBytes:
                    pieces.append(pieceStart..<at)
                    pieceStart = at + 1
                default:
                    break
                }
                at += 1
            }
            return nil
        }

        skipSpace()
        guard at < bytes.count, bytes[at] == UInt8(ascii: "{") else { return nil }
        at += 1
        var found: [String: Section] = [:]
        while true {
            skipSpace()
            guard at < bytes.count, bytes[at] == UInt8(ascii: "\"") else { return nil }
            let name = at + 1
            guard skipString() else { return nil }
            guard let key = String(bytes: bytes[name..<(at - 1)], encoding: .utf8),
                  found[key] == nil else { return nil }
            skipSpace()
            guard at < bytes.count, bytes[at] == UInt8(ascii: ":") else { return nil }
            at += 1
            skipSpace()
            guard let value = section() else { return nil }
            found[key] = value
            skipSpace()
            guard at < bytes.count else { return nil }
            at += 1
            if bytes[at - 1] == UInt8(ascii: ",") { continue }
            guard bytes[at - 1] == UInt8(ascii: "}") else { return nil }
            skipSpace()
            return at == bytes.count ? found : nil
        }
    }
}
