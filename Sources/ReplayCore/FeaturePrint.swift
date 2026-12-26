import Foundation

/// A photograph's print the way the file beside the index holds it, two bytes a
/// number, and opened up only while somebody compares it.
///
/// As plain numbers the prints of a hundred thousand photographs took more than a
/// gigabyte while a feed was made, and an iPhone ends an app long before that. This
/// is a window into the file: where the file is mapped it takes no memory at all.
public struct FeaturePrint: Hashable, Sendable, ExpressibleByArrayLiteral {
    let halves: Data

    /// `halves` is little endian `Float16`s, as `SidecarRecords` hands them out.
    public init(halves: Data) { self.halves = halves }

    public init(_ values: [Float]) {
        halves = values.map { Float16($0) }.withUnsafeBytes { Data($0) }
    }

    public init(arrayLiteral values: Float...) { self.init(values) }

    public var count: Int { halves.count / MemoryLayout<Float16>.size }
    public var isEmpty: Bool { count == 0 }

    public var values: [Double] {
        halves.withUnsafeBytes { bytes in
            let count = bytes.count / MemoryLayout<Float16>.size
            return [Double](unsafeUninitializedCapacity: count) { numbers, written in
                for at in 0..<count {
                    numbers[at] = Double(bytes.loadUnaligned(
                        fromByteOffset: at * MemoryLayout<Float16>.size, as: Float16.self
                    ))
                }
                written = count
            }
        }
    }
}

/// What a signal is compared by: the short vector the index keeps, or the whole
/// print while a feed is made. Written down as the list of numbers it is.
enum Look: Hashable, Sendable, Codable {
    case short([Double])
    case whole(FeaturePrint)

    var values: [Double] {
        switch self {
        case let .short(values): values
        case let .whole(print): print.values
        }
    }

    init(from decoder: Decoder) throws { self = .short(try [Double](from: decoder)) }
    func encode(to encoder: Encoder) throws { try values.encode(to: encoder) }

    static func == (one: Look, two: Look) -> Bool {
        if case let .whole(a) = one, case let .whole(b) = two { return a == b }
        return one.values == two.values
    }
    func hash(into hasher: inout Hasher) { hasher.combine(values) }
}
