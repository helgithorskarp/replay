import Foundation

/// The framing of the append-only files that sit beside the index: one record
/// per photo, `[u16 id length][id utf8][u16 count][count x unit bytes]`, little
/// endian. On a duplicate id the last record wins.
///
/// Shared by the phone and the Mac tools, because a reader that is typed twice
/// is a reader that disagrees with itself one day.
public enum SidecarRecords {
    /// `records` counts every record read, the ones a later record replaced
    /// included, which is how a file knows that it has grown fat.
    ///
    /// `intact` is where the last whole record ends. Anything after it is a
    /// write the system cut short, and it has to be cut off before the next
    /// append: the reader stops at a torn record, so everything written behind
    /// one would be lost without a word.
    ///
    /// The payloads are windows into `data`, not copies: over a mapped file they
    /// cost nothing until they are looked at.
    public static func read(
        _ data: Data, unit: Int = 1
    ) -> (payloads: [String: Data], intact: Int, records: Int) {
        var payloads: [String: Data] = [:]
        var intact = 0
        var records = 0
        data.withUnsafeBytes { bytes in
            var at = 0
            func length() -> Int? {
                guard at + 2 <= bytes.count else { return nil }
                defer { at += 2 }
                return Int(bytes[at]) | Int(bytes[at + 1]) << 8
            }
            while at < bytes.count {
                guard let idLength = length(), idLength > 0,
                      at + idLength <= bytes.count,
                      let id = String(
                          bytes: bytes[at..<(at + idLength)], encoding: .utf8
                      )
                else { return }
                at += idLength
                guard let count = length(), count > 0,
                      at + count * unit <= bytes.count
                else { return }
                payloads[id] = data[(data.startIndex + at)..<(data.startIndex + at + count * unit)]
                at += count * unit
                intact = at
                records += 1
            }
        }
        return (payloads, intact, records)
    }

    /// Nil when the record cannot be framed; nothing is written for it.
    public static func record(id: String, payload: Data, unit: Int = 1) -> Data? {
        let name = Array(id.utf8)
        let count = payload.count / unit
        guard !name.isEmpty, name.count <= Int(UInt16.max),
              count > 0, count <= Int(UInt16.max), payload.count == count * unit
        else { return nil }
        var record = Data(capacity: 4 + name.count + payload.count)
        record.append(UInt8(name.count & 0xFF))
        record.append(UInt8(name.count >> 8))
        record.append(contentsOf: name)
        record.append(UInt8(count & 0xFF))
        record.append(UInt8(count >> 8))
        record.append(payload)
        return record
    }
}
