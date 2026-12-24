import Foundation
enum ByteScan {
    @inline(__always)
    static func firstOffset(of marker: StaticString, in id: String) -> Int? {
        var id = id
        return id.withUTF8 { b in
            guard let base = b.baseAddress,
                  let hit = memmem(base, b.count, marker.utf8Start, marker.utf8CodeUnitCount)
            else { return nil }
            return base.distance(to: hit.assumingMemoryBound(to: UInt8.self))
        }
    }
    static func isAggregateBag(_ id: String) -> Bool {
        var id = id
        return id.withUTF8 { b in
            guard let base = b.baseAddress else { return false }
            func has(_ m: StaticString) -> Bool {
                b.count >= m.utf8CodeUnitCount && memcmp(base, m.utf8Start, m.utf8CodeUnitCount) == 0
            }
            func holds(_ m: StaticString) -> Bool {
                memmem(base, b.count, m.utf8Start, m.utf8CodeUnitCount) != nil
            }
            return has("month:") || has("quarter:") || has("subject:")
                || holds(":footnotes") || holds(":residue") || holds(":uncovered")
        }
    }
}
