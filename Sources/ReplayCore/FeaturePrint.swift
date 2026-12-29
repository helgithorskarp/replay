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

extension FeaturePrint {
    /// A print in as many numbers as the index has room for: the middle of every stretch of
    /// it. Short prints lie as far apart as whole ones.
    public static func short(of values: [Double], count: Int) -> [Double] {
        guard !values.isEmpty, count > 0 else { return [] }
        var middles = Array(repeating: 0.0, count: min(count, values.count))
        var counts = Array(repeating: 0, count: middles.count)
        for (index, value) in values.enumerated() {
            let at = index * middles.count / values.count
            middles[at] += value
            counts[at] += 1
        }
        for at in middles.indices { middles[at] /= Double(counts[at]) }
        let norm = sqrt(middles.reduce(0) { $0 + $1 * $1 })
        return norm > 0 ? middles.map { $0 / norm } : middles
    }

    /// The numbers to hold beside a print of `count`: a whole one beside a short one has to be
    /// shortened too. Its first numbers are not its short form, and by them a photograph that
    /// has lost its whole print looks like no other.
    static func fitted(_ values: [Double], to count: Int) -> [Double] {
        count >= 16 && values.count > count && values.count.isMultiple(of: count)
            ? short(of: values, count: count) : values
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

    var count: Int {
        switch self {
        case let .short(values): values.count
        case let .whole(print): print.count
        }
    }
    var isEmpty: Bool { count == 0 }

    /// Squared distance against a bar, without opening either up. It is asked in the
    /// innermost loop of the ranking, where the first few numbers settle almost
    /// every pair.
    func isWithin(_ barSquared: Double, of other: Look) -> Bool {
        guard min(count, other.count) >= 16 else { return false }
        return squaredDistance(to: other, below: barSquared) != nil
    }

    /// Nil when there is nothing to compare, or when it is not below `bar`.
    func squaredDistance(to other: Look, below bar: Double = .infinity) -> Double? {
        let count = min(count, other.count)
        guard count > 0 else { return nil }
        func compare(
            _ mine: (Int) -> Double, _ theirs: (Int) -> Double
        ) -> Double? {
            var sum = 0.0
            for at in 0..<count {
                let delta = mine(at) - theirs(at)
                sum += delta * delta
                if sum >= bar { return nil }
            }
            return sum
        }
        guard case let .whole(one) = self, case let .whole(two) = other else {
            let one = FeaturePrint.fitted(values, to: count)
            let two = FeaturePrint.fitted(other.values, to: count)
            return compare({ one[$0] }, { two[$0] })
        }
        return one.halves.withUnsafeBytes { one in
            two.halves.withUnsafeBytes { two in
                func number(_ bytes: UnsafeRawBufferPointer, _ at: Int) -> Double {
                    Double(bytes.loadUnaligned(fromByteOffset: 2 * at, as: Float16.self))
                }
                return compare({ number(one, $0) }, { number(two, $0) })
            }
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
