import Foundation
import Testing
@testable import ReplayCore

@Suite("The files beside the index")
struct SidecarRecordsTests {
    private func file(_ ids: [String]) throws -> Data {
        try ids.enumerated().reduce(into: Data()) { data, item in
            data.append(try #require(SidecarRecords.record(
                id: item.element, payload: Data([UInt8(item.offset), 7]), unit: 2
            )))
        }
    }

    @Test
    func whatIsWrittenIsWhatIsRead() throws {
        let data = try file(["a", "b", "a"])
        let read = SidecarRecords.read(data, unit: 2)
        #expect(read.payloads == ["a": Data([2, 7]), "b": Data([1, 7])])
        #expect(read.intact == data.count)
        #expect(read.records == 3)
    }

    /// Cut at every byte there is: what comes back is always whole records, and
    /// the length to cut back to is always where the last of them ends.
    @Test
    func aFileCutAnywhereGivesBackEveryWholeRecord() throws {
        let data = try file(["one", "two", "three"])
        let ends = [0, 9, 18, 29]
        #expect(ends.last == data.count)
        for length in 0...data.count {
            let read = SidecarRecords.read(data.prefix(length), unit: 2)
            let whole = ends.last { $0 <= length } ?? 0
            #expect(read.intact == whole)
            #expect(read.payloads.count == ends.firstIndex(of: whole))
        }
    }

    @Test
    func aRecordThatCannotBeFramedIsRefused() {
        #expect(SidecarRecords.record(id: "", payload: Data([1])) == nil)
        #expect(SidecarRecords.record(id: "a", payload: Data()) == nil)
        #expect(SidecarRecords.record(id: "a", payload: Data([1, 2, 3]), unit: 2) == nil)
    }
}
