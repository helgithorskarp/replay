import Foundation
import ReplayCore
import Testing
@testable import Replay

/// The file beside the index has to survive what phones do to files: a write
/// cut short, a read refused while the phone is locked, an index set aside.
@Suite("Sidecar file")
struct SidecarFileTests {
    private let folder = FileManager.default.temporaryDirectory
        .appending(path: "sidecar-\(UUID().uuidString)", directoryHint: .isDirectory)

    private var file: SidecarFile { SidecarFile(url: folder.appending(path: "plates.bin")) }

    private func append(_ ids: [String], to file: inout SidecarFile) throws {
        for id in ids { try file.append(id: id, payload: Data(id.utf8)) }
        try file.flush()
    }

    @Test("What was appended is there after a relaunch, eight at a time")
    func roundTrip() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var writer = file
        for at in 0..<7 { try writer.append(id: "\(at)", payload: Data([UInt8(at)])) }
        var early = file
        #expect(early.load() == [:])
        try writer.append(id: "7", payload: Data([7]))
        var reader = file
        #expect(reader.load()?.count == 8)
        try append(["again"], to: &reader)
        var last = file
        #expect(last.load()?.count == 9)
        #expect(last.load()?["again"] == Data("again".utf8))
    }

    @Test("A write cut short costs its own record and none behind it")
    func tornWrite() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var writer = file
        try append(["one", "two"], to: &writer)
        let whole = try Data(contentsOf: writer.url)
        try whole.dropLast(2).write(to: writer.url)
        // With and without having read the file first.
        for reads in [true, false] {
            var next = file
            if reads { #expect(next.load()?.keys.sorted() == ["one"]) }
            try append(["three-\(reads)"], to: &next)
        }
        var after = file
        #expect(after.load()?.keys.sorted() == ["one", "three-false", "three-true"])
    }

    @Test("A file that would not open is neither cut nor written over")
    func refusedRead() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var writer = file
        try append(["one"], to: &writer)
        let manager = FileManager.default
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: writer.url.path)
        var locked = file
        #expect(locked.load() == nil)
        try locked.append(id: "two", payload: Data([2]))
        #expect(throws: (any Error).self) { try locked.flush() }
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: writer.url.path)
        try locked.flush()
        var after = file
        #expect(after.load()?.keys.sorted() == ["one", "two"])
    }

    @Test("Set aside with a broken index, and gone after starting over")
    func setAsideAndRemove() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var writer = file
        try append(["one"], to: &writer)
        writer.setAside()
        #expect(writer.load() == [:])
        #expect(FileManager.default.fileExists(atPath: writer.setAsideURL.path))
        try append(["two"], to: &writer)
        #expect(writer.load()?.keys.sorted() == ["two"])
        writer.remove(includingSetAside: true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test("Interrupted half-way, or killed there, the old file is whole and the next try does it")
    func takenOutInPieces() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var writer = file
        let big = Data(repeating: 1, count: 60_000)
        for at in 0..<60 { try writer.append(id: "photo-\(at)", payload: big) }
        try writer.flush()
        let before = try Data(contentsOf: writer.url)
        var asked = 0
        #expect(throws: CancellationError.self) {
            try writer.keepOnly(Set(["photo-1"]).union((10..<60).map { "photo-\($0)" })) {
                asked += 1
                return asked == 2
            }
        }
        #expect(try Data(contentsOf: writer.url) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["plates.bin"])

        try Data([1, 2]).write(to: writer.url.appendingPathExtension("next"))
        var next = file
        #expect(next.load()?.count == 60)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["plates.bin"])
        try next.keepOnly(["photo-1", "new"], unless: { false })
        try append(["new"], to: &next)
        var after = file
        #expect(after.load() == ["photo-1": big, "new": Data("new".utf8)])
    }
}
